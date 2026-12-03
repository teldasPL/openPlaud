import Foundation
import Security
import SwiftUI

/// Bezpośrednie połączenie z Plaud Note Pro przez Bluetooth (wersja 0.3, decyzja D21).
/// Bez aplikacji PLAUD i bez chmury PLAUD do przesyłania nagrań. Konto PLAUD jest potrzebne raz:
/// logowanie w okienku daje token, z którym pobieramy podpis urządzenia i klucz szyfrowania.
///
/// Przebieg: klucze (raz) → skan → odblokowanie protokołu 20 → przedstawienie się (handshake
/// z identyfikatorem konta) → lista nagrań → pobranie nowych → odszyfrowanie do Ogg → kolejka transkrypcji.
@MainActor
final class PlaudDirect: ObservableObject {
    static let shared = PlaudDirect()

    @Published private(set) var status = "Nie połączono"
    @Published private(set) var busy = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var lastSyncAt: Date?
    @Published private(set) var signedIn = Keychain.get(PlaudDirect.tokenKey) != nil
    @Published private(set) var deviceSerial: String? = UserDefaults.standard.string(forKey: "direct.serial")
    @AppStorage("direct.enabled") var enabled = true
    @AppStorage("direct.deleteAfterImport") var deleteAfterImport = false

    private let ble = BLEManager()
    private var privKey: SecKey?
    private var cancelRequested = false

    static let tokenKey = "direct.userToken"
    private static let privKey = "direct.privatePEM"
    private static let pubKey = "direct.publicPEM"
    private static let hostKey = "direct.apiHost"
    private static let sigKey = "direct.signatures"     // [serial: base64]
    private static let importedKey = "direct.imported"  // [session id]

    private init() {
        ble.onLog = { line in Log.add("Plaud BLE: " + line) }
        ble.onEvent = { [weak self] event in
            if case .newFile = event {
                Log.add("Plaud: nowe nagranie na urządzeniu")
                Task { await self?.syncNow(reason: "nowe nagranie") }
            }
        }
    }

    // MARK: - Logowanie (raz)

    func didSignIn(token: String) {
        Keychain.set(token, for: Self.tokenKey)
        UserDefaults.standard.set(PlaudDeviceAPI.hostFromToken(token), forKey: Self.hostKey)
        signedIn = true
        status = "Zalogowano do konta PLAUD"
        Log.add("Plaud: zalogowano (konto \(PlaudDeviceAPI.subject(of: token)?.prefix(6) ?? "?")…)")
    }

    func signOut() {
        ble.disconnect()
        for k in [Self.tokenKey, Self.privKey, Self.pubKey] { Keychain.set(nil, for: k) }
        UserDefaults.standard.removeObject(forKey: Self.sigKey)
        privKey = nil
        signedIn = false
        status = "Wylogowano"
    }

    // MARK: - Synchronizacja

    /// Połącz, pobierz nowe nagrania i dodaj je do kolejki. Bezpieczne do wywołania wielokrotnie.
    func syncNow(reason: String = "ręcznie") async {
        guard enabled, signedIn, !busy else { return }
        busy = true
        cancelRequested = false
        progress = 0
        defer { busy = false; progress = 0 }
        Log.add("Plaud: synchronizacja (\(reason))")
        do {
            try await ensureConnected()
            status = "Sprawdzam nagrania na Plaudzie…"
            let files = try await ble.listSessions()
            let imported = Set(UserDefaults.standard.array(forKey: Self.importedKey) as? [Int] ?? [])
            let fresh = files.filter { $0.size > 0 && !imported.contains(Int($0.sessionId)) }
                .sorted { $0.sessionId < $1.sessionId }
            Log.add("Plaud: na urządzeniu \(files.count) nagrań, nowych \(fresh.count)")
            for (i, rec) in fresh.enumerated() {
                if cancelRequested { break }
                status = "Pobieram \(i + 1)/\(fresh.count): \(Self.dateText(rec.sessionId))"
                try await importOne(rec)
            }
            lastSyncAt = .now
            status = fresh.isEmpty ? "Połączono · brak nowych nagrań" : "Pobrano nowe nagrania: \(fresh.count)"
            ble.disconnect()   // nie trzymamy Plauda: oszczędza baterię urządzenia
        } catch {
            ble.disconnect()
            let message = Self.explain(error)
            status = message
            Log.add("Plaud: błąd — \(error)")
            BackgroundWork.shared.notifyProblem(title: "Nie mogę pobrać nagrań z Plauda", body: message, key: "direct")
            Processor.shared.lastError = message
        }
    }

