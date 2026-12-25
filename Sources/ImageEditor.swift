import SwiftUI

extension Controller {
  func show(_ shot: Shot) {
    presentImage(ImageSession(shot.file.url, page: .preview, shot: shot))
  }

  func editImage(_ url: URL, export: Bool = false) {
    let page: ImageSession.Page = export ? .convert : .markup
    if let active = model.imageSession, active.url == url, active.editing {
      active.page = page
      presentImage(active)
    } else {
      presentImage(ImageSession(url, page: page))
    }
  }

  func editImage(_ url: URL, action: ImageAction) {
    let active = model.imageSession
    let session = active.flatMap { $0.url == url ? $0 : nil } ?? ImageSession(url, page: .markup)
    session.run(action)
    presentImage(session)
  }

  private func presentImage(_ session: ImageSession) {
    guard !trayHidden, !model.privateMode, model.imageSession?.saving != true else { return }
    if session.edits == nil, let name = model.suggestedNames[session.shot?.stored.url ?? session.url] {
      session.filename = (name as NSString).deletingPathExtension
    }
    model.work = nil
    model.fileSelection = nil
    if model.mode != 2 { model.show() }
    model.cancelSelection()
    model.hot = nil
    withAnimation(model.small) { model.imageSession = session }
  }
}

// Serialize trial encodes so slider scrubbing cannot queue up full-size bitmaps.
private actor Conversion {
  static let shared = Conversion()

  struct Output {
    let data: Data
    let size: CGSize
    let preview: CGImage
  }

  func render(_ image: ImageEdits, format: ImageEdits.Format, quality: Double, scale: Double,
              target: Int?) throws -> Output {
    let data = try image.encoded(format: format, quality: quality, scale: scale, targetBytes: target)
    try Task.checkCancellation()
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = info[kCGImagePropertyPixelWidth] as? Int,
          let height = info[kCGImagePropertyPixelHeight] as? Int,
          let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 900,
            kCGImageSourceShouldCacheImmediately: true
          ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
    return Output(data: data, size: CGSize(width: width, height: height), preview: preview)
  }
}

@MainActor final class ImageSession: ObservableObject {
  enum Page { case preview, markup, text, convert }
  let url: URL
  let shot: Shot?
  @Published var page: Page
  @Published private(set) var preview: NSImage?
  @Published var edits: ImageEdits? {
    didSet {
      invalidate()
      recognized = nil
      if edits?.redacted == true { filename = nil }
    }
  }
  @Published var format: ImageEdits.Format { didSet { invalidate() } }
  @Published var quality = 0.82 { didSet { invalidate() } }
  @Published var scale = 1.0 { didSet { invalidate() } }
  @Published var limitKB: Int? { didSet { invalidate() } }
  @Published var customKB = "" { didSet { invalidate() } }
  @Published var saving = false
  @Published var error: String?
  @Published private(set) var request: ImageAction?
  @Published var filename: String?
  @Published private(set) var recognized: String?
  @Published private(set) var textAction: ImageAction = .text
  @Published fileprivate var conversion: Conversion.Output?
  private(set) var revision = 0

  var editing: Bool { page != .preview }
  var targetBytes: Int? {
    guard let limitKB else { return nil }
    let value = limitKB == 0 ? Int(customKB) ?? 0 : limitKB
    return (1...1_000_000).contains(value) ? value * 1000 : nil
  }
  var invalidLimit: Bool { limitKB != nil && targetBytes == nil }

  init(_ url: URL, page: Page, shot: Shot? = nil) {
    self.url = url
    self.shot = shot
    self.page = page
    format = page == .convert ? .jpeg : .png
  }

  private func invalidate() {
    revision &+= 1
    conversion = nil
    error = nil
  }

  func run(_ action: ImageAction) {
    guard !saving, request == nil else { return }
    error = nil
    switch action {
    case .text, .summary, .translate:
      page = .text
      textAction = action
      if recognized != nil { return }
    case .name, .redact, .cutout: page = .markup
    }
    request = action
  }

