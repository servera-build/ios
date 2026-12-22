import SwiftUI

/// GET /services/{id}/bucket: a bucket's address, its keys, how much is in it, and its off-site copy.
struct BucketInfo: Decodable, Sendable {
    struct Backup: Decodable, Sendable {
        let mirroredAt: Date?
        let mirrorError: String?
        let mirroredObjects: Int64?
        let restoreState: String?
        let restoreDetail: String?
    }
    let bucket: String
    let endpoint: String
    let region: String
    let accessKeyId: String?
    let secretAccessKey: String?
    let objects: Int64?
    let sizeBytes: Int64?
    /// Pages on any site may use presigned addresses to it.
    let cors: Bool?
    let backup: Backup?
}

/// What a bucket shows first: how much is in it, and how a program reaches it.
struct BucketOverviewPage: View {
    let project: ProjectModel
    let item: CanvasService
    @State private var info: BucketInfo?
    @State private var missing = false
    @State private var failure: String?

    var body: some View {
        Page {
            Groups {
                ServiceHead(project: project, item: item)
                if missing {
                    Pane {
                        EmptyRow("Not in this environment yet") {
                            WorkButton("Create Bucket", .primary, .small) {
                                let _: Deployment = try await project.client.call("POST", "/services/\(item.id.uuidString)/deployments", query: project.query)
                                await project.loadServices()
                            }
                        }
                    }
                } else {
                    Loaded(info, failure: failure, retry: load) { info in
                        Pane {
                            Row("Bucket") { CopyField(info.bucket).frame(maxWidth: 360) }
                            Row("Endpoint") { CopyField(info.endpoint).frame(maxWidth: 360) }
                            Row("Region") { CopyField(info.region).frame(maxWidth: 360) }
                            if let key = info.accessKeyId { Row("Access key") { CopyField(key).frame(maxWidth: 360) } }
                            if let secret = info.secretAccessKey { Row("Secret key") { CopyField(secret, secret: true).frame(maxWidth: 360) } }
                        }
                    }
                }
            }
        }
        .task(id: item.id) { await load() }
    }

    private func load() async {
        do {
            info = try await project.client.get("/services/\(item.id.uuidString)/bucket", query: project.query)
            missing = false
            failure = nil
        } catch let error as APIError where error.status == 404 {
            missing = true
        } catch { if info == nil { failure = error.localizedDescription } }
    }
}

/// The files of a bucket.
struct FilesPage: View {
    let project: ProjectModel
    let item: CanvasService
    @Environment(Route.self) private var route

    var body: some View {
        if let context = project.context(for: item, route: route) {
            DatabaseTab(context: context)
        }
    }
}
