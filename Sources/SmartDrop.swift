import SwiftUI

struct SmartDrop: Equatable {
  enum Target: Equatable {
    case save, collect, compress, edit, favorite(URL)
    var title: String {
      switch self {
      case .save: "Save"
      case .collect: "Collect"
      case .compress: "Compress"
      case .edit: "Edit"
      case .favorite(let url): url.lastPathComponent
      }
    }
    var icon: String {
      switch self {
      case .save: "tray.and.arrow.down"
      case .collect: "square.stack.3d.up"
      case .compress: "arrow.down.right.and.arrow.up.left"
      case .edit: "pencil.tip"
      case .favorite: "folder.fill"
      }
    }
  }
  let frame: CGRect
  let favorites: [URL]
  var hovered: Target?

  @MainActor init(model: Model, folders: [URL]) {
    let dock = model.dockFrame
    favorites = Array(folders.prefix(3))
    let height: CGFloat = favorites.isEmpty ? 127 : 169
    let bottom = model.mode == 2 ? model.inboxFrame.maxY - model.footerHeight - 8 : dock.minY - 7
    frame = CGRect(x: model.inboxFrame.maxX - 286, y: bottom - height, width: 280, height: height)
  }

  func contains(_ p: CGPoint) -> Bool {
    frame.insetBy(dx: -8, dy: -10).contains(p)
  }

  var regions: [(Target, CGRect)] {
    let items: [Target] = [.save, .collect, .compress, .edit]
    var cells = items.enumerated().map { i, action in
      (action, CGRect(x: frame.minX + 10 + CGFloat(i % 2) * 133,
                      y: frame.minY + 10 + CGFloat(i / 2) * 56, width: 127, height: 51))
    }
    for (i, folder) in favorites.enumerated() {
      let w = 266 / CGFloat(favorites.count)
      cells.append((.favorite(folder), CGRect(x: frame.minX + 10 + w * CGFloat(i), y: frame.minY + 122,
                                            width: w - 6, height: 37)))
    }
    return cells
  }

  func target(_ p: CGPoint) -> Target? { regions.first { $0.1.contains(p) }?.0 }
}

struct DropTargets: View {
  let drop: SmartDrop
  let theme: TrayTheme
  var body: some View {
    let cells = drop.regions
    ZStack(alignment: .topLeading) {
      ThemePanel(theme: theme, compact: true)
      ForEach(cells.indices, id: \.self) { i in
        let item = cells[i].0, rect = cells[i].1, active = item == drop.hovered
        HStack(spacing: 6) {
          Image(systemName: item.icon).foregroundStyle(theme.accent)
          Text(verbatim: item.title).lineLimit(1).truncationMode(.middle)
        }.font(.system(size: i < 4 ? 13 : 11, weight: .semibold)).foregroundStyle(theme.ink)
          .frame(width: rect.width, height: rect.height)
          .background(theme.accent.opacity(active ? 0.29 : 0.09), in: .rect(cornerRadius: 12))
          .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.accent.opacity(active ? 0.8 : 0.1)))
          .offset(x: rect.minX - drop.frame.minX, y: rect.minY - drop.frame.minY)
      }
    }.frame(width: drop.frame.width, height: drop.frame.height)
      .allowsHitTesting(false)
  }
}

extension Controller {
  func showTargets(at p: CGPoint) {
    guard options.smart, !model.privateMode, model.work == nil, model.imageSession == nil,
      model.tool == nil, !model.unfolded, model.popup == nil else { return }
    // The tray handle is always a normal drop target. Slide off it to pick an action.
    guard model.smartDrop != nil || model.overDock(p) else { return }
    var drop = model.smartDrop ?? SmartDrop(model: model, folders: options.favorites)
    drop.hovered = drop.target(p)
    if model.smartDrop != drop {
      withAnimation(model.small) { model.smartDrop = drop }
      if drop.hovered != nil && preferences.bool(forKey: "dropHaptic") {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
      }
    }
  }

  func endDrop() {
    model.acceptingDrop = false
    if model.smartDrop != nil { withAnimation(model.small) { model.smartDrop = nil } }
  }

  func routeDrop(_ urls: [URL], to target: SmartDrop.Target?) {
    guard let target, let first = urls.first else { return }
    switch target {
    case .save, .collect: break
    case .favorite(let folder): sendCopies(urls, to: folder)
    case .compress: perform(.compress, on: urls)
    case .edit:
      if urls.count > 1 { openWork(.batch(urls)) }
      else if FileIcon(first) == .photo { editImage(first) }
      else if FileIcon(first) == .video { openWork(.video(first)) }
      else { preview(first) }
    }
  }

