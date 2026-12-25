import SwiftUI

struct CommandView: View {
  @ObservedObject var m: Model
  let host: Controller
  @ObservedObject var options: ToolPreferences
  let urls: [URL]
  @State private var query = ""
  @FocusState private var focus: Bool

  private var commands: [TrayCommand] {
    let matches = TrayCommand.allCases.filter { command in
      #if !TRAY_WEBP
        if command == .workflow { return false }
      #endif
      let terms: String
      switch command {
      case .batch: terms = "rename resize archive compress combine stitch"
      case .video: terms = "trim compress gif audio extraction movie"
      case .text: terms = "ocr copy"
      case .settings: terms = "preferences toolbar smart drop automatic naming snap"
      case .workflow: terms = "workflow"
      default: terms = ""
      }
      return (query.isEmpty || (command.rawValue + " " + terms).localizedStandardContains(query))
        && (command != .undo || m.undoAction != nil)
    }
    return matches.filter { $0.available(for: urls) } + matches.filter { !$0.available(for: urls) }
  }

  var body: some View {
    let choices = commands
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Button { host.closeWork() } label: {
          Image(systemName: "chevron.left").frame(width: 25, height: 30)
        }.accessibilityLabel("Back to Tray")
        TextField("Find a command", text: $query).textFieldStyle(.plain).focused($focus)
          .font(.system(size: 15, weight: .medium)).autocorrectionDisabled()
          .onChange(of: query) { options.cursor = 0 }
          .onSubmit { if choices.indices.contains(options.cursor) { host.perform(choices[options.cursor], on: urls) } }
        Button { host.openWork(.settings) } label: {
          Image(systemName: "slider.horizontal.3").frame(width: 26, height: 28)
        }.help("Customize Tray").accessibilityLabel("Customize Tray")
      }.padding(.horizontal, 14).frame(height: 50)
      Divider().padding(.horizontal, 14)
      HStack {
        Text(verbatim: urls.count > 1 ? "\(urls.count) items" : urls.first?.lastPathComponent ?? "Tray")
          .lineLimit(1).truncationMode(.middle)
        Spacer()
        Text("Pin to toolbar").fixedSize()
      }.font(.system(size: 11, weight: .medium)).foregroundStyle(m.theme.ink.opacity(0.7))
        .padding(.horizontal, 20).frame(height: 31)
      if choices.isEmpty {
        Text("No matching commands for this selection.").font(.callout).multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 2) {
              ForEach(choices.indices, id: \.self) { i in
                let command = choices[i]
                let pinned = options.shortcuts.contains(command)
                HStack(spacing: 0) {
                  Button { host.perform(command, on: urls) } label: {
                    HStack(spacing: 10) {
                      Image(systemName: command.icon).foregroundStyle(m.theme.accent).frame(width: 23)
                      Text(command.rawValue).font(.system(size: 13, weight: .medium))
                      Spacer()
                      if !command.available(for: urls) {
                        Image(systemName: "chevron.right").font(.caption).opacity(0.6)
                      } else if i == options.cursor { Image(systemName: "return").opacity(0.6).font(.caption) }
                    }.padding(.horizontal, 10).frame(height: 37).contentShape(Rectangle())
                  }
                  Button {
                    if pinned { options.shortcuts.removeAll { $0 == command } }
                    else if options.shortcuts.count < 5 { options.shortcuts.append(command) }
                    else { m.warn("Unpin a toolbar action first. You can keep five.") }
                  } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 12))
                      .foregroundStyle(pinned ? m.theme.accent : m.theme.ink.opacity(0.58)).frame(width: 38, height: 34)
                  }.accessibilityLabel((pinned ? "Unpin " : "Pin ") + command.rawValue)
                }.background(m.theme.accent.opacity(i == options.cursor ? 0.17 : 0), in: .rect(cornerRadius: 11))
                  .id(i).onHover { if $0 { options.cursor = i } }
              }
            }.padding(.horizontal, 11)
          }
          .onChange(of: options.cursor) { _, value in
            if value < 0 { options.cursor = choices.count - 1 }
            else if value >= choices.count { options.cursor = 0 }
            else { proxy.scrollTo(value) }
          }
        }
      }
    }.buttonStyle(.plain).onAppear { options.cursor = 0; focus = true }
  }
}

struct ActionToolbar: View {
  @ObservedObject var m: Model
  @ObservedObject var options: ToolPreferences
  let host: Controller
  var body: some View {
    if !options.shortcuts.isEmpty {
      HStack(spacing: 9) {
        ForEach(options.shortcuts, id: \.self) { action in
          Button { host.perform(action, on: host.actionItems) } label: {
            Image(systemName: action.icon).font(.system(size: 14, weight: .medium))
              .frame(width: 39, height: 29).background(m.theme.accent.opacity(0.12), in: Capsule())
          }.help(action.rawValue).accessibilityLabel(action.rawValue)
        }
      }.buttonStyle(Tactile()).foregroundStyle(m.theme.accent).padding(.bottom, 8)
    }
  }
}

