import AVFoundation
import Foundation

/// Запись с микрофона в WAV 44,1 кГц моно, с уровнем громкости.
@MainActor
final class Recorder: ObservableObject {
    @Published var recording = false
    @Published var level: Float = 0
    @Published var levels: [Float] = []    // история громкости для живой волны
    @Published var elapsed: Double = 0
    @Published var denied = false
    private var rec: AVAudioRecorder?
    private var timer: Timer?
    private var url: URL?

    func start() async -> Bool {
        let ok = await AVCaptureDevice.requestAccess(for: .audio)
        guard ok else { denied = true; return false }
        denied = false
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let u = Paths.recordings.appendingPathComponent("recording \(f.string(from: Date())).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        guard let r = try? AVAudioRecorder(url: u, settings: settings) else { return false }
        r.isMeteringEnabled = true
        guard r.record() else { return false }
        rec = r
        url = u
        recording = true
        elapsed = 0
        levels = []
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        return true
    }

    private func tick() {
        guard let r = rec else { return }
        r.updateMeters()
        level = max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))
        levels.append(pow(max(0, min(1, (r.peakPower(forChannel: 0) + 45) / 45)), 1.6))
        elapsed = r.currentTime
    }

    /// остановить; вернуть файл записи
    func stop() -> URL? {
        rec?.stop()
        rec = nil
        timer?.invalidate()
        timer = nil
        recording = false
        level = 0
        return url
    }
}