  func favoriteFolder(_ url: URL) {
    do {
      try options.toggleFolder(url)
      model.warn(options.favorites.contains(url) ? "Added to Quick Destinations" : "Destination removed")
    } catch { model.warn("Choose a local folder you can access.") }
  }

  func sendCopies(_ urls: [URL], to folder: URL) {
    guard !urls.isEmpty else { return }
    Task {
      let count = await Task.detached(priority: .userInitiated) { () -> Int in
        urls.reduce(0) { copied, source in
          do { try Self.copyToFolder(source, folder); return copied + 1 }
          catch { return copied }
        }
      }.value
      if count > 0 { arrivalFeedback() }
      model.warn(count == urls.count ? "Copied \(count) to \(folder.lastPathComponent)" :
                 "Copied \(count) of \(urls.count). Check folder access.")
    }
  }

  nonisolated static func copyToFolder(_ source: URL, _ target: URL) throws {
    let fm = FileManager.default
    let dir = target.resolvingSymlinksInPath().standardizedFileURL
    let input = source.resolvingSymlinksInPath().standardizedFileURL
    let info = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .volumeIsLocalKey])
    guard target.isFileURL, source.isFileURL, !input.lastPathComponent.isEmpty,
          info.isDirectory == true, info.isSymbolicLink == false, info.volumeIsLocal == true,
          try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
          !dir.pathComponents.starts(with: input.pathComponents)
    else { throw CocoaError(.fileWriteInvalidFileName) }
    let ext = input.pathExtension
    let stem = input.deletingPathExtension().lastPathComponent
    for n in 1...1000 {
      let name = n == 1 ? input.lastPathComponent : stem + " \(n)" + (ext.isEmpty ? "" : "." + ext)
      let output = dir.appending(path: name)
      if fm.fileExists(atPath: output.path) { continue }
      try fm.copyItem(at: input, to: output)
      return
    }
    throw CocoaError(.fileWriteFileExists)
  }
}

struct DestinationView: View {
  @ObservedObject var m: Model
  @ObservedObject var options: ToolPreferences
  let urls: [URL]
  var body: some View {
    VStack(spacing: 0) {
      WorkHeader(m: m, title: "Quick Destinations")
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text("Drop a folder here to add it. Your first three destinations also appear in Smart Drop.")
            .font(.callout).lineSpacing(2).foregroundStyle(m.theme.ink.opacity(0.78))
          if !urls.isEmpty {
            Text(verbatim: urls.count == 1 ? "Copy " + urls[0].lastPathComponent + " to" : "Copy \(urls.count) items to")
              .lineLimit(1).truncationMode(.middle).font(.subheadline.bold())
          }
          ForEach(options.favorites, id: \.self) { folder in
            HStack {
              Button { m.host?.sendCopies(urls, to: folder) } label: {
                HStack {
                  Image(systemName: "folder.fill").foregroundStyle(m.theme.accent)
                  VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: folder.lastPathComponent)
                    Text(verbatim: folder.deletingLastPathComponent().lastPathComponent)
                      .font(.caption).foregroundStyle(m.theme.ink.opacity(0.68))
                  }.lineLimit(1).truncationMode(.middle)
                  Spacer()
                }.contentShape(Rectangle())
              }.disabled(urls.isEmpty).help(folder.path)
              Button { m.host?.favoriteFolder(folder) } label: {
                Image(systemName: "xmark").frame(width: 26, height: 26)
              }.accessibilityLabel("Remove destination")
            }.padding(9).background(m.theme.ink.opacity(0.06), in: .rect(cornerRadius: 13))
          }
          let folders = m.host?.recentFiles.urls.filter { $0.hasDirectoryPath && !options.favorites.contains($0) } ?? []
          if !folders.isEmpty {
            Text("Recent folders").font(.subheadline.bold())
            ForEach(folders.prefix(10), id: \.self) { folder in
              Button { m.host?.favoriteFolder(folder) } label: {
                Label(folder.lastPathComponent, systemImage: "plus.circle").lineLimit(1)
              }.foregroundStyle(m.theme.accent)
            }
          }
        }.padding(16).font(.system(size: 13, weight: .medium)).buttonStyle(.plain)
      }
    }
  }
}
