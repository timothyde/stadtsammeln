import SwiftUI

/// Leiste unten wie im Prototyp: Start, Team, Runde (Mitte, angehoben), Ranglisten, Ich.
struct MainView: View {
  enum Tab { case home, team, ranking, me }

  @Environment(AppModel.self) private var app
  @State private var tab: Tab = .home
  @State private var showBriefing = false
  @State private var showDenied = false
  @AppStorage("briefingSeen") private var briefingSeen = false

  var body: some View {
    VStack(spacing: 0) {
      Group {
        switch tab {
        case .home: HomeView(onTeam: { tab = .team }, onStart: { Task { await startRound() } })
        case .team: TeamView()
        case .ranking: RankingView()
        case .me: ProfileView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      TabBar(tab: $tab) {
        Task { await startRound() }
      }
    }
    .background(Palette.background.ignoresSafeArea())
    .fullScreenCover(isPresented: Binding(get: { app.round.isActive }, set: { if !$0 { app.round.close() } })) {
      RoundFlowView()
        .environment(app)
    }
    .sheet(isPresented: $showBriefing) {
      BriefingSheet {
        briefingSeen = true
        showBriefing = false
        Task { await begin() }
      }
      .environment(app)
    }
    .alert("Runde nicht gestartet", isPresented: Binding(get: { app.round.error != nil && !app.round.isActive },
                                                         set: { if !$0 { app.round.error = nil } })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(app.round.error ?? "")
    }
    .alert("Standort fehlt", isPresented: $showDenied) {
      Button("Einstellungen öffnen") {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      }
      Button("Abbrechen", role: .cancel) {}
    } message: {
      Text("Zum Sammeln braucht die App deinen Standort, sonst zählt keine Runde. Erlaube ihn in den Einstellungen unter Stadtsammeln.")
    }
    .task {
      // Ganz geladen wird beim Start, bei Rückkehr in den Vordergrund, beim Öffnen der großen
      // Karte und nach Live-Meldungen. Dazu alle drei Minuten, weil Verblassen und wachsende
      // Töpfe keine Meldung schicken und eine Meldung verloren gehen kann. Vorher waren es
      // 30 Sekunden, für eine ganze Stadt sind das rund 50 KB gepackt je Abruf und Handy.
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(180))
        if !app.round.isActive { await app.refresh() }
      }
    }
  }

  /// Vor der ersten Runde: Freigabe prüfen (iOS fragt nur einmal) und die Kurzfassung zeigen.
  private func startRound() async {
    if let pending = app.pendingRound {
      await app.round.resume(pending)
      return
    }
    if app.location.isDenied {
      showDenied = true
      return
    }
    guard await app.location.requestPermissionAndWait() else {
      showDenied = true
      return
    }
    if !briefingSeen {
      showBriefing = true
      return
    }
    await begin()
  }

  private func begin() async {
    guard let id = app.currentId else { return }
    await app.round.start(challenge: id)
  }
}

struct TabBar: View {
  @Binding var tab: MainView.Tab
  let onRound: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      item(.home, "Start", "house")
      item(.team, "Team", "person.2")
      Button(action: onRound) {
        VStack(spacing: 3) {
          ZStack {
            Circle().fill(Palette.team)
            Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white).offset(x: 2)
          }
          .frame(width: 62, height: 62)
          .overlay(Circle().stroke(Palette.background, lineWidth: 4))
          Text("Runde").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.teamDark)
        }
        .frame(width: 76)
      }
      .buttonStyle(.plain)
      .offset(y: -28)
      .frame(maxWidth: .infinity)
      .accessibilityLabel("Runde starten")
      item(.ranking, "Ranglisten", "trophy")
      item(.me, "Ich", "person")
    }
    .frame(height: 50, alignment: .top)
    .padding(.top, 6)
    // Trennlinie hinter dem angehobenen Runde-Knopf, sein Ring in Hintergrundfarbe deckt sie ab.
    .background(alignment: .top) {
      ZStack(alignment: .top) {
        Palette.card.ignoresSafeArea(edges: .bottom)
        Rectangle().fill(Palette.border).frame(height: 1)
      }
    }
  }

  private func item(_ t: MainView.Tab, _ title: String, _ icon: String) -> some View {
    Button { tab = t } label: {
      VStack(spacing: 3) {
        Image(systemName: icon).font(.system(size: 20, weight: .regular)).frame(height: 24)
        Text(title).font(.system(size: 11, weight: .medium))
      }
      .foregroundStyle(tab == t ? Palette.team : Palette.tabInactive)
      .frame(maxWidth: .infinity, minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(tab == t ? .isSelected : [])
  }
}

/// Kurzfassung vor der ersten Runde (konzept.md, Abschnitt 7): So geht's, Das brauchst du,
/// Nicht anfassen, der Satz zur Strecke und „Verstanden“. Auch unter Ich erreichbar.
struct BriefingSheet: View {
  @Environment(AppModel.self) private var app
  var onDone: (() -> Void)? = nil
  /// Unter Ich: vorher die Spielregeln der Challenge, alles aus challenge.rules.
  var withRules = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let minutes = app.rules?.minTileSeconds.map { Format.span($0) } ?? "einige Minuten"
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if withRules, let c = app.current {
            H1("Spielregeln", top: 24)
            Text(c.name).bodyText(13).padding(.top, 4)
            RuleList(lines: ChallengeTexts.rules(c.rules, isPublic: c.visibility == "public",
                                                 endsAt: c.endsAt, zone: Format.zone(c.timezone)))
              .padding(.top, 14)
          }
          H1(withRules ? "Sicher sammeln" : "Bevor du losgehst", top: 24)
          VStack(spacing: 10) {
            block("1", "So geht’s", "Beutel mitnehmen, in einem Sechseck \(minutes) sammeln, den Beutel fotografieren und mit nach Hause nehmen.")
            block("2", "Das brauchst du", "Beutel oder Sack, feste Handschuhe, möglichst eine Greifzange.")
            block("3", "Nicht anfassen", "Spritzen und Kanülen nie anfassen, auch nicht mit der Zange, sondern dem Mängelmelder der Stadt melden. Scherben nur mit der Zange und in einem festen Behälter. Batterien, Chemikalien und Unbekanntes liegen lassen. Gesammelt wird auf Gehwegen, Plätzen und Grünflächen, nie auf der Fahrbahn.")
          }
          .padding(.top, 16)
          SoftNote(icon: "location", text: "Während der Runde geht deine Strecke an unseren Server, damit sie zählt. Nach 7 Tagen löschen wir sie. Andere sehen nur Kacheln und Punkte, nie deine Strecke.")
            .padding(.top, 14)
          Text("App und Träger versichern niemanden. Wer allein sammelt, tut es auf eigene Verantwortung.")
            .bodyText(12)
            .padding(.top, 12)
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
      }
      Button(onDone == nil ? "Schließen" : "Verstanden") {
        if let onDone { onDone() } else { dismiss() }
      }
      .buttonStyle(PrimaryButtonStyle())
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
    }
    .background(Palette.background)
    .presentationDragIndicator(.visible)
  }

  private func block(_ n: String, _ title: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      ZStack {
        HexShape().fill(Palette.teamLight)
        Text(n).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
      }
      .frame(width: 26, height: 30)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 15, weight: .semibold))
        Text(text).bodyText(13)
      }
      Spacer(minLength: 0)
    }
    .card(padding: 14)
  }
}
