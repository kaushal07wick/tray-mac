import SwiftUI

// Anchor the outer tiles to the same edges as a pair of Mac screenshots.
private enum PhoneRow {
  static let width = InboxLayout.rowWidth
  static let stripGap: CGFloat = 8
  static let stripWidth = (width - stripGap * 5) / 6
  static let stripHeight: CGFloat = 107
  static let tileWidth: CGFloat = 82
  static let tileHeight: CGFloat = 179
  static let singleRowHeight: CGFloat = 218
  static let columnGap = (width - 3 * tileWidth) / 2
  static let rowGap: CGFloat = 10
  static let gridHeight = tileHeight * 2 + rowGap
}

// Reuse the same six views while moving between a strip and the first two grid rows.
private struct BatchFaces: View, Animatable {
  @ObservedObject var m: Model
  let batch: Batch
  let toggle: () -> Void
  var progress: CGFloat
  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }
  private func ease(_ fraction: CGFloat) -> CGFloat {
    let t = min(1, max(0, fraction))
    return t * t * (1.5 - 0.5 * t)
  }
  var body: some View {
    // Separate vertically before crossing columns, and reverse that path on collapse.
    let hasSecondRow = batch.shots.count > 3
    let p = hasSecondRow ? ease((progress - 0.27) / 0.73) : progress
    let height = hasSecondRow ? PhoneRow.tileHeight : PhoneRow.singleRowHeight
    let width = hasSecondRow ? PhoneRow.tileWidth : 100
    let h = PhoneRow.stripHeight + (height - PhoneRow.stripHeight) * p
    let w = PhoneRow.stripWidth + (width - PhoneRow.stripWidth) * p
    let growth = (PhoneRow.gridHeight - PhoneRow.stripHeight) * progress
    let nextRow = hasSecondRow ? growth - (h - PhoneRow.stripHeight) : 0
    let compact = p < 0.99 || m.expandedBatchID != batch.id
    ZStack(alignment: .topLeading) {
      ForEach(Array(batch.shots.prefix(6).enumerated()), id: \.element.id) { index, shot in
        let x = PhoneRow.stripWidth / 2 + (PhoneRow.stripWidth + PhoneRow.stripGap) * CGFloat(index)
        let targetX = hasSecondRow
          ? width / 2 + (width + PhoneRow.columnGap) * CGFloat(index % 3)
          : PhoneRow.width / 2 + (CGFloat(index) - CGFloat(batch.shots.count - 1) / 2) * (width + 8)
        let y = index < 3 ? 0 : nextRow
        Thumb(m: m, items: [shot], w: w, h: h, filmstrip: compact)
          .overlay(alignment: .bottom) {
            if index == 5 && batch.shots.count > 6 {
              Text("+\(batch.shots.count - 6)").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white).padding(.horizontal, 5).frame(height: 18)
                .background(.black.opacity(0.64), in: Capsule()).padding(.bottom, 5)
                .opacity(1 - p)
                .overlay {
                  if compact && !m.choosing {
                    Grab(shots: batch.shots, drop: { m.dropped(batch.shots, $0) }, action: toggle)
                      .accessibilityLabel("Show all \(batch.shots.count) screenshots")
                  }
                }
            }
          }
          .position(x: x + (targetX - x) * p, y: h / 2 + y)
      }
    }
  }
}

struct ShotGrip: View {
  @ObservedObject var m: Model
  let shots: [Shot]
  var hint = "Drag the images together or click to select them."
  let action: () -> Void
  private var count: Int { shots.count }
  private var label: String { count == 1 ? "1 screenshot" : "\(count) screenshots" }
  @State private var hoveringTitle = false
  @State private var pressingTitle = false
  private var overTitle: Bool { hoveringTitle || pressingTitle || m.demonstratingDrag }
  var body: some View {
    HStack(spacing: 7) {
      VStack(spacing: 2.5) {
        ForEach(0..<3, id: \.self) { _ in
          HStack(spacing: 2.5) {
            ForEach(0..<2, id: \.self) { _ in
              Circle().fill(m.theme.ink.opacity(0.6)).frame(width: 2.5, height: 2.5)
            }
          }
        }
      }
      ZStack(alignment: .leading) {
        Text(label).opacity(overTitle ? 0 : 1)
        Text(count == 1 ? "Drag image" : "Drag all \(count)").opacity(overTitle ? 1 : 0)
      }.font(.system(size: 14, weight: .semibold)).fixedSize()
    }
    .padding(.horizontal, 8).frame(height: 26)
    .background(.white.opacity(overTitle ? (m.theme.dark ? 0.17 : 0.64) : 0), in: Capsule())
    .overlay {
      Grab(shots: shots, showHand: true, press: { pressingTitle = $0 },
           drop: { m.dropped(shots, $0) }, action: action)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }
    .onHover { inside in withAnimation(m.small) { hoveringTitle = inside } }
    .padding(.leading, -1)
  }
}

