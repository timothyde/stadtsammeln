import CoreLocation
import SwiftUI

/// Ablauf des Erststarts wie in `prototyp/Erststart.dc.html`: Worum es geht, Standort oder
/// Ortssuche, gefundene Challenge oder Leerzustand, Bestätigen, Team, Name im Spiel.
/// Ein Konto entsteht erst bei „Mitmachen“. Standort und Suchtext bleiben nur im Speicher.
@MainActor
@Observable
final class ErststartFlow {
  enum Screen: Hashable {
    case willkommen, code, standort, suche, gefunden, ort, leer, bestaetigen, team, beitreten, gruenden, name
  }

  enum Source: Equatable {
    case gps
    case search(String)
    case code(String)
  }

  var screen: Screen = .willkommen
  private var history: [Screen] = []

  var found: [ChallengeCard] = []
  var source: Source = .gps
  var chosen: ChallengeCard?
  var codeTeam: CodeLookup.Team?
  /// Ort für den Leerzustand; nil heißt „an deinem Standort“.
  var emptyPlace: String?
  var denied = false
  var locationMissing = false
  var searchError: String?
  var teamLabel = ""

  func go(_ s: Screen) {
    history.append(screen)
    screen = s
  }

  /// Wechselt ohne Eintrag im Verlauf, etwa von „Suche“ zum Ergebnis.
  func replace(_ s: Screen) { screen = s }

  func back() {
    if let last = history.popLast() {
      screen = last
      return
    }
    let parent: [Screen: Screen] = [
      .code: .willkommen, .standort: .willkommen, .gefunden: .standort, .ort: .standort, .leer: .ort,
      .bestaetigen: .gefunden, .team: .bestaetigen, .beitreten: .team, .gruenden: .team, .name: .team,
    ]
    screen = parent[screen] ?? .willkommen
  }
}

struct ErststartView: View {
  @State private var flow = ErststartFlow()

  var body: some View {
    ZStack {
      Palette.background.ignoresSafeArea()
      Group {
        switch flow.screen {
        case .willkommen: WillkommenScreen()
        case .code: CodeScreen()
        case .standort: StandortScreen()
        case .suche: SucheScreen()
        case .gefunden: GefundenScreen()
        case .ort: OrtScreen()
        case .leer: LeerScreen()
        case .bestaetigen: BestaetigenScreen()
        case .team: TeamChoiceScreen()
        case .beitreten: TeamJoinScreen()
        case .gruenden: TeamCreateScreen()
        case .name: NameScreen()
        }
      }
      .id(flow.screen)
      .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
    }
    .animation(.easeOut(duration: 0.28), value: flow.screen)
    .environment(flow)
  }
}

// MARK: Gerüst

/// Bildschirm mit Zurück-Knopf, scrollbarem Inhalt und Knöpfen unten.
struct ErstScreen<Content: View, Footer: View>: View {
  var back: (() -> Void)? = nil
  @ViewBuilder var content: () -> Content
  @ViewBuilder var footer: () -> Footer

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if let back { BackButton(action: back) }
        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 20)
      .padding(.top, 4)
      .padding(.bottom, 16)
    }
    .scrollDismissesKeyboard(.interactively)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 0) { footer() }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(Palette.background)
    }
  }
}

struct H1: View {
  let text: String
  var size: CGFloat = 26
  var top: CGFloat = 8

  init(_ text: String, size: CGFloat = 26, top: CGFloat = 8) {
    self.text = text
    self.size = size
    self.top = top
  }

  var body: some View {
    Text(text)
      .font(.system(size: size, weight: .semibold))
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, top)
      .accessibilityAddTraits(.isHeader)
  }
}

struct FieldLabel: View {
  let text: String
  var top: CGFloat = 18
  init(_ text: String, top: CGFloat = 18) {
    self.text = text
    self.top = top
  }

  var body: some View {
    Text(text).font(.system(size: 13, weight: .medium)).padding(.top, top).padding(.bottom, 6)
  }
}

struct ErrorText: View {
  let text: String?
  var body: some View {
    if let text {
      Text(text).font(.system(size: 13)).foregroundStyle(Palette.error).padding(.top, 8)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isStaticText)
    }
  }
}

