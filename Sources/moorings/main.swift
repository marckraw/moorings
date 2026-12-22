import Foundation
import MooringsCore

let usage = """
  Names for the tools that run on this Mac: https://<name>.localhost

    moorings list                     every tool, its address, and whether it runs
    moorings found                    what runs here and has no name yet
    moorings port                     a free port for a new tool

    moorings add <name> <port>        give a port a name
      --run "pnpm dev"                and start and stop it from here
      --in <folder>                   where that runs, when it isn't this folder
      --login on                      and start it at every login
      --agent <label>                 it has a login agent of its own: use that one
    moorings change <name>            takes the same options, and --name and --port
    moorings remove <name>

    moorings start <name>             comes back when it answers, or says why it doesn't
      --wait <seconds>                how long it gets for that: 60
    moorings stop <name>
    moorings restart <name>
    moorings log <name>               what it printed last
      --lines <number>                how much of it: 50

    moorings install                  start the router, now and at every login
    moorings path on|off              this command in your PATH
    moorings skill on|off             a skill, so that coding agents know all this
    moorings skill                    shows what it says
    moorings uninstall                stop the router, and take back this Mac's trust and the links

  --json after any of them answers in JSON. It ends with 0 when it worked, 1 when it didn't, and 2
  for a mistake in what was typed.
  """

/// Something that didn't work, though nothing was mistyped.
struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}

struct Answer: Encodable { var message: String }
struct Failure: Encodable { var error: String }
struct Log: Encodable {
  var file: String?
  var lines: [String]
}
struct FreePort: Encodable { var port: Int }
struct Overview: Encodable {
  var router: String
  var tools: [Status]
}

/// A tool and what it is doing.
struct Status: Encodable {
  var name: String
  var url: URL
  var port: Int
  var isRunning: Bool
  var start: Start?
  var log: String?

  init(_ tool: Tool) {
    name = tool.name
    url = tool.url
    port = tool.port
    isRunning = Probe.answers(on: tool.port)
    start = tool.start
    log = Launcher.logFile(of: tool)?.path
  }

  var line: String {
    "\(url.absoluteString)  →  localhost:\(port)  \(isRunning ? "running" : "not running")"
  }
}

func json(_ value: some Encodable) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
  return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
}

