import Accelerate
import Foundation
import WhisperKit

/// Lokalna transkrypcja (WhisperKit). Ustawienia z testu T2 (decyzja D11):
/// pełny large-v3, tryb dokładny (bez VAD), automatyczna naprawa pustych okien, filtr halucynacji.
/// Wersja 0.2: nagranie przetwarzane w kawałkach po 10 min (cięcie w ciszy) — stała pamięć.
@MainActor
final class Transcriber: ObservableObject {
    static let shared = Transcriber()
    static let defaultModel = "openai_whisper-large-v3-v20240930_626MB"
    static let models = [
        "openai_whisper-large-v3-v20240930_626MB",
        "openai_whisper-large-v3_947MB",
        "openai_whisper-large-v3-v20240930_turbo_632MB",
    ]

    @Published private(set) var loadedModel: String?
    @Published private(set) var isLoading = false

    private var kit: WhisperKit?

    func ensureLoaded(_ model: String) async throws -> WhisperKit {
        if let kit, loadedModel == model { return kit }
        isLoading = true
        defer { isLoading = false }
        kit = nil
        loadedModel = nil
        let config = WhisperKitConfig(model: model, verbose: false, logLevel: .error, prewarm: true, load: true, download: true)
        let k = try await WhisperKit(config)
        kit = k
        loadedModel = model
        return k
    }

    func unload() {
        kit = nil
        loadedModel = nil
    }

    /// Długość kawałka przetwarzanego naraz (wersja 0.2: stała pamięć, także dla nagrań kilkugodzinnych).
    static let chunkSeconds = 600.0
    /// Szukamy cichego miejsca na cięcie w ostatnich N sekundach kawałka, żeby nie przecinać słów.
    static let cutSearchSeconds = 20.0

    /// - progress: 0…1 dla całego nagrania
    func transcribe(wav: URL, model: String, language: String, vocabulary: [String],
                    progress: @escaping (Double, String) -> Void) async throws -> [Segment] {
        progress(0, "Ładowanie modelu mowy…")
        let kit = try await ensureLoaded(model)
        let rate = Int(AudioConverter.targetRate)
        let total = try WavReader.sampleCount(wav)
        guard total > 0 else { throw AudioConverter.ConvertError.empty }

        var options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language == "auto" ? nil : language,
            detectLanguage: language == "auto",
            skipSpecialTokens: true,
            noSpeechThreshold: nil,
            chunkingStrategy: nil
        )
        options.promptTokens = promptTokens(kit, vocabulary)

        let chunkSamples = Int(Self.chunkSeconds) * rate
        let chunkCount = max(1, Int((Double(total) / Double(chunkSamples)).rounded(.up)))
        var all: [Segment] = []
        var start = 0
        var index = 0
        while start < total {
            try Task.checkCancellation()
            let remaining = total - start
            var samples = try WavReader.samples(wav, from: start, count: min(chunkSamples, remaining))
            if remaining > chunkSamples {
                let cut = Self.quietCut(samples, rate: rate, searchSeconds: Self.cutSearchSeconds)
                samples.removeSubrange(cut...)
            }
            let offset = Double(start) / Double(rate)
            let seconds = Double(samples.count) / Double(rate)
            let base = Double(index) / Double(chunkCount)
            let span = 1.0 / Double(chunkCount)
            let label = chunkCount > 1 ? "Transkrypcja (część \(index + 1)/\(chunkCount))…" : "Transkrypcja…"

            let poller = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                Task { @MainActor in progress(base + span * 0.85 * kit.progress.fractionCompleted, label) }
            }
            let results: [TranscriptionResult]
            do {
                results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
                poller.invalidate()
            } catch {
                poller.invalidate()
                throw error
            }
            var segments = results.flatMap(\.segments).map { Segment(start: Double($0.start), end: Double($0.end), text: $0.text) }

            // Naprawa luk: Whisper czasem pomija całe 30-sekundowe okno (T2: 7 luk w 25 min).
            let gaps = Self.gaps(segments, audioSeconds: seconds)
            for (i, gap) in gaps.enumerated() {
                try Task.checkCancellation()
                progress(base + span * (0.85 + 0.15 * Double(i) / Double(max(gaps.count, 1))),
                         "Naprawa luk \(i + 1)/\(gaps.count)…")
                segments += try await repair(kit, gap: gap, samples: samples, rate: rate, options: options)
            }
            all += segments.map { Segment(start: $0.start + offset, end: $0.end + offset, text: $0.text) }
            start += samples.count
            index += 1
            progress(min(1, Double(index) / Double(chunkCount)), label)
        }
        progress(1, "Gotowe")
        return HallucinationFilter.clean(all.sorted { $0.start < $1.start })
    }

    /// Indeks próbki w najcichszym miejscu (ramki 250 ms) w ostatnich `searchSeconds` kawałka.
    static func quietCut(_ samples: [Float], rate: Int, searchSeconds: Double) -> Int {
        let frame = rate / 4
        let from = max(0, samples.count - Int(searchSeconds) * rate)
        var best = samples.count
        var bestEnergy = Float.greatestFiniteMagnitude
        var i = from
        while i + frame <= samples.count {
            var energy: Float = 0
            samples.withUnsafeBufferPointer { p in
                vDSP_svesq(p.baseAddress! + i, 1, &energy, vDSP_Length(frame))
            }
            if energy < bestEnergy { bestEnergy = energy; best = i + frame / 2 }
            i += frame
        }
        return max(1, min(best, samples.count))
    }

    private func repair(_ kit: WhisperKit, gap: (Double, Double), samples: [Float], rate: Int,
                        options base: DecodingOptions) async throws -> [Segment] {
        let seconds = Double(samples.count) / Double(rate)
        let from = max(0, gap.0 - 3)
        let to = min(seconds, gap.1 + 3)
        let lo = Int(from * Double(rate)), hi = min(samples.count, Int(to * Double(rate)))
        guard hi > lo else { return [] }
        var options = base
        options.temperature = 0.2
        options.chunkingStrategy = .vad
        let results = try await kit.transcribe(audioArray: Array(samples[lo..<hi]), decodeOptions: options)
        return results.flatMap(\.segments).compactMap { s in
            let seg = Segment(start: Double(s.start) + from, end: Double(s.end) + from, text: s.text)
            let mid = (seg.start + seg.end) / 2
            let hasText = !seg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return hasText && mid >= gap.0 && mid <= gap.1 ? seg : nil
        }
    }

    /// Słownik terminów (np. „Astat, Sinum, Energetab”) jako podpowiedź dla dekodera.
    private func promptTokens(_ kit: WhisperKit, _ vocabulary: [String]) -> [Int]? {
        guard !vocabulary.isEmpty, let tokenizer = kit.tokenizer else { return nil }
        let text = " " + vocabulary.joined(separator: ", ") + "."
        let limit = tokenizer.specialTokens.specialTokenBegin
        let tokens = tokenizer.encode(text: text).filter { $0 < limit }
        return tokens.isEmpty ? nil : Array(tokens.prefix(200))
    }

    static func gaps(_ segments: [Segment], audioSeconds: Double) -> [(Double, Double)] {
        let spoken = segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
        var gaps: [(Double, Double)] = []
        var cursor = 0.0
        for s in spoken {
            if s.start - cursor > 20 { gaps.append((cursor, s.start)) }
            cursor = max(cursor, s.end)
        }
        if audioSeconds - cursor > 20 { gaps.append((cursor, audioSeconds)) }
        return gaps
    }
}
