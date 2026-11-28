import SwiftUI

/// Leiste unten: Start, Team, Runde (Mitte), Ranglisten, Ich.
struct MainView: View {
  enum Tab { case home, team, ranking, me }

  @Environment(AppModel.self) private var app
  @State private var tab: Tab = .home

  var body: some View {
    @Bindable var round = app.round
    VStack(spacing: 0) {
      Group {
        switch tab {
        case .home: HomeView()
        case .team: TeamView()
        case .ranking: RankingView()
        case .me: ProfileView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      TabBar(tab: $tab) {
        Task { await startRound() }
      }
    }
    .fullScreenCover(isPresented: Binding(get: { app.round.isActive }, set: { if !$0 { app.round.close() } })) {
      RoundFlowView()
        .environment(app)
    }
    .alert("Runde nicht gestartet", isPresented: Binding(get: { app.round.error != nil && !app.round.isActive },
                                                         set: { if !$0 { app.round.error = nil } })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(app.round.error ?? "")
    }
    .task {
      // Fallback, falls ein Broadcast verloren geht.
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(30))
        if !app.round.isActive { await app.refresh() }
      }
    }
  }

  private func startRound() async {
    guard let id = app.currentId else { return }
    app.location.requestPermission()
    if let pending = app.pendingRound {
      await app.round.resume(pending)
    } else {
      await app.round.start(challenge: id)
    }
  }
}

struct TabBar: View {
  @Binding var tab: MainView.Tab
  let onRound: () -> Void

  var body: some View {
    HStack(alignment: .bottom) {
      item(.home, "Start", "map")
      item(.team, "Team", "person.3")
      Button(action: onRound) {
        VStack(spacing: 4) {
          ZStack {
            Circle().fill(Palette.team).frame(width: 58, height: 58)
              .shadow(color: Palette.team.opacity(0.35), radius: 8, y: 3)
            Image(systemName: "hexagon.fill").font(.system(size: 24)).foregroundStyle(.white)
          }
          Text("Runde").font(.caption2.bold()).foregroundStyle(Palette.team)
        }
      }
      .frame(maxWidth: .infinity)
      .offset(y: -8)
      item(.ranking, "Ranglisten", "list.number")
      item(.me, "Ich", "person.crop.circle")
    }
    .padding(.horizontal, 8)
    .padding(.top, 6)
    .background(Palette.card.ignoresSafeArea(edges: .bottom))
    .overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
  }

  private func item(_ t: MainView.Tab, _ title: String, _ icon: String) -> some View {
    Button { tab = t } label: {
      VStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 20))
        Text(title).font(.caption2)
      }
      .foregroundStyle(tab == t ? Palette.team : Palette.muted)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 6)
    }
  }
}
