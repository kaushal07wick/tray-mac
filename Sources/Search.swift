import SwiftUI
import Vision

actor TraySearchIndex {
  static let shared = TraySearchIndex()

  struct Item: Identifiable, Sendable {
    let url: URL
    let shotID: Int?
    let snapshot: Original?
    let phone: Bool
    var id: String { url.path }
    var key: URL { snapshot?.url ?? url }

    init(_ shot: Shot) {
      url = shot.file.url
      shotID = shot.id
      snapshot = shot.stored
      phone = shot.phone
    }
    init(_ url: URL) {
      self.url = url
      shotID = nil
      snapshot = nil
      phone = false
    }
  }

  // OCR, object labels and colors stay in memory, keyed by exact file revision.
  private var cache = [Original: String]()
  private var order = [Original]()

  func search(_ query: String, items: [Item], suggestions: [URL: String] = [:],
              update: @MainActor @Sendable ([Item], Bool) -> Void) async {
    let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map {
      $0.trimmingCharacters(in: CharacterSet(charactersIn: "?!,"))
    }.filter { !$0.isEmpty }
    let stopWords: Set<String> = ["show", "find", "me", "my", "that", "the", "a", "an", "of", "with", "in", "and", "containing"]
    let relevant = terms.filter { !stopWords.contains($0) }
    let words = relevant.isEmpty ? terms : relevant
    guard !words.isEmpty, !Task.isCancelled else { return }
    // Match whole words in conversational searches so “red car” won’t match “credit card”.
    // Plain queries still match partial filenames and OCR substrings.
    func unmatched(_ words: [String], in text: String) -> [String] {
      if terms.count == relevant.count || relevant.isEmpty {
        return words.filter { !text.localizedStandardContains($0) }
      }
      let tokens = Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
      return words.filter { word in
        if word.contains(where: { !$0.isLetter && !$0.isNumber }) { return !text.localizedStandardContains(word) }
        return !tokens.contains(word) && !tokens.contains(word + "s")
      }
    }
    var seen = Set<String>()
    var names = [Item]()
    var matches = [Item]()
    var pending = [(Item, Original, [String])]()
    for item in items where seen.insert(item.id).inserted {
      guard !Task.isCancelled else { return }
      var title = item.url.lastPathComponent + " " + (suggestions[item.key] ?? suggestions[item.url] ?? "")
      if item.shotID != nil { title += item.phone ? " AirDrop image photo" : " screenshot image photo" }
      let remaining = unmatched(words, in: title)
      if remaining.isEmpty {
        names.append(item)
        continue
      }
      guard let image = item.snapshot ?? (Folders.isImage(item.url) ? Original(item.url) : nil)
      else { continue }
      if let text = cache[image] {
        if unmatched(remaining, in: text).isEmpty { matches.append(item) }
      } else {
        pending.append((item, image, remaining))
      }
    }
    await update(names + matches, !pending.isEmpty)
    guard !pending.isEmpty else { return }
    // Wait until typing pauses. A new query or closing the view cancels this task.
    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
    for (item, file, remaining) in pending {
      guard !Task.isCancelled else { return }
      guard let bounded = await describe(file) else { continue }
      if unmatched(remaining, in: bounded).isEmpty {
        matches.append(item)
        await update(names + matches, true)
      }
    }
    if !Task.isCancelled { await update(names + matches, false) }
  }
  func describe(_ file: Original) async -> String? {
    guard !Task.isCancelled, file.current else { return nil }
    if let hit = cache[file] { return hit }
    guard let image = file.thumbnail(limit: 2048), !Task.isCancelled else { return nil }
    var request = RecognizeTextRequest()
    request.recognitionLevel = .fast
    request.minimumTextHeightFraction = 0.005
    let lines = try? await request.perform(on: image)
    guard !Task.isCancelled else { return nil }
    let text = (lines ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    let labels = (try? await ClassifyImageRequest().perform(on: image)) ?? []
    guard !Task.isCancelled, file.current else { return nil }
    var tags = labels.filter { $0.confidence >= 0.16 }.prefix(16).map {
      $0.identifier.replacingOccurrences(of: "_", with: " ")
    }
    if tags.contains("automobile") || tags.contains("sportscar") { tags.append("car") }
    let summary = (tags + Self.colors(image)).joined(separator: " ") + " " + String(decoding: text.utf8.prefix(16_384), as: UTF8.self)
    if cache[file] == nil {
      if order.count == 400 { cache.removeValue(forKey: order.removeFirst()) }
      order.append(file)
    }
    cache[file] = summary
    return summary
  }

  // Sample a tiny sRGB grid so an accent color can match even on a mostly gray page.
  static func colors(_ image: CGImage) -> [String] {
    let n = 32
    guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
      bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
      let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
    var counts = [String: Int]()
    for i in stride(from: 0, to: n * n * 4, by: 4) where bytes[i + 3] > 160 {
      let r = Int(bytes[i]), g = Int(bytes[i + 1]), b = Int(bytes[i + 2])
      let hi = max(r,g,b), delta = hi - min(r,g,b)
      let color: String
      if hi < 40 { color = "black" }
      else if delta < 42 { color = hi > 218 ? "white" : "gray" }
      else {
        let hue = (360 + (hi == r ? 60 * (g-b) / delta :
          hi == g ? 120 + 60 * (b-r) / delta : 240 + 60 * (r-g) / delta)) % 360
        switch hue {
        case 17..<45: color = hi < 170 ? "brown" : "orange"
        case 45..<72: color = "yellow"
        case 72..<160: color = "green"
        case 160..<195: color = "teal"
        case 195..<252: color = "blue"
        case 252..<304: color = "purple"
        case 304..<343: color = "pink"
        default: color = "red"
        }
      }
      counts[color, default: 0] += 1
    }
    return counts.compactMap { $0.value >= 28 ? $0.key : nil }
  }

}

struct TraySearch: View {
  @ObservedObject var m: Model
  @ObservedObject var files: RecentFiles
  @FocusState private var focused: Bool
  @State private var query = ""
  @State private var results = [TraySearchIndex.Item]()
  @State private var searching = false

  private struct Request: Equatable {
    let text: String
    let ids: [Int]
    let urls: [URL]
    let names: [URL: String]
  }

  var body: some View {
    let shots = m.all
    let request = Request(text: query.trimmingCharacters(in: .whitespacesAndNewlines),
                          ids: shots.map(\.id), urls: files.urls, names: m.suggestedNames)
    VStack(spacing: 8) {
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass").accessibilityHidden(true)
        TextField("Names, text, objects or colors", text: $query)
          .textFieldStyle(.plain).focused($focused).autocorrectionDisabled()
        if searching {
          ProgressView().controlSize(.small).accessibilityLabel("Searching image text")
        }
        if !query.isEmpty {
          Button {
            query = ""
            focused = true
          } label: {
            Image(systemName: "xmark.circle.fill").frame(width: 22, height: 26)
          }.buttonStyle(.plain).accessibilityLabel("Clear search")
        }
      }
      .padding(.leading, 10).padding(.trailing, 6).frame(height: 32)
      .background(.black.opacity(m.theme.dark ? 0.22 : 0.055), in: .rect(cornerRadius: 10))
      .overlay {
        RoundedRectangle(cornerRadius: 10).stroke(m.theme.accent.opacity(focused ? 0.65 : 0.15))
          .allowsHitTesting(false)
      }
      .padding(.horizontal, 14).padding(.top, 2)
      if results.isEmpty {
        Text(request.text.isEmpty ? "Try “that screenshot with the red car” or search by filename or image text."
             : searching ? "Looking through images…" : "No matches")
          .foregroundStyle(m.theme.ink.opacity(0.7)).multilineTextAlignment(.center)
          .padding(.horizontal, 28).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(results) { item in
              LibraryRow(m: m, url: item.url, shot: shots.first { $0.id == item.shotID })
            }
          }.padding(.horizontal, 10).padding(.bottom, 14)
        }.id(request.text)
      }
    }
    .font(.system(size: 13)).foregroundStyle(m.theme.ink).tint(m.theme.accent)
    .onAppear { files.add([]); focused = true }
    .task(id: request, priority: .utility) {
      guard !request.text.isEmpty else {
        results = []
        searching = false
        return
      }
      searching = true
      let items = shots.map(TraySearchIndex.Item.init) + request.urls.map(TraySearchIndex.Item.init)
      await TraySearchIndex.shared.search(request.text, items: items, suggestions: request.names) { found, pending in
        guard !Task.isCancelled else { return }
        results = found
        searching = pending
      }
    }
  }
}
