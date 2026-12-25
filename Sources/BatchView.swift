import SwiftUI

@MainActor final class ExportJob: ObservableObject {
  @Published var running = false
  @Published var progress: Double?
  @Published var outputs = [URL]()
  @Published var note = ""
  private var task: Task<Void, Never>?

  func cancel() { task?.cancel() }

  func copy(_ m: Model) {
    guard outputs.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.path) }) else {
      note = "One of the files has moved."
      return
    }
    m.clipboard.clearContents()
    note = m.clipboard.writeObjects(outputs as [NSURL]) ? "Copied" : "Couldn’t copy these files."
  }

  func start(_ m: Model, autoCopy: Bool = false,
             build: @escaping (URL, @escaping ExportProgress) async throws -> [URL]) {
    guard !running, let host = m.host else { return }
    let clipboardVersion = m.clipboard.changeCount
    running = true
    progress = nil
    note = ""
    task = Task { [self] in
      defer { running = false; task = nil }
      do {
        let files = try await build(host.folders.downloads) { [weak self] value in
          Task { @MainActor in self?.progress = value }
        }
        outputs = files
        host.recentFiles.add(files)
        host.arrivalFeedback()
        guard autoCopy else { return }
        // Single images paste as both pixels and files. Large batches use file URLs to bound memory.
        let payloads = await Task.detached {
          files.count == 1 ? Transfer.prepare(files.compactMap(Original.init)) : nil
        }.value
        guard !Task.isCancelled else { return }
        if m.clipboard.changeCount != clipboardVersion {
          note = "Your newer clipboard was kept."
        } else if let payloads {
          note = Transfer.write(payloads, to: m.clipboard, ifUnchanged: clipboardVersion)
            ? "Copied" : "Couldn’t copy the image."
        } else { copy(m) }
      } catch {
        if !Task.isCancelled { note = error.localizedDescription }
      }
    }
  }
}

struct ExportPage<Controls: View>: View {
  @ObservedObject var m: Model
  @ObservedObject var job: ExportJob
  let title: String
  let button: String
  var disabled = false
  let start: () -> Void
  @ViewBuilder let controls: () -> Controls

  var body: some View {
    VStack(spacing: 0) {
      WorkHeader(m: m, title: title).padding(.horizontal, -14)
      if job.running {
        VStack(spacing: 16) {
          if let fraction = job.progress {
            ProgressView(value: fraction).progressViewStyle(.circular)
            Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
          } else {
            ProgressView()
            Text("Exporting…")
          }
          Button("Cancel") { job.cancel() }.foregroundStyle(m.theme.accent)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if !job.outputs.isEmpty {
        results
      } else {
        ScrollView {
          VStack(spacing: 10) { controls() }
            .frame(maxWidth: .infinity).padding(.horizontal, 2).padding(.bottom, 10)
        }.padding(.bottom, 8)
        if !job.note.isEmpty {
          Text(job.note).lineLimit(3).help(job.note).font(.caption).padding(.bottom, 6)
        }
        Button(action: start) {
          Label(button, systemImage: "square.and.arrow.down")
            .fontWeight(.semibold).frame(maxWidth: .infinity).frame(height: 35)
            .background(m.theme.accent.opacity(0.18), in: Capsule())
        }.foregroundStyle(m.theme.accent).disabled(disabled).opacity(disabled ? 0.45 : 1)
        Text("Copies go to Downloads → Tray Exports")
          .font(.caption).foregroundStyle(m.theme.ink.opacity(0.72)).padding(.top, 7)
      }
    }
    .padding(.horizontal, 14).padding(.bottom, 10)
    .frame(width: 360, height: m.galleryHeight)
    .font(.system(size: 13, weight: .medium)).foregroundStyle(m.theme.ink)
    .buttonStyle(Tactile()).tint(m.theme.accent).multilineTextAlignment(.center)
    .onDisappear { job.cancel() }
  }

  private var results: some View {
    VStack(spacing: 10) {
      Label("Saved to Downloads → Tray Exports", systemImage: "checkmark.circle.fill")
        .foregroundStyle(m.theme.accent)
      HStack {
        Label(job.outputs.count == 1 ? "Drag file" : "Drag \(job.outputs.count) files",
              systemImage: "rectangle.stack")
          .frame(maxWidth: .infinity).frame(height: 34)
          .background(m.theme.accent.opacity(0.14), in: Capsule())
          .overlay {
            Grab(shots: [], files: job.outputs, showHand: true) { job.copy(m) }
              .accessibilityLabel("Drag or copy exported files")
          }
        Button { job.copy(m) } label: {
          Label(job.note == "Copied" ? "Copied" : "Copy", systemImage: "square.on.square")
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(m.theme.accent.opacity(0.14), in: Capsule())
        }
      }
      if !job.note.isEmpty && job.note != "Copied" { Text(job.note).font(.caption) }
      if job.outputs.count == 1, let url = job.outputs.first {
        BatchThumb(url: url, size: min(205, m.galleryHeight - 200))
          .overlay {
            Grab(shots: [], fileURL: url, showHand: true) { m.host?.preview(url) }
              .accessibilityLabel("Drag or preview \(url.lastPathComponent)")
          }
        Text(verbatim: url.lastPathComponent).lineLimit(1).truncationMode(.middle)
        if let file = Original(url) {
          Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
      } else {
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(job.outputs, id: \.self) { url in
              LibraryRow(m: m, url: url, shot: nil)
            }
          }.multilineTextAlignment(.leading)
        }
      }
    }
  }
}

struct ExportTabs<Value: Hashable>: View {
  let theme: TrayTheme
  let choices: [Value]
  @Binding var value: Value
  let label: (Value) -> String

