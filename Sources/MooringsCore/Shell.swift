import Foundation

public struct CommandFailed: LocalizedError {
  let command: String
  let output: String
  public var errorDescription: String? { "\(command) failed: \(output)" }
}

/// Runs a program and answers what it printed.
enum Shell {
  @discardableResult
  static func run(_ program: String, _ arguments: String...) throws -> String {
    try run(program, arguments)
  }

  @discardableResult
  static func run(_ program: String, _ arguments: [String]) throws -> String {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      let command = ([URL(filePath: program).lastPathComponent] + arguments).joined(separator: " ")
      throw CommandFailed(
        command: command, output: output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return output
  }
}
