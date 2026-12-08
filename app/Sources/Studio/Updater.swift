import AppKit
import Foundation

/// Updates like other Mac apps: on launch and every 6 hours it asks GitHub for the latest release.
/// A newer one is installed in the background, then a bar offers to restart.
/// - App built from a clone (inside ~/озвучка/studio): `git pull --ff-only` + `make_app.sh`.
///   Skipped if the clone has local edits or is not on main, so a working copy is never touched.
/// - Downloaded app: Dubwright.zip from the release replaces the bundle; the old one goes to the Trash.
/// Characters, recordings and takes live in ~/озвучка/studio and are never touched.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable { case idle, checking, installing(String), ready(String), failed(String), upToDate }
    @Published var state: State = .idle

    static let repo = "donsamoylov/dubwright"
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    private var timer: Timer?
    private var working = false
    private var releasePage = URL(string: "https://github.com/\(repo)/releases/latest")!

    private var appURL: URL { Bundle.main.bundleURL.standardizedFileURL }
    private var isClone: Bool {
        appURL.path.hasPrefix(Paths.studio.standardizedFileURL.path + "/")
            && FileManager.default.fileExists(atPath: Paths.studio.appendingPathComponent(".git").path)
    }

    func start() {
        guard timer == nil else { return }
        Task { await check(manual: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { await self?.check(manual: false) }
        }
    }

    func check(manual: Bool) async {
        guard !working else { return }
        if case .ready = state { return }
        working = true
        defer { working = false }
        if manual { state = .checking }
        guard let rel = try? await latest() else {
            state = manual ? .failed("Can't reach GitHub. Check the connection.") : .idle; return
        }
        releasePage = rel.page
        guard Self.newer(rel.version, than: Self.current) else { state = manual ? .upToDate : .idle; return }
        state = .installing(rel.version)
        do {
            if isClone { try await updateClone() } else { try await updateDownloaded(rel) }
            state = .ready(rel.version)
        } catch {
            state = .failed("Dubwright \(rel.version) is out, but it didn't install: \(error.localizedDescription)")
        }
    }

    func openReleasePage() { NSWorkspace.shared.open(releasePage) }

    /// the new bundle is already in place: start it once this process has quit
    func restart() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \"$0\"", appURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: GitHub

    struct Release { let version: String; let zip: URL?; let page: URL }

    private func latest() async throws -> Release {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Dubwright/\(Self.current)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (d, r) = try await URLSession.shared.data(for: req)
        guard (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try JSONSerialization.jsonObject(with: d) as? [String: Any],
              let tag = j["tag_name"] as? String else { throw Fail("no release info") }
        let assets = j["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { ($0["name"] as? String) == "Dubwright.zip" }?["browser_download_url"] as? String
        let page = (j["html_url"] as? String).flatMap(URL.init(string:)) ?? releasePage
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, zip: zip.flatMap(URL.init(string:)), page: page)
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: install

    private func updateClone() async throws {
        let dir = Paths.studio.path
        let branch = try await sh("git", ["-C", dir, "rev-parse", "--abbrev-ref", "HEAD"])
        guard branch == "main" else { throw Fail("the clone is on branch \(branch), not main") }
        let dirty = try await sh("git", ["-C", dir, "status", "--porcelain", "--untracked-files=no"])
        guard dirty.isEmpty else { throw Fail("the clone has local edits") }
        _ = try await sh("git", ["-C", dir, "pull", "--ff-only", "-q"])
        _ = try await sh("/bin/zsh", [Paths.studio.appendingPathComponent("make_app.sh").path])
    }

    private func updateDownloaded(_ rel: Release) async throws {
        guard let zip = rel.zip else { throw Fail("the release has no Dubwright.zip yet") }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("dubwright-update-\(rel.version)")
        try? fm.removeItem(at: work)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let (file, r) = try await URLSession.shared.download(from: zip)
        guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Fail("download failed") }
        let z = work.appendingPathComponent("Dubwright.zip")
        try fm.moveItem(at: file, to: z)
        _ = try await sh("/usr/bin/ditto", ["-x", "-k", z.path, work.path])
        let new = work.appendingPathComponent("Dubwright.app")
        guard Bundle(url: new)?.bundleIdentifier == Bundle.main.bundleIdentifier else { throw Fail("the download is not Dubwright") }
        _ = try await sh("/usr/bin/codesign", ["--verify", "--strict", new.path])
        _ = try? await sh("/usr/bin/xattr", ["-dr", "com.apple.quarantine", new.path])
        // swap: the old app to the Trash, the new one into its place
        let app = appURL
        var trashed: NSURL?
        try fm.trashItem(at: app, resultingItemURL: &trashed)
        do { try fm.moveItem(at: new, to: app) } catch {
            if let t = trashed as URL? { try? fm.moveItem(at: t, to: app) }
            throw error
        }
    }

    struct Fail: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

    /// runs a tool off the main thread; throws with its last output line on failure
    private func sh(_ cmd: String, _ args: [String]) async throws -> String {
        try await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cmd.hasPrefix("/") ? cmd : "/usr/bin/\(cmd)")
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
            env["GIT_TERMINAL_PROMPT"] = "0"
            p.environment = env
            let out = Pipe()
            p.standardOutput = out
            p.standardError = out
            try p.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard p.terminationStatus == 0 else {
                throw Fail(s.split(separator: "\n").last.map(String.init) ?? "\(cmd) failed")
            }
            return s
        }.value
    }
}
