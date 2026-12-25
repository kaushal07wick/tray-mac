import SwiftUI

struct CollectionPicker: View {
  @ObservedObject var m: Model
  @State private var creating = false
  @State private var title = ""
  @FocusState private var editing: Bool

  private func create() {
    m.chooseCollection(title)
    title = ""
    creating = false
  }

  var body: some View {
    HStack(spacing: 8) {
      if creating {
        TextField("New collection on this Mac", text: $title)
          .textFieldStyle(.plain).focused($editing).onSubmit(create)
          .onAppear { editing = true }
        Button("Cancel") { creating = false; title = "" }
        Button("Add", action: create).foregroundStyle(m.theme.accent)
          .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
      } else {
        ScrollViewReader { proxy in
          ScrollView(.horizontal) {
            HStack(spacing: 4) {
              ForEach(m.collections.keys.sorted(), id: \.self) { name in
                let active = name == m.collectionName
                Button { m.chooseCollection(name) } label: {
                  Text(verbatim: name).lineLimit(1).frame(maxWidth: 182)
                    .padding(.horizontal, 10).frame(height: 27)
                    .foregroundStyle(active ? m.theme.accent : m.theme.ink)
                    .background(m.theme.accent.opacity(active ? 0.18 : 0.04), in: Capsule())
                }.id(name).accessibilityAddTraits(active ? .isSelected : [])
                  .help(name == "Quick" ? "Quick clears when you quit" : "Saved on this Mac")
              }
            }
          }.scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(m.collectionName) }
            .onChange(of: m.collectionName) { _, name in proxy.scrollTo(name) }
        }
        if m.collection.isEmpty && m.collectionName != "Quick" {
          Button(action: m.deleteEmptyCollection) {
            Image(systemName: "trash").frame(width: 26, height: 28)
          }.help("Delete empty collection").accessibilityLabel("Delete empty collection")
        }
        Button { creating = true } label: {
          Image(systemName: "plus.circle").font(.system(size: 15)).frame(width: 26, height: 28)
        }.help("New collection").accessibilityLabel("New collection")
      }
    }.font(.system(size: 12, weight: .semibold)).buttonStyle(Tactile())
      .padding(.horizontal, 15).frame(height: 36).padding(.bottom, 5)
  }
}

struct LibraryView: View {
  @ObservedObject var m: Model
  let page: WorkPage
  @State private var folder: SmartFolder?
  private var title: String {
    switch page {
    case .folders: folder?.rawValue ?? "Smart Folders"
    case .duplicates: "Duplicates"
    case .snippets: "Snippets"
    default: "Storage"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Button {
          if folder != nil { folder = nil } else { m.host?.closeWork() }
        } label: {
          Image(systemName: "chevron.left").frame(width: 27, height: 28)
        }.accessibilityLabel("Back")
        Text(title).font(.system(size: 15, weight: .semibold))
        Spacer()
        if m.undoCount > 0 {
          Button { m.undoRemoval() } label: {
            Label("Undo · \(m.undoCount)", systemImage: "arrow.uturn.backward")
          }.foregroundStyle(m.theme.accent).help("Undo last removal (⌘Z)")
        }
        MoreButton(m: m)
      }.padding(.horizontal, 13).frame(height: 48)
      switch page {
      case .folders, .duplicates:
        if let host = m.host {
          LibraryBrowser(m: m, files: host.recentFiles, page: page, folder: $folder)
        }
      case .snippets: SnippetsView(m: m)
      default: StorageView(m: m)
      }
      Spacer(minLength: 0)
    }.foregroundStyle(m.theme.ink).font(.system(size: 13, weight: .medium)).tint(m.theme.accent)
      .buttonStyle(Tactile()).frame(width: 360, height: m.galleryHeight, alignment: .top)
  }
}

