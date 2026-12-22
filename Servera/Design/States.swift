import SwiftUI

/// What a place is for, and the first thing to do there.
struct EmptyState<Action: View>: View {
    let title: String
    var text: String?
    @ViewBuilder var action: Action

    init(_ title: String, text: String? = nil, @ViewBuilder action: () -> Action) {
        self.title = title
        self.text = text
        self.action = action()
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title).type(.title, .semibold).foregroundStyle(.fg)
            if let text {
                Text(text).type(.body).lineSpacing(3).foregroundStyle(.fgMuted).padding(.top, 6).frame(maxWidth: 384)
            }
            HStack(spacing: 8) { action }.padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.vertical, 64)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyState where Action == EmptyView {
    init(_ title: String, text: String? = nil) { self.init(title, text: text) { EmptyView() } }
}

/// A page, or a large part of one, that could not be read: what happened, and one way on.
struct PageError: View {
    let title: String
    let message: String
    let retry: () async -> Void

    init(_ message: String, title: String = "This could not be read", retry: @escaping () async -> Void) {
        self.message = message
        self.title = title
        self.retry = retry
    }

    var body: some View {
        let saysAll = Unread.saysAll(message)
        EmptyState(saysAll ? message : title, text: saysAll ? nil : message) { WorkButton("Try Again") { await retry() } }
    }
}

/// One bar where a word or a picture will be.
struct Skeleton: View {
    var width: CGFloat?
    var height: CGFloat = 12
    var radius: CGFloat = Corner.xs

    var body: some View {
        RoundedRectangle(cornerRadius: min(radius, height / 2), style: .continuous)
            .fill(.surface3)
            .frame(width: width, height: height)
            .modifier(Shimmer())
            .accessibilityHidden(true)
    }
}

struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        if still { content.opacity(0.7) } else {
            content.phaseAnimator([0.55, 1]) { view, value in view.opacity(value) } animation: { _ in .easeInOut(duration: 0.8) }
        }
    }
}

/// A pane on its way: as many rows as it is likely to have. Nothing shows for the first moment, so a
/// quick answer does not flash.
struct SkeletonRows: View {
    var count = 4
    var marks = false
    @State private var shown = false

    init(_ count: Int = 4, marks: Bool = false) {
        self.count = count
        self.marks = marks
    }

    var body: some View {
        Pane {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 16) {
                    if marks { Skeleton(width: 20, height: 20, radius: 10) }
                    Skeleton(width: [160, 224, 128, 192][i % 4])
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .frame(height: Size.row)
            }
        }
        .opacity(shown ? 1 : 0)
        .task {
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.press) { shown = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// What a page shows while it is read, when it could not be, and when it is there.
struct Loaded<Value, Content: View, Waiting: View>: View {
    let value: Value?
    let failure: String?
    let retry: () async -> Void
    @ViewBuilder var content: (Value) -> Content
    @ViewBuilder var waiting: Waiting

    init(_ value: Value?, failure: String? = nil, retry: @escaping () async -> Void, @ViewBuilder content: @escaping (Value) -> Content,
         @ViewBuilder waiting: () -> Waiting) {
        self.value = value
        self.failure = failure
        self.retry = retry
        self.content = content
        self.waiting = waiting()
    }

    var body: some View {
        if let value { content(value) } else if let failure { PageError(failure, retry: retry) } else { waiting }
    }
}

extension Loaded where Waiting == SkeletonRows {
    init(_ value: Value?, failure: String? = nil, rows: Int = 4, retry: @escaping () async -> Void, @ViewBuilder content: @escaping (Value) -> Content) {
        self.init(value, failure: failure, retry: retry, content: content, waiting: { SkeletonRows(rows) })
    }
}
