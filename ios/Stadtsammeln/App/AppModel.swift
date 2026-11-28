import CoreLocation
import Foundation
import Observation
import Supabase

/// Zustand der App: Anmeldung, gewählte Challenge, Karte, Kopfzeile, Team.
@MainActor
@Observable
final class AppModel {
  enum Phase: Equatable {
    case loading, notConfigured, onboarding, join, main
    case failed(String)
  }

  let backend = Backend()
  let location = LocationTracker()
  let round: RoundController

  var phase: Phase = .loading
  var userId: UUID?
  var profile: Profile?
  var challenges: [MyChallenge] = []
  var currentId: UUID? {
    didSet { UserDefaults.standard.set(currentId?.uuidString, forKey: "currentChallenge") }
  }

  var header: ChallengeHeader?
  var outlines: [String: [CLLocationCoordinate2D]] = [:]
  private var outlinesFor: UUID?
  var mapPublic: [String: MapPublicRow] = [:]
  var mapTeam: [String: MapTeamRow] = [:]
  var mapOwn: [String: MapOwnRow] = [:]
  var today: [String: TodayRow] = [:]
  var team: MyTeam?
  var pendingRound: MyRound?
  var lastError: String?
  var lastRefresh: Date?

  private var channels: [RealtimeChannelV2] = []
  private var listeningKey: String?
  private var refreshing = false

  init() {
    round = RoundController(backend: backend, location: location)
    if let s = UserDefaults.standard.string(forKey: "currentChallenge") { currentId = UUID(uuidString: s) }
    round.onChange = { [weak self] in await self?.refresh() }
  }

  var current: MyChallenge? { challenges.first { $0.id == currentId } }
  var isAdmin: Bool { profile?.isAdmin == true }

  // MARK: Start der App

  func boot() async {
    guard backend.isConfigured else {
      phase = .notConfigured
      return
    }
    do {
      userId = try await backend.ensureSession()
      try await reload()
    } catch {
      phase = .failed(AppError.wrap(error).message)
    }
  }

  /// Profil und Challenges neu laden und den passenden Bildschirm wählen.
  func reload() async throws {
    profile = try await backend.profile()
    challenges = try await backend.myChallenges()
    if current == nil {
      currentId = (challenges.first { $0.status != "ended" } ?? challenges.first)?.id
    }
    if profile?.ageConfirmedAt == nil {
      phase = .onboarding
    } else if current == nil {
      phase = .join
    } else {
      phase = .main
      await refresh()
    }
  }

  func confirmAge() async throws {
    try await backend.confirmAge()
    try await reload()
  }

  func join(code: String) async throws {
    let joined = try await backend.joinChallenge(code: code)
    currentId = joined.id
    try await reload()
  }

  func select(_ challenge: UUID) async {
    currentId = challenge
    outlinesFor = nil
    outlines = [:]
    try? await reload()
  }

  // MARK: Daten der Challenge

