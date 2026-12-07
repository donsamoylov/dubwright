import Foundation

/// Фоновый движок на Python: запускается один раз, держит модель, получает задания строкой JSON.
final class EngineProcess {
    enum State: String { case off, loading, ready, busy, failed }

    let name: String
    let title: String
    private let python: URL
    private let script: URL
    private var proc: Process?
    private var input: FileHandle?
    private var buf = Data()
    private var readyWaiters: [(Result<Void, Error>) -> Void] = []
    private var handlers: [String: ([String: Any]) -> Void] = [:]
    private var log: FileHandle?
    private let q = DispatchQueue(label: "engine")
    var onState: ((State) -> Void)?
    private(set) var state: State = .off { didSet { let s = state; DispatchQueue.main.async { self.onState?(s) } } }
    private var counter = 0

    init(name: String, title: String, python: URL, script: String) {
        self.name = name
        self.title = title
        self.python = python
        self.script = Paths.engines.appendingPathComponent(script)
    }

    var available: Bool { FileManager.default.isExecutableFile(atPath: python.path) }

    private func start() throws {
        guard available else { throw StudioError("Python environment not found: \(python.path)") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nice")
        p.arguments = ["-n", "10", python.path, "-I", script.path]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["TRANSFORMERS_OFFLINE"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        env["TOKENIZERS_PARALLELISM"] = "false"
        env["DUBWRIGHT_SEED_VC"] = Paths.seedVC.path          // код и веса Seed-VC
        env["DUBWRIGHT_ESPEECH"] = Paths.espeech.path         // ESpeech (русский по тексту)
        env["DUBWRIGHT_RUACCENT"] = Paths.ruaccent.path       // RUAccent (ударения)
        env["DUBWRIGHT_STRESS_DICT"] = Paths.stressDict.path  // общий словарь ударений
        if let hf = Paths.hfCache { env["HF_HUB_CACHE"] = hf.path }  // модели MLX в общей папке моделей
        p.environment = env
        p.currentDirectoryURL = Paths.studio
        let inp = Pipe(), out = Pipe(), err = Pipe()
        p.standardInput = inp
        p.standardOutput = out
        p.standardError = err
        let logURL = Paths.logs.appendingPathComponent("\(name).log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        log = try? FileHandle(forWritingTo: logURL)
        log?.seekToEndOfFile()
        log?.write("\n=== \(Date()) start\n".data(using: .utf8)!)
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if !d.isEmpty { self?.log?.write(d) }
        }
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard let self else { return }
            if d.isEmpty { return }
            self.q.async { self.consume(d) }
        }
        p.terminationHandler = { [weak self] pr in
            guard let self else { return }
            self.q.async {
                self.state = pr.terminationStatus == 0 ? .off : .failed
                self.proc = nil
                let e = StudioError("\(self.title) stopped (code \(pr.terminationStatus)), log: logs/\(self.name).log")
                self.readyWaiters.forEach { $0(.failure(e)) }
                self.readyWaiters.removeAll()
                for (_, h) in self.handlers { h(["event": "error", "msg": e.message]) }
                self.handlers.removeAll()
            }
        }
        try p.run()
        proc = p
        input = inp.fileHandleForWriting
        state = .loading
    }

    private func consume(_ d: Data) {
        buf.append(d)
        while let nl = buf.firstIndex(of: 0x0A) {
            let line = buf.subdata(in: buf.startIndex..<nl)
            buf.removeSubrange(buf.startIndex...nl)
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if obj["event"] as? String == "ready" {
                state = .ready
                readyWaiters.forEach { $0(.success(())) }
                readyWaiters.removeAll()
                continue
            }
            if let id = obj["id"] as? String, let h = handlers[id] {
                let ev = obj["event"] as? String
                if ev == "done" || ev == "error" { handlers[id] = nil; if handlers.isEmpty { state = .ready } }
                h(obj)
            }
        }
    }

    /// дождаться загрузки модели (запустить, если выключен)
    func ready() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            q.async {
                if self.state == .ready || self.state == .busy { c.resume(); return }
                self.readyWaiters.append { c.resume(with: $0) }
                if self.proc == nil {
                    do { try self.start() } catch {
                        self.readyWaiters.removeLast()
                        self.state = .failed
                        c.resume(throwing: error)
                    }
                }
            }
        }
    }

    /// отправить задание; onEvent получает take / progress; возвращает все прочие события (take, accent…)
    func run(_ job: [String: Any], onEvent: @escaping ([String: Any]) -> Void = { _ in }) async throws -> [[String: Any]] {
        try await ready()
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<[[String: Any]], Error>) in
            q.async {
                self.counter += 1
                let id = "\(self.name)-\(self.counter)"
                var j = job
                j["id"] = id
                var takes: [[String: Any]] = []
                self.handlers[id] = { ev in
                    switch ev["event"] as? String {
                    case "take": takes.append(ev); DispatchQueue.main.async { onEvent(ev) }
                    case "progress": DispatchQueue.main.async { onEvent(ev) }
                    case "done": c.resume(returning: takes)
                    case "error": c.resume(throwing: StudioError((ev["msg"] as? String) ?? "engine error"))
                    default: takes.append(ev)
                    }
                }
                guard let data = try? JSONSerialization.data(withJSONObject: j), let inp = self.input else {
                    self.handlers[id] = nil
                    c.resume(throwing: StudioError("engine is not running"))
                    return
                }
                self.state = .busy
                inp.write(data + Data([0x0A]))
            }
        }
    }

    func stop() {
        q.async {
            if let inp = self.input, let d = try? JSONSerialization.data(withJSONObject: ["op": "quit"]) {
                inp.write(d + Data([0x0A]))
            }
            self.proc?.terminate()
            self.proc = nil
            self.state = .off
        }
    }
}

struct StudioError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// Движки студии: голос по описанию (Qwen VoiceDesign / VoxCPM2) и перенос голоса (Seed-VC).
/// Грузятся по первому заданию и дальше держатся в памяти.
final class Engines: ObservableObject {
    @Published var states: [String: EngineProcess.State] = [:]
    let mlx = EngineProcess(name: "mlx", title: "Voice design", python: Paths.pyMLX, script: "mlx_worker.py")
    let vc = EngineProcess(name: "seedvc", title: "Voice conversion", python: Paths.pyVC, script: "vc_worker.py")
    let esp = EngineProcess(name: "espeech", title: "Russian speech", python: Paths.pyF5, script: "esp_worker.py")
    let accent = EngineProcess(name: "accent", title: "Stress marks", python: Paths.pyF5, script: "accent_worker.py")
    var all: [EngineProcess] { [mlx, vc, esp, accent] }

    init() {
        for e in all {
            states[e.name] = .off
            e.onState = { [weak self] s in self?.states[e.name] = s }
        }
    }

    func stopAll() { all.forEach { $0.stop() } }
}
