import SwiftUI
import UniformTypeIdentifiers

enum FileIcon: CaseIterable {
  case photo, video, audio, archive, pdf, document, sheet, slides, code, data
  case design, font, disk, installer, model, book, other

  // Keep Finder’s artwork for directories, including apps and folders with a file suffix.
  init?(_ url: URL) {
    guard !url.hasDirectoryPath, (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
    else { return nil }
    let ext = url.pathExtension.lowercased()
    switch ext {
    case "pdf": self = .pdf
    case "zip", "rar", "7z", "tar", "gz", "bz2", "tgz", "xz", "zst": self = .archive
    case "dmg", "iso", "img": self = .disk
    case "pkg", "mpkg", "exe", "msi": self = .installer
    case "numbers", "xls", "xlsx", "xlsm", "csv", "tsv", "ods": self = .sheet
    case "key", "ppt", "pptx", "odp": self = .slides
    case "pages", "doc", "docx", "odt", "md", "rtf": self = .document
    case "json", "xml", "yml", "yaml", "db", "sqlite", "sql", "plist": self = .data
    case "ai", "psd", "sketch", "fig", "svg", "eps", "procreate": self = .design
    case "stl", "obj", "glb", "gltf", "usdz", "blend", "step": self = .model
    case "epub", "mobi", "azw3": self = .book
    case "mkv", "webm", "avi": self = .video
    case "flac", "opus", "ogg": self = .audio
    case "js", "jsx", "ts", "tsx", "html", "css", "go", "rs", "sh", "py": self = .code
    default:
      let type = UTType(filenameExtension: ext) ?? .data
      if type.conforms(to: .image) { self = .photo }
      else if type.conforms(to: .movie) { self = .video }
      else if type.conforms(to: .audio) { self = .audio }
      else if type.conforms(to: .archive) { self = .archive }
      else if type.conforms(to: .font) { self = .font }
      else if type.conforms(to: .sourceCode) { self = .code }
      else if type.conforms(to: .text) { self = .document }
      else { self = .other }
    }
  }

  // The same Retina artwork serves rows, floating previews and AppKit drag sessions.
  @MainActor private static var cache = [Self: NSImage]()
  @MainActor static func image(for url: URL) -> NSImage {
    guard let kind = Self(url) else { return NSWorkspace.shared.icon(forFile: url.path) }
    if let image = cache[kind] { return image }
    let renderer = ImageRenderer(content: kind.artwork.frame(width: 80, height: 80))
    renderer.scale = 2
    guard let image = renderer.nsImage else { return NSWorkspace.shared.icon(forFile: url.path) }
    cache[kind] = image
    return image
  }

  @ViewBuilder private var artwork: some View {
    switch self {
    case .photo: landscape
    case .video: film
    case .archive: zipper
    case .pdf: page(0xff8678, 0xd51d3a, "PDF")
    case .audio: page(0xff89b0, 0xc02066, "waveform")
    case .document: page(0x6ac7ff, 0x1952ce, "text.alignleft")
    case .sheet: page(0x61df9f, 0x048158, "tablecells")
    case .slides: page(0xffbe62, 0xf0601a, "chart.pie.fill")
    case .code: page(0x607a9c, 0x17283f, "chevron.left.forwardslash.chevron.right")
    case .data: page(0x60d1d9, 0x076882, "cylinder.split.1x2.fill")
    case .design: page(0xe490fb, 0x7736cb, "paintbrush.pointed.fill")
    case .font: page(0xc795ff, 0x713db6, "textformat")
    case .disk: page(0xa3bed1, 0x415369, "externaldrive.fill")
    case .installer: page(0xefbb80, 0xa05923, "shippingbox.fill")
    case .model: page(0x70cede, 0x3059c6, "cube")
    case .book: page(0xffaa70, 0xba4044, "book.fill")
    case .other: page(0xb3bece, 0x556780, "ellipsis")
    }
  }

  private func page(_ top: Int, _ bottom: Int, _ symbol: String) -> some View {
    let fold = Path { p in
      p.move(to: CGPoint(x: 36, y: 0))
      p.addLine(to: CGPoint(x: 36, y: 13))
      p.addQuadCurve(to: CGPoint(x: 43, y: 20), control: CGPoint(x: 36, y: 20))
      p.addLine(to: CGPoint(x: 56, y: 20))
      p.closeSubpath()
    }
    let sheet = Path(roundedRect: CGRect(x: 0, y: 0, width: 56, height: 72), cornerRadius: 10)
    let outline = sheet.subtracting(Path { p in
      p.move(to: CGPoint(x: 36, y: 0))
      p.addLine(to: CGPoint(x: 56, y: 0))
      p.addLine(to: CGPoint(x: 56, y: 20))
      p.closeSubpath()
    })
    return ZStack(alignment: .topLeading) {
      LinearGradient(colors: [rgb(top), rgb(bottom)], startPoint: .top, endPoint: .bottom)
      fold.fill(.white.opacity(0.58)).shadow(color: .black.opacity(0.22), radius: 2, y: 2)
      Group {
        if self == .pdf {
          Text(symbol).font(.system(size: 19, weight: .heavy, design: .rounded))
        } else {
          Image(systemName: symbol).font(.system(size: 26, weight: .bold)).imageScale(self == .code ? .small : .medium)
        }
      }.foregroundStyle(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 1)
        .frame(width: 56, height: 48).offset(y: 20)
    }.frame(width: 56, height: 72).clipShape(outline)
      .overlay(outline.stroke(.white.opacity(0.35), lineWidth: 1))
  }

  private var landscape: some View {
    let frame = RoundedRectangle(cornerRadius: 10)
    return ZStack {
      frame.fill(rgb(0xa5afff).gradient).frame(width: 65, height: 52)
        .rotationEffect(.degrees(-11)).offset(x: -2, y: -6)
      ZStack {
        LinearGradient(colors: [rgb(0x1479e2), rgb(0x7ce3ff), rgb(0xffe0a3)], startPoint: .top, endPoint: .bottom)
        Circle().fill(rgb(0xffea92)).frame(width: 13).offset(x: 17, y: -10)
        RoundedRectangle(cornerRadius: 5).fill(rgb(0x087ab8)).frame(width: 42, height: 42)
          .rotationEffect(.degrees(45)).offset(x: -13, y: 21)
        RoundedRectangle(cornerRadius: 5).fill(rgb(0x203c88)).frame(width: 45, height: 45)
          .rotationEffect(.degrees(45)).offset(x: 19, y: 28)
      }.frame(width: 68, height: 54).clipShape(frame)
        .overlay(frame.strokeBorder(rgb(0xe8f5ff), lineWidth: 3))
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1).offset(x: 2, y: 5)
    }
  }

