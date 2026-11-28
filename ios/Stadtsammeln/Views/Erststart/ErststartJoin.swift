import SwiftUI

// Zweite Hälfte des Erststarts: Bestätigen, Team, Name im Spiel. Die Formulare für
// Beitreten und Gründen nutzt auch der Reiter „Team“.

// MARK: Bestätigen

struct BestaetigenScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow
  @State private var age = false
  @State private var ageErr = false
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    if let c = flow.chosen {
      GeometryReader { geo in
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            header(c).padding(.top, geo.safeAreaInsets.top + 4)
              .padding(.horizontal, 20)
              .padding(.bottom, 20)
              .foregroundStyle(Palette.lavender)
              .background(Palette.teamDark)
              .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
            content(c)
              .padding(.horizontal, 20)
              .padding(.top, 18)
              .padding(.bottom, 16)
          }
        }
        .ignoresSafeArea(edges: .top)
      }
      .preferredColorScheme(.dark)
      .background(Palette.background)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 6) {
          Button {
            Task { await join(c) }
          } label: {
            if busy { ProgressView().tint(.white) } else { Text("Mitmachen") }
          }
          .buttonStyle(PrimaryButtonStyle())
          .disabled(busy)
          Button("Andere Challenge suchen") {
            flow.denied = false
            flow.go(.ort)
          }
          .buttonStyle(LinkButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .background(Palette.background)
      }
      .onAppear { age = app.profile?.ageConfirmedAt != nil }
    }
  }

  private func header(_ c: ChallengeCard) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      BackButton(color: Palette.lavender, action: flow.back)
      Text(ChallengeTexts.chip(c))
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Palette.teamDeep, in: RoundedRectangle(cornerRadius: 10))
        .padding(.top, 4)
      HStack(spacing: 14) {
        HexBadge(fill: Palette.teamLight, width: 44)
        VStack(alignment: .leading, spacing: 3) {
          Text(c.name).font(.system(size: 22, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
          Text(ChallengeTexts.subline(c)).font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted)
        }
      }
      .padding(.top, 12)
      HStack(spacing: 8) {
        ForEach(ChallengeTexts.facts(c), id: \.0) { f in
          FactTile(label: f.0, value: f.1, dark: true)
        }
      }
      .padding(.top, 16)
      if let team = flow.codeTeam {
        HStack(spacing: 10) {
          HexBadge(fill: Color(hex: team.color ?? Palette.teamLightHex), width: 18)
          Text("Mit dem Code trittst du dem Team \(team.name) bei · \(team.members ?? 0) Mitglieder")
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 12)
      }
    }
  }

  private func content(_ c: ChallengeCard) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("So zählt es hier").font(.system(size: 17, weight: .semibold))
        .padding(.horizontal, 2)
        .padding(.bottom, 10)
        .accessibilityAddTraits(.isHeader)
      RuleList(lines: ChallengeTexts.rules(c.rules, isPublic: c.isPublic, endsAt: c.endsAt, zone: c.zone))
      Text("Diese Werte legt jede Challenge selbst fest.")
        .font(.system(size: 11)).foregroundStyle(Palette.muted)
        .padding(.top, 8).padding(.horizontal, 2)
      if c.status == "draft" || c.status == "scheduled" {
        SoftNote(text: "Die Challenge hat noch nicht begonnen. Runden zählen ab dem Start.")
          .padding(.top, 12)
      }
      Button {
        age.toggle()
        ageErr = false
      } label: {
        HStack(spacing: 12) {
          CheckBox(on: age)
          Text("Ich bin mindestens 16 Jahre alt").font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.text)
          Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(.top, 10)
      .accessibilityAddTraits(age ? .isSelected : [])
      Text("Jüngere sammeln in der Runde einer erwachsenen Person mit.").bodyText(12).padding(.horizontal, 2)
      if ageErr { ErrorText(text: "Bitte bestätige zuerst dein Alter.") }
      ErrorText(text: error)
    }
  }

  private func join(_ c: ChallengeCard) async {
    guard age else {
      ageErr = true
      return
    }
    busy = true
    defer { busy = false }
    error = nil
    do {
      try await app.signIn()
      try await app.backend.confirmAge()
      let joined: JoinedChallenge
      if case .code(let code) = flow.source {
        joined = try await app.backend.joinChallenge(code: code)
      } else {
        joined = try await app.backend.joinPublicChallenge(c.id)
      }
      app.currentId = joined.id
      try await app.loadAccount()
      if let team = flow.codeTeam {
        flow.teamLabel = team.name
        flow.go(.name)
      } else {
        flow.go(.team)
      }
    } catch {
      let e = AppError.wrap(error)
      switch e.hint {
      case "unknown_code": self.error = "Diesen Code kennen wir nicht mehr. Bitte noch einmal prüfen."
      case "not_public": self.error = "Diese Challenge ist nicht öffentlich. Du brauchst einen Einladungscode."
      default: self.error = e.message
      }
    }
  }
}