  var body: some View {
    HStack(spacing: 1) {
      ForEach(choices, id: \.self) { item in
        let active = item == value
        Button { value = item } label: {
          Text(label(item)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            .foregroundStyle(active ? theme.accent : theme.ink)
            .frame(maxWidth: .infinity).frame(height: 28)
            .background(theme.accent.opacity(active ? 0.2 : 0), in: Capsule())
        }.accessibilityAddTraits(active ? .isSelected : [])
      }
    }.padding(2).background(.black.opacity(0.10), in: Capsule())
  }
}

struct BatchView: View {
  @ObservedObject var m: Model
  @StateObject private var job = ExportJob()
  @State private var items: [URL]
  @State private var plan: BatchPlan
  private let actions: [BatchPlan.Action]

  init(m: Model, urls: [URL], workflow: Bool, compress: Bool) {
    self.m = m
    _items = State(initialValue: urls)
    let images = urls.allSatisfy { Folders.isImage($0) && !$0.hasDirectoryPath }
    actions = BatchPlan.Action.allCases.filter {
      switch $0 {
      case .convert: images
      case .stitch: images && urls.count > 1
      case .zip, .rename: true
      }
    }
    _plan = State(initialValue: workflow ? .web :
      BatchPlan(action: images ? .convert : .zip, targetBytes: compress && images ? 1_000_000 : nil))
  }

  private func start() {
    job.start(m, autoCopy: plan.forWeb) { [items, plan] downloads, progress in
      try await plan.run(items, in: downloads, progress: progress)
    }
  }

  private var button: String {
    switch plan.action {
    case .convert: plan.forWeb ? "Resize & copy" : "Export \(items.count) as \(plan.format.rawValue)"
    case .stitch: "Stitch \(items.count) images"
    case .rename: "Save renamed copies"
    case .zip: "Create ZIP"
    }
  }

