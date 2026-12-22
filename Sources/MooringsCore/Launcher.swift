import Darwin
import Foundation

public enum LauncherError: LocalizedError {
  case noWay(String)
  case noAgent(String)
  case noFolder(String)
  case stillThere(String)
  case portInUse(Tool, by: String)
  case ended(String, log: [String])
  case silent(Tool, listensOn: [Int], log: [String])

  public var errorDescription: String? {
    switch self {
    case .noWay(let name): "Moorings doesn't know how “\(name)” is started yet."
    case .noAgent(let label): "The login agent \(label) isn't in ~/Library/LaunchAgents any more."
    case .noFolder(let folder): "There is no folder \(folder)."
    case .stillThere(let name): "“\(name)” was asked to stop and is still running."
    case .portInUse(let tool, let other):
      "“\(tool.name)” wasn't started: \(other) already answers on port \(tool.port)."
    case .ended(let name, let log): "“\(name)” was started and ended again." + Self.quote(log)
    case .silent(let tool, let ports, let log):
      "“\(tool.name)” was started, but nothing answers on port \(tool.port) yet."
        + (ports.isEmpty
          ? "" : " It listens on \(ports.map(String.init).joined(separator: ", ")) instead.")
        + Self.quote(log)
    }
  }

  private static func quote(_ log: [String]) -> String {
    log.isEmpty ? " Its log is empty." : " Its log ends with:\n" + log.joined(separator: "\n")
  }
}

/// Starts and stops tools through launchd, which also starts them at login.
public enum Launcher {
  static let prefix = "dev.mrck.moorings.tool."
  private static var domain: String { "gui/\(getuid())" }

  public static func label(of tool: Tool) -> String? {
    switch tool.start {
    case .command: prefix + tool.name
    case .agent(let label): label
    case nil: nil
    }
  }

  static func log(of tool: Tool) -> URL {
    Paths.toolLogs.appending(path: "\(tool.name).log")
  }

  /// Where what a tool prints ends up. An agent of its own says so itself, or doesn't.
  public static func logFile(of tool: Tool) -> URL? {
    switch tool.start {
    case .command: return log(of: tool)
    case .agent(let label):
      guard let agent = try? NSDictionary(contentsOf: plist(for: tool, label)) else { return nil }
      return (agent["StandardErrorPath"] ?? agent["StandardOutPath"]).flatMap { $0 as? String }
        .map { URL(filePath: $0) }
    case nil: return nil
    }
  }

  /// The last lines of a log, or of what was added to it after its first `start` bytes.
  public static func tail(of file: URL?, lines: Int, after start: UInt64 = 0) -> [String] {
    guard let file, let log = try? FileHandle(forReadingFrom: file) else { return [] }
    defer { try? log.close() }
    let size = (try? log.seekToEnd()) ?? 0
    // A log that got shorter was started anew. A long one is only read at its end.
    let from = max(start <= size ? start : 0, size > 500_000 ? size - 500_000 : 0)
    try? log.seek(toOffset: from)
    let text = String(decoding: (try? log.readToEnd()) ?? Data(), as: UTF8.self)
    return text.split(whereSeparator: \.isNewline).suffix(max(0, lines)).map(String.init)
  }

  /// The agents launchd has at the moment, each with its process when it runs.
  public static func agents() -> [String: pid_t] {
    // Lines of "process<tab>last exit<tab>label", with "-" for one that isn't running.
    let list = (try? Shell.run("/bin/launchctl", "list")) ?? ""
    return list.split(separator: "\n").reduce(into: [:]) { found, line in
      let parts = line.split(separator: "\t")
      if parts.count == 3 { found[String(parts[2])] = pid_t(parts[0]) ?? 0 }
    }
  }

  public static func isUp(_ tool: Tool) -> Bool { process(of: tool) != nil }

  private static func process(of tool: Tool) -> pid_t? {
    label(of: tool).flatMap { agents()[$0] }.flatMap { $0 > 0 ? $0 : nil }
  }

  public static func start(_ tool: Tool) throws {
    guard let label = label(of: tool) else { throw LauncherError.noWay(tool.name) }
    if agents()[label] != nil {
      try Shell.run("/bin/launchctl", "kickstart", "\(domain)/\(label)")
    } else {
      try Shell.run("/bin/launchctl", "bootstrap", domain, plist(for: tool, label).path)
    }
  }

