import CoreLocation
import Foundation
import Observation
import Supabase

/// Zustand der App: Anmeldung, gewählte Challenge, Karte, Kopfzeile, Team.
@MainActor
@Observable
final class AppModel {
  enum Phase: Equatable {
    case loading, notConfigured, erststart, main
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
  /// Name für „Willkommen, …“ nach dem Erststart.
  var welcome: String?

  var header: ChallengeHeader?
  var outlines: [String: [CLLocationCoordinate2D]] = [:]
  private var outlinesFor: UUID?
  var mapPublic: [String: MapPublicRow] = [:]
  var mapTeam: [String: MapTeamRow] = [:]
  var mapOwn: [String: MapOwnRow] = [:]
  var today: [String: TodayRow] = [:]
  var mapForMe: [String: MapForMeRow] = [:]
  var team: MyTeam?
  var pendingRound: MyRound?
  var lastError: String?
  var lastRefresh: Date?
  /// Versuch: Punkte je Kachel auf der Karte, im Debug-Build unter „Ich“ umschaltbar.
  var tilePoints = TilePointsStyle(rawValue: UserDefaults.standard.string(forKey: "tilePoints") ?? "") ?? .plus {
    didSet { UserDefaults.standard.set(tilePoints.rawValue, forKey: "tilePoints") }
  }

  private var channels: [RealtimeChannelV2] = []
  private var listeningKey: String?
  private var refreshing = false
  /// Kam während des Ladens eine Änderung, wird danach genau einmal nachgeladen.
  private var refreshAgain = false
  private var pendingNotice: Task<Void, Never>?
  /// Wecker zur Tagesgrenze, siehe `scheduleDayReload`.
  private var dayReload: Task<Void, Never>?

  init() {
    round = RoundController(backend: backend, location: location)
    if let s = UserDefaults.standard.string(forKey: "currentChallenge") { currentId = UUID(uuidString: s) }
    round.onChange = { [weak self] in await self?.refresh() }
  }

  var current: MyChallenge? { challenges.first { $0.id == currentId } }
  var isAdmin: Bool { profile?.isAdmin == true }
  var rules: Rules? { current?.rules }

  // MARK: Start der App

  /// Ohne Sitzung beginnt der Erststart, ohne dass die App ein Konto anlegt. Angemeldet wird
  /// erst bei „Mitmachen“ oder mit einem Code.
  func boot() async {
    guard backend.isConfigured else {
      phase = .notConfigured
      return
    }
    guard let id = backend.existingSession() else {
      phase = .erststart
      return
    }
    userId = id
    do {
      try await reload()
    } catch {
      phase = .failed(AppError.wrap(error).message)
    }
  }

  /// Profil und Challenges neu laden und den passenden Bildschirm wählen.
  func reload() async throws {
    try await loadAccount()
    if profile?.ageConfirmedAt == nil || current == nil {
      phase = .erststart
    } else {
      phase = .main
      await refresh()
    }
  }

  /// Profil und Challenges laden, ohne den Bildschirm zu wechseln (für den Erststart).
  func loadAccount() async throws {
    profile = try await backend.profile()
    challenges = try await backend.myChallenges()
    if current == nil {
      currentId = (challenges.first { $0.status != "ended" } ?? challenges.first)?.id
    }
  }

  /// Anmelden, falls noch keine Sitzung besteht (anonymes Konto).
  func signIn() async throws {
    userId = try await backend.ensureSession()
  }

  /// Ende des Erststarts: Startbildschirm mit „Willkommen, …“.
  func finishErststart(name: String?) async throws {
    welcome = name
    try await reload()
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

  /// Lädt Kopfzeile, Karten, Team und Runden ganz. Läuft schon ein Laden, wird es danach
  /// einmal wiederholt, statt die Änderung zu verwerfen.
  func refresh() async {
    guard currentId != nil else { return }
    if refreshing {
      refreshAgain = true
      return
    }
    refreshing = true
    defer { refreshing = false }
    repeat {
      refreshAgain = false
      guard let id = currentId else { return }
      await load(id)
    } while refreshAgain
    await listen()
  }

  /// Live-Meldungen kommen je Kachel, bei freigegebenen Wertungen viele auf einmal. Die erste
  /// startet ein Fenster von 1,5 Sekunden, alle weiteren darin lösen kein eigenes Laden aus.
  func noticeChange() {
    guard pendingNotice == nil else { return }
    pendingNotice = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(1500))
      self?.pendingNotice = nil
      await self?.refresh()
    }
  }

