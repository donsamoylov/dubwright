import AppKit
import Foundation
import SwiftUI

/// What this Mac needs (setup/manifest.json): Seed-VC code, Python environments, models.
/// Check and install go through setup/install.sh → tools/setup.py (JSON lines).
/// On launch the app checks and downloads whatever is missing; until it is done the window shows only
/// the download screen (SetupGate). An interrupted download resumes on the next launch.
struct SetupItem: Identifiable, Hashable {
    let id: String
    var title: String
    var kind: String
    var sizeMB: Int
    var present: Bool
    var license: String?
    var page: String?
    var mb = 0
    var running = false
    var error: String?
}

@MainActor
final class Setup: ObservableObject {
    @Published var items: [SetupItem] = []
    @Published var checked = false
    @Published var running = false
    @Published var paused = false
    @Published var current: String? = nil
    @Published var showSheet = false
    @Published var lastError: String? = nil
    private var proc: Process?
    private var started = false
    /// --setup-preview: show the download screen without downloading (for checking the layout)
    let preview = CommandLine.arguments.contains("--setup-preview")

    static let script = Paths.studio.appendingPathComponent("setup/install.sh")

    var missing: [SetupItem] { items.filter { !$0.present } }
    var ready: Bool { checked && missing.isEmpty && !preview }
    var totalMB: Int { missing.reduce(0) { $0 + $1.sizeMB } }
    var currentItem: SetupItem? { items.first { $0.id == current } }
    var fraction: Double {
        let all = items.filter { !$0.present || $0.mb > 0 }
        let total = max(1, all.reduce(0) { $0 + $1.sizeMB })
        let done = all.reduce(0) { $0 + ($1.present ? $1.sizeMB : min($1.mb, $1.sizeMB)) }
        return min(1, Double(done) / Double(total))
    }

    /// on launch: check, then download what is missing
    func start() {
        guard !started else { return }
        started = true
        Cleanup.install()
        check()
    }

    func check() {
        launch(["check"]) { [weak self] in
            guard let self else { return }
            self.checked = true
            if self.preview {
                for i in self.items.indices where self.items[i].kind == "model" { self.items[i].present = false }
                return
            }
            if !self.missing.isEmpty && !self.paused && self.lastError == nil { self.install() }
        }
    }

    func install() {
        guard !running, !preview else { return }
        lastError = nil
        paused = false
        running = true
        launch(["run"]) { [weak self] in
            guard let self else { return }
            self.running = false
            self.current = nil
            for i in self.items.indices { self.items[i].running = false }
            self.check()
        }
    }

    func stop() {
        paused = true
        proc?.terminate()
    }

    private func launch(_ args: [String], done: @escaping () -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [Self.script.path] + args
        p.currentDirectoryURL = Paths.studio
        let out = Pipe()
        p.standardOutput = out
        try? FileManager.default.createDirectory(at: Paths.logs, withIntermediateDirectories: true)
        let log = Paths.logs.appendingPathComponent("setup.log")
        if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
        if let h = try? FileHandle(forWritingTo: log) { h.seekToEndOfFile(); p.standardError = h }
        let lines = LineSplitter { [weak self] line in Task { @MainActor in self?.handle(line) } }
        out.fileHandleForReading.readabilityHandler = { h in lines.feed(h.availableData) }
        p.terminationHandler = { [weak self] pr in
            out.fileHandleForReading.readabilityHandler = nil
            let code = pr.terminationStatus
            Task { @MainActor in
                guard let self else { return }
                if code != 0 && args.first == "run" && self.lastError == nil && !self.paused {
                    self.lastError = "Download stopped (code \(code)). Details: logs/setup.log"
                }
                done()
            }
        }
        do {
            try p.run()
            if args.first == "run" { proc = p }
        } catch {
            lastError = "Could not start the installer: \(error.localizedDescription)"
            checked = true
            done()
        }
    }

    private func handle(_ line: String) {
        guard let d = line.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let e = j["ev"] as? String else { return }
        let id = j["id"] as? String ?? ""
        let i = items.firstIndex { $0.id == id }
        switch e {
        case "item":
            let it = SetupItem(id: id, title: j["title"] as? String ?? id, kind: j["kind"] as? String ?? "",
                               sizeMB: j["size_mb"] as? Int ?? 0,
                               present: j["present"] as? Bool ?? false, license: j["license"] as? String,
                               page: j["page"] as? String)
            if let i { items[i].present = it.present } else { items.append(it) }
        case "stage":
            current = id
            if let i { items[i].running = true; items[i].error = nil }
        case "progress":
            if let i { items[i].mb = j["mb"] as? Int ?? items[i].mb }
        case "done":
            if let i { items[i].present = true; items[i].running = false; items[i].mb = items[i].sizeMB }
        case "error":
            let msg = j["msg"] as? String ?? "error"
            if let i { items[i].running = false; items[i].error = msg }
            lastError = "\(items.first { $0.id == id }?.title ?? id): \(msg)"
        default:
            break
        }
    }
}

