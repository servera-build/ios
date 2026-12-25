import SwiftUI

/// A page of an extension, drawn from what the server says of it (docs/design.md, "Extensions"): the
/// frame round it is Servera's, so whose page it is and whether anybody read its code is always said by us.
struct ExtensionPage: View {
    let id: UUID
    let page: String
    @Environment(Session.self) private var session
    @Environment(\.isWide) private var wide
    @State private var pull = PullToRead()

    var body: some View {
        #if os(macOS)
        ExtensionStage(id: id, page: page, client: session.client)
        #else
        if wide { ExtensionStage(id: id, page: page, client: session.client) } else {
            Page { ExtensionStage(id: id, page: page, client: session.client) }.environment(pull).refreshable { await pull.reads() }
        }
        #endif
    }
}

private struct ExtensionStage: View {
    @State private var screen: ExtensionScreen
    @Environment(Route.self) private var route
    @Environment(Session.self) private var session
    @Environment(LiveChanges.self) private var live
    @Environment(\.openURL) private var openURL

    init(id: UUID, page: String, client: APIClient) { _screen = State(initialValue: ExtensionScreen(id, page: page, client: client)) }

    private var isFirst: Bool { screen.page == Place.firstPage }
    private var isLeaving: Bool { screen.ext?.isLeaving == true }

    var body: some View {
        Closer(screen.ext?.name ?? route.names[screen.id] ?? "Extension", unreviewed: !isFirst && !isLeaving && screen.ext?.standing.reviewed == false, back: { route.go { $0.closeExtension() } }) {
            if screen.isGone {
                EmptyState("This extension is not installed") { Button("All Extensions") { route.open(settings: .extensions) }.buttonStyle(.pill(.primary)) }
            } else if let ext = screen.ext, ext.isLeaving {
                ExtensionWaits(ext: ext) { manage(ext) }
            } else if screen.isMissing, let ext = screen.ext {
                if isFirst { ExtensionWaits(ext: ext) { manage(ext) } } else { EmptyState("This page is not here any more") }
            } else {
                Loaded(screen.view, failure: screen.failure, retry: screen.load) { view in
                    // How long ago something was goes on while nothing changes.
                    Ticking(every: 30) { now in
                        VStack(alignment: .leading, spacing: 40) {
                            if let ext = screen.ext {
                                ExtensionHead(screen: screen, ext: ext, view: view, isFirst: isFirst, now: now, follow: follow)
                                ExtensionBlocks(screen: screen, blocks: view.blocks, now: now, follow: follow)
                                if isFirst { manage(ext) }
                            }
                        }
                    }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await screen.load()
                if let ext = screen.ext { route.names(ext) }
                lies()
                await LiveChanges.wait(live, seconds: 10, busy: !screen.working.isEmpty)
            }
        }
        .readsAgain(screen.load)
        .onAppear {
            if screen.ext == nil, let read = route.handed, read.id == screen.id, read.page == screen.page {
                screen.takes(read)
                route.handed = nil
            }
            screen.isInView = true
        }
        .onDisappear { screen.isInView = false }
        .modifier(ExtensionAsks(screen: screen, follow: follow))
    }

    private func manage(_ ext: InstalledExtension) -> some View {
        Pane {
            ActionRow(ext.update == nil ? "Manage in Dashboard" : "Update in Dashboard") {
                openURL(session.installation.dashboardURL.appending(path: "settings/extensions/\(ext.id.uuidString.lowercased())"))
            } end: { Leaves() }
        }
    }

    /// The page this one goes back to is put under it, without a word: a phone's stack makes this one anew over
    /// that, so what was read goes with it.
    private func lies() {
        guard let view = screen.view, route.place.extensionID == screen.id else { return }
        var place = route.place
        place.lies(screen.page, under: view.under)
        guard place != route.place else { return }
        if place.extensionPages != route.place.extensionPages { route.handed = screen }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { route.settle { $0 = place } }
    }

    private func follow(_ way: ExtUI.Open.Way) {
        switch way {
        case .page(let page): route.go { $0.turn(to: page) }
        case .link(let url): openURL(url)
        case .place(let place): route.follow(place)
        }
    }
}

/// An extension that has not sent its first page yet, as while it starts, or that is being removed: how it is
/// stands there instead.
private struct ExtensionWaits<Manage: View>: View {
    let ext: InstalledExtension
    @ViewBuilder let manage: Manage
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            VStack(alignment: .leading, spacing: 24) {
                StandingLine(standing: ext.standing)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Dot(ext.tone, busy: ext.busy, size: 10).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 8 }
                    Text(ext.label).type(.heading, .semibold).foregroundStyle(.fg).accessibilityAddTraits(.isHeader)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.leading, wide ? 4 : 0)
            manage
        }
    }
}

