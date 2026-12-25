import SwiftUI

/// The extensions of the installation (ADR 0129). Installing, updating and removing one is the dashboard's.
struct ExtensionsPane: View {
    @Environment(Session.self) private var session
    @Environment(Route.self) private var route
    @Environment(LiveChanges.self) private var live
    @Environment(\.openURL) private var openURL
    @State private var found: [InstalledExtension]?
    @State private var failure: String?

    var body: some View {
        if session.knowsExtensions == false {
            EmptyState("Extensions need a newer Servera", text: "Update this installation in Settings, Updates.")
        } else {
            Loaded(found, failure: failure, rows: 3, retry: load) { list($0) }
                .task {
                    while !Task.isCancelled {
                        await load()
                        await LiveChanges.wait(live, seconds: 15)
                    }
                }
                .readsAgain(load)
        }
    }

    private func list(_ extensions: [InstalledExtension]) -> some View {
        Pane {
            ForEach(extensions) { ext in
                let fine = ext.tone == .success
                // What is not right is said in place of what it does; that it runs, by the green dot alone when there is an update.
                Row(ext.name, lead: Dot(ext.tone, busy: ext.busy), note: !fine ? ext.label : ext.about.isEmpty ? nil : ext.about, value: ext.update != nil ? "Update" : fine ? ext.label : nil) { route.open(extension: ext.id) }
                    .unreviewed(!ext.standing.reviewed)
                    .accessibilityIdentifier("extension-\(ext.name)")
            }
            if extensions.isEmpty { EmptyRow("Nothing installed yet") }
            ActionRow("Add in Dashboard", icon: .plus, mark: extensions.isEmpty ? 20 : 8) { openURL(session.installation.dashboardURL.appending(path: "settings/extensions")) } end: { Leaves() }
        }
    }

    private func load() async {
        do {
            let now = (try await session.client.get("/extensions") as Each<InstalledExtension>).items
            if now != found { found = now }
            for ext in now { route.names(ext) }
            failure = nil
        } catch { if !Task.isCancelled { failure = error.said } }
    }
}

/// Says that a row leads out of the app, into the browser.
struct Leaves: View {
    var body: some View { Icon(.arrowUpRight, size: 16).foregroundStyle(.fgSubtle).padding(.trailing, -4).accessibilityLabel("Opens in the browser") }
}

/// The blue seal or the amber sign.
struct StandingMark: View {
    let reviewed: Bool
    let size: CGFloat
    /// Where no word beside it says the same.
    var says = false
    #if !os(macOS)
    @ScaledMetric(relativeTo: .body) private var scale = 1
    #else
    private let scale = 1.0
    #endif

    var body: some View {
        Group { if reviewed { Seal(size: size * min(scale, 1.4)) } else { Icon(.triangleAlert, size: size).foregroundStyle(.warning) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(reviewed ? "Reviewed by Servera" : "Not reviewed")
            .accessibilityHidden(!says)
            // Beside words it stands at the middle of their first line.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 * scale }
    }
}

/// Whether Servera has read an extension's code, and at a press what that means.
struct StandingLine: View {
    let standing: InstalledExtension.Standing
    /// In a dialog, whose question it is stands before it.
    var name: String?
    @State private var explains = false
    @State private var pointed: Task<Void, Never>?

    var body: some View {
        Button { pointed?.cancel(); explains.toggle() } label: {
            HStack(spacing: 8) {
                StandingMark(reviewed: standing.reviewed, size: 20)
                (Text(name.map { "\($0)  " } ?? "").foregroundStyle(.fg) + Text(standing.reviewed ? standing.words : "Not\u{A0}reviewed").foregroundStyle(standing.reviewed ? (name == nil ? .fg : .fgMuted) : .warning))
                    .type(.body, .medium).multilineTextAlignment(.leading)
                Icon(.info, size: 16).foregroundStyle(standing.reviewed ? .fgSubtle : .warning)
                    .popover(isPresented: $explains, arrowEdge: .top) {
                        StandingWords(standing: standing)
                            .padding(.horizontal, 20).padding(.vertical, 16)
                            .frame(width: 300)
                            .fixedSize(horizontal: false, vertical: true)
                            .presentationCompactAdaptation(.popover)
                    }
            }
            .frame(minHeight: Size.target)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([name, standing.words].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Says what that means")
        .accessibilityIdentifier("standing")
        // Pointed at for a moment, it says it by itself.
        .onHover { over in
            pointed?.cancel()
            pointed = Task {
                guard (try? await Task.sleep(for: .milliseconds(over ? 350 : 150))) != nil else { return }
                explains = over
            }
        }
    }
}

/// What the standing means.
struct StandingWords: View {
    let standing: InstalledExtension.Standing

    var body: some View {
        Group {
            if standing.reviewed {
                Text("We read the code of this version. A new version is reviewed again before you are offered it.")
            } else if standing.from.isEmpty {
                // One in development comes from no address.
                Text("Nobody at Servera has read this code.")
            } else {
                Text("Nobody at Servera has read this code. Install it only if you trust who made it: \(Text(standing.from.breaking).foregroundStyle(.fg).fontWeight(.medium))")
            }
        }
        .type(.body)
        .lineSpacing(3)
        .foregroundStyle(.fgMuted)
        .unhyphenated()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension InstalledExtension.Standing {
    var words: String { reviewed ? "Reviewed by Servera" : "Not reviewed" }
}

/// The blue seal with its white check: lucide's badge, filled.
private struct Seal: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            DSIconShape(icon: .badgeCheck).fill(.change)
            DSIconShape(icon: .badgeCheck).stroke(.change, style: StrokeStyle(lineWidth: size / 12, lineJoin: .round))
            Check().stroke(.white, style: StrokeStyle(lineWidth: size / 10, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private struct Check: Shape {
        func path(in rect: CGRect) -> Path {
            DSSVGPath.parse("m8.5 12.2 2.3 2.3 4.7-4.7").applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
        }
    }
}
