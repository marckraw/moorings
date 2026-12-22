import AppKit
import Foundation
import MooringsCore
import SwiftUI
import Synchronization
import Testing

@testable import MooringsUI

/// A Mac that exists only in memory: a list, a router that is on or off, and ports that answer.
final class PretendMac: Sendable {
  struct State {
    var registry = Registry()
    var routerRuns = true
    var routerFails = false
    var routerIsOld = false
    var installs = 0
    var applied: [[String]] = []
  }
  let state = Mutex(State())
  let answering: Set<Int>

  init(_ tools: [(String, Int)] = [], answering: Set<Int> = [], routerRuns: Bool = true) throws {
    self.answering = answering
    let made = try tools.map { try Tool(name: $0.0, port: $0.1) }
    state.withLock {
      $0.registry = Registry(tools: made)
      $0.routerRuns = routerRuns
    }
  }

  var system: HarbourSystem {
    HarbourSystem(
      load: { self.state.withLock { $0.registry } },
      save: { registry in self.state.withLock { $0.registry = registry } },
      routerIsInstalled: { self.state.withLock { $0.routerRuns } },
      routerIsCurrent: { self.state.withLock { !$0.routerIsOld } },
      installRouter: { _ in
        self.state.withLock {
          $0.routerRuns = true
          $0.routerIsOld = false
          $0.installs += 1
        }
      },
      applyToRouter: { registry in
        try self.state.withLock {
          if $0.routerFails { throw RouterError.missing(program: "caddy") }
          $0.applied.append(registry.tools.map(\.name))
        }
      },
      answers: { self.answering.contains($0.port) })
  }
}

@MainActor @Suite struct HarbourTests {
  @Test func showsWhichToolsAnswer() async throws {
    let mac = try PretendMac([("api", 1), ("web", 2)], answering: [2])
    let harbour = Harbour(system: mac.system)
    #expect(harbour.routerRuns == nil)
    await harbour.refresh()
    #expect(harbour.tools.map(\.name) == ["api", "web"])
    #expect(harbour.running == ["web"])
    #expect(harbour.routerRuns == true)
  }

  @Test func addingAndRemovingReachesTheRouter() async throws {
    let mac = try PretendMac()
    let harbour = Harbour(system: mac.system)
    let tool = try Tool(name: "web", port: 2)
    #expect(await harbour.add(tool))
    #expect(await harbour.add(tool) == false)
    #expect(harbour.problem?.contains("already registered") == true)
    await harbour.remove(tool)
    #expect(harbour.tools.isEmpty && harbour.problem == nil)
    #expect(mac.state.withLock { $0.applied } == [["web"], []])
  }

  @Test func aRouterThatFailsSaysWhy() async throws {
    let mac = try PretendMac()
    mac.state.withLock { $0.routerFails = true }
    let harbour = Harbour(system: mac.system)
    #expect(try await harbour.add(Tool(name: "web", port: 2)) == false)
    #expect(harbour.problem?.contains("brew install caddy") == true)
  }

  @Test func theRouterCanBeStarted() async throws {
    let harbour = Harbour(system: try PretendMac(routerRuns: false).system)
    await harbour.refresh()
    #expect(harbour.routerRuns == false)
    await harbour.startRouter()
    #expect(harbour.routerRuns == true)
  }
}

@MainActor @Suite struct UpdateTests {
  @Test func anOldRouterIsReplacedAfterTheAppWasUpdated() async throws {
    let mac = try PretendMac()
    let harbour = Harbour(system: mac.system)
    await harbour.bringRouterUpToDate()
    #expect(mac.state.withLock { $0.installs } == 0)
    mac.state.withLock { $0.routerIsOld = true }
    await harbour.bringRouterUpToDate()
    #expect(mac.state.withLock { $0.installs } == 1)
  }

  @Test func aRouterNobodyStartedIsLeftAlone() async throws {
    let mac = try PretendMac(routerRuns: false)
    mac.state.withLock { $0.routerIsOld = true }
    await Harbour(system: mac.system).bringRouterUpToDate()
    #expect(mac.state.withLock { $0.installs } == 0)
  }
}

/// The window's own path to the real router: registers a name, opens it, and takes it away again.
/// `MOORINGS_LIVE=<a port that answers http> swift test --filter Live`
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MOORINGS_LIVE"] != nil))
struct Live {
  @Test func aNameWorksFromAddingToRemoving() async throws {
    let port = try #require(Int(ProcessInfo.processInfo.environment["MOORINGS_LIVE"]!))
    let harbour = Harbour(system: .live(router: URL(filePath: "/dev/null")))
    await harbour.refresh()
    try #require(harbour.routerRuns == true)
    let before = harbour.tools
    let tool = try Tool(name: "moorings-check", port: port)
    #expect(await harbour.add(tool), "\(harbour.problem ?? "")")
    #expect(harbour.running.contains(tool.id))
    let (_, answer) = try await URLSession.shared.data(from: tool.url)
    #expect((answer as? HTTPURLResponse)?.statusCode == 200)
    await harbour.remove(tool)
    #expect(harbour.tools == before && harbour.problem == nil)
  }
}

/// Draws the window's states to PNG files, to look at:
/// `MOORINGS_PICTURES=/some/folder swift test --filter Pictures`
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MOORINGS_PICTURES"] != nil))
struct Pictures {
  static let tools = [("budget", 5183), ("notes", 5184), ("photo-sorter", 8400), ("reader", 4128)]

  @Test(arguments: ["list", "adding", "removing", "router-off", "empty"], [false, true])
  func draw(state: String, dark: Bool) async throws {
    let mac = try PretendMac(
      state == "empty" ? [] : Self.tools, answering: [5183, 5184, 4128],
      routerRuns: state != "router-off")
    let harbour = Harbour(system: mac.system)
    await harbour.refresh()
    let view = NSHostingView(
      rootView: HarbourView(
        harbour: harbour, isAdding: state == "adding",
        removing: state == "removing" ? "notes" : nil, menu: {}
        )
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
