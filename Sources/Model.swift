import AppKit
import SwiftUI

let size = CGSize(width: 432, height: 640)
// Drawing and pointer tracking share this bottom-right anchor, even on tall displays.
enum DockLayout {
  static let cornerInset: CGFloat = 4
  static let bottom: CGFloat = 21
  static let previewRight = size.width - cornerInset
}
enum InboxLayout {
  static let macWidth: CGFloat = 162
  static let macGap: CGFloat = 10
  static let rowWidth = macWidth * 2 + macGap
}
enum InboxTab: String, CaseIterable {
  case screenshots = "Screenshots"
  case files = "Files"
  case airDrop = "AirDrop"
}
let timeScale: Double = 1
let actionBlue = Color(red: 0.015, green: 0.38, blue: 0.88)
@MainActor final class Model: ObservableObject {

  @Published var demonstratingDrag = false
  @Published var arrivalPulse = 0
  @Published var acceptingDrop = false
  @Published var overview: Overview?
  @Published var popup: TrayPopup? {
    didSet {
      if mode != 2 && !unfolded { host?.syncDismissalMonitoring() }
    }
  }
  @Published var shape: TrayShape = .pocket
  @Published var theme: TrayTheme = .standard
  @Published var welcome: WelcomeTour?
  @Published var update: TrayUpdates?
  @Published var imageSession: ImageSession?
  @Published var tool: TrayTool?
  @Published var work: WorkPage?
  @Published var smartDrop: SmartDrop?
  @Published var privateMode = false
  @Published var fileSelection: [URL]?
  @Published var focusedFile: URL?
  @Published var suggestedNames = [URL: String]()
  @Published private(set) var collectionName = "Quick"
  @Published private(set) var collections: [String: [URL]] = ["Quick": []] {
    didSet {
      let saved = collections.filter { $0.key != "Quick" }
      if let data = try? JSONEncoder().encode(saved) {
        history?.defaults.set(data, forKey: "namedCollections")
      }
    }
  }
  var collection: [URL] {
    get { collections[collectionName] ?? [] }
    set { collections[collectionName] = newValue }
  }
  var allCollected: Set<URL> { Set(collections.values.joined()) }
  @Published var cleanupDays = 0 {
    didSet { history?.defaults.set(cleanupDays, forKey: "cleanupDays") }
  }
  @Published private(set) var snippets = [String]() {
    didSet { history?.defaults.set(snippets, forKey: "savedSnippets") }
  }
  @Published var pinned = Set<URL>() {
    didSet { history?.defaults.set(pinned.map(\.path), forKey: "pinnedShots") }
  }
  var history: History? {
    didSet {
      let paths = history?.defaults.stringArray(forKey: "pinnedShots") ?? []
      pinned = Set(paths.map { URL(fileURLWithPath: $0) })
      guard let defaults = history?.defaults else { return }
      if let data = defaults.data(forKey: "namedCollections"),
         let saved = try? JSONDecoder().decode([String: [URL]].self, from: data) {
        collections.merge(saved.mapValues { $0.filter(\.isFileURL) }) { old, _ in old }
      }
      snippets = defaults.stringArray(forKey: "savedSnippets") ?? []
      cleanupDays = defaults.integer(forKey: "cleanupDays")
    }
  }
  @Published private var removals = [(restore: (Model) -> Void, discard: (() -> Void)?, bytes: Int64)]()
  var undoAction: ((Model) -> Void)? { removals.last?.restore }
  var undoCount: Int { removals.count }
  var undoBytes: Int64 { removals.reduce(0) { $0 + $1.bytes } }
  func saveUndo(bytes: Int64 = 0, discard: (() -> Void)? = nil, restore: @escaping (Model) -> Void) {
    if removals.count == 10 { removals.removeFirst().discard?() }
    removals.append((restore, discard, bytes))
  }
  func clearUndo() {
    for entry in removals { entry.discard?() }
    removals.removeAll()
  }
  func undoRemoval() {
    guard let entry = removals.popLast() else { return }
    withAnimation(small) { entry.restore(self) }
  }
  func chooseCollection(_ title: String) {
    let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    guard !name.isEmpty else { return }
    if collections[name] == nil { collections[name] = [] }
    collectionName = name
  }
  func deleteEmptyCollection() {
    guard collection.isEmpty, collectionName != "Quick" else { return }
    let name = collectionName
    collectionName = "Quick"
    collections[name] = nil
  }
  func removeCollected(_ urls: [URL]) {
    let name = collectionName
    let old = collection
    let removed = Set(urls)
    collection.removeAll { removed.contains($0) }
    saveUndo { model in
      model.chooseCollection(name)
      let newer = model.collection
      model.collection = old
      model.collect(newer)
    }
  }
  func saveSnippet(_ text: String) {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    guard text.utf8.count <= 64 * 1024 else { warn("Snippets can be up to 64 KB."); return }
    snippets = [text] + snippets.filter { $0 != text }
  }
  func deleteSnippet(_ text: String) {
    snippets.removeAll { $0 == text }
  }
  func removeFile(_ url: URL, from files: RecentFiles) {
    if latestFile == url { presentFile(nil) }
    guard let undo = files.remove(url) else { return }
    saveUndo { model in
      if !undo() { model.warn("File unavailable") }
    }
  }
  func togglePin(_ shot: Shot) {
    let url = shot.stored.url
    if !pinned.insert(url).inserted { pinned.remove(url) }
    trim()
    saveHistory()
  }
  func collect(_ urls: [URL]) {
    var seen = Set(collection)
    let extra = urls.filter { $0.isFileURL && seen.insert($0).inserted }
    if !extra.isEmpty { collection += extra }
  }
  // Never expire a capture if its original has moved or changed.
  func expiredCopies(now: Date = Date()) -> [Shot] {
    guard let history, [7, 30, 90].contains(cleanupDays) else { return [] }
    let protected = pinned.union(allCollected)
    let before = now.addingTimeInterval(-Double(cleanupDays) * 86_400)
    return groups.filter { ($0.receivedAt ?? .distantFuture) < before }.flatMap(\.shots).filter {
      !protected.contains($0.stored.url) && !protected.contains($0.file.url)
        && $0.source?.current == true && history.owns($0.stored)
    }
  }
  func cleanExpired(now: Date = Date()) {
    let items = expiredCopies(now: now)
    if !items.isEmpty { dismiss(items) }
  }
  func saveHistory() {
    history?.save(groups, preserving: host?.blocked ?? [])
  }
  private var serial = 0
  @Published var copiedIDs = [Int]()
  @Published var notice: String?
  private var copyTask: Task<Void, Never>?
  private var clearNotice: Task<Void, Never>?
  func warn(_ message: String) {
    notice = message
    clearNotice?.cancel()
    clearNotice = Task {
      try? await Task.sleep(for: .seconds(4))
      if !Task.isCancelled { notice = nil }
    }
  }
  var hidden: Int { filter == .airDrop ? chosen.filter { !$0.phone }.count : 0 }
  func confirmed(_ items: [Shot]) -> Bool { !items.isEmpty && copiedIDs == items.map(\.id) }
  private func makeGroups(_ items: [Incoming], phone: Bool, receivedAt: Date?) -> [Batch] {
    let shots = items.map { item -> Shot in
      serial += 1
      return Shot(item, id: serial, phone: phone)
    }
    if phone, let first = shots.first {
      return [Batch(id: first.id, phone: true, shots: shots, receivedAt: receivedAt)]
    }
    // Older versions saved Mac retakes together, newest first. Keep that order.
    return shots.map { Batch(id: $0.id, phone: false, shots: [$0], receivedAt: receivedAt) }
  }
  func restore(_ records: [([Incoming], Bool, Date?)]) {
    let active = Set(all.map { $0.stored.url })
    for (items, phone, receivedAt) in records {
      let valid = items.filter { !active.contains($0.file.url) && $0.file.current }
      groups.append(contentsOf: makeGroups(valid, phone: phone, receivedAt: receivedAt))
    }
    trim()
    cleanExpired()
  }
  private func trim() {
    var kept = 0
    let retained = groups.prefix { batch in
      let keep = kept == 0 || kept + batch.shots.count <= History.limit
      kept += batch.shots.count
      return keep
    }
    let protected = pinned.union(allCollected)
    let saved = groups.dropFirst(retained.count).compactMap { batch -> Batch? in
      var batch = batch
      batch.shots.removeAll { shot in
        if protected.contains(shot.stored.url) || shot.source.map({ protected.contains($0.url) }) == true { return false }
        history?.discard(shot.stored)
        return true
      }
      return batch.shots.isEmpty ? nil : batch
    }
    groups = Array(retained) + saved
    validateExpansion()
    selected.formIntersection(all.map(\.id))
    updateRangePreview()
  }
  func receive(_ items: [Incoming], phone: Bool, at now: Date = Date(), manual: Bool = false) {
    // Intake delivers Mac captures individually. If several arrive together, the last wins.
    let arrivals = makeGroups(phone ? items : Array(items.reversed()), phone: phone, receivedAt: now)
    guard let newest = arrivals.first else { return }
    let replaced = Set(items.map { $0.file.url })
    let old = all.filter { replaced.contains($0.stored.url) }
    if !old.isEmpty { dismiss(old) }
    if let previous = floating { sendToPill(previous, replacing: true) }
    withAnimation(flow) {
      hot = nil
      groups.insert(contentsOf: arrivals, at: 0)
      trim()
      if host?.trayHidden != true { announce(newest) }
    }
    if mode == 0 { cleanExpired(now: now) }
    saveHistory()
    // Only live arrivals copy. Restored history and tutorial samples stay off the clipboard.
    if autoCopy && !manual { write(newest.shots, to: clipboard, automatic: true) }
  }
  @Published var groups: [Batch] = []
  @Published var mode = 0 {  // 0 compact, 2 Inbox
    didSet { if oldValue != mode { host?.syncDismissalMonitoring() } }
  }
  @Published var pressed: Int? = nil
  @Published var filter = InboxTab.screenshots {
    didSet {
      if oldValue != filter { expandedBatchID = nil }
      if filter == .files { cancelSelection() }
    }
  }
  @Published private(set) var expandedBatchID: Int?
  private func validateExpansion() {
    if let id = expandedBatchID, !groups.contains(where: { $0.id == id && $0.shots.count > 1 }) {
      expandedBatchID = nil
    }
  }
  func toggleBatch(_ id: Int) {
    guard mode == 2, lines.contains(where: { $0.id == id && $0.isBatch })
    else { return }
    hot = nil
    pressed = nil
    expandedBatchID = expandedBatchID == id ? nil : id
    // Folding a batch explicitly in the Inbox should also fold its sticky preview.
    if unfolded && expandedBatchID != latestID { unfolded = false }
  }
  @Published var choosing = false
  @Published var selected = Set<Int>()
  @Published var hot: Int? = nil {
    didSet { updateRangePreview() }
  }
  @Published var room: CGFloat = size.height
  private var gridInset: CGFloat { size.height - closedFrame.minY + 34 }
  var canvasHeight: CGFloat {
    max(size.height, StackGrid.heightLimit(room) + gridInset)
  }
  // Keep pointer hit testing in sync without redrawing every card on each scroll event.
  private var gridScrollY: CGFloat?
  func didScroll(_ y: CGFloat, batch: Batch) {
    guard unfolded, floating?.id == batch.id else { return }
    let oldCorner = grid(batch).closeCenter
    gridScrollY = y
    if oldCorner != grid(batch).closeCenter { objectWillChange.send() }
  }
  func grid(_ batch: Batch) -> StackGrid {
    StackGrid(count: batch.shots.count, card: stickyRect(batch), room: room, scrollY: gridScrollY)
  }
  var ack: Task<Void, Never>?

