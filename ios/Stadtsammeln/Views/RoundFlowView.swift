import CoreLocation
import SwiftUI

/// Vollbild für die Runde: Ring und Karte, dann Sackfoto, Wohin und Ergebnis.
struct RoundFlowView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let r = app.round
    ZStack {
      switch r.phase {
      case .idle, .starting:
        dark { ProgressView("Runde startet …").tint(.white).foregroundStyle(.white) }
      case .running, .ending:
        RunningView()
      case .photo:
        PhotoStepView()
      case .destination, .finishing:
        DestinationView()
      case .result:
        ResultView()
      }
    }
    .animation(.default, value: r.phase)
  }

  private func dark<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    ZStack { Palette.roundBackground.ignoresSafeArea(); content() }
  }
}

// MARK: Laufende Runde

struct RunningView: View {
  @Environment(AppModel.self) private var app
  @State private var saver = false
  @State private var showSafety = false
  @State private var confirmEnd = false

  var body: some View {
    let r = app.round
    let tile = r.tile
    let minSecs = tile?.minSeconds ?? r.round?.minTileSeconds ?? 180
    ZStack(alignment: .top) {
      Palette.roundBackground.ignoresSafeArea()
      VStack(spacing: 16) {
        HStack {
          Button { saver.toggle() } label: {
            Label(saver ? "Karte" : "Sparansicht", systemImage: saver ? "map" : "moon")
          }
          Spacer()
          Button { showSafety = true } label: { Label("Sicherheit", systemImage: "cross.case") }
        }
        .font(.subheadline.bold())
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 20)
        .padding(.top, 8)

        Text(titleText(r)).font(.title3.bold()).foregroundStyle(.white).multilineTextAlignment(.center)
          .padding(.horizontal, 20)

        // Jede Sekunde neu: Serverstand plus Weiterzählen seit der letzten Antwort.
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let secs = r.tileSecondsShown(at: context.date)
          Ring(progress: minSecs > 0 ? Double(secs) / Double(minSecs) : 0,
               done: tile?.pointsToday != nil,
               center: Format.minutes(secs),
               caption: "von \(Format.minutes(minSecs))")
        }
        .frame(width: saver ? 260 : 200, height: saver ? 260 : 200)

        Text(hintText(r)).font(.callout).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
          .padding(.horizontal, 24)

        if !saver, let c = app.current {
          TileMapView(features: app.tileFeatures(selected: tile?.tileKey),
                      center: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon),
                      radius: Double(c.radiusM), showsUser: true, followUser: true, dark: true)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 16)
        } else {
          Spacer()
        }

        TimelineView(.periodic(from: .now, by: 1)) { context in
          HStack {
            stat("\(r.round?.points ?? 0)", "Punkte")
            stat("\(r.round?.tilesScored ?? 0)", "Kacheln")
            stat(Format.minutes(r.collectSecondsShown(at: context.date)), "gesammelt")
          }
        }
        .padding(.horizontal, 20)

        if let problem = r.syncProblem {
          Text("Nicht gesendet: \(problem)").font(.caption).foregroundStyle(Palette.amberLight).padding(.horizontal, 20)
        }

        Button {
          let tooShort = Date().timeIntervalSince(r.round?.startedAt ?? Date()) < Double(r.round?.roundMin ?? 0)
          if tooShort { confirmEnd = true } else { Task { await r.end() } }
        } label: {
          if r.phase == .ending { ProgressView().tint(.white) } else { Text("Runde beenden") }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(r.phase == .ending)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
      }

      if let toast = r.toast {
        Text("Kachel gewertet · +\(toast.points)")
          .font(.headline)
          .padding(.horizontal, 20).padding(.vertical, 12)
          .background(Palette.toast, in: Capsule())
          .foregroundStyle(Palette.text)
          .padding(.top, 60)
          .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
    .animation(.spring, value: r.toast)
    .confirmationDialog("Runde schon beenden?", isPresented: $confirmEnd, titleVisibility: .visible) {
      Button("Beenden, zählt nicht", role: .destructive) { Task { await r.end() } }
      Button("Weiter sammeln", role: .cancel) {}
    } message: {
      Text("Runden unter \(Format.minutes(r.round?.roundMin ?? 0)) Minuten zählen nicht.")
    }
    .sheet(isPresented: $showSafety) { SafetySheet() }
  }

  private func titleText(_ r: RoundController) -> String {
    if r.lastSync == nil { return "Suche deinen Standort …" }
    guard r.inside, let tile = r.tile else { return "Außerhalb des Spielfelds" }
    return tile.name ?? "Kachel"
  }

  private func hintText(_ r: RoundController) -> String {
    guard let tile = r.tile, r.inside else {
      return r.lastSync == nil ? "Der erste Stand kommt nach ein paar Sekunden." : "Geh zurück in den Kreis, dann zählt die Zeit."
    }
    if tile.playable == false { return "Diese Kachel zählt nicht." }
    if let p = tile.pointsToday { return "Heute schon gewertet (+\(p)). Weiter zur nächsten Kachel." }
    let value = tile.valueNow.map { " Jetzt \($0) Punkte wert." } ?? ""
    return "Bleib in diesem Sechseck." + value
  }

  private func stat(_ value: String, _ label: String) -> some View {
    VStack(spacing: 2) {
      Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(.white)
      Text(label).font(.caption).foregroundStyle(.white.opacity(0.6))
    }
    .frame(maxWidth: .infinity)
  }
}

