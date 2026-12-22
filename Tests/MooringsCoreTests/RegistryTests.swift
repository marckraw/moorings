import Foundation
import Testing

@testable import MooringsCore

@Suite struct ToolTests {
  @Test func aNameBecomesAnAddress() throws {
    let tool = try Tool(name: " My-Tool ", port: 5183)
    #expect(tool.name == "my-tool")
    #expect(tool.url.absoluteString == "https://my-tool.localhost")
  }

  @Test(arguments: ["", "-a", "a-", "a.b", "a b", "ż", "a/b", String(repeating: "a", count: 64)])
  func refusesNamesThatCantBeInAnAddress(name: String) {
    #expect(throws: RegistryError.badName(name)) { try Tool(name: name, port: 3000) }
  }

  @Test(arguments: [0, -1, 80, 443, 65536])
  func refusesPortsAToolCantHave(port: Int) {
    #expect(throws: RegistryError.badPort(port)) { try Tool(name: "a", port: port) }
  }
}

@Suite struct RegistryTests {
  let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")

  @Test func keepsToolsByNameAndReadsThemBack() throws {
    var registry = Registry()
    try registry.add(Tool(name: "web", port: 2))
    try registry.add(Tool(name: "api", port: 1))
    try registry.save(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(try Registry.load(from: file).tools.map(\.name) == ["api", "web"])
  }

  @Test func aNameIsUsedOnce() throws {
    var registry = Registry()
    try registry.add(Tool(name: "web", port: 1))
    #expect(throws: RegistryError.nameTaken("web")) { try registry.add(Tool(name: "web", port: 2)) }
    #expect(throws: RegistryError.unknown("api")) { try registry.remove("api") }
  }

  @Test func noFileIsAnEmptyListAndABrokenOneIsAnError() throws {
    #expect(try Registry.load(from: file).tools.isEmpty)
    try Data(#"{"tools":[{"name":"../x","port":1}]}"#.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(throws: (any Error).self) { try Registry.load(from: file) }
  }
}

@Suite struct RouterTests {
  @Test func theRouterListensOnThisMacOnly() throws {
    let plist = try PropertyListSerialization.propertyList(from: Router.agent(), format: nil)
    let sockets = try #require(
      (plist as? [String: Any])?["Sockets"] as? [String: [[String: String]]])
    let addresses = Set(sockets.values.joined().compactMap { $0["SockNodeName"] })
    #expect(addresses == ["127.0.0.1", "::1"])
  }

  @Test func onlyRegisteredNamesAreProxied() throws {
    let data = try CaddyConfig.make(
      for: [Tool(name: "web", port: 5183)], certificate: URL(filePath: "/c"),
      key: URL(filePath: "/k"))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains(#""dial" : "localhost:5183""#))
    #expect(text.contains(#""web.localhost""#))
    #expect(text.contains(#""status_code" : 404"#))
    #expect(text.contains(#""fd/3""#) && text.contains(#""fd/6""#))
  }
}
