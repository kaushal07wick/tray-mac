import SwiftUI

// Freeze one drag target while the pointer travels from the handle to the preview.
struct Overview {
  enum Item { case image(Shot), file(URL) }
  let item: Item
  let dock: CGRect
  let frame: CGRect
  var radius: CGFloat {
    switch item {
    case .image: 10
    case .file: 19
    }
  }

  @MainActor init?(model: Model, recent: RecentFiles) {
    dock = model.closedFrame
    let batch = model.groups.first
    let bounds: CGSize
    // A capture can also reach Files a moment later. Prefer the archived image in that case.
    if let file = recent.latest, (batch?.receivedAt ?? .distantPast) < file.added,
       batch?.shots.contains(where: { $0.file.url == file.url }) != true {
      item = .file(file.url)
      bounds = model.fileFrame.size
    } else if let shot = batch?.shots.first {
      item = .image(shot)
      bounds = model.previewRect(shot).size
    } else { return nil }
    frame = CGRect(x: DockLayout.previewRight - bounds.width, y: dock.minY - 8 - bounds.height,
                   width: bounds.width, height: bounds.height)
  }

  // Allow a slow crossing of the gap without taking clicks away from the desktop.
  func keepsOpen(_ p: CGPoint) -> Bool {
    frame.insetBy(dx: -4, dy: -4).contains(p) ||
      CGRect(x: dock.minX, y: frame.maxY - 12, width: dock.width, height: 32).contains(p)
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
      if overDock || overview.keepsOpen(p) {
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
        let items = Overview(model: model, recent: recentFiles)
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

  var body: some View {
    switch items.item {
    case .image(let shot):
      ShotSurface(image: shot.preview, w: items.frame.width, h: items.frame.height,
                  radius: items.radius, active: false, floating: true)
        .overlay {
          Grab(shots: [shot], actions: { m.host?.itemMenu(shot.file.url, shot: shot) },
               showHand: true, drop: { if !$0.isEmpty { m.host?.hideOverview() } }) {
            m.show(shot.phone ? .airDrop : .screenshots)
          }
          .accessibilityLabel(shot.phone ? "Drag latest image or open AirDrop" : "Drag latest image or open Screenshots")
        }
    case .file(let url):
      FloatingFile(url: url, m: m, hover: true) { m.host?.hideOverview() }
    }
  }
}
