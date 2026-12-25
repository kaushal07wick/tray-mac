import AppKit
import SwiftUI

struct Tactile: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) var reduced
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.contentShape(Capsule()).scaleEffect(
      configuration.isPressed && !reduced ? 0.92 : 1
    ).opacity(configuration.isPressed ? 0.7 : 1).animation(
      .easeOut(duration: 0.1), value: configuration.isPressed)
  }
}
struct SymbolButton: View {
  var icon: String
  var label: String
  var act: () -> Void
  var body: some View {
    Button(action: act) {
      Image(systemName: icon).font(.system(size: 12, weight: .semibold)).contentTransition(
        .symbolEffect(.replace)
      ).frame(width: 26, height: 26).foregroundStyle(.black.opacity(0.8)).background(
        .white.opacity(0.82), in: Circle()
      ).glassEffect(.regular.interactive(), in: .circle)
    }.buttonStyle(Tactile()).help(label).accessibilityLabel(label)
  }
}
struct Actions: View {
  @ObservedObject var m: Model
  let items: [Shot]
  let width: CGFloat
  let height: CGFloat
  var sticky: Int? = nil
  var checked: Bool { m.confirmed(items) }
  var narrow: Bool { width <= 82 }
  var body: some View {
    let compactBatch = sticky != nil && items.count > 1
    let phoneTile = items.count == 1 && items[0].phone && height >= 145 && width >= 76
    let actionWidth: CGFloat = phoneTile ? 67 : items.count > 1 ? 78 : narrow ? 58 : width <= 100 ? 71 : 86
    let actionHeight: CGFloat = phoneTile ? 31 : narrow || height < 82 ? 29 : width <= 100 ? 33 : 35
    let diameter: CGFloat = narrow || compactBatch ? 21 : 24
    let edge: CGFloat = narrow ? 5 : 6
    let aspect = m.ratio(items[0])
    let topInset = max(0, (height - width / aspect) / 2)
    let sideInset = max(0, (width - height * aspect) / 2)
    let insetX = min(edge + sideInset, max(edge, (width - diameter * 2 - 5) / 2))
    let insetY = min(
      (items[0].phone ? 10 : edge) + topInset, max(edge, (height - actionHeight) / 2 - diameter - 3)
    )
    let id = items[0].id
    let small = height < 104
    let stackControls = small && width < actionWidth + 2 * (edge + diameter + 8)
    let scope = items.count > 1 ? "latest AirDrop (\(items.count) images)" : "screenshot"
    ZStack(alignment: .topLeading) {
      ZStack {
        if checked {
          Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
            .transition(m.reduced ? .opacity : .scale(scale: 0.73).combined(with: .opacity))
        } else {
          HStack(spacing: compactBatch ? 3 : narrow ? 3.5 : 5) {
            Image(systemName: "square.on.square")
              .font(.system(size: compactBatch ? 10.5 : narrow ? 10.5 : 12.5, weight: .medium))
            Text(compactBatch ? "Copy \(items.count)" : items.count > 1 ? "Copy all" : "Copy").font(
              .system(
                size: compactBatch
                  ? 11 : items.count > 1 ? 12 : narrow ? 12 : (width <= 100 ? 14 : 15),
                weight: .medium))
          }.fixedSize().transition(.opacity)
        }
      }
      .foregroundStyle(Color.black.opacity(0.86))
      .frame(
        width: compactBatch ? min(width - 6, items.count > 9 ? 73 : 67) : actionWidth,
        height: compactBatch ? 26 : actionHeight
      )
      .background(.white.opacity(0.91), in: .capsule)
      .glassEffect(.regular, in: .capsule)
      .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
      .scaleEffect(m.pressed == id && !m.reduced ? 0.94 : 1)
      .opacity(m.pressed == id ? 0.83 : 1)
      .frame(
        width: min(width - 4, actionWidth + 8), height: small ? actionHeight : min(44, height - 36)
      )
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .overlay {
        Grab(
          shots: items,
          actions: { m.host?.itemMenu(items[0].file.url, shot: items[0]) },
          press: { down in
            withAnimation(.easeOut(duration: 0.095)) { m.pressed = down ? id : nil }
          }, drop: { m.dropped(items, $0) },
          modifiedClick: sticky == nil && items.count == 1
            ? { m.select(items[0], extending: $0) } : nil
        ) { m.copy(items) }.accessibilityLabel("Copy " + scope)
      }.frame(width: width, height: height)
      .offset(y: stackControls ? max(0, edge + diameter + 4 + actionHeight / 2 - height / 2) : 0)
      Button {
        if let sticky { m.tuckAway(sticky) } else { m.dismiss(items, undoable: true) }
      } label: {
        Image(systemName: "xmark").font(.system(size: narrow ? 9 : 10.5, weight: .bold))
          .foregroundStyle(.black.opacity(0.84)).frame(width: diameter, height: diameter)
          .background(.white.opacity(0.9), in: Circle()).glassEffect(
            .regular.interactive(), in: .circle
          )
          .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
      }.buttonStyle(Tactile()).help("Dismiss " + scope).accessibilityLabel("Dismiss " + scope)
        .padding(.leading, insetX).padding(.top, insetY)
    }.frame(width: width, height: height)
      .transition(.opacity)
  }
}
// Fit the edge to the image. Only extreme crops need extra space behind the controls.
struct ShotSurface: View {
  let image: NSImage
  let w: CGFloat
  let h: CGFloat
  let radius: CGFloat
  let active: Bool
  let floating: Bool
  var selected = false
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    let fit = min(w / image.size.width, h / image.size.height)
    let contentWidth = image.size.width * fit
    let contentHeight = image.size.height * fit
    let edgeOpacity: Double = active ? 0.53 : (floating ? 0.37 : 0.24)
    return Image(nsImage: image).resizable().interpolation(.high)
      .frame(width: contentWidth, height: contentHeight)
      .overlay(Color(white: 0.04).opacity(active ? 0.18 : 0))
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(Color.black.opacity(floating ? 0.08 : 0.15), lineWidth: 0.5)
        shape.strokeBorder(Color.white.opacity(edgeOpacity), lineWidth: 1)
        if selected { shape.strokeBorder(actionBlue, lineWidth: 2) }
      }
      .compositingGroup()
      .shadow(color: .black.opacity(floating ? 0.15 : 0.10), radius: 0.8, y: 0.5)
      .shadow(
        color: .black.opacity(floating ? 0.16 : 0.065), radius: floating ? 5 : 2,
        y: floating ? 2 : 1
      )
      .frame(width: w, height: h)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct SelectionDot: View {
  @ObservedObject var m: Model
  let shot: Shot
  let w: CGFloat
  let h: CGFloat
  var body: some View {
    // Keep the hit target clear of Dismiss and Copy even for extreme crops.
    let inset = min(max(0, (w - h * m.ratio(shot)) / 2), max(0, w / 2 - 32))
    let top = min(max(0, (h - w / m.ratio(shot)) / 2), max(0, h / 2 - 50))
    let mark = Group {
      if m.selected.contains(shot.id) {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 19, weight: .semibold))
          .foregroundStyle(actionBlue).background(.white, in: .circle)
      } else {
        Circle().fill(.black.opacity(0.24))
          .overlay(Circle().strokeBorder(.white, lineWidth: 1.7))
          .frame(width: 18, height: 18)
      }
    }.shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
    Group {
      if m.choosing {
        mark.frame(width: 32, height: 32).allowsHitTesting(false)
      } else {
        mark.opacity(m.hot == shot.id ? 1 : 0)
          .frame(width: 32, height: 32).contentShape(Rectangle())
          .overlay {
            Grab(shots: [shot], actions: { m.host?.itemMenu(shot.file.url, shot: shot) },
                 drop: { m.dropped([shot], $0) }) { m.select(shot) }
              .accessibilityLabel("Select screenshot").help("Select screenshot")
          }
      }
    }.padding(.trailing, inset).padding(.top, top)
      .frame(width: w, height: h, alignment: .topTrailing)
      .transition(.opacity)
  }
}

