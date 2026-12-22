import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var router: Router
    @ObservedObject private var appearance = Appearance.shared
    @State private var page = 0
    @State private var experience: Int?
    @State private var username = ""
    @FocusState private var focused: Bool

    private let levels: [(String, String, String)] = [
        ("Never played", "Start from how pieces move", "sparkles"),
        ("Know the rules", "Start with simple checkmates", "checkmark.circle"),
        ("Play casually", "Skip ahead to tactics", "figure.walk"),
        ("Play regularly", "Jump to core tactics", "bolt"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .fill(i <= page ? Theme.accent : Color(.tertiarySystemFill))
                        .frame(height: 5)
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
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        // Kept through "Reset progress", or shared in before this page opened.
        .onAppear { if username.isEmpty { username = store.state.settings.username } }
        .onChange(of: store.state.settings.username) { _, u in if !u.isEmpty { username = u } }
    }

    /// Typed something that isn't a chess.com name; Skip still works.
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
                .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            )
            VStack(spacing: 10) {
                Text("Get better at chess,\none idea at a time.")
                    .font(.system(.title, design: .rounded).bold())
                    .multilineTextAlignment(.center)
                Text("Short lessons. Puzzles that adapt to you.")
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
                .font(.system(.title2, design: .rounded).bold())
            VStack(spacing: 10) {
                ForEach(levels.indices, id: \.self) { i in
                    Button {
                        Haptics.tap()
                        withAnimation(.snappy) { experience = i }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: levels[i].2)
                                .font(.title3)
                                .foregroundStyle(experience == i ? .white : Theme.accent)
                                .frame(width: 42, height: 42)
                                .background(experience == i ? Theme.accent : Theme.accentSoft, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(levels[i].0).font(.headline).foregroundStyle(.primary)
                                Text(levels[i].1).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if experience == i {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).font(.title3)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(experience == i ? Theme.accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(PressableStyle())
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
                .font(.system(.title2, design: .rounded).bold())
            Text("Add your username and we'll pull in your games to review. Optional.")
                .foregroundStyle(.secondary)
            ChessComUsernameField(text: $username, boxed: false, onSubmit: finish)
                .focused($focused)
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            ChessComHelp()
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button(page == 2 ? (username.isEmpty ? "Start learning" : "Continue") : "Continue") {
                Haptics.tap()
                if page == 2 { finish() } else { withAnimation(.smooth(duration: 0.35)) { page += 1 } }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled((page == 1 && experience == nil) || badUsername)
            .opacity((page == 1 && experience == nil) || badUsername ? 0.5 : 1)
            if page == 2 {
                Button("Skip") { username = store.state.settings.username; finish() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(height: 30)
            } else if page > 0 {
                Button("Back") { withAnimation(.smooth(duration: 0.35)) { page -= 1 } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(height: 30)
            } else {
                Color.clear.frame(height: 30)
            }
        }
    }

    private func finish() {
        focused = false
        guard !badUsername else { return }
        username = ChessComProfile.username(from: username) ?? ""
        router.tab = .learn
        Haptics.success()
        store.applyOnboarding(experience: experience ?? 0, username: username)
    }
}
