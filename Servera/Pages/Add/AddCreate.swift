import Foundation

// Makes what was chosen, deploys it and opens it: in the open project, or in a new one named after it.
extension AddModel {
    enum Starter: String { case http, webhook, cron }

    private struct Made: Decodable, Sendable { let id: UUID; var name: String? }

    /// What was made, and where it opens when it is one thing.
    private struct Filled {
        var services: [Made] = []
        var place: ServicePlace = .overview
        var deployment: UUID?
    }

    // MARK: The things

    func makeRepo(_ code: AddRepoRef) async throws { try await run(AddNames.code(code.repo), [from(code)]) }

    /// Every app of one repository, each from its own folder.
    func makeApps(_ code: AddRepoRef, _ folders: [String]) async throws {
        try await run(AddNames.code(code.repo), folders.map { folder in
            var one = code
            one.rootDir = folder.isEmpty ? nil : folder
            return from(one)
        })
    }

    func makeImage(_ image: String) async throws { try await run(AddNames.image(image), [from(image)]) }

    func makeJob(_ job: AddJob, _ schedule: String) async throws {
        switch job {
        case .function(let runtime): try await run(AddNames.random(), [from(runtime, .cron, schedule)], opens: .code)
        case .repo(let code): try await run(AddNames.code(code.repo, in: code.rootDir), [from(code, schedule)])
        case .image(let image, let command): try await run(AddNames.image(image), [from(image, schedule, command)])
        // It opens where its headers and its body are written.
        case .request(let url, let method):
            let source = AddNewService.Source(type: "http", request: .init(url: url, method: method), autoDeploy: false)
            try await run(AddNames.random(), [AddNewService(name: AddNames.host(url), source: source, cronSchedule: schedule)], opens: .settings)
        }
    }

    /// From a starter it opens on its code, which is what there is to do next.
    func makeFunction(_ runtime: AddRuntime, _ starter: Starter) async throws { try await run(AddNames.random(), [from(runtime, starter)], opens: .code) }

    func makeFunction(_ runtime: AddRuntime, of code: AddRepoRef) async throws {
        let source = AddNewService.Source(type: "code", repo: code.repo, branch: code.branch, rootDir: code.rootDir, runtime: runtime.key, autoDeploy: true)
        try await run(AddNames.code(code.repo), [AddNewService(name: AddNames.code(code.repo, in: code.rootDir), source: source)])
    }

    // Databases, buckets and templates deploy themselves.
    func makeDatabase(_ database: AddDatabase, _ version: String?) async throws {
        try await put(database.name) { at in Filled(services: try await self.add([AddNewService(name: database.name, template: database.key, version: version)], at)) }
    }

    func makeBucket() async throws {
        try await put("storage", called: "Bucket") { at in Filled(services: try await self.add([AddNewService(name: "Bucket", template: "bucket")], at)) }
    }

    func makeTemplate(_ template: AddTemplate) async throws {
        try await put(template.name) { at in try await self.deploying(self.client.call("POST", "/projects/\(at.project)/stacks/\(template.key)"), at) }
    }

    /// A project the workspace saved, with the values it was saved without.
    func makeSaved(_ template: SavedTemplate, _ given: [String: String] = [:]) async throws {
        try await put(template.name) { at in
            try await self.deploying(self.client.call("POST", "/projects/\(at.project)/templates/\(template.id)", body: ["answers": template.answers(given)]), at)
        }
    }

    func makeCompose(_ name: String, _ content: String) async throws {
        try await put(name) { at in try await self.deploying(self.client.call("POST", "/projects/\(at.project)/compose", body: ["content": content]), at) }
    }

    /// An empty service in a project; at home, an empty project.
    func makeEmpty(_ name: String = "") async throws {
        try await put(name, called: home ? nil : "service") { at in self.home ? Filled() : Filled(services: try await self.add([AddNewService(name: "service")], at)) }
    }

    // MARK: How

    private func from(_ code: AddRepoRef, _ schedule: String? = nil) -> AddNewService {
        AddNewService(name: AddNames.code(code.repo, in: code.rootDir), source: .init(type: "repo", repo: code.repo, branch: code.branch, rootDir: code.rootDir, autoDeploy: true), cronSchedule: schedule)
    }

    private func from(_ image: String, _ schedule: String? = nil, _ command: String? = nil) -> AddNewService {
        AddNewService(name: AddNames.image(image), source: .init(type: "image", image: image, autoDeploy: false), startCommand: command, cronSchedule: schedule)
    }

    private func from(_ runtime: AddRuntime, _ starter: Starter, _ schedule: String? = nil) -> AddNewService {
        let name = switch starter { case .http: "function"; case .webhook: "webhook"; case .cron: "cron" }
        return AddNewService(name: name, source: .init(type: "code", runtime: runtime.key, autoDeploy: false), starter: starter.rawValue, cronSchedule: schedule)
    }

    private struct At: Sendable {
        let project: UUID
        let environment: UUID
        var query: [String: String] { ["environment": environment.uuidString] }
    }