struct Thumb: View {
  @ObservedObject var m: Model
  let items: [Shot]
  let w: CGFloat
  let h: CGFloat
  var filmstrip = false
  var sticky: Int? = nil
  var shot: Shot { items[0] }
  var selected: Bool { m.selected.contains(shot.id) }
  var active: Bool { !m.choosing && (m.hot == shot.id || m.confirmed(items)) }
  var body: some View {
    ZStack {
      ShotSurface(
        image: shot.preview, w: w, h: h, radius: shot.phone ? min(10, h * 0.056) : 9, active: active,
        floating: sticky != nil, selected: m.highlighted(shot))
      let payload = selected ? m.chosen : items
      Grab(shots: payload, actions: { m.host?.itemMenu(shot.file.url, shot: shot) },
        showHand: sticky != nil, drop: { m.dropped(payload, $0) },
        modifiedClick: sticky == nil ? { m.select(shot, extending: $0) } : nil
      ) {
        if sticky == nil { m.pick(shot) } else { m.host?.show(shot) }
      }.accessibilityLabel(
        sticky == nil ? (shot.phone ? "iPhone screenshot" : "Mac screenshot") : "Drag or preview latest screenshot")
      if active && !filmstrip { Actions(m: m, items: items, width: w, height: h, sticky: sticky) }
      if sticky == nil { SelectionDot(m: m, shot: shot, w: w, h: h) }
      if m.pinned.contains(shot.stored.url) && !active && !m.choosing {
        Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.white)
          .frame(width: 20, height: 20).background(.black.opacity(0.65), in: Circle())
          .padding(5).frame(width: w, height: h, alignment: .topLeading).allowsHitTesting(false)
      }
    }.frame(width: w, height: h).contentShape(Rectangle())
      .onHover { inside in
        withAnimation(m.small) {
          if inside { m.hot = shot.id } else if m.hot == shot.id { m.hot = nil }
        }
      }
  }
}
private struct SelectionBar: View {
  @ObservedObject var m: Model
  var body: some View {
    let count = m.selected.count
    HStack(spacing: 6) {
      VStack(alignment: .leading, spacing: -3) {
        HStack(spacing: 4) {
          Text(count == 0 ? "Select screenshots" : "\(count) selected")
            .font(.system(size: 13, weight: .semibold))
          if count > 0 {
            Button {
              withAnimation(m.small) { m.clearSelection() }
            } label: {
              Text("Clear").font(.system(size: 13, weight: .medium))
                .foregroundStyle(m.theme.accent).frame(width: 48, height: 26).contentShape(Rectangle())
            }.buttonStyle(Tactile()).accessibilityLabel("Clear selection").help("Deselect all")
          }
        }
        if m.hidden > 0 {
          Text("\(m.hidden) hidden").font(.system(size: 11))
        } else if count == 1 {
          Text("Shift-click the last shot").font(.system(size: 11)).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
      if count > 0 {
        if m.mode == 2 {
          Button { m.host?.openWork(.commands(m.chosen.map { $0.file.url })) } label: {
            Image(systemName: "bolt.fill").foregroundStyle(m.theme.accent).frame(width: 25, height: 28)
          }.help("Actions for selection").accessibilityLabel("Actions for selection").buttonStyle(Tactile())
        }
        Button {
          m.copy(m.chosen)
        } label: {
          let copied = m.confirmed(m.chosen)
          Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "square.on.square")
            .font(.system(size: 13, weight: .semibold)).frame(width: 91, height: 30)
            .foregroundStyle(.white).background(actionBlue, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.12), radius: 1.3, y: 1)
        }.buttonStyle(Tactile()).accessibilityLabel("Copy selected screenshots")
      }
    }.lineLimit(1)
  }
}