    func cancel() {
        cancelRequested = true
        ble.cancelTransfer()
    }

    // MARK: - Połączenie

    private func ensureConnected() async throws {
        guard let token = Keychain.get(Self.tokenKey) else { throw DirectError.notSignedIn }
        var api = PlaudDeviceAPI(userToken: token, host: UserDefaults.standard.string(forKey: Self.hostKey) ?? "https://api.plaud.ai")
        if Keychain.get(Self.privKey) == nil {
            status = "Pobieram klucz szyfrowania z konta PLAUD…"
            let k = try await api.genKey()
            Keychain.set(k.priv, for: Self.privKey)
            Keychain.set(k.pub, for: Self.pubKey)
            UserDefaults.standard.set(k.host, forKey: Self.hostKey)
            api.host = k.host
            Log.add("Plaud: pobrano klucz szyfrowania")
        }
        if privKey == nil, let pem = Keychain.get(Self.privKey) {
            privKey = try Crypto.importRSAPrivateKey(pem: Data(pem.utf8))
        }
        if ble.isConnected { return }

        var lastError: Error = DirectError.notSignedIn
        for attempt in 1...3 {
            do {
                try await connectAndUnlock(api: api, token: token)
                return
            } catch {
                lastError = error
                ble.disconnect()
                Log.add("Plaud: próba \(attempt) nieudana: \(error)")
                guard (error as? BLEError)?.isRetryable ?? false, attempt < 3 else { throw error }
                status = "Połączenie nieudane, próbuję ponownie (\(attempt + 1)/3)…"
                try await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
            }
        }
        throw lastError
    }

    private func connectAndUnlock(api: PlaudDeviceAPI, token: String) async throws {
        status = "Szukam Plauda…"
        var sigs = UserDefaults.standard.dictionary(forKey: Self.sigKey) as? [String: String] ?? [:]
        try await ble.connect(knownSerials: Set(sigs.keys))
        let saved = ble.isKnownPeripheral ? deviceSerial : nil
        guard let serial = ble.discoveredSerial ?? saved else { throw BLEError.message("nie udało się odczytać numeru seryjnego") }
        if sigs[serial] == nil {
            status = "Autoryzuję urządzenie w koncie PLAUD…"
            let s = try await api.snSign(serial: serial)
            sigs[serial] = s.sig
            UserDefaults.standard.set(sigs, forKey: Self.sigKey)
            UserDefaults.standard.set(s.host, forKey: Self.hostKey)
            Log.add("Plaud: pobrano podpis urządzenia \(serial)")
        }
        guard let sig = sigs[serial], let pub = Keychain.get(Self.pubKey), let key = privKey else {
            throw DirectError.missingKeys
        }
        status = "Odblokowuję szyfrowane połączenie…"
        try await ble.unlockProtocol20(signatureBase64: sig, privateKey: key, publicKeyPEM: pub)
        status = "Przedstawiam się urządzeniu…"
        let userId = PlaudDeviceAPI.subject(of: token) ?? serial
        try await ble.handshake(token: userId)
        deviceSerial = serial
        UserDefaults.standard.set(serial, forKey: "direct.serial")
        do { try await ble.syncClock() } catch { Log.add("Plaud: ustawienie zegara nieudane: \(error)") }
        if let batt = try? await ble.getBattery() {
            Log.add("Plaud: bateria \(batt.level)%\(batt.charging ? " (ładuje się)" : "")")
        }
        status = "Połączono z Plaudem"
    }

    // MARK: - Pobranie jednego nagrania