  func cancelRequest() {
    request = nil
    if page == .text { page = .markup }
  }

  func load() async {
    if !editing, let file = shot?.file {
      let image = await Task.detached(priority: .userInitiated) { file.thumbnail(limit: 960) }.value
      if !Task.isCancelled, let image { preview = NSImage(cgImage: image, size: .zero) }
      return
    }
    if edits == nil {
      let file = shot?.file.url ?? url
      let image = await Task.detached(priority: .userInitiated) { ImageEdits(file) }.value
      guard !Task.isCancelled else { return }
      guard let image else { request = nil; error = "Couldn’t open this image."; return }
      edits = image
    }
    guard let request, let edits else { return }
    defer { if !Task.isCancelled { self.request = nil } }
    do {
      switch request {
      case .cutout:
        let image = try await ImageIntelligence.foreground(edits.original)
        try Task.checkCancellation()
        guard let image else { error = "No foreground subject found."; return }
        self.edits?.removeBackground(image)
        format = .png
        limitKB = nil
      case .redact:
        let areas = try await ImageIntelligence.sensitiveRegions(edits.original)
        try Task.checkCancellation()
        self.edits?.redact(areas)
        if areas.isEmpty { error = "No matches. Drag to cover private details." }
      case .text, .summary, .translate, .name:
        let image = try await Task.detached { try edits.analysisImage() }.value
        try Task.checkCancellation()
        if request == .name {
          let name = await ImageIntelligence.filename(image)
          try Task.checkCancellation()
          filename = name ?? edits.name
        } else {
          let text = try await ImageIntelligence.text(image)
          try Task.checkCancellation()
          recognized = text
        }
      }
    } catch {
      if !Task.isCancelled { self.error = "Couldn’t process this image on this Mac." }
    }
  }

  func measure() async {
    guard page == .convert || (page == .markup && limitKB != nil), let edits, conversion == nil, !invalidLimit,
          format.accepts(edits.size(scale: scale)) else { return }
    let version = revision
    do {
      try await Task.sleep(for: .milliseconds(180))
      guard version == revision else { return }
      let output = try await Conversion.shared.render(edits, format: format, quality: quality,
                                                      scale: scale, target: targetBytes)
      if !Task.isCancelled, version == revision { conversion = output }
    } catch {
      if !Task.isCancelled, version == revision { self.error = "Try a larger limit or a different format." }
    }
  }

  func save(in model: Model) {
    guard !saving, request == nil, !invalidLimit, let edits, let history = model.history,
          format.accepts(edits.size(scale: scale)) else { return }
    let output = conversion?.data
    let name = filename?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard name?.isEmpty != true, name?.contains("/") != true, name?.hasPrefix(".") != true,
          (name?.utf8.count ?? 0) < 230 else { error = "Enter a shorter filename without a slash."; return }
    saving = true
    Task {
      defer { saving = false }
      do {
        let copy = try await Task.detached(priority: .userInitiated) { [format, quality, scale, targetBytes] in
          try edits.save(to: history, format: format, quality: quality, scale: scale, targetBytes: targetBytes,
                         encoded: output, filename: name)
        }.value
        if model.imageSession === self {
          model.imageSession = nil
          if model.mode == 2 { model.show() }
        }
        model.receive([copy], phone: false, manual: true)
        model.host?.arrivalFeedback()
      } catch { self.error = "Couldn’t save. Try another format or size." }
    }
  }
}

private extension ImageEdits.Tool {
  var hint: String {
    switch self {
    case .arrow: "Drag toward the point you want to mark."
    case .highlight: "Drag across an area to highlight it."
    case .blur: "Drag to blur. Details may remain visible."
    case .crop: "Drag around the part you want to keep."
    case .redact: "Drag to cover private details. Review before sharing."
    }
  }
}

struct ImageEditor: View {
  @ObservedObject var m: Model
  @ObservedObject var session: ImageSession
  @State private var tool = ImageEdits.Tool.arrow
  @State private var comparing = false
  @GestureState private var drag: DragGesture.Value?

