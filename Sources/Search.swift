import SwiftUI
import Vision

actor TraySearchIndex {
  static let shared = TraySearchIndex()

  struct Item: Identifiable, Sendable {
    let url: URL
    let shotID: Int?
    let snapshot: Original?
    var id: String { url.path }

    init(_ shot: Shot) {
      url = shot.file.url
      shotID = shot.id
      snapshot = shot.stored
    }
    init(_ url: URL) {
      self.url = url
      shotID = nil
      snapshot = nil
    }
  }

  // Cache only text, keyed by the exact file revision. Never persist recognized text.
  private var cache = [Original: String]()
  private var order = [Original]()

  func search(_ query: String, items: [Item],
              update: @MainActor @Sendable ([Item], Bool) -> Void) async {
    let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !words.isEmpty, !Task.isCancelled else { return }
    var seen = Set<String>()
    var names = [Item]()
    var matches = [Item]()
    var pending = [(Item, Original, [String])]()
    for item in items where seen.insert(item.id).inserted {
      guard !Task.isCancelled else { return }
      let remaining = words.filter { !item.url.lastPathComponent.localizedStandardContains($0) }
      if remaining.isEmpty {
        names.append(item)
        continue
      }
      guard let image = item.snapshot ?? (Folders.isImage(item.url) ? Original(item.url) : nil)
      else { continue }
      if let text = cache[image] {
        if remaining.allSatisfy(text.localizedStandardContains) { matches.append(item) }
      } else {
        pending.append((item, image, remaining))
      }
    }
    await update(names + matches, !pending.isEmpty)
    guard !pending.isEmpty else { return }
    // Wait until typing pauses. A new query or closing the view cancels this task.
    do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
    var request = RecognizeTextRequest()
    request.recognitionLevel = .fast
    request.minimumTextHeightFraction = 0.005
    for (item, file, remaining) in pending {
      guard !Task.isCancelled else { return }
      guard let image = file.thumbnail(limit: 2048), !Task.isCancelled,
        let lines = try? await request.perform(on: image), !Task.isCancelled, file.current
      else { continue }
      let text = lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
      let bounded = String(decoding: text.utf8.prefix(16_384), as: UTF8.self)
      if order.count == 400 { cache.removeValue(forKey: order.removeFirst()) }
      cache[file] = bounded
      order.append(file)
      if remaining.allSatisfy(bounded.localizedStandardContains) {
        matches.append(item)
        await update(names + matches, true)
      }
    }
    if !Task.isCancelled { await update(names + matches, false) }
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
  }

  var body: some View {
    let shots = m.all
    let request = Request(text: query.trimmingCharacters(in: .whitespacesAndNewlines),
                          ids: shots.map(\.id), urls: files.urls)
    VStack(spacing: 8) {
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass").accessibilityHidden(true)
        TextField("Names or text in images", text: $query)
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
        Text(request.text.isEmpty ? "Search files, folders, and image text on this Mac."
             : searching ? "Searching image text…" : "No matches")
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
      await TraySearchIndex.shared.search(request.text, items: items) { found, pending in
        guard !Task.isCancelled else { return }
        results = found
        searching = pending
      }
    }
  }
}
