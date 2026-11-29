import Foundation
import WhisperKit

/// Lokalna transkrypcja (WhisperKit). Ustawienia z testu T2 (decyzja D11):
/// pełny large-v3, tryb dokładny (bez VAD), automatyczna naprawa pustych okien, filtr halucynacji.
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

    /// - progress: 0…1 (pierwszy przebieg ok. 85%, naprawa luk reszta)
    func transcribe(wav: URL, model: String, language: String, vocabulary: [String],
                    progress: @escaping (Double, String) -> Void) async throws -> [Segment] {
        progress(0, "Ładowanie modelu mowy…")
        let kit = try await ensureLoaded(model)
        let audioSeconds = try Self.wavDuration(wav)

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

        let poller = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in progress(kit.progress.fractionCompleted * 0.85, "Transkrypcja…") }
        }
        defer { poller.invalidate() }

        let results = try await kit.transcribe(audioPath: wav.path, decodeOptions: options)
        var segments = results.flatMap(\.segments).map { Segment(start: Double($0.start), end: Double($0.end), text: $0.text) }

        // Naprawa luk: Whisper czasem pomija całe 30-sekundowe okno (T2: 7 luk w 25 min).
        let gaps = Self.gaps(segments, audioSeconds: audioSeconds)
        for (i, gap) in gaps.enumerated() {
            progress(0.85 + 0.15 * Double(i) / Double(max(gaps.count, 1)), "Naprawa luk \(i + 1)/\(gaps.count)…")
            segments += try await repair(kit, gap: gap, wav: wav, audioSeconds: audioSeconds, options: options)
        }
        progress(1, "Gotowe")
        return HallucinationFilter.clean(segments)
    }

    private func repair(_ kit: WhisperKit, gap: (Double, Double), wav: URL, audioSeconds: Double,
                        options base: DecodingOptions) async throws -> [Segment] {
        let from = max(0, gap.0 - 3)
        let to = min(audioSeconds, gap.1 + 3)
        let samples = try AudioProcessor.loadAudioAsFloatArray(fromPath: wav.path, startTime: from, endTime: to)
        var options = base
        options.temperature = 0.2
        options.chunkingStrategy = .vad
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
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

    /// Czas trwania WAV 16 kHz/16-bit z rozmiaru pliku (bez wczytywania do pamięci).
    static func wavDuration(_ url: URL) throws -> Double {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
        return Double(max(0, size - 44)) / (AudioConverter.targetRate * 2)
    }
}
