import CoreLocation
import SwiftUI

/// Start: dunkle Kopfzeile mit Stand der Challenge, darunter die Karte.
struct HomeView: View {
  @Environment(AppModel.self) private var app
  @State private var selected: String?

  var body: some View {
    VStack(spacing: 0) {
      HeaderView()
      ZStack(alignment: .bottom) {
        if let c = app.current {
          TileMapView(features: app.tileFeatures(selected: selected),
                      center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                      radius: Double(c.radiusM),
                      showsUser: app.location.isAllowed) { tileKey in
            selected = tileKey
          }
          .ignoresSafeArea(edges: .horizontal)
        }
        VStack(spacing: 8) {
          if let pending = app.pendingRound {
            PendingRoundBanner(round: pending)
          }
          if selected == nil { NextMoveCard() }
        }
        .padding(12)
      }
    }
    .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
      if let tileKey = selected {
        TileSheet(tileKey: tileKey) { selected = nil }
          .presentationDetents([.height(360), .medium])
          .environment(app)
      }
    }
    .onAppear { app.location.requestPermission() }
  }
}

struct HeaderView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let h = app.header
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(h?.name ?? app.current?.name ?? "Challenge").font(.headline)
        Spacer()
        Text(timeText(h)).font(.subheadline.monospacedDigit()).opacity(0.85)
      }
      HStack(alignment: .firstTextBaseline, spacing: 18) {
        VStack(alignment: .leading, spacing: 2) {
          Text("\(h?.myPoints ?? 0)").font(.system(size: 34, weight: .bold).monospacedDigit())
          Text(pointsCaption(h)).font(.caption).opacity(0.75)
        }
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Circle().fill(Color(hex: h?.teamColor ?? "#B4B2A9")).frame(width: 10, height: 10)
            Text(h?.teamName ?? "Offenes Team").font(.subheadline.bold()).lineLimit(1)
          }
          Text(teamLine(h)).font(.caption).opacity(0.8)
        }
        Spacer()
        VStack(alignment: .trailing, spacing: 2) {
          Text("\(Int((h?.caredPercent ?? 0).rounded())) %").font(.title3.bold().monospacedDigit())
          Text("gesäubert").font(.caption).opacity(0.75)
        }
      }
      if let e = app.lastError {
        Text(e).font(.caption).foregroundStyle(Palette.amberLight).lineLimit(2)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .foregroundStyle(.white)
    .background(Palette.teamDark)
  }

  private func timeText(_ h: ChallengeHeader?) -> String {
    guard let h else { return "" }
    switch h.status {
    case "running": return "noch \(Format.duration(Int(h.endsAt.timeIntervalSinceNow)))"
    case "ended": return "beendet"
    case "scheduled": return "Start \(Format.dayTime(h.startsAt))"
    default: return "noch nicht gestartet"
    }
  }

  private func pointsCaption(_ h: ChallengeHeader?) -> String {
    let pending = h?.myPointsPending ?? 0
    return pending > 0 ? "Punkte · \(pending) warten aufs Foto" : "deine Punkte"
  }

  private func teamLine(_ h: ChallengeHeader?) -> String {
    guard let h else { return "" }
    if h.teamIsOpen == true { return "außer Konkurrenz · gründe ein Team" }
    let rank = h.teamRank.map { "Platz \($0) von \(h.teamCount ?? $0)" } ?? "noch ohne Platz"
    if let gap = h.gapToFirst, gap > 0 { return "\(rank) · \(gap) bis Platz 1" }
    return "\(rank) · \(h.teamPoints ?? 0) Punkte"
  }
}

struct NextMoveCard: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Dein nächster Zug").font(.caption.bold()).foregroundStyle(Palette.muted)
      if app.header?.status != "running" {
        Text(app.header?.status == "ended" ? "Die Challenge ist vorbei." : "Die Challenge hat noch nicht begonnen. Runden zählen ab dem Start.")
          .font(.subheadline)
      } else if let best = app.bestTile, let value = best.valueNow {
        Text("\(best.name): \(value) Punkte").font(.headline)
        Text("Tippe auf eine Kachel für Details oder starte unten eine Runde.").font(.caption).foregroundStyle(Palette.muted)
      } else {
        Text("Starte unten eine Runde.").font(.headline)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }
}

struct PendingRoundBanner: View {
  @Environment(AppModel.self) private var app
  let round: MyRound

  var body: some View {
    Button {
      Task { await app.round.resume(round) }
    } label: {
      HStack {
        Image(systemName: round.status == "running" ? "figure.walk" : "camera.fill")
        Text(round.status == "running" ? "Deine Runde läuft noch. Weiter" : "Deine Runde wartet aufs Sackfoto")
          .font(.subheadline.bold())
        Spacer()
        Image(systemName: "chevron.right")
      }
      .padding(14)
      .background(Palette.amberLight, in: RoundedRectangle(cornerRadius: 14))
      .foregroundStyle(Palette.text)
    }
  }
}

/// Kachelblatt: was die Kachel gerade wert ist und wem sie gehört.
struct TileSheet: View {
  @Environment(AppModel.self) private var app
  let tileKey: String
  let close: () -> Void

  var body: some View {
    let pub = app.mapPublic[tileKey]
    let tm = app.mapTeam[tileKey]
    let td = app.today[tileKey]
    VStack(alignment: .leading, spacing: 14) {
      Text(pub?.name ?? "Kachel").font(.title3.bold())
      Text(stateText(pub: pub, team: tm)).foregroundStyle(Palette.muted)
      HStack(spacing: 12) {
        fact("\(pub?.valueNow ?? 0)", "Punkte jetzt")
        fact(Format.number(pub?.pot ?? 0), "im Topf")
        fact("×" + Format.number(pub?.factor ?? 1), "Lagefaktor")
      }
      if let td, let secs = td.seconds, td.scored != true {
        Text("Heute schon \(Format.minutes(secs)) von \(Format.minutes(td.minSeconds ?? 180)) Minuten hier.")
          .font(.callout)
      }
      if td?.scored == true {
        Text("Heute schon gewertet. Morgen zählt sie wieder.").font(.callout)
      }
      if tm?.contested == true {
        Label("Umkämpft: ein anderes Team sammelt hier fast so viel.", systemImage: "flame")
          .font(.callout).foregroundStyle(Palette.amber)
      }
      Spacer(minLength: 0)
      Button("Runde hier starten") {
        close()
        guard let id = app.currentId else { return }
        Task { await app.round.start(challenge: id) }
      }
      .buttonStyle(PrimaryButtonStyle())
    }
    .padding(20)
  }

  private func fact(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value).font(.title3.bold().monospacedDigit())
      Text(label).font(.caption).foregroundStyle(Palette.muted)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(12)
    .background(Palette.background, in: RoundedRectangle(cornerRadius: 12))
  }

  private func stateText(pub: MapPublicRow?, team: MapTeamRow?) -> String {
    let state = team?.state ?? pub?.state ?? "open"
    let owner = team?.ownerName ?? pub?.teamName
    switch state {
    case "strong":
      if team?.ownerIsOpen == true || owner == nil { return "Gesäubert, frisch gesammelt." }
      return team?.ours == true ? "In eurer Farbe, frisch gesammelt." : "In der Farbe von \(owner!)."
    case "pale":
      if let at = pub?.openAt { return "Verblasst, ab \(Format.time(at)) wieder offen." }
      return "Verblasst."
    default:
      return "Offen. Wer hier drei Minuten sammelt, holt den Topf."
    }
  }
}
