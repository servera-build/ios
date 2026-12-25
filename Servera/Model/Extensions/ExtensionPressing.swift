import Foundation

/// What is sent for a press. `key` stands for one press of a person: sent twice, it is done once.
struct PressBody: Encodable, Sendable, Equatable {
    let key: String
    let page: String
    let action: String
    let block: String?
    let row: String?
    let seen: String
    let input: [String: JSONValue]?
}

/// One press of an extension's button, from the finger to what came of it. The extension fetches it from
/// the server and answers when it is done, so this waits; nothing here ever presses a second time.
struct ExtensionPressing: Sendable {
    enum End: Equatable, Sendable {
        case done(say: String?, open: String?)
        /// Why, and what is wrong with which answer.
        case failed(String, fields: [String: String])
        /// The page is no longer what was pressed.
        case changed
        /// The server did not answer, so nobody can tell whether it has the press. Pressed again with the
        /// same key it is still done once.
        case unheard(String)
    }

    static let still = "Still working on it"
    static let moved = "This changed in the meantime. Look at it again."

    let send: @Sendable (PressBody) async throws -> ExtensionPress
    /// Asks how the press goes, and waits a while for news.
    let ask: @Sendable (String) async throws -> ExtensionPress
    var pause: Duration = .seconds(2)
    /// How long nobody may answer before it is not known how it went.
    var silence: Duration = .seconds(600)

    func run(_ body: PressBody) async -> End {
        var press: ExtensionPress
        do { press = try await send(body) } catch let error as APIError where error.status != 0 && !Silence.statuses.contains(error.status) {
            if error.code == "changed" { return .changed }
            struct Wrong: Decodable { let fields: [String: String]? }
            return .failed(error.said, fields: error.body.flatMap { try? JSONDecoder().decode(Wrong.self, from: $0) }?.fields ?? [:])
        } catch { return .unheard(error.said) }
        let clock = ContinuousClock()
        var heard = clock.now
        while !press.isOver {
            let asked = clock.now
            do {
                let before = press
                press = try await ask(press.id)
                heard = clock.now
                // One that does not wait for news is not asked without a pause.
                if press == before, heard - asked < .seconds(1) { try? await Task.sleep(for: pause) }
            } catch let error as APIError where error.status == 404 || error.status == 401 || error.status == 403 {
                return Self.end(ExtensionPress(id: press.id, state: "unknown"))
            } catch {
                // It goes on at the server whether or not this hears of it.
                if clock.now - heard > silence { return Self.end(ExtensionPress(id: press.id, state: "unknown")) }
                try? await Task.sleep(for: pause)
            }
        }
        return Self.end(press)
    }

    static func end(_ press: ExtensionPress) -> End {
        let say = press.say.flatMap { $0.isEmpty ? nil : $0 }
        return switch press.state {
        case "done": .done(say: say, open: press.open)
        case "failed": .failed(say ?? (press.fields?.isEmpty == false ? "" : "It did not work, and did not say why."), fields: press.fields ?? [:])
        case "not-taken": .failed("It is not answering. Nothing was done.", fields: [:])
        default: .failed("It did not say whether it finished.", fields: [:])
        }
    }
}

extension ExtensionPressing {
    init(_ client: APIClient, of id: UUID) {
        let path = "/extensions/\(id.uuidString)/presses"
        self.init(send: { try await client.call("POST", path, body: $0) }, ask: { try await client.get("\(path)/\($0)", query: ["wait": "25"]) })
    }
}
