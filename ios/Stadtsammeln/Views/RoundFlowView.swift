import CoreLocation
import SwiftUI

/// Vollbild für die Runde wie im Prototyp: dunkle Karte mit der eigenen Kachel, die sich bis zur
/// Mindestzeit füllt, unten Ring und Knöpfe; Sparansicht ohne Karte; dann Sackfoto, Wohin, Ergebnis.
struct RoundFlowView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    let r = app.round
    ZStack {
      switch r.phase {
      case .idle, .starting:
        ZStack {
          Palette.roundBackground.ignoresSafeArea()
          ProgressView("Runde startet …").tint(Palette.lavender).foregroundStyle(Palette.lavender)
        }
        .preferredColorScheme(.dark)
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
    .animation(.easeOut(duration: 0.28), value: r.phase)
  }
}

// MARK: Laufende Runde

/// Was Ring und Texte gerade zeigen. Zahlen kommen aus send_track, hier wird nur formatiert.
@MainActor
struct RingState {
  var progress: Double = 0
  var scored = false
  var big = "0:00"
  var small = ""
  var hint = ""
  var hexFill = Color(hex: Palette.tileOpen)
  var collect = "0:00"
  var title = ""

  init(app: AppModel, at now: Date) {
    let r = app.round
    let teamColor = app.header?.teamIsOpen == true ? Palette.tileCared : (app.header?.teamColor ?? Palette.teamLightHex)
    collect = Format.minutes(r.collectSecondsShown(at: now))
    if r.lastSync == nil {
      title = "Suche deinen Standort …"
      small = "Der erste Stand kommt gleich"
      hint = "Bleib in diesem Sechseck"
      return
    }
    guard r.inside, let tile = r.tile else {
      title = "Außerhalb des Spielfelds"
      big = "–"
      small = "außerhalb des Gebiets"
      hint = "Geh zurück ins Gebiet, dann zählt die Zeit."
      return
    }
    title = tile.name ?? "Kachel"
    hexFill = Color(hex: app.look(tile.tileKey).fill)
    if tile.playable == false {
      big = "–"
      small = "Diese Kachel zählt nicht"
      hint = "Geh in ein anderes Sechseck."
      return
    }
    if let p = tile.pointsToday {
      scored = true
      progress = 1
      big = "+\(p)"
      // In einer früheren Runde gewertet: klar sagen, dass es die Punkte nicht noch einmal gibt.
      if r.scored.contains(where: { $0.tileKey == tile.tileKey }) {
        small = "Punkte · Kachel gewertet"
        hint = "Weiter sammeln oder Runde beenden"
      } else {
        small = "Punkte · heute schon gewertet"
        hint = "Weiter zur nächsten Kachel"
      }
      hexFill = Color(hex: teamColor)
      return
    }
    let minSecs = tile.minSeconds ?? r.round?.minTileSeconds ?? 0
    let secs = r.tileSecondsShown(at: now)
    progress = minSecs > 0 ? Double(secs) / Double(minSecs) : 0
    big = Format.minutes(min(secs, minSecs))
    small = "von \(Format.minutes(minSecs)) in dieser Kachel"
    let rest = Int((Double(max(0, minSecs - secs)) / 60).rounded(.up))
    hint = secs < 120 ? "Bleib in diesem Sechseck" : "Noch \(rest) Min., dann zählt die Kachel"
  }
}

struct RunningView: View {
  @Environment(AppModel.self) private var app
  @State private var saver = false
  @State private var safety = false
  @State private var confirmEnd = false
  @State private var showSafetySheet = false