struct CustomizeTray: View {
  @ObservedObject var m: Model
  @ObservedObject var options: ToolPreferences

  var body: some View {
    VStack(spacing: 0) {
      WorkHeader(m: m, title: "Customize Tray")
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          Toggle("Smart Drop", isOn: $options.smart)
          Toggle("Snap to screen edges", isOn: $options.snapping)
          Toggle("Suggest screenshot names", isOn: $options.naming)
            .onChange(of: options.naming) {
              if !options.naming { m.suggestedNames.removeAll() }
            }
          Text("Suggestions for new screenshots stay on this Mac. Save a named copy in the editor to use one as a filename.")
            .font(.caption).foregroundStyle(m.theme.ink.opacity(0.72))
          Divider()
          Button { m.host?.togglePrivacy() } label: {
            Label("Hide previews for screen sharing", systemImage: "lock.shield")
          }
          Button { m.host?.openWork(.commands(m.host?.actionItems ?? [])) } label: {
            Label("Pin up to five actions in Commands", systemImage: "pin")
          }
          if !options.shortcuts.isEmpty, let host = m.host {
            ActionToolbar(m: m, options: options, host: host)
            Button("Clear toolbar") { options.shortcuts = [] }.foregroundStyle(m.theme.accent)
          }
          Divider()
          Button { m.host?.openWork(.destinations([])) } label: {
            Label("Quick Destinations", systemImage: TrayCommand.destinations.icon)
          }
          Button { m.host?.openWork(.storage) } label: {
            Label("Storage & Cleanup", systemImage: TrayCommand.storage.icon)
          }
        }.toggleStyle(.switch).controlSize(.small).buttonStyle(.plain)
          .font(.system(size: 13, weight: .medium)).padding(20)
      }
    }
  }
}

struct TrayEmptyState: View {
  let m: Model
  let icon: String
  let title: String
  let detail: String
  var body: some View {
    VStack(spacing: 9) {
      Image(systemName: icon).font(.system(size: 26, weight: .medium))
        .foregroundStyle(m.theme.accent).frame(width: 62, height: 55)
        .background(m.theme.accent.opacity(0.12), in: .rect(cornerRadius: 17))
        .padding(.bottom, 4).accessibilityHidden(true)
      Text(title).font(.system(size: 15, weight: .semibold))
      Text(detail).font(.system(size: 12)).foregroundStyle(m.theme.ink.opacity(0.74))
      Button("Browse commands  ⌘K") { m.host?.openWork(.commands([])) }
        .font(.system(size: 12, weight: .semibold)).foregroundStyle(m.theme.accent)
        .buttonStyle(Tactile()).padding(.top, 10)
    }.foregroundStyle(m.theme.ink).multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// Global commands also work when the current tab has no compatible selection.
struct CommandPicker: View {
  @ObservedObject var m: Model
  @ObservedObject var files: RecentFiles
  let command: TrayCommand

  var body: some View {
    let shots = m.all
    var seen = Set<URL>()
    let urls = (shots.map { $0.file.url } + files.urls).filter {
      seen.insert($0).inserted && command.available(for: [$0])
    }
    VStack(spacing: 0) {
      WorkHeader(m: m, title: command.rawValue)
      if urls.isEmpty {
        TrayEmptyState(m: m, icon: command.icon, title: "No matching items",
          detail: command == .video ? "Drop a recording on Tray to get started." : "Add a compatible file to Tray first.")
      } else {
        Text("Choose an item").font(.callout).foregroundStyle(m.theme.ink.opacity(0.7)).padding(.bottom, 7)
        ScrollView {
          LazyVStack(spacing: 3) {
            ForEach(urls, id: \.self) { url in
              let shot = shots.first { $0.file.url == url }
              Button { m.host?.perform(command, on: [url]) } label: {
                HStack(spacing: 10) {
                  Image(nsImage: shot?.preview ?? FileIcon.image(for: url)).resizable().scaledToFit()
                    .frame(width: 39, height: 32).clipShape(.rect(cornerRadius: 6))
                  Text(verbatim: m.suggestedNames[url] ?? url.lastPathComponent)
                    .lineLimit(1).truncationMode(.middle).font(.system(size: 13, weight: .medium))
                  Spacer()
                  Image(systemName: "chevron.right").font(.caption)
                }.padding(.horizontal, 11).frame(height: 47)
                  .background(m.theme.ink.opacity(0.055), in: .rect(cornerRadius: 12))
              }.buttonStyle(Tactile())
            }
          }.padding(.horizontal, 13)
        }
      }
    }
  }
}
