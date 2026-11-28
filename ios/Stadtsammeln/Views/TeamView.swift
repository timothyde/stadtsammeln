import SwiftUI

/// Team wie im Prototyp: dunkler Kopf mit Sechseck und vier Werten, Liste „Im Team“,
/// „Bring jemanden mit“ mit Code und Zugang. Ohne Team die Teamliste und die drei Wege aus dem Erststart.
struct TeamView: View {
  enum Form: String, Identifiable {
    case join, create
    var id: String { rawValue }
  }

  @Environment(AppModel.self) private var app
  @State private var members: [PersonRankingRow] = []
  @State private var form: Form?
  @State private var error: String?
  @State private var busy = false
  @State private var confirmLeave = false

  var body: some View {
    ScrollView {
      if let t = app.team, t.colorKey != nil {
        ownTeam(t)
      } else {
        openTeam()
      }
    }
    .background(Palette.background.ignoresSafeArea())
    .refreshable {
      await app.refresh()
      await load()
    }
    .task(id: app.team?.id) { await load() }
    .sheet(item: $form) { f in
      Group {
        if let id = app.currentId {
          switch f {
          case .join:
            TeamJoinForm(challengeId: id, back: { form = nil }) { _ in done() }
          case .create:
            TeamCreateForm(challengeId: id, municipality: app.current?.municipality, back: { form = nil }) { _ in done() }
          }
        }
      }
      .padding(.top, 12)
      .background(Palette.background.ignoresSafeArea())
      .environment(app)
    }
    .confirmationDialog("Team verlassen?", isPresented: $confirmLeave, titleVisibility: .visible) {
      Button("Verlassen", role: .destructive) { Task { await leave() } }
    } message: {
      Text("Du sammelst dann ohne Team weiter. Eure bisherigen Punkte bleiben beim Team.")
    }
  }

  // MARK: Eigenes Team

