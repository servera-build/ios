import SwiftUI

/// Scale: the server it runs on (and a move to another), its replicas, and its resource limits.
struct SvcScaleSettings: View {
    let context: ServiceContext
    @Binding var draft: JSONValue
    @State private var nodes: [SvcNode]?
    @State private var target: UUID?
    @State private var confirming = false
    @State private var moving = false
    @Environment(\.svcToast) private var toast

    private var isDatabase: Bool { context.service.kind == "database" }
    private var hasVolume: Bool { !(context.item.volumes ?? []).isEmpty }

    var body: some View {
        let current = nodes?.first { $0.id == context.item.deployment?.nodeId }
        let capacity = current?.capacity
        let maxCpu = max(1, capacity?.cpus ?? 8)
        let maxMem = max(512, ((capacity?.memoryBytes ?? 16 * 1_073_741_824) / 1_048_576 / 128).rounded(.down) * 128)
        let limited = (draft["deploy.resources.cpus"].double ?? 0) > 0 || (draft["deploy.resources.memoryMB"].double ?? 0) > 0
        server(current)
            .confirmationDialog(moveTitle, isPresented: $confirming, titleVisibility: .visible) {
                Button("Move Service") { Task { await move() } }
            } message: {
                Text(moveMessage(current))
            }
        // A serverless function's instances follow its requests (Source → Scale to zero).
        if !isDatabase, !(draft["source.type"].string == "code" && !draft["deploy.scale"].isNull) {
            SvcSetting("Replicas",
                       detail: hasVolume ? "One replica: a volume is mounted by one container at a time." : "Copies running side by side, sharing the traffic.",
                       keywords: "instances horizontal scale") {
                let replicas = hasVolume ? 1 : (draft["deploy.replicas"].int ?? 1)
                #if os(macOS)
                DSStepper(label: "Replicas", value: Binding(get: { replicas }, set: { draft["deploy.replicas"] = .number(Double($0)) }),
                          range: 1...50) { "\($0) \($0 == 1 ? "replica" : "replicas")" }
                    .disabled(hasVolume)
                    .opacity(hasVolume ? 0.5 : 1)
                #else
                Stepper(value: Binding(get: { replicas }, set: { draft["deploy.replicas"] = .number(Double($0)) }), in: 1...50) {
                    Text("\(replicas) \(replicas == 1 ? "replica" : "replicas")")
                        .font(.ui.body.weight(.medium).monospacedDigit())
                        .foregroundStyle(Theme.fg)
                }
                .disabled(hasVolume)
                .padding(.horizontal, KitInset.row)
                .padding(.vertical, 8)
                .svcCard(padding: 0)
                .opacity(hasVolume ? 0.5 : 1)
                .sensoryFeedback(.selection, trigger: replicas)
                #endif
            }
        }
        SvcToggleSetting(title: "Resource limits", detail: "Cap CPU and memory per replica. Off: it may use what the server has.",
                         keywords: "cpu memory ram vcpu limit",
                         isOn: Binding(get: { limited }, set: { on in
                             draft["deploy.resources.cpus"] = on ? .number(min(1, maxCpu)) : .null
                             draft["deploy.resources.memoryMB"] = on ? .number(min(1024, maxMem)) : .null
                         })) {
            slider("CPU", value: Binding(get: { draft["deploy.resources.cpus"].double ?? 1 }, set: { draft["deploy.resources.cpus"] = .number($0) }),
                   range: 0.25...maxCpu, step: 0.25, memory: false)
            slider("Memory", value: Binding(get: { draft["deploy.resources.memoryMB"].double ?? 1024 },
                                            set: { draft["deploy.resources.memoryMB"] = .number($0) }),
                   range: 128...maxMem, step: 128, memory: true)
        }
    }

