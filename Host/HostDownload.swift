import Foundation

/// One file, continued where an earlier try left it. Done in this process, so nothing goes on writing
/// after the helper is gone.
final class HostDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Outcome { case whole, gone, cut(String), disk(String) }

    private let file: FileHandle
    private let progress: @Sendable (Double) -> Void
    private let done = DispatchSemaphore(value: 0)
    // The session's delegate queue is serial; the caller reads these after `done`.
    private var have: Int64
    private var whole: Int64?
    private var outcome: Outcome?

    private init(file: FileHandle, have: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.file = file
        self.have = have
        self.progress = progress
    }

    static func run(_ url: URL, to part: URL, progress: @escaping @Sendable (Double) -> Void) -> Outcome {
        var last = Outcome.cut("no answer")
        for wait in [0, 2, 5, 10, 20] {
            Thread.sleep(forTimeInterval: Double(wait))
            last = once(url, to: part, progress: progress)
            if case .cut = last { continue }
            return last
        }
        return last
    }

    private static func once(_ url: URL, to part: URL, progress: @escaping @Sendable (Double) -> Void) -> Outcome {
        if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
        do {
            let file = try FileHandle(forWritingTo: part)
            defer { try? file.close() }
            let have = Int64(try file.seekToEnd())
            let job = HostDownload(file: file, have: have, progress: progress)
            let settings = URLSessionConfiguration.ephemeral
            settings.timeoutIntervalForRequest = 60 // without a byte
            settings.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: settings, delegate: job, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: url)
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if have > 0 { request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
            session.dataTask(with: request).resume()
            job.done.wait()
            return job.outcome ?? .cut("no answer")
        } catch {
            return .disk(error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200:
            // From the start, whatever was asked for.
            do {
                try file.truncate(atOffset: 0)
                have = 0
            } catch { outcome = .disk(error.localizedDescription) }
            whole = response.expectedContentLength > 0 ? response.expectedContentLength : nil
        case 206:
            // "bytes 100-199/200": what it gives must begin where the file ends.
            let range = (http?.value(forHTTPHeaderField: "Content-Range") ?? "").split(whereSeparator: { " -/".contains($0) })
            guard range.count == 4, Int64(range[1]) == have else {
                try? file.truncate(atOffset: 0)
                outcome = .cut("an answer for another part of the file")
                break
            }
            whole = Int64(range[3])
        case 416:
            // Nothing is left to send: the file is whole, or longer than it should be, which its digest tells.
            outcome = .whole
        case 403, 404, 410:
            outcome = .gone
        case let status:
            outcome = .cut("HTTP \(status)")
        }
        completionHandler(outcome == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard outcome == nil else { return }
        do {
            try file.write(contentsOf: data)
            have += Int64(data.count)
            if let whole { progress(min(1, Double(have) / Double(whole))) }
        } catch {
            outcome = .disk(error.localizedDescription)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if outcome == nil {
            if let error { outcome = .cut(error.localizedDescription) } else if let whole, have != whole { outcome = .cut("it ended early") } else { outcome = .whole }
        }
        done.signal()
    }
}