struct CheckBox: View {
  let on: Bool
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 5).fill(on ? Palette.team : Palette.card)
      RoundedRectangle(cornerRadius: 5).stroke(on ? Palette.team : Palette.placeholder, lineWidth: 1.5)
      if on { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white) }
    }
    .frame(width: 22, height: 22)
  }
}

/// Weiße Karte mit Regeln, je Zeile ein kleines Sechseck in der passenden Farbe.
struct RuleList: View {
  let lines: [(String, String)]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
        HStack(alignment: .top, spacing: 12) {
          HexBadge(fill: Color(hex: line.0), width: 14).padding(.top, 1)
          Text(line.1).font(.system(size: 13)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
          if i < lines.count - 1 { Rectangle().fill(Palette.divider).frame(height: 1) }
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 2)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
  }
}

// MARK: Team

struct TeamChoiceScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow

  var body: some View {
    let c = app.current
    ErstScreen(back: flow.back) {
      Text(c?.name ?? flow.chosen?.name ?? "").font(.system(size: 13)).foregroundStyle(Palette.muted).padding(.top, 6)
      H1("Mit wem sammelst du?", top: 4)
      Text("Teams sammeln gemeinsam und färben Kacheln in ihrer Farbe. Für die Kommune zählt jede Kachel, egal in welchem Team.")
        .bodyText().padding(.top, 8)
      if let id = app.currentId {
        TeamList(challengeId: id, onCode: { flow.go(.beitreten) }) { name in
          flow.teamLabel = name
          flow.go(.name)
        }
        .padding(.top, 18)
      }
      TeamOptions(municipality: c?.municipality ?? flow.chosen?.municipality,
                  onJoin: { flow.go(.beitreten) },
                  onCreate: { flow.go(.gruenden) },
                  onOpen: {
                    flow.teamLabel = "Ohne Team"
                    flow.go(.name)
                  })
        .padding(.top, 18)
      Text(ChallengeTexts.teamNote(c?.rules ?? flow.chosen?.rules)).bodyText(12).padding(.top, 14).padding(.horizontal, 2)
    } footer: {
      EmptyView()
    }
  }
}

/// Teams der Challenge: offene mit „Beitreten“ (ohne Code), geschlossene mit Schloss, die zum Code führen.
/// Geschlossene stehen erst ab der Mindestgröße hier, ab der Name und Farbe ohnehin öffentlich sind.
struct TeamList: View {
  @Environment(AppModel.self) private var app
  let challengeId: UUID
  let onCode: () -> Void
  let onJoined: (String) -> Void

  @State private var teams: [ChallengeTeam] = []
  @State private var joining: UUID?
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !teams.isEmpty {
        HStack(alignment: .firstTextBaseline) {
          Text("Teams in dieser Challenge").font(.system(size: 15, weight: .semibold))
          Spacer()
          Text(summary).font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 8)
        VStack(spacing: 0) {
          ForEach(Array(teams.enumerated()), id: \.element.id) { i, t in
            row(t)
            if i < teams.count - 1 { Rectangle().fill(Palette.divider).frame(height: 1) }
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
        ErrorText(text: error)
      }
    }
    .task(id: challengeId) { await load() }
  }

  private var summary: String {
    let open = teams.filter(\.joinWithoutCode).count
    let closed = teams.count - open
    return [open > 0 ? "\(open) offen" : nil, closed > 0 ? "\(closed) nur mit Code" : nil]
      .compactMap { $0 }.joined(separator: " · ")
  }

  private func sub(_ t: ChallengeTeam) -> String {
    let n = t.members ?? 0
    let people = n == 0 ? "noch leer" : (n == 1 ? "1 Mitglied" : "\(n) Mitglieder")
    return "\(people) · \(t.joinWithoutCode ? "offen" : "nur mit Code")"
  }

