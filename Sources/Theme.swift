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
  fileprivate var handle: [Int] {
    switch self {
    case .standard: [0x19191b, 0x121213]
    case .glacier: [0xc9f0ff, 0x58b5ff, 0x0c92ff, 0x64ddff]
    case .midnight: [0x34537a, 0x172e50, 0x0d1a30]
    case .sunset: [0xffe3aa, 0xffae83, 0xff91a1]
    case .sage: [0xdcf6be, 0x9cdab7, 0x7acbb5]
    case .espresso: [0x795032, 0x59382a, 0x33241e]
    }
  }
  fileprivate var lip: [Int] {
    switch self {
    case .standard: [0x444447, 0x222224, 0x141415]
    case .glacier: [0xd7f7ff, 0x75c1ff, 0x0d95ff, 0x79e7ff]
    case .midnight: [0x486896, 0x1a3458, 0x10223e]
    case .sunset: [0xffebbb, 0xffba92, 0xff97a9]
    case .sage: [0xecffd8, 0xa4e3bd, 0x7ed1bb]
    case .espresso: [0x885c40, 0x603e30, 0x392920]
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

struct HandleSurface<S: Shape>: View {
  let theme: TrayTheme
  let shape: S
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    // The inward curves on the edge tab distort the glass shader at the display boundary.
    let glass = theme == .standard && !(shape is EdgeTabShape) && !solid && contrast != .increased
    let glacier = theme == .glacier
    let rim = LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.16), .white.opacity(0.29)],
                             startPoint: .topLeading, endPoint: .bottomTrailing)
    shape.fill(LinearGradient(colors: theme.handle.map(rgb),
      startPoint: glacier ? .top : .topLeading, endPoint: glacier ? .bottom : .bottomTrailing))
      .opacity(glass ? 0.36 : 1)
      .overlay { Texture(theme: theme).clipShape(shape) }
      .overlay {
        if contrast == .increased {
          shape.stroke(theme == .standard ? Color.white : theme.ink, lineWidth: 1.2)
        } else {
          shape.stroke(rim, lineWidth: 0.68)
        }
      }
      .glassEffect(glass ? .regular : .identity, in: shape)
      .environment(\.colorScheme, theme == .standard || theme.dark ? .dark : .light)
      .compositingGroup()
      .shadow(color: rgb(0x081933).opacity(0.27), radius: 6, y: 4)
      .shadow(color: rgb(0x081933).opacity(0.24), radius: 1.45, y: 1)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct PocketBack: View {
  let theme: TrayTheme
  var body: some View {
    HandleSurface(theme: theme, shape: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .frame(width: 55, height: 39)
  }
}

struct PocketLip: View {
  let theme: TrayTheme
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    let shape = UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 10,
      bottomTrailingRadius: 10, topTrailingRadius: 4, style: .continuous)
    let colors = theme.lip.enumerated().map { index, hex in
      rgb(hex).opacity(index == 0 && !solid && contrast != .increased ? 0.93 : 1)
    }
    let border = contrast == .increased ? (theme == .standard ? Color.white : theme.ink) : .white.opacity(0.48)
    shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
      .overlay { Texture(theme: theme).clipShape(shape) }
      .overlay(shape.strokeBorder(border, lineWidth: contrast == .increased ? 1.2 : 0.6))
      .frame(width: 57, height: 24)
      .shadow(color: .black.opacity(0.32), radius: 1.4, y: -1)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct EdgeTabShape: Shape {
  func path(in rect: CGRect) -> Path {
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: rect.minX + x * rect.width / 51, y: rect.minY + y * rect.height / 83)
    }
    var path = Path()
    path.move(to: point(51, 0))
    path.addCurve(to: point(39, 12), control1: point(51, 7), control2: point(46, 12))
    path.addLine(to: point(20, 12))
    path.addQuadCurve(to: point(0, 32), control: point(0, 12))
    path.addLine(to: point(0, 51))
    path.addQuadCurve(to: point(20, 71), control: point(0, 71))
    path.addLine(to: point(39, 71))
    path.addCurve(to: point(51, 83), control1: point(46, 71), control2: point(51, 76))
    // Filling closes the right edge. Leave it unstroked against the display.
    return path
  }
}

struct EdgeBackground: View {
  let theme: TrayTheme
  var body: some View {
    HandleSurface(theme: theme, shape: EdgeTabShape()).frame(width: 51, height: 83)
  }
}

struct ThemePanel: View {
  let theme: TrayTheme
  var compact = false
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: compact ? 19 : 26, style: .continuous)
    let opaque = compact || solid || contrast == .increased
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
