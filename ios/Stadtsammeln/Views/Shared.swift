import SwiftUI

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
      Text("Deine Nutzer-ID").font(.system(size: 12)).foregroundStyle(Palette.muted)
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
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Palette.team)
      }
    }
    .card(padding: 14)
  }
}