/// How the page is, in a line as large as it matters, with its buttons beside it or under it.
private struct ExtensionHead: View {
    let screen: ExtensionScreen
    let ext: InstalledExtension
    let view: ExtUI.Page
    let isFirst: Bool
    let now: Date
    let follow: (ExtUI.Open.Way) -> Void
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var size

    /// The first page is called as its extension, which is said already.
    private var words: String? { isFirst ? view.state?.text : view.title }
    private var quiet: String? {
        let parts = (isFirst ? [view.state?.note] : [view.state?.text, view.state?.note]).compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if isFirst || !ext.answers {
                VStack(alignment: .leading, spacing: 4) {
                    if isFirst { StandingLine(standing: ext.standing) }
                    if let how { how }
                }
                .padding(.leading, wide ? 4 : 0)
            }
            if words != nil || !buttons.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    if wide, !size.isAccessibilitySize {
                        HStack(alignment: .top, spacing: 24) {
                            heading
                            Spacer(minLength: 0)
                            bar
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            heading
                            bar
                        }
                    }
                    if let said = screen.said["/"], screen.asking == nil {
                        Text(said.text).type(.body).foregroundStyle(said.tone?.ink ?? .fgMuted).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
                .padding(.leading, wide ? 4 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Only where it is not simply running.
    private var how: (some View)? {
        let words: String? = !ext.answers ? ext.heardAt.map { "Last heard from \(Format.ago($0, now: now))" } ?? "Not heard from yet" : isFirst && ext.tone != .success ? ext.label : nil
        return words.map { words in
            HStack(spacing: 8) {
                Dot(ext.answers ? ext.tone : .warning, busy: ext.busy).frame(width: 20)
                Text(words).type(.body).foregroundStyle(.fgMuted)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var heading: some View {
        if let words {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let state = view.state {
                    Dot(state.color, busy: state.busy, size: 10).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 8 }
                }
                VStack(alignment: .leading, spacing: 4) {
                    if isFirst, let quiet, !size.isAccessibilitySize {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                title(words).lineLimit(1).fixedSize()
                                note(quiet).lineLimit(1).fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 4) { title(words); note(quiet) }
                        }
                    } else {
                        title(words)
                        if let quiet { note(quiet) }
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func title(_ words: String) -> some View {
        Text(words).type(words.count > 60 ? .title : .heading, .semibold).foregroundStyle(.fg).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func note(_ words: String) -> some View { Text(words).type(.body).foregroundStyle(.fgMuted).fixedSize(horizontal: false, vertical: true) }

    private var buttons: [ExtUI.Button] { [view.second, view.main].compactMap { $0 } + view.menu }

    @ViewBuilder private var bar: some View {
        if !buttons.isEmpty {
            HStack(spacing: 8) {
                if let second = view.second { ExtensionButton(screen: screen, button: second, kind: .secondary, follow: follow) }
                if let main = view.main { ExtensionButton(screen: screen, button: main, kind: .primary, follow: follow) }
                if !view.menu.isEmpty { ExtensionMenu(screen: screen, menu: view.menu, of: view.title, follow: follow).padding(.trailing, wide ? 0 : 10) }
            }
        }
    }
}
