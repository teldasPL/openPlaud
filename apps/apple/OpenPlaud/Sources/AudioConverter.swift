import Accelerate
import AVFoundation
import Foundation
import SwiftOGG

/// Zamiana dowolnego nagrania na WAV 16 kHz mono (format Whispera, ok. 115 MB na godzinę).
/// Wersja 0.2: dekodowanie i zapis strumieniowo, w kawałkach po ok. 5 min — stałe zużycie pamięci
/// niezależnie od długości nagrania (ryzyko R14: 0.1 wczytywało całe nagranie, ok. 0,8 GB/h).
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

    /// Zwraca czas trwania w sekundach. `progress` 0…1.
    @discardableResult
    static func toWav16k(src: URL, dest: URL, progress: ((Double) -> Void)? = nil) throws -> Double {
        let writer = try WavWriter(url: dest)
        let ext = src.pathExtension.lowercased()
        do {
            if ext == "ogg" || ext == "opus" {
                try decodeOggOpus(src, into: writer, progress: progress)
            } else {
                try decodeWithAVFoundation(src, into: writer, progress: progress)
            }
            try writer.finish()
        } catch {
            try? writer.finish()
            throw error
        }
        guard writer.sampleCount > 0 else { throw ConvertError.empty }
        return Double(writer.sampleCount) / targetRate
    }

    // MARK: - Ogg/Opus (PLAUD)

    private static func decodeOggOpus(_ url: URL, into writer: WavWriter, progress: ((Double) -> Void)?) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let split = try OggOpusChunker.split(data, maxGranules: 48_000 * 300)   // ok. 5 min na kawałek
        let head = opusHead(split.header)
        let channels = max(1, head.channels)
        let rate = closestOpusRate(head.inputRate)
        for (i, range) in split.chunks.enumerated() {
            try autoreleasepool {
                var piece = Data(capacity: split.header.count + range.count)
                piece.append(split.header)
                piece.append(data.subdata(in: range))
                let pcm = try OGGDecoder(audioData: piece).pcmData   // Float32 przeplatany
                let mono: [Float] = pcm.withUnsafeBytes { raw in
                    let all = raw.bindMemory(to: Float.self)
                    let frames = all.count / channels
                    guard frames > 0, let base = all.baseAddress else { return [] }
                    if channels == 1 { return resampleTo16k(base, count: frames, rate: rate) }
                    var mix = [Float](repeating: 0, count: frames)
                    for f in 0..<frames {
                        var sum: Float = 0
                        for c in 0..<channels { sum += base[f * channels + c] }
                        mix[f] = sum / Float(channels)
                    }
                    return mix.withUnsafeBufferPointer { resampleTo16k($0.baseAddress!, count: frames, rate: rate) }
                }
                try writer.append(mono)
            }
            progress?(Double(i + 1) / Double(split.chunks.count))
        }
    }

    /// Nagłówek „OpusHead”: bajt 9 = liczba kanałów, bajty 12–15 = oryginalna częstotliwość (LE).
    private static func opusHead(_ data: Data) -> (channels: Int, inputRate: Int) {
        let bytes = [UInt8](data.prefix(4096))
        let magic = Array("OpusHead".utf8)
        guard bytes.count >= 16 else { return (1, 48_000) }
        for b in 0...(bytes.count - 16) where Array(bytes[b..<b + 8]) == magic {
            let channels = Int(bytes[b + 9])
            let rate = Int(bytes[b + 12]) | Int(bytes[b + 13]) << 8 | Int(bytes[b + 14]) << 16 | Int(bytes[b + 15]) << 24
            return (channels, rate)
        }
        return (1, 48_000)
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

    private static func decodeWithAVFoundation(_ url: URL, into writer: WavWriter, progress: ((Double) -> Void)?) throws {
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
        let total = max(1, Double(file.length))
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
                try writer.append(Array(UnsafeBufferPointer(start: ch[0], count: Int(outBuf.frameLength))))
            }
            progress?(min(1, Double(file.framePosition) / total))
            if status == .endOfStream || status == .error { break }
        }
    }
}

// MARK: - Podział Ogg/Opus na kawałki

/// Dzieli plik Ogg Opus na samodzielnie dekodowalne kawałki: [strony nagłówka] + kolejne strony audio.
/// Dzięki temu dekoder (SwiftOGG) nigdy nie trzyma w pamięci całego nagrania.
enum OggOpusChunker {
    struct Split {
        let header: Data
        let chunks: [Range<Int>]   // zakresy bajtów w oryginalnych danych (indeksy od 0)
    }

    enum ChunkError: LocalizedError {
        case notOgg
        var errorDescription: String? { "Plik nie jest prawidłowym nagraniem Ogg/Opus." }
    }