    private static func formatted(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    private static func format(_ v: Double, memory: Bool) -> String {
        guard memory else { return "\(formatted(v)) vCPU" }
        return v >= 1024 ? "\(formatted((v / 1024 * 100).rounded() / 100)) GB" : "\(Int(v)) MB"
    }

    private var targetNode: SvcNode? { nodes?.first { $0.id == target } }
    private var moveTitle: String { "Move \(context.service.name) to \(targetNode?.name ?? "another server")?" }

    private func moveMessage(_ current: SvcNode?) -> String {
        hasVolume
            ? "It stops while its volume is copied\(isDatabase ? " (after a backup)" : "") and verified, then starts on \(targetNode?.name ?? ""). The old copy stays on \(current?.name ?? "the previous server")."
            : "It is redeployed on \(targetNode?.name ?? "")."
    }

    #if os(macOS)
    @State private var choice: UUID?
    #endif

    /// A move under way (ADR 0090): its deployment is on the target already, and says each step.
    private var movingDeployment: Deployment? {
        context.item.deployment?.status == .moving ? context.item.deployment : nil
    }

    /// Where it moves, its step, and how far the copy got.
    private func movingRow(to: String?, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle().fill(Theme.fg).frame(width: 8, height: 8).phaseAnimator([1.0, 0.35]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) }
                Text("Moving to \(to ?? "another server")").font(.ui.body).foregroundStyle(Theme.fg).lineLimit(1)
            }
            if let detail, !detail.isEmpty {
                Text(detail).font(.ui.caption).foregroundStyle(Theme.fgMuted).padding(.leading, 18)
            }
            if let share = moveProgress(detail) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surface3)
                        Capsule().fill(Theme.fg).frame(width: g.size.width * share)
                    }
                }
                .frame(height: 4)
                .padding(.leading, 18)
                .animation(.easeOut(duration: 0.7), value: share)
                .accessibilityElement()
                .accessibilityLabel("Data copied")
                .accessibilityValue("\(Int((share * 100).rounded())) percent")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .svcCard(padding: 0)
    }

    @ViewBuilder
    private func server(_ current: SvcNode?) -> some View {
        let candidates = (nodes ?? []).filter { $0.id != current?.id && $0.online == true && $0.schedulable == true }
        SvcSetting("Server", detail: candidates.isEmpty ? nil : "Move it to another server; traffic switches once it is healthy.",
                   keywords: "node move host machine") {
            if nodes == nil {
                SkeletonBlock(radius: Theme.card).frame(height: 52)
            } else if let mv = movingDeployment {
                movingRow(to: current?.name, detail: mv.statusDetail)
            } else {
                HStack(spacing: 10) {
                    Circle().fill(current?.online == true ? Theme.success : Theme.fgSubtle).frame(width: 8, height: 8)
                    Text(current?.name ?? "Not running").font(.ui.body).foregroundStyle(Theme.fg).lineLimit(1)
                    if let mesh = current?.meshIndex {
                        Text("10.127.0.\(mesh)").font(.ui.caption.monospaced()).foregroundStyle(Theme.fgMuted)
                    }
                    Spacer(minLength: 6)
                    #if os(macOS)
                    // The dashboard's select and Move button: choose the server, then move.
                    if !candidates.isEmpty {
                        DSSelect(selection: $choice, options: [(UUID?.none, "Move to…")] + candidates.map { (Optional($0.id), $0.name) },
                                 height: 32)
                            .frame(width: 176)
                            .disabled(moving)
                            .accessibilityLabel("Move to")
                        DSButton("Move", variant: .outline, size: .sm, icon: .truck, loading: moving) {
                            target = choice
                            confirming = true
                        }
                        .disabled(choice == nil)
                    }
                    #else
                    if !candidates.isEmpty {
                        Menu {
                            ForEach(candidates) { node in
                                Button(node.name) {
                                    target = node.id
                                    confirming = true
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if moving { ProgressView().controlSize(.mini) } else { Image(systemName: "truck.box").font(.ui.caption.weight(.semibold)) }
                                Text("Move to…")
                            }
                            .font(.ui.subheadline.weight(.medium))
                            .foregroundStyle(Theme.fg)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(Theme.surface2, in: .rect(cornerRadius: Theme.control))
                            .overlay(RoundedRectangle(cornerRadius: Theme.control).strokeBorder(Theme.border, lineWidth: 1))
                        }
                        .disabled(moving)
                    }
                    #endif
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .frame(minHeight: 52)
                .svcCard(padding: 0)
            }
        }
        #if os(macOS)
        // Online state and the Move to… candidates stay current, as the web's polling keeps them.
        .task {
            while !Task.isCancelled {
                await loadNodes()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        #else
        .task { await loadNodes() }
        #endif
    }

    private func slider(_ label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, memory: Bool) -> some View {
        let shown = min(max(value.wrappedValue, range.lowerBound), range.upperBound)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Theme.fgMuted)
                Text(Self.format(shown, memory: memory)).fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.fg)
                Spacer()
                Text("up to \(Self.format(range.upperBound, memory: memory))").font(.ui.caption).monospacedDigit().foregroundStyle(Theme.fgSubtle)
            }
            .font(.ui.subheadline)
            Slider(value: value, in: range, step: step)
                .tint(Theme.accent)
                .accessibilityLabel(label)
                .accessibilityValue(Self.format(shown, memory: memory))
        }
    }

    private func loadNodes() async {
        nodes = (try? await context.client.get("/nodes")) ?? nodes ?? []
    }

    private struct MoveBody: Encodable, Sendable { let nodeId: UUID }

    private func move() async {
        guard let target else { return }
        moving = true
        defer { moving = false }
        do {
            let res: SvcMoveResult = try await context.client.call("POST", "/services/\(context.service.id.uuidString)/move",
                                                                  query: context.query, body: MoveBody(nodeId: target))
            toast.wrappedValue = Toast(text: "Moving \(context.service.name) to \(res.node)")
            self.target = nil
            await context.reload()
            await loadNodes()
        } catch {
            toast.wrappedValue = Toast(text: error.localizedDescription, failed: true)
        }
    }
}
