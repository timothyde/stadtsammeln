import CoreLocation
import MapLibre
import SwiftUI

/// Karte mit OpenFreeMap als Grundkarte und den Sechsecken als GeoJSON-Ebene.
struct TileMapView: UIViewRepresentable {
  static let styleURL = URL(string: "https://tiles.openfreemap.org/styles/positron")!
  static let darkStyleURL = URL(string: "https://tiles.openfreemap.org/styles/dark")!

  let features: [TileFeature]
  let center: CLLocationCoordinate2D
  let radius: Double
  var showsUser = true
  var followUser = false
  var dark = false
  /// Zoomstufe beim Folgen des Standorts (Runde).
  var followZoom = 16.5
  var interactive = true
  /// Jede Änderung setzt den Ausschnitt neu auf `center`, auch wenn der gleich blieb
  /// (Knopf „Mein Standort“, nachdem die Karte verschoben wurde).
  var recenter = 0
  var onTap: ((String?) -> Void)? = nil

  func makeUIView(context: Context) -> MLNMapView {
    let map = MLNMapView(frame: .zero, styleURL: dark ? Self.darkStyleURL : Self.styleURL)
    map.tintColor = UIColor(hex: "#2F6FE4")
    map.isScrollEnabled = interactive
    map.isZoomEnabled = interactive
    map.delegate = context.coordinator
    map.logoView.isHidden = false
    // Logo unten links, die Quellenangabe („i“) unten rechts, sonst liegen beide übereinander.
    map.attributionButtonPosition = .bottomRight
    map.compassView.isHidden = true
    map.showsUserLocation = showsUser
    map.minimumZoomLevel = 11
    map.maximumZoomLevel = 19
    map.allowsRotating = false
    map.allowsTilting = false
    let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
    for g in map.gestureRecognizers ?? [] where g is UITapGestureRecognizer {
      tap.require(toFail: g)
    }
    map.addGestureRecognizer(tap)
    context.coordinator.map = map
    return map
  }