  private func mark(_ edits: ImageEdits, _ value: DragGesture.Value, in size: CGSize) -> ImageEdits.Mark {
    let area = edits.crop
    func point(_ p: CGPoint) -> CGPoint {
      CGPoint(x: area.minX + min(1, max(0, p.x / size.width)) * area.width,
              y: area.minY + min(1, max(0, p.y / size.height)) * area.height)
    }
    return ImageEdits.Mark(tool: tool, start: point(value.startLocation), end: point(value.location))
  }

  private func editor(_ edits: ImageEdits) -> some View {
    GeometryReader { proxy in
      let area = edits.crop
      let zoom = min(proxy.size.width / area.width, proxy.size.height / area.height)
      let size = CGSize(width: area.width * zoom, height: area.height * zoom)
      Canvas { context, size in
        let bounds = CGRect(origin: .zero, size: size)
        if let image = edits.layers.cropping(to: area) {
          context.draw(Image(decorative: image, scale: 1), in: bounds)
        }
        let draft = drag.map { mark(edits, $0, in: size) }
        context.withCGContext { edits.drawMarks(in: $0, size: size, draft: draft) }
        if let draft, draft.tool == .crop || draft.tool == .blur {
          let selection = draft.rect.offsetBy(dx: -area.minX, dy: -area.minY)
            .applying(CGAffineTransform(scaleX: zoom, y: zoom))
          var mask = Path(selection)
          if draft.tool == .crop { mask.addRect(bounds) }
          context.fill(mask, with: .color(.black.opacity(0.4)), style: FillStyle(eoFill: true))
          context.stroke(Path(selection), with: .color(.black.opacity(0.65)), lineWidth: 2)
          context.stroke(Path(selection), with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
        }
      }
      .frame(width: size.width, height: size.height)
      .background(session.format == .jpeg ? Color.white : Color.clear)
      .clipped()
      .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
      .contentShape(Rectangle())
      .accessibilityLabel("Image editing area")
      .accessibilityHint(tool.hint)
      .gesture(DragGesture(minimumDistance: 2)
        .updating($drag) { value, state, _ in state = value }
        .onEnded { value in
          do { try session.edits?.apply(mark(edits, value, in: size)) }
          catch { session.error = "Try a smaller blur area." }
        })
      .allowsHitTesting(session.page == .markup)
      .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
    }
  }

  private func option(_ text: String, _ active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(text).font(.system(size: 12, weight: .semibold))
        .foregroundStyle(active ? m.theme.accent : m.theme.ink)
        .frame(maxWidth: .infinity).frame(height: 28)
        .background(m.theme.accent.opacity(active ? 0.19 : 0), in: Capsule())
    }.accessibilityAddTraits(active ? .isSelected : [])
  }

  private func slider(_ label: String, _ value: Binding<Double>, minimum: Double) -> some View {
    HStack(spacing: 10) {
      Text(label).frame(width: 46, alignment: .leading)
      Slider(value: value, in: minimum...1).controlSize(.small)
        .tint(m.theme.accent).accessibilityLabel(label)
      Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
        .monospacedDigit().frame(width: 41, alignment: .trailing)
    }.frame(height: 25)
  }

  private var header: some View {
    HStack(spacing: 8) {
      Button { withAnimation(m.small) { m.imageSession = nil } } label: {
        Image(systemName: "chevron.left").frame(width: 27, height: 30)
      }.help("Back to Tray").accessibilityLabel("Back to Tray")
      if session.editing {
        HStack(spacing: 1) {
          option("Markup", session.page == .markup) { session.page = .markup }
          option("Text", session.page == .text) { session.run(.text) }
          option("Convert", session.page == .convert) { session.page = .convert }
        }.padding(2).background(.black.opacity(0.10), in: Capsule())
          .disabled(session.request != nil)
        Button { session.edits?.undo() } label: {
          Image(systemName: "arrow.uturn.backward").frame(width: 27, height: 30)
        }.disabled(session.edits?.marks.isEmpty != false || session.request != nil || session.page == .text)
          .opacity(session.edits?.marks.isEmpty == false ? 1 : 0.42).help("Undo (⌘Z)").accessibilityLabel("Undo edit")
      } else if let shot = session.shot {
        Text(verbatim: m.suggestedNames[shot.stored.url] ?? m.suggestedNames[session.url] ?? session.url.lastPathComponent)
          .fontWeight(.semibold).lineLimit(1)
          .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
        Button { m.copy([shot]) } label: {
          Image(systemName: m.confirmed([shot]) ? "checkmark" : "square.on.square").frame(width: 28, height: 30)
        }.help("Copy (⌘C)").accessibilityLabel("Copy image")
      }
    }.font(.system(size: 14, weight: .semibold)).frame(height: 49)
  }

