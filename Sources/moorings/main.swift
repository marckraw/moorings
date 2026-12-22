import Foundation
import MooringsCore

let usage = """
  Names for the tools that run on this Mac.

    moorings install              start the router, now and at every login
    moorings add <name> <port>    https://<name>.localhost goes to that port
    moorings remove <name>
    moorings list
    moorings uninstall            stop the router; the list of tools stays
  """

func main(_ arguments: [String]) throws {
  var registry = try Registry.load()
  switch (arguments.first, arguments.count) {
  case ("install", 1):
    let here = URL(filePath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let router = (Bundle.main.executableURL ?? here).deletingLastPathComponent()
      .appending(path: "moorings-router")
    try Router.install(routerProgram: router, tools: registry.tools)
    print("The router is running. It starts at login too.")
  case ("add", 3):
    guard let port = Int(arguments[2]) else { throw RegistryError.badPort(0) }
    let tool = try Tool(name: arguments[1], port: port)
    try registry.add(tool)
    try registry.save()
    try Router.apply(registry.tools)
    print("\(tool.url) → localhost:\(tool.port)")
  case ("remove", 2):
    try registry.remove(arguments[1])
    try registry.save()
    try Router.apply(registry.tools)
    print("Removed \(arguments[1]).")
  case ("list", 1):
    if registry.tools.isEmpty { print("No tools yet. Add one: moorings add <name> <port>") }
    for tool in registry.tools {
      let state = Probe.answers(on: tool.port) ? "running" : "not running"
      print("\(tool.url)  →  localhost:\(tool.port)  \(state)")
    }
    if !Router.isInstalled { print("The router is not running. Start it: moorings install") }
  case ("uninstall", 1):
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
