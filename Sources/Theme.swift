import SwiftUI

enum TrayTheme: String, CaseIterable {
  case standard = "Default"
  case glacier = "Glacier"
  case midnight = "Midnight"
  case sunset = "Sunset"
  case sage = "Sage"
  case espresso = "Espresso"

  static let key = "trayTheme"
  static func read(_ preferences: UserDefaults) -> Self {
    preferences.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .standard
  }

  var dark: Bool { self == .midnight || self == .espresso }
  var ink: Color {
    switch self {
    case .standard: .black
    case .glacier: rgb(0x062446)
    case .midnight: rgb(0xeff5ff)
    case .sunset: rgb(0x471f29)
    case .sage: rgb(0x123b30)
    case .espresso: rgb(0xfff5e7)
    }
  }
  var accent: Color {
    switch self {
    case .standard: actionBlue
    case .glacier: rgb(0x004784)
    case .midnight: rgb(0x99cfff)
    case .sunset: rgb(0x872a22)
    case .sage: rgb(0x0d503c)
    case .espresso: rgb(0xffca92)
    }
  }
  fileprivate var panel: [Int] {
    switch self {
    case .standard: [0xfafafa, 0xeaeaec]
    case .glacier: [0xeaf7ff, 0xafd9ff, 0xd2f4ff]
    case .midnight: [0x203555, 0x131e33, 0x0a1222]
    case .sunset: [0xfff1d9, 0xffd6c1, 0xffbec3]
    case .sage: [0xeff8dd, 0xd3ead7, 0xb3dfcf]
    case .espresso: [0x503828, 0x352622, 0x241b1a]
    }
  }
  fileprivate var capsule: [Int] {
    switch self {
    case .standard: [0x19191b, 0x121213]
    case .glacier: [0xc9f0ff, 0x58b5ff, 0x068cfa, 0x64ddff]
    case .midnight: [0x34537a, 0x172e50, 0x0d1a30]
    case .sunset: [0xffe3aa, 0xffae83, 0xff91a1]
    case .sage: [0xdcf6be, 0x9cdab7, 0x7acbb5]
    case .espresso: [0x795032, 0x59382a, 0x33241e]
    }
  }
}

private func rgb(_ hex: Int) -> Color {
  Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
        blue: Double(hex & 255) / 255)
}

private struct Texture: View {
  let theme: TrayTheme
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    Canvas { context, size in
      guard contrast != .increased else { return }
      var path = Path()
      switch theme {
      case .standard: return
      case .glacier:
        for y in stride(from: CGFloat.zero, to: size.height, by: 3) {
          path.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
        }
        context.fill(path, with: .color(rgb(0x13589e).opacity(0.052)))
      case .midnight:
        for row in 0...Int(size.height / 7) {
          for x in stride(from: row.isMultiple(of: 2) ? CGFloat(2) : 5.5, to: size.width, by: 7) {
            path.addEllipse(in: CGRect(x: x, y: CGFloat(row) * 7, width: 1.3, height: 1.3))
          }
        }
        context.fill(path, with: .color(.white.opacity(0.13)))
      case .sunset:
        let center = CGPoint(x: size.width * 0.76, y: size.height * 1.08)
        for r in stride(from: CGFloat(4), to: hypot(size.width, size.height) + 40, by: 6) {
          path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        }
        context.stroke(path, with: .color(theme.accent.opacity(0.07)), lineWidth: 0.7)
      case .sage:
        for x in stride(from: -size.height, to: size.width, by: 6) {
          path.move(to: CGPoint(x: x, y: 0))
          path.addLine(to: CGPoint(x: x + size.height, y: size.height))
          path.move(to: CGPoint(x: x, y: size.height))
          path.addLine(to: CGPoint(x: x + size.height, y: 0))
        }
        context.stroke(path, with: .color(theme.ink.opacity(0.06)), lineWidth: 0.55)
      case .espresso:
        for x in stride(from: CGFloat(-16), to: size.width + 16, by: 4.5) {
          let grain = min(size.height / 12, 14) * (0.8 + sin(x / 13))
          path.move(to: CGPoint(x: x, y: 0))
          path.addCurve(to: CGPoint(x: x, y: size.height),
                        control1: CGPoint(x: x + grain, y: size.height * 0.34),
                        control2: CGPoint(x: x - grain, y: size.height * 0.67))
        }
        context.stroke(path, with: .color(theme.accent.opacity(0.11)), lineWidth: 0.65)
      }
    }.allowsHitTesting(false)
  }
}

struct ThemeCapsule: View {
  let theme: TrayTheme
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    let glacier = theme == .glacier
    let shape = Capsule(style: .circular)
    shape.fill(LinearGradient(colors: theme.capsule.map(rgb),
      startPoint: glacier ? .top : .topLeading, endPoint: glacier ? .bottom : .bottomTrailing))
      .opacity(theme == .standard && !solid && contrast != .increased ? 0.36 : 1)
      .overlay { if !glacier { Texture(theme: theme) } }
      .overlay(alignment: .top) {
        if glacier {
          shape.fill(LinearGradient(colors: [.white.opacity(0.69), .white.opacity(0.27)],
            startPoint: .top, endPoint: .bottom)).frame(height: 15).padding(.horizontal, 7).padding(.top, 2.5)
        }
      }
      .overlay(shape.strokeBorder(.white.opacity(glacier || contrast == .increased ? 0.75 : 0.34),
                                  lineWidth: glacier ? 1.2 : contrast == .increased ? 1 : 0.7))
      .clipShape(shape)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct ThemePanel: View {
  let theme: TrayTheme
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
    let opaque = solid || contrast == .increased
    ZStack {
      LinearGradient(colors: theme.panel.map(rgb), startPoint: .topLeading, endPoint: .bottomTrailing)
        .opacity(opaque ? 1 : theme.dark ? 0.88 : theme == .standard ? 0.18 : 0.72)
      Texture(theme: theme)
    }
    .clipShape(shape)
    .glassEffect(opaque ? .identity : .regular, in: shape)
    .overlay(shape.strokeBorder(
      contrast == .increased ? theme.ink.opacity(0.6) : .white.opacity(theme.dark ? 0.18 : 0.5),
      lineWidth: contrast == .increased ? 1 : 0.7))
    .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}
