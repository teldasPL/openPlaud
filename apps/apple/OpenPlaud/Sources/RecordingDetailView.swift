import AVFoundation
import SwiftUI

struct RecordingDetailView: View {
    @Bindable var rec: Recording
    @EnvironmentObject private var processor: Processor
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var player = AudioPlayer()
    @ObservedObject private var templates = TemplateStore.shared

    enum Tab: String, CaseIterable { case summary = "Podsumowanie", transcript = "Transkrypcja", notes = "Notatki" }
    @State private var tab: Tab = .summary
    @State private var showTemplates = false
    @State private var renaming = false
    @State private var newTitle = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding([.horizontal, .top])

            if processor.currentRecordingID == rec.id {
                ProcessingProgress()
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.top, 8)
            }

            if let error = rec.errorMessage, rec.status == .failed {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.red).padding(.horizontal).padding(.top, 6)
            }

            switch tab {
            case .summary: summaryTab
            case .transcript: transcriptTab
            case .notes: notesTab
            }

            if rec.audioURL != nil { PlayerBar(player: player) }
        }
        .navigationTitle(rec.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showTemplates) { templatePicker }
        .alert("Zmień nazwę", isPresented: $renaming) {
            TextField("Nazwa", text: $newTitle)
            Button("Zapisz") { if !newTitle.isEmpty { rec.title = newTitle } }
            Button("Anuluj", role: .cancel) {}
        }
        .onAppear { if let url = rec.audioURL { player.load(url) } }
        .onDisappear { player.stop() }
    }

    // MARK: - Zakładki

    @ViewBuilder private var summaryTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let summary = rec.summary {
                    if let name = rec.summaryTemplateName {
                        Text("Szablon: \(name)").font(.caption).foregroundStyle(.secondary)
                    }
                    MarkdownView(markdown: summary) { seconds in player.play(from: seconds) }
                } else if rec.status.isWorking {
                    Text("Podsumowanie pojawi się tutaj po zakończeniu przetwarzania.").foregroundStyle(.secondary)
                } else if rec.hasTranscript || (rec.source == .note && !rec.notes.isEmpty) {
                    Text(settings.summariesReady
                         ? "Brak podsumowania."
                         : "Podsumowania nie są skonfigurowane. Wpisz klucz API w Ustawieniach.")
                    Button("Podsumuj…") { showTemplates = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(!settings.summariesReady)
                } else if rec.source == .plaud || rec.source == .file || rec.source == .device {
                    Text("Nagranie nie jest jeszcze przetworzone.")
                    Button("Transkrybuj i podsumuj") { processor.enqueue(rec) }.buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    @ViewBuilder private var transcriptTab: some View {
        if rec.hasTranscript {
            ScrollViewReader { proxy in
                List(rec.segments) { seg in
                    Button { player.play(from: seg.start) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text(Format.clock(seg.start)).font(.caption.monospacedDigit()).foregroundStyle(.blue).frame(width: 52, alignment: .leading)
                            Text(seg.text).font(.callout).foregroundStyle(.primary).multilineTextAlignment(.leading)
                        }
                    }
                    .listRowBackground(player.isPlaying && player.currentTime >= seg.start && player.currentTime < seg.end ? Color.yellow.opacity(0.2) : nil)
                    .id(seg.id)
                }
                .listStyle(.plain)
                .textSelection(.enabled)
                .onChange(of: Int(player.currentTime)) {
                    if player.isPlaying, let current = rec.segments.last(where: { $0.start <= player.currentTime }) {
                        withAnimation { proxy.scrollTo(current.id, anchor: .center) }
                    }
                }
            }
        } else {
            VStack(spacing: 12) {
                Spacer()
                Text(rec.status.isWorking ? "Transkrypcja pojawi się tutaj po zakończeniu." : "Brak transkrypcji.").foregroundStyle(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var notesTab: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Twoje myśli i notatki do nagrania. Trafiają też do podsumowania.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $rec.notes)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding()
    }

    // MARK: - Pasek narzędzi i szablony

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { showTemplates = true } label: { Label("Podsumuj szablonem…", systemImage: "sparkles") }
                    .disabled(!settings.summariesReady || (!rec.hasTranscript && rec.notes.isEmpty))
                if rec.source != .note {
                    Button { processor.retranscribe(rec) } label: { Label("Transkrybuj ponownie", systemImage: "arrow.clockwise") }
                }
                Button { newTitle = rec.title; renaming = true } label: { Label("Zmień nazwę", systemImage: "pencil") }
                if let url = Exporter.markdownFile(for: rec) {
                    ShareLink(item: url) { Label("Eksportuj (Markdown)", systemImage: "square.and.arrow.up") }
                }
                if let url = Exporter.textFile(for: rec) {
                    ShareLink(item: url) { Label("Eksportuj transkrypcję (TXT)", systemImage: "doc.plaintext") }
                }
                if let url = Exporter.srtFile(for: rec) {
                    ShareLink(item: url) { Label("Eksportuj napisy (SRT)", systemImage: "captions.bubble") }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }

    private var templatePicker: some View {
        NavigationStack {
            List(templates.all) { t in
                Button {
                    showTemplates = false
                    tab = .summary
                    processor.resummarize(rec, template: t)
                } label: {
                    VStack(alignment: .leading) {
                        Text(t.name).font(.headline)
                        Text(t.prompt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .navigationTitle("Wybierz szablon")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Anuluj") { showTemplates = false } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Odtwarzacz

@MainActor
final class AudioPlayer: ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func load(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
        duration = player?.duration ?? 0
    }

    func toggle() { isPlaying ? pause() : play(from: nil) }

    func play(from seconds: Double?) {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        if let seconds { player.currentTime = max(0, seconds - 0.5) }
        player.play()
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.player else { return }
                self.currentTime = p.currentTime
                if !p.isPlaying { self.isPlaying = false; self.timer?.invalidate() }
            }
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
    }

    func seek(_ seconds: Double) {
        player?.currentTime = seconds
        currentTime = seconds
    }

    func skip(_ delta: Double) { seek(min(duration, max(0, currentTime + delta))) }

    func stop() {
        pause()
        player = nil
    }
}

struct PlayerBar: View {
    @ObservedObject var player: AudioPlayer

    var body: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(get: { player.currentTime }, set: { player.seek($0) }), in: 0...max(player.duration, 1))
            HStack {
                Text(Format.clock(player.currentTime)).font(.caption.monospacedDigit())
                Spacer()
                Button { player.skip(-15) } label: { Image(systemName: "gobackward.15") }
                Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.largeTitle) }
                Button { player.skip(15) } label: { Image(systemName: "goforward.15") }
                Spacer()
                Text(Format.clock(player.duration)).font(.caption.monospacedDigit())
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

// MARK: - Prosty widok Markdown z klikalnymi znacznikami czasu

struct MarkdownView: View {
    let markdown: String
    let onTime: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                line(raw)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func line(_ raw: String) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let indent = CGFloat(raw.prefix(while: { $0 == " " }).count / 2) * 14
        if trimmed.isEmpty {
            Spacer().frame(height: 2)
        } else if trimmed.hasPrefix("### ") {
            Text(inline(String(trimmed.dropFirst(4)))).font(.subheadline.bold()).padding(.top, 4)
        } else if trimmed.hasPrefix("## ") {
            Text(inline(String(trimmed.dropFirst(3)))).font(.headline).padding(.top, 8)
        } else if trimmed.hasPrefix("# ") {
            Text(inline(String(trimmed.dropFirst(2)))).font(.title3.bold())
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") {
            HStack(alignment: .top) {
                Image(systemName: trimmed.hasPrefix("- [x]") ? "checkmark.square" : "square")
                rowText(String(trimmed.dropFirst(6)))
            }.padding(.leading, indent)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .top) {
                Text("•")
                rowText(String(trimmed.dropFirst(2)))
            }.padding(.leading, indent)
        } else {
            rowText(trimmed)
        }
    }

    /// Tekst + przycisk odtwarzania, jeśli w linii jest znacznik czasu [mm:ss].
    @ViewBuilder private func rowText(_ s: String) -> some View {
        let time = firstTimestamp(s)
        HStack(alignment: .top, spacing: 4) {
            Text(inline(s))
            if let time {
                Button { onTime(time) } label: { Image(systemName: "play.circle").font(.caption) }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    private func firstTimestamp(_ s: String) -> Double? {
        guard let r = s.range(of: #"\[(\d{1,2}:)?\d{1,2}:\d{2}\]"#, options: .regularExpression) else { return nil }
        let parts = s[r].dropFirst().dropLast().split(separator: ":").compactMap { Double($0) }
        return parts.reduce(0) { $0 * 60 + $1 }
    }
}