  private func row(_ t: ChallengeTeam) -> some View {
    HStack(spacing: 12) {
      HexBadge(fill: Color(hex: t.color ?? Palette.teamLightHex), width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(t.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
        Text(sub(t)).font(.system(size: 12)).foregroundStyle(Palette.muted)
      }
      Spacer(minLength: 8)
      if t.isMine == true {
        Text("dein Team").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
      } else if t.joinWithoutCode {
        Button {
          Task { await join(t) }
        } label: {
          ZStack {
            Text("Beitreten").opacity(joining == t.id ? 0 : 1)
            if joining == t.id { ProgressView().tint(.white) }
          }
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(.white)
          .padding(.horizontal, 14)
          .frame(height: 34)
          .background(Palette.team, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(joining != nil)
        .accessibilityLabel("\(t.name) beitreten")
      } else {
        Button(action: onCode) {
          Label("Code", systemImage: "lock.fill")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Palette.teamDark)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .overlay(Capsule().stroke(Palette.inputBorder))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(t.name): nur mit Code, Code eingeben")
      }
    }
    .padding(.vertical, 10)
    .frame(minHeight: 58)
  }

  private func load() async {
    teams = (try? await app.backend.challengeTeams(challengeId)) ?? teams
  }

  private func join(_ t: ChallengeTeam) async {
    joining = t.id
    defer { joining = nil }
    error = nil
    do {
      _ = try await app.backend.joinOpenTeam(t.id)
      try await app.loadAccount()
      onJoined(t.name)
    } catch {
      let e = AppError.wrap(error)
      if e.hint == "code_required" {
        self.error = "„\(t.name)“ nimmt inzwischen nur noch mit Code auf."
        await load()
      } else {
        self.error = e.message
      }
    }
  }
}

/// Drei gleichrangige Wege: mit Code beitreten, gründen, ohne Team.
struct TeamOptions: View {
  let municipality: String?
  let onJoin: () -> Void
  let onCreate: () -> Void
  var onOpen: (() -> Void)? = nil

  var body: some View {
    VStack(spacing: 10) {
      option(color: Palette.teamLight, icon: "lock.fill", title: "Mit Code beitreten",
             sub: "Code eingeben oder Einladungslink einfügen", action: onJoin)
      option(color: Palette.rival, icon: "plus", title: "Team gründen",
             sub: "Für Verein, Büro, WG oder Freundeskreis, ab zwei Personen", action: onCreate)
      if let onOpen {
        option(color: Color(hex: Palette.tileCared), icon: nil, title: "Ohne Team starten",
               sub: ChallengeTexts.openTeamSub(municipality), action: onOpen)
      }
    }
  }

  private func option(color: Color, icon: String?, title: String, sub: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 14) {
        ZStack {
          HexShape().fill(color)
          if let icon { Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white) }
        }
        .frame(width: 34, height: 39)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
          Text(sub).font(.system(size: 12)).foregroundStyle(Palette.muted).lineSpacing(2)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.muted)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .frame(minHeight: 78)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.border))
      .contentShape(RoundedRectangle(cornerRadius: 18))
    }
    .buttonStyle(.plain)
  }
}

struct TeamJoinScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow

  var body: some View {
    if let id = app.currentId {
      TeamJoinForm(challengeId: id, back: flow.back) { name in
        flow.teamLabel = name
        flow.go(.name)
      }
    }
  }
}

struct TeamCreateScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow

  var body: some View {
    if let id = app.currentId {
      TeamCreateForm(challengeId: id, municipality: app.current?.municipality, back: flow.back) { name in
        flow.teamLabel = name
        flow.go(.name)
      }
    }
  }
}

/// Beitritt mit Teamcode oder Einladungslink. Der Code wird vorab geprüft, damit der Knopf
/// das Team nennt. Offene Teams stehen ohne Code in der Teamliste (TeamList).
struct TeamJoinForm: View {
  @Environment(AppModel.self) private var app
  let challengeId: UUID
  let back: () -> Void
  let onJoined: (String) -> Void

  @State private var code = ""
  @State private var preview: CodeLookup?
  @State private var error: String?
  @State private var busy = false
  @FocusState private var focused: Bool

