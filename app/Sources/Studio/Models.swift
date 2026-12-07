import Foundation

struct Project: Codable, Hashable {
    var title: String
    var prefix: String
    var about: String?
    var export: String?
    var `private`: Bool?
}

struct VoiceRef: Codable, Hashable {
    var wav: String
    var text: String
    var engine: String
    var model: String?
}

/// Персонаж: образец голоса (и, если голос подобран по описанию, сам промт).
struct Voice: Codable, Hashable, Identifiable {
    var id: String
    var project: String
    var name: String
    var about: String?
    var fx: String?
    var refs: [String: VoiceRef]
    var seeded: Bool?
    var prompt: String?
    var created: String?

    /// образец для переноса голоса: русский, потом английский
    var sample: String? { (refs["ru"] ?? refs["en"] ?? refs.values.first)?.wav }
}

struct Registry: Codable {
    var _about: String?
    var projects: [String: Project]
    var voices: [Voice]
    var removed: [String]?
}

/// Группа персонажей в левой панели (внутри проекта). Хранится в studio/groups.json:
/// voices.json переписывает seed_voices.py, а группы — это только раскладка списка.
struct VoiceGroup: Codable, Hashable, Identifiable {
    var id: String
    var project: String
    var name: String
}

struct Groups: Codable {
    var groups: [VoiceGroup] = []
    var member: [String: String] = [:]   // id персонажа → id группы
}

/// Дубль в библиотеке: studio/library/<id>/take.wav + meta.json (его же читает tools/studio.py).
struct Take: Codable, Identifiable, Hashable {
    var id: String
    var project: String
    var voice: String
    var voiceName: String
    var engine: String
    var seed: Int
    var sec: Double
    var created: String
    var batch: String
    var take: Int
    var star: Bool
    var recording: String?      // запись, по которой сделан дубль
    var markup: String?         // старые дубли по тексту
    var from: String?

    var folder: URL { Paths.library.appendingPathComponent(id) }
    var wav: URL { folder.appendingPathComponent("take.wav") }
}

func isoNow() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    f.timeZone = .current
    return f.string(from: Date())
}
