import Foundation
import MooringsCore
import Observation

/// What is going on with the tools at one moment.
public struct Look: Equatable, Sendable {
  /// Those that answer on their port.
  public var answering: Set<Tool.ID>
  /// Those launchd runs for us, which can therefore be stopped.
  public var kept: Set<Tool.ID>

  public init(answering: Set<Tool.ID> = [], kept: Set<Tool.ID> = []) {
    self.answering = answering
    self.kept = kept
  }
}

/// What the window reaches outside itself for: the list on disk, launchd, the router and the
/// ports. The tests give it one of their own, so drawing the window touches nothing on the Mac.
public struct HarbourSystem: Sendable {
  public var load: @Sendable () throws -> Registry
  public var look: @Sendable ([Tool]) -> Look
  public var found: @Sendable () -> [Found]
  public var add: @Sendable (Tool) throws -> Void
  public var replace: @Sendable (Tool.ID, Tool) throws -> Void
  public var remove: @Sendable (Tool.ID) throws -> Void
  public var start: @Sendable (Tool) throws -> Void
  public var stop: @Sendable (Tool) throws -> Void
  public var routerIsInstalled: @Sendable () -> Bool
  public var routerIsCurrent: @Sendable () -> Bool
  public var installRouter: @Sendable () throws -> Void

  public static func live(router: URL) -> HarbourSystem {
    HarbourSystem(
      load: { try Registry.load() },
      look: { tools in
        let agents = Launcher.agents()
        return Look(
          answering: Set(tools.filter { Probe.answers(on: $0.port) }.map(\.id)),
          kept: Set(
            tools.filter { tool in
              Launcher.label(of: tool).flatMap { agents[$0] }.map { $0 > 0 } ?? false
            }.map(\.id)))
      },
      found: { Discovery.running() },
      add: { try Changes.add($0) },
      replace: { try Changes.replace($0, with: $1) },
      remove: { try Changes.remove($0) },
      start: { try Launcher.start($0) },
      stop: { try Launcher.stop($0) },
      routerIsInstalled: { Router.isInstalled },
      routerIsCurrent: {
        FileManager.default.contentsEqual(atPath: router.path, andPath: Paths.router.path)
      },
      installRouter: { try Router.install(routerProgram: router, tools: Registry.load().tools) })
  }
}

/// The state of the window: the tools and what they are doing, and whether the router runs.
@MainActor @Observable
public final class Harbour {
  public enum Doing: Equatable, Sendable { case starting, stopping }
  public enum Condition: Equatable, Sendable {
    case running, off
    case doing(Doing)
  }

  public private(set) var tools: [Tool] = []
  /// What runs on this Mac and has no name yet. Unknown until someone looked.
  public private(set) var unnamed: [Found]?
  /// Unknown until the first look, so the window never opens on a false alarm.
  public private(set) var routerRuns: Bool?
  public private(set) var isBusy = false
  public var problem: String?
  /// Whether someone is looking. An update waits until nobody is.
  public internal(set) var isWindowOpen = false

  private var seen = Look()
  private var doing: [Tool.ID: (what: Doing, until: Date)] = [:]
  private let system: HarbourSystem
  /// How long a tool gets to answer after it was started. A cold build takes a while.
  private let patience: TimeInterval

  public init(system: HarbourSystem, patience: TimeInterval = 60) {
    self.system = system
    self.patience = patience
  }

  public func condition(of tool: Tool) -> Condition {
    if let doing = doing[tool.id] { return .doing(doing.what) }
    return seen.answering.contains(tool.id) ? .running : .off
  }

  public func canStop(_ tool: Tool) -> Bool { seen.kept.contains(tool.id) }

  /// A tool that is up already can't be started again, even when someone else started it.
  public func canStart(_ tool: Tool) -> Bool {
    tool.start != nil && !seen.kept.contains(tool.id) && !seen.answering.contains(tool.id)
  }

