import SwiftUI

/// Build: how a repository becomes an image (Railpack, a Dockerfile, or static files as they are).
struct SvcBuildSettings: View {
    @Binding var draft: JSONValue

    private static let builders: [(value: String, label: String, detail: String)] = [
        ("", "Automatic", "The Dockerfile if the repository has one, otherwise Railpack."),
        ("railpack", "Railpack", "Detects the language and builds without a Dockerfile."),
        ("dockerfile", "Dockerfile", "Builds the Dockerfile with BuildKit."),
        ("static", "Static", "Serves a folder of HTML, CSS and JS as it is, with no build step."),
    ]

    var body: some View {
        let builder = draft["build.builder"].string ?? ""
        SvcSetting("Builder", keywords: "railpack dockerfile buildkit nixpacks") {
            SvcChoiceList(selection: Binding(get: { builder }, set: { draft["build.builder"] = .text($0) }), options: Self.builders)
        }
        switch builder {
        case "static":
            SvcSetting("Directory to serve", detail: "Relative to the root directory.", keywords: "static public dist root folder") {
                SvcTextField(placeholder: "public", text: $draft.text("build.staticDir"), mono: true)
            }
            SvcToggleSetting("Single-page app", detail: "Paths with no file get index.html, so client-side routes load on refresh.",
                             keywords: "spa fallback index.html router", isOn: $draft.flag("build.spaFallback"))
        case "dockerfile":
            SvcSetting("Dockerfile path", detail: "Relative to the root directory.", keywords: "dockerfile") {
                SvcTextField(placeholder: "Dockerfile", text: $draft.text("build.dockerfilePath"), mono: true)
            }
        default:
            SvcOptionalSetting(title: "Build command", detail: "Replaces the command Railpack detects.", keywords: "npm run build compile",
                               addLabel: "Build Command", hasValue: !(draft["build.buildCommand"].string ?? "").isEmpty,
                               onClear: { draft["build.buildCommand"] = .null }) {
                SvcTextField(placeholder: "npm run build", text: $draft.text("build.buildCommand"), mono: true)
            }
        }
    }
}

/// Deploy: how the service starts, when it takes traffic, how it restarts, and how deployments hand over.
struct SvcDeploySettings: View {
    @Binding var draft: JSONValue
    let isDatabase: Bool

    private static let restart: [(value: String, label: String, detail: String)] = [
        ("on-failure", "On failure", "Restart when it exits with an error."),
        ("always", "Always", "Restart whenever it stops."),
        ("never", "Never", "Leave it stopped."),
    ]

