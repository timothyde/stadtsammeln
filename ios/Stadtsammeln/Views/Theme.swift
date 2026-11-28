import SwiftUI
import UIKit

/// Farben aus dem Prototyp (`prototyp/Main.dc.html`, `prototyp/Erststart.dc.html`).
/// Systemschrift statt Inter und Space Grotesk.
enum Palette {
  static let team = Color(hex: "#534AB7")
  static let teamDeep = Color(hex: "#3C3489")
  static let teamLight = Color(hex: "#7F77DD")
  static let teamPale = Color(hex: "#AFA9EC")
  static let teamDark = Color(hex: "#26215C")
  static let lavender = Color(hex: "#EEEDFE")
  static let lavenderMuted = Color(hex: "#CECBF6")
  static let rival = Color(hex: "#1D9E75")
  static let rivalPale = Color(hex: "#9FE1CB")
  static let amber = Color(hex: "#BA7517")
  static let amberLight = Color(hex: "#F2C77F")
  static let amberDark = Color(hex: "#854F0B")
  static let toast = Color(hex: "#EF9F27")
  static let toastText = Color(hex: "#412402")
  static let background = Color(hex: "#F7F6F2")
  static let card = Color.white
  static let soft = Color(hex: "#F4F2EC")
  static let mapBackground = Color(hex: "#EFEDE6")
  static let divider = Color(hex: "#EFEDE6")
  static let border = Color(hex: "#E4E1D8")
  static let inputBorder = Color(hex: "#D9D6CC")
  static let segment = Color(hex: "#EAE8E1")
  static let text = Color(hex: "#1B1A24")
  static let muted = Color(hex: "#5F5E5A")
  static let body2 = Color(hex: "#45443F")
  static let placeholder = Color(hex: "#75736E")
  static let tabInactive = Color(hex: "#6B6A66")
  static let error = Color(hex: "#A32D2D")
  static let check = Color(hex: "#0F6E56")
  static let locationDot = Color(hex: "#2F6FE4")
  static let roundBackground = Color(hex: "#141325")
  static let roundMap = Color(hex: "#1E1C33")
  static let ringTrack = Color(hex: "#2E2B4D")
  static let darkMuted = Color(hex: "#9C98C7")
  static let liveDot = Color(hex: "#F09595")
  static let photoBackground = Color(hex: "#0E0D18")
  static let photoFrame = Color(hex: "#24223A")
  static let locked = Color(hex: "#E7E4DB")

  /// Kachelfarben auf der Karte (Hex, weil MapLibre sie als Text bekommt).
  static let tileOpen = "#D9D6CC"
  static let tilePotLow = "#F6E0B9"
  static let tilePotHigh = "#F2C77F"
  static let tileCared = "#B4B2A9"
  static let tileCaredPale = "#CFCDC6"
  static let tileStroke = "#FFFFFF"
  static let tileContested = "#BA7517"
  static let tileSelected = "#1B1A24"
  static let teamLightHex = "#7F77DD"
}

extension Color {
  init(hex: String) {
    self.init(uiColor: UIColor(hex: hex))
  }
}

extension UIColor {
  convenience init(hex: String) {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    var v: UInt64 = 0
    Scanner(string: s).scanHexInt64(&v)
    if s.count == 6 {
      self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    } else {
      self.init(white: 0.8, alpha: 1)
    }
  }
}

// MARK: Sechsecke

/// Sechseck mit Spitze oben, wie `clip-path: polygon(50% 0,100% 25%,100% 75%,50% 100%,0 75%,0 25%)`,
/// mit leicht gerundeten Ecken. Der Radius ist fest in Punkten, damit kleine und große Sechsecke gleich
/// weich wirken; die Web-App rundet mit demselben Wert (`--hex` in `web/src/app.css`).
struct HexShape: Shape {
  var cornerRadius: CGFloat = 2

