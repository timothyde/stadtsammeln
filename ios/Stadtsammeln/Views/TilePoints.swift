import UIKit

// Versuch „Punkte im Sechseck“: In jeder Kachel steht, was man dort jetzt bekäme. Die Zahl rechnet der
// Server (`value_now`), die App wählt nur aus, welche sie zeigt und wie. Die Varianten schaltet man im
// Debug-Build unter „Ich“ um.

enum TilePointsStyle: String, CaseIterable, Identifiable {
  case off, number, plus, top

  var id: String { rawValue }

  var title: String {
    switch self {
    case .off: "Aus"
    case .number: "Nur Zahl"
    case .plus: "+50 im Schild"
    case .top: "Nur die besten"
    }
  }
}

/// Beschriftung einer Kachel auf der Karte.
struct TileLabel: Hashable {
  enum Kind: String {
    /// Gewöhnlicher Wert.
    case value
    /// Unter den wertvollsten der Karte, erscheint schon herausgezoomt.
    case top
    /// Heute schon selbst gewertet.
    case done
  }

  let text: String
  let kind: Kind
  let pill: Bool

  /// Herausgezoomt stehen nur die wertvollsten Kacheln da.
  var early: Bool { kind == .top }

  func imageName(dark: Bool) -> String {
    "points-\(pill ? "pill" : "plain")-\(kind.rawValue)-\(dark ? "dark" : "light")-\(text)"
  }
}

/// Bilder für die Beschriftung, gezeichnet in der Schrift der App. MapLibre kennt für Text nur die
/// Schriften des Kartenservers, als Bild sieht die Zahl aus wie im Rest der App.
enum TilePointImages {
  static func image(_ label: TileLabel, dark: Bool) -> UIImage {
    label.pill ? pill(label, dark: dark) : plain(label, dark: dark)
  }

  // MARK: Nur Zahl

  /// Ziffern mit Halo wie die Straßennamen der Grundkarte: hell dunkel auf Weiß, dunkel weiß auf Schwarz.
  private static func plain(_ label: TileLabel, dark: Bool) -> UIImage {
    let size: CGFloat = label.kind == .top ? 17 : 15
    let color: UIColor = switch (label.kind, dark) {
    case (.done, false): UIColor(hex: "#0F6E56")
    case (.done, true): UIColor(hex: "#9FE1CB")
    case (.top, false): UIColor(hex: "#854F0B")
    case (.top, true): UIColor(hex: "#F2C77F")
    case (_, false): UIColor(hex: "#1B1A24")
    case (_, true): .white
    }
    let halo = dark ? UIColor(white: 0, alpha: 0.75) : UIColor(white: 1, alpha: 0.92)
    let glyph = content(label, size: size, weight: .bold)
    let pad: CGFloat = 3
    let canvas = CGSize(width: glyph.size.width + 2 * pad, height: glyph.size.height + 2 * pad)
    return UIGraphicsImageRenderer(size: canvas).image { _ in
      let origin = CGPoint(x: pad, y: pad)
      // Halo: dieselbe Form ringsum versetzt, ergibt runde Ecken statt der spitzen eines Konturstrichs.
      for i in 0..<16 {
        let a = CGFloat(i) * .pi / 8
        glyph.draw(CGPoint(x: origin.x + cos(a) * 2.2, y: origin.y + sin(a) * 2.2), halo)
      }
      glyph.draw(origin, color)
    }
  }

  // MARK: Schild

  /// Kleines Schild wie „+50“ bei „Lohnt sich in deiner Nähe“. Die wertvollsten in Amber.
  private static func pill(_ label: TileLabel, dark: Bool) -> UIImage {
    let glyph = content(label, size: 13, weight: .semibold)
    let height: CGFloat = 21
    let width = max(height, ceil(glyph.size.width) + 14)
    let (fill, border, text): (UIColor, UIColor, UIColor) = switch (label.kind, dark) {
    case (.top, false): (UIColor(hex: "#EF9F27"), .white, UIColor(hex: "#412402"))
    case (.top, true): (UIColor(hex: "#EF9F27"), UIColor(hex: "#141325"), UIColor(hex: "#412402"))
    case (.done, false): (UIColor(white: 1, alpha: 0.95), UIColor(hex: "#E4E1D8"), UIColor(hex: "#0F6E56"))
    case (.done, true): (UIColor(hex: "#141325").withAlphaComponent(0.9), UIColor(white: 1, alpha: 0.2), UIColor(hex: "#9FE1CB"))
    case (_, false): (UIColor(white: 1, alpha: 0.95), UIColor(hex: "#E4E1D8"), UIColor(hex: "#854F0B"))
    case (_, true): (UIColor(hex: "#141325").withAlphaComponent(0.9), UIColor(white: 1, alpha: 0.2), UIColor(hex: "#F2C77F"))
    }
    let pad: CGFloat = 3
    let canvas = CGSize(width: width + 2 * pad, height: height + 2 * pad)
    return UIGraphicsImageRenderer(size: canvas).image { ctx in
      let rect = CGRect(x: pad, y: pad, width: width, height: height)
      let shape = UIBezierPath(roundedRect: rect, cornerRadius: height / 2)
      ctx.cgContext.saveGState()
      ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 2.5,
                              color: UIColor(white: 0, alpha: dark ? 0.5 : 0.22).cgColor)
      fill.setFill()
      shape.fill()
      ctx.cgContext.restoreGState()
      border.setStroke()
      shape.lineWidth = label.kind == .top ? 1.5 : 0.75
      shape.stroke()
      glyph.draw(CGPoint(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2), text)
    }
  }

  // MARK: Inhalt

  /// Text oder Haken, einmal vermessen, in beliebiger Farbe zu zeichnen.
  private struct Glyph {
    let size: CGSize
    let draw: (CGPoint, UIColor) -> Void
  }

  private static func content(_ label: TileLabel, size: CGFloat, weight: UIFont.Weight) -> Glyph {
    if label.kind == .done {
      let config = UIImage.SymbolConfiguration(pointSize: size - 1, weight: weight == .bold ? .heavy : .bold)
      let symbol = UIImage(systemName: "checkmark", withConfiguration: config) ?? UIImage()
      return Glyph(size: symbol.size) { at, color in
        symbol.withTintColor(color, renderingMode: .alwaysOriginal).draw(at: at)
      }
    }
    let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    let measured = (label.text as NSString).size(withAttributes: [.font: font])
    return Glyph(size: CGSize(width: ceil(measured.width), height: ceil(measured.height))) { at, color in
      (label.text as NSString).draw(at: at, withAttributes: [.font: font, .foregroundColor: color])
    }
  }
}
