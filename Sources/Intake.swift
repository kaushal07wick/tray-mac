import AppKit
import ImageIO

// Identity includes the file revision: don't send a new file that reused an old name.
struct Original: Codable, Hashable {
  let url: URL
  let inode: UInt64
  let size: Int64
  let seconds: Int
  let nanos: Int

  init?(_ url: URL) {
    var s = stat()
    guard lstat(url.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG else { return nil }
    self.url = url
    inode = s.st_ino
    size = s.st_size
    seconds = s.st_mtimespec.tv_sec
    nanos = s.st_mtimespec.tv_nsec
  }
  var current: Bool { Original(url) == self }
  func thumbnail(limit: Int = 480) -> CGImage? {
    guard size > 0, current,
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetStatus(source) == .statusComplete,
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: limit,
          kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary),
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
      current
    else { return nil }
    return image
  }
}

struct Incoming {
  let file: Original
  let image: CGImage
  var source: Original?
}

struct Folders {
  let mac: URL
  let downloads: URL
  var shared: Bool { mac.standardizedFileURL.path == downloads.standardizedFileURL.path }
  var locations: [URL] { shared ? [downloads] : [mac, downloads] }
  func label(for url: URL) -> String {
    if !shared && mac.lastPathComponent == downloads.lastPathComponent {
      return url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent
    }
    return url.lastPathComponent
  }
  static var standard: Folders {
    let fm = FileManager.default
    let value =
      UserDefaults.standard.persistentDomain(forName: "com.apple.screencapture")?["location"]
      as? String
    let desktop = fm.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    let location = value.map { ($0 as NSString).expandingTildeInPath }.flatMap { path in
      path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true) : nil
    }
    return Folders(
      mac: (location ?? desktop).standardizedFileURL,
      downloads: fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].standardizedFileURL)
  }
  enum Kind { case mac, drop }
  static func isImage(_ url: URL) -> Bool {
    ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "webp", "avif", "gif", "bmp", "jp2"]
      .contains(url.pathExtension.lowercased())
  }
  private func attribute(_ url: URL, _ key: String) -> String? {
    var buffer = [UInt8](repeating: 0, count: 2048)
    let count = getxattr(url.path, key, &buffer, buffer.count, 0, XATTR_NOFOLLOW)
    return count < 0 ? nil : String(decoding: buffer.prefix(count), as: UTF8.self)
  }
  private func agent(_ url: URL) -> String {
    let quarantine = attribute(url, "com.apple.quarantine")?.lowercased().split(
      separator: ";", omittingEmptySubsequences: false)
    return (quarantine?.count ?? 0) > 2 ? String(quarantine![2]) : ""
  }
  private static let dropAgents = [
    "sharingd", "airdrop", "com.apple.sharingd", "com.apple.airdrop",
  ]
  private static let captureMarkers = [
    "com.apple.metadata:kMDItemIsScreenCapture", "com.apple.metadata:kMDItemScreenCaptureType",
    "com.apple.metadata:kMDItemScreenCaptureGlobalRect",
  ]
  func confirmedDrop(_ url: URL) -> Bool {
    Self.dropAgents.contains(agent(url))
  }
  func classify(_ url: URL, in folder: URL, settled: Bool) -> Kind? {
    let name = url.deletingPathExtension().lastPathComponent.lowercased()
    let agent = agent(url)
    if folder.path == downloads.path && Self.dropAgents.contains(agent) {
      return .drop
    }
    if folder.path == mac.path && Self.captureMarkers.contains(where: {
      getxattr(url.path, $0, nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }) {
      return .mac
    }
    // Downloads may receive an AirDrop or browser quarantine marker just after the file.
    guard agent.isEmpty, folder.path != downloads.path || settled else { return nil }
    if folder.path == mac.path && (name == "screenshot" || name == "screen shot"
      || name.hasPrefix("screenshot ") || name.hasPrefix("screen shot ")) {
      return .mac
    }
    // Same-account transfers can lack quarantine metadata. Keep this fallback narrow.
    if folder.path == downloads.path
      && (name.hasPrefix("screenshot ")
        || (["png", "heic", "heif", "jpeg", "jpg"].contains(url.pathExtension.lowercased())
          && name.range(of: "^img_[0-9]{4,}([ _()-].*)?$", options: .regularExpression) != nil))
    {
      return .drop
    }
    return nil
  }
}

