import Testing
@testable import Servera

/// A service's settings: where their addresses lead, what is written, and what a field takes.
@MainActor
struct SettingsTests {
    /// The names sections had before still lead to what they named, and a link to one of several
    /// settings behind a row leads to that row.
    @Test func addresses() {
        func leads(_ kind: String, _ section: String?, _ target: String? = nil) -> String {
            let (part, row) = SettingPart.of(kind, section, target: target)
            return "\(part?.rawValue ?? "top")/\(row ?? "")"
        }
        #expect(leads("app", nil) == "top/")
        #expect(leads("app", "general", "icon") == "top/icon")
        #expect(leads("app", "networking") == "networking/")
        #expect(leads("app", "networking", "private") == "networking/private")
        #expect(leads("app", "storage") == "scale/volume")
        #expect(leads("app", "build") == "source/build.builder")
        #expect(leads("app", "danger") == "top/delete")
        #expect(leads("app", "deploy", "deploy.liveness") == "deploy/deploy.healthcheckPath")
        #expect(leads("app", "nothing") == "top/")
        #expect(leads("database", "networking") == "top/public")
        #expect(leads("database", "storage") == "top/volume")
        #expect(leads("database", "scale", "deploy.resources.memoryMB") == "top/deploy.resources.memoryMB")
        #expect(leads("database", "general") == "top/")
        #expect(SettingPart.deploy.label == "Running")
    }

    /// Settings are written whole: what has no meaning for the source goes, and a default that was
    /// put back is no change.
    @Test func written() {
        var config = JSONValue.object(["source": .object(["type": .string("image"), "image": .string("nginx"), "repo": .string("acme/shop"), "autoDeploy": .bool(true)]),
                                       "deploy": .object(["replicas": .number(1), "startCommand": .string("")]), "own": .string("kept")])
        SettingRules.clean(&config)
        #expect(config["source.repo"].isNull && config["source.autoDeploy"].bool == false && config["deploy.startCommand"].isNull)
        #expect(config["own"].string == "kept")
        config["source.autoUpdate"] = .object(["fromHour": .number(2)])
        SettingRules.clean(&config)
        #expect(!config["source.autoUpdate"].isNull)
        config["source.type"] = .string("repo")
        SettingRules.clean(&config)
        #expect(config["source.autoUpdate"].isNull, "the next image was not asked about")
        #expect(!SettingRules.isSet(config, "deploy.replicas"))
        SettingRules.putBack(&config, deployed: .object([:]))
        #expect(config["deploy.replicas"].isNull)
    }

    @Test func fields() {
        #expect(SettingCheck.memory("1.5 GB") == 1536 && SettingCheck.memory("512") == 512 && SettingCheck.memory("2") == 2048)
        #expect(SettingCheck.memoryText(1536) == "1.5 GB" && SettingCheck.processors("500m") == 0.5)
        #expect(SettingCheck.whole(1...50)("51") != nil && SettingCheck.whole(1...50)("") == nil)
        #expect(SettingCheck.address("https://Shop.acme.dev/cart").hostname == "shop.acme.dev")
        #expect(SettingCheck.domain("shop acme") != nil && SettingCheck.mountPath("/") != nil)
        #expect(GitMark.provider(of: "https://gitlab.example.com/a/b") == "gitlab" && GitMark.provider(of: "https://git.example.com/a/b") == nil)
        #expect(SettingCheck.address("shop.acme.dev:8080") == ("shop.acme.dev", "8080"))
        #expect(SettingCheck.address("http://shop.acme.dev:8080/cart") == ("shop.acme.dev", "8080") && SettingCheck.hasScheme("http://shop.acme.dev"))
        #expect(SettingCheck.address("*.Bücher.example.").hostname == "*.xn--bcher-kva.example")
        #expect(SettingCheck.domain(SettingCheck.address("mü ller.example").hostname) != nil)
        #expect(SettingCheck.image("https://hub.docker.com/_/nginx") == nil && SettingCheck.image("docker pull acme/api:2") == nil && SettingCheck.image("UPPER") != nil)
        #expect(Schedule.said("30 6 * * 1-5") == "Weekdays at 06:30 UTC" && Schedule.said("0 3 * * *") == "Daily at 03:00 UTC")
        #expect(Schedule.said("5,7 3 * * *") == nil && Schedule.said("@daily") == "Daily at 00:00 UTC" && Schedule.said("@every 90m") == nil)
        #expect(Schedule.isValid("30 6 * * 1-5") && !Schedule.isValid("61 * * * *"))
    }
}
