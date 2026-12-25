import Foundation
import Testing
@testable import Servera

/// A program and its arguments that run without a shell (ADR 0132), in the cases of the dashboard's own tests
/// (lib/startCommand.test.ts, lib/changes.test.ts, features/service/deployment.test.ts).
@MainActor
struct StartCommandTests {
    private func config(_ deploy: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(#"{"deploy": \#(deploy)}"#.utf8)) }

    private func deployment(_ status: String, _ detail: String = "", config: String = "{}") throws -> Deployment {
        let text = try String(data: JSONEncoder().encode(detail), encoding: .utf8)!
        return try APIClient.jsonDecoder.decode(Deployment.self, from: Data("""
        {"id": "\(UUID().uuidString)", "status": "\(status)", "statusDetail": \(text), "createdAt": "2026-12-20T10:00:00Z", "config": \(config)}
        """.utf8))
    }

    /// One line, quoted as a shell needs it.
    @Test func written() {
        #expect(StartCommand.written(["/whoami", "--port", "8080", "--name=hello"]) == "/whoami --port 8080 --name=hello")
        #expect(StartCommand.written(["run", "two words", "it's", "$HOME", "*", ""]) == #"run 'two words' 'it'\''s' '$HOME' '*' ''"#)
        #expect(StartCommand.written(["a\n", "[x]", "a&b", "ü"]) == "'a\n' '[x]' 'a&b' ü")
    }

    /// A variable of the service is the shell's own, so that an edited line still has it.
    @Test func variables() {
        #expect(StartCommand.written(["--port", "${{PORT}}", "--url=http://${{ HOST }}/a b"]) == #"--port "$PORT" --url=http://"$HOST"'/a b'"#)
    }

    @Test func aCommandWins() throws {
        #expect(try StartCommand.text(config(#"{"startCommand": "npm start", "startArgs": ["/app"]}"#)) == "npm start")
        #expect(try StartCommand.text(config(#"{"startArgs": ["/app", "-v"]}"#)) == "/app -v")
        #expect(try StartCommand.text(config("{}")) == "" && StartCommand.text(.null) == "")
    }

    /// A typed line is a start command, and what runs now once it says the same again.
    @Test func typed() throws {
        let list = #"{"startArgs": ["/app", "two words"]}"#
        func typed(_ text: String, over saved: String, running: String?) throws -> [JSONValue] {
            var now = try config(saved)
            StartCommand.take(text, into: &now, running: try running.map(config))
            SettingRules.clean(&now)
            return [now["deploy.startCommand"], now["deploy.startArgs"]]
        }
        #expect(try typed("/app -v", over: list, running: list) == [.string("/app -v"), .array([])])
        #expect(try typed("/app 'two words'", over: #"{"startCommand": "/app -v"}"#, running: list) == [.null, .array([.string("/app"), .string("two words")])])
        #expect(try typed("", over: list, running: list) == [.null, .array([])])
        #expect(try typed("/app", over: list, running: nil) == [.string("/app"), .array([])])
    }

    /// A server from before the list refuses a word it does not know, so it does not get it.
    @Test func olderInstallation() throws {
        for (text, running) in [("/app", nil), ("/app", #"{"startCommand": "/app"}"#), ("", #"{"startCommand": "/app"}"#)] as [(String, String?)] {
            var now = try config(#"{"startCommand": "serve"}"#)
            StartCommand.take(text, into: &now, running: try running.map(config))
            #expect(now["deploy.startArgs"].isNull && now["deploy.startCommand"] == .text(text))
        }
    }

    /// Other settings that are saved leave the list as it is.
    @Test func isKept() throws {
        var now = try config(#"{"startArgs": ["/app"], "replicas": 2}"#)
        now["deploy.replicas"] = .number(3)
        SettingRules.clean(&now)
        #expect(now["deploy.startArgs"] == .array([.string("/app")]))
    }

    @Test func inAChange() {
        let list = JSONValue.array([.string("/app"), .string("two words")])
        #expect(ChangeWords.value("deploy.startCommand", list) == "/app 'two words'")
        #expect(ChangeWords.values("deploy.startCommand", list, .string("npm start")) == ("/app 'two words'", "npm start"))
        #expect(ChangeWords.value("source.watchPaths", .array([.string("api/**"), .string("lib/**")])) == "api/**, lib/**")
    }

    @Test func whatADeploymentRanWith() throws {
        let listed = try deployment("active", config: #"{"deploy": {"startArgs": ["/app", "two words"]}}"#)
        let said = try listed.settings(config(#"{"startCommand": "npm start"}"#)).first { $0.name == "Start command" }
        #expect(said == DeploySetting(name: "Start command", value: "/app 'two words'", now: "npm start", lang: .shell))
    }

    /// An argument uses a variable that the service does not have.
    @Test func missesAVariable() throws {
        let why = "the start command uses ${{NOPE}}, which is not a variable of this service: add one under Variables and write ${{NAME}}"
        let problem = try #require(try deployment("failed", why).problem)
        #expect(problem.title == "The start command cannot run" && problem.fix?.label == "Edit Variables")
        #expect(problem.detail == "T\(why.dropFirst()).")
    }

    @Test func inAComposeFile() throws {
        func line(_ more: String) throws -> String? {
            try APIClient.jsonDecoder.decode(ComposeService.self, from: Data("""
            {"name": "web", "slug": "web", "image": "acme/app", "managed": false, "public": "", "variables": {}\(more)}
            """.utf8)).startLine
        }
        #expect(try line(#", "startCommand": "exec /app 'two words'", "startArgs": ["/app", "two words"]"#) == "/app 'two words'")
        #expect(try line(#", "startCommand": "exec npm start""#) == "npm start")
        #expect(try line("") == nil)
    }
}
