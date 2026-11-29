import SwiftData
import SwiftUI

@main
struct OpenPlaudApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var processor = Processor.shared

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(settings)
                .environmentObject(processor)
        }
        .modelContainer(for: Recording.self)
    }
}