  func updateUIView(_ map: MLNMapView, context: Context) {
    let c = context.coordinator
    let refit = c.parent.center.latitude != center.latitude || c.parent.center.longitude != center.longitude
      || c.parent.recenter != recenter
    c.parent = self
    map.showsUserLocation = showsUser
    if followUser, map.userTrackingMode != .follow { map.setUserTrackingMode(.follow, animated: true, completionHandler: nil) }
    c.apply(features)
    if refit { c.fit(animated: true) }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  static func dismantleUIView(_ map: MLNMapView, coordinator: Coordinator) {
    coordinator.stopStripes()
  }

  final class Coordinator: NSObject, MLNMapViewDelegate {
    var parent: TileMapView
    weak var map: MLNMapView?
    private var source: MLNShapeSource?
    private var shown: [TileFeature] = []
    private var stripeLink: CADisplayLink?
    private var stripeTick = 0
    private var contests: Set<TileFeature.Contest> = []
    private var pointSource: MLNShapeSource?
    private var pointImages: Set<String> = []

    init(_ parent: TileMapView) { self.parent = parent }

    func fit(animated: Bool) {
      guard let map else { return }
      let c = parent.center
      let dLat = (parent.radius * 1.1) / 111_320
      let dLon = dLat / max(0.2, cos(c.latitude * .pi / 180))
      let bounds = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: c.latitude - dLat, longitude: c.longitude - dLon),
                                       ne: CLLocationCoordinate2D(latitude: c.latitude + dLat, longitude: c.longitude + dLon))
      map.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 20, left: 20, bottom: 20, right: 20),
                                     animated: animated, completionHandler: nil)
    }

    func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
      // Erst jetzt hat die Karte ihre Größe, vorher landet der Ausschnitt im Nirgendwo.
      if parent.followUser {
        mapView.setCenter(parent.center, zoomLevel: parent.followZoom, animated: false)
        mapView.setUserTrackingMode(.follow, animated: false, completionHandler: nil)
      } else {
        fit(animated: false)
      }
      let src = MLNShapeSource(identifier: "tiles", shape: nil, options: nil)
      style.addSource(src)
      source = src

      let fill = MLNFillStyleLayer(identifier: "tiles-fill", source: src)
      fill.fillColor = NSExpression(mglJSONObject: ["to-color", ["get", "fill"]])
      fill.fillOpacity = NSExpression(mglJSONObject: ["get", "fo"])

      // Benachbarte Kacheln teilen sich ihre Kanten. Hervorgehobene Ränder (gewählt, umkämpft)
      // liegen deshalb in einer eigenen Ebene obendrauf, sonst malt ein Nachbar seinen weißen
      // Rand je nach Reihenfolge über einzelne Kanten.
      let lines = [("tiles-line", "sw <= 1"), ("tiles-line-top", "sw > 1")].map { id, predicate in
        let line = MLNLineStyleLayer(identifier: id, source: src)
        line.predicate = NSPredicate(format: predicate)
        line.lineColor = NSExpression(mglJSONObject: ["to-color", ["get", "stroke"]])
        line.lineWidth = NSExpression(mglJSONObject: ["get", "sw"])
        line.lineOpacity = NSExpression(forConstantValue: 0.95)
        line.lineJoin = NSExpression(forConstantValue: "round")
        return line
      }
      // Umkämpfte Kacheln: amberne Streifen über der Fläche, je Lage eine Ebene, weil sie
      // unterschiedlich schnell wandern. Bewegt wird nur das Bild, nicht die Ebene.
      let stripes = TileFeature.Contest.allCases.map { contest in
        style.setImage(Stripes.frames[0], forName: Stripes.imageName(contest))
        let layer = MLNFillStyleLayer(identifier: "tiles-contest-\(contest.rawValue)", source: src)
        layer.predicate = NSPredicate(format: "contest == %@", contest.rawValue)
        layer.fillPattern = NSExpression(forConstantValue: Stripes.imageName(contest))
        layer.fillOpacity = NSExpression(forConstantValue: parent.dark ? 0.85 : 0.8)
        return layer
      }
      insertTileLayers(fills: [fill] + stripes, lines: lines, in: style)
      if parent.dark { tuneDarkBaseMap(style) } else { tuneLightBaseMap(style) }
      addPointLayers(style)

      shown = []
      apply(parent.features)
    }

    /// Legt die Kacheln wie eine Flächennutzung in die Grundkarte: die Fläche über die Gebäude und unter die
    /// Straßen, damit man sieht, welche Straßen zu einer Kachel gehören, die Ränder über die Straßen und alle
    /// Namen obendrauf. Die Ebenen kommen aus dem Stil selbst (OpenFreeMap, Schema OpenMapTiles), erkannt an
    /// Typ und Quellebene, nicht an ihren Namen.
    private func insertTileLayers(fills: [MLNFillStyleLayer], lines: [MLNLineStyleLayer], in style: MLNStyle) {
      guard let fill = fills.first else { return }
      func sourceLayer(_ l: MLNStyleLayer) -> String? { (l as? MLNVectorStyleLayer)?.sourceLayerIdentifier }
      func index(_ l: MLNStyleLayer) -> Int? { style.layers.firstIndex { $0.identifier == l.identifier } }
      let base = style.layers
      if let building = base.last(where: { sourceLayer($0) == "building" }) {
        style.insertLayer(fill, above: building)
      } else if let firstLabel = base.first(where: { $0 is MLNSymbolStyleLayer }) {
        style.insertLayer(fill, below: firstLabel)
      } else {
        style.addLayer(fill)
      }
      var below: MLNStyleLayer = fill
      for extra in fills.dropFirst() { style.insertLayer(extra, above: below); below = extra }
      if let road = base.last(where: { $0 is MLNLineStyleLayer && sourceLayer($0) == "transportation" }),
         let r = index(road), let f = index(below), r > f { below = road }
      for line in lines { style.insertLayer(line, above: below); below = line }
      // Beschriftungen, die jetzt unter den Kacheln liegen (im dunklen Stil der Gewässername),
      // kommen über die Ränder, in ihrer bisherigen Reihenfolge.
      guard let f = index(fill) else { return }
      for label in style.layers[..<f].compactMap({ $0 as? MLNSymbolStyleLayer }) {
        style.removeLayer(label)
        style.insertLayer(label, above: below)
        below = label
      }
    }

    /// Heller Stil: Straßennamen haben dort keinen Halo und verschwimmen auf den Teamfarben.
    private func tuneLightBaseMap(_ style: MLNStyle) {
      for case let label as MLNSymbolStyleLayer in style.layers {
        label.textHaloColor = NSExpression(forConstantValue: UIColor(white: 1, alpha: 0.85))
        label.textHaloWidth = NSExpression(forConstantValue: 1.3)
        label.textHaloBlur = NSExpression(forConstantValue: 0.4)
      }
    }

    /// Dunkler Stil (Runde): Straßen und Wege sind dort fast schwarz und drängen sich auf den Teamfarben vor,
    /// die Namen sind grau mit schwarzem Halo. Straßen werden zart weiß, wie im Stil selbst heller als der
    /// Grund, auf den Kacheln wie auf dem Schwarz daneben; die Namen weiß mit dunklem Halo.
    private func tuneDarkBaseMap(_ style: MLNStyle) {
      for layer in style.layers {
        if let road = layer as? MLNLineStyleLayer, road.sourceLayerIdentifier == "transportation" {
          road.lineColor = NSExpression(forConstantValue: UIColor.white)
          road.lineOpacity = NSExpression(forConstantValue: 0.16)
        } else if let label = layer as? MLNSymbolStyleLayer {
          label.textColor = NSExpression(forConstantValue: UIColor(white: 1, alpha: 0.92))
          label.textHaloColor = NSExpression(forConstantValue: UIColor(white: 0, alpha: 0.6))
          label.textHaloWidth = NSExpression(forConstantValue: 1.2)
          label.textHaloBlur = NSExpression(forConstantValue: 0.4)
        }
      }
    }

    func apply(_ features: [TileFeature]) {
      guard let source else { return }
      let sorted = features.sorted { $0.tileKey < $1.tileKey }
      guard sorted != shown else { return }
      shown = sorted
      let shapes: [MLNPolygonFeature] = sorted.map { f in
        var coords = f.ring
        let poly = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
        // Hell 75 %: Straßen liegen über der Fläche, sie muss sie nicht mehr durchscheinen lassen.
        poly.attributes = ["tileKey": f.tileKey, "fill": f.fill, "stroke": f.stroke, "sw": f.strokeWidth, "mine": f.mine,
                           "fo": f.fillOpacity ?? (parent.dark ? 0.9 : 0.75), "contest": f.contest?.rawValue ?? ""]
        return poly
      }
      source.shape = MLNShapeCollectionFeature(shapes: shapes)
      contests = Set(sorted.compactMap(\.contest))
      if contests.isEmpty { stopStripes() } else { startStripes() }
      applyPoints(sorted)
    }

    /// Versuch: Punkte je Kachel als Bild über allem, auch über den Namen der Grundkarte, die ihnen ausweichen.
    /// Erst ab 14,3 alle, dort ist eine Kachel gut 50 Punkte breit, ab 13 nur die wertvollsten und die mit
    /// vollem Topf (die Startkarte steht bei etwa 13,5). Wo die sich herausgezoomt drängen, lässt MapLibre
    /// die weniger wertvollen weg (`symbolSortKey`). Die Bilder
    /// liegen am Mittelpunkt der Kachel in einer eigenen Quelle, weil MapLibre Flächen an Kachelgrenzen der
    /// Grundkarte zerschneidet und sonst zwei Zahlen in eine Kachel setzen kann.
    private func addPointLayers(_ style: MLNStyle) {
      let src = MLNShapeSource(identifier: "tile-points", shape: nil, options: nil)
      style.addSource(src)
      pointSource = src
      pointImages = []
      for (id, early, minZoom) in [("tiles-points", false, Float(14.3)), ("tiles-points-early", true, Float(13))] {
        let layer = MLNSymbolStyleLayer(identifier: id, source: src)
        layer.predicate = NSPredicate(format: early ? "early == YES" : "early == NO")
        layer.minimumZoomLevel = minZoom
        layer.iconImageName = NSExpression(forKeyPath: "img")
        layer.iconScale = NSExpression(mglJSONObject: ["interpolate", ["linear"], ["zoom"], 13, 0.55, 14.3, 0.8, 16, 1])
        layer.iconAllowsOverlap = NSExpression(forConstantValue: !early)
        if early { layer.symbolSortKey = NSExpression(forKeyPath: "rank") }
        layer.iconIgnoresPlacement = NSExpression(forConstantValue: false)
        style.addLayer(layer)
      }
    }

    private func applyPoints(_ features: [TileFeature]) {
      guard let pointSource, let style = map?.style else { return }
      let dark = parent.dark
      let points: [MLNPointFeature] = features.compactMap { f in
        guard let label = f.label, let center = f.center else { return nil }
        let name = label.imageName(dark: dark)
        if !pointImages.contains(name) {
          style.setImage(TilePointImages.image(label, dark: dark), forName: name)
          pointImages.insert(name)
        }
        let p = MLNPointFeature()
        p.coordinate = center
        p.attributes = ["img": name, "early": label.early, "rank": label.rank]
        return p
      }
      pointSource.shape = MLNShapeCollectionFeature(shapes: points)
    }

    /// Die Streifen wandern nur auf der Startseite und der großen Karte. In der Runde läuft die Karte
    /// ohnehin dauernd, dort bleiben sie stehen, ebenso bei „Bewegung reduzieren“.
    private func startStripes() {
      guard stripeLink == nil, !parent.dark, !UIAccessibility.isReduceMotionEnabled else { return }
      let link = CADisplayLink(target: StripeTicker(self), selector: #selector(StripeTicker.tick))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: Stripes.fps, preferred: Stripes.fps)
      link.add(to: .main, forMode: .common)
      stripeLink = link
    }

    func stopStripes() {
      stripeLink?.invalidate()
      stripeLink = nil
    }

    /// Ein Schritt je Bild, wenn ein anderes Team führt, jedes zweite Bild, wenn ihr führt.
    fileprivate func advanceStripes() {
      guard let style = map?.style else { return }
      stripeTick += 1
      if contests.contains(.trailing) {
        style.setImage(Stripes.frames[stripeTick % Stripes.steps], forName: Stripes.imageName(.trailing))
      }
      if contests.contains(.leading), stripeTick % 2 == 0 {
        style.setImage(Stripes.frames[(stripeTick / 2) % Stripes.steps], forName: Stripes.imageName(.leading))
      }
    }

    @objc func tapped(_ g: UITapGestureRecognizer) {
      guard let map, g.state == .ended else { return }
      let pt = g.location(in: map)
      let hits = map.visibleFeatures(at: pt, styleLayerIdentifiers: ["tiles-fill"])
      let key = hits.compactMap { $0.attribute(forKey: "tileKey") as? String }.first { !$0.hasPrefix("~") }
      parent.onTap?(key)
    }
  }
}

