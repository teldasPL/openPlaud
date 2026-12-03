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
    static func reason(_ code: Int) -> String {
        switch code {
        case 429: return "limit zapytań (429)"
        case 404: return "model wycofany (404)"
        case 500, 502, 503, 504, 529: return "przeciążony (\(code))"
        default: return "błąd \(code)"
        }
    }

    case notConfigured, http(Int, String), badResponse, allModelsFailed([(String, Int)], detail: String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Podsumowania nie są skonfigurowane. Wpisz klucz API i model w Ustawieniach."
        case .http(let code, let body):
            if LLMHTTP.retryable.contains(code) {
                return "Usługa AI jest chwilowo przeciążona (\(code)). Spróbuj za kilka minut albo wybierz inny model z listy."
            }
            return "Błąd usługi AI (\(code)): \(body.prefix(300))"
        case .badResponse: return "Nieoczekiwana odpowiedź usługi AI."
        case .allModelsFailed(let attempts, let detail):
            let codes = Set(attempts.map { $0.1 })
            let list = attempts.map { "\($0.0): \(LLMError.reason($0.1))" }.joined(separator: "\n")
            let hint: String
            if codes == [429] || detail.localizedCaseInsensitiveContains("quota") {
                hint = "Wyczerpany darmowy limit Gemini (na minutę lub na dzień). Spróbuj później albo włącz płatne konto w Google AI Studio."
            } else if codes.isSubset(of: [500, 502, 503, 504, 529, 404]) {
                hint = "Serwery Google są przeciążone. Aplikacja spróbuje ponownie przy następnym przetwarzaniu."
            } else {
                hint = String(detail.prefix(200))
            }
            return "Żaden model nie odpowiedział.\n\(list)\n\(hint)"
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
            "model": Summarizer.normalizedModel(model),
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
    var retryDelays: [Double] = LLMHTTP.delays

    func complete(system: String, user: String, maxTokens: Int) async throws -> String {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: base + "/chat/completions") else { throw LLMError.notConfigured }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 900  // własny serwer na CPU bywa wolny
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty { req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let body: [String: Any] = [
            "model": Summarizer.normalizedModel(model),
            "max_tokens": maxTokens,
            "temperature": 0.3,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let json = try await LLMHTTP.send(req, delays: retryDelays)
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String, !text.isEmpty else { throw LLMError.badResponse }
        return text.replacingOccurrences(of: #"(?s)<think>.*?</think>"#, with: "", options: .regularExpression)
    }
}

/// Kolejne modele po kolei: gdy model jest przeciążony, wyczerpał limit lub został wycofany, próbujemy następnego.
struct FallbackProvider: LLMProvider {
    let candidates: [(name: String, provider: LLMProvider)]
    var maxInputChars: Int { candidates.map { $0.provider.maxInputChars }.min() ?? 300_000 }

    func complete(system: String, user: String, maxTokens: Int) async throws -> String {
        var attempts: [(String, Int, String)] = []
        for (i, c) in candidates.enumerated() {
            do {
                let text = try await c.provider.complete(system: system, user: user, maxTokens: maxTokens)
                if i > 0 { await MainActor.run { Log.add("AI: użyto modelu zapasowego \(c.name)") } }
                return text
            } catch LLMError.http(let code, let body) where LLMHTTP.retryable.contains(code) || code == 404 {
                attempts.append((c.name, code, body))
                if code == 404 { FallbackProvider.markRetired(c.name) }
                await MainActor.run { Log.add("AI: \(c.name) — błąd \(code), próbuję następnego modelu") }
            }
        }
        throw LLMError.allModelsFailed(attempts.map { ($0.0, $0.1) },
                                       detail: attempts.first { $0.1 != 404 }?.2 ?? attempts.last?.2 ?? "")
    }

    // MARK: Modele wycofane (404) — zapamiętane, żeby więcej ich nie próbować

    private static let retiredKey = "ai.retiredModels"
    static var retired: Set<String> { Set(UserDefaults.standard.stringArray(forKey: retiredKey) ?? []) }
    static func markRetired(_ model: String) {
        var r = retired
        r.insert(model)
        UserDefaults.standard.set(Array(r), forKey: retiredKey)
    }

    /// Kolejność: wybrany → najnowszy Flash-Lite (mniej oblegany) → pozostałe Flash od najnowszego → reszta Lite.
    /// Bez modeli wycofanych, eksperymentalnych i specjalnych (obraz, mowa, embedding).
    static func geminiOrder(selected: String, available: [String]) -> [String] {
        let skip = retired
        let usable = available.filter { m in
            m.contains("flash") && !skip.contains(m)
                && !["image", "tts", "audio", "live", "embedding", "exp"].contains { m.contains($0) }
        }
        func version(_ m: String) -> (Int, Int) {
            let nums = m.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            return (nums.first ?? 0, nums.count > 1 ? nums[1] : 0)
        }
        func newer(_ a: String, _ b: String) -> Bool {
            let (pa, pb) = (a.contains("preview"), b.contains("preview"))
            if pa != pb { return !pa }                     // wersje stabilne przed preview
            let (va, vb) = (version(a), version(b))
            return va.0 != vb.0 ? va.0 > vb.0 : va.1 > vb.1
        }
        let flash = usable.filter { !$0.contains("lite") }.sorted(by: newer)
        let lite = usable.filter { $0.contains("lite") }.sorted(by: newer)
        let first = selected.isEmpty ? (flash.first ?? lite.first ?? "") : selected
        var order: [String] = []
        for m in [first] + Array(lite.prefix(1)) + flash + lite where !m.isEmpty && !order.contains(m) {
            order.append(m)
        }
        return Array(order.prefix(5))
    }
}

enum LLMHTTP {
    /// Kody „spróbuj później”: limit zapytań (429) i przeciążenie serwera (500/502/503/504, 529 u Anthropic).
    static let retryable: Set<Int> = [429, 500, 502, 503, 504, 529]
    /// Odstępy między kolejnymi próbami (s) — razem ok. 1,5 min, zanim zgłosimy błąd.
    static let delays: [Double] = [3, 8, 20, 45]

    static func send(_ req: URLRequest, delays: [Double] = LLMHTTP.delays) async throws -> [String: Any] {
        var attempt = 0
        while true {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LLMError.badResponse }
                return json
            }
            if retryable.contains(code), attempt < delays.count {
                let wait = delays[attempt]
                attempt += 1
                await MainActor.run { Log.add("AI: błąd \(code), ponawiam za \(Int(wait)) s (próba \(attempt + 1))") }
                try await Task.sleep(for: .seconds(wait))
                continue
            }
            throw LLMError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
    }
}

// MARK: - Podsumowanie

@MainActor
enum Summarizer {
    static let system = "Jesteś asystentem, który rzetelnie podsumowuje polskie nagrania firmowe: spotkania, szkolenia i rozmowy telefoniczne. Piszesz po polsku. Nie wymyślasz faktów."

    private static var cachedModels: (provider: AIProvider, at: Date, ids: [String])?
    /// Model, od którego zaczęło się ostatnie podsumowanie (pokazywany w postępie).
    static var lastModelUsed: String?

    /// Lista modeli z pamięci podręcznej (6 h), żeby nie pytać serwera przy każdym podsumowaniu.
    static func availableModels(_ s: AppSettings) async -> [String] {
        if let c = cachedModels, c.provider == s.provider, Date().timeIntervalSince(c.at) < 6 * 3600 { return c.ids }
        guard let ids = try? await listModels(settings: s), !ids.isEmpty else { return [] }
        cachedModels = (s.provider, .now, ids)
        return ids
    }

    /// Dostawca z automatycznym przejściem na słabszy model, gdy wybrany jest przeciążony (Gemini).
    static func provider(_ s: AppSettings) async throws -> LLMProvider {
        lastModelUsed = normalizedModel(s.model(for: s.provider))
        let base = try simpleProvider(s)
        guard s.provider == .gemini, let key = s.apiKey(for: .gemini) else { return base }
        let available = await availableModels(s)
        // Domyślnie zawsze najnowszy model Flash z listy Google; wybrany ręcznie — tylko gdy listy nie ma.
        let newest = FallbackProvider.geminiOrder(selected: "", available: available).first
        let selected = (s.geminiAlwaysNewest ? newest : nil) ?? normalizedModel(s.model(for: .gemini))
        let order = FallbackProvider.geminiOrder(selected: selected, available: available)
        lastModelUsed = selected
        guard order.count > 1 else {
            return OpenAICompatibleProvider(baseURL: AIProvider.gemini.defaultBaseURL, apiKey: key, model: selected,
                                            maxInputChars: 300_000)
        }
        let candidates: [(name: String, provider: LLMProvider)] = order.map { m in
            (m, OpenAICompatibleProvider(baseURL: AIProvider.gemini.defaultBaseURL, apiKey: key, model: m,
                                         maxInputChars: 300_000, retryDelays: [3, 10]))
        }
        return FallbackProvider(candidates: candidates)
    }

    static func simpleProvider(_ s: AppSettings) throws -> LLMProvider {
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

    /// Nazwa modelu w formacie API: bez spacji na końcach i bez przedrostka „models/” (Gemini).
    nonisolated static func normalizedModel(_ raw: String) -> String {
        var m = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if m.hasPrefix("models/") { m = String(m.dropFirst("models/".count)) }
        return m
    }

    /// Lista modeli dostępnych dla Twojego klucza (OpenAI, Gemini, własny serwer) — żeby nie wpisywać nazwy ręcznie.
    static func listModels(settings: AppSettings) async throws -> [String] {
        let p = settings.provider
        guard p != .anthropic else { return ["claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-5-5"] }
        let base0 = p == .custom ? settings.customBaseURL : p.defaultBaseURL
        let base = base0.hasSuffix("/") ? String(base0.dropLast()) : base0
        guard let url = URL(string: base + "/models") else { throw LLMError.notConfigured }
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        if let key = settings.apiKey(for: p), !key.isEmpty {
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        } else if p.needsKey {
            throw LLMError.notConfigured
        }
        let json = try await LLMHTTP.send(req)
        guard let items = json["data"] as? [[String: Any]] else { throw LLMError.badResponse }
        var ids = items.compactMap { $0["id"] as? String }.map { normalizedModel($0) }
        switch p {
        case .gemini: ids = ids.filter { $0.hasPrefix("gemini") && !$0.contains("embedding") && !$0.contains("image") && !$0.contains("tts") }
        case .openai: ids = ids.filter { $0.hasPrefix("gpt") || $0.hasPrefix("o") }
        default: break
        }
        return ids.sorted()
    }

    /// Krótkie zapytanie testowe — pokazuje dokładny błąd (zły klucz, zła nazwa modelu, brak środków).
    static func testConnection(settings: AppSettings) async -> String {
        do {
            let llm = try await provider(settings)
            let reply = try await llm.complete(system: "Odpowiadasz jednym słowem.", user: "Napisz: OK", maxTokens: 10)
            Log.add("AI: test połączenia OK (\(settings.provider.label), \(settings.model(for: settings.provider)))")
            return "Połączenie działa. Model odpowiedział: \(reply.trimmingCharacters(in: .whitespacesAndNewlines))"
        } catch {
            Log.add("AI: test połączenia — błąd: \(error.localizedDescription)")
            return "Błąd: \(error.localizedDescription)"
        }
    }

    static func summarize(title: String, date: Date, transcript: String, notes: String,
                          template: SummaryTemplate, settings: AppSettings,
                          progress: @escaping (String) -> Void) async throws -> String {
        let llm = try await provider(settings)
        let vocab = settings.vocabularyTerms
        let context = """
        Tytuł nagrania: \(title)
        Data: \(date.formatted(date: .long, time: .shortened))
        \(vocab.isEmpty ? "" : "Poprawne nazwy własne i terminy: \(vocab.joined(separator: ", ")).")
        \(notes.isEmpty ? "" : "Notatki użytkownika do nagrania:\n\(notes)\n")
        \(settings.userProfile.isEmpty ? "" : "O mnie (dopasuj podsumowanie do mojej roli i tego, co jest dla mnie ważne):\n\(settings.userProfile)\n")
        """
        let timestamps = settings.summaryTimestamps
            ? "- Przy ważnych punktach dodaj znacznik czasu z transkrypcji w nawiasach kwadratowych, np. [12:34]."
            : "- Nie podawaj znaczników czasu ani minut nagrania."
        let instruction = template.prompt + "\n\n" + SummaryTemplate.common + "\n" + timestamps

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
