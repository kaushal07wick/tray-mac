import AppKit
import CoreText
import ImageIO

@MainActor func checkSearch(root: URL) async throws {
  typealias Item = TraySearchIndex.Item
  let base = root.appending(path: UUID().uuidString)
  let folder = base.appending(path: "Café Designs", directoryHint: .isDirectory)
  let archive = base.appending(path: "Receipts.zip")
  let capture = base.appending(path: "Screenshot June.png")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  try Data().write(to: archive)

  func write(_ text: String) -> Shot {
    let context = CGContext(data: nil, width: 960, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 960, height: 240))
    context.textPosition = CGPoint(x: 50, y: 90)
    let line = NSAttributedString(string: text, attributes: [
      .font: NSFont.boldSystemFont(ofSize: 74), .foregroundColor: NSColor.black,
    ])
    CTLineDraw(CTLineCreateWithAttributedString(line), context)
    let writer = CGImageDestinationCreateWithURL(capture as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(writer))
    let file = Original(capture)!
    return Shot(Incoming(file: file, image: file.thumbnail()!), id: 9, phone: false)
  }

  let index = TraySearchIndex()
  let shot = write("SILVER ORCHARD")
  let items = [Item(shot), Item(capture), Item(folder), Item(archive)]
  var found = [Item]()
  var scanned = false
  func search(_ text: String, in records: [Item]) async {
    found = []
    scanned = false
    await index.search(text, items: records) { results, pending in
      found = results
      scanned = scanned || pending
    }
  }
  await search("   ", in: items)
  precondition(!scanned && found.isEmpty)
  await search("June", in: items)
  precondition(!scanned && found.map(\.shotID) == [shot.id])
  let cancelled = Task { await search("orchard", in: items) }
  cancelled.cancel()
  await cancelled.value
  precondition(!scanned && found.isEmpty)
  await search("oRCharD", in: items)
  precondition(scanned && found.map(\.shotID) == [shot.id], "Vision missed the generated text")
  await search("  June SILVER ", in: items)
  precondition(!scanned && found.map(\.shotID) == [shot.id])
  await search("cafe", in: items)
  precondition(!scanned && found.map(\.url) == [folder])
  await search("ZIP", in: items)
  precondition(found.map(\.url) == [archive])
  _ = write("WINTER MEADOW")
  await search("orchard", in: [Item(capture)])
  precondition(scanned && found.isEmpty)
  await search("meadow", in: [Item(capture)])
  precondition(!scanned && found.map(\.url) == [capture])
  print("PASS file and folder search, on-device OCR, cancellation, deduplication and cache invalidation")
}
