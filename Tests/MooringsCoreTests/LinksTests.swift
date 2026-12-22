import Foundation
import Testing

@testable import MooringsCore

@Suite struct LinksTests {
  let files = FileManager.default
  let home: URL
  let app: URL
  let bin: URL

  init() throws {
    home = files.temporaryDirectory.appending(path: "moorings-\(UUID())")
    app = home.appending(path: "Applications/Moorings.app")
    bin = home.appending(path: "bin")
    try Self.make(app)
    try files.createDirectory(at: bin, withIntermediateDirectories: true)
  }

  private static func make(_ app: URL) throws {
    for file in ["Contents/Helpers/moorings", "Contents/Resources/skills/moorings/SKILL.md"] {
      let file = app.appending(path: file)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("x".utf8).write(to: file)
    }
  }

  private func links(app: URL? = nil, path: [String]) -> Links {
    Links(
      app: app ?? self.app, home: home, folders: [home.appending(path: ".local/bin"), bin],
      path: { path })
  }

  @Test func theCommandGoesWhereTheTerminalLooks() throws {
    defer { try? files.removeItem(at: home) }
    let links = links(path: ["/usr/bin", bin.path])
    #expect(!links.hasCommand)
    try links.addCommand()
    #expect(links.hasCommand)
    #expect(try Data(contentsOf: bin.appending(path: "moorings")) == Data("x".utf8))
    try links.removeCommand()
    #expect(try !links.hasCommand && files.contentsOfDirectory(atPath: bin.path).isEmpty)
  }

  @Test func withoutSuchAFolderItSaysWhatToDo() throws {
    defer { try? files.removeItem(at: home) }
    let links = links(path: ["/usr/bin"])
    #expect(throws: LinkError.notInPath(home.appending(path: ".local/bin").path)) {
      try links.addCommand()
    }
    #expect(links.hasCommand)
  }

  @Test func whatIsNotOursStays() throws {
    defer { try? files.removeItem(at: home) }
    let place = bin.appending(path: "moorings")
    let links = links(path: [bin.path])
    for isLink in [false, true] {
      if isLink {
        try files.createSymbolicLink(atPath: place.path, withDestinationPath: "/usr/bin/true")
      } else {
        try Data("mine".utf8).write(to: place)
      }
      #expect(throws: LinkError.taken(place.path)) { try links.addCommand() }
      try links.removeCommand()
      #expect(files.fileExists(atPath: place.path))
      try files.removeItem(at: place)
    }
  }

  @Test func aLinkIntoAnAppThatMovedIsPutRight() throws {
    defer { try? files.removeItem(at: home) }
    try links(path: [bin.path]).addCommand()
    let elsewhere = home.appending(path: "Elsewhere/Moorings.app")
    try files.createDirectory(
      at: elsewhere.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.moveItem(at: app, to: elsewhere)
    let moved = links(app: elsewhere, path: [bin.path])
    #expect(!moved.hasCommand)
    try moved.addCommand()
    #expect(moved.hasCommand)
  }

  @Test func theSkillGoesToEveryAgentThereIs() throws {
    defer { try? files.removeItem(at: home) }
    let links = links(path: [])
    func isThere(_ folder: String) -> Bool {
      files.fileExists(atPath: home.appending(path: "\(folder)/skills/moorings/SKILL.md").path)
    }
    try links.addSkill()
    #expect(links.hasSkill && isThere(".agents") && !isThere(".claude"))
    try files.createDirectory(
      at: home.appending(path: ".claude"), withIntermediateDirectories: true)
    #expect(!links.hasSkill)
    try links.addSkill()
    #expect(links.hasSkill && isThere(".claude"))
    try links.removeSkill()
    #expect(!isThere(".agents") && !isThere(".claude"))
  }

  @Test func notFromThePlaceOfADownload() throws {
    defer { try? files.removeItem(at: home) }
    let app = home.appending(path: "AppTranslocation/1/d/Moorings.app")
    try Self.make(app)
    #expect(throws: LinkError.onTheMove) { try links(app: app, path: [bin.path]).addCommand() }
  }
}

@Suite struct ChangesTests {
  /// Several agents at once: each adds its tool, and none is lost.
  @Test func changesAtTheSameMomentAllCount() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "moorings-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "tools.json")
    try await withThrowingTaskGroup(of: Void.self) { group in
      for number in 1...40 {
        group.addTask {
          try Changes.edit(file) { try $0.add(Tool(name: "tool-\(number)", port: 5000 + number)) }
        }
      }
      try await group.waitForAll()
    }
    #expect(try Registry.load(from: file).tools.count == 40)
  }

  @Test func theEndOfALog() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).log")
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(Launcher.tail(of: file, lines: 5).isEmpty)
    try Data("one\ntwo\n".utf8).write(to: file)
    #expect(Launcher.tail(of: file, lines: 1) == ["two"])
    #expect(Launcher.tail(of: file, lines: 5, after: 4) == ["two"])
    #expect(Launcher.tail(of: file, lines: 5, after: 8).isEmpty)
    #expect(Launcher.tail(of: file, lines: 5, after: 99) == ["one", "two"])
  }
}
