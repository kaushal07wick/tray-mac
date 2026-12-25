import PDFKit
import Quartz
import SwiftUI

// Use the embeddable view. The shared Quick Look panel would steal focus from Tray.
private struct InlineQuickLook: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> QLPreviewView {
    let view = QLPreviewView(frame: .zero, style: .compact)!
    view.autostarts = false
    view.previewItem = url as NSURL
    return view
  }
  func updateNSView(_ view: QLPreviewView, context: Context) {}
  static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

enum DocumentText {
  static func read(_ url: URL) throws -> String {
    guard let file = Original(url), file.size <= 50_000_000 else { throw CocoaError(.fileReadTooLarge) }
    let text: String
    let ext = url.pathExtension.lowercased()
    if ext == "pdf", let pdf = PDFDocument(url: url), !pdf.isLocked {
      var pages = ""
      for i in 0..<pdf.pageCount {
        if pages.count >= 60_000 { break }
        if let page = pdf.page(at: i)?.string { pages += page + "\n" }
      }
      text = pages
    } else if ["docx", "doc", "rtf", "odt"].contains(ext) {
      let types: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument
      ]
      text = try NSAttributedString(url: url, options: [.documentType: types[ext]!], documentAttributes: nil).string
    } else {
      let input = try FileHandle(forReadingFrom: url)
      defer { try? input.close() }
      let bytes = try input.read(upToCount: 256_000) ?? Data()
      guard !bytes.contains(0) else { throw CocoaError(.fileReadCorruptFile) }
      text = String(decoding: bytes, as: UTF8.self)
    }
    guard file.current else { throw CocoaError(.fileReadUnknown) }
    return String(text.prefix(60_000)).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

struct FilePreview: View {
  @ObservedObject var m: Model
  let url: URL
  let initial: TrayCommand?
  @State private var text: String?
  @State private var failed = false
  @State private var readText = false

  var body: some View {
    VStack(spacing: 0) {
      WorkHeader(m: m, title: m.suggestedNames[url] ?? url.lastPathComponent)
      if readText {
        if let text, !text.isEmpty {
          ImageTextView(m: m, text: text, initial: initial == .summary ? .summary : initial == .translate ? .translate : .text)
            .padding(.horizontal, 14)
        } else if failed || text != nil {
          Text("No readable text found. Try a text document or a PDF with selectable text.")
            .font(.callout).multilineTextAlignment(.center).padding()
            .frame(maxHeight: .infinity)
        } else {
          ProgressView().controlSize(.small).frame(maxHeight: .infinity)
        }
      } else {
        InlineQuickLook(url: url).clipShape(.rect(cornerRadius: 14)).padding(.horizontal, 14)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      HStack(spacing: 16) {
        if readText {
          Button("Preview") { readText = false }
        } else if TrayCommand.summary.available(for: [url]) && FileIcon(url) != .photo {
          Button("Read Text") { readText = true }
        } else if FileIcon(url) == .video {
          Button("Video Tools") { m.host?.openWork(.video(url)) }
        } else if FileIcon(url) == .photo {
          Button("Quick Markup") { m.host?.editImage(url) }
        }
        Spacer()
        Button("Actions") { m.host?.openWork(.commands([url])) }
        Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
      }.foregroundStyle(m.theme.accent).font(.system(size: 13, weight: .semibold))
        .buttonStyle(Tactile()).padding(.horizontal, 20).frame(height: 44)
    }
    .onAppear { readText = initial != nil }
    .task(id: readText) {
      guard readText && text == nil else { return }
      let content = await Task.detached(priority: .userInitiated) { try? DocumentText.read(url) }.value
      guard !Task.isCancelled else { return }
      text = content
      failed = content == nil
    }
  }
}
