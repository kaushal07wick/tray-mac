import AppKit
import AVFoundation
import UniformTypeIdentifiers

@MainActor func checkBatch(root: URL) async throws {
  let fm = FileManager.default
  let id = root.appending(path: "Batch tests", directoryHint: .isDirectory)
  let input = id.appending(path: "Sources", directoryHint: .isDirectory)
  try fm.createDirectory(at: input, withIntermediateDirectories: true)
  let downloads = id.appending(path: "Downloads", directoryHint: .isDirectory)
  let exports = downloads.appending(path: "Tray Exports")
  let second = input.appending(path: "Second", directoryHint: .isDirectory)
  try fm.createDirectory(at: second, withIntermediateDirectories: false)
  func fixture(_ url: URL, _ width: Int, _ height: Int, _ red: CGFloat) throws {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: red, green: 0, blue: 1 - red, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let writer = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(writer))
  }
  let images = [input, second].map { $0.appending(path: "Item.png") }
  try fixture(images[0], 1800, 400, 1)
  try fixture(images[1], 900, 500, 0)
  let original = try images.map { try Data(contentsOf: $0) }
  func render(_ plan: BatchPlan, _ items: [URL]) async throws -> [URL] {
    try await plan.run(items, in: downloads) { _ in }
  }
  let renamed = try await render(BatchPlan(action: .rename, prefix: "Test"), images)
  precondition(renamed.map(\.lastPathComponent) == ["Test 01.png", "Test 02.png"])
  let copies = try renamed.map { try Data(contentsOf: $0) }
  precondition(copies == original)
  let repeated = try await render(BatchPlan(action: .rename, prefix: "Test"), images.reversed())
  let previous = try renamed.map { try Data(contentsOf: $0) }
  precondition(repeated.first != renamed.first && previous == original)
  let converted = try await render(BatchPlan(format: .jpeg, scale: 0.5), images)
  precondition(converted.map(\.lastPathComponent) == ["Item.jpg", "Item 2.jpg"])
  precondition(ImageEdits(converted[0])!.original.width == 900)
  let online = try await render(.web, images)
  precondition(online[0].pathExtension == BatchPlan.web.format.ext && ImageEdits(online[0])!.original.width == 1600)
  for horizontal in [false, true] {
    let stitched = try await render(BatchPlan(action: .stitch, horizontal: horizontal), images)
    let bitmap = NSBitmapImageRep(data: try Data(contentsOf: stitched[0]))!
    precondition(bitmap.pixelsWide == (horizontal ? 2700 : 1800) && bitmap.pixelsHigh == (horizontal ? 500 : 900))
    precondition(bitmap.colorAt(x: 200, y: 200)!.usingColorSpace(.sRGB)!.redComponent > 0.98)
    precondition(bitmap.colorAt(x: horizontal ? 2000 : 900, y: horizontal ? 200 : 650)!.usingColorSpace(.sRGB)!.blueComponent > 0.98)
  }
  let linked = second.appending(path: "external")
  try fm.createSymbolicLink(at: linked, withDestinationURL: images[0])
  let zipped = try await render(BatchPlan(action: .zip), [images[0], second])
  let unzip = Process()
  unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
  let unpacked = id.appending(path: "Unpacked")
  unzip.arguments = ["-q", zipped[0].path, "Item.png", "Second/Item.png", "-d", unpacked.path]
  try unzip.run()
  unzip.waitUntilExit()
  precondition(unzip.terminationStatus == 0)
  let unzipped = try ["Item.png", "Second/Item.png"].map { try Data(contentsOf: unpacked.appending(path: $0)) }
  let peek = Process()
  peek.executableURL = unzip.executableURL
  peek.arguments = ["-p", zipped[0].path, "Second/external"]
  let pipe = Pipe()
  peek.standardOutput = pipe
  try peek.run()
  let link = pipe.fileHandleForReading.readDataToEndOfFile()
  peek.waitUntilExit()
  precondition(unzipped == original && link == Data(images[0].path.utf8))
  let before = try fm.contentsOfDirectory(atPath: exports.path).sorted()
  for (plan, items) in [(BatchPlan(action: .rename, prefix: "../no"), images), (BatchPlan(action: .zip), [downloads]),
                        (BatchPlan(action: .zip), [linked]), (BatchPlan(), [images[0], zipped[0]])] {
    do {
      _ = try await render(plan, items)
      fatalError("Unsafe or invalid export")
    } catch {}
  }
  let after = try fm.contentsOfDirectory(atPath: exports.path).sorted()
  let sources = try images.map { try Data(contentsOf: $0) }
  precondition(before == after && sources == original)
  print("PASS batch conversion, resize, web workflow, ordered stitching, ZIP folders, links, naming and cleanup")

  let suite = "local.TrayBatch." + UUID().uuidString
  let board = NSPasteboard(name: .init(suite))
  let host = Controller()
  host.preferences = UserDefaults(suiteName: suite)!
  host.folders = Folders(mac: input, downloads: downloads)
  host.model.host = host
  host.model.clipboard = board
  defer {
    board.releaseGlobally()
    host.preferences.removePersistentDomain(forName: suite)
  }
  let job = ExportJob()
  job.start(host.model, autoCopy: true) { _, _ in online }
  for _ in 0..<100 where job.running { try await Task.sleep(for: .milliseconds(20)) }
  precondition(!job.running && board.pasteboardItems?.count == online.count)
  precondition(host.recentFiles.urls.map(\.path) == online.map(\.path))
  job.start(host.model, autoCopy: true) { _, _ in [online[0]] }
  board.clearContents()
  board.setString("Newer clipboard", forType: .string)
  for _ in 0..<100 where job.running { try await Task.sleep(for: .milliseconds(20)) }
  precondition(!job.running && board.string(forType: .string) == "Newer clipboard")
  print("PASS batch Files registration and workflow copy preserves newer clipboard")

  // FFmpeg only generates the local silent fixture. App exports use AVFoundation and ImageIO.
  let ffmpeg = "/opt/homebrew/bin/ffmpeg"
  guard fm.isExecutableFile(atPath: ffmpeg) else {
    print("SKIP video fixture requires FFmpeg")
    return
  }
  let url = input.appending(path: "Clip.mov")
  let writer = Process()
  writer.executableURL = URL(fileURLWithPath: ffmpeg)
  writer.arguments = ["-loglevel", "error", "-nostdin", "-n", "-f", "lavfi", "-i",
    "testsrc2=size=240x180:rate=20:duration=1", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo:d=1",
    "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", url.path]
  try writer.run()
  writer.waitUntilExit()
  precondition(writer.terminationStatus == 0)
  let clip = try await VideoSource.read(url)
  let still = try await clip.preview(at: 0.35)
  precondition(still.width == 240 && clip.hasAudio)
  for mode in VideoSource.Mode.allCases {
    let output = try await clip.export(mode, from: 0.2, to: 0.8, in: downloads) { _ in }[0]
    if mode == .gif {
      let source = CGImageSourceCreateWithURL(output as CFURL, nil)!
      precondition(CGImageSourceGetCount(source) == 6)
    } else {
      let movie = AVURLAsset(url: output)
      let length = try await movie.load(.duration).seconds
      let videos = try await movie.loadTracks(withMediaType: .video)
      let audio = try await movie.loadTracks(withMediaType: .audio)
      precondition(abs(length - 0.6) < 0.12 && videos.isEmpty == (mode == .audio) && !audio.isEmpty)
    }
  }
  precondition(clip.file.current)
  print("PASS native video preview, trim, compression, GIF and audio extraction")
}