struct CopyShots: View {
  @ObservedObject var m: Model
  let shots: [Shot]
  var showLabel = false
  @State private var overCopy = false
  var body: some View {
    let count = shots.count
    let copied = m.confirmed(shots)
    HStack(spacing: 0) {
      Image(systemName: copied ? "checkmark" : "doc.on.doc")
        .font(.system(size: 14, weight: .medium)).frame(width: 15)
      Text(copied ? "Copied" : "Copy all").font(.system(size: 12.5, weight: .medium))
        .fixedSize().frame(width: showLabel ? 52 : 0, alignment: .trailing)
        .clipped().opacity(showLabel ? 1 : 0).accessibilityHidden(true)
    }.padding(.horizontal, 8).frame(height: 26)
      .background(.white.opacity(overCopy ? (m.theme.dark ? 0.17 : 0.64) : 0), in: Capsule())
      .overlay {
        Grab(shots: shots, drop: { m.dropped(shots, $0) }) { m.copy(shots) }
      }.help("Copy \(count) images")
      .accessibilityLabel(copied ? "Copied" : "Copy \(count) images")
      .onHover { inside in withAnimation(m.small) { overCopy = inside } }
  }
}

struct InboxBatch: View {
  @ObservedObject var m: Model
  let batch: Batch
  let showDivider: Bool
  let onToggle: (Bool) -> Void
  @State private var needsScroll = true
  private func toggle() { onToggle(needsScroll) }
  @State private var overArrow = false
  var open: Bool { m.expandedBatchID == batch.id }
  var count: Int { batch.shots.count }

  private var header: some View {
    HStack(spacing: 6) {
      ShotGrip(m: m, shots: batch.shots,
               hint: "Drag the whole batch or click to \(open ? "collapse" : "expand")", action: toggle)
      if !open, let time = batch.receivedAt {
        TimelineView(.periodic(from: time, by: 60)) { tick in
          Text(Self.age(time, at: tick.date))
            .font(.system(size: 12)).foregroundStyle(m.theme.ink.opacity(0.7))
            .lineLimit(1).transition(.opacity)
        }.transition(.opacity)
      }
      Spacer(minLength: 0)
      CopyShots(m: m, shots: batch.shots, showLabel: open && count > 3)
      Button(action: toggle) {
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
          .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 25, height: 25)
          .background(.white.opacity(overArrow ? (m.theme.dark ? 0.17 : 0.64) : 0), in: Circle())
      }.buttonStyle(Tactile())
        .accessibilityLabel(open ? "Collapse batch" : "Expand batch")
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .onHover { inside in withAnimation(m.small) { overArrow = inside } }
        .padding(.trailing, -1)
    }.foregroundStyle(m.theme.ink.opacity(0.92))
      .frame(width: PhoneRow.width, height: 26)
  }

  static func age(_ time: Date, at now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(time) / 60)
    if minutes < 1 { return "Just now" }
    if minutes < 60 { return "\(minutes) min ago" }
    if minutes < 1440 { return "\(minutes / 60) hr ago" }
    return time.formatted(.dateTime.month(.abbreviated).day())
  }

  var body: some View {
    let available = m.galleryHeight - 56 - (m.choosing ? 44 : 0)
    let gap: CGFloat = open && count <= 3 && !showDivider ? 12 : 5
    let expandedHeight = count > 3 ? PhoneRow.gridHeight : PhoneRow.singleRowHeight
    VStack(spacing: 0) {
      header.padding(.bottom, gap)
      // Let the scroll view animate one height change, not a relayout on every frame.
      BatchFaces(m: m, batch: batch, toggle: toggle, progress: open ? 1 : 0)
        .frame(
          width: PhoneRow.width,
          height: open ? expandedHeight : PhoneRow.stripHeight)
      if open && count > 6 {
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.fixed(PhoneRow.tileWidth), spacing: PhoneRow.columnGap), count: 3),
          spacing: PhoneRow.rowGap
        ) {
          ForEach(batch.shots.dropFirst(6)) { shot in
            Thumb(m: m, items: [shot], w: PhoneRow.tileWidth, h: PhoneRow.tileHeight)
          }
        }.frame(width: PhoneRow.width).padding(.top, PhoneRow.rowGap).transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity)
    // Keep the disclosure under the pointer when the expanded group already fits.
    .onGeometryChange(for: Bool.self) { proxy in
      let y = proxy.frame(in: .scrollView(axis: .vertical)).minY
      return y < 0 || y + 26 + gap + expandedHeight > available - 8
    } action: {
      needsScroll = $0
    }
    .overlay(alignment: .bottom) {
      if showDivider {
        Rectangle().fill(m.theme.ink.opacity(0.14)).frame(width: PhoneRow.width, height: 0.5).offset(
          y: 7
        )
        .opacity(open && count >= 4 ? 0 : 1)
      }
    }
  }
}
