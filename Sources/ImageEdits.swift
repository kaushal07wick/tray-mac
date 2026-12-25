import CoreImage
import ImageIO
import UniformTypeIdentifiers
#if TRAY_WEBP
  import Accelerate

  @_silgen_name("WebPEncodeRGBA")
  private func encodeWebP(_ rgba: UnsafeRawPointer, _ width: Int32, _ height: Int32,
    _ stride: Int32, _ quality: Float, _ output: UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int
  @_silgen_name("WebPFree")
  private func freeWebP(_ output: UnsafeMutableRawPointer)
#endif

struct ImageEdits {
  enum Tool: String, CaseIterable {
    case arrow = "Arrow", highlight = "Highlight", blur = "Blur", crop = "Crop", redact = "Redact"
  }

  enum Format: String, CaseIterable {
    case png = "PNG", jpeg = "JPEG"
    #if TRAY_WEBP
      case webp = "WebP"
    #endif

    var ext: String { self == .jpeg ? "jpg" : rawValue.lowercased() }
    func accepts(_ size: CGSize) -> Bool {
      #if TRAY_WEBP
        if self == .webp { return max(size.width, size.height) <= 16_383 }
      #endif
      return true
    }
  }

  // Positions stay in the oriented original's top-left pixel space, even across successive crops.
  struct Mark {
    let tool: Tool
    let start, end: CGPoint
    fileprivate var blurred: CGImage?
    fileprivate var redactions: [CGRect]?
    fileprivate var cutout: CGImage?
    var rect: CGRect {
      CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
             width: abs(end.x - start.x), height: abs(end.y - start.y)).integral
    }

    func draw(in ctx: CGContext, stroke: CGFloat) {
      switch tool {
      case .arrow:
        let angle = atan2(end.y - start.y, end.x - start.x)
        let length = min(stroke * 4.5, hypot(end.y - start.y, end.x - start.x) * 0.45)
        ctx.setLineWidth(stroke)
        ctx.setStrokeColor(red: 0.98, green: 0.16, blue: 0.15, alpha: 1)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.move(to: start)
        ctx.addLine(to: end)
        for a in [angle - 0.55, angle + 0.55] {
          ctx.addLine(to: CGPoint(x: end.x - length * cos(a), y: end.y - length * sin(a)))
          ctx.move(to: end)
        }
        ctx.strokePath()
      case .highlight:
        ctx.setFillColor(red: 1, green: 0.84, blue: 0, alpha: 0.44)
        ctx.fill(rect)
      case .blur:
        if let blurred {
          ctx.saveGState()
          ctx.translateBy(x: rect.minX, y: rect.maxY)
          ctx.scaleBy(x: 1, y: -1)
          ctx.setBlendMode(.copy)
          ctx.draw(blurred, in: CGRect(origin: .zero, size: rect.size))
          ctx.restoreGState()
        }
      case .redact:
        ctx.setFillColor(gray: 0, alpha: 1)
        for area in redactions ?? [rect] {
          ctx.fill(ctx.convertToUserSpace(ctx.convertToDeviceSpace(area).integral))
        }
      case .crop: break
      }
    }
  }

  let original: CGImage
  var layers: CGImage { marks.last { $0.cutout != nil }?.cutout ?? original }
  var cutoutApplied: Bool { marks.contains { $0.cutout != nil } }
  var redacted: Bool { marks.contains { $0.tool == .redact } }
  let name: String
  let firstFrameOnly: Bool
  private(set) var marks = [Mark]()
  private static let filters = CIContext(options: [.cacheIntermediates: false])
  var crop: CGRect {
    marks.last { $0.tool == .crop }?.rect
      ?? CGRect(x: 0, y: 0, width: original.width, height: original.height)
  }

  init?(_ url: URL) {
    guard url.isFileURL, let file = Original(url),
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = metadata[kCGImagePropertyPixelWidth] as? Int,
      let height = metadata[kCGImagePropertyPixelHeight] as? Int,
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true
      ] as CFDictionary),
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete, file.current else { return nil }
    original = image
    name = url.deletingPathExtension().lastPathComponent
    firstFrameOnly = CGImageSourceGetCount(source) > 1
  }

  mutating func apply(_ mark: Mark) throws {
    var mark = mark
    let rect = mark.rect
    if mark.tool == .arrow {
      guard mark.start != mark.end else { return }
    } else {
      guard !rect.isEmpty, crop.contains(rect) else { return }
    }
    if mark.tool == .blur {
      guard let part = layers.cropping(to: rect) else { throw CocoaError(.fileReadCorruptFile) }
      let area = CIImage(cgImage: part)
      let blurred = area.clampedToExtent().applyingGaussianBlur(sigma: max(8, stroke * 1.6))
      guard let patch = Self.filters.createCGImage(blurred, from: area.extent) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      mark.blurred = patch
    }
    marks.append(mark)
  }

  mutating func removeBackground(_ image: CGImage) {
    guard image.width == original.width, image.height == original.height, !cutoutApplied else { return }
    marks.append(Mark(tool: .crop, start: crop.origin, end: CGPoint(x: crop.maxX, y: crop.maxY), cutout: image))
  }

  mutating func redact(_ detected: [CGRect]) {
    let areas = detected.map { $0.integral.intersection(crop) }.filter { !$0.isEmpty }
    guard let first = areas.first else { return }
    marks.append(Mark(tool: .redact, start: first.origin, end: CGPoint(x: first.maxX, y: first.maxY), redactions: areas))
  }

  mutating func undo() { _ = marks.popLast() }

  private var stroke: CGFloat { max(2, CGFloat(max(original.width, original.height)) / 225) }

  func size(scale: Double) -> CGSize {
    CGSize(width: max(1, (crop.width * scale).rounded()), height: max(1, (crop.height * scale).rounded()))
  }

  // Both the SwiftUI canvas and exported bitmap use this exact transform.
  func drawMarks(in ctx: CGContext, size: CGSize, draft: Mark? = nil) {
    let area = crop
    ctx.saveGState()
    ctx.scaleBy(x: size.width / area.width, y: size.height / area.height)
    ctx.translateBy(x: -area.minX, y: -area.minY)
    for mark in marks where mark.tool != .redact { mark.draw(in: ctx, stroke: stroke) }
    draft?.draw(in: ctx, stroke: stroke)
    // A later blur can contain pixels sampled from the source. Opaque masks always go last.
    for mark in marks where mark.tool == .redact { mark.draw(in: ctx, stroke: stroke) }
    ctx.restoreGState()
  }

  private func raster(format: Format, scale: Double) throws -> CGContext {
    let size = size(scale: scale)
    guard format.accepts(size) else { throw CocoaError(.fileWriteUnknown) }
    let bounds = CGRect(origin: .zero, size: size)
    let width = Int(size.width), height = Int(size.height)
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    var space = original.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? srgb
    #if TRAY_WEBP
      if format == .webp { space = srgb }
    #endif
    guard let image = layers.cropping(to: crop),
      let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
      throw CocoaError(.fileWriteUnknown)
    }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: bounds)
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)
    drawMarks(in: ctx, size: size)
    if format == .jpeg {
      ctx.setBlendMode(.destinationOver)
      ctx.setFillColor(gray: 1, alpha: 1)
      ctx.fill(bounds)
    }
    #if TRAY_WEBP
      if format == .webp {
        // WebP expects straight RGBA. Unpremultiply once per raster, even when trying multiple qualities.
        var buffer = vImage_Buffer(data: ctx.data, height: UInt(ctx.height), width: UInt(ctx.width),
                                   rowBytes: ctx.bytesPerRow)
        guard vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, 0) == kvImageNoError else {
          throw CocoaError(.fileWriteUnknown)
        }
      }
    #endif
    return ctx
  }

  // OCR and name suggestions must not read through a crop or redaction.
  func analysisImage() throws -> CGImage {
    let scale = min(1, 3000 / max(crop.width, crop.height))
    guard let image = try raster(format: .png, scale: scale).makeImage() else {
      throw CocoaError(.fileReadUnknown)
    }
    return image
  }

  private static func encode(_ ctx: CGContext, format: Format, quality: Double) throws -> Data {
    try Task.checkCancellation()
    #if TRAY_WEBP
      if format == .webp {
        guard let pixels = ctx.data else { throw CocoaError(.fileWriteUnknown) }
        var output: UnsafeMutableRawPointer?
        let count = encodeWebP(pixels, Int32(ctx.width), Int32(ctx.height), Int32(ctx.bytesPerRow),
                               Float(quality * 100), &output)
        guard let output, count > 0 else { throw CocoaError(.fileWriteUnknown) }
        return Data(bytesNoCopy: output, count: count, deallocator: .custom { bytes, _ in freeWebP(bytes) })
      }
    #endif
    let type = format == .png ? UTType.png : UTType.jpeg
    let data = NSMutableData()
    guard let result = ctx.makeImage(),
      let writer = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    let options: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
    CGImageDestinationAddImage(writer, result, options as CFDictionary)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
    return data as Data
  }

  func encoded(format: Format, quality: Double, scale: Double, targetBytes: Int? = nil) throws -> Data {
    guard (0...1).contains(quality), scale > 0, scale <= 1, (targetBytes ?? 1) > 0 else {
      throw CocoaError(.fileWriteUnknown)
    }
    var scale = scale
    for _ in 0..<16 {
      try Task.checkCancellation()
      let ctx = try raster(format: format, scale: scale)
      func bytes(_ q: Double) throws -> Data {
        try autoreleasepool { try Self.encode(ctx, format: format, quality: q) }
      }
      var result = try bytes(quality)
      guard let limit = targetBytes, result.count > limit else { return result }
      // Keep the pixel dimensions if a usable JPEG/WebP quality meets the cap.
      if format != .png, quality > 0.25 {
        var low = 0.25, high = quality
        result = try bytes(low)
        if result.count <= limit {
          for _ in 0..<5 {
            let q = (low + high) / 2
            let attempt = try bytes(q)
            if attempt.count <= limit { low = q; result = attempt } else { high = q }
          }
          return result
        }
      }
      if ctx.width == 1 && ctx.height == 1 { break }
      scale *= 0.92 * sqrt(Double(limit) / Double(result.count))
    }
    throw CocoaError(.fileWriteUnknown)
  }

  func save(to history: History, format: Format, quality: Double, scale: Double,
            targetBytes: Int? = nil, encoded: Data? = nil, filename: String? = nil) throws -> Incoming {
    let data = try encoded ?? self.encoded(format: format, quality: quality, scale: scale, targetBytes: targetBytes)
    let proposed = filename ?? "\(name) copy"
    let stem = proposed.utf8.count < 230 ? proposed : "Image copy"
    guard let file = history.store(name: "\(stem).\(format.ext)", write: { url in
      try data.write(to: url, options: .withoutOverwriting)
    }) else { throw CocoaError(.fileWriteUnknown) }
    guard let preview = file.thumbnail() else {
      history.discard(file)
      throw CocoaError(.fileWriteUnknown)
    }
    return Incoming(file: file, image: preview)
  }
}
