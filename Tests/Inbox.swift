import AppKit
import SwiftUI

@MainActor func checkInbox(root: URL, board: NSPasteboard, pref: UserDefaults) async throws {
  let controller = Controller()
  let m = controller.model
  m.clipboard = board
  let window = controller.panel(size, Tray(m: m))
  window.setFrameOrigin(CGPoint(x: -9000, y: -9000))
  window.orderFrontRegardless()
  defer { window.orderOut(nil) }
  let view = window.contentView!
  func settle(_ name: String? = nil) async {
    try? await Task.sleep(for: .milliseconds(520))
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    guard let name else { return }
    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: rep)
    let out = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
      .appendingPathComponent("inbox-" + name + ".png")
    try! rep.representation(using: .png, properties: [:])!.write(to: out)
  }
  func tree(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(tree) }
  func grabs(_ batch: Batch, circles: Bool = false) -> [GrabView] {
    let ids = Set(batch.shots.map(\.id))
    return tree(view).compactMap { $0 as? GrabView }.filter {
      ($0.bounds.size == CGSize(width: 32, height: 32)) == circles
        && !$0.visibleRect.isEmpty && $0.shots.first.map { ids.contains($0.id) } == true
    }
  }
  func center(_ v: NSView) -> CGPoint {
    v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil)
  }
  func header(_ batch: Batch) -> GrabView {
    guard
      let title = grabs(batch).first(where: { $0.showHand && $0.shots.count == batch.shots.count })
    else {
      fatalError(
        "Missing title for \(batch.shots.count) shots. Visible targets \(grabs(batch).map { center($0) })"
      )
    }
    return title
  }
  func click(_ point: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      NSApp.sendEvent(
        NSEvent.mouseEvent(
          with: kind, location: point, modifierFlags: kind == .leftMouseDown ? flags : [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
          pressure: 1)!)
    }
  }
  func scrollToNewest() async {
    let list = tree(view).compactMap { $0 as? NSScrollView }.first!
    list.contentView.scroll(to: .zero)
    list.reflectScrolledClipView(list.contentView)
    await settle("backTop")
    precondition(list.contentView.bounds.minY < 1, "Could not return to newest batch")
  }
  func disclosure(_ batch: Batch) {
    click(CGPoint(x: m.inboxFrame.maxX - 20, y: center(header(batch)).y))
  }
  func verifyDrag(_ source: GrabView, _ shots: [Shot]) throws {
    let items = GrabView.dragItems(source.shots, bounds: source.bounds)
    precondition(items.count == shots.count && items.allSatisfy { $0.draggingFrame.height > 0 })
    board.clearContents()
    precondition(board.writeObjects(items.map { $0.item as! NSURL }))
    try Checks.verify(board, shots, filesOnly: true)
  }

  let files = try (0..<19).map { n in
    try Checks.fixture(root.appendingPathComponent("strip-\(n).png"), 390, 844, n % 11)
  }
  let macFixture = try (0..<6).map { i in
    try Checks.fixture(root.appendingPathComponent("wide-\(i).png"), 1280, 720, 3 + i)
  }
  func checkAlignment(_ batch: Batch, columns: Int, macEdges: CGRect) {
    let tiles = grabs(batch).filter { $0.shots.count == 1 }
    precondition(tiles.count == 6)
    for i in stride(from: 0, to: 6, by: columns) {
      let row = Set(batch.shots[i..<(i + columns)].map(\.id))
      let bounds = tiles.filter { row.contains($0.shots[0].id) }
        .map { $0.convert($0.bounds, to: nil) }.reduce(CGRect.null) { $0.union($1) }
      precondition(abs(bounds.minX - macEdges.minX) < 1 && abs(bounds.maxX - macEdges.maxX) < 1)
    }
  }
  let dock = m.closedFrame
  let dockCenter = CGPoint(x: dock.midX, y: dock.midY)
  precondition(m.hit(dockCenter) && m.hit(CGPoint(x: dock.minX + 2, y: dock.midY)))
  precondition(!m.hit(CGPoint(x: dock.minX - 2, y: dock.midY)))
  precondition(!m.hit(CGPoint(x: dock.minX + 1, y: dock.minY + 1)))
  await settle("empty")
  click(CGPoint(x: dock.midX, y: size.height - dock.midY))
  await settle()
  precondition(m.mode == 2 && m.hit(dockCenter))
  precondition(m.hit(CGPoint(x: dock.minX - 8, y: dock.midY)))
  click(CGPoint(x: m.dockFrame.midX, y: size.height - m.dockFrame.midY))
  await settle()
  precondition(m.mode == 0)
  let history = History(defaults: pref, directory: root.appending(path: "History"))
  controller.preferences = pref
  let time = Date().addingTimeInterval(-60)
  func macShot(_ n: Int, _ seconds: Double) {
    m.receive([macFixture[n]], phone: false, at: time.addingTimeInterval(seconds))
  }
  m.history = history
  let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Resources").standardizedFileURL
  let tour = WelcomeTour(folders: .standard, theme: .standard, delay: .sixty, resources: resources)
  m.receive(tour.phones, phone: true)
  m.receive([tour.mac!], phone: false)
  m.tuckAway(m.latestID!)
  controller.trackOverview(at: dockCenter, now: 0)
  controller.trackOverview(at: dockCenter, now: 0.24)
  precondition(m.overview == nil)
  controller.trackOverview(at: dockCenter, now: 0.26)
  await settle("overview")
  let overview = m.overview!
  guard case .image(let shown) = overview.item else { fatalError("Missing latest screenshot") }
  precondition(shown.file == tour.mac?.file && grabs(m.groups[1]).isEmpty)
  let latest = grabs(m.groups[0]).first { $0.showHand && $0.bounds.height > 26 }!
  precondition(overview.frame.width <= 178 && overview.frame.height <= 149)
  let location = CGPoint(x: center(latest).x, y: size.height - center(latest).y)
  precondition(m.hit(location))
  controller.trackOverview(at: .zero, now: 1)
  controller.trackOverview(at: location, now: 1.1)
  precondition(m.overview != nil)
  let top = grabs(m.groups[0]).first { $0.showHand && $0.bounds.width == 48 }!
  try verifyDrag(top, m.groups[0].shots)
  try verifyDrag(latest, m.groups[0].shots)
  click(center(latest))
  precondition(m.mode == 2 && m.overview == nil)
  print("PASS one screenshot on hover, pointer travel, direct drag and click to open")
  precondition(m.expandedBatchID == m.groups[1].id && m.lines.count == 2)
  precondition(InboxTab.allCases.map(\.rawValue) == ["Screenshots", "Files", "AirDrop"])
  await settle()
  let settings = controller.trayMenu()
  precondition(settings.items.prefix(3).map(\.title) == ["Shape", "Theme", "Hide Preview After"])
  precondition(settings.items[2].badge?.stringValue == "10s")
  let shapes = settings.item(withTitle: "Shape")!.submenu!
  precondition(shapes.items.map(\.title) == ["Pocket", "Edge Tab"])
  precondition(m.shape == .pocket && shapes.items[0].state == .on)
  pref.set("Capsule", forKey: TrayShape.key)
  precondition(TrayShape.read(pref) == .pocket)
  m.theme = .midnight
  await settle("pocket-open")
  let ids = m.all.map(\.id)
  for index in [1, 0] {
    shapes.performActionForItem(at: index)
    let style = TrayShape.allCases[index]
    precondition(m.shape == style && TrayShape.read(pref) == style)
    precondition(settings.items[0].badge?.stringValue == style.rawValue)
    precondition(shapes.items.filter { $0.state == .on } == [shapes.items[index]])
    precondition(m.theme == .midnight && m.all.map(\.id) == ids && m.mode == 2)
    await settle(index == 1 ? "edge-open" : nil)
    let control = m.dockFrame
    precondition(m.hit(CGPoint(x: control.midX, y: control.midY)))
    if style == .edge {
      precondition(m.headerShot?.id == ids.first)
      precondition(control.maxX == m.galleryFrame.minX && control.midY == m.galleryFrame.midY)
    }
    click(CGPoint(x: control.midX, y: size.height - control.midY))
    await settle(index == 1 ? "edge-closed" : "pocket-closed")
    precondition(m.mode == 0)
    let frame = m.dockFrame
    let middle = CGPoint(x: frame.midX, y: frame.midY)
    precondition(m.hit(middle) && !m.hit(CGPoint(x: frame.minX + 1, y: frame.minY + 1)))
    if style == .edge {
      precondition(frame.maxX == size.width && m.hit(CGPoint(x: frame.maxX - 1, y: frame.midY)))
      controller.trackOverview(at: middle, now: 1)
      controller.trackOverview(at: middle, now: 1.3)
      precondition(m.overview!.frame.maxY < frame.minY)
      click(CGPoint(x: middle.x, y: size.height - middle.y))
    } else {
      let grip = grabs(m.groups[0]).first { $0.showHand }!
      click(center(grip))
    }
    await settle()
    precondition(m.mode == 2 && m.overview == nil)
  }
  print("PASS two shape options, persistence, opening, collapse, curved hit testing and direct Pocket drag")
  let themes = settings.item(withTitle: "Theme")!.submenu!
  precondition(themes.items.map(\.title) == ["Default", "Glacier", "Midnight", "Sunset", "Sage", "Espresso"])
  for item in themes.items.reversed() {
    themes.performActionForItem(at: themes.index(of: item))
    precondition(TrayTheme.read(pref) == m.theme && item.title == m.theme.rawValue)
    precondition(settings.items[1].badge?.stringValue == item.title)
    precondition(themes.items.filter { $0.state == .on } == [item])
    await settle("theme-" + item.title)
    precondition(m.expandedBatchID == m.groups[1].id && m.all.count == 4)
  }
  m.dismiss(m.all)
  await settle()
  print("PASS six themes, saved choice, tour layout and three-image AirDrop")
  // This offscreen view needs the Files store, without taking the user's keyboard focus.
  m.host = controller
  let recording = root.appending(path: "Screen Recording 2026-12-24 at 7.15.00 PM.mov")
  let archive = root.appending(path: "Design resources.zip")
  for file in [recording, archive] { try Data("fixture".utf8).write(to: file) }
  controller.filesArrived([recording, archive, root, macFixture[1].file.url])
  await settle("recording")
  let card = tree(view).compactMap { $0 as? GrabView }.first { $0.fileURL != nil }!
  precondition(card.fileURL?.lastPathComponent == recording.lastPathComponent)
  let cardPoint = center(card)
  precondition(m.hit(CGPoint(x: cardPoint.x, y: size.height - cardPoint.y)))
  card.didDrop?([])
  controller.checkIdle(hovering: false, now: 1)
  controller.checkIdle(hovering: true, now: 5)
  controller.checkIdle(hovering: false, now: 6)
  controller.checkIdle(hovering: false, now: 15.99)
  precondition(m.floatingFile != nil)
  controller.checkIdle(hovering: false, now: 16)
  precondition(m.floatingFile == nil && controller.recentFiles.urls.count == 4)
  controller.filesArrived([archive])
  await settle("zip")
  let zipCard = tree(view).compactMap { $0 as? GrabView }.first { $0.fileURL == m.floatingFile && $0.fileURL != nil }!
  zipCard.didDrop?(.copy)
  precondition(m.floatingFile == nil)
  m.show()
  await settle()
  click(CGPoint(x: dock.maxX - 360 + 144, y: DockLayout.bottom + m.panelHeight - 30))
  await settle("files")
  precondition(m.filter == .files && m.lines.isEmpty)
  let fileRows = tree(view).compactMap { $0 as? GrabView }.filter { $0.fileURL != nil && $0.bounds.height <= 49 }
  precondition(fileRows.count == 4)
  for row in fileRows {
    let drag = GrabView.dragItems([], bounds: row.bounds, fileURL: row.fileURL)
    precondition(drag.count == 1 && drag[0].item as? URL == row.fileURL)
  }
  let firstRow = fileRows.first { $0.fileURL?.lastPathComponent == recording.lastPathComponent }!
  click(CGPoint(x: dock.maxX - 56, y: center(firstRow).y))
  precondition(board.string(forType: .fileURL) == firstRow.fileURL?.absoluteString)
  click(CGPoint(x: dock.maxX - 28, y: center(firstRow).y))
  precondition(controller.recentFiles.urls.count == 3 && FileManager.default.fileExists(atPath: recording.path))
  controller.arrived([macFixture[0]], phone: false)
  await settle("direct-drag")
  precondition(m.mode == 0 && m.floating?.shots.first?.file == macFixture[0].file)
  let floating = m.floating!
  let grip = grabs(floating).first { $0.showHand && $0.bounds.height > 26 }!
  precondition(center(grip).y > size.height - dock.minY)
  try verifyDrag(grip, floating.shots)
  grip.didDrop?([])
  precondition(m.floating != nil)
  grip.didDrop?(.copy)
  precondition(m.floating == nil && m.all.count == 1)
  let video = root.appending(path: "A long recording filename for the overview.mp4")
  try Data("fixture".utf8).write(to: video)
  controller.recentFiles.add([archive, video])
  m.theme = .midnight
  controller.trackOverview(at: dockCenter, now: 2)
  controller.trackOverview(at: dockCenter, now: 2.26)
  await settle("overview-files")
  let hoverFiles = tree(view).compactMap { $0 as? GrabView }.filter { $0.fileURL != nil }
  precondition(hoverFiles.count == 1 && hoverFiles[0].fileURL == archive.resolvingSymlinksInPath())
  let panel = m.overview!.frame
  precondition(!m.hit(panel.origin) && panel.size == m.fileFrame.size)
  let icon = hoverFiles[0], p = center(icon)
  precondition(m.hit(CGPoint(x: p.x, y: size.height - p.y)))
  let fileDrag = GrabView.dragItems([], bounds: icon.bounds, fileURL: icon.fileURL)
  precondition(fileDrag.count == 1 && fileDrag[0].item as? URL == icon.fileURL)
  click(p)
  precondition(m.mode == 2 && m.filter == .files && m.overview == nil)
  m.fold()
  controller.trackOverview(at: dockCenter, now: 2.4)
  controller.trackOverview(at: dockCenter, now: 2.7)
  precondition(m.overview != nil)
  controller.trackOverview(at: .zero, now: 3)
  controller.trackOverview(at: .zero, now: 3.19)
  precondition(m.overview == nil)
  m.theme = .standard
  m.dismiss(m.all)
  m.host = nil
  await settle()
  print("PASS Files tab, movie, ZIP and folder drags, 10-second timeout, copy, removal and direct screenshot drag")
  func checkAutoCopy() async throws {
    let before = board.changeCount
    m.receive([files[0]], phone: true)
    macShot(0, 0)
    await settle()
    let menu = controller.trayMenu()
    precondition(menu.item(withTitle: "Group Mac Screenshots") == nil)
    let item = menu.item(withTitle: "Auto-Copy")!
    func toggle() { menu.performActionForItem(at: menu.index(of: item)) }
    precondition(!m.autoCopy && item.state == .off && board.changeCount == before)
    toggle()
    precondition(pref.bool(forKey: Controller.autoCopyKey))
    precondition(controller.trayMenu().item(withTitle: "Auto-Copy")?.state == .on)
    let relaunched = Model()
    relaunched.clipboard = board
    relaunched.autoCopy = pref.bool(forKey: Controller.autoCopyKey)
    relaunched.restore(history.restore())
    await settle()
    precondition(board.changeCount == before && relaunched.all.count == 2)
    print("PASS Auto-Copy starts off, persists, leaves existing history and clipboard alone")

    func verifyArrival(_ count: Int, _ name: String) async throws {
      await settle(name)
      let shots = m.floating!.shots
      precondition(shots.count == count && m.autoCopiedIDs == shots.map(\.id))
      precondition(m.copiedIDs.isEmpty)
      try Checks.verify(board, shots)
    }
    macShot(1, 1)
    try await verifyArrival(1, "copy-mac-single")
    macShot(2, 1.1)
    macShot(3, 1.2)
    try await verifyArrival(1, "copy-mac-retake")
    precondition(m.floating?.shots.first?.file == macFixture[3].file)
    precondition(m.groups.prefix(4).allSatisfy { $0.shots.count == 1 })
    m.receive(Array(macFixture[4...5]), phone: false)
    try await verifyArrival(1, "copy-mac-together")
    precondition(m.all.prefix(6).map(\.file) == macFixture.reversed().map(\.file))
    m.receive([files[1]], phone: true)
    try await verifyArrival(1, "copy-phone-single")
    m.receive(Array(files[2...4]), phone: true)
    try await verifyArrival(3, "copy-phone-group")
    let batch = m.floating!
    m.toggleSpread()
    await settle()
    precondition(m.unfolded && m.pending?.id == batch.id)
    m.toggleSpread()
    await settle("copy-after")
    precondition(m.autoCopiedIDs.isEmpty && m.pending?.id == batch.id)
    print("PASS Auto-Copy singles, rapid Mac retakes, simultaneous arrivals, AirDrop group, full quality and sticky preview")

    // An unrelated newer clipboard write always wins.
    macShot(5, 17)
    board.clearContents()
    board.setString("Keep me", forType: .string)
    let protected = board.changeCount
    let stale = Transfer.prepare(batch.shots.map(\.file))!
    precondition(!Transfer.write(stale, to: board, ifUnchanged: protected - 1))
    await settle()
    precondition(board.changeCount == protected && m.notice == nil)
    m.receive(Array(files[5...7]), phone: true)
    toggle()
    await settle()
    precondition(!pref.bool(forKey: Controller.autoCopyKey) && item.state == .off)
    precondition(board.changeCount == protected && m.autoCopiedIDs.isEmpty)
    m.copy(batch.shots)
    await settle()
    try Checks.verify(board, batch.shots)
    m.dismiss(m.all)
    await settle()
    print("PASS Auto-Copy yields to a newer clipboard, cancels on disable and preserves manual copy")
  }
  try await checkAutoCopy()
  controller.recentFiles.add([archive], at: time.addingTimeInterval(-1))
  for i in 0..<4 { macShot(i, Double(i) / 10) }
  let newestFirst = macFixture.prefix(4).reversed().map(\.file)
  precondition(m.groups.count == 4 && m.all.map(\.file) == newestFirst)
  precondition(m.floating?.shots.map(\.file) == [macFixture[3].file])
  m.toggleSpread()
  precondition(!m.unfolded)
  await settle("mac-retake")
  let saved = Model()
  saved.restore(history.restore())
  precondition(saved.groups.count == 4 && saved.all.map(\.file) == newestFirst)
  let legacyMac = History.Record(phone: false, files: newestFirst, receivedAt: time)
  let legacyDrop = History.Record(phone: true, files: files.prefix(3).map(\.file))
  pref.set(try JSONEncoder().encode([legacyMac, legacyDrop]), forKey: History.key)
  let restoredMac = Model()
  restoredMac.restore(history.restore())
  precondition(restoredMac.groups.map { $0.shots.count } == [1, 1, 1, 1, 3])
  precondition(restoredMac.all.map(\.file) == newestFirst + legacyDrop.files)
  precondition(restoredMac.groups.prefix(4).allSatisfy { $0.receivedAt == time })
  precondition(restoredMac.pending == nil)
  m.tuckAway(m.latestID!)
  controller.trackOverview(at: dockCenter, now: 4)
  controller.trackOverview(at: dockCenter, now: 4.26)
  await settle("hover-retakes")
  guard case .image(let retake) = m.overview?.item else { fatalError("File hid the newer capture") }
  precondition(retake.file == newestFirst[0] && grabs(m.groups[1]).isEmpty)
  let latestGrip = grabs(m.groups[0]).first { $0.showHand && $0.bounds.height > 26 }!
  try verifyDrag(latestGrip, [retake])
  click(center(latestGrip))
  precondition(m.mode == 2 && !m.choosing && m.overview == nil)
  await settle("mac-retakes")
  precondition(m.lines.map { $0.shots.count } == [1, 3])
  let recent = m.lines[1]
  try verifyDrag(header(recent), recent.shots)
  click(center(header(recent)))
  precondition(m.choosing && m.chosen.map(\.id) == recent.shots.map(\.id))
  m.cancelSelection()
  await settle()
  let newest = m.all[0], oldest = m.all[3]
  let firstTile = grabs(m.lines[0]).first { $0.shots.first?.id == newest.id }!
  let lastTile = grabs(recent).first { $0.shots.first?.id == oldest.id }!
  precondition(firstTile.bounds.height == 124 && m.headerShot?.id == newest.id)
  try verifyDrag(firstTile, [newest])
  click(center(firstTile), .command)
  await settle()
  click(center(lastTile), .shift)
  await settle("mac-range")
  precondition(m.chosen.map(\.file) == newestFirst)
  try verifyDrag(grabs(m.lines[0]).first { $0.shots.count == 4 }!, m.chosen)
  m.copy(m.chosen)
  await settle()
  try Checks.verify(board, m.chosen)
  m.fold()
  m.dismiss(m.all)
  await settle()
  print("PASS Mac retakes stay separate, old stacks restore in order, manual range copy and drag")

  let strip = try Checks.fixture(root.appending(path: "menu-strip.png"), 786, 134, 2)
  m.receive([strip], phone: false)
  m.show()
  for style in [TrayShape.edge, .pocket] {
    m.shape = style
    let shot = m.headerShot!
    m.hot = shot.id
    await settle(style == .edge ? "edge-strip" : "pocket-strip")
    let tabTop = m.galleryFrame.minY
    let preview = grabs(m.groups[0]).first { $0.bounds.width == 226 }!
    let rect = preview.convert(preview.bounds, to: nil)
    precondition(abs(size.height - rect.minY - (tabTop - 6)) < 1 && rect.height < 40)
    precondition(m.hit(CGPoint(x: rect.midX, y: size.height - rect.midY)))
    precondition(!m.hit(CGPoint(x: rect.minX - 20, y: tabTop - 20)))
    precondition(!m.hit(CGPoint(x: rect.midX, y: tabTop - 75)))
    let copy = grabs(m.groups[0]).first { $0.bounds.height == 29 }!
    precondition(rect.contains(copy.convert(copy.bounds, to: nil)))
    try verifyDrag(preview, [shot])
  }
  m.dismiss(m.all)
  await settle()
  print("PASS wide Pocket and Edge Tab previews sit six points above tabs with no hit target behind it")

  m.receive(Array(files.prefix(4)), phone: true)
  await settle("drop-stack")
  let stackBatch = m.floating!
  let grid = m.grid(stackBatch)
  precondition(grid.columns == 3 && grid.rowCount == 2 && grid.bounds.minX > 0)
  m.toggleSpread()
  await settle("drop-grid")
  precondition(m.hit(CGPoint(x: grid.bounds.midX, y: grid.bounds.midY)))
  let points = stackBatch.shots.map { shot in
    center(grabs(stackBatch).first { $0.shots.count == 1 && $0.shots[0].id == shot.id }!)
  }
  let change = board.changeCount
  m.hot = stackBatch.shots[3].id
  await settle("drop-hover")
  click(points[3], .shift)
  precondition(m.choosing && m.selected == [stackBatch.shots[3].id], "Shift-click at \(points[3]) selected \(m.selected), expected \(stackBatch.shots[3].id)")
  await settle("shift-first")
  m.shiftHeld = true
  m.hot = stackBatch.shots[1].id
  await settle("shift-preview")
  precondition(stackBatch.shots.filter(m.highlighted).count == 3 && m.selected.count == 1)
  click(points[1], .shift)
  m.shiftHeld = false
  await settle("shift-stack")
  precondition(m.chosen.map(\.id) == stackBatch.shots.suffix(3).map(\.id) && board.changeCount == change)
  let bar = m.stackBar!
  let clear = CGPoint(x: bar.minX + 108, y: size.height - bar.midY)
  precondition(m.hit(CGPoint(x: clear.x, y: bar.midY)))
  click(clear)
  await settle("shift-stack-cleared")
  precondition(m.choosing && m.selected.isEmpty && m.pending?.shots.count == 4)
  click(points[0], .shift)
  click(points[1], .shift)
  precondition(m.chosen.map(\.id) == stackBatch.shots.prefix(2).map(\.id))
  await settle()
  try verifyDrag(grabs(stackBatch).first { $0.shots.count == 2 }!, m.chosen)
  m.show()
  precondition(!m.choosing && m.selected.isEmpty && m.stackBar == nil)
  precondition(m.expandedBatchID == stackBatch.id)
  m.fold(collapseStack: true)
  m.dismiss(m.all)
  await settle()
  print("PASS AirDrop Shift-click on Copy, reverse range preview, sticky Clear, fresh anchor and original drag")
  m.receive(Array(files[0..<2]), phone: true)
  m.receive(Array(files[2..<5]), phone: true)
  m.receive([macFixture[0]], phone: false, at: Date().addingTimeInterval(-6))
  m.receive([macFixture[1]], phone: false)
  m.receive(Array(files[5..<11]), phone: true)
  let stack = m.stickyRect(m.groups[0])
  precondition(stack.maxY < dock.minY && stack.width == 79 && stack.height == 172)
  precondition(m.collapseRect(m.groups[0]).maxX <= size.width)
  precondition(m.hit(dockCenter) && dock.width == 57 && dock.height == 51)
  await settle("dock")
  m.toggleSpread()
  await settle("sticky")
  m.show()
  precondition(m.expandedBatchID == m.groups[0].id)
  await settle("handoff")
  m.toggleBatch(m.groups[0].id)
  m.fold()
  precondition(!m.unfolded)
  await settle()
  print("PASS Pocket press targets, sticky sizing and expanded batch handoff")
  m.show()
  await settle("aligned")
  let six = m.groups[0]
  let macPair = m.lines[1]
  precondition(macPair.shots.count == 2 && !macPair.isBatch)
  let macEdges = grabs(macPair).map { $0.convert($0.bounds, to: nil) }
    .reduce(CGRect.null) { $0.union($1) }
  precondition(abs(macEdges.width - 334) < 1)
  checkAlignment(six, columns: 6, macEdges: macEdges)
  let mac = macPair.shots[0]
  let phone = six.shots[1]
  let places = six.shots.map { shot in
    center(grabs(six).first { $0.shots.count == 1 && $0.shots[0].id == shot.id }!)
  }
  let macPoint = center(grabs(macPair).first { $0.shots.first?.id == mac.id }!)
  let before = m.all.map(\.id)
  let stored = pref.data(forKey: History.key)
  m.hot = mac.id
  await settle()
  click(macPoint, .command)
  await settle("shift-anchor")
  precondition(m.selected == [mac.id])
  click(places[2], .shift)
  await settle("shift-mixed")
  precondition(m.chosen.map(\.id) == six.shots.suffix(4).map(\.id) + [mac.id])
  click(places[5], .shift)
  precondition(m.selected == [mac.id, six.shots[5].id])
  await settle()
  click(CGPoint(x: dock.maxX - 360 + 112, y: DockLayout.bottom + m.footerHeight + 22))
  await settle("shift-clear")
  precondition(m.selected.isEmpty && m.choosing && m.all.map(\.id) == before)
  precondition(pref.data(forKey: History.key) == stored && m.all.allSatisfy { $0.file.current })
  click(places[0], .shift)
  click(places[3], .shift)
  precondition(m.chosen.map(\.id) == six.shots.prefix(4).map(\.id))
  m.select(mac)
  m.filter = .airDrop
  precondition(m.hidden == 1 && m.selected.count == 5)
  m.clearSelection()
  m.filter = .screenshots
  m.select(macPair.shots[1], extending: true)
  precondition(m.chosen.map(\.id) == [macPair.shots[1].id])
  m.cancelSelection()
  await settle()
  print("PASS Shift-click across sources, shrink, Clear only selection and select again")
  m.hot = mac.id
  await settle("hover-circle")
  let circle = grabs(macPair, circles: true).first { $0.shots.first?.id == mac.id }!
  click(center(circle))
  precondition(m.choosing && m.selected == [mac.id] && m.hot == nil)
  await settle()
  let phoneTile = grabs(six).first { $0.shots.count == 1 && $0.shots.first?.id == phone.id }!
  click(center(phoneTile))
  await settle("selection")
  precondition(m.selected == [mac.id, phone.id] && grabs(six, circles: true).isEmpty)
  let sources = grabs(six).filter { $0.shots.count == 2 }
  precondition(sources.count == 2)
  for source in sources { try verifyDrag(source, m.chosen) }
  sources[0].didDrop?([])
  precondition(m.choosing && m.selected == [mac.id, phone.id])
  click(CGPoint(x: dock.maxX - 59, y: DockLayout.bottom + m.footerHeight + 22))
  await settle("selection-copied")
  precondition(m.confirmed(m.chosen) && m.selected.count == 2)
  try Checks.verify(board, m.chosen)
  sources[1].didDrop?(.copy)
  precondition(!m.choosing && m.selected.isEmpty && m.mode == 2)
  await settle()
  let stripCircle = grabs(six, circles: true).first { $0.shots.first?.id == phone.id }!
  click(center(stripCircle))
  precondition(m.choosing && m.selected == [phone.id])
  await settle()
  click(center(phoneTile))
  precondition(m.choosing && m.selected.isEmpty)
  m.cancelSelection()
  await settle()
  print("PASS Mac and compact AirDrop circles, mixed drag from either tile, cancel, Copy and drop")
  disclosure(six)
  await settle("aligned-expanded")
  checkAlignment(six, columns: 3, macEdges: macEdges)
  print("PASS six-wide strip and both expanded rows align to paired Mac screenshots")
  // Switch tabs independently of removing the two temporary Mac files.
  m.filter = .airDrop
  await settle()
  m.dismiss(macPair.shots)
  let three = m.groups[1]
  await settle("strip")
  precondition(m.lines.map { $0.shots.count } == [6, 3, 2] && m.expandedBatchID == nil)
  precondition(grabs(six).filter({ $0.shots.count == 1 }).count == 6)
  try verifyDrag(header(six), six.shots)
  try verifyDrag(grabs(six).first { $0.shots.first?.id == six.shots[2].id }!, [six.shots[2]])
  disclosure(six)
  await settle("expanded")
  precondition(m.expandedBatchID == six.id && grabs(six).filter({ $0.shots.count == 1 }).count == 6)
  let rows = Set(grabs(six).filter { $0.shots.count == 1 }.map { Int(center($0).y.rounded()) })
  precondition(rows.count == 2)
  try verifyDrag(header(six), six.shots)
  let copyGrip = grabs(six).first { !$0.showHand && $0.shots.count == 6 }!
  try verifyDrag(copyGrip, six.shots)
  precondition(
    GrabView.dragItems(six.shots, bounds: copyGrip.bounds).first!.draggingFrame.height == 144)
  click(CGPoint(x: m.inboxFrame.maxX - 69, y: center(header(six)).y))
  await settle("copied")
  precondition(m.confirmed(six.shots))
  try Checks.verify(board, six.shots)
  disclosure(six)
  await settle()
  precondition(m.expandedBatchID == nil)
  click(center(header(three)))
  await settle("second")
  precondition(m.expandedBatchID == three.id)
  print(
    "PASS header and tile drag, chevron, two rows of three, Copy all, collapse and expand older")
  precondition(center(header(six)).y < 485)
  disclosure(six)
  await settle("switch")
  precondition(m.expandedBatchID == six.id && grabs(six).filter({ $0.shots.count == 1 }).count == 6)
  m.filter = .files
  precondition(m.lines.isEmpty && m.expandedBatchID == nil)
  m.filter = .screenshots
  m.receive(Array(files[11...]), phone: true)
  let eight = m.groups[0]
  await settle("overflow")
  precondition(grabs(eight).filter({ $0.shots.count == 1 }).count == 6)
  disclosure(six)
  await settle("olderSix")
  precondition(m.expandedBatchID == six.id)
  precondition(
    grabs(six).filter({ $0.shots.count == 1 && $0.visibleRect.height >= 170 }).count == 6)
  disclosure(six)
  await settle()
  precondition(m.expandedBatchID == nil)
  await scrollToNewest()
  try verifyDrag(header(eight), eight.shots)
  click(CGPoint(x: m.inboxFrame.maxX - 54, y: center(header(eight)).y))
  await settle()
  precondition(m.confirmed(eight.shots))
  try Checks.verify(board, eight.shots)
  let more = grabs(eight).first {
    $0.shots.count == 8 && center($0).y < center(header(eight)).y - 40
  }!
  click(center(more))
  precondition(m.expandedBatchID == eight.id)
  await settle("eight")
  let scroll = tree(view).compactMap { $0 as? NSScrollView }.first!
  let end = scroll.documentView!.bounds.height - scroll.contentView.bounds.height
  scroll.contentView.scroll(to: CGPoint(x: 0, y: min(189, end)))
  scroll.reflectScrolledClipView(scroll.contentView)
  await settle("eightScroll")
  let last = eight.shots.last!
  try verifyDrag(grabs(eight).first { $0.shots.first?.id == last.id }!, [last])
  m.select(eight.shots[1])
  m.select(last, extending: true)
  precondition(m.chosen.map(\.id) == eight.shots.dropFirst().map(\.id))
  m.toggleBatch(eight.id)
  m.select(six.shots[0], extending: true)
  precondition(m.chosen.map(\.id) == eight.shots[1...5].map(\.id) + [six.shots[0].id])
  m.clearSelection()
  m.pick(last)
  precondition(m.chosen.map(\.id) == [last.id])
  m.fold()
  precondition(m.selected.isEmpty && m.expandedBatchID == nil)
  let restored = Model()
  restored.restore(history.restore())
  precondition(restored.groups.map(\.receivedAt) == m.groups.map(\.receivedAt))
  let legacy = History.Record(phone: true, files: six.shots.map(\.file))
  pref.set(try JSONEncoder().encode([legacy]), forKey: History.key)
  let older = history.restore()
  precondition(older.count == 1 && older[0].2 == nil && older[0].0.count == 6)
  m.show()
  m.toggleBatch(eight.id)
  m.dismiss(Array(eight.shots.dropLast()))
  precondition(m.expandedBatchID == nil && m.lines.first?.shots.count == 1)
  m.receive([files[12]], phone: false)
  m.receive([files[13]], phone: false)
  precondition(m.lines.prefix(2).allSatisfy { !$0.phone && $0.shots.count == 1 })
  print(
    "PASS 8-file overflow, compact copy, scroll, selection, old and new history, dismissal, Mac pairing"
  )
}
