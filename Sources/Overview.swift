import SwiftUI

// Freeze the contents while the pointer travels from the handle to a drag target.
struct Overview {
  let dock: CGRect
  let screenshot: Shot?
  let airDrop: Batch?
  let files: [URL]
  var frame: CGRect {
    let side = airDrop != nil || !files.isEmpty
    let width: CGFloat = screenshot == nil ? 154 : side ? 396 : 218
    return CGRect(x: DockLayout.previewRight - width, y: dock.minY - 190, width: width, height: 174)
  }
  init?(groups: [Batch], recent: [URL], dock: CGRect) {
    self.dock = dock
    screenshot = groups.first(where: { !$0.phone })?.shots.first
    airDrop = groups.first(where: { $0.phone })
    files = airDrop == nil ? Array(recent.lazy.filter { !Folders.isImage($0) }.prefix(3)) : []
    if screenshot == nil && airDrop == nil && files.isEmpty { return nil }
  }
}

extension Controller {
  func trackOverview(at p: CGPoint, now: CFTimeInterval = CACurrentMediaTime()) {
    guard model.mode == 0, model.pending == nil, model.latestFile == nil,
      !menuOpen, !model.acceptingDrop, preview == nil else {
      overviewDeadline = nil
      if model.overview != nil { model.overview = nil }
      return
    }
    let overDock = model.overDock(p)
    if let overview = model.overview {
      if overDock || overview.frame.insetBy(dx: -6, dy: -5).contains(p) {
        overviewDeadline = nil
      } else if let end = overviewDeadline {
        if now >= end { hideOverview() }
      } else {
        overviewDeadline = now + 0.18
      }
    } else if !overDock {
      overviewDeadline = nil
    } else if let start = overviewDeadline {
      if now >= start {
        let items = Overview(groups: model.groups, recent: recentFiles.urls, dock: model.closedFrame)
        overviewDeadline = items == nil ? .infinity : nil
        withAnimation(model.flow) { model.overview = items }
      }
    } else {
      overviewDeadline = now + 0.25
    }
  }
  func hideOverview() {
    overviewDeadline = nil
    withAnimation(model.small) { model.overview = nil }
  }
}

struct TrayOverview: View {
  @ObservedObject var m: Model
  let items: Overview
  @State private var overFan = false
  @State private var highlightedFile: URL?

  private func heading(_ title: String, _ symbol: String, _ tab: InboxTab) -> some View {
    Button { m.show(tab) } label: {
      Label(title, systemImage: symbol).font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.9), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.6), radius: 7, y: 1)
        .frame(height: 26)
    }.buttonStyle(.plain)
  }
  private func finish(_ op: NSDragOperation) {
    if !op.isEmpty { m.host?.hideOverview() }
  }
  private func photo(_ shot: Shot, width: CGFloat, height: CGFloat, fill: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: fill ? 7 : 10, style: .continuous)
    return Image(nsImage: shot.preview).resizable().interpolation(.high)
      .aspectRatio(contentMode: fill ? .fill : .fit)
      .frame(width: fill ? width : nil, height: fill ? height : nil)
      .clipShape(shape)
      .overlay(shape.strokeBorder(.white.opacity(0.7), lineWidth: 0.9))
      .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
      .frame(width: width, height: height).accessibilityHidden(true)
  }
  private func fanOffset(_ index: Int) -> CGFloat {
    index == 0 ? 0 : index == 1 ? 1 : -1
  }
  var body: some View {
    HStack(spacing: 24) {
      if let shot = items.screenshot {
        VStack(spacing: 12) {
          heading("Screenshots", "laptopcomputer", .screenshots)
          photo(shot, width: 218, height: 136)
            .overlay {
              Grab(shots: [shot], showHand: true, drop: finish) { m.show(.screenshots) }
                .accessibilityLabel("Drag latest screenshot or open Screenshots")
            }
        }
      }
      if let batch = items.airDrop {
        VStack(spacing: 12) {
          heading("AirDrop", "airplayaudio", .airDrop)
          ZStack {
            ForEach(Array(batch.shots.prefix(3).enumerated()), id: \.element.id) { index, shot in
              let side = fanOffset(index)
              photo(shot, width: 60, height: 130, fill: true)
                .rotationEffect(.degrees(side * (overFan ? 9 : 5)))
                .offset(x: side * (overFan ? 49 : 43), y: index == 0 ? -3 : 3)
                .zIndex(Double(-index))
            }
          }.frame(width: 154, height: 136)
            .overlay {
              Grab(shots: batch.shots, showHand: true, drop: finish) { m.show(.airDrop) }
                .accessibilityLabel("Drag \(batch.shots.count) AirDrop images or open AirDrop")
            }
        }.onHover { value in withAnimation(m.small) { overFan = value && !m.reduced } }
      } else if let first = items.files.first {
        VStack(spacing: 12) {
          heading("Files", "folder", .files)
          VStack(spacing: 8) {
            ZStack {
              ForEach(Array(items.files.enumerated()), id: \.element) { index, url in
                let side = fanOffset(index)
                let active = highlightedFile == url
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                  .resizable().interpolation(.high).frame(width: 78, height: 78)
                  .shadow(color: .black.opacity(0.38), radius: 4, y: 3)
                  .rotationEffect(.degrees(side * 10))
                  .offset(y: active && !m.reduced ? -6 : index == 0 ? 0 : 5)
                  .overlay {
                    Grab(shots: [], fileURL: url, showHand: true, drop: finish) { m.show(.files) }
                      .accessibilityLabel("Drag \(url.lastPathComponent) or open Files")
                  }
                  .onHover { inside in
                    withAnimation(m.small) {
                      if inside { highlightedFile = url } else if active { highlightedFile = nil }
                    }
                  }
                  .offset(x: side * 39)
                  .zIndex(active ? 1 : Double(-index))
              }
            }
            Text((highlightedFile ?? first).lastPathComponent)
              .font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
              .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 24)
              .background(.black.opacity(0.65), in: Capsule()).allowsHitTesting(false)
          }.frame(width: 154, height: 136)
        }
      }
    }.frame(width: items.frame.width, height: items.frame.height)
  }
}
