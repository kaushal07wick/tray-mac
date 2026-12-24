import Combine
import Foundation

@MainActor final class RecentFiles: ObservableObject {
  static let key = "recentFiles.v1"
  @Published private(set) var urls = [URL]()
  private let defaults: UserDefaults
  private var entries: [(url: URL, bookmark: Data)] = []
  private static let support = URL.applicationSupportDirectory
    .appending(path: "local.zach.ScreenshotTray").resolvingSymlinksInPath().path
  private static let unfinished = [
    "download", "crdownload", "part", "partial", "filepart", "tmp", "temp", "opdownload",
  ]

  init(defaults: UserDefaults) {
    self.defaults = defaults
    if defaults.object(forKey: Self.key) != nil { add([]) }
  }

  private static func accepted(_ url: URL) -> URL? {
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

  @discardableResult func add(_ incoming: [URL]) -> URL? {
    // Only resolve old bookmarks when the Files tab opens or Tray starts.
    var next: [(url: URL, bookmark: Data)] = []
    var seen = Set<String>()
    if incoming.isEmpty {
      for data in defaults.array(forKey: Self.key) as? [Data] ?? [] {
        var stale = false
        guard let target = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                    bookmarkDataIsStale: &stale),
          let url = Self.accepted(target), seen.insert(url.path).inserted else { continue }
        let renewed = stale ? try? url.bookmarkData(options: .withoutImplicitSecurityScope) : nil
        next.append((url, renewed ?? data))
        if next.count == 200 { break }
      }
    } else {
      for candidate in incoming {
        guard let url = Self.accepted(candidate), seen.insert(url.path).inserted,
          let data = try? url.bookmarkData(options: .withoutImplicitSecurityScope) else { continue }
        next.append((url, data))
        if next.count == 200 { break }
      }
      guard !next.isEmpty else { return nil }
      next += entries.filter { seen.insert($0.url.path).inserted }.prefix(200 - next.count)
    }
    entries = next
    save()
    return next.first?.url
  }

  func remove(_ url: URL) {
    let path = url.resolvingSymlinksInPath().path
    entries.removeAll { $0.url.path == path }
    save()
  }

  private func save() {
    urls = entries.map(\.url)
    defaults.set(entries.map(\.bookmark), forKey: Self.key)
  }
}
