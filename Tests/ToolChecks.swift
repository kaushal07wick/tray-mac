import AppKit
import SwiftUI

@MainActor func checkTools(root: URL, board: NSPasteboard) async throws {
  let id = "local.TrayTools." + UUID().uuidString
  let prefs = UserDefaults(suiteName: id)!
  defer { prefs.removePersistentDomain(forName: id) }
  let c = Controller(), fm = FileManager.default
  c.preferences = prefs
  let m = c.model
  m.host = c
  m.clipboard = board
  m.theme = .midnight
  let history = History(defaults: prefs, directory: root.appending(path: id))
  m.history = history
  let sample = try Checks.fixture(root.appending(path: "Tool fixture.png"), 600, 320, 3)
  let stored = history.keep(sample)
  m.receive([stored], phone: false)
  let shot = m.all[0]
  let menu = c.itemMenu(shot.file.url, shot: shot)
  precondition(menu.items.compactMap(\.title).contains("Quick Markup…"))
  precondition(menu.item(withTitle: "Compress or Convert…") != nil)
  menu.performActionForItem(at: menu.indexOfItem(withTitle: "Pin"))
  precondition(m.pinned.contains(stored.file.url))
  m.receive((0..<History.limit).map { _ in history.keep(sample) }, phone: true)
  precondition(m.all.count == History.limit + 1 && stored.file.current)
  let restored = Model()
  restored.history = history
  restored.restore(history.restore())
  precondition(restored.pinned.contains(stored.file.url) && restored.all.last?.stored == stored.file)
  let phone = m.groups[0].shots
  m.dismiss([phone[1]], undoable: true)
  precondition(m.groups[0].shots.count == phone.count - 1)
  m.undoRemoval()
  precondition(m.groups[0].shots.map(\.id) == phone.map(\.id))
  m.dismiss(phone)
  m.dismiss([shot], undoable: true)
  precondition(stored.file.current && m.pinned.isEmpty)
  m.undoRemoval()
  precondition(m.all.first?.id == shot.id && m.pinned.contains(stored.file.url))
  print("PASS image pins beyond 200, relaunch, undo single and partial AirDrop removal")

  let folder = root.appending(path: "Tool folder", directoryHint: .isDirectory)
  let zip = root.appending(path: "Tool.zip")
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
  try Data("file".utf8).write(to: zip)
  let files = c.recentFiles
  files.add([folder, zip])
  let first = files.urls[0]
  files.togglePin(first)
  precondition(RecentFiles(defaults: prefs).pinned.contains(first))
  m.removeFile(first, from: files)
  precondition(!files.urls.contains(first) && files.pinned.isEmpty)
  m.undoRemoval()
  precondition(files.urls.first == first && files.pinned.contains(first))
  let overflow = (0..<200).map { root.appending(path: "Overflow-\($0)") }
  for url in overflow { try Data().write(to: url) }
  files.add(overflow)
  precondition(files.urls.count == 201 && files.urls.last == first)
  precondition(RecentFiles(defaults: prefs).pinned.contains(first))
  files.add([zip])

  let window = c.panel(size, TraySurface(m: m))
  window.setFrameOrigin(CGPoint(x: -9000, y: -9000))
  window.orderFrontRegardless()
  defer { window.orderOut(nil) }
  let view = window.contentView!
  func snap(_ name: String) async throws {
    try await Task.sleep(for: .milliseconds(480))
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let path = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
      .appending(path: "tool-" + name + ".png")
    try rep.representation(using: .png, properties: [:])!.write(to: path)
  }
  func grabs(_ view: NSView) -> [GrabView] {
    if let grab = view as? GrabView { return [grab] }
    return view.subviews.flatMap(grabs)
  }
  m.show()
  try await snap("inbox")
  let tile = grabs(view).first { $0.shots.first?.id == shot.id && $0.bounds.width > 100 }!
  c.tray = window
  c.syncDismissalMonitoring()
  window.lostFocus = nil // Keep the offscreen fixture open while other apps regain focus.
  func mouse(_ kind: NSEvent.EventType, _ location: CGPoint, flags: NSEvent.ModifierFlags = []) {
    NSApp.sendEvent(NSEvent.mouseEvent(with: kind, location: location, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
  }
  func key(_ code: UInt16) {
    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
  }
  let center = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
  mouse(.rightMouseDown, center)
  mouse(.rightMouseUp, center)
  let popup = m.popup!
  precondition(c.menuOpen && popup.menu.items.count == 6 && popup.menu.items.last?.title == "More Actions" && window.frame.width == size.width)
  key(125)
  key(125)
  key(125)
  precondition(popup.selected == 3)
  try await snap("actions")
  key(53)
  precondition(!c.menuOpen && m.mode == 2)
  try await Task.sleep(for: .milliseconds(180))
  mouse(.leftMouseDown, center, flags: .control)
  mouse(.leftMouseUp, center)
  try await snap("context")
  let r = m.popup!.frame
  let point = CGPoint(x: r.midX, y: size.height - r.minY - TrayPopup.inset - 1.5 * TrayPopup.row)
  mouse(.leftMouseDown, point)
  mouse(.leftMouseUp, point)
  precondition(m.popup == nil)
  precondition(m.collection == [shot.stored.url])
  let tools = c.toolsMenu()
  c.showPopup(tools, at: CGPoint(x: window.frame.maxX, y: window.frame.minY))
  precondition(m.popup!.frame.maxX < size.width && m.popup!.frame.maxY < size.height)
  precondition(!tools.item(withTitle: "Undo Removal")!.isEnabled)
  key(126)
  precondition(m.popup!.selected == tools.indexOfItem(withTitle: "Clipboard"))
  key(126)
  try await snap("more")
  key(36)
  precondition(m.tool == .collection && m.headerShot == nil)
  c.showPopup(c.itemMenu(zip), at: window.frame.origin)
  precondition(m.popup!.menu.items.count == 3 && m.popup!.menu.items.last?.title == "More Actions")
  mouse(.leftMouseDown, center)
  mouse(.leftMouseUp, center)
  precondition(m.popup == nil && m.tool == .collection)
  print("PASS themed right-click, Control-click, click action, arrows, Escape, disabled undo and outside click")
  c.stopDismissalMonitoring()
  c.tray = nil
  board.clearContents()
  precondition(board.writeObjects([folder as NSURL, zip as NSURL]))
  precondition(c.importItems(board) && c.importItems(board) && m.collection.count == 3)
  try await snap("collection")
  let group = grabs(view).first { $0.files.count == 3 }!
  let output = GrabView.dragItems([], bounds: group.bounds, files: group.files)
  precondition(output.map { ($0.item as! URL).path } == m.collection.map(\.path))
  group.click()
  let received = board.readObjects(forClasses: [NSURL.self]) as! [URL]
  precondition(received.map(\.path) == m.collection.map(\.path))
  m.removeCollected(m.collection)
  precondition(m.collection.isEmpty)
  m.undoRemoval()
  precondition(m.collection.count == 3 && fm.fileExists(atPath: zip.path))
  c.openTool(nil)
  let visibleWindows = NSApp.windows.filter(\.isVisible).map(\.windowNumber).sorted()
  c.show(shot)
  try await snap("preview")
  precondition(m.headerShot == nil && m.imageSession?.shot?.id == shot.id)
  let edit = c.itemMenu(shot.file.url, shot: shot)
  edit.performActionForItem(at: edit.indexOfItem(withTitle: "Quick Markup…"))
  try await snap("markup")
  let session = m.imageSession!
  precondition(session.edits != nil && session.page == .markup)
  let start = CGPoint(x: m.galleryFrame.midX - 55, y: size.height - m.galleryFrame.minY - 177)
  let end = CGPoint(x: start.x + 96, y: start.y - 42)
  mouse(.leftMouseDown, start)
  mouse(.leftMouseDragged, end)
  mouse(.leftMouseUp, end)
  try await Task.sleep(for: .milliseconds(120))
  precondition(session.edits?.marks.count == 1)
  let convert = CGPoint(x: m.galleryFrame.midX + 55, y: size.height - m.galleryFrame.minY - 24)
  mouse(.leftMouseDown, convert)
  mouse(.leftMouseUp, convert)
  precondition(session.page == .convert)
  session.format = .jpeg
  session.scale = 0.5
  try await snap("convert")
  precondition(session.edits?.marks.count == 1 && m.mode == 2)
  precondition(NSApp.windows.filter(\.isVisible).map(\.windowNumber).sorted() == visibleWindows)
  session.save(in: m)
  for _ in 0..<60 where session.saving { try await Task.sleep(for: .milliseconds(50)) }
  precondition(m.imageSession == nil && m.all.count == 2 && m.mode == 2 && m.filter == .screenshots)
  let converted = m.all[0]
  precondition(converted.file.url.pathExtension == "jpg" && ImageEdits(converted.file.url)?.original.width == 300)
  m.dismiss([converted])
  m.shape = .edge
  edit.performActionForItem(at: edit.indexOfItem(withTitle: "Compress or Convert…"))
  precondition(m.imageSession?.page == .convert && m.imageSession?.format == .jpeg)
  try await snap("edge-convert")
  let edgeSession = m.imageSession!
  m.fold()
  m.show()
  precondition(m.imageSession === edgeSession)
  try await Task.sleep(for: .milliseconds(500))
  let back = CGPoint(x: m.galleryFrame.minX + 28, y: size.height - m.galleryFrame.minY - 24)
  mouse(.leftMouseDown, back)
  mouse(.leftMouseUp, back)
  precondition(m.imageSession == nil && m.mode == 2)
  m.shape = .pocket
  print("PASS inline preview, markup drag, conversion, save copy, fold and back in one Tray window")
  for tool in [TrayTool.pinned, .search, .clipboard] {
    c.openTool(tool)
    try await snap(tool.rawValue)
    precondition(m.mode == 2 && m.tool == tool)
  }
  precondition(!c.clipboardHistory.enabled && !prefs.bool(forKey: "arrivalSound"))
  let settings = c.preferencesMenu()
  settings.performActionForItem(at: settings.indexOfItem(withTitle: "Arrival Sound"))
  precondition(prefs.bool(forKey: "arrivalSound"))
  m.dismiss([shot], undoable: true)
  m.clearUndo()
  precondition(!stored.file.current && sample.file.current)
  print("PASS file pinning, undo, tools menu, multi-app collection, drag writers and copy")
}
