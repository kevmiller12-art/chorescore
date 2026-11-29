import SwiftUI
import ChoreScoreKit

@main
struct ChoreScoreApp: App {
    @State private var model = AppModel(service: InMemoryChoreScoreService.demo())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(CS.reward)
                .onChange(of: scenePhase) { _, phase in
                    // Keep data fresh when the app resumes.
                    if phase == .active { Task { await model.refresh() } }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .top) {
            if model.isSignedIn {
                MainTabView()
            } else {
                WelcomeView()
            }
            if let toast = model.toast {
                ToastView(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(2.6))
                        if model.toast?.id == toast.id { model.toast = nil }
                    }
                    .onTapGesture { model.toast = nil }
                    .zIndex(1)
            }
        }
        .animation(.spring(duration: 0.35), value: model.toast)
        .animation(.default, value: model.isSignedIn)
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            BoardView()
                .tabItem { Label("Board", systemImage: "square.grid.2x2.fill") }
                .badge(model.isAdmin ? model.reviewQueue.count : 0)
            TasksView()
                .tabItem { Label("Tasks", systemImage: "checklist") }
            RewardsView()
                .tabItem { Label("Rewards", systemImage: "gift.fill") }
            WalletView()
                .tabItem { Label("Wallet", systemImage: "creditcard.fill") }
            if model.household?.mode == .individual {
                NavigationStack { SettingsView(showsDone: false) }
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            } else {
                TeamView()
                    .tabItem { Label("Team", systemImage: "person.3.fill") }
            }
        }
        .sensoryFeedback(.success, trigger: model.celebrate)
    }
}