  var body: some View {
    ExportPage(m: m, job: job, title: plan.forWeb ? "Resize & copy" : "Batch actions",
               button: button, disabled: items.isEmpty, start: start) {
      if !plan.forWeb {
        ExportTabs(theme: m.theme, choices: actions, value: $plan.action) { $0.rawValue }
      }
      switch plan.action {
      case .convert:
        if plan.forWeb {
          Text("Up to 1600 px · \(plan.format.rawValue) · 80% quality")
        } else { convert }
      case .stitch:
        ExportTabs(theme: m.theme, choices: [false, true], value: $plan.horizontal) {
          $0 ? "Horizontal" : "Vertical"
        }
        Text("Combine in the order below. Uneven edges stay transparent.")
      case .rename:
        TextField("Name", text: $plan.prefix).textFieldStyle(.plain).multilineTextAlignment(.leading)
          .padding(10).background(.black.opacity(0.12), in: .rect(cornerRadius: 10))
        Text("Names start with “\(plan.prefix) 01”. Extensions stay the same.")
      case .zip:
        Text("Combine files and folders in one ZIP, including hidden contents.")
      }
      if [.convert, .stitch].contains(plan.action), items.contains(where: {
        !["jpg", "jpeg", "bmp", "jp2"].contains($0.pathExtension.lowercased())
      }) {
        Text("Only the first frame of animated images is used.").font(.caption)
          .foregroundStyle(m.theme.ink.opacity(0.72))
      }
      Divider()
      selection
    }
    .onAppear { if plan.forWeb && job.outputs.isEmpty { start() } }
  }

  private var convert: some View {
    Group {
      ExportTabs(theme: m.theme, choices: ImageEdits.Format.allCases, value: $plan.format) { $0.rawValue }
      percentage("Scale", value: $plan.scale)
      if plan.format != .png { percentage("Quality", value: $plan.quality) }
      Text("Size limit per image").font(.caption)
      ExportTabs(theme: m.theme, choices: [nil, 500_000, 1_000_000, 5_000_000], value: $plan.targetBytes) {
        guard let limit = $0 else { return "Off" }
        return ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .file)
      }
      if plan.targetBytes != nil {
        Text("Images may shrink further to fit the limit.").font(.caption)
      }
    }
  }

  private func percentage(_ label: String, value: Binding<Double>) -> some View {
    HStack {
      Text(label).frame(width: 53, alignment: .leading)
      Slider(value: value, in: 0.05...1).controlSize(.small).accessibilityLabel(label)
      Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
        .monospacedDigit().frame(width: 43, alignment: .trailing)
    }
  }

  private var selection: some View {
    LazyVStack(spacing: 6) {
      ForEach(items.indices, id: \.self) { index in
        let url = items[index]
        HStack(spacing: 8) {
          Text("\(index + 1)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
          BatchThumb(url: url)
          Text(verbatim: url.lastPathComponent).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 0)
          if plan.action == .stitch || plan.action == .rename {
            moveButton(index, -1)
            moveButton(index, 1)
          }
        }
      }
    }
  }

  private func moveButton(_ index: Int, _ delta: Int) -> some View {
    let enabled = items.indices.contains(index + delta)
    return Button {
      withAnimation(m.small) { items.swapAt(index, index + delta) }
    } label: {
      Image(systemName: delta == -1 ? "chevron.up" : "chevron.down").frame(width: 26, height: 28)
    }.accessibilityLabel(delta == -1 ? "Move up" : "Move down")
      .disabled(!enabled).opacity(enabled ? 1 : 0.25)
  }
}

private struct BatchThumb: View {
  let url: URL
  var size: CGFloat = 34
  @State private var image: NSImage?

  var body: some View {
    Image(nsImage: image ?? FileIcon.image(for: url)).resizable().scaledToFit()
      .clipShape(.rect(cornerRadius: size > 34 ? 12 : 4)).frame(width: size > 34 ? 315 : size, height: size)
      .task(id: url) {
        image = nil
        let thumb: CGImage?
        if Folders.isImage(url) {
          let limit = size > 34 ? 640 : 96
          thumb = await Task.detached(priority: .utility) { Original(url)?.thumbnail(limit: limit) }.value
        } else if size > 34, FileIcon(url) == .video {
          thumb = try? await VideoSource.read(url).preview(at: 0)
        } else { return }
        if !Task.isCancelled, let thumb { image = NSImage(cgImage: thumb, size: .zero) }
      }
  }
}
