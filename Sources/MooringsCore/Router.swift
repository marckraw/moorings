import Foundation
import Security

public enum RouterError: LocalizedError {
  case missing(URL)
  case noAuthority
  case notTrusted(OSStatus)
  case notAnswering(String)

  public var errorDescription: String? {
    switch self {
    case .missing(let program):
      "The router isn't at \(program.path). Build the app and use its copy."
    case .noAuthority: "The certificates could not be made."
    case .notTrusted(errSecUserCanceled), .notTrusted(errAuthorizationCanceled):
      "Without your OK, browsers would warn about every name. Nothing was changed."
    case .notTrusted(let status):
      "macOS didn't change its trust: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")"
    case .notAnswering(let why):
      "The router started but the names don't work. \(why) Its log: \(Paths.log.path)"
    }
  }
}

/// The part that listens on ports 80 and 443 and sends each name to its port. It is a launchd
/// agent of your own user: no administrator, and it starts again at login. It reads the list of
/// tools by itself, so a change of the list needs nothing from here.
public enum Router {
  public enum State: Equatable, Sendable {
    case running, off
    /// This Mac doesn't accept the names' certificates yet. It takes your password, once.
    case untrusted
  }

  private static var domain: String { "gui/\(getuid())" }
  private static var service: String { "\(domain)/\(Paths.label)" }

  private static var isInstalled: Bool {
    (try? Shell.run("/bin/launchctl", "print", service)) != nil
  }

  public static var state: State {
    guard Authority.isTrusted else { return .untrusted }
    return isInstalled ? .running : .off
  }

  /// Puts the router in place, or puts a newer one in its place.
  public static func install(_ program: URL) throws {
    let files = FileManager.default
    guard files.isExecutableFile(atPath: program.path) else { throw RouterError.missing(program) }
    for folder in [
      Paths.router.deletingLastPathComponent(), Paths.agent.deletingLastPathComponent(),
    ] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
    try Authority.prepare(with: program)

    try? files.removeItem(at: Paths.router)
    try files.copyItem(at: program, to: Paths.router)
    try agent().write(to: Paths.agent, options: .atomic)
    if isInstalled { _ = try? Shell.run("/bin/launchctl", "bootout", service) }
    // launchd needs a moment to let go of the sockets before it can open them again.
    try retry(every: 0.15, times: 20) {
      try Shell.run("/bin/launchctl", "bootstrap", domain, Paths.agent.path)
    }
    try retry(every: 0.5, times: 10, check)
  }

  public static func uninstall() throws {
    if isInstalled { try Shell.run("/bin/launchctl", "bootout", service) }
    for file in [Paths.agent, Paths.router] { try? FileManager.default.removeItem(at: file) }
    try Authority.remove()
  }

  /// Asks for a name as a browser would, so that everything between is tried: the name, the
  /// port, the certificate and this Mac's trust in it.
  private static func check() throws {
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: URL(string: "https://moorings.localhost/")!)
    request.timeoutInterval = 3
    nonisolated(unsafe) var problem: (any Error)?
    let answered = DispatchSemaphore(value: 0)
    session.dataTask(with: request) { _, _, error in
      problem = error
      answered.signal()
    }.resume()
    answered.wait()
    if let problem { throw RouterError.notAnswering(problem.localizedDescription) }
  }

  private static func retry(every seconds: Double, times: Int, _ job: () throws -> Void) throws {
    for _ in 1..<times {
      do { return try job() } catch { Thread.sleep(forTimeInterval: seconds) }
    }
    try job()
  }

  static func agent() throws -> Data {
    func sockets(_ port: String) -> [[String: String]] {
      [
        ["SockNodeName": "127.0.0.1", "SockServiceName": port, "SockFamily": "IPv4"],
        ["SockNodeName": "::1", "SockServiceName": port, "SockFamily": "IPv6"],
      ]
    }
    let plist: [String: Any] = [
      "Label": Paths.label,
      "ProgramArguments": [Paths.router.path, Paths.folder.path],
      "RunAtLoad": true,
      "KeepAlive": true,
      "ProcessType": "Interactive",
      "Sockets": ["http": sockets("80"), "https": sockets("443")],
      "StandardOutPath": Paths.log.path,
      "StandardErrorPath": Paths.log.path,
    ]
    return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
  }
}