    private func importOne(_ rec: RecordingInfo) async throws {
        guard let key = privKey else { throw DirectError.missingKeys }
        let part = Self.downloadsDir.appendingPathComponent("plaud_\(rec.sessionId).part")
        var saved = (try? Data(contentsOf: part)) ?? Data()
        if saved.count > Int(rec.size) { saved = Data() }
        let total = max(Int(rec.size), 1)
        let pulled = try await ble.pullFile(rec, existing: saved, onChunk: { chunk in
            Self.append(chunk, to: part)
        }, onProgress: { [weak self] got, _ in
            self?.progress = Double(got) / Double(total)
        })
        let raw = pulled.data
        guard raw.prefix(8) == Data("PLAUD.AI".utf8) else {
            throw DirectError.unexpectedFormat
        }
        let clear: Data
        do {
            clear = try Crypto.decryptRecordingFile(raw, privateKey: key)
        } catch {
            // Nagranie zaszyfrowane innym kluczem (np. z czasu, gdy Plaud był powiązany z inną aplikacją).
            Log.add("Plaud: nie mogę odszyfrować \(rec.sessionId): \(error)")
            markImported(rec.sessionId)   // nie próbujemy w kółko
            try? FileManager.default.removeItem(at: part)
            BackgroundWork.shared.notifyProblem(title: "Nie mogę odczytać nagrania z \(Self.dateText(rec.sessionId))",
                                                body: "Jest zaszyfrowane kluczem innej aplikacji. Zostaje na Plaudzie.")
            return
        }
        guard Crypto.isCompleteOgg(clear) else {
            throw BLEError.message("pobrane nagranie jest uszkodzone — spróbuję ponownie przy następnej synchronizacji")
        }
        let ogg = Self.downloadsDir.appendingPathComponent("plaud_\(rec.sessionId).ogg")   // trwale, do przetworzenia
        try clear.write(to: ogg)
        try? FileManager.default.removeItem(at: part)
        Processor.shared.importDeviceRecording(ogg, startedAt: Date(timeIntervalSince1970: TimeInterval(rec.sessionId)),
                                               sessionId: rec.sessionId)
        markImported(rec.sessionId)
        Log.add("Plaud: zaimportowano \(Self.dateText(rec.sessionId)) (\(raw.count / 1024) KB)")

        if deleteAfterImport {
            // Usuwamy tylko kopię sprawdzoną w całości, której rozmiar zgadza się z tym, co dotarło.
            if let now = try await ble.listSessions().first(where: { $0.sessionId == rec.sessionId }),
               Int(now.size) == raw.count {
                try await ble.deleteRecording(rec.sessionId)
                Log.add("Plaud: usunięto z urządzenia \(Self.dateText(rec.sessionId))")
            }
        }
    }

    private func markImported(_ id: UInt32) {
        var list = UserDefaults.standard.array(forKey: Self.importedKey) as? [Int] ?? []
        list.append(Int(id))
        UserDefaults.standard.set(list, forKey: Self.importedKey)
    }

    // MARK: - Pomocnicze

    static var downloadsDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("DeviceDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func append(_ chunk: Data, to url: URL) {
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(chunk); try? h.close()
        } else {
            try? chunk.write(to: url)
        }
    }

    static func dateText(_ sessionId: UInt32) -> String {
        Date(timeIntervalSince1970: TimeInterval(sessionId)).formatted(date: .abbreviated, time: .shortened)
    }

    /// Komunikat dla użytkownika: co się stało i co zrobić.
    static func explain(_ error: Error) -> String {
        let text = "\(error)"
        if text.contains("decrypt the session key") {
            return "Plaud jest powiązany z inną aplikacją (np. BetterScribe). Usuń go tam (BetterScribe → Recorders → przesuń w lewo → usuń) i spróbuj ponownie."
        }
        if text.contains("refused the handshake") {
            if text.contains("status 1)") { return "Plaud jest powiązany z innym kontem PLAUD. Zaloguj się kontem, z którym był sparowany." }
            if text.contains("status 2)") { return "Plaud właśnie nagrywa. Zatrzymaj nagrywanie i spróbuj ponownie." }
            if text.contains("status 3)") { return "Połączenie odrzucone na urządzeniu. Spróbuj ponownie i potwierdź na ekranie Plauda." }
            if text.contains("status 255)") { return "Plaud nie jest w trybie parowania. Włącz go tak, żeby ekran pokazał kod QR, i spróbuj ponownie." }
        }
        if text.contains("did not send the session key") {
            return "Plaud nie odpowiedział na autoryzację. Obudź go, połóż przy iPhonie i spróbuj ponownie."
        }
        if let e = error as? DirectError { return e.localizedDescription }
        return text
    }
}

enum DirectError: LocalizedError {
    case notSignedIn, missingKeys, unexpectedFormat
    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Zaloguj się do konta PLAUD w Ustawieniach → Połączenie z Plaudem."
        case .missingKeys: return "Brak kluczy urządzenia. Wyloguj się i zaloguj ponownie."
        case .unexpectedFormat: return "Plaud przysłał nagranie w nieznanym formacie. Zostaje na urządzeniu."
        }
    }
}
