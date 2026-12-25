import SwiftUI

extension Controller {
  func showPopup(_ menu: NSMenu, at point: CGPoint) {
    guard let tray, !GrabView.dragging else { return }
    let visible = tray.frame.intersection(screen.visibleFrame)
    let area = visible.isNull ? tray.frame : visible
    let popup = TrayPopup(menu, model: model, at: point, inside: area, window: tray)
    idleDeadline = nil
    model.hot = nil
    withAnimation(.easeOut(duration: 0.12)) { model.popup = popup }
  }
}

// Keep the native menu's actions and enabled states, including the shared Tools submenu.
@MainActor final class TrayPopup: ObservableObject {
  static let row: CGFloat = 34, divider: CGFloat = 9, inset: CGFloat = 6
  let menu: NSMenu
  let frame: CGRect
  @Published var selected: Int?
  private weak var model: Model?

  init(_ menu: NSMenu, model: Model, at p: CGPoint, inside area: CGRect, window: NSWindow) {
    self.menu = menu
    self.model = model
    menu.item(withTitle: "Undo Removal")?.isEnabled = model.undoAction != nil
    let width: CGFloat = 218
    let height = menu.items.reduce(2 * Self.inset) { $0 + ($1.isSeparatorItem ? Self.divider : Self.row) }
    let bounds = area.insetBy(dx: 8, dy: 8)
    let x = max(bounds.minX, min(p.x - 12, bounds.maxX - width))
    let below = p.y - height - 5
    let y = max(bounds.minY, min(below < bounds.minY ? p.y + 5 : below, bounds.maxY - height))
    let origin = window.convertPoint(fromScreen: CGPoint(x: x, y: y))
    frame = CGRect(x: origin.x, y: size.height - origin.y - height, width: width, height: height)
  }

  func choose(_ index: Int) {
    guard let model, model.popup === self, let item = menu.item(at: index),
          !item.isSeparatorItem, item.isEnabled else { return }
    model.popup = nil
    menu.performActionForItem(at: index)
  }

  func keyDown(_ event: NSEvent) {
    let enabled = menu.items.indices.filter { menu.items[$0].isEnabled && !menu.items[$0].isSeparatorItem }
    let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
    if event.modifierFlags.contains(.command) {
      if let i = enabled.first(where: { shortcut(menu.items[$0]) == "⌘" + key.uppercased() }) { choose(i) }
      return
    }
    switch event.keyCode {
    case 53: model?.popup = nil
    case 36, 49, 76: if let selected { choose(selected) }
    case 125: selected = enabled.first { $0 > (selected ?? -1) } ?? enabled.first
    case 126: selected = enabled.last { $0 < (selected ?? menu.numberOfItems) } ?? enabled.last
    default:
      if !key.isEmpty, let i = enabled.first(where: { menu.items[$0].title.lowercased().hasPrefix(key) }) {
        selected = i
      }
    }
  }

  func shortcut(_ item: NSMenuItem) -> String? {
    switch item.title {
    case "Commands", "More Actions": "⌘K"
    case "Search": "⌘F"
    case "Undo Removal": "⌘Z"
    default: nil
    }
  }
}

struct PopupRows: View {
  @ObservedObject var popup: TrayPopup
  let theme: TrayTheme
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    VStack(spacing: 0) {
      ForEach(popup.menu.items.indices, id: \.self) { i in
        let item = popup.menu.items[i]
        if item.isSeparatorItem {
          Rectangle().fill(theme.ink.opacity(0.17)).frame(height: 1)
            .padding(.horizontal, 9).frame(height: TrayPopup.divider).accessibilityHidden(true)
        } else {
          let active = popup.selected == i
          Button { popup.choose(i) } label: {
            HStack(spacing: 9) {
              if let icon = item.image {
                Image(nsImage: icon).renderingMode(.template)
                  .foregroundStyle(theme.accent).frame(width: 20).accessibilityHidden(true)
              }
              Text(item.title).lineLimit(1)
              Spacer(minLength: 0)
              if let shortcut = popup.shortcut(item) {
                Text(shortcut).font(.system(size: 12)).foregroundStyle(theme.ink.opacity(0.7))
              }
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(theme.ink)
            .padding(.horizontal, 10).frame(height: TrayPopup.row)
            .background(theme.accent.opacity(active ? 0.19 : 0), in: .rect(cornerRadius: 12))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain).disabled(!item.isEnabled)
          .accessibilityLabel(item.title).accessibilityAddTraits(active ? .isSelected : [])
          .onHover { inside in
            if inside && item.isEnabled { popup.selected = i }
            else if popup.selected == i { popup.selected = nil }
          }
        }
      }
    }
    .padding(TrayPopup.inset).frame(width: popup.frame.width)
    .background { ThemePanel(theme: theme, compact: true) }
    .environment(\.colorScheme, theme.dark ? .dark : .light)
    .animation(reduced ? nil : .easeOut(duration: 0.09), value: popup.selected)
  }
}
