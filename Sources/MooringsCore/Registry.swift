import Foundation

/// The tools that have a name, kept in one JSON file a person can read and edit.
public struct Registry: Codable, Equatable, Sendable {
  public private(set) var tools: [Tool]

  public init(tools: [Tool] = []) { self.tools = tools }

  public mutating func add(_ tool: Tool) throws {
    guard !tools.contains(where: { $0.name == tool.name }) else {
      throw RegistryError.nameTaken(tool.name)
    }
    tools.append(tool)
    tools.sort { $0.name < $1.name }
  }

  public func tool(named name: String) throws -> Tool {
    guard let tool = tools.first(where: { $0.name == name }) else {
      throw RegistryError.unknown(name)
    }
    return tool
  }

  /// Puts a tool in the place of the one called `name`, which may give it another name.
  public mutating func replace(_ name: String, with tool: Tool) throws {
    var changed = self
    try changed.remove(name)
    try changed.add(tool)
    self = changed
  }

  public mutating func remove(_ name: String) throws {
    guard let index = tools.firstIndex(where: { $0.name == name }) else {
      throw RegistryError.unknown(name)
    }
    tools.remove(at: index)
  }

  /// An absent file is an empty registry. A broken one is an error, never silently replaced.
  public static func load(from file: URL = Paths.registry) throws -> Registry {
    guard FileManager.default.fileExists(atPath: file.path) else { return Registry() }
    return try JSONDecoder().decode(Registry.self, from: Data(contentsOf: file))
  }

  public func save(to file: URL = Paths.registry) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(self).write(to: file, options: .atomic)
  }
}
