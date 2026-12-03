import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var processor: Processor
    @ObservedObject private var plaud = PlaudClient.shared
    @ObservedObject private var templates = TemplateStore.shared

    @State private var apiKey = ""
    @State private var connecting = false
    @State private var message: String?
    @State private var testingAI = false
    @State private var availableModels: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        DirectView()
                    } label: {
                        Label("Połączenie z Plaudem (Bluetooth)", systemImage: "dot.radiowaves.left.and.right")
                    }
                } footer: {
                    Text("Nagrania prosto z dyktafonu, bez aplikacji PLAUD.")
                }
                plaudSection
                summarySection
                transcriptionSection
                Section {
                    Toggle("Automatycznie transkrybuj nowe nagrania z PLAUD", isOn: $settings.autoTranscribe)
                    Toggle("Automatycznie podsumowuj po transkrypcji", isOn: $settings.autoSummarize)
                    Stepper("Sprawdzaj PLAUD co \(settings.syncIntervalMinutes) min", value: $settings.syncIntervalMinutes, in: 1...60)
                } header: {
                    Text("Automatyzacja")
                } footer: {
                    Text("Gdy aplikacja jest otwarta, sprawdza PLAUD co podany czas. W tle iOS budzi ją sam, kilka razy w ciągu dnia. Po rozpoczęciu przetwarzania możesz wyjść z aplikacji — iOS pokaże postęp na ekranie blokady.")
                }
                Section("Diagnostyka") {
                    NavigationLink("Diagnostyka Bluetooth (Plaud Note Pro)") { BluetoothDiagnosticsView() }
                    NavigationLink("Dziennik zdarzeń") { LogView() }
                }
                Section("Prywatność") {
                    Text("Audio i transkrypcje zostają na tym iPhonie. Do usługi AI wysyłany jest wyłącznie tekst transkrypcji i Twoich notatek — tylko przy podsumowaniu. Klucze i tokeny są w pęku kluczy iOS.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Text("openPlaud \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · wersja testowa")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ustawienia")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gotowe") { dismiss() } } }
            .onAppear { apiKey = settings.apiKey(for: settings.provider) ?? "" }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    // MARK: - PLAUD

    private var plaudSection: some View {
        Section {
            if plaud.isConnected {
                Label("Połączono z kontem PLAUD", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                Button("Synchronizuj teraz") { Task { await processor.syncPlaud() } }
                Button("Rozłącz", role: .destructive) { plaud.disconnect() }
            } else {
                Button {
                    connecting = true
                    Task {
                        do {
                            try await plaud.connect()
                            await processor.syncPlaud()
                        } catch {
                            message = error.localizedDescription
                        }
                        connecting = false
                    }
                } label: {
                    HStack { Text("Połącz z kontem PLAUD"); if connecting { Spacer(); ProgressView() } }
                }
                .disabled(connecting)
            }
        } header: {
            Text("Źródło nagrań: PLAUD")
        } footer: {
            Text("Aplikacja PLAUD przesyła nagrania z urządzenia do konta PLAUD (to nie zużywa minut), a openPlaud pobiera z konta samo audio. W aplikacji PLAUD wyłącz automatyczną transkrypcję, żeby nie zużywała Twoich minut.")
        }
    }

    // MARK: - Podsumowania

    private var summarySection: some View {
        Section {
            Picker("Usługa AI", selection: Binding(get: { settings.provider }, set: { p in
                settings.provider = p
                apiKey = settings.apiKey(for: p) ?? ""
                availableModels = []
            })) {
                ForEach(AIProvider.allCases) { Text($0.label).tag($0) }
            }
            if settings.provider.needsKey || settings.provider == .custom {
                SecureField(settings.provider == .custom ? "Klucz API (opcjonalnie)" : "Klucz API", text: $apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { settings.setAPIKey(apiKey, for: settings.provider) }
                    .onChange(of: apiKey) { _, newValue in
                        // Zapis od razu po wklejeniu — bez tego klucz nie trafiał do pęku kluczy, a podsumowania były pomijane.
                        if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            settings.setAPIKey(newValue, for: settings.provider)
                        }
                    }
                Button("Zapisz klucz") { settings.setAPIKey(apiKey, for: settings.provider); message = "Klucz zapisany w pęku kluczy." }
                    .disabled(apiKey.isEmpty)
            }
            TextField(settings.provider.modelHint, text: Binding(
                get: { settings.model(for: settings.provider) },
                set: { settings.setModel($0, for: settings.provider) }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if settings.provider == .gemini {
                Toggle("Zawsze najnowszy model Flash", isOn: $settings.geminiAlwaysNewest)
            }
            Button {
                Task {
                    do {
                        availableModels = try await Summarizer.listModels(settings: settings)
                        if availableModels.isEmpty { message = "Brak modeli dla tego klucza." }
                    } catch {
                        message = "Nie udało się pobrać listy modeli: \(error.localizedDescription)"
                    }
                }
            } label: { Text("Pobierz listę modeli") }
            if !availableModels.isEmpty {
                Picker("Model z listy", selection: Binding(
                    get: { settings.model(for: settings.provider) },
                    set: { settings.setModel($0, for: settings.provider) }
                )) {
                    Text("— wybierz —").tag("")
                    ForEach(availableModels, id: \.self) { Text($0).tag($0) }
                }
            }
            if settings.provider == .custom {
                TextField("Adres serwera", text: $settings.customBaseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
            Picker("Domyślny szablon", selection: $settings.defaultTemplateID) {
                ForEach(templates.all) { Text($0.name).tag($0.id) }
            }
            NavigationLink("Szablony i własne polecenia") { TemplatesView() }
            NavigationLink("Mój profil (kontekst do podsumowań)") { ProfileView() }
            Toggle("Znaczniki czasu w podsumowaniu", isOn: $settings.summaryTimestamps)
            Label(settings.summariesReady ? "Podsumowania gotowe" : "Uzupełnij klucz i model",
                  systemImage: settings.summariesReady ? "checkmark.circle" : "exclamationmark.circle")
                .foregroundStyle(settings.summariesReady ? .green : .orange)
            Button {
                testingAI = true
                Task {
                    message = await Summarizer.testConnection(settings: settings)
                    testingAI = false
                }
            } label: {
                HStack { Text("Sprawdź połączenie z AI"); if testingAI { Spacer(); ProgressView() } }
            }
            .disabled(testingAI)
        } header: {
            Text("Podsumowania (online)")
        } footer: {
            Text(settings.provider == .custom
                 ? "Własny serwer: API zgodne z OpenAI, np. Ollama na komputerze w tej samej sieci (adres zwykle http://<IP komputera>:11434/v1)."
                 : "Klucz API zakładasz na stronie dostawcy. Płacisz tylko za użycie.")
        }
    }

    // MARK: - Transkrypcja

    private var transcriptionSection: some View {
        Section {
            Picker("Model mowy", selection: $settings.whisperModel) {
                ForEach(Transcriber.models, id: \.self) { m in
                    Text(m.replacingOccurrences(of: "openai_whisper-", with: "")).tag(m)
                }
            }
            Picker("Język nagrań", selection: $settings.language) {
                Text("Polski").tag("pl")
                Text("Wykryj automatycznie").tag("auto")
                Text("Angielski").tag("en")
                Text("Niemiecki").tag("de")
            }
            VStack(alignment: .leading) {
                Text("Słownik terminów").font(.subheadline)
                TextEditor(text: $settings.vocabulary).frame(minHeight: 70)
                Text("Nazwy firm, produktów i osób oddzielone przecinkami, np. Astat, Sinum, Energetab, TÜV.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Transkrypcja (lokalnie na iPhonie)")
        } footer: {
            Text("Model mowy pobiera się przy pierwszej transkrypcji (ok. 0,6–1 GB, użyj Wi-Fi). Godzina nagrania to ok. 15 min pracy iPhone'a — najlepiej przy ładowarce.")
        }
    }
}

struct TemplatesView: View {
    @ObservedObject private var store = TemplateStore.shared
    @State private var editing: SummaryTemplate?

    var body: some View {
        List {
            Section("Wbudowane") {
                ForEach(SummaryTemplate.builtIn) { t in
                    VStack(alignment: .leading) {
                        Text(t.name).font(.headline)
                        Text(t.prompt).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    .swipeActions {
                        Button("Kopiuj") {
                            editing = SummaryTemplate(id: UUID().uuidString, name: t.name + " (moja)", prompt: t.prompt)
                        }.tint(.blue)
                    }
                }
            }
            Section("Moje") {
                ForEach(store.custom) { t in
                    Button { editing = t } label: {
                        VStack(alignment: .leading) {
                            Text(t.name).font(.headline)
                            Text(t.prompt).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                }
                .onDelete { store.custom.remove(atOffsets: $0) }
                Button { editing = SummaryTemplate(id: UUID().uuidString, name: "", prompt: "") } label: {
                    Label("Nowy szablon", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Szablony")
        .sheet(item: $editing) { t in TemplateEditor(template: t) }
    }
}

struct TemplateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = TemplateStore.shared
    @State var template: SummaryTemplate

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nazwa, np. Spotkanie z klientem", text: $template.name)
                Section("Polecenie dla AI") {
                    TextEditor(text: $template.prompt).frame(minHeight: 200)
                }
                Section {
                    Text("Napisz, jakie sekcje ma mieć podsumowanie i na co zwrócić uwagę. Zasady ogólne (język polski, kwoty, znaczniki czasu, zadania) dodajemy automatycznie.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Szablon")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Anuluj") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") {
                        if let i = store.custom.firstIndex(where: { $0.id == template.id }) {
                            store.custom[i] = template
                        } else {
                            store.custom.append(template)
                        }
                        dismiss()
                    }
                    .disabled(template.name.isEmpty || template.prompt.isEmpty)
                }
            }
        }
    }
}

struct LogView: View {
    @State private var lines = Log.lines

    var body: some View {
        List {
            if lines.isEmpty { Text("Dziennik jest pusty.").foregroundStyle(.secondary) }
            ForEach(Array(lines.reversed().enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption2.monospaced())
            }
        }
        .navigationTitle("Dziennik zdarzeń")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: lines.joined(separator: "\n")) { Image(systemName: "square.and.arrow.up") }
                Button("Wyczyść") { Log.clear(); lines = [] }
            }
        }
        .onAppear { lines = Log.lines }
    }
}

/// Profil: kim jestem i co jest dla mnie ważne — dołączany do każdego podsumowania.
struct ProfileView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Form {
            Section {
                TextEditor(text: $settings.userProfile)
                    .frame(minHeight: 220)
            } footer: {
                Text("Przykład: „Jestem handlowcem w dziale JEE firmy ASTAT Energetyka. Ważne są dla mnie: klienci, kwoty, terminy, konkurencja, następne kroki sprzedażowe. Pomijaj small talk.”")
            }
        }
        .navigationTitle("Mój profil")
    }
}
