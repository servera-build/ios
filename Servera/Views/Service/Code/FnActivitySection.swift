import SwiftUI

/// A serverless function's requests (FunctionActivity.tsx, ADR 0067): its counts since its server's
/// agent started, the reason its last start failed, and its last requests, from its gateway every
/// five seconds. Shows nothing for a function that runs like any service.
struct FnActivitySection: View {
    let context: ServiceContext
    @State private var activity: FnActivity?

    var body: some View {
        // A stack, not a group: its task must run while there is nothing to show yet.
        VStack(alignment: .leading, spacing: 0) {
            if let a = activity, a.serverless {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeading(title: "Requests") { counts(a) }
                    if let error = a.lastError, !error.isEmpty {
                        Text("Its last start failed: \(error)")
                            .font(.ui.subheadline)
                            .foregroundStyle(Theme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 10)
                    }
                    let recent = Array((a.recent ?? []).prefix(12))
                    if recent.isEmpty {
                        Text("No requests since its server's agent started.")
                            .font(.ui.subheadline)
                            .foregroundStyle(Theme.fgMuted)
                    } else {
                        CardList {
                            ForEach(Array(recent.enumerated()), id: \.offset) { _, r in row(r) }
                        }
                    }
                }
            }
        }
        .task(id: context.service.id) {
            while !Task.isCancelled {
                if let next: FnActivity = try? await context.client.get("/services/\(context.service.id.uuidString)/function-activity",
                                                                         query: context.query) {
                    if next != activity { activity = next }
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// "3 requests · 1 failed · 2 cold starts".
    private func counts(_ a: FnActivity) -> some View {
        let requests = Text("\(a.requests) \(a.requests == 1 ? "request" : "requests")")
        let failed = a.errors > 0 ? Text(" · \(a.errors) failed").foregroundStyle(Theme.danger) : Text("")
        let cold = Text(" · \(a.coldStarts) cold \(a.coldStarts == 1 ? "start" : "starts")")
        return Text("\(requests)\(failed)\(cold)")
            .font(.ui.caption.monospacedDigit())
            .foregroundStyle(Theme.fgMuted)
    }

    private func row(_ r: FnInvocation) -> some View {
        HStack(spacing: 10) {
            Text(r.status == 0 ? "—" : String(r.status))
                .font(.ui.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(r.status == 0 || r.status >= 500 ? Theme.danger : r.status >= 400 ? Theme.warning : Theme.success)
                .frame(width: 38, alignment: .leading)
            Text("\(Text(r.method).foregroundStyle(Theme.fgMuted)) \(r.path)")
                .font(.ui.caption.monospaced())
                .foregroundStyle(Theme.fg)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if r.cold == true {
                Text("cold").font(.ui.caption).foregroundStyle(Theme.fgSubtle)
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(r.durationMs) ms").font(.ui.caption.monospacedDigit()).foregroundStyle(Theme.fgMuted)
                Text(relativeTime(r.date)).font(.ui.caption2).foregroundStyle(Theme.fgSubtle)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}
