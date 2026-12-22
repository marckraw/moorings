import Foundation
import Testing

@testable import MooringsCore

@Suite struct StartTests {
  @Test func aListWrittenBeforeToolsCouldStartStillReads() throws {
    let tool = try JSONDecoder().decode(Tool.self, from: Data(#"{"name":"web","port":2}"#.utf8))
    #expect(try tool == Tool(name: "web", port: 2))
  }

  @Test(arguments: [
    nil, Start.agent("com.example.web"), .command("pnpm dev", folder: "/tools/web", atLogin: true),
  ])
  func aWayToStartReadsBack(start: Start?) throws {
    let tool = try Tool(name: "web", port: 2, start: start)
    #expect(try JSONDecoder().decode(Tool.self, from: JSONEncoder().encode(tool)) == tool)
  }

  @Test func aToolCanTakeAnotherNameButNotATakenOne() throws {
    var registry = try Registry(tools: [Tool(name: "api", port: 1), Tool(name: "web", port: 2)])
    let before = registry
    #expect(throws: RegistryError.nameTaken("api")) {
      try registry.replace("web", with: Tool(name: "api", port: 2))
    }
    #expect(registry == before)
    try registry.replace("web", with: Tool(name: "site", port: 3))
    #expect(registry.tools.map(\.name) == ["api", "site"])
  }

  /// Whatever stands in a folder's name or a command, it is handed over and never read as script.
  @Test func theCommandIsAnArgumentAndNotPartOfTheScript() throws {
    let folder = #"/tools/it's "$(touch /tmp/x)""#
    let command = #"echo 'a' && node "b c.js""#
    func arguments(_ folder: String, _ command: String) throws -> [String] {
      let data = try Launcher.agent(
        "label", command: command, folder: folder, atLogin: false, log: URL(filePath: "/tmp/log"),
        shell: "/bin/zsh")
      let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
      return try #require((plist as? [String: Any])?["ProgramArguments"] as? [String])
    }
    let odd = try arguments(folder, command)
    #expect(odd.suffix(3) == [folder, command, Launcher.mark])
    #expect(try odd.dropLast(3) == arguments("/a", "b").dropLast(3))
  }

  @Test func onlyAToolThatStartsAtLoginIsKeptAlive() throws {
    for atLogin in [true, false] {
      let data = try Launcher.agent(
        "label", command: "a", folder: "/b", atLogin: atLogin, log: URL(filePath: "/tmp/log"))
      let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
      let keepAlive = (plist as? [String: Any])?["KeepAlive"]
      #expect((keepAlive as? [String: Bool] == ["SuccessfulExit": false]) == atLogin)
    }
  }
}

@Suite struct DiscoveryTests {
  @Test(arguments: [
    ("/opt/homebrew/bin/node", true),
    ("/opt/homebrew/Cellar/python@3.14/3.14.1/bin/python3.14", true),
    ("/usr/libexec/rapportd", false), ("/Applications/Editor.app/Contents/MacOS/Editor", false),
    ("/opt/homebrew/opt/postgresql@18/bin/postgres", false), ("/usr/bin/ssh", false),
    ("/Library/Frameworks/Python.framework/Versions/3.14/bin/python3.14", true),
    ("/Applications/Xcode.app/Contents/Developer/Library/Python3", true),
  ])
  func leavesOutWhatHasNothingToOpen(path: String, isTool: Bool) {
    #expect(Discovery.isTool(path) == isTool)
  }

  @Test(arguments: [
    ("My App (v2)", "my-app-v2"), ("Zażółć", "zazolc"), ("łódka", "lodka"), ("--", ""),
    ("a_b", "a-b"),
  ])
  func aNameIsMadePlain(text: String, name: String) { #expect(Project.plain(text) == name) }

  @Test func aProjectIsNamedAfterItselfOrItsRepository() throws {
    let place = FileManager.default.temporaryDirectory.appending(path: "moorings-\(UUID())/atlas")
    defer { try? FileManager.default.removeItem(at: place.deletingLastPathComponent()) }
    func write(_ text: String, to path: String) throws {
      let file = place.appending(path: path)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: file)
    }
    try write("", to: ".git/HEAD")
    try write("", to: "pnpm-lock.yaml")
    try write(#"{"name":"@atlas/web","scripts":{"dev":"vite"}}"#, to: "apps/web/package.json")
    try write(#"{"name":"@atlas/tiles"}"#, to: "apps/tiles/package.json")
    try write(#"{"name":"atlas","scripts":{"start":"node ."}}"#, to: "package.json")

    let web = Project(folder: place.appending(path: "apps/web"))
    #expect(web.name == "atlas-web")
    #expect(web.start == .command("pnpm dev", folder: web.folder.path, atLogin: false))
    let tiles = Project(folder: place.appending(path: "apps/tiles"))
    #expect(tiles.name == "tiles")
    let root = Project(folder: place)
    #expect(root.name == "atlas" && tiles.start == root.start)
    #expect(root.start == .command("pnpm start", folder: root.folder.path, atLogin: false))
  }

  /// This test listens on a port itself, so there is one program that must be seen.
  @Test func seesAPortThatIsListenedOn() throws {
    let listening = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(listening) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        #expect(bind(listening, $0, size) == 0)
        #expect(listen(listening, 1) == 0)
        #expect(getsockname(listening, $0, &size) == 0)
      }
    }
    let port = Int(address.sin_port.byteSwapped)
    #expect(Discovery.listeningPorts(of: getpid()).contains(port))
    #expect(Discovery.ports(under: getppid()).contains(port))
  }
}