/// Streifenmuster für umkämpfte Kacheln: diagonale Bänder in Amber, als Bildfolge vorberechnet.
/// Ein Bild ist eine Periode groß, jedes Bild verschiebt die Bänder um einen Schritt.
enum Stripes {
  static let period: CGFloat = 14
  static let band: CGFloat = 6
  static let steps = 28
  static let fps: Float = 24
  static let frames: [UIImage] = (0..<steps).map { frame(offset: period * CGFloat($0) / CGFloat(steps)) }

  static func imageName(_ contest: TileFeature.Contest) -> String { "tiles-contest-\(contest.rawValue)" }

  private static func frame(offset: CGFloat) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: period, height: period)).image { _ in
      UIColor(hex: Palette.tileContested).setFill()
      // Bänder entlang x + y = c, über den Bildrand hinaus gezeichnet, damit an den Kanten
      // keine halb gedeckten Pixel liegen; sonst zeigt das gekachelte Muster feine Nähte.
      for k in -2...3 {
        let c = CGFloat(k) * period + offset
        let band = UIBezierPath()
        band.move(to: CGPoint(x: c + period, y: -period))
        band.addLine(to: CGPoint(x: c + Self.band + period, y: -period))
        band.addLine(to: CGPoint(x: c + Self.band - 2 * period, y: 2 * period))
        band.addLine(to: CGPoint(x: c - 2 * period, y: 2 * period))
        band.close()
        band.fill()
      }
    }
  }
}

/// CADisplayLink hält sein Ziel fest; der Zwischenschritt hält den Coordinator nur schwach.
private final class StripeTicker: NSObject {
  weak var coordinator: TileMapView.Coordinator?
  init(_ coordinator: TileMapView.Coordinator) { self.coordinator = coordinator }
  @objc func tick() { coordinator?.advanceStripes() }
}
