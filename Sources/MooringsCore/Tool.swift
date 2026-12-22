import Foundation

/// A local tool with a name of its own: `https://<name>.localhost` goes to its port.
public struct Tool: Codable, Equatable, Identifiable, Sendable {
  public let name: String
  public let port: Int
  /// How it is started, for a tool Moorings may start and stop. Without it, it only has a name.
  public var start: Start?

  public var id: String { name }
  public var host: String { "\(name).localhost" }
  public var url: URL { URL(string: "https://\(host)")! }

  /// Refuses a name that can't be part of an address, and a port that can't be a tool's.
  public init(name: String, port: Int, start: Start? = nil) throws {
    let name = name.trimmingCharacters(in: .whitespaces).lowercased()
    guard name.count <= 63, name.wholeMatch(of: /[a-z0-9]([a-z0-9-]*[a-z0-9])?/) != nil else {
      throw RegistryError.badName(name)
    }
    guard (1...65535).contains(port), port != 80, port != 443 else {
      throw RegistryError.badPort(port)
    }
    self.name = name
    self.port = port
    self.start = start
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      name: values.decode(String.self, forKey: .name),
      port: values.decode(Int.self, forKey: .port),
      start: values.decodeIfPresent(Start.self, forKey: .start))
  }
}

/// How a tool is started.
public enum Start: Codable, Equatable, Sendable {
  /// A command in a folder. Moorings makes the launchd agent that runs it.
  case command(String, folder: String, atLogin: Bool)
  /// A launchd agent that was there before. Moorings starts and stops it, and never changes it.
  case agent(String)

  private enum Key: String, CodingKey { case command, folder, atLogin, agent }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: Key.self)
    if let label = try values.decodeIfPresent(String.self, forKey: .agent) {
      self = .agent(label)
    } else {
      self = try .command(
        values.decode(String.self, forKey: .command),
        folder: values.decode(String.self, forKey: .folder),
        atLogin: values.decodeIfPresent(Bool.self, forKey: .atLogin) ?? false)
    }
  }

  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: Key.self)
    switch self {
    case .agent(let label): try values.encode(label, forKey: .agent)
    case .command(let command, let folder, let atLogin):
      try values.encode(command, forKey: .command)
      try values.encode(folder, forKey: .folder)
      try values.encode(atLogin, forKey: .atLogin)
    }
  }
}

public enum RegistryError: LocalizedError, Equatable {
  case badName(String)
  case badPort(Int)
  case nameTaken(String)
  case unknown(String)

  public var errorDescription: String? {
    switch self {
    case .badName(let name):
      "“\(name)” can't be a name. Use letters, digits and dashes, such as “my-tool”."
    case .badPort(let port):
      "\(port) can't be a tool's port. Use 1 to 65535, but not 80 or 443: the router has those."
    case .nameTaken(let name): "“\(name)” is already registered."
    case .unknown(let name): "Nothing is registered as “\(name)”."
    }
  }
}
