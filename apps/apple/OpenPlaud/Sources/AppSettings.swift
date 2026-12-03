import Foundation
import SwiftUI

enum AIProvider: String, CaseIterable, Identifiable {
    case anthropic, openai, gemini, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .anthropic: return "Claude (Anthropic)"
        case .openai: return "ChatGPT (OpenAI)"
        case .gemini: return "Gemini (Google)"
        case .custom: return "Własny serwer"
        }
    }

    var defaultModel: String {
        switch self {
        case .anthropic: return "claude-sonnet-5-5"
        default: return ""
        }
    }

    var modelHint: String {
        switch self {
        case .anthropic: return "np. claude-sonnet-5-5 lub claude-haiku-5-5"
        case .openai: return "nazwa modelu z platform.openai.com"
        case .gemini: return "nazwa modelu z aistudio.google.com"
        case .custom: return "np. bielik lub qwen3 (nazwa w Ollama)"
        }
    }

    /// Adres API zgodnego z OpenAI (dla Anthropic nieużywany).
    var defaultBaseURL: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .custom: return "http://192.168.1.10:11434/v1"
        }
    }

    var needsKey: Bool { self != .custom }
    var keychainKey: String { "apikey.\(rawValue)" }
}

/// Ustawienia aplikacji. Sekrety (klucze API) trzymamy w pęku kluczy, resztę w UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @AppStorage("ai.provider") var providerRaw = AIProvider.anthropic.rawValue
    @AppStorage("ai.model.anthropic") var modelAnthropic = AIProvider.anthropic.defaultModel
    @AppStorage("ai.model.openai") var modelOpenAI = ""
    @AppStorage("ai.model.gemini") var modelGemini = ""
    @AppStorage("ai.model.custom") var modelCustom = ""
    @AppStorage("ai.baseurl.custom") var customBaseURL = AIProvider.custom.defaultBaseURL
    @AppStorage("ai.defaultTemplate") var defaultTemplateID = SummaryTemplate.builtIn[0].id

    @AppStorage("whisper.model") var whisperModel = Transcriber.defaultModel
    @AppStorage("whisper.language") var language = "pl"
    @AppStorage("whisper.vocabulary") var vocabulary = ""

    @AppStorage("auto.transcribe") var autoTranscribe = true
    @AppStorage("auto.summarize") var autoSummarize = true
    @AppStorage("plaud.lastSync") var lastSyncTimestamp: Double = 0
    /// Od kiedy nowe nagrania przetwarzamy automatycznie (moment pierwszej synchronizacji — bez całego archiwum).
    @AppStorage("auto.since") var autoProcessSince: Double = 0
    /// Co ile minut sprawdzać PLAUD, gdy aplikacja jest otwarta.
    @AppStorage("sync.intervalMinutes") var syncIntervalMinutes = 5
    /// Gemini: zawsze najnowszy model Flash (nazwa wpisana ręcznie tylko jako zapas).
    @AppStorage("ai.gemini.alwaysNewest") var geminiAlwaysNewest = true
    /// Profil użytkownika dołączany do każdego podsumowania (rola, firma, co jest ważne).
    @AppStorage("ai.userProfile") var userProfile = ""
    /// Znaczniki czasu [mm:ss] w podsumowaniu.
    @AppStorage("ai.summaryTimestamps") var summaryTimestamps = false

    var provider: AIProvider {
        get { AIProvider(rawValue: providerRaw) ?? .anthropic }
        set { providerRaw = newValue.rawValue; objectWillChange.send() }
    }

    func model(for p: AIProvider) -> String {
        switch p {
        case .anthropic: return modelAnthropic
        case .openai: return modelOpenAI
        case .gemini: return modelGemini
        case .custom: return modelCustom
        }
    }

    func setModel(_ value: String, for p: AIProvider) {
        switch p {
        case .anthropic: modelAnthropic = value
        case .openai: modelOpenAI = value
        case .gemini: modelGemini = value
        case .custom: modelCustom = value
        }
    }

    func apiKey(for p: AIProvider) -> String? { Keychain.get(p.keychainKey) }

    func setAPIKey(_ key: String, for p: AIProvider) {
        Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: p.keychainKey)
        objectWillChange.send()
    }

    /// Czy podsumowania są skonfigurowane (klucz + model).
    var summariesReady: Bool {
        let p = provider
        if p.needsKey && (apiKey(for: p) ?? "").isEmpty { return false }
        return !model(for: p).isEmpty
    }

    var vocabularyTerms: [String] {
        vocabulary.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
