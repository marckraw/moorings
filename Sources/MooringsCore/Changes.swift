import Darwin
import Foundation

/// The three changes to the list, each carried through to launchd. The router reads the list itself.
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

  /// One change at a time: the app and several agents may be at it at once, and each would write
  /// back the list without what the others did.
  static func edit(
    _ file: URL = Paths.registry, _ change: (inout Registry) throws -> Void
  ) throws {
    let folder = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // The folder is what is locked: the file itself is another one after every change.
    let lock = open(folder.path, O_RDONLY)
    guard lock >= 0, flock(lock, LOCK_EX) == 0 else {
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    defer { close(lock) }
    var registry = try Registry.load(from: file)
    try change(&registry)
    try registry.save(to: file)
  }
}
