import SwiftUI

/// Ich: Pseudonym, Rangliste ja oder nein, eigene Runden, Nutzer-ID, Admin.
struct ProfileView: View {
  @Environment(AppModel.self) private var app
  @State private var pseudonym = ""
  @State private var rounds: [MyRound] = []
  @State private var code = ""
  @State private var message: String?

  var body: some View {
    NavigationStack {
      Form {
        Section("Pseudonym") {
          TextField("Nicht dein voller Name", text: $pseudonym)
            .onSubmit { Task { await savePseudonym() } }
          Button("Speichern") { Task { await savePseudonym() } }
            .disabled(pseudonym.trimmingCharacters(in: .whitespaces).count < 2 || pseudonym == app.profile?.pseudonym)
        }

        Section {
          Picker("Personenrangliste", selection: Binding(
            get: { app.profile?.rankingConsent },
            set: { v in Task { try? await app.backend.setProfile(rankingConsent: v); try? await app.reload() } })) {
            Text("offen").tag(Bool?.none)
            Text("zeigen").tag(Bool?.some(true))
            Text("nicht zeigen").tag(Bool?.some(false))
          }
        } footer: {
          Text("Ohne Entscheidung erscheinst du nicht in der Personenrangliste.")
        }

        if let h = app.header {
          Section("Diese Challenge") {
            LabeledContent("Punkte", value: "\(h.myPoints ?? 0)")
            LabeledContent("Kacheln", value: "\(h.myTiles ?? 0)")
            LabeledContent("Säcke", value: Format.number(h.myBags ?? 0))
          }
        }

        Section("Deine Runden") {
          if rounds.isEmpty { Text("Noch keine Runde.").foregroundStyle(Palette.muted) }
          ForEach(rounds) { r in
            HStack {
              VStack(alignment: .leading) {
                Text(Format.dayTime(r.startedAt)).font(.subheadline)
                Text(roundStatus(r)).font(.caption).foregroundStyle(Palette.muted)
              }
              Spacer()
              Text("+\(r.points ?? 0)").font(.headline.monospacedDigit())
            }
          }
        }

        Section("Challenge") {
          if app.challenges.count > 1 {
            Picker("Aktuelle Challenge", selection: Binding(
              get: { app.currentId },
              set: { id in if let id { Task { await app.select(id) } } })) {
              ForEach(app.challenges) { c in Text(c.name).tag(UUID?.some(c.id)) }
            }
          }
          TextField("Weiterer Einladungscode", text: $code)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
          Button("Beitreten") {
            Task {
              do { try await app.join(code: code); code = ""; message = nil } catch { message = AppError.wrap(error).message }
            }
          }
          .disabled(code.count < 4)
          if let message { Text(message).foregroundStyle(.red) }
        }

        if app.isAdmin {
          Section("Admin") {
            NavigationLink("Challenges verwalten") { AdminView() }
          }
        }

        Section {
          UserIdBox().listRowInsets(EdgeInsets())
        } footer: {
          Text("Mit dieser ID kann ein Admin dir Rechte geben. Sie verrät nichts über dich.")
        }
      }
      .navigationTitle("Ich")
      .task {
        pseudonym = app.profile?.pseudonym ?? ""
        if let id = app.currentId { rounds = (try? await app.backend.myRounds(id)) ?? [] }
      }
      .refreshable {
        try? await app.reload()
        if let id = app.currentId { rounds = (try? await app.backend.myRounds(id)) ?? [] }
      }
    }
  }

  private func savePseudonym() async {
    do {
      try await app.backend.setProfile(pseudonym: pseudonym.trimmingCharacters(in: .whitespaces))
      try await app.reload()
      message = nil
    } catch {
      message = AppError.wrap(error).message
    }
  }

  private func roundStatus(_ r: MyRound) -> String {
    switch r.status {
    case "running": return "läuft"
    case "awaiting_photo": return "wartet aufs Foto"
    case "counted": return "\(r.tilesScored ?? 0) Kacheln · \(Format.minutes(r.collectSeconds ?? 0)) Min"
    case "void": return r.voidReason == "too_short" ? "zu kurz, zählt nicht" : "verworfen"
    default: return r.status
    }
  }
}
