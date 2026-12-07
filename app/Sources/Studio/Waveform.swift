import AVFoundation
import SwiftUI

/// Огибающая файла: громкость по кусочкам 0…1 и длина в секундах.
struct Wave {
    var peaks: [Float]
    var sec: Double
}

enum WaveReader {
    /// RMS по `bins` кусочкам, нормировано на самый громкий
    static func read(_ url: URL, bins: Int = 800) -> Wave {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0 else { return Wave(peaks: [], sec: 0) }
        let fmt = f.processingFormat
        let total = Double(f.length)
        let sec = total / f.fileFormat.sampleRate
        let chunk: AVAudioFrameCount = 65536
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { return Wave(peaks: [], sec: sec) }
        var sum = [Double](repeating: 0, count: bins)
        var cnt = [Int](repeating: 0, count: bins)
        let chans = Int(fmt.channelCount)
        var frame = 0
        while true {
            do { try f.read(into: buf, frameCount: chunk) } catch { break }
            let n = Int(buf.frameLength)
            guard n > 0, let ch = buf.floatChannelData else { break }
            for i in 0..<n {
                var v: Float = 0
                for c in 0..<chans { v += ch[c][i] }
                v /= Float(chans)
                let b = min(bins - 1, Int(Double(frame + i) / total * Double(bins)))
                sum[b] += Double(v * v)
                cnt[b] += 1
            }
            frame += n
        }
        var rms = (0..<bins).map { cnt[$0] > 0 ? Float((sum[$0] / Double(cnt[$0])).squareRoot()) : 0 }
        let m = rms.max() ?? 0
        if m > 0 { rms = rms.map { pow($0 / m, 0.8) } }
        return Wave(peaks: rms, sec: sec)
    }
}

/// Кэш огибающих: файл читается один раз (ключ — путь и время изменения).
@MainActor
enum WaveCache {
    private static var store: [String: Wave] = [:]

    static func load(_ url: URL) async -> Wave {
        let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)#\(d)"
        if let w = store[key] { return w }
        let w = await Task.detached(priority: .utility) { WaveReader.read(url) }.value
        store[key] = w
        return w
    }
}

/// Полоски громкости в заданном числе столбиков (берется максимум кусочков).
private func columns(_ peaks: [Float], _ n: Int) -> [Float] {
    guard !peaks.isEmpty, n > 0 else { return [] }
    return (0..<n).map { i in
        let a = i * peaks.count / n
        let b = max(a + 1, (i + 1) * peaks.count / n)
        return peaks[a..<min(b, peaks.count)].max() ?? 0
    }
}

/// Волна с бегунком. Щелчок — играть отсюда, перетаскивание — перемотка.
struct Waveform: View {
    @EnvironmentObject var player: Player
    let url: URL
    let peaks: [Float]
    var height: CGFloat = 34

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            let active = player.current == url
            let frac = active ? player.fraction : 0
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let step: CGFloat = 3
                    let n = max(1, Int(size.width / step))
                    let cols = columns(peaks, n)
                    let mid = size.height / 2
                    for i in 0..<n {
                        let v = cols.isEmpty ? 0 : CGFloat(cols[i])
                        let bh = max(2, v * (size.height - 4))
                        let r = CGRect(x: CGFloat(i) * step, y: mid - bh / 2, width: 2, height: bh)
                        let played = active && (CGFloat(i) + 0.5) / CGFloat(n) <= frac
                        ctx.fill(Path(roundedRect: r, cornerRadius: 1),
                                 with: .color(played ? Color.accentColor : Color.secondary.opacity(0.5)))
                    }
                }
                if active {
                    let x = CGFloat(frac) * w
                    Rectangle().fill(Color.primary.opacity(0.85))
                        .frame(width: 2, height: g.size.height)
                        .offset(x: x - 1)
                    Circle().fill(Color.primary)
                        .frame(width: 10, height: 10)
                        .shadow(radius: 1)
                        .offset(x: x - 5, y: -3)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in player.scrub(url, to: Double(v.location.x / w)) }
                    .onEnded { v in player.release(url, at: Double(v.location.x / w)) }
            )
        }
        .frame(height: height)
        .help("Click to play from here, drag to scrub")
    }
}

/// ▶ + волна + время. Между кнопкой и волной можно вставить подпись.
struct AudioStrip<Label: View>: View {
    @EnvironmentObject var player: Player
    let url: URL
    var height: CGFloat = 34
    var version = ""            // меняется, когда звук по тому же пути заменили
    @ViewBuilder var label: Label
    @State private var wave: Wave? = nil

    var body: some View {
        HStack(spacing: 10) {
            Button { player.toggle(url) } label: {
                Image(systemName: player.playing == url ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .help(player.playing == url ? "Pause" : "Play")
            label
            Waveform(url: url, peaks: wave?.peaks ?? [], height: height)
            Text(timeText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 74, alignment: .trailing)
        }
        .task(id: url.path + "#" + version) { wave = await WaveCache.load(url) }
    }

    private var timeText: String {
        let total = wave?.sec ?? 0
        return player.current == url ? "\(clock(player.time)) / \(clock(total))" : clock(total)
    }
}

extension AudioStrip where Label == EmptyView {
    init(url: URL, height: CGFloat = 34, version: String = "") {
        self.init(url: url, height: height, version: version) { EmptyView() }
    }
}

/// Волна, которая растет во время записи (последние столбики справа).
struct LiveWave: View {
    let levels: [Float]
    var height: CGFloat = 40

    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 3
            let n = max(1, Int(size.width / step))
            let tail = levels.suffix(n)
            let mid = size.height / 2
            for (i, v) in tail.enumerated() {
                let bh = max(2, CGFloat(v) * (size.height - 4))
                let r = CGRect(x: CGFloat(i) * step, y: mid - bh / 2, width: 2, height: bh)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(v > 0.95 ? .orange : .red))
            }
        }
        .frame(height: height)
    }
}
