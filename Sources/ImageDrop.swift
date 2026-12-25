import AppKit
import UniformTypeIdentifiers

enum ImageDrop {
  case file(URL), image(Data), remote(URL)

  private static let firefox = NSPasteboard.PasteboardType("org.mozilla.custom-clipdata")
  private static let webArchive = NSPasteboard.PasteboardType("com.apple.webarchive")
  static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
  static let types: [NSPasteboard.PasteboardType] =
    [.fileURL, .URL, .html, webArchive, firefox, .init(UTType.image.identifier)]
    + (CGImageSourceCopyTypeIdentifiers() as? [String] ?? []).compactMap {
      UTType($0)?.conforms(to: .image) == true ? .init($0) : nil
    }
    + promiseTypes

  init?(_ item: NSPasteboardItem) {
    guard let first = Self.representations(item).first else { return nil }
    self = first
  }

  private static func embedded(_ data: Data?) -> ImageDrop? {
    guard let data, !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetStatus(source) == .statusComplete,
      let id = CGImageSourceGetType(source) as String?, UTType(id)?.conforms(to: .image) == true
    else { return nil }
    return .image(data)
  }

  private static func inlineImage(_ text: String) -> ImageDrop? {
    guard let range = text.range(of: #"(?i)data:image/[a-z0-9.+-]+;base64,[a-z0-9+/=%]+"#,
                                 options: .regularExpression),
      let encoded = text[range].split(separator: ",").last?.removingPercentEncoding else { return nil }
    return embedded(Data(base64Encoded: encoded))
  }

  static func representations(_ item: NSPasteboardItem) -> [ImageDrop] {
    // Browsers can supply both a real image and an empty file promise.
    for type in item.types where UTType(type.rawValue)?.conforms(to: .image) == true {
      if let image = embedded(item.data(forType: type)) { return [image] }
    }
    if let data = item.data(forType: webArchive),
      let archive = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
      let resources = [archive["WebMainResource"] as? [String: Any]].compactMap { $0 }
        + (archive["WebSubresources"] as? [[String: Any]] ?? [])
      for resource in resources {
        if let image = embedded(resource["WebResourceData"] as? Data) { return [image] }
      }
    }
    // Firefox's custom drag strings are UTF-16. Never follow private attachment links in them.
    if let data = item.data(forType: firefox),
      let text = String(data: data.dropLast(data.count % 2), encoding: .utf16LittleEndian),
      let image = inlineImage(text) { return [image] }

    let link = item.string(forType: .URL)
    var src: String?
    if let html = item.string(forType: .html), html.localizedCaseInsensitiveContains("<img"),
      let doc = try? XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]) {
      src = try? doc.nodes(forXPath: "//img/@src").first?.stringValue
    }
    var results = [ImageDrop]()
    if let path = item.string(forType: .fileURL), let url = URL(string: path),
      url.isFileURL, ["", "localhost"].contains(url.host ?? ""),
      UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
      results.append(.file(url))
    }
    for value in [src, link].compactMap({ $0 }) {
      if let image = inlineImage(value) { return [image] }
      guard let url = URL(string: value.hasPrefix("//") ? "https:" + value : value),
        url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty,
        url.user == nil, url.password == nil, !host.hasPrefix("mail."), !host.hasPrefix("outlook."),
        value == src || UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
      else { continue }
      results.append(.remote(url))
      if src == link { break }
    }
    return results
  }

  static func firstImage(_ options: [ImageDrop], into history: History) async -> Incoming? {
    for option in options {
      if let image = await option.load(into: history) { return image }
    }
    return nil
  }

  private static func save(_ source: CGImageSource?, into history: History,
                           write: (URL) throws -> Void) -> Incoming? {
    guard let source, let id = CGImageSourceGetType(source) as String?, let type = UTType(id),
      type.conforms(to: .image), let ext = type.preferredFilenameExtension,
      let file = history.store(name: "Image-\(UUID().uuidString.prefix(8)).\(ext)", write: write)
    else { return nil }
    guard let image = file.thumbnail() else {
      history.discard(file)
      return nil
    }
    return Incoming(file: file, image: image)
  }

  // All promises in a drag share a destination, and one promise can deliver multiple files.
  final class PromiseFolder {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    init() throws {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                              attributes: [.posixPermissions: 0o700])
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func receive(_ file: URL, into history: History) -> Incoming? {
      guard file.isFileURL, file.deletingLastPathComponent().resolvingSymlinksInPath().path ==
        url.resolvingSymlinksInPath().path, Original(file) != nil else { return nil }
      return ImageDrop.save(CGImageSourceCreateWithURL(file as CFURL, nil), into: history) {
        try FileManager.default.moveItem(at: file, to: $0)
      }
    }
  }

  func load(into history: History) async -> Incoming? {
    switch self {
    case .file(let url):
      for delay in [0, 50, 150, 350] {
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        guard let file = Original(url), let image = file.thumbnail() else { continue }
        let kept = history.keep(Incoming(file: file, image: image))
        return kept.source == nil ? nil : kept
      }
      return nil
    case .image(let data):
      return Self.save(CGImageSourceCreateWithData(data as CFData, nil), into: history) {
        try data.write(to: $0, options: .withoutOverwriting)
      }
    case .remote(let url):
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForResource = 30
      config.httpShouldSetCookies = false
      config.urlCredentialStorage = nil
      let session = URLSession(configuration: config)
      defer { session.finishTasksAndInvalidate() }
      var request = URLRequest(url: url)
      request.setValue("image/*", forHTTPHeaderField: "Accept")
      guard let (temp, response) = try? await session.download(for: request) else { return nil }
      defer { try? FileManager.default.removeItem(at: temp) }
      guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
        response.mimeType != "text/html", let file = Original(temp), file.size <= 100_000_000
      else { return nil }
      return Self.save(CGImageSourceCreateWithURL(temp as CFURL, nil), into: history) {
        try FileManager.default.moveItem(at: temp, to: $0)
      }
    }
  }
}