  private var normalized: String {
    String(code.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" })
  }

  private var team: CodeLookup.Team? {
    guard let p = preview, p.challenge.id == challengeId else { return nil }
    return p.team
  }

  var body: some View {
    ErstScreen(back: back) {
      H1("Team beitreten")
      FieldLabel("Teamcode", top: 16)
      FieldBox(icon: "magnifyingglass") {
        TextField("", text: $code, prompt: Text("z. B. LTE-4821").foregroundStyle(Palette.placeholder))
          .focused($focused)
          .font(.system(size: 16))
          .foregroundStyle(Palette.text)
          .textInputAutocapitalization(.characters)
          .autocorrectionDisabled()
          .onChange(of: code) { _, _ in error = nil }
      }
      VStack(spacing: 0) {
        if let team {
          HStack(spacing: 12) {
            HexBadge(fill: Color(hex: team.color ?? Palette.teamLightHex), width: 22)
            VStack(alignment: .leading, spacing: 1) {
              Text(team.name).font(.system(size: 14, weight: .semibold))
              Text("\(team.members ?? 0) Mitglieder").font(.system(size: 11)).foregroundStyle(Palette.muted)
            }
            Spacer()
            ZStack {
              Circle().stroke(Palette.team, lineWidth: 2).frame(width: 22, height: 22)
              Circle().fill(Palette.team).frame(width: 12, height: 12)
            }
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 9)
          .frame(minHeight: 54)
          .background(Palette.lavender, in: RoundedRectangle(cornerRadius: 12))
        } else {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
            Text("Nur mit Code").font(.system(size: 14, weight: .semibold))
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 8)
          .padding(.top, 10)
          Text("Geschlossene Teams nehmen auf, wer ihren Code oder Einladungslink hat. Offenen Teams trittst du in der Teamliste ohne Code bei.")
            .bodyText(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 10)
        }
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 4)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
      .padding(.top, 10)

      Button {
        if let text = UIPasteboard.general.string, let found = Self.code(in: text) {
          code = found
        } else {
          error = "In der Zwischenablage steht kein Teamcode."
        }
      } label: {
        Label("Einladungslink einfügen", systemImage: "link")
          .font(.system(size: 14, weight: .medium))
          .frame(maxWidth: .infinity, minHeight: 46)
          .background(Palette.card, in: Capsule())
          .overlay(Capsule().stroke(Palette.inputBorder))
          .foregroundStyle(Palette.text)
      }
      .buttonStyle(.plain)
      .padding(.top, 12)
      Text("Wer im Team welche Kachel gewertet hat, sieht niemand. Dein Team sieht deinen Namen im Spiel.")
        .bodyText(12).padding(.top, 12).padding(.horizontal, 2)
      ErrorText(text: error)
    } footer: {
      Button {
        Task { await join() }
      } label: {
        if busy { ProgressView().tint(.white) } else { Text(team.map { "\($0.name) beitreten" } ?? "Beitreten") }
      }
      .buttonStyle(PrimaryButtonStyle())
      .disabled(busy)
    }
    .task(id: normalized) { await check() }
  }

  /// Sucht in kopiertem Text einen Code wie „LIL-0412“ oder „HTW4KP“.
  static func code(in text: String) -> String? {
    let tokens = text.uppercased().split { !($0.isLetter || $0.isNumber || $0 == "-") }
    return tokens.last { t in
      let plain = t.replacingOccurrences(of: "-", with: "")
      return plain.count >= 6 && plain.count <= 10 && plain.contains(where: \.isNumber)
        && plain.allSatisfy { $0.isASCII }
    }.map(String.init)
  }

  private func check() async {
    let c = normalized
    guard c.replacingOccurrences(of: "-", with: "").count >= 6 else {
      preview = nil
      return
    }
    try? await Task.sleep(for: .milliseconds(300))
    guard !Task.isCancelled else { return }
    do {
      let p = try await app.backend.challengeByCode(c)
      guard c == normalized else { return }
      preview = p
      if p.team == nil {
        error = "Das ist ein Einladungscode für eine Challenge. Hier gehört der Code eines Teams hin."
      } else if p.challenge.id != challengeId {
        error = "Dieses Team gehört zu „\(p.challenge.name)“, nicht zu dieser Challenge."
      }
    } catch {
      preview = nil
    }
  }