/// Grauer Hinweiskasten.
struct SoftNote: View {
  var icon: String? = nil
  var iconColor: Color = Palette.team
  let text: String

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      if let icon {
        Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(iconColor)
          .padding(.top, 1)
      }
      Text(text).bodyText(13, color: Palette.body2)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12))
  }
}

// MARK: Worum es geht

struct WillkommenScreen: View {
  @Environment(ErststartFlow.self) private var flow
  private let hero = HexField.hero()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .topLeading) {
          Palette.teamDark
          HexField(cells: hero, popIn: true)
          GeometryReader { geo in
            MeDot().position(x: 195.5 + (geo.size.width - 390) / 2, y: 138)
          }
        }
        .frame(height: 330)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))

        VStack(alignment: .leading, spacing: 0) {
          Text("Saubere Stadt, Sechseck für Sechseck")
            .font(.system(size: 30, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
          VStack(alignment: .leading, spacing: 12) {
            bullet("#7F77DD", "Sammle Müll in einem Sechseck, bis es zählt. Dann trägt es die Farbe deines Teams.")
            bullet("#F2C77F", "Wo lange niemand war, wartet ein voller Topf mit Extrapunkten.")
            bullet("#B4B2A9", "Deine Kommune sieht, wie viel ihrer Straßen und Plätze gesäubert ist.")
          }
          .padding(.top, 16)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 16)
      }
    }
    .ignoresSafeArea(edges: .top)
    .preferredColorScheme(.dark)
    .background(Palette.background)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 6) {
        Button("Challenge in der Nähe finden") { flow.go(.standort) }
          .buttonStyle(PrimaryButtonStyle())
        Button("Ich habe einen Einladungscode") { flow.go(.code) }
          .buttonStyle(LinkButtonStyle())
      }
      .padding(.horizontal, 20)
      .padding(.top, 10)
      .background(Palette.background)
    }
  }

  private func bullet(_ color: String, _ text: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      HexBadge(fill: Color(hex: color), width: 20)
      Text(text).font(.system(size: 14)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Palette.text)
    }
  }
}

// MARK: Einladungscode

struct CodeScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow
  @State private var code = ""
  @State private var error: String?
  @State private var busy = false
  @State private var showAdmin = false
  @FocusState private var focused: Bool

  var body: some View {
    ErstScreen(back: flow.back) {
      H1("Einladungscode")
      Text("Für private Runden, etwa im Verein, in der Firma oder bei einem Test vor Ort. Den Code bekommst du von der Person, die die Runde angelegt hat.")
        .bodyText().padding(.top, 8)
      FieldLabel("Code mit sechs Zeichen", top: 20)
      TextField("", text: $code, prompt: Text("6 Zeichen").foregroundStyle(Palette.placeholder))
        .focused($focused)
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
        .textContentType(.oneTimeCode)
        .multilineTextAlignment(.center)
        .font(.system(size: 24, weight: .semibold))
        .tracking(4)
        .foregroundStyle(Palette.text)
        .frame(height: 60)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.inputBorder))
        .onChange(of: code) { _, v in
          let up = String(v.uppercased().prefix(8))
          if up != v { code = up }
          error = nil
        }
        .onSubmit { Task { await submit() } }
      ErrorText(text: error)
      Button("Nutzer-ID für Admins") { showAdmin = true }
        .font(.system(size: 12))
        .foregroundStyle(Palette.muted)
        .padding(.top, 28)
    } footer: {
      Button {
        Task { await submit() }
      } label: {
        if busy { ProgressView().tint(.white) } else { Text("Weiter") }
      }
      .buttonStyle(PrimaryButtonStyle())
      .disabled(busy)
      Button("Ohne Code eine Challenge in der Nähe finden") { flow.go(.standort) }
        .buttonStyle(LinkButtonStyle())
        .padding(.top, 6)
    }
    .onAppear { focused = true }
    .sheet(isPresented: $showAdmin) { AdminEntrySheet().environment(app) }
  }

  private func submit() async {
    let c = code.trimmingCharacters(in: .whitespaces)
    guard !c.isEmpty else {
      error = "Gib den Code ein, den du bekommen hast."
      return
    }
    busy = true
    defer { busy = false }
    do {
      let lookup = try await app.backend.challengeByCode(c)
      flow.chosen = lookup.challenge
      flow.codeTeam = lookup.team
      flow.source = .code(c)
      focused = false
      flow.go(.bestaetigen)
    } catch {
      let e = AppError.wrap(error)
      self.error = e.hint == "unknown_code" ? "Diesen Code kennen wir nicht. Bitte noch einmal prüfen." : e.message
    }
  }
}

