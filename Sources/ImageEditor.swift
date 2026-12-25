import SwiftUI

extension Controller {
  func editImage(_ url: URL, export: Bool = false) {
    guard let history = model.history else { return }
    Task {
      guard let image = await Task.detached(priority: .userInitiated, operation: { ImageEdits(url) }).value
      else { model.warn("Couldn’t open this image."); return }
      let window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 810, height: 580),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
      window.present(image, export: export, history: history) { incoming in
        self.arrived([incoming], phone: false, manual: true)
      }
    }
  }
}

@MainActor private final class EditorWindow: NSWindow, NSWindowDelegate {
  private static var windows = Set<EditorWindow>()
  private var saving = false

  func present(_ edits: ImageEdits, export: Bool, history: History, receive: @escaping (Incoming) -> Void) {
    isReleasedWhenClosed = false
    delegate = self
    title = (export ? "Compress & Convert" : "Markup") + " — " + edits.name
    contentMinSize = NSSize(width: 670, height: 390)
    let view = ImageEditor(edits: edits, format: export ? .jpeg : .png, cancel: { [weak self] in
      self?.close()
    }) { [weak self] document, format, quality, scale in
      guard let self else { return }
      saving = true
      defer { saving = false }
      let result = try await Task.detached(priority: .userInitiated) {
        try document.save(to: history, format: format, quality: quality, scale: scale)
      }.value
      close()
      receive(result)
    }
    contentView = NSHostingView(rootView: view)
    Self.windows.insert(self)
    center()
    NSApp.activate()
    makeKeyAndOrderFront(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool { !saving }
  func windowWillClose(_ notification: Notification) { Self.windows.remove(self) }
}

private extension ImageEdits.Tool {
  var hint: String {
    switch self {
    case .arrow: "Drag toward the point you want to mark."
    case .highlight: "Drag across the area to highlight."
    case .blur: "Drag over the area to blur. Blurring can leave details visible."
    case .crop: "Drag around the part you want to keep."
    }
  }
}

private struct ImageEditor: View {
  @State var edits: ImageEdits
  @State var format: ImageEdits.Format
  let cancel: () -> Void
  let save: (ImageEdits, ImageEdits.Format, Double, Double) async throws -> Void
  @State private var tool = ImageEdits.Tool.arrow
  @State private var quality = 0.82
  @State private var scale = 1.0
  @State private var saving = false
  @State private var error: String?
  @GestureState private var drag: DragGesture.Value?

  private func mark(_ value: DragGesture.Value, in size: CGSize) -> ImageEdits.Mark {
    let area = edits.crop
    func point(_ p: CGPoint) -> CGPoint {
      CGPoint(x: area.minX + min(1, max(0, p.x / size.width)) * area.width,
              y: area.minY + min(1, max(0, p.y / size.height)) * area.height)
    }
    return ImageEdits.Mark(tool: tool, start: point(value.startLocation), end: point(value.location))
  }

  private var editor: some View {
    GeometryReader { proxy in
      let area = edits.crop
      let zoom = min(proxy.size.width / area.width, proxy.size.height / area.height)
      let size = CGSize(width: area.width * zoom, height: area.height * zoom)
      Canvas { context, size in
        let bounds = CGRect(origin: .zero, size: size)
        if let image = edits.original.cropping(to: area) {
          context.draw(Image(decorative: image, scale: 1), in: bounds)
        }
        let draft = drag.map { mark($0, in: size) }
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
      .background(format == .jpeg ? Color.white : Color(nsColor: .textBackgroundColor))
      .clipped()
      .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
      .contentShape(Rectangle())
      .accessibilityLabel("Image editing area")
      .accessibilityHint(tool.hint)
      .gesture(DragGesture(minimumDistance: 2)
        .updating($drag) { value, state, _ in state = value }
        .onEnded { value in
          do { try edits.apply(mark(value, in: size)) }
          catch { self.error = "Couldn’t blur this area. Try a smaller selection." }
        })
      .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
    }
  }

  private func commit() {
    guard !saving else { return }
    saving = true
    Task {
      defer { saving = false }
      do { try await save(edits, format, quality, scale) }
      catch { self.error = "Couldn’t save the copy to Tray. Try a smaller size or a different format." }
    }
  }

  var body: some View {
    let output = edits.size(scale: scale)
    VStack(spacing: 0) {
      HStack {
        Picker("Tool", selection: $tool) {
          ForEach(ImageEdits.Tool.allCases, id: \.self) { tool in
            Text(tool.rawValue).tag(tool)
          }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
        Spacer()
        Button("Undo", systemImage: "arrow.uturn.backward") { edits.undo() }
          .disabled(edits.marks.isEmpty).keyboardShortcut("z", modifiers: .command)
      }.padding()
      Divider()
      editor.padding(18).background(.quaternary.opacity(0.45))
      Divider()
      HStack {
        Text(tool.hint).foregroundStyle(.secondary)
        Spacer()
        Text("\(Int(output.width)) × \(Int(output.height)) px").monospacedDigit()
      }.font(.callout).padding(.horizontal).padding(.top, 10)
      HStack(spacing: 14) {
        Picker("Format", selection: $format) {
          ForEach(ImageEdits.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.fixedSize()
        if format == .png {
          Text("Lossless").foregroundStyle(.secondary)
        } else {
          Slider(value: $quality, in: 0.01...1) { Text("Quality").padding(.trailing, 6) }
          Text(quality, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 40)
        }
        Spacer(minLength: 0)
        Slider(value: $scale, in: 0.05...1, step: 0.05) { Text("Scale").padding(.trailing, 6) }
          .frame(maxWidth: 220)
        Text(scale, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 40)
      }.padding()
      Divider()
      HStack {
        if saving {
          ProgressView().controlSize(.small)
          Text("Saving…")
        } else if !format.accepts(output) {
          Text("Reduce the scale to fit WebP’s 16,383 px limit.").foregroundStyle(.red)
        } else {
          Text(edits.firstFrameOnly ? "The copy includes only the first frame." : "The original stays unchanged.")
            .foregroundStyle(.secondary)
        }
        Spacer()
        Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
        Button("Save Copy to Tray", action: commit).keyboardShortcut(.defaultAction)
          .disabled(!format.accepts(output))
      }.padding()
    }
    .disabled(saving)
    .alert("Image Editor", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
      Button("OK") { error = nil }
    } message: { Text(error ?? "") }
  }
}