  var body: some View {
    let r = app.round
    ZStack(alignment: .top) {
      Palette.roundBackground.ignoresSafeArea()
      TimelineView(.periodic(from: .now, by: 1)) { ctx in
        let s = RingState(app: app, at: ctx.date)
        if saver {
          saverLayout(s)
        } else {
          mapLayout(s, now: ctx.date)
        }
      }
      if let toast = r.toast {
        ToastView(text: "Kachel gewertet · +\(toast.points)", background: Palette.toast, foreground: Palette.toastText,
                  coin: true)
          .padding(.top, 110)
          .transition(.scale(scale: 0.9).combined(with: .opacity))
      }
    }
    .preferredColorScheme(.dark)
    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: r.toast)
    .animation(.easeOut(duration: 0.25), value: saver)
    .animation(.easeOut(duration: 0.25), value: safety)
    .confirmationDialog("Runde schon beenden?", isPresented: $confirmEnd, titleVisibility: .visible) {
      Button("Beenden, zählt nicht", role: .destructive) { Task { await r.end() } }
      Button("Weiter sammeln", role: .cancel) {}
    } message: {
      Text("Runden unter \(Format.span(r.round?.roundMin ?? 0, dative: true)) zählen nicht.")
    }
    .sheet(isPresented: $showSafetySheet) { SafetySheet() }
  }

  // MARK: Mit Karte

  private func mapLayout(_ s: RingState, now: Date) -> some View {
    ZStack(alignment: .top) {
      map(s).ignoresSafeArea()
      VStack(alignment: .leading, spacing: 6) {
        liveRow(s)
        Text(s.title).font(.system(size: 20, weight: .semibold)).lineLimit(1)
      }
      .foregroundStyle(Palette.lavender)
      .padding(.horizontal, 20)
      .padding(.top, 8)
      .padding(.bottom, 14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.roundBackground.opacity(0.9).ignoresSafeArea(edges: .top))
      VStack(spacing: 0) {
        Spacer()
        panel(s)
      }
    }
  }

  private func map(_ s: RingState) -> some View {
    let r = app.round
    let key = r.inside ? r.tile?.tileKey : nil
    var features = app.tileFeatures(selected: key, selectedStroke: "#FFFFFF")
    if let key, let ring = app.outlines[key], !s.scored {
      let color = app.header?.teamIsOpen == true ? Palette.tileCared : (app.header?.teamColor ?? Palette.teamLightHex)
      if let f = TileFeature.filled(ring: ring, fraction: s.progress, color: color) { features.append(f) }
    }
    let c = app.current
    let center = app.location.lastLocation?.coordinate
      ?? CLLocationCoordinate2D(latitude: c?.lat ?? 0, longitude: c?.lon ?? 0)
    return TileMapView(features: features, center: center, radius: Double(c?.radiusM ?? 500),
                       showsUser: true, followUser: true, dark: true, followZoom: 16.0)
  }

  private func liveRow(_ s: RingState) -> some View {
    HStack {
      HStack(spacing: 8) {
        LiveDot()
        Text("Runde läuft")
      }
      Spacer()
      Text("Sammelzeit \(s.collect)").monospacedDigit()
    }
    .font(.system(size: 13))
    .foregroundStyle(Palette.lavenderMuted)
  }

  private func panel(_ s: RingState) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .center, spacing: 16) {
        RingView(state: s, size: 104, lineWidth: 10)
        VStack(alignment: .leading, spacing: 6) {
          (s.scored ? Text.points(s.big, size: 40) : Text(s.big))
            .font(.system(size: 40, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
          Text(s.small).font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted)
        }
        Spacer(minLength: 0)
        Button { saver = true } label: {
          Image(systemName: "moon").font(.system(size: 20)).foregroundStyle(Palette.lavenderMuted)
            .frame(width: 44, height: 44)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityLabel("Sparansicht ohne Karte")
      }
      .fixedSize(horizontal: false, vertical: true)
      Text(s.hint).font(.system(size: 15)).padding(.top, 14)
      Text("Das helle Sechseck ist deine Kachel, es füllt sich in eurer Farbe.")
        .font(.system(size: 11)).foregroundStyle(Palette.darkMuted).padding(.top, 4)
      syncLine
      if safety { safetyCard.padding(.top, 12) }
      buttons.padding(.top, 16)
    }
    .foregroundStyle(Palette.lavender)
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 12)
    .background(Palette.roundBackground, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
    .background(alignment: .bottom) { Palette.roundBackground.frame(height: 60).ignoresSafeArea(edges: .bottom) }
  }

  // MARK: Sparansicht

  private func saverLayout(_ s: RingState) -> some View {
    VStack(spacing: 0) {
      liveRow(s)
      HStack {
        Text(s.title).font(.system(size: 22, weight: .semibold)).lineLimit(1)
        Spacer()
        Button { saver = false } label: {
          Label("Karte", systemImage: "map").font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.lavenderMuted)
            .frame(minHeight: 44)
        }
      }
      .padding(.top, 2)
      RingView(state: s, size: 264, lineWidth: 16, showText: true)
        .padding(.top, 34)
      Text(s.hint).font(.system(size: 15)).multilineTextAlignment(.center).padding(.top, 24)
      syncLine
      if safety { safetyCard.padding(.top, 16) }
      Spacer(minLength: 16)
      buttons
    }
    .foregroundStyle(Palette.lavender)
    .padding(.horizontal, 24)
    .padding(.top, 16)
    .padding(.bottom, 12)
  }

  // MARK: Gemeinsam

  @ViewBuilder private var syncLine: some View {
    if let problem = app.round.syncProblem {
      Text("Nicht gesendet: \(problem)").font(.system(size: 12)).foregroundStyle(Palette.amberLight).padding(.top, 8)
    }
  }

  private var safetyCard: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Feste Handschuhe, möglichst eine Greifzange. Spritzen nie anfassen, sondern dem Mängelmelder melden. Nur auf Gehwegen, Plätzen und Grünflächen, nie auf der Fahrbahn.")
        .font(.system(size: 13)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
      Button("Alles zu Sicher sammeln") { showSafetySheet = true }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Palette.lavenderMuted)
    }
    .foregroundStyle(Palette.lavender)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
    .background(Palette.teamDark, in: RoundedRectangle(cornerRadius: 16))
    .transition(.opacity.combined(with: .offset(x: -12)))
  }

  private var buttons: some View {
    let r = app.round
    return GeometryReader { geo in
      let w = geo.size.width - 10
      HStack(spacing: 10) {
        Button("Sicherheit") { safety.toggle() }
          .buttonStyle(SecondaryButtonStyle(border: Palette.team, textColor: Palette.lavender, fill: .clear))
          .frame(width: w / 2.4)
        Button {
          let tooShort = Date().timeIntervalSince(r.round?.startedAt ?? Date()) < Double(r.round?.roundMin ?? 0)
          if tooShort { confirmEnd = true } else { Task { await r.end() } }
        } label: {
          if r.phase == .ending { ProgressView().tint(Palette.teamDark) } else { Text("Runde beenden") }
        }
        .buttonStyle(PrimaryButtonStyle(color: Palette.lavender, textColor: Palette.teamDark))
        .frame(width: w * 1.4 / 2.4)
        .disabled(r.phase == .ending)
      }
    }
    .frame(height: 54)
  }
}

