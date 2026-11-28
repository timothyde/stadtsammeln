import SwiftUI

/// Ranglisten nach Teams und nach Personen.
struct RankingView: View {
  enum Kind: String, CaseIterable { case teams = "Teams", persons = "Personen" }

  @Environment(AppModel.self) private var app
  @State private var kind: Kind = .teams
  @State private var teams: [TeamRankingRow] = []
  @State private var persons: [PersonRankingRow] = []
  @State private var error: String?

  var body: some View {
    NavigationStack {
      List {
        Picker("Rangliste", selection: $kind) {
          ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)

        if kind == .teams {
          ForEach(teams) { t in
            HStack(spacing: 12) {
              Text(t.rank.map { "\($0)." } ?? "–").font(.headline.monospacedDigit()).frame(width: 34, alignment: .leading)
              Circle().fill(Color(hex: t.color ?? Palette.tileCared)).frame(width: 14, height: 14)
              VStack(alignment: .leading) {
                Text(t.name).font(.body.weight(t.isMine == true ? .bold : .regular))
                Text(t.isOpen == true ? "außer Konkurrenz" : "\(t.members ?? 0) im Team")
                  .font(.caption).foregroundStyle(Palette.muted)
              }
              Spacer()
              Text("\(t.points ?? 0)").font(.headline.monospacedDigit())
            }
          }
        } else {
          if app.profile?.rankingConsent == nil {
            ConsentCard()
          }
          ForEach(persons) { p in
            HStack(spacing: 12) {
              Text(p.rank.map { "\($0)." } ?? "–").font(.headline.monospacedDigit()).frame(width: 34, alignment: .leading)
              VStack(alignment: .leading) {
                Text(p.pseudonym ?? "Unbekannt").font(.body.weight(p.isMe == true ? .bold : .regular))
                Text(p.isMe == true ? (p.consent == true ? "du" : "du · nur für dich sichtbar")
                                    : (p.inMyTeam == true ? "aus deinem Team" : "\(p.tiles ?? 0) Kacheln"))
                  .font(.caption).foregroundStyle(Palette.muted)
              }
              Spacer()
              Text("\(p.points ?? 0)").font(.headline.monospacedDigit())
            }
          }
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle("Ranglisten")
      .refreshable { await load() }
      .task(id: kind) { await load() }
    }
  }

  private func load() async {
    guard let id = app.currentId else { return }
    do {
      if kind == .teams { teams = try await app.backend.rankingTeams(id) } else {
        persons = try await app.backend.rankingPersons(id)
      }
      error = nil
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}

/// Zwei gleichwertige Knöpfe ohne Vorauswahl. Ohne Entscheidung erscheint man nicht.
struct ConsentCard: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Willst du in der Personenrangliste erscheinen?").font(.headline)
      Text("Andere sehen dann dein Pseudonym und deine Punkte. Ändern geht jederzeit unter „Ich“.")
        .font(.caption).foregroundStyle(Palette.muted)
      HStack {
        Button("Ja, zeigen") { set(true) }.buttonStyle(SecondaryButtonStyle())
        Button("Nein") { set(false) }.buttonStyle(SecondaryButtonStyle())
      }
    }
    .padding(.vertical, 6)
  }

  private func set(_ value: Bool) {
    Task {
      try? await app.backend.setProfile(rankingConsent: value)
      try? await app.reload()
    }
  }
}
