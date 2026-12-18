import Foundation

/// Which program a terminal runs: a shell, or a database's own client (psql, mysql, valkey-cli,
/// mongosh), which the server allows project admins only.
enum TermMode: String, Hashable, Sendable {
    case shell, db
}

/// Where a terminal session is: not started, on its way, open, over (with its exit code), or refused.
enum TermState: Equatable, Sendable {
    /// Not shown yet: a session connects the first time it is on screen.
    case idle
    case connecting
    case open
    /// noShell: the shell could not start (exit 127 before anything was typed): the image has none.
    case ended(code: Int?, noShell: Bool)
    case failed(String)

    var isOver: Bool {
        switch self {
        case .ended, .failed: true
        default: false
        }
    }
}

/// The exec WebSocket's messages (internal/server/exec.go): stdin, resize and eof go up; stdout,
/// stderr, exit and error come down, their bytes in base64.
struct TermMessage: Codable, Sendable {
    var type: String
    var data: String?
    var cols: Int?
    var rows: Int?
    var code: Int?
    var message: String?
}

/// One session on GET /services/{id}/exec, the WebSocket `servera ssh` uses: the device's token on
/// the upgrade, JSON text frames both ways. A new session is a new connection; nothing is reused
/// across reconnects.
@MainActor
final class TermConnection {
    /// Bytes for the screen.
    var output: ([UInt8]) -> Void = { _ in }
    /// Where the session is, as it changes.
    var onState: (TermState) -> Void = { _ in }

    private let request: URLRequest
    private let mode: TermMode
    private var task: URLSessionWebSocketTask?
    private var receiving: Task<Void, Never>?
    private var opened = false
    private var typed = false
    private var finished = false

