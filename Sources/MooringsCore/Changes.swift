import Foundation

/// The three changes to the list, each carried through to launchd and the router.
public enum Changes {
  public static func add(_ tool: Tool) throws {
    try edit { try $0.add(tool) }
    try Launcher.change(from: nil, to: tool)
  }

  public static func replace(_ name: String, with tool: Tool) throws {
    let old = try Registry.load().tool(named: name)
    try edit { try $0.replace(name, with: tool) }
    try Launcher.change(from: old, to: tool)
  }

  /// A tool that Moorings runs is stopped. One with an agent of its own only loses its name.
  public static func remove(_ name: String) throws {
    let old = try Registry.load().tool(named: name)
    try edit { try $0.remove(name) }
    try Launcher.change(from: old, to: nil)
  }

  private static func edit(_ change: (inout Registry) throws -> Void) throws {
    let old = try Registry.load()
    var new = old
    try change(&new)
    try new.save()
    let addresses = { (registry: Registry) in registry.tools.map { [$0.name, String($0.port)] } }
    if addresses(old) != addresses(new) { try Router.apply(new.tools) }
  }
}