struct Gallery: View {
  @ObservedObject var m: Model
  @Namespace private var tabs
  @State private var foldedRow: Int?
  func tab(_ source: InboxTab) -> some View {
    Button {
      withAnimation(m.small) {
        m.fileSelection = nil
        m.focusedFile = nil
        m.filter = source
        m.hot = nil
      }
    } label: {
      Text(source.rawValue).font(.system(size: 12.5, weight: m.filter == source ? .semibold : .medium))
        .padding(.horizontal, 11).frame(height: 26)
        .foregroundStyle(m.theme.ink.opacity(m.filter == source ? 1 : 0.8))
        .background {
          if m.filter == source {
            Capsule(style: .circular).fill(.white.opacity(m.theme.dark ? 0.18 : 0.78))
              .shadow(color: .black.opacity(0.06), radius: 1, y: 1)
              .matchedGeometryEffect(id: "active", in: tabs)
          }
        }
    }.buttonStyle(Tactile())
  }
  func line(_ row: Batch) -> some View {
    HStack(spacing: InboxLayout.macGap) {
      ForEach(row.shots) { s in
        let tile = m.tileSize(s, count: row.shots.count)
        Thumb(m: m, items: [s], w: tile.width, h: tile.height)
      }
    }.frame(maxWidth: .infinity)
  }
  private func recent(_ row: Batch) -> some View {
    let folded = foldedRow == row.id
    let inHeader = m.headerShot?.id == row.id
    return VStack(spacing: 8) {
      HStack(spacing: 6) {
        ShotGrip(m: m, shots: row.shots) { m.selectRow(row.shots) }
        Spacer()
        CopyShots(m: m, shots: row.shots)
        if !inHeader {
          Button {
            withAnimation(m.small) { foldedRow = folded ? nil : row.id }
          } label: {
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
              .rotationEffect(.degrees(folded ? 0 : 90)).frame(width: 25, height: 25)
          }.buttonStyle(Tactile()).accessibilityLabel(folded ? "Show screenshots" : "Hide screenshots")
        }
      }.frame(width: InboxLayout.rowWidth, height: 26).foregroundStyle(m.theme.ink)
      if !folded && !inHeader { line(row) }
    }
  }
  private var contents: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        HStack(spacing: 0) {
          ForEach(InboxTab.allCases, id: \.self) { tab($0) }
        }.padding(2)
          .background(.black.opacity(m.theme.dark ? 0.22 : 0.055), in: Capsule())
        Spacer(minLength: 0)
        Button {
          withAnimation(m.small) {
            if m.filter == .files {
              m.fileSelection = m.fileSelection == nil ? [] : nil
            } else if m.choosing {
              m.cancelSelection()
            } else {
              m.choosing = true
              m.hot = nil
            }
          }
        } label: {
          Text(m.choosing || m.fileSelection != nil ? "Done" : "Select").font(.system(size: 13, weight: .medium))
            .foregroundStyle(m.choosing ? m.theme.accent : m.theme.ink.opacity(0.88))
            .padding(.horizontal, 5).frame(height: 29)
        }.buttonStyle(Tactile())
        MoreButton(m: m)
      }.padding(.horizontal, 12).frame(height: 56)
      if let host = m.host { ActionToolbar(m: m, options: host.options, host: host) }
      let all = m.lines
      let rows = all.dropFirst(m.headerShot == nil || all.count == 1 ? 0 : 1)
      let recentID = all.prefix(2).allSatisfy { !$0.phone } ? all.prefix(2).last?.id : nil
      if m.filter == .files, let files = m.host?.recentFiles {
        RecentList(files: files, m: m)
      } else if rows.isEmpty {
        TrayEmptyState(m: m, icon: m.filter == .airDrop ? "airplayaudio" : "photo.on.rectangle",
          title: m.filter == .airDrop ? "Ready for AirDrop" : "Your screenshots land here",
          detail: m.filter == .airDrop ? "Images you receive appear together." : "Press ⌘⇧4 or drag in an image.")
      } else {
        ScrollViewReader { reader in
          ScrollView(.vertical) {
            LazyVStack(spacing: 12) {
              ForEach(rows) { row in
                if row.isBatch {
                  InboxBatch(m: m, batch: row, showDivider: row.id != rows.last?.id) { needsScroll in
                    let opening = m.expandedBatchID != row.id
                    let motion = Animation.timingCurve(0.25, 0.1, 0.22, 1, duration: opening ? 0.29 : 0.23)
                    withAnimation(m.reduced ? nil : motion) {
                      m.toggleBatch(row.id)
                      if opening && needsScroll {
                        reader.scrollTo(row.id, anchor: .top)
                      }
                    }
                  }
                } else if row.id == recentID {
                  recent(row)
                } else {
                  line(row)
                }
              }
            }.padding(.top, 2).padding(.bottom, 16).padding(.horizontal, 10)
          }
        }.id(m.filter)
          .mask {
            VStack(spacing: 0) {
              Color.black
              LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(
                height: 12)
            }
          }
      }
      if m.choosing {
        Divider()
        SelectionBar(m: m).padding(.leading, 21).padding(.trailing, 13).frame(height: 43)
      }
    }.frame(width: 360, height: m.galleryHeight)
  }
  var body: some View {
    VStack(spacing: 0) {
      if let shot = m.headerShot {
        let rect = m.headerFrame(shot)
        Thumb(m: m, items: [shot], w: rect.width, h: rect.height)
          .position(x: rect.midX - m.inboxFrame.minX, y: rect.midY - m.inboxFrame.minY)
          .frame(width: m.inboxFrame.width, height: m.headerHeight)
      }
      Group {
        if let page = m.work, let host = m.host {
          WorkView(m: m, host: host, page: page)
            .transition(m.reduced ? .opacity : .opacity.combined(with: .offset(x: 8)))
        } else if let image = m.imageSession {
          ImageEditor(m: m, session: image).id(ObjectIdentifier(image))
        } else if let tool = m.tool, let host = m.host {
          TrayToolsView(m: m, files: host.recentFiles, host: host, tool: tool)
        } else { contents }
      }.padding(.bottom, m.footerHeight)
        .background { ThemePanel(theme: m.theme) }
        .overlay {
          if m.acceptingDrop {
            RoundedRectangle(cornerRadius: 26).strokeBorder(Color.accentColor, lineWidth: 2)
              .allowsHitTesting(false)
          }
        }
    }.environment(\.colorScheme, m.theme.dark ? .dark : .light)
  }
}
struct Pose {
  var x: CGFloat = 0
  var y: CGFloat = 0
  var angle: Double = 0
  var scale: CGFloat = 1
  init(_ kind: Int, _ index: Int, _ count: Int) {
    guard count > 1 else { return }
    let d = CGFloat(index)
    switch kind {
    case 0:
      scale = 1 - d * 0.052
      y = -d * 8.5
    case 1:
      scale = 1 - d * 0.09
      y = -d * 16
    case 2:
      scale = 1 - d * 0.024
      x = d * 7.5
      y = -d * 8.5
    default:
      scale = 1 - d * 0.065
      x = -d * 10
    }
  }
}
private func segment(_ x: Double, _ a: Double, _ b: Double) -> Double {
  let t = min(1, max(0, (x - a) / (b - a)))
  return t * t * (3 - 2 * t)
}
private struct Deck: View, Animatable {
  @ObservedObject var m: Model
  let batch: Batch
  var travel: Double
  var animatableData: Double {
    get { travel }
    set { travel = newValue }
  }
  var grid: StackGrid { m.grid(batch) }
  var rect: CGRect { grid.card }
  var open: Bool { m.unfolded && batch.id == m.latestID }
  var visible: Bool { m.spreadID == batch.id }
  var multiRow: Bool { grid.rowCount > 1 }
  func face(_ s: Shot, _ n: Int, inGrid: Bool = false) -> some View {
    let layout = grid
    let r = layout.card
    let w = r.width
    let h = r.height
    let depth = visible ? 1.0 : 0.72
    // Keep the original offset stack in place until the unfolding cards cover it.
    let pose = m.stackPose(batch, min(n, 2))
    let destination = layout.offset(n)
    let level = min(4, (layout.count - 1 - n) / layout.maxColumns)
    let lag = CGFloat(level) * 0.09
    let progress = inGrid ? max(0, (travel - lag) / (1 - lag)) : (multiRow ? 0 : travel)
    let p = m.reduced ? (open && (inGrid || !multiRow) ? 1.0 : 0.0) : progress
    let column = min(n, 2)
    let lift = m.reduced ? 0 : CGFloat(2 - column) * 10
    let dx = inGrid ? -destination.width * (1 - p) : destination.width * p
    let dy = inGrid ? -(destination.height + layout.hiddenBelow) * (1 - p) : 0
    let x = pose.x * depth * (1 - p) + dx - (n == 0 ? 17 * p * (1 - p) : 0)
    let y = pose.y * depth * (1 - p) + dy - lift * p * (1 - p)
    let k = 1 + (pose.scale - 1) * depth * (1 - p) + 0.011 * p
    let individual = open && (inGrid || !multiRow)
    let group = individual ? (m.selected.contains(s.id) ? m.chosen : [s]) : batch.shots
    let cover = n == 0
    let check = m.confirmed(group)
    let hover = m.hot == s.id
    let active = (hover || check) && cover && !open && !inGrid
    let reveal = inGrid || cover ? 1 : segment(p, 0.02, 0.35)
    let radius = 10 + p
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return ZStack {
      if !cover && !inGrid {
        shape.fill(
          LinearGradient(
            colors: [.white.opacity(n == 1 ? 0.71 : 0.55), .white.opacity(n == 1 ? 0.53 : 0.39)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(shape.strokeBorder(.white.opacity(0.4), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
        .glassEffect(.regular, in: shape)
        .opacity(1 - reveal)
      }
      ShotSurface(
        image: s.preview, w: w, h: h, radius: radius, active: active || (open && !m.choosing && (hover || check)),
        floating: true, selected: individual && m.highlighted(s)
      )
      .opacity(reveal)
      Grab(shots: group, actions: { m.host?.itemMenu(s.file.url, shot: s) },
        showHand: !open, drop: { m.dropped(group, $0) },
        modifiedClick: individual ? { m.select(s, extending: $0) } : nil
      ) {
        if open { m.pick(s) } else { m.toggleSpread() }
      }.accessibilityLabel(open ? "Preview screenshot" : "Expand \(batch.shots.count) screenshots")
        .accessibilityHint(open ? "" : "Drag to copy all screenshots together")
        .accessibilityHidden(!open && !cover)
      if active {
        Actions(m: m, items: batch.shots, width: w, height: h, sticky: batch.id)
      }
      if individual { SelectionDot(m: m, shot: s, w: w, h: h) }
      if open && !m.choosing && (hover || check) {
        ZStack {
          HStack(spacing: 4) {
            Image(systemName: check ? "checkmark" : "square.on.square").font(
              .system(size: 12, weight: .semibold))
            if !check { Text("Copy").font(.system(size: 12, weight: .medium)) }
          }.frame(width: 67, height: 31).background(.white.opacity(0.96), in: .capsule)
            .frame(width: min(w, 80), height: 44)
            .shadow(color: .black.opacity(0.18), radius: 3, y: 1).allowsHitTesting(false)
            .overlay {
              Grab(shots: [s], actions: { m.host?.itemMenu(s.file.url, shot: s) }, drop: { m.dropped([s], $0) },
                modifiedClick: { m.select(s, extending: $0) }
              ) { m.copy([s]) }.accessibilityLabel(
                "Copy one")
            }
        }.transition(.opacity)
      }
    }.frame(width: w, height: h).contentShape(Rectangle())
      .onHover { inside in
        guard batch.id == m.latestID, open else { return }

        withAnimation(m.small) { if inside { m.hot = s.id } else if m.hot == s.id { m.hot = nil } }
      }
      .scaleEffect(k * (open && hover && !m.choosing && !m.reduced ? 1.018 : 1))
      .offset(x: x, y: y)
      .opacity(inGrid ? segment(progress, 0.04, 0.38) : 1)
      .zIndex(Double(-n))
  }
  func row(_ index: Int) -> some View {
    HStack(spacing: grid.columnGap) {
      ForEach(grid.indices(in: index), id: \.self) { i in
        face(batch.shots[i], i, inGrid: true)
      }
    }.frame(width: grid.bounds.width, alignment: .trailing)
  }
  @ViewBuilder var expandedRows: some View {
    let layout = grid
    if layout.scrolls {
      // Natural document order keeps scrolling, dragging and accessibility aligned.
      ScrollView(.vertical) {
        LazyVStack(spacing: layout.rowGap) {
          ForEach(0..<layout.rowCount, id: \.self) { i in row(i) }
        }.padding(9)
      }
      .defaultScrollAnchor(.bottom)
      .onScrollGeometryChange(for: CGFloat.self) { geometry in
        geometry.contentOffset.y + geometry.contentInsets.top
      } action: { _, y in
        m.didScroll(y, batch: batch)
      }
      .scrollIndicators(.hidden)
      .frame(width: layout.bounds.width + 18, height: layout.bounds.height + 18)
      .mask {
        VStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(
            height: 12)
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(
            height: 10)
        }
      }
      .padding(-9)
    } else {
      VStack(spacing: layout.rowGap) {
        ForEach(0..<layout.rowCount, id: \.self) { i in row(i) }
      }
    }
  }
  var body: some View {
    let p = travel
    let r = rect
    ZStack(alignment: .bottomTrailing) {
      if multiRow && (open || p > 0) {
        expandedRows
          .allowsHitTesting(open)
          .accessibilityHidden(!open)
          .transition(.identity)
      }
      ZStack {
        if !multiRow || !open || p < 0.55 {
          ZStack {
            ForEach(Array(batch.shots.prefix(3).enumerated()), id: \.element.id) { n, s in
              face(s, n)
            }
          }
          .opacity(multiRow ? 1 - segment(p, 0.10, 0.52) : 1)
          .allowsHitTesting(!multiRow || !open)
          .accessibilityHidden(multiRow && open)
          .transition(.identity)
        }
        let collapse = m.collapseRect(batch)
        Button {
          m.toggleSpread()
        } label: {
          Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.black.opacity(0.83)).frame(width: 24, height: 24)
            .background(.white.opacity(0.94), in: Circle())
            .glassEffect(.regular.interactive(), in: .circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.48), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.17), radius: 3, y: 1.5)
            .frame(width: collapse.width, height: collapse.height).contentShape(Rectangle())
        }.buttonStyle(Tactile()).accessibilityLabel("Collapse screenshots")
          .help("Collapse screenshots")
          .offset(x: collapse.midX - r.midX - (m.reduced ? 0 : 5 * (1 - p)))
          .opacity(segment(p, 0.68, 0.98)).allowsHitTesting(open && p > 0.68)
          .accessibilityHidden(!open).zIndex(3)
        Button {
          m.tuckAway(batch.id)
        } label: {
          Image(systemName: "xmark").font(.system(size: 10.5, weight: .bold)).frame(
            width: 24, height: 24
          )
          .background(Color.white.opacity(0.92), in: Circle())
          .shadow(color: .black.opacity(0.13), radius: 3, y: 1)
        }.buttonStyle(Tactile()).help("Dismiss preview and keep in Inbox").accessibilityLabel(
          "Dismiss preview"
        )
        .offset(x: (grid.closeCenter.x - r.midX) * p, y: (grid.closeCenter.y - r.midY) * p)
        .opacity(segment(p, 0.76, 1)).allowsHitTesting(open).accessibilityHidden(!open).zIndex(4)
      }.frame(width: r.width, height: r.height)
    }.foregroundStyle(Color.black.opacity(0.84))
  }
}
struct ReturnFlight: View {
  let kind: Int
  let event: Model.Exit
  let rect: CGRect
  let target: CGRect
  let images: [NSImage]
  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 120)) { _ in
      let t = min(1, max(0, (CACurrentMediaTime() - event.start) / event.duration))
      let p = t * t * (3 - 2 * t)
      let q = 1 - p
      let w = rect.width * (1 - 0.8 * p)
      let h = rect.height * (1 - 0.8 * p)
      let x = rect.midX * q + target.midX * p
      let y = rect.midY * q + target.midY * p
      let fan: Double = event.spread ? q * q : 0
      let ratio = images[0].size.width / images[0].size.height
      let iw = min(w, h * ratio)
      let ih = min(h, w / ratio)
      ZStack {
        ForEach(Array(images.indices.reversed()), id: \.self) { i in
          let pose = Pose(kind, i, images.count)
          Group {
            if i == 0 {
              Image(nsImage: images[i]).resizable().scaledToFit()
            } else {
              RoundedRectangle(cornerRadius: min(9, h * 0.17)).fill(.white.opacity(0.7))
            }
          }.frame(width: iw, height: ih)
            .clipShape(.rect(cornerRadius: min(10, h * 0.2)))
            .overlay(
              RoundedRectangle(cornerRadius: min(10, h * 0.2)).strokeBorder(
                .white.opacity(0.4), lineWidth: 1 - 0.15 * p)
            )
            .shadow(color: .black.opacity(0.14 * q), radius: 5 * q, y: 2 * q)
            .scaleEffect(1 + (pose.scale - 1) * fan)
            .rotationEffect(.degrees(pose.angle * fan))
            .offset(x: pose.x * fan, y: pose.y * fan)
        }
      }.opacity(min(1, q * 1.5)).position(x: x, y: y)
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
private struct CopiedPill: View {
  let batch: Batch
  let rect: CGRect

  var body: some View {
    let count = batch.shots.count
    let image = batch.shots[0].preview.size
    let fit = min(rect.width / image.width, rect.height / image.height)
    HStack(spacing: 3) {
      Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
      Text(count == 1 ? "Copied" : "Copied \(count)")
        .font(.system(size: batch.phone ? 10 : 11, weight: .medium))
        .lineLimit(1).minimumScaleFactor(0.75)
    }
    .foregroundStyle(.white)
    .padding(.horizontal, batch.phone ? 5 : 7).frame(height: batch.phone ? 19 : 21)
    .background(.black.opacity(0.66), in: Capsule())
    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
    .padding(.horizontal, 5).padding(.bottom, 6)
    .frame(width: max(68, image.width * fit), height: max(30, image.height * fit),
      alignment: batch.phone ? .bottom : .bottomTrailing)
    .allowsHitTesting(false)
  }
}

struct RecentLayer: View {
  @ObservedObject var m: Model
  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      if let url = m.floatingFile {
        let rect = m.fileFrame
        FloatingFile(url: url, m: m) {
          if m.latestFile == url { m.presentFile(nil) }
        }
        .padding(.bottom, size.height - rect.maxY)
        .id(url)
        .transition(m.reduced ? .opacity : .scale(scale: 0.9, anchor: .bottomTrailing).combined(with: .opacity))
      }
      if let e = m.departing {
        ReturnFlight(
          kind: m.fanStyle, event: e, rect: m.stickyRect(e.batch),
          target: m.closedFrame, images: e.batch.shots.prefix(3).map { $0.preview }
        )
        .frame(width: DockLayout.previewRight, height: size.height).id(e.batch.id).transition(.identity)
      }
      if let b = m.floating {
        let r = m.stickyRect(b)
        let arrive = AnyTransition.scale(scale: 0.885, anchor: .bottom).combined(
          with: .offset(x: 0, y: 10)
        ).combined(with: .opacity)
          .animation(
            .spring(duration: 0.305 * timeScale, bounce: 0.08).delay(
              m.departing == nil ? 0 : 0.025 * timeScale))
        Group {
          if b.shots.count > 1 {
            Deck(m: m, batch: b, travel: m.unfolded ? 1 : 0)
          } else {
            Thumb(m: m, items: b.shots, w: r.width, h: r.height, sticky: b.id)
          }
        }
        .overlay {
          if !m.unfolded, m.hot != b.shots.first?.id, m.autoCopiedIDs == b.shots.map(\.id) {
            CopiedPill(batch: b, rect: r)
              .transition(m.reduced ? .opacity : .opacity.combined(with: .offset(y: 3)))
          }
        }
        .padding(.trailing, DockLayout.previewRight - r.maxX)
        .padding(.bottom, size.height - r.maxY)
        .id(b.id)
        .transition(
          m.reduced
            ? .opacity
            : .asymmetric(insertion: arrive, removal: .opacity.animation(.easeOut(duration: 0.09))))
      }
    }.frame(width: DockLayout.previewRight, height: m.canvasHeight, alignment: .bottomTrailing)
  }
}
private struct DockControl: View {
  @ObservedObject var m: Model
  @State private var hovered = false
  private var edge: Bool { m.shape == .edge }
  private var open: Bool { m.mode == 2 }
  private var ink: Color { m.theme == .standard ? .white : m.theme.ink }

