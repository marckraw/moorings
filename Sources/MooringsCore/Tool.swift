import Foundation

/// A local tool with a name of its own: `https://<name>.localhost` goes to its port.
public struct Tool: Codable, Equatable, Identifiable, Sendable {
  public var name: String
  public var port: Int

  public var id: String { name }
  public var host: String { "\(name).localhost" }
  public var url: URL { URL(string: "https://\(host)")! }

  /// Refuses a name that can't be part of an address, and a port that can't be a tool's.
  public init(name: String, port: Int) throws {
    let name = name.trimmingCharacters(in: .whitespaces).lowercased()
    guard name.count <= 63, name.wholeMatch(of: /[a-z0-9]([a-z0-9-]*[a-z0-9])?/) != nil else {
      throw RegistryError.badName(name)
    }
    guard (1...65535).contains(port), port != 80, port != 443 else {
      throw RegistryError.badPort(port)
    }
    self.name = name
    self.port = port
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      name: values.decode(String.self, forKey: .name),
      port: values.decode(Int.self, forKey: .port))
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
