import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var router: Router
    @ObservedObject private var appearance = Appearance.shared
    @State private var page = 0
    @State private var experience: Int?
    @State private var username = ""
    @FocusState private var focused: Bool

    private let levels: [(String, String)] = [
        ("Never played", "Start from how the pieces move"),
        ("I know the rules", "Start with simple checkmates"),
        ("I play now and then", "Pick an opening, and start at forks and pins"),
        ("I play regularly", "Pick an opening, and start at deeper tactics"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<pages, id: \.self) { i in
                    Rectangle()
                        .fill(i <= page ? Theme.accent : Theme.track)
                        .frame(height: 2)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .animation(.smooth, value: page)

            ZStack {
                switch page {
                case 0: welcome.transition(slide)
                case 1: experiencePage.transition(slide)
                default: usernamePage.transition(slide)
                }
            }
            .frame(maxHeight: .infinity)

            footer
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .background(Theme.page.ignoresSafeArea())
        // Kept through "Reset progress", or shared in before this page opened.
        .onAppear { if username.isEmpty { username = store.state.settings.username } }
        .onChange(of: store.state.settings.username) { _, u in if !u.isEmpty { username = u } }
    }

    /// Someone who never played has no games to bring in.
    private var pages: Int { experience == 0 ? 2 : 3 }

    /// Typed something that isn't a chess.com name.
    private var badUsername: Bool {
        page == 2 && !username.isEmpty && ChessComProfile.username(from: username) == nil
    }

    private var slide: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity))
    }

    private var welcome: some View {
        VStack(spacing: 28) {
            Spacer()
            HStack(spacing: -18) {
                appearance.image("wN").resizable().interpolation(.high).frame(width: 120, height: 120)
                    .rotationEffect(.degrees(-6))
                appearance.image("bQ").resizable().interpolation(.high).frame(width: 120, height: 120)
                    .rotationEffect(.degrees(6))
            }
            .padding(26)
            .background(
                VStack(spacing: 0) {
                    HStack(spacing: 0) { appearance.board.lightColor; appearance.board.darkColor }
                    HStack(spacing: 0) { appearance.board.darkColor; appearance.board.lightColor }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            )
            VStack(spacing: 10) {
                Text("Learn your openings\nby playing them.")
                    .font(.system(.title, design: .serif).bold())
                    .multilineTextAlignment(.center)
                Text("Short rounds against a partner who plays like a person, then the one move to fix.")
                    .multilineTextAlignment(.center)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var experiencePage: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer().frame(height: 24)
            Text("How much chess do you know?")
                .font(.system(.title2, design: .serif).bold())
            VStack(spacing: 0) {
                ForEach(levels.indices, id: \.self) { i in
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy) { experience = i }
                    } label: {
                        HStack(spacing: 14) {
                            RoundMark(kind: experience == i ? .good : .empty, size: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(levels[i].0).font(.note(.headline, .semibold)).foregroundStyle(Theme.ink)
                                Text(levels[i].1).font(.subheadline).foregroundStyle(Theme.pencil)
                            }
                            Spacer()
                        }
                        .card()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(experience == i ? .isSelected : [])
                }
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var usernamePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer().frame(height: 24)
            Text("Play on chess.com?")
                .font(.system(.title2, design: .serif).bold())
            Text("Add your username and your games show up here to look back at. You can do this later too.")
                .foregroundStyle(.secondary)
            ChessComUsernameField(text: $username, boxed: false, onSubmit: finish)
                .focused($focused)
                .padding(14)
                .background(Theme.sheet, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            ChessComHelp()
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var footer: some View {
        let last = page == pages - 1
        return VStack(spacing: 10) {
            Button(last ? (page == 2 && username.isEmpty ? "Continue without it" : "Start") : "Continue") {
                Haptics.tap()
                if last { finish() } else { withAnimation(.smooth(duration: 0.35)) { page += 1 } }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled((page == 1 && experience == nil) || badUsername)
            if page > 0 {
                Button("Back") { focused = false; withAnimation(.smooth(duration: 0.35)) { page -= 1 } }.buttonStyle(QuietButtonStyle())
            } else {
                Color.clear.frame(height: 36)
            }
        }
    }

    private func finish() {
        focused = false
        guard !badUsername else { return }
        username = ChessComProfile.username(from: username) ?? ""
        router.tab = .today
        Haptics.success()
        store.applyOnboarding(experience: experience ?? 0, username: username)
    }
}
