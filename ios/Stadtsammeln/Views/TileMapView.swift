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
  var onTap: ((String?) -> Void)? = nil

  func makeUIView(context: Context) -> MLNMapView {
    let map = MLNMapView(frame: .zero, styleURL: dark ? Self.darkStyleURL : Self.styleURL)
    map.tintColor = UIColor(hex: "#2F6FE4")
    map.isScrollEnabled = interactive
    map.isZoomEnabled = interactive
    map.delegate = context.coordinator
    map.logoView.isHidden = false
    map.attributionButtonPosition = .bottomLeft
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
    c.parent = self
    map.showsUserLocation = showsUser
    if followUser, map.userTrackingMode != .follow { map.setUserTrackingMode(.follow, animated: true, completionHandler: nil) }
    c.apply(features)
    if refit { c.fit(animated: true) }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject, MLNMapViewDelegate {
    var parent: TileMapView
    weak var map: MLNMapView?
    private var source: MLNShapeSource?
    private var shown: [TileFeature] = []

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
      style.addLayer(fill)

      // Benachbarte Kacheln teilen sich ihre Kanten. Hervorgehobene Ränder (gewählt, umkämpft)
      // liegen deshalb in einer eigenen Ebene obendrauf, sonst malt ein Nachbar seinen weißen
      // Rand je nach Reihenfolge über einzelne Kanten.
      for (id, predicate) in [("tiles-line", "sw <= 1"), ("tiles-line-top", "sw > 1")] {
        let line = MLNLineStyleLayer(identifier: id, source: src)
        line.predicate = NSPredicate(format: predicate)
        line.lineColor = NSExpression(mglJSONObject: ["to-color", ["get", "stroke"]])
        line.lineWidth = NSExpression(mglJSONObject: ["get", "sw"])
        line.lineOpacity = NSExpression(forConstantValue: 0.95)
        line.lineJoin = NSExpression(forConstantValue: "round")
        style.addLayer(line)
      }

      shown = []
      apply(parent.features)
    }

    func apply(_ features: [TileFeature]) {
      guard let source else { return }
      let sorted = features.sorted { $0.tileKey < $1.tileKey }
      guard sorted != shown else { return }
      shown = sorted
      let shapes: [MLNPolygonFeature] = sorted.map { f in
        var coords = f.ring
        let poly = MLNPolygonFeature(coordinates: &coords, count: UInt(coords.count))
        poly.attributes = ["tileKey": f.tileKey, "fill": f.fill, "stroke": f.stroke, "sw": f.strokeWidth, "mine": f.mine,
                           "fo": f.fillOpacity ?? (parent.dark ? 0.9 : 0.62)]
        return poly
      }
      source.shape = MLNShapeCollectionFeature(shapes: shapes)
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
