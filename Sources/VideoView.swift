import SwiftUI

struct VideoView: View {
  @ObservedObject var m: Model
  let url: URL
  @StateObject private var job = ExportJob()
  @State private var clip: VideoSource?
  @State private var error: String?
  @State private var mode: VideoSource.Mode = .trim
  @State private var start: Double = 0
  @State private var end: Double = 0

  private var button: String {
    switch mode {
    case .trim: "Save trimmed MP4"
    case .compress: "Compress to MP4"
    case .gif: "Create GIF"
    case .audio: "Extract audio to M4A"
    }
  }

  private var hint: String {
    switch mode {
    case .trim: "High quality MP4 with the selected range."
    case .compress: "Medium quality MP4. Final size depends on the source."
    case .gif: "Up to 15 seconds · 10 fps · 640 px maximum"
    case .audio: "Save just the sound from the selected range."
    }
  }

  private func export() {
    guard let clip else { return }
    job.start(m) { [start, end, mode] downloads, progress in
      try await clip.export(mode, from: start, to: end, in: downloads, progress: progress)
    }
  }

  var body: some View {
    ExportPage(m: m, job: job, title: "Video tools", button: button, disabled: clip == nil, start: export) {
      if let clip {
        ExportTabs(theme: m.theme, choices: VideoSource.Mode.allCases.filter { $0 != .audio || clip.hasAudio },
                   value: $mode) { $0.rawValue }
        HStack(spacing: 8) {
          VideoStill(clip: clip, time: start)
          VideoStill(clip: clip, time: max(start, end - 0.05))
        }
        boundary("Start", clip: clip, left: true)
        boundary("End", clip: clip, left: false)
        Text("Duration  \(clock(end - start))").monospacedDigit().foregroundStyle(m.theme.accent)
        Text(hint).font(.caption).foregroundStyle(m.theme.ink.opacity(0.76))
        Text(verbatim: url.lastPathComponent).font(.caption).lineLimit(1).truncationMode(.middle)
      } else if let error {
        Image(systemName: "film").font(.title).foregroundStyle(m.theme.accent).padding(.top, 80)
        Text(error)
      } else {
        ProgressView().padding(.top, 80)
        Text("Reading video…")
      }
    }
    .task(id: url) {
      do {
        let source = try await VideoSource.read(url)
        guard !Task.isCancelled else { return }
        clip = source
        end = source.duration
      } catch { self.error = "Choose an available video that QuickTime can open." }
    }
    .onChange(of: mode) {
      if mode == .gif { end = min(end, start + 15) }
    }
  }

  private func clock(_ seconds: Double) -> String {
    let tenths = Int((seconds * 10).rounded())
    return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
  }

  private func boundary(_ label: String, clip: VideoSource, left: Bool) -> some View {
    let minimum = min(clip.duration, 0.1)
    let value = Binding<Double>(get: { left ? start : end }, set: { next in
      let rounded = (next * 10).rounded() / 10
      if left {
        start = min(max(0, rounded), clip.duration - minimum)
        end = min(clip.duration, max(start + minimum, end))
        if mode == .gif { end = min(end, start + 15) }
      } else {
        end = next >= clip.duration ? clip.duration : max(minimum, min(clip.duration, rounded))
        start = min(start, end - minimum)
        if mode == .gif { start = max(start, end - 15) }
      }
    })
    return HStack(spacing: 6) {
      Text(label).frame(width: 34, alignment: .leading)
      Slider(value: value, in: 0...clip.duration).controlSize(.small)
        .accessibilityLabel(label).accessibilityValue(clock(value.wrappedValue))
      Button { value.wrappedValue -= 0.1 } label: {
        Image(systemName: "minus.circle").frame(width: 20, height: 24)
      }.accessibilityLabel("Decrease \(label) by 0.1 seconds")
      Text(clock(value.wrappedValue)).font(.caption.monospacedDigit()).frame(minWidth: 56)
      Button { value.wrappedValue += 0.1 } label: {
        Image(systemName: "plus.circle").frame(width: 20, height: 24)
      }.accessibilityLabel("Increase \(label) by 0.1 seconds")
    }
  }
}

private struct VideoStill: View {
  let clip: VideoSource
  let time: Double
  @State private var frame: CGImage?

  var body: some View {
    Group {
      if let frame {
        Image(decorative: frame, scale: 2).resizable().scaledToFit().clipShape(.rect(cornerRadius: 10))
      }
      else { Image(systemName: "film") }
    }.frame(maxWidth: .infinity).frame(height: 114)
      .background(.black.opacity(0.14), in: .rect(cornerRadius: 11))
      .clipShape(.rect(cornerRadius: 11))
      .task(id: time) {
        do {
          try await Task.sleep(for: .milliseconds(80))
          let image = try await clip.preview(at: time)
          if !Task.isCancelled { frame = image }
        } catch { if !Task.isCancelled { frame = nil } }
      }
  }
}
