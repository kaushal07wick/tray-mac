import AppKit
import Carbon
import SwiftUI

enum TrayTool: String, CaseIterable {
  case search = "Search", pinned = "Pinned", collection = "Collection", clipboard = "Clipboard"
  var icon: String {
    switch self {
    case .search: "magnifyingglass"
    case .pinned: "pin"
    case .collection: "square.stack.3d.up"
    case .clipboard: "doc.on.clipboard"
    }
  }
}

extension Controller {
  func openTool(_ tool: TrayTool?) {
    guard !model.privateMode else { return }
    model.work = nil
    model.fileSelection = nil
    if trayHidden { toggleTrayVisibility() }
    if model.mode != 2 { model.show() }
    model.imageSession = nil
    model.cancelSelection()
    model.hot = nil
    model.tool = tool
    tray?.makeKeyAndOrderFront(nil)
  }

  func itemMenu(_ url: URL, shot: Shot? = nil) -> NSMenu {
    let menu = NSMenu()
    menu.delegate = self
    let pinned = shot.map { model.pinned.contains($0.stored.url) } ?? recentFiles.pinned.contains(url)
    addAction(menu, pinned ? "Unpin" : "Pin", pinned ? "pin.slash" : "pin") { c in
      if let shot { c.model.togglePin(shot) }
      else {
        if !c.recentFiles.urls.contains(url), c.recentFiles.add([url]) == nil {
          c.model.warn("File unavailable")
          return
        }
        c.recentFiles.togglePin(url)
      }
    }
    let target = shot?.stored.url ?? url
    let collected = model.collection.contains(target)
    addAction(menu, collected ? "Remove from Collection" : "Add to Collection", "square.stack.3d.up") { c in
      if collected { c.model.removeCollected([target]) }
      else { c.model.collect([target]) }
    }
    if shot != nil || (Folders.isImage(url) && !url.hasDirectoryPath) {
      menu.addItem(.separator())
      addAction(menu, "Quick Markup…", "pencil.tip") { $0.editImage(shot?.file.url ?? url) }
      addAction(menu, "Compress or Convert…", "photo") { $0.editImage(shot?.file.url ?? url, export: true) }
    }
    if FileIcon(url) == .video {
      addAction(menu, "Video Tools", "film") { $0.openWork(.video(url)) }
    }
    if url.hasDirectoryPath {
      addAction(menu, options.favorites.contains(url) ? "Remove Destination" : "Favorite Folder", "folder.badge.plus") { $0.favoriteFolder(url) }
    }
    addAction(menu, "More Actions", "command") { c in
      let batch = c.actionItems
      c.openWork(.commands(batch.contains(url) ? batch : [url]))
    }
    return menu
  }

