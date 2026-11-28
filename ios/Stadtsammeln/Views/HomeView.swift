import CoreLocation
import SwiftUI

/// Start wie in `prototyp/Main.dc.html`: dunkle Kopfkarte, „Euer Revier“ mit Karte und Legende,
/// nächster Zug, eigene Zahlen, „Verblasst bald“. Alle Werte kommen vom Server.
struct HomeView: View {
  @Environment(AppModel.self) private var app
  @Environment(\.scenePhase) private var scenePhase
  let onTeam: () -> Void
  let onStart: () -> Void

  @State private var selected: String?
  @State private var bigMap = false
  @State private var mapCenter: CLLocationCoordinate2D?
  /// Zählt hoch, wenn die Karte auf `mapCenter` zurückspringen soll, auch wenn er gleich blieb.
  @State private var recenter = 0
  /// Aktueller Standort für Karte und Vorschläge. Er bleibt auf dem Gerät, die Startseite
  /// schickt ihn an keinen Server.
  @State private var here: CLLocation?
  /// Der Standort liegt außerhalb des Gebiets, die Karte bleibt auf der Challenge.
  @State private var outside = false
  /// Nach „Mein Standort“ kam kein Standort.
  @State private var notFound = false
  @State private var seeking = false
  @State private var welcome: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        // „Willkommen, …“ als Zeile über der Kopfkarte, die wieder einklappt. Als Überlagerung
        // über der Tableiste wie im Prototyp verdeckte sie „Lohnt sich in deiner Nähe“.
        if let welcome {
          ToastView(text: "Willkommen, \(welcome)")
            .frame(maxWidth: .infinity)
            .padding(.bottom, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
        if let pending = app.pendingRound {
          PendingRoundBanner(round: pending).padding(.bottom, 12)
        }
        HeaderCard(onTeam: onTeam)
        if let e = app.lastError {
          Text(e).font(.system(size: 12)).foregroundStyle(Palette.error).padding(.top, 8).padding(.horizontal, 2)
        }
        revier
        nextMoves
        meSection
        fading
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)
      .padding(.bottom, 28)
    }
    .background(Palette.background)
    .refreshable { await app.refresh() }
    .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
      if let key = selected {
        TileSheet(tileKey: key, close: { selected = nil }, start: {
          selected = nil
          onStart()
        })
        .environment(app)
        .presentationCornerRadius(26)
        .presentationDragIndicator(.visible)
      }
    }
    .fullScreenCover(isPresented: $bigMap) {
      BigMapView(close: { bigMap = false }, start: onStart).environment(app)
        // Verblassen und Töpfe ändern sich mit der Zeit ohne Meldung, beim Öffnen frisch laden.
        .task { await app.refresh() }
    }
    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: welcome)
    .task {
      if let name = app.welcome {
        app.welcome = nil
        welcome = name
        try? await Task.sleep(for: .seconds(2.7))
        welcome = nil
      }
    }
    // Beim Öffnen (auch nach einem Wechsel des Reiters oder der Challenge) und bei jeder Rückkehr
    // in den Vordergrund ein frischer Standort. Vorher stand die Karte nach einem App-Start immer
    // auf der Mitte der Challenge, weil nur Erststart und Runde einen Standort holten.
    .task(id: app.currentId) {
      mapCenter = nil
      here = nil
      outside = false
      place(recentLocation())
      await locate()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await locate() } }
    }
    // Freigabe vor der ersten Runde erteilt: gleich hier mitnehmen.
    .onChange(of: app.location.isAllowed) { _, allowed in
      if allowed { Task { await locate() } }
    }
  }

  // MARK: Standort

  /// Der letzte Standort aus Runde oder Erststart, wenn er höchstens zwei Minuten alt ist.
  /// So springt die Karte beim Wechsel des Reiters nicht erst auf die Mitte und dann zurück.
  private func recentLocation() -> CLLocation? {
    guard app.location.isAllowed, let last = app.location.lastLocation,
          last.timestamp.timeIntervalSinceNow > -120 else { return nil }
    return last
  }

  /// Holt einen aktuellen Standort, nur mit Freigabe: Die Startseite fragt nie selbst, gefragt
  /// wird im Erststart und vor der Runde. `jump` setzt den Ausschnitt neu, auch wenn er gleich blieb.
  private func locate(jump: Bool = false) async {
    guard app.location.isAllowed else {
      if jump { recenter += 1 }
      return
    }
    let loc = await app.location.currentLocation(timeout: 5, maxAge: 10)
    if let loc { place(loc) }
    notFound = jump && loc == nil
    if jump { recenter += 1 }
  }

  /// Mittelpunkt der Karte: der eigene Standort, wenn er im Gebiet liegt, sonst die Mitte der Challenge.
  private func place(_ loc: CLLocation?) {
    guard let c = app.current else { return }
    let mid = CLLocation(latitude: c.lat, longitude: c.lon)
    guard let loc else {
      if mapCenter == nil { mapCenter = mid.coordinate }
      return
    }
    here = loc
    outside = loc.distance(from: mid) >= Double(c.radiusM)
    mapCenter = outside ? mid.coordinate : loc.coordinate
  }

  /// Standort im Gebiet für „Lohnt sich in deiner Nähe“, sonst nil.
  private var nearby: CLLocation? { outside ? nil : here }

  /// Ausschnitt der Startkarte: wie im Prototyp etwa sechs Kachelreihen hoch, damit einzelne
  /// Kacheln unter dem Standortpunkt erkennbar bleiben. Die Kantenlänge kommt aus challenge.rules.
  private func startRadius(_ c: MyChallenge) -> Double {
    let area = Double(c.radiusM)
    guard let edge = c.rules?.tileEdgeM, edge > 0 else { return min(area, 600) }
    return min(area, edge * 5)
  }

  // MARK: Euer Revier

  private var inTeam: Bool { app.header?.teamIsOpen == false && app.header?.teamId != nil }

  private var revier: some View {
    let own = app.mapTeam.values.filter { $0.ours == true && $0.state != "open" }.count
    let contested = app.mapTeam.values.filter { $0.contested == true }.count
    return VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        SectionTitle(inTeam ? "Euer Revier" : "Karte")
        Spacer()
        Text(inTeam ? "\(Format.tiles(own)) · \(contested) umkämpft"
             : (app.mapOwn.count == 1 ? "1 eigene Kachel" : "\(app.mapOwn.count) eigene Kacheln"))
          .font(.system(size: 12)).foregroundStyle(Palette.muted)
      }
      .padding(.top, 24)
      .padding(.bottom, 10)
      .padding(.horizontal, 2)
      if let c = app.current {
        ZStack(alignment: .topTrailing) {
          TileMapView(features: app.tileFeatures(selected: selected),
                      center: mapCenter ?? CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                      radius: startRadius(c),
                      showsUser: app.location.isAllowed,
                      recenter: recenter) { key in
            selected = key
          }
          mapControls
          if let notice = mapNotice {
            Text(notice)
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(Palette.text)
              .padding(.horizontal, 10)
              .padding(.vertical, 6)
              .background(.white.opacity(0.92), in: Capsule())
              .padding(8)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
              .allowsHitTesting(false)
              .transition(.opacity)
          }
        }
        .animation(.easeInOut(duration: 0.2), value: mapNotice)
        .frame(height: 236)
        .background(Palette.mapBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.border))
      }
      MapLegend().padding(.top, 8).padding(.horizontal, 2)
    }
  }

  /// Hinweis oben links auf der Karte, solange der Standort außerhalb des Gebiets liegt.
  private var mapNotice: String? {
    if outside { return "Du bist gerade außerhalb des Gebiets." }
    if notFound { return "Standort gerade nicht gefunden." }
    return nil
  }

  /// „Karte groß“ und darunter „Mein Standort“ wie bei Apple Karten in einem Block.
  /// „Mein Standort“ gibt es nur mit Freigabe, die Startseite fragt nicht selbst danach.
  private var mapControls: some View {
    VStack(spacing: 0) {
      Button { bigMap = true } label: {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
          .font(.system(size: 14, weight: .semibold))
          .frame(width: 36, height: 36)
      }
      .accessibilityLabel("Karte groß")
      if app.location.isAllowed {
        Divider().frame(width: 24)
        Button {
          Task {
            seeking = true
            await locate(jump: true)
            seeking = false
            if notFound {
              try? await Task.sleep(for: .seconds(3))
              notFound = false
            }
          }
        } label: {
          Group {
            if seeking {
              ProgressView().controlSize(.small)
            } else {
              Image(systemName: "location").font(.system(size: 15, weight: .semibold))
            }
          }
          .frame(width: 36, height: 36)
        }
        .disabled(seeking)
        .accessibilityLabel("Mein Standort")
      }
    }
    .foregroundStyle(Palette.text)
    .background(.white.opacity(0.92), in: RoundedRectangle(cornerRadius: 10))
    .padding(8)
  }

  // MARK: Lohnt sich in deiner Nähe
  // Vorher „Dein nächster Zug“: Spielsprache, die man erst lernen muss. Der Abschnitt zeigt eine
  // lohnende Kachel und eine umkämpfte zum Zurückholen, deshalb kein reiner Punkte-Titel. Ohne
  // Standort im Gebiet heißt er „Lohnt sich gerade“, dann gilt die ganze Challenge.

  private var nextMoves: some View {
    VStack(alignment: .leading, spacing: 8) {
      SectionTitle(nearby == nil ? "Lohnt sich gerade" : "Lohnt sich in deiner Nähe")
        .padding(.top, 18).padding(.bottom, 2).padding(.horizontal, 2)
      let status = app.header?.status ?? app.current?.status
      if status != "running" {
        Text(status == "ended" ? "Die Challenge ist vorbei." : "Die Challenge hat noch nicht begonnen. Runden zählen ab dem Start.")
          .bodyText(13)
          .frame(maxWidth: .infinity, alignment: .leading)
          .card(padding: 14)
      } else {
        let moves = Move.pick(app, near: nearby)
        if moves.isEmpty {
          Text("Starte unten eine Runde, dann zeigt die Karte, was ihr schon gesäubert habt.")
            .bodyText(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 14)
        }
        ForEach(moves, id: \.key) { m in
          Button { selected = m.key } label: { MoveRow(move: m) }
            .buttonStyle(.plain)
        }
      }
    }
  }

  // MARK: Du

  private var meSection: some View {
    let h = app.header
    return VStack(alignment: .leading, spacing: 0) {
      SectionTitle("Du in der Challenge").padding(.top, 14).padding(.bottom, 10).padding(.horizontal, 2)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
        FactTile(label: "Deine Punkte", value: Format.thousands(h?.myPoints ?? 0), coin: true)
        FactTile(label: "Deine Kacheln", value: "\(h?.myTiles ?? 0)")
        FactTile(label: "Säcke", value: Format.number(h?.myBags ?? 0))
        FactTile(label: "Gerade unterwegs", value: "\(h?.activeNow ?? 0)")
      }
      if let pending = h?.myPointsPending, pending > 0 {
        Text("\(pending) Punkte warten noch aufs Sackfoto.").bodyText(12).padding(.top, 8).padding(.horizontal, 2)
      }
    }
  }

  // MARK: Verblasst bald

  private var fading: some View {
    let rows = Fading.rows(app)
    return VStack(alignment: .leading, spacing: 0) {
      SectionTitle("Verblasst bald").padding(.top, 24).padding(.bottom, 10).padding(.horizontal, 2)
      if rows.isEmpty {
        Text(inTeam ? "In den nächsten Tagen verblasst keine eurer Kacheln." : "Gerade verblasst keine deiner Kacheln.")
          .font(.system(size: 13)).foregroundStyle(Palette.muted)
          .frame(maxWidth: .infinity, alignment: .leading)
          .card(padding: 14)
      } else {
        VStack(spacing: 0) {
          ForEach(rows, id: \.key) { r in
            Button { selected = r.key } label: {
              VStack(spacing: 8) {
                HStack {
                  Text(r.name).fontWeight(.medium)
                  Spacer()
                  Text(r.left).foregroundStyle(Palette.muted)
                }
                .font(.system(size: 13))
                ProgressBar(value: r.share, track: Palette.divider, fill: Palette.teamPale, height: 5)
              }
              .padding(.vertical, 12)
              .frame(minHeight: 44)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
      }
    }
  }
}

struct SectionTitle: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
  }
}