    init(client: APIClient, serviceID: UUID, environmentID: UUID, mode: TermMode, replica: Int, cols: Int, rows: Int) {
        var components = URLComponents(url: client.server.appending(path: "/api/v1/services/\(serviceID.uuidString)/exec"),
                                       resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.queryItems = [
            URLQueryItem(name: "environment", value: environmentID.uuidString),
            URLQueryItem(name: "mode", value: mode.rawValue),
            URLQueryItem(name: "tty", value: "1"),
            URLQueryItem(name: "replica", value: String(replica)),
            URLQueryItem(name: "cols", value: String(cols)),
            URLQueryItem(name: "rows", value: String(rows)),
        ]
        var request = URLRequest(url: components.url!)
        if let token = client.token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        self.request = request
        self.mode = mode
    }

    func start(cols: Int, rows: Int) {
        guard task == nil else { return }
        if request.url?.host() == Demo.host {
            startDemo()
            return
        }
        onState(.connecting)
        let task = Self.session.webSocketTask(with: request)
        self.task = task
        task.resume()
        receiving = Task { [weak self] in
            // The first frame goes out once the upgrade is through: its success is the open.
            do {
                try await task.send(.string(Self.encode(TermMessage(type: "resize", cols: cols, rows: rows))))
            } catch {
                self?.closed()
                return
            }
            self?.didOpen()
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    self?.handle(message)
                } catch {
                    self?.closed()
                    return
                }
            }
        }
    }

    /// What the person typed or a key of the bar sent.
    func send(_ bytes: [UInt8]) {
        guard opened, !finished else { return }
        if demo {
            demoTyped(bytes)
            return
        }
        typed = true
        post(TermMessage(type: "stdin", data: Data(bytes).base64EncodedString()))
    }

    func resize(cols: Int, rows: Int) {
        guard opened, cols > 0, rows > 0 else { return }
        post(TermMessage(type: "resize", cols: cols, rows: rows))
    }

    /// Ends the session: an end of input for the program, then the socket closed.
    func close() {
        finished = true
        receiving?.cancel()
        if opened, let task, task.state == .running {
            task.send(.string(Self.encode(TermMessage(type: "eof")))) { _ in }
        }
        task?.cancel(with: .normalClosure, reason: nil)
    }

    /// A session can sit quiet for long (a prompt waiting, a program thinking): the request timeout
    /// must not end it, so it is the server's twelve hours here.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 12 * 60 * 60
        configuration.timeoutIntervalForResource = 12 * 60 * 60
        return URLSession(configuration: configuration)
    }()

    // MARK: The demo's shell

    /// In the demo (Demo.swift) there is no container: a small shell answers a few commands, so
    /// the terminal can be tried.
    private var demo = false
    private var line: [UInt8] = []
    private static let prompt = "/app # "

    private func startDemo() {
        demo = true
        didOpen()
        output(Array("\(Self.prompt)".utf8))
    }

    private func demoTyped(_ bytes: [UInt8]) {
        for byte in bytes {
            switch byte {
            case 13, 10:
                let command = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                line = []
                var answer = Self.demoAnswer(command)
                if !answer.isEmpty { answer += "\r\n" }
                output(Array("\r\n\(answer)\(Self.prompt)".utf8))
            case 127, 8:
                guard !line.isEmpty else { continue }
                line.removeLast()
                output([8, 32, 8])
            case 3:
                line = []
                output(Array("^C\r\n\(Self.prompt)".utf8))
            default:
                guard byte >= 32 else { continue }
                line.append(byte)
                output([byte])
            }
        }
    }

    private static func demoAnswer(_ command: String) -> String {
        switch command.split(separator: " ").first.map(String.init) ?? "" {
        case "": ""
        case "ls": "Dockerfile  node_modules  package.json  public  server.js  src"
        case "pwd": "/app"
        case "whoami": "root"
        case "hostname": "worker-7c9f6d"
        case "uptime": " 11:42:07 up 3 days,  4:18,  load average: 0.08, 0.05, 0.01"
        case "ps": "PID   USER     TIME  COMMAND\r\n    1 root      0:12 node server.js\r\n   42 root      0:00 sh"
        case "env": "NODE_ENV=production\r\nPORT=8080\r\nRAILWAY_PRIVATE_DOMAIN=worker.railway.internal"
        case "exit": "This is the demo: connect your own installation for a shell in its containers."
        default: "\(command.split(separator: " ")[0]): this is the demo's shell (try ls, ps or env); your own installation opens a real one."
        }
    }

    private func didOpen() {
        guard !finished else { return }
        opened = true
        onState(.open)
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let text: String
        switch message {
        case .string(let s): text = s
        case .data(let d): text = String(decoding: d, as: UTF8.self)
        @unknown default: return
        }
        guard let m = try? JSONDecoder().decode(TermMessage.self, from: Data(text.utf8)) else { return }
        switch m.type {
        case "stdout", "stderr":
            if let data = m.data, let bytes = Data(base64Encoded: data) { output(Array(bytes)) }
        case "exit":
            let code = m.code ?? 0
            #if os(macOS)
            // Bright black, the palette's grey: SwiftTerm on the Mac draws "dim" at full strength.
            output(Array("\r\n\u{1b}[90m[session ended, exit code \(code)]\u{1b}[0m\r\n".utf8))
            #else
            output(Array("\r\n\u{1b}[2m[session ended, exit code \(code)]\u{1b}[0m\r\n".utf8))
            #endif
            finish(.ended(code: code, noShell: mode == .shell && code == 127 && !typed))
        case "error":
            finish(.failed(m.message.flatMap { $0.isEmpty ? nil : $0 } ?? "The terminal could not start."))
        default:
            break
        }
    }

    private func closed() {
        if opened {
            finish(.ended(code: nil, noShell: false))
        } else {
            // The server refuses before the upgrade (no running deployment, a database client for
            // someone who is not an admin, a replica that is gone): say what it most likely was.
            finish(.failed(mode == .db
                ? "Could not open the database client: it needs a project admin and a running database."
                : "Could not open a shell: the service may not be running, or you may not have access."))
        }
    }

    private func finish(_ state: TermState) {
        guard !finished else { return }
        finished = true
        onState(state)
    }

    /// Frames go out in the order they were made: the completion-handler send queues them.
    private func post(_ message: TermMessage) {
        guard let task else { return }
        task.send(.string(Self.encode(message))) { _ in }
    }

    private static func encode(_ message: TermMessage) -> String {
        String(decoding: (try? JSONEncoder().encode(message)) ?? Data(), as: UTF8.self)
    }
}