  @ViewBuilder private func picture(_ edits: ImageEdits) -> some View {
    ZStack {
      if comparing {
        Image(decorative: edits.original, scale: 1).resizable().scaledToFit()
          .overlay(alignment: .top) {
            Text("Original").font(.caption).foregroundStyle(.white)
              .padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.68), in: Capsule())
          }
      } else if session.page == .convert, let preview = session.conversion?.preview {
        Image(decorative: preview, scale: 1).resizable().scaledToFit()
      } else {
        editor(edits)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(7).background(.black.opacity(0.10), in: .rect(cornerRadius: 12))
  }

  private var markup: some View {
    VStack(spacing: 3) {
      HStack(spacing: 0) {
        ForEach(ImageEdits.Tool.allCases, id: \.self) { choice in
          option(choice.rawValue, tool == choice) {
            comparing = false
            session.error = nil
            tool = choice
          }
        }
      }
      HStack(spacing: 0) {
        option("Remove BG", false) { session.run(.cutout) }
          .disabled(session.edits?.cutoutApplied == true).help("Remove background")
        option("Auto Redact", false) { tool = .redact; session.run(.redact) }
          .help("Cover likely faces, contact details and sensitive text. Always review the result.")
        option("Name", session.filename != nil) { session.run(.name) }
          .help("Suggest a name for the saved copy")
      }.background(.black.opacity(0.08), in: Capsule())
    }.padding(.top, 6)
  }

  private var conversion: some View {
    VStack(spacing: 4) {
      HStack(spacing: 0) {
        ForEach(ImageEdits.Format.allCases, id: \.self) { format in
          option(format.rawValue, session.format == format) { session.format = format }
        }
      }
      HStack(spacing: 0) {
        option("No cap", session.limitKB == nil) { session.limitKB = nil }
        ForEach([500, 1000, 5000], id: \.self) { kb in
          option(kb < 1000 ? "500 KB" : "\(kb / 1000) MB", session.limitKB == kb) { session.limitKB = kb }
        }
        option("Custom", session.limitKB == 0) { session.limitKB = 0 }
      }.background(.black.opacity(0.08), in: Capsule())
      if session.limitKB == 0 {
        HStack {
          Text("Max size")
          TextField("e.g. 750", text: $session.customKB).textFieldStyle(.plain)
            .padding(.horizontal, 8).frame(height: 25).background(.black.opacity(0.12), in: Capsule())
          Text("KB")
        }
      } else if session.format != .png {
        slider("Quality", $session.quality, minimum: 0.01)
      }
      slider("Scale", $session.scale, minimum: 0.05)
    }.padding(.top, 5)
  }

  private func status(_ edits: ImageEdits) -> String {
    if let error = session.error { return error }
    if !session.format.accepts(edits.size(scale: session.scale)) { return "Reduce scale to fit WebP’s 16,383 px limit." }
    if session.invalidLimit { return "In Convert, enter a size from 1 to 1,000,000 KB." }
    if edits.firstFrameOnly { return "Only the first frame will be saved." }
    if edits.redacted { return "Review the image. Detection can miss private details." }
    if session.page == .markup { return tool.hint }
    if session.limitKB != nil { return "Quality or dimensions may decrease to fit." }
    return session.format == .png ? "Lossless PNG" : "Original stays unchanged."
  }

