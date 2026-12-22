import AppKit
import Foundation
import MooringsCore
import Security
import SwiftUI
import Synchronization
import Testing

@testable import MooringsUI

/// A Mac that exists only in memory: a list, a router that is on or off, and tools that run.
final class PretendMac: Sendable {
  struct State {
    var registry = Registry()
    var router = Router.State.running
    var isRefused = false
    var routerIsOld = false
    var installs = 0
    /// The ports that answer.
    var answering: Set<Int> = []
    /// The names of the tools launchd runs for us.
    var kept: Set<String> = []
    var found: [Found] = []
    /// What was started never answers.
    var startsInVain = false
  }
  let state = Mutex(State())

  init(
    _ tools: [Tool] = [], answering: Set<Int> = [], kept: Set<String> = [], found: [Found] = [],
    router: Router.State = .running
  ) {
    state.withLock {
      $0.registry = Registry(tools: tools)
      $0.answering = answering
      $0.kept = kept
      $0.found = found
      $0.router = router
    }
  }

  private func change(_ edit: (inout State) throws -> Void) throws {
    try state.withLock { try edit(&$0) }
  }

  var system: HarbourSystem {
    HarbourSystem(
      load: { self.state.withLock { $0.registry } },
      look: { tools in
        self.state.withLock { state in
          Look(
            answering: Set(tools.filter { state.answering.contains($0.port) }.map(\.id)),
            kept: state.kept)
        }
      },
      found: { self.state.withLock { $0.found } },
      add: { tool in try self.change { try $0.registry.add(tool) } },
      replace: { name, tool in try self.change { try $0.registry.replace(name, with: tool) } },
      remove: { name in try self.change { try $0.registry.remove(name) } },
      start: { tool in
        try self.change {
          $0.kept.insert(tool.id)
          if !$0.startsInVain { $0.answering.insert(tool.port) }
        }
      },
      stop: { tool in
        try self.change {
          $0.kept.remove(tool.id)
          $0.answering.remove(tool.port)
        }
      },
      router: { self.state.withLock { $0.router } },
      routerIsCurrent: { self.state.withLock { !$0.routerIsOld } },
      installRouter: {
        try self.change {
          if $0.isRefused { throw RouterError.notTrusted(errSecUserCanceled) }
          $0.router = .running
          $0.routerIsOld = false
          $0.installs += 1
        }
      })
  }
}

let command = Start.command("pnpm dev", folder: "/tools/web", atLogin: false)

@MainActor @Suite struct HarbourTests {
  @Test func showsWhichToolsAnswer() async throws {
    let api = try Tool(name: "api", port: 1)
    let web = try Tool(name: "web", port: 2)
    let harbour = Harbour(system: PretendMac([api, web], answering: [2]).system)
    #expect(harbour.router == nil)
    await harbour.refresh()
    #expect(harbour.tools == [api, web])
    #expect(harbour.condition(of: api) == .off && harbour.condition(of: web) == .running)
    #expect(harbour.router == .running)
  }

  @Test func addsChangesAndRemoves() async throws {
    let harbour = Harbour(system: PretendMac().system)
    let tool = try Tool(name: "web", port: 2)
    #expect(await harbour.add(tool))
    #expect(await harbour.add(tool) == false)
    #expect(harbour.problem?.contains("already registered") == true)
    let renamed = try Tool(name: "site", port: 3, start: command)
    #expect(await harbour.replace(tool, with: renamed))
    #expect(harbour.tools == [renamed] && harbour.problem == nil)
    #expect(await harbour.remove(renamed))
    #expect(harbour.tools.isEmpty && harbour.problem == nil)
  }

  @Test(arguments: [Router.State.off, .untrusted])
  func theRouterCanBeStarted(from state: Router.State) async throws {
    let harbour = Harbour(system: PretendMac(router: state).system)
    await harbour.refresh()
    #expect(harbour.router == state)
    await harbour.startRouter()
    #expect(harbour.router == .running && harbour.problem == nil)
  }

