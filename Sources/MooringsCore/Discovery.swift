import Darwin
import Foundation

/// Something that listens on a port of this Mac and could have a name.
public struct Found: Encodable, Equatable, Identifiable, Sendable {
  public var port: Int
  /// The program that listens, such as "node".
  public var program: String
  /// The folder it runs in.
  public var folder: String
  public var suggestedName: String
  public var suggestedStart: Start?

  public var id: Int { port }

  public init(
    port: Int, program: String, folder: String, suggestedName: String, suggestedStart: Start? = nil
  ) {
    self.port = port
    self.program = program
    self.folder = folder
    self.suggestedName = suggestedName
    self.suggestedStart = suggestedStart
  }
}

/// Looks at your own programs for ones that serve something. It asks macOS about them, and
/// connects to none of them.
public enum Discovery {
  public static func running() -> [Found] {
    let agents = Launcher.agents()
    var found: [Int: Found] = [:]
    for process in processes() {
      let ports = listeningPorts(of: process).filter(isTools)
      guard !ports.isEmpty, let path = path(of: process), isTool(path) else { continue }
      let folder = folder(of: process) ?? "/"
      guard folder != "/" else { continue }
      let project = Project(folder: URL(filePath: folder))
      let start = agent(over: process, in: agents).map(Start.agent) ?? project.start
      for port in ports where found[port] == nil {
        found[port] = Found(
          port: port, program: URL(filePath: path).lastPathComponent, folder: folder,
          suggestedName: project.name, suggestedStart: start)
      }
    }
    return found.values.sorted { ($0.suggestedName, $0.port) < ($1.suggestedName, $1.port) }
  }

  /// The high ports are handed out at random: debuggers and editors talking to themselves.
  private static func isTools(_ port: Int) -> Bool { port > 1023 && port < 49152 }

  /// Leaves out macOS itself, apps, and programs with a port but nothing to open: databases,
  /// tunnels, and the bridge to an Android phone.
  static func isTool(_ path: String) -> Bool {
    let home = NSHomeDirectory()
    // Not all of /Library: Python and Java are installed there too, and Python and Ruby come
    // inside Xcode.
    let others = [
      "/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/", "/Library/Application Support/",
      "/Library/Developer/CoreSimulator/", "/Applications/", home + "/Applications/",
    ]
    let silent = [
      "ssh", "adb",
      "postgres", "redis-server", "valkey-server", "mysqld", "mariadbd", "mongod", "memcached",
    ]
    return (path.contains(".app/Contents/Developer/") || !others.contains(where: path.hasPrefix))
      && !(path.hasPrefix(home + "/Library/") && path.contains(".app/Contents/"))
      && !silent.contains(URL(filePath: path).lastPathComponent)
  }

  /// The ports that a program and everything it started listen on.
  static func ports(under program: pid_t) -> [Int] {
    let ports = processes().filter { process in
      var current = process
      for _ in 0..<12 where current > 1 && current != program { current = parent(of: current) }
      return current == program
    }.flatMap(listeningPorts)
    return Set(ports).sorted()
  }

  /// The launchd agent a program belongs to: its own, or that of the program that started it.
  private static func agent(over process: pid_t, in agents: [String: pid_t]) -> String? {
    let labels = Dictionary(
      agents.filter { $0.value > 0 }.map { ($0.value, $0.key) },
      uniquingKeysWith: { first, _ in first })
    var current = process
    for _ in 0..<12 where current > 1 {
      if let label = labels[current] {
        let isOurs = label.hasPrefix(Launcher.prefix)
        // A terminal is an agent to launchd too: what runs in it was started by hand.
        return isOurs || label.hasPrefix("application.") || label.hasPrefix("com.apple.")
          ? nil : label
      }
      current = parent(of: current)
    }
    return nil
  }

  // MARK: what macOS says about a program

  private static func processes() -> [pid_t] {
    let count = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
    var list = [pid_t](repeating: 0, count: Int(count) / MemoryLayout<pid_t>.size + 32)
    let bytes = Int32(list.count * MemoryLayout<pid_t>.size)
    let filled = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &list, bytes)
    return list.prefix(Int(filled) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
  }

