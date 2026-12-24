import AppKit
import Foundation

@main struct Watch {
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let mac = root.appendingPathComponent("Desktop", isDirectory: true)
    let drop = root.appendingPathComponent("Downloads", isDirectory: true)
    for folder in [mac, drop] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    defer { try? fm.removeItem(at: root) }
    let data = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 1206, pixelsHigh: 2622, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
    try data.write(to: drop.appendingPathComponent("IMG_1111.png"))
    let movie = Data("movie".utf8)
    let oldMovie = mac.appendingPathComponent("Screen Recording previous.mov")
    try movie.write(to: oldMovie)
    for i in 0..<32 {
      let url = mac.appendingPathComponent("Report \(i).txt")
      try Data("report".utf8).write(to: url)
      try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1000 + i))],
                           ofItemAtPath: url.path)
    }
    for name in [".hidden", "unfinished.zip.part", "browser.crdownload", "~$Report.doc", "work.tmp"] {
      try data.write(to: drop.appendingPathComponent(name))
    }
    let zip = drop.appendingPathComponent("finished.zip")
    try Data().write(to: zip)
    try fm.createSymbolicLink(at: drop.appendingPathComponent("shortcut"), withDestinationURL: mac)
    let gate = DispatchSemaphore(value: 0)
    let removed = DispatchSemaphore(value: 0)
    let found = DispatchSemaphore(value: 0)
    var baseline = [[String]]()
    var recent = [String]()
    var results = [[Incoming]]()
    var revealed = Set<Original>()
    let watcher = Intake(
      folders: Folders(mac: mac, downloads: drop), unavailable: { _ in fatalError("unavailable") },
      removed: { _ in removed.signal() },
      receivedDrop: { files, _ in revealed.formUnion(files) },
      baseline: { baseline.append($0.map(\.lastPathComponent)) },
      recent: { urls in
        recent += urls.map(\.lastPathComponent)
        if recent.count >= 3 { found.signal() }
      }
    ) { items, phone in
      print("delivered", items.count, phone, items.map { $0.file.url.lastPathComponent })
      results.append(items)
      gate.signal()
    }
    watcher.start { gate.signal() }
    precondition(gate.wait(timeout: .now() + 3) == .success)
    let expected = [oldMovie.lastPathComponent] + (3..<32).reversed().map { "Report \($0).txt" }
    precondition(baseline == [expected, ["IMG_1111.png"]])
    let folder = mac.appendingPathComponent("Workspace", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    try data.write(to: folder.appendingPathComponent("nested.png"))
    try data.write(to: mac.appendingPathComponent("photo.jpg"))
    try data.write(to: drop.appendingPathComponent("not-ready.download"))
    precondition(rename(drop.appendingPathComponent("unfinished.zip.part").path, zip.path) == 0)
    precondition(found.wait(timeout: .now() + 3) == .success)
    precondition(recent.sorted() == ["Workspace", "finished.zip", "photo.jpg"])
    print("PASS sorted per-folder baseline, folder, image, finished ZIP, no nested or temporary items")
    func reveal(_ name: String, data: Data, signal: DispatchSemaphore) throws {
      let hidden = root.appendingPathComponent(name)
      let published = mac.appendingPathComponent(name)
      try data.write(to: hidden)
      precondition(chflags(hidden.path, UInt32(UF_HIDDEN)) == 0)
      try fm.moveItem(at: hidden, to: published)
      precondition(signal.wait(timeout: .now() + 0.2) == .timedOut)
      precondition(chflags(published.path, 0) == 0)
      precondition(signal.wait(timeout: .now() + 2) == .success)
    }
    let visibleMovie = mac.appendingPathComponent("Screen Recording finished.mov")
    try movie.write(to: visibleMovie, options: .atomic)
    precondition(found.wait(timeout: .now() + 2) == .success)
    precondition(recent.last == visibleMovie.lastPathComponent)
    try reveal("Screen Recording hidden.mov", data: movie, signal: found)
    precondition(recent.last == "Screen Recording hidden.mov")
    for name in ["Screen Recording delayed.mov", "Notes.txt"] {
      let saved = mac.appendingPathComponent(name)
      try Data().write(to: saved)
      let writer = try FileHandle(forWritingTo: saved)
      precondition(found.wait(timeout: .now() + 0.2) == .timedOut)
      try writer.write(contentsOf: movie)
      try writer.close()
      precondition(found.wait(timeout: .now() + 2) == .success)
      precondition(recent.last == name)
    }
    precondition(recent.count == 7 && results.isEmpty)
    print("PASS startup, visible, revealed and in-place recordings in Files only")
    let file = mac.appendingPathComponent("Screenshot 01.png")
    try data.prefix(8).write(to: file)
    Thread.sleep(forTimeInterval: 0.22)
    precondition(results.isEmpty)
    try data.write(to: file, options: .atomic)
    try data.write(to: mac.appendingPathComponent("unrelated.png"))
    precondition(gate.wait(timeout: .now() + 3) == .success)
    func mark(_ url: URL, _ key: String, _ value: String) {
      precondition(setxattr(url.path, key, value, value.utf8.count, 0, 0) == 0)
    }
    let other = mac.appendingPathComponent("localized.png")
    try data.write(to: other)
    mark(other, "com.apple.metadata:kMDItemIsScreenCapture", "1")
    precondition(gate.wait(timeout: .now() + 3) == .success)
    for i in [3, 2, 1, 4] {
      let url = drop.appendingPathComponent("IMG_300\(i).png")
      try data.write(to: url, options: .atomic)
      if i == 4 { mark(url, "com.apple.quarantine", "0081;123;Safari;id") }
      Thread.sleep(forTimeInterval: 0.07)
    }
    precondition(gate.wait(timeout: .now() + 4) == .success)
    precondition(results.map(\.count) == [1, 1, 3])
    precondition(results.last!.first!.file.url.lastPathComponent == "IMG_3001.png")
    precondition(revealed.isEmpty)
    let pdf = root.appendingPathComponent("Transfer 1.pdf")
    try Data("test".utf8).write(to: pdf)
    mark(pdf, "com.apple.quarantine", "0081;123;AirDrop;id")
    try fm.moveItem(at: pdf, to: drop.appendingPathComponent(pdf.lastPathComponent))
    let late = drop.appendingPathComponent("late.txt")
    try Data("late".utf8).write(to: late)
    Thread.sleep(forTimeInterval: 0.04)
    mark(late, "com.apple.quarantine", "0081;123;sharingd;id")
    for i in 1...8 {
      let temp = root.appendingPathComponent("custom\(i).png")
      try data.write(to: temp)
      mark(temp, "com.apple.quarantine", "0081;123;sharingd;id")
      try fm.moveItem(at: temp, to: drop.appendingPathComponent(temp.lastPathComponent))
    }
    precondition(gate.wait(timeout: .now() + 4) == .success)
    precondition(results.map(\.count) == [1, 1, 3, 8])
    precondition(revealed.count == 10 && revealed.allSatisfy(\.current))
    precondition(revealed.contains { $0.url.pathExtension == "pdf" })
    for item in results.last! {
      precondition(revealed.contains(item.file))
      let untouched = try Data(contentsOf: item.file.url)
      precondition(untouched == data)
    }
    print("PASS only tagged AirDrops trigger Finder handling, including PDF, image batch intact")
    let gif = NSBitmapImageRep(data: data)!.representation(using: .gif, properties: [:])!
    let burst = ["Localized.gif", "Screenshot 02.png", "Screenshot 03.png", "Screenshot 04.png"]
    let staged = root.appendingPathComponent(burst[0])
    try gif.write(to: staged)
    mark(staged, "com.apple.metadata:kMDItemIsScreenCapture", "1")
    let shared = Folders(mac: root, downloads: root)
    precondition(shared.classify(staged, in: root, settled: false) == .mac)
    let untagged = root.appendingPathComponent("Screenshot 05.png")
    precondition(shared.classify(untagged, in: root, settled: false) == nil)
    precondition(shared.classify(untagged, in: root, settled: true) == .mac)
    let start = ProcessInfo.processInfo.systemUptime
    try fm.moveItem(at: staged, to: mac.appendingPathComponent(burst[0]))
    for name in burst.dropFirst() {
      try data.write(to: mac.appendingPathComponent(name), options: .atomic)
    }
    for _ in burst { precondition(gate.wait(timeout: .now() + 3) == .success) }
    let captures = results.suffix(burst.count)
    precondition(captures.allSatisfy { $0.count == 1 })
    precondition(Set(captures.map { $0[0].file.url.lastPathComponent }) == Set(burst))
    print("PASS rapid captures and tagged GIF in", ProcessInfo.processInfo.systemUptime - start, "seconds")
    try reveal("Screenshot 06.png", data: data, signal: gate)
    precondition(results.last?.first?.file.url.lastPathComponent == "Screenshot 06.png")
    for key in ["kMDItemScreenCaptureType", "kMDItemScreenCaptureGlobalRect"] {
      let capture = mac.appendingPathComponent("\(key).png")
      try data.write(to: capture)
      Thread.sleep(forTimeInterval: 0.12)
      mark(capture, "com.apple.metadata:\(key)", "1")
      precondition(gate.wait(timeout: .now() + 2) == .success)
      precondition(results.last?.first?.file.url.lastPathComponent == capture.lastPathComponent)
    }
    try data.write(to: mac.appendingPathComponent("Screenshot.png"))
    precondition(gate.wait(timeout: .now() + 2) == .success)
    print("PASS temporarily hidden save, delayed capture metadata, and date-free filename")
    try fm.removeItem(at: file)
    precondition(removed.wait(timeout: .now() + 2) == .success)
    precondition(gate.wait(timeout: .now() + 0.6) == .timedOut)
    watcher.stop()
    print(
      "PASS baseline, filtering, partial write, atomic replacement, xattrs, AirDrop grouping, deletion"
    )
  }
}
