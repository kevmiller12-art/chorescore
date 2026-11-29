import SwiftUI
import ChoreScoreKit
import ChoreScoreSupabase

@main
struct ChoreScoreApp: App {
    @State private var model = AppModel(service: ChoreScoreApp.makeService())
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(CS.reward)
                .task { await model.bootstrap() }
                .onChange(of: scenePhase) { _, phase in
                    // Keep data fresh when the app resumes.
                    if phase == .active { Task { await model.refresh() } }
                }
        }
    }
}

extension ChoreScoreApp {
    /// Live backend when SupabaseConfig.plist is bundled (see docs/BACKEND_SETUP.md), otherwise sample data.
    /// UI tests always use sample data.
    static func makeService() -> any ChoreScoreService {
        if ProcessInfo.processInfo.arguments.contains("-useDemoData") { return InMemoryChoreScoreService.demo() }
        guard let url = Bundle.main.url(forResource: "SupabaseConfig", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String],
              let address = plist["SUPABASE_URL"], let endpoint = URL(string: address),
              let key = plist["SUPABASE_ANON_KEY"], !key.isEmpty, !address.contains("YOUR-PROJECT") else {
            return InMemoryChoreScoreService.demo()
        }
        return SupabaseChoreScoreService(url: endpoint, anonKey: key)
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .top) {
            if model.isBootstrapping && !model.service.isDemo {
                ZStack {
                    CS.Palette.navy.ignoresSafeArea()
                    Wordmark(size: 34)
                }
            } else if model.isSignedIn {
                MainTabView()
            } else if model.service.isDemo {
                WelcomeView()
            } else {
                AccountWelcomeView()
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