struct LiveDot: View {
  @State private var pulse = false
  var body: some View {
    Circle().fill(Palette.liveDot).frame(width: 8, height: 8)
      .opacity(pulse ? 0.5 : 1)
      .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true } }
  }
}

/// Ring wie im Prototyp: Spur #2E2B4D, Fortschritt in Teamfarbe, nach der Wertung in Bernstein,
/// in der Mitte ein kleines Sechseck in der Farbe der Kachel.
struct RingView: View {
  let state: RingState
  let size: CGFloat
  let lineWidth: CGFloat
  var showText = false
  @State private var flip = false

  var body: some View {
    let radius = size * (size > 200 ? 112.0 / 264 : 44.0 / 104)
    ZStack {
      Circle().stroke(Palette.ringTrack, lineWidth: lineWidth).frame(width: radius * 2, height: radius * 2)
      Circle()
        .trim(from: 0, to: min(1, max(0, state.progress)))
        .stroke(state.scored ? Palette.toast : Palette.teamLight, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .frame(width: radius * 2, height: radius * 2)
        .animation(.linear(duration: 0.9), value: state.progress)
      VStack(spacing: 0) {
        HexShape().fill(state.hexFill).frame(width: 30, height: 35)
          .rotationEffect(.degrees(state.scored && !flip ? -120 : 0))
          .scaleEffect(state.scored && !flip ? 0.2 : 1)
        if showText {
          (state.scored ? Text.points(state.big, size: 50) : Text(state.big))
            .font(.system(size: 50, weight: .semibold)).monospacedDigit().padding(.top, 10)
            .lineLimit(1).minimumScaleFactor(0.6)
          Text(state.small).font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted)
            .multilineTextAlignment(.center).frame(maxWidth: 170).padding(.top, 8)
        }
      }
    }
    .frame(width: size, height: size)
    .onChange(of: state.scored) { _, scored in
      if scored {
        flip = false
        withAnimation(.spring(response: 0.6, dampingFraction: 0.5)) { flip = true }
      }
    }
    .onAppear { flip = state.scored }
  }
}

