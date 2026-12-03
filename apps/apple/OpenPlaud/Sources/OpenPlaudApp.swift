import SwiftData
import SwiftUI
import UIKit

@main
struct OpenPlaudApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var settings = AppSettings.shared
    @StateObject private var processor = Processor.shared

    /// Wspólny magazyn danych — dostępny także, gdy iOS budzi aplikację w tle (bez okna).
    private let container: ModelContainer

    init() {
        do {
            container = try ModelContainer(for: Recording.self)
        } catch {
            fatalError("Nie udało się otworzyć bazy nagrań: \(error)")
        }
        Processor.shared.attach(container.mainContext)
        BackgroundWork.registerWorkHandler()
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(settings)
                .environmentObject(processor)
                .task { await autoSyncLoop() }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                processor.resume()
                Task {
                    await PlaudDirect.shared.syncNow(reason: "otwarcie aplikacji")
                    await processor.syncPlaud()
                    processor.enqueuePendingNew()
                }
            case .background:
                BackgroundWork.shared.scheduleRefresh()
                if processor.queueCount > 0 { BackgroundWork.shared.scheduleWork() }
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(BackgroundWork.refreshID)) {
            await BackgroundWork.shared.handleRefresh()
        }
    }

    /// Gdy aplikacja jest otwarta: sprawdzaj PLAUD co kilka minut (bez ręcznego odświeżania).
    @MainActor
    private func autoSyncLoop() async {
        BackgroundWork.shared.requestNotificationPermission()
        while !Task.isCancelled {
            let minutes = max(1, settings.syncIntervalMinutes)
            try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            if UIApplication.shared.applicationState == .active {
                await PlaudDirect.shared.syncNow(reason: "co \(minutes) min")
                await processor.syncPlaud()
            }
        }
    }
}
