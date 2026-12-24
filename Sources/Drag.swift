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
    let group = Self.dragItems(shots, bounds: bounds, anchor: convert(p, from: nil), fileURL: fileURL)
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
    session.draggingFormation = .pile
  }
  static func dragItems(
    _ shots: [Shot], bounds: CGRect, anchor: CGPoint? = nil, fileURL: URL? = nil
  ) -> [NSDraggingItem] {
    // Even a tiny grip lifts the same legible preview, centered under the pointer.
    let center = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
    if let fileURL {
      guard fileURL.isFileURL, FileManager.default.isReadableFile(atPath: fileURL.path) else { return [] }
      let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
      item.setDraggingFrame(
        CGRect(x: center.x - 24, y: center.y - 24, width: 48, height: 48),
        contents: NSWorkspace.shared.icon(forFile: fileURL.path))
      return [item]
    }
    guard shots.allSatisfy({ $0.file.current }) else { return [] }
    return shots.enumerated().map { n, shot in
      let image = shot.preview
      let item = NSDraggingItem(pasteboardWriter: shot.file.url as NSURL)
      let h = min(144, 144 * image.size.height / image.size.width)
      let w = h * image.size.width / image.size.height
      // AppKit adds its own count badge to a multi-item drag.
      let preview = NSImage(size: CGSize(width: w, height: h), flipped: false) { rect in
        NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).addClip()
        image.draw(in: rect)
        return true
      }
      item.setDraggingFrame(
        CGRect(
          x: center.x - w / 2 + CGFloat(min(n, 3)) * 6,
          y: center.y - h / 2 + CGFloat(min(n, 3)) * 4, width: w, height: h), contents: preview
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
    view.press = press
    view.didDrop = drop
  }
}