/// Für Admins: Nutzer-ID zeigen (legt dafür ein anonymes Konto an) und Challenges anlegen.
struct AdminEntrySheet: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var error: String?

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text("Mit dieser ID kann ein Admin dir Rechte geben. Dafür legt die App ein anonymes Konto an, ohne einer Challenge beizutreten.")
            .bodyText()
          if app.userId != nil { UserIdBox() } else { ProgressView() }
          if app.isAdmin {
            NavigationLink("Challenge anlegen") { AdminView() }
              .buttonStyle(PrimaryButtonStyle())
          }
          ErrorText(text: error)
        }
        .padding(20)
      }
      .background(Palette.background)
      .navigationTitle("Für Admins")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
      .task {
        do {
          try await app.signIn()
          try await app.loadAccount()
        } catch {
          self.error = AppError.wrap(error).message
        }
      }
    }
  }
}

// MARK: Standort

struct StandortScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow
  private let near = HexField.near(empty: false)

  var body: some View {
    ErstScreen(back: flow.back) {
      ZStack(alignment: .topLeading) {
        Palette.mapBackground
        HexField(cells: near, designWidth: 350)
        GeometryReader { geo in
          MeDot().position(x: 160 + (geo.size.width - 350) / 2, y: 71)
        }
      }
      .frame(height: 132)
      .clipShape(RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.border))
      .padding(.top, 6)

      H1("Welche Challenge läuft bei dir?", top: 20)
      Text("Zum Sammeln braucht die App deinen Standort ohnehin. Jetzt prüft sie ihn einmal, um das Challenge-Gebiet zu finden.")
        .bodyText().padding(.top, 8)
      VStack(spacing: 0) {
        IconRow(icon: "mappin.and.ellipse", text: "Nur einmal geprüft, nicht gespeichert")
        IconRow(icon: "house", text: "Eine Wohnadresse speichert die App nie")
        IconRow(icon: "play.circle", text: "Aufgezeichnet wird nur während einer Runde", last: true)
      }
      .card(padding: 14)
      .padding(.top, 16)
    } footer: {
      VStack(spacing: 10) {
        Button("Standort freigeben") { Task { await allow() } }
          .buttonStyle(PrimaryButtonStyle())
        Button("Postleitzahl oder Ort eingeben") {
          flow.denied = false
          flow.go(.ort)
        }
        .buttonStyle(SecondaryButtonStyle())
      }
      Button("Ich habe einen Einladungscode") { flow.go(.code) }
        .buttonStyle(LinkButtonStyle())
        .padding(.top, 4)
    }
  }

  private func allow() async {
    if app.location.isDenied {
      flow.denied = true
      flow.go(.ort)
      return
    }
    if await app.location.requestPermissionAndWait() {
      flow.go(.suche)
    } else {
      flow.denied = true
      flow.go(.ort)
    }
  }
}

struct SucheScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow
  @State private var pulse = false

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        HexShape().fill(Palette.lavenderMuted).opacity(pulse ? 0.5 : 1)
        MeDot()
      }
      .frame(width: 84, height: 97)
      Text("Suche Challenges an deinem Ort …")
        .font(.system(size: 17, weight: .semibold))
        .padding(.top, 24)
      Text("Dein Standort wird nur dafür geprüft und nicht gespeichert.")
        .bodyText(13)
        .multilineTextAlignment(.center)
        .padding(.top, 8)
    }
    .padding(.horizontal, 40)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear {
      withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
    }
    .task { await search() }
  }

  /// Der Standort bleibt in dieser Funktion; gesendet wird nur der gerundete Punkt.
  private func search() async {
    guard let loc = await app.location.currentLocation() else {
      flow.locationMissing = true
      flow.replace(.ort)
      return
    }
    do {
      let cards = try await app.backend.findChallenges(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
      flow.source = .gps
      if cards.isEmpty {
        flow.emptyPlace = nil
        flow.replace(.leer)
      } else {
        flow.found = cards
        flow.replace(.gefunden)
      }
    } catch {
      flow.searchError = AppError.wrap(error).message
      flow.replace(.ort)
    }
  }
}