private struct SnippetsView: View {
  @ObservedObject var m: Model
  @State private var draft = ""
  @State private var copied: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Save text, links and code on this Mac. Avoid passwords.")
        .font(.system(size: 12)).foregroundStyle(m.theme.ink.opacity(0.76))
      TextEditor(text: $draft).font(.system(size: 13)).scrollContentBackground(.hidden)
        .padding(8).frame(height: 72)
        .background(m.theme.ink.opacity(0.06), in: .rect(cornerRadius: 12))
        .overlay(alignment: .topLeading) {
          if draft.isEmpty {
            Text("Type or paste a snippet…").foregroundStyle(m.theme.ink.opacity(0.62))
              .padding(.horizontal, 13).padding(.top, 8).allowsHitTesting(false).accessibilityHidden(true)
          }
        }.accessibilityLabel("New snippet")
      Button {
        m.saveSnippet(draft)
        draft = ""
      } label: {
        Label(draft.utf8.count > 65_536 ? "Limit 64 KB" : "Save Snippet", systemImage: "bookmark")
          .frame(maxWidth: .infinity).frame(height: 30)
          .background(m.theme.accent.opacity(0.16), in: Capsule())
      }.foregroundStyle(m.theme.accent)
        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.utf8.count > 65_536)
      ScrollView {
        LazyVStack(spacing: 5) {
          ForEach(m.snippets, id: \.self) { text in
            HStack(spacing: 6) {
              Button {
                m.clipboard.prepareForNewContents(with: .currentHostOnly)
                if m.clipboard.setString(text, forType: .string) { copied = text }
                else { m.warn("Couldn’t copy snippet.") }
              } label: {
                HStack {
                  Text(verbatim: text).lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                  Image(systemName: copied == text ? "checkmark" : "square.on.square")
                    .foregroundStyle(m.theme.accent)
                }.contentShape(Rectangle())
              }.help("Copy or drag snippet").onDrag { NSItemProvider(object: text as NSString) }
              Button { m.deleteSnippet(text) } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 26, height: 32)
              }.accessibilityLabel("Remove saved snippet")
            }.padding(.leading, 10).frame(height: 46)
              .background(m.theme.ink.opacity(0.05), in: .rect(cornerRadius: 11))
          }
        }
      }
    }.padding(.horizontal, 17).padding(.bottom, 10)
      .task(id: copied) {
        guard copied != nil else { return }
        try? await Task.sleep(for: .seconds(1))
        if !Task.isCancelled { copied = nil }
      }
  }
}

private struct StorageView: View {
  @ObservedObject var m: Model
  var body: some View {
    let saved = m.all.filter { m.history?.owns($0.stored) == true }
    let bytes = saved.reduce(m.undoBytes) { $0 + $1.stored.size }
    let ready = m.expiredCopies()
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 6) {
          Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            .font(.system(size: 28, weight: .bold, design: .rounded))
          Text("\(saved.count) local copies · \(m.pinned.count) pinned")
          if m.undoBytes > 0 {
            Text("\(ByteCountFormatter.string(fromByteCount: m.undoBytes, countStyle: .file)) held for undo")
          }
          Text("Tray normally keeps \(History.limit) images. Pins and collections can stay longer.")
            .font(.system(size: 12)).foregroundStyle(m.theme.ink.opacity(0.75))
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
          .background(m.theme.accent.opacity(0.13), in: .rect(cornerRadius: 18))
        Text("Auto-clean copies after").fontWeight(.semibold)
        HStack(spacing: 0) {
          ForEach([0, 7, 30, 90], id: \.self) { days in
            let active = m.cleanupDays == days
            Button { m.cleanupDays = days } label: {
              Text(days == 0 ? "Off" : "\(days) days")
                .foregroundStyle(active ? m.theme.accent : m.theme.ink)
                .frame(maxWidth: .infinity).frame(height: 30)
                .background(m.theme.accent.opacity(active ? 0.17 : 0), in: Capsule())
            }.accessibilityAddTraits(active ? .isSelected : [])
          }
        }.padding(3).background(m.theme.ink.opacity(0.06), in: Capsule())
        Text("At launch and on new arrivals, Tray removes expired copies only when their original is still available. Pins and collections are protected.")
          .font(.system(size: 12)).foregroundStyle(m.theme.ink.opacity(0.8))
        if m.cleanupDays > 0 {
          if ready.isEmpty { Text("No expired copies.") }
          else {
            Button { m.dismiss(m.expiredCopies(), undoable: true) } label: {
              Label("Remove expired copies (\(ready.count))", systemImage: "trash")
            }.foregroundStyle(m.theme.accent)
            Text("Undo is available until this removal leaves your history or you quit.")
              .font(.system(size: 11.5))
          }
        }
      }.padding(.horizontal, 18).padding(.bottom, 12)
    }
  }
}