  @Test func sayingNoToThePasswordChangesNothing() async throws {
    let mac = PretendMac(router: .untrusted)
    mac.state.withLock { $0.isRefused = true }
    let harbour = Harbour(system: mac.system)
    await harbour.startRouter()
    #expect(harbour.router == .untrusted)
    #expect(harbour.problem?.contains("Nothing was changed") == true)
  }
}

@MainActor @Suite struct FoundTests {
  @Test func offersOnlyWhatHasNoNameYet() async throws {
    let web = Found(port: 2, program: "node", folder: "/tools/web", suggestedName: "web")
    let api = Found(port: 1, program: "bun", folder: "/tools/api", suggestedName: "api")
    let mac = PretendMac([try Tool(name: "web", port: 2)], found: [api, web])
    let harbour = Harbour(system: mac.system)
    #expect(harbour.unnamed == nil)
    await harbour.lookForUnnamed()
    #expect(harbour.unnamed == [api])
    await harbour.add(api)
    #expect(harbour.unnamed == [] && harbour.tools.map(\.name) == ["api", "web"])
  }

  @Test func aTakenNameGetsThePortBehindIt() async throws {
    let found = Found(
      port: 3, program: "node", folder: "/tools/web", suggestedName: "web", suggestedStart: command)
    let harbour = Harbour(
      system: PretendMac([try Tool(name: "web", port: 2)], found: [found]).system)
    await harbour.refresh()
    await harbour.add(found)
    #expect(harbour.tools.last?.name == "web-3" && harbour.tools.last?.start == command)
  }
}

@MainActor @Suite struct StartTests {
  @Test func startsAndStops() async throws {
    let tool = try Tool(name: "web", port: 2, start: command)
    let harbour = Harbour(system: PretendMac([tool]).system)
    await harbour.refresh()
    #expect(harbour.canStart(tool) && !harbour.canStop(tool))
    await harbour.start(tool)
    #expect(harbour.condition(of: tool) == .running)
    #expect(!harbour.canStart(tool) && harbour.canStop(tool))
    await harbour.stop(tool)
    #expect(harbour.condition(of: tool) == .off && harbour.canStart(tool))
  }

  /// Started in a terminal: not ours to stop, and a second one would only fight for the port.
  @Test func whatSomeoneElseStartedIsLeftAlone() async throws {
    let tool = try Tool(name: "web", port: 2, start: command)
    let harbour = Harbour(system: PretendMac([tool], answering: [2]).system)
    await harbour.refresh()
    #expect(!harbour.canStart(tool) && !harbour.canStop(tool))
  }

  @Test func oneThatNeverAnswersIsReported() async throws {
    let tool = try Tool(name: "web", port: 2, start: command)
    let mac = PretendMac([tool])
    mac.state.withLock { $0.startsInVain = true }
    let patient = Harbour(system: mac.system)
    await patient.start(tool)
    #expect(patient.condition(of: tool) == .doing(.starting) && patient.problem == nil)
    let harbour = Harbour(system: mac.system, patience: 0)
    await harbour.start(tool)
    #expect(harbour.condition(of: tool) == .off)
    #expect(harbour.problem?.contains("log") == true)
    #expect(harbour.canStop(tool))
  }
}

@MainActor @Suite struct UpdateTests {
  @Test func anOldRouterIsReplacedAfterTheAppWasUpdated() async throws {
    let mac = PretendMac()
    let harbour = Harbour(system: mac.system)
    await harbour.bringRouterUpToDate()
    #expect(mac.state.withLock { $0.installs } == 0)
    mac.state.withLock { $0.routerIsOld = true }
    await harbour.bringRouterUpToDate()
    #expect(mac.state.withLock { $0.installs } == 1)
  }

  /// Nor is one that would bring up the password dialog out of nowhere.
  @Test(arguments: [Router.State.off, .untrusted])
  func aRouterNobodyStartedIsLeftAlone(state: Router.State) async throws {
    let mac = PretendMac(router: state)
    mac.state.withLock { $0.routerIsOld = true }
    await Harbour(system: mac.system).bringRouterUpToDate()
    #expect(mac.state.withLock { $0.installs } == 0)
  }
}

