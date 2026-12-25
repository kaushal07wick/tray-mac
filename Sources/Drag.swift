import AppKit
import SwiftUI

final class GrabView: NSView, NSDraggingSource {
  private static var activeSource: GrabView?
  static var dragging: Bool { activeSource != nil }
  var click: () -> Void = {}
  var modifiedClick: ((Bool) -> Void)?
  private var modifiers: NSEvent.ModifierFlags = []
  var press: ((Bool) -> Void)?
  var shots: [Shot] = []
  var fileURL: URL?
  var files = [URL]()
  var actions: (() -> NSMenu?)?
  private func showActions(at point: CGPoint) -> Bool {
    guard let menu = actions?(), let host = menu.delegate as? Controller, let window else { return false }
    host.showPopup(menu, at: window.convertPoint(toScreen: point))
    return true
  }
  override func rightMouseDown(with event: NSEvent) {
    if !showActions(at: event.locationInWindow) { super.rightMouseDown(with: event) }
  }
  override func accessibilityPerformShowMenu() -> Bool {
    showActions(at: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
  }
  var didDrop: ((NSDragOperation) -> Void)?
  var inFlight: ((NSDragOperation) -> Void)?
  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    Self.activeSource = nil
    let complete = inFlight
    inFlight = nil
    complete?(operation)
  }
  var showHand = false {
    didSet { if oldValue != showHand { window?.invalidateCursorRects(for: self) } }
  }
  override func resetCursorRects() {
    super.resetCursorRects()
    if showHand { addCursorRect(visibleRect, cursor: .openHand) }
  }
  var start: NSPoint?
  override func accessibilityPerformPress() -> Bool {
    click()
    return true
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with e: NSEvent) {
    if e.modifierFlags.contains(.control), showActions(at: e.locationInWindow) { return }
    start = e.locationInWindow
    modifiers = e.modifierFlags
    press?(true)
  }
  override func mouseUp(with e: NSEvent) {
    guard start != nil else { return }
    press?(false)
    defer { start = nil }
    guard bounds.contains(convert(e.locationInWindow, from: nil)) else { return }
    // Use the flags from mouse-down even if Shift was released before the button.
    if let modifiedClick, !modifiers.intersection([.command, .shift]).isEmpty {
      modifiedClick(modifiers.contains(.shift))
    } else {
      click()
    }
  }
  override func mouseDragged(with e: NSEvent) {
    guard let p = start, hypot(p.x - e.locationInWindow.x, p.y - e.locationInWindow.y) > 4 else {
      return
    }
    start = nil
    let anchor = convert(shots.count + files.count > 1 ? e.locationInWindow : p, from: nil)
    let group = Self.dragItems(shots, bounds: bounds, anchor: anchor, fileURL: fileURL, files: files)
    guard !group.isEmpty else {
      press?(false)
      NSSound.beep()
      return
    }
    Self.activeSource = self
    inFlight = { [press, didDrop] operation in
      press?(false)
      didDrop?(operation)
    }
    let session = beginDraggingSession(with: group, event: e, source: self)
    session.draggingLeaderIndex = 0
    // Keep our staggered frames. AppKit's pile formation randomly repositions the cards.
    session.draggingFormation = group.count > 1 ? .none : .pile
  }
  static func dragItems(
    _ shots: [Shot], bounds: CGRect, anchor: CGPoint? = nil, fileURL: URL? = nil, files: [URL] = []
  ) -> [NSDraggingItem] {
    // Even a tiny grip lifts the same legible preview, centered under the pointer.
    let center = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
    let urls = fileURL.map { [$0] } ?? files
    if !urls.isEmpty {
      guard urls.allSatisfy({ $0.isFileURL && FileManager.default.isReadableFile(atPath: $0.path) })
      else { return [] }
      return urls.enumerated().map { index, url in
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let offset = CGFloat(min(index, 3)) * 6
        item.setDraggingFrame(
          CGRect(x: center.x - 24 + offset, y: center.y - 24 + offset, width: 48, height: 48),
          contents: NSWorkspace.shared.icon(forFile: url.path))
        return item
      }
    }
    guard shots.allSatisfy({ $0.file.current }) else { return [] }
    let inset: CGFloat = shots.count > 1 ? 6 : 0
    let limit = 144 - inset * 2
    return shots.enumerated().map { n, shot in
      let image = shot.preview
      let item = NSDraggingItem(pasteboardWriter: shot.file.url as NSURL)
      let depth = CGFloat(min(n, 2))
      let offset = depth - CGFloat(min(shots.count, 3) - 1) / 2
      let h = min(limit, limit * image.size.height / image.size.width)
      let w = h * image.size.width / image.size.height
      let size = CGSize(width: w + inset * 2, height: h + inset * 2)
      // AppKit adds its own count badge to a multi-item drag.
      let preview = NSImage(size: size, flipped: false) { bounds in
        let rect = bounds.insetBy(dx: inset, dy: inset)
        if offset != 0, let context = NSGraphicsContext.current?.cgContext {
          context.translateBy(x: bounds.midX, y: bounds.midY)
          context.rotate(by: -offset * .pi / 90)
          context.translateBy(x: -bounds.midX, y: -bounds.midY)
        }
        let edge = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        edge.addClip()
        image.draw(in: rect)
        if inset > 0 {
          NSColor.white.withAlphaComponent(0.7).setStroke()
          edge.lineWidth = 1.4
          edge.stroke()
        }
        return true
      }
      item.setDraggingFrame(
        CGRect(x: center.x - size.width / 2 + offset * 10,
               y: center.y - size.height / 2 + depth * 6,
               width: size.width, height: size.height), contents: preview
      )
      return item
    }
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation { .copy }
}
struct Grab: NSViewRepresentable {
  let shots: [Shot]
  var fileURL: URL? = nil
  var files: [URL] = []
  var actions: (() -> NSMenu?)? = nil
  var showHand = false
  var press: ((Bool) -> Void)? = nil
  var drop: ((NSDragOperation) -> Void)? = nil
  var modifiedClick: ((Bool) -> Void)? = nil
  var action: () -> Void
  func makeNSView(context: Context) -> GrabView {
    let view = GrabView()
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.button)
    return view
  }
  func updateNSView(_ view: GrabView, context: Context) {
    view.showHand = showHand
    view.click = action
    view.modifiedClick = modifiedClick
    view.shots = shots
    view.fileURL = fileURL
    view.files = files
    view.actions = actions
    view.press = press
    view.didDrop = drop
  }
}