  private var miniatures: some View {
    let shots = Array(m.groups.lazy.flatMap(\.shots).prefix(3))
    let lift = hovered && !m.reduced && !open
    return ZStack {
      if shots.isEmpty {
        Image(systemName: "rectangle.stack.fill").font(.system(size: 16)).foregroundStyle(ink)
      }
      ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
        let side: CGFloat = index == 0 ? 0 : index == 1 ? 1 : -1
        let landscape = m.ratio(shot) >= 1
        let tile = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Image(nsImage: shot.preview).resizable().interpolation(.high).scaledToFill()
          .frame(width: landscape ? 27 : 18, height: landscape ? 23 : 28)
          .clipShape(tile).overlay(tile.strokeBorder(.white.opacity(0.7), lineWidth: 0.75))
          .shadow(color: .black.opacity(0.3), radius: 1.25, y: 0.75)
          .rotationEffect(.degrees(side * (lift ? 14 : 10)))
          .offset(x: side * (lift ? 14 : 12), y: index == 0 ? (lift ? -4 : 0) : 1)
          .zIndex(Double(-index))
      }
    }.frame(width: 44, height: 30).accessibilityHidden(true)
    .phaseAnimator([false, true], trigger: m.arrivalPulse) { content, lifted in
      content.scaleEffect(lifted && !m.reduced && !open ? 1.12 : 1, anchor: .bottom)
    } animation: { lifted in
      lifted ? .easeOut(duration: 0.11) : .spring(duration: 0.28, bounce: 0.12)
    }
  }

  @ViewBuilder private var handle: some View {
    if m.privateMode {
      ZStack {
        if edge { EdgeBackground(theme: m.theme) }
        else { ThemePanel(theme: m.theme, compact: true).frame(width: 54, height: 42) }
        Image(systemName: "lock.shield.fill").font(.system(size: 20)).foregroundStyle(m.theme.ink)
      }.frame(width: m.closedFrame.width, height: m.closedFrame.height).contentShape(Rectangle())
    } else if edge {
      EdgeBackground(theme: m.theme)
        .overlay {
          VStack(spacing: 3) {
            miniatures.scaleEffect(0.84)
            Image(systemName: "chevron.left").font(.system(size: 9, weight: .semibold))
              .rotationEffect(.degrees(open ? 180 : 0))
          }
        }
        .overlay {
          if m.acceptingDrop { EdgeTabShape().stroke(Color.accentColor, lineWidth: 2) }
        }
        .contentShape(EdgeTabShape())
    } else if open {
      Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
        .foregroundStyle(m.theme.ink)
        .frame(width: m.dockFrame.width, height: m.dockFrame.height)
        .contentShape(Rectangle())
    } else {
      ZStack {
        PocketBack(theme: m.theme).offset(y: 5)
        miniatures.offset(y: -7)
        PocketLip(theme: m.theme)
          .overlay { Image(systemName: "chevron.up").font(.system(size: 9, weight: .semibold)) }
          .offset(y: 13)
      }
      .frame(width: m.closedFrame.width, height: m.closedFrame.height)
      .contentShape(.rect(cornerRadius: 10))
      .overlay {
        if m.acceptingDrop {
          RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2)
        }
      }
    }
  }

  var body: some View {
    Button {
      if m.privateMode { m.host?.togglePrivacy() }
      else if open { m.fold() } else { m.show() }
    } label: {
      handle.foregroundStyle(ink).brightness(hovered ? 0.04 : 0)
    }
    .buttonStyle(.plain)
    .highPriorityGesture(
      DragGesture(minimumDistance: 4)
        .onChanged { m.host?.dragTray(by: $0.translation) }
        .onEnded { _ in m.host?.saveTrayPosition() }
    )
    .accessibilityLabel(m.privateMode ? "End Privacy Mode" : open ? "Collapse" : "Open Inbox")
    .accessibilityHint(edge ? "Drag up or down to move Tray." : "Drag the bottom to move Tray.")
    .overlay(alignment: .top) {
      if !m.privateMode, !edge, !open, !m.unfolded, let shot = m.groups.first?.shots.first {
        Grab(shots: [shot], actions: { m.host?.itemMenu(shot.file.url, shot: shot) },
          showHand: true, drop: { m.dropped([shot], $0) }) { m.show() }
          .frame(width: 48, height: 26)
          .accessibilityLabel("Drag latest image or open Inbox")
          .transition(.identity)
      }
    }
    .onHover { inside in withAnimation(m.small) { hovered = inside } }
    .padding(.trailing, size.width - m.dockFrame.maxX)
    .padding(.bottom, size.height - m.dockFrame.maxY)
  }
}
// Switch content in the existing panel so setup and updates share Tray’s location and focus.
struct TraySurface: View {
  @ObservedObject var m: Model

