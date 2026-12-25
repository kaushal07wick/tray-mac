import AppKit
import SwiftUI

@MainActor func checkPower(root: URL, board: NSPasteboard) async throws {
  let suite = "local.TrayPower." + UUID().uuidString
  let prefs = UserDefaults(suiteName: suite)!
  let fm = FileManager.default
  let home = root.appending(path: suite).appending(path: "Workspace", directoryHint: .isDirectory)
  let folder = home.appending(path: "Projects", directoryHint: .isDirectory)
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { prefs.removePersistentDomain(forName: suite) }
  let c = Controller()
  c.preferences = prefs
  c.folders = Folders(mac: home, downloads: home)
  let m = c.model
  m.host = c
  m.theme = .midnight
  m.history = History(defaults: prefs, directory: home.appending(path: "History"))
  m.clipboard = board
  let doc = home.appending(path: "Notes.txt")
  try Data("Plan a trip to the mountains.".utf8).write(to: doc)
  let sample = try Checks.fixture(home.appending(path: "Landscape.png"), 820, 440, 3)
  let shot = m.history!.keep(sample)
  m.receive([shot], phone: false)
  let first = m.all[0]
  let text = try DocumentText.read(doc)
  precondition(text == "Plan a trip to the mountains.")
  precondition(!c.options.naming && c.options.smart && c.options.snapping)
  c.options.shortcuts = [.search, .folders, .destinations, .batch, .privacy]
  try c.options.toggleFolder(folder)
  let restored = ToolPreferences(prefs)
  precondition(restored.shortcuts == c.options.shortcuts && restored.favorites.first?.resolvingSymlinksInPath() == folder.resolvingSymlinksInPath(), "Bookmarks: \(restored.favorites), \(folder)")
  try Controller.copyToFolder(doc, folder)
  try Data("A second copy.".utf8).write(to: doc)
  try Controller.copyToFolder(doc, folder)
  let one = try DocumentText.read(folder.appending(path: "Notes.txt"))
  let two = try DocumentText.read(folder.appending(path: "Notes 2.txt"))
  precondition(one == text && two == "A second copy.")
  do { try Controller.copyToFolder(home, folder); fatalError("Recursive copy") } catch {}
  print("PASS custom toolbar, destination bookmark, collisions, recursive copy and document text")

  let window = c.panel(size, TraySurface(m: m))
  window.setFrameOrigin(CGPoint(x: -8000, y: -8000))
  window.orderFrontRegardless()
  c.tray = window
  defer { c.stopDismissalMonitoring(); window.orderOut(nil) }
  func shotOfWindow(_ name: String) async throws {
    let view = window.contentView!
    // Offscreen windows can defer their first SwiftUI layout until explicitly displayed.
    view.layoutSubtreeIfNeeded()
    window.display()
    try await Task.sleep(for: .milliseconds(500))
    view.layoutSubtreeIfNeeded()
    window.display()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let path = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
      .appending(path: "power-" + name + ".png")
    try rep.representation(using: .png, properties: [:])!.write(to: path)
  }
  for shape in TrayShape.allCases {
    m.shape = shape
    let p = CGPoint(x: m.closedFrame.midX, y: m.closedFrame.midY)
    c.showTargets(at: p)
    let targets = m.smartDrop!
    precondition(targets.regions.count == 5 && targets.hovered == nil)
    for (target, rect) in targets.regions {
      let point = CGPoint(x: rect.midX, y: rect.midY)
      precondition(m.hit(point) && targets.target(point) == target)
      c.showTargets(at: point)
      precondition(m.smartDrop?.hovered == target)
    }
    try await shotOfWindow("drop-" + shape.rawValue)
    c.endDrop()
    precondition(m.smartDrop == nil)
  }
  m.shape = .pocket
  c.routeDrop([first.file.url], to: .compress)
  precondition(m.imageSession?.page == .convert)
  m.imageSession = nil
  c.routeDrop([first.file.url, doc], to: .edit)
  precondition(m.work == .batch([first.file.url, doc]))
  c.filesArrived([doc])
  precondition(m.work != nil && m.mode == 2)
  c.closeWork()
  c.routeDrop([home.appending(path: "clip.mov")], to: .edit)
  guard case .video = m.work else { fatalError("Wrong video target") }
  c.closeWork()
  print("PASS Smart Drop hit targets in both shapes, routing, and arrivals during work")

  func key(_ code: UInt16, _ character: String = "", _ flags: NSEvent.ModifierFlags = []) {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    NSApp.sendEvent(event)
  }
  m.show(.files)
  c.syncDismissalMonitoring()
  window.lostFocus = nil
  c.recentFiles.add([doc, sample.file.url, folder])
  m.focusedFile = doc
  key(49, " ")
  guard case .preview(let url, _) = m.work, url == doc else { fatalError("Space did not preview file") }
  try await shotOfWindow("quicklook")
  key(49, " ")
  precondition(m.work == nil)
  m.fileSelection = [sample.file.url, doc]
  key(40, "k", .command)
  precondition(m.work == .commands([sample.file.url, doc]))
  try await shotOfWindow("commands")
  key(125)
  precondition(c.options.cursor == 1)
  key(53)
  precondition(m.work == nil && m.fileSelection?.count == 2)
  key(53)
  precondition(m.fileSelection == nil)
  c.perform(.text, on: [doc])
  precondition(m.work == .pick(.text))
  try await shotOfWindow("choose-image")
  c.openWork(.commands([sample.file.url]))
  try await shotOfWindow("image-commands")
  c.closeWork()
  m.fileSelection = [sample.file.url, doc]
  try await shotOfWindow("files")
  m.fileSelection = nil
  c.openWork(.settings)
  try await shotOfWindow("customize")
  c.openWork(.destinations([doc]))
  try await shotOfWindow("destinations")
  c.openWork(.batch([sample.file.url, first.stored.url]))
  try await shotOfWindow("batch")
  c.closeWork()
  c.togglePrivacy()
  precondition(m.privateMode && m.mode == 0 && m.work == nil && m.latestFile == nil)
  c.openWork(.snippets)
  precondition(m.mode == 0 && m.work == nil)
  let shield = m.closedFrame
  precondition(m.hit(CGPoint(x: shield.midX, y: shield.midY)) && !m.hit(CGPoint(x: 200, y: 300)))
  try await shotOfWindow("privacy")
  c.togglePrivacy()
  precondition(!m.privateMode && !prefs.bool(forKey: "privateMode") && m.all.count == 1)
  print("PASS inline Quick Look, Command-K, file selection, keyboard navigation and privacy")

  board.clearContents()
  precondition(board.writeObjects([doc as NSURL]))
  precondition(c.importItems(board, target: .collect) && m.collection == [doc.resolvingSymlinksInPath()])
  let web = NSPasteboardItem()
  web.setString("https://mail.example.org/inbox", forType: .URL)
  web.setData(try Data(contentsOf: sample.file.url), forType: .png)
  board.clearContents()
  precondition(board.writeObjects([web]) && c.importItems(board, target: .edit))
  for _ in 0..<100 where m.imageSession == nil { try await Task.sleep(for: .milliseconds(20)) }
  precondition(m.all.count == 2 && m.imageSession?.page == .markup && m.imageSession?.url == m.all[0].stored.url)
  print("PASS Smart Drop collects a file and opens embedded browser image data in Markup")
}
