import SwiftUI

@main
struct StadtsammelnApp: App {
  @State private var app = AppModel()
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(app)
        .task { await app.boot() }
        .onChange(of: scenePhase) { _, phase in
          if phase == .active, app.phase == .main { Task { await app.refresh() } }
        }
        .tint(Palette.team)
    }
  }
}

struct RootView: View {
  @Environment(AppModel.self) private var app

  var body: some View {
    Group {
      switch app.phase {
      case .loading:
        ProgressView("Einen Moment …").frame(maxWidth: .infinity, maxHeight: .infinity)
      case .notConfigured:
        MessageView(title: "Nicht eingerichtet",
                    text: "Es fehlen Adresse und Schlüssel von Supabase. Vor dem Bauen scripts/ios-config.sh ausführen.")
      case .failed(let message):
        MessageView(title: "Keine Verbindung", text: message, action: ("Noch einmal", { Task { await app.boot() } }))
      case .onboarding:
        OnboardingView()
      case .join:
        JoinView()
      case .main:
        MainView()
      }
    }
    .background(Palette.background.ignoresSafeArea())
    .foregroundStyle(Palette.text)
  }
}

struct MessageView: View {
  let title: String
  let text: String
  var action: (String, () -> Void)? = nil

  var body: some View {
    VStack(spacing: 16) {
      Text(title).font(.title2.bold())
      Text(text).multilineTextAlignment(.center).foregroundStyle(Palette.muted)
      if let action {
        Button(action.0, action: action.1).buttonStyle(PrimaryButtonStyle()).padding(.top, 8)
      }
    }
    .padding(32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
