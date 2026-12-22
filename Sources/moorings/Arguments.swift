import Foundation
import MooringsCore

/// A mistake in what was typed, as against something that didn't work.
struct UsageError: LocalizedError, Equatable {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

/// What was typed after `moorings`: words, and options such as `--port 5200` or `--port=5200`.
struct Arguments {
  private(set) var words: [String] = []
  private(set) var options: [String: String] = [:]
  private(set) var wantsJSON = false

  init(_ typed: [String]) throws {
    var rest = typed[...]
    while let next = rest.popFirst() {
      guard next.hasPrefix("--") else {
        words.append(next)
        continue
      }
      let parts = next.dropFirst(2).split(
        separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let name = String(parts[0])
      if name == "json", parts.count == 1 {
        wantsJSON = true
      } else if parts.count == 2 {
        options[name] = String(parts[1])
      } else if let value = rest.popFirst() {
        options[name] = value
      } else {
        throw UsageError("--\(name) needs a value.")
      }
    }
  }

  /// Refuses what a command doesn't know: a misspelled option must not be passed over in silence.
  func expect(_ words: String..., options known: [String] = []) throws {
    guard self.words.count == words.count + 1 else {
      let form = (["moorings", self.words[0]] + words.map { "<\($0)>" }).joined(separator: " ")
      throw UsageError("It goes like this: \(form)")
    }
    if let unknown = options.keys.sorted().first(where: { !known.contains($0) }) {
      throw UsageError("“\(self.words[0])” has no option --\(unknown).")
    }
  }

  func number(_ option: String) throws -> Int? {
    try options[option].map { try Self.number($0, for: "--\(option)") }
  }

  static func number(_ text: String, for what: String) throws -> Int {
    guard let number = Int(text) else { throw UsageError("\(what) is a number, not “\(text)”.") }
    return number
  }

  func onOff(_ option: String) throws -> Bool? {
    try options[option].map { try Self.onOff($0, for: "--\(option)") }
  }

  static func onOff(_ text: String, for what: String) throws -> Bool {
    guard ["on", "off"].contains(text) else {
      throw UsageError("\(what) is on or off, not “\(text)”.")
    }
    return text == "on"
  }

  /// How a tool is started, going by --run, --in, --login and --agent, and by how it was before.
  func start(before: Start? = nil) throws -> Start? {
    let login = try onOff("login")
    if let label = options["agent"] {
      guard options["run"] == nil, options["in"] == nil, login == nil else {
        throw UsageError("With --agent the tool has a login agent of its own, which says the rest.")
      }
      return .agent(label)
    }
    guard options["run"] != nil || options["in"] != nil || login != nil else { return before }
    var command: String?
    var folder = FileManager.default.currentDirectoryPath
    var atLogin = false
    if case .command(let oldCommand, let oldFolder, let oldLogin) = before {
      (command, folder, atLogin) = (oldCommand, oldFolder, oldLogin)
    }
    guard let command = options["run"] ?? command, !command.isEmpty else {
      throw UsageError("Say how the tool is started as well: --run \"pnpm dev\"")
    }
    if let given = options["in"] {
      folder = URL(filePath: (given as NSString).expandingTildeInPath).standardizedFileURL.path
    }
    return .command(command, folder: folder, atLogin: login ?? atLogin)
  }
}