  private func ownTeam(_ t: MyTeam) -> some View {
    let muni = app.current?.municipality
    return VStack(spacing: 0) {
      VStack(spacing: 0) {
        HexShape().fill(Color(hex: t.color ?? Palette.teamLightHex)).frame(width: 60, height: 69)
        Text(t.name).font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center).padding(.top, 12)
        Text([muni, members(t.members ?? 1)].compactMap { $0 }.joined(separator: " · "))
          .font(.system(size: 13)).foregroundStyle(Palette.lavenderMuted).padding(.top, 4)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
          FactTile(label: muni.map { "Platz in \($0)" } ?? "Platz", value: t.rank.map { "\($0)" } ?? "–", valueSize: 20, dark: true)
          FactTile(label: "Punkte", value: Format.thousands(t.points ?? 0), valueSize: 20, dark: true, coin: true)
          FactTile(label: "Kacheln in eurer Farbe", value: "\(t.tilesInColor ?? 0)", valueSize: 20, dark: true)
          FactTile(label: "Abstand zu Platz 1", value: gapText(t), valueSize: 20, dark: true)
        }
        .padding(.top, 18)
        Text("Die Zahl eurer Kacheln sieht nur euer Team.")
          .font(.system(size: 11)).foregroundStyle(Palette.lavenderMuted)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
      }
      .foregroundStyle(Palette.lavender)
      .padding(.horizontal, 20)
      .padding(.top, 12)
      .padding(.bottom, 22)
      .frame(maxWidth: .infinity)
      .background(Palette.teamDark, in: UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
      .background(alignment: .top) { Palette.teamDark.frame(height: 400).offset(y: -400) }

      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline) {
          Text("Im Team").font(.system(size: 17, weight: .semibold))
          Spacer()
          Text("mit Zustimmung").font(.system(size: 11)).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 10)
        VStack(spacing: 0) {
          if members.isEmpty {
            Text("Noch niemand aus deinem Team in der Personenrangliste.").bodyText(13).padding(.vertical, 12)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          ForEach(Array(members.enumerated()), id: \.element.id) { i, p in
            HStack(spacing: 12) {
              Text("\(i + 1)").foregroundStyle(Palette.muted).frame(width: 18, alignment: .leading)
              Text(p.isMe == true ? "Du · \(p.pseudonym ?? "ohne Namen")" : (p.pseudonym ?? "ohne Namen"))
              Spacer()
              Text.points(Format.thousands(p.points ?? 0), size: 14).monospacedDigit()
            }
            .font(.system(size: 14, weight: p.isMe == true ? .semibold : .regular))
            .padding(.vertical, 11)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))

        if let code = t.code { invite(code, team: t.name, open: t.joinWithoutCode == true) }
        accessCard(t)

        Text("Wer im Team welche Kachel gewertet hat, sieht niemand.")
          .bodyText(12).padding(.top, 12).padding(.horizontal, 2)
        ErrorText(text: error)
        Button("Team verlassen") { confirmLeave = true }
          .buttonStyle(SecondaryButtonStyle(height: 48))
          .disabled(busy)
          .padding(.top, 20)
      }
      .padding(.horizontal, 16)
      .padding(.top, 20)
      .padding(.bottom, 24)
    }
  }

  /// Der Teamcode bringt laut `join_challenge` in einem Schritt in die Challenge und ins Team, auch bei
  /// offenen Teams. Dort stand bis 28.11. „Beitritt mit diesem Code“ direkt über „kann ohne Code
  /// beitreten“, das las sich wie ein Widerspruch.
  private func invite(_ code: String, team: String, open: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Bring jemanden mit").font(.system(size: 15, weight: .semibold))
      Text("\(inviteText(open: open)) \(ChallengeTexts.teamChange(app.rules)).")
        .bodyText(13).lineSpacing(3).padding(.top, 4)
      HStack(spacing: 8) {
        Text(code)
          .font(.system(size: 20, weight: .semibold, design: .monospaced)).tracking(1)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12).padding(.vertical, 10)
          .background(Palette.soft, in: RoundedRectangle(cornerRadius: 12))
        ShareLink(item: "Komm in unser Team „\(team)“ bei Stadtsammeln. Mit dem Teamcode \(code) landest du in der App direkt bei uns.") {
          Text("Code teilen").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 16).frame(height: 46)
            .background(Palette.team, in: Capsule())
        }
      }
      .padding(.top, 12)
    }
    .card()
    .padding(.top, 16)
  }

  /// Offene Teams findet man auch in der Teamliste, der Code spart das Suchen. In privaten Challenges
  /// ist er der einzige Weg hinein, auch in offene Teams.
  private func inviteText(open: Bool) -> String {
    guard open else { return "Beitritt mit diesem Code." }
    if app.current?.visibility == "public" {
      return "Mit diesem Code landet man direkt in eurem Team, ohne die Challenge und euch in der Liste zu suchen."
    }
    return "Mit diesem Code kommt man direkt in die Challenge und in euer Team."
  }

  // MARK: Zugang

  private func accessCard(_ t: MyTeam) -> some View {
    let open = t.joinWithoutCode == true
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: open ? "door.left.hand.open" : "lock.fill")
          .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.teamDark)
        Text(open ? "Offenes Team" : "Nur mit Code").font(.system(size: 15, weight: .semibold))
      }
      Text(open ? "Jede*r aus der Challenge kann euch auch in der Teamliste ohne Code beitreten. Eure Teamkarte zeigt nur den Stand, den alle sehen."
                : "Beitreten kann nur, wer euren Code hat. In der Teamliste steht ihr ab \(app.rules?.publicTeamMin ?? 5) Mitgliedern, mit Schloss.")
        .bodyText(13).lineSpacing(3).padding(.top, 4)
      if t.role == "founder" {
        Button(open ? "Auf „nur mit Code“ stellen" : "Für alle öffnen") {
          Task { await setAccess(t, open: !open) }
        }
        .buttonStyle(SecondaryButtonStyle(height: 44))
        .disabled(busy)
        .padding(.top, 12)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
    .padding(.top, 16)
  }

  private func setAccess(_ t: MyTeam, open: Bool) async {
    busy = true
    defer { busy = false }
    error = nil
    do {
      try await app.backend.setTeamAccess(t.id, joinWithoutCode: open)
      try? await app.reload()
    } catch {
      self.error = AppError.wrap(error).message
    }
  }

  // MARK: Ohne Team

  private func openTeam() -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 14) {
        HexShape().fill(Color(hex: Palette.tileCared)).frame(width: 44, height: 51)
        VStack(alignment: .leading, spacing: 3) {
          Text("Du sammelst ohne Team").font(.system(size: 20, weight: .semibold))
          Text(app.current?.municipality.map { "Außer Konkurrenz in \($0)" } ?? "Außer Konkurrenz")
            .bodyText(13)
        }
      }
      .padding(.top, 12)
      Text("Was du sammelst, zählt voll und färbt Kacheln grau, also „gesäubert“. Mit einem eigenen Team spielt ihr um Farbe und Platz.")
        .bodyText().lineSpacing(3).padding(.top, 14)
      if let id = app.currentId {
        TeamList(challengeId: id, onCode: { form = .join }) { _ in done() }
          .padding(.top, 18)
      }
      TeamOptions(municipality: app.current?.municipality, onJoin: { form = .join }, onCreate: { form = .create })
        .padding(.top, 18)
      Text(ChallengeTexts.teamNote(app.rules)).bodyText(12).padding(.top, 12).padding(.horizontal, 2)
      ErrorText(text: error)
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 24)
  }

  // MARK: Hilfen

  private func members(_ n: Int) -> String { n == 1 ? "1 Mitglied" : "\(n) Mitglieder" }

  private func gapText(_ t: MyTeam) -> String {
    guard let gap = t.gapToFirst else { return "–" }
    return gap <= 0 ? "vorn" : Format.thousands(gap)
  }

  private func load() async {
    guard let id = app.currentId else { return }
    guard app.team?.colorKey != nil else {
      members = []
      return
    }
    let all = (try? await app.backend.rankingPersons(id)) ?? []
    members = all.filter { $0.inMyTeam == true || $0.isMe == true }
  }

  private func done() {
    form = nil
    Task {
      try? await app.reload()
      await load()
    }
  }

  private func leave() async {
    guard let id = app.currentId else { return }
    busy = true
    defer { busy = false }
    error = nil
    do {
      try await app.backend.leaveTeam(id)
      try? await app.reload()
      await load()
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}
