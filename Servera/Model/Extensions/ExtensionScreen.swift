import SwiftUI

/// One page of an extension while it is open: what it says, and what was pressed on it.
@MainActor
@Observable
final class ExtensionScreen {
    /// Said where a button was pressed: why it failed, or that it goes on.
    struct Said: Equatable {
        /// The button it is about: others may stand in the same place.
        let by: String
        let text: String
        var tone: Tone?
    }

    let id: UUID
    let page: String
    private(set) var ext: InstalledExtension?
    private(set) var view: ExtUI.Page?
    private(set) var failure: String?
    /// It is no longer installed, or never was.
    private(set) var isGone = false
    /// The extension is there, this page of it is not: not sent yet, or taken away.
    private(set) var isMissing = false
    /// Off once somebody has gone on to another page: what comes of a press is told there, and leads nowhere.
    @ObservationIgnored var isInView = true
    /// The buttons at work, by their id.
    private(set) var working: Set<String> = []
    private(set) var said: [String: Said] = [:]
    /// The button whose dialog is open.
    var asking: ExtUI.Button?

    /// The press nobody took, with its key: the same one again is the same press.
    @ObservationIgnored private var unheard: [String: PressBody] = [:]
    @ObservationIgnored private let client: APIClient
    @ObservationIgnored private let pressing: ExtensionPressing
    @ObservationIgnored private let patience: Duration

    init(_ id: UUID, page: String, client: APIClient, pressing: ExtensionPressing? = nil, patience: Duration = .seconds(5)) {
        self.id = id
        self.page = page
        self.client = client
        self.pressing = pressing ?? ExtensionPressing(client, of: id)
        self.patience = patience
    }

    func load() async {
        let path = "/extensions/\(id.uuidString)"
        async let asked: ExtUI.Page = client.get("\(path)/pages/\(page)", query: ["level": "1"])
        do {
            let now: InstalledExtension = try await client.get(path)
            if now != ext { ext = now }
            isGone = false
        } catch let error as APIError where error.status == 404 {
            isGone = true
            return
        } catch {
            if !Task.isCancelled { failure = error.said }
            return
        }
        do {
            show(try await asked)
            (failure, isMissing) = (nil, false)
        } catch let error as APIError where error.status == 404 {
            (view, failure, isMissing) = (nil, nil, true)
        } catch { if !Task.isCancelled { failure = error.said } }
    }

    /// Begins with what another one read.
    func takes(_ read: ExtensionScreen) { (ext, view) = (read.ext, read.view) }

    func show(_ now: ExtUI.Page) { if now != view { view = now } }

    func isWorking(_ button: ExtUI.Button) -> Bool { working.contains(button.id) }
    /// A menu shows nothing of what was chosen in it: the place it stands does.
    func isWorking(menu: [ExtUI.Button]) -> Bool { menu.contains { working.contains($0.id) } }

    /// Presses it and waits for what comes of it. What went wrong is said where it was pressed, by the page
    /// or by the dialog that asked.
    func press(_ button: ExtUI.Button, input: [String: JSONValue]? = nil) async -> ExtensionPressing.End? {
        guard working.insert(button.id).inserted else { return nil }
        said[button.spot] = nil
        let still = Task {
            try await Task.sleep(for: patience)
            said[button.spot] = Said(by: button.id, text: ExtensionPressing.still)
        }
        var body = PressBody(key: UUID().uuidString.lowercased(), page: page, action: button.action, block: button.block, row: button.row, seen: button.seen, input: input)
        if let before = unheard[button.id], before.seen == body.seen, before.input == body.input { body = before }
        let end = await pressing.run(body)
        still.cancel()
        working.remove(button.id)
        unheard[button.id] = nil
        said[button.spot] = nil
        switch end {
        case .done: break
        case .failed(let why, let fields):
            // An answer about something that is not asked, or no longer, has no field to stand at.
            let atFields = asking?.id == button.id ? button.fields.map(\.id) : []
            let text = why.isEmpty ? fields.filter { !atFields.contains($0.key) }.min { $0.key < $1.key }?.value ?? "" : why
            if !text.isEmpty { said[button.spot] = Said(by: button.id, text: text, tone: .danger) }
        case .changed: said[button.spot] = Said(by: button.id, text: ExtensionPressing.moved, tone: .warning)
        case .unheard(let why):
            unheard[button.id] = body
            said[button.spot] = Said(by: button.id, text: why, tone: .danger)
        }
        await load()
        return end
    }

    /// What was said of it was read. That another one in its place still works stays.
    func forget(_ button: ExtUI.Button) { if let by = said[button.spot]?.by, !working.contains(by) { said[button.spot] = nil } }
}