  weak var host: Controller?
  let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  var flow: Animation {
    reduced ? .easeOut(duration: 0.12) : .spring(duration: 0.37 * timeScale, bounce: 0.055)
  }
  var small: Animation {
    reduced ? .linear(duration: 0.10) : .spring(duration: 0.20 * timeScale, bounce: 0.025)
  }
  var all: [Shot] { groups.flatMap { $0.shots } }
  var chosen: [Shot] { all.filter { selected.contains($0.id) } }
  func ratio(_ shot: Shot) -> CGFloat {
    let s = shot.preview.size
    return s.width / s.height
  }
  func tileSize(_ shot: Shot, count: Int) -> CGSize {
    let r = ratio(shot)
    let limitW: CGFloat = shot.phone ? 92 : count == 3 ? (InboxLayout.rowWidth - 20) / 3 :
      count == 2 ? InboxLayout.macWidth : 182
    let limitH: CGFloat = shot.phone ? 181 : (r < 0.85 ? 209 : 177)
    let height = min(limitH, limitW / r)
    return CGSize(width: max(72, height * r), height: max(56, height))
  }
  // Keep the intake boundary for AirDrops even if two transfers arrive back to back.
  var lines: [Batch] {
    if filter == .files { return [] }
    var result = [Batch]()
    for group in groups where filter == .screenshots || group.phone {
      let belowLatest = result.count == 2 && !result[0].phone
      if !group.phone, result.count > 1, let last = result.last, !last.phone,
         last.shots.count < (belowLatest ? 3 : 2)
      {
        result[result.count - 1].shots += group.shots
      } else {
        result.append(group)
      }
    }
    return result
  }
  struct Exit {
    let batch: Batch
    let start: CFTimeInterval
    let spread: Bool
    let duration: Double
  }
  @Published var departing: Exit?
  var arrivalTime: CFTimeInterval = 0
  private var cleanup: Task<Void, Never>?
  func sendToPill(_ b: Batch, replacing: Bool) {
    guard !alternative, !reduced, CACurrentMediaTime() - arrivalTime > 0.17 else { return }
    let duration = (replacing ? 0.165 : 0.21) * timeScale
    let transfer = Exit(
      batch: b, start: CACurrentMediaTime(), spread: b.id == spreadID, duration: duration)
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction) { departing = transfer }
    cleanup?.cancel()
    cleanup = Task { @MainActor in
      try? await Task.sleep(for: .seconds(duration + 0.025))
      if !Task.isCancelled && departing?.batch.id == b.id { departing = nil }
    }
  }

  let fanStyle = 2
  // Arrivals, timeout and file removal can also close the stack.
  @Published var unfolded = false {
    didSet {
      if oldValue != unfolded && mode == 0 {
        if !unfolded && choosing { cancelSelection() }
        host?.syncDismissalMonitoring()
      }
    }
  }
  var hoverAfter: Double = 0
  var alternative: Bool { unfolded && (pending?.shots.count ?? 0) > 1 }
  func toggleSpread() {
    guard let b = floating, b.shots.count > 1 else { return }
    if !unfolded { gridScrollY = nil }
    let duration: Double = unfolded ? 0.255 : 0.31
    hoverAfter = CACurrentMediaTime() + (reduced ? 0 : duration * 0.63)
    withAnimation(reduced ? nil : .spring(duration: duration * timeScale, bounce: 0.032)) {
      hot = nil
      pressed = nil
      unfolded.toggle()
    }
  }
  @Published var latestID: Int?
  @Published var latestFile: URL?
  var floatingFile: URL? { mode == 0 ? latestFile : nil }
  func presentFile(_ url: URL?) {
    withAnimation(flow) {
      if url != nil {
        overview = nil
        latestID = nil
        unfolded = false
        hot = nil
      }
      latestFile = url
    }
  }
  @Published var spreadID: Int?
  private var settle: Task<Void, Never>?
  private var tuck: Task<Void, Never>?
  var pending: Batch? {
    guard let first = groups.first, first.id == latestID else { return nil }
    return first
  }
  var floating: Batch? { mode == 0 ? pending : nil }
  func stickyRect(_ b: Batch) -> CGRect {
    let dock = closedFrame
    if b.shots.count > 1 {
      // Reserve the rightmost 32 points for the expanded stack's Collapse button.
      return CGRect(x: size.width - 32 - 79, y: dock.minY - 22 - 172, width: 79, height: 172)
    }
    return previewRect(b.shots[0])
  }
  func previewRect(_ shot: Shot) -> CGRect {
    let r = ratio(shot)
    let h = min(149, 178 / r)
    let w = max(76, h * r)
    let height = max(76, h)
    return CGRect(x: DockLayout.previewRight - w, y: closedFrame.minY - 20 - height, width: w, height: height)
  }
  func announce(_ b: Batch) {
    overview = nil
    latestFile = nil
    settle?.cancel()
    tuck?.cancel()
    hoverAfter = 0
    gridScrollY = nil
    unfolded = false
    arrivalTime = CACurrentMediaTime()
    latestID = b.id
    if b.shots.count > 1 {
      if reduced {
        spreadID = b.id
        return
      }
      settle = Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(Int(52 * timeScale)))
        guard !Task.isCancelled, latestID == b.id else { return }
        withAnimation(.spring(duration: 0.29 * timeScale, bounce: 0.09)) { spreadID = b.id }
      }
    }
  }
  func tuckAway(_ id: Int) {
    guard id == latestID else { return }
    if let current = floating { sendToPill(current, replacing: false) }
    withAnimation(reduced ? .easeOut(duration: 0.1) : .easeInOut(duration: 0.19)) {
      latestID = nil
      hot = nil
      pressed = nil
      unfolded = false
    }
  }
  func finishUse(_ shots: [Shot], confirm: Bool = false) {
    guard let b = pending, b.shots.allSatisfy({ s in shots.contains { $0.id == s.id } }) else {
      return
    }
    if !confirm || floating == nil {
      tuckAway(b.id)
      return
    }
    tuck?.cancel()
    tuck = Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(700))
      if !Task.isCancelled { tuckAway(b.id) }
    }
  }
  func dropped(_ shots: [Shot], _ operation: NSDragOperation) {
    guard !operation.isEmpty else { return }
    finishUse(shots)
    if choosing && !selected.isEmpty && Set(shots.map(\.id)) == selected {
      withAnimation(small) { cancelSelection(); hot = nil }
    }
  }

  // Render and hit-test the same offset, including the gentle lift on hover.
  func stackPose(_ batch: Batch, _ index: Int) -> Pose {
    var pose = Pose(fanStyle, index, batch.shots.count)
    if !reduced && !unfolded && hot == batch.shots.first?.id {
      pose.x += CGFloat(index) * (fanStyle == 3 ? -3.25 : 3.25)
    }
    return pose
  }
  func collapseRect(_ batch: Batch) -> CGRect {
    let r = stickyRect(batch)
    // Keep the whole hit target outside the last screenshot's Copy control.
    return CGRect(x: r.maxX, y: r.midY - 16, width: 32, height: 32)
  }
  func overStack(_ batch: Batch, _ p: CGPoint) -> Bool {
    let r = stickyRect(batch)
    return batch.shots.indices.prefix(3).contains { i in
      let pose = stackPose(batch, i)
      let x = p.x - r.midX - pose.x
      let y = p.y - r.midY - pose.y
      return abs(x) < r.width * pose.scale / 2 + 2 && abs(y) < r.height * pose.scale / 2 + 2
    }
  }
  var stackBar: CGRect? {
    guard mode == 0, unfolded, choosing else { return nil }
    return CGRect(x: closedFrame.minX - 296, y: closedFrame.midY - 20.5, width: 286, height: 41)
  }
  var closedFrame: CGRect {
    let edge = shape == .edge
    let w: CGFloat = edge ? 51 : 57
    let h: CGFloat = edge ? 83 : 51
    return CGRect(x: (edge ? size.width : DockLayout.previewRight) - w,
                  y: size.height - DockLayout.bottom - h, width: w, height: h)
  }
  var fileFrame: CGRect {
    CGRect(x: DockLayout.previewRight - 188, y: closedFrame.minY - 130, width: 188, height: 116)
  }
  var panelHeight: CGFloat { min(shape == .pocket ? 514 : 466, room - DockLayout.bottom - 20) }
  var inboxFrame: CGRect {
    CGRect(x: closedFrame.maxX - 360, y: closedFrame.maxY - panelHeight, width: 360, height: panelHeight)
  }
  var headerShot: Shot? {
    guard work == nil, imageSession == nil, tool == nil, filter == .screenshots, panelHeight >= 438,
          let latest = groups.first, !latest.phone else { return nil }
    return latest.shots.first
  }
  var headerHeight: CGFloat { headerShot == nil ? 0 : 134 }
  func headerFrame(_ shot: Shot) -> CGRect {
    // Fit the image above the tabs, leaving room for the selection and copy controls.
    let aspect = ratio(shot)
    let w = max(64, min(226, 124 * aspect))
    let h = max(32, min(124, 226 / aspect))
    return CGRect(x: inboxFrame.midX - w / 2, y: inboxFrame.minY + headerHeight - 6 - h,
                  width: w, height: h)
  }
  var footerHeight: CGFloat { shape == .pocket ? 38 : 0 }
  var galleryFrame: CGRect {
    inboxFrame.divided(atDistance: headerHeight, from: .minYEdge).remainder
  }
  var galleryHeight: CGFloat { galleryFrame.height - footerHeight }
  var dockFrame: CGRect {
    guard mode == 2 else { return closedFrame }
    if shape == .edge {
      return CGRect(x: inboxFrame.minX - closedFrame.width, y: galleryFrame.midY - closedFrame.height / 2,
                    width: closedFrame.width, height: closedFrame.height)
    }
    return CGRect(x: inboxFrame.midX - 34, y: inboxFrame.maxY - footerHeight, width: 68, height: footerHeight)
  }
  func overDock(_ p: CGPoint) -> Bool {
    if shape == .edge { return EdgeTabShape().path(in: dockFrame).contains(p) }
    return RoundedRectangle(cornerRadius: 10, style: .continuous).path(in: dockFrame).contains(p)
  }
  func hit(_ p: CGPoint) -> Bool {
    if privateMode { return overDock(p) }
    if smartDrop?.contains(p) == true { return true }
    if popup?.frame.contains(p) == true { return true }
    if let bar = stackBar, Capsule().path(in: bar).contains(p) { return true }
    if overDock(p) { return true }
    if let overview, RoundedRectangle(cornerRadius: overview.radius, style: .continuous)
      .path(in: overview.frame).contains(p) { return true }
    if floatingFile != nil && fileFrame.contains(p) { return true }
    if let b = floating {
      if alternative {
        return grid(b).contains(p) || collapseRect(b).contains(p)
      }
      let rect = stickyRect(b)
      if b.shots.count > 1 {
        if overStack(b, p) { return true }
      } else if rect.insetBy(dx: -2, dy: -2).contains(p) {
        return true
      }
    }
    if mode == 2 {
      if let shot = headerShot, headerFrame(shot).contains(p) { return true }
      return RoundedRectangle(cornerRadius: 26, style: .continuous).path(in: galleryFrame).contains(p)
    }
    return false
  }
  func show(_ source: InboxTab = .screenshots) {
    withAnimation(flow) {
      overview = nil
      tool = nil
      filter = source
      if source != .files, unfolded, let b = pending {
        expandedBatchID = b.id
      } else if panelHeight >= 446, let batch = lines.prefix(2).first(where: { $0.isBatch }),
        batch.shots.count <= 3 {
        expandedBatchID = batch.id
      }
      mode = 2
      hot = nil
      cancelSelection()
    }
  }
  func fold(collapseStack: Bool = false) {
    work = nil
    fileSelection = nil
    focusedFile = nil
    if imageSession?.editing == false { imageSession = nil }
    if popup != nil { popup = nil }
    withAnimation(flow) {
      overview = nil
      tool = nil
      if collapseStack {
        unfolded = false
      }
      mode = 0
      expandedBatchID = nil
      filter = .screenshots
      hot = nil
      cancelSelection()
    }
    host?.returnFromShortcut()
  }
  func dismiss(_ items: [Shot], undoable: Bool = false) {
    let gone = Set(items.map { $0.id })
    let paths = Set(items.map { $0.stored.url })
    if undoable {
      let affected = groups.filter { $0.shots.contains { gone.contains($0.id) } }
      let order = groups.map(\.id)
      let pins = pinned.intersection(paths)
      let collected = collections.mapValues { $0.filter(paths.contains) }.filter { !$0.value.isEmpty }
      let bytes = items.reduce(Int64(0)) { sum, item in
        sum + (history?.owns(item.stored) == true ? item.stored.size : 0)
      }
      saveUndo(bytes: bytes, discard: { [history] in
        for item in items { history?.discard(item.stored) }
      }) { model in
        for original in affected {
          var restored = original
          let current = model.groups.firstIndex { $0.id == original.id }
          let remaining = current.map { model.groups[$0].shots } ?? []
          restored.shots = original.shots.filter { shot in
            gone.contains(shot.id) ? shot.stored.current : remaining.contains { $0.id == shot.id }
          }
          if let current { model.groups[current] = restored }
          else if !restored.shots.isEmpty {
            let later = Set(order.drop(while: { $0 != original.id }).dropFirst())
            let next = model.groups.firstIndex { later.contains($0.id) }
            model.groups.insert(restored, at: next ?? model.groups.count)
          }
        }
        model.pinned.formUnion(pins)
        for (name, urls) in collected {
          let existing = Set(model.collections[name] ?? [])
          model.collections[name, default: []] += urls.filter { !existing.contains($0) }
        }
        model.trim()
        model.saveHistory()
      }
    }
    pinned.subtract(paths)
    for name in collections.keys where collections[name]?.contains(where: paths.contains) == true {
      collections[name]?.removeAll(where: paths.contains)
    }
    withAnimation(flow) {
      hot = nil
      groups = groups.compactMap { b in
        var g = b
        g.shots.removeAll { gone.contains($0.id) }
        return g.shots.isEmpty ? nil : g
      }
      validateExpansion()
      selected.subtract(gone)
      updateRangePreview()
      saveHistory()
      if !undoable { for item in items { history?.discard(item.stored) } }
      if pending == nil { latestID = nil }
      if (pending?.shots.count ?? 0) < 2 { unfolded = false }
      if filter != .files {
        if lines.isEmpty { filter = .screenshots }
        if groups.isEmpty && !undoable { fold() }
      }
    }
  }
  private var anchor: Int?
  @Published var shiftHeld = false {
    didSet { updateRangePreview() }
  }
  private var rangePreview: Set<Int>?
  private func updateRangePreview() {
    // Resolve the range once per hover change, even in a long, expanded batch.
    rangePreview = shiftHeld && choosing ? hot.flatMap { range(to: $0) } : nil
  }
  private func range(to id: Int) -> Set<Int>? {
    guard let anchor, selected.contains(anchor) else { return nil }
    let order: [Shot]
    if mode == 0 {
      guard unfolded, let stack = floating else { return nil }
      order = stack.shots
    } else {
      order = lines.flatMap { row in
        let limit = row.isBatch && row.id != expandedBatchID ? 6 : row.shots.count
        return row.shots.prefix(limit)
      }
    }
    guard let a = order.firstIndex(where: { $0.id == anchor }),
      let b = order.firstIndex(where: { $0.id == id }) else { return nil }
    return Set(order[min(a, b)...max(a, b)].map(\.id))
  }
  func highlighted(_ shot: Shot) -> Bool {
    (rangePreview ?? selected).contains(shot.id)
  }
  func clearSelection() {
    selected = []
    anchor = nil
    rangePreview = nil
  }
  func cancelSelection() {
    choosing = false
    clearSelection()
  }
  func selectRow(_ shots: [Shot]) {
    withAnimation(small) {
      choosing = true
      hot = nil
      let ids = Set(shots.map(\.id))
      if ids.isSubset(of: selected) {
        selected.subtract(ids)
        anchor = chosen.last?.id
      } else {
        selected.formUnion(ids)
        anchor = shots.first?.id
      }
    }
  }
  func select(_ s: Shot, extending: Bool = false) {
    withAnimation(small) {
      choosing = true
      hot = nil
      if extending, let range = range(to: s.id) {
        selected = range
      } else if selected.insert(s.id).inserted {
        anchor = s.id
      } else {
        selected.remove(s.id)
        if anchor == s.id { anchor = chosen.last?.id }
      }
    }
  }
  func pick(_ s: Shot) {
    if choosing {
      select(s)
    } else {
      host?.show(s)
    }
  }

  var clipboard: NSPasteboard = .general
  @Published private(set) var autoCopiedIDs = [Int]()
  private var copyingAutomatically = false
  var autoCopy = false {
    didSet {
      if !autoCopy {
        if copyingAutomatically { copyTask?.cancel() }
        autoCopiedIDs = []
      }
    }
  }

  func copy(_ shots: [Shot], board: NSPasteboard? = nil) {
    guard !shots.isEmpty else { return }
    write(shots, to: board ?? clipboard, automatic: false)
  }

  private func write(_ shots: [Shot], to board: NSPasteboard, automatic: Bool) {
    let files = shots.map(\.file)
    let change = board.changeCount
    copyTask?.cancel()
    copyingAutomatically = automatic
    copyTask = Task {
      guard !Task.isCancelled else { return }
      let worker = Task.detached(priority: .userInitiated) { Transfer.prepare(files) }
      let result = await withTaskCancellationHandler {
        await worker.value
      } onCancel: {
        worker.cancel()
      }
      guard !Task.isCancelled else { return }
      guard let result, files.allSatisfy(\.current) else {
        warn("Original unavailable. Nothing copied.")
        return
      }
      guard board.changeCount == change else {
        // A newer copy from another app wins, even during a large AirDrop.
        if !automatic { warn("Clipboard changed. Copy again.") }
        return
      }
      guard Transfer.write(result, to: board, ifUnchanged: change) else {
        if !automatic || board.changeCount == change { warn("Couldn’t copy. Try again.") }
        return
      }
      // Automatic copies acknowledge the write without hiding the preview.
      if !automatic { finishUse(shots, confirm: true) }
      ack?.cancel()
      let ids = shots.map(\.id)
      withAnimation(small) {
        autoCopiedIDs = automatic ? ids : []
        copiedIDs = automatic ? [] : ids
      }
      ack = Task {
        try? await Task.sleep(for: .milliseconds(1050))
        guard !Task.isCancelled else { return }
        withAnimation(small) {
          copiedIDs = []
          autoCopiedIDs = []
        }
      }
    }
  }
}
