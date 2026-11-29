import Foundation

// MARK: - Szablony

struct SummaryTemplate: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var prompt: String
    var isBuiltIn = false

    static let common = """
    Zasady:
    - Pisz po polsku, w Markdown. Zacznij od sekcji „W skrócie” (2–3 zdania).
    - Kwoty, liczby i terminy podawaj dokładnie tak, jak padły, pogrubione (**50 tys. zł**).
    - Przy ważnych punktach dodaj znacznik czasu z transkrypcji w nawiasach kwadratowych, np. [12:34].
    - Zadania zapisuj jako listę z polem wyboru: „- [ ] Osoba: zadanie (termin)”.
    - Transkrypcja pochodzi z automatycznego rozpoznawania mowy i zawiera błędy. Nie wymyślaj faktów; niepewne nazwy oznacz „(?)”.
    """

    static let builtIn: [SummaryTemplate] = [
        .init(id: "meeting", name: "Spotkanie", prompt: """
        Podsumuj spotkanie firmowe. Sekcje tematyczne (## nagłówki) z punktami: ustalenia, decyzje, kwoty, terminy, otwarte kwestie. Na końcu „## Zadania”.
        """, isBuiltIn: true),
        .init(id: "training", name: "Szkolenie", prompt: """
        Podsumuj szkolenie. Sekcje: „## Najważniejsze wnioski”, „## Omówione zagadnienia” (z definicjami i przykładami), „## Wartości i parametry techniczne”, „## Pytania i odpowiedzi”, „## Do zapamiętania”.
        """, isBuiltIn: true),
        .init(id: "call", name: "Rozmowa telefoniczna", prompt: """
        Podsumuj rozmowę telefoniczną. Sekcje: „## Cel rozmowy”, „## Ustalenia”, „## Kwoty i terminy”, „## Zadania” (kto, co, do kiedy), „## Następny kontakt”.
        """, isBuiltIn: true),
        .init(id: "fair", name: "Targi / konferencja", prompt: """
        Podsumuj sesję z targów lub konferencji. Sekcje: „## Prelegenci i firmy”, „## Kluczowe tezy”, „## Produkty i rozwiązania”, „## Kontakty i leady”, „## Pomysły dla nas”.
        """, isBuiltIn: true),
        .init(id: "short", name: "Krótko (5 punktów)", prompt: """
        Napisz tylko sekcję „W skrócie” i 5 najważniejszych punktów. Bez innych sekcji poza „## Zadania”, jeśli jakieś padły.
        """, isBuiltIn: true),
        .init(id: "mindmap", name: "Mapa myśli", prompt: """
        Zamiast zwykłego podsumowania zbuduj mapę myśli jako zagnieżdżoną listę Markdown: pierwszy poziom — główne tematy, niżej — podtematy, decyzje, kwoty. Maks. 4 poziomy. Na początku jedna linia „# Temat spotkania”.
        """, isBuiltIn: true),
    ]
}

/// Szablony użytkownika (własne polecenia) — zapis w UserDefaults.
@MainActor
final class TemplateStore: ObservableObject {
    static let shared = TemplateStore()
    @Published var custom: [SummaryTemplate] = [] { didSet { save() } }

    private let key = "templates.custom"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let items = try? JSONDecoder().decode([SummaryTemplate].self, from: data) {
            custom = items
        }
    }

    var all: [SummaryTemplate] { SummaryTemplate.builtIn + custom }

    func template(id: String) -> SummaryTemplate {
        all.first { $0.id == id } ?? SummaryTemplate.builtIn[0]
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(custom), forKey: key)
    }
}

// MARK: - Dostawcy AI

protocol LLMProvider {
    /// Ile znaków transkrypcji wysłać naraz (dłuższe dzielimy: map-reduce).
    var maxInputChars: Int { get }
    func complete(system: String, user: String, maxTokens: Int) async throws -> String
}

enum LLMError: LocalizedError {
    case notConfigured, http(Int, String), badResponse
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Podsumowania nie są skonfigurowane. Wpisz klucz API i model w Ustawieniach."
        case .http(let code, let body): return "Błąd usługi AI (\(code)): \(body.prefix(300))"
        case .badResponse: return "Nieoczekiwana odpowiedź usługi AI."
        }
    }
}

struct AnthropicProvider: LLMProvider {
    let apiKey: String
    let model: String
    var maxInputChars: Int { 400_000 }