// MARK: Kopfkarte

struct HeaderCard: View {
  @Environment(AppModel.self) private var app
  let onTeam: () -> Void

  var body: some View {
    let h = app.header
    let c = app.current
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text([h?.name ?? c?.name, timeText(h)].compactMap { $0 }.joined(separator: " · "))
          .font(.system(size: 12))
          .foregroundStyle(Palette.lavenderMuted)
          .lineLimit(1)
        Spacer()
        ShareLink(item: shareText(h)) {
          Image(systemName: "square.and.arrow.up").font(.system(size: 17))
            .frame(width: 44, height: 44)
        }
        .foregroundStyle(Palette.lavenderMuted)
        .padding(.vertical, -12)
        .padding(.trailing, -12)
        .accessibilityLabel("Stand teilen")
      }
      Button(action: onTeam) {
        HStack(spacing: 8) {
          HexBadge(fill: Color(hex: h?.teamColorPale ?? (h?.teamIsOpen == true ? Palette.tileCared : "#AFA9EC")), width: 20)
          Text(h?.teamName ?? c?.teamName ?? "Ohne Team")
            .font(.system(size: 19, weight: .semibold))
            .lineLimit(1)
          Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.lavenderMuted)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.top, 4)
      Text(placeLine(h, c)).font(.system(size: 12)).foregroundStyle(Palette.lavenderMuted)
      Text(bigText(h))
        .font(.system(size: 36, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.top, 14)
      Text(bigCaption(h)).font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted).padding(.top, 6)
      if h?.teamIsOpen != true {
        ProgressBar(value: barValue(h)).padding(.top, 14)
        HStack {
          Text.points("Ihr: \(Format.thousands(h?.teamPoints ?? 0))", size: 11)
          Spacer()
          if h?.teamRank == 1 {
            Text("Platz 1: ihr")
          } else {
            Text.points("Platz 1: \(Format.thousands(h?.firstTeamPoints ?? 0))", size: 11)
          }
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.lavenderMuted)
        .padding(.top, 6)
      }
    }
    .foregroundStyle(Palette.lavender)
    .padding(.horizontal, 18)
    .padding(.vertical, 16)
    .background(Palette.teamDark, in: RoundedRectangle(cornerRadius: 22))
  }

  private func timeText(_ h: ChallengeHeader?) -> String? {
    guard let h else { return nil }
    switch h.status {
    case "running": return Format.left(until: h.endsAt)
    case "ended": return "beendet"
    case "scheduled": return "Start \(Format.dayTime(h.startsAt))"
    default: return "noch nicht gestartet"
    }
  }

  private func placeLine(_ h: ChallengeHeader?, _ c: MyChallenge?) -> String {
    let cared = "\(Format.percent(h?.caredPercent)) gesäubert"
    if h?.teamIsOpen == true {
      return ["außer Konkurrenz", cared].joined(separator: " · ")
    }
    let place = c?.municipality.map { " in \($0)" } ?? ""
    let rank = h?.teamRank.map { "Platz \($0) von \(h?.teamCount ?? $0)\(place)" } ?? "noch ohne Platz"
    return [rank, cared].joined(separator: " · ")
  }

  /// Groß stehen immer die eigenen Punkte: die des Teams, ohne Team die eigenen. Bis 28.11. stand
  /// hinter Platz 1 der Abstand groß da; der wächst nicht mit jeder Runde und entmutigt eher.
  private func bigText(_ h: ChallengeHeader?) -> String {
    guard let h else { return "–" }
    if h.teamIsOpen == true { return "\(Format.thousands(h.myPoints ?? 0)) Punkte" }
    return "\(Format.thousands(h.teamPoints ?? 0)) Punkte"
  }

  private func bigCaption(_ h: ChallengeHeader?) -> String {
    guard let h else { return "" }
    if h.teamIsOpen == true { return "deine Punkte · gründe ein Team oder tritt einem bei" }
    if h.teamRank == 1 || (h.gapToFirst ?? 0) <= 0 { return "Platz 1 · ihr führt" }
    let first = h.firstTeamName.map { " · \($0)" } ?? ""
    return "noch \(Format.thousands(h.gapToFirst ?? 0)) Punkte bis Platz 1\(first)"
  }

  private func barValue(_ h: ChallengeHeader?) -> Double {
    guard let h else { return 0 }
    let first = Double(h.firstTeamPoints ?? 0)
    if h.teamRank == 1 || first <= 0 { return (h.teamPoints ?? 0) > 0 ? 1 : 0 }
    return Double(h.teamPoints ?? 0) / first
  }

  private func shareText(_ h: ChallengeHeader?) -> String {
    let name = h?.name ?? app.current?.name ?? "Stadtsammeln"
    return "\(name): \(Format.percent(h?.caredPercent)) gesäubert. Mach mit bei Stadtsammeln!"
  }
}

