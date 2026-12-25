import Foundation

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0
func expect<T: Equatable>(_ got: T, _ wanted: T, _ about: String) {
    checks += 1
    if got != wanted { failures += 1; print("✗ \(about): got \(got), wanted \(wanted)") }
}

// MARK: Shapes

func repo(_ name: String, branch: String? = nil, in folder: String? = nil) -> AddMeaning { .repo(AddRepoRef(repo: name, branch: branch, rootDir: folder)) }

for text in [
    "https://github.com/acme/shop", "https://github.com/acme/shop/", "https://github.com/acme/shop.git", "http://www.github.com/acme/shop", "github.com/acme/shop",
    "https://github.com/acme/shop/issues/12", "https://github.com/acme/shop/blob/main/README.md", "https://github.com/acme/shop?tab=readme-ov-file#install",
    "git@github.com:acme/shop.git", "ssh://git@github.com/acme/shop.git", "git clone https://github.com/acme/shop.git",
    "$ git clone --depth 1 https://github.com/acme/shop.git my-shop", "gh repo clone acme/shop",
] { expect(AddUnderstand.read(text).contains(repo("acme/shop")), true, text) }

for (text, wanted) in [
    ("https://github.com/acme/shop/tree/next", [repo("acme/shop", branch: "next")]),
    ("https://github.com/acme/shop/tree/main/apps/web", [repo("acme/shop", branch: "main", in: "apps/web")]),
    ("https://gitlab.com/acme/platform/api/-/tree/main/cmd", [repo("https://gitlab.com/acme/platform/api", branch: "main", in: "cmd")]),
    ("https://codeberg.org/acme/shop/src/branch/main/web", [repo("https://codeberg.org/acme/shop", branch: "main", in: "web")]),
    ("https://git.example.com/ops/runbooks.git", [repo("https://git.example.com/ops/runbooks")]),
    ("http://gitea.lan:3000/ops/runbooks", [repo("http://gitea.lan:3000/ops/runbooks")]),
    ("gitlab.com/acme/api", [repo("https://gitlab.com/acme/api")]),
    ("git@gitlab.com:acme/platform/api.git", [repo("https://gitlab.com/acme/platform/api")]),
    ("traefik/whoami", [repo("traefik/whoami"), .image("traefik/whoami")]),
    ("Acme/Shop", [repo("Acme/Shop")]),
    ("https://hub.docker.com/_/nginx", [.image("nginx")]),
    ("https://hub.docker.com/r/traefik/whoami/tags", [.image("traefik/whoami")]),
    ("https://quay.io/repository/acme/api", [.image("quay.io/acme/api")]),
    ("docker pull nginx:1.27", [.image("nginx:1.27")]),
    ("$ docker pull --quiet nginx", [.image("nginx")]),
    ("name: shop\nservices:\n  web:\n    image: nginx\n", [.compose(content: "name: shop\nservices:\n  web:\n    image: nginx\n", url: nil)]),
    ("https://github.com/acme/shop/blob/main/compose.yaml", [.compose(content: nil, url: "https://github.com/acme/shop/blob/main/compose.yaml")]),
    ("https://example.com/docker-compose.yml", [.compose(content: nil, url: "https://example.com/docker-compose.yml")]),
] as [(String, [AddMeaning])] { expect(AddUnderstand.read(text), wanted, text) }

for text in ["nginx:1.27", "ghcr.io/acme/api:latest", "registry.lan:5000/acme/api", "traefik/whoami:v1.10", "nginx@sha256:" + String(repeating: "a", count: 64), "quay.io/acme/api"] {
    expect(AddUnderstand.read(text), [.image(text)], text)
}
for text in ["", "  ", "wordpress", "postgres 16", "a blog with comments", "https://github.com/acme", "line one\nline two", "https://hub.docker.com/"] { expect(AddUnderstand.read(text), [], text) }

// MARK: Commands that run an image

