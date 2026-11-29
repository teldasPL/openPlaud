import Foundation
import HuggingFace
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers
import UIKit
import os

/// Test T3b: lokalne podsumowanie po polsku na iPhonie (MLX), schemat map-reduce.
@MainActor
final class SummaryModel: ObservableObject {
    struct Candidate: Identifiable, Hashable {
        let id: String       // repozytorium na Hugging Face
        let label: String
        let size: String
        var configuration: ModelConfiguration {
            ModelConfiguration(id: id, extraEOSTokens: ["<|im_end|>", "<end_of_turn>"])
        }
    }

    static let candidates = [
        Candidate(id: "mlx-community/Qwen3-4B-Instruct-2507-4bit", label: "Qwen3-4B Instruct", size: "2,3 GB"),
        Candidate(id: "mlx-community/gemma-3n-E4B-it-lm-4bit", label: "Gemma-3n E4B", size: "ok. 3 GB"),
        Candidate(id: "vqstudio/Bielik-1.5B-v3.0-Instruct-RAG2-MLX-4bit", label: "Bielik-1.5B v3 (PL)", size: "ok. 1 GB"),
        Candidate(id: "agentGreg/Bielik-Minitron-7B-v3.0-Instruct-MLX-4bit", label: "Bielik-Minitron-7B (PL) — może zabraknąć pamięci", size: "3,9 GB"),
    ]

    static let chunkChars = 6000

    @Published var selected = SummaryModel.candidates[0]
    @Published var status = "1. Wybierz model i naciśnij „Pobierz i załaduj”."
    @Published var busy = false
    @Published var loadProgress: Double = 0
    @Published var modelReady = false
    @Published var transcript = ""
    @Published var transcriptName = ""
    @Published var stepInfo = ""
    @Published var report = ""
    @Published var summary = ""
    @Published var exportURL: URL?

    private var container: ModelContainer?
    private var loadedLabel = ""
    private var loadSeconds: Double = 0

    // MARK: - Model