  private func join() async {
    let c = normalized
    guard !c.isEmpty else {
      error = "Gib den Code des Teams ein."
      return
    }
    if let p = preview, p.team == nil || p.challenge.id != challengeId { return }
    busy = true
    defer { busy = false }
    do {
      _ = try await app.backend.joinChallenge(code: c)
      try await app.loadAccount()
      focused = false
      onJoined(team?.name ?? app.current?.teamName ?? "Team")
    } catch {
      let e = AppError.wrap(error)
      self.error = e.hint == "unknown_code" ? "Diesen Code kennen wir nicht. Bitte noch einmal prüfen." : e.message
    }
  }
}

/// Team gründen mit Name, Farbe und der Kommune der Challenge.
struct TeamCreateForm: View {
  @Environment(AppModel.self) private var app
  let challengeId: UUID
  let municipality: String?
  let back: () -> Void
  let onCreated: (String) -> Void

  @State private var name = ""
  @State private var colors: [TeamColorOption] = []
  @State private var color: String?
  @State private var joinWithoutCode = false
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    ErstScreen(back: back) {
      H1("Team gründen")
      FieldLabel("Teamname")
      FieldBox {
        TextField("", text: $name, prompt: Text("z. B. Gymnasium Nippes · Kollegium").foregroundStyle(Palette.placeholder))
          .font(.system(size: 16))
          .foregroundStyle(Palette.text)
          .onChange(of: name) { _, _ in error = nil }
      }
      Text("Keine Beleidigungen und keine Namen echter Personen.").bodyText(12).padding(.top, 8).padding(.horizontal, 2)
      Text("Farbe").font(.system(size: 13, weight: .medium)).padding(.top, 18)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 8), spacing: 2) {
        ForEach(colors) { c in
          let on = color == c.key
          Button { color = c.key } label: {
            HexBadge(fill: Color(hex: c.strong), rim: on ? Palette.text : nil, width: 34)
              .scaleEffect(on ? 1.14 : 1)
              .animation(.easeOut(duration: 0.15), value: on)
              .frame(height: 52)
              .frame(maxWidth: .infinity)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(c.taken == true && !allTaken)
          .opacity(c.taken == true && !allTaken ? 0.3 : 1)
          .accessibilityLabel("Farbe \(c.name)")
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      .padding(.top, 4)
      if allTaken {
        Text("Alle Farben haben schon Teams. Eure Farbe teilt ihr euch dann mit einem anderen Team.")
          .bodyText(12).padding(.top, 4).padding(.horizontal, 2)
      }
      HStack {
        Text("Heimatkommune")
        Spacer()
        Text(municipality ?? "–").foregroundStyle(Palette.muted)
      }
      .font(.system(size: 14))
      .padding(.horizontal, 14)
      .padding(.vertical, 13)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.border))
      .padding(.top, 14)
      Text("Wer darf beitreten?").font(.system(size: 13, weight: .medium)).padding(.top, 18)
      VStack(spacing: 0) {
        access(false, title: "Nur mit Code",
               sub: "Ihr ladet ein, wen ihr wollt. In der Teamliste steht ihr erst ab \(app.rules?.publicTeamMin ?? 5) Mitgliedern, mit Schloss.")
        Rectangle().fill(Palette.divider).frame(height: 1)
        access(true, title: "Offen",
               sub: "Jede*r aus der Challenge tritt ohne Code bei. Eure Teamkarte zeigt dann nur den Stand, den alle sehen.")
      }
      .padding(.horizontal, 14)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.border))
      .padding(.top, 6)
      Text("Den Code zum Einladen findest du danach unter Team. Ändern kannst du den Zugang dort auch.")
        .bodyText(12).padding(.top, 10).padding(.horizontal, 2)
      ErrorText(text: error)
    } footer: {
      Button {
        Task { await create() }
      } label: {
        if busy { ProgressView().tint(.white) } else { Text("Team gründen") }
      }
      .buttonStyle(PrimaryButtonStyle())
      .disabled(busy)
    }
    .task {
      colors = (try? await app.backend.teamColors(challengeId)) ?? []
      if let c = color, colors.first(where: { $0.key == c })?.taken == true, !allTaken { color = nil }
      if color == nil { color = (colors.first { $0.taken != true } ?? colors.first)?.key }
    }
  }

  private var allTaken: Bool { !colors.isEmpty && colors.allSatisfy { $0.taken == true } }

  private func access(_ open: Bool, title: String, sub: String) -> some View {
    let on = joinWithoutCode == open
    return Button { joinWithoutCode = open } label: {
      HStack(alignment: .top, spacing: 12) {
        ZStack {
          Circle().stroke(on ? Palette.team : Palette.inputBorder, lineWidth: 2).frame(width: 20, height: 20)
          if on { Circle().fill(Palette.team).frame(width: 10, height: 10) }
        }
        .padding(.top, 1)
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
          Text(sub).font(.system(size: 12)).foregroundStyle(Palette.muted).lineSpacing(2)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func create() async {
    let n = name.trimmingCharacters(in: .whitespaces)
    guard !n.isEmpty else {
      error = "Gib dem Team einen Namen."
      return
    }
    guard let color else {
      error = "Wähle eine Farbe."
      return
    }
    busy = true
    defer { busy = false }
    do {
      try await app.backend.createTeam(challengeId, name: n, color: color, joinWithoutCode: joinWithoutCode)
      try await app.loadAccount()
      onCreated(n)
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}

// MARK: Name im Spiel

struct NameScreen: View {
  @Environment(AppModel.self) private var app
  @Environment(ErststartFlow.self) private var flow
  @State private var nick = ""
  @State private var rank: Bool?
  @State private var nickErr = false
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    ErstScreen(back: flow.back) {
      H1("Wie heißt du im Spiel?")
      FieldLabel("Name im Spiel")
      HStack(spacing: 8) {
        FieldBox {
          TextField("", text: $nick)
            .font(.system(size: 16))
            .foregroundStyle(Palette.text)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: nick) { _, _ in nickErr = false }
        }
        Button {
          Task { if let s = try? await app.backend.suggestPseudonym() { nick = s } }
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 18))
            .foregroundStyle(Palette.team)
            .frame(width: 52, height: 52)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.inputBorder))
        }
        .accessibilityLabel("Anderer Vorschlag")
      }
      Text("Nicht dein voller Name. Dein Team sieht ihn, alle anderen nur, wenn du unten zustimmst.")
        .bodyText(12).padding(.top, 8).padding(.horizontal, 2)
      if nickErr { ErrorText(text: "Wähle einen Namen im Spiel.") }
      Text("In der Personenrangliste erscheinen?").font(.system(size: 15, weight: .semibold)).padding(.top, 20)
      HStack(spacing: 8) {
        consent("Ja", true)
        consent("Nein", false)
      }
      .padding(.top, 10)
      Text("Ohne Antwort erscheinst du nicht. Ändern geht jederzeit unter Ich.")
        .bodyText(12).padding(.top, 8).padding(.horizontal, 2)
      SoftNote(icon: "key", text: "Keine E-Mail nötig, deine Punkte zählen auch so. Ein Konto für ein neues Handy zu sichern kommt noch.")
        .padding(.top, 18)
      VStack(spacing: 0) {
        summaryRow("Challenge", app.current?.name ?? flow.chosen?.name ?? "–", last: false)
        summaryRow("Team", flow.teamLabel.isEmpty ? (app.current?.teamName ?? "–") : flow.teamLabel, last: true)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 2)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
      .padding(.top, 12)
      ErrorText(text: error)
    } footer: {
      Button {
        Task { await finish() }
      } label: {
        if busy { ProgressView().tint(.white) } else { Text("Los geht’s") }
      }
      .buttonStyle(PrimaryButtonStyle())
      .disabled(busy)
    }
    .task {
      nick = app.profile?.pseudonym ?? ""
      rank = app.profile?.rankingConsent
      if nick.isEmpty, let s = try? await app.backend.suggestPseudonym() { nick = s }
    }
  }

  private func consent(_ label: String, _ value: Bool) -> some View {
    Button(label) { rank = value }
      .buttonStyle(ChipButtonStyle(selected: rank == value, height: 48, fullWidth: true, fontSize: 15, weight: .semibold))
      .accessibilityAddTraits(rank == value ? .isSelected : [])
  }

  private func summaryRow(_ label: String, _ value: String, last: Bool) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Text(label).foregroundStyle(Palette.muted)
      Spacer()
      Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
    }
    .font(.system(size: 14))
    .padding(.vertical, 12)
    .overlay(alignment: .bottom) {
      if !last { Rectangle().fill(Palette.divider).frame(height: 1) }
    }
  }

  private func finish() async {
    let n = nick.trimmingCharacters(in: .whitespaces)
    guard !n.isEmpty else {
      nickErr = true
      return
    }
    busy = true
    defer { busy = false }
    do {
      try await app.backend.setProfile(pseudonym: n, rankingConsent: rank)
      try await app.finishErststart(name: n)
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}
