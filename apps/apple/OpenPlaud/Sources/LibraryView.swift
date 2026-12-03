import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var processor: Processor
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var plaud = PlaudClient.shared
    @Query(sort: \Recording.createdAt, order: .reverse) private var recordings: [Recording]

    @State private var search = ""
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var path: [String] = []

    private var filtered: [Recording] {
        guard !search.isEmpty else { return recordings }
        return recordings.filter { $0.searchableText.localizedCaseInsensitiveContains(search) }
    }

    private var grouped: [(day: Date, items: [Recording])] {
        let cal = Calendar.current
        let dict = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.createdAt) }
        return dict.keys.sorted(by: >).map { ($0, dict[$0]!.sorted { $0.createdAt > $1.createdAt }) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if processor.currentTitle != nil || processor.isSyncing {
                    Section { StatusBanner() }
                }
                if let error = processor.lastError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.footnote)
                        Button("Ukryj") { processor.lastError = nil }.font(.footnote)
                    }
                }
                if recordings.isEmpty {
                    Section { EmptyLibrary(connected: plaud.isConnected) { showSettings = true } }
                } else if plaud.isConnected, let last = processor.lastSyncAt {
                    Section {
                        Label("PLAUD sprawdzony \(last.formatted(date: .omitted, time: .shortened)) · automatycznie co \(settings.syncIntervalMinutes) min",
                              systemImage: "checkmark.icloud")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(grouped, id: \.day) { group in
                    Section(group.day.formatted(date: .complete, time: .omitted)) {
                        ForEach(group.items) { rec in
                            NavigationLink(value: rec.id) { RecordingRow(rec: rec) }
                                .swipeActions {
                                    Button(role: .destructive) { delete(rec) } label: { Label("Usuń", systemImage: "trash") }
                                }
                        }
                    }
                }
            }
            .navigationTitle("openPlaud")
            .searchable(text: $search, prompt: "Szukaj w nagraniach i notatkach")
            .refreshable { await processor.syncPlaud() }
            .navigationDestination(for: String.self) { id in
                if let rec = recordings.first(where: { $0.id == id }) { RecordingDetailView(rec: rec) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { Task { await processor.syncPlaud() } } label: { Image(systemName: "arrow.triangle.2.circlepath") }
                        .disabled(!plaud.isConnected || processor.isSyncing)
                    Menu {
                        Button { showImporter = true } label: { Label("Importuj plik audio", systemImage: "square.and.arrow.down") }
                        Button {
                            if let rec = processor.newNote() { path.append(rec.id) }
                        } label: { Label("Nowa notatka", systemImage: "square.and.pencil") }
                    } label: { Image(systemName: "plus") }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { for url in urls { processor.importFile(url) } }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .onAppear {
                processor.attach(context)
                Task { await processor.syncPlaud() }
            }
        }
    }

    private func delete(_ rec: Recording) {
        if let url = rec.audioURL { try? FileManager.default.removeItem(at: url) }
        context.delete(rec)
        try? context.save()
    }
}

struct RecordingRow: View {
    let rec: Recording

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(rec.title).font(.headline).lineLimit(2)
            }
            HStack(spacing: 8) {
                Text(rec.createdAt.formatted(date: .omitted, time: .shortened))
                if rec.duration > 0 { Text("· \(Format.duration(rec.duration))") }
                Spacer()
                StatusBadge(rec: rec)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch rec.source {
        case .plaud: return "waveform"
        case .device: return "dot.radiowaves.left.and.right"
        case .file: return "doc.richtext"
        case .note: return "note.text"
        }
    }
}

struct StatusBadge: View {
    let rec: Recording

    var body: some View {
        switch rec.status {
        case .done where rec.summary != nil:
            Label("Podsumowane", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .done where rec.hasTranscript:
            Label("Transkrypcja", systemImage: "text.alignleft").foregroundStyle(.blue)
        case .failed:
            Label("Błąd", systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
        case .new where rec.source == .plaud:
            Label("W PLAUD", systemImage: "icloud").foregroundStyle(.secondary)
        default:
            if rec.status.isWorking { Label(rec.status.label, systemImage: "hourglass").foregroundStyle(.orange) } else { EmptyView() }
        }
    }
}

struct StatusBanner: View {
    @EnvironmentObject private var processor: Processor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if processor.isSyncing && processor.currentTitle == nil {
                HStack { ProgressView(); Text("Sprawdzam nowe nagrania w PLAUD…").font(.footnote) }
            }
            if let title = processor.currentTitle {
                Text(title).font(.footnote.bold()).lineLimit(1)
                ProcessingProgress()
                if processor.queueCount > 1 {
                    Text("W kolejce: \(processor.queueCount - 1)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct EmptyLibrary: View {
    let connected: Bool
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Brak nagrań").font(.headline)
            if connected {
                Text("Pociągnij listę w dół, żeby pobrać nagrania z PLAUD, albo dodaj plik przyciskiem +.")
            } else {
                Text("1. Otwórz Ustawienia i połącz konto PLAUD.")
                Text("2. Wpisz klucz API do podsumowań.")
                Text("3. Wróć tutaj i pociągnij listę w dół.")
                Button("Otwórz Ustawienia", action: openSettings).buttonStyle(.borderedProminent)
            }
        }
        .font(.callout)
        .padding(.vertical, 6)
    }
}

/// Postęp bieżącego kroku: procent, czas trwania i szacowany czas do końca (odświeżane co sekundę).
struct ProcessingProgress: View {
    @EnvironmentObject private var processor: Processor

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(processor.stepText).font(.callout)
                    Spacer()
                    if processor.progress > 0 {
                        Text("\(Int(processor.progress * 100))%").font(.callout.monospacedDigit().bold())
                    }
                }
                if processor.progress > 0 {
                    ProgressView(value: processor.progress)
                } else {
                    ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Text(processor.elapsedText(now: context.date))
                    Spacer()
                    if let remaining = processor.remainingText(now: context.date) { Text(remaining) }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text(BackgroundWork.shared.isContinuedProcessingAvailable
                     ? "Możesz wyjść z aplikacji — przetwarzanie trwa dalej, a iOS pokazuje postęp na ekranie blokady."
                     : "Nie blokuj ekranu i nie zamykaj aplikacji, dopóki trwa przetwarzanie.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
