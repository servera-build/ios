import SwiftUI

/// All of one line, beside the list it stands in: a pane at a laptop's distance, the whole place where
/// both have no room, a sheet on a phone.
struct LogDetailFrame<Actions: View, Content: View>: View {
    let title: String
    /// It stands beside the list, not over it.
    let beside: Bool
    let close: () -> Void
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content
    @Environment(\.isWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                if wide, !beside { IconButton(.chevronLeft, "Back", action: close).padding(.leading, -10).padding(.trailing, 4) }
                Text(title).type(.body, .semibold).monospacedDigit().foregroundStyle(.fg).lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                actions
                if beside || !wide { IconButton(.x, "Close", action: close) }
            }
            .padding(.leading, beside || !wide ? 20 : 32)
            .padding(.trailing, beside || !wide ? 10 : 24)
            .frame(height: 56)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .padding(.horizontal, beside || !wide ? 20 : 32)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("log-detail")
    }
}

/// What was written, in full.
struct LogMessage: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).type(.caption, mono: true).lineSpacing(3).foregroundStyle(.fg).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something known about the line. Pressing it offers what can be done with it: copy it, or look for
/// others that have the same.
struct LogFact: View {
    let name: String
    let value: String
    var mono = false
    /// The search that finds others like it; a - before it leaves them out.
    var filter: String?
    var narrow: ((String) -> Void)?
    var more: (label: String, act: () -> Void)?
    @State private var hovered = false
    @Environment(\.isWide) private var wide
    @Environment(\.dynamicTypeSize) private var typeSize

    /// On a phone a stack or a query has the whole width, under its name.
    private var tall: Bool { typeSize.isAccessibilitySize || !wide && (value.contains("\n") || value.count > 60) }

    var body: some View {
        Menu {
            if let more { Button(more.label, action: more.act) }
            if let filter, let narrow {
                Button("Show Only These") { narrow(filter) }
                Button("Leave These Out") { narrow("-" + filter) }
            }
            Button("Copy") { Clipboard.copy(value) }
        } label: {
            let layout = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(name).foregroundStyle(.fgMuted).frame(width: tall ? nil : 112, alignment: .leading)
                Text(value).foregroundStyle(.fg).frame(maxWidth: .infinity, alignment: .leading)
            }
            .type(.caption, mono: mono)
            .lineSpacing(3)
            .multilineTextAlignment(.leading)
            .padding(.vertical, Size.target > 40 ? 7 : 4)
            .padding(.horizontal, 10)
            .background { if hovered { RoundedRectangle(cornerRadius: Corner.xs, style: .continuous).fill(.surface2) } }
            .contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button).toggleStyle(.automatic)
        .buttonStyle(.plain)
        .padding(.horizontal, -10)
        .onHover { hovered = $0 }
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}

/// The lines of the same time, short: each leads to its own detail.
struct LogAround<Action: View>: View {
    let title: String
    let lines: [LogView.Line]
    var current: Int?
    let open: (Int) -> Void
    @ViewBuilder var action: Action

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).type(.body, .semibold).foregroundStyle(.fg).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                action
            }
            .frame(minHeight: 32)
            ForEach(lines) { line in Around(line: line, isCurrent: line.id == current) { open(line.id) } }
        }
        .padding(.top, 8)
    }

    private struct Around: View {
        let line: LogView.Line
        let isCurrent: Bool
        let open: () -> Void
        @State private var hovered = false

        var body: some View {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(LogClock.text(line.at)).foregroundStyle(.fgSubtle)
                    (Text(line.text).foregroundStyle(isCurrent ? .fg : .fgMuted) + Text(line.fields.map { "  \($0.name)=\($0.value)" }.joined()).foregroundStyle(.fgSubtle))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .type(.caption, mono: true)
                .padding(.horizontal, 10)
                .frame(minHeight: Size.target > 40 ? 34 : 24)
                .background { if isCurrent || hovered { RoundedRectangle(cornerRadius: Corner.xs, style: .continuous).fill(.surface2) } }
                .overlay(alignment: .leading) { if line.fails { Rectangle().fill(.danger).frame(width: 3).padding(.vertical, 2) } }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -10)
            .onHover { hovered = $0 }
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
        }
    }
}

/// One message: what it says, its fields, where it was written, and what came around it.
struct LineDetail: View {
    let project: ProjectModel
    let source: LogSource
    let id: Int
    /// The message this line is part of, as far as the list has it.
    let listed: [LogRecord]
    /// Something here runs more than once.
    let replicas: Bool
    let beside: Bool
    /// Shows the lines around it: the list beside does not.
    let around: Bool
    let open: (Int) -> Void
    let narrow: (String) -> Void
    /// Shows every line of that time in the list.
    let all: (() -> Void)?
    let close: () -> Void
    @State private var near: [LogRecord] = []
    /// The same lines as they are read.
    @State private var read: [LogView.Line] = []
    @State private var gone = false
    @State private var failure: String?
    @State private var turn = 0
    @State private var deployments: [Deployment] = []
    @Environment(Route.self) private var route

    /// How many of its service's messages are shown before and after it, and the lines read to find them.
    private static let each = 5, reads = 50

    private var message: [LogRecord] {
        // Among the lines of its service alone it is whole; the list may have lines of others in between.
        let alone = read.firstIndex { $0.id == id }.map { Array(near[read.message(at: $0)]) } ?? []
        let found = alone.count > listed.count ? alone : listed
        return source.service != nil && found.first?.service != source.service ? [] : found
    }

    private static func text(_ message: [LogRecord]) -> String {
        var text = message.map { LogText.plain($0.message) }.joined(separator: "\n")
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return text
    }

