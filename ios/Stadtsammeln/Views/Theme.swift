import SwiftUI
import UIKit

/// Farben aus dem Prototyp. Systemschrift statt Inter und Space Grotesk.
enum Palette {
  static let team = Color(hex: "#534AB7")
  static let teamLight = Color(hex: "#7F77DD")
  static let teamDark = Color(hex: "#26215C")
  static let rival = Color(hex: "#1D9E75")
  static let amber = Color(hex: "#BA7517")
  static let amberLight = Color(hex: "#F2C77F")
  static let toast = Color(hex: "#EF9F27")
  static let background = Color(hex: "#F7F6F2")
  static let card = Color.white
  static let border = Color(hex: "#E4E1D8")
  static let text = Color(hex: "#1B1A24")
  static let muted = Color(hex: "#5F5E5A")
  static let roundBackground = Color(hex: "#141325")
  static let photoBackground = Color(hex: "#0E0D18")

  /// Kachelfarben auf der Karte (Hex, weil MapLibre sie als Text bekommt).
  static let tileOpen = "#D9D6CC"
  static let tilePotLow = "#F6E0B9"
  static let tilePotHigh = "#F2C77F"
  static let tileCared = "#B4B2A9"
  static let tileCaredPale = "#CFCDC6"
  static let tileStroke = "#FFFFFF"
  static let tileContested = "#BA7517"
  static let tileSelected = "#1B1A24"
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

struct CardStyle: ViewModifier {
  func body(content: Content) -> some View {
    content
      .padding(16)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
  }
}

extension View {
  func card() -> some View { modifier(CardStyle()) }
}

struct PrimaryButtonStyle: ButtonStyle {
  var color: Color = Palette.team
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.headline)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 15)
      .background(color.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14))
      .foregroundStyle(.white)
  }
}

struct SecondaryButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.headline)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 14)
      .background(Palette.card.opacity(configuration.isPressed ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.border))
      .foregroundStyle(Palette.text)
  }
}

enum Format {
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

  static func number(_ value: Double, digits: Int = 1) -> String {
    let f = NumberFormatter()
    f.locale = Locale(identifier: "de_DE")
    f.minimumFractionDigits = 0
    f.maximumFractionDigits = digits
    return f.string(from: NSNumber(value: value)) ?? "\(value)"
  }

  static func bags(_ value: Double) -> String {
    switch value {
    case 0.5: return "halber Sack"
    case 1: return "1 Sack"
    case 3...: return "3 oder mehr"
    default: return "\(Int(value)) Säcke"
    }
  }

  static func time(_ date: Date) -> String {
    date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "de_DE")))
  }

  static func dayTime(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()
      .locale(Locale(identifier: "de_DE")))
  }
}
