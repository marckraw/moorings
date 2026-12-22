import AppKit
import MooringsCore
import MooringsUI
import ServiceManagement
import SwiftUI

/// What is about the app and not about a tool.
struct AppMenu: View {
  let updates: Updates
  let harbour: Harbour
  private let links = Links(app: Bundle.main.bundleURL)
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
    LinkToggle(
      title: "“moorings” command in Terminal", harbour: harbour, isOn: { links.hasCommand },
      change: { try $0 ? links.addCommand() : links.removeCommand() })
    LinkToggle(
      title: "Skill for coding agents", harbour: harbour, isOn: { links.hasSkill },
      change: { try $0 ? links.addSkill() : links.removeSkill() })
    Divider()
    if updates.isOn { Button("Check for updates…") { updates.check() } }
    Text("Version \(version)\(updates.isOn ? "" : ", built on this Mac")")
    Button("Quit Moorings") { NSApplication.shared.terminate(nil) }
  }
}

/// Shows whether a link is there, also when the command line made it. What goes wrong is said in
/// the window.
private struct LinkToggle: View {
  let title: String
  let harbour: Harbour
  let isOn: @Sendable () -> Bool
  let change: @Sendable (Bool) throws -> Void
  @State private var shown: Bool?

  var body: some View {
    Toggle(title, isOn: Binding(get: { shown ?? isOn() }, set: set))
      .onAppear { shown = isOn() }
  }

  private func set(_ wanted: Bool) {
    shown = wanted
    Task {
      do { try await Task.detached { try change(wanted) }.value } catch {
        harbour.problem = error.localizedDescription
      }
      shown = isOn()
    }
  }
}