// MARK: Legende

/// Legende unter der Karte in zwei Zeilen: oben die Teams, unten die Zustände der Kacheln. Gemischt in einer
/// Zeile lasen sich „gesäubert“ oder „offen“ wie Teamnamen.
struct MapLegend: View {
  @Environment(AppModel.self) private var app

  struct Item: Identifiable {
    let label: String
    let color: String
    var contested = false
    var own = false
    var id: String { label }
  }

  var body: some View {
    let teams = teamItems
    VStack(alignment: .leading, spacing: 7) {
      if !teams.isEmpty { row("Teams", teams) }
      row("Kacheln", tileItems)
    }
    .font(.system(size: 11))
    .foregroundStyle(Palette.muted)
  }

  private func row(_ title: String, _ items: [Item]) -> some View {
    HStack(alignment: .top, spacing: 10) {
      Text(title).foregroundStyle(Palette.placeholder).frame(width: 44, alignment: .leading)
      FlowLayout(hSpacing: 14, vSpacing: 6) {
        ForEach(items) { item in
          HStack(spacing: 5) {
            Group {
              if item.contested {
                ContestedHex(fill: Color(hex: item.color))
              } else {
                HexShape().fill(Color(hex: item.color))
              }
            }
            .frame(width: 12, height: 14)
            Text(item.label)
              .fontWeight(item.own ? .medium : .regular)
              .foregroundStyle(item.own ? Palette.text : Palette.muted)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  /// Das eigene Team und alle fremden Teams mit Kacheln auf der Karte.
  private var teamItems: [Item] {
    var out: [Item] = []
    let h = app.header
    if h?.teamIsOpen == false, let color = h?.teamColor { out.append(Item(label: "ihr", color: color, own: true)) }
    // Alle fremden Teams mit Kacheln, die größten Reviere zuerst. Vorher waren es nur die
    // ersten zwei nach Alphabet, in einer Stadt mit fünf Teams fehlten dann Farben auf der Karte.
    var rivals: [String: (color: String, tiles: Int)] = [:]
    for p in app.mapPublic.values {
      if let n = p.teamName, let c = p.teamColor, n != h?.teamName { rivals[n, default: (c, 0)].tiles += 1 }
    }
    // Die Teamkarte kennt Besitzer umkämpfter Kacheln, die öffentlich noch nicht zu sehen sind.
    for t in app.mapTeam.values where t.ours != true && t.ownerIsOpen != true {
      if let n = t.ownerName, let c = t.ownerColor, rivals[n] == nil { rivals[n] = (c, 0) }
    }
    let ranked = rivals.sorted { $0.value.tiles != $1.value.tiles ? $0.value.tiles > $1.value.tiles : $0.key < $1.key }
    for (n, v) in ranked.prefix(8) { out.append(Item(label: n, color: v.color)) }
    return out
  }

  /// Nur Zustände, die gerade auf der Karte vorkommen, dazu immer „offen“.
  private var tileItems: [Item] {
    var out: [Item] = []
    let h = app.header
    // Umkämpft sieht aus wie auf der Karte: Teamfarbe mit Streifen und Rand in Amber.
    if let key = app.mapTeam.filter({ $0.value.contested == true }).keys.min() {
      let own = h?.teamIsOpen == false ? h?.teamColor : nil
      out.append(Item(label: "umkämpft", color: own ?? app.look(key).fill, contested: true))
    }
    // Verblasst in der blassen Farbe des eigenen Teams, sonst in einer, die auf der Karte vorkommt.
    let pale = app.outlines.keys.filter { (app.mapTeam[$0]?.state ?? app.mapPublic[$0]?.state) == "pale" }
    if !pale.isEmpty {
      let own = pale.first { app.mapTeam[$0]?.ours == true }
      let color = own.map { app.look($0).fill } ?? pale.map { app.look($0).fill }.min() ?? Palette.tileCaredPale
      out.append(Item(label: "verblasst", color: color))
    }
    // Beide Topfstufen färben die Karte amber, die Legende nennt die kräftigste, die vorkommt.
    // Zum Start eines Zeitraums stehen alle Töpfe halb voll, „voller Topf“ erst ab der oberen Stufe
    // wie im Kachelblatt („offen · Topf voll“).
    let pot = app.mapPublic.values.filter { $0.state != "strong" && $0.state != "pale" }.map { $0.potLevel ?? 0 }.max() ?? 0
    if pot >= 1 {
      out.append(pot >= 2 ? Item(label: "voller Topf", color: Palette.tilePotHigh)
                          : Item(label: "Topf halb voll", color: Palette.tilePotLow))
    }
    // Grau ist genauso frisch gesäubert wie eine Teamfarbe, nur ohne sichtbares Team
    // (kleines Team oder ohne Team). „gesäubert“ allein las sich, als wären die anderen es nicht.
    if app.outlines.keys.contains(where: { app.look($0).fill == Palette.tileCared }) {
      out.append(Item(label: "ohne Teamfarbe", color: Palette.tileCared))
    }
    out.append(Item(label: "offen", color: Palette.tileOpen))
    return out
  }
}

/// Legendenzeichen für umkämpfte Kacheln: Teamfarbe, Streifen und Rand in Amber wie auf der Karte.
/// Die Streifen wandern wie dort, bei „Bewegung reduzieren“ stehen sie still.
struct ContestedHex: View {
  let fill: Color
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var phase: CGFloat = 0

  var body: some View {
    let amber = Color(hex: Palette.tileContested)
    ZStack {
      HexShape().fill(fill)
      StripeBands(phase: phase).fill(amber.opacity(0.8))
      HexShape().stroke(amber, lineWidth: 2.4)
    }
    .clipShape(HexShape())
    .onAppear {
      guard !reduceMotion else { return }
      withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { phase = 1 }
    }
  }
}

/// Diagonale Bänder wie `Stripes` auf der Karte (entlang x + y = c), um `phase` Perioden nach rechts verschoben.
/// Eine volle Periode sieht aus wie keine, deshalb läuft die Animation ohne Sprung im Kreis.
private struct StripeBands: Shape {
  var phase: CGFloat
  var period: CGFloat = 4.5
  var band: CGFloat = 1.9

  var animatableData: CGFloat {
    get { phase }
    set { phase = newValue }
  }

  func path(in r: CGRect) -> Path {
    var p = Path()
    let h = r.height
    var c = r.minX - h - period + phase * period
    while c < r.maxX + period {
      p.addLines([CGPoint(x: c + h, y: r.minY), CGPoint(x: c + h + band, y: r.minY),
                  CGPoint(x: c + band, y: r.maxY), CGPoint(x: c, y: r.maxY)])
      p.closeSubpath()
      c += period
    }
    return p
  }
}

/// Einfacher Zeilenumbruch für kleine Elemente.
struct FlowLayout: Layout {
  var hSpacing: CGFloat = 8
  var vSpacing: CGFloat = 8

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? .infinity
    var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      if x > 0, x + size.width > width + 0.5 {
        x = 0
        y += row + vSpacing
        row = 0
      }
      x += size.width + hSpacing
      maxX = max(maxX, x - hSpacing)
      row = max(row, size.height)
    }
    return CGSize(width: min(maxX, width), height: y + row)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    // Umbrechen nach derselben Breite wie beim Messen. Die Grenzen sind auf Pixel gerundet,
    // sonst rutscht der letzte Eintrag in eine Zeile, die beim Messen nicht mitgezählt wurde.
    let limit = bounds.minX + max(bounds.width, proposal.width ?? 0)
    var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      if x > bounds.minX, x + size.width > limit + 0.5 {
        x = bounds.minX
        y += row + vSpacing
        row = 0
      }
      s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + hSpacing
      row = max(row, size.height)
    }
  }
}

// MARK: Nächster Zug

struct Move {
  let key: String
  let title: String
  let sub: String
  let right: String
  let rightColor: Color
  let rightSize: CGFloat
  let look: AppModel.TileLook
  /// `right` ist eine Punktzahl: Münze dahinter.
  var coin = false

  /// Fußweg zum Sortieren: 75 m je Minute (4,5 km/h), Luftlinie. Eine Schätzung für die Reihenfolge
  /// der Vorschläge, keine Spielregel; gewertet wird nur auf dem Server.
  static let walkMetersPerMinute = 75.0

  /// Höchstens zwei Vorschläge aus den Werten des Servers: eine lohnende Kachel und eine umkämpfte,
  /// in der ein anderes Team vorn liegt.
  ///
  /// Ohne Standort im Gebiet (`near` nil) die wertvollste Kachel der Challenge und die umkämpfte mit dem
  /// kleinsten Rückstand. Mit Standort zählt der Weg mit: Kacheln nach Punkten je Minute Aufwand, also
  /// dem Wert für einen selbst (`map_for_me`, wie auf der Karte) geteilt durch Fußweg plus Mindestzeit
  /// (`min_tile_seconds`); umkämpfte nach Fußweg plus Rückstand in Teamminuten. Die App sortiert nur, Werte
  /// und Mindestzeit kommen vom Server.
  @MainActor
  static func pick(_ app: AppModel, near me: CLLocation?) -> [Move] {
    var out: [Move] = []
    func meters(_ p: MapPublicRow) -> Double? {
      me.map { $0.distance(from: CLLocation(latitude: p.lat, longitude: p.lon)) }
    }
    /// „hier“ wie im Kachelblatt, wenn man höchstens eine Kantenlänge vom Mittelpunkt entfernt steht.
    func distance(_ p: MapPublicRow) -> String? {
      guard let m = meters(p) else { return nil }
      if let edge = app.rules?.tileEdgeM, m <= edge { return "hier" }
      return Format.distance(m)
    }
    func walk(_ p: MapPublicRow) -> Double { (meters(p) ?? 0) / walkMetersPerMinute }
    let stay = max(1, Double(app.rules?.minTileSeconds ?? 60) / 60)
    let ranked: [MapPublicRow]
    if me == nil {
      ranked = app.rankedTiles
    } else {
      // Stabil sortiert: Bei gleichem Wert je Minute bleibt die Reihenfolge von rankedTiles.
      ranked = app.rankedTiles.enumerated()
        .map { (row: $0.element, score: Double(app.pointsNow($0.element.tileKey) ?? 0) / (walk($0.element) + stay),
                index: $0.offset) }
        .sorted { ($0.score, $1.index) > ($1.score, $0.index) }
        .map(\.row)
    }
    if let best = ranked.first, let value = app.pointsNow(best.tileKey) {
      let since = best.lastScoredAt.map { Format.ago($0).replacingOccurrences(of: "vor ", with: "seit ") + " niemand da" }
        ?? "noch nie gesammelt"
      out.append(Move(key: best.tileKey, title: best.name, sub: [distance(best), since].compactMap { $0 }.joined(separator: " · "),
                      right: "+\(value)", rightColor: Palette.amberDark, rightSize: 19, look: app.look(best.tileKey),
                      coin: true))
    }
    func effort(_ t: MapTeamRow) -> Double {
      let diff = Double((t.otherMinutes ?? 0) - (t.ourMinutes ?? 0))
      return diff + (app.mapPublic[t.tileKey].map(walk) ?? 0)
    }
    let behind = app.mapTeam.values
      .filter { $0.contested == true && ($0.otherMinutes ?? 0) > ($0.ourMinutes ?? 0) && $0.tileKey != out.first?.key }
      .map { ($0, effort($0)) }
      .sorted { ($0.1, $0.0.tileKey) < ($1.1, $1.0.tileKey) }
      .map(\.0)
    if let t = behind.first, let p = app.mapPublic[t.tileKey] {
      let diff = (t.otherMinutes ?? 0) - (t.ourMinutes ?? 0)
      let who = t.ownerName ?? "Ein anderes Team"
      out.append(Move(key: t.tileKey, title: p.name,
                      sub: [distance(p), "\(who) führt mit \(diff) Teamminuten"].compactMap { $0 }.joined(separator: " · "),
                      right: "Zurückholen", rightColor: Palette.team, rightSize: 14, look: app.look(t.tileKey)))
    }
    if out.count < 2, ranked.count > 1, let second = ranked.dropFirst().first(where: { $0.tileKey != out.last?.key }),
       let value = app.pointsNow(second.tileKey) {
      let paleSoon = second.openAt.flatMap { at -> String? in
        second.state == "open" ? nil : "verblasst " + Format.left(until: at).replacingOccurrences(of: "noch ", with: "in ")
      }
      let since = paleSoon ?? second.lastScoredAt.map {
        Format.ago($0).replacingOccurrences(of: "vor ", with: "seit ") + " niemand da"
      } ?? "noch nie gesammelt"
      out.append(Move(key: second.tileKey, title: second.name,
                      sub: [distance(second), since].compactMap { $0 }.joined(separator: " · "),
                      right: "+\(value)", rightColor: Palette.amberDark, rightSize: 19, look: app.look(second.tileKey),
                      coin: true))
    }
    return out
  }
}

struct MoveRow: View {
  let move: Move
  @State private var pulse = false

  var body: some View {
    HStack(spacing: 12) {
      HexBadge(fill: Color(hex: move.look.fill), rim: move.look.contested ? Palette.amber : nil, width: 34)
        .opacity(move.look.contested && pulse ? 0.5 : 1)
      VStack(alignment: .leading, spacing: 2) {
        Text(move.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        Text(move.sub).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(2)
      }
      Spacer(minLength: 4)
      (move.coin ? Text.points(move.right, size: move.rightSize) : Text(move.right))
        .font(.system(size: move.rightSize, weight: .semibold)).foregroundStyle(move.rightColor)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .frame(minHeight: 66)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
    .contentShape(RoundedRectangle(cornerRadius: 16))
    .onAppear {
      if move.look.contested {
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
      }
    }
  }
}

// MARK: Verblasst bald

enum Fading {
  struct Row {
    let key: String
    let name: String
    let left: String
    let share: Double
  }

  /// Eigene bzw. Teamkacheln nach dem Zeitpunkt, an dem sie wieder offen sind (vom Server).
  @MainActor
  static func rows(_ app: AppModel, now: Date = Date()) -> [Row] {
    var keys = Set(app.mapTeam.values.filter { $0.ours == true && $0.state != "open" }.map(\.tileKey))
    keys.formUnion(app.mapOwn.keys)
    let fadeOpen = Double(app.rules?.fadeOpen ?? 0)
    let rows: [(Date, Row)] = keys.compactMap { key in
      let openAt = app.mapTeam[key]?.openAt ?? app.mapPublic[key]?.openAt
      guard let openAt, openAt > now, let name = app.mapPublic[key]?.name else { return nil }
      let share = fadeOpen > 0 ? openAt.timeIntervalSince(now) / fadeOpen : 0
      return (openAt, Row(key: key, name: name, left: Format.left(until: openAt, from: now), share: share))
    }
    return rows.sorted { $0.0 < $1.0 }.prefix(3).map(\.1)
  }
}

// MARK: Banner und Kachelblatt

struct PendingRoundBanner: View {
  @Environment(AppModel.self) private var app
  let round: MyRound

  var body: some View {
    Button {
      Task { await app.round.resume(round) }
    } label: {
      HStack(spacing: 10) {
        Image(systemName: round.status == "running" ? "figure.walk" : "camera.fill")
        Text(round.status == "running" ? "Deine Runde läuft noch. Weiter" : "Deine Runde wartet aufs Sackfoto")
          .font(.system(size: 14, weight: .semibold))
        Spacer()
        Image(systemName: "chevron.right")
      }
      .padding(14)
      .background(Palette.amberLight, in: RoundedRectangle(cornerRadius: 16))
      .foregroundStyle(Palette.toastText)
    }
    .buttonStyle(.plain)
  }
}

/// Kachelblatt wie im Prototyp: Sechseck, Name, Zustand, zwei Werte (der zweite „Für dich“ mit Rechnung), Erklärung,
/// Runde starten. Bis 28.11.2026 abends stand dazwischen „Topf“, das ließ sich ohne den Grundwert nicht nachrechnen.
struct TileSheet: View {
  @Environment(AppModel.self) private var app
  let tileKey: String
  let close: () -> Void
  let start: () -> Void
  @State private var report = false
  /// Das Blatt ist so hoch wie sein Inhalt, wie im Prototyp.
  @State private var height: CGFloat = 380

  var body: some View {
    let pub = app.mapPublic[tileKey]
    let look = app.look(tileKey)
    let info = TileText(app: app, key: tileKey)
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 12) {
          HexBadge(fill: Color(hex: look.fill), rim: look.contested ? Palette.amber : nil, width: 44)
          VStack(alignment: .leading, spacing: 3) {
            Text(pub?.name ?? "Kachel").font(.system(size: 19, weight: .semibold))
            Text(info.chip).font(.system(size: 12)).foregroundStyle(Palette.muted)
          }
          Spacer()
          Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.muted)
              .frame(width: 44, height: 44)
          }
          .accessibilityLabel("Schließen")
        }
        HStack(spacing: 8) {
          fact(info.firstLabel, info.firstValue)
          fact("Für dich", forMe.text, coin: forMe.coin, parts: forMe.parts)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 16)
        Text(info.text).bodyText(14, color: Palette.body2).padding(.top, 14)
        if let td = app.today[tileKey] {
          if td.scored == true {
            Text("Heute schon gewertet. Morgen zählt sie wieder.").bodyText(13).padding(.top, 8)
          } else if let secs = td.seconds, secs > 0 {
            Text("Heute schon \(Format.minutes(secs)) von \(Format.minutes(td.minSeconds ?? 0)) Minuten hier.")
              .bodyText(13).padding(.top, 8)
          }
        }
        Button(info.here ? "Runde hier starten" : "Hinlaufen und Runde starten", action: start)
          .buttonStyle(PrimaryButtonStyle())
          .padding(.top, 16)
          .disabled(app.header?.status != "running")
        Button("Hier wurde nicht gesammelt?") { report.toggle() }
          .buttonStyle(LinkButtonStyle())
          .padding(.top, 6)
        if report {
          HStack(alignment: .top, spacing: 8) {
            Text("Melden kommt noch. Ablagerungen und Spritzen bitte über den Mängelmelder der Stadt.")
              .bodyText(12, color: Palette.body2)
            ComingSoonTag()
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12))
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 22)
      .padding(.bottom, 10)
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .background(Palette.card)
    .presentationDetents([.height(height + 12)])
  }

