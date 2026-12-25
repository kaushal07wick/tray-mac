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
    case arrow = "Arrow", highlight = "Highlight", blur = "Blur", crop = "Crop"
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
      case .crop: break
      }
    }
  }

  let original: CGImage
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
      guard let part = original.cropping(to: rect) else { throw CocoaError(.fileReadCorruptFile) }
      let area = CIImage(cgImage: part)
      let blurred = area.clampedToExtent().applyingGaussianBlur(sigma: max(8, stroke * 1.6))
      guard let patch = Self.filters.createCGImage(blurred, from: area.extent) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      mark.blurred = patch
    }
    marks.append(mark)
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
    for mark in marks { mark.draw(in: ctx, stroke: stroke) }
    draft?.draw(in: ctx, stroke: stroke)
    ctx.restoreGState()
  }

  func save(to history: History, format: Format, quality: Double, scale: Double) throws -> Incoming {
    guard (0...1).contains(quality), scale > 0, scale <= 1 else { throw CocoaError(.fileWriteUnknown) }
    let size = size(scale: scale)
    guard format.accepts(size) else { throw CocoaError(.fileWriteUnknown) }
    let bounds = CGRect(origin: .zero, size: size)
    let width = Int(size.width), height = Int(size.height)
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    var space = original.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? srgb
    #if TRAY_WEBP
      if format == .webp { space = srgb }
    #endif
    guard let image = original.cropping(to: crop),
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
    let stem = name.utf8.count < 224 ? name : "Image"
    guard let file = history.store(name: "\(stem) copy.\(format.ext)", write: { url in
      #if TRAY_WEBP
        if format == .webp {
          try Self.writeWebP(ctx, quality: quality, to: url)
          return
        }
      #endif
      let type = format == .png ? UTType.png : UTType.jpeg
      guard let result = ctx.makeImage(),
        let writer = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
      else { throw CocoaError(.fileWriteUnknown) }
      let options: [CFString: Any] = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
      CGImageDestinationAddImage(writer, result, options as CFDictionary)
      guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
    }) else { throw CocoaError(.fileWriteUnknown) }
    guard let preview = file.thumbnail() else {
      history.discard(file)
      throw CocoaError(.fileWriteUnknown)
    }
    return Incoming(file: file, image: preview)
  }

  #if TRAY_WEBP
    private static func writeWebP(_ ctx: CGContext, quality: Double, to url: URL) throws {
      guard let pixels = ctx.data else { throw CocoaError(.fileWriteUnknown) }
      // Core Graphics uses premultiplied RGBA. WebP expects straight color channels.
      var buffer = vImage_Buffer(data: pixels, height: UInt(ctx.height), width: UInt(ctx.width),
                                rowBytes: ctx.bytesPerRow)
      var output: UnsafeMutableRawPointer?
      guard vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, 0) == kvImageNoError else {
        throw CocoaError(.fileWriteUnknown)
      }
      let count = encodeWebP(pixels, Int32(ctx.width), Int32(ctx.height), Int32(ctx.bytesPerRow),
                             Float(quality * 100), &output)
      guard let output, count > 0 else { throw CocoaError(.fileWriteUnknown) }
      defer { freeWebP(output) }
      try Data(bytesNoCopy: output, count: count, deallocator: .none).write(to: url, options: .withoutOverwriting)
    }
  #endif
}