    var body: some View {
        let message = message, line = message.first, text = Self.text(message)
        LogDetailFrame(title: line.map { LogText.exact($0.at) } ?? (gone ? "No longer kept" : ""), beside: beside, close: close) {
            if let line {
                CopyButton(text)
                Menu {
                    if let link { Button("Copy Link") { Clipboard.copy(link) } }
                    Button("Copy as JSON") { Clipboard.copy(line.json(text, project: project.id, environment: project.environmentID).printed()) }
                } label: { Icon(.ellipsis).foregroundStyle(.fgMuted).frame(width: Size.target, height: Size.target).contentShape(.circle) }
                    .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(QuietRound()).fixedSize().accessibilityLabel("More")
            }
        } content: {
            if let line { content(line, text, message.count) } else if let failure, !gone {
                PageError(failure) { turn += 1 }
            } else if !gone {
                VStack(alignment: .leading, spacing: 12) {
                    Skeleton()
                    Skeleton(width: 220)
                    Skeleton(width: 160).padding(.top, 12)
                    Skeleton(width: 120)
                }
                .accessibilityElement().accessibilityLabel("Loading")
            }
        }
        // Each line begins at its top; what is known of its neighbours and deployment stays.
        .id(id)
        .task(id: [id, turn]) { await look() }
        .task(id: line?.deployment) {
            guard let service = line?.service, let deployment = line?.deployment, !deployment.isEmpty,
                  !deployments.contains(where: { $0.id.uuidString.lowercased() == deployment.lowercased() }) else { return }
            deployments = (try? await project.client.get("/services/\(service.uuidString.lowercased())/deployments", query: project.query)) ?? []
        }
    }

    @ViewBuilder
    private func content(_ line: LogRecord, _ plain: String, _ count: Int) -> some View {
        if count > 1 || !line.line.text.isEmpty { LogMessage(plain.hasPrefix(" ") && !plain.hasPrefix("  ") ? String(plain.dropFirst()) : plain) }
        let facts = line.facts
        if !facts.isEmpty {
            VStack(spacing: 0) {
                ForEach(facts) { fact in
                    LogFact(name: fact.name, value: fact.value, mono: true, filter: fact.asked ? LogQuery.filter(fact.name, fact.value) : nil, narrow: narrow)
                }
            }
        }
        VStack(spacing: 0) {
            if source.service == nil { LogFact(name: "Service", value: line.serviceName, filter: LogQuery.filter("service", line.serviceName), narrow: narrow) }
            LogFact(name: "Level", value: ["error": "Error", "warn": "Warning", "info": "Info", "debug": "Debug"][line.level] ?? line.level, filter: "@level:\(line.level)", narrow: narrow)
            if !line.deployment.isEmpty { deployment(line) }
            if replicas, !line.replica.isEmpty {
                LogFact(name: "Replica", value: LogRecord.name(replica: line.replica), filter: LogQuery.filter("replica", line.replica), narrow: narrow)
            }
            if line.stream != "stdout" { LogFact(name: "Stream", value: line.stream, filter: "@stream:\(line.stream)", narrow: narrow) }
        }
        let firsts = around ? read.firsts : []
        // The line it is reached by may be any of the message's.
        if firsts.count > 1, let here = firsts.lastIndex(where: { f in read.firstIndex { $0.id == f.id }! <= read.firstIndex { $0.id == id } ?? -1 }) {
            LogAround(title: "Before and After", lines: Array(firsts[max(0, here - Self.each)..<min(firsts.count, here + Self.each + 1)]), current: firsts[here].id, open: open) {
                if let all { Button("Show All", action: all).buttonStyle(.plain).type(.caption, .medium).foregroundStyle(.fgMuted) }
            }
        }
    }

    /// The deployment that wrote it, by what it brought.
    private func deployment(_ line: LogRecord) -> some View {
        let found = deployments.first { $0.id.uuidString.lowercased() == line.deployment.lowercased() }
        return LogFact(name: "Deployment", value: found?.title ?? String(line.deployment.prefix(8)), filter: "@deployment:\(line.deployment)", narrow: narrow,
                       more: found.flatMap { found in line.service.map { service in ("Open Deployment", {
                           close()
                           route.go { p in
                               if p.service != service { p.leaveService(); p.service = service }
                               p.servicePlace = .deployments
                               p.deployment = found.id
                           }
                       }) } })
    }

    private var link: String? {
        var url = URLComponents(url: project.installation.dashboardURL, resolvingAgainstBaseURL: false)
        let id = project.id.uuidString.lowercased()
        url?.path = source.service == nil ? "/projects/\(id)/logs" : "/projects/\(id)"
        url?.queryItems = (project.environmentID.map { [URLQueryItem(name: "env", value: $0.uuidString.lowercased())] } ?? [])
            + (source.service.map { [URLQueryItem(name: "service", value: $0.uuidString.lowercased()), URLQueryItem(name: "tab", value: "logs")] } ?? [])
            + [URLQueryItem(name: "log", value: String(self.id))]
        return url?.string
    }

    private func look() async {
        guard around || listed.isEmpty else { near = []; read = []; return }
        while !Task.isCancelled {
            do {
                let lines = try await source.around(id, Self.reads)
                gone = lines == nil && listed.isEmpty
                near = lines ?? []
                read = near.map(\.line)
                failure = nil
                guard let lines, let at = lines.firstIndex(where: { $0.id == id }), lines.count - at <= Self.each else { return }
            } catch {
                if Task.isCancelled { return }
                if near.isEmpty { failure = error.localizedDescription }
                return
            }
            // Of the newest line more is still to come.
            try? await Task.sleep(for: .seconds(4))
        }
    }
}
