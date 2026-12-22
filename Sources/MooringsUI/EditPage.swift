import AppKit
import MooringsCore
import SwiftUI

/// A tool's name, port and how it is started; its log; and taking it off the list.
struct EditPage: View {
  let harbour: Harbour
  let tool: Tool
  let onDone: () -> Void

  @State private var name: String
  @State private var port: String
  @State private var folder = ""
  @State private var command = ""
  @State private var atLogin = false
  @State private var agent: String?
  @State private var isSuggested = false
  @State private var isAsking = false

  init(harbour: Harbour, tool: Tool, onDone: @escaping () -> Void) {
    self.harbour = harbour
    self.tool = tool
    self.onDone = onDone
    _name = State(initialValue: tool.name)
    _port = State(initialValue: String(tool.port))
    switch tool.start {
    case .command(let command, let folder, let atLogin):
      _command = State(initialValue: command)
      _folder = State(initialValue: (folder as NSString).abbreviatingWithTildeInPath)
      _atLogin = State(initialValue: atLogin)
    case .agent(let label): _agent = State(initialValue: label)
    case nil: break
    }
  }

  private var start: Start? {
    if let agent { return .agent(agent) }
    let command = command.trimmingCharacters(in: .whitespaces)
    let folder = folder.trimmingCharacters(in: .whitespaces)
    guard !command.isEmpty, !folder.isEmpty else { return nil }
    return .command(
      command, folder: (folder as NSString).expandingTildeInPath, atLogin: atLogin)
  }

  var body: some View {
    let entry = Entry(name: name, port: port, start: start)
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          TextField("Name", text: $name)
          TextField("Port", text: $port).frame(width: 64)
        }
        EntryHint(entry: entry)
      }
      Divider()
      if let agent { keptElsewhere(agent) } else { howItStarts }
      Divider()
      if isAsking { removal } else { buttons(entry) }
    }
    .textFieldStyle(.roundedBorder)
    .padding(.horizontal, 14)
    .padding(.bottom, 14)
    .task {
      guard tool.start == nil, let found = await harbour.suggestedStart(for: tool) else { return }
      switch found {
      case .agent(let label): agent = label
      case .command(let command, let folder, _):
        guard self.command.isEmpty, self.folder.isEmpty else { return }
        self.command = command
        self.folder = (folder as NSString).abbreviatingWithTildeInPath
      }
      isSuggested = true
    }
  }

  private var howItStarts: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("How it starts").font(.subheadline).foregroundStyle(.secondary)
      TextField("Command", text: $command, prompt: Text("pnpm dev"))
        .font(.body.monospaced())
      TextField("Folder", text: $folder, prompt: Text("~/Projects/my-tool"))
      Toggle("Start at login", isOn: $atLogin)
        .disabled(start == nil).padding(.top, 2)
      Text(
        isSuggested
          ? "Suggested from what runs there now. Save to start and stop it from here."
          : "With both filled in, it can be started and stopped from here."
      )
      .font(.caption).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func keptElsewhere(_ agent: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("How it starts").font(.subheadline).foregroundStyle(.secondary)
      Text("By a login agent of its own, which stays as it is:").font(.callout)
      Text(agent).font(.caption.monospaced()).textSelection(.enabled)
      if isSuggested {
        Text("Save to start and stop it from here.").font(.caption).foregroundStyle(.secondary)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
  }

  private func buttons(_ entry: Entry) -> some View {
    HStack {
      Button("Remove…") { isAsking = true }
      if case .command = tool.start { Button("Log", action: openLog) }
      Spacer()
      Button("Save") { save(entry) }
        .keyboardShortcut(.defaultAction)
        .disabled(entry.tool == nil || entry.tool == tool || harbour.isBusy)
    }
  }

  private var removal: some View {
    HStack(spacing: 8) {
      Text(willStop ? "Stop it and remove its name?" : "Remove its name? The tool stays.")
        .font(.callout).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      Button("Keep") { isAsking = false }
      Button("Remove", role: .destructive) {
        Task { if await harbour.remove(tool) { onDone() } }
      }
      .disabled(harbour.isBusy)
    }
  }

  private var willStop: Bool {
    if case .command = tool.start { return harbour.canStop(tool) }
    return false
  }

  private func save(_ entry: Entry) {
    guard let new = entry.tool else { return }
    Task { if await harbour.replace(tool, with: new) { onDone() } }
  }

  private func openLog() {
    guard let log = Launcher.logFile(of: tool), FileManager.default.fileExists(atPath: log.path)
    else {
      harbour.problem = "It has no log yet: Moorings hasn't started it so far."
      return
    }
    NSWorkspace.shared.open(
      [log], withApplicationAt: URL(filePath: "/System/Applications/Utilities/Console.app"),
      configuration: NSWorkspace.OpenConfiguration())
  }
}