func file(_ command: String) -> String { AddRun.read(command)?.content ?? "" }
let kuma = AddRun.read("docker run -d --restart=always -p 3001:3001 -v uptime-kuma:/app/data --name uptime-kuma louislam/uptime-kuma:1")
expect(kuma?.image, "louislam/uptime-kuma:1", "the image that runs")
expect(kuma?.content, """
services:
  uptime-kuma:
    image: "louislam/uptime-kuma:1"
    ports:
      - "3001:3001"
    volumes:
      - "uptime-kuma:/app/data"
    restart: "always"
volumes:
  uptime-kuma:

""", "the file that starts the same")
expect(file(#"""
$ sudo docker run -it -dp 8080:80 \
  -e GREETING="hello world" -e 'PRICE=$5' -e EMPTY= \
  --memory 512m -m1g nginx:1.27 nginx -g 'daemon off;'
"""#), """
services:
  nginx:
    image: "nginx:1.27"
    command:
      - "nginx"
      - "-g"
      - "daemon off;"
    ports:
      - "8080:80"
    environment:
      GREETING: "hello world"
      PRICE: "$$5"
      EMPTY: ""
    mem_limit: "1g"

""", "several lines, quotes and short options in one")
expect(file(#"docker run --entrypoint /app acme/app --name "two words""#), """
services:
  app:
    image: "acme/app"
    entrypoint:
      - "/app"
    command:
      - "--name"
      - "two words"

""", "another entrypoint, without a shell as well")
expect(file(#"docker run --entrypoint "" acme/app /app"#).contains("entrypoint:\n      - \"\"\n    command:\n      - \"/app\"\n"), true, "no entrypoint")
let block = "# Create the volume\ndocker volume create data\ndocker run -d \\\n  -v data:/data \\\n  acme/app:2\ndocker logs -f app"
expect(AddRun.line(in: block), "docker run -d -v data:/data acme/app:2", "among other lines")
expect(AddRun.read(block)?.image, "acme/app:2", "among other lines")
for rest in ["&& docker ps", "; docker logs web", "| tee log", "> /dev/null", "# starts the web server", "&"] {
    expect(file("docker run -d nginx \(rest)"), "services:\n  nginx:\n    image: \"nginx\"\n", rest)
}
expect(file(#"docker run -e "Q=a && b; c" -e COLOR=#fff nginx"#).contains("Q: \"a && b; c\"\n      COLOR: \"#fff\""), true, "signs in quotes")
expect(file("docker run alpine echo $(date) done").contains("command:\n      - \"echo\"\n      - \"done\""), true, "a word the shell works out")
expect(file(#"docker run -e SECRET_KEY=$(openssl rand -hex 32) -e API_KEY -e "URL=$URL" --user $(id -u):$(id -g) acme/app"#), """
services:
  app:
    image: "acme/app"
    environment:
      SECRET_KEY: "${SECRET_KEY}"
      API_KEY: "${API_KEY}"
      URL: "$URL"

""", "what only another shell knows is asked for")
for (options, wanted) in [
    ("-v $(pwd)/html:/usr/share/nginx/html:ro", ["./html:/usr/share/nginx/html:ro"]),
    (#"-v "$HOME/data":/data -v ${PWD}:/app -v /cache -v $(git rev-parse --show-toplevel)/etc:/etc/app"#, [".:/data", ".:/app", "/cache", ".:/etc/app"]),
    ("--mount type=volume,source=db,target=/var/lib/db --mount type=bind,src=/srv,dst=/srv", ["db:/var/lib/db", "/srv:/srv"]),
] { expect(file("docker run \(options) nginx").contains("    volumes:\n" + wanted.map { "      - \"\($0)\"\n" }.joined()), true, options) }
let bare = file("docker run --privileged --network host --cap-add=NET_ADMIN --device /dev/dri --gpus all --init --pull always acme/app")
for line in ["network_mode: \"host\"", "privileged: true", "- \"NET_ADMIN\"", "- \"/dev/dri\"", "gpus: \"all\""] { expect(bare.contains(line), true, line) }
for text in ["docker run", "docker run -d", "docker run -p 80:80", "docker ps", "run nginx"] { expect(AddUnderstand.read(text), [], text) }
if case .compose(_, _, let image)? = AddUnderstand.read("docker run -d nginx").first { expect(image, "nginx", "docker run -d nginx") } else { expect(false, true, "docker run -d nginx") }

// MARK: Schedules

for (text, cron, name) in [
    ("every 5 minutes", "*/5 * * * *", "Every 5 minutes"), ("10m", "*/10 * * * *", "Every 10 minutes"), ("every minute", "* * * * *", "Every minute"),
    ("every half hour", "*/30 * * * *", "Every 30 minutes"), ("hourly", "0 * * * *", "Hourly"), ("every 60 minutes", "0 * * * *", "Hourly"),
    ("every 6 hours", "0 */6 * * *", "Every 6 hours"), ("daily", "0 3 * * *", "Daily at 03:00"), ("every day at 9", "0 9 * * *", "Daily at 09:00"),
    ("at 21:45", "45 21 * * *", "Daily at 21:45"), ("9:30pm", "30 21 * * *", "Daily at 21:30"), ("every night at midnight", "0 0 * * *", "Daily at 00:00"),
    ("noon", "0 12 * * *", "Daily at 12:00"), ("weekdays at 8.15", "15 8 * * 1-5", "Weekdays at 08:15"), ("weekends", "0 3 * * 6,0", "Weekends at 03:00"),
    ("every monday at 10 am", "0 10 * * 1", "Mondays at 10:00"), ("on fridays", "0 3 * * 5", "Fridays at 03:00"), ("weekly", "0 3 * * 1", "Mondays at 03:00"),
    ("monthly", "0 3 1 * *", "Monthly on the 1st at 03:00"), ("on the 15th of the month at 7", "0 7 15 * *", "Monthly on the 15th at 07:00"),
] { expect(AddSchedule.read(text, ahead: 0), AddSchedule(cron: cron, name: name), text) }
// An hour in words is the person's own, and the server's is UTC.
for (text, ahead, cron) in [
    ("weekdays at 8", 60, "0 7 * * 1-5"), ("weekdays at 8", -300, "0 13 * * 1-5"), ("daily at 9", 330, "30 3 * * *"), ("weekdays at 0:30", 60, "30 23 * * 0-4"),
    ("weekdays at 22", -300, "0 3 * * 2-6"), ("weekends at 1", 180, "0 22 * * 5,6"), ("weekends at 22", -300, "0 3 * * 0,1"), ("sundays at 1", 180, "0 22 * * 6"),
    ("on the 15th at 1", 180, "0 22 14 * *"), ("on the 15th at 22", -300, "0 3 16 * *"),
] { expect(AddSchedule.read(text, ahead: ahead), AddSchedule(cron: cron, name: AddSchedule.read(text, ahead: 0)!.name), "\(text), \(ahead) ahead") }
for (text, ahead, cron, name) in [
    ("weekdays at 8 utc", 60, "0 8 * * 1-5", "Weekdays at 08:00"), ("on the 1st at 1", 180, "0 1 1 * *", "Monthly on the 1st at 01:00"), ("on the 28th at 22", -300, "0 22 28 * *", "Monthly on the 28th at 22:00"),
] { expect(AddSchedule.read(text, ahead: ahead), AddSchedule(cron: cron, name: name, utc: true), "\(text), \(ahead) ahead") }
for cron in ["*/15 * * * *", "0 3 * * 1-5", "5,35 8-18 * * mon-fri", "0 0 1 jan *", "0 */2 * * *"] { expect(AddSchedule.read(cron, ahead: 60)?.cron, cron, cron); expect(AddSchedule.read(cron, ahead: 60)?.name, cron, cron) }
expect(AddSchedule.read("0 3 * * 1-5", ahead: 60)?.utc, true, "an hour of cron is UTC's")
expect(AddSchedule.read("*/15 * * * *", ahead: 60)?.utc, false, "nobody's clock says other minutes")
expect(AddSchedule.read("@daily")?.cron, "0 0 * * *", "@daily")
for text in ["", "soon", "every 7 minutes", "every 0 minutes", "61 * * * *", "0 3 * * 7", "0 3 * mon *", "* * * *", "at 25:00", "13pm", "every blue moon", "mongo", "sunflower", "su"] { expect(AddSchedule.read(text), nil, text) }
expect(AddSchedule.presets(ahead: 60).map(\.name), ["Every 15 minutes", "Hourly", "Daily at 03:00", "Mondays at 03:00"], "presets")
let nightly = AddSchedule(cron: "0 3 * * *", name: "")
for (offset, there) in [(180, "06:00"), (-300, "22:00"), (330, "08:30"), (0, nil)] as [(Int, String?)] { expect(nightly.local(ahead: offset), there, "3:00 at \(offset)") }
expect(AddSchedule(cron: "0 * * * *", name: "").local(ahead: 180), nil, "hourly has no hour")

// MARK: Names and the prompt

expect(AddNames.code("acme/shop"), "shop", "a repository's name")
expect(AddNames.code("https://gitlab.com/acme/ops/collector.git"), "collector", "an address's name")
expect(AddNames.code("acme/platform", in: "apps/web"), "web", "a folder's name")
for (image, name) in [("nginx", "nginx"), ("ghcr.io/acme/web:1.2", "web"), ("localhost:5000/web@sha256:0123", "web")] { expect(AddNames.image(image), name, image) }
expect(AddNames.free("api", among: ["web"]), "api", "a free name")
expect(AddNames.free("api", among: ["Api", "api-2"]), "api-3", "a third")
expect(AddNames.free("MySQL", among: ["MySQL"]), "MySQL 2", "a second")

// A name is cut to what the server takes.
let long = AddNames.host("http://internal-my-load-balancer-1234567890.eu-central-1.elb.amazonaws.com/jobs")
expect(long.count, 67, "a load balancer's host")
// The 64th letter is a dot. Neither that nor a hyphen is left at the cut, also before a number.
let first = AddNames.free(long, among: [])
expect(first, String(long.prefix(63)), "without the dot at the cut")
expect(AddNames.free(long, among: [first]), "\(long.prefix(62))-2", "a second, as long")
func letters(_ letter: String, _ n: Int) -> String { String(repeating: letter, count: n) }
expect(AddNames.free("\(letters("a", 62)).-example.com", among: []), letters("a", 62), "without what joins at the cut")
expect(AddNames.free("\(letters("a", 61)).example.com", among: ["\(letters("a", 61)).ex"]), "\(letters("a", 61))-2", "without a dot before the number")
expect(AddNames.free(letters("b", 64), among: [letters("b", 64)] + (2...9).map { "\(letters("b", 62))-\($0)" }), "\(letters("b", 61))-10", "a tenth")
expect(AddNames.host("https://example.com./jobs"), "example.com", "a host that ends with a dot")

// MARK: A request

for url in ["https://api.example.com/jobs/daily", "http://localhost:3000", "https://a.dev/ü?q=1#top"] { expect(AddRequest.read(url), url, url) }
expect(AddRequest.read(" api.example.com/jobs "), "https://api.example.com/jobs", "without its scheme")
expect(AddRequest.read("api.servera.internal:8080/jobs"), "http://api.servera.internal:8080/jobs", "in the private network")
expect(AddRequest.read("internal.example.com/jobs"), "https://internal.example.com/jobs", "only called internal")
for wrong in ["ftp://a.dev", "not a url", "shop", "", "https://", "https://a.dev:99999", "https://a.dev:port"] { expect(AddRequest.read(wrong), nil, wrong) }
expect(AddRequest.saysItself("HTTPS://a.dev") && !AddRequest.saysItself("a.dev"), true, "a scheme")
let origin = "https://servera.example.com"
expect(AddPrompt.text(" a page that counts days ", origin: origin).contains("deploy it on Servera (\(origin)): a page that counts days\n"), true, "the wish")
expect(AddPrompt.text("", origin: origin, project: "Storefront").contains("open the project \"Storefront\""), true, "the project")
expect(AddPrompt.text("", origin: origin).contains("deploy this directory"), true, "the code at hand")

// MARK: Finding, in the catalogue there is today

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let templates: [AddTemplate] = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }.compactMap { at in
    guard let file = try? String(contentsOf: at.appending(path: "compose.yaml"), encoding: .utf8), let head = AddPattern(#"(?m)^x-servera:\n((?:[ #].*\n|\n)+)"#).first(in: file)?[1] else { return nil }
    func said(_ key: String) -> String { AddPattern("(?m)^  \(key): *(?:\"(.*)\"|'(.*)'|(.*))$").first(in: head)?.dropFirst().compactMap { $0 }.first ?? "" }
    return said("retired").isEmpty ? AddTemplate(key: at.lastPathComponent, name: said("name"), description: said("description"), category: said("category")) : nil
}
expect(templates.count > 70, true, "reads the catalogue (\(templates.count))")

func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
let all = AddCatalogue(
    databases: [
        AddDatabase(key: "postgres", name: "PostgreSQL", versions: ["18", "17", "16"]), AddDatabase(key: "valkey", name: "Redis (Valkey)", versions: ["9", "8"]),
        AddDatabase(key: "redis", name: "Redis", versions: ["8.2", "8.12"]), AddDatabase(key: "mysql", name: "MySQL", versions: ["9.7", "8.4"]),
        AddDatabase(key: "mariadb", name: "MariaDB", versions: ["12.3", "11.8"]), AddDatabase(key: "mongo", name: "MongoDB"),
    ],
    templates: templates,
    repos: [
        AddRepo(fullName: "acme/api", pushedAt: date("2026-12-01T00:00:00Z"), provider: "github"), AddRepo(fullName: "acme/shop", pushedAt: date("2026-12-20T00:00:00Z"), provider: "github"),
        AddRepo(fullName: "alexm/shop-theme", pushedAt: date("2026-12-21T00:00:00Z"), provider: "github"),
        AddRepo(fullName: "platform/collector", cloneUrl: "https://gitlab.com/platform/collector.git", pushedAt: date("2026-11-01T00:00:00Z"), provider: "gitlab"),
    ],
    runtimes: [AddRuntime(key: "node", name: "Node.js"), AddRuntime(key: "bun", name: "Bun"), AddRuntime(key: "python", name: "Python"), AddRuntime(key: "go", name: "Go")])

func said(_ f: AddFound) -> String {
    switch f {
    case .repo(let ref, _): ref.repo
    case .image(let image): image
    case .compose: "compose"
    case .choice(let choice): "the choice \(choice.rawValue)"
    case .database(let d, let version): [d.key, version].compactMap { $0 }.joined(separator: " ")
    case .template(let t): t.key
    case .function(let r): "\(r.key) function"
    case .prompt: "prompt"
    }
}
func answers(_ text: String) -> [String] { AddFind.find(text, in: all, home: false).map(said) }

for (text, first) in [
    ("wordpress", "wordpress"), ("Word Press", "wordpress"), ("uptime kuma", "uptime-kuma"), ("slack", "mattermost"), ("sentry", "glitchtip"), ("password manager", "vaultwarden"),
    ("workflow automation", "n8n"), ("worpress", "wordpress"), ("postgres", "postgres 18"), ("postgres 16", "postgres 16"), ("postgres:16", "postgres 16"), ("pg", "postgres 18"),
    ("mongo", "mongo"), ("redis", "valkey 9"), ("mysql 8.4", "mysql 8.4"), ("s3", "the choice bucket"), ("docker compose", "the choice compose"), ("github", "the choice git"),
    ("cron", "the choice cron"), ("railway", "the choice railway"), ("python function", "python function"), ("golang", "go function"), ("shop", "acme/shop"), ("acme/sh", "acme/shop"),
    ("collector", "https://gitlab.com/platform/collector.git"), ("acme/shop", "acme/shop"), ("https://github.com/acme/shop", "acme/shop"), ("nginx", "nginx"), ("nginx:1.27", "nginx:1.27"),
    ("ghcr.io/acme/web", "ghcr.io/acme/web"), ("an app where my team votes on lunch", "prompt"), ("frobnicator", "frobnicator"), ("Frobnicator", "frobnicator"), ("home-assistant", "home-assistant"),
    ("my-tool", "my-tool"), ("postgres-exporter", "postgres-exporter"), ("password-manager", "vaultwarden"), ("node.js", "node function"), ("müzik", "prompt"),
    ("weekdays at 8", "the choice cron"),
] { expect(answers(text).first, first, text) }
expect(answers("analytics").prefix(4).sorted(), ["matomo", "metabase", "superset", "umami"], "analytics")
expect(answers("a blog").prefix(2).sorted(), ["ghost", "wordpress"], "a blog")
expect(answers("  "), [], "nothing typed")
expect(answers("postgres"), ["postgres 18", "postgres 17", "postgres 16"], "every major")
expect(answers("postgres 16"), ["postgres 16"], "the major asked for")
expect(answers("postgres 12"), ["postgres 18", "postgres 17", "postgres 16"], "a major there is not")
expect(AddFind.databases(all.databases, "").map(\.version), ["18", "9", "8.2", "9.7", "12.3", nil], "the newest of each")
for text in ["acme/shop", "https://github.com/acme/shop.git", "git@github.com:acme/shop.git"] {
    if case .repo(_, let known?) = AddFind.find(text, in: all, home: false)[0] { expect(known.fullName, "acme/shop", text) } else { expect(false, true, "\(text) is known") }
}
if case .repo(let ref, nil) = AddFind.find("acme/unknown", in: all, home: false)[0] { expect(ref.repo, "acme/unknown", "an unknown one") } else { expect(false, true, "acme/unknown is not known") }
expect(AddFind.repos(all.repos, "").map(\.fullName), ["alexm/shop-theme", "acme/shop", "acme/api", "platform/collector"], "by push")
expect(AddFind.repos(all.repos, "acme").map(\.fullName), ["acme/shop", "acme/api"], "by owner")
for (product, template) in ["notion": "outline", "airtable": "baserow", "zapier": "activepieces", "trello": "kanboard", "1password": "vaultwarden", "mailchimp": "listmonk", "bitly": "shlink", "supabase": "directus"] {
    expect(AddFind.templates(templates, product).contains { $0.key == template }, true, product)
}
// What the workspace saved stands before the installation's own, by its name and never by its ID.
let shop = SavedTemplate(id: UUID(uuidString: "01A2835F-B0C4-7A52-9D1E-3F6A8C2B7E10")!, name: "WordPress", description: "", services: [.init(name: "blog"), .init(name: "db")], asks: [])
expect(shop.listed.description, "blog, db", "what is in it says what it is")
do {
    var mine = all
    mine.templates.insert(shop.listed, at: 0)
    expect(AddFind.find("wordpress", in: mine, home: false).prefix(2).map(said), [shop.listed.key, "wordpress"], "the saved one first")
    expect(AddFind.templates(mine.templates, "").first?.key, shop.listed.key, "first in the list")
    expect(AddFind.templates(mine.templates, "01a2835f").map(\.key), [], "not by its ID")
}
let line = AddPattern(#"^[\p{Lu}\d].*[^,.:;]$"#)
for t in templates {
    let short = AddFind.inShort(t)
    expect(short.count <= 56 && line.fits(short), true, "\(t.key): \(short)")
}

// Every letter typed is answered before the next one comes.
let clock = ContinuousClock()
let many = AddCatalogue(databases: all.databases, templates: templates, repos: (0..<400).map { AddRepo(fullName: "acme/service-\($0)", pushedAt: .now) }, runtimes: all.runtimes)
_ = AddFind.find("warm", in: many, home: true)
let took = clock.measure { for text in ["w", "wo", "wor", "word", "wordp", "wordpr", "wordpre", "wordpres", "wordpress", "a blog for my shop"] { _ = AddFind.find(text, in: many, home: true) } } / 10
print("\(checks - failures) of \(checks) hold; a letter takes \(took)")
exit(failures == 0 ? 0 : 1)
