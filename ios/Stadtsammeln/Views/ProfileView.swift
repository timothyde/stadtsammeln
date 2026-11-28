import SwiftUI

/// Ich wie im Prototyp: Sechseck mit Anfangsbuchstaben, drei Werte, eine Liste mit Rangliste,
/// Name im Spiel und Spielregeln. Darunter Runden, Challenge wechseln, Admin und Nutzer-ID.
struct ProfileView: View {
  @Environment(AppModel.self) private var app
  @State private var rounds: [MyRound] = []
  @State private var code = ""
  @State private var codeError: String?
  @State private var joining = false
  @State private var askConsent = false
  @State private var editName = false
  @State private var showRules = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          head
          facts.padding(.top, 18)
          settings.padding(.top, 16)
          #if DEBUG
          pointsDebug.padding(.top, 16)
          #endif
          roundsCard
          challengeCard
          if app.isAdmin {
            NavigationLink {
              AdminView()
            } label: {
              row("Challenges verwalten", value: "Admin", chevron: true, last: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
            .padding(.top, 16)
          }
          UserIdBox().padding(.top, 16)
          Text("Mit dieser ID kann ein Admin dir Rechte geben. Sie verrät nichts über dich.")
            .bodyText(12).padding(.top, 8).padding(.horizontal, 2)
        }
        .foregroundStyle(Palette.text)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 24)
      }
      .background(Palette.background.ignoresSafeArea())
      .toolbar(.hidden, for: .navigationBar)
      .refreshable {
        try? await app.reload()
        await loadRounds()
      }
      .task(id: app.currentId) { await loadRounds() }
      .confirmationDialog("In der Personenrangliste erscheinen?", isPresented: $askConsent, titleVisibility: .visible) {
        Button("Ja, zeigen") { setConsent(true) }
        Button("Nein, nicht zeigen") { setConsent(false) }
        Button("Abbrechen", role: .cancel) {}
      } message: {
        Text("Andere sehen dann dein Pseudonym und deine Punkte, sonst nichts.")
      }
      .sheet(isPresented: $editName) { NameEditSheet().environment(app) }
      .sheet(isPresented: $showRules) { BriefingSheet(withRules: true).environment(app) }
    }
  }

  // MARK: Kopf

  private var name: String { app.profile?.pseudonym ?? "Ohne Namen" }

  private var head: some View {
    HStack(spacing: 14) {
      ZStack {
        HexShape().fill(Palette.lavenderMuted)
        Text(String(name.prefix(1)).uppercased()).font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.teamDark)
      }
      .frame(width: 56, height: 64)
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.system(size: 22, weight: .semibold))
        Text(subline).bodyText(13)
      }
    }
  }

  private var subline: String {
    let team = app.header?.teamIsOpen == true ? "Ohne Team" : (app.header?.teamName ?? app.current?.teamName)
    let since = app.profile?.ageConfirmedAt.map { "dabei seit \(Self.since($0))" }
    return [team, since].compactMap { $0 }.joined(separator: " · ")
  }

  /// „heute“, „gestern“, „5 Tagen“, „3 Wochen“ für „dabei seit …“.
  static func since(_ date: Date, now: Date = Date()) -> String {
    let cal = Calendar.current
    let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
    switch days {
    case ...0: return "heute"
    case 1: return "gestern"
    case 2..<14: return "\(days) Tagen"
    default: return "\(days / 7) Wochen"
    }
  }

  private var facts: some View {
    let h = app.header
    return HStack(spacing: 8) {
      FactTile(label: "Punkte", value: Format.thousands(h?.myPoints ?? 0), coin: true)
      FactTile(label: "Kacheln", value: "\(h?.myTiles ?? 0)")
      FactTile(label: "Säcke", value: Format.number(h?.myBags ?? 0))
    }
  }

  // MARK: Einstellungen

  private var consentValue: String {
    switch app.profile?.rankingConsent {
    case true?: return "ja, als \(name)"
    case false?: return "nein"
    default: return "noch offen"
    }
  }

  private var settings: some View {
    VStack(spacing: 0) {
      Button { askConsent = true } label: { row("In der Personenrangliste", value: consentValue) }
        .buttonStyle(.plain)
      Button { editName = true } label: { row("Name im Spiel", value: name) }
        .buttonStyle(.plain)
      Button { showRules = true } label: { row("Spielregeln und Sicher sammeln", value: "lesen") }
        .buttonStyle(.plain)
      HStack {
        Text("Konto und Daten löschen").foregroundStyle(Palette.error.opacity(0.6))
        Spacer()
        ComingSoonTag()
      }
      .font(.system(size: 14))
      .padding(.vertical, 13)
      .accessibilityElement(children: .combine)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 2)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
  }

  private func row(_ title: String, value: String, chevron: Bool = false, last: Bool = false) -> some View {
    HStack(spacing: 8) {
      Text(title)
      Spacer(minLength: 8)
      Text(value).foregroundStyle(Palette.muted).lineLimit(1)
      if chevron { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted) }
    }
    .font(.system(size: 14))
    .padding(.vertical, 13)
    .contentShape(Rectangle())
    .overlay(alignment: .bottom) {
      if !last { Rectangle().fill(Palette.divider).frame(height: 1) }
    }
  }

  #if DEBUG
  /// Versuch „Punkte im Sechseck“: Varianten nur im Debug-Build.
  private var pointsDebug: some View {
    Menu {
      Picker("Punkte auf der Karte", selection: Binding(get: { app.tilePoints }, set: { app.tilePoints = $0 })) {
        ForEach(TilePointsStyle.allCases) { Text($0.title).tag($0) }
      }
    } label: {
      row("Punkte auf der Karte (Debug)", value: app.tilePoints.title, chevron: true, last: true)
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 14)
    .padding(.vertical, 2)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
  }
  #endif

  // MARK: Runden

  private var roundsCard: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Deine Runden").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 2).padding(.bottom, 10)
      VStack(spacing: 0) {
        if rounds.isEmpty {
          Text("Noch keine Runde.").bodyText(13).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 13)
        }
        ForEach(Array(rounds.prefix(10).enumerated()), id: \.element.id) { i, r in
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(Format.dayTime(r.startedAt)).font(.system(size: 14))
              Text(roundStatus(r)).font(.system(size: 12)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Text.points("+\(r.points ?? 0)", size: 15).font(.system(size: 15, weight: .semibold)).monospacedDigit()
          }
          .padding(.vertical, 10)
          .overlay(alignment: .bottom) {
            if i < min(rounds.count, 10) - 1 { Rectangle().fill(Palette.divider).frame(height: 1) }
          }
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 2)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
    }
    .padding(.top, 24)
  }

  // MARK: Challenge

  private var challengeCard: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Challenge").font(.system(size: 17, weight: .semibold)).padding(.horizontal, 2).padding(.bottom, 10)
      VStack(alignment: .leading, spacing: 0) {
        if app.challenges.count > 1 {
          ForEach(app.challenges) { c in
            Button {
              Task { await app.select(c.id) }
            } label: {
              HStack {
                Text(c.name).font(.system(size: 14)).lineLimit(1)
                Spacer()
                if c.id == app.currentId {
                  Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.team)
                }
              }
              .padding(.vertical, 12)
              .contentShape(Rectangle())
              .overlay(alignment: .bottom) { Rectangle().fill(Palette.divider).frame(height: 1) }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(c.id == app.currentId ? .isSelected : [])
          }
        }
        FieldLabel("Weiterer Einladungscode", top: 12)
        HStack(spacing: 8) {
          FieldBox(height: 46) {
            TextField("", text: $code, prompt: Text("z. B. FDZASM").foregroundStyle(Palette.placeholder))
              .font(.system(size: 15))
              .textInputAutocapitalization(.characters)
              .autocorrectionDisabled()
              .onChange(of: code) { _, _ in codeError = nil }
          }
          Button {
            Task { await join() }
          } label: {
            if joining { ProgressView().tint(.white) } else { Text("Beitreten") }
          }
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(.white)
          .padding(.horizontal, 16)
          .frame(height: 46)
          .background(Palette.team.opacity(code.count < 4 ? 0.4 : 1), in: Capsule())
          .disabled(code.count < 4 || joining)
        }
        ErrorText(text: codeError)
          .padding(.bottom, 12)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 2)
      .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
    }
    .padding(.top, 24)
  }

  // MARK: Aktionen

  private func loadRounds() async {
    guard let id = app.currentId else { return }
    rounds = (try? await app.backend.myRounds(id)) ?? []
  }

  private func setConsent(_ value: Bool) {
    Task {
      try? await app.backend.setProfile(rankingConsent: value)
      try? await app.reload()
    }
  }

  private func join() async {
    joining = true
    defer { joining = false }
    do {
      try await app.join(code: code)
      code = ""
      codeError = nil
    } catch {
      codeError = AppError.wrap(error).message
    }
  }

  private func roundStatus(_ r: MyRound) -> String {
    switch r.status {
    case "running": return "läuft"
    case "awaiting_photo": return "wartet aufs Foto"
    case "counted": return "\(Format.tiles(r.tilesScored ?? 0)) · \(Format.minutes(r.collectSeconds ?? 0)) Sammelzeit"
    case "void": return r.voidReason == "too_short" ? "zu kurz, zählt nicht" : "verworfen"
    default: return r.status
    }
  }
}

