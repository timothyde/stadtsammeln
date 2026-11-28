import SwiftUI

/// Team: Stand des eigenen Teams, Team gründen oder per Code beitreten.
struct TeamView: View {
  @Environment(AppModel.self) private var app
  @State private var showCreate = false
  @State private var code = ""
  @State private var error: String?
  @State private var busy = false
  @State private var confirmLeave = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let t = app.team, t.colorKey != nil {
            ownTeam(t)
          } else {
            openTeam()
          }
          if let error { Text(error).foregroundStyle(.red).font(.callout) }
        }
        .padding(16)
      }
      .background(Palette.background)
      .navigationTitle("Team")
      .refreshable { await app.refresh() }
      .sheet(isPresented: $showCreate) { CreateTeamSheet().environment(app) }
      .confirmationDialog("Team verlassen?", isPresented: $confirmLeave, titleVisibility: .visible) {
        Button("Verlassen", role: .destructive) {
          Task { await run { try await app.backend.leaveTeam(app.currentId!) } }
        }
      } message: {
        Text("Du landest wieder im offenen Team. Deine Punkte bleiben beim alten Team.")
      }
    }
  }

  private func ownTeam(_ t: MyTeam) -> some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Circle().fill(Color(hex: t.color ?? "#534AB7")).frame(width: 28, height: 28)
        VStack(alignment: .leading) {
          Text(t.name).font(.title2.bold())
          Text("\(t.members ?? 1) im Team").foregroundStyle(Palette.muted)
        }
      }
      HStack(spacing: 12) {
        fact("\(t.points ?? 0)", "Punkte")
        fact(t.rank.map { "\($0)." } ?? "–", "Platz von \(t.teams ?? 0)")
        fact("\(t.tilesInColor ?? 0)", "in eurer Farbe")
      }
      if let gap = t.gapToFirst, gap > 0 {
        Text("Noch \(gap) Punkte bis Platz 1.").font(.callout)
      }
      if let code = t.code {
        VStack(alignment: .leading, spacing: 8) {
          Text("Teamcode").font(.caption).foregroundStyle(Palette.muted)
          Text(code).font(.system(.title, design: .monospaced).bold()).textSelection(.enabled)
          ShareLink(item: "Komm in mein Team bei Stadtsammeln: \(code)") {
            Label("Code teilen", systemImage: "square.and.arrow.up")
          }
        }
        .card()
      }
      Button("Team verlassen") { confirmLeave = true }
        .buttonStyle(SecondaryButtonStyle())
    }
  }

  private func openTeam() -> some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        Text("Du bist im offenen Team").font(.title3.bold())
        Text("Was du sammelst, zählt für dich und färbt Kacheln grau („gesäubert“). Mit einem eigenen Team spielt ihr um Farbe und Platz.")
          .foregroundStyle(Palette.muted)
      }
      .card()
      Button("Team gründen") { showCreate = true }
        .buttonStyle(PrimaryButtonStyle())
      VStack(alignment: .leading, spacing: 10) {
        Text("Einem Team beitreten").font(.headline)
        TextField("Teamcode, z. B. LIL-0412", text: $code)
          .textInputAutocapitalization(.characters)
          .autocorrectionDisabled()
          .padding(12)
          .background(Palette.background, in: RoundedRectangle(cornerRadius: 10))
        Button {
          Task { await run { try await app.backend.joinTeam(code: code) } }
        } label: {
          if busy { ProgressView() } else { Text("Beitreten") }
        }
        .buttonStyle(SecondaryButtonStyle())
        .disabled(code.count < 4 || busy)
      }
      .card()
    }
  }

  private func fact(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(value).font(.title3.bold().monospacedDigit())
      Text(label).font(.caption).foregroundStyle(Palette.muted)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .card()
  }

  private func run(_ action: () async throws -> Void) async {
    busy = true
    defer { busy = false }
    error = nil
    do {
      try await action()
      try? await app.reload()
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}

struct CreateTeamSheet: View {
  @Environment(AppModel.self) private var app
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var colors: [TeamColorOption] = []
  @State private var color: String?
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    NavigationStack {
      Form {
        Section("Name") {
          TextField("z. B. Die Greifzangen", text: $name)
        }
        Section("Farbe") {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
            ForEach(colors) { c in
              Button { if c.taken != true { color = c.key } } label: {
                VStack(spacing: 4) {
                  Circle().fill(Color(hex: c.strong)).frame(width: 38, height: 38)
                    .overlay(Circle().stroke(Palette.text, lineWidth: color == c.key ? 3 : 0))
                    .opacity(c.taken == true ? 0.25 : 1)
                  Text(c.name).font(.caption2).foregroundStyle(Palette.text)
                }
              }
              .buttonStyle(.plain)
              .disabled(c.taken == true)
            }
          }
          .padding(.vertical, 6)
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      .navigationTitle("Team gründen")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Gründen") { Task { await create() } }
            .disabled(name.trimmingCharacters(in: .whitespaces).count < 3 || color == nil || busy)
        }
      }
      .task {
        guard let id = app.currentId else { return }
        colors = (try? await app.backend.teamColors(id)) ?? []
        color = colors.first { $0.taken != true }?.key
      }
    }
  }

  private func create() async {
    guard let id = app.currentId, let color else { return }
    busy = true
    defer { busy = false }
    do {
      try await app.backend.createTeam(id, name: name.trimmingCharacters(in: .whitespaces), color: color)
      try? await app.reload()
      dismiss()
    } catch {
      self.error = AppError.wrap(error).message
    }
  }
}