  private func controls(_ edits: ImageEdits) -> some View {
    let size = session.conversion?.size ?? edits.size(scale: session.scale)
    return VStack(spacing: 0) {
      picture(edits)
      if session.page == .markup { markup } else { conversion }
      if let name = session.filename {
        HStack {
          TextField("Filename", text: Binding(get: { name }, set: { session.filename = $0 }))
            .textFieldStyle(.plain).padding(.horizontal, 8).frame(height: 26)
            .background(.black.opacity(0.12), in: Capsule())
          Text(".\(session.format.ext)")
          Button { session.filename = nil } label: { Image(systemName: "xmark") }
            .accessibilityLabel("Use original name")
        }.padding(.top, 6)
      }
      Text(status(edits)).font(.system(size: 11.5)).foregroundStyle(m.theme.ink.opacity(0.8))
        .lineLimit(1).minimumScaleFactor(0.86).frame(height: 25)
      HStack(spacing: 6) {
        Button { comparing.toggle() } label: {
          Image(systemName: "rectangle.lefthalf.filled").font(.system(size: 15))
            .frame(width: 28, height: 30).foregroundStyle(comparing ? m.theme.accent : m.theme.ink)
        }.help("Compare with original").accessibilityLabel(comparing ? "Show changes" : "Show original")
        VStack(alignment: .leading, spacing: 1) {
          Text("\(Int(size.width)) × \(Int(size.height)) px").monospacedDigit()
          if session.page == .convert {
            if let data = session.conversion?.data {
              Text(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                .font(.caption).foregroundStyle(m.theme.accent)
            } else if session.error == nil && !session.invalidLimit {
              Text("Calculating size…").font(.caption)
            }
          }
        }
        Spacer()
        Button { session.save(in: m) } label: {
          HStack(spacing: 6) {
            if session.saving { ProgressView().controlSize(.mini) }
            else { Image(systemName: "square.and.arrow.down") }
            Text(session.saving ? "Saving…" : "Save Copy")
          }.fontWeight(.semibold).foregroundStyle(m.theme.accent)
            .padding(.horizontal, 14).frame(height: 31)
            .background(m.theme.accent.opacity(0.18), in: Capsule())
        }.disabled(!session.format.accepts(size) || session.invalidLimit || session.limitKB != nil && session.conversion == nil)
          .keyboardShortcut(.defaultAction)
      }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      if !session.editing, let shot = session.shot {
        Image(nsImage: session.preview ?? shot.preview).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10))
          .overlay {
            Grab(shots: [shot], actions: { m.host?.itemMenu(shot.file.url, shot: shot) }, showHand: true) {
              m.imageSession = nil
            }.accessibilityLabel("Drag image or return to Tray")
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        HStack {
          option("Quick Markup", true) { session.page = .markup }
          option("Compress or Convert", true) { session.format = .jpeg; session.page = .convert }
        }.padding(.top, 10)
      } else if let request = session.request {
        VStack(spacing: 14) {
          ProgressView().controlSize(.small)
          Text(request.rawValue)
          Button("Cancel") { session.cancelRequest() }.foregroundStyle(m.theme.accent)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if session.page == .text, let recognized = session.recognized {
        ImageTextView(m: m, text: recognized, initial: session.textAction).id(session.textAction)
      } else if let edits = session.edits, session.page != .text {
        controls(edits)
      } else {
        Group {
          if let error = session.error { Text(error) } else { ProgressView().controlSize(.small) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(.horizontal, 15).padding(.bottom, 7)
    .frame(width: 360, height: m.galleryHeight)
    .foregroundStyle(m.theme.ink).font(.system(size: 12.5, weight: .medium))
    .buttonStyle(Tactile()).disabled(session.saving)
    .task(id: session.request?.rawValue ?? (session.editing ? "edit" : "preview")) { await session.load() }
    .task(id: session.page == .convert || session.limitKB != nil ? session.revision : nil) { await session.measure() }
    .onChange(of: session.page) { comparing = false }
    .onChange(of: session.request) { comparing = false }
  }
}
