import Combine
import Foundation

@MainActor final class RecentFiles: ObservableObject {
  static let key = "recentFiles.v1"
  @Published private(set) var urls = [URL]()
  @Published private(set) var pinned = Set<URL>()
  private let defaults: UserDefaults
  private typealias Entry = (url: URL, bookmark: Data, added: Date)
  private var entries: [Entry] = []
  private static let datesKey = key + ".added"
  private static let pinsKey = key + ".pins"
  private static let support = URL.applicationSupportDirectory
    .appending(path: "local.zach.ScreenshotTray").resolvingSymlinksInPath().path
  private static let unfinished = [
    "download", "crdownload", "part", "partial", "filepart", "tmp", "temp", "opdownload",
  ]

  init(defaults: UserDefaults) {
    self.defaults = defaults
    if defaults.object(forKey: Self.key) != nil { add([]) }
  }

  static func accepted(_ url: URL) -> URL? {
    guard url.isFileURL, ["", "localhost"].contains(url.host ?? ""),
      !unfinished.contains(url.pathExtension.lowercased()),
      let values = try? url.resourceValues(forKeys: [
        .isHiddenKey, .isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .volumeIsLocalKey,
      ]),
      values.volumeIsLocal == true, values.isHidden == false, values.isSymbolicLink == false,
      values.isRegularFile == true || values.isDirectory == true
    else { return nil }
    let resolved = url.resolvingSymlinksInPath()
    guard !resolved.pathComponents.contains(where: { $0.hasPrefix(".") }),
      resolved.path != support, !resolved.path.hasPrefix(support + "/") else { return nil }
    return resolved
  }

  var latest: (url: URL, added: Date)? {
    if let first = entries.first, !FileManager.default.isReadableFile(atPath: first.url.path) {
      add([])
    }
    return entries.first.map { ($0.url, $0.added) }
  }

  @discardableResult func add(_ incoming: [URL], at time: Date? = Date()) -> URL? {
    // Older bookmarks and the initial folder scan have no arrival time.
    func modified(_ url: URL) -> Date {
      (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
    var next: [Entry] = []
    var seen = Set<String>()
    if incoming.isEmpty {
      let dates = defaults.array(forKey: Self.datesKey) as? [Date] ?? []
      let pins = Set(defaults.array(forKey: Self.pinsKey) as? [Int] ?? [])
      var restored = Set<URL>()
      let saved = defaults.array(forKey: Self.key) as? [Data] ?? []
      for (index, data) in saved.enumerated() {
        var stale = false
        guard let target = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                    bookmarkDataIsStale: &stale),
          let url = Self.accepted(target), seen.insert(url.path).inserted else { continue }
        let renewed = stale ? try? url.bookmarkData(options: .withoutImplicitSecurityScope) : nil
        next.append((url, renewed ?? data, dates.count == saved.count ? dates[index] : modified(url)))
        if pins.contains(index) { restored.insert(url) }
      }
      pinned = restored
    } else {
      for candidate in incoming {
        guard let url = Self.accepted(candidate), seen.insert(url.path).inserted,
          let data = try? url.bookmarkData(options: .withoutImplicitSecurityScope) else { continue }
        next.append((url, data, time ?? modified(url)))
        if next.count == 200 { break }
      }
      guard !next.isEmpty else { return nil }
      next += entries.filter { seen.insert($0.url.path).inserted }
    }
    entries = next
    save()
    return next.first?.url
  }

  func togglePin(_ url: URL) {
    guard urls.contains(url) else { return }
    if !pinned.insert(url).inserted { pinned.remove(url) }
    save()
  }

  @discardableResult func remove(_ url: URL) -> (() -> Bool)? {
    let path = url.resolvingSymlinksInPath().path
    guard let index = entries.firstIndex(where: { $0.url.path == path }) else { return nil }
    let entry = entries.remove(at: index)
    let wasPinned = pinned.remove(entry.url) != nil
    save()
    return { [weak self] in
      var stale = false
      guard let self, let target = try? URL(resolvingBookmarkData: entry.bookmark,
        options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
        let current = Self.accepted(target) else { return false }
      if wasPinned { self.pinned.insert(current) }
      if !self.urls.contains(current) {
        self.entries.insert((current, entry.bookmark, entry.added), at: min(index, self.entries.count))
      }
      self.save()
      return true
    }
  }

  private func save() {
    if entries.count > 200 {
      entries = Array(entries.prefix(200)) + entries.dropFirst(200).filter { pinned.contains($0.url) }
    }
    urls = entries.map(\.url)
    defaults.set(entries.map(\.bookmark), forKey: Self.key)
    defaults.set(entries.map(\.added), forKey: Self.datesKey)
    defaults.set(urls.indices.filter { pinned.contains(urls[$0]) }, forKey: Self.pinsKey)
  }
}