  private static func path(of process: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(process, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return text(buffer)
  }

  private static func folder(of process: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(process, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    return withUnsafeBytes(of: info.pvi_cdir.vip_path) {
      text(Array($0.bindMemory(to: CChar.self)))
    }
  }

  private static func parent(of process: pid_t) -> pid_t {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, size) == size else { return 0 }
    return pid_t(info.pbi_ppid)
  }

  static func listeningPorts(of process: pid_t) -> [Int] {
    let bytes = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nil, 0)
    guard bytes > 0 else { return [] }
    let one = MemoryLayout<proc_fdinfo>.size
    var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / one)
    let filled = proc_pidinfo(process, PROC_PIDLISTFDS, 0, &files, bytes)
    return files.prefix(max(0, Int(filled) / one)).compactMap { file in
      guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return nil }
      var info = socket_fdinfo()
      let size = Int32(MemoryLayout<socket_fdinfo>.size)
      guard proc_pidfdinfo(process, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
        info.psi.soi_kind == SOCKINFO_TCP,
        info.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN
      else { return nil }
      return Int(
        UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped)
    }
  }

  private static func text(_ characters: [CChar]) -> String {
    String(decoding: characters.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
  }
}

/// What the files around a folder say about the project in it: a name, and how it is started.
struct Project {
  let folder: URL
  private let root: URL
  private let files = FileManager.default

  init(folder: URL) {
    self.folder = folder.standardizedFileURL
    // Up to the repository, but never as far as the home folder, which may be one itself.
    let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
    var place = self.folder
    while place.path != "/", place.path != home {
      if FileManager.default.fileExists(atPath: place.appending(path: ".git").path) { break }
      place = place.deletingLastPathComponent()
    }
    root = place.path == "/" || place.path == home ? self.folder : place
  }

  /// The project's own name, or with its repository's in front when it says nothing by itself.
  var name: String {
    let own = package(in: folder)?.name ?? folder.lastPathComponent
    let short = Self.plain(own.split(separator: "/").last.map(String.init) ?? own)
    let common = [
      "web", "app", "api", "server", "client", "frontend", "backend", "ui", "site", "www", "dev",
    ]
    guard common.contains(short) || short.isEmpty else { return short }
    let repository = Self.plain(root.lastPathComponent)
    guard root.path != folder.path, !repository.isEmpty else {
      return short.isEmpty ? "tool" : short
    }
    return short.isEmpty ? repository : String("\(repository)-\(short)".prefix(63))
  }

  /// "My App (v2)" becomes "my-app-v2".
  static func plain(_ text: String) -> String {
    let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    let words = folded.lowercased().replacing("ł", with: "l").split {
      !($0.isASCII && ($0.isLetter || $0.isNumber))
    }
    return String(words.joined(separator: "-").prefix(63)).trimmingCharacters(
      in: .init(charactersIn: "-"))
  }

  /// `pnpm dev` and its like, from the project or else from its repository.
  var start: Start? {
    for place in [folder, root] {
      guard let scripts = package(in: place)?.scripts,
        let script = ["dev", "start"].first(where: { scripts[$0] != nil })
      else { continue }
      return .command("\(runner) \(script)", folder: place.path, atLogin: false)
    }
    return nil
  }

  private var runner: String {
    let locks = [
      ("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun run"),
      ("bun.lockb", "bun run"),
    ]
    for place in [folder, root] {
      for (lock, runner) in locks
      where files.fileExists(atPath: place.appending(path: lock).path) { return runner }
    }
    return "npm run"
  }

  private struct Package: Decodable {
    var name: String?
    var scripts: [String: String]?
  }

  private func package(in folder: URL) -> Package? {
    guard let data = try? Data(contentsOf: folder.appending(path: "package.json")) else {
      return nil
    }
    return try? JSONDecoder().decode(Package.self, from: data)
  }
}