/// Name im Spiel ändern, mit Vorschlag vom Server.
struct NameEditSheet: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var nick = ""
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      H1("Name im Spiel", top: 24)
      Text("So erscheinst du in Ranglisten und im Team. Nicht dein voller Name.").bodyText().padding(.top, 8)
      FieldLabel("Pseudonym")
      HStack(spacing: 8) {
        FieldBox {
          TextField("", text: $nick, prompt: Text("z. B. Krähe17").foregroundStyle(Palette.placeholder))
            .font(.system(size: 16))
            .autocorrectionDisabled()
            .onChange(of: nick) { _, _ in error = nil }
        }
        Button("Neu") { Task { await suggest() } }
          .buttonStyle(SecondaryButtonStyle(height: 52))
          .frame(width: 76)
      }
      ErrorText(text: error)
      Spacer()
      Button {
        Task { await save() }
      } label: {
        if busy { ProgressView().tint(.white) } else { Text("Speichern") }
      }
      .buttonStyle(PrimaryButtonStyle())
      .disabled(busy || nick.trimmingCharacters(in: .whitespaces).count < 2)
      .padding(.bottom, 10)
    }
    .padding(.horizontal, 20)
    .background(Palette.background.ignoresSafeArea())
    .presentationDetents([.medium])
    .presentationDragIndicator(.visible)
    .onAppear { nick = app.profile?.pseudonym ?? "" }
  }

  private func suggest() async {
    if let s = try? await app.backend.suggestPseudonym() { nick = s }
  }

  private func save() async {
    busy = true
    defer { busy = false }
    do {
      try await app.backend.setProfile(pseudonym: nick.trimmingCharacters(in: .whitespaces))
      try await app.reload()
      dismiss()
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}