/// The window's own path to the real router and launchd, with names and an agent of its own that
/// it takes away again.
/// `MOORINGS_LIVE=<a port that answers http> swift test --filter Live`
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MOORINGS_LIVE"] != nil))
struct Live {
  @Test func aNameWorksFromAddingToRemoving() async throws {
    let port = try #require(Int(ProcessInfo.processInfo.environment["MOORINGS_LIVE"]!))
    let harbour = Harbour(system: .live(router: URL(filePath: "/dev/null")))
    await harbour.refresh()
    try #require(harbour.router == .running)
    let before = harbour.tools
    let tool = try Tool(name: "moorings-check", port: port)
    #expect(await harbour.add(tool), "\(harbour.problem ?? "")")
    #expect(harbour.condition(of: tool) == .running)
    let (_, answer) = try await URLSession.shared.data(from: tool.url)
    #expect((answer as? HTTPURLResponse)?.statusCode == 200)
    await harbour.remove(tool)
    #expect(harbour.tools == before && harbour.problem == nil)
  }

  /// A tool Moorings starts itself, changed while it runs: it goes on as it is described now.
  @Test func aRunningToolFollowsItsChanges() async throws {
    let folder = FileManager.default.temporaryDirectory.path
    func tool(_ port: Int, atLogin: Bool) throws -> Tool {
      try Tool(
        name: "moorings-check-start", port: port,
        start: .command(
          "python3 -I -m http.server \(port) --bind 127.0.0.1", folder: folder, atLogin: atLogin))
    }
    let harbour = Harbour(system: .live(router: URL(filePath: "/dev/null")))
    let first = try tool(5993, atLogin: false)
    #expect(await harbour.add(first), "\(harbour.problem ?? "")")
    await harbour.start(first)
    try await wait(for: .running, first, in: harbour)
    let second = try tool(5992, atLogin: true)
    #expect(await harbour.replace(first, with: second), "\(harbour.problem ?? "")")
    try await wait(for: .running, second, in: harbour)
    #expect(!Probe.answers(on: 5993))
    let label = try #require(Launcher.label(of: second))
    let agent = Paths.loginAgents.appending(path: "\(label).plist").path
    #expect(FileManager.default.fileExists(atPath: agent))
    #expect(await harbour.remove(second), "\(harbour.problem ?? "")")
    #expect(!Probe.answers(on: 5992) && !FileManager.default.fileExists(atPath: agent))
    #expect(Launcher.agents()[label] == nil)
    if let log = Launcher.logFile(of: second) { try? FileManager.default.removeItem(at: log) }
  }

  private func wait(
    for goal: Harbour.Condition, _ tool: Tool, in harbour: Harbour
  ) async throws {
    for _ in 0..<75 where harbour.condition(of: tool) != goal {
      try await Task.sleep(for: .milliseconds(200))
      await harbour.refresh()
    }
    #expect(harbour.condition(of: tool) == goal, "\(harbour.problem ?? "")")
  }