  private func load(_ id: UUID) async {
    do {
      async let h = backend.header(id)
      async let pub = backend.mapPublic(id)
      async let tm = backend.mapTeam(id)
      async let own = backend.mapOwn(id)
      async let td = backend.today(id)
      async let t = backend.myTeam(id)
      async let rounds = backend.myRounds(id)
      async let mine = backend.mapForMe(id)
      async let day = backend.challengeDay(id)
      header = try await h
      mapPublic = Dictionary(try await pub.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      mapTeam = Dictionary(try await tm.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      mapOwn = Dictionary(try await own.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      today = Dictionary(try await td.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      team = try await t
      pendingRound = try await rounds.first { $0.status == "awaiting_photo" || $0.status == "running" }
      // Beide Sichten kamen mit 20261128210000_value_for_me.sql. Fehlen sie auf dem Server, lädt der Rest
      // trotzdem: Die Karte zeigt dann keine Punkte, und zur Tagesgrenze lädt nur der Takt von drei Minuten.
      mapForMe = (try? await mine).map { rows in
        Dictionary(rows.map { ($0.tileKey, $0) }, uniquingKeysWith: { a, _ in a })
      } ?? [:]
      scheduleDayReload(try? await day)
      lastError = nil
      lastRefresh = Date()
    } catch {
      lastError = AppError.wrap(error).message
    }
    if outlinesFor != id { await loadOutlines(id) }
  }

  /// Zur Tagesgrenze einmal neu laden, solange die App offen ist, auch während einer Runde: Danach gilt „heute
  /// schon gewertet“ nicht mehr, Haken und Werte auf der Karte ändern sich. Wann der Tag endet, sagt der Server
  /// (`challenge_day`, Mitternacht in der Zeitzone der Challenge). Die App wartet `seconds_left` ab dem Laden
  /// und rechnet die Grenze nicht selbst, so stört auch eine falsch gehende Uhr nicht. Jedes Laden stellt den
  /// Wecker neu. Kommt die App erst nach der Grenze in den Vordergrund, lädt sie dort ohnehin
  /// (`StadtsammelnApp`), der Wecker hat dann nichts mehr zu tun.
  private func scheduleDayReload(_ day: ChallengeDay?) {
    dayReload?.cancel()
    dayReload = nil
    guard let left = day?.secondsLeft else { return }
    let boundary = Date().addingTimeInterval(TimeInterval(left))
    dayReload = Task { [weak self] in
      // Zwei Sekunden Luft, damit die Abfrage sicher im neuen Tag liegt.
      try? await Task.sleep(for: .seconds(left + 2))
      guard !Task.isCancelled, let self else { return }
      // Das Laden stellt den nächsten Wecker und darf dabei nicht diesen abbrechen, der gerade lädt.
      self.dayReload = nil
      if let last = self.lastRefresh, last > boundary { return }
      await self.refresh()
    }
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
        await self?.noticeChange()
      }
      channels.append(c)
    }
  }

  // MARK: Kartenfarben

  /// Farbe einer Kachel aus dem Zustand, den der Server liefert. Hier wird nichts gerechnet,
  /// nur Zustand in Farbe übersetzt.
  struct TileLook {
    var fill: String
    var contested: Bool
  }

  func look(_ tileKey: String) -> TileLook {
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
    return TileLook(fill: fill, contested: tm?.contested == true)
  }

  func tileFeatures(selected: String?, selectedStroke: String = Palette.tileSelected) -> [TileFeature] {
    let labels = tileLabels()
    return outlines.map { tileKey, ring in
      let l = look(tileKey)
      var stroke = Palette.tileStroke
      var width = 1.0
      var contest: TileFeature.Contest?
      if l.contested {
        stroke = Palette.tileContested
        width = 2.5
        // Wer führt, sagen die Teamminuten vom Server, wie im Kachelblatt.
        let tm = mapTeam[tileKey]
        contest = (tm?.ourMinutes ?? 0) >= (tm?.otherMinutes ?? 0) ? .leading : .trailing
      }
      if tileKey == selected {
        stroke = selectedStroke
        width = 3
      }
      let pub = mapPublic[tileKey]
      return TileFeature(tileKey: tileKey, ring: ring, fill: l.fill, stroke: stroke, strokeWidth: width,
                         mine: mapOwn[tileKey] != nil, contest: contest, label: labels[tileKey],
                         center: pub.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
    }
  }

  // MARK: Punkte je Kachel

  /// Was man in einer Kachel jetzt bekäme, fertig vom Server (`map_for_me.value_for_me`), wie „Für dich“ im
  /// Kachelblatt: 0, wenn man sie heute schon gewertet hat, nil außerhalb laufender Challenges. Ob der Topf des
  /// eigenen Teams live gilt oder der Stand für fremde Augen (offene Teams, „Ohne Team“, fremde Kacheln),
  /// entscheidet der Server. Einen geteilten Topf (gemeinsam gesammelt) kennt erst die Mitternacht.
  func pointsNow(_ tileKey: String) -> Int? {
    mapForMe[tileKey]?.valueForMe
  }

  /// Heute schon selbst gewertet, laut Server (`map_for_me.scored_today`).
  func scoredToday(_ tileKey: String) -> Bool {
    mapForMe[tileKey]?.scoredToday == true
  }

  /// Beschriftung je Kachel für die gewählte Variante. Die wertvollsten sind das oberste Zehntel der Werte,
  /// die gerade auf der Karte stehen; sind alle gleich, ist keine besonders wertvoll. Voller Topf heißt wie
  /// in `look`: offene Kachel auf der oberen Topfstufe des Servers.
  private func tileLabels() -> [String: TileLabel] {
    guard tilePoints != .off else { return [:] }
    var values: [String: Int] = [:]
    for key in mapForMe.keys {
      if let v = pointsNow(key) { values[key] = v }
    }
    let open = values.filter { !scoredToday($0.key) }.values.sorted(by: >)
    func isTop(_ v: Int) -> Bool {
      guard let high = open.first, let low = open.last, v > low else { return false }
      let cut = open[open.count / 10]
      return cut == high ? v == high : v > cut
    }
    var out: [String: TileLabel] = [:]
    func isFull(_ key: String) -> Bool {
      let state = mapTeam[key]?.state ?? mapPublic[key]?.state ?? "open"
      return state != "strong" && state != "pale" && (mapPublic[key]?.potLevel ?? 0) >= 2
    }
    for (key, v) in values {
      let done = scoredToday(key)
      let kind: TileLabel.Kind = done ? .done : isTop(v) ? .top : isFull(key) ? .full : .value
      switch tilePoints {
      case .off: break
      case .number: out[key] = TileLabel(text: done ? "✓" : "\(v)", kind: kind, pill: false, value: v)
      case .plus: out[key] = TileLabel(text: done ? "✓" : "+\(v)", kind: kind, pill: true, value: v)
      case .top: if kind == .top || kind == .full { out[key] = TileLabel(text: "+\(v)", kind: kind, pill: true, value: v) }
      }
    }
    return out
  }

  /// Die wertvollste Kachel, die man heute noch werten kann.
  var bestTile: MapPublicRow? {
    rankedTiles.first
  }

  /// Kacheln nach dem Wert für einen selbst (`pointsNow`), ohne die heute schon gewerteten. Bei gleichem
  /// Wert nach `tile_key`, sonst wechselt der Vorschlag mit jedem Laden zwischen gleich guten Kacheln.
  var rankedTiles: [MapPublicRow] {
    mapPublic.values
      .filter { pointsNow($0.tileKey) != nil && !scoredToday($0.tileKey) }
      .sorted { (pointsNow($0.tileKey) ?? 0, $1.tileKey) > (pointsNow($1.tileKey) ?? 0, $0.tileKey) }
  }
}

struct TileFeature: Equatable {
  let tileKey: String
  let ring: [CLLocationCoordinate2D]
  let fill: String
  let stroke: String
  let strokeWidth: Double
  let mine: Bool
  var fillOpacity: Double? = nil
  /// Umkämpft: ob das eigene Team führt (Streifen langsam) oder ein anderes (schnell).
  var contest: Contest? = nil
  /// Versuch: Punkte, die man hier jetzt bekäme, und wo sie stehen (Mittelpunkt vom Server).
  var label: TileLabel? = nil
  var center: CLLocationCoordinate2D? = nil

  enum Contest: String, CaseIterable { case leading, trailing }

  static func == (a: TileFeature, b: TileFeature) -> Bool {
    a.tileKey == b.tileKey && a.fill == b.fill && a.stroke == b.stroke && a.strokeWidth == b.strokeWidth && a.mine == b.mine
      && a.fillOpacity == b.fillOpacity && a.contest == b.contest && a.label == b.label
      && a.center?.latitude == b.center?.latitude && a.center?.longitude == b.center?.longitude
      && a.ring.count == b.ring.count
      && zip(a.ring, b.ring).allSatisfy { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
  }

  /// Unterer Teil eines Umrisses bis `fraction` der Höhe, für die Kachel, die sich in der Runde füllt.
  /// Reine Darstellung: der Anteil kommt vom Server (Sekunden und Mindestzeit).
  static func filled(ring: [CLLocationCoordinate2D], fraction: Double, color: String) -> TileFeature? {
    guard fraction > 0, ring.count >= 3 else { return nil }
    let lats = ring.map(\.latitude)
    guard let lo = lats.min(), let hi = lats.max(), hi > lo else { return nil }
    let cut = lo + (hi - lo) * min(1, fraction)
    var out: [CLLocationCoordinate2D] = []
    let pts = ring.first?.latitude == ring.last?.latitude && ring.first?.longitude == ring.last?.longitude
      ? Array(ring.dropLast()) : ring
    for i in pts.indices {
      let a = pts[i], b = pts[(i + 1) % pts.count]
      let aIn = a.latitude <= cut, bIn = b.latitude <= cut
      if aIn { out.append(a) }
      if aIn != bIn {
        let t = (cut - a.latitude) / (b.latitude - a.latitude)
        out.append(CLLocationCoordinate2D(latitude: cut, longitude: a.longitude + t * (b.longitude - a.longitude)))
      }
    }
    guard out.count >= 3 else { return nil }
    out.append(out[0])
    return TileFeature(tileKey: "~progress", ring: out, fill: color, stroke: color, strokeWidth: 0, mine: false,
                       fillOpacity: 0.95)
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