struct SafetySheet: View {
  var body: some View {
    NavigationStack {
      List {
        Label("Feste Handschuhe, Greifzange empfohlen, danach Hände waschen.", systemImage: "hand.raised")
        Label("Spritzen und Kanülen nie anfassen, auch nicht mit der Zange, sondern dem Mängelmelder der Stadt melden.",
              systemImage: "exclamationmark.triangle")
        Label("Scherben nur mit der Zange und in einem festen Behälter in den Sack.", systemImage: "cup.and.saucer")
        Label("Batterien, Akkus, Einweg-E-Zigaretten, Spraydosen, Chemikalien und Unbekanntes liegen lassen.",
              systemImage: "bolt.slash")
        Label("Nicht in Gebüsch, Laub oder Ritzen greifen, die man nicht einsieht.", systemImage: "eye.slash")
        Label("Auf Gehwegen, Plätzen und Grünflächen sammeln, nie auf Fahrbahn, Gleisen, Böschungen oder Ufern.",
              systemImage: "figure.walk")
        Label("Säcke nie im öffentlichen Raum abstellen, auch nicht kurz neben Papierkörben.", systemImage: "trash.slash")
        Label("Kinder unter 16 sammeln in der Runde einer erwachsenen Person mit.", systemImage: "person.2")
        Label("Notruf 112", systemImage: "phone")
      }
      .navigationTitle("Sicher sammeln")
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
  @State private var hint: String?
  @State private var flash = false

  private let options: [Double] = [0.5, 1, 2, 3]

  var body: some View {
    let r = app.round
    ZStack {
      Palette.photoBackground.ignoresSafeArea()
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text("Sackfoto").font(.system(size: 22, weight: .semibold))
          Text("Nur das Gesammelte fotografieren, keine Personen, Kennzeichen oder Hauseingänge.")
            .font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted).lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6)
          Button { capture() } label: { frame }
            .buttonStyle(.plain)
            .padding(.top, 16)
            .accessibilityLabel(image == nil ? "Foto aufnehmen" : "Foto neu aufnehmen")
          if image == nil {
            VStack(spacing: 12) {
              Button { capture() } label: {
                ZStack {
                  Circle().stroke(Palette.lavender, lineWidth: 4).frame(width: 78, height: 78)
                  Circle().fill(Palette.lavender).frame(width: 60, height: 60)
                }
              }
              .accessibilityLabel("Foto aufnehmen")
              Text(PhotoProcessor.hasCamera ? "Ohne Foto zählt die Runde nicht." : "Im Simulator kommt ein Ersatzfoto.")
                .font(.system(size: 12)).foregroundStyle(Palette.lavenderMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 30)
          } else {
            Text("Wie viel ist es?").font(.system(size: 15, weight: .semibold)).padding(.top, 20)
            FlowLayout(hSpacing: 8, vSpacing: 8) {
              ForEach(options.filter { $0 <= (r.round?.bagsMax ?? 3) }, id: \.self) { v in
                Button(Format.bags(v)) {
                  bags = v
                  hint = nil
                }
                .buttonStyle(ChipButtonStyle(selected: bags == v, onDark: true))
              }
            }
            .padding(.top, 10)
            Text("Die Menge zählt nicht für die Punkte, nur für die Säcke.")
              .font(.system(size: 12)).foregroundStyle(Palette.lavenderMuted).padding(.top, 10)
            if let hint { Text(hint).font(.system(size: 13)).foregroundStyle(Palette.amberLight).padding(.top, 8) }
            if let e = r.error { Text(e).font(.system(size: 13)).foregroundStyle(Palette.amberLight).padding(.top, 8) }
            Button {
              guard let image else { return }
              guard let bags else {
                hint = "Wähle die Menge, auch ein halber Sack zählt."
                return
              }
              Task { await r.submitPhoto(image, bags: bags) }
            } label: {
              if r.busy { ProgressView().tint(Palette.teamDark) } else { Text("Weiter") }
            }
            .buttonStyle(PrimaryButtonStyle(color: Palette.lavender, textColor: Palette.teamDark))
            .disabled(r.busy)
            .padding(.top, 22)
          }
        }
        .foregroundStyle(Palette.lavender)
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 20)
      }
    }
    .preferredColorScheme(.dark)
    .onAppear {
      image = r.photo
      bags = r.bags
    }
    .fullScreenCover(isPresented: $showCamera) {
      CameraPicker(onImage: { img in
        took(img)
        showCamera = false
      }, onCancel: { showCamera = false })
      .ignoresSafeArea()
    }
  }

  private var frame: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 22).fill(Palette.photoFrame)
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
          .frame(maxWidth: .infinity, maxHeight: 320)
          .clipped()
      } else {
        RoundedRectangle(cornerRadius: 18)
          .strokeBorder(Palette.team, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
          .padding(28)
        Text("Beutel in den Rahmen").font(.system(size: 14)).foregroundStyle(Palette.lavenderMuted)
      }
      if flash { Color.white.transition(.opacity) }
    }
    .frame(height: 320)
    .clipShape(RoundedRectangle(cornerRadius: 22))
  }

  private func capture() {
    if PhotoProcessor.hasCamera { showCamera = true } else { took(PhotoProcessor.simulatorPlaceholder()) }
  }

  private func took(_ img: UIImage?) {
    image = img
    flash = true
    withAnimation(.easeOut(duration: 0.35)) { flash = false }
  }
}