  private func addAction(_ menu: NSMenu, _ title: String, _ symbol: String,
                         perform: @escaping (Controller) -> Void) {
    let choice = menu.addItem(withTitle: title, action: #selector(runAction(_:)), keyEquivalent: "")
    choice.target = self
    choice.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    choice.representedObject = perform
  }
  @objc private func runAction(_ sender: NSMenuItem) {
    (sender.representedObject as? (Controller) -> Void)?(self)
  }

  func toolsMenu() -> NSMenu {
    let menu = NSMenu(title: "Tools")
    menu.delegate = self
    addAction(menu, "Commands", "command") { $0.openWork(.commands($0.actionItems)) }
    addAction(menu, "Customize Tray", "slider.horizontal.3") { $0.openWork(.settings) }
    menu.addItem(.separator())
    for tool in TrayTool.allCases {
      addAction(menu, tool.rawValue, tool.icon) { $0.openTool(tool) }
    }
    menu.addItem(.separator())
    addAction(menu, "Undo Removal", "arrow.uturn.backward") { c in
      if c.model.mode != 2 { c.inbox() }
      c.model.undoRemoval()
    }
    menu.autoenablesItems = false
    return menu
  }

  func preferencesMenu() -> NSMenu {
    let menu = NSMenu(title: "Shortcuts & Feedback")
    for (label, key) in [("Open at Cursor  ⌃⌥Space", "cursorShortcut"), ("Arrival Sound", "arrivalSound"),
                         ("Haptic Feedback on Drop", "dropHaptic")] {
      let item = menu.addItem(withTitle: label, action: #selector(toggleOption(_:)), keyEquivalent: "")
      item.representedObject = key
      item.target = self
      item.state = preferences.bool(forKey: key) ? .on : .off
    }
    return menu
  }

  @objc private func toggleOption(_ item: NSMenuItem) {
    guard let key = item.representedObject as? String else { return }
    let enable = !preferences.bool(forKey: key)
    if key == "cursorShortcut", !setCursorShortcut(enable) { return }
    preferences.set(enable, forKey: key)
    item.state = enable ? .on : .off
  }

  func arrivalFeedback() {
    if !trayHidden && !model.privateMode { model.arrivalPulse &+= 1 }
    if preferences.bool(forKey: "arrivalSound") { NSSound(named: "Pop")?.play() }
  }

  // Register just this key combination. No global keyboard monitoring or accessibility access.
  @discardableResult func setCursorShortcut(_ enabled: Bool) -> Bool {
    if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
    if let hotKeyHandler { RemoveEventHandler(hotKeyHandler); self.hotKeyHandler = nil }
    guard enabled else { return true }
    let identifier = EventHotKeyID(signature: 0x54524159, id: 1)
    var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let target = GetApplicationEventTarget()
    let status = InstallEventHandler(target, { _, event, pointer in
      var key = EventHotKeyID()
      guard let pointer, GetEventParameter(event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
        key.signature == 0x54524159 && key.id == 1 else { return OSStatus(eventNotHandledErr) }
      MainActor.assumeIsolated {
        Unmanaged<Controller>.fromOpaque(pointer).takeUnretainedValue().openAtCursor()
      }
      return noErr
    }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandler)
    if status == noErr, RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey),
        identifier, target, 0, &hotKey) == noErr { return true }
    setCursorShortcut(false)
    preferences.set(false, forKey: "cursorShortcut")
    model.warn("⌃⌥Space is unavailable. Check Keyboard Shortcuts.")
    return false
  }
}

struct TrayToolsView: View {
  @ObservedObject var m: Model
  @ObservedObject var files: RecentFiles
  let host: Controller
  let tool: TrayTool
  @State private var copied = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Button { host.openTool(nil) } label: {
          Image(systemName: "chevron.left").frame(width: 27, height: 28)
        }.help("Back to Inbox").accessibilityLabel("Back to Inbox")
        Text(tool.rawValue).font(.system(size: 15, weight: .semibold))
        Spacer()
        if tool == .collection && !m.collection.isEmpty {
          Button("Clear") { m.removeCollected(m.collection) }
            .font(.system(size: 12)).foregroundStyle(m.theme.accent)
        }
        MoreButton(m: m)
      }.buttonStyle(Tactile()).padding(.horizontal, 12).frame(height: 48)
      switch tool {
      case .search: TraySearch(m: m, files: files)
      case .clipboard: ClipboardView(history: host.clipboardHistory, m: m)
      case .pinned: library
      case .collection:
        CollectionPicker(m: m)
        library
      }
    }
    .foregroundStyle(m.theme.ink)
    .frame(width: 360, height: m.galleryHeight, alignment: .top)
  }

  private var library: some View {
    let shots = m.all
    let pinning = tool == .pinned
    let pins = shots.filter { m.pinned.contains($0.stored.url) }.map { $0.stored.url }
    let urls = pinning ? pins + files.urls.filter(files.pinned.contains) : m.collection
    return VStack(spacing: 6) {
      if urls.isEmpty {
        Image(systemName: tool.icon).font(.system(size: 28)).foregroundStyle(m.theme.accent)
        Text(pinning ? "Right-click a screenshot, file or folder and choose Pin."
                     : "Drop files and images here, or Option-drop them onto Tray. Drag them out together.")
          .multilineTextAlignment(.center).font(.system(size: 13)).lineSpacing(2)
          .padding(.horizontal, 32)
      } else {
        if !pinning {
          Label(copied ? "Copied \(urls.count)" : "Drag all \(urls.count)",
                systemImage: copied ? "checkmark" : "square.stack.3d.up")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(m.theme.ink)
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(m.theme.accent.opacity(0.19), in: .rect(cornerRadius: 12))
            .overlay {
              Grab(shots: [], files: urls, showHand: true) {
                guard urls.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) })
                else { m.warn("Remove unavailable files first."); return }
                m.clipboard.clearContents()
                if m.clipboard.writeObjects(urls as [NSURL]) { copied = true }
                else { m.warn("Couldn’t copy this collection.") }
              }.accessibilityLabel("Drag collection or click to copy")
            }.padding(.horizontal, 15)
            .task(id: copied) {
              if copied {
                try? await Task.sleep(for: .seconds(1))
                copied = false
              }
            }
        }
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(urls, id: \.self) { url in
              LibraryRow(m: m, url: url, shot: shots.first { $0.stored.url == url }, files: files)
            }
          }.padding(.horizontal, 10).padding(.bottom, 14)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .onAppear { if pinning { files.add([]) } }
  }
}

struct MoreButton: View {
  @ObservedObject var m: Model
  var body: some View {
    Button {
      if let host = m.host { host.showPopup(host.toolsMenu(), at: NSEvent.mouseLocation) }
    } label: {
      Image(systemName: "ellipsis.circle").font(.system(size: 15, weight: .medium))
        .foregroundStyle(m.theme.ink.opacity(0.85)).frame(width: 24, height: 28)
        .contentShape(Rectangle())
    }.buttonStyle(Tactile()).help("Commands (⌘K), settings and tools")
      .accessibilityLabel("More tools")
  }
}
