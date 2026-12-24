import AppKit
import ImageIO
import UniformTypeIdentifiers

// Never derive clipboard pixels from the display image. Offer the source UTI
// first, then a lossless compatibility representation, then the file itself.
enum Transfer {
  struct Payload: Sendable {
    let file: Original
    let type: String
    let bytes: Data
    var png: Data?
  }
  static func object(_ file: Original) -> Payload? {
    guard file.current, let bytes = try? Data(contentsOf: file.url),
      file.current, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
      let type = CGImageSourceGetType(source) as String?,
      CGImageSourceGetStatus(source) == .statusComplete
    else { return nil }
    var item = Payload(file: file, type: type, bytes: bytes)
    if type != UTType.png.identifier, let full = CGImageSourceCreateImageAtIndex(source, 0, nil) {
      let png = NSMutableData()
      if let writer = CGImageDestinationCreateWithData(
        png, UTType.png.identifier as CFString, 1, nil)
      {
        let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let orientation = metadata?[kCGImagePropertyOrientation as String] as? Int ?? 1
        CGImageDestinationAddImage(
          writer, full, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        if CGImageDestinationFinalize(writer) { item.png = png as Data }
      }
    }
    return item
  }
  static func prepare(_ files: [Original]) -> [Payload]? {
    guard !files.isEmpty else { return nil }
    var items = [Payload]()
    for file in files {
      guard !Task.isCancelled, let item = autoreleasepool(invoking: { object(file) }) else { return nil }
      items.append(item)
    }
    return items
  }
  @discardableResult
  @MainActor static func write(
    _ payloads: [Payload], to board: NSPasteboard, ifUnchanged change: Int? = nil
  ) -> Bool {
    var items = [NSPasteboardItem]()
    for p in payloads {
      let item = NSPasteboardItem()
      guard p.file.current, item.setData(p.bytes, forType: .init(p.type)) else { return false }
      if let png = p.png { item.setData(png, forType: .png) }
      guard item.setString(p.file.url.absoluteString, forType: .fileURL) else { return false }
      items.append(item)
    }
    guard !items.isEmpty else { return false }
    // Building pasteboard items for a large batch can outlast a newer copy in another app.
    if let change, board.changeCount != change { return false }
    board.clearContents()
    return board.writeObjects(items)
  }
}

struct Shot: Identifiable {
  let id: Int
  let stored: Original
  let source: Original?
  var file: Original {
    if let source, source.current { return source }
    return stored
  }
  let preview: NSImage
  let phone: Bool
  init(_ incoming: Incoming, id: Int, phone: Bool) {
    self.id = id
    self.phone = phone
    stored = incoming.file
    source = incoming.source
    preview = NSImage(cgImage: incoming.image, size: .zero)
  }
}
struct History {
  struct Record: Codable {
    let phone: Bool
    let files: [Original]
    var receivedAt: Date?
    var sources: [Original?]?
  }
  let defaults: UserDefaults
  let directory: URL
  static let key = "history.v1"
  static let limit = 200

  private func owns(_ file: Original) -> Bool {
    let parent = file.url.deletingLastPathComponent()
    guard file.url.isFileURL, UUID(uuidString: parent.lastPathComponent) != nil,
      parent.deletingLastPathComponent().path == directory.path else { return false }
    // Never follow a replaced snapshot folder into a user's workspace.
    var info = stat()
    return lstat(parent.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
  }
  func discard(_ file: Original) {
    guard owns(file), file.current else { return }
    if unlink(file.url.path) == 0 { rmdir(file.url.deletingLastPathComponent().path) }
  }
  // A private directory per image preserves its filename, even for repeated drops.
  func store(name: String, write: (URL) throws -> Void) -> Original? {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
    let folder = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let url = folder.appending(component: name)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
      try write(url)
      guard let file = Original(url) else { throw CocoaError(.fileReadUnknown) }
      return file
    } catch {
      try? FileManager.default.removeItem(at: folder)
      return nil
    }
  }
  func keep(_ item: Incoming) -> Incoming {
    let file = item.file
    guard !owns(file), file.current, let copy = store(name: file.url.lastPathComponent, write: {
      try FileManager.default.copyItem(at: file.url, to: $0)
      guard file.current else { throw CocoaError(.fileReadUnknown) }
    }) else { return item }
    return Incoming(file: copy, image: item.image, source: file)
  }
  private var records: [Record] {
    guard let data = defaults.data(forKey: Self.key) else { return [] }
    return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
  }
  func save(_ groups: [Batch], preserving blocked: Set<URL> = []) {
    var records = groups.map {
      Record(phone: $0.phone, files: $0.shots.map(\.stored), receivedAt: $0.receivedAt,
             sources: $0.shots.map(\.source))
    }
    // Keep inaccessible legacy references while migrating the folders we can read.
    if !blocked.isEmpty {
      let active = Set(groups.flatMap { $0.shots.map { $0.source ?? $0.stored } })
      for record in self.records {
        let files = record.files.filter { blocked.contains($0.url.deletingLastPathComponent()) && !active.contains($0) }
        if !files.isEmpty {
          records.append(Record(phone: record.phone, files: files, receivedAt: record.receivedAt))
        }
      }
    }
    if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.key) }
  }
  func restore() -> [([Incoming], Bool, Date?)] {
    return records.compactMap { record in
      let items = record.files.enumerated().compactMap { index, file -> Incoming? in
        let source = record.sources.flatMap { $0.indices.contains(index) ? $0[index] : nil }
        if let image = file.thumbnail() {
          return keep(Incoming(file: file, image: image, source: source))
        }
        guard let source, let image = source.thumbnail() else { return nil }
        return keep(Incoming(file: source, image: image))
      }
      return items.isEmpty ? nil : (items, record.phone, record.receivedAt)
    }
  }
}
struct Batch: Identifiable {
  let id: Int
  let phone: Bool
  var shots: [Shot]
  let receivedAt: Date?
  // Mac rows are visual groups. Only received AirDrop batches expand.
  var isBatch: Bool { phone && shots.count > 1 }
}