  private var film: some View {
    let frame = RoundedRectangle(cornerRadius: 12)
    return VStack(spacing: 0) {
      perforations
      Image(systemName: "play.fill").font(.system(size: 24, weight: .bold))
        .foregroundStyle(.white).shadow(radius: 2, y: 1).frame(maxHeight: .infinity)
      perforations
    }.padding(.vertical, 6).frame(width: 70, height: 60)
      .background(LinearGradient(colors: [rgb(0xab91ff), rgb(0x734ce2), rgb(0x342178)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing), in: frame)
      .overlay(frame.strokeBorder(.white.opacity(0.4), lineWidth: 1.5))
  }

  private var perforations: some View {
    HStack(spacing: 5) {
      ForEach(0..<6) { _ in RoundedRectangle(cornerRadius: 1.5).fill(rgb(0x30215e)).frame(width: 5, height: 4) }
    }
  }

  private var zipper: some View {
    let frame = RoundedRectangle(cornerRadius: 11)
    return ZStack(alignment: .top) {
      frame.fill(LinearGradient(colors: [rgb(0xffda71), rgb(0xf09722)], startPoint: .top, endPoint: .bottom))
      Rectangle().fill(rgb(0x9c521b)).frame(width: 13)
      VStack(spacing: 1) {
        ForEach(0..<8) { i in
          Rectangle().fill(rgb(0xffe8ad)).frame(width: 7, height: 3).offset(x: i.isMultiple(of: 2) ? -3 : 3)
        }
      }
      RoundedRectangle(cornerRadius: 6).fill(rgb(0x754124)).frame(width: 20, height: 26)
        .overlay(Capsule().fill(rgb(0xffd975)).frame(width: 10, height: 5).offset(y: 4))
        .shadow(color: .black.opacity(0.2), radius: 1, y: 2).offset(y: 30)
    }.frame(width: 56, height: 70).clipShape(frame)
      .overlay(frame.strokeBorder(.white.opacity(0.45), lineWidth: 1.5))
  }
}
