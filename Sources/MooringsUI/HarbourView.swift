import AppKit
import MooringsCore
import SwiftUI

/// The window under the menu-bar icon.
public struct HarbourView<Menu: View>: View {
  @Bindable private var harbour: Harbour
  private let menu: Menu
  @State private var isAdding: Bool
  /// The tool whose row asks whether to remove it: one at a time.
  @State private var removing: Tool.ID?

  /// `menu` holds what is about the app and not about a tool.
  public init(
    harbour: Harbour, isAdding: Bool = false, removing: Tool.ID? = nil,
    @ViewBuilder menu: () -> Menu
  ) {
    self.harbour = harbour
    self.menu = menu()
    _isAdding = State(initialValue: isAdding)
    _removing = State(initialValue: removing)
  }

  public var body: some View {
    VStack(spacing: 0) {
      header
      if harbour.routerRuns == false { RouterNotice(harbour: harbour) }
      if isAdding {
        AddToolForm(harbour: harbour) { isAdding = false }
        Divider().padding(.horizontal, 14)
      }
      if harbour.tools.isEmpty { empty } else { list }
      if let problem = harbour.problem { ProblemNotice(text: problem) { harbour.problem = nil } }
      footer
    }
    .frame(width: 320)
    .task {
      // Only while the window is open: a closed one looks at nothing.
      harbour.isWindowOpen = true
      defer { harbour.isWindowOpen = false }
      while !Task.isCancelled {
        await harbour.refresh()
        try? await Task.sleep(for: .seconds(3))
      }
    }
  }

  private var header: some View {
    HStack {
      Text("Moorings").font(.headline)
      Spacer()
      Button(isAdding ? "Close" : "Add a tool", systemImage: isAdding ? "xmark" : "plus") {
        isAdding.toggle()
      }
      .labelStyle(.iconOnly)
      .buttonStyle(.borderless)
      .help(isAdding ? "Close" : "Add a tool")
    }
    .padding(.horizontal, 14)
    .padding(.top, 12)
    .padding(.bottom, 8)
  }

  private var list: some View {
    VStack(spacing: 1) {
      ForEach(harbour.tools) { tool in
        if removing == tool.id {
          RemoveRow(tool: tool) {
            removing = nil
          } onRemove: {
            removing = nil
            Task { await harbour.remove(tool) }
          }
        } else {
          ToolRow(tool: tool, isRunning: harbour.running.contains(tool.id)) { removing = tool.id }
        }
      }
    }
    .padding(6)
  }

  private var empty: some View {
    VStack(spacing: 6) {
      Text("No tools yet").fontWeight(.medium)
      Text("Give a tool on this Mac a name, and open it at name.localhost.")
        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
      if !isAdding { Button("Add a tool") { isAdding = true }.padding(.top, 4) }
    }
    .padding(.horizontal, 28)
    .padding(.vertical, 22)
  }

  private var footer: some View {
    VStack(spacing: 0) {
      Divider()
      HStack {
        if harbour.isBusy { ProgressView().controlSize(.mini) }
        Text(summary).font(.caption).foregroundStyle(.secondary)
        Spacer()
        SwiftUI.Menu {
          menu
        } label: {
          Label("More", systemImage: "ellipsis.circle")
        }
        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
    }
  }

  private var summary: String {
    let count = harbour.tools.count
    guard count > 0 else { return "" }
    return "\(harbour.running.count) of \(count) running"
  }
}

/// One tool. The row opens it; pointing at it brings up copying its address and forgetting it.
struct ToolRow: View {
  let tool: Tool
  let isRunning: Bool
  let onRemove: () -> Void

  @Environment(\.openURL) private var openURL
  @State private var isPointedAt = false

