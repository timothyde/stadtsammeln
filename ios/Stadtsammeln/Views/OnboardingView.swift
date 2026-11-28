import SwiftUI

/// Erster Start: worum es geht, was mit der Strecke passiert, Altersbestätigung.
struct OnboardingView: View {
  @Environment(AppModel.self) private var app
  @State private var understood = false
  @State private var sixteen = false
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HexLogo().frame(width: 64, height: 64).padding(.top, 24)
        Text("Stadtsammeln").font(.largeTitle.bold())
        Text("Sammle Müll in Sechsecken. Drei Minuten in einer Kachel, ein Foto vom Sack, und sie trägt die Farbe deines Teams.")
          .font(.title3)
          .foregroundStyle(Palette.muted)

        VStack(alignment: .leading, spacing: 10) {
          Label("Während einer Runde geht deine Strecke an unseren Server, damit sie zählt. Nach 7 Tagen löschen wir sie.",
                systemImage: "location")
          Label("Andere sehen nur Kacheln und Punkte, nie deine Strecke.", systemImage: "eye.slash")
          Label("Handschuhe an, Spritzen und Scherben liegen lassen, Säcke nie an der Straße abstellen.",
                systemImage: "hand.raised")
        }
        .font(.callout)
        .card()

        Toggle("Verstanden", isOn: $understood)
        Toggle("Ich bin mindestens 16 Jahre alt", isOn: $sixteen)

        if let error { Text(error).foregroundStyle(.red).font(.callout) }

        Button {
          Task {
            busy = true
            defer { busy = false }
            do { try await app.confirmAge() } catch { self.error = AppError.wrap(error).message }
          }
        } label: {
          if busy { ProgressView().tint(.white) } else { Text("Los geht’s") }
        }
        .buttonStyle(PrimaryButtonStyle(color: understood && sixteen ? Palette.team : Palette.muted))
        .disabled(!(understood && sixteen) || busy)
      }
      .padding(24)
    }
  }
}

/// Beitritt mit dem Einladungscode der Challenge oder dem Code eines Teams.
struct JoinView: View {
  @Environment(AppModel.self) private var app
  @State private var code = ""
  @State private var busy = false
  @State private var error: String?
  @State private var showAdmin = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          Text("Challenge beitreten").font(.largeTitle.bold()).padding(.top, 24)
          Text("Gib den Einladungscode ein, den du bekommen hast. Ein Teamcode wie „LIL-0412“ geht auch, dann landest du gleich im Team.")
            .foregroundStyle(Palette.muted)

          TextField("Code", text: $code)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.system(.title, design: .monospaced).bold())
            .padding(16)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.border))

          if let error { Text(error).foregroundStyle(.red).font(.callout) }

          Button {
            Task { await join() }
          } label: {
            if busy { ProgressView().tint(.white) } else { Text("Beitreten") }
          }
          .buttonStyle(PrimaryButtonStyle())
          .disabled(code.trimmingCharacters(in: .whitespaces).count < 4 || busy)

          if app.isAdmin {
            Button("Challenge anlegen") { showAdmin = true }
              .buttonStyle(SecondaryButtonStyle())
          }

          if !app.challenges.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
              Text("Deine Challenges").font(.headline)
              ForEach(app.challenges) { c in
                Button {
                  Task { await app.select(c.id) }
                } label: {
                  HStack {
                    Text(c.name)
                    Spacer()
                    Text(statusText(c.status)).foregroundStyle(Palette.muted)
                  }
                }
              }
            }
            .card()
          }

          UserIdBox()
        }
        .padding(24)
      }
      .background(Palette.background)
      .navigationDestination(isPresented: $showAdmin) { AdminView() }
    }
  }

  private func join() async {
    busy = true
    defer { busy = false }
    error = nil
    do {
      try await app.join(code: code)
    } catch {
      let e = AppError.wrap(error)
      self.error = e.hint == "unknown_code" ? "Diesen Code kennen wir nicht. Bitte noch einmal prüfen." : e.message
    }
  }
}

func statusText(_ status: String) -> String {
  switch status {
  case "draft": return "noch nicht gestartet"
  case "scheduled": return "geplant"
  case "running": return "läuft"
  case "ended": return "beendet"
  default: return status
  }
}

/// Die eigene Nutzer-ID, damit ein Admin die Rolle setzen kann.
struct UserIdBox: View {
  @Environment(AppModel.self) private var app
  @State private var copied = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Deine Nutzer-ID").font(.caption).foregroundStyle(Palette.muted)
      HStack {
        Text(app.userId?.lower ?? "–")
          .font(.system(.footnote, design: .monospaced))
          .textSelection(.enabled)
          .lineLimit(1)
          .minimumScaleFactor(0.6)
        Spacer()
        Button(copied ? "Kopiert" : "Kopieren") {
          UIPasteboard.general.string = app.userId?.lower
          copied = true
        }
        .font(.footnote.bold())
      }
    }
    .card()
  }
}

struct HexLogo: View {
  var body: some View {
    GeometryReader { geo in
      let r = min(geo.size.width, geo.size.height) / 2
      Path { p in
        for i in 0..<6 {
          let a = Double(i) * .pi / 3 + .pi / 6
          let pt = CGPoint(x: geo.size.width / 2 + r * cos(a), y: geo.size.height / 2 + r * sin(a))
          if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
      }
      .fill(Palette.team)
    }
  }
}