  /// „Für dich“ wie auf der Karte, fertig vom Server (`map_for_me`), darunter benannt, woraus die Zahl besteht,
  /// mit denselben Wörtern wie die Abrechnung nach der Runde: „5 Grundwert“ und „12 Topf“, mit Lagefaktor
  /// „44 Topf (22 × 2, belebt)“. Grundwert und Topfpunkte kommen vom Server und ergeben zusammen genau den Wert.
  /// Den Topf in der Klammer zeigt die App als Topfpunkte geteilt durch den Faktor mit höchstens einer
  /// Nachkommastelle, damit die Rechnung aufgeht (bei Faktor 1,5 bis auf die Rundung der Wertung); der echte
  /// Topf mit zwei Nachkommastellen ergäbe bei gerundeter Anzeige oft einen Punkt Unterschied. Haken ohne
  /// Rechnung, wenn heute schon gewertet, „–“ außerhalb laufender Challenges. Bis 28.11.2026 abends stand dort
  /// nur „5 + 12“, das sagte nicht, woher die Zahlen kommen.
  private var forMe: (text: String, coin: Bool, parts: [String]) {
    guard let v = app.pointsNow(tileKey) else { return ("–", false, []) }
    if app.scoredToday(tileKey) { return ("✓", false, []) }
    guard let row = app.mapForMe[tileKey], let base = row.basePoints, let pot = row.potPointsForMe else {
      return ("+\(v)", true, [])
    }
    let f = row.factor ?? 1
    var potLine = "\(pot) Topf"
    if f > 1 {
      // Geschützte Leerzeichen: Wird es eng, rutscht die Klammer als Ganzes in die nächste Zeile, statt nach „×“
      // umzubrechen.
      let place = TileText.place(f).map { ",\u{00A0}" + $0 } ?? ""
      potLine += " (\(Format.number(Double(pot) / f, digits: 1))\u{00A0}×\u{00A0}\(Format.number(f))\(place))"
    }
    return ("+\(v)", true, ["\(base) Grundwert", potLine])
  }