    /// Makes the project first, at home. When filling it fails it is there and empty: it opens, and the
    /// same choice can be made in it. `called`: what is made, where the project would have another name.
    private func put(_ name: String, called: String? = nil, _ fill: (At) async throws -> Filled) async throws {
        let here = still()
        let id: UUID
        var filled = Filled()
        do {
            if let project {
                guard let environment = project.environmentID else { throw APIError(status: 0, message: nil) }
                id = project.id
                filled = try await fill(At(project: id, environment: environment))
            } else {
                struct Body: Encodable, Sendable { let name: String; let workspaceId: UUID? }
                let made: HomeCreatedProject = try await client.call("POST", "/projects", body: Body(name: name, workspaceId: workspace?.id))
                id = made.project.id
                do { filled = try await fill(At(project: id, environment: made.environment.id)) } catch {
                    toasts.fail("The project was created, but adding to it failed: \(error.localizedDescription)")
                }
            }
        } catch {
            // Where it would be said, nobody is any more.
            if here() || error is CancellationError { throw error }
            return toasts.fail("\(called ?? name) could not be created: \(error.localizedDescription)")
        }
        await open(id, filled, here: here)
    }

    /// The map has the new service before it is shown, so its page opens at once. Someone who went on to
    /// something else meanwhile is only told.
    private func open(_ id: UUID, _ filled: Filled, here: () -> Bool) async {
        let project = model.open(id)
        async let projects: Void = model.load()
        async let map: Void = project.load()
        _ = await (projects, map)
        let service = filled.services.count == 1 ? filled.services[0].id : nil
        let environment = self.project == nil ? nil : route.place.environment
        let go = { [route] in
            route.arrive(at: HomeCreated(projectID: id, environmentID: environment, serviceID: service), on: filled.place, deployment: filled.deployment)
        }
        if here() {
            asking = nil
            naming = false
            done()
            go()
        } else {
            let name = service.flatMap { project.item($0)?.service.name } ?? model.project(id)?.name ?? "It"
            toasts.show("\(name) was created", action: "Open", perform: go)
        }
    }

    private func add(_ things: [AddNewService], _ at: At) async throws -> [Made] {
        if let project, project.services == nil { await project.loadServices() }
        let there = project?.services ?? []
        var names = there.map(\.service.name)
        let placed = MapLayout.positions(there.map(MapLayout.Item.init)).values
        let free = CGPoint(x: placed.map(\.x).max().map { $0 + MapLayout.step } ?? 0, y: placed.map(\.y).min() ?? 0)
        var made: [Made] = []
        for (i, thing) in things.enumerated() {
            var service = thing
            service.canvasX = (free.x + CGFloat(i) * MapLayout.step).rounded()
            service.canvasY = free.y.rounded()
            do { made.append(try await create(service, at, &names)) } catch {
                // What is there already is deployed and shown; nothing is made twice by trying again.
                if made.isEmpty { throw error }
                toasts.fail("Only \(made.count) of \(things.count) services were created: \(error.localizedDescription)")
                return made
            }
        }
        return made
    }

    /// Nobody typed these names, so one that is taken where the map does not show it (in another
    /// environment, or since a moment ago) is no reason to stop: the next one is tried.
    private func create(_ thing: AddNewService, _ at: At, _ names: inout [String]) async throws -> Made {
        var service = thing, tries = 1
        while true {
            service.name = AddNames.free(thing.name, among: names)
            names.append(service.name)
            do {
                var made = try await post(service, at)
                made.name = made.name ?? service.name
                return made
            } catch let error as APIError where error.status == 409 && tries < 5 { tries += 1 }
        }
    }

    /// An installation from before a schedule came with the service takes it as a setting, before it is deployed.
    private func post(_ service: AddNewService, _ at: At) async throws -> Made {
        do { return try await client.call("POST", "/projects/\(at.project)/services", body: service) } catch let error as APIError
            where error.status == 400 && error.localizedDescription.contains("unknown field") && service.cronSchedule != nil {
            // One from before ADR 0118 has no other way to send a request.
            if service.source?.request != nil { throw APIError(status: 400, message: APIError.apart) }
            var bare = service
            bare.startCommand = nil
            bare.cronSchedule = nil
            let made: Made = try await client.call("POST", "/projects/\(at.project)/services", body: bare)
            try await client.changeConfig(of: made.id, query: at.query) { config in
                config["deploy.cronSchedule"] = .string(service.cronSchedule ?? "")
                if let command = service.startCommand { config["deploy.startCommand"] = .string(command) }
            }
            return made
        }
    }

    private struct Begun: Decodable, Sendable { let id: UUID }

    /// Makes them and deploys them; a deployment that cannot begin is said, and the service opens.
    private func run(_ name: String, _ things: [AddNewService], opens place: ServicePlace = .deployments) async throws {
        try await put(name, called: things.count == 1 ? things[0].name : nil) { at in
            var filled = Filled(services: try await self.add(things, at), place: place)
            var failure: Error?
            for (i, service) in filled.services.enumerated() {
                do {
                    let begun: Begun = try await self.client.call("POST", "/services/\(service.id)/deployments", query: at.query)
                    if i == 0, place == .deployments { filled.deployment = begun.id }
                } catch { failure = failure ?? error }
            }
            if let failure {
                let what = filled.services.count == 1 ? filled.services[0].name ?? "It" : "Everything"
                self.toasts.fail("\(what) was created, but could not be deployed: \(failure.localizedDescription)")
            }
            return filled
        }
    }

    /// What the server deploys by itself; one service alone opens on that deployment.
    private func deploying(_ services: [Made], _ at: At) async throws -> Filled {
        var filled = Filled(services: services, place: .deployments)
        if services.count == 1 {
            var query = at.query
            query["limit"] = "1"
            let list: [Begun]? = try? await client.get("/services/\(services[0].id)/deployments", query: query)
            filled.deployment = list?.first?.id
        }
        return filled
    }
}

private extension MapLayout {
    /// From one card to the next beside it.
    static let step = cardWidth + 60
}
