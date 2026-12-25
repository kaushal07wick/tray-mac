import AppKit
import Carbon
import SwiftUI

// An arrival must never take focus. Only an explicitly opened Inbox or stack can receive Escape.
final class TrayPanel: NSPanel {
  // We position these borderless panels ourselves. AppKit can clamp a move to the previous display.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

  #if TESTS
    private(set) var hides = 0
    override func orderOut(_ sender: Any?) {
      hides += 1
      super.orderOut(sender)
    }
  #endif
  var acceptsKeys = false
  override var canBecomeKey: Bool { acceptsKeys }
  var lostFocus: (() -> Void)?
  override func resignKey() {
    super.resignKey()
    // Window focus can change without a mouse event reaching the global monitor.
    lostFocus?()
  }
}

@MainActor final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
  lazy var updates = TrayUpdates(self)
  var preferences = UserDefaults.standard
  lazy var recentFiles = RecentFiles(defaults: preferences)
  lazy var options = ToolPreferences(preferences)
  var nameTask: Task<Void, Never>?
  lazy var clipboardHistory = ClipboardHistory(defaults: preferences)
  var hotKey: EventHotKeyRef?
  var hotKeyHandler: EventHandlerRef?
  private var previousScreen: NSScreen?
  var historyDirectory = URL.applicationSupportDirectory.appending(path: "local.zach.ScreenshotTray/History")
  var welcome: WelcomeTour? { model.welcome }
  var showingPage: Bool { welcome != nil || model.update != nil }
  var folders = Folders.standard
  var started = false
  var finderCheck: Task<Void, Never>?
  #if TESTS
    var mockFinderPermission: (Bool) -> OSStatus = { _ in fatalError("Unexpected Finder check") }
  #endif
  private(set) lazy var trayHidden = preferences.bool(forKey: "trayHidden")
  lazy var delay = PreviewDelay.read(preferences)
  var idleDeadline: (id: Int?, time: CFTimeInterval)?
  var overviewDeadline: CFTimeInterval?
  var nativeMenuOpen = false
  var menuOpen: Bool { nativeMenuOpen || model.popup != nil }
  let model = Model()
  var tray: NSPanel!
  // A display can keep its ID while its frame changes after a resize or reconnect.
  private lazy var displayID = preferences.object(forKey: "trayDisplayID") as? CGDirectDisplayID
  var screen: NSScreen {
    get {
      let screens = NSScreen.screens
      return screens.first { $0.cgDirectDisplayID == displayID } ?? screens[0]
    }
    set { displayID = newValue.cgDirectDisplayID }
  }
  var timer: Timer?
  private var dismissalMonitors = [Any]()
  var item: NSStatusItem!
  let quiet = QuietAirDrop()
  var intake: Intake?
  var blocked = Set<URL>()
  var generation = 0
  func panel<V: View>(_ s: CGSize, _ view: V) -> TrayPanel {
    let w = TrayPanel(
      contentRect: CGRect(origin: .zero, size: s), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    w.backgroundColor = .clear
    w.isOpaque = false
    w.hasShadow = false
    w.hidesOnDeactivate = false
    w.isReleasedWhenClosed = false
    w.level = .floating
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    let hosted = NSHostingView(rootView: view)
    hosted.sizingOptions = []
    w.contentView = hosted
    return w
  }
  static let menuIcon: NSImage = {
    var path = Path()
    path.move(to: CGPoint(x: 2, y: 7))
    path.addLine(to: CGPoint(x: 1.6, y: 4.6))
    path.addQuadCurve(to: CGPoint(x: 3.2, y: 2.4), control: CGPoint(x: 1.3, y: 2.8))
    path.addLine(to: CGPoint(x: 9, y: 1.2))
    path.addQuadCurve(to: CGPoint(x: 11.3, y: 2.8), control: CGPoint(x: 11, y: 0.8))
    path.addLine(to: CGPoint(x: 12.2, y: 7))
    path.closeSubpath()
    path.move(to: CGPoint(x: 13.7, y: 7))
    path.addLine(to: CGPoint(x: 12.6, y: 2.1))
    path.addLine(to: CGPoint(x: 16.9, y: 3.1))
    path.addQuadCurve(to: CGPoint(x: 18.3, y: 5.4), control: CGPoint(x: 18.7, y: 3.5))
    path.addLine(to: CGPoint(x: 18, y: 7))
    path.closeSubpath()
    let pocket = Path(roundedRect: CGRect(x: 1, y: 8.5, width: 18, height: 8), cornerRadius: 2.4)
    let notch = Path(ellipseIn: CGRect(x: 7, y: 5, width: 6, height: 6.5))
    path.addPath(pocket.subtracting(notch))
    let mark = path.cgPath
    let icon = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.addPath(mark)
      context.setFillColor(CGColor(gray: 0, alpha: 1))
      context.fillPath()
      return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "Tray"
    return icon
  }()
  func applicationDidFinishLaunching(_ notification: Notification) {
    preferences.register(defaults: ["cursorShortcut": true, "dropHaptic": true])
    model.shape = TrayShape.read(preferences)
    model.privateMode = preferences.bool(forKey: "privateMode")
    model.theme = TrayTheme.read(preferences)
    model.autoCopy = preferences.bool(forKey: Self.autoCopyKey)
    model.host = self
    tray = panel(size, TraySurface(m: model))
    tray.delegate = self
    tray.registerForDraggedTypes(ImageDrop.types)
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.image = Self.menuIcon
    _ = clipboardHistory
    setCursorShortcut(preferences.bool(forKey: "cursorShortcut"))
    item.menu = trayMenu()
    NotificationCenter.default.addObserver(
      self, selector: #selector(adjust), name: NSApplication.didChangeScreenParametersNotification,
      object: nil)
    adjust()
    timer = Timer.scheduledTimer(withTimeInterval: 1 / 40.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.track() }
    }
    if needsSetup { presentWelcome() } else { beginWatching() }
  }
  func beginWatching() {
    if started {
      restart()
      return
    }
    started = true
    let history = History(defaults: preferences, directory: historyDirectory)
    model.history = history
    if welcome == nil { restoreFinderPreference() }
    restart()
    Task {
      let records = await Task.detached(priority: .utility) { history.restore() }.value
      model.restore(records)
      model.saveHistory()
    }
  }
  @objc func restart() {
    #if !TESTS
      folders = .standard
    #endif
    quiet.reset()
    intake?.stop()
    blocked = []
    generation += 1
    let id = generation
    let history = model.history
    let seed = preferences.object(forKey: RecentFiles.key) == nil
    var initial = [URL]()
    item.button?.title = ""
    item.menu = trayMenu()
    let listener = Intake(
      folders: folders,
      unavailable: { [weak self] url in
        DispatchQueue.main.async {
          guard let self, self.generation == id else { return }
          self.blocked.insert(url)
          self.item.button?.title = "!"
          self.item.menu = self.trayMenu()
          if self.welcome == nil {
            self.model.warn("Allow access to \(url.lastPathComponent) in Privacy & Security")
          } else if self.welcome?.playing == true {
            self.finishWelcome()
          }
        }
      },
      removed: { [weak self] gone in
        DispatchQueue.main.async {
          guard let self, self.generation == id else { return }
          let missing = Set(gone)
          let items = self.model.all.filter { missing.contains($0.stored) }
          if !items.isEmpty { self.model.dismiss(items) }
        }
      },
      receivedDrop: { [weak self] files, time in
        DispatchQueue.main.async {
          guard let self, self.generation == id else { return }
          self.quiet.arrived(files, at: time)
        }
      },
      baseline: { urls in if seed { initial += urls } },
      recent: { [weak self] urls in
        DispatchQueue.main.async {
          guard let self, self.generation == id else { return }
          self.filesArrived(urls)
        }
      },
      deliver: { [weak self] items, phone in
        let retained = items.map { history?.keep($0) ?? $0 }
        DispatchQueue.main.async {
          guard let self, self.generation == id else {
            for item in retained { history?.discard(item.file) }
            return
          }
          if self.welcome?.playing == true { self.finishWelcome() }
          self.arrived(retained, phone: phone)
          if retained.contains(where: { $0.source == nil }) {
            self.model.warn("Couldn't save a local copy. Keep the original file in place.")
          }
        }
      })
    intake = listener
    listener.start { [weak self] in
      let newest = initial.map { url in
        (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
      }.sorted { $0.1 > $1.1 }.map(\.0)
      DispatchQueue.main.async {
        guard let self, self.generation == id else { return }
        if !newest.isEmpty { self.recentFiles.add(newest, at: nil) }
        self.item.button?.toolTip =
          self.blocked.isEmpty
          ? "Tray · Watching screenshots and AirDrops" : "Tray · Check folder access"
        self.preferences.set(self.blocked.map(self.folders.label).sorted(), forKey: "unavailableFolders")
        self.preferences.set(Int(ProcessInfo.processInfo.processIdentifier), forKey: "watcherPID")
        self.foldersChecked()
      }
    }
  }
  private func makeRoomForPreview() {
    if model.mode == 2, model.work == nil, model.fileSelection == nil, model.tool == nil,
      model.imageSession == nil, model.popup == nil, !model.choosing, !GrabView.dragging {
      model.fold(collapseStack: true)
    }
    if !trayHidden && welcome == nil { tray?.orderFrontRegardless() }
    idleDeadline = nil
  }
  @discardableResult func filesArrived(_ urls: [URL], manual: Bool = false) -> Bool {
    guard !urls.isEmpty, let file = recentFiles.add(urls) else { return false }
    guard !trayHidden, welcome == nil else { return true }
    // Captures and AirDrops get their own full-resolution preview.
    if !manual, Folders.isImage(file),
      folders.classify(file, in: file.deletingLastPathComponent(), settled: true) != nil { return true }
    makeRoomForPreview()
    model.presentFile(file)
    arrivalFeedback()
    track()
    return true
  }
  func arrived(_ items: [Incoming], phone: Bool, manual: Bool = false) {
    makeRoomForPreview()
    model.receive(items, phone: phone, manual: manual)
    if !phone, !manual, !model.privateMode { suggestNames(items) }
    if !items.isEmpty, !trayHidden { arrivalFeedback() }
    track()
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    updates.installing ? .terminateCancel : .terminateNow
  }
  func applicationWillTerminate(_ notification: Notification) {
    setCursorShortcut(false)
    model.clearUndo()
    welcome?.cancel()
    nameTask?.cancel()
    finderCheck?.cancel()
    quiet.stop()
    intake?.stop()
    stopDismissalMonitoring()
  }

  func syncDismissalMonitoring() {
    idleDeadline = nil
    guard !showingPage, !trayHidden, model.mode == 2 || model.unfolded || model.popup != nil else {
      stopDismissalMonitoring()
      return
    }
    guard let panel = tray as? TrayPanel else { return }
    panel.lostFocus = { [weak self] in self?.dismissUnlessCollecting() }
    panel.acceptsKeys = true
    panel.makeKeyAndOrderFront(nil)
    guard dismissalMonitors.isEmpty else { return }

    // A mouse-down elsewhere is observed after routing. Never replay or consume it.
    // Releasing a drag outside produces a mouse-up, which must not collapse either view.
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    #if !TESTS
      if let global = NSEvent.addGlobalMonitorForEvents(
        matching: clicks,
        handler: { [weak self] _ in
          self?.dismissUnlessCollecting()
        })
      {
        dismissalMonitors.append(global)
      }
    #endif
    if let local = NSEvent.addLocalMonitorForEvents(
      matching: clicks.union(.keyDown),
      handler: { [weak self] event in
        guard let self else { return event }
        if let popup = self.model.popup, event.window === self.tray {
          if event.type == .keyDown {
            popup.keyDown(event)
            return nil
          }
          let p = event.locationInWindow
          if popup.frame.contains(CGPoint(x: p.x, y: size.height - p.y)) { return event }
          self.model.popup = nil
          return event.type == .rightMouseDown ? event : nil
        }
        if event.type == .keyDown {
          guard event.window === self.tray, !GrabView.dragging, !self.menuOpen else { return event }
          let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
          if self.model.mode == 2 {
            let m = self.model
            let escape = event.keyCode == 53 && flags.isEmpty
            let space = event.keyCode == 49 && flags.isEmpty
            if flags == .command && event.charactersIgnoringModifiers == "k" {
              if case .commands = m.work { self.closeWork() }
              else if m.imageSession?.saving != true { self.openWork(.commands(self.actionItems)) }
              return nil
            }
            if case .commands = m.work, flags.isEmpty, event.keyCode == 125 || event.keyCode == 126 {
              self.options.cursor += event.keyCode == 125 ? 1 : -1
              return nil
            }
            // An accessory doesn't have an Edit menu to route field-editor shortcuts.
            if let editor = self.tray.firstResponder as? NSTextView, !escape {
              guard flags == .command else { return event }
              switch event.charactersIgnoringModifiers {
              case "a": editor.selectAll(nil)
              case "c": editor.copy(nil)
              case "x": editor.cut(nil)
              case "v": editor.pasteAsPlainText(nil)
              case "z": editor.undoManager?.undo()
              default: return event
              }
              return nil
            }
            if let work = m.work {
              if flags == .command && event.charactersIgnoringModifiers == "z" && !event.isARepeat {
                m.undoRemoval()
                return nil
              }
              if escape { self.closeWork(); return nil }
              if case .preview = work, space { self.closeWork(); return nil }
              if space, let url = m.focusedFile { self.preview(url); return nil }
              return event
            }
            if space && !event.isARepeat {
              if m.imageSession?.editing == false { m.imageSession = nil }
              else if m.imageSession == nil, let url = self.actionItems.first { self.preview(url) }
              return nil
            }
            if escape && m.fileSelection != nil && m.imageSession == nil {
              m.fileSelection = nil
              return nil
            }
            if let session = self.model.imageSession {
              if session.saving { return nil }
              if event.keyCode == 53 && flags.isEmpty { self.model.imageSession = nil }
              else if flags == .command && event.charactersIgnoringModifiers == "z" { session.edits?.undo() }
              else if !session.editing, flags == .command && event.charactersIgnoringModifiers == "c", let shot = session.shot {
                self.model.copy([shot])
              } else { return event }
              return nil
            }
            if event.keyCode == 53 && flags.isEmpty && self.model.tool != nil {
              self.openTool(nil)
              return nil
            }
            if flags == .command && event.charactersIgnoringModifiers == "f" {
              self.openTool(.search)
              return nil
            }
            if self.model.tool == .search { return event }
            if flags == .command && event.charactersIgnoringModifiers == "z" {
              if !event.isARepeat { self.model.undoRemoval() }
              return nil
            }
          }
          if self.model.mode == 2, flags == .command, event.charactersIgnoringModifiers == "v" {
            if !event.isARepeat && !self.importItems(self.model.clipboard) {
              self.model.warn("Copy an image, file or folder first, then press ⌘V.")
            }
            return nil
          }
          if self.model.choosing {
            if flags == .command && event.charactersIgnoringModifiers == "c"
              && !self.model.selected.isEmpty {
              if !event.isARepeat { self.model.copy(self.model.chosen) }
              return nil
            }
            if event.keyCode == 53 && flags.isEmpty {
              withAnimation(self.model.small) { self.model.cancelSelection() }
              return nil
            }
          }
          guard event.keyCode == 53, flags.isEmpty else { return event }
          return self.collapseExpandedView() ? nil : event
        }
        if event.window === self.tray {
          let p = event.locationInWindow
          if self.model.hit(CGPoint(x: p.x, y: size.height - p.y)) { return event }
        }
        self.dismissUnlessCollecting()
        return event
      })
    {
      dismissalMonitors.append(local)
    }
  }

  private func dismissUnlessCollecting() {
    if model.popup != nil { model.popup = nil }
    if model.tool != .collection && model.work?.holdsFocus != true && model.fileSelection == nil
        && model.imageSession?.editing != true { collapseExpandedView() }
  }

  @discardableResult
  func collapseExpandedView() -> Bool {
    guard !GrabView.dragging, !menuOpen else { return false }
    if model.mode == 2 {
      model.fold(collapseStack: true)
    } else if model.unfolded, model.floating != nil {
      model.toggleSpread()
    } else {
      return false
    }
    return true
  }

  func stopDismissalMonitoring() {
    dismissalMonitors.forEach { NSEvent.removeMonitor($0) }
    dismissalMonitors.removeAll()
    guard let panel = tray as? TrayPanel else { return }
    panel.lostFocus = nil
    panel.acceptsKeys = false
    guard panel.isKeyWindow && panel.isVisible && !trayHidden else { return }
    // A direct resignKey() can leave NSApp.keyWindow pointing at the tray. Let AppKit
    // end nonactivating focus on a transparent, noninteractive panel instead of
    // ordering the visible glass surface out and back in.
    let release = focusReleasePanel
    release.setFrameOrigin(panel.frame.origin)
    release.makeKeyAndOrderFront(nil)
    release.orderOut(nil)
  }

  private lazy var focusReleasePanel: TrayPanel = {
    let panel = TrayPanel(
      contentRect: CGRect(x: 0, y: 0, width: 1, height: 1),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    panel.acceptsKeys = true
    panel.ignoresMouseEvents = true
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.animationBehavior = .none
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    return panel
  }()
  @objc func end() { NSApp.terminate(nil) }
  @objc func toggleTrayVisibility() {
    trayHidden.toggle()
    preferences.set(trayHidden, forKey: "trayHidden")
    idleDeadline = nil
    if trayHidden {
      model.fold(collapseStack: true)
      model.latestID = nil
      model.latestFile = nil
      model.departing = nil
      model.pressed = nil
      stopDismissalMonitoring()
      tray.orderOut(nil)
    } else {
      track()
      tray.orderFrontRegardless()
    }
    item?.menu = trayMenu()
  }
  @objc func inbox() {
    guard !model.privateMode else { return }
    if trayHidden { toggleTrayVisibility() }
    model.work = nil
    model.fileSelection = nil
    model.show()
    tray.orderFrontRegardless()
  }
  @objc func move() {
    previousScreen = nil
    let a = NSScreen.screens
    screen = a[((a.firstIndex(of: screen) ?? 0) + 1) % a.count]
    preferences.set(displayID, forKey: "trayDisplayID")
    adjust()
  }
  private var positionKey: String { model.shape == .edge ? "edgeTabPosition" : "trayPosition" }
  func openAtCursor(at point: CGPoint = NSEvent.mouseLocation) {
    guard started, !showingPage, !menuOpen, !model.privateMode, !GrabView.dragging else { return }
    if previousScreen != nil { model.fold(collapseStack: true); return }
    if trayHidden { toggleTrayVisibility() }
    previousScreen = screen
    screen = NSScreen.screens.first { $0.frame.contains(point) } ?? screen
    let visible = screen.visibleFrame
    let left = point.x + 16 + 360 <= visible.maxX ? point.x + 16 : point.x - 376
    let height: CGFloat = model.shape == .edge ? 466 : 514
    let y = min(visible.maxY - height, max(visible.minY, point.y - height / 2))
    placeTray(at: CGPoint(x: left - model.inboxFrame.minX, y: y - DockLayout.bottom))
    model.show()
    tray.makeKeyAndOrderFront(nil)
  }
  func returnFromShortcut() {
    guard let previousScreen else { return }
    self.previousScreen = nil
    screen = previousScreen
    adjust()
  }
  func saveTrayPosition() {
    guard previousScreen == nil else { return }
    let frame = screen.frame
    if options.snapping {
      var origin = tray.frame.origin
      let limits = screen.visibleFrame
      let right = (model.shape == .edge ? limits.maxX : frame.maxX) - size.width
      let bottom = frame.minY + DockLayout.cornerInset - DockLayout.bottom
      if abs(origin.x - right) < 20 { origin.x = right }
      if abs(origin.x - limits.minX) < 20 { origin.x = limits.minX }
      if abs(origin.y - bottom) < 20 { origin.y = bottom }
      if abs(origin.y - (limits.maxY - 360)) < 20 { origin.y = limits.maxY - 360 }
      if origin != tray.frame.origin {
        placeTray(at: origin)
        if preferences.bool(forKey: "dropHaptic") {
          NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
      }
    }
    preferences.set(screen.cgDirectDisplayID, forKey: "trayDisplayID")
    preferences.set([frame.maxX - tray.frame.maxX, tray.frame.minY - frame.minY],
                    forKey: positionKey)
  }
  func dragTray(by delta: CGSize) {
    if model.overview != nil { hideOverview() }
    // Each gesture delta is relative to the moving handle.
    placeTray(at: CGPoint(x: tray.frame.minX + delta.width, y: tray.frame.minY - delta.height))
  }
  private func placeTray(at origin: CGPoint) {
    let display = screen
    let visible = display.visibleFrame
    let right = (model.shape == .pocket && previousScreen == nil ? display.frame.maxX : visible.maxX) - size.width
    let x = model.shape == .edge && previousScreen == nil ? right : max(visible.minX, min(origin.x, right))
    let y = max(display.frame.minY + DockLayout.cornerInset - DockLayout.bottom, min(origin.y, visible.maxY - 360))
    let room = visible.maxY - y
    if model.room != room { model.room = room }
    // Keep the handle reachable even if it's dropped over the Dock.
    let overDock = y + DockLayout.bottom < visible.minY || x + model.closedFrame.maxX > visible.maxX
    let level: NSWindow.Level = overDock ? .statusBar : .floating
    if tray.level != level { tray.level = level }
    tray.setFrame(CGRect(x: x, y: y, width: size.width, height: model.canvasHeight), display: true)
  }
  @objc func adjust() {
    if model.popup != nil { model.popup = nil }
    let f = screen.visibleFrame
    if showingPage { placePage(); return }
    if let offset = preferences.array(forKey: positionKey) as? [CGFloat], offset.count == 2 {
      placeTray(at: CGPoint(x: screen.frame.maxX - size.width - offset[0],
                            y: screen.frame.minY + offset[1]))
    } else {
      placeTray(at: CGPoint(x: f.maxX - size.width, y: f.minY))
    }
    if !trayHidden && welcome == nil && !needsSetup {
      track()
      tray.orderFrontRegardless()
    }
  }
  func track() {
    guard !trayHidden, !showingPage, started else { return }
    let mouse = NSEvent.mouseLocation
    let p = tray.convertPoint(fromScreen: mouse)
    let point = CGPoint(x: p.x, y: size.height - p.y)
    if !model.privateMode, model.smartDrop == nil, NSEvent.pressedMouseButtons == 0,
      !GrabView.dragging, model.popup == nil {
      trackOverview(at: point)
    } else {
      overviewDeadline = nil
    }
    let hit = model.hit(point)
    checkIdle(hovering: hit)
    let shift = model.choosing && NSEvent.modifierFlags.contains(.shift)
    if model.shiftHeld != shift { model.shiftHeld = shift }
    if hit && tray.ignoresMouseEvents { tray.ignoresMouseEvents = false }
    if NSEvent.pressedMouseButtons == 0 {
      if !hit && !tray.ignoresMouseEvents { tray.ignoresMouseEvents = true }
      if let b = model.floating, !model.unfolded {
        // Track the stack as one surface so crossing the exposed edges keeps Copy visible.
        let inside =
          (b.shots.count > 1 ? model.overStack(b, point) : model.stickyRect(b).contains(point))
          && CACurrentMediaTime() >= model.hoverAfter
        let hovered = inside ? b.shots.first?.id : nil
        if hovered != model.hot { withAnimation(model.small) { model.hot = hovered } }
      } else if !hit && model.hot != nil {
        withAnimation(model.small) { model.hot = nil }
      }
    }
  }
}
#if !TESTS
  @main struct Launch {
    @MainActor static func main() {
      let app = NSApplication.shared
      let delegate = Controller()
      app.setActivationPolicy(.accessory)
      app.delegate = delegate
      withExtendedLifetime(delegate) { app.run() }
    }
  }
#endif