    func loadModel() {
        guard !busy else { return }
        busy = true
        modelReady = false
        container = nil
        loadProgress = 0
        let candidate = selected
        status = "Pobieram i ładuję \(candidate.label) (\(candidate.size))… Użyj Wi-Fi."
        Task {
            let t0 = Date()
            do {
                let c = try await #huggingFaceLoadModelContainer(
                    configuration: candidate.configuration,
                    progressHandler: { p in
                        Task { @MainActor in self.loadProgress = p.fractionCompleted }
                    }
                )
                container = c
                loadedLabel = candidate.label
                loadSeconds = Date().timeIntervalSince(t0)
                modelReady = true
                status = String(format: "Model gotowy (%.0f s). 2. Wybierz transkrypcję (*_whisper.txt).", loadSeconds)
            } catch {
                status = "Błąd ładowania modelu: \(error.localizedDescription)"
            }
            busy = false
        }
    }

    // MARK: - Transkrypcja

    func importTranscript(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            status = "Nie udało się otworzyć pliku: \(error.localizedDescription)"
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
                status = "Plik nie jest tekstem UTF-8."
                return
            }
            transcript = Self.cleanTranscript(raw)
            transcriptName = url.lastPathComponent
            status = modelReady ? "3. Naciśnij „Podsumuj”." : "Transkrypcja wczytana. Załaduj model."
        }
    }

    static func cleanTranscript(_ raw: String) -> String {
        var text = raw
        if let r = text.range(of: "TRANSKRYPCJA") { text = String(text[r.upperBound...]) }
        return text.split(separator: "\n")
            .map(String.init)
            .filter { line in
                let body = line.replacingOccurrences(of: #"^\[[\d:]+\]\s*"#, with: "", options: .regularExpression)
                return !body.trimmingCharacters(in: .whitespaces).isEmpty
            }
            .joined(separator: "\n")
    }

    static func chunks(_ text: String, size: Int) -> [String] {
        var out: [String] = []
        var current = ""
        for line in text.split(separator: "\n") {
            if current.count + line.count > size && !current.isEmpty {
                out.append(current)
                current = ""
            }
            current += line + "\n"
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    // MARK: - Podsumowanie

    func summarize() {
        guard let container, !transcript.isEmpty, !busy else { return }
        busy = true
        summary = ""
        report = ""
        exportURL = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let parts = Self.chunks(transcript, size: Self.chunkChars)
        let label = loadedLabel
        let memStart = Self.availableMemoryGB()

        Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = false
                busy = false
            }
            do {
                let t0 = Date()
                var notes: [String] = []
                var generatedChars = 0
                for (i, part) in parts.enumerated() {
                    stepInfo = "Część \(i + 1) z \(parts.count)…"
                    status = "Streszczam część \(i + 1) z \(parts.count). Nie blokuj ekranu."
                    let note = try await ask(container, Prompts.map(i: i + 1, n: parts.count, text: part), maxTokens: 700)
                    notes.append("### Część \(i + 1)\n\(note)")
                    generatedChars += note.count
                }
                stepInfo = "Łączenie…"
                status = "Łączę notatki w jedno podsumowanie…"
                let final = try await ask(container, Prompts.reduce(notes.joined(separator: "\n\n")), maxTokens: 1500)
                generatedChars += final.count
                let seconds = Date().timeIntervalSince(t0)

                summary = final
                report = """
                Urządzenie: \(Self.deviceModel()), iOS \(UIDevice.current.systemVersion)
                Model: \(label)
                Transkrypcja: \(transcript.count) znaków, \(parts.count) części
                Ładowanie modelu: \(String(format: "%.0f s", loadSeconds))
                Czas podsumowania: \(String(format: "%.1f min", seconds / 60))
                Wygenerowano: \(generatedChars) znaków (\(String(format: "%.0f", Double(generatedChars) / max(seconds, 1))) znaków/s)
                Wolna pamięć: \(memStart) → \(Self.availableMemoryGB())
                Temperatura: \(Self.thermal())
                """
                stepInfo = ""
                status = "Gotowe. Udostępnij wynik i oceń go w skali 1–5."
                exportURL = try writeExport(label: label, notes: notes)
            } catch {
                status = "Błąd: \(error.localizedDescription)"
            }
        }
    }

    /// Każde zapytanie w nowej sesji — bez historii, żeby nie rosła pamięć.
    private func ask(_ container: ModelContainer, _ prompt: String, maxTokens: Int) async throws -> String {
        let session = ChatSession(
            container,
            instructions: Prompts.system,
            generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: 0.3, repetitionPenalty: 1.1)
        )
        let out = try await session.respond(to: prompt)
        return Self.stripThinking(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripThinking(_ s: String) -> String {
        s.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
    }

    private func writeExport(label: String, notes: [String]) throws -> URL {
        let safe = label.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("T3_\(safe).md")
        let text = "# T3 — \(label)\n\n```\n\(report)\n```\n\n\(summary)\n\n---\n\n## Notatki z części\n\n" + notes.joined(separator: "\n\n")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - Pomocnicze

    static func availableMemoryGB() -> String {
        String(format: "%.1f GB", Double(os_proc_available_memory()) / 1_073_741_824)
    }

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "normalna"
        case .fair: return "podwyższona"
        case .serious: return "wysoka"
        case .critical: return "krytyczna"
        @unknown default: return "?"
        }
    }

    static func deviceModel() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buf in
            String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }
}

enum Prompts {
    static let system = "Jesteś asystentem, który rzetelnie streszcza polskie spotkania firmowe. Piszesz wyłącznie po polsku. Nie wymyślasz faktów."

    static func map(i: Int, n: Int, text: String) -> String {
        """
        Poniżej fragment transkrypcji spotkania firmowego (część \(i) z \(n)). Transkrypcja pochodzi z automatycznego rozpoznawania mowy i zawiera błędy.

        Wypisz w punktach:
        - omawiane tematy,
        - decyzje,
        - kwoty, liczby i terminy (dokładnie tak, jak padły),
        - zadania (kto, co, do kiedy — jeśli padło),
        - osoby, firmy i produkty.
        Przy najważniejszych punktach zostaw znaczniki czasu [g:mm:ss]. Nie dodawaj niczego, czego nie ma w tekście.

        FRAGMENT:
        \(text)
        """
    }

    static func reduce(_ notes: String) -> String {
        """
        Poniżej notatki z kolejnych części jednego spotkania firmowego. Napisz jedno podsumowanie spotkania w Markdown:

        1. „W skrócie” — 2–3 zdania.
        2. Sekcje tematyczne (## nagłówek) z punktami: decyzje, kwoty, terminy, ustalenia. Zostaw znaczniki czasu.
        3. „Zadania” — lista: osoba (jeśli znana), zadanie, termin.

        Nie wymyślaj faktów. Jeśli coś jest niejasne, napisz to wprost.

        NOTATKI:
        \(notes)
        """
    }
}