  private func fact(_ label: String, _ value: String, coin: Bool = false, parts: [String] = []) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label).font(.system(size: 11)).foregroundStyle(Palette.muted)
      (coin ? Text.points(value, size: 14) : Text(value))
        .font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
      ForEach(parts, id: \.self) { line in
        Text(line).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(10)
    .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12))
  }
}

/// Texte des Kachelblatts aus dem Zustand des Servers.
@MainActor
struct TileText {
  var chip = ""
  var firstLabel = "Zuletzt"
  var firstValue = "noch nie"
  var text = ""
  var here = false

  init(app: AppModel, key: String, now: Date = Date()) {
    let pub = app.mapPublic[key]
    let tm = app.mapTeam[key]
    let rules = app.rules
    let state = tm?.state ?? pub?.state ?? "open"
    let owner = tm?.ownerName ?? pub?.teamName
    let myTeam = app.header?.teamName ?? "Ihr"
    let openAt = tm?.openAt ?? pub?.openAt
    let strength = state == "pale" ? "blass" : "kräftig"

    if let me = app.location.lastLocation, let p = pub, let edge = rules?.tileEdgeM {
      here = me.distance(from: CLLocation(latitude: p.lat, longitude: p.lon)) <= edge
    }

    if tm?.contested == true {
      let ours = tm?.ourMinutes ?? 0, other = tm?.otherMinutes ?? 0
      chip = ours >= other ? "umkämpft · ihr führt knapp" : "umkämpft · \(owner ?? "ein anderes Team") führt"
      firstLabel = "Teamminuten"
      firstValue = ours >= other ? "ihr \(ours) · andere \(other)" : "andere \(other) · ihr \(ours)"
      text = ours >= other ? "Ihr führt knapp. Eine Runde sichert sie."
        : "Ihr liegt \(other - ours) Teamminuten zurück. Sammeln holt sie zu euch zurück."
      return
    }
    switch state {
    case "strong", "pale":
      firstLabel = "Gesäubert"
      firstValue = openAt.map { Format.left(until: $0, from: now) } ?? "–"
      if tm?.ours == true {
        chip = "\(myTeam) · \(strength)"
        if state == "pale" {
          text = "Eine Runde hier hält sie für euch."
        } else if let open = rules?.fadeOpen, let strong = rules?.fadeStrong {
          text = "Als gesäubert zählt sie \(Format.span(open)), nach \(Format.span(strong)) wird die Farbe blass."
        }
      } else if let owner, tm?.ownerIsOpen != true {
        chip = "\(owner) · \(strength)"
        firstLabel = "Teamminuten"
        firstValue = tm.map { "andere \($0.otherMinutes ?? 0) · ihr \($0.ourMinutes ?? 0)" } ?? firstValue
        if tm == nil { firstLabel = "Gesäubert" }
        if let w = rules?.teamWindow {
          text = "Die Farbe bekommt das Team mit den meisten Teamminuten in \(Format.span(w, dative: true))."
        }
      } else {
        chip = "gesäubert · ohne Teamfarbe"
        text = "Wer ohne Team sammelt, hält Kacheln neutral. Eine Runde färbt sie für euch."
      }
    default:
      let full = (pub?.potLevel ?? 0) >= 2
      chip = full ? "offen · Topf voll" : "offen"
      firstLabel = "Zuletzt"
      firstValue = pub?.lastScoredAt.map { Format.ago($0, from: now) } ?? "noch nie"
      text = "Je länger niemand hier war, desto mehr bringt sie."
    }
    if let place = Self.place(pub?.factor) { chip += " · " + place }
  }

