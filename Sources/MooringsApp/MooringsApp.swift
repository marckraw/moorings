import AppKit
import MooringsUI
import SwiftUI

@main
struct MooringsApp: App {
  @State private var harbour = Harbour(
    system: .live(
      router: Bundle.main.bundleURL.appending(path: "Contents/Helpers/moorings-router")))

  var body: some Scene {
    MenuBarExtra("Moorings", systemImage: "sailboat") {
      HarbourView(harbour: harbour)
    }
    .menuBarExtraStyle(.window)
  }
}
