import AppKit
import MooringsCore
import SwiftUI

/// The window under the menu-bar icon.
public struct HarbourView<Menu: View>: View {
  /// What the window shows. It changes in place: a second window would close this one.
  public enum Page: Equatable {
    case list, add
    case edit(Tool)
  }

  @Bindable private var harbour: Harbour
  @State private var page: Page
  private let menu: Menu

  /// `menu` holds what is about the app and not about a tool.
  public init(harbour: Harbour, page: Page = .list, @ViewBuilder menu: () -> Menu) {
    self.harbour = harbour
    self.menu = menu()
    _page = State(initialValue: page)
  }

  public var body: some View {
    VStack(spacing: 0) {
      switch page {
      case .list:
        PageHeader(title: "Moorings") {
          Button("Add a tool", systemImage: "plus") { page = .add }.help("Add a tool")
        }
        if let router = harbour.router, router != .running {
          RouterNotice(harbour: harbour, router: router)
        }
        if harbour.tools.isEmpty { empty } else { list }
      case .add:
        PageHeader(title: "Add a tool", onBack: { page = .list }) {}
        AddPage(harbour: harbour) { page = .list }
      case .edit(let tool):
        PageHeader(title: tool.name, onBack: { page = .list }) {}
        EditPage(harbour: harbour, tool: tool) { page = .list }
      }
      if let problem = harbour.problem { ProblemNotice(text: problem) { harbour.problem = nil } }
      if page == .list { footer }
    }
    .frame(width: 330)
    .task {
      // Only while the window is open: a closed one looks at nothing.
      harbour.isWindowOpen = true
      defer { harbour.isWindowOpen = false }
      while !Task.isCancelled {
        await harbour.refresh()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  private var list: some View {
    VStack(spacing: 1) {
      ForEach(harbour.tools) { tool in
        ToolRow(harbour: harbour, tool: tool) { page = .edit(tool) }
      }
    }
    .padding(6)
  }

  private var empty: some View {
    VStack(spacing: 6) {
      Text("No tools yet").fontWeight(.medium)
      Text("Give a tool on this Mac a name, and open it at name.localhost.")
        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
      Button("See what is running") { page = .add }.padding(.top, 4)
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
    return "\(harbour.tools.count { harbour.condition(of: $0) == .running }) of \(count) running"
  }
}

struct PageHeader<Trailing: View>: View {
  let title: String
  var onBack: (() -> Void)?
  @ViewBuilder let trailing: Trailing

  var body: some View {
    HStack(spacing: 6) {
      if let onBack {
        Button("Back", systemImage: "chevron.left", action: onBack)
          .keyboardShortcut(.cancelAction).help("Back")
      }
      Text(title).font(.headline).lineLimit(1)
      Spacer()
      trailing
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    .padding(.horizontal, 14)
    .padding(.top, 12)
    .padding(.bottom, 8)
  }
}

/// One tool. The row opens it; pointing at it brings up what else can be done.
struct ToolRow: View {
  let harbour: Harbour
  let tool: Tool
  let onEdit: () -> Void

  @Environment(\.openURL) private var openURL
  @State private var isPointedAt = false

  private var condition: Harbour.Condition { harbour.condition(of: tool) }

  private var words: String {
    switch condition {
    case .running: tool.host
    case .off: "Not running"
    case .doing(.starting): "Starting…"
    case .doing(.stopping): "Stopping…"
    }
  }

  var body: some View {
    HStack(spacing: 10) {
      mark.frame(width: 12)
      VStack(alignment: .leading, spacing: 1) {
        Text(tool.name).fontWeight(.medium).lineLimit(1)
        Text(words).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 8)
      if isPointedAt {
        if harbour.canStop(tool) {
          Button("Stop", systemImage: "stop.fill") { Task { await harbour.stop(tool) } }
            .help("Stop")
        } else if harbour.canStart(tool) {
          Button("Start", systemImage: "play.fill") { Task { await harbour.start(tool) } }
            .help("Start")
        }
        Button("Copy the address", systemImage: "doc.on.doc", action: copy)
          .help("Copy the address")
        Button("Change", systemImage: "slider.horizontal.3", action: onEdit)
          .help("Change or remove")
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
    .accessibilityLabel("\(tool.name), \(condition == .running ? "running" : words)")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { openURL(tool.url) }
    .accessibilityAction(named: "Copy the address", copy)
    .accessibilityAction(named: "Change or remove", onEdit)
    .accessibilityActions {
      if harbour.canStop(tool) { Button("Stop") { Task { await harbour.stop(tool) } } }
      if harbour.canStart(tool) { Button("Start") { Task { await harbour.start(tool) } } }
    }
  }

  /// Filled, hollow or turning, so it tells without its colour too.
  @ViewBuilder private var mark: some View {
    switch condition {
    case .doing: ProgressView().controlSize(.mini)
    case .running:
      Image(systemName: "circle.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.green)
    case .off:
      Image(systemName: "circle").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
    }
  }

  private func copy() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(tool.url.absoluteString, forType: .string)
  }
}

struct RouterNotice: View {
  let harbour: Harbour
  let router: Router.State

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(
        router == .untrusted
          ? "One step before the names work: this Mac has to accept their certificates. "
            + "They are made here, and count for names ending in .localhost only."
          : "The names don't work yet: the router isn't running."
      )
      .font(.callout).fixedSize(horizontal: false, vertical: true)
      HStack {
        if router == .untrusted {
          Text("macOS asks for your password.").font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Button(router == .untrusted ? "Continue" : "Start") {
          Task { await harbour.startRouter() }
        }
        .disabled(harbour.isBusy)
      }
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
