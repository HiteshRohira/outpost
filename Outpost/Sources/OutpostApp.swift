import SwiftUI

@main
struct OutpostApp: App {
    @StateObject private var store: Store
    @StateObject private var games: GamesStore
    @Environment(\.scenePhase) private var scenePhase
    /// Unit tests run inside the app. It stays out of their way: no saved data, no fetching, no engine work.
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init() {
        HangWatch.shared.start()
        Theme.styleBars()
        PuzzleBank.shared.load()
        _store = StateObject(wrappedValue: Store(inMemory: Self.isTesting))
        _games = StateObject(wrappedValue: GamesStore(inMemory: Self.isTesting))
    }

    var body: some Scene {
        WindowGroup {
            if Self.isTesting { Color.clear } else { app }
        }
    }

    private var app: some View {
        RootView()
            .environmentObject(store)
            .environmentObject(games)
            .tint(Theme.accent)
            .onChange(of: store.state.settings.lightMode, initial: true) { _, light in Theme.apply(light: light) }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    store.reloadIfNeeded()
                    games.reloadIfNeeded()
                    games.settleFinishedGame()
                    games.onAnalyzed = { store.gameAnalyzed($0) }
                    games.onRefreshed = { AutoPractice.run(store: store, games: games) }
                    Task {
                        // A chess.com profile shared into the app sets the username.
                        if let u = await ShareInbox.takeProfile(), u.lowercased() != store.state.settings.username.lowercased() {
                            store.state.settings.username = u
                            Haptics.success()
                        }
                        games.onForeground(username: store.state.settings.username) {
                            AutoPractice.run(store: store, games: games)
                        }
                    }
                case .background:
                    store.flush()
                    games.flush()
                default: break
                }
            }
    }
}

enum AppTab: Hashable { case today, library, games }

final class Router: ObservableObject {
    @Published var tab: AppTab = .today
    @Published var openGameId: String?
}

struct RootView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @StateObject private var router = Router()
    private let appearance = Appearance.shared

    var body: some View {
        Group {
            if store.state.onboarded {
                MainTabs()
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.4), value: store.state.onboarded)
        .environmentObject(router)
        // A .chesspack opened from AirDrop, Files or Mail.
        .onOpenURL { url in
            if url.isFileURL { appearance.handleIncoming(url, fromSystem: true) }
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @EnvironmentObject private var router: Router

    var body: some View {
        TabView(selection: $router.tab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(AppTab.today)
            LibraryView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(AppTab.library)
            GamesView()
                .tabItem { Label("Games", systemImage: "rectangle.stack") }
                .tag(AppTab.games)
        }
        .overlay(alignment: .top) {
            if let banner = games.banner {
                NewGameBanner(gameId: banner.gameId, text: banner.text) {
                    router.openGameId = banner.gameId
                    router.tab = .games
                    games.banner = nil
                } onDismiss: {
                    games.banner = nil
                }
                .padding(.horizontal, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.45), value: games.banner?.gameId)
        // Fetch as soon as a username is set, not only once Games is opened.
        .task(id: store.state.settings.username) {
            await games.refreshIfStale(username: store.state.settings.username)
            AutoPractice.run(store: store, games: games)
        }
    }
}

struct NewGameBanner: View {
    let gameId: String
    let text: String
    var onOpen: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(.text(.body))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Look back", action: onOpen).buttonStyle(SmallButtonStyle(filled: true))
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.footnote.weight(.medium)).foregroundStyle(Theme.quiet).frame(width: 32, height: 32)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 3)
        .onAppear { Haptics.tap() }
        .task(id: gameId) {
            try? await Task.sleep(for: .seconds(8))
            // Replaced by another banner or dismissed meanwhile: leave it alone.
            guard !Task.isCancelled else { return }
            onDismiss()
        }
    }
}