  /// A tool that has a login agent already: found with it, stopped and started through it, and
  /// the agent is still there after the name is gone.
  @Test func anAgentOfItsOwnIsUsedAndLeftInPlace() async throws {
    let label = "dev.mrck.moorings-check"
    let domain = "gui/\(getuid())"
    let folder = FileManager.default.temporaryDirectory.appending(path: "moorings-check-agent")
    let agent = Paths.loginAgents.appending(path: "\(label).plist")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let plist: [String: Any] = [
      "Label": label, "WorkingDirectory": folder.path, "RunAtLoad": true,
      "ProgramArguments": [
        "/usr/bin/python3", "-I", "-m", "http.server", "5994", "--bind", "127.0.0.1",
      ],
    ]
    try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
      .write(to: agent)
    defer {
      _ = try? Process.run(
        URL(filePath: "/bin/launchctl"), arguments: ["bootout", "\(domain)/\(label)"]
      )
      .waitUntilExit()
      try? FileManager.default.removeItem(at: agent)
      try? FileManager.default.removeItem(at: folder)
    }
    try Process.run(
      URL(filePath: "/bin/launchctl"), arguments: ["bootstrap", domain, agent.path]
    ).waitUntilExit()

    let harbour = Harbour(system: .live(router: URL(filePath: "/dev/null")))
    await harbour.refresh()
    var found: Found?
    for _ in 0..<40 where found == nil {
      try await Task.sleep(for: .milliseconds(200))
      await harbour.lookForUnnamed()
      found = harbour.unnamed?.first { $0.port == 5994 }
    }
    let seen = try #require(found)
    #expect(seen.suggestedName == "moorings-check-agent" && seen.suggestedStart == .agent(label))
    await harbour.add(seen)
    let tool = try #require(harbour.tools.first { $0.port == 5994 })
    #expect(harbour.canStop(tool))
    for isStopping in [true, false] {
      if isStopping { await harbour.stop(tool) } else { await harbour.start(tool) }
      try await wait(for: isStopping ? .off : .running, tool, in: harbour)
    }
    await harbour.remove(tool)
    #expect(harbour.problem == nil && FileManager.default.fileExists(atPath: agent.path))
    #expect(Launcher.agents()[label] ?? 0 > 0)
  }
}

/// Draws the window's states to PNG files, to look at:
/// `MOORINGS_PICTURES=/some/folder swift test --filter Pictures`
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MOORINGS_PICTURES"] != nil))
struct Pictures {
  static func tools() throws -> [Tool] {
    try [
      Tool(name: "budget", port: 5183, start: .agent("com.example.budget")),
      Tool(name: "notes", port: 5184),
      Tool(
        name: "photo-sorter", port: 8400,
        start: .command(
          "pnpm dev", folder: NSHomeDirectory() + "/Projects/photo-sorter", atLogin: true)),
      Tool(name: "reader", port: 4128),
    ]
  }

  static let found = [
    Found(port: 3000, program: "node", folder: "/tools/atlas/web", suggestedName: "atlas-web"),
    Found(port: 8000, program: "python3.14", folder: "/tools/recipes", suggestedName: "recipes"),
  ]

  @Test(
    arguments: [
      "list", "starting", "problem", "add", "add-nothing", "edit", "edit-agent", "edit-plain",
      "router-off", "untrusted", "empty",
    ], [false, true])
  func draw(state: String, dark: Bool) async throws {
    let tools = try Self.tools()
    let mac = PretendMac(
      state == "empty" ? [] : tools, answering: [5183, 5184, 4128], kept: ["budget"],
      found: state == "add-nothing" ? [] : Self.found,
      router: state == "router-off" ? .off : state == "untrusted" ? .untrusted : .running)
    mac.state.withLock { $0.startsInVain = true }
    let harbour = Harbour(system: mac.system)
    await harbour.refresh()
    if state == "starting" { await harbour.start(tools[2]) }
    if state == "problem" {
      harbour.problem =
        "photo-sorter was started, but nothing answers on its port yet. Its log may say why."
    }
    if state.hasPrefix("add") { await harbour.lookForUnnamed() }
    let page: HarbourView<EmptyView>.Page =
      switch state {
      case "add", "add-nothing": .add
      case "edit": .edit(tools[2])
      case "edit-agent": .edit(tools[0])
      case "edit-plain": .edit(tools[1])
      default: .list
      }
    let view = NSHostingView(
      rootView: HarbourView(harbour: harbour, page: page) {}
        .background(Color(nsColor: .windowBackgroundColor)))
    let window = NSWindow(
      contentRect: .init(origin: .zero, size: view.fittingSize), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = view
    view.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(150))
    let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: picture)
    let folder = URL(filePath: ProcessInfo.processInfo.environment["MOORINGS_PICTURES"]!)
    try picture.representation(using: .png, properties: [:])?
      .write(to: folder.appending(path: "\(state)-\(dark ? "dark" : "light").png"))
  }
}