// MARK: Gefunden

struct GefundenScreen: View {
  @Environment(ErststartFlow.self) private var flow

  var body: some View {
    let first = flow.found.first
    ErstScreen(back: flow.back) {
      HStack(spacing: 6) {
        Image(systemName: "mappin.and.ellipse").font(.system(size: 14))
        Text(caption).font(.system(size: 13))
      }
      .foregroundStyle(Palette.muted)
      .padding(.top, 6)
      H1(flow.found.count > 1 ? "Hier laufen \(flow.found.count) Challenges" : "Hier läuft eine Challenge", top: 6)
      VStack(spacing: 10) {
        ForEach(flow.found) { c in
          Button { choose(c) } label: { ChallengeCardView(card: c) }
            .buttonStyle(.plain)
        }
      }
      .padding(.top, 18)
      if let fade = first?.rules?.fadeOpen {
        Text("Gesäubert heißt: Freiwillige haben hier in den letzten \(Format.span(fade, dative: true)) gesammelt. Die Reinigung durch die Stadt ist nicht eingerechnet.")
          .bodyText(12)
          .padding(.top, 10)
          .padding(.horizontal, 2)
      }
      if flow.source == .gps {
        SoftNote(icon: "checkmark", iconColor: Palette.check,
                 text: "Dein Standort wurde nur für diese Suche verwendet und nicht gespeichert.")
          .padding(.top, 14)
      }
    } footer: {
      if let first {
        Button("Weiter mit \(first.name)") { choose(first) }
          .buttonStyle(PrimaryButtonStyle())
      }
      Button("Anderen Ort suchen") {
        flow.denied = false
        flow.go(.ort)
      }
      .buttonStyle(LinkButtonStyle())
      .padding(.top, 6)
    }
  }

  private var caption: String {
    switch flow.source {
    case .gps:
      if let m = flow.found.first?.municipality { return "An deinem Standort · \(m)" }
      return "An deinem Standort"
    case .search(let label): return "Für \(label)"
    case .code: return ""
    }
  }

  private func choose(_ c: ChallengeCard) {
    flow.chosen = c
    flow.codeTeam = nil
    flow.go(.bestaetigen)
  }
}

/// Dunkle Karte einer Challenge: Ort und Zeitraum, Name, Anteil gesäubert, Teilnehmende.
struct ChallengeCardView: View {
  let card: ChallengeCard

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(ChallengeTexts.placeAndDates(card))
        Spacer()
        Text(ChallengeTexts.timeLeft(card))
      }
      .font(.system(size: 12))
      .foregroundStyle(Palette.lavenderMuted)
      HStack(spacing: 8) {
        HexBadge(fill: Palette.teamPale, width: 20)
        Text(card.name).font(.system(size: 19, weight: .semibold)).multilineTextAlignment(.leading)
        Spacer(minLength: 4)
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Palette.lavenderMuted)
      }
      .padding(.top, 8)
      Text("\(Format.percent(card.caredPercent)) gesäubert")
        .font(.system(size: 36, weight: .semibold))
        .minimumScaleFactor(0.7)
        .lineLimit(1)
        .padding(.top, 14)
      ProgressBar(value: (card.caredPercent ?? 0) / 100).padding(.top, 14)
      HStack {
        Text("\(Format.thousands(card.members ?? 0)) dabei · \(card.teams ?? 0) Teams")
        Spacer()
        Text(card.isPublic ? "öffentlich" : "privat")
      }
      .font(.system(size: 11))
      .foregroundStyle(Palette.lavenderMuted)
      .padding(.top, 6)
    }
    .foregroundStyle(Palette.lavender)
    .padding(.horizontal, 18)
    .padding(.vertical, 16)
    .background(Palette.teamDark, in: RoundedRectangle(cornerRadius: 22))
    .contentShape(RoundedRectangle(cornerRadius: 22))
  }
}