  /// Name der Lage zum Lagefaktor, wie im Zustand des Kachelblatts und in der Rechnung unter „Für dich“.
  static func place(_ factor: Double?) -> String? {
    guard let f = factor, f > 1 else { return nil }
    return f >= 2 ? "belebt" : "gemischt"
  }
}

// MARK: Große Karte

struct BigMapView: View {
  @Environment(AppModel.self) private var app
  let close: () -> Void
  let start: () -> Void
  @State private var selected: String?

  var body: some View {
    ZStack(alignment: .topTrailing) {
      if let c = app.current {
        TileMapView(features: app.tileFeatures(selected: selected),
                    center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                    radius: Double(c.radiusM),
                    showsUser: app.location.isAllowed) { key in
          selected = key
        }
        .ignoresSafeArea()
      }
      Button(action: close) {
        Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
          .foregroundStyle(Palette.text)
          .frame(width: 44, height: 44)
          .background(.white, in: Circle())
          .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
      }
      .padding(16)
      .accessibilityLabel("Schließen")
    }
    .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
      if let key = selected {
        TileSheet(tileKey: key, close: { selected = nil }, start: {
          selected = nil
          close()
          start()
        })
        .environment(app)
        .presentationCornerRadius(26)
        .presentationDragIndicator(.visible)
      }
    }
  }
}