struct Ring: View {
  let progress: Double
  let done: Bool
  let center: String
  let caption: String

  var body: some View {
    ZStack {
      Circle().stroke(Color.white.opacity(0.12), lineWidth: 16)
      Circle()
        .trim(from: 0, to: done ? 1 : min(1, max(0, progress)))
        .stroke(done ? Palette.toast : Palette.teamLight, style: StrokeStyle(lineWidth: 16, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(.linear(duration: 0.9), value: progress)
      VStack(spacing: 2) {
        Text(center).font(.system(size: 44, weight: .bold).monospacedDigit()).foregroundStyle(.white)
        Text(caption).font(.subheadline).foregroundStyle(.white.opacity(0.65))
      }
    }
  }
}

struct SafetySheet: View {
  var body: some View {
    NavigationStack {
      List {
        Label("Handschuhe tragen, am besten mit Greifzange sammeln.", systemImage: "hand.raised")
        Label("Spritzen, Scherben und Unbekanntes liegen lassen und melden.", systemImage: "exclamationmark.triangle")
        Label("Auf Gehwegen bleiben, nicht auf die Fahrbahn, nicht an Gleise oder Ufer.", systemImage: "figure.walk")
        Label("Säcke nie im öffentlichen Raum abstellen, auch nicht kurz neben Papierkörben.", systemImage: "trash.slash")
        Label("Bist du jünger als 18, sammle mit einer erwachsenen Person.", systemImage: "person.2")
        Label("Notruf 112", systemImage: "phone")
      }
      .navigationTitle("Sicherheit")
      .navigationBarTitleDisplayMode(.inline)
    }
    .presentationDetents([.medium, .large])
  }
}

// MARK: Sackfoto

struct PhotoStepView: View {
  @Environment(AppModel.self) private var app
  @State private var image: UIImage?
  @State private var showCamera = false
  @State private var bags: Double?

  private let options: [Double] = [0.5, 1, 2, 3]

  var body: some View {
    let r = app.round
    ZStack {
      Palette.photoBackground.ignoresSafeArea()
      VStack(alignment: .leading, spacing: 18) {
        Text("Sackfoto").font(.largeTitle.bold()).foregroundStyle(.white).padding(.top, 20)
        Text("Fotografiere deinen Sack. Erst mit Foto zählen deine Punkte.")
          .foregroundStyle(.white.opacity(0.7))

        Button {
          if PhotoProcessor.hasCamera { showCamera = true } else { image = PhotoProcessor.simulatorPlaceholder() }
        } label: {
          ZStack {
            RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.08))
            if let image {
              Image(uiImage: image).resizable().scaledToFill()
                .clipShape(RoundedRectangle(cornerRadius: 18))
            } else {
              VStack(spacing: 8) {
                Image(systemName: "camera.fill").font(.system(size: 36))
                Text(PhotoProcessor.hasCamera ? "Kamera öffnen" : "Ersatzfoto (Simulator)").font(.headline)
              }
              .foregroundStyle(.white)
            }
          }
          .frame(height: 240)
          .clipped()
        }

        Text("Wie viel ist es?").font(.headline).foregroundStyle(.white)
        HStack(spacing: 8) {
          ForEach(options.filter { $0 <= (r.round?.bagsMax ?? 3) }, id: \.self) { v in
            Button { bags = v } label: {
              Text(Format.bags(v)).font(.subheadline.bold()).lineLimit(2).minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44).padding(.vertical, 6).padding(.horizontal, 4)
                .background(bags == v ? Palette.team : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(.white)
            }
          }
        }

        if let e = r.error { Text(e).foregroundStyle(Palette.amberLight).font(.callout) }
        Spacer()
        Button {
          guard let image, let bags else { return }
          Task { await r.submitPhoto(image, bags: bags) }
        } label: {
          if r.busy { ProgressView().tint(.white) } else { Text("Weiter") }
        }
        .buttonStyle(PrimaryButtonStyle(color: image != nil && bags != nil ? Palette.team : Palette.muted))
        .disabled(image == nil || bags == nil || r.busy)
        .padding(.bottom, 12)
      }
      .padding(.horizontal, 20)
    }
    .fullScreenCover(isPresented: $showCamera) {
      CameraPicker(onImage: { img in
        image = img
        showCamera = false
      }, onCancel: { showCamera = false })
      .ignoresSafeArea()
    }
  }
}

// MARK: Wohin

struct DestinationView: View {
  @Environment(AppModel.self) private var app
  @State private var choice: String?

