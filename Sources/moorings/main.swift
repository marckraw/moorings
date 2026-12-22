import Foundation
import MooringsCore

let usage = """
  Names for the tools that run on this Mac.

    moorings install               start the router, now and at every login
    moorings found                 what is running and could have a name
    moorings add <name> <port>     https://<name>.localhost goes to that port
    moorings add <name> <port> <folder> <command>
                                   the same, for a tool Moorings can start and stop
    moorings start <name>
    moorings stop <name>
    moorings login <name> on|off   whether it starts at login
    moorings remove <name>
    moorings list
    moorings uninstall             stop the router and take back this Mac's trust in it
  """

func main(_ arguments: [String]) throws {
  let rest = Array(arguments.dropFirst())
  switch (arguments.first, rest.count) {
  case ("install", 0):
    let router = (Bundle.main.executableURL ?? URL(filePath: CommandLine.arguments[0]))
      .resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "moorings-router")
    if Router.state == .untrusted {
      print("This Mac has to accept the names' certificates first. macOS asks for your password.")
    }
    try Router.install(router)
    print("The router is running. It starts at login too.")
  case ("found", 0):
    let named = Set(try Registry.load().tools.map(\.port))
    for found in Discovery.running() where !named.contains(found.port) {
      print("\(found.suggestedName)  \(found.port)  \(found.program) in \(found.folder)")
    }
  case ("add", 2), ("add", 4):
    guard let port = Int(rest[1]) else { throw RegistryError.badPort(0) }
    let start: Start? =
      rest.count == 4
      ? .command(rest[3], folder: URL(filePath: rest[2]).standardizedFileURL.path, atLogin: false)
      : nil
    let tool = try Tool(name: rest[0], port: port, start: start)
    try Changes.add(tool)
    print("\(tool.url) → localhost:\(tool.port)")
  case ("start", 1):
    try Launcher.start(Registry.load().tool(named: rest[0]))
    print("Started \(rest[0]).")
  case ("stop", 1):
    try Launcher.stop(Registry.load().tool(named: rest[0]))
    print("Stopped \(rest[0]).")
  case ("login", 2) where ["on", "off"].contains(rest[1]):
    var tool = try Registry.load().tool(named: rest[0])
    guard case .command(let command, let folder, _) = tool.start else {
      throw LauncherError.noWay(tool.name)
    }
    tool.start = .command(command, folder: folder, atLogin: rest[1] == "on")
    try Changes.replace(tool.name, with: tool)
    print("\(tool.name) \(rest[1] == "on" ? "starts" : "doesn't start") at login.")
  case ("remove", 1):
    try Changes.remove(rest[0])
    print("Removed \(rest[0]).")
  case ("list", 0):
    let tools = try Registry.load().tools
    if tools.isEmpty { print("No tools yet. See what is running: moorings found") }
    for tool in tools {
      let state = Probe.answers(on: tool.port) ? "running" : "not running"
      print("\(tool.url)  →  localhost:\(tool.port)  \(state)")
    }
    if Router.state != .running { print("The names don't work yet. Start them: moorings install") }
  case ("uninstall", 0):
    try Router.uninstall()
    print("The router is gone. Your list of tools is still in \(Paths.registry.path)")
  default:
    print(usage)
  }
}

do {
  try main(Array(CommandLine.arguments.dropFirst()))
} catch {
  FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
  exit(1)
}
