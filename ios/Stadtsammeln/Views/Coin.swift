import SwiftUI
import UIKit

/// Münze für Punkte. Sie steht hinter jeder Punktzahl, die ohne das Wort „Punkte“ dasteht („+13“, Spalten
/// der Ranglisten, Kacheln auf der Karte), damit klar ist, dass es Punkte sind. Rund mit eingeprägtem
/// Sechseck, der Kachel. Gezeichnet in UIKit, damit die Karte (Bilder für MapLibre) und SwiftUI dieselbe
/// Münze zeigen.
enum Coin {
  static let rim = UIColor(hex: "#BA7517")
  static let face = UIColor(hex: "#EF9F27")
  static let mark = UIColor(hex: "#BA7517")

  /// Durchmesser zur Schriftgröße: etwas größer als die Ziffern.
  static func diameter(forFont size: CGFloat) -> CGFloat {
    (size * 0.8).rounded()
  }

  /// Zeichnet die Münze in `rect`. Mit `silhouette` nur die Umrissfläche in dieser Farbe (für einen Halo),
  /// mit `outline` einen schmalen Ring in dieser Farbe außen, für Untergründe in Amber.
  static func draw(in rect: CGRect, silhouette: UIColor? = nil, outline: UIColor? = nil) {
    let d0 = min(rect.width, rect.height)
    var r = CGRect(x: rect.midX - d0 / 2, y: rect.midY - d0 / 2, width: d0, height: d0)
    if let silhouette {
      silhouette.setFill()
      UIBezierPath(ovalIn: r).fill()
      return
    }
    if let outline {
      outline.setFill()
      UIBezierPath(ovalIn: r).fill()
      r = r.insetBy(dx: 1.25, dy: 1.25)
    }
    let d = r.width
    rim.setFill()
    UIBezierPath(ovalIn: r).fill()
    let inset = max(1, d * 0.11)
    face.setFill()
    UIBezierPath(ovalIn: r.insetBy(dx: inset, dy: inset)).fill()
    // Sechseck mit Spitze oben, wie die Kacheln.
    let w = d * 0.44
    let h = w / 0.866
    let x = r.midX - w / 2
    let y = r.midY - h / 2
    let hex = UIBezierPath()
    hex.move(to: CGPoint(x: x + w / 2, y: y))
    hex.addLine(to: CGPoint(x: x + w, y: y + h * 0.25))
    hex.addLine(to: CGPoint(x: x + w, y: y + h * 0.75))
    hex.addLine(to: CGPoint(x: x + w / 2, y: y + h))
    hex.addLine(to: CGPoint(x: x, y: y + h * 0.75))
    hex.addLine(to: CGPoint(x: x, y: y + h * 0.25))
    hex.close()
    mark.setFill()
    hex.fill()
  }

  private static var cache: [CGFloat: UIImage] = [:]

  /// Münze als Bild mit `diameter` Punkten Durchmesser.
  @MainActor
  static func image(diameter: CGFloat) -> UIImage {
    if let hit = cache[diameter] { return hit }
    let size = CGSize(width: diameter, height: diameter)
    let img = UIGraphicsImageRenderer(size: size).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    cache[diameter] = img
    return img
  }
}

extension Text {
  /// Punktzahl mit Münze dahinter, etwa `Text.points("+13", size: 19)`. Die Münze sitzt mittig auf den
  /// Ziffern. VoiceOver liest „+13 Punkte“.
  @MainActor
  static func points(_ value: String, size: CGFloat) -> Text {
    let d = Coin.diameter(forFont: size)
    let img = Coin.image(diameter: d)
    // Ziffern sind etwa 0,7 × Schriftgröße hoch, die Mitte der Münze kommt auf ihre Mitte.
    let coin = Text(Image(decorative: img.cgImage!, scale: img.scale).renderingMode(.original))
      .baselineOffset(size * 0.35 - d / 2)
    return Text("\(value)\u{00A0}\(coin)").accessibilityLabel("\(value) Punkte")
  }
}
