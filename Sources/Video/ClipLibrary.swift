import Combine
import Foundation
import UniformTypeIdentifiers

/// The clips folder (M4.5): local files copied in, and videos downloaded from a URL with
/// yt-dlp (owner-approved dependency, 2026-10-31; installed with Homebrew, not bundled).
/// Downloads run ahead of a show, never during playback, and only for content the owner
/// has the rights to use.
@MainActor
final class ClipLibrary: ObservableObject {
    struct Download: Identifiable, Equatable {
        enum State: Equatable { case running, finishing, finished(URL), failed(String), cancelled }
        let id = UUID()
        let source: String
        var title: String
        var progress: Double = 0
        var state: State = .running
    }

    @Published private(set) var clips: [URL] = []
    @Published private(set) var downloads: [Download] = []
    @Published private(set) var lastError: String?
    /// Clips being rewritten into a plain MP4 (see ClipRepair).
    @Published private(set) var repairing: Set<URL> = []

    let folder: URL
    /// yt-dlp's location, or nil when it isn't installed.
    let ytDLP: URL?
    private var processes: [UUID: Process] = [:]

    nonisolated static let defaultFolder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ParticleVJ", isDirectory: true)
    /// Homebrew (Apple silicon, Intel) and pip's user folder.
    nonisolated static let ytDLPCandidates = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp",
                                              NSHomeDirectory() + "/.local/bin/yt-dlp"]

    init(folder: URL = ClipLibrary.defaultFolder, ytDLP: URL? = ClipLibrary.findYTDLP()) {
        self.folder = folder
        self.ytDLP = ytDLP
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        refresh()
        repairAll()
    }

    /// Fixes clips downloaded before ClipRepair existed, one at a time, in the background.
    func repairAll() {
        let broken = clips.filter { Self.isMovie($0) && !repairing.contains($0) && ClipRepair.needsRepair($0) }
        guard !broken.isEmpty else { return }
        repairing.formUnion(broken)
        Task {
            for url in broken {
                do { try await ClipRepair.repair(url) } catch { lastError = "Couldn't fix \(url.lastPathComponent): \(error.localizedDescription)" }
                repairing.remove(url)
            }
            refresh()
        }
    }

    nonisolated static func findYTDLP() -> URL? {
        ytDLPCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Movies and images in the folder, newest first.
    func refresh() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .contentTypeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                  options: [.skipsHiddenFiles])) ?? []
        clips = files.filter(Self.isClip).sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
    }

    nonisolated static func isMovie(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    nonisolated static func isClip(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .image)
    }

    /// Copies files into the folder (a name already there gets " 2", " 3"…). Returns the copies.
    @discardableResult
    func importFiles(_ urls: [URL]) -> [URL] {
        var copied: [URL] = []
        for url in urls where Self.isClip(url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let destination = uniqueURL(for: url.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
                copied.append(destination)
                lastError = nil
            } catch {
                lastError = "Couldn't import “\(url.lastPathComponent)”: \(error.localizedDescription)"
            }
        }
        refresh()
        return copied
    }

    private func uniqueURL(for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return candidate
    }

    // MARK: URL download (yt-dlp)

    /// yt-dlp's arguments: one video-only stream (the app ignores a clip's sound) that macOS
    /// decodes in hardware: H.264, then HEVC, then any MP4, up to 4K. No playlists.
    nonisolated static func ytDLPArguments(url: String, folder: URL) -> [String] {
        ["--no-playlist", "--newline", "--no-colors",
         "-f", "bv*[vcodec^=avc1][height<=2160]/bv*[vcodec^=hvc1][height<=2160]/bv*[ext=mp4][height<=2160]/b[ext=mp4]",
         "-P", folder.path, "-o", "%(title).80B [%(id)s].%(ext)s",
         "--progress-template", "download:PVJ %(progress._percent_str)s",
         "--print", "before_dl:PVJTITLE %(title)s",
         "--print", "after_move:PVJFILE %(filepath)s",
         url]
    }

    /// One line of yt-dlp output → progress (0…1), title or finished file.
    enum OutputLine: Equatable { case progress(Double), title(String), file(String) }

    nonisolated static func parse(_ line: String) -> OutputLine? {
        let line = line.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("PVJTITLE ") { return .title(String(line.dropFirst(9))) }
        if line.hasPrefix("PVJFILE ") { return .file(String(line.dropFirst(8))) }
        if line.hasPrefix("PVJ ") {
            let number = line.dropFirst(4).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
            return Double(number).map { .progress(min(max($0 / 100, 0), 1)) }
        }
        return nil
    }

    /// Starts downloading `source` (an http(s) link) in the background.
    func download(_ source: String) {
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ytDLP else {
            lastError = "Downloading from a link needs yt-dlp. Install it with: brew install yt-dlp"
            return
        }
        guard let url = URL(string: source), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            lastError = "That doesn't look like a web link (it should start with https://)."
            return
        }
        lastError = nil
        let item = Download(source: source, title: url.host ?? source)
        downloads.insert(item, at: 0)

        let process = Process()
        process.executableURL = ytDLP
        process.arguments = Self.ytDLPArguments(url: source, folder: folder)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        process.environment = env
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let id = item.id
        var errorText = ""
        let errorLock = NSLock()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            let parsed = text.split(whereSeparator: \.isNewline).compactMap { Self.parse(String($0)) }
            guard !parsed.isEmpty else { return }
            DispatchQueue.main.async { self?.apply(parsed, to: id) }
        }
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            errorLock.lock(); errorText += text; errorLock.unlock()
        }
        process.terminationHandler = { [weak self] p in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            // Whatever stdout still holds (the final file line can arrive with the exit).
            let rest = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let parsed = rest.split(whereSeparator: \.isNewline).compactMap { Self.parse(String($0)) }
            errorLock.lock(); let errors = errorText; errorLock.unlock()
            let status = p.terminationStatus, reason = p.terminationReason
            DispatchQueue.main.async { self?.finish(id, parsed: parsed, status: status, reason: reason, errors: errors) }
        }
        do {
            try process.run()
            processes[id] = process
        } catch {
            update(id) { $0.state = .failed("Couldn't start yt-dlp: \(error.localizedDescription)") }
        }
    }

    func cancel(_ id: UUID) {
        processes[id]?.terminate()
    }

    /// Removes finished, failed and cancelled downloads from the list.
    func clearFinished() {
        downloads.removeAll { $0.state != .running && $0.state != .finishing }
    }

    private func apply(_ lines: [OutputLine], to id: UUID) {
        update(id) { d in
            for line in lines {
                switch line {
                case .progress(let p): d.progress = p
                case .title(let t): d.title = t
                case .file: break
                }
            }
        }
    }

    private func finish(_ id: UUID, parsed: [OutputLine], status: Int32, reason: Process.TerminationReason, errors: String) {
        processes[id] = nil
        apply(parsed, to: id)
        let file = parsed.compactMap { if case .file(let f) = $0 { return f } else { return nil } }.last
        if reason != .uncaughtSignal, status == 0, let file {
            let url = URL(fileURLWithPath: file)
            if ClipRepair.needsRepair(url) {
                update(id) { $0.progress = 1; $0.state = .finishing }
                repairing.insert(url)
                Task {
                    do {
                        try await ClipRepair.repair(url)
                        update(id) { $0.state = .finished(url) }
                    } catch {
                        update(id) { $0.state = .failed("Downloaded, but \(error.localizedDescription)") }
                    }
                    repairing.remove(url)
                    refresh()
                }
                return
            }
        }
        update(id) { d in
            if reason == .uncaughtSignal {
                d.state = .cancelled
            } else if status == 0 {
                d.progress = 1
                d.state = .finished(file.map { URL(fileURLWithPath: $0) } ?? folder)
            } else {
                // yt-dlp's last ERROR line says why (private video, no usable format, …).
                let message = errors.split(whereSeparator: \.isNewline).last { $0.contains("ERROR") }
                    .map { String($0).replacingOccurrences(of: "ERROR: ", with: "") } ?? "yt-dlp exited with \(status)"
                d.state = .failed(message)
            }
        }
        refresh()
    }

    private func update(_ id: UUID, _ change: (inout Download) -> Void) {
        guard let i = downloads.firstIndex(where: { $0.id == id }) else { return }
        change(&downloads[i])
    }
}
