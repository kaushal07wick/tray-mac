import AppKit

@MainActor func checkHistory(root: URL, board: NSPasteboard) async throws {
  let suite = "local.TrayHistory." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let fm = FileManager.default
  let folder = root.appending(path: suite)
  let workspace = folder.appending(path: "Workspace")
  try fm.createDirectory(at: workspace, withIntermediateDirectories: true)
  let history = History(defaults: defaults, directory: folder.appending(path: "History"))
  let path = folder.appending(path: "Screenshot 1.png")
  let old = try Checks.fixture(path, 1200, 650, 3)
  let bytes = try Data(contentsOf: path)
  let record = History.Record(phone: false, files: [old.file])
  defaults.set(try JSONEncoder().encode([record]), forKey: History.key)
  let model = Model()
  model.history = history
  model.restore(history.restore())
  history.save(model.groups)
  let first = model.all[0]
  precondition(first.file == old.file && first.stored != old.file)
  let parent = first.stored.url.deletingLastPathComponent()
  let permissions = try fm.attributesOfItem(atPath: parent.path)[.posixPermissions] as! NSNumber
  precondition(permissions.intValue & 0o077 == 0)
  let moved = workspace.appending(path: path.lastPathComponent)
  try fm.moveItem(at: path, to: moved)
  precondition(first.file == first.stored && first.file.thumbnail() != nil)
  let replacement = try Checks.fixture(path, 640, 400, 7)
  model.receive([history.keep(replacement)], phone: false)
  precondition(model.all.count == 2 && first.file != replacement.file)
  let second = model.all[0]
  try fm.removeItem(at: path)
  let restored = Model()
  restored.history = history
  restored.restore(history.restore())
  precondition(restored.all.map(\.file) == [second.stored, first.stored])
  let payload = Transfer.prepare(restored.all.map(\.file))!
  precondition(payload[1].bytes == bytes && Transfer.write(payload, to: board))
  try Checks.verify(board, restored.all)
  let drag = GrabView.dragItems(restored.all, bounds: CGRect(x: 0, y: 0, width: 80, height: 140))
  board.clearContents()
  precondition(board.writeObjects(drag.map { $0.item as! NSURL }))
  try Checks.verify(board, restored.all, filesOnly: true)
  restored.dismiss([restored.all[0]])
  precondition(!second.stored.current && first.stored.current)
  let external = Original(moved)!
  history.discard(external)
  let link = history.directory.appending(path: UUID().uuidString)
  try fm.createSymbolicLink(at: link, withDestinationURL: workspace)
  history.discard(Original(link.appending(path: moved.lastPathComponent))!)
  precondition(external.current)
  let fresh = Incoming(file: external, image: old.image)
  restored.receive((0..<History.limit).map { _ in history.keep(fresh) }, phone: true)
  precondition(restored.all.count == History.limit && !fm.fileExists(atPath: parent.path))
  restored.dismiss(restored.all)
  let remaining = try fm.contentsOfDirectory(atPath: history.directory.path)
  precondition(remaining == [link.lastPathComponent])
  let untouched = try Data(contentsOf: moved)
  precondition(untouched == bytes)
  print("PASS legacy migration, move, replacement, deletion, restore, copy, drag and history cleanup")
}
