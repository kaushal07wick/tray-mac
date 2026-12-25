import AVFoundation
import ImageIO
import UniformTypeIdentifiers

struct VideoSource {
  enum Mode: String, CaseIterable {
    case trim = "Trim", compress = "Compress", gif = "GIF", audio = "Audio"
  }

  let file: Original
  let duration: Double
  let hasAudio: Bool

  private static func asset(_ url: URL) -> AVURLAsset {
    AVURLAsset(url: url, options: [
      AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
      AVURLAssetPreferPreciseDurationAndTimingKey: true,
    ])
  }

  static func read(_ url: URL) async throws -> Self {
    guard url.isFileURL, let file = Original(url) else { throw CocoaError(.fileReadUnknown) }
    let movie = asset(url)
    let duration = try await movie.load(.duration).seconds
    guard duration.isFinite, duration > 0, !(try await movie.loadTracks(withMediaType: .video)).isEmpty
    else { throw ExportError("Choose a movie that QuickTime can open.") }
    let audio = try await movie.loadTracks(withMediaType: .audio)
    return Self(file: file, duration: duration, hasAudio: !audio.isEmpty)
  }

  private func frames() -> AVAssetImageGenerator {
    let loader = AVAssetImageGenerator(asset: Self.asset(file.url))
    loader.appliesPreferredTrackTransform = true
    loader.maximumSize = CGSize(width: 640, height: 640)
    loader.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
    loader.requestedTimeToleranceAfter = loader.requestedTimeToleranceBefore
    return loader
  }
  func preview(at time: Double) async throws -> CGImage {
    try await frames().image(at: CMTime(seconds: time, preferredTimescale: 600)).image
  }

  func export(_ mode: Mode, from start: Double, to end: Double,
              in downloads: URL, progress: @escaping ExportProgress) async throws -> [URL] {
    guard file.current, start >= 0, end > start, end <= duration else {
      throw ExportError("Check the source file and choose a valid time range.")
    }
    guard mode != .audio || hasAudio else { throw ExportError("This recording has no audio track.") }
    guard mode != .gif || end - start <= 15.001 else { throw ExportError("Select up to 15 seconds for a GIF.") }
    return try await TrayExport.write(in: downloads, inputs: [file.url]) { folder in
      let ext = mode == .gif ? "gif" : mode == .audio ? "m4a" : "mp4"
      let stem = file.url.deletingPathExtension().lastPathComponent
      let label = mode == .trim ? " trimmed" : mode == .compress ? " compressed" : ""
      let out = folder.appending(component: "\(stem.utf8.count < 220 ? stem : "Clip")\(label).\(ext)")
      if mode == .gif {
        try await gif(from: start, to: end, output: out, progress: progress)
      } else {
        let preset = mode == .audio ? AVAssetExportPresetAppleM4A
          : mode == .trim ? AVAssetExportPresetHighestQuality : AVAssetExportPresetMediumQuality
        let type: AVFileType = mode == .audio ? .m4a : .mp4
        guard let session = AVAssetExportSession(asset: Self.asset(file.url), presetName: preset),
          session.supportedFileTypes.contains(type)
        else { throw ExportError("This format can’t be exported on this Mac.") }
        session.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                        end: CMTime(seconds: end, preferredTimescale: 600))
        let tracker = Task {
          for await state in session.states(updateInterval: 0.15) {
            if case let .exporting(p) = state { progress(p.fractionCompleted) }
          }
        }
        defer { tracker.cancel() }
        try await session.export(to: out, as: type)
      }
      guard file.current, let result = Original(out), result.size > 0 else {
        throw ExportError("The source changed or the output was empty. Try again.")
      }
      return [out]
    }
  }

  private func gif(from start: Double, to end: Double, output: URL, progress: ExportProgress) async throws {
    let count = max(1, Int(((end - start) * 10).rounded()))
    let step = (end - start) / Double(count)
    guard let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationSetProperties(writer, [
      kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
    ] as CFDictionary)
    let loader = frames()
    for index in 0..<count {
      try Task.checkCancellation()
      let t = CMTime(seconds: start + Double(index) * step, preferredTimescale: 600)
      let frame = try await loader.image(at: t).image
      CGImageDestinationAddImage(writer, frame, [
        kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: step]
      ] as CFDictionary)
      progress(Double(index + 1) / Double(count))
    }
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
  }
}
