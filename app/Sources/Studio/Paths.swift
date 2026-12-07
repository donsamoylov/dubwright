import AVFoundation
import Foundation

/// Пути проекта «озвучка». Модели и окружения игры только читаем.
enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let oz = home.appendingPathComponent("озвучка")
    static let studio = oz.appendingPathComponent("studio")
    static let library = studio.appendingPathComponent("library")
    static let tmp = library.appendingPathComponent("_tmp")
    static let recordings = studio.appendingPathComponent("recordings")
    static let voiceFiles = studio.appendingPathComponent("voices")
    static let logs = studio.appendingPathComponent("logs")
    static let voices = studio.appendingPathComponent("voices.json")
    static let groups = studio.appendingPathComponent("groups.json")
    static let engines = studio.appendingPathComponent("engines")
    static let downloads = home.appendingPathComponent("Downloads/Dubwright")

    /// Все скачанное (модели, код Seed-VC, среды Python) — в одной папке; ее чистит сторож, когда Dubwright.app удален.
    /// Первое место — новое, второе — где это лежало раньше на этом Mac.
    static let models = oz.appendingPathComponent("models")
    private static func first(_ c: [URL]) -> URL { c.first { FileManager.default.fileExists(atPath: $0.path) } ?? c[0] }
    static var seedVC: URL { first([models.appendingPathComponent("seed-vc"), oz.appendingPathComponent("seed-vc")]) }
    static var pyVC: URL {
        first([models.appendingPathComponent("env-vc/bin/python"), oz.appendingPathComponent("seed-vc/.venv/bin/python")])
    }
    static var pyMLX: URL {
        first([models.appendingPathComponent("env-mlx/bin/python"), oz.appendingPathComponent("observer/.venv/bin/python")])
    }
    static var pyF5: URL { models.appendingPathComponent("env-f5/bin/python") }
    static var espeech: URL { models.appendingPathComponent("espeech_sft256k") }
    static var ruaccent: URL { models.appendingPathComponent("ruaccent") }
    /// общий словарь русских ударений проекта «озвучка» (его же правит tools/stress.py)
    static let stressDict = oz.appendingPathComponent("stress_dict.json")
    /// кэш моделей MLX: в папке моделей, если она уже там; иначе обычный кэш Hugging Face
    static var hfCache: URL? {
        let u = models.appendingPathComponent("hf")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func ensure() {
        for d in [library, tmp, recordings, voiceFiles, logs] {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }
}

/// afconvert из macOS: любой звук → WAV 16 бит (моно по желанию)
@discardableResult
func afconvert(_ src: URL, _ dst: URL, mono: Bool = false) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
    p.arguments = ["-f", "WAVE", "-d", "LEI16"] + (mono ? ["-c", "1"] : []) + [src.path, dst.path]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run(); p.waitUntilExit() } catch { return false }
    return p.terminationStatus == 0 && FileManager.default.fileExists(atPath: dst.path)
}

/// свободное имя файла в папке: «Имя.wav», «Имя 2.wav»…
func freeName(_ dir: URL, _ base: String, _ ext: String = "wav") -> URL {
    var u = dir.appendingPathComponent("\(base).\(ext)")
    var n = 2
    while FileManager.default.fileExists(atPath: u.path) {
        u = dir.appendingPathComponent("\(base) \(n).\(ext)")
        n += 1
    }
    return u
}

func audioSeconds(_ u: URL) -> Double {
    guard let f = try? AVAudioFile(forReading: u) else { return 0 }
    return Double(f.length) / f.fileFormat.sampleRate
}

func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
