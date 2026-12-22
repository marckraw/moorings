import MooringsCore
import SwiftUI

/// What runs on this Mac without a name, each a click away from one; and the same by hand.
struct AddPage: View {
  let harbour: Harbour
  let onDone: () -> Void

  @State private var name = ""
  @State private var port = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Caption("Running now")
      running
      Divider().padding(.horizontal, 14).padding(.vertical, 8)
      Caption("By name and port")
      form
    }
    .task {
      while !Task.isCancelled {
        await harbour.lookForUnnamed()
        try? await Task.sleep(for: .seconds(3))
      }
    }
  }

  @ViewBuilder private var running: some View {
    if let unnamed = harbour.unnamed {
      if unnamed.isEmpty {
        Text("Nothing without a name. Start a tool and it shows up here.")
          .font(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 14).padding(.vertical, 6)
      } else if unnamed.count > 6 {
        ScrollView { rows(unnamed) }.frame(height: 270)
      } else {
        rows(unnamed)
      }
    } else {
      ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 12)
    }
  }

  private func rows(_ unnamed: [Found]) -> some View {
    VStack(spacing: 0) {
      ForEach(unnamed) { found in
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 1) {
            Text(found.suggestedName).fontWeight(.medium).lineLimit(1)
            Text("\(found.program), port \(String(found.port))")
              .font(.caption).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer(minLength: 8)
          Button("Add") { Task { await harbour.add(found) } }
            .controlSize(.small).disabled(harbour.isBusy)
            .accessibilityLabel("Add \(found.suggestedName), port \(String(found.port))")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .help((found.folder as NSString).abbreviatingWithTildeInPath)
      }
    }
  }

  private var form: some View {
    let entry = Entry(name: name, port: port)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        TextField("Name", text: $name, prompt: Text("my-tool"))
        TextField("Port", text: $port, prompt: Text("5183")).frame(width: 64)
        Button("Add") { add(entry) }.disabled(entry.tool == nil || harbour.isBusy)
      }
      .textFieldStyle(.roundedBorder)
      .labelsHidden()
      EntryHint(entry: entry)
    }
    .padding(.horizontal, 14)
    .padding(.top, 4)
    .padding(.bottom, 14)
    .onSubmit { add(entry) }
  }

  private func add(_ entry: Entry) {
    guard let tool = entry.tool else { return }
    Task { if await harbour.add(tool) { onDone() } }
  }
}

/// A name and a port as they are typed: a tool, a reason why not, or not finished yet.
struct Entry {
  let result: Result<Tool, any Error>?

  init(name: String, port: String, start: Start? = nil) {
    guard !name.isEmpty, let number = Int(port) else {
      result = nil
      return
    }
    result = Result { try Tool(name: name, port: number, start: start) }
  }

  var tool: Tool? { try? result?.get() }
}

struct EntryHint: View {
  let entry: Entry

  var body: some View {
    Group {
      switch entry.result {
      case .success(let tool): Text(tool.host).foregroundStyle(.secondary)
      case .failure(let error): Text(error.localizedDescription).foregroundStyle(.red)
      case nil: Text("The name goes in front of .localhost").foregroundStyle(.secondary)
      }
    }
    .font(.caption)
    .fixedSize(horizontal: false, vertical: true)
  }
}

struct Caption: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text).font(.subheadline).foregroundStyle(.secondary)
      .padding(.horizontal, 14).padding(.vertical, 2)
      .accessibilityAddTraits(.isHeader)
  }
}