// MARK: Ortssuche

struct OrtScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow
  @State private var query = ""
  @State private var results: [ChallengeCard] = []
  @State private var searched = ""
  @State private var error: String?
  @FocusState private var focused: Bool

  private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var isDigits: Bool { !trimmed.isEmpty && trimmed.allSatisfy { $0.isNumber || $0 == " " } }

  var body: some View {
    ErstScreen(back: flow.back) {
      H1("Wo möchtest du sammeln?")
      if flow.denied {
        SoftNote(text: "Kein Problem, dann suchen wir so. Zum Sammeln brauchst du die Freigabe später trotzdem, daran erinnert dich die App vor der ersten Runde.")
          .padding(.top, 12)
      } else if flow.locationMissing {
        SoftNote(text: "Dein Standort ließ sich gerade nicht bestimmen. Gib den Namen deines Orts ein.")
          .padding(.top, 12)
      } else {
        Text("Gib die Postleitzahl oder den Namen deines Orts ein.").bodyText().padding(.top, 8)
      }
      FieldLabel("Postleitzahl oder Ort")
      FieldBox(icon: "magnifyingglass") {
        TextField("", text: $query, prompt: Text("z. B. 50823 oder Köln").foregroundStyle(Palette.placeholder))
          .focused($focused)
          .font(.system(size: 16))
          .foregroundStyle(Palette.text)
          .autocorrectionDisabled()
          .textInputAutocapitalization(.words)
          .textContentType(nil)
          .submitLabel(.search)
      }

      if isDigits {
        HStack(alignment: .top, spacing: 8) {
          Text("Postleitzahlen kennt die Suche noch nicht. Gib den Namen deines Orts ein.").bodyText(13)
          ComingSoonTag()
        }
        .padding(.top, 12)
        .padding(.horizontal, 2)
      } else if trimmed.count >= 2, searched == trimmed {
        VStack(spacing: 0) {
          if results.isEmpty {
            row(label: trimmed, sub: "Keine Challenge", subColor: Palette.muted, last: true) {
              flow.emptyPlace = trimmed
              focused = false
              flow.go(.leer)
            }
          } else {
            ForEach(Array(results.enumerated()), id: \.element.id) { i, c in
              row(label: c.municipality ?? c.name, sub: ChallengeTexts.runningLine(c), subColor: Palette.team,
                  last: i == results.count - 1) {
                flow.found = [c]
                flow.source = .search(c.municipality ?? c.name)
                focused = false
                flow.go(.gefunden)
              }
            }
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
        .padding(.top, 10)
        Text("Gesucht wird vorerst nur in den Namen der Challenges und Kommunen.")
          .bodyText(12)
          .padding(.top, 10)
          .padding(.horizontal, 2)
      }
      ErrorText(text: error ?? flow.searchError)
    } footer: {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: "lock").font(.system(size: 13))
        Text("Deine Eingabe dient nur der Suche und wird nicht gespeichert.").bodyText(12)
        Spacer(minLength: 0)
      }
      .foregroundStyle(Palette.muted)
      Button("Ich habe einen Einladungscode") { flow.go(.code) }
        .buttonStyle(LinkButtonStyle())
        .padding(.top, 6)
    }
    .task(id: trimmed) { await search() }
  }

  private func search() async {
    let q = trimmed
    guard q.count >= 2, !isDigits else {
      results = []
      searched = ""
      return
    }
    try? await Task.sleep(for: .milliseconds(300))
    guard !Task.isCancelled else { return }
    do {
      let r = try await app.backend.searchChallenges(q)
      guard !Task.isCancelled, q == trimmed else { return }
      results = r
      searched = q
      error = nil
    } catch {
      self.error = AppError.wrap(error).message
    }
  }

  private func row(label: String, sub: String, subColor: Color, last: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(label).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
          Text(sub).font(.system(size: 12)).foregroundStyle(subColor)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.muted)
      }
      .padding(.vertical, 10)
      .frame(minHeight: 56)
      .contentShape(Rectangle())
      .overlay(alignment: .bottom) {
        if !last { Rectangle().fill(Palette.divider).frame(height: 1) }
      }
    }
    .buttonStyle(.plain)
  }
}

// MARK: Leerzustand

