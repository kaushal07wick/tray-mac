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

  let window = c.panel(size, Tray(m: m))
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
  let actions = tile.actions!()!
  actions.performActionForItem(at: actions.indexOfItem(withTitle: "Add to Collection"))
  precondition(m.collection == [shot.stored.url])
  let tools = c.toolsMenu()
  tools.performActionForItem(at: tools.indexOfItem(withTitle: "Collection"))
  precondition(m.tool == .collection && m.headerShot == nil)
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
