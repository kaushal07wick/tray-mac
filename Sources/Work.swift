import SwiftUI

enum WorkPage: Hashable {
  case commands([URL]), pick(TrayCommand), settings, preview(URL, TrayCommand? = nil), destinations([URL])
  case batch([URL]), compress([URL]), workflow([URL]), video(URL)
  case folders, duplicates, storage, snippets

  var holdsFocus: Bool {
    switch self {
    case .batch, .compress, .workflow, .video, .destinations, .snippets: true
    default: false
    }
  }
}

@MainActor final class ToolPreferences: ObservableObject {
  private let defaults: UserDefaults
  @Published var cursor = 0
  @Published var shortcuts: [TrayCommand] {
    didSet { defaults.set(shortcuts.map(\.rawValue), forKey: "toolbar") }
  }
  @Published var favorites: [URL] = []
  @Published var naming: Bool { didSet { defaults.set(naming, forKey: "suggestNames") } }
  @Published var snapping: Bool { didSet { defaults.set(snapping, forKey: "snapTray") } }
  @Published var smart: Bool { didSet { defaults.set(smart, forKey: "smartDrop") } }
  init(_ defaults: UserDefaults) {
    self.defaults = defaults
    shortcuts = (defaults.stringArray(forKey: "toolbar") ?? []).compactMap(TrayCommand.init(rawValue:))
    naming = defaults.bool(forKey: "suggestNames")
    snapping = defaults.object(forKey: "snapTray") as? Bool ?? true
    smart = defaults.object(forKey: "smartDrop") as? Bool ?? true
    let bookmarks = defaults.array(forKey: "favoriteFolders") as? [Data] ?? []
    favorites = bookmarks.compactMap { data in
      var stale = false
      guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                               bookmarkDataIsStale: &stale), let valid = RecentFiles.accepted(url),
            valid.hasDirectoryPath else { return nil }
      return valid
    }
  }

  func toggleFolder(_ url: URL) throws {
    var next = favorites
    if let i = next.firstIndex(of: url.resolvingSymlinksInPath()) { next.remove(at: i) }
    else {
      guard (try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).isPackage != true,
        url.hasDirectoryPath, let valid = RecentFiles.accepted(url) else { throw CocoaError(.fileReadUnknown) }
      next.insert(valid, at: 0)
    }
    defaults.set(try next.map { try $0.bookmarkData(options: .withoutImplicitSecurityScope) }, forKey: "favoriteFolders")
    favorites = next
  }
}

extension Controller {
  var actionItems: [URL] {
    if let selected = model.fileSelection { return selected }
    if model.choosing { return model.chosen.map { $0.file.url } }
    if let session = model.imageSession { return [session.url] }
    if case .preview(let url, _) = model.work { return [url] }
    if model.tool == .collection { return model.collection }
    if let url = model.focusedFile { return [url] }
    if let hot = model.hot, let shot = model.all.first(where: { $0.id == hot }) { return [shot.file.url] }
    if model.filter == .files { return Array(recentFiles.urls.prefix(1)) }
    return model.lines.first?.shots.prefix(1).map { $0.file.url } ?? []
  }

  func openWork(_ page: WorkPage) {
    guard !model.privateMode, !showingPage else { return }
    if trayHidden { toggleTrayVisibility() }
    if model.mode != 2 { model.show() }
    if model.imageSession?.editing == false { model.imageSession = nil }
    model.popup = nil
    withAnimation(model.small) { model.work = page }
    tray?.makeKeyAndOrderFront(nil)
  }

  func closeWork() {
    withAnimation(model.small) { model.work = nil }
  }

  @objc func togglePrivacy() {
    model.privateMode.toggle()
    preferences.set(model.privateMode, forKey: "privateMode")
    model.smartDrop = nil
    model.fold(collapseStack: true)
    model.latestID = nil
    model.latestFile = nil
    model.departing = nil
    model.notice = nil
    item?.menu = trayMenu()
  }

  func preview(_ url: URL) {
    if let shot = model.all.first(where: { $0.file.url == url || $0.stored.url == url }) {
      show(shot)
    } else {
      openWork(.preview(url))
    }
  }

  func suggestNames(_ items: [Incoming]) {
    guard options.naming else { return }
    let retained = Set(model.all.flatMap { [$0.stored.url, $0.file.url] })
    model.suggestedNames = model.suggestedNames.filter { retained.contains($0.key) }
    nameTask = Task { [weak self, previous = nameTask] in
      await previous?.value
      for item in items {
        guard let self, self.options.naming, !self.model.privateMode, !Task.isCancelled else { return }
        let file = item.file
        let full = await Task.detached(priority: .utility) { file.thumbnail(limit: 1400) }.value
        guard let stem = await ImageIntelligence.filename(full ?? item.image), self.options.naming,
          file.current, self.model.all.contains(where: { $0.stored == file }) else { continue }
        let name = stem + "." + file.url.pathExtension
        self.model.suggestedNames[file.url] = name
        if let source = item.source { self.model.suggestedNames[source.url] = name }
      }
    }
  }

