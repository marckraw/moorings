import Foundation

public enum LinkError: LocalizedError, Equatable {
  case taken(String)
  case onTheMove
  case notInPath(String)

  public var errorDescription: String? {
    switch self {
    case .taken(let place): "\(place) is there already and isn't Moorings'. It stays as it is."
    case .onTheMove: "Move Moorings to the Applications folder first, and open it from there."
    case .notInPath(let folder):
      """
      The command is in \(folder), but your terminal doesn't look there yet. Add this line to \
      ~/.zprofile and open a new window: export PATH="\(folder):$PATH"
      """
    }
  }
}

/// Links to what is inside the app, from the places where a terminal and coding agents look. An
/// update puts the new app in the old one's place, so a link always leads to the newest.
public struct Links: Sendable {
  private let app: URL
  private let home: URL
  /// Where the command may go, the best place first. None of them needs an administrator.
  private let folders: [URL]
  private let path: @Sendable () -> [String]

  public init(app: URL) {
    let home = FileManager.default.homeDirectoryForCurrentUser
    self.init(
      app: app, home: home,
      folders: [
        home.appending(path: ".local/bin"), home.appending(path: "bin"),
        URL(filePath: "/usr/local/bin"), URL(filePath: "/opt/homebrew/bin"),
      ],
      path: Self.terminalPath)
  }

  init(app: URL, home: URL, folders: [URL], path: @escaping @Sendable () -> [String]) {
    self.app = app
    self.home = home
    self.folders = folders
    self.path = path
  }

  private var command: URL { app.appending(path: "Contents/Helpers/moorings") }
  private var skill: URL { app.appending(path: "Contents/Resources/skills/moorings") }
  /// What the skill says, for an agent that asks the command.
  public var skillText: URL { skill.appending(path: "SKILL.md") }

  private var commandPlaces: [URL] { folders.map { $0.appending(path: "moorings") } }
  /// `.agents` is what Codex, opencode and others read. Claude Code has a folder of its own.
  private var skillPlaces: [URL] {
    let claude = home.appending(path: ".claude")
    let hasClaude = FileManager.default.fileExists(atPath: claude.path)
    return ([home.appending(path: ".agents")] + (hasClaude ? [claude] : []))
      .map { $0.appending(path: "skills/moorings") }
  }

  public var hasCommand: Bool { commandPlaces.contains { leads($0, to: command) } }
  public var hasSkill: Bool { skillPlaces.allSatisfy { leads($0, to: skill) } }

  /// Puts `moorings` in the first folder your terminal looks in and you may write to. Without
  /// one it goes to the usual place, and the error says what is left to do.
  public func addCommand() throws {
    if hasCommand { return }
    let inPath = Set(path().map { URL(filePath: $0).standardizedFileURL.path })
    let folder = folders.first {
      inPath.contains($0.standardizedFileURL.path)
        && FileManager.default.isWritableFile(atPath: $0.path)
    }
    try link(command, from: (folder ?? folders[0]).appending(path: "moorings"))
    if folder == nil { throw LinkError.notInPath(folders[0].path) }
  }

  public func removeCommand() throws { try commandPlaces.forEach(unlink) }

  public func addSkill() throws { for place in skillPlaces { try link(skill, from: place) } }

  public func removeSkill() throws { try skillPlaces.forEach(unlink) }

  // MARK: one link

  private func leads(_ place: URL, to target: URL) -> Bool {
    destination(of: place) != nil
      && place.resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path
  }

  private func destination(of place: URL) -> String? {
    try? FileManager.default.destinationOfSymbolicLink(atPath: place.path)
  }

  /// A link into Moorings, also into one that was moved or removed since.
  private func isOurs(_ place: URL) -> Bool {
    destination(of: place)?.contains("/Moorings.app/Contents/") ?? false
  }

  private func link(_ target: URL, from place: URL) throws {
    // macOS runs an app straight from the downloads in a place that is gone afterwards.
    guard !app.path.contains("/AppTranslocation/") else { throw LinkError.onTheMove }
    let files = FileManager.default
    try unlink(place)
    guard destination(of: place) == nil, !files.fileExists(atPath: place.path) else {
      throw LinkError.taken(place.path)
    }
    try files.createDirectory(
      at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.createSymbolicLink(at: place, withDestinationURL: target)
  }

  /// Takes away only what Moorings put there.
  private func unlink(_ place: URL) throws {
    if isOurs(place) { try FileManager.default.removeItem(at: place) }
  }

  /// The folders your own terminal looks in. An app is started with fewer, so it asks your shell.
  private static let terminalPath: @Sendable () -> [String] = {
    let answer = try? Shell.run(Launcher.shell, "-lic", #"printf '\n%s' "$PATH""#)
    return (answer?.split(separator: "\n").last ?? "").split(separator: ":").map(String.init)
  }
}
