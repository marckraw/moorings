import Darwin

/// Whether something on this Mac answers on a port.
public enum Probe {
  public static func answers(on port: Int) -> Bool {
    connects4(port) || connects6(port)
  }

  /// A port for a new tool: one no other tool has, and nothing answers on now. The range is one
  /// that no common tool starts in by itself.
  public static func freePort(besides tools: [Tool]) -> Int? {
    let taken = Set(tools.map(\.port))
    return (5200...5899).first { !taken.contains($0) && !answers(on: $0) }
  }

  // To an address of this same Mac a connection is made or refused at once, so nothing waits here.
  private static func connects4(_ port: Int) -> Bool {
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(port).bigEndian
    address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
    return connects(AF_INET, &address, MemoryLayout<sockaddr_in>.size)
  }

  private static func connects6(_ port: Int) -> Bool {
    var address = sockaddr_in6()
    address.sin6_family = sa_family_t(AF_INET6)
    address.sin6_port = in_port_t(port).bigEndian
    address.sin6_addr = in6addr_loopback
    return connects(AF_INET6, &address, MemoryLayout<sockaddr_in6>.size)
  }

  private static func connects<Address>(
    _ family: Int32, _ address: inout Address, _ size: Int
  ) -> Bool {
    let socket = Darwin.socket(family, SOCK_STREAM, 0)
    guard socket >= 0 else { return false }
    defer { close(socket) }
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(socket, $0, socklen_t(size)) == 0
      }
    }
  }
}