struct LeerScreen: View {
  @Environment(ErststartFlow.self) private var flow
  private let field = HexField.near(empty: true)

  var body: some View {
    let place = flow.emptyPlace
    ErstScreen(back: flow.back) {
      ZStack(alignment: .topLeading) {
        Palette.mapBackground
        HexField(cells: field, designWidth: 350)
      }
      .frame(height: 84)
      .clipShape(RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.border))
      .padding(.top, 6)

      H1(place.map { "In \($0) läuft gerade keine Challenge" } ?? "An deinem Ort läuft gerade keine Challenge",
         size: 24, top: 18)
      Text("Challenges legt eine Kommune oder ein Verein vor Ort an, mit eigenem Gebiet und Zeitraum. "
        + (place.map { "Für \($0) ist noch keine geplant." } ?? "Für deinen Ort ist noch keine geplant."))
        .bodyText()
        .padding(.top, 8)

      offer(icon: "bell", title: place.map { "\($0) vormerken" } ?? "Deinen Ort vormerken",
            text: "Die App meldet sich, sobald hier eine Challenge startet. Gespeichert wird nur der Ort.") {
        Button("Vormerken") {}
          .buttonStyle(PrimaryButtonStyle(height: 46))
          .disabled(true)
      }
      .padding(.top, 16)
      offer(icon: "square.and.arrow.up", title: place.map { "Challenge für \($0) anregen" } ?? "Challenge anregen",
            text: "Schick den Link an die Stadtverwaltung, den Abfallbetrieb oder deinen Verein. Dort steht, wie eine Kommune mitmacht.") {
        Button("Link teilen") {}
          .buttonStyle(SecondaryButtonStyle(height: 46, border: Palette.team, textColor: Palette.team))
          .disabled(true)
          .opacity(0.5)
      }
      .padding(.top, 10)
      Text("Private Runden, etwa ein Test vor Ort, findest du nur mit Einladungscode.")
        .bodyText(12)
        .padding(.top, 12)
        .padding(.horizontal, 2)
    } footer: {
      HStack(spacing: 8) {
        Button("Anderen Ort suchen") {
          flow.denied = false
          flow.go(.ort)
        }
        .buttonStyle(LinkButtonStyle())
        Button("Einladungscode") { flow.go(.code) }
          .buttonStyle(LinkButtonStyle())
      }
    }
  }

  private func offer<B: View>(icon: String, title: String, text: String, @ViewBuilder button: () -> B) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        Image(systemName: icon)
          .font(.system(size: 16))
          .foregroundStyle(Palette.team)
          .frame(width: 34, height: 34)
          .background(Palette.lavender, in: RoundedRectangle(cornerRadius: 10))
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold))
            ComingSoonTag()
          }
          Text(text).bodyText(13)
        }
      }
      button()
    }
    .card(padding: 14)
  }
}

// MARK: Texte aus den Regeln

/// Übersetzt Werte aus `challenge.rules` in Sätze. Gerechnet wird hier nichts außer Einheiten.
enum ChallengeTexts {
  static func placeAndDates(_ c: ChallengeCard) -> String {
    let dates = Format.dateRange(c.startsAt, c.endsAt, zone: c.zone)
    return [c.municipality, dates].compactMap { $0 }.joined(separator: " · ")
  }

  static func timeLeft(_ c: ChallengeCard, now: Date = Date()) -> String {
    switch c.status {
    case "running": return Format.left(until: c.endsAt, from: now)
    case "scheduled": return "ab " + Format.shortDate(c.startsAt, zone: c.zone)
    case "ended": return "vorbei"
    default: return "noch nicht gestartet"
    }
  }

  static func runningLine(_ c: ChallengeCard) -> String {
    switch c.status {
    case "running": return "\(c.name) läuft"
    case "scheduled": return "\(c.name) ab \(Format.shortDate(c.startsAt, zone: c.zone))"
    default: return c.name
    }
  }