    func complete(system: String, user: String, maxTokens: Int) async throws -> String {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": system,
            "messages": [["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await LLMHTTP.send(req)
        guard let blocks = json["content"] as? [[String: Any]] else { throw LLMError.badResponse }
        let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
        guard !text.isEmpty else { throw LLMError.badResponse }
        return text
    }
}

/// OpenAI, Gemini (endpoint zgodny z OpenAI) i własny serwer (np. Ollama, LM Studio).
struct OpenAICompatibleProvider: LLMProvider {
    let baseURL: String
    let apiKey: String?
    let model: String
    let maxInputChars: Int

    func complete(system: String, user: String, maxTokens: Int) async throws -> String {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: base + "/chat/completions") else { throw LLMError.notConfigured }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 900  // własny serwer na CPU bywa wolny
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "temperature": 0.3,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await LLMHTTP.send(req)
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String, !text.isEmpty else { throw LLMError.badResponse }
        return text.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
    }
}

enum LLMHTTP {
    static func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw LLMError.http(code, String(data: data, encoding: .utf8) ?? "") }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LLMError.badResponse }
        return json
    }
}

// MARK: - Podsumowanie

@MainActor
enum Summarizer {
    static let system = "Jesteś asystentem, który rzetelnie podsumowuje polskie nagrania firmowe: spotkania, szkolenia i rozmowy telefoniczne. Piszesz po polsku. Nie wymyślasz faktów."

    static func provider(_ s: AppSettings) throws -> LLMProvider {
        let p = s.provider
        let model = s.model(for: p)
        guard !model.isEmpty else { throw LLMError.notConfigured }
        switch p {
        case .anthropic:
            guard let key = s.apiKey(for: p), !key.isEmpty else { throw LLMError.notConfigured }
            return AnthropicProvider(apiKey: key, model: model)
        case .openai, .gemini:
            guard let key = s.apiKey(for: p), !key.isEmpty else { throw LLMError.notConfigured }
            return OpenAICompatibleProvider(baseURL: p.defaultBaseURL, apiKey: key, model: model, maxInputChars: 300_000)
        case .custom:
            return OpenAICompatibleProvider(baseURL: s.customBaseURL, apiKey: s.apiKey(for: p), model: model, maxInputChars: 12_000)
        }
    }

    static func summarize(title: String, date: Date, transcript: String, notes: String,
                          template: SummaryTemplate, settings: AppSettings,
                          progress: @escaping (String) -> Void) async throws -> String {
        let llm = try provider(settings)
        let vocab = settings.vocabularyTerms
        let context = """
        Tytuł nagrania: \(title)
        Data: \(date.formatted(date: .long, time: .shortened))
        \(vocab.isEmpty ? "" : "Poprawne nazwy własne i terminy: \(vocab.joined(separator: ", ")).")
        \(notes.isEmpty ? "" : "Notatki użytkownika do nagrania:\n\(notes)\n")
        """
        let instruction = template.prompt + "\n\n" + SummaryTemplate.common

        if transcript.count <= llm.maxInputChars {
            progress("Podsumowanie…")
            return try await llm.complete(system: system,
                                          user: "\(instruction)\n\n\(context)\nTRANSKRYPCJA:\n\(transcript)",
                                          maxTokens: 4000)
        }

        // Długie nagranie na małym modelu: streszczenia części, potem jedno podsumowanie.
        let parts = chunk(transcript, size: llm.maxInputChars)
        var notesFromParts: [String] = []
        for (i, part) in parts.enumerated() {
            progress("Podsumowanie części \(i + 1)/\(parts.count)…")
            let note = try await llm.complete(system: system, user: """
            Fragment transkrypcji (część \(i + 1) z \(parts.count)). Wypisz w punktach: tematy, decyzje, kwoty i terminy (dokładnie), zadania, nazwy własne. Zostaw znaczniki czasu. Nie wymyślaj.

            \(part)
            """, maxTokens: 1200)
            notesFromParts.append("### Część \(i + 1)\n\(note)")
        }
        progress("Łączenie części…")
        return try await llm.complete(system: system,
                                      user: "\(instruction)\n\n\(context)\nNOTATKI Z CZĘŚCI NAGRANIA:\n\(notesFromParts.joined(separator: "\n\n"))",
                                      maxTokens: 4000)
    }

    static func chunk(_ text: String, size: Int) -> [String] {
        var out: [String] = []
        var current = ""
        for line in text.split(separator: "\n") {
            if current.count + line.count > size, !current.isEmpty {
                out.append(current)
                current = ""
            }
            current += line + "\n"
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
