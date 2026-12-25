import AppKit
import SwiftUI

// The tutorial owns a separate, hostless model. No history, clipboard or drag
// sessions are connected to the illustrations.
@MainActor final class WelcomeTour: ObservableObject {
  enum Phase: Int, Comparable {
    case intro, checking, blocked, ready, fading, flight, landed, batch, copy, copied, tuck
    case mac, handle, open, grab, lift, drag, drop, fold, settings, menu, glacier, timing, done
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
  }
  @Published private(set) var phase: Phase = .intro
  @Published var unavailable = Set<URL>()
  var playing: Bool { phase >= .ready }
  let samples = Model()
  let folders: Folders
  var cardHeight: CGFloat { folders.shared ? 354 : 398 }
  let delay: PreviewDelay
  let theme: TrayTheme
  let phones: [Incoming]
  let mac: Incoming?
  private var task: Task<Void, Never>?
  private var skipMonitor: Any?
  init(folders: Folders, theme: TrayTheme, delay: PreviewDelay, resources: URL?) {
    self.theme = theme
    self.delay = delay
    self.folders = folders
    func sample(_ name: String) -> Incoming? {
      guard let url = resources?.appendingPathComponent("Tour/\(name).jpg"),
        let file = Original(url), let image = file.thumbnail(limit: 660)
      else { return nil }
      return Incoming(file: file, image: image)
    }
    phones = ["p3", "p4", "p5"].compactMap(sample)
    mac = sample("bridge")
    samples.theme = theme
  }
  func check() {
    unavailable.removeAll()
    phase = .checking
  }
  func denied(_ urls: Set<URL>) {
    unavailable = urls
    phase = .blocked
  }
  // Consume clicks on illustrated controls so an AppKit drag view inside
  // the sample tray cannot ever start a file transfer. Other windows are untouched.
  func allowSkipping(in window: NSWindow, skip: @escaping () -> Void) {
    skipMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) {
      [weak window] event in
      guard let window, event.window === window,
        event.type == .leftMouseDown || event.keyCode == 53
      else { return event }
      skip()
      return nil
    }
  }
  func cancel() {
    if let skipMonitor {
      NSEvent.removeMonitor(skipMonitor)
      self.skipMonitor = nil
    }
    task?.cancel()
    task = nil
  }
  // Holds are separate from transition durations. Folder prompts never consume
  // playback time. Keep the longer reading beats before Copy, drag and settings.
  static let cues: [(Phase, Int)] = [
    (.ready, 525), (.fading, 170), (.flight, 575), (.landed, 210),
    (.batch, 1090), (.copy, 675), (.copied, 520), (.tuck, 455),
    (.mac, 560), (.handle, 755),
    (.open, 1460), (.grab, 760), (.lift, 145), (.drag, 865), (.drop, 1140),
    (.fold, 375), (.settings, 1060), (.menu, 475), (.glacier, 1625), (.timing, 2000),
    (.done, 180),
  ]
  func play(replay: Bool, completion: @escaping () -> Void) {
    guard let mac, phones.count == 3 else {
      completion()
      return
    }
    cancel()
    phase = replay ? .landed : .ready
    task = Task { @MainActor [weak self] in
      for (cue, hold) in Self.cues {
        guard !Task.isCancelled, let self else { return }
        if replay && cue < .landed { continue }
        let m = self.samples
        let motion: Animation? = m.reduced ? nil : .easeOut(duration: 0.18)
        withAnimation(motion) { self.phase = cue }
        switch cue {
        case .batch:
          m.receive(self.phones, phone: true)
          m.hot = m.latestID
        case .copied:
          withAnimation(motion) { m.copiedIDs = m.all.map(\.id) }
        case .tuck:
          if let id = m.latestID { m.tuckAway(id) }
        case .mac:
          m.copiedIDs = []
          m.receive([mac], phone: false)
        case .open:
          m.show()
        case .grab:
          withAnimation(motion) { m.demonstratingDrag = true }
        case .drop:
          withAnimation(motion) { m.demonstratingDrag = false }
        case .fold:
          m.latestID = nil
          m.fold()
        case .glacier: m.theme = .glacier
        case .done: m.theme = self.theme
        default: break
        }
        do { try await Task.sleep(for: .milliseconds(hold)) } catch { return }
      }
      if !Task.isCancelled { completion() }
    }
  }
}

