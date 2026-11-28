import SwiftUI

/// Ranglisten wie im Prototyp: Titel, Tag der Challenge, eigenes Segment, eine Listenkarte
/// mit Rang, Sechseck, Name und Punkten, die eigene Zeile in Lavendel.
struct RankingView: View {
  enum Kind: String, CaseIterable { case teams = "Teams", persons = "Personen" }

  @Environment(AppModel.self) private var app
  @State private var kind: Kind = .teams
  @State private var teams: [TeamRankingRow] = []
  @State private var persons: [PersonRankingRow] = []
  @State private var loaded = false
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Text("Ranglisten").font(.system(size: 30, weight: .semibold)).padding(.top, 12)
        if let sub = subline { Text(sub).bodyText(13).padding(.top, 4) }
        segment.padding(.top, 16)
        if kind == .persons, app.profile?.rankingConsent == nil {
          ConsentCard().padding(.top, 12)
        }
        list.padding(.top, 12)
        Text(kind == .teams
             ? "Endgültig sieben Tage nach dem Ende, die ersten drei Plätze werden vorher geprüft."
             : "Nur wer zugestimmt hat, erscheint hier, und nur unter Pseudonym.")
          .bodyText(12).lineSpacing(3).padding(.top, 12).padding(.horizontal, 2)
        ErrorText(text: error)
      }
      .foregroundStyle(Palette.text)
      .padding(.horizontal, 16)
      .padding(.bottom, 24)
    }
    .background(Palette.background.ignoresSafeArea())
    .refreshable { await load() }
    .task(id: kind) { await load() }
    .task(id: app.profile?.rankingConsent) { if kind == .persons { await load() } }
  }

  private var subline: String? {
    guard let c = app.current else { return nil }
    let zone = Format.zone(c.timezone)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    switch c.status {
    case "running":
      let total = (cal.dateComponents([.day], from: cal.startOfDay(for: c.startsAt), to: cal.startOfDay(for: c.endsAt)).day ?? 0) + 1
      let day = (cal.dateComponents([.day], from: cal.startOfDay(for: c.startsAt), to: cal.startOfDay(for: Date())).day ?? 0) + 1
      if total > 1 { return "\(c.name) · Tag \(min(max(day, 1), total)) von \(total)" }
      return "\(c.name) · \(Format.left(until: c.endsAt))"
    case "ended", "archived":
      return "\(c.name) · beendet"
    default:
      return "\(c.name) · ab \(Format.shortDate(c.startsAt, zone: zone))"
    }
  }

  private var segment: some View {
    HStack(spacing: 0) {
      ForEach(Kind.allCases, id: \.self) { k in
        Button {
          kind = k
        } label: {
          Text(k.rawValue).font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(kind == k ? Palette.card : .clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(kind == k ? .isSelected : [])
      }
    }
    .padding(4)
    .background(Palette.segment, in: RoundedRectangle(cornerRadius: 14))
    .animation(.easeOut(duration: 0.2), value: kind)
  }

  @ViewBuilder private var list: some View {
    let rows = kind == .teams ? teamRows : personRows
    VStack(spacing: 0) {
      if rows.isEmpty {
        Text(loaded ? (kind == .teams ? "Noch keine Teams mit Punkten." : "Noch niemand in der Personenrangliste.") : "Lädt …")
          .bodyText(13).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 12)
      }
      ForEach(rows) { r in
        HStack(spacing: 10) {
          Text(r.rank).font(.system(size: 14)).foregroundStyle(Palette.muted).frame(width: 22)
          HexShape().fill(Color(hex: r.color)).frame(width: 22, height: 25)
          VStack(alignment: .leading, spacing: 1) {
            Text(r.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Text(r.sub).font(.system(size: 11)).foregroundStyle(Palette.muted)
          }
          Spacer(minLength: 0)
          Text.points(r.points, size: 16).font(.system(size: 16, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(r.mine ? Palette.lavender : .clear, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
    .background(Palette.card, in: RoundedRectangle(cornerRadius: 16))
    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.border))
  }

  private struct Row: Identifiable {
    let id: String
    let rank: String
    let color: String
    let name: String
    let sub: String
    let points: String
    let mine: Bool
  }

  private var teamRows: [Row] {
    teams.map { t in
      let open = t.isOpen == true
      let n = t.members ?? 0
      return Row(id: t.teamId.uuidString, rank: open ? "–" : (t.rank.map { "\($0)" } ?? "–"),
                 color: open ? Palette.tileCared : (t.color ?? Palette.teamLightHex),
                 name: t.name,
                 sub: open ? "außer Konkurrenz" : (n == 1 ? "1 Mitglied" : "\(n) Mitglieder"),
                 points: Format.thousands(t.points ?? 0), mine: t.isMine == true)
    }
  }

  private var personRows: [Row] {
    persons.map { p in
      let me = p.isMe == true
      let name = p.pseudonym ?? "ohne Namen"
      let sub: String
      if me { sub = p.consent == true ? "du" : "du · nur für dich sichtbar" }
      else if p.inMyTeam == true { sub = "aus deinem Team" }
      else { sub = "Pseudonym" }
      return Row(id: p.id, rank: p.rank.map { "\($0)" } ?? "–", color: me ? Palette.teamLightHex : "#CECBF6",
                 name: me ? "Du · \(name)" : name, sub: sub, points: Format.thousands(p.points ?? 0), mine: me)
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
    loaded = true
  }
}

/// Zwei gleichwertige Knöpfe ohne Vorauswahl. Ohne Entscheidung erscheint man nicht.
struct ConsentCard: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Willst du in der Personenrangliste erscheinen?").font(.system(size: 15, weight: .semibold))
      Text("Andere sehen dann dein Pseudonym und deine Punkte. Ändern geht jederzeit unter Ich.")
        .bodyText(13).lineSpacing(3).padding(.top, 4)
      HStack(spacing: 8) {
        Button("Ja, zeigen") { set(true) }.buttonStyle(ChipButtonStyle(selected: false, fullWidth: true))
        Button("Nein") { set(false) }.buttonStyle(ChipButtonStyle(selected: false, fullWidth: true))
      }
      .padding(.top, 12)
    }
    .card(padding: 14)
  }

  private func set(_ value: Bool) {
    Task {
      try? await app.backend.setProfile(rankingConsent: value)
      try? await app.reload()
    }
  }
}
