import Accelerate
import AVFoundation
import Foundation
import SwiftOGG

/// Zamiana dowolnego nagrania na WAV 16 kHz mono (format Whispera, ok. 115 MB na godzinę).
/// Ogg/Opus z PLAUD dekodujemy biblioteką SwiftOGG (ryzyko R9), resztę przez AVFoundation.
enum AudioConverter {
    static let targetRate = 16_000.0

    enum ConvertError: LocalizedError {
        case unreadable, empty
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Nie udało się odczytać pliku audio."
            case .empty: return "Plik audio jest pusty."
            }
        }
    }

    /// Zwraca czas trwania w sekundach.
    @discardableResult
    static func toWav16k(src: URL, dest: URL) throws -> Double {
        let ext = src.pathExtension.lowercased()
        let samples = (ext == "ogg" || ext == "opus") ? try decodeOggOpus(src) : try decodeWithAVFoundation(src)
        guard !samples.isEmpty else { throw ConvertError.empty }
        try writeWav16(samples: samples, to: dest)
        return Double(samples.count) / targetRate
    }

    // MARK: - Ogg/Opus

    private static func decodeOggOpus(_ url: URL) throws -> [Float] {
        let data = try Data(contentsOf: url)
        let head = opusHead(data)
        let channels = max(1, head.channels)
        // SwiftOGG dekoduje z częstotliwością najbliższą tej z nagłówka (8/12/16/24/48 kHz).
        let rate = closestOpusRate(head.inputRate)
        let decoder = try OGGDecoder(audioData: data)   // PCM Float32 przeplatany
        let pcm = decoder.pcmData
        return pcm.withUnsafeBytes { raw -> [Float] in
            let all = raw.bindMemory(to: Float.self)
            let frames = all.count / channels
            guard frames > 0, let base = all.baseAddress else { return [] }
            if channels == 1 {
                return resampleTo16k(base, count: frames, rate: rate)
            }
            var mono = [Float](repeating: 0, count: frames)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += base[f * channels + c] }
                mono[f] = sum / Float(channels)
            }
            return mono.withUnsafeBufferPointer { resampleTo16k($0.baseAddress!, count: frames, rate: rate) }
        }
    }

    /// Nagłówek „OpusHead”: bajt 9 = liczba kanałów, bajty 12–15 = oryginalna częstotliwość (LE).
    private static func opusHead(_ data: Data) -> (channels: Int, inputRate: Int) {
        let probe = data.prefix(4096)
        guard let r = probe.range(of: Data("OpusHead".utf8)), r.lowerBound + 16 <= probe.endIndex else { return (1, 48_000) }
        let b = r.lowerBound
        let channels = Int(probe[b + 9])
        let rate = Int(probe[b + 12]) | Int(probe[b + 13]) << 8 | Int(probe[b + 14]) << 16 | Int(probe[b + 15]) << 24
        return (channels, rate)
    }

    private static func closestOpusRate(_ input: Int) -> Int {
        [8_000, 12_000, 16_000, 24_000, 48_000].min { abs($0 - input) < abs($1 - input) } ?? 48_000
    }

    private static func resampleTo16k(_ input: UnsafePointer<Float>, count: Int, rate: Int) -> [Float] {
        switch rate {
        case 16_000: return Array(UnsafeBufferPointer(start: input, count: count))
        case 48_000: return decimate48to16(input, count: count)
        default:     // 8/12/24 kHz — rzadkie; interpolacja liniowa
            let ratio = Double(rate) / targetRate
            let n = Int(Double(count) / ratio)
            var out = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let x = Double(i) * ratio
                let j = Int(x)
                let t = Float(x - Double(j))
                out[i] = j + 1 < count ? input[j] * (1 - t) + input[j + 1] * t : input[min(j, count - 1)]
            }
            return out
        }
    }

    /// 48 kHz → 16 kHz: filtr dolnoprzepustowy (okienkowany sinc) + co trzecia próbka.
    private static func decimate48to16(_ input: UnsafePointer<Float>, count: Int) -> [Float] {
        let taps = lowPassTaps
        let p = taps.count
        guard count > p else { return [] }
        let n = (count - p) / 3 + 1
        var out = [Float](repeating: 0, count: n)
        taps.withUnsafeBufferPointer { f in
            vDSP_desamp(input, 3, f.baseAddress!, &out, vDSP_Length(n), vDSP_Length(p))
        }
        return out
    }

    private static let lowPassTaps: [Float] = {
        let n = 63
        let fc: Float = 7_200 / 48_000   // odcięcie poniżej 8 kHz (Nyquist dla 16 kHz)
        var h = [Float](repeating: 0, count: n)
        let m = Float(n - 1) / 2
        for i in 0..<n {
            let x = Float(i) - m
            let sinc = x == 0 ? 2 * fc : sin(2 * .pi * fc * x) / (.pi * x)
            let window = 0.54 - 0.46 * cos(2 * .pi * Float(i) / Float(n - 1))  // Hamming
            h[i] = sinc * window
        }
        let sum = h.reduce(0, +)
        return h.map { $0 / sum }
    }()

    // MARK: - Pozostałe formaty (m4a, mp3, wav…)

    private static func decodeWithAVFoundation(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: outFormat) else {
            throw ConvertError.unreadable
        }
        let chunk: AVAudioFrameCount = 1 << 18
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { throw ConvertError.unreadable }
        let ratio = targetRate / file.processingFormat.sampleRate
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: AVAudioFrameCount(Double(chunk) * ratio) + 1024) else {
            throw ConvertError.unreadable
        }
        var result: [Float] = []
        result.reserveCapacity(Int(Double(file.length) * ratio) + 1024)
        var finished = false
        while true {
            outBuf.frameLength = 0
            var error: NSError?
            let status = converter.convert(to: outBuf, error: &error) { _, outStatus in
                if finished { outStatus.pointee = .endOfStream; return nil }
                do {
                    try file.read(into: inBuf, frameCount: chunk)
                } catch {
                    finished = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if inBuf.frameLength == 0 {
                    finished = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return inBuf
            }
            if let error { throw error }
            if let ch = outBuf.floatChannelData, outBuf.frameLength > 0 {
                result.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: Int(outBuf.frameLength)))
            }
            if status == .endOfStream || status == .error { break }
        }
        return result
    }

    // MARK: - Zapis WAV (PCM 16-bit)

    private static func writeWav16(samples: [Float], to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        let dataBytes = UInt32(samples.count * 2)
        var header = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; header.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; header.append(Data(bytes: &x, count: 2)) }
        header.append(Data("RIFF".utf8)); u32(36 + dataBytes)
        header.append(Data("WAVE".utf8))
        header.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(targetRate)); u32(UInt32(targetRate) * 2); u16(2); u16(16)
        header.append(Data("data".utf8)); u32(dataBytes)
        try handle.write(contentsOf: header)

        let block = 1 << 20
        var start = 0
        while start < samples.count {
            let end = min(start + block, samples.count)
            var ints = [Int16](repeating: 0, count: end - start)
            for i in start..<end {
                let v = max(-1, min(1, samples[i]))
                ints[i - start] = Int16(v * 32_767)
            }
            try ints.withUnsafeBytes { try handle.write(contentsOf: Data($0)) }
            start = end
        }
    }
}
