import SwiftUI

extension Controller {
  func show(_ shot: Shot) {
    presentImage(ImageSession(shot.file.url, page: .preview, shot: shot))
  }

  func editImage(_ url: URL, export: Bool = false) {
    presentImage(ImageSession(url, page: export ? .convert : .markup))
  }

  private func presentImage(_ session: ImageSession) {
    guard !trayHidden, model.imageSession?.saving != true else { return }
    if model.mode != 2 { model.show() }
    model.cancelSelection()
    model.hot = nil
    withAnimation(model.small) { model.imageSession = session }
  }
}

@MainActor final class ImageSession: ObservableObject {
  enum Page { case preview, markup, convert }
  let url: URL
  let shot: Shot?
  @Published var page: Page
  @Published private(set) var preview: NSImage?
  @Published var edits: ImageEdits?
  @Published var format: ImageEdits.Format
  @Published var quality = 0.82
  @Published var scale = 1.0
  @Published var saving = false
  @Published var error: String?
  var editing: Bool { page != .preview }

  init(_ url: URL, page: Page, shot: Shot? = nil) {
    self.url = url
    self.shot = shot
    self.page = page
    format = page == .convert ? .jpeg : .png
  }

  func load() async {
    if !editing, let file = shot?.file {
      let image = await Task.detached(priority: .userInitiated) { file.thumbnail(limit: 960) }.value
      if !Task.isCancelled, let image { preview = NSImage(cgImage: image, size: .zero) }
      return
    }
    guard edits == nil else { return }
    let file = shot?.file.url ?? url
    let image = await Task.detached(priority: .userInitiated) { ImageEdits(file) }.value
    guard !Task.isCancelled else { return }
    if let image { edits = image } else { error = "Couldn’t open this image." }
  }

  func save(in model: Model) {
    guard !saving, let edits, let history = model.history, format.accepts(edits.size(scale: scale)) else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        let copy = try await Task.detached(priority: .userInitiated) { [format, quality, scale] in
          try edits.save(to: history, format: format, quality: quality, scale: scale)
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
    }
  }
}

struct ImageEditor: View {
  @ObservedObject var m: Model
  @ObservedObject var session: ImageSession
  @State private var tool = ImageEdits.Tool.arrow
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
        if let image = edits.original.cropping(to: area) {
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
          option("Convert", session.page == .convert) { session.page = .convert }
        }.padding(2).background(.black.opacity(0.10), in: Capsule())
        Button { session.edits?.undo() } label: {
          Image(systemName: "arrow.uturn.backward").frame(width: 27, height: 30)
        }.disabled(session.edits?.marks.isEmpty != false)
          .opacity(session.edits?.marks.isEmpty == false ? 1 : 0.42).help("Undo (⌘Z)").accessibilityLabel("Undo edit")
      } else if let shot = session.shot {
        Text(verbatim: session.url.lastPathComponent).fontWeight(.semibold).lineLimit(1)
          .truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
        Button { m.copy([shot]) } label: {
          Image(systemName: m.confirmed([shot]) ? "checkmark" : "square.on.square").frame(width: 28, height: 30)
        }.help("Copy (⌘C)").accessibilityLabel("Copy image")
      }
    }.font(.system(size: 14, weight: .semibold)).frame(height: 49)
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
      } else if let edits = session.edits {
        let output = edits.size(scale: session.scale)
        editor(edits).padding(7).background(.black.opacity(0.10), in: .rect(cornerRadius: 12))
        if session.page == .markup {
          HStack(spacing: 0) {
            ForEach(ImageEdits.Tool.allCases, id: \.self) { choice in
              option(choice.rawValue, tool == choice) { tool = choice }
            }
          }.padding(.top, 8)
        } else {
          HStack(spacing: 0) {
            ForEach(ImageEdits.Format.allCases, id: \.self) { format in
              option(format.rawValue, session.format == format) { session.format = format }
            }
          }.padding(.vertical, 5)
          if session.format != .png { slider("Quality", $session.quality, minimum: 0.01) }
          slider("Scale", $session.scale, minimum: 0.05)
        }
        Text(session.error ?? (!session.format.accepts(output) ? "Reduce scale to fit WebP’s 16,383 px limit." :
          edits.firstFrameOnly ? "Only the first frame will be saved." :
          session.page == .markup ? tool.hint : session.format == .png ? "Lossless PNG" : "Original stays unchanged."))
          .font(.system(size: 11.5)).foregroundStyle(m.theme.ink.opacity(0.8)).frame(height: 25)
        HStack {
          Text("\(Int(output.width)) × \(Int(output.height)) px").monospacedDigit()
          Spacer()
          Button { session.save(in: m) } label: {
            Label(session.saving ? "Saving…" : "Save Copy", systemImage: "square.and.arrow.down")
              .fontWeight(.semibold).foregroundStyle(m.theme.accent)
              .padding(.horizontal, 14).frame(height: 31)
              .background(m.theme.accent.opacity(0.18), in: Capsule())
          }.disabled(!session.format.accepts(output)).keyboardShortcut(.defaultAction)
        }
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
    .task(id: session.editing) { await session.load() }
  }
}
