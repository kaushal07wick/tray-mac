import AppKit

@MainActor func checkLibrary(root: URL) async throws {
  let suite = "local.TrayLibrary." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let home = root.appending(path: suite)
  let fm = FileManager.default
  try fm.createDirectory(at: home, withIntermediateDirectories: true)
  let history = History(defaults: defaults, directory: home.appending(path: "History"))
  let m = Model()
  m.history = history
  let now = Date()
  let lastMonth = now.addingTimeInterval(-32 * 86_400)
  let samples = try (1...4).map { try Checks.fixture(home.appending(path: "capture\($0).png"), 280, 210, 2) }
  let copies = samples.map(history.keep)
  for copy in copies { m.receive([copy], phone: false, at: lastMonth) }
  precondition(m.expiredCopies(now: now).isEmpty)
  let first = m.all.first!
  m.togglePin(first)
  let saved = m.all[1]
  m.chooseCollection("Project")
  m.collect([saved.stored.url, saved.stored.url])
  m.chooseCollection("Personal")
  m.collect([saved.stored.url])
  m.chooseCollection("Quick")
  precondition(m.collection.isEmpty && m.allCollected == [saved.stored.url])
  m.dismiss([saved], undoable: true)
  m.dismiss([first], undoable: true)
  precondition(m.undoCount == 2 && m.pinned.isEmpty && m.allCollected.isEmpty)
  precondition(m.undoBytes == saved.stored.size + first.stored.size)
  m.undoRemoval()
  m.undoRemoval()
  precondition(m.undoAction == nil && m.undoBytes == 0 && m.pinned.contains(first.stored.url))
  precondition(m.collections["Project"] == [saved.stored.url] && m.collections["Personal"] == [saved.stored.url])
  m.chooseCollection("Project")
  m.removeCollected([saved.stored.url])
  m.chooseCollection("Personal")
  m.undoRemoval()
  precondition(m.collectionName == "Project" && m.collection == [saved.stored.url])
  m.saveSnippet("   ")
  m.saveSnippet("  let example = true\n")
  m.saveSnippet("  let example = true\n")
  precondition(m.snippets == ["  let example = true\n"])
  let restored = Model()
  restored.history = history
  restored.restore(history.restore())
  precondition(restored.collections == m.collections && restored.snippets == m.snippets)
  restored.deleteSnippet(restored.snippets[0])
  precondition(restored.snippets.isEmpty && restored.all.count == 4)
  let moved = home.appending(path: "moved.png")
  try fm.moveItem(at: samples[0].file.url, to: moved)
  m.cleanupDays = 30
  precondition(m.expiredCopies(now: now).map(\.stored) == [copies[1].file])
  m.cleanExpired(now: now)
  precondition(!copies[1].file.current && samples[1].file.current && copies[0].file.current)
  precondition(first.stored.current && saved.stored.current && m.all.count == 3)
  for _ in 0..<15 { m.saveUndo { _ in } }
  precondition(m.undoCount == 10)
  m.clearUndo()
  precondition(m.undoCount == 0)
  print("PASS named collections, saved snippets, multi-step undo and safe opt-in cleanup")

  let invoice = home.appending(path: "Invoice 12.pdf")
  let movie = home.appending(path: "Record.mov")
  try Data("invoice".utf8).write(to: invoice)
  try Data("movie".utf8).write(to: movie)
  let items = [LibraryItem(invoice), LibraryItem(movie), LibraryItem(first)]
  let folders = SmartFolder.groups(items, downloads: home)
  precondition(folders[.documents]?.first?.url == invoice && folders[.movies]?.first?.url == movie)
  precondition(folders[.shots]?.count == 1 && folders[.downloads]?.count == 3)
  let bills = await LibraryScan.invoices(items)
  precondition(bills.map(\.url) == [invoice])
  let twin = home.appending(path: "exact.png")
  try fm.copyItem(at: first.stored.url, to: twin)
  let related = try Checks.fixture(home.appending(path: "portrait.jpg"), 280, 210, 2)
  let groups = await LibraryScan.duplicates([LibraryItem(first), LibraryItem(twin), LibraryItem(related.file.url)])
  precondition(groups.contains { $0.title == "Identical files" && $0.items.count == 2 })
  precondition(groups.contains { $0.title == "Similar images" && $0.items.count == 2 })
  let index = TraySearchIndex()
  var found = [LibraryItem]()
  await index.search("that screenshot with the blue circle", items: items,
                     suggestions: [first.stored.url: "Circle.png"]) { matches, _ in found = matches }
  precondition(found.map(\.url) == [first.file.url])
  await index.search("that screenshot with the red car", items: items,
                     suggestions: [first.stored.url: "Credit card.png"]) { matches, _ in found = matches }
  precondition(found.isEmpty)
  print("PASS smart folders, invoice detection, duplicate and similar images, natural-language color search")
}
