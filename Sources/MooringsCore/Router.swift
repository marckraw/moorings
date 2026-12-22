import Darwin
import Foundation

public enum RouterError: LocalizedError {
  case missing(program: String)
  case untrustedAuthority
  case failed(command: String, output: String)
  case notAnswering

  public var errorDescription: String? {
    switch self {
    case .missing(let program): "\(program) is not installed. Run: brew install \(program)"
    case .untrustedAuthority:
      "This Mac does not trust local certificates yet. Run once: mkcert -install"
    case .failed(let command, let output): "\(command) failed: \(output)"
    case .notAnswering: "The router started but doesn't answer. Its log: \(Paths.log.path)"
    }
  }
}

/// The part that listens on ports 80 and 443 and sends each name to its port. It is a launchd
/// agent of your own user: no administrator, and it starts again at login.
public enum Router {
  private static var domain: String { "gui/\(getuid())" }
  private static var service: String { "\(domain)/\(Paths.label)" }

  public static var isInstalled: Bool {
    (try? run("/bin/launchctl", "print", service)) != nil
  }

  /// Puts the router in place, or puts a newer one in its place.
  public static func install(routerProgram: URL, tools: [Tool]) throws {
    try prepare(tools)
    let files = FileManager.default
    try files.createDirectory(
      at: Paths.router.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? files.removeItem(at: Paths.router)
    try files.copyItem(at: routerProgram, to: Paths.router)
    try files.createDirectory(
      at: Paths.agent.deletingLastPathComponent(), withIntermediateDirectories: true)
    try agent().write(to: Paths.agent, options: .atomic)
    if isInstalled { _ = try? run("/bin/launchctl", "bootout", service) }
    try? files.removeItem(at: Paths.control)
    // launchd needs a moment to let go of the sockets before it can open them again.
    try retry(every: 0.15, times: 20) {
      try run("/bin/launchctl", "bootstrap", domain, Paths.agent.path)
    }
    try retry(every: 0.1, times: 80) {
      guard files.fileExists(atPath: Paths.control.path) else { throw RouterError.notAnswering }
    }
  }

  private static func retry(every seconds: Double, times: Int, _ job: () throws -> Void) throws {
    for _ in 1..<times {
      do { return try job() } catch { Thread.sleep(forTimeInterval: seconds) }
    }
    try job()
  }

  /// Makes the router follow the registry, without a restart: launchd makes a program that
  /// restarts twice in ten seconds wait, and every name would hang meanwhile.
  public static func apply(_ tools: [Tool]) throws {
    try prepare(tools)
    guard isInstalled else { return }
    guard let caddy = Paths.program("caddy") else { throw RouterError.missing(program: "caddy") }
    // --force: the names may be the same and the certificate new.
    try run(
      caddy.path, "reload", "--force", "--config", Paths.caddyConfig.path,
      "--address", "unix/\(Paths.control.path)")
  }

  public static func uninstall() throws {
    if isInstalled { try run("/bin/launchctl", "bootout", service) }
    try? FileManager.default.removeItem(at: Paths.agent)
  }

  private static func prepare(_ tools: [Tool]) throws {
    guard Paths.program("caddy") != nil else { throw RouterError.missing(program: "caddy") }
    try FileManager.default.createDirectory(at: Paths.folder, withIntermediateDirectories: true)
    try makeCertificate(for: tools)
    try CaddyConfig.make(for: tools, certificate: Paths.certificate, key: Paths.key)
      .write(to: Paths.caddyConfig, options: .atomic)
  }

  /// One certificate with every name on it. Browsers refuse “*.localhost”, so each is spelled out.
  private static func makeCertificate(for tools: [Tool]) throws {
    guard let mkcert = Paths.program("mkcert") else { throw RouterError.missing(program: "mkcert") }
    let folder = try run(mkcert.path, "-CAROOT").trimmingCharacters(in: .whitespacesAndNewlines)
    let authority = URL(filePath: folder).appending(path: "rootCA.pem").path
    guard (try? run("/usr/bin/security", "verify-cert", "-c", authority)) != nil else {
      throw RouterError.untrustedAuthority
    }
    let names = tools.isEmpty ? ["moorings.localhost"] : tools.map(\.host)
    try run(
      mkcert.path,
      ["-cert-file", Paths.certificate.path, "-key-file", Paths.key.path] + names)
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
      "ProgramArguments": [Paths.router.path],
      "RunAtLoad": true,
      "KeepAlive": true,
      "ProcessType": "Interactive",
      "Sockets": ["http": sockets("80"), "https": sockets("443")],
      "StandardOutPath": Paths.log.path,
      "StandardErrorPath": Paths.log.path,
    ]
    return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
  }

  @discardableResult
  private static func run(_ program: String, _ arguments: String...) throws -> String {
    try run(program, arguments)
  }

  @discardableResult
  private static func run(_ program: String, _ arguments: [String]) throws -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let command = ([URL(filePath: program).lastPathComponent] + arguments).joined(separator: " ")
      throw RouterError.failed(
        command: command, output: output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return output
  }
}
