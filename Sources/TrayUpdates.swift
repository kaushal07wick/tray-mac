import SwiftUI

@MainActor final class TrayUpdates: NSObject, ObservableObject {
  private weak var host: Controller?
  @Published private(set) var installing = false
  @Published private(set) var busy = false
  @Published private(set) var title = ""
  @Published private(set) var detail = ""
  @Published private(set) var offer: UpdatePackage?

  init(_ host: Controller) { self.host = host }

  @objc func check() {
    host?.model.update = self
    host?.showPage()
    guard !busy else { return }
    run()
  }

  func dismiss() {
    guard !installing, host?.model.update === self else { return }
    host?.model.update = nil
    host?.closePage()
  }

  func accept() {
    guard let offer, !busy, host?.model.update === self else { return }
    run(offer)
  }

  func present(_ release: UpdatePackage) {
    offer = release
    title = "Tray \(release.version) is available"
    detail = [release.notes, "Tray will build the update on this Mac and reopen."]
      .filter { !$0.isEmpty }.joined(separator: "\n\n")
  }

  private func run(_ release: UpdatePackage? = nil) {
    busy = true
    offer = nil
    detail = ""
    title = release == nil ? "Checking for updates…" : "Downloading update…"
    Task {
      defer { busy = false; installing = false }
      let feed = UpdateFeed()
      do {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
          let number = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
          let build = Int(number) else { throw UpdateError.invalid }
        guard let release else {
          if let available = try await feed.check(version: version, build: build) {
            present(available)
          } else {
            title = "You’re up to date"
            detail = "Tray \(version) is the latest version available."
          }
          return
        }
        let data = try await feed.source(for: release)
        title = "Building Tray \(release.version)…"
        let installer = UpdateInstall(app: Bundle.main.bundleURL, release: release, installedBuild: build)
        installing = true
        try await installer.install(data) { url in
          self.title = "Reopening Tray…"
          return await UpdateInstall.relaunch(url)
        }
        installing = false
        NSApp.terminate(nil)
      } catch {
        title = "Couldn’t update Tray"
        detail = ((error as? UpdateError) ?? .feed).localizedDescription
      }
    }
  }
}

struct UpdateView: View {
  @ObservedObject var updates: TrayUpdates
  let theme: TrayTheme
  var body: some View {
    VStack(spacing: 16) {
      if updates.busy { ProgressView().controlSize(.small) }
      else { Image(systemName: "arrow.triangle.2.circlepath").font(.title).foregroundStyle(theme.accent) }
      Text(updates.title).font(.headline)
      if !updates.detail.isEmpty {
        ScrollView {
          Text(updates.detail).font(.callout).frame(maxWidth: .infinity)
        }
      }
      if !updates.installing {
        HStack(spacing: 20) {
          Button(updates.offer == nil ? "Close" : "Later", action: updates.dismiss)
            .keyboardShortcut(.cancelAction)
          if updates.offer != nil {
            Button("Update & Relaunch", action: updates.accept)
              .foregroundStyle(theme.accent).fontWeight(.semibold)
          }
        }.buttonStyle(Tactile())
      }
    }.multilineTextAlignment(.center).foregroundStyle(theme.ink)
      .padding(24).frame(width: 360, height: 286)
      .background { ThemePanel(theme: theme) }
      .environment(\.colorScheme, theme.dark ? .dark : .light)
  }
}