func run(_ typed: Arguments) throws {
  let words = typed.words
  func say(_ text: String, _ value: some Encodable) {
    print(typed.wantsJSON ? json(value) : text)
  }
  func say(_ text: String) { say(text, Answer(message: text)) }
  func tool() throws -> Tool { try Registry.load().tool(named: words[1].lowercased()) }

  switch words.first {
  case "list":
    try typed.expect()
    let tools = try Registry.load().tools.map(Status.init)
    let router = Router.state
    var text = tools.map(\.line)
    if tools.isEmpty { text.append("No tools yet. See what is running: moorings found") }
    if router != .running { text.append("The names don't work yet. Start them: moorings install") }
    say(text.joined(separator: "\n"), Overview(router: "\(router)", tools: tools))

  case "found":
    try typed.expect()
    let named = Set(try Registry.load().tools.map(\.port))
    let found = Discovery.running().filter { !named.contains($0.port) }
    let text = found.map { "\($0.suggestedName)  \($0.port)  \($0.program) in \($0.folder)" }
    say(text.isEmpty ? "Nothing without a name." : text.joined(separator: "\n"), found)

  case "port":
    try typed.expect()
    guard let port = Probe.freePort(besides: try Registry.load().tools) else {
      throw Problem("No port from 5200 to 5899 is free.")
    }
    say("\(port)", FreePort(port: port))

  case "add":
    try typed.expect("name", "port", options: ["run", "in", "login", "agent"])
    let tool = try Tool(
      name: words[1], port: Arguments.number(words[2], for: "The port"), start: typed.start())
    try checkFolder(of: tool)
    // Asked for twice is not a mistake, as long as it is the same.
    if try !Registry.load().tools.contains(tool) { try Changes.add(tool) }
    say("\(tool.url)  →  localhost:\(tool.port)", Status(tool))

  case "change":
    try typed.expect("name", options: ["name", "port", "run", "in", "login", "agent"])
    guard !typed.options.isEmpty else { throw UsageError("Say what to change, such as --port.") }
    let old = try tool()
    let new = try Tool(
      name: typed.options["name"] ?? old.name, port: typed.number("port") ?? old.port,
      start: typed.start(before: old.start))
    try checkFolder(of: new)
    let wasUp = Launcher.isUp(old)
    try Changes.replace(old.name, with: new)
    // It may have been started anew for the change.
    if wasUp, Launcher.isUp(new) { try Launcher.startAndWait(new, seconds: 60) }
    let status = Status(new)
    say(status.line, status)

  case "remove":
    try typed.expect("name")
    let tool = try tool()
    try Changes.remove(tool.name)
    say("Removed \(tool.name).")

  case "start", "restart":
    try typed.expect("name", options: ["wait"])
    let tool = try tool()
    let wait = try typed.number("wait") ?? 60
    if words[0] == "restart" { try Launcher.stop(tool) }
    try Launcher.startAndWait(tool, seconds: TimeInterval(wait))
    say("\(tool.name) runs: \(tool.url)", Status(tool))

  case "stop":
    try typed.expect("name")
    let tool = try tool()
    guard tool.start != nil else { throw LauncherError.noWay(tool.name) }
    try Launcher.stop(tool)
    let status = Status(tool)
    say(
      status.isRunning
        ? "\(tool.name) still answers: it was started somewhere else." : "Stopped \(tool.name).",
      status)

  case "log":
    try typed.expect("name", options: ["lines"])
    let file = Launcher.logFile(of: try tool())
    let lines = Launcher.tail(of: file, lines: try typed.number("lines") ?? 50)
    say(
      lines.isEmpty ? "Nothing yet." : lines.joined(separator: "\n"),
      Log(file: file?.path, lines: lines))

  case "install":
    try typed.expect()
    if Router.state == .untrusted, !typed.wantsJSON {
      print("This Mac has to accept the names' certificates first. macOS asks for your password.")
    }
    try Router.install(program.deletingLastPathComponent().appending(path: "moorings-router"))
    say("The router is running. It starts at login too.")

  case "path":
    try typed.expect("on|off")
    if try Arguments.onOff(words[1], for: "The PATH") {
      try links().addCommand()
      say("“moorings” is a command now. Open a new terminal window for it.")
    } else {
      try links().removeCommand()
      say("“moorings” is no longer in your PATH.")
    }

  case "skill" where words.count == 1:
    try typed.expect()
    say(try String(contentsOf: links().skillText, encoding: .utf8))

  case "skill":
    try typed.expect("on|off")
    if try Arguments.onOff(words[1], for: "The skill") {
      try links().addSkill()
      say("Coding agents can find the skill now, from their next session on.")
    } else {
      try links().removeSkill()
      say("Coding agents don't have the skill any more.")
    }

  case "uninstall":
    try typed.expect()
    if let links = try? links() {
      try links.removeCommand()
      try links.removeSkill()
    }
    try Router.uninstall()
    say("The router is gone. Your list of tools is still in \(Paths.registry.path)")

  case nil, "help": print(usage)
  case let other?: throw UsageError("There is no “\(other)”. See what there is: moorings help")
  }
}

/// This program, also when it was started through a link.
let program = (Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0]))
  .resolvingSymlinksInPath()

func links() throws -> Links {
  let app = program.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
  guard app.pathExtension == "app" else {
    throw Problem("This works from the command inside Moorings.app only.")
  }
  return Links(app: app)
}

/// Better now than when it is started, which may be at the next login.
func checkFolder(of tool: Tool) throws {
  guard case .command(_, let folder, _) = tool.start else { return }
  var isFolder: ObjCBool = false
  guard FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder), isFolder.boolValue
  else { throw LauncherError.noFolder(folder) }
}

let typed = Array(CommandLine.arguments.dropFirst())
if typed.contains(where: ["-h", "--help"].contains) {
  print(usage)
  exit(0)
}
do {
  try run(Arguments(typed))
} catch {
  let text = error.localizedDescription
  let answer = typed.contains("--json") ? json(Failure(error: text)) : text
  FileHandle.standardError.write(Data("\(answer)\n".utf8))
  exit(error is UsageError ? 2 : 1)
}
