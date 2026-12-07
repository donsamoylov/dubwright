import Foundation

/// When Dubwright is deleted, the shared models folder (~/озвучка/models) goes to the Trash.
/// A LaunchAgent watches the app bundle path; when it changes, launchd runs setup/cleanup.sh
/// (copied to Application Support/Dubwright). The script waits, checks that the app is really gone
/// (not rebuilt and not moved: it also looks for the bundle id with Spotlight), then moves the models
/// folder to the Trash and removes the agent. Each launch re-points the agent at the current app path.
enum Cleanup {
    static let label = "local.ozvuchka.dubwright.cleanup"
    static var plist: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Dubwright")
    }

    static func install() {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { return }  // run from .build (swift run): no agent
        let fm = FileManager.default
        let src = Paths.studio.appendingPathComponent("setup/cleanup.sh")
        let script = dir.appendingPathComponent("cleanup.sh")
        let bid = Bundle.main.bundleIdentifier ?? "local.ozvuchka.studio"
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let body = try Data(contentsOf: src)
            if (try? Data(contentsOf: script)) != body {
                try body.write(to: script)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            }
            let log = dir.appendingPathComponent("cleanup.log").path
            let job: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/bin/zsh", script.path, app.path, Paths.models.path, label, plist.path, bid],
                "WatchPaths": [app.path],
                "RunAtLoad": false,
                "ProcessType": "Background",
                "AssociatedBundleIdentifiers": [bid],
                "StandardOutPath": log,
                "StandardErrorPath": log,
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
            let target = "gui/\(getuid())/\(label)"
            if (try? Data(contentsOf: plist)) == data {
                if launchctl(["print", target]) != 0 { launchctl(["bootstrap", "gui/\(getuid())", plist.path]) }
                return
            }
            try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            launchctl(["bootout", target])
            try data.write(to: plist)
            launchctl(["bootstrap", "gui/\(getuid())", plist.path])
        } catch {
            NSLog("Dubwright cleanup agent: \(error.localizedDescription)")
        }
    }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