  func perform(_ command: TrayCommand, on urls: [URL]) {
    if !command.available(for: urls) { openWork(.pick(command)); return }
    if case .commands = model.work { model.work = nil }
    switch command {
    case .search: openTool(.search)
    case .clipboard: openTool(.clipboard)
    case .collection: openTool(.collection)
    case .pinned: openTool(.pinned)
    case .snippets: openWork(.snippets)
    case .folders: openWork(.folders)
    case .duplicates: openWork(.duplicates)
    case .storage: openWork(.storage)
    case .settings: openWork(.settings)
    case .privacy: togglePrivacy()
    case .undo: model.undoRemoval()
    case .destinations: openWork(.destinations(urls))
    default:
      guard let url = urls.first else { return }
      let image = FileIcon(url) == .photo
      switch command {
      case .preview: preview(url)
      case .batch: openWork(.batch(urls))
      case .workflow: openWork(.workflow(urls))
      case .video: openWork(.video(url))
      case .compress:
        if urls.count == 1 && image { editImage(url, export: true) }
        else if urls.count == 1 && FileIcon(url) == .video { openWork(.video(url)) }
        else { openWork(.compress(urls)) }
      case .markup: editImage(url)
      case .cutout: editImage(url, action: .cutout)
      case .text: editImage(url, action: .text)
      case .redact: editImage(url, action: .redact)
      case .name: editImage(url, action: .name)
      case .summary, .translate:
        if image { editImage(url, action: command == .summary ? .summary : .translate) }
        else { openWork(.preview(url, command)) }
      default: break
      }
    }
  }
}

enum TrayCommand: String, CaseIterable {
  case preview = "Quick Look", batch = "Batch, ZIP & Stitch", compress = "Compress or Convert"
  case text = "Extract Text", cutout = "Remove Background", redact = "Redact Sensitive Text"
  case markup = "Quick Markup", summary = "Summarize", translate = "Translate", name = "Suggest Filename"
  case video = "Video Tools", workflow = "Resize, WebP & Copy", destinations = "Quick Destinations"
  case folders = "Smart Folders", duplicates = "Find Duplicates", snippets = "Snippets"
  case search = "Search", pinned = "Pinned", collection = "Collections", clipboard = "Clipboard"
  case undo = "Undo Removal", privacy = "Privacy Mode", storage = "Storage & Cleanup", settings = "Customize Tray"

  var icon: String {
    switch self {
    case .preview: "eye"
    case .batch: "square.grid.2x2"
    case .compress: "arrow.down.right.and.arrow.up.left"
    case .text: "text.viewfinder"
    case .cutout: "person.crop.rectangle"
    case .redact: "eye.slash"
    case .markup: "pencil.tip"
    case .summary: "text.alignleft"
    case .translate: "translate"
    case .name: "character.cursor.ibeam"
    case .video: "film"
    case .workflow: "bolt"
    case .destinations: "folder.badge.plus"
    case .folders: "folder.badge.gearshape"
    case .duplicates: "square.on.square"
    case .snippets: "text.quote"
    case .search: "magnifyingglass"
    case .collection: "square.stack.3d.up"
    case .clipboard: "doc.on.clipboard"
    case .pinned: "pin"
    case .undo: "arrow.uturn.backward"
    case .privacy: "lock.shield"
    case .storage: "internaldrive"
    case .settings: "slider.horizontal.3"
    }
  }

  var needsItem: Bool {
    switch self {
    case .preview, .batch, .compress, .text, .cutout, .redact, .markup, .summary, .translate,
      .name, .video, .workflow: true
    default: false
    }
  }

  func available(for urls: [URL]) -> Bool {
    if !needsItem { return true }
    guard let first = urls.first else { return false }
    switch self {
    case .batch, .preview: return true
    case .workflow:
      #if TRAY_WEBP
        return urls.allSatisfy { Folders.isImage($0) && !$0.hasDirectoryPath }
      #else
        return false
      #endif
    case .video: return urls.count == 1 && FileIcon(first) == .video
    case .compress: return true
    case .summary, .translate: return urls.count == 1 && [.photo, .pdf, .document, .code, .data].contains(FileIcon(first))
    default: return urls.count == 1 && FileIcon(first) == .photo
    }
  }
}

struct WorkView: View {
  @ObservedObject var m: Model
  let host: Controller
  let page: WorkPage

  @ViewBuilder var body: some View {
    Group {
      switch page {
      case .commands(let urls): CommandView(m: m, host: host, options: host.options, urls: urls)
      case .pick(let command): CommandPicker(m: m, files: host.recentFiles, command: command)
      case .settings: CustomizeTray(m: m, options: host.options)
      case .preview(let url, let initial): FilePreview(m: m, url: url, initial: initial).id(page)
      case .destinations(let urls): DestinationView(m: m, options: host.options, urls: urls)
      case .video(let url): VideoView(m: m, url: url).id(url)
      case .batch(let urls), .compress(let urls), .workflow(let urls):
        BatchView(m: m, urls: urls, workflow: page == .workflow(urls), compress: page == .compress(urls)).id(page)
      case .folders, .duplicates, .storage, .snippets:
        LibraryView(m: m, page: page)
      }
    }.foregroundStyle(m.theme.ink).tint(m.theme.accent)
      .frame(width: 360, height: m.galleryHeight)
  }
}

struct WorkHeader: View {
  @ObservedObject var m: Model
  let title: String
  var body: some View {
    HStack {
      Button { m.host?.closeWork() } label: {
        Image(systemName: "chevron.left").frame(width: 26, height: 30)
      }.accessibilityLabel("Back to Tray")
      Text(verbatim: title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
      Spacer()
      MoreButton(m: m)
    }.padding(.horizontal, 12).frame(height: 47).buttonStyle(Tactile())
  }
}
