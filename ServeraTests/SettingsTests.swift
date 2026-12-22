import Testing
@testable import Servera

/// A service's settings: where their addresses lead, what is written, and what a field takes.
@MainActor
struct SettingsTests {
    /// The names sections had before still lead to what they named, and a link to one of several
    /// settings behind a row leads to that row.
    @Test func addresses() {
        func leads(_ kind: String, _ section: String?, _ target: String? = nil) -> String {
            let (pane, row) = SettingPane.of(kind, section, target: target)
            return "\(pane.rawValue)/\(row ?? "")"
        }
        #expect(leads("app", nil) == "general/")
        #expect(leads("app", "networking", "private") == "networking/private")
        #expect(leads("app", "storage") == "scale/volume")
        #expect(leads("app", "build") == "source/build.builder")
        #expect(leads("app", "danger") == "general/delete")
        #expect(leads("app", "deploy", "deploy.liveness") == "deploy/deploy.healthcheckPath")
        #expect(leads("app", "nothing") == "general/")
        #expect(leads("database", "networking") == "general/public")
        #expect(leads("database", "storage") == "general/volume")
        #expect(leads("database", "scale", "deploy.resources.memoryMB") == "general/deploy.resources.memoryMB")
        #expect(leads("database", "general") == "general/")
        #expect(SettingPane.title("deploy") == "Running")
    }

    /// Settings are written whole: what has no meaning for the source goes, and a default that was
    /// put back is no change.
    @Test func written() {
        var config = JSONValue.object(["source": .object(["type": .string("image"), "image": .string("nginx"), "repo": .string("acme/shop"), "autoDeploy": .bool(true)]),
                                       "deploy": .object(["replicas": .number(1), "startCommand": .string("")]), "own": .string("kept")])
        SettingRules.clean(&config)
        #expect(config["source.repo"].isNull && config["source.autoDeploy"].bool == false && config["deploy.startCommand"].isNull)
        #expect(config["own"].string == "kept")
        #expect(!SettingRules.isSet(config, "deploy.replicas"))
        SettingRules.putBack(&config, deployed: .object([:]))
        #expect(config["deploy.replicas"].isNull)
    }

    @Test func fields() {
        #expect(SettingCheck.memory("1.5 GB") == 1536 && SettingCheck.memory("512") == 512 && SettingCheck.memory("2") == 2048)
        #expect(SettingCheck.memoryText(1536) == "1.5 GB" && SettingCheck.processors("500m") == 0.5)
        #expect(SettingCheck.whole(1...50)("51") != nil && SettingCheck.whole(1...50)("") == nil)
        #expect(SettingCheck.asDomain("https://Shop.acme.dev/cart") == "shop.acme.dev")
        #expect(SettingCheck.domain("shop acme") != nil && SettingCheck.mountPath("/") != nil)
        #expect(GitMark.provider(of: "https://gitlab.example.com/a/b") == "gitlab" && GitMark.provider(of: "https://git.example.com/a/b") == nil)
        #expect(Schedule.isValid("30 6 * * 1-5") && !Schedule.isValid("61 * * * *"))
    }
}
