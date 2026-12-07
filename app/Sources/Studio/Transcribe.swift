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