  var body: some View {
    let r = app.round
    let hint = (r.bags ?? 0) >= (r.round?.bagsHintMin ?? 2) && choice == "home_bin"
    VStack(alignment: .leading, spacing: 16) {
      Text("Wohin kommt der Sack?").font(.largeTitle.bold()).padding(.top, 20)
      option("home_bin", "Nehme ich mit in meine Restmülltonne", "house")
      option("pickup", "Zum Abholort meiner angemeldeten Aktion", "mappin.and.ellipse")
      if hint {
        Label("Mehr als ein voller Sack geht nur als angemeldete Aktion beim Abfallbetrieb, an deren Abholort.",
              systemImage: "info.circle")
          .font(.callout)
          .padding(12)
          .background(Palette.amberLight.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
      }
      Text("Säcke nie im öffentlichen Raum abstellen, auch nicht kurz neben Papierkörben, Containern oder Haltestellen.")
        .font(.footnote).foregroundStyle(Palette.muted)
      if let e = r.error { Text(e).foregroundStyle(.red).font(.callout) }
      Spacer()
      Button {
        guard let choice else { return }
        Task { await r.finish(destination: choice) }
      } label: {
        if r.phase == .finishing { ProgressView().tint(.white) } else { Text("Runde abschließen") }
      }
      .buttonStyle(PrimaryButtonStyle(color: choice != nil ? Palette.team : Palette.muted))
      .disabled(choice == nil || r.phase == .finishing)
      .padding(.bottom, 12)
    }
    .padding(.horizontal, 20)
    .background(Palette.background.ignoresSafeArea())
  }

  private func option(_ key: String, _ title: String, _ icon: String) -> some View {
    Button { choice = key } label: {
      HStack(spacing: 12) {
        Image(systemName: icon).font(.title3).frame(width: 28)
        Text(title).font(.headline).multilineTextAlignment(.leading)
        Spacer()
        Image(systemName: choice == key ? "largecircle.fill.circle" : "circle")
      }
      .padding(16)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(choice == key ? Palette.team : Palette.border, lineWidth: 2))
      .foregroundStyle(Palette.text)
    }
  }
}

// MARK: Ergebnis

struct ResultView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let r = app.round
    let s = r.summary
    let status = s?.round.status ?? r.round?.status
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if status == "void" {
          Text("Diese Runde zählt nicht").font(.largeTitle.bold()).padding(.top, 20)
          Text(voidText(s?.round.voidReason)).foregroundStyle(Palette.muted)
        } else {
          Text("+\(s?.myPoints ?? s?.round.points ?? 0)")
            .font(.system(size: 64, weight: .bold).monospacedDigit())
            .foregroundStyle(Palette.team)
            .padding(.top, 20)
          Text(status == "counted" ? "Punkte für diese Runde" : "Punkte, sobald das Foto da ist")
            .foregroundStyle(Palette.muted)
        }

        if let scores = s?.scores, !scores.isEmpty {
          VStack(alignment: .leading, spacing: 10) {
            Text("Gewertete Kacheln").font(.headline)
            ForEach(scores) { item in
              HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(item.name ?? "Kachel").font(.subheadline.bold())
                  Text("Grundwert \(item.base ?? 0) + Topf \(Format.number(item.pot ?? 0)) × \(Format.number(item.factor ?? 1))")
                    .font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer()
                Text("+\(item.points)").font(.headline.monospacedDigit())
              }
            }
          }
          .card()
        }

        if let before = s?.teamBefore, let after = s?.team, after.isOpen != true {
          VStack(alignment: .leading, spacing: 6) {
            Text("Abstand zu Platz 1").font(.headline)
            Text("\(before.gapToFirst ?? 0) → \(after.gapToFirst ?? 0) Punkte")
              .font(.title3.bold().monospacedDigit())
            if let rank = after.rank { Text("\(after.name ?? "Dein Team") ist auf Platz \(rank) von \(after.teams ?? rank).").font(.callout) }
          }
          .card()
        }

        if let partial = s?.partial, !partial.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            Text("Noch nicht gewertet").font(.headline)
            ForEach(partial) { p in
              let secs = p.secondsToday ?? 0
              let min = p.minSeconds ?? 180
              HStack {
                Text(p.name ?? "Kachel").font(.subheadline)
                Spacer()
                Text("\(Format.minutes(secs)) von \(Format.minutes(min)) Min").font(.caption.monospacedDigit())
                  .foregroundStyle(Palette.muted)
              }
            }
            Text("Heute noch den Rest sammeln, dann zählt sie.").font(.caption).foregroundStyle(Palette.muted)
          }
          .card()
        }

        if let e = r.error { Text(e).foregroundStyle(.red).font(.callout) }

        Button("Fertig") {
          r.close()
          Task { await app.refresh() }
        }
        .buttonStyle(PrimaryButtonStyle())
        .padding(.top, 8)
      }
      .padding(20)
    }
    .background(Palette.background.ignoresSafeArea())
  }

  private func voidText(_ reason: String?) -> String {
    switch reason {
    case "too_short": return "Die Runde war kürzer als die Mindestzeit. Nächstes Mal etwas länger sammeln."
    case "no_photo": return "Bis Mitternacht kam kein Sackfoto."
    case "admin": return "Ein Admin hat die Runde verworfen."
    default: return "Die Runde wurde verworfen."
    }
  }
}
