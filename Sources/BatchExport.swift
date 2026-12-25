import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ExportError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

typealias ExportProgress = @Sendable (Double?) -> Void

enum TrayExport {
  static func available(_ stem: String, suffix: String = "", in folder: URL) -> URL {
    var candidate = folder.appending(component: stem + suffix)
    var index = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
      candidate = folder.appending(component: stem + " \(index)" + suffix)
      index += 1
    }
    return candidate
  }

  // Publish only complete exports. A failed or cancelled job owns just its hidden staging folder.
  static func write(in downloads: URL, inputs: [URL],
                    build: (URL) async throws -> [URL]) async throws -> [URL] {
    let fm = FileManager.default
    let root = downloads.appending(path: "Tray Exports", directoryHint: .isDirectory)
    guard downloads.isFileURL, (1...200).contains(inputs.count) else {
      throw ExportError("Choose between 1 and 200 items.")
    }
    try Task.checkCancellation()
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
      throw ExportError("Use a regular folder for Tray Exports.")
    }
    for url in inputs {
      guard url.isFileURL, let info = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .volumeIsLocalKey
      ]), info.isSymbolicLink == false, info.volumeIsLocal == true,
         info.isRegularFile == true || info.isDirectory == true else {
        throw ExportError("Choose available local files or folders.")
      }
      if info.isDirectory == true {
        var relation = FileManager.URLRelationship.other
        try fm.getRelationship(&relation, ofDirectoryAt: url, toItemAt: root)
        guard relation == .other else {
          throw ExportError("Choose items inside this folder. It contains Tray’s export directory.")
        }
      }
    }
    let stage = root.appending(path: "." + UUID().uuidString, directoryHint: .isDirectory)
    try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      let files = try await build(stage)
      try Task.checkCancellation()
      let stamp = DateFormatter()
      stamp.locale = Locale(identifier: "en_US_POSIX")
      stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
      let folder = available("Export " + stamp.string(from: Date()), in: root)
      try fm.moveItem(at: stage, to: folder)
      return files.map { folder.appending(component: $0.lastPathComponent) }
    } catch {
      try? fm.removeItem(at: stage)
      throw error
    }
  }
}

struct BatchPlan {
  enum Action: String, CaseIterable {
    case convert = "Convert", stitch = "Stitch", rename = "Rename", zip = "ZIP"
  }

  var action: Action = .convert
  var format: ImageEdits.Format = .jpeg
  var quality = 0.82
  var scale = 1.0
  var targetBytes: Int?
  var horizontal = false
  var prefix = "Batch"
  var forWeb = false

  static var web: Self {
    #if TRAY_WEBP
      Self(format: .webp, quality: 0.8, forWeb: true)
    #else
      Self(format: .jpeg, quality: 0.8, forWeb: true)
    #endif
  }

  func run(_ urls: [URL], in downloads: URL, progress: @escaping ExportProgress) async throws -> [URL] {
    try await TrayExport.write(in: downloads, inputs: urls) { stage in
      let fm = FileManager.default
      if action == .stitch {
        let output = stage.appending(path: "Stitched.png")
        try stitch(urls, to: output, progress: progress)
        return [output]
      }
      let base = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
      if action == .rename && (base.isEmpty || base.hasPrefix(".") || base.utf8.count > 180
        || base.contains("/") || base.contains(":") || base.rangeOfCharacter(from: .controlCharacters) != nil) {
        throw ExportError("Enter a short name without slashes, colons or a leading dot.")
      }
      var folder = stage
      if action == .zip {
        folder = stage.appending(path: "Contents", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
      }
      var results = [URL]()
      for (index, url) in urls.enumerated() {
        try Task.checkCancellation()
        let renamed = base + String(format: " %02d", index + 1)
        let stem = action == .rename ? renamed : url.deletingPathExtension().lastPathComponent
        let ext = action == .convert ? format.ext : url.pathExtension
        let suffix = ext.isEmpty ? "" : "." + ext
        let path = TrayExport.available(stem, suffix: suffix, in: folder)
        if action == .convert {
          try autoreleasepool {
            _ = try dimensions(url)
            guard let edits = ImageEdits(url) else { throw ExportError("Couldn’t read \(url.lastPathComponent).") }
            let factor = forWeb ? min(1, 1600 / max(edits.crop.width, edits.crop.height)) : scale
            let bytes = try edits.encoded(format: format, quality: quality, scale: factor, targetBytes: targetBytes)
            try bytes.write(to: path, options: .withoutOverwriting)
          }
        } else {
          try fm.copyItem(at: url, to: path)
        }
        results.append(path)
        progress(Double(results.count) / Double(urls.count + (action == .zip ? 1 : 0)))
      }
      guard action == .zip else { return results }
      try Task.checkCancellation()
      let archive = stage.appending(path: "Archive.zip")
      let zip = Process()
      zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
      zip.currentDirectoryURL = folder
      // Preserve symlinks as links. Never follow them outside the selection.
      zip.arguments = ["-q", "-r", "-y", "-MM", archive.path, "."]
      zip.environment = [:]
      zip.standardInput = FileHandle.nullDevice
      zip.standardOutput = FileHandle.nullDevice
      zip.standardError = FileHandle.nullDevice
      progress(nil)
      try zip.run()
      await withTaskCancellationHandler {
        zip.waitUntilExit()
      } onCancel: {
        if zip.isRunning { zip.terminate() }
      }
      try Task.checkCancellation()
      guard zip.terminationStatus == 0 else { throw ExportError("Couldn’t create the ZIP. Check access and free space.") }
      try fm.removeItem(at: folder)
      return [archive]
    }
  }

  private func dimensions(_ url: URL) throws -> CGSize {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = info[kCGImagePropertyPixelWidth] as? Int,
      let height = info[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0, width <= 64_000_000 / height else {
      throw ExportError("Choose valid images up to 64 megapixels each.")
    }
    let rotated = (5...8).contains(info[kCGImagePropertyOrientation] as? Int ?? 1)
    return CGSize(width: rotated ? height : width, height: rotated ? width : height)
  }

  private func stitch(_ urls: [URL], to output: URL, progress: ExportProgress) throws {
    guard urls.count > 1 else { throw ExportError("Choose two or more images to stitch.") }
    let sizes = try urls.map(dimensions)
    let width = sizes.reduce(CGFloat.zero) { horizontal ? $0 + $1.width : max($0, $1.width) }
    let height = sizes.reduce(CGFloat.zero) { horizontal ? max($0, $1.height) : $0 + $1.height }
    guard width * height <= 64_000_000, max(width, height) <= 32_768,
          let canvas = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
      throw ExportError("Choose fewer images. The result must fit 64 megapixels and 32,768 px per side.")
    }
    var offset: CGFloat = 0
    for (i, size) in sizes.enumerated() {
      try Task.checkCancellation()
      try autoreleasepool {
        guard let image = ImageEdits(urls[i]), image.crop.size == size else {
          throw ExportError("Couldn’t read \(urls[i].lastPathComponent).")
        }
        let x = horizontal ? offset : floor((width - size.width) / 2)
        let y = horizontal ? floor((height - size.height) / 2) : height - offset - size.height
        canvas.draw(image.original, in: CGRect(origin: CGPoint(x: x, y: y), size: size))
      }
      offset += horizontal ? size.width : size.height
      progress(Double(i + 1) / Double(urls.count + 1))
    }
    guard let result = canvas.makeImage(),
      let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(writer, result, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
  }
}
