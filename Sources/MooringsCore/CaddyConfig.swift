import Foundation

/// What the router tells Caddy. The listeners are sockets launchd already opened, given by number.
public enum CaddyConfig {
  /// The numbers the router gives launchd's sockets before it becomes Caddy: IPv4, then IPv6.
  public static let httpSockets: [Int32] = [3, 4]
  public static let httpsSockets: [Int32] = [5, 6]

  public static func make(for tools: [Tool], certificate: URL, key: URL) throws -> Data {
    // Spelled out as text: where any value will do, Swift takes `url.path` for its method.
    let files: (certificate: String, key: String) = (certificate.path, key.path)
    let config: [String: Any] = [
      // The control door is a file only your user can open, not a port. A change goes through it
      // without a restart, so no name stops working for the others' sake.
      "admin": [
        "listen": "unix/\(Paths.control.path(percentEncoded: false))|0600",
        "config": ["persist": false],
      ],
      "logging": ["logs": ["default": ["level": "WARN"]]],
      "storage": [
        "module": "file_system",
        "root": Paths.folder.appending(path: "caddy").path(percentEncoded: false),
      ],
      "apps": [
        "http": [
          "servers": [
            "http": server(
              on: httpSockets, protocols: ["h1"], routes: tools.map(redirect) + [unknown]),
            "https": server(
              on: httpsSockets, protocols: ["h1", "h2"], routes: tools.map(proxy) + [unknown]
            )
            .merging(
              ["tls_connection_policies": [[String: Any]()], "errors": ["routes": [notRunning]]]
            ) { $1 },
          ]
        ],
        "tls": [
          "certificates": ["load_files": [["certificate": files.certificate, "key": files.key]]]
        ],
      ],
    ]
    return try JSONSerialization.data(
      withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  }

  private static func server(
    on sockets: [Int32], protocols: [String], routes: [[String: Any]]
  ) -> [String: Any] {
    [
      "listen": sockets.map { "fd/\($0)" },
      "protocols": protocols,
      "automatic_https": ["disable": true],
      "routes": routes,
    ]
  }

  private static func proxy(_ tool: Tool) -> [String: Any] {
    // "localhost", not an address: some servers listen on IPv4 only and others on IPv6 only.
    route(
      tool.host, ["handler": "reverse_proxy", "upstreams": [["dial": "localhost:\(tool.port)"]]])
  }

  private static func redirect(_ tool: Tool) -> [String: Any] {
    route(
      tool.host,
      [
        "handler": "static_response", "status_code": 307,
        "headers": ["Location": ["https://\(tool.host){http.request.uri}"]],
      ])
  }

  private static func route(_ host: String, _ handler: [String: Any]) -> [String: Any] {
    ["match": [["host": [host]]], "handle": [handler], "terminal": true]
  }

  /// Only registered names go anywhere. A stranger's page that points its own name at this Mac
  /// gets this, not a tool.
  private static var unknown: [String: Any] {
    ["handle": [text(404, "No tool is registered under this name.")]]
  }

  private static var notRunning: [String: Any] {
    let words = "{http.request.host} is registered, but nothing answers on its port. Is it running?"
    return ["handle": [text(502, words)]]
  }

  private static func text(_ status: Int, _ body: String) -> [String: Any] {
    [
      "handler": "static_response", "status_code": status, "body": body + "\n",
      "headers": ["Content-Type": ["text/plain; charset=utf-8"]],
    ]
  }
}
