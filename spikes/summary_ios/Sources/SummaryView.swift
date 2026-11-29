import SwiftUI
import UniformTypeIdentifiers

struct SummaryView: View {
    @StateObject private var m = SummaryModel()
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Model") {
                    Picker("Model", selection: $m.selected) {
                        ForEach(SummaryModel.candidates) { c in
                            Text("\(c.label) · \(c.size)").tag(c)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Button(m.modelReady ? "Załaduj ponownie" : "Pobierz i załaduj") { m.loadModel() }
                        .disabled(m.busy)
                    if m.busy && !m.modelReady && m.loadProgress > 0 && m.loadProgress < 1 {
                        ProgressView(value: m.loadProgress)
                    }
                }

                Section("2. Transkrypcja") {
                    Button("Wybierz plik *_whisper.txt") { showImporter = true }
                        .disabled(m.busy)
                    if !m.transcriptName.isEmpty {
                        Text("\(m.transcriptName) · \(m.transcript.count) znaków")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section("3. Podsumowanie") {
                    Button("Podsumuj") { m.summarize() }
                        .disabled(m.busy || !m.modelReady || m.transcript.isEmpty)
                    if !m.stepInfo.isEmpty {
                        HStack {
                            ProgressView()
                            Text(m.stepInfo).font(.footnote)
                        }
                    }
                    Text(m.status).font(.callout)
                }

                if !m.report.isEmpty {
                    Section("Raport") {
                        Text(m.report).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        if let url = m.exportURL {
                            ShareLink(item: url) { Label("Udostępnij wynik (.md)", systemImage: "square.and.arrow.up") }
                        }
                    }
                    Section("Podsumowanie") {
                        Text(m.summary).font(.footnote).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("openPlaud · test T3")
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.plainText, .text],
                          onCompletion: m.importTranscript)
        }
    }
}
