import CLaunchSockets
import Foundation
import MooringsCore

// launchd opens ports 80 and 443 on this Mac's own addresses only, starts this program and hands
// it the sockets. An ordinary program can't do that itself: macOS lets it take those ports for
// every network or not at all. This gives the sockets the numbers Caddy's configuration names,
// and then becomes Caddy, so launchd looks after Caddy directly.

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data("moorings-router: \(message)\n".utf8))
  exit(1)
}

func sockets(named name: String, wanted: Int) -> [Int32] {
  var found = [Int32](repeating: -1, count: 8)
  let count = moorings_launchd_sockets(name, &found, found.count)
  guard count >= 0 else {
    fail(
      "launchd gave no “\(name)” sockets (\(String(cString: strerror(-count)))). It has to be started by launchd: moorings install"
    )
  }
  guard count == wanted else { fail("expected \(wanted) “\(name)” sockets, got \(count)") }
  return Array(found.prefix(Int(count)))
}

let given =
  sockets(named: "http", wanted: CaddyConfig.httpSockets.count)
  + sockets(named: "https", wanted: CaddyConfig.httpsSockets.count)
let numbers = CaddyConfig.httpSockets + CaddyConfig.httpsSockets

// First out of the way, then into place: a socket may already sit on a number another one needs.
let aside = given.map { fcntl($0, F_DUPFD_CLOEXEC, 64) }
for (socket, number) in zip(aside, numbers) {
  guard socket >= 0, dup2(socket, number) == number else { fail("could not place a socket") }
}

guard let caddy = Paths.program("caddy") else { fail("Caddy is not installed: brew install caddy") }
let arguments = [caddy.path, "run", "--config", Paths.caddyConfig.path]
var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
execv(caddy.path, &argv)
fail("could not start Caddy: \(String(cString: strerror(errno)))")
