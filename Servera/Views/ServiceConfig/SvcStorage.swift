import SwiftUI

/// Storage: the service's volume, which opens on its own page, or a way to add one.
struct SvcVolumeSettings: View {
    let context: ServiceContext
    @Environment(\.svcToast) private var toast
    @Environment(Route.self) private var route
    @State private var volumes: [SvcVolume]?
    @State private var adding = false
    @State private var mountPath = ""
    @State private var busy = false

    private var path: String { "/services/\(context.service.id.uuidString)/volumes" }

    var body: some View {
        SvcSetting("Volume", detail: "Storage that survives deploys and restarts.", keywords: "disk persistent data mount") {
            if let volumes {
                if let volume = volumes.first {
                    Button { route.open(volume: volume.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "externaldrive").foregroundStyle(Theme.fgMuted)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(volume.mountPath).font(.ui.subheadline.monospaced()).foregroundStyle(Theme.fg)
                                Text("\(volume.name) · \(used(volume)) · created \(relativeTime(volume.createdAt))")
                                    .font(.ui.caption)
                                    .foregroundStyle(Theme.fgMuted)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 6)
                            Text("Open").font(.ui.caption).foregroundStyle(Theme.fgMuted)
                            Image(systemName: "chevron.right").font(.ui.caption.weight(.semibold)).foregroundStyle(Theme.fgSubtle)
                        }
                        .padding(14)
                        .svcCard(padding: 0)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("volume-card")
                } else if adding {
                    VStack(alignment: .leading, spacing: 10) {
                        SvcTextField(placeholder: "/data", text: $mountPath, mono: true).accessibilityLabel("Mount path")
                        HStack(spacing: 8) {
                            Spacer()
                            SmallButton(title: "Cancel") { adding = false }
                            SmallButton(title: "Add", primary: true, busy: busy) { Task { await create() } }
                                .disabled(!mountPath.hasPrefix("/"))
                                .opacity(mountPath.hasPrefix("/") ? 1 : 0.45)
                        }
                    }
                    .svcCard(padding: 12)
                } else {
                    SmallButton(title: "Volume", systemImage: "plus") { adding = true }
                }
            } else {
                SkeletonBlock(radius: Theme.card).frame(height: 56)
            }
        }
        .task(id: context.service.id) { await load() }
    }

    private func used(_ volume: SvcVolume) -> String {
        guard let bytes = volume.usedBytes, bytes > 0 else { return "size not measured yet" }
        return "\(formatBytes(Double(bytes))) used"
    }

    private func load() async {
        volumes = (try? await context.client.get(path, query: context.query)) ?? volumes ?? []
    }

    private struct Payload: Encodable, Sendable { let mountPath: String }

    private func create() async {
        busy = true
        defer { busy = false }
        if await svcRun(toast, success: "Volume added", {
            let _: SvcVolume = try await context.client.call("POST", path, query: context.query,
                                                             body: Payload(mountPath: mountPath.trimmingCharacters(in: .whitespaces)))
        }) {
            adding = false
            await load()
            SvcEvents.post()
            await context.reload()
        }
    }
}
