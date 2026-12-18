import SwiftUI

/// Common schedules, offered wherever a cron schedule is set (lib/cron.ts). Schedules are in UTC.
let projCronPresets: [(String, String)] = [
    ("Every 15 minutes", "*/15 * * * *"), ("Hourly", "0 * * * *"), ("Daily at 03:00", "0 3 * * *"), ("Weekly", "0 3 * * 1"),
]

/// A new app from a repository or an image, or a cron job that runs either (CommandPalette.tsx,
/// SourceForm): created and deployed to the environment in view.
struct ProjSourceForm: View {
    enum Mode: Hashable { case repo, image }

    let context: ProjectContext
    let canvas: ProjCanvas?
    let cron: Bool
    let created: (ProjCreated, String?) -> Void
    @State var mode: Mode
    @Environment(Session.self) private var session
    @State private var name = ""
    @State private var repo = ""
    @State private var branch = ""
    @State private var rootDir = ""
    @State private var image = ""
    @State private var schedule = projCronPresets[2].1
    @State private var busy = false
    @State private var failure: String?

    private var valid: Bool {
        (mode == .repo ? !repo.trimmingCharacters(in: .whitespaces).isEmpty : !image.trimmingCharacters(in: .whitespaces).isEmpty)
            && (!cron || !schedule.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private var title: String { cron ? "A cron job" : mode == .repo ? "Deploy a Git repository" : "Deploy a Docker image" }

    var body: some View {
        ProjFormSheet(title: title, action: cron ? "Create Cron Job" : "Create and Deploy", enabled: valid, busy: busy,
                      failure: failure, run: submit) {
            if cron {
                ProjSegments(label: "Runs", selection: $mode, options: [(.repo, "Repository"), (.image, "Image")])
            }
            if mode == .repo {
                ProjRepoField(client: context.client, workspace: session.workspace?.id, repo: $repo,
                              picked: { branch = $0 ?? "" }, openAtOnce: !cron)
                ProjBranchField(client: context.client, workspace: session.workspace?.id, repo: repo, branch: $branch)
                ProjField(label: "Root directory", hint: "For monorepos.", text: $rootDir, placeholder: "/")
            } else {
                ProjField(label: "Image", hint: "Any public image reference, e.g. nginx:1.27 or ghcr.io/owner/app:latest.",
                          text: $image, placeholder: "traefik/whoami:latest")
            }
            if cron {
                VStack(alignment: .leading, spacing: 8) {
                    ProjField(label: "Schedule", text: $schedule, mono: true)
                    ProjChips {
                        ForEach(projCronPresets, id: \.1) { label, expr in
                            ProjChip(title: label, on: schedule == expr) { schedule = expr }
                        }
                    }
                    Text("Cron syntax, in UTC. Each run starts the service, which stops when its command ends.")
                        .font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                }
            }
            ProjField(label: "Service name", hint: "Optional. Derived from the repository or image if empty.", text: $name)
            Label(cron ? "Runs on its schedule; Run Now in its panel starts one at once." : "Deploys to the current environment right away.",
                  systemImage: cron ? "clock" : "paperplane")
                .font(.ui.caption)
                .foregroundStyle(Theme.fgSubtle)
        }
    }

    private func submit() {
        guard valid else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let source: ProjCreateService.Source = mode == .repo
            ? .init(type: "repo", repo: repo.trimmingCharacters(in: .whitespaces), branch: branch.isEmpty ? nil : branch,
                    rootDir: rootDir.trimmingCharacters(in: .whitespaces).isEmpty ? nil : rootDir.trimmingCharacters(in: .whitespaces),
                    autoDeploy: true)
            : .init(type: "image", image: image.trimmingCharacters(in: .whitespaces), autoDeploy: false)
        let input = ProjCreateService(name: trimmed.isEmpty ? nil : String(trimmed.prefix(64)), source: source)
        Task {
            busy = true
            defer { busy = false }
            do {
                let result = try await ProjCreator(context: context, canvas: canvas)
                    .create(input, deploy: true, schedule: cron ? schedule.trimmingCharacters(in: .whitespaces) : nil)
                created(result.0, result.1)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// A new function (NewFunctionForm.tsx, ADR 0067): its runtime and what it starts as, made from the
/// runtime's starter files or a folder of a repository, and deployed at once; its Code tab opens next.
struct ProjFunctionForm: View {
    let context: ProjectContext
    let canvas: ProjCanvas?
    let created: (ProjCreated, String?) -> Void
    @Environment(Session.self) private var session
    @State private var runtimes: Loadable<[ProjRuntime]> = .loading
    @State private var runtime = "bun"
    @State private var starter = "http"
    @State private var name = ""
    @State private var from = "here"
    @State private var repo = ""
    @State private var branch = ""
    @State private var folder = ""
    @State private var busy = false
    @State private var failure: String?

    /// What each runtime is, in a line: its language and where its packages come from.
    private static let text = [
        "bun": "TypeScript, packages by import", "node": "TypeScript, package.json", "python": "Python, requirements.txt",
        "deno": "TypeScript, npm: and jsr: imports", "go": "Handle(w, r), go.mod", "php": "index.php, composer.json",
    ]

    private var chosen: ProjRuntime? { runtimes.value?.first { $0.key == runtime } }
    private var ready: Bool { chosen != nil && (from == "here" || !repo.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        ProjFormSheet(title: "A function", action: "Create and Deploy", enabled: ready, busy: busy, failure: failure, run: submit) {
            LoadableView(state: runtimes, skeletonRows: 2, retry: load) { list in
                VStack(alignment: .leading, spacing: 22) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                        ForEach(list) { r in choice(r) }
                    }
                    ProjSegments(label: "Files", selection: $from, options: [("here", "Written here"), ("repo", "From a repository")])
                    if from == "repo" {
                        VStack(alignment: .leading, spacing: 6) {
                            ProjRepoField(client: context.client, workspace: session.workspace?.id, repo: $repo, picked: { branch = $0 ?? "" })
                            Text("Each push to its branch deploys the folder again.").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
                        }
                        ProjField(label: "Folder", text: $folder, placeholder: "functions/hello", mono: true)
                    } else {
                        ProjSegments(label: "Starts as", selection: $starter, options: (chosen?.starters ?? []).map { ($0.key, $0.name) })
                    }
                }
            }
            ProjField(label: "Service name", hint: "Optional.", text: $name, placeholder: "function")
            Label(from == "here" && starter == "cron" ? "Runs every hour; change it in Settings." : "Deploys to the current environment right away.",
                  systemImage: from == "here" && starter == "cron" ? "clock" : "paperplane")
                .font(.ui.caption)
                .foregroundStyle(Theme.fgSubtle)
        }
        .task { await load() }
    }

    private func choice(_ r: ProjRuntime) -> some View {
        let on = r.key == runtime
        let version = r.version.replacingOccurrences(of: #"-\d+$"#, with: "", options: .regularExpression)
        return Button { runtime = r.key } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(r.name) \(version)").font(.ui.subheadline.weight(.semibold)).foregroundStyle(Theme.fg)
                    Spacer(minLength: 4)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Theme.fg : Theme.fgSubtle)
                }
                Text(Self.text[r.key] ?? "").font(.ui.caption).foregroundStyle(Theme.fgMuted).lineLimit(2, reservesSpace: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? Theme.surface2 : Theme.surface2.opacity(0.4), in: .rect(cornerRadius: Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.card).strokeBorder(on ? Theme.fg : Theme.border, lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: on)
    }

    private func load() async {
        do {
            runtimes = .loaded(try await context.client.get("/functions/runtimes"))
        } catch {
            runtimes = .failed(error.localizedDescription)
        }
    }

    private func submit() {
        guard let rt = chosen, ready else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var input = ProjCreateService(name: trimmed.isEmpty ? nil : String(trimmed.prefix(64)))
        if from == "repo" {
            let dir = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            input.source = .init(type: "code", repo: repo.trimmingCharacters(in: .whitespaces), branch: branch.isEmpty ? nil : branch,
                                 rootDir: dir.isEmpty ? nil : dir, runtime: rt.key, autoDeploy: true)
        } else {
            input.source = .init(type: "code", runtime: rt.key, autoDeploy: false)
            input.starter = starter
        }
        Task {
            busy = true
            defer { busy = false }
            do {
                let result = try await ProjCreator(context: context, canvas: canvas).create(input, deploy: true)
                created(result.0, result.1)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
