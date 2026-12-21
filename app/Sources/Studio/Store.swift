import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Состояние студии: персонажи, запись, дубли, скачивание.
@MainActor
final class Store: ObservableObject {
    @Published var registry = Registry(_about: nil, projects: [:], voices: [], removed: [])
    @Published var takes: [Take] = []
    @Published var voiceID: String? { didSet { UserDefaults.standard.set(voiceID, forKey: "voice") } }
    @Published var recording: URL? = nil
    @Published var recordingSec: Double = 0
    @Published var picked: Set<String> = []
    @Published var redoing: Set<String> = []     // дубли, которые сейчас переделываются
    @Published var redoProgress: [String: Double] = [:]
    @Published var busy = false
    @Published var progress: Double? = nil       // доля готовности текущего дубля
    /// откуда берется реплика: своя запись или текст
    enum SourceMode: String { case audio, text }
    @Published var mode = SourceMode(rawValue: UserDefaults.standard.string(forKey: "sourceMode") ?? "") ?? .audio {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "sourceMode"); scheduleAccent() }
    }
    /// модель переноса по записи: speech — живой голос, ближе к образцу; pitch — интонация записи точь-в-точь
    enum TransferModel: String { case speech, pitch }
    @Published var transferModel = TransferModel(rawValue: UserDefaults.standard.string(forKey: "transferModel") ?? "") ?? .speech {
        didSet { UserDefaults.standard.set(transferModel.rawValue, forKey: "transferModel") }
    }
    @Published var text = UserDefaults.standard.string(forKey: "text") ?? "" {
        didSet { UserDefaults.standard.set(text, forKey: "text"); if text != oldValue { scheduleAccent() } }
    }
    /// язык текста: ru — ESpeech с ударениями, en — VoxCPM2
    @Published var lang = UserDefaults.standard.string(forKey: "lang") ?? "ru" {
        didSet { UserDefaults.standard.set(lang, forKey: "lang"); scheduleAccent() }
    }
    @Published var tokens: [StressToken] = []    // русский текст по словам с ударениями
    @Published var accenting = false
    private var overrides: [String: String] = [:] // выбор владельца для слов этого текста (ключ → форма)
    /// выделенные интонацией слова: «ключ#номер вхождения»; помнится между запусками
    private var emphKeys = Set(UserDefaults.standard.stringArray(forKey: "emph") ?? []) {
        didSet { UserDefaults.standard.set(Array(emphKeys).sorted(), forKey: "emph") }
    }
    private var accentTask: Task<Void, Never>?
    @Published var status = ""
    @Published var error: String? = nil
    @Published var lastBatch: String? = nil
    @Published var groups = Groups()
    /// свернутые проекты («p:<id>») и группы («g:<id>»); помнится между запусками
    @Published var collapsed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "collapsed") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsed).sorted(), forKey: "collapsed") }
    }
    let engines = Engines()

    /// фраза, которую говорит голос, подобранный по описанию (он же текст образца)
    static let samplePhrase = "Привет. Это мой голос. Я говорю спокойно и ясно, чтобы было слышно каждое слово."

    init() {
        Paths.ensure()
        reloadVoices()
        reloadGroups()
        reloadLibrary()
        voiceID = UserDefaults.standard.string(forKey: "voice") ?? registry.voices.first?.id
        if voice == nil { voiceID = registry.voices.first?.id }
        if let i = CommandLine.arguments.firstIndex(of: "--recording"), i + 1 < CommandLine.arguments.count {
            setRecording(URL(fileURLWithPath: CommandLine.arguments[i + 1]), remember: false)  // для проверки без микрофона
        } else if let p = UserDefaults.standard.string(forKey: "recording"), FileManager.default.fileExists(atPath: p) {
            setRecording(URL(fileURLWithPath: p), remember: false)  // последняя запись после перезапуска
        }
    }

    var voice: Voice? { registry.voices.first { $0.id == voiceID } }

    var projectKeys: [String] {
        let t = { (k: String) in self.registry.projects[k]?.title ?? k }
        return registry.projects.keys.sorted { (t($0), $0) < (t($1), $1) }
    }

    func voices(in p: String) -> [Voice] { registry.voices.filter { $0.project == p } }

    // MARK: группы

    func reloadGroups() {
        if let d = try? Data(contentsOf: Paths.groups), let g = try? JSONDecoder().decode(Groups.self, from: d) { groups = g }
    }

    private func saveGroups() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? enc.encode(groups) { try? d.write(to: Paths.groups, options: .atomic) }
    }

    func groups(in p: String) -> [VoiceGroup] { groups.groups.filter { $0.project == p } }

    /// группа персонажа (только если она есть и из того же проекта)
    func group(of v: Voice) -> VoiceGroup? {
        guard let g = groups.member[v.id] else { return nil }
        return groups.groups.first { $0.id == g && $0.project == v.project }
    }

    /// персонажи проекта в группе; group nil — те, что без группы
    func voices(in p: String, group: String?) -> [Voice] {
        voices(in: p).filter { self.group(of: $0)?.id == group }
    }

    func expanded(_ key: String) -> Binding<Bool> {
        Binding(get: { !self.collapsed.contains(key) },
                set: { open in if open { self.collapsed.remove(key) } else { self.collapsed.insert(key) } })
    }

    @discardableResult
    func addGroup(project: String, name: String) -> VoiceGroup? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var id = "g\(Int(Date().timeIntervalSince1970))"
        var n = 2
        while groups.groups.contains(where: { $0.id == id }) { id = "g\(Int(Date().timeIntervalSince1970))_\(n)"; n += 1 }
        let g = VoiceGroup(id: id, project: project, name: clean)
        groups.groups.append(g)
        saveGroups()
        status = "Group “\(clean)” created"
        return g
    }

    func renameGroup(_ g: VoiceGroup, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = groups.groups.firstIndex(where: { $0.id == g.id }) else { return }
        groups.groups[i].name = clean
        saveGroups()
    }

    /// убрать группу: персонажи остаются в проекте, без группы
    func deleteGroup(_ g: VoiceGroup) {
        groups.groups.removeAll { $0.id == g.id }
        groups.member = groups.member.filter { $0.value != g.id }
        collapsed.remove("g:" + g.id)
        saveGroups()
        status = "Group “\(g.name)” removed, characters kept"
    }

    /// перенести персонажа в группу (nil — без группы)
    func move(_ voiceID: String, to group: String?) {
        guard let v = registry.voices.first(where: { $0.id == voiceID }) else { return }
        if let g = group {
            guard groups.groups.contains(where: { $0.id == g && $0.project == v.project }) else { return }
            groups.member[voiceID] = g
            collapsed.remove("g:" + g)
        } else {
            groups.member[voiceID] = nil
        }
        saveGroups()
    }

    func takes(for v: Voice?) -> [Take] { takes.filter { $0.voice == v?.id } }

    // MARK: реестр и библиотека

    func reloadVoices() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: Paths.voices.path) {  // новый компьютер: пустой список из setup/
            try? fm.copyItem(at: Paths.studio.appendingPathComponent("setup/voices.default.json"), to: Paths.voices)
        }
        guard let d = try? Data(contentsOf: Paths.voices) else { error = "studio/voices.json not found"; return }
        do { registry = try JSONDecoder().decode(Registry.self, from: d) } catch { self.error = "voices.json: \(error)"; return }
        healProjects()
    }

    /// проект по умолчанию: первый из списка; списка нет — «My characters»
    var defaultProject: String {
        if registry.projects.isEmpty { registry.projects["mine"] = Project(title: "My characters", prefix: "VOX") }
        return projectKeys.first ?? "mine"
    }

    /// персонаж или группа с проектом, которого нет в списке (раньше новый персонаж мог попасть в чужой проект):
    /// переносим в проект по умолчанию, файлы и ID не трогаем, чтобы ничего не потерялось
    private func healProjects() {
        let lost = registry.voices.filter { registry.projects[$0.project] == nil }
        guard !lost.isEmpty else { return }
        let to = defaultProject
        for i in registry.voices.indices where registry.projects[registry.voices[i].project] == nil {
            registry.voices[i].project = to
        }
        saveVoices()
        reloadGroups()
        var changed = false
        for i in groups.groups.indices where registry.projects[groups.groups[i].project] == nil {
            groups.groups[i].project = to; changed = true
        }
        if changed { saveGroups() }
    }

    private func saveVoices() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? enc.encode(registry) { try? d.write(to: Paths.voices, options: .atomic) }
    }

    func reloadLibrary() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Paths.library.path)) ?? []
        var out: [Take] = []
        for n in names where n.range(of: #"^[A-Z]+-\d{4,}$"#, options: .regularExpression) != nil {
            let m = Paths.library.appendingPathComponent(n).appendingPathComponent("meta.json")
            if let d = try? Data(contentsOf: m), let t = try? JSONDecoder().decode(Take.self, from: d) { out.append(t) }
        }
        takes = out
        sortTakes()
    }

    /// новые пачки сверху, внутри пачки — Дубль 1, 2, 3
    private func sortTakes() {
        func key(_ t: Take) -> String { t.batch.isEmpty ? t.id : t.batch }
        var start: [String: String] = [:]
        for t in takes { let k = key(t); if let s = start[k], s <= t.created { continue }; start[k] = t.created }
        takes.sort { a, b in
            let ka = key(a), kb = key(b)
            let sa = start[ka] ?? a.created, sb = start[kb] ?? b.created
            if sa != sb { return sa > sb }
            if ka != kb { return ka > kb }
            return (a.take, a.id) < (b.take, b.id)
        }
    }

    /// следующий свободный ID проекта: папка создается атомарно, занятый номер пропускается
    private func allocateID(prefix: String) throws -> String {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: Paths.library.path)) ?? []
        // счетчик, чтобы номер дубля из корзины не выдавался заново
        let counter = Paths.library.appendingPathComponent(".last-\(prefix)")
        let last = Int(((try? String(contentsOf: counter, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        var n = max(last, names.compactMap { $0.hasPrefix(prefix + "-") ? Int($0.dropFirst(prefix.count + 1)) : nil }.max() ?? 0)
        for _ in 0..<1000 {
            n += 1
            let id = String(format: "%@-%04d", prefix, n)
            if (try? fm.createDirectory(at: Paths.library.appendingPathComponent(id), withIntermediateDirectories: false)) != nil {
                try? String(n).write(to: counter, atomically: true, encoding: .utf8)
                return id
            }
        }
        throw StudioError("could not allocate an ID")
    }

    private func save(_ t: Take) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? enc.encode(t) { try? d.write(to: t.folder.appendingPathComponent("meta.json")) }
        if let i = takes.firstIndex(where: { $0.id == t.id }) { takes[i] = t } else { takes.append(t); sortTakes() }
    }

    func trash(_ t: Take) {
        do {
            try FileManager.default.trashItem(at: t.folder, resultingItemURL: nil)
            takes.removeAll { $0.id == t.id }
            picked.remove(t.id)
        } catch { self.error = "could not move to Trash: \(error.localizedDescription)" }
    }

    /// Все дубли персонажа — в корзину (каждый своей папкой, вернуть можно из Корзины).
    func trashAll(for v: Voice, player: Player) {
        let list = takes(for: v)
        if let c = player.current, list.contains(where: { $0.wav == c }) { player.stop() }
        for t in list { trash(t) }
        let left = takes(for: v).count
        status = "Moved \(list.count - left) takes of \(v.name) to Trash" + (left > 0 ? " / failed: \(left)" : "")
    }

    func copyID(_ t: Take) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t.id, forType: .string)
        status = "Copied ID \(t.id)"
    }

    // MARK: 1. персонаж

    /// варианты голоса: по описанию (Qwen VoiceDesign) или пример + описание (VoxCPM2)
    func variants(prompt: String, sample: URL?) async throws -> [URL] {
        let dir = Paths.tmp.appendingPathComponent("V-\(Int(Date().timeIntervalSince1970))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let seed = Int.random(in: 1000..<90000)
        var job: [String: Any] = ["instruct": prompt, "text": Store.samplePhrase, "takes": 3, "seed": seed,
                                  "out_dir": dir.path, "name": "variant"]
        if let s = sample {
            job["op"] = "vox"
            job["ref"] = s.path
        } else {
            job["op"] = "design"
            job["lang"] = "Russian"
        }
        status = engines.states["mlx"] == .ready ? "Designing the voice…" : "Loading the voice model (about a minute the first time)…"
        let evs = try await engines.mlx.run(job) { [weak self] ev in
            if let d = ev["done"] as? Int, let n = ev["total"] as? Int {
                Task { @MainActor in self?.status = "Variant \(d) of \(n) ready" }
            }
        }
        status = ""
        return evs.compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0) } }
    }

    /// сохранить персонажа: образец переводится в WAV и кладется в studio/voices/<проект>/
    func addVoice(name: String, project: String, wav: URL, prompt: String?, group: String? = nil, sampleText: String = "") throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw StudioError("a name is required") }
        let dir = Paths.voiceFiles.appendingPathComponent(project)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = freeName(dir, clean.replacingOccurrences(of: "/", with: "-"))
        guard afconvert(wav, dst, mono: true) else { throw StudioError("can’t read this audio: \(wav.lastPathComponent)") }
        let byPrompt = !(prompt ?? "").isEmpty
        var id = "\(project).\(clean.lowercased().replacingOccurrences(of: " ", with: "_"))"
        var n = 2
        while registry.voices.contains(where: { $0.id == id }) { id = "\(project).\(clean.lowercased())_\(n)"; n += 1 }
        let v = Voice(id: id, project: project, name: clean, about: byPrompt ? prompt : "voice from a sample",
                      fx: nil, refs: ["ru": VoiceRef(wav: dst.path, text: byPrompt ? Store.samplePhrase : sampleText.trimmingCharacters(in: .whitespacesAndNewlines), engine: "sample")],
                      seeded: nil, prompt: byPrompt ? prompt : nil, created: isoNow())
        registry.voices.append(v)
        registry.removed?.removeAll { $0 == id }
        saveVoices()
        if let g = group { move(id, to: g) }
        voiceID = id
        status = "Character “\(clean)” created"
    }

    /// убрать персонажа: образец студии — в корзину; образцы игры не трогаем; дубли остаются
    func deleteVoice(_ v: Voice) {
        if ownsSample(v), let s = v.sample {
            try? FileManager.default.trashItem(at: URL(fileURLWithPath: s), resultingItemURL: nil)
        }
        registry.voices.removeAll { $0.id == v.id }
        if groups.member.removeValue(forKey: v.id) != nil { saveGroups() }
        if v.seeded == true {  // голос из characters.json: чтобы seed_voices.py не вернул его
            var r = registry.removed ?? []
            if !r.contains(v.id) { r.append(v.id) }
            registry.removed = r
        }
        saveVoices()
        voiceID = registry.voices.first?.id
        status = "Character “\(v.name)” removed"
    }

    /// образец сделан приложением (лежит в studio/voices и не из проекта): его можно отправить в корзину
    func ownsSample(_ v: Voice) -> Bool {
        guard v.seeded != true, let s = v.sample else { return false }
        return s.hasPrefix(Paths.voiceFiles.path)
    }

    /// изменить персонажа: имя, образец (новый файл) и промт. Прежний образец приложения — в корзину,
    /// образцы проектов (не из приложения) не трогаем. ID персонажа прежний, дубли остаются.
    func updateVoice(_ v: Voice, name: String, wav: URL, prompt: String?, sampleText: String? = nil) throws {
        guard let i = registry.voices.firstIndex(where: { $0.id == v.id }) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw StudioError("a name is required") }
        let p = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let byPrompt = !p.isEmpty
        var nv = registry.voices[i]
        nv.name = clean
        if wav.path != v.sample {
            let dir = Paths.voiceFiles.appendingPathComponent(v.project)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dst = freeName(dir, clean.replacingOccurrences(of: "/", with: "-"))
            guard afconvert(wav, dst, mono: true) else { throw StudioError("can’t read this audio: \(wav.lastPathComponent)") }
            if ownsSample(v), let old = v.sample {
                try? FileManager.default.trashItem(at: URL(fileURLWithPath: old), resultingItemURL: nil)
            }
            let said = (sampleText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            nv.refs = ["ru": VoiceRef(wav: dst.path, text: byPrompt ? Store.samplePhrase : said, engine: "sample")]
            if !byPrompt { nv.about = "voice from a sample" }
        } else if let said = sampleText?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let k = nv.refs["ru"] != nil ? "ru" : nv.refs.keys.sorted().first,
                  let r = nv.refs[k], r.text.replacingOccurrences(of: "+", with: "") != said {
            nv.refs[k]?.text = said  // поправили текст образца: ударения расставятся заново
        }
        nv.prompt = byPrompt ? p : nil
        if byPrompt { nv.about = p }
        if nv != v { nv.seeded = nil }  // правка из приложения: seed_voices.py ее не перетрет
        registry.voices[i] = nv
        saveVoices()
        status = "Character “\(clean)” saved"
    }

    /// временные варианты после выбора — в корзину
    func dropVariants(_ urls: [URL]) {
        let dirs = Set(urls.map { $0.deletingLastPathComponent() })
        for d in dirs where d.path.hasPrefix(Paths.tmp.path) {
            try? FileManager.default.trashItem(at: d, resultingItemURL: nil)
        }
    }

    // MARK: 2. запись

    func setRecording(_ u: URL, remember: Bool = true) {
        recording = u
        recordingSec = audioSeconds(u)
        if remember { UserDefaults.standard.set(u.path, forKey: "recording") }
    }

    /// звук, перетащенный на «Ваш голос»: копия в WAV рядом с записями
    func importRecording(_ src: URL) {
        let dst = freeName(Paths.recordings, src.deletingPathExtension().lastPathComponent)
        if afconvert(src, dst, mono: true) { setRecording(dst) } else { error = "can’t read this audio: \(src.lastPathComponent)" }
    }

    func pickRecording() {
        if let u = openAudio("Replace recording") { importRecording(u) }
    }

    // MARK: текст и ударения

    /// русский текст с «+» перед ударными гласными (то, что уйдет в ESpeech)
    var marked: String { tokens.map(\.text).joined() }

    /// разметить текст через полсекунды после последней правки
    func scheduleAccent() {
        accentTask?.cancel()
        guard mode == .text else { return }
        let t = text
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { tokens = []; accenting = false; return }
        if lang != "ru" {  // английский: только слова, ударения ставит модель
            tokens = markEmphasis(StressToken.split(t))
            accenting = false
            return
        }
        accenting = true
        accentTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
            do {
                let evs = try await engines.accent.run(["op": "accent", "text": t])
                if Task.isCancelled || t != text { return }
                let raw = evs.first(where: { $0["event"] as? String == "accent" })?["tokens"] as? [[String: Any]] ?? []
                tokens = raw.enumerated().map { i, x in
                    if let w = x["w"] as? String {
                        var tok = StressToken(id: i, text: w, isWord: true, src: x["src"] as? String ?? "model",
                                              homo: x["homo"] as? Bool ?? false)
                        if let f = overrides[StressToken.key(w)] { tok.text = StressToken.apply(w, f); tok.src = "user" }
                        return tok
                    }
                    return StressToken(id: i, text: x["t"] as? String ?? "", isWord: false, src: "", homo: false)
                }
                tokens = markEmphasis(tokens)
            } catch {
                if !Task.isCancelled { self.error = "Stress marks: \(error.localizedDescription)" }
            }
            if !Task.isCancelled { accenting = false }
        }
    }

    /// «ключ#номер» каждого слова: какое по счету это слово с таким написанием
    private func occurrence(_ toks: [StressToken]) -> [Int: String] {
        var seen: [String: Int] = [:], out: [Int: String] = [:]
        for t in toks where t.isWord {
            let k = StressToken.key(t.text)
            out[t.id] = "\(k)#\(seen[k, default: 0])"
            seen[k, default: 0] += 1
        }
        return out
    }

    private func markEmphasis(_ toks: [StressToken]) -> [StressToken] {
        let occ = occurrence(toks)
        return toks.map { var t = $0; t.emph = t.isWord && emphKeys.contains(occ[t.id] ?? ""); return t }
    }

    /// выделить слово интонацией или снять выделение
    func toggleEmphasis(_ id: Int) {
        guard let i = tokens.firstIndex(where: { $0.id == id }), let k = occurrence(tokens)[id] else { return }
        tokens[i].emph.toggle()
        if tokens[i].emph { emphKeys.insert(k) } else { emphKeys.remove(k) }
    }

    /// текст с выделенными словами в «*…*» (так он хранится в дубле)
    var starred: String { tokens.map { $0.emph ? "*\($0.text)*" : $0.text }.joined() }

    /// владелец выбрал ударение в слове: в этом тексте сразу, в общий словарь — на будущее
    func setStress(_ id: Int, form: String) {
        guard let i = tokens.firstIndex(where: { $0.id == id }) else { return }
        let lower = form.lowercased()
        let k = StressToken.key(form)
        overrides[k] = lower
        for j in tokens.indices where tokens[j].isWord && StressToken.key(tokens[j].text) == k {
            tokens[j].text = StressToken.apply(tokens[j].text, lower)
            tokens[j].src = "user"
        }
        _ = i
        Task {
            do { _ = try await engines.accent.run(["op": "learn", "form": lower]) } catch {
                self.error = "Stress dictionary: \(error.localizedDescription)"
            }
        }
    }

    // MARK: 3. дубли

    /// один дубль за нажатие: по записи (Seed-VC) или по тексту (ESpeech для русского, VoxCPM2 для английского)
    func generate() {
        guard let v = voice, !busy else { return }
        if registry.projects[v.project] == nil { healProjects() }
        guard let v = voice, let project = registry.projects[v.project] else { error = "this character has no project; pick it again"; return }
        let fromText = mode == .text
        if fromText {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            if accenting || tokens.isEmpty { error = "Stress marks are not ready yet"; return }
        } else {
            guard recording != nil, v.sample != nil else { return }
        }
        busy = true
        progress = 0
        error = nil
        let batch = "B-" + String(Int(Date().timeIntervalSince1970))
        let markup = fromText ? (tokens.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : starred) : nil
        let language = lang
        let rec = recording
        Task {
            do {
                let ev = try await makeTake(v, rec: fromText ? nil : rec, markup: markup, lang: language,
                                            tag: batch) { [weak self] p in self?.progress = p }
                storeTake(ev, voice: v, prefix: project.prefix, batch: batch, rec: fromText ? nil : rec,
                          markup: markup, lang: fromText ? language : nil)
                status = "Take ready in \(v.name)’s voice"
                lastBatch = batch
            } catch {
                self.error = error.localizedDescription
                status = ""
            }
            busy = false
            progress = nil
        }
    }

    /// сделать один дубль во временной папке; вернуть событие take (path, sec, seed, engine)
    private func makeTake(_ v: Voice, rec: URL?, markup: String?, lang: String, tag: String,
                          onProgress: @escaping (Double) -> Void) async throws -> [String: Any] {
        let tmp = Paths.tmp.appendingPathComponent(tag)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let seed = Int.random(in: 1000..<90000)
        func onEvent(_ from: Double, _ to: Double) -> ([String: Any]) -> Void {
            { ev in
                if ev["event"] as? String == "progress", let p = ev["pct"] as? Double {
                    Task { @MainActor in onProgress(from + (to - from) * p) }
                }
            }
        }
        var evs: [[String: Any]]
        if let markup {
            // ударения «+» и выделение «*слово*» уходят в запрос модели: речь сразу естественная, без доработки звука
            if lang == "ru" {
                let (r, refText) = try await russianRef(v)
                status = engines.states["espeech"] == .ready ? "Making a take in \(v.name)’s voice…" : "Loading the Russian speech model…"
                evs = try await engines.esp.run(["op": "tts", "ref": r, "ref_text": refText, "text": markup, "seed": seed,
                                                 "out_dir": tmp.path, "name": "take"], onEvent: onEvent(0, 1))
            } else {
                guard let r = v.refs["en"]?.wav ?? v.sample else { throw StudioError("\(v.name) has no voice sample") }
                status = engines.states["mlx"] == .ready ? "Making a take in \(v.name)’s voice…" : "Loading the speech model…"
                evs = try await engines.mlx.run(["op": "vox", "ref": r, "text": markup, "takes": 1, "seed": seed, "level": true,
                                                 "out_dir": tmp.path, "name": "take"], onEvent: onEvent(0, 1))
            }
        } else {
            guard let rec, let sample = v.sample else { throw StudioError("record your voice first") }
            status = engines.states["seedvc"] == .ready ? "Making a take in \(v.name)’s voice…" : "Loading the model (about a minute the first time)…"
            evs = try await engines.vc.run(["op": "vc", "source": rec.path, "ref": sample, "takes": 1, "seed": seed,
                                            "model": transferModel.rawValue,
                                            "out_dir": tmp.path, "name": "take"], onEvent: onEvent(0, 1))
        }
        guard let ev = evs.first(where: { $0["event"] as? String == "take" && $0["path"] != nil }) else {
            throw StudioError("the engine returned no take")
        }
        return ev
    }

    /// образец и его текст с ударениями для ESpeech; текста нет — распознать на этом Mac и запомнить
    private func russianRef(_ v: Voice) async throws -> (String, String) {
        let key = v.refs["ru"] != nil ? "ru" : (v.refs.keys.sorted().first ?? "ru")
        guard let r = v.refs[key] else { throw StudioError("\(v.name) has no voice sample") }
        var t = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            status = "Reading the voice sample of \(v.name)…"
            t = try await transcribe(URL(fileURLWithPath: r.wav), locale: "ru-RU")
            if let i = registry.voices.firstIndex(where: { $0.id == v.id }) {
                registry.voices[i].refs[key]?.text = t
                saveVoices()
            }
        }
        if !t.contains("+") {
            let evs = try await engines.accent.run(["op": "accent", "text": t])
            if let m = evs.first(where: { $0["event"] as? String == "accent" })?["marked"] as? String { t = m }
        }
        return (r.wav, t)
    }

    private func storeTake(_ ev: [String: Any], voice v: Voice, prefix: String, batch: String, rec: URL?,
                           markup: String?, lang: String?) {
        guard let path = ev["path"] as? String else { return }
        do {
            let id = try allocateID(prefix: prefix)
            try FileManager.default.moveItem(at: URL(fileURLWithPath: path),
                                             to: Paths.library.appendingPathComponent(id).appendingPathComponent("take.wav"))
            let n = (takes(for: v).map(\.take).max() ?? 0) + 1
            save(Take(id: id, project: v.project, voice: v.id, voiceName: v.name, engine: ev["engine"] as? String ?? "seedvc",
                      seed: ev["seed"] as? Int ?? 0, sec: ev["sec"] as? Double ?? 0, created: isoNow(), batch: batch, take: n,
                      star: false, recording: rec?.path, markup: markup, from: markup == nil ? "app" : "text", lang: lang))
        } catch { self.error = "take was not saved: \(error.localizedDescription)" }
        let tmp = URL(fileURLWithPath: path).deletingLastPathComponent()
        if (try? FileManager.default.contentsOfDirectory(atPath: tmp.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: tmp)
        }
    }

    /// заменить звук дубля: прежний take.wav — в корзину под именем «<ID> было …», ID и номер прежние
    private func swapAudio(_ t: Take, with new: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: t.wav.path) {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let named = t.folder.appendingPathComponent("\(t.id) before \(f.string(from: Date())).wav")
            try fm.moveItem(at: t.wav, to: named)
            try fm.trashItem(at: named, resultingItemURL: nil)
        }
        try fm.moveItem(at: new, to: t.wav)
    }

    /// переделать дубль: та же запись (или тот же текст) и тот же персонаж, новое зерно
    func redo(_ t: Take, player: Player) {
        guard !busy, !redoing.contains(t.id) else { return }
        guard let v = registry.voices.first(where: { $0.id == t.voice }), v.sample != nil else {
            error = "character \(t.voiceName) no longer exists"; return
        }
        let byText = t.recording == nil && t.markup != nil
        var rec: URL? = nil
        if !byText {
            guard let r = t.recording.map({ URL(fileURLWithPath: $0) }) ?? recording,
                  FileManager.default.fileExists(atPath: r.path) else { error = "the recording \(t.id) was made from is gone"; return }
            rec = r
        }
        redoing.insert(t.id)
        redoProgress[t.id] = 0
        error = nil
        status = "Redoing \(t.id)…"
        Task {
            do {
                let ev = try await makeTake(v, rec: rec, markup: byText ? t.markup : nil, lang: t.lang ?? "ru",
                                            tag: "R-\(t.id)-\(Int(Date().timeIntervalSince1970))") { [weak self] p in
                    self?.redoProgress[t.id] = p
                }
                guard let path = ev["path"] as? String else { throw StudioError("the engine returned no take") }
                if player.current == t.wav { player.stop() }
                try swapAudio(t, with: URL(fileURLWithPath: path))
                let tmp = URL(fileURLWithPath: path).deletingLastPathComponent()
                if (try? FileManager.default.contentsOfDirectory(atPath: tmp.path))?.isEmpty == true {
                    try? FileManager.default.removeItem(at: tmp)
                }
                var nt = t
                nt.seed = ev["seed"] as? Int ?? t.seed
                nt.sec = ev["sec"] as? Double ?? audioSeconds(t.wav)
                nt.created = isoNow()
                nt.engine = ev["engine"] as? String ?? t.engine
                nt.recording = rec?.path
                nt.from = byText ? "text" : "app"
                save(nt)
                status = "\(t.id) redone"
            } catch {
                self.error = "\(t.id): \(error.localizedDescription)"
                status = ""
            }
            redoing.remove(t.id)
            redoProgress[t.id] = nil
        }
    }

    /// заменить дубль готовым файлом (ID прежний)
    func replaceTake(_ t: Take, with src: URL, player: Player) {
        let tmp = Paths.tmp.appendingPathComponent("\(t.id)-file-\(Int(Date().timeIntervalSince1970)).wav")
        guard afconvert(src, tmp, mono: true) else { error = "can’t read this audio: \(src.lastPathComponent)"; return }
        do {
            if player.current == t.wav { player.stop() }
            try swapAudio(t, with: tmp)
            var nt = t
            nt.sec = audioSeconds(t.wav)
            nt.created = isoNow()
            nt.engine = "file"
            nt.seed = 0
            nt.from = "file: \(src.lastPathComponent)"
            save(nt)
            status = "\(t.id) replaced with a file"
        } catch { self.error = "\(t.id) was not replaced: \(error.localizedDescription)" }
    }

    func pickTakeFile(_ t: Take, player: Player) {
        if let u = openAudio("Replace \(t.id)") { replaceTake(t, with: u, player: player) }
    }

    private func openAudio(_ title: String) -> URL? {
        let p = NSOpenPanel()
        p.title = title
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = false
        return p.runModal() == .OK ? p.url : nil
    }

    // MARK: 4. скачать

    func download() {
        let chosen = takes.filter { picked.contains($0.id) }
        guard !chosen.isEmpty else { return }
        try? FileManager.default.createDirectory(at: Paths.downloads, withIntermediateDirectories: true)
        var out: [URL] = []
        for t in chosen {
            let dst = freeName(Paths.downloads, "\(t.voiceName) \(t.id)")
            if afconvert(t.wav, dst) { out.append(dst) }
        }
        if out.isEmpty { error = "nothing was exported"; return }
        status = "Exported \(out.count) to Downloads → Dubwright"
        picked.removeAll()
        NSWorkspace.shared.activateFileViewerSelecting(out)
    }
}
