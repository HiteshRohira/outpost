import SwiftUI
import UniformTypeIdentifiers

/// Settings → Board & pieces: a live preview, board themes and piece sets, plus pack import.
struct AppearanceView: View {
    @ObservedObject private var appearance = Appearance.shared
    @State private var importing = false

    var body: some View {
        List {
            Group {
                Section {
                    AppearancePreview()
                        .frame(maxWidth: 340)
                        .frame(maxWidth: .infinity)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }

                Section("Board") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 14) {
                        ForEach(BoardTheme.builtIns) { theme in
                            swatchButton(theme)
                        }
                        ForEach(appearance.importedBoards) { theme in
                            swatchButton(theme)
                                .contextMenu {
                                    Button("Delete", systemImage: "trash", role: .destructive) { appearance.deleteBoard(theme.id) }
                                }
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                    .listRowInsets(EdgeInsets())
                }

                Section("Pieces") {
                    ForEach(appearance.pieceSets) { set in
                        Button { select(pieces: set.id) } label: {
                            PieceSetRow(set: set, selected: set.id == appearance.pieceSetId)
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            if !set.builtIn {
                                Button("Delete", systemImage: "trash", role: .destructive) { appearance.deletePieceSet(set.id) }
                            }
                        }
                    }
                }

                Section {
                    Button { importing = true } label: {
                        Label("Add a pack", systemImage: "square.and.arrow.down")
                    }
                } footer: {
                    Text("Or AirDrop a .chesspack file to this iPhone.")
                }
            }
            .listRowBackground(Theme.sheet)
        }
        .listStyle(.insetGrouped)
        .paperList()
        .onDisappear { appearance.trimCache() }
        .navigationTitle("Board & pieces")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.chessPack, .json, .data]) { result in
            switch result {
            case .success(let url): appearance.handleIncoming(url, fromSystem: false)
            case .failure(let error): appearance.showError(error)
            }
        }
    }

    private func swatchButton(_ theme: BoardTheme) -> some View {
        Button { select(board: theme.id) } label: {
            BoardSwatch(theme: theme, selected: theme.id == appearance.boardThemeId)
        }
        .buttonStyle(.plain)
    }

    private func select(board id: String) {
        guard id != appearance.boardThemeId else { return }
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.2)) { appearance.boardThemeId = id }
    }

    private func select(pieces id: String) {
        guard id != appearance.pieceSetId else { return }
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.2)) { appearance.pieceSetId = id }
    }
}

/// A quiet mid-game position showing every piece type, with a last move highlighted.
struct AppearancePreview: View {
    private static let position = Position(fen: "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/2N2N2/PPPP1PPP/R1BQK2R w KQkq - 6 5") ?? .start
    var body: some View {
        MiniBoard(position: Self.position, lastMove: Move(uci: "f8c5"))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .accessibilityLabel("Preview of the chosen board and pieces")
    }
}

struct BoardSwatch: View {
    let theme: BoardTheme
    let selected: Bool
    @ObservedObject private var appearance = Appearance.shared

    var body: some View {
        VStack(spacing: 6) {
            VStack(spacing: 0) {
                HStack(spacing: 0) { theme.lightColor; theme.darkColor }
                HStack(spacing: 0) { theme.darkColor; theme.lightColor }
            }
            .overlay {
                appearance.image("wN").resizable().interpolation(.high).padding(14)
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(3)
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2.5)
            }
            .overlay(alignment: .topTrailing) {
                // Boards added from a pack (touch and hold to delete).
                if theme.id.hasPrefix("user.") {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.onAccent, Theme.accent)
                        .offset(x: 3, y: -3)
                }
            }
            Text(theme.name)
                .font(.caption.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .frame(width: 76)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(theme.name) board")
        .accessibilityHint(theme.id.hasPrefix("user.") ? "Added from a pack. Touch and hold to delete." : "")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

struct PieceSetRow: View {
    let set: PieceSetInfo
    let selected: Bool
    @ObservedObject private var appearance = Appearance.shared
    private static let sample = ["wK", "wQ", "wN", "bK", "bQ", "bN"]

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 0) {
                ForEach(Array(Self.sample.enumerated()), id: \.offset) { i, code in
                    ZStack {
                        (i % 2 == 0 ? appearance.board.lightColor : appearance.board.darkColor)
                        appearance.image(code, set: set.id).resizable().interpolation(.high)
                    }
                    .frame(width: 30, height: 30)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(set.name).font(.subheadline.weight(selected ? .semibold : .regular))
                if !set.builtIn { Text("Added").font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            Image(systemName: "checkmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.accent)
                .opacity(selected ? 1 : 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(set.name) pieces")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Shown after a pack arrives: it's already applied; keep it or switch back.
struct PackImportedSheet: View {
    let result: PackImportResult
    var onClose: () -> Void
    @ObservedObject private var appearance = Appearance.shared

    var body: some View {
        VStack(spacing: 14) {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 4) {
                        Text(result.title).font(.title3.bold()).multilineTextAlignment(.center)
                        Text(summary).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.top, 28)
                    AppearancePreview()
                        .frame(maxWidth: 340)
                }
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 10) {
                Button(result.canSwitchBack ? "Keep it" : "Done") { onClose() }
                    .buttonStyle(PrimaryButtonStyle())
                if result.canSwitchBack {
                    Button("Switch back") {
                        appearance.revert(result)
                        Haptics.tap()
                        onClose()
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    private var summary: String {
        switch (result.pieceSetIds.count, result.boardThemeIds.count) {
        case _ where !result.canSwitchBack: "Updated to the latest version"
        case (0, _): "New board added and applied"
        case (_, 0): "New pieces added and applied"
        default: "New pieces and board added and applied"
        }
    }
}
