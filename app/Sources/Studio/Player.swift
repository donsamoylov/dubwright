import AVFoundation
import Foundation

/// Проигрывание образцов, записей и дублей: один звук за раз, с бегунком.
@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playing: URL? = nil      // что звучит сейчас
    @Published var current: URL? = nil      // файл под бегунком (звучит или на паузе)
    @Published var fraction: Double = 0     // положение бегунка 0…1
    @Published var time: Double = 0
    private var p: AVAudioPlayer?
    private var timer: Timer?

    /// ▶ / ⏸ для файла
    func toggle(_ url: URL) {
        if playing == url { pause(); return }
        guard load(url) else { return }
        if fraction >= 0.995 { set(0) }
        play()
    }

    func pause() {
        p?.pause()
        playing = nil
        stopTimer()
        tick()
    }

    /// полная остановка: бегунок пропадает
    func stop() {
        p?.stop()
        p = nil
        playing = nil
        current = nil
        fraction = 0
        time = 0
        stopTimer()
    }

    /// перетаскивание бегунка: звук молчит, бегунок едет за мышью
    func scrub(_ url: URL, to f: Double) {
        guard load(url) else { return }
        if playing != nil { p?.pause(); playing = nil; stopTimer() }
        set(f)
    }

    /// отпустили бегунок: играем с этого места
    func release(_ url: URL, at f: Double) {
        scrub(url, to: f)
        if f < 0.995 { play() }
    }

    // MARK: -

    private func load(_ url: URL) -> Bool {
        if current == url, p != nil { return true }
        stop()
        guard let a = try? AVAudioPlayer(contentsOf: url) else { return false }
        a.delegate = self
        a.prepareToPlay()
        p = a
        current = url
        return true
    }

    private func play() {
        guard let a = p else { return }
        a.play()
        playing = current
        stopTimer()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func set(_ f: Double) {
        guard let a = p else { return }
        let c = max(0, min(1, f))
        a.currentTime = c * a.duration
        fraction = c
        time = a.currentTime
    }

    private func tick() {
        guard let a = p, a.duration > 0 else { return }
        time = a.currentTime
        fraction = a.currentTime / a.duration
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.playing = nil
            self.stopTimer()
            self.set(0)
        }
    }
}