// Confine directory snapshots, decoding, and coalescing to one background queue.
final class Intake {
  let folders: Folders
  let receivedDrop: (Set<Original>, Double) -> Void
  let baseline: ([URL]) -> Void
  let recent: ([URL]) -> Void
  private var knownPaths = [URL: Set<URL>]()
  private var placeholders = [URL: Set<URL>]()
  let deliver: ([Incoming], Bool) -> Void
  let unavailable: (URL) -> Void
  let removed: ([Original]) -> Void
  private let queue = DispatchQueue(label: "local.zach.Tray.intake", qos: .userInitiated)
  private var sources = [DispatchSourceFileSystemObject]()
  private var pendingSaves = [URL: DispatchSourceFileSystemObject]()
  private var known = [URL: [URL: Original]]()
  private var candidates = [URL: (file: Original, since: Double, started: Double, folder: URL)]()
  private var ready = [Incoming]()
  private var lastDrop = 0.0
  private var scheduled = false
  private var running = false
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  init(
    folders: Folders, unavailable: @escaping (URL) -> Void, removed: @escaping ([Original]) -> Void,
    receivedDrop: @escaping (Set<Original>, Double) -> Void = { _, _ in },
    baseline: @escaping ([URL]) -> Void = { _ in },
    recent: @escaping ([URL]) -> Void = { _ in },
    deliver: @escaping ([Incoming], Bool) -> Void
  ) {
    self.folders = folders
    self.unavailable = unavailable
    self.removed = removed
    self.receivedDrop = receivedDrop
    self.baseline = baseline
    self.recent = recent
    self.deliver = deliver
  }
  func start(onReady: @escaping () -> Void = {}) {
    queue.async { [self] in
      guard !running else { return }
      running = true
      for folder in folders.locations {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else {
          unavailable(folder)
          continue
        }
        let source = DispatchSource.makeFileSystemObjectSource(
          fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke], queue: queue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
          guard let self, self.running else { return }
          let event = source
          if !event.data.intersection([.rename, .delete, .revoke]).isEmpty {
            event.cancel()
            self.unavailable(folder)
          } else {
            self.scan(folder)
          }
        }
        sources.append(source)
        source.resume()
        scan(folder)
      }
      onReady()
    }
  }
  func stop() {
    queue.async { [self] in
      running = false
      cancelSources()
    }
  }
  private func cancelSources() {
    sources.forEach { $0.cancel() }
    pendingSaves.values.forEach { $0.cancel() }
    sources = []
    pendingSaves = [:]
  }
  deinit { cancelSources() }

  private func isHidden(_ url: URL) -> Bool {
    (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true
  }

  // Revealing a hidden save or filling a reserved filename in place doesn't
  // notify the directory. Watch just that file until it changes, even for long recordings.
  private func watchSave(_ url: URL, in folder: URL, hidden: Bool) {
    guard pendingSaves[url] == nil, let file = Original(url) else { return }
    let fd = open(url.path, O_EVTONLY | O_NOFOLLOW)
    guard fd >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [hidden ? .attrib : .write, .rename, .delete, .revoke],
      queue: queue)
    let check = { [weak self] in
      guard let self, self.running, self.pendingSaves[url]?.handle == fd else { return }
      let current = URL(fileURLWithPath: url.path)
      if let saved = Original(current), saved.inode == file.inode,
        hidden ? self.isHidden(current) : saved.size == 0 { return }
      self.pendingSaves.removeValue(forKey: url)?.cancel()
      self.scan(folder)
    }
    source.setCancelHandler { close(fd) }
    source.setRegistrationHandler(handler: check)
    source.setEventHandler(handler: check)
    pendingSaves[url] = source
    source.resume()
  }
  private func newest(_ paths: Set<URL>, in folder: URL, added: Set<URL> = []) -> [URL] {
    let temporary = ["part", "partial", "crdownload", "download", "opdownload", "filepart",
                     "aria2", "tmp", "temp", "icloud"]
    return paths.compactMap { url -> (URL, timespec)? in
      let name = url.lastPathComponent
      var info = stat()
      guard !name.hasPrefix("."), !name.hasPrefix("~"), !name.hasSuffix("~"),
        !temporary.contains(url.pathExtension.lowercased()), lstat(url.path, &info) == 0,
        info.st_flags & UInt32(UF_HIDDEN) == 0,
        info.st_mode & S_IFMT == S_IFDIR || info.st_mode & S_IFMT == S_IFREG
      else { return nil }
      // Browsers can reserve the final filename before renaming a partial download over it.
      if info.st_mode & S_IFMT == S_IFREG && info.st_size == 0 {
        placeholders[folder, default: []].insert(url)
        if added.contains(url) || url.pathExtension.lowercased() == "mov" {
          watchSave(url, in: folder, hidden: false)
        }
        return nil
      }
      return (url, info.st_mtimespec)
    }.sorted { a, b in
      if a.1.tv_sec != b.1.tv_sec { return a.1.tv_sec > b.1.tv_sec }
      if a.1.tv_nsec != b.1.tv_nsec { return a.1.tv_nsec > b.1.tv_nsec }
      return a.0.lastPathComponent > b.0.lastPathComponent
    }.map(\.0)
  }
  private func scan(_ folder: URL) {
    let captures = folder.path == folders.mac.path
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.isHiddenKey])
    else {
      unavailable(folder)
      return
    }
    var paths = Set<URL>()
    var snapshot = [URL: Original]()
    for entry in entries where !entry.lastPathComponent.hasPrefix(".") {
      let url = entry.absoluteURL
      let image = Folders.isImage(url)
      if isHidden(entry) {
        if url.pathExtension.lowercased() == "mov" || (captures && image) {
          watchSave(url, in: folder, hidden: true)
        }
        continue
      }
      paths.insert(url)
      if image { snapshot[url] = Original(url) }
    }
    let previousPaths = knownPaths.updateValue(paths, forKey: folder)
    let added = previousPaths.map { paths.subtracting($0) } ?? []
    // Look only at newly added Downloads entries, including non-images. Never
    // use a filename guess to dismiss a window, or wait for thumbnail decoding.
    if folder.path == folders.downloads.path && !added.isEmpty {
      let time = now
      let tagged = added.filter(folders.confirmedDrop)
      let arrivals = Set(tagged.compactMap(Original.init))
      if !arrivals.isEmpty { receivedDrop(arrivals, time) }
      // A directory notification can precede the transfer marker.
      let unmarked = added.subtracting(tagged)
      if !unmarked.isEmpty {
        queue.asyncAfter(deadline: .now() + 0.12) { [weak self] in
          guard let self, self.running else { return }
          let late = Set(unmarked.filter(self.folders.confirmedDrop).compactMap(Original.init))
          if !late.isEmpty { self.receivedDrop(late, time) }
        }
      }
    }
    let previous = known.updateValue(snapshot, forKey: folder)
    guard let previous else {
      baseline(Array(newest(paths, in: folder).prefix(30)))
      return
    }
    let gone = previous.compactMap { url, file in snapshot[url] != file ? file : nil }
    if !gone.isEmpty { removed(gone) }
    for (url, file) in snapshot where previous[url] != file {
      candidates[url] = (file, now, now, folder)
    }
    if captures { settle() } else { schedule() }
    let discoveries = added.union(placeholders.removeValue(forKey: folder) ?? [])
    if !discoveries.isEmpty {
      queue.asyncAfter(deadline: .now() + 0.09) { [weak self] in
        guard let self, self.running else { return }
        let items = self.newest(discoveries, in: folder, added: added)
        if !items.isEmpty { self.recent(items) }
      }
    }
  }
  private func schedule() {
    guard !scheduled, !candidates.isEmpty || !ready.isEmpty else { return }
    scheduled = true
    queue.asyncAfter(deadline: .now() + 0.09) { [weak self] in
      self?.scheduled = false
      self?.settle()
    }
  }
  private func settle() {
    guard running else { return }
    // Prefer deterministic ordering when several captures finish together.
    for (url, entry) in candidates.sorted(by: {
      $0.key.lastPathComponent.localizedStandardCompare($1.key.lastPathComponent)
        == .orderedAscending
    }) {
      let folder = entry.folder
      guard knownPaths[folder]?.contains(url) == true, let file = Original(url),
        now - entry.started < 30 else {
        candidates[url] = nil
        continue
      }
      var since = entry.since
      if file != entry.file {
        since = now
        candidates[url] = (file, since, entry.started, folder)
        known[folder]?[url] = file
      }
      let elapsed = now - since
      guard let kind = folders.classify(url, in: folder, settled: elapsed >= 0.085) else {
        if elapsed > 1.5 { candidates[url] = nil }
        continue
      }
      guard let preview = file.thumbnail() else { continue }
      candidates[url] = nil
      let item = Incoming(file: file, image: preview)
      if kind == .mac {
        deliver([item], false)
      } else {
        ready.removeAll { $0.file.url == url }
        ready.append(item)
        lastDrop = now
      }
    }
    if !ready.isEmpty && now - lastDrop >= 0.45 {
      let group = ready.filter { $0.file.current }.sorted {
        $0.file.url.lastPathComponent.localizedStandardCompare($1.file.url.lastPathComponent)
          == .orderedAscending
      }
      ready = []
      if !group.isEmpty { deliver(group, true) }
    }
    schedule()
  }
}
