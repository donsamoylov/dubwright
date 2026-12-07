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
    var markup: String?         // текст дубля по тексту (с «+» у русского)
    var from: String?
    var lang: String? = nil     // язык дубля по тексту: ru / en

    var folder: URL { Paths.library.appendingPathComponent(id) }
    var wav: URL { folder.appendingPathComponent("take.wav") }
}

func isoNow() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    f.timeZone = .current
    return f.string(from: Date())
}

/// Кусок русского текста: слово с «+» перед ударной гласной или то, что между словами.
struct StressToken: Identifiable, Hashable {
    let id: Int
    var text: String
    var isWord: Bool
    var src: String      // dict — из словаря, model — RUAccent, user — выбрано вручную, one — один слог
    var homo: Bool       // омограф: ударение зависит от смысла
    var emph = false     // слово выделяется интонацией (белое)

    static let vowels = Set("аеёиоуыэюяАЕЁИОУЫЭЮЯ")

    var plain: String { text.replacingOccurrences(of: "+", with: "") }

    /// «*слово*» в тексте дубля: чистый текст (с «+»), слова без «+» и номера выделенных слов
    static func parseStars(_ m: String) -> (String, [String], [Int]) {
        var clean = "", inStar = false, star: [Bool] = []
        for ch in m {
            if ch == "*" { inStar.toggle(); continue }
            clean.append(ch)
            star.append(inStar)
        }
        var words: [String] = [], emph: [Int] = [], pos = 0
        for t in split(clean) {
            if t.isWord {
                if pos < star.count && star[pos] { emph.append(words.count) }
                words.append(t.text.replacingOccurrences(of: "+", with: ""))
            }
            pos += t.text.count
        }
        return (clean, words, emph)
    }

    /// разбить текст на слова и промежутки (английский: без ударений)
    static func split(_ s: String) -> [StressToken] {
        var out: [StressToken] = []
        var buf = "", inWord = false
        func flush() {
            if !buf.isEmpty { out.append(StressToken(id: out.count, text: buf, isWord: inWord, src: inWord ? "one" : "", homo: false)) }
            buf = ""
        }
        for ch in s {
            let w = ch.isLetter || ch.isNumber || ch == "+" || ((ch == "'" || ch == "’" || ch == "-") && inWord)
            if w != inWord { flush(); inWord = w }
            buf.append(ch)
        }
        flush()
        return out
    }
    var vowelCount: Int { plain.filter { Self.vowels.contains($0) }.count }

    /// варианты ударения: «+» перед каждой гласной (с «ё» ударение одно — на ней)
    var options: [String] {
        let p = Array(plain)
        if p.contains(where: { $0 == "ё" || $0 == "Ё" }) { return [plain] }
        return p.indices.filter { Self.vowels.contains(p[$0]) }.map { i in String(p[..<i]) + "+" + String(p[i...]) }
    }

    /// ключ словаря: строчными, без «+», «ё» как «е»
    static func key(_ w: String) -> String {
        w.replacingOccurrences(of: "+", with: "").lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// наложить форму (строчными, с «+») на слово с сохранением регистра
    static func apply(_ word: String, _ form: String) -> String {
        let plain = Array(word.replacingOccurrences(of: "+", with: ""))
        var out = "", i = 0
        for ch in form {
            if ch == "+" { out.append("+"); continue }
            guard i < plain.count else { return word }
            let o = plain[i]
            if ch == "ё" { out.append(o.isUppercase ? "Ё" : "ё") } else { out.append(o) }
            i += 1
        }
        return i == plain.count ? out : word
    }
}
