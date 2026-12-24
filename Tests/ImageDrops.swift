import AppKit

@MainActor func checkImageDrops(root: URL, board: NSPasteboard) async throws {
  let suite = "local.TrayDrops." + UUID().uuidString
  let prefs = UserDefaults(suiteName: suite)!
  defer { prefs.removePersistentDomain(forName: suite) }
  let c = Controller()
  c.preferences = prefs
  let history = History(defaults: prefs, directory: root.appending(path: "Drops"))
  c.model.history = history
  c.model.clipboard = board
  c.model.autoCopy = true
  let source = try Checks.fixture(root.appending(path: "Dropped image.png"), 120, 90, 2).file
  let bytes = try Data(contentsOf: source.url)
  let web = NSPasteboardItem()
  web.setString("https://example.org/image.png", forType: .URL)
  guard case .remote = ImageDrop(web) else { fatalError("Missing HTTPS image URL") }
  web.setData(bytes, forType: .png)
  guard case .image = ImageDrop(web) else { fatalError("Embedded image should win over URL") }
  let unsafe = NSPasteboardItem()
  unsafe.setString("https://user:password@example.org/image.png", forType: .URL)
  precondition(ImageDrop(unsafe) == nil)
  let linked = NSPasteboardItem()
  linked.setString("https://mail.example.com/inbox/123", forType: .URL)
  linked.setString("<a href='https://mail.example.com'><img src='//cdn.example.org/a.png?x=1&amp;y=2'></a>", forType: .html)
  guard case .remote(let imageURL) = ImageDrop(linked) else { fatalError("Missing image src") }
  precondition(imageURL.absoluteString == "https://cdn.example.org/a.png?x=1&y=2")
  linked.setString("<img src='https://mail.example.com/private.png'>", forType: .html)
  precondition(ImageDrop(linked) == nil)
  linked.setString("<img src='https://mail-attachment.example.org/attachment?id=123'>", forType: .html)
  guard case .remote = ImageDrop(linked) else { fatalError("Missing direct attachment source") }
  let inline = "data:image/png;base64," + bytes.base64EncodedString()
  linked.setString("<img src='\(inline)'>", forType: .html)
  guard case .image(let raw) = ImageDrop(linked) else { fatalError("Missing inline image") }
  precondition(raw == bytes)
  let firefox = NSPasteboardItem()
  firefox.setData(inline.data(using: .utf16LittleEndian)!, forType: .init("org.mozilla.custom-clipdata"))
  guard case .image(let moz) = ImageDrop(firefox) else { fatalError("Missing Firefox image") }
  precondition(moz == bytes)
  let safari = NSPasteboardItem()
  safari.setPropertyList(["WebSubresources": [["WebResourceData": bytes]]], forType: .init("com.apple.webarchive"))
  guard case .image(let archive) = ImageDrop(safari) else { fatalError("Missing WebKit image") }
  precondition(archive == bytes)
  let fallback = await ImageDrop.firstImage([.image(Data()), .image(bytes)], into: history)
  precondition(fallback != nil)
  history.discard(fallback!.file)
  let corrupt = await ImageDrop.image(Data("not an image".utf8)).load(into: history)
  precondition(corrupt == nil)

  board.clearContents()
  precondition(board.writeObjects([source.url as NSURL, web]))
  let change = board.changeCount
  precondition(c.importItems(board))
  for _ in 0..<100 where c.model.all.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
  let shots = c.model.all
  precondition(shots.count == 2 && shots.last?.source == source && shots.first?.source == nil)
  precondition(board.changeCount == change && c.model.autoCopiedIDs.isEmpty)
  precondition(shots[0].stored != shots[1].stored)
  try FileManager.default.moveItem(at: source.url, to: root.appending(path: "Moved.png"))
  precondition(shots.allSatisfy { Transfer.object($0.file)?.bytes == bytes })
  precondition(history.restore().flatMap { $0.0 }.count == 2)
  c.model.dismiss(shots)
  precondition(!shots.contains { $0.stored.current })

  let path: URL
  do {
    let folder = try ImageDrop.PromiseFolder()
    path = folder.url
    let moved = root.appending(path: "Moved.png")
    precondition(folder.receive(moved, into: history) == nil && Original(moved) != nil)
    for index in 0..<2 {
      let url = path.appending(path: "photo-\(index).png")
      try bytes.write(to: url)
      let kept = folder.receive(url, into: history)!
      precondition(Transfer.object(kept.file)?.bytes == bytes && Original(url) == nil)
      history.discard(kept.file)
    }
  }
  precondition(!FileManager.default.fileExists(atPath: path.path))
  let zip = root.appending(path: "Archive.zip")
  try Data("test".utf8).write(to: zip)
  let folder = root.appending(path: "Project", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  board.clearContents()
  precondition(board.writeObjects([folder as NSURL, zip as NSURL]))
  precondition(c.importItems(board) && c.model.floatingFile?.lastPathComponent == "Project")
  precondition(c.recentFiles.urls.prefix(2).map(\.lastPathComponent) == ["Project", "Archive.zip"])
  precondition(c.model.all.isEmpty && c.model.notice == nil)
  board.clearContents()
  precondition(board.writeObjects([root.appending(path: "Moved.png") as NSURL, zip as NSURL]))
  precondition(c.importItems(board))
  for _ in 0..<100 where c.model.all.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
  precondition(c.model.all.count == 1 && c.model.floatingFile == nil && c.model.notice == nil)
  c.model.show(.files)
  c.model.dismiss(c.model.all)
  precondition(c.model.filter == .files && c.model.mode == 2)
  print("PASS folder, ZIP and mixed image/file drops")
  print("PASS image file, web image and URL, promise cleanup, move, restore and private pasteboard")
}