  /// Starts a tool and comes back when it answers. When it doesn't, the error says why, as far as
  /// can be seen: another program has its port, it ended again, or it is still at it.
  public static func startAndWait(_ tool: Tool, seconds: TimeInterval) throws {
    guard tool.start != nil else { throw LauncherError.noWay(tool.name) }
    let isUp = isUp(tool)
    if !isUp, Probe.answers(on: tool.port) {
      let other = Discovery.running().first { $0.port == tool.port }
      throw LauncherError.portInUse(
        tool, by: other.map { "\($0.program) in \($0.folder)" } ?? "another program")
    }
    let log = logFile(of: tool)
    let written = log.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] }
    let start = isUp ? 0 : (written as? UInt64) ?? 0
    if !isUp { try self.start(tool) }

    func said() -> [String] {
      let all = tail(of: log, lines: 500, after: start)
      // What came before is your shell getting ready, or an earlier run.
      let own = all.lastIndex { $0.hasPrefix(mark) }.map { all[($0 + 1)...] } ?? all[...]
      return own.suffix(15)
    }
    let end = Date.now + seconds
    var goneFor = 0
    while !Probe.answers(on: tool.port) {
      // One look at a bad moment says nothing: launchd may be between two tries.
      let process = process(of: tool)
      goneFor = process == nil ? goneFor + 1 : 0
      if goneFor == 5 { throw LauncherError.ended(tool.name, log: said()) }
      if end < .now {
        let ports = process.map(Discovery.ports(under:)) ?? []
        throw LauncherError.silent(tool, listensOn: ports, log: said())
      }
      Thread.sleep(forTimeInterval: 0.25)
    }
  }

  /// Comes back when the tool is really gone, so that it can be started again at once. launchd
  /// may say it is still at it; a tool that doesn't listen is ended after a few seconds.
  public static func stop(_ tool: Tool) throws {
    guard let label = label(of: tool), agents()[label] != nil else { return }
    let asked = Result { try Shell.run("/bin/launchctl", "bootout", "\(domain)/\(label)") }
    for _ in 0..<125 {
      if agents()[label] == nil { return }
      Thread.sleep(forTimeInterval: 0.2)
    }
    _ = try asked.get()
    throw LauncherError.stillThere(tool.name)
  }

  /// Makes launchd follow a change of a tool: a new command, another name, at login or not. One
  /// that was running runs again as it is described now. `new` is nil for a tool that goes.
  public static func change(from old: Tool?, to new: Tool?) throws {
    guard old?.start != new?.start || old?.name != new?.name else { return }
    var wasRunning = false
    if let old, case .command = old.start, let label = label(of: old) {
      wasRunning = agents()[label] != nil
      try stop(old)
      for folder in [Paths.loginAgents, Paths.otherAgents] {
        try? FileManager.default.removeItem(at: folder.appending(path: "\(label).plist"))
      }
    }
    guard let new, case .command(_, _, let atLogin) = new.start, let label = label(of: new) else {
      return
    }
    if atLogin { _ = try plist(for: new, label) }
    if wasRunning { try start(new) }
  }

  private static func plist(for tool: Tool, _ label: String) throws -> URL {
    let files = FileManager.default
    switch tool.start {
    case .command(let command, let folder, let atLogin):
      var isFolder: ObjCBool = false
      guard files.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue else {
        throw LauncherError.noFolder(folder)
      }
      let place = atLogin ? Paths.loginAgents : Paths.otherAgents
      try files.createDirectory(at: place, withIntermediateDirectories: true)
      try files.createDirectory(at: Paths.toolLogs, withIntermediateDirectories: true)
      let file = place.appending(path: "\(label).plist")
      try agent(label, command: command, folder: folder, atLogin: atLogin, log: log(of: tool))
        .write(to: file, options: .atomic)
      return file
    case .agent(let label):
      // Usually named after its label, but nothing says it must be.
      let file = Paths.loginAgents.appending(path: "\(label).plist")
      if files.fileExists(atPath: file.path) { return file }
      let all =
        (try? files.contentsOfDirectory(at: Paths.loginAgents, includingPropertiesForKeys: nil))
        ?? []
      let match = all.first {
        (NSDictionary(contentsOf: $0)?["Label"] as? String) == label
      }
      guard let match else { throw LauncherError.noAgent(label) }
      return match
    case nil: throw LauncherError.noWay(tool.name)
    }
  }

  /// Stands in the log at every start, so that one run can be told from the next.
  static let mark = "── Moorings started this"

  static func agent(
    _ label: String, command: String, folder: String, atLogin: Bool, log: URL, shell: String = shell
  ) throws -> Data {
    let plist: [String: Any] = [
      "Label": label,
      // Your own shell, as in a terminal, because that is where Node, Python and the rest get
      // their place in PATH. It then makes way for a plain one: an interactive shell gives what
      // it starts a group of its own, and doesn't stop when asked, so launchd could not stop
      // the tool. The folder and the command are arguments and never become part of the script.
      "ProgramArguments": [
        shell, "-lic",
        #"set +m; echo "$3, $(date '+%d %b %H:%M:%S')"; cd "$1" && exec /bin/sh -c "$2""#,
        "moorings", folder, command, mark,
      ],
      "WorkingDirectory": folder,
      "RunAtLoad": true,
      // At login it is a service, and comes back when it falls over. Otherwise it is something
      // you started, and when it ends it has ended.
      "KeepAlive": atLogin ? ["SuccessfulExit": false] : false,
      "ExitTimeOut": 5,
      "StandardOutPath": log.path(percentEncoded: false),
      "StandardErrorPath": log.path(percentEncoded: false),
    ]
    return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
  }

  /// zsh or bash: the script above is written for them.
  static let shell: String = {
    let own = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? ""
    return ["zsh", "bash"].contains(URL(filePath: own).lastPathComponent) ? own : "/bin/zsh"
  }()
}