extension Controller: NSWindowDelegate, NSDraggingDestination {
  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    guard !showingPage, !model.privateMode else { return [] }
    let p = sender.draggingLocation
    let hit = model.hit(CGPoint(x: p.x, y: size.height - p.y))
    let accept = hit && !GrabView.dragging && sender.draggingSourceOperationMask.contains(.copy)
    if accept { showTargets(at: CGPoint(x: p.x, y: size.height - p.y)) }
    else if model.smartDrop != nil { endDrop() }
    if model.acceptingDrop != accept { model.acceptingDrop = accept }
    if !hit && !GrabView.dragging { tray.ignoresMouseEvents = true }
    return accept ? .copy : []
  }

  func draggingExited(_ sender: NSDraggingInfo?) { endDrop() }
  func draggingEnded(_ sender: NSDraggingInfo) { endDrop() }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    defer { endDrop() }
    guard draggingUpdated(sender) == .copy else { return false }
    let target = model.smartDrop?.hovered
    if case .destinations = model.work {
      let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
      let folders = urls.filter { $0.hasDirectoryPath && !options.favorites.contains($0) }
      for folder in folders { favoriteFolder(folder) }
      if folders.isEmpty { model.warn("Drop a new folder here.") }
      return !folders.isEmpty
    }
    let accepted = importItems(sender.draggingPasteboard,
      collect: target == nil && NSEvent.modifierFlags.contains(.option), target: target)
    if accepted && preferences.bool(forKey: "dropHaptic") {
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    return accepted
  }

  func importItems(_ board: NSPasteboard, collect: Bool = false, target: SmartDrop.Target? = nil) -> Bool {
    guard let history = model.history else { return false }
    let collecting = collect || target == .collect || model.tool == .collection
    let items = board.pasteboardItems ?? []
    let hasPromises = board.availableType(from: ImageDrop.promiseTypes) != nil
    var receivers = (hasPromises ? board.readObjects(forClasses: [NSFilePromiseReceiver.self])
      as? [NSFilePromiseReceiver] ?? [] : []).makeIterator()
    var drops = [[ImageDrop]]()
    var files = [URL]()
    var promises = [(NSFilePromiseReceiver, [ImageDrop])]()
    for item in items {
      let promise = item.availableType(from: ImageDrop.promiseTypes) != nil ? receivers.next() : nil
      if promise == nil, let value = item.string(forType: .fileURL),
        let url = URL(string: value), url.isFileURL, ["", "localhost"].contains(url.host ?? ""),
        let kind = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]),
        kind.isSymbolicLink != true, kind.isDirectory == true || kind.isRegularFile == true {
        files.append(url)
        if collecting || kind.isDirectory == true || UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) != true {
          continue
        }
      }
      let options = ImageDrop.representations(item)
      if case .image = options.first {
        drops.append(options)
      } else if let promise {
        promises.append((promise, options))
      } else if !options.isEmpty {
        drops.append(options)
      }
    }
    let hint = "Copy the image, open the Inbox and press ⌘V."
    // Route local files together, preserving their order and filenames. Web drags
    // can only be routed once their promised bytes have arrived.
    let local = files.compactMap(RecentFiles.accepted)
    let destination = local.isEmpty ? target : nil
    if !local.isEmpty { routeDrop(local, to: target) }
    if collecting, !files.isEmpty {
      model.collect(local)
      if drops.isEmpty && promises.isEmpty {
        guard !local.isEmpty else { model.warn("Choose a local file or folder."); return false }
        arrivalFeedback()
        if model.tool != .collection { model.warn("Collection · \(model.collection.count) items") }
        return true
      }
    }
    if drops.isEmpty && promises.isEmpty {
      let accepted = filesArrived(files, manual: true)
      if !accepted { model.warn(files.isEmpty ? hint : "Choose a local file or folder.") }
      return accepted
    }
    if !files.isEmpty && !collecting { recentFiles.add(files) }
    if !drops.isEmpty {
      Task {
        var images = [Incoming]()
        for options in drops {
          if let image = await ImageDrop.firstImage(options, into: history) { images.append(image) }
        }
        if !images.isEmpty {
          if collecting { model.collect(images.map { $0.file.url }) }
          arrived(images, phone: false, manual: true)
          routeDrop(images.map { $0.file.url }, to: destination)
        }
        if images.count != drops.count { model.warn(hint) }
      }
    }
    guard !promises.isEmpty else { return true }
    guard let folder = try? ImageDrop.PromiseFolder() else {
      model.warn("Couldn't receive the file.")
      return !drops.isEmpty
    }
    let queue = OperationQueue()
    for (promise, fallback) in promises {
      promise.receivePromisedFiles(atDestination: folder.url, options: [:], operationQueue: queue) { url, error in
        let kept = error == nil ? folder.receive(url, into: history) : nil
        Task { @MainActor in
          if let kept {
            if collecting { self.model.collect([kept.file.url]) }
            self.arrived([kept], phone: false, manual: true)
            self.routeDrop([kept.file.url], to: destination)
          } else if let image = await ImageDrop.firstImage(fallback, into: history) {
            if collecting { self.model.collect([image.file.url]) }
            self.arrived([image], phone: false, manual: true)
            self.routeDrop([image.file.url], to: destination)
          } else {
            self.model.warn(hint)
          }
        }
      }
    }
    return true
  }
}
