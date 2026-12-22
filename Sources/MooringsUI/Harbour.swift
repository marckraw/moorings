import Foundation
import MooringsCore
import Observation

/// What the window reaches outside itself for: the list on disk, the router and the ports. The
/// tests give it one of their own, so drawing the window touches nothing on the Mac.
public struct HarbourSystem: Sendable {
  public var load: @Sendable () throws -> Registry
  public var save: @Sendable (Registry) throws -> Void
  public var routerIsInstalled: @Sendable () -> Bool
  public var routerIsCurrent: @Sendable () -> Bool
  public var installRouter: @Sendable (Registry) throws -> Void
  public var applyToRouter: @Sendable (Registry) throws -> Void
  public var answers: @Sendable (Tool) -> Bool

  public init(
    load: @escaping @Sendable () throws -> Registry,
    save: @escaping @Sendable (Registry) throws -> Void,
    routerIsInstalled: @escaping @Sendable () -> Bool,
    routerIsCurrent: @escaping @Sendable () -> Bool,
    installRouter: @escaping @Sendable (Registry) throws -> Void,
    applyToRouter: @escaping @Sendable (Registry) throws -> Void,
    answers: @escaping @Sendable (Tool) -> Bool
  ) {
    self.load = load
    self.save = save
    self.routerIsInstalled = routerIsInstalled
    self.routerIsCurrent = routerIsCurrent
    self.installRouter = installRouter
    self.applyToRouter = applyToRouter
    self.answers = answers
  }

  public static func live(router: URL) -> HarbourSystem {
    HarbourSystem(
      load: { try Registry.load() },
      save: { try $0.save() },
      routerIsInstalled: { Router.isInstalled },
      routerIsCurrent: {
        FileManager.default.contentsEqual(atPath: router.path, andPath: Paths.router.path)
      },
      installRouter: { try Router.install(routerProgram: router, tools: $0.tools) },
      applyToRouter: { try Router.apply($0.tools) },
      answers: { Probe.answers(on: $0.port) })
  }
}

/// The state of the window: the tools, which of them answer, and whether the router runs.
@MainActor @Observable
public final class Harbour {
  public private(set) var tools: [Tool] = []
  public private(set) var running: Set<Tool.ID> = []
  /// Unknown until the first look, so the window never opens on a false alarm.
  public private(set) var routerRuns: Bool?
  public private(set) var isBusy = false
  public var problem: String?
  /// Whether someone is looking. An update waits until nobody is.
  public internal(set) var isWindowOpen = false

  private let system: HarbourSystem

  public init(system: HarbourSystem) { self.system = system }

  /// Reads everything again. The list may have been changed by the command line or by hand.
  public func refresh() async {
    let system = system
    let found = await Task.detached {
      let registry = Result { try system.load() }
      let tools = (try? registry.get().tools) ?? []
      return (registry, Set(tools.filter(system.answers).map(\.id)), system.routerIsInstalled())
    }.value
    switch found.0 {
    case .success(let registry): if tools != registry.tools { tools = registry.tools }
    case .failure(let error):
      problem = "The list of tools can't be read. \(error.localizedDescription)"
    }
    running = found.1
    routerRuns = found.2
  }

  /// Answers whether the tool was added, so the form knows if it can close.
  public func add(_ tool: Tool) async -> Bool {
    await change { try $0.add(tool) }
  }

  public func remove(_ tool: Tool) async {
    _ = await change { try $0.remove(tool.name) }
  }

  public func startRouter() async {
    await work { [system] in try system.installRouter(system.load()) }
  }

  /// The running router is a copy of the one inside the app. After an update of the app the copy
  /// is an old one, so it is replaced.
  public func bringRouterUpToDate() async {
    let system = system
    let isOld = await Task.detached { system.routerIsInstalled() && !system.routerIsCurrent() }
      .value
    if isOld { await startRouter() }
  }

  private func change(_ edit: @escaping @Sendable (inout Registry) throws -> Void) async -> Bool {
    await work { [system] in
      var registry = try system.load()
      try edit(&registry)
      try system.save(registry)
      try system.applyToRouter(registry)
    }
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
