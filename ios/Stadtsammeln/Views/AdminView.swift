import CoreLocation
import SwiftUI

/// Nur für Admins: Challenge um den eigenen Standort anlegen, starten, beenden, löschen.
struct AdminView: View {
  @Environment(AppModel.self) private var app
  @State private var list: [AdminChallenge] = []
  @State private var templates: [RuleTemplate] = []
  @State private var name = "Kurztest " + Date().formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "de_DE")))
  @State private var municipality = ""
  @State private var template = "kurztest"
  @State private var radius = 500.0
  @State private var useEnd = true
  @State private var endsAt = AdminView.defaultEnd()
  @State private var busy = false
  @State private var message: String?
  @State private var created: CreatedChallenge?
  @State private var toDelete: AdminChallenge?

  var body: some View {
    Form {
      Section {
        TextField("Name", text: $name)
        TextField("Kommune (optional, für die Ortssuche)", text: $municipality)
        Picker("Vorlage", selection: $template) {
          ForEach(templates) { t in Text(t.name).tag(t.key) }
          if templates.isEmpty { Text("Kurztest vor Ort").tag("kurztest") }
        }
        VStack(alignment: .leading) {
          Text("Kreis \(Int(radius)) m um deinen Standort")
          Slider(value: $radius, in: 300...2000, step: 50)
        }
        Toggle("Festes Ende", isOn: $useEnd)
        if useEnd {
          DatePicker("Ende", selection: $endsAt, in: Date()..., displayedComponents: [.date, .hourAndMinute])
            .environment(\.locale, Locale(identifier: "de_DE"))
        }
        Button {
          Task { await create() }
        } label: {
          if busy { HStack { ProgressView(); Text("Kacheln werden berechnet …") } } else { Text("Challenge anlegen") }
        }
        .disabled(busy || name.trimmingCharacters(in: .whitespaces).count < 3)
      } header: {
        Text("Challenge anlegen")
      } footer: {
        Text("Ohne festes Ende gilt die Dauer der Vorlage ab dem Start. Die Challenge startet erst, wenn du sie unten startest.")
      }

      if let created {
        Section("Angelegt") {
          LabeledContent("Einladungscode", value: created.inviteCode ?? "–")
            .font(.system(.title3, design: .monospaced).bold())
          LabeledContent("Kacheln", value: "\(created.playable ?? 0) spielbar, \(created.named ?? 0) mit Namen")
          if let w = created.warning { Text(w).font(.footnote).foregroundStyle(Palette.amber) }
          if let code = created.inviteCode {
            ShareLink(item: "Mach mit bei Stadtsammeln! Einladungscode: \(code)") {
              Label("Code teilen", systemImage: "square.and.arrow.up")
            }
          }
        }
      }

      if let message {
        Section { Text(message).foregroundStyle(.red) }
      }

      Section("Challenges") {
        if list.isEmpty { Text("Noch keine.").foregroundStyle(Palette.muted) }
        ForEach(list) { c in
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Text(c.name).font(.headline)
              Spacer()
              Text(statusText(c.status)).font(.caption).foregroundStyle(Palette.muted)
            }
            Text("Code \(c.inviteCode ?? "–") · \(c.members ?? 0) dabei · \(c.rounds ?? 0) Runden · \(c.playableTiles ?? 0) Kacheln")
              .font(.caption).foregroundStyle(Palette.muted)
            Text("\(Format.dayTime(c.startsAt)) bis \(Format.dayTime(c.endsAt))").font(.caption)
            HStack {
              if c.status == "draft" || c.status == "scheduled" {
                Button("Jetzt starten") { Task { await act { try await app.backend.startChallenge(c.id) } } }
              }
              if c.status == "running" {
                Button("Beenden") { Task { await act { try await app.backend.endChallenge(c.id) } } }
              }
              Spacer()
              Button("Löschen", role: .destructive) { toDelete = c }
            }
            .buttonStyle(.bordered)
            .font(.callout)
          }
          .padding(.vertical, 4)
        }
      }
    }
    .navigationTitle("Admin")
    .task { await load() }
    .refreshable { await load() }
    .confirmationDialog("Challenge löschen?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                        titleVisibility: .visible) {
      Button("Endgültig löschen", role: .destructive) {
        if let c = toDelete { Task { await act { try await app.backend.deleteChallenge(c.id) } } }
      }
    } message: {
      Text("Alle Runden, Spuren, Punkte und Sackfotos von „\(toDelete?.name ?? "")“ werden gelöscht. Das lässt sich nicht rückgängig machen.")
    }
  }

  private static func defaultEnd() -> Date {
    let cal = Calendar(identifier: .gregorian)
    let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    return noon > Date().addingTimeInterval(3600) ? noon : Date().addingTimeInterval(4 * 3600)
  }

  private func load() async {
    async let l = app.backend.adminChallenges()
    async let t = app.backend.templates()
    list = (try? await l) ?? []
    templates = (try? await t) ?? []
  }

  private func create() async {
    busy = true
    defer { busy = false }
    message = nil
    guard let loc = await app.location.currentLocation() else {
      message = "Kein Standort. Bitte den Standort für Stadtsammeln erlauben."
      return
    }
    do {
      let body = Backend.CreateChallengeBody(
        name: name.trimmingCharacters(in: .whitespaces), lat: loc.coordinate.latitude, lon: loc.coordinate.longitude,
        radius_m: Int(radius), template: template, ends_at: useEnd ? Decoders.iso(endsAt) : nil,
        timezone: TimeZone.current.identifier)
      created = try await app.backend.createChallenge(body)
      let muni = municipality.trimmingCharacters(in: .whitespaces)
      if let id = created?.id, !muni.isEmpty {
        do { try await app.backend.adminSetMunicipality(id, muni) } catch {
          message = "Angelegt, aber die Kommune ließ sich nicht setzen: \(AppError.wrap(error).message)"
        }
      }
      if let id = created?.id { app.currentId = id }
      try? await app.reload()
      await load()
    } catch {
      message = AppError.wrap(error).message
    }
  }

  private func act(_ action: () async throws -> Void) async {
    message = nil
    do {
      try await action()
      try? await app.reload()
      await load()
    } catch {
      message = AppError.wrap(error).message
    }
  }
}
