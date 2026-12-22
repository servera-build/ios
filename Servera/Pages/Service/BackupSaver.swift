import os
import SwiftUI

/// A backup's file on its way to this device: saved where its person says on the Mac, shared on a
/// phone. One at a time; its row says how far it is.
@MainActor
@Observable
final class BackupSaver {
    private(set) var backup: String?
    private var share = 0.0
    /// The file, once it is here: what a phone shares.
    private(set) var file: URL?

    var busy: Bool { backup != nil }

    func words(_ id: String) -> String? {
        guard backup == id else { return nil }
        return share > 0 ? "\(Int(share * 100))%" : "Preparing…"
    }

    func save(_ b: KeptBackup, of subject: BackupSubject, toasts: Toasts) async {
        guard !busy else { return }
        backup = b.id
        share = 0
        defer { backup = nil }
        do {
            // The first byte only: whether there is one, and what it is called.
            let client = subject.project.client
            let name = try await client.ask("/backups/\(b.id)/download")
            #if os(macOS)
            guard let place = await MacSave.place(for: name) else { return }
            #else
            let place = FileManager.default.temporaryDirectory.appending(path: name)
            #endif
            let found = try await client.download("/backups/\(b.id)/download") { [weak self] done in Task { @MainActor in self?.share = done } }
            defer { try? FileManager.default.removeItem(at: found) }
            if FileManager.default.fileExists(atPath: place.path(percentEncoded: false)) { try FileManager.default.removeItem(at: place) }
            try FileManager.default.moveItem(at: found, to: place)
            #if os(macOS)
            toasts.show("\(place.lastPathComponent) saved", action: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([place]) }
            #else
            file = place
            #endif
        } catch let error as APIError where error.status == 404 || error.status == 405 {
            toasts.fail("This installation cannot send its backups yet. Update Servera first.")
        } catch is CancellationError {
        } catch { toasts.fail("The backup was not downloaded: \(BackupReason.of((error as? APIError)?.message ?? error.localizedDescription))") }
    }

    /// A database's whole data: the app keeps no copy of it.
    fileprivate func shared() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }
}

private extension APIClient {
    func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: server.appending(path: "/api/v1" + path))
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// What a file is called, without fetching it.
    func ask(_ path: String) async throws -> String {
        var request = request(path)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data)
        return response.suggestedFilename.map { $0 == "download" ? "backup" : $0 } ?? "backup"
    }

    func download(_ path: String, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (url, response) = try await URLSession.shared.download(for: request(path), delegate: Watcher(progress: progress))
        do {
            try Self.check(response, (try? Data(contentsOf: url, options: .mappedIfSafe)).map { $0.prefix(4096) } ?? Data())
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return url
    }

    static func check(_ response: URLResponse, _ body: Data) throws {
        struct Words: Decodable { let error: String }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw APIError(status: status, message: (try? JSONDecoder().decode(Words.self, from: body))?.error) }
    }
}

private final class Watcher: NSObject, URLSessionTaskDelegate, Sendable {
    let progress: @Sendable (Double) -> Void
    private let seen = OSAllocatedUnfairLock<NSKeyValueObservation?>(uncheckedState: nil)

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let progress = progress
        let observation = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
        seen.withLockUnchecked { $0 = observation }
    }
}

/// A phone shares the file once it is there.
struct SharesBackup: ViewModifier {
    @Bindable var saver: BackupSaver

    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(isPresented: Binding(get: { saver.file != nil }, set: { if !$0 { saver.shared() } })) {
            if let file = saver.file { ShareFile(file: file).presentationDetents([.medium, .large]) }
        }
        #else
        content
        #endif
    }
}

#if os(iOS)
/// The system's sheet for a file.
struct ShareFile: UIViewControllerRepresentable {
    let file: URL
    /// Whether it was sent somewhere.
    var done: (Bool) -> Void = { _ in }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, sent, _, _ in done(sent) }
        return sheet
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