    private struct Page {
        let start: Int
        let length: Int
        let granule: Int64
        let continued: Bool
    }

    static func split(_ data: Data, maxGranules: Int64) throws -> Split {
        let pages = parsePages(data)
        guard let first = pages.first, first.start == 0 else { throw ChunkError.notOgg }

        // Strony nagłówka (OpusHead, OpusTags) mają pozycję granule = 0.
        var headerEnd = 0
        var idx = 0
        while idx < pages.count, pages[idx].granule == 0 {
            headerEnd = pages[idx].start + pages[idx].length
            idx += 1
        }
        let header = Data(data.subdata(in: data.startIndex..<(data.startIndex + headerEnd)))

        var chunks: [Range<Int>] = []
        var chunkStart: Int?
        var chunkStartGranule: Int64 = 0
        var lastGranule: Int64 = 0
        for page in pages[idx...] {
            if chunkStart == nil {
                chunkStart = page.start
                chunkStartGranule = lastGranule
            } else if !page.continued, lastGranule - chunkStartGranule >= maxGranules {
                // Nowy kawałek zaczynamy tylko na granicy pakietu (strona nie jest kontynuacją).
                chunks.append(chunkStart!..<page.start)
                chunkStart = page.start
                chunkStartGranule = lastGranule
            }
            if page.granule > 0 { lastGranule = page.granule }
        }
        if let s = chunkStart, let last = pages.last {
            chunks.append(s..<(last.start + last.length))
        }
        return Split(header: header, chunks: chunks)
    }

    private static func parsePages(_ data: Data) -> [Page] {
        var pages: [Page] = []
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b = raw.bindMemory(to: UInt8.self)
            let n = b.count
            var i = 0
            while i + 27 <= n {
                guard b[i] == 0x4F, b[i + 1] == 0x67, b[i + 2] == 0x67, b[i + 3] == 0x53 else {
                    i += 1   // zgubiona synchronizacja — szukamy kolejnego „OggS”
                    continue
                }
                let headerType = b[i + 5]
                var granule: Int64 = 0
                for k in 0..<8 { granule |= Int64(b[i + 6 + k]) << (8 * Int64(k)) }
                let segments = Int(b[i + 26])
                guard i + 27 + segments <= n else { break }
                var body = 0
                for s in 0..<segments { body += Int(b[i + 27 + s]) }
                let length = 27 + segments + body
                guard i + length <= n else { break }
                pages.append(Page(start: i, length: length, granule: granule, continued: headerType & 0x01 != 0))
                i += length
            }
        }
        return pages
    }
}

// MARK: - WAV 16 kHz / 16 bit mono

/// Zapis WAV przyrostowo: nagłówek z rozmiarem uzupełniany na końcu.
final class WavWriter {
    private let handle: FileHandle
    private(set) var sampleCount = 0
    private var finished = false

    init(url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Self.header(dataBytes: 0))
    }

    func append(_ samples: [Float]) throws {
        guard !samples.isEmpty else { return }
        var ints = [Int16](repeating: 0, count: samples.count)
        for i in 0..<samples.count {
            let v = max(-1, min(1, samples[i]))
            ints[i] = Int16(v * 32_767)
        }
        try ints.withUnsafeBytes { try handle.write(contentsOf: Data($0)) }
        sampleCount += samples.count
    }

    func finish() throws {
        guard !finished else { return }
        finished = true
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Self.header(dataBytes: UInt32(clamping: sampleCount * 2)))
        try handle.close()
    }

    static func header(dataBytes: UInt32) -> Data {
        var h = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; h.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; h.append(Data(bytes: &x, count: 2)) }
        let rate = UInt32(AudioConverter.targetRate)
        h.append(Data("RIFF".utf8)); u32(36 &+ dataBytes)
        h.append(Data("WAVE".utf8))
        h.append(Data("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16)
        h.append(Data("data".utf8)); u32(dataBytes)
        return h
    }
}

/// Odczyt fragmentu naszego WAV (nagłówek 44 B, PCM 16 bit mono 16 kHz) bez wczytywania całości.
enum WavReader {
    static let headerSize: UInt64 = 44

    static func sampleCount(_ url: URL) throws -> Int {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        return max(0, size - Int(headerSize)) / 2
    }

    static func samples(_ url: URL, from start: Int, count: Int) throws -> [Float] {
        guard count > 0 else { return [] }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: headerSize + UInt64(start) * 2)
        let data = try handle.read(upToCount: count * 2) ?? Data()
        return data.withUnsafeBytes { raw -> [Float] in
            let ints = raw.bindMemory(to: Int16.self)
            var out = [Float](repeating: 0, count: ints.count)
            for i in 0..<ints.count { out[i] = Float(Int16(littleEndian: ints[i])) / 32_768 }
            return out
        }
    }
}