// MARK: Wohin

struct DestinationView: View {
  @Environment(AppModel.self) private var app
  @State private var choice: String?
  @State private var hint: String?

  var body: some View {
    let r = app.round
    let bigHint = (r.bags ?? 0) >= (r.round?.bagsHintMin ?? .infinity) && choice == "home_bin"
    VStack(alignment: .leading, spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          BackButton(label: "Zurück zum Foto") { r.backToPhoto() }
          H1("Wohin kommt der Sack?")
          Text("Säcke nie im öffentlichen Raum abstellen, auch nicht kurz neben Papierkörben oder an der Haltestelle.")
            .bodyText().padding(.top, 8)
          VStack(spacing: 10) {
            option("home_bin", "Nehme ich mit in meine Restmülltonne", "bis zu einem vollen Sack")
            option("pickup", "Zum Abholort meiner angemeldeten Aktion", "mehr als ein Sack nur als angemeldete Aktion")
          }
          .padding(.top, 20)
          if bigHint {
            Text("Mehr als ein voller Sack geht nur als angemeldete Aktion beim Abfallbetrieb, an deren Abholort.")
              .bodyText(13, color: Palette.amberDark).padding(.top, 12)
          }
          if let hint { Text(hint).font(.system(size: 13)).foregroundStyle(Palette.amberDark).padding(.top, 12) }
          ErrorText(text: r.error)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
      }
      Button {
        guard let choice else {
          hint = "Wähle aus, wohin der Sack kommt."
          return
        }
        Task { await r.finish(destination: choice) }
      } label: {
        if r.phase == .finishing { ProgressView().tint(.white) } else { Text("Runde abschließen") }
      }
      .buttonStyle(PrimaryButtonStyle())
      .disabled(r.phase == .finishing)
      .padding(.horizontal, 20)
      .padding(.bottom, 12)
    }
    .background(Palette.background.ignoresSafeArea())
  }

  private func option(_ key: String, _ title: String, _ sub: String) -> some View {
    let on = choice == key
    return Button {
      choice = key
      hint = nil
    } label: {
      HStack(spacing: 14) {
        ZStack {
          Circle().stroke(on ? Palette.team : Color(hex: Palette.tileCared), lineWidth: 2).frame(width: 22, height: 22)
          if on { Circle().fill(Palette.team).frame(width: 12, height: 12) }
        }
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.leading)
          Text(sub).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        Spacer(minLength: 0)
      }
      .foregroundStyle(Palette.text)
      .padding(16)
      .frame(minHeight: 76)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(on ? Palette.team : Palette.border, lineWidth: 2))
      .contentShape(RoundedRectangle(cornerRadius: 18))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}

