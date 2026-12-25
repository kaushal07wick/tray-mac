import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct FloatingFile: View {
  let url: URL
  @ObservedObject var m: Model
  var hover = false
  let dismiss: () -> Void
  @Environment(\.displayScale) private var scale
  @State private var thumbnail: NSImage?

  var body: some View {
    VStack(spacing: 5) {
      Image(nsImage: thumbnail ?? FileIcon.image(for: url))
        .resizable().scaledToFit().clipShape(.rect(cornerRadius: 8))
        .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
        .frame(width: 166, height: 78)
      Text(url.lastPathComponent).font(.system(size: 12, weight: .medium))
        .foregroundStyle(m.theme.ink).lineLimit(1).truncationMode(.middle).frame(width: 158)
    }
    .frame(width: 188, height: 116)
    .background { ThemePanel(theme: m.theme, compact: hover) }
    .accessibilityHidden(true)
    .overlay {
      Grab(shots: [], fileURL: url, actions: { m.host?.itemMenu(url) }, showHand: true, drop: { if !$0.isEmpty { dismiss() } }) {
        if hover { m.show(.files) } else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
      }
      .accessibilityLabel(hover ? "Open Files for \(url.lastPathComponent)" : "Reveal \(url.lastPathComponent) in Finder")
      .accessibilityHint("Drag to copy to another app or folder")
    }
    .overlay(alignment: .topLeading) {
      if !hover { SymbolButton(icon: "xmark", label: "Dismiss file preview", act: dismiss).padding(7) }
    }
    .environment(\.colorScheme, m.theme.dark ? .dark : .light)
    .task(id: url) {
      thumbnail = nil
      guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
        type.conforms(to: .movie) || type.conforms(to: .image) else { return }
      let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 166, height: 78),
                                                scale: scale, representationTypes: .thumbnail)
      let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
      if !Task.isCancelled { thumbnail = result?.nsImage }
    }
  }
}

struct RecentList: View {
  @ObservedObject var files: RecentFiles
  @ObservedObject var m: Model

  var body: some View {
    VStack(spacing: 0) {
      if files.urls.isEmpty {
        TrayEmptyState(m: m, icon: "folder.badge.plus", title: "Ready for files",
                       detail: "Drop a file or folder to keep it close.")
      } else {
        if let selected = m.fileSelection {
          HStack {
            Text(selected.isEmpty ? "Choose files in order" : "\(selected.count) selected")
            Spacer()
            Button("Batch") { m.host?.openWork(.batch(selected)) }.disabled(selected.isEmpty)
            Button("Actions") { m.host?.openWork(.commands(selected)) }.disabled(selected.isEmpty)
          }.font(.system(size: 13, weight: .semibold)).foregroundStyle(m.theme.accent)
            .buttonStyle(Tactile()).padding(.horizontal, 20).frame(height: 34)
        }
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(files.urls, id: \.self) { url in
              LibraryRow(m: m, url: url, shot: nil, files: files)
            }
          }.padding(.horizontal, 10).padding(.bottom, 14)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear { files.add([]) }
  }
}

struct LibraryRow: View {
  @ObservedObject var m: Model
  let url: URL
  let shot: Shot?
  var files: RecentFiles? = nil
  @State private var active = false
  @State private var copied = false
  private var name: String { m.suggestedNames[shot?.stored.url ?? url] ?? url.lastPathComponent }
  private var selecting: Bool { m.fileSelection != nil && m.tool == nil && m.work == nil && m.filter == .files }
  private var selected: Bool { selecting && m.fileSelection?.contains(url) == true }
  private var pinned: Bool {
    shot.map { m.pinned.contains($0.stored.url) } ?? (files?.pinned.contains(url) == true)
  }
  private var subtitle: String {
    if shot != nil { return shot?.phone == true ? "AirDrop" : "Screenshots" }
    return url.deletingLastPathComponent().lastPathComponent
  }

  var body: some View {
    HStack(spacing: 2) {
      HStack(spacing: 10) {
        if selecting {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle").foregroundStyle(m.theme.accent)
        }
        Image(nsImage: shot?.preview ?? FileIcon.image(for: url))
          .resizable().scaledToFit().clipShape(.rect(cornerRadius: 4)).frame(width: 32, height: 32)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: name).font(.system(size: 13, weight: .medium))
          Text(verbatim: subtitle).font(.system(size: 11)).foregroundStyle(m.theme.ink.opacity(0.67))
        }.lineLimit(1).truncationMode(.middle)
        if pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(m.theme.accent) }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .accessibilityHidden(true)
      .overlay {
        Grab(shots: shot.map { [$0] } ?? [], fileURL: shot == nil && !selected ? url : nil,
             files: selected ? m.fileSelection ?? [] : [],
             actions: { m.host?.itemMenu(url, shot: shot) }, showHand: true) {
          if selecting {
            if selected { m.fileSelection?.removeAll { $0 == url } } else { m.fileSelection?.append(url) }
          } else if let shot { m.host?.show(shot) }
          else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        .accessibilityLabel(selecting ? "Select \(name)" : shot == nil ? "Reveal \(name) in Finder" : "Preview \(name)")
        .accessibilityHint("Drag to copy. Right-click for more actions.")
        .help(selecting ? "Select file" : shot == nil ? "Space to preview · Show in Finder\n\(url.path)" : "Preview image")
      }
      Button {
        if let shot { m.copy([shot]); return }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
          files?.add([])
          m.warn("File unavailable")
          return
        }
        m.clipboard.clearContents()
        if m.clipboard.writeObjects([url as NSURL]) { copied = true }
        else { m.warn("Couldn’t copy the file.") }
      } label: {
        let done = copied || (shot.map { m.confirmed([$0]) } ?? false)
        Image(systemName: done ? "checkmark" : "square.on.square")
          .foregroundStyle(done ? m.theme.accent : m.theme.ink.opacity(active ? 1 : 0.7))
          .frame(width: 30, height: 30).contentShape(Rectangle())
      }.help("Copy").accessibilityLabel("Copy \(name)")
      if let files {
        let label = m.tool == .pinned ? "Unpin" : m.tool == .collection ? "Remove from collection" : "Remove from Tray"
        Button {
          if m.tool == .pinned {
            if let shot { m.togglePin(shot) } else { files.togglePin(url) }
          } else if m.tool == .collection {
            m.removeCollected([url])
          } else { m.removeFile(url, from: files) }
        } label: {
          Image(systemName: m.tool == .pinned ? "pin.slash" : "xmark")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(m.theme.ink.opacity(active ? 0.9 : 0.6))
            .frame(width: 26, height: 30).contentShape(Rectangle())
        }.help(label).accessibilityLabel("\(label) \(name)")
      }
    }
    .foregroundStyle(m.theme.ink).buttonStyle(Tactile())
    .padding(.leading, 9).padding(.trailing, 5).frame(height: 49)
    .background(.white.opacity(active ? (m.theme.dark ? 0.13 : 0.54) : 0), in: .rect(cornerRadius: 12))
    .onHover { inside in
      active = inside
      if inside { m.focusedFile = url }
      else if m.focusedFile == url { m.focusedFile = nil }
    }
    .task(id: copied) {
      guard copied else { return }
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { copied = false }
    }
  }
}
