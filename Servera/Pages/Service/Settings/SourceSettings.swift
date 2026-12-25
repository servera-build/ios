import SwiftUI

/// Where the code or the image comes from, and how it becomes a deployment.
struct SourceSettings: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        switch settings["source.type"].string ?? "" {
        case "code": FunctionSource()
        case "repo": BuiltSource { RepositorySource(servers: $0) }
        case "image": ImageSource()
        case "http": RequestSource()
        default: BuiltSource { NoSource(servers: $0) }
        }
    }
}

/// What is built can be built on another server, where one is there for that.
private struct BuiltSource<Content: View>: View {
    @ViewBuilder let content: ([ServerChoice]) -> Content
    @Environment(ServiceSettings.self) private var settings
    @State private var servers: [ServerChoice] = []

    var body: some View {
        content(servers).task {
            while !Task.isCancelled {
                servers = (try? await settings.client.get("/nodes")) ?? servers
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

/// What a source can be changed to, and its end.
enum SourceQuestion: String, Identifiable {
    case repository, image, disconnect
    var id: Self { self }
}

/// Nothing is connected: what can be. Files deployed from someone's computer need nothing more.
private struct NoSource: View {
    let servers: [ServerChoice]
    @Environment(ServiceSettings.self) private var settings
    @State private var asking: SourceQuestion?

    var body: some View {
        let uploaded = !((settings.item.next ?? settings.item.deployment)?.source?.upload ?? "").isEmpty
        Pane {
            if uploaded { SettingRow("Deployed from a computer").anchored("source") } else if !settings.canEdit { SettingRow("Source", value: "None").anchored("source") }
            if settings.canEdit {
                Row("Use a Repository…", lead: GitReposMark()) { asking = .repository }.anchored(uploaded ? "connect" : "source")
                Row("Use an Image…", lead: Image("brand-docker").resizable().scaledToFit().frame(width: 20, height: 20)) { asking = .image }
            }
            if uploaded {
                Advanced(BuildSetting.rows(settings), brings: BuildSetting.brings) { BuildSetting(id: $0, servers: servers) }
            }
        }
        .modifier(SourceDialogs(asking: $asking, name: ""))
    }
}

private struct RepositorySource: View {
    let servers: [ServerChoice]
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        Pane {
            RepositorySetting()
            BranchSetting()
            SwitchSetting("source.autoDeploy")
            if settings["source.autoDeploy"].bool == true {
                SwitchSetting("source.waitForCI", hint: "A push whose checks fail is not deployed.")
            }
            Advanced(BuildSetting.rows(settings) + [("source.watchPaths", settings.isSet("source.watchPaths"))], brings: BuildSetting.brings) { id in
                if id == "source.watchPaths" { WatchPathsSetting() } else { BuildSetting(id: id, servers: servers) }
            }
        }
        // Checks are only waited for where a push deploys.
        .onChange(of: settings.target, initial: true) { _, target in
            if target == "source.waitForCI", settings["source.autoDeploy"].bool != true { settings.show("source.autoDeploy") }
        }
    }
}

private struct RepositorySetting: View {
    @Environment(ServiceSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @State private var picking = false
    @State private var asking: SourceQuestion?
    @State private var problem: String?

    var body: some View {
        let repo = SvcRepo.name(settings["source.repo"].string), label = SvcRepo.label(repo)
        Group {
            if settings.canEdit {
                SettingRow("Repository", waiting: settings.waiting("source.repo"), problem: problem, stacks: true) {
                    HStack(spacing: 0) {
                        Button { picking = true } label: {
                            FieldFace(arrow: false) {
                                GitMark(repo: repo)
                                Text(label).type(.body).foregroundStyle(.fg).lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.trailing, 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Repository").accessibilityValue(label)
                    }
                    .background(.field, in: .rect(cornerRadius: Corner.control, style: .continuous))
                    .overlay(alignment: .trailing) {
                        Menu {
                            if let url = SvcRepo.url(repo) {
                                Button(GitMark.provider(of: repo).flatMap { GitMark.names[$0] }.map { "Open on \($0)" } ?? "Open Repository") { openURL(url) }
                            }
                            Button("Use an Image Instead…") { asking = .image }
                            Divider()
                            Button("Disconnect…", role: .destructive) { asking = .disconnect }
                        } label: { FieldEnd(icon: .ellipsis) }
                            .menuIndicator(.hidden).menuStyle(.button).toggleStyle(.automatic).buttonStyle(QuietRound()).fixedSize()
                            .padding(.trailing, 4)
                            .accessibilityLabel("More about the repository")
                    }
                }
            } else {
                RepositoryValue(repo: repo, text: label)
            }
        }
        .anchored("source.repo")
        .dialog(isPresented: $picking) {
            RepositoryDialog(value: repo) { chosen, branch in
                // A new repository builds its own default branch until another is picked.
                Task {
                    do {
                        try await settings.save { $0["source.repo"] = .text(chosen); $0["source.branch"] = .text(branch ?? "") }
                        problem = nil
                    } catch { problem = error.said }
                }
            }
        }
        .modifier(SourceDialogs(asking: $asking, name: label))
    }
}

/// A repository that is only shown.
private struct RepositoryValue: View {
    let repo: String
    let text: String
    var hint: String?
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        SettingRow("Repository", hint: hint, waiting: settings.waiting("source.repo")) {
            HStack(spacing: 8) {
                GitMark(repo: repo, size: 16)
                Text(text).type(.body).foregroundStyle(.fgMuted).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

private struct BranchSetting: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var problem: String?

    var body: some View { row.anchored("source.branch") }

    @ViewBuilder
    private var row: some View {
        let branch = settings["source.branch"].string ?? ""
        if settings.canEdit {
            SettingRow("Branch", waiting: settings.waiting("source.branch"), problem: problem, stacks: true) {
                BranchField(repo: SvcRepo.name(settings["source.repo"].string), value: branch) { next in
                    Task {
                        do { try await settings.save("source.branch", .text(next)); problem = nil } catch { problem = error.said }
                    }
                }
            }
        } else {
            SettingRow("Branch", waiting: settings.waiting("source.branch"), value: branch.isEmpty ? "Default branch" : branch, mono: !branch.isEmpty)
        }
    }
}

/// What it is built from and how: one row, or a choice with the one or two things that way of
/// building can be told.
private struct BuildSetting: View {
    let id: String
    let servers: [ServerChoice]
    @Environment(ServiceSettings.self) private var settings

    @MainActor
    static func rows(_ settings: ServiceSettings) -> [(id: String, set: Bool)] {
        [("source.rootDir", settings.isSet("source.rootDir")),
         ("build.builder", SettingRules.build.contains { settings.isSet($0) })]
    }

    static let brings = ["build.buildServer": "build.builder"]

    private static let builders = [
        SettingChoice(id: "automatic", label: "Automatic", hint: "The Dockerfile if there is one, otherwise Railpack."),
        SettingChoice(id: "railpack", label: "Railpack", hint: "Finds out the language and builds without a Dockerfile."),
        SettingChoice(id: "dockerfile", label: "Dockerfile", hint: "Builds the Dockerfile with BuildKit."),
        SettingChoice(id: "static", label: "Static files", hint: "Serves a folder of HTML, CSS and JavaScript as it is."),
    ]

    var body: some View {
        if id == "source.rootDir" {
            RootDirectorySetting()
        } else {
            let builder = settings["build.builder"].string ?? "automatic"
            BuilderRow(value: builder.isEmpty ? "automatic" : builder, options: Self.builders)
            switch builder {
            case "static":
                TextSetting("build.staticDir", hint: "From the root directory. Left empty, it is public if there is one, else the root directory itself.",
                            prompt: "Automatic", check: SettingCheck.staticFolder, mono: true)
                SwitchSetting("build.spaFallback", hint: "A path without a file is answered with index.html, so an app that has its own routes loads on any of them.")
            case "dockerfile":
                TextSetting("build.dockerfilePath", hint: "From the root directory.", prompt: "Dockerfile", check: SettingCheck.inside, mono: true)
            default:
                TextSetting("build.buildCommand", hint: "Used in place of the command Railpack finds.", prompt: "Automatic", mono: true, long: true)
            }
            if SettingRules.offersBuildServer(settings.config ?? .null, servers, added: settings.project.addsBuildServers) {
                SwitchSetting("build.buildServer", hint: "Its image is then copied to the server it runs on.")
            }
        }
    }
}

private struct BuilderRow: View {
    let value: String
    let options: [SettingChoice]
    @Environment(ServiceSettings.self) private var settings
    @State private var problem: String?

    var body: some View {
        ChoiceRow(title: "Builder", waiting: settings.waiting("build.builder"), problem: problem, value: value, options: options) { next in
            Task {
                do { try await settings.save("build.builder", .text(next == "automatic" ? "" : next)); problem = nil } catch { problem = error.said }
            }
        }
        .anchored("build.builder")
    }
}

private struct RootDirectorySetting: View {
    @Environment(ServiceSettings.self) private var settings
    @State private var tree = RepositoryTree()

    /// The one it has is no choice.
    private var folders: [String] {
        let now = settings["source.rootDir"].string
        return tree.folders(under: now).filter { RepositoryTree.root($0) != RepositoryTree.root(now) }
    }

    var body: some View {
        TextSetting("source.rootDir", hint: "The folder it is built from, for a repository with several apps.", prompt: "/", check: SettingCheck.inside, mono: true,
                    offers: folders, offersNote: tree.note)
            .task(id: "\(settings["source.repo"].string ?? "")@\(settings["source.branch"].string ?? "")") { tree = await RepositoryTree.read(settings) }
    }
}

// MARK: - A function

/// A function's source (ADR 0067): what runs it and when. Its files are in Code, or in a repository.
private struct FunctionSource: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        Pane {
            RuntimeSetting()
            RunsSetting()
            if let repo = settings["source.repo"].string, !repo.isEmpty {
                let from = [SvcRepo.label(repo), settings["source.rootDir"].string, settings["source.branch"].string].compactMap { $0 }.filter { !$0.isEmpty }
                RepositoryValue(repo: repo, text: from.joined(separator: " · "), hint: "Its files are changed there: a push deploys them.")
            }
        }
    }
}

private struct RuntimeSetting: View {
    private struct Runtime: Decodable, Sendable { let key: String; let name: String; let version: String }

    @Environment(ServiceSettings.self) private var settings
    @State private var runtimes: [Runtime] = []
    @State private var problem: String?

    var body: some View {
        let key = settings["source.runtime"].string ?? "", version = settings["source.runtimeVersion"].string ?? ""
        let runtime = runtimes.first { $0.key == key }
        SettingRow("Runtime", waiting: settings.waiting("source.runtimeVersion"), problem: problem, value: "\(runtime?.name ?? key.capitalized) \(own(version))") {
            if settings.canEdit, let runtime, !version.isEmpty, runtime.version != version {
                WorkButton("Use \(own(runtime.version))", .secondary, .small) {
                    do { try await settings.save("source.runtimeVersion", .string(runtime.version)); problem = nil } catch { problem = error.said }
                }
            }
        }
        .anchored("source.runtimeVersion")
        .task { runtimes = (try? await settings.client.get("/functions/runtimes")) ?? [] }
    }

    /// "1.3.0" of "1.3.0-2": the runtime's own version, without the number of Servera's build of it.
    private func own(_ version: String) -> String { version.replacing(/-\d+$/, with: "") }
}

private struct RunsSetting: View {
    @Environment(ServiceSettings.self) private var settings

    var body: some View {
        if settings.isSet("deploy.cronSchedule") {
            SettingRow("Runs", value: "On a schedule", action: { settings.show("deploy.cronSchedule") })
        } else {
            SavedChoiceRow(path: "source.mode", title: "Runs", value: settings["source.mode"].string ?? "http", options: [
                SettingChoice(id: "http", label: "On requests", hint: "Answers HTTP requests."),
                SettingChoice(id: "worker", label: "Always", hint: "Starts once and keeps running, as a worker."),
            ])
        }
    }
}
