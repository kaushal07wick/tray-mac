import CryptoKit
import PDFKit
import SwiftUI
import Vision

typealias LibraryItem = TraySearchIndex.Item

enum SmartFolder: String, CaseIterable {
  case shots = "Screenshots", drops = "AirDrop", documents = "Documents", invoices = "Invoices"
  case movies = "Recordings", downloads = "Downloads", archives = "Archives", folders = "Folders"

  var symbol: String {
    switch self {
    case .shots: "macwindow"
    case .drops: "airplayaudio"
    case .documents: "doc.text"
    case .invoices: "receipt"
    case .movies: "film"
    case .downloads: "arrow.down.circle"
    case .archives: "archivebox"
    case .folders: "folder"
    }
  }

  static func groups(_ items: [LibraryItem], downloads: URL?) -> [Self: [LibraryItem]] {
    var result = [Self: [LibraryItem]]()
    for item in items {
      if item.shotID != nil {
        result[item.phone ? .drops : .shots, default: []].append(item)
      } else {
        switch FileIcon(item.url) {
        case .document, .sheet, .slides, .pdf, .book: result[.documents, default: []].append(item)
        case .audio, .video: result[.movies, default: []].append(item)
        case .archive: result[.archives, default: []].append(item)
        case nil: result[.folders, default: []].append(item)
        default: break
        }
      }
      if item.url.deletingLastPathComponent().path == downloads?.path {
        result[.downloads, default: []].append(item)
      }
    }
    return result
  }
}

enum LibraryScan {
  struct Group: Identifiable {
    let title: String
    var items: [LibraryItem]
    var id: String { title + items[0].key.path }
  }

  static func invoices(_ items: [LibraryItem]) async -> [LibraryItem] {
    func matches(_ text: String) -> Bool {
      ["invoice", "receipt", "bill of sale", "amount due", "tax payable"].contains(where: text.localizedStandardContains)
    }
    var found = [LibraryItem]()
    for item in items {
      guard !Task.isCancelled else { break }
      if item.url.hasDirectoryPath { continue }
      if matches(item.url.lastPathComponent) { found.append(item); continue }
      guard let file = item.snapshot ?? Original(item.url) else { continue }
      if Folders.isImage(item.url) {
        if let text = await TraySearchIndex.shared.describe(file), matches(text) { found.append(item) }
      } else if ["txt", "csv", "md"].contains(item.url.pathExtension.lowercased()), file.size <= 262_144,
                let text = try? String(contentsOf: item.url, encoding: .utf8), matches(text) {
        found.append(item)
      // shortcut: check the first two pages of smaller PDFs, expand if long invoices are missed.
      } else if item.url.pathExtension.lowercased() == "pdf", file.size < 32_000_000,
        let pdf = PDFDocument(url: item.url), !pdf.isLocked,
        (0..<min(2, pdf.pageCount)).contains(where: { matches(pdf.page(at: $0)?.string ?? "") }) {
        found.append(item)
      }
    }
    return found
  }

  private static func digest(_ file: Original) throws -> SHA256.Digest? {
    guard file.current else { return nil }
    let input = try FileHandle(forReadingFrom: file.url)
    defer { try? input.close() }
    var hash = SHA256()
    while let data = try input.read(upToCount: 1_048_576), !data.isEmpty {
      try Task.checkCancellation()
      hash.update(data: data)
    }
    return file.current ? hash.finalize() : nil
  }

  static func duplicates(_ items: [LibraryItem]) async -> [Group] {
    let files = items.compactMap { item in (item.snapshot ?? Original(item.url)).map { (item, $0) } }
    let sizes = Dictionary(grouping: files, by: { $0.1.size }).mapValues(\.count)
    var identical = [SHA256.Digest: [LibraryItem]]()
    var prints = [FeaturePrintObservation]()
    var similar = [[LibraryItem]]()
    let request = GenerateImageFeaturePrintRequest()
    for (item, file) in files {
      guard !Task.isCancelled else { return [] }
      if sizes[file.size, default: 0] > 1, let digest = try? digest(file) {
        identical[digest, default: []].append(item)
        if identical[digest, default: []].count > 1 { continue }
      }
      guard item.shotID != nil || Folders.isImage(item.url), let image = file.thumbnail(limit: 512),
        let feature = try? await request.perform(on: image), file.current else { continue }
      // Compare to each group's first image to avoid chaining unrelated edits.
      if let i = prints.firstIndex(where: { ((try? feature.distance(to: $0)) ?? 1) < 0.18 }) {
        similar[i].append(item)
      } else {
        prints.append(feature)
        similar.append([item])
      }
    }
    let equal = identical.values.filter { $0.count > 1 }.sorted { $0[0].id < $1[0].id }
    return equal.map { Group(title: "Identical files", items: $0) }
      + similar.filter { $0.count > 1 }.map { Group(title: "Similar images", items: $0) }
  }
}

struct LibraryBrowser: View {
  @ObservedObject var m: Model
  @ObservedObject var files: RecentFiles
  let page: WorkPage
  @Binding var folder: SmartFolder?
  @State private var results: [LibraryScan.Group]?

  private struct Request: Equatable {
    let urls: [URL]
    let ids: [Int]
    let folder: SmartFolder?
    let page: WorkPage
  }

  var body: some View {
    let shots = m.all
    let request = Request(urls: files.urls, ids: shots.map(\.id), folder: folder, page: page)
    ScrollView {
      LazyVStack(spacing: 4) {
        if page == .folders && folder == nil {
          ForEach(SmartFolder.allCases, id: \.self) { choice in
            Button { withAnimation(m.small) { folder = choice } } label: {
              HStack(spacing: 10) {
                Image(systemName: choice.symbol).foregroundStyle(m.theme.accent).frame(width: 24)
                Text(choice.rawValue)
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
              }.padding(.horizontal, 12).frame(height: 41)
                .background(m.theme.ink.opacity(0.05), in: .rect(cornerRadius: 12))
            }
          }
        } else if let results {
          if results.isEmpty {
            Label(page == .duplicates ? "No matches found" : "No matching items", systemImage: "tray")
              .foregroundStyle(m.theme.ink.opacity(0.75)).padding(.top, 36)
          }
          ForEach(results) { group in
            if !group.title.isEmpty {
              Text("\(group.title) · \(group.items.count)").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(m.theme.accent).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.top, 10)
            }
            ForEach(group.items, id: \.key) { item in
              LibraryRow(m: m, url: item.url, shot: shots.first { $0.id == item.shotID })
            }
          }
        } else {
          ProgressView("Checking locally…").controlSize(.small).padding(.top, 36)
        }
      }.padding(.horizontal, 12).padding(.bottom, 12)
    }.task(id: request, priority: .utility) {
      results = nil
      guard folder != nil || page == .duplicates else { return }
      let images = shots.map(LibraryItem.init)
      let paths = Set(images.map(\.url))
      let items = images + files.urls.filter { !paths.contains($0) }.map(LibraryItem.init)
      let next: [LibraryScan.Group]
      if let folder {
        let matches: [LibraryItem]
        if folder == .invoices { matches = await LibraryScan.invoices(items) }
        else { matches = SmartFolder.groups(items, downloads: m.host?.folders.downloads)[folder] ?? [] }
        next = matches.isEmpty ? [] : [LibraryScan.Group(title: "", items: matches)]
      } else { next = await LibraryScan.duplicates(items) }
      if !Task.isCancelled { results = next }
    }
  }
}
