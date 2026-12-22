import SwiftUI
import UniformTypeIdentifiers

/// Settings → Board & pieces: a live preview, board themes and piece sets, plus pack import.
struct AppearanceView: View {
    @ObservedObject private var appearance = Appearance.shared
    @State private var importing = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // A list, not a scroll view, so added pieces can be swiped away.
        List {
            Group {
                AppearancePreview()
                    .padding(.top, 8)

                SectionHeader(title: "Board")
                    .padding(.top, 28)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 130 : 76), spacing: 8, alignment: .top)], spacing: 16) {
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
                .padding(.top, 14)

                SectionHeader(title: "Pieces")
                    .padding(.top, 32)
                ForEach(appearance.pieceSets) { set in
                    Button { select(pieces: set.id) } label: {
                        PieceSetRow(set: set, selected: set.id == appearance.pieceSetId)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if !set.builtIn {
                            Button("Delete", systemImage: "trash", role: .destructive) { appearance.deletePieceSet(set.id) }
                                .tint(Theme.failure)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    Button { importing = true } label: {
                        Label("Add a pack", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    Text("Or AirDrop a .chesspack file to this iPhone.")
                        .settingNote()
                }
                .padding(.top, 24)
                .padding(.bottom, 32)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .pageList()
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
                appearance.image("wN").resizable().interpolation(.high).scaleEffect(0.62)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.boardRadius, style: .continuous))
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius: Theme.boardRadius + 4, style: .continuous)
                    .strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2)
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
                .foregroundStyle(selected ? Theme.ink : Theme.quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    private static let sample = ["wK", "wQ", "wN", "bK", "bQ", "bN"]

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        HStack(spacing: 14) {
            RoundMark(kind: selected ? .chosen : .empty, size: 18)
            layout { sampleStrip; name }
        }
        .settingRow()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(set.name) pieces")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var sampleStrip: some View {
        HStack(spacing: 0) {
            ForEach(Array(Self.sample.enumerated()), id: \.offset) { i, code in
                ZStack {
                    (i % 2 == 0 ? appearance.board.lightColor : appearance.board.darkColor)
                    appearance.image(code, set: set.id).resizable().interpolation(.high)
                }
                .frame(width: 30, height: 30)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(set.name).font(.text(.body, selected ? .semibold : .regular)).foregroundStyle(Theme.ink)
            if !set.builtIn { Text("Added").font(.caption).foregroundStyle(Theme.quiet) }
        }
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
                        Text(result.title).font(.text(.title2, .semibold)).foregroundStyle(Theme.ink)
                        Text(summary).font(.subheadline).foregroundStyle(Theme.quiet)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.top, 32)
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
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .page()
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
