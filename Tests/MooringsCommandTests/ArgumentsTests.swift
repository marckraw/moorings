import Foundation
import MooringsCore
import Testing

@testable import moorings

@Suite struct ArgumentsTests {
  @Test func tellsWordsFromOptions() throws {
    let typed = try Arguments(["add", "web", "--json", "5200", "--run", "a --b", "--in=/x=y"])
    #expect(typed.words == ["add", "web", "5200"])
    #expect(typed.options == ["run": "a --b", "in": "/x=y"])
    #expect(typed.wantsJSON)
  }

  @Test func refusesWhatItDoesNotKnow() throws {
    #expect(throws: UsageError.self) { try Arguments(["add", "--run"]) }
    let typed = try Arguments(["add", "web", "5200", "--comand", "x"])
    #expect(throws: UsageError("“add” has no option --comand.")) {
      try typed.expect("name", "port", options: ["run"])
    }
    #expect(throws: UsageError("It goes like this: moorings add <name> <port>")) {
      try Arguments(["add", "web"]).expect("name", "port")
    }
    #expect(throws: UsageError.self) { try Arguments(["add", "--login", "yes"]).start() }
  }

  @Test func aCommandRunsInThisFolderUnlessToldOtherwise() throws {
    let here = FileManager.default.currentDirectoryPath
    #expect(try Arguments(["add"]).start() == nil)
    #expect(
      try Arguments(["add", "--run", "x"]).start() == .command("x", folder: here, atLogin: false))
    #expect(
      try Arguments(["add", "--run", "x", "--in", "sub/../a", "--login", "on"]).start()
        == .command("x", folder: here + "/a", atLogin: true))
    #expect(try Arguments(["add", "--agent", "com.example.web"]).start() == .agent("com.example.web"))
    #expect(throws: UsageError.self) { try Arguments(["add", "--in", "/x"]).start() }
    #expect(throws: UsageError.self) { try Arguments(["add", "--agent", "a", "--run", "b"]).start() }
  }

  @Test func aChangeKeepsWhatIsNotNamed() throws {
    let before = Start.command("x", folder: "/a", atLogin: true)
    #expect(try Arguments(["change", "--port", "1"]).start(before: before) == before)
    #expect(
      try Arguments(["change", "--run", "y"]).start(before: before)
        == .command("y", folder: "/a", atLogin: true))
    #expect(
      try Arguments(["change", "--login", "off"]).start(before: before)
        == .command("x", folder: "/a", atLogin: false))
  }
}