/// byte stream → lines
final class LineSplitter: @unchecked Sendable {
    private var buf = Data()
    private let lock = NSLock()
    private let onLine: (String) -> Void
    init(_ onLine: @escaping (String) -> Void) { self.onLine = onLine }
    func feed(_ d: Data) {
        lock.lock()
        buf.append(d)
        var lines: [String] = []
        while let r = buf.firstIndex(of: 0x0A) {
            lines.append(String(decoding: buf[buf.startIndex..<r], as: UTF8.self))
            buf.removeSubrange(buf.startIndex...r)
        }
        lock.unlock()
        lines.forEach(onLine)
    }
}

/// the models folder as shown to the user: ~/озвучка/models
var modelsShown: String { Paths.models.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~") }

func gb(_ mb: Int) -> String {
    mb >= 1000 ? String(format: "%.1f GB", Double(mb) / 1000) : "\(mb) MB"
}

private func itemIcon(_ it: SetupItem) -> String {
    it.present ? "checkmark.circle.fill" : it.error != nil ? "exclamationmark.circle.fill"
        : it.kind == "model" ? "shippingbox" : it.kind == "env" ? "terminal" : "chevron.left.forwardslash.chevron.right"
}

/// one line in the model list: name, size, license, progress
struct SetupRow: View {
    let it: SetupItem
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: itemIcon(it))
                .foregroundStyle(it.present ? .green : it.error != nil ? .red : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.title)
                HStack(spacing: 8) {
                    Text(gb(it.sizeMB))
                    if let p = it.page, let u = URL(string: p) {
                        Link(it.license.map { "License: \($0)" } ?? "License", destination: u)
                    } else if let l = it.license { Text("License: \(l)") }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let e = it.error { Text(e).font(.caption).foregroundStyle(.red).lineLimit(2) }
            }
            Spacer()
            if it.running {
                if it.kind == "model" {
                    ProgressView(value: Double(min(it.mb, it.sizeMB)), total: Double(max(it.sizeMB, 1))).frame(width: 110)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}

/// The whole window until the models are in place: progress, list, licenses, retry.
struct SetupGate: View {
    @EnvironmentObject var setup: Setup

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 10)
            if let icon = NSApp.applicationIconImage { Image(nsImage: icon).resizable().frame(width: 96, height: 96) }
            VStack(spacing: 6) {
                Text(title).font(.title.bold())
                Text(subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            if setup.checked && !setup.missing.isEmpty {
                VStack(spacing: 6) {
                    ProgressView(value: setup.fraction).frame(width: 420)
                    Text(progressLine).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(setup.items.filter { !$0.present || $0.mb > 0 }) { it in
                            SetupRow(it: it)
                            Divider()
                        }
                    }
                }
                .frame(width: 560)
                .frame(maxHeight: 330)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                if let e = setup.lastError {
                    Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        .lineLimit(3).frame(width: 560, alignment: .leading)
                }
                HStack {
                    if setup.running {
                        Button("Pause") { setup.stop() }
                    } else {
                        Button(setup.lastError != nil ? "Try Again" : "Resume") { setup.install() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(setup.preview)
                    }
                }
                Text("Downloads come from GitHub and Hugging Face; each model has its own license (links above). Files go to \(modelsShown) and are moved to the Trash when Dubwright is deleted. If you quit, the download continues on the next launch.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(width: 520).fixedSize(horizontal: false, vertical: true)
            } else if let e = setup.lastError {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Button("Try Again") { setup.check() }
            } else {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 10)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var title: String {
        setup.checked && !setup.missing.isEmpty ? "Getting Dubwright ready" : "Checking models…"
    }

    private var subtitle: String {
        guard setup.checked && !setup.missing.isEmpty else { return "" }
        if setup.paused { return "Paused. The app opens once the voice models are downloaded." }
        return "Downloading voice models (\(gb(setup.totalMB))). The app opens as soon as they are in place."
    }

    private var progressLine: String {
        let left = setup.missing.count
        let cur = setup.currentItem?.title.components(separatedBy: " — ").first
        let pct = Int((setup.fraction * 100).rounded())
        return "\(pct)% · \(left) of \(setup.items.count) left" + (setup.running ? (cur.map { " · \($0)" } ?? "") : "")
    }
}

/// Menu Dubwright → Models…: what is installed, where, licenses.
struct SetupSheet: View {
    @EnvironmentObject var setup: Setup
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let icon = NSApp.applicationIconImage { Image(nsImage: icon).resizable().frame(width: 48, height: 48) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Models").font(.title2.bold())
                    Text(setup.missing.isEmpty ? "All \(setup.items.count) in place" : "\(setup.missing.count) of \(setup.items.count) missing")
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(setup.items) { it in
                        SetupRow(it: it)
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 380)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            Text("Folder: \(modelsShown). It is moved to the Trash when Dubwright is deleted.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Paths.models]) }
                    .disabled(!FileManager.default.fileExists(atPath: Paths.models.path))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
    }
}