    var body: some View {
        let policy = draft["deploy.restartPolicy"].string.flatMap { $0.isEmpty ? nil : $0 } ?? "on-failure"
        SvcOptionalSetting(title: "Start command", detail: "Replaces the image's own command.", keywords: "run cmd entrypoint",
                           addLabel: "Start Command", hasValue: !(draft["deploy.startCommand"].string ?? "").isEmpty,
                           onClear: { draft["deploy.startCommand"] = .null }) {
            SvcTextField(placeholder: "node server.js", text: $draft.text("deploy.startCommand"), mono: true)
        }
        #if os(macOS)
        if !isDatabase {
            SvcOptionalSetting(title: "User", detail: "Replaces the image's own user: a name or UID, with an optional :group.",
                               keywords: "uid gid run as user group", addLabel: "User",
                               hasValue: !(draft["deploy.user"].string ?? "").isEmpty,
                               onClear: { draft["deploy.user"] = .null }) {
                SvcTextField(placeholder: "1000:1000", text: $draft.text("deploy.user"), mono: true)
            }
            SvcOptionalSetting(title: "Working directory", detail: "Replaces the image's own directory the command starts in.",
                               keywords: "workdir cwd working_dir directory", addLabel: "Working Directory",
                               hasValue: !(draft["deploy.workingDir"].string ?? "").isEmpty,
                               onClear: { draft["deploy.workingDir"] = .null }) {
                SvcTextField(placeholder: "/app", text: $draft.text("deploy.workingDir"), mono: true)
            }
            SvcOptionalSetting(title: "Shared memory",
                               detail: "The size of /dev/shm, for browsers and others that share memory between processes. Default 64 MB.",
                               keywords: "shm_size shm dev/shm chrome chromium playwright puppeteer", addLabel: "Shared Memory",
                               hasValue: (draft["deploy.shmSizeMB"].int ?? 0) > 0,
                               onClear: { draft["deploy.shmSizeMB"] = .null }) {
                HStack(spacing: 8) {
                    SvcTextField(placeholder: "1024", text: $draft.integer("deploy.shmSizeMB")).frame(width: 96)
                    Text("MB").ds(DS.Text.body).foregroundStyle(DS.fgMuted)
                }
            }
        }
        #endif
        if !isDatabase {
            SvcOptionalSetting(title: "Pre-deploy command", detail: "Runs once before the new version starts, e.g. migrations.",
                               keywords: "migrate migration release", addLabel: "Pre-deploy Command",
                               hasValue: !(draft["deploy.preDeployCommand"].string ?? "").isEmpty,
                               onClear: { draft["deploy.preDeployCommand"] = .null }) {
                SvcTextField(placeholder: "npm run migrate", text: $draft.text("deploy.preDeployCommand"), mono: true)
            }
            SvcHealthcheck(draft: $draft)
            SvcOptionalSetting(title: "Cron schedule", detail: "Run on a schedule instead of staying up.", keywords: "cron job schedule periodic",
                               addLabel: "Schedule", hasValue: !(draft["deploy.cronSchedule"].string ?? "").isEmpty,
                               onClear: { draft["deploy.cronSchedule"] = .null }) {
                VStack(alignment: .leading, spacing: 10) {
                    SvcTextField(placeholder: "*/15 * * * *", text: $draft.text("deploy.cronSchedule"), mono: true)
                        .accessibilityLabel("Cron schedule")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(svcCronPresets, id: \.1) { label, expr in
                                SvcPill(title: label, on: draft["deploy.cronSchedule"].string == expr) { draft["deploy.cronSchedule"] = .string(expr) }
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
            }
        }
        SvcSetting("Restart policy", detail: "What happens when the process exits, or stops answering with Keep Checking on.", keywords: "crash restart") {
            SvcChoiceList(selection: Binding(get: { policy }, set: { draft["deploy.restartPolicy"] = .string($0) }), options: Self.restart)
            if policy == "on-failure" {
                HStack(spacing: 8) {
                    Text("Give up after").foregroundStyle(Theme.fgMuted)
                    Spacer()
                    SvcTextField(placeholder: "10", text: $draft.integer("deploy.maxRestarts"), keyboard: .numberPad).frame(width: 80)
                    Text("restarts").foregroundStyle(Theme.fgMuted)
                }
                .font(.ui.subheadline)
                .padding(.horizontal, 4)
            }
        }
        if !isDatabase {
            SvcSetting("Overlap", detail: "Seconds the previous deployment keeps running once the new one is live and has the traffic.",
                       keywords: "teardown overlap zero downtime") {
                seconds(placeholder: String(draft["deploy.drainSeconds"].int ?? 10), path: "deploy.overlapSeconds", label: "Overlap in seconds")
            }
            SvcSetting("Draining", detail: "Seconds a stopping replica has to finish its work, between SIGTERM and SIGKILL.",
                       keywords: "teardown drain draining sigterm graceful shutdown") {
                seconds(placeholder: "10", path: "deploy.drainSeconds", label: "Draining in seconds")
            }
        }
    }

    private func seconds(placeholder: String, path: String, label: String) -> some View {
        HStack(spacing: 8) {
            SvcTextField(placeholder: placeholder, text: $draft.integer(path), keyboard: .numberPad)
                .frame(width: 100)
                .accessibilityLabel(label)
            Text("seconds").font(.ui.subheadline).foregroundStyle(Theme.fgMuted)
        }
    }
}

/// The health check: an HTTP path or a command decides when a new deployment takes traffic, and,
/// with Keep Checking on, keeps being asked afterwards (ADR 0052).
private struct SvcHealthcheck: View {
    @Binding var draft: JSONValue
    @State private var enabled = false
    @State private var kind = "path"
    @State private var started = false

    var body: some View {
        let hasPath = !(draft["deploy.healthcheckPath"].string ?? "").isEmpty
        let hasCommand = !(draft["deploy.healthcheckCommand"].string ?? "").isEmpty
        let on = hasPath || hasCommand
        let liveness = draft["deploy.liveness"] == .bool(true)
        let policy = draft["deploy.restartPolicy"].string ?? "on-failure"
        SvcToggleSetting(title: "Healthcheck",
                         detail: kind == "command" && on ? "Take traffic only when this command exits 0." : "Take traffic only when this path answers 2xx.",
                         keywords: "health ready liveness zero downtime timeout command keep checking unresponsive",
                         isOn: Binding(get: { enabled }, set: toggle)) {
            #if os(macOS)
            DSSegmented(selection: Binding(get: { kind }, set: pick), options: [("path", "HTTP Path"), ("command", "Command")])
                .fixedSize()
            #else
            Picker("Check with", selection: Binding(get: { kind }, set: pick)) {
                Text("HTTP Path").tag("path")
                Text("Command").tag("command")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            #endif
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    // As SvcLabeledField labels the timeout beside it, so the two fields line up.
                    Text(kind == "path" ? "Path" : "Command, run in the container").ds(DS.Text.caption, .medium).foregroundStyle(DS.fgMuted).lineLimit(1)
                    #else
                    Text(kind == "path" ? "Path" : "Command, run in the container").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                    #endif
                    if kind == "path" {
                        SvcTextField(placeholder: "/health", text: Binding(get: { draft["deploy.healthcheckPath"].string ?? "" },
                                                                         set: { draft["deploy.healthcheckPath"] = .string($0.isEmpty ? "/" : $0) }), mono: true)
                    } else {
                        SvcTextField(placeholder: "curl -fsS localhost:3000/health", text: $draft.text("deploy.healthcheckCommand"), mono: true)
                    }
                }
                SvcLabeledField(label: "Timeout (seconds)", text: $draft.integer("deploy.healthcheckTimeout"), placeholder: "300")
                    .frame(width: 120)
            }
            Divider().overlay(Theme.border)
            #if os(macOS)
            // The dashboard's row: what it does on the left, its switch on the right.
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep checking").ds(DS.Text.body, .medium).foregroundStyle(DS.fg)
                    Text(livenessDetail(liveness, policy)).ds(DS.Text.caption).foregroundStyle(DS.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Toggle("Keep checking", isOn: $draft.flag("deploy.liveness")).toggleStyle(.ds).labelsHidden()
            }
            #else
            Toggle(isOn: $draft.flag("deploy.liveness")) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep checking").font(.ui.subheadline.weight(.medium)).foregroundStyle(Theme.fg)
                    Text(livenessDetail(liveness, policy))
                        .font(.ui.caption)
                        .foregroundStyle(Theme.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.success)
            #endif
        }
        .onAppear {
            guard !started else { return }
            started = true
            enabled = on
            kind = hasCommand ? "command" : "path"
        }
    }

    private func livenessDetail(_ liveness: Bool, _ policy: String) -> String {
        !liveness ? "Only while a deployment starts."
            : policy == "never" ? "Every 20 seconds after deploy; a replica that fails 3 times in a row is marked unresponsive and you are alerted."
            : "Every 20 seconds after deploy; a replica that fails 3 times in a row is restarted, up to the restart policy’s limit."
    }

    private func pick(_ k: String) {
        kind = k
        if k == "path" {
            let current = draft["deploy.healthcheckPath"].string ?? ""
            draft["deploy.healthcheckPath"] = .string(current.isEmpty ? "/health" : current)
            draft["deploy.healthcheckCommand"] = .null
        } else {
            draft["deploy.healthcheckPath"] = .null
        }
    }

    private func toggle(_ on: Bool) {
        enabled = on
        if on {
            if kind == "command" {
                draft["deploy.healthcheckPath"] = .null
            } else {
                draft["deploy.healthcheckPath"] = .string("/health")
                draft["deploy.healthcheckCommand"] = .null
            }
        } else {
            draft["deploy.healthcheckPath"] = .null
            draft["deploy.healthcheckCommand"] = .null
            draft["deploy.healthcheckTimeout"] = .null
            draft["deploy.liveness"] = .bool(false)
        }
    }
}