  var body: some View {
    HStack(spacing: 10) {
      // Filled or hollow, so it tells without its colour too.
      Image(systemName: isRunning ? "circle.fill" : "circle")
        .font(.system(size: 8, weight: .bold))
        .foregroundStyle(isRunning ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
      VStack(alignment: .leading, spacing: 1) {
        Text(tool.name).fontWeight(.medium).lineLimit(1)
        Text(isRunning ? tool.host : "Not running")
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 8)
      if isPointedAt {
        Button("Copy the address", systemImage: "doc.on.doc", action: copy)
          .help("Copy the address")
        Button("Remove", systemImage: "trash", action: onRemove)
          .help("Remove from the list")
      } else {
        Text(String(tool.port)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    .padding(.horizontal, 8)
    .padding(.vertical, 7)
    .background(
      isPointedAt ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7)
    )
    .contentShape(.rect)
    .onHover { isPointedAt = $0 }
    .onTapGesture { openURL(tool.url) }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("\(tool.name), \(isRunning ? "running" : "not running")")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { openURL(tool.url) }
    .accessibilityAction(named: "Copy the address", copy)
    .accessibilityAction(named: "Remove", onRemove)
  }

  private func copy() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(tool.url.absoluteString, forType: .string)
  }
}

/// Asks in the row itself: a dialog would take the menu bar's window away with it.
struct RemoveRow: View {
  let tool: Tool
  let onKeep: () -> Void
  let onRemove: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        Text("Remove \(tool.name)?").fontWeight(.medium).lineLimit(1)
        Text("Only its name goes.").font(.caption).foregroundStyle(.secondary)
      }
      Spacer(minLength: 8)
      Button("Keep", action: onKeep).keyboardShortcut(.cancelAction)
      Button("Remove", role: .destructive, action: onRemove)
    }
    .controlSize(.small)
    .padding(.horizontal, 8)
    .padding(.vertical, 7)
    .background(.quaternary, in: .rect(cornerRadius: 7))
  }
}

/// Name and port, with the address they make shown while typing.
struct AddToolForm: View {
  let harbour: Harbour
  let onDone: () -> Void

  @State private var name = ""
  @State private var port = ""
  @FocusState private var nameIsFocused: Bool

  private var entry: Result<Tool, any Error>? {
    guard !name.isEmpty, let number = Int(port) else { return nil }
    return Result { try Tool(name: name, port: number) }
  }

  private var hint: (text: String, isProblem: Bool) {
    switch entry {
    case .success(let tool): (tool.host, false)
    case .failure(let error): (error.localizedDescription, true)
    case nil: ("The name goes in front of .localhost", false)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        TextField("Name", text: $name, prompt: Text("my-tool")).focused($nameIsFocused)
        TextField("Port", text: $port, prompt: Text("5183")).frame(width: 64)
        Button("Add", action: add)
          .keyboardShortcut(.defaultAction)
          .disabled((try? entry?.get()) == nil || harbour.isBusy)
      }
      .textFieldStyle(.roundedBorder)
      .labelsHidden()
      Text(hint.text)
        .font(.caption)
        .foregroundStyle(hint.isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 14)
    .padding(.bottom, 12)
    .onSubmit(add)
    .onAppear { nameIsFocused = true }
  }

  private func add() {
    guard let tool = try? entry?.get() else { return }
    Task { if await harbour.add(tool) { onDone() } }
  }
}

struct RouterNotice: View {
  let harbour: Harbour

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "powerplug").foregroundStyle(.orange)
      Text("The names don't work yet: the router isn't running.")
        .font(.callout).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      Button("Start") { Task { await harbour.startRouter() } }.disabled(harbour.isBusy)
    }
    .padding(10)
    .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
    .padding(.horizontal, 10)
    .padding(.bottom, 8)
  }
}

struct ProblemNotice: View {
  let text: String
  let onClose: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Text(text).font(.callout).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      Button("Close", systemImage: "xmark", action: onClose)
        .labelStyle(.iconOnly).buttonStyle(.borderless)
    }
    .padding(10)
    .background(.red.opacity(0.1), in: .rect(cornerRadius: 8))
    .padding(.horizontal, 10)
    .padding(.bottom, 10)
  }
}
