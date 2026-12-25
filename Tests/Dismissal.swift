import AppKit

private final class ClickTarget: NSPanel {
  override var canBecomeKey: Bool { true }
  var downs = 0
  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown {
      downs += 1
      return
    }
    super.sendEvent(event)
  }
}

@MainActor func checkDismissal(_ c: Controller, phones: [Incoming], mac: Incoming) async {
  let tray = c.tray!
  let m = c.model
  let ids = m.all.map(\.id)
  let panel = tray as! TrayPanel
  let initialHides = panel.hides
  let target = ClickTarget(
    contentRect: NSRect(x: -8800, y: -8900, width: 100, height: 100),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  target.orderFrontRegardless()
  defer { target.orderOut(nil) }
  func mouse(_ type: NSEvent.EventType, _ window: NSWindow, _ p: CGPoint) {
    let event = NSEvent.mouseEvent(
      with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    NSApp.sendEvent(event)
  }
  func escape() {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: tray.windowNumber, context: nil, characters: "\u{1b}",
      charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    NSApp.sendEvent(event)
  }
  let p = CGPoint(x: 30, y: 30)
  precondition(!tray.canBecomeKey)
  let original = tray.frame
  let room = m.room
  tray.alphaValue = 0
  c.adjust()
  tray.contentView?.layoutSubtreeIfNeeded()
  tray.contentView?.displayIfNeeded()
  let initial = tray.frame
  let center = CGPoint(x: m.dockFrame.midX, y: size.height - m.dockFrame.maxY + 12)
  mouse(.leftMouseDown, tray, center)
  mouse(.leftMouseDragged, tray, CGPoint(x: center.x - 15, y: center.y - 10))
  mouse(.leftMouseDragged, tray, CGPoint(x: center.x - 18, y: center.y - 1000))
  mouse(.leftMouseUp, tray, center)
  let moved = tray.frame
  precondition(m.mode == 0 && moved.minX == initial.minX - 33)
  precondition(moved.minY + DockLayout.bottom == c.screen.frame.minY + 4)
  c.dragTray(by: CGSize(width: -10000, height: -10000))
  precondition(tray.frame.minX >= c.screen.visibleFrame.minX)
  precondition(tray.frame.minY + DockLayout.bottom + m.panelHeight <= c.screen.visibleFrame.maxY)
  c.adjust()
  precondition(tray.frame == moved)
  let home = c.screen
  let saved = c.preferences.array(forKey: "trayPosition")
  for display in NSScreen.screens {
    c.screen = display
    c.adjust()
    c.dragTray(by: CGSize(width: 10000, height: 10000))
    c.saveTrayPosition()
    let corner = tray.frame
    let relaunched = Controller()
    relaunched.preferences = c.preferences
    precondition(relaunched.screen.frame == display.frame)
    precondition(corner.minX + m.closedFrame.maxX == display.frame.maxX - 4)
    precondition(corner.minY + DockLayout.bottom == display.frame.minY + 4)
    precondition(corner.minX + m.inboxFrame.maxX <= display.frame.maxX)
    c.dragTray(by: CGSize(width: -11, height: -11))
    c.saveTrayPosition()
    precondition(tray.frame == corner)
    c.dragTray(by: CGSize(width: -50, height: -50))
    c.adjust()
    precondition(tray.frame == corner)
    print("PASS bottom-right Pocket placement and restore on", display.frame)
  }
  c.preferences.set(saved, forKey: "trayPosition")
  c.screen = home
  c.adjust()
  c.saveTrayPosition()
  precondition(tray.frame == moved)
  let picker = c.trayMenu().item(withTitle: "Shape")!.submenu!
  picker.performActionForItem(at: 1)
  let edge = tray.frame
  precondition(edge.maxX == c.screen.visibleFrame.maxX)
  c.dragTray(by: CGSize(width: -200, height: -31))
  c.saveTrayPosition()
  let tab = tray.frame
  precondition(tab.maxX == edge.maxX && tab.minY == edge.minY + 31)
  picker.performActionForItem(at: 0)
  precondition(tray.frame == moved)
  picker.performActionForItem(at: 1)
  precondition(tray.frame == tab)
  picker.performActionForItem(at: 0)
  precondition(tray.frame == moved)
  let visible = c.screen.visibleFrame
  let point = CGPoint(x: visible.midX, y: visible.midY)
  c.started = true
  c.openAtCursor(at: point)
  precondition(m.mode == 2 && tray.frame != moved)
  precondition(visible.contains(tray.convertToScreen(CGRect(x: m.inboxFrame.minX, y: DockLayout.bottom,
    width: m.inboxFrame.width, height: m.panelHeight))))
  func command(_ character: String) {
    NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: tray.windowNumber,
      context: nil, characters: character, charactersIgnoringModifiers: character,
      isARepeat: false, keyCode: character == "f" ? 3 : 6)!)
  }
  command("f")
  precondition(m.tool == .search)
  escape()
  precondition(m.tool == nil && m.mode == 2)
  m.collect([mac.file.url])
  m.removeCollected(m.collection)
  command("z")
  precondition(m.collection == [mac.file.url])
  m.collection = []
  c.openAtCursor(at: point)
  c.started = false
  precondition(m.mode == 0 && tray.frame == moved)
  print("PASS cursor shortcut placement, ⌘F, Escape, ⌘Z and saved position restoration")
  m.room = room
  tray.setFrame(original, display: true)
  tray.alphaValue = 1
  // Let AppKit apply the offscreen frame and finish the drag before sending a new click.
  try? await Task.sleep(for: .milliseconds(32))
  print("PASS Pocket drag, vertical Edge Tab movement, saved positions and screen bounds")

  // Keep focus acquisition and the synthetic click in one event turn. Waiting
  // while the panel is key lets a real click elsewhere dismiss it before the test.
  m.show()
  tray.contentView?.layoutSubtreeIfNeeded()
  tray.contentView?.displayIfNeeded()
  precondition(tray.isKeyWindow && m.mode == 2)
  precondition(m.hit(CGPoint(x: 200, y: 300)) && m.hit(CGPoint(x: 347, y: 596)))
  precondition(!m.hit(CGPoint(x: 51, y: m.inboxFrame.maxY - 1)) && !m.hit(CGPoint(x: 300, y: 625)))
  let collapse = CGPoint(x: m.dockFrame.midX, y: size.height - m.dockFrame.midY)
  mouse(.leftMouseDown, tray, collapse)
  mouse(.leftMouseUp, tray, collapse)
  precondition(m.mode == 0 && !tray.isKeyWindow)
  for _ in 0..<24 {
    precondition(panel.isVisible && panel.hides == initialHides)
    try? await Task.sleep(for: .milliseconds(16))
  }
  precondition(m.mode == 0 && !tray.isKeyWindow && NSApp.keyWindow !== tray)
  m.show()
  tray.contentView?.layoutSubtreeIfNeeded()
  tray.contentView?.displayIfNeeded()
  precondition(tray.isKeyWindow && m.mode == 2)
  print("PASS Collapse kept Pocket onscreen, released focus and reopened")
  mouse(.leftMouseDown, tray, CGPoint(x: 250, y: 530))
  mouse(.leftMouseUp, tray, CGPoint(x: 250, y: 530))
  precondition(m.mode == 2)
  mouse(.leftMouseDragged, target, p)
  mouse(.leftMouseUp, target, p)
  precondition(m.mode == 2)
  c.show(m.all[0])
  precondition(m.imageSession?.shot?.id == m.all[0].id && m.mode == 2)
  escape()
  precondition(m.imageSession == nil && m.mode == 2 && tray.isKeyWindow)
  m.select(m.all.first!)
  escape()
  precondition(!m.choosing && m.selected.isEmpty && m.mode == 2 && tray.isKeyWindow)
  print("PASS Escape clears selection and keeps the tray open")
  m.choosing = true
  m.pick(m.all.first!)
  mouse(.leftMouseDown, target, p)
  precondition(target.downs == 1 && m.mode == 0 && m.selected.isEmpty)
  precondition(tray.isVisible && !tray.canBecomeKey && !tray.isKeyWindow)
  print(
    "PASS inside clicks, rounded edges, preview, drag motion and release, outside click delivered once"
  )
  c.inbox()
  mouse(.leftMouseDown, tray, CGPoint(x: 10, y: 40))
  precondition(m.mode == 0)
  m.show()
  target.makeKeyAndOrderFront(nil)
  precondition(target.isKeyWindow && m.mode == 0 && tray.isVisible)
  print("PASS focus moved to another window without a mouse event")
  for _ in 0..<8 {
    m.show()
    precondition(tray.isKeyWindow)
    escape()
    precondition(m.mode == 0 && !tray.isKeyWindow && tray.isVisible)
  }
  m.show()
  m.fold()
  mouse(.leftMouseDown, target, p)
  precondition(m.mode == 0 && target.downs == 2 && m.all.map(\.id) == ids)
  print(
    "PASS transparent padding, Escape x8, focus release, Pocket still visible, Inbox contents preserved"
  )

  m.receive(phones, phone: true)
  let full = m.floating!
  let allIDs = m.all.map(\.id)
  precondition(!tray.canBecomeKey && !m.unfolded)
  m.toggleSpread()
  precondition(tray.isKeyWindow && m.unfolded)
  m.select(full.shots[0])
  m.select(full.shots[2], extending: true)
  precondition(m.selected.count == 3 && m.hit(CGPoint(x: 185, y: 595)))
  escape()
  precondition(m.unfolded && !m.choosing && m.selected.isEmpty && tray.isKeyWindow)
  print("PASS Shift range in AirDrop stack, Escape exits selection before collapsing")
  precondition(m.hit(CGPoint(x: 161, y: 465)) && m.hit(m.grid(full).closeCenter))
  precondition(m.hit(CGPoint(x: 402, y: 465)) && !m.hit(CGPoint(x: 185, y: 595)))
  precondition(m.hit(CGPoint(x: m.closedFrame.midX, y: m.closedFrame.midY)))
  precondition(!m.hit(CGPoint(x: m.closedFrame.midX, y: m.closedFrame.minY - 3)))
  mouse(.leftMouseDragged, target, p)
  mouse(.leftMouseUp, target, p)
  m.dropped([full.shots[0]], .copy)
  precondition(m.unfolded && m.floating?.id == full.id)
  precondition(m.hit(CGPoint(x: 161, y: 278)) && m.hit(CGPoint(x: 347, y: 465)))
  mouse(.leftMouseDown, target, p)
  precondition(!m.unfolded && target.downs == 3 && !tray.canBecomeKey)
  precondition(m.floating?.shots.map(\.id) == full.shots.map(\.id) && m.all.map(\.id) == allIDs)
  c.checkIdle(hovering: false, now: 70)
  precondition(c.idleDeadline?.time == 100)
  print(
    "PASS outside click in a multi-row stack, single-item drag, original batch preserved, idle timer restarted"
  )
  m.toggleSpread()
  escape()
  precondition(!m.unfolded && m.floating?.id == full.id && !tray.isKeyWindow)
  m.toggleSpread()
  mouse(.leftMouseDown, tray, CGPoint(x: 347, y: 75))
  precondition(!m.unfolded && m.floating?.id == full.id)
  m.toggleSpread()
  target.makeKeyAndOrderFront(nil)
  precondition(!m.unfolded && m.floating?.id == full.id && target.isKeyWindow)
  m.toggleSpread()
  m.show()
  m.fold()
  precondition(m.unfolded && tray.isKeyWindow)
  m.show()
  mouse(.leftMouseDown, target, p)
  precondition(!m.unfolded && m.mode == 0 && m.floating?.id == full.id && target.downs == 4)
  print("PASS stack Escape, transparent area, focus transfer and Inbox round trip")
  m.toggleSpread()
  m.receive([mac], phone: false)
  precondition(!m.unfolded && !tray.canBecomeKey && m.floating?.phone == false)
  m.receive(phones, phone: true)
  m.toggleSpread()
  m.dismiss(Array(m.floating!.shots.dropFirst()))
  precondition(!m.unfolded && !tray.canBecomeKey && m.floating?.shots.count == 1)
  m.receive(Array(phones.prefix(3)), phone: true)
  let trio = m.floating!.id
  m.toggleSpread()
  m.tuckAway(trio)
  precondition(m.floating == nil && !tray.canBecomeKey)
  m.receive(Array(phones.prefix(3)), phone: true)
  m.toggleSpread()
  try? await Task.sleep(for: .milliseconds(380))
  mouse(.leftMouseDown, target, p)
  precondition(
    !m.unfolded && m.floating?.shots.count == 3 && target.downs == 5 && !tray.canBecomeKey)
  precondition(panel.hides == initialHides && panel.isVisible)
  print("PASS replacement, file removal, dismissal and continuous panel visibility")
}
