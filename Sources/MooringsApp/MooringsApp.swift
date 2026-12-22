import MooringsUI
import SwiftUI

@main
struct MooringsApp: App {
  @State private var harbour: Harbour
  private let updates: Updates

  init() {
    let harbour = Harbour(
      system: .live(
        router: Bundle.main.bundleURL.appending(path: "Contents/Helpers/moorings-router")))
    _harbour = State(initialValue: harbour)
    updates = Updates(waitsWhile: { harbour.isWindowOpen })
    Task { await harbour.bringRouterUpToDate() }
  }

  var body: some Scene {
    MenuBarExtra("Moorings", systemImage: "sailboat") {
      HarbourView(harbour: harbour) { AppMenu(updates: updates, harbour: harbour) }
    }
    .menuBarExtraStyle(.window)
  }
}
