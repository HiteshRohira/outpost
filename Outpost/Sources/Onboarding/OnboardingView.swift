import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var router: Router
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
            .padding(.horizontal, 16)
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
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
        }
        .page()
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
        // The board gives way first. Text too large even for that scrolls.
        ViewThatFits(in: .vertical) {
            welcomeContent
            ScrollView { welcomeContent }
        }
        .padding(.horizontal, 16)
    }

    private var welcomeContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            AppearancePreview()
                .frame(minHeight: 180, idealHeight: 260)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("Learn your openings\nby playing them.")
                    .font(.text(.title, .semibold))
                    .foregroundStyle(Theme.ink)
                Text("Short rounds against a partner who plays like a person, then the one move to fix.")
                    .foregroundStyle(Theme.quiet)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var experiencePage: some View {
        questionPage("How much chess do you know?") {
            VStack(spacing: 0) {
                ForEach(levels.indices, id: \.self) { i in
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy) { experience = i }
                    } label: {
                        HStack(spacing: 14) {
                            RoundMark(kind: experience == i ? .chosen : .empty, size: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(levels[i].0).font(.text(.headline, .semibold)).foregroundStyle(Theme.ink)
                                Text(levels[i].1).font(.subheadline).foregroundStyle(Theme.quiet)
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .row()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(experience == i ? .isSelected : [])
                }
            }
        }
    }

    private var usernamePage: some View {
        questionPage("Play on chess.com?") {
            Text("Add your username and your games show up here to look back at. You can do this later too.")
                .foregroundStyle(Theme.quiet)
            ChessComUsernameField(text: $username, onSubmit: finish)
                .focused($focused)
            ChessComHelp()
        }
    }

    private func questionPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.text(.title2, .semibold))
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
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
                Toggle("Light mode", isOn: $store.state.settings.lightMode)
                    .font(.subheadline)
                    .foregroundStyle(Theme.quiet)
                    .fixedSize()
                    .frame(minHeight: 36)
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