  var body: some View {
    if m.privateMode && m.welcome == nil && m.update == nil {
      DockControl(m: m).frame(width: size.width, height: m.canvasHeight, alignment: .bottomTrailing)
    } else if let update = m.update {
      UpdateView(updates: update, theme: m.theme)
    } else if let tour = m.welcome {
      WelcomeView(tour: tour, setup: { m.host?.setUpFolders() }, later: { m.host?.finishWelcome() },
                  proceed: { m.host?.playWelcome(replay: false) })
    } else {
      Tray(m: m)
    }
  }
}

struct Tray: View {
  @ObservedObject var m: Model
  var entrance: AnyTransition {
    guard !m.reduced else { return .opacity }
    if m.shape == .edge { return .move(edge: .trailing).combined(with: .opacity) }
    let move = AnyTransition.scale(scale: 0.94, anchor: .bottomTrailing)
      .combined(with: .offset(y: 6)).combined(with: .opacity)
    return .asymmetric(insertion: move, removal: move.animation(.easeInOut(duration: 0.18)))
  }
  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      RecentLayer(m: m).padding(.trailing, DockLayout.cornerInset).opacity(m.smartDrop == nil ? 1 : 0)
      if let items = m.overview, m.smartDrop == nil {
        TrayOverview(m: m, items: items)
          .transition(m.reduced ? .opacity : .scale(scale: 0.93, anchor: .bottomTrailing)
            .combined(with: .offset(y: 6)).combined(with: .opacity))
          .padding(.trailing, DockLayout.cornerInset)
          .padding(.bottom, size.height - items.frame.maxY)
      }
      if m.mode == 2 {
        Gallery(m: m)
          .padding(.trailing, size.width - m.inboxFrame.maxX)
          .padding(.bottom, DockLayout.bottom).transition(entrance)
      }
      if let message = m.notice {
        Text(message).font(.system(size: 13, weight: .medium)).padding(12).background(
          .regularMaterial, in: Capsule()
        ).padding(.bottom, m.mode == 2 ? m.panelHeight + 35 : 305)
          .padding(.trailing, DockLayout.cornerInset).allowsHitTesting(false)
      }
      if let bar = m.stackBar {
        SelectionBar(m: m)
          .padding(.leading, 16).padding(.trailing, 6)
          .frame(width: bar.width, height: bar.height)
          .background(.white.opacity(0.30), in: Capsule())
          .glassEffect(.regular, in: Capsule())
          .environment(\.colorScheme, m.theme.dark ? .dark : .light)
          .padding(.trailing, size.width - bar.maxX)
          .padding(.bottom, size.height - bar.maxY)
          .transition(.opacity)
      }
      DockControl(m: m)
      if let drop = m.smartDrop {
        DropTargets(drop: drop, theme: m.theme)
          .padding(.trailing, size.width - drop.frame.maxX)
          .padding(.bottom, size.height - drop.frame.maxY)
          .transition(m.reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.88, anchor: .bottomTrailing)))
      }
    }.frame(
      width: size.width, height: m.canvasHeight, alignment: .bottomTrailing
    )
    .allowsHitTesting(m.popup == nil)
    .accessibilityHidden(m.popup != nil)
    .overlay(alignment: .bottomLeading) {
      if let popup = m.popup {
        PopupRows(popup: popup, theme: m.theme)
          .transition(m.reduced ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
          .offset(x: popup.frame.minX, y: popup.frame.maxY - size.height)
      }
    }
    .environment(\.colorScheme, .light)
  }
}
