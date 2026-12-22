import AppKit
import ServiceManagement
import SwiftUI

/// What is about the app and not about a tool.
struct AppMenu: View {
  let updates: Updates
  @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

  private var version: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
  }

  var body: some View {
    Toggle("Open at login", isOn: $opensAtLogin)
      .onChange(of: opensAtLogin) { _, wanted in
        try? wanted ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
        opensAtLogin = SMAppService.mainApp.status == .enabled
      }
    if updates.isOn { Button("Check for updates…") { updates.check() } }
    Divider()
    Text("Version \(version)\(updates.isOn ? "" : ", built on this Mac")")
    Button("Quit Moorings") { NSApplication.shared.terminate(nil) }
  }
}
