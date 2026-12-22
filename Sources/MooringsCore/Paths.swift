import Foundation

/// Where Moorings keeps its files. All of it is in your own Library; nothing needs an administrator.
public enum Paths {
  public static let label = "dev.mrck.moorings.router"

  private static let home = FileManager.default.homeDirectoryForCurrentUser
  public static let folder = home.appending(path: "Library/Application Support/Moorings")
  public static let registry = folder.appending(path: "tools.json")
  public static let router = folder.appending(path: "bin/moorings-router")
  public static let log = home.appending(path: "Library/Logs/Moorings.log")
  public static let loginAgents = home.appending(path: "Library/LaunchAgents")
  public static let agent = loginAgents.appending(path: "\(label).plist")
  /// The agents of tools that don't start at login: launchd takes them from here when asked.
  public static let otherAgents = folder.appending(path: "agents")
  public static let toolLogs = home.appending(path: "Library/Logs/Moorings")
}
