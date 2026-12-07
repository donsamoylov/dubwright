import Foundation
import Speech

/// Текст образца голоса, если его нет: распознавание речи macOS, только на этом Mac (ничего не уходит в сеть).
func transcribe(_ url: URL, locale: String) async throws -> String {
    let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
    }
    let hint = "Fill in what is said in the voice sample: right-click the character → Edit."
    guard status == .authorized else {
        throw StudioError("Speech recognition is off for Dubwright (System Settings → Privacy & Security). \(hint)")
    }
    guard let r = SFSpeechRecognizer(locale: Locale(identifier: locale)), r.supportsOnDeviceRecognition else {
        throw StudioError("On-device speech recognition for \(locale) is not available. \(hint)")
    }
    let req = SFSpeechURLRecognitionRequest(url: url)
    req.requiresOnDeviceRecognition = true
    req.shouldReportPartialResults = false
    return try await withCheckedThrowingContinuation { c in
        var done = false
        r.recognitionTask(with: req) { res, err in
            if done { return }
            if let err { done = true; c.resume(throwing: StudioError("Could not read the voice sample: \(err.localizedDescription). \(hint)")); return }
            if let res, res.isFinal {
                done = true
                let t = res.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { c.resume(throwing: StudioError("No words found in the voice sample. \(hint)")) } else { c.resume(returning: t) }
            }
        }
    }
}

/// Слова записи со временем (распознавание на этом Mac): [(слово, начало, длительность)]
func transcribeWords(_ url: URL, locale: String) async throws -> [(String, Double, Double)] {
    let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
        SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
    }
    guard status == .authorized, let r = SFSpeechRecognizer(locale: Locale(identifier: locale)), r.supportsOnDeviceRecognition else {
        throw StudioError("on-device speech recognition is not available")
    }
    let req = SFSpeechURLRecognitionRequest(url: url)
    req.requiresOnDeviceRecognition = true
    req.shouldReportPartialResults = false
    return try await withCheckedThrowingContinuation { c in
        var done = false
        r.recognitionTask(with: req) { res, err in
            if done { return }
            if let err { done = true; c.resume(throwing: err); return }
            if let res, res.isFinal {
                done = true
                c.resume(returning: res.bestTranscription.segments.map { ($0.substring, $0.timestamp, $0.duration) })
            }
        }
    }
}

/// Где в дубле звучат нужные слова: распознать слова и сопоставить с текстом; что не сопоставилось —
/// по соседям пропорционально длине слов; без распознавания — по всей длине звука.
func wordSpans(audio: URL, words: [String], want: [Int], locale: String) async -> [[Double]] {
    func norm(_ w: String) -> String {
        w.lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter }
    }
    let exp = words.map(norm)
    let total = audioSeconds(audio)
    var start = [Double?](repeating: nil, count: exp.count), end = [Double?](repeating: nil, count: exp.count)
    if let rec = try? await transcribeWords(audio, locale: locale), !rec.isEmpty {
        let got = rec.map { norm($0.0) }
        // выравнивание последовательностей слов (как diff): совпадение, если слова похожи
        func sim(_ a: String, _ b: String) -> Double {
            if a == b { return 1 }
            let x = Array(a), y = Array(b)
            guard !x.isEmpty, !y.isEmpty else { return 0 }
            var d = Array(0...y.count)
            for i in 1...x.count {
                var prev = d[0]; d[0] = i
                for j in 1...y.count {
                    let t = d[j]
                    d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (x[i - 1] == y[j - 1] ? 0 : 1))
                    prev = t
                }
            }
            return 1 - Double(d[y.count]) / Double(max(x.count, y.count))
        }
        let n = exp.count, m = got.count
        var score = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
        for i in 1...max(1, n) where n > 0 {
            for j in 1...max(1, m) where m > 0 {
                let s = sim(exp[i - 1], got[j - 1])
                score[i][j] = max(score[i - 1][j], score[i][j - 1], score[i - 1][j - 1] + (s >= 0.5 ? s : -1))
            }
        }
        var i = n, j = m
        while i > 0 && j > 0 {
            let s = sim(exp[i - 1], got[j - 1])
            if s >= 0.5 && score[i][j] == score[i - 1][j - 1] + s {
                start[i - 1] = rec[j - 1].1
                end[i - 1] = rec[j - 1].1 + rec[j - 1].2
                i -= 1; j -= 1
            } else if score[i][j] == score[i - 1][j] { i -= 1 } else { j -= 1 }
        }
    }
    // несопоставленные: между соседями, пропорционально числу букв
    let weight = exp.map { Double(max(1, $0.count)) }
    var out: [[Double]] = []
    for w in want where w < exp.count {
        if let s = start[w], let e = end[w] { out.append([max(0, s - 0.02), min(total, e + 0.02)]); continue }
        var a = w - 1; while a >= 0 && end[a] == nil { a -= 1 }
        var b = w + 1; while b < exp.count && start[b] == nil { b += 1 }
        let t0 = a >= 0 ? end[a]! : 0.05
        let t1 = b < exp.count ? start[b]! : max(t0, total - 0.05)
        let lo = a + 1, hi = b - 1
        let sum = (lo...hi).reduce(0.0) { $0 + weight[$1] }
        let before = (lo..<w).reduce(0.0) { $0 + weight[$1] }
        let s = t0 + (t1 - t0) * before / sum
        out.append([s, s + (t1 - t0) * weight[w] / sum])
    }
    return out
}
