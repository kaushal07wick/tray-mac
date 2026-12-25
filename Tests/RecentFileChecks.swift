import Foundation

@MainActor func checkRecentFiles(root: URL) throws {
  let suite = "local.TrayRecent." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let fm = FileManager.default
  let base = root.appending(path: suite)
  let folder = base.appending(path: "Workspace", directoryHint: .isDirectory)
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
  let zip = base.appending(path: "example.zip")
  let image = base.appending(path: "photo.jpg")
  let hidden = base.appending(path: ".secret")
  let partial = base.appending(path: "pending.ZIP.crdownload")
  let link = base.appending(path: "Link")
  for url in [zip, image, hidden, partial] { try Data("example".utf8).write(to: url) }
  try fm.createSymbolicLink(at: link, withDestinationURL: folder)
  let folderWithSuffix = base.appending(path: "Assets.zip", directoryHint: .notDirectory)
  try fm.createDirectory(at: folderWithSuffix, withIntermediateDirectories: false)
  precondition(FileIcon(folder) == nil && FileIcon(folderWithSuffix) == nil)
  let types: [String: FileIcon] = [
    "Preview.PNG": .photo, "image.heic": .photo, "capture.mov": .video, "clip.mp4": .video,
    "sound.mp3": .audio, "docs.tar.gz": .archive, "source.ZIP": .archive, "manual.pdf": .pdf,
    "draft.docx": .document, "text.txt": .document, "data.csv": .sheet, "slides.pptx": .slides,
    "View.swift": .code, "config.json": .data, "sketch.svg": .design, "type.otf": .font,
    "image.dmg": .disk, "setup.pkg": .installer, "mesh.stl": .model, "book.epub": .book,
    "untitled": .other, "unknown.trayfixture": .other,
  ]
  precondition(Set(types.values) == Set(FileIcon.allCases))
  for (name, expected) in types {
    let url = base.appending(path: name)
    precondition(FileIcon(url) == expected, name)
    let icon = FileIcon.image(for: url)
    precondition(icon.isValid && !icon.isTemplate && FileIcon.image(for: url) === icon, name)
  }
  precondition(FileIcon.image(for: image) === FileIcon.image(for: base.appending(path: "new.PNG")))
  print("PASS custom file icons, cached artwork, unknown types and native folders")
  let list = RecentFiles(defaults: defaults)
  precondition(defaults.object(forKey: RecentFiles.key) == nil)
  list.add([hidden, partial, link, URL(string: "https://example.org")!])
  precondition(list.urls.isEmpty)
  let added = Date(timeIntervalSince1970: 1_700_000_000)
  list.add([zip, folder, image, zip], at: added)
  precondition(list.urls.map(\.lastPathComponent) == ["example.zip", "Workspace", "photo.jpg"])
  list.add([image])
  precondition(list.urls.map(\.lastPathComponent) == ["photo.jpg", "example.zip", "Workspace"])
  let moved = folder.appending(path: "moved.zip")
  try fm.moveItem(at: zip, to: moved)
  try fm.removeItem(at: image)
  precondition(list.latest?.url.lastPathComponent == "moved.zip")
  precondition(list.urls.map(\.lastPathComponent) == ["moved.zip", "Workspace"])
  let restored = RecentFiles(defaults: defaults)
  precondition(restored.urls == list.urls && restored.latest?.added == added)
  restored.remove(folder)
  precondition(restored.urls.count == 1 && fm.fileExists(atPath: moved.path))
  let files = try (0..<205).map { i in
    let url = base.appending(path: "Document \(i)")
    try Data().write(to: url)
    return url
  }
  restored.add(files)
  let saved = RecentFiles(defaults: defaults)
  precondition(saved.urls.map(\.lastPathComponent) == files.prefix(200).map(\.lastPathComponent))
  precondition(fm.fileExists(atPath: moved.path))
  print("PASS recent files, folders, ZIPs, images, deduplication, moves, removal and 200-item limit")
}