  func path(in r: CGRect) -> Path {
    let corners = [
      CGPoint(x: r.midX, y: r.minY),
      CGPoint(x: r.maxX, y: r.minY + r.height * 0.25),
      CGPoint(x: r.maxX, y: r.minY + r.height * 0.75),
      CGPoint(x: r.midX, y: r.maxY),
      CGPoint(x: r.minX, y: r.minY + r.height * 0.75),
      CGPoint(x: r.minX, y: r.minY + r.height * 0.25),
    ]
    // Bei 120° Innenwinkel liegt der Bogen 0,58 × Radius vor jeder Ecke. Bei winzigen Sechsecken
    // höchstens bis zur halben Kante, sonst wird es rund.
    let edge = min(r.width / 2, r.height / 2)
    let radius = min(cornerRadius, edge * 0.5 * 3.squareRoot())
    var p = Path()
    guard radius > 0 else {
      p.addLines(corners)
      p.closeSubpath()
      return p
    }
    let last = corners[corners.count - 1]
    p.move(to: CGPoint(x: (last.x + corners[0].x) / 2, y: (last.y + corners[0].y) / 2))
    for i in corners.indices {
      p.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % corners.count], radius: radius)
    }
    p.closeSubpath()
    return p
  }
}

/// Sechseck mit Rand: der Rand ist das äußere Sechseck, die Füllung liegt eingerückt darin.
struct HexBadge: View {
  let fill: Color
  var rim: Color? = nil
  var width: CGFloat = 34
  var inset: CGFloat = 3

  var body: some View {
    ZStack {
      HexShape().fill(rim ?? fill)
      if rim != nil {
        // Innen etwas weniger rund, sonst wird der Rand an den Ecken breiter als an den Kanten.
        HexShape(cornerRadius: 1).fill(fill).padding(inset)
      }
    }
    .frame(width: width, height: width / 0.866)
  }
}

/// Eigener Standort als blauer Punkt mit weißem Rand, der pulsiert.
struct MeDot: View {
  @State private var ping = false

  var body: some View {
    ZStack {
      Circle().fill(Palette.locationDot.opacity(ping ? 0 : 0.55))
        .frame(width: ping ? 54 : 18, height: ping ? 54 : 18)
      Circle().fill(Palette.locationDot).frame(width: 12, height: 12)
        .overlay(Circle().stroke(.white, lineWidth: 3))
    }
    .frame(width: 18, height: 18)
    .onAppear {
      withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { ping = true }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// Feld aus Sechsecken wie im Prototyp, mit festem Zufall, damit es immer gleich aussieht.
struct HexField: View {
  struct Cell: Identifiable {
    let id: Int
    let x: CGFloat
    let y: CGFloat
    let color: Color
    let delay: Double
  }

  let cells: [Cell]
  /// Breite, für die der Prototyp gezeichnet ist. Breitere Bildschirme rücken das Feld in die Mitte.
  var designWidth: CGFloat = 390
  var popIn = false
  @State private var shown = false

  var body: some View {
    GeometryReader { geo in
      let dx = (geo.size.width - designWidth) / 2
      ZStack(alignment: .topLeading) {
        ForEach(cells) { c in
          HexShape().fill(c.color)
            .frame(width: 35.5, height: 41)
            .scaleEffect(!popIn || shown ? 1 : 0.3)
            .opacity(!popIn || shown ? 1 : 0)
            .animation(popIn ? .spring(response: 0.5, dampingFraction: 0.55).delay(c.delay) : nil, value: shown)
            .position(x: c.x + dx, y: c.y)
        }
      }
    }
    .onAppear { shown = true }
    .accessibilityHidden(true)
  }

  /// Zufallsfolge aus dem Prototyp (seed × 16807 mod 2³¹−1).
  struct Random {
    var seed: Int
    mutating func next() -> Double {
      seed = seed * 16807 % 2_147_483_647
      return Double(seed) / 2_147_483_647
    }
  }

  static func hero() -> [Cell] {
    var rnd = Random(seed: 9)
    var out: [Cell] = []
    let dx = 37.5, dy = 31.5
    for row in 0..<10 {
      for col in -1..<11 {
        let cx = Double(col) * dx + (row % 2 == 1 ? dx / 2 : 0) + 8
        let cy = Double(row) * dy + 12
        let d = hypot(cx - 195, (cy - 150) * 1.25)
        let u = rnd.next()
        let f: String
        if d < 55 {
          f = u < 0.55 ? "#7F77DD" : u < 0.8 ? "#AFA9EC" : "#F2C77F"
        } else if d < 140 {
          f = u < 0.22 ? "#7F77DD" : u < 0.36 ? "#1D9E75" : u < 0.46 ? "#F2C77F" : u < 0.56 ? "#AFA9EC"
            : u < 0.64 ? "#9FE1CB" : "#332D7A"
        } else {
          f = u < 0.1 ? "#1D9E75" : u < 0.18 ? "#534AB7" : "#2E2870"
        }
        out.append(Cell(id: out.count, x: cx, y: cy, color: Color(hex: f), delay: d * 3 / 1000))
      }
    }
    return out
  }

  static func near(empty: Bool) -> [Cell] {
    var rnd = Random(seed: empty ? 31 : 13)
    var out: [Cell] = []
    for row in 0..<6 {
      for col in -1..<11 {
        let cx = Double(col) * 37.5 + (row % 2 == 1 ? 18.75 : 0) + 10
        let cy = Double(row) * 31.5 + 8
        let u = rnd.next()
        let f: String
        if empty {
          f = u < 0.7 ? "#D9D6CC" : "#E4E1D8"
        } else if row == 2 && col == 4 {
          f = "#AFA9EC"
        } else {
          f = u < 0.5 ? "#D9D6CC" : u < 0.65 ? "#F6E0B9" : u < 0.75 ? "#F2C77F" : u < 0.87 ? "#CECBF6"
            : u < 0.94 ? "#9FE1CB" : "#B4B2A9"
        }
        out.append(Cell(id: out.count, x: cx, y: cy, color: Color(hex: f), delay: 0))
      }
    }
    return out
  }
}

// MARK: Karten und Knöpfe

struct CardStyle: ViewModifier {
  var padding: CGFloat = 16
  var radius: CGFloat = 16
  func body(content: Content) -> some View {
    content
      .padding(padding)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: radius))
      .overlay(RoundedRectangle(cornerRadius: radius).stroke(Palette.border))
  }
}

extension View {
  func card(padding: CGFloat = 16, radius: CGFloat = 16) -> some View {
    modifier(CardStyle(padding: padding, radius: radius))
  }

