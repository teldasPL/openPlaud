import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

/// Praca w tle (wersja 0.2, decyzja D17):
/// 1. Odświeżanie w tle (BGAppRefreshTask) — iOS co jakiś czas budzi aplikację, ta sprawdza PLAUD
///    i pobiera nowe nagrania. Częstotliwość ustala iOS (zwykle kilka razy na godzinę–dobę, zależnie od użycia).
/// 2. Dokończenie przetwarzania po wyjściu z aplikacji (BGContinuedProcessingTask, iOS 26+) —
///    transkrypcja trwa dalej, a iOS pokazuje jej postęp na ekranie blokady / w Dynamic Island.
/// 3. Powiadomienia „Gotowe: …”.
@MainActor
final class BackgroundWork {
    static let shared = BackgroundWork()

    static let refreshID = "com.teldaspl.openplaud.refresh"
    static let processPrefix = "com.teldaspl.openplaud.process"
    static let workID = "com.teldaspl.openplaud.work"

    private var continuedTask: AnyObject?          // BGContinuedProcessingTask (iOS 26+)
    private var expired = false

    // MARK: - Odświeżanie w tle

    /// Prosi iOS o kolejne obudzenie aplikacji (najwcześniej za ~15 min; faktyczny czas wybiera iOS).
    func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Log.add("Odświeżanie w tle niedostępne: \(error.localizedDescription)")
        }
    }

    /// Wywoływane przez iOS w tle (modyfikator .backgroundTask w OpenPlaudApp). Mamy ok. 30 s.
    func handleRefresh() async {
        scheduleRefresh()
        Log.add("Odświeżanie w tle: sprawdzam PLAUD")
        let added = await Processor.shared.syncPlaud(fromBackground: true)
        if added > 0 && AppSettings.shared.autoTranscribe {
            Log.add("Nowe nagrania: \(added) — zgłaszam przetwarzanie w tle")
            scheduleWork()
        }
    }

    // MARK: - Przetwarzanie w tle (BGProcessingTask)

    /// Rejestracja przy starcie aplikacji (wymóg iOS: przed końcem uruchamiania).
    nonisolated static func registerWorkHandler() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: workID, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            Task { @MainActor in BackgroundWork.shared.handleWork(task) }
        }
    }

    /// iOS uruchomi zadanie, gdy uzna, że to dobry moment (zwykle telefon leży, często przy ładowaniu).
    func scheduleWork() {
        let request = BGProcessingTaskRequest(identifier: Self.workID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            Log.add("Przetwarzanie w tle niedostępne: \(error.localizedDescription)")
        }
    }

    private func handleWork(_ task: BGProcessingTask) {
        Log.add("iOS uruchomił przetwarzanie w tle")
        let work = Task { @MainActor in
            await PlaudDirect.shared.syncNow(reason: "przetwarzanie w tle")
            await Processor.shared.syncPlaud(fromBackground: true)
            let done = await Processor.shared.runInBackgroundTask()
            if !done { self.scheduleWork() }
            task.setTaskCompleted(success: done)
        }
        task.expirationHandler = {
            Task { @MainActor in
                Log.add("iOS zakończył czas przetwarzania w tle — dokończę później")
                Processor.shared.backgroundTimeExpired()
                work.cancel()
            }
        }
    }

    // MARK: - Dokończenie przetwarzania po wyjściu z aplikacji

    var isContinuedProcessingAvailable: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    /// Zgłasza zadanie „dokończ w tle” na czas trwania kolejki. Wywoływać, gdy aplikacja jest na pierwszym planie.
    func beginContinuedProcessing(title: String) {
        guard #available(iOS 26.0, *), continuedTask == nil else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        expired = false
        let id = "\(Self.processPrefix).\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: nil) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            Task { @MainActor in BackgroundWork.shared.attach(task) }
        }
        guard registered else {
            Log.add("Nie udało się zarejestrować zadania w tle (\(id))")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: "openPlaud: przetwarzanie",
                                                       subtitle: title)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
            Log.add("Zgłoszono przetwarzanie w tle")
        } catch {
            Log.add("Przetwarzanie w tle niedostępne: \(error.localizedDescription)")
        }
    }

    @available(iOS 26.0, *)
    private func attach(_ task: BGContinuedProcessingTask) {
        continuedTask = task
        task.progress.totalUnitCount = 1000
        task.expirationHandler = {
            Task { @MainActor in
                BackgroundWork.shared.expired = true
                Log.add("iOS przerwał przetwarzanie w tle — dokończę po otwarciu aplikacji")
                Processor.shared.backgroundTimeExpired()
            }
        }
    }

    /// Aktualizacja paska postępu pokazywanego przez iOS.
    func updateContinued(title: String, step: String, progress: Double) {
        guard #available(iOS 26.0, *), let task = continuedTask as? BGContinuedProcessingTask else { return }
        task.progress.completedUnitCount = Int64(max(0, min(1, progress)) * 1000)
        task.updateTitle(title, subtitle: step)
    }

    func endContinuedProcessing(success: Bool) {
        guard #available(iOS 26.0, *), let task = continuedTask as? BGContinuedProcessingTask else {
            continuedTask = nil
            return
        }
        task.progress.completedUnitCount = task.progress.totalUnitCount
        task.setTaskCompleted(success: success && !expired)
        continuedTask = nil
    }

    // MARK: - Powiadomienia

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Powiadomienie o problemie. Ten sam rodzaj problemu (key) najwyżej raz na 3 h, żeby nie zasypywać.
    func notifyProblem(title: String, body: String, key: String? = nil) {
        if let key {
            let stamp = "notify.last.\(key)"
            let last = UserDefaults.standard.double(forKey: stamp)
            if Date().timeIntervalSince1970 - last < 3 * 3600 { return }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: stamp)
        }
        guard UIApplication.shared.applicationState != .active else { return }   // na ekranie widać czerwony pasek
        notify(title: "⚠️ " + title, body: String(body.prefix(200)))
    }

    func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

/// Prosty dziennik zdarzeń (synchronizacja, tło, Bluetooth) — widoczny w Ustawieniach → Dziennik.
/// Pomaga diagnozować problemy bez Xcode.
@MainActor
enum Log {
    private static let key = "log.lines"
    private static let maxLines = 300

    static func add(_ line: String) {
        let stamp = Date().formatted(date: .numeric, time: .standard)
        var lines = UserDefaults.standard.stringArray(forKey: key) ?? []
        lines.append("\(stamp)  \(line)")
        if lines.count > maxLines { lines.removeFirst(lines.count - maxLines) }
        UserDefaults.standard.set(lines, forKey: key)
    }

    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