// MARK: Ergebnis

struct ResultView: View {
  @Environment(AppModel.self) private var app
  @State private var shown = 0
  @State private var appear = false
  @State private var barNew = false

  var body: some View {
    let r = app.round
    let s = r.summary
    let status = s?.round.status ?? r.round?.status
    let scores = s?.scores ?? []
    let total = s?.myPoints ?? s?.round.points ?? 0
    let teamOpen = app.header?.teamIsOpen == true || s?.team?.isOpen == true
    let teamColor = teamOpen ? Palette.tileCared : (s?.team?.color ?? app.header?.teamColor ?? Palette.teamLightHex)
    ZStack {
      Palette.teamDark.ignoresSafeArea()
      VStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            if status == "void" {
              HexShape().fill(Palette.team).frame(width: 84, height: 97).frame(maxWidth: .infinity).padding(.top, 40)
              Text("Diese Runde zählt nicht").font(.system(size: 24, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.top, 20)
              Text(voidText(s?.round.voidReason)).font(.system(size: 15)).foregroundStyle(Palette.lavenderMuted)
                .multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: .infinity).padding(.top, 10)
            } else if !scores.isEmpty {
              scored(scores: scores, total: total, teamOpen: teamOpen, teamColor: teamColor, summary: s)
            } else {
              HexShape().fill(Palette.team).frame(width: 84, height: 97).frame(maxWidth: .infinity).padding(.top, 40)
              Text("Noch nicht gewertet").font(.system(size: 24, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.top, 20)
              Text(partialText(s?.partial?.first)).font(.system(size: 15)).foregroundStyle(Palette.lavenderMuted)
                .multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: .infinity).padding(.top, 10)
            }
            if let e = r.error {
              Text(e).font(.system(size: 13)).foregroundStyle(Palette.amberLight).padding(.top, 12)
            }
          }
          .padding(.horizontal, 20)
          .padding(.top, 24)
        }
        Button("Zurück zum Start") {
          r.close()
          Task { await app.refresh() }
        }
        .buttonStyle(PrimaryButtonStyle(color: Palette.lavender, textColor: Palette.teamDark))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
      }
      .foregroundStyle(Palette.lavender)
    }
    .preferredColorScheme(.dark)
    .task {
      withAnimation(.spring(response: 0.9, dampingFraction: 0.55)) { appear = true }
      let step = max(1, Int((Double(total) / 24).rounded(.up)))
      while shown < total {
        try? await Task.sleep(for: .milliseconds(40))
        shown = min(total, shown + step)
      }
      try? await Task.sleep(for: .milliseconds(450))
      barNew = true
    }
  }

  @ViewBuilder
  private func scored(scores: [ScoreItem], total: Int, teamOpen: Bool, teamColor: String, summary s: RoundSummary?) -> some View {
    HexShape().fill(Color(hex: teamColor)).frame(width: 84, height: 97)
      .rotationEffect(.degrees(appear ? 0 : -120))
      .scaleEffect(appear ? 1 : 0.2)
      .frame(maxWidth: .infinity)
    Text.points("+\(shown)", size: 68).font(.system(size: 68, weight: .semibold)).monospacedDigit()
      .frame(maxWidth: .infinity).padding(.top, 18)
    Text(teamOpen ? "Punkte für dich" : "Punkte für \(s?.team?.name ?? app.header?.teamName ?? "dein Team")")
      .font(.system(size: 14)).foregroundStyle(Palette.lavenderMuted).frame(maxWidth: .infinity).padding(.top, 8)
    Text(doneLine(scores, teamOpen: teamOpen)).font(.system(size: 16, weight: .semibold))
      .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
    VStack(spacing: 0) {
      if scores.count == 1, let one = scores.first {
        darkRow("Grundwert", "\(one.base ?? 0)", last: false)
        darkRow("Topf \(potText(one))", "\(one.potPoints ?? 0)", last: true)
      } else {
        ForEach(Array(scores.enumerated()), id: \.element.id) { i, item in
          darkRow(item.name ?? "Kachel", "+\(item.points)", last: i == scores.count - 1)
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 4)
    .background(Palette.teamDeep, in: RoundedRectangle(cornerRadius: 16))
    .padding(.top, 20)
    if let before = s?.teamBefore, let after = s?.team, after.isOpen != true {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          if after.rank == 1 {
            // Ganz vorn gibt es keinen Abstand, „0 → 0“ sagt dort nichts.
            Text(before.rank == 1 ? "Ihr bleibt auf Platz 1." : "Ihr seid jetzt auf Platz 1.")
          } else {
            Text("Abstand zu Platz 1")
            Spacer()
            Text("\(Format.thousands(before.gapToFirst ?? 0)) → \(Format.thousands(after.gapToFirst ?? 0))")
              .fontWeight(.semibold)
          }
        }
        .font(.system(size: 14))
        ProgressBar(value: share(barNew ? after : before), track: Palette.teamDark)
      }
      .padding(14)
      .background(Palette.teamDeep, in: RoundedRectangle(cornerRadius: 16))
      .padding(.top, 10)
    }
    if s?.round.status == "awaiting_photo" {
      Text("Die Punkte zählen, sobald das Foto da ist.").font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted)
        .padding(.top, 10)
    }
  }

  private func share(_ t: TeamStanding) -> Double {
    let first = Double(t.firstPoints ?? 0)
    guard first > 0 else { return 1 }
    return Double(t.points ?? 0) / first
  }

  private func potText(_ item: ScoreItem) -> String {
    let pot = Format.number(item.pot ?? 0, digits: 0)
    if let f = item.factor, f > 1 { return "\(pot) × \(Format.number(f))" }
    return pot
  }

  /// Zeile der Abrechnung, rechts eine Punktzahl mit Münze.
  private func darkRow(_ label: String, _ value: String, last: Bool) -> some View {
    HStack {
      Text(label)
      Spacer()
      Text.points(value, size: 14)
    }
    .font(.system(size: 14))
    .padding(.vertical, 10)
    .overlay(alignment: .bottom) {
      if !last { Rectangle().fill(Palette.team).frame(height: 1) }
    }
  }

  private func doneLine(_ scores: [ScoreItem], teamOpen: Bool) -> String {
    if scores.count == 1 {
      let name = scores[0].name ?? "Die Kachel"
      return teamOpen ? "\(name) ist jetzt gesäubert." : "\(name) ist jetzt eure Farbe."
    }
    return teamOpen ? "\(scores.count) Kacheln sind jetzt gesäubert." : "\(scores.count) Kacheln sind jetzt eure Farbe."
  }

  private func partialText(_ p: PartialItem?) -> String {
    guard let p, let min = p.minSeconds, min > 0 else { return "In dieser Runde hat noch keine Kachel gezählt." }
    let done = (p.secondsToday ?? 0) / 60
    let all = min / 60
    return "\(done) von \(all) Minuten in dieser Kachel. Heute noch \(max(0, all - done)), dann zählt sie."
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