  /// Fließtext wie im Prototyp: 14 pt, gedämpft, Zeilenhöhe 1,5.
  func bodyText(_ size: CGFloat = 14, color: Color = Palette.muted) -> some View {
    font(.system(size: size)).foregroundStyle(color).lineSpacing(size * 0.35)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// Kapsel, 54 hoch, 15 pt halbfett. Auf dunklem Grund mit hellem Knopf.
struct PrimaryButtonStyle: ButtonStyle {
  var color: Color = Palette.team
  var textColor: Color = .white
  var height: CGFloat = 54
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: height < 50 ? 14 : 15, weight: .semibold))
      .frame(maxWidth: .infinity, minHeight: height)
      .background(color.opacity(configuration.isPressed ? 0.85 : enabled ? 1 : 0.45), in: Capsule())
      .foregroundStyle(textColor)
      .contentShape(Capsule())
  }
}

/// Weiße Kapsel mit Rand, Text in Marine.
struct SecondaryButtonStyle: ButtonStyle {
  var height: CGFloat = 54
  var border: Color = Palette.inputBorder
  var textColor: Color = Palette.teamDark
  var fill: Color = Palette.card

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: height < 50 ? 14 : 15, weight: .semibold))
      .frame(maxWidth: .infinity, minHeight: height)
      .background(fill.opacity(configuration.isPressed ? 0.7 : 1), in: Capsule())
      .overlay(Capsule().stroke(border))
      .foregroundStyle(textColor)
      .contentShape(Capsule())
  }
}

/// Textlink, 44 hoch, 13 pt in Lila.
struct LinkButtonStyle: ButtonStyle {
  var color: Color = Palette.team
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .medium))
      .foregroundStyle(color.opacity(configuration.isPressed ? 0.6 : 1))
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(Rectangle())
  }
}

/// Kleine Kapsel zur Auswahl, etwa Menge oder Rangliste ja/nein.
struct ChipButtonStyle: ButtonStyle {
  let selected: Bool
  var height: CGFloat = 44
  var onDark = false
  var fullWidth = false
  var fontSize: CGFloat = 14
  var weight: Font.Weight = .medium

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: fontSize, weight: weight))
      .padding(.horizontal, 16)
      .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height)
      .background(background, in: Capsule())
      .overlay(Capsule().stroke(border))
      .foregroundStyle(foreground)
      // Ohne Form zählt bei durchsichtigem Hintergrund nur die Schrift als Tippfläche.
      .contentShape(Capsule())
      .opacity(configuration.isPressed ? 0.8 : 1)
  }

  private var background: Color {
    if onDark { return selected ? Palette.lavender : .clear }
    return selected ? Palette.teamDark : Palette.card
  }

  private var border: Color {
    if onDark { return selected ? Palette.lavender : Palette.team }
    return selected ? Palette.teamDark : Palette.inputBorder
  }

  private var foreground: Color {
    if onDark { return selected ? Palette.teamDark : Palette.lavender }
    return selected ? .white : Palette.text
  }
}