  func refresh() async {
    guard let id = currentId, !refreshing else { return }
    refreshing = true
    defer { refreshing = false }
    do {
      async let h = backend.header(id)
      async let pub = backend.mapPublic(id)
      async let tm = backend.mapTeam(id)
      async let own = backend.mapOwn(id)
      async let td = backend.today(id)
      async let t = backend.myTeam(id)
      async let rounds = backend.myRounds(id)
      header = try await h
      mapPublic = Dictionary(try await pub.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      mapTeam = Dictionary(try await tm.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      mapOwn = Dictionary(try await own.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      today = Dictionary(try await td.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      team = try await t
      pendingRound = try await rounds.first { $0.status == "awaiting_photo" || $0.status == "running" }
      lastError = nil
      lastRefresh = Date()
    } catch {
      lastError = AppError.wrap(error).message
    }
    if outlinesFor != id { await loadOutlines(id) }
    await listen()
  }

  func reloadChallengesOnly() async {
    if let list = try? await backend.myChallenges() { challenges = list }
  }

  private func loadOutlines(_ id: UUID) async {
    do {
      let data = try await backend.tileOutlines(id)
      outlines = GeoJSON.polygons(from: data)
      outlinesFor = id
    } catch {
      lastError = "Kachelumrisse fehlen: " + AppError.wrap(error).message
    }
  }

  // MARK: Realtime

  /// Neue Wertungen im Team und auf der öffentlichen Karte kommen per Broadcast.
  private func listen() async {
    guard let id = currentId else { return }
    let key = "\(id.lower)|\(header?.teamId?.lower ?? "-")"
    guard key != listeningKey else { return }
    listeningKey = key
    for c in channels { await backend.stopListening(c) }
    channels = []
    var topics = ["challenge:\(id.lower)"]
    if let teamId = header?.teamId { topics.append("team:\(teamId.lower)") }
    for topic in topics {
      let c = await backend.listen(topic: topic) { [weak self] in
        await self?.refresh()
      }
      channels.append(c)
    }
  }

  // MARK: Kartenfarben

  /// Darstellung aus dem Zustand, den der Server liefert. Hier wird nichts gerechnet,
  /// nur Zustand in Farbe übersetzt.
  func tileFeatures(selected: String?) -> [TileFeature] {
    outlines.map { tileKey, ring in
      let pub = mapPublic[tileKey]
      let tm = mapTeam[tileKey]
      let state = tm?.state ?? pub?.state ?? "open"
      var fill = Palette.tileOpen
      switch state {
      case "strong":
        if tm?.ownerIsOpen == true || (tm?.ownerColor == nil && pub?.teamColor == nil) {
          fill = Palette.tileCared
        } else {
          fill = tm?.ownerColor ?? pub?.teamColor ?? Palette.tileCared
        }
      case "pale":
        if tm?.ownerIsOpen == true || (tm?.ownerColorPale == nil && pub?.teamColorPale == nil) {
          fill = Palette.tileCaredPale
        } else {
          fill = tm?.ownerColorPale ?? pub?.teamColorPale ?? Palette.tileCaredPale
        }
      default:
        switch pub?.potLevel ?? 0 {
        case 2...: fill = Palette.tilePotHigh
        case 1: fill = Palette.tilePotLow
        default: fill = Palette.tileOpen
        }
      }
      var stroke = Palette.tileStroke
      var width = 1.0
      if tm?.contested == true {
        stroke = Palette.tileContested
        width = 2.5
      }
      if tileKey == selected {
        stroke = Palette.tileSelected
        width = 3
      }
      return TileFeature(tileKey: tileKey, ring: ring, fill: fill, stroke: stroke, strokeWidth: width,
                         mine: mapOwn[tileKey] != nil)
    }
  }

  /// Die wertvollste Kachel, die man heute noch werten kann.
  var bestTile: MapPublicRow? {
    mapPublic.values
      .filter { today[$0.tileKey]?.scored != true }
      .max { ($0.valueNow ?? 0) < ($1.valueNow ?? 0) }
  }
}

struct TileFeature: Equatable {
  let tileKey: String
  let ring: [CLLocationCoordinate2D]
  let fill: String
  let stroke: String
  let strokeWidth: Double
  let mine: Bool

  static func == (a: TileFeature, b: TileFeature) -> Bool {
    a.tileKey == b.tileKey && a.fill == b.fill && a.stroke == b.stroke && a.strokeWidth == b.strokeWidth && a.mine == b.mine
      && a.ring.count == b.ring.count
  }
}

enum GeoJSON {
  /// Liest die Umrisse aus dem Speicher: FeatureCollection mit properties.tile_key.
  static func polygons(from data: Data) -> [String: [CLLocationCoordinate2D]] {
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let features = root["features"] as? [[String: Any]] else { return [:] }
    var out: [String: [CLLocationCoordinate2D]] = [:]
    for f in features {
      guard let props = f["properties"] as? [String: Any], let tileKey = props["tile_key"] as? String,
            let geom = f["geometry"] as? [String: Any], let rings = geom["coordinates"] as? [[[Double]]],
            let ring = rings.first else { continue }
      out[tileKey] = ring.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil }
    }
    return out
  }
}
