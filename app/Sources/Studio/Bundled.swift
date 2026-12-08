import Foundation

/// The downloaded app carries its scripts (engines/, setup/, tools/setup.py, tools/studio.py) in
/// Contents/Resources/studio. On launch they are copied to ~/озвучка/studio, where the app runs them,
/// once per build. Characters, recordings and takes in that folder are never touched.
/// An app built from a git clone (make_app.sh inside ~/озвучка/studio) uses the clone's own files: nothing is copied.
enum Bundled {
    static let items = ["engines", "setup", "tools/setup.py", "tools/studio.py"]

    static func sync() {
        let fm = FileManager.default
        guard let src = Bundle.main.resourceURL?.appendingPathComponent("studio"),
              fm.fileExists(atPath: src.path) else { return }
        let app = Bundle.main.bundleURL.standardizedFileURL.path
        // built from a git clone: the clone's own files are newer, nothing to copy
        if app.hasPrefix(Paths.studio.standardizedFileURL.path + "/"),
           fm.fileExists(atPath: Paths.studio.appendingPathComponent(".git").path) { return }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let stamp = Paths.studio.appendingPathComponent(".bundled-build")
        if (try? String(contentsOf: stamp, encoding: .utf8)) == build { return }
        do {
            for item in items {
                let from = src.appendingPathComponent(item)
                let to = Paths.studio.appendingPathComponent(item)
                guard fm.fileExists(atPath: from.path) else { continue }
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                try fm.copyItem(at: from, to: to)
            }
            try build.write(to: stamp, atomically: true, encoding: .utf8)
        } catch {
            NSLog("Dubwright: can't copy bundled scripts: \(error.localizedDescription)")
        }
    }
}
