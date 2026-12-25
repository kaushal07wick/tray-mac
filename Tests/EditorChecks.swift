import AppKit
import UniformTypeIdentifiers

@MainActor func checkEditor(root: URL) async throws {
  let suite = "local.TrayEdit." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let history = History(defaults: defaults, directory: root.appending(path: "Edits"))
  let url = root.appending(path: "Markup source.png")
  let canvas = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  canvas.setFillColor(red: 0, green: 0, blue: 1, alpha: 0.5)
  canvas.fill(CGRect(x: 0, y: 0, width: 1200, height: 400))
  canvas.setFillColor(gray: 1, alpha: 1)
  canvas.fill(CGRect(x: 0, y: 400, width: 1200, height: 400))
  canvas.setFillColor(gray: 0, alpha: 1)
  canvas.fill(CGRect(x: 300, y: 550, width: 60, height: 100))
  let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(writer, canvas.makeImage()!, nil)
  precondition(CGImageDestinationFinalize(writer))
  let untouched = try Data(contentsOf: url)
  var edits = ImageEdits(url)!
  precondition(edits.original.width == 1200 && edits.original.height == 800)
  let rotated = root.appending(path: "Rotated source.jpg")
  let jpeg = CGImageDestinationCreateWithURL(rotated as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(jpeg, canvas.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
  precondition(CGImageDestinationFinalize(jpeg))
  precondition(ImageEdits(rotated)?.crop.size == CGSize(width: 800, height: 1200))
  #if TRAY_WEBP
    precondition(!ImageEdits.Format.webp.accepts(CGSize(width: 16_384, height: 10)))
  #endif
  try edits.apply(.init(tool: .arrow, start: CGPoint(x: 120, y: 100), end: CGPoint(x: 250, y: 100)))
  try edits.apply(.init(tool: .highlight, start: CGPoint(x: 140, y: 170), end: CGPoint(x: 240, y: 200)))
  try edits.apply(.init(tool: .blur, start: CGPoint(x: 280, y: 160), end: CGPoint(x: 380, y: 240)))
  try edits.apply(.init(tool: .crop, start: CGPoint(x: 1100, y: 650), end: CGPoint(x: 100, y: 50)))
  try edits.apply(.init(tool: .crop, start: CGPoint(x: 200, y: 100), end: CGPoint(x: 700, y: 400)))
  precondition(edits.crop == CGRect(x: 200, y: 100, width: 500, height: 300))
  edits.undo()
  precondition(edits.crop == CGRect(x: 100, y: 50, width: 1000, height: 600))
  var files = [Original]()
  for format in ImageEdits.Format.allCases {
    let copy = try edits.save(to: history, format: format, quality: 0.88, scale: 0.5)
    files.append(copy.file)
    precondition(copy.file.url != url && copy.file.url.pathExtension == format.ext)
    let payload = Transfer.object(copy.file)!
    precondition(payload.type == UTType(filenameExtension: format.ext)!.identifier)
    if format != .png {
      let compressed = try edits.save(to: history, format: format, quality: 0.15, scale: 0.5)
      precondition(Transfer.object(compressed.file)?.bytes != payload.bytes)
      history.discard(compressed.file)
    }
    let image = NSBitmapImageRep(data: payload.bytes)!
    precondition(image.pixelsWide == 500 && image.pixelsHigh == 300)
    func pixel(_ x: Int, _ y: Int) -> NSColor {
      image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    }
    let alpha = pixel(350, 260)
    precondition(alpha.blueComponent > 0.9)
    if format == .jpeg {
      precondition(alpha.alphaComponent > 0.99 && alpha.redComponent > 0.4)
    } else {
      precondition(abs(alpha.alphaComponent - 0.5) < 0.03 && alpha.redComponent < 0.1)
    }
    let arrow = pixel(40, 25), highlight = pixel(40, 67), blur = pixel(100, 75)
    precondition(arrow.redComponent > arrow.blueComponent + 0.3)
    precondition(highlight.redComponent > highlight.blueComponent + 0.25)
    precondition(blur.redComponent > 0.15 && blur.redComponent < 0.92)
  }
  while !edits.marks.isEmpty { edits.undo() }
  let full = try edits.save(to: history, format: .png, quality: 1, scale: 1)
  precondition(ImageEdits(full.file.url)?.original.width == 1200)
  for format in ImageEdits.Format.allCases {
    let bytes = try edits.encoded(format: format, quality: 0.92, scale: 1)
    let target = bytes.count * 2 / 3
    let capped = try edits.encoded(format: format, quality: 0.92, scale: 1, targetBytes: target)
    precondition(capped.count <= target && NSBitmapImageRep(data: capped) != nil, format.rawValue)
  }
  do {
    _ = try edits.encoded(format: .png, quality: 1, scale: 1, targetBytes: 1)
    fatalError("Encoder ignored an impossible cap")
  } catch CocoaError.fileWriteUnknown {}
  let session = ImageSession(url, page: .convert)
  session.edits = edits
  session.limitKB = 0
  for invalid in ["", "-1", "0", "abc", "999999999999999999999"] {
    session.customKB = invalid
    precondition(session.invalidLimit)
  }
  session.customKB = "10"
  precondition(session.targetBytes == 10_000)
  session.limitKB = 500
  precondition(session.targetBytes == 500_000)
  edits.redact([CGRect(x: 100, y: 70, width: 150, height: 90), CGRect(x: 200, y: 200, width: 30, height: 20)])
  try edits.apply(.init(tool: .blur, start: CGPoint(x: 40, y: 10), end: CGPoint(x: 270, y: 200)))
  let masked = NSBitmapImageRep(cgImage: try edits.analysisImage())
  for (x, y) in [(130, 80), (210, 210)] {
    let pixel = masked.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    precondition(pixel.alphaComponent == 1 && pixel.redComponent == 0 && pixel.blueComponent == 0)
  }
  edits.undo()
  edits.undo()
  precondition(!edits.redacted && edits.marks.isEmpty)
  canvas.clear(CGRect(x: 0, y: 0, width: 1200, height: 800))
  edits.removeBackground(canvas.makeImage()!)
  precondition(edits.cutoutApplied)
  let transparent = NSBitmapImageRep(cgImage: try edits.analysisImage())
  precondition(transparent.colorAt(x: 400, y: 300)?.alphaComponent == 0)
  edits.undo()
  precondition(!edits.cutoutApplied)
  let renamed = try edits.save(to: history, format: .png, quality: 1, scale: 0.25, filename: "Sample page")
  precondition(renamed.file.url.lastPathComponent == "Sample page.png")
  history.discard(renamed.file)
  precondition(ImageIntelligence.sensitive("Contact a@example.com"))
  precondition(ImageIntelligence.sensitive("Phone 555-555-0100"))
  precondition(ImageIntelligence.sensitive("API key or passcode"))
  precondition(!ImageIntelligence.sensitive("Winter landscape"))
  print("PASS target byte limits, custom size validation, opaque redaction, removable cutout and copy name")
  let original = try Data(contentsOf: url)
  precondition(original == untouched && Set(files).count == files.count)
  for file in files + [full.file] { history.discard(file) }
  precondition(Original(url) != nil)
  print("PASS editor crop, undo, arrow, highlight, blur, resize, transparency and \(files.count) formats")
}