struct BackButton: View {
  var label = "Zurück"
  var color: Color = Palette.text
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "chevron.left")
        .font(.system(size: 19, weight: .semibold))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .foregroundStyle(color)
    .padding(.leading, -10)
    .accessibilityLabel(label)
  }
}

/// Eingabefeld wie im Prototyp: weiß, Rand #D9D6CC, Radius 14.
struct FieldBox<Content: View>: View {
  var height: CGFloat = 52
  var icon: String? = nil
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: 10) {
      if let icon {
        Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Palette.muted)
      }
      content
    }
    .padding(.horizontal, 14)
    .frame(height: height)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.inputBorder))
  }
}

/// Zeile mit Symbol in lavendelfarbenem Kästchen.
struct IconRow: View {
  let icon: String
  let text: String
  var last = false

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 15))
        .foregroundStyle(Palette.team)
        .frame(width: 30, height: 30)
        .background(Palette.lavender, in: RoundedRectangle(cornerRadius: 9))
      Text(text).font(.system(size: 14))
      Spacer(minLength: 0)
    }
    .padding(.vertical, 9)
    .overlay(alignment: .bottom) {
      if !last { Rectangle().fill(Palette.divider).frame(height: 1) }
    }
  }
}

/// Kleine Kachel mit Beschriftung und Wert (Statistik).
struct FactTile: View {
  let label: String
  let value: String
  var valueSize: CGFloat = 18
  var dark = false
  /// Der Wert ist eine Punktzahl: Münze dahinter.
  var coin = false

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.system(size: 11)).foregroundStyle(dark ? Palette.lavenderMuted : Palette.muted)
      (coin ? Text.points(value, size: valueSize) : Text(value))
        .font(.system(size: valueSize, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(dark ? Palette.teamDeep : Palette.card, in: RoundedRectangle(cornerRadius: 14))
    .overlay {
      if !dark { RoundedRectangle(cornerRadius: 14).stroke(Palette.border) }
    }
  }
}

/// Fortschrittsbalken 8 hoch.
struct ProgressBar: View {
  let value: Double
  var track: Color = Palette.teamDeep
  var fill: Color = Palette.teamLight
  var height: CGFloat = 8

  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .leading) {
        Capsule().fill(track)
        Capsule().fill(fill).frame(width: geo.size.width * min(1, max(0, value)))
      }
    }
    .frame(height: height)
    .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1.2), value: value)
  }
}

/// Hinweis, der kurz erscheint und wieder verschwindet.
struct ToastView: View {
  let text: String
  var background: Color = Palette.teamDark
  var foreground: Color = Palette.lavender
  /// Der Text endet mit einer Punktzahl: Münze dahinter.
  var coin = false

  var body: some View {
    (coin ? Text.points(text, size: 15) : Text(text))
      .font(.system(size: 15, weight: .semibold))
      .padding(.horizontal, 20)
      .padding(.vertical, 12)
      .background(background, in: Capsule())
      .foregroundStyle(foreground)
      .transition(.move(edge: .bottom).combined(with: .opacity))
      .accessibilityAddTraits(.isStaticText)
  }
}

/// Markiert, was ohne Entscheidung noch nicht geht.
struct ComingSoonTag: View {
  var body: some View {
    Text("kommt noch")
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(Palette.amberDark)
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .background(Palette.amberLight.opacity(0.45), in: Capsule())
  }
}

// MARK: Formate

enum Format {
  /// „1 Kachel“, „3 Kacheln“.
  static func tiles(_ n: Int) -> String { n == 1 ? "1 Kachel" : "\(n) Kacheln" }

  static let de = Locale(identifier: "de_DE")

  static func minutes(_ seconds: Int) -> String {
    let s = max(0, seconds)
    return String(format: "%d:%02d", s / 60, s % 60)
  }

  static func duration(_ seconds: Int) -> String {
    let s = max(0, seconds)
    let h = s / 3600, m = (s % 3600) / 60
    if h >= 24 { return "\(h / 24) T \(h % 24) Std" }
    if h > 0 { return "\(h) Std \(m) Min" }
    return "\(m) Min"
  }