extension Controller {
  static let didSetUp = "completedTraySetup"
  // Before the welcome screen existed, every successful startup recorded a PID.
  var needsSetup: Bool {
    if let welcome, !welcome.playing { return true }
    if let completed = preferences.object(forKey: Self.didSetUp) as? Bool { return !completed }
    return preferences.object(forKey: "watcherPID") == nil
      && preferences.data(forKey: History.key) == nil
  }
  @objc func presentWelcome() { presentWelcome(replay: false) }
  @objc func replayWelcome() { presentWelcome(replay: true) }
  private func presentWelcome(replay: Bool) {
    guard !GrabView.dragging, model.update == nil else { return }
    if welcome != nil { tray.makeKeyAndOrderFront(nil); return }
    let tour = WelcomeTour(
      folders: folders, theme: model.theme, delay: delay, resources: Bundle.main.resourceURL)
    tour.samples.shape = model.shape
    model.welcome = tour
    showPage()
    if replay { playWelcome(replay: true) }
  }
  func showPage() {
    guard let panel = tray as? TrayPanel else { return }
    if model.popup != nil || model.mode == 2 || model.unfolded { model.fold(collapseStack: true) }
    panel.acceptsKeys = true
    panel.ignoresMouseEvents = false
    placePage()
    panel.makeKeyAndOrderFront(nil)
  }
  func placePage() {
    let area = screen.visibleFrame
    let page = model.update != nil ? CGSize(width: 360, height: 286)
      : CGSize(width: size.width, height: welcome?.playing == true ? min(size.height, area.height) : 450)
    welcome?.samples.room = page.height
    let x = min(area.maxX - page.width, max(area.minX, tray.frame.maxX - page.width))
    let y = min(area.maxY - page.height, max(area.minY, tray.frame.minY))
    tray.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: page), display: true)
  }
  func closePage() {
    guard tray != nil else { return }
    if showingPage { showPage(); return }
    stopDismissalMonitoring()
    if !started || trayHidden { tray.orderOut(nil) }
    adjust()
  }
  func setUpFolders() {
    guard let welcome, welcome.phase == .intro || welcome.phase == .blocked else { return }
    preferences.set(false, forKey: Self.didSetUp)
    welcome.check()
    beginWatching()
  }
  func foldersChecked() {
    guard let welcome, welcome.phase == .checking else { return }
    if !blocked.isEmpty {
      welcome.denied(blocked)
    } else if model.latestID != nil {
      finishWelcome()
    } else {
      playWelcome(replay: false)
    }
  }
  func playWelcome(replay: Bool) {
    guard let tour = welcome, !tour.playing else { return }
    preferences.set(true, forKey: Self.didSetUp)
    tour.play(replay: replay) { [weak self, weak tour] in
      guard let self, let tour, self.welcome === tour else { return }
      self.finishWelcome(completed: tour.phase == .done)
    }
    guard welcome === tour else { return }
    tour.allowSkipping(in: tray) { [weak self] in self?.finishWelcome() }
    showPage()
    item.menu = trayMenu()
  }
  func finishWelcome(completed: Bool = false) {
    guard let tour = welcome else { return }
    tour.cancel()
    if tour.phase == .blocked && blocked.isSuperset(of: tour.folders.locations) {
      generation += 1
      intake?.stop()
      intake = nil
      started = false
    }
    if started { preferences.set(true, forKey: Self.didSetUp) }
    model.welcome = nil
    closePage()
    if !menuOpen { item.menu = trayMenu() }
    guard started else {
      item.button?.toolTip = "Tray · Set Up Tray…"
      return
    }
    if !blocked.isEmpty {
      model.warn("Check folder access in Privacy & Security")
    } else if completed && !trayHidden && model.floating == nil {
      model.warn("You’re all set. Try ⌘⇧4 or AirDrop an image.")
    }
  }
}
