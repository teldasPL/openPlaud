import SwiftUI
import WebKit

/// Ekran „Połączenie z Plaudem” (bezpośrednio przez Bluetooth).
struct DirectView: View {
    @ObservedObject private var direct = PlaudDirect.shared
    @State private var showLogin = false
    @State private var confirmSignOut = false

    var body: some View {
        Form {
            Section {
                Toggle("Pobieraj nagrania bezpośrednio z Plauda", isOn: $direct.enabled)
                HStack(alignment: .top) {
                    Image(systemName: direct.busy ? "antenna.radiowaves.left.and.right" : "waveform")
                        .foregroundStyle(direct.busy ? .orange : .secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(direct.status).font(.callout)
                        if direct.busy && direct.progress > 0 {
                            ProgressView(value: direct.progress)
                            Text("\(Int(direct.progress * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if let last = direct.lastSyncAt {
                            Text("Ostatnio: \(last.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        }
                        if let sn = direct.deviceSerial {
                            Text("Urządzenie: \(sn)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Bez aplikacji PLAUD i bez ich chmury: openPlaud łączy się z dyktafonem przez Bluetooth, pobiera nowe nagrania, odszyfrowuje je i od razu przekazuje do transkrypcji.")
            }

            if !direct.signedIn {
                Section {
                    Button("Zaloguj się do konta PLAUD (raz)") { showLogin = true }
                } footer: {
                    Text("Logowanie jest potrzebne tylko po to, żeby pobrać klucz Twojego urządzenia. Później openPlaud nie korzysta z serwerów PLAUD.")
                }
            } else {
                Section {
                    Button {
                        Task { await direct.syncNow() }
                    } label: {
                        HStack { Text(direct.busy ? "Trwa…" : "Połącz i pobierz nowe nagrania"); if direct.busy { Spacer(); ProgressView() } }
                    }
                    .disabled(direct.busy || !direct.enabled)
                    if direct.busy {
                        Button("Przerwij", role: .destructive) { direct.cancel() }
                    }
                } footer: {
                    Text("Obudź Plauda krótkim naciśnięciem przycisku i połóż go przy iPhonie. Aplikacja sprawdza też Plauda sama przy każdym otwarciu.")
                }
                Section {
                    Toggle("Usuwaj z Plauda po pobraniu", isOn: $direct.deleteAfterImport)
                } footer: {
                    Text("Usuwane jest tylko nagranie pobrane w całości i sprawdzone. Zwalnia miejsce na dyktafonie.")
                }
                Section {
                    Button("Wyloguj z konta PLAUD", role: .destructive) { confirmSignOut = true }
                }
            }
            Section {
                NavigationLink("Dziennik zdarzeń") { LogView() }
            }
        }
        .navigationTitle("Połączenie z Plaudem")
        .sheet(isPresented: $showLogin) {
            NavigationStack {
                PlaudLoginWebView { token in
                    direct.didSignIn(token: token)
                    showLogin = false
                    Task { await direct.syncNow(reason: "po zalogowaniu") }
                }
                .navigationTitle("Logowanie PLAUD")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Anuluj") { showLogin = false } } }
            }
        }
        .confirmationDialog("Wylogować? Klucz urządzenia zostanie usunięty z tego iPhone'a.", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Wyloguj", role: .destructive) { direct.signOut() }
        }
    }
}

/// Strona logowania web.plaud.ai. Nie czytamy treści strony — tylko ciasteczko `pld_ut`,
/// które serwis ustawia po zalogowaniu (token użytkownika).
struct PlaudLoginWebView: UIViewRepresentable {
    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: URL(string: "https://web.plaud.ai/")!))
        context.coordinator.start()
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        MainActor.assumeIsolated { coordinator.stop() }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onToken: (String) -> Void
        private var timer: Timer?
        private var done = false

        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }

        func start() {
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.check() }
            }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { check() }

        private func check() {
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                let token = cookies.first(where: { $0.name == "pld_ut" && !$0.value.isEmpty })?.value
                Task { @MainActor [weak self] in
                    guard let self, !self.done, let token else { return }
                    self.done = true
                    self.stop()
                    self.onToken(token)
                }
            }
        }
    }
}
