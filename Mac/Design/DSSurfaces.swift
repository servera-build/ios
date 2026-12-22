import SwiftUI

// Menus, dialogs, toasts, states and the parts every pane is made of (Pane.tsx), for the Mac.

// MARK: - Menu

// MARK: - Dialog

extension View {
    /// A yes-or-no question before something important: the Mac's alert, with the dashboard's
    /// words, the action destructive where the dashboard's is red. With `confirmText`, the name is
    /// typed into the alert's field first.
    func dsConfirm(isPresented: Binding<Bool>, title: String, description: String? = nil, confirmLabel: String,
                   confirmText: String? = nil, danger: Bool = false, loading: Bool = false,
                   onConfirm: @escaping () -> Void) -> some View {
        modifier(DSConfirmAlert(isPresented: isPresented, title: title, description: description, confirmLabel: confirmLabel,
                                confirmText: confirmText, danger: danger, onConfirm: onConfirm))
    }
}

// MARK: - Toasts

/// Toasts (sonner in the dashboard): bottom right, a surface card, gone after four seconds.
@MainActor
@Observable
final class DSToasts {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        var detail: String?
        var tone: DSTone = .neutral
    }

    private(set) var shown: [Toast] = []

    func show(_ text: String, detail: String? = nil, tone: DSTone = .neutral) {
        let toast = Toast(text: text, detail: detail, tone: tone)
        withAnimation(.dsSoft(DS.Motion.rise)) { shown.append(toast) }
        Task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.easeOut(duration: 0.2)) { shown.removeAll { $0.id == toast.id } }
        }
    }
}

struct DSToastStack: View {
    let toasts: DSToasts

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(toasts.shown) { toast in
                DSToastView(toast: toast)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(false)
    }
}

private struct DSToastView: View {
    let toast: DSToasts.Toast

    var body: some View {
                HStack(alignment: .top, spacing: 8) {
                    if toast.tone == .success { DSIcon(.circleCheck, size: 16).foregroundStyle(DS.success) }
                    if toast.tone == .danger { DSIcon(.circleExclamationPoint, size: 16).foregroundStyle(DS.danger) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(toast.text).ds(DS.Text.body, .medium).foregroundStyle(toast.tone == .danger ? DS.danger : DS.fg)
                        if let detail = toast.detail { Text(detail).ds(DS.Text.body).foregroundStyle(DS.fgMuted) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: 356, alignment: .leading)
                .background(DS.surface, in: .rect(cornerRadius: DS.Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous).strokeBorder(DS.border, lineWidth: 1))
                .dsShadow(DS.shadowLg, radius: DS.Radius.lg)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - States

// MARK: - Panes (Pane.tsx)

// MARK: - Side navigation

private struct DSConfirmAlert: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let description: String?
    let confirmLabel: String
    let confirmText: String?
    let danger: Bool
    let onConfirm: () -> Void
    @State private var typed = ""

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            if let confirmText {
                TextField(confirmText, text: $typed)
            }
            Button("Cancel", role: .cancel) { typed = "" }
            Button(confirmLabel, role: danger ? .destructive : nil) {
                guard confirmText.map({ typed == $0 }) ?? true else { return }
                typed = ""
                onConfirm()
            }
            .disabled(confirmText.map { typed != $0 } ?? false)
        } message: {
            Text([description, confirmText.map { "Type \($0) to confirm." }].compactMap { $0 }.joined(separator: "\n\n"))
        }
    }
}
