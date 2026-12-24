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
      Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: url.path))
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
      Grab(shots: [], fileURL: url, showHand: true, drop: { if !$0.isEmpty { dismiss() } }) {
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
  let m: Model
  @State private var hovered: URL?
  @State private var copied: URL?

  var body: some View {
    Group {
      if files.urls.isEmpty {
        Text("Drop files or folders here").font(.system(size: 14)).foregroundStyle(.secondary)
      } else {
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(files.urls, id: \.self) { url in row(url) }
          }.padding(.horizontal, 10).padding(.bottom, 14)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear { files.add([]) }
    .task(id: copied) {
      guard copied != nil else { return }
      try? await Task.sleep(for: .seconds(1))
      if !Task.isCancelled { copied = nil }
    }
  }

  private func row(_ url: URL) -> some View {
    let name = url.lastPathComponent
    let active = hovered == url
    return HStack(spacing: 2) {
      HStack(spacing: 10) {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
          .resizable().frame(width: 32, height: 32)
        VStack(alignment: .leading, spacing: 2) {
          Text(name).font(.system(size: 13, weight: .medium))
          Text(url.deletingLastPathComponent().lastPathComponent)
            .font(.system(size: 11)).foregroundStyle(m.theme.ink.opacity(0.67))
        }.lineLimit(1).truncationMode(.middle)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .accessibilityHidden(true)
      .overlay {
        Grab(shots: [], fileURL: url, showHand: true) {
          NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        .accessibilityLabel("Reveal \(name) in Finder")
        .accessibilityHint("Drag to copy to another app or folder")
        .help("Show in Finder\n\(url.path)")
      }
      Button {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
          files.add([])
          m.warn("File unavailable")
          return
        }
        m.clipboard.clearContents()
        if m.clipboard.writeObjects([url as NSURL]) { copied = url }
        else { m.warn("Couldn’t copy the file.") }
      } label: {
        Image(systemName: copied == url ? "checkmark" : "square.on.square")
          .foregroundStyle(copied == url ? m.theme.accent : m.theme.ink.opacity(active ? 1 : 0.7))
          .frame(width: 30, height: 30).contentShape(Rectangle())
      }.help("Copy").accessibilityLabel(copied == url ? "Copied \(name)" : "Copy \(name)")
      Button {
        if m.latestFile == url { m.presentFile(nil) }
        files.remove(url)
      } label: {
        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(m.theme.ink.opacity(active ? 0.9 : 0.6))
          .frame(width: 26, height: 30).contentShape(Rectangle())
      }.help("Remove from Tray").accessibilityLabel("Remove \(name) from Tray")
    }
    .foregroundStyle(m.theme.ink).buttonStyle(Tactile())
    .padding(.leading, 9).padding(.trailing, 5).frame(height: 49)
    .background(.white.opacity(active ? (m.theme.dark ? 0.13 : 0.54) : 0), in: .rect(cornerRadius: 12))
    .onHover { inside in
      if inside { hovered = url } else if active { hovered = nil }
    }
  }
}