  /// Reads everything again. The list may have been changed by the command line or by hand.
  public func refresh() async {
    let system = system
    let (registry, look, routerRuns) = await Task.detached {
      let registry = Result { try system.load() }
      let look = system.look((try? registry.get().tools) ?? [])
      return (registry, look, system.routerIsInstalled())
    }.value
    switch registry {
    case .success(let registry): if tools != registry.tools { tools = registry.tools }
    case .failure(let error):
      problem = "The list of tools can't be read. \(error.localizedDescription)"
    }
    if seen != look { seen = look }
    if self.routerRuns != routerRuns { self.routerRuns = routerRuns }
    settle()
  }

  /// Ends the waits that are over: the tool answers, or it had its time.
  private func settle() {
    for (id, wait) in doing {
      let isDone =
        switch wait.what {
        case .starting: seen.answering.contains(id)
        case .stopping: !seen.answering.contains(id) && !seen.kept.contains(id)
        }
      if isDone {
        doing[id] = nil
      } else if wait.until < .now {
        doing[id] = nil
        problem =
          wait.what == .starting
          ? "\(id) was started, but nothing answers on its port yet. Its log may say why."
          : "\(id) was asked to stop and still answers."
      }
    }
  }

  public func lookForUnnamed() async {
    let system = system
    let (found, names) = await Task.detached {
      (system.found(), (try? system.load().tools) ?? [])
    }.value
    let named = Set(names.map(\.port))
    let new = found.filter { !named.contains($0.port) }
    if unnamed != new { unnamed = new }
  }

  /// How the tool on this port seems to be started, going by what runs there now.
  public func suggestedStart(for tool: Tool) async -> Start? {
    let system = system
    return await Task.detached { system.found().first { $0.port == tool.port }?.suggestedStart }
      .value
  }

  /// Gives something that runs its suggested name, or that and its port when the name is taken.
  public func add(_ found: Found) async {
    let isTaken = tools.contains { $0.name == found.suggestedName }
    let name = isTaken ? "\(found.suggestedName)-\(found.port)" : found.suggestedName
    do {
      let tool = try Tool(name: name, port: found.port, start: found.suggestedStart)
      if await add(tool) { await lookForUnnamed() }
    } catch {
      problem = error.localizedDescription
    }
  }

  /// Answers whether it worked, so a form knows if it can close.
  @discardableResult
  public func add(_ tool: Tool) async -> Bool {
    await work { [system] in try system.add(tool) }
  }

  public func replace(_ old: Tool, with tool: Tool) async -> Bool {
    await work { [system] in try system.replace(old.id, tool) }
  }

  @discardableResult
  public func remove(_ tool: Tool) async -> Bool {
    await work { [system] in try system.remove(tool.id) }
  }

  public func start(_ tool: Tool) async {
    doing[tool.id] = (.starting, .now + patience)
    if await !work({ [system] in try system.start(tool) }) { doing[tool.id] = nil }
  }

  public func stop(_ tool: Tool) async {
    doing[tool.id] = (.stopping, .now + 30)
    if await !work({ [system] in try system.stop(tool) }) { doing[tool.id] = nil }
  }

  public func startRouter() async {
    await work { [system] in try system.installRouter() }
  }

  /// The running router is a copy of the one inside the app. After an update of the app the copy
  /// is an old one, so it is replaced.
  public func bringRouterUpToDate() async {
    let system = system
    let isOld = await Task.detached { system.routerIsInstalled() && !system.routerIsCurrent() }
      .value
    if isOld { await startRouter() }
  }

  @discardableResult
  private func work(_ job: @escaping @Sendable () throws -> Void) async -> Bool {
    isBusy = true
    problem = nil
    defer { isBusy = false }
    do {
      try await Task.detached(operation: job).value
      await refresh()
      return true
    } catch {
      await refresh()
      problem = error.localizedDescription
      return false
    }
  }
}