  /// Zeitspanne aus den Regeln in Worten, etwa „10 Minuten“, „15 Tage“ oder im Dativ „15 Tagen“.
  static func span(_ seconds: Int, dative: Bool = false) -> String {
    let s = max(0, seconds)
    if s >= 86_400, s % 86_400 == 0 {
      let d = s / 86_400
      return d == 1 ? (dative ? "einem Tag" : "einen Tag") : "\(d) " + (dative ? "Tagen" : "Tage")
    }
    if s >= 3600, s % 3600 == 0 {
      let h = s / 3600
      return h == 1 ? (dative ? "einer Stunde" : "eine Stunde") : "\(h) Stunden"
    }
    let m = max(1, s / 60)
    return m == 1 ? (dative ? "einer Minute" : "eine Minute") : "\(m) Minuten"
  }

  static func number(_ value: Double, digits: Int = 1) -> String {
    let f = NumberFormatter()
    f.locale = de
    f.minimumFractionDigits = 0
    f.maximumFractionDigits = digits
    return f.string(from: NSNumber(value: value)) ?? "\(value)"
  }

  /// Ganze Zahl mit Tausenderpunkt: 4.812.
  static func thousands(_ value: Int) -> String {
    let f = NumberFormatter()
    f.locale = de
    f.numberStyle = .decimal
    return f.string(from: NSNumber(value: value)) ?? "\(value)"
  }

  static func percent(_ value: Double?) -> String {
    let v = value ?? 0
    return (v < 10 && v != v.rounded() ? number(v) : "\(Int(v.rounded()))") + " %"
  }

  static func bags(_ value: Double) -> String {
    switch value {
    case 0.5: return "halber Sack"
    case 1: return "1"
    case 3...: return "3 oder mehr"
    default: return "\(Int(value))"
    }
  }

  static func time(_ date: Date, zone: TimeZone? = nil) -> String {
    var s = Date.FormatStyle.dateTime.hour().minute().locale(de)
    if let zone { s.timeZone = zone }
    return date.formatted(s)
  }

  static func dayTime(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(de))
  }

  private static func dm(_ date: Date, zone: TimeZone, year: Bool) -> String {
    let f = DateFormatter()
    f.locale = de
    f.timeZone = zone
    f.dateFormat = year ? "d.M.yyyy" : "d.M."
    return f.string(from: date)
  }

  /// „29.11.–19.12.2026“ oder bei einem Tag „29.11.2026“.
  static func dateRange(_ start: Date, _ end: Date, zone: TimeZone) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    if cal.isDate(start, inSameDayAs: end) { return dm(start, zone: zone, year: true) }
    return dm(start, zone: zone, year: false) + "–" + dm(end, zone: zone, year: true)
  }

  static func shortDate(_ date: Date, zone: TimeZone) -> String { dm(date, zone: zone, year: false) }

  /// „noch 12 Tage“, „noch 5 Std.“, „noch 25 Min.“.
  static func left(until date: Date, from now: Date = Date()) -> String {
    let s = Int(date.timeIntervalSince(now))
    if s <= 0 { return "vorbei" }
    if s >= 2 * 86_400 { return "noch \(s / 86_400) Tage" }
    if s >= 86_400 { return "noch 1 Tag" }
    if s >= 3600 { return "noch \(s / 3600) Std." }
    return "noch \(max(1, s / 60)) Min."
  }

  /// „vor 3 Wochen“, „vor 5 Tagen“, „vor 2 Std.“.
  static func ago(_ date: Date, from now: Date = Date()) -> String {
    let s = Int(now.timeIntervalSince(date))
    if s >= 14 * 86_400 { return "vor \(s / (7 * 86_400)) Wochen" }
    if s >= 2 * 86_400 { return "vor \(s / 86_400) Tagen" }
    if s >= 86_400 { return "gestern" }
    if s >= 3600 { return "vor \(s / 3600) Std." }
    return "vor \(max(1, s / 60)) Min."
  }

  static func distance(_ meters: Double) -> String {
    if meters < 1000 { return "\(Int((meters / 10).rounded()) * 10) m" }
    return number(meters / 1000) + " km"
  }

  static func zone(_ identifier: String?) -> TimeZone {
    identifier.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "Europe/Berlin") ?? .current
  }
}