  /// Unterzeile im Kopf von „Bestätigen“.
  static func subline(_ c: ChallengeCard) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = c.zone
    if !c.isPublic, cal.isDate(c.startsAt, inSameDayAs: c.endsAt) {
      let day = Format.dateRange(c.startsAt, c.endsAt, zone: c.zone)
      return [c.municipality, "\(day), bis \(Format.time(c.endsAt, zone: c.zone)) Uhr"].compactMap { $0 }
        .joined(separator: " · ")
    }
    return [placeAndDates(c), timeLeft(c)].joined(separator: " · ")
  }

  static func chip(_ c: ChallengeCard) -> String {
    if !c.isPublic { return "Private Runde · nur mit Code" }
    return ["Öffentlich", c.municipality].compactMap { $0 }.joined(separator: " · ")
  }

  static func facts(_ c: ChallengeCard) -> [(String, String)] {
    if c.isPublic {
      return [("Dabei", Format.thousands(c.members ?? 0)), ("Teams", "\(c.teams ?? 0)"),
              ("Gesäubert", Format.percent(c.caredPercent))]
    }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = c.zone
    let end = cal.isDate(c.startsAt, inSameDayAs: c.endsAt)
      ? Format.time(c.endsAt, zone: c.zone) : Format.shortDate(c.endsAt, zone: c.zone)
    return [("Dabei", Format.thousands(c.members ?? 0)), ("Gebiet", "\(c.radiusM ?? 0) m"), ("Ende", end)]
  }

  private static func every(_ seconds: Int) -> String {
    switch seconds {
    case 86_400: return "jeden Tag"
    case 3600: return "jede Stunde"
    case 60: return "jede Minute"
    default: return "alle " + Format.span(seconds)
    }
  }

  /// „So zählt es hier“: Farbe des Sechsecks und Satz.
  static func rules(_ r: Rules?, isPublic: Bool, endsAt: Date, zone: TimeZone) -> [(String, String)] {
    var out: [(String, String)] = []
    if let m = r?.minTileSeconds {
      let span = Format.span(m)
      out.append(("#7F77DD", span.prefix(1).uppercased() + span.dropFirst()
        + " Sammelzeit in einem Sechseck, dann ist die Kachel gewertet."))
    }
    if !isPublic, let step = r?.potStep, let interval = r?.potInterval, let max = r?.potMax {
      out.append(("#F2C77F", "Der Topf wächst \(every(interval)) um \(Format.number(step)) Punkte, bis \(Format.number(max))."))
    } else {
      out.append(("#F2C77F", "Wo lange niemand war, gibt es Extrapunkte aus dem Topf."))
    }
    if let open = r?.fadeOpen, let strong = r?.fadeStrong {
      if open >= 2 * 86_400, strong % 86_400 == 0 {
        out.append(("#CECBF6", "Als gesäubert zählt eine Kachel \(Format.span(open)), ab Tag \(strong / 86_400 + 1) wird sie blass."))
      } else {
        out.append(("#CECBF6", "Als gesäubert zählt eine Kachel \(Format.span(open)), nach \(Format.span(strong)) wird sie blass."))
      }
    }
    if isPublic {
      out.append(("#B4B2A9", "Punkte und Ranglisten gelten bis \(Format.shortDate(endsAt, zone: zone)), danach werden sie zurückgesetzt."))
    } else {
      out.append(("#B4B2A9", "Nach dem Ende wird die Runde samt allen Daten gelöscht."))
    }
    return out
  }

  static func openTeamSub(_ municipality: String?) -> String {
    if let m = municipality { return "Für alle ohne Team. Zählt voll für \(m), in der Teamrangliste außer Konkurrenz." }
    return "Für alle ohne Team. Zählt voll, in der Teamrangliste außer Konkurrenz."
  }

  static func teamNote(_ r: Rules?) -> String {
    "\(teamChange(r)). Beitreten oder gründen kannst du auch später."
  }

  /// „Ein Team je Person, wechseln geht einmal je Challenge“ aus team_changes_max.
  static func teamChange(_ r: Rules?) -> String {
    let n = r?.teamChangesMax ?? 1
    let change: String
    switch n {
    case ...0: change = "wechseln geht nicht"
    case 1: change = "wechseln geht einmal je Challenge"
    case 2: change = "wechseln geht zweimal"
    case 3: change = "wechseln geht bis zu dreimal"
    default: change = "wechseln geht bis zu \(n)-mal"
    }
    return "Ein Team je Person, \(change)"
  }
}
