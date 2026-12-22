import SwiftUI

/// What an agent or a script wants to do, what the server knows about it, and the two answers (ADR
/// 0108). It lies over the place one was at, outside the app like the page that signs one in.
struct ApprovePage: View {
    let id: UUID
    /// Goes on to the next question, or away.
    let go: (UUID?) -> Void
    var body: some View { ApproveQuestion(id: id, go: go).id(id) }
}

private struct ApproveQuestion: View {
    let id: UUID
    let go: (UUID?) -> Void
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var question: Approval?
    /// It could not be read. `gone`: there is none, or it is not theirs to see.
    @State private var unread: (why: String, gone: Bool)?
    /// The answer that is on its way.
    @State private var answering: Bool?
    /// It was given on this page.
    @State private var here = false
    /// Why the last answer did not count. `away`: Servera was not reached, which the next look at the question ends.
    @State private var failure: (why: String, away: Bool)?
    /// The next question they can answer, once it is known whether there is one.
    @State private var next: UUID??
    @Environment(Session.self) private var session
    @Environment(InstallationModel.self) private var model
    @Environment(\.isWide) private var wide
    @Environment(\.scenePhase) private var phase
    @AccessibilityFocusState private var atTitle: Bool
    // One fact is told from the next, also where it takes more than one line.
    #if os(macOS)
    private let lineGap: CGFloat = 4, factGap: CGFloat = 9
    #else
    @ScaledMetric(relativeTo: .body) private var lineGap: CGFloat = 2
    @ScaledMetric(relativeTo: .body) private var factGap: CGFloat = 8
    #endif

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    Mark(motion: question == nil && unread == nil ? .loop : .still).frame(width: 36, height: 36).foregroundStyle(.fg)
                        .modifier(Late(waits: question == nil && unread == nil))
                    words.frame(maxWidth: 360).id(question?.state)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
                // Hung by its top, so that the mark and the title stand at one place in every state.
                .padding(.top, top(geo))
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .scrollBounceBehavior(.basedOnSize)
            // So large that the words scroll, they stop under the cross.
            .padding(.top, textSize.isAccessibilitySize && !wide ? 52 : 0)
        }
        .overlay(alignment: .topLeading) {
            // Wide, the bar has the way back.
            if !wide, !hasWayOut { IconButton(.x, "Close", size: 20, action: leave).padding(.horizontal, 10).padding(.top, 8) }
        }
        .background { Rectangle().fill(.bg).ignoresSafeArea() }
        // It can be answered on another device, run out or be used while this page is open.
        .task(id: phase == .background) {
            while phase != .background, !Task.isCancelled {
                if answering == nil { await load() }
                if let question, question.state != .waiting, !question.canTakeBack { break }
                if unread?.gone == true { break }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .task(id: question.map { $0.state == .waiting }) {
            guard let question, question.state != .waiting else { return }
            ApprovalNotices.clear(id)
            next = .some(((try? await session.client.approvals()) ?? []).first { $0.canAnswer && $0.id != id }?.id)
        }
        .sensoryFeedback(.success, trigger: here) { _, now in now }
    }

    private func top(_ geo: GeometryProxy) -> CGFloat {
        if textSize.isAccessibilitySize { return wide ? 24 : 0 }
        let above = geo.safeAreaInsets.top
        return max(24, (geo.size.height + above + geo.safeAreaInsets.bottom) / 2 - 190 - above)
    }

    /// One of the page's buttons closes it.
    private var hasWayOut: Bool {
        guard let question else { return unread?.gone == true }
        return question.state == .waiting ? !question.canAnswer : next == .some(nil)
    }

    // MARK: What it says

    @ViewBuilder
    private var words: some View {
        if let question {
            if question.state == .waiting { asked(question) } else { answered(question) }
        } else if let unread {
            if unread.gone {
                head("Nothing to Allow", line: "There is no such question, or it is not yours to see.")
                done.padding(.top, 32)
            } else {
                head("No Answer", line: unread.why)
                WorkButton("Try Again", .secondary, .tall, fill: true) { await load() }.padding(.top, 32)
            }
        }
    }

    @ViewBuilder
    private func asked(_ question: Approval) -> some View {
        head(question.title)
        VStack(spacing: factGap) {
            ForEach(question.facts, id: \.self) { fact in Balanced { Text(fact).type(.body).lineSpacing(lineGap).foregroundStyle(.fgMuted) } }
        }
        .padding(.top, 32)
        Group {
            if question.canAnswer {
                ApprovePair {
                    answer("Don’t Allow", false, question)
                    answer(question.allowLabel, true, question)
                }
            } else { done }
        }
        .padding(.top, question.facts.isEmpty ? 0 : 32)
        Group {
            if let failure { trouble(failure.why) } else {
                TimelineView(.periodic(from: question.createdAt, by: 60)) { time in
                    VStack(spacing: 2) {
                        ForEach(question.askedLines(max(time.date, question.createdAt)), id: \.self) { line in
                            Balanced { Text(line).type(.caption).foregroundStyle(.fgMuted) }
                        }
                    }
                }
            }
        }
        .padding(.top, 16)
    }

    @ViewBuilder
    private func answered(_ question: Approval) -> some View {
        head(question.title, line: question.outcome(here: here))
        if question.state == .allowed { DrawnCheck(size: 40).foregroundStyle(.success).padding(.top, 32) }
        if let next {
            ApprovePair {
                if question.canTakeBack { answer("Take Back", false, question) }
                if let next {
                    Button("Next Question") { go(next) }.buttonStyle(.pill(.secondary, .tall, fill: true))
                } else { done }
            }
            .padding(.top, 32)
        }
        if question.canTakeBack, let failure { trouble(failure.why).padding(.top, 16) }
    }

    @ViewBuilder
    private func head(_ title: String, line: String? = nil) -> some View {
        Balanced { Text(title).type(wide && title.count <= 24 ? .display : .heading, .semibold).foregroundStyle(.fg) }
            .padding(.horizontal, wide ? -48 : 0)
            .padding(.top, 24)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($atTitle)
            .onAppear { atTitle = true }
        if let line { Balanced { Text(line).type(.lead).lineSpacing(5).foregroundStyle(.fgMuted) }.padding(.top, 12) }
    }

    private func trouble(_ why: String) -> some View { Balanced { Text(why).type(.caption).foregroundStyle(.danger) } }

    private var done: some View { Button("Done", action: leave).buttonStyle(.pill(.secondary, .tall, fill: true)) }

    private func answer(_ title: String, _ allow: Bool, _ question: Approval) -> some View {
        Button { Task { await say(allow, question) } } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    if answering == allow { Spinner(size: 14) }
                    Text(title).fixedSize()
                }
                if answering == allow { Text(title).opacity(0).overlay { Spinner(size: 14) } } else { Text(title) }
            }
            // On the narrowest phone "Allow for an Hour" fits beside the other.
            .padding(.horizontal, -8)
        }
        .buttonStyle(.pill(.secondary, .tall, fill: true))
        .environment(\.isWorking, answering == allow)
        .disabled(answering != nil)
    }

    // MARK: Calls

    private func leave() { go(nil) }

    private func load() async {
        do {
            let fresh = try await session.client.approval(id)
            // An answer given meanwhile knows more.
            guard answering == nil else { return }
            if failure?.away == true { withAnimation(.surface) { failure = nil } }
            show(fresh)
        } catch {
            // What was read stands; an answer that does not arrive says so itself.
            guard question == nil, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            unread = (Approval.trouble(error), (error as? APIError)?.status == 404)
        }
    }

    private func show(_ fresh: Approval) {
        unread = nil
        guard fresh != question else { return }
        withAnimation(question == nil ? nil : .surface) { question = fresh }
    }

    /// One press is one answer.
    private func say(_ allow: Bool, _ asked: Approval) async {
        guard answering == nil else { return }
        (answering, failure) = (allow, nil)
        defer { answering = nil }
        if allow { guard await OwnerCheck.confirm(asked.reason, asked: true) else { return } }
        do {
            let answer = try await session.client.answer(id, allow: allow)
            withAnimation(.surface) { (question, here, failure) = (answer, true, nil) }
        } catch {
            // Someone else answered first, its time was over, or it was used: show that.
            if let now = try? await session.client.approval(id) { withAnimation(.surface) { question = now } }
            withAnimation(.surface) { failure = (Approval.trouble(error), Unread.isAway(error)) }
        }
        await model.loadNeeds()
    }
}

/// Nothing shows for the first moment, so that a quick answer does not flash.
private struct Late: ViewModifier {
    let waits: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content.opacity(!waits || shown ? 1 : 0).task {
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(.surface) { shown = true }
        }
    }
}

/// Two buttons of one width side by side, or under each other where the words are too large for that.
private struct ApprovePair<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size > .large { VStack(spacing: 10) { content } } else { HStack(spacing: 10) { content } }
    }
}

/// Centred text whose lines are about as long as each other: as narrow as it can be without one more line.
private struct Balanced: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        let size = text.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width.map { $0.isFinite ? $0 : size.width } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let text = subviews.first else { return }
        let height = text.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        var (least, most) = (bounds.width / 2, bounds.width)
        while most - least > 2 {
            let middle = (least + most) / 2
            if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > height { least = middle } else { most = middle }
        }
        text.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: ProposedViewSize(width: most, height: height))
    }
}
