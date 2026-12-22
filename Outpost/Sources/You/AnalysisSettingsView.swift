import SwiftUI

/// Settings → Analysis: on-device speed benchmark and selectable engine depth levels.
struct AnalysisSettingsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var benchmarking = false
    @State private var waiting = false
    @State private var benchFailed = false
    @State private var benchTask: Task<Void, Never>?

    private var selected: AnalysisLevel { store.state.settings.analysisLevel }
    private var benchmarkMs: Double? { store.state.settings.benchmarkMsPerMove }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader(title: "This iPhone")
                    speed.row()
                }

                VStack(alignment: .leading, spacing: 0) {
                    SectionHeader(title: "Analysis strength")
                    ForEach(AnalysisLevel.allCases) { level in
                        Button { select(level) } label: {
                            AnalysisLevelRow(
                                level: level,
                                selected: level == selected,
                                benchmarkMs: benchmarkMs
                            )
                        }
                        .buttonStyle(PressableStyle())
                    }
                    Text("Estimated times are for a typical 40-move game on this device. Changing strength applies to new reviews; you can re-analyze any game from its review screen.")
                        .settingNote()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .page()
        .navigationTitle("Analysis")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if benchmarkMs == nil, !benchmarking {
                runBenchmark()
            }
        }
        .onDisappear {
            benchTask?.cancel()
            benchTask = nil
        }
    }

    private var speed: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if benchmarking { ProgressView().controlSize(.small) }
                    Text(benchmarking ? (waiting ? "Waiting for your games" : "Testing speed…") : speedHeadline)
                        .font(benchmarking || benchmarkMs == nil ? .text(.headline, .semibold) : .number(.headline, .semibold))
                        .foregroundStyle(Theme.ink)
                    if !benchmarking, let ms = benchmarkMs {
                        let tier = DeviceSpeedTier(benchmarkMsPerMove: ms)
                        Chip(text: tier.rawValue, color: tint(tier))
                    }
                }
                Text(speedSubtitle)
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }

            if !benchmarking {
                Button("Re-test") {
                    Haptics.tap()
                    runBenchmark()
                }
                .buttonStyle(SmallButtonStyle())
            }
        }
        .frame(minHeight: 44)
    }

    private func tint(_ tier: DeviceSpeedTier) -> Color {
        switch tier {
        case .veryFast, .fast: Theme.success
        case .standard: Theme.quiet
        case .steady: Theme.warning
        }
    }

    private var speedHeadline: String {
        if let ms = benchmarkMs {
            let movesPerSec = 1000.0 / max(1, ms)
            if movesPerSec >= 10 {
                return String(format: "%.0f moves/sec", movesPerSec)
            }
            return String(format: "%.1f moves/sec", movesPerSec)
        }
        return benchFailed ? "Test didn't finish" : "Not tested yet"
    }

    private var speedSubtitle: String {
        if benchmarking {
            return waiting ? "The test starts once your games have been read." : "Running Stockfish at depth 12 on sample positions."
        }
        if let ms = benchmarkMs {
            return "~\(Int(ms.rounded())) ms per move at Depth 12"
        }
        return "Tap Re-test to measure review speed on this device."
    }

    private func select(_ level: AnalysisLevel) {
        guard level != selected else { return }
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.2)) {
            store.setAnalysisLevel(level)
        }
    }

    private func runBenchmark() {
        benchTask?.cancel()
        benchmarking = true
        benchFailed = false
        benchTask = Task {
            // A game being read at the same time would make this phone look slow.
            while games.isEngineBusy, !Task.isCancelled {
                waiting = true
                try? await Task.sleep(for: .seconds(1))
            }
            waiting = false
            guard !Task.isCancelled else { return }
            let ms = await StockfishService.shared.benchmark()
            guard !Task.isCancelled else { return }
            benchmarking = false
            if let ms {
                store.setBenchmarkMsPerMove(ms)
                Haptics.success()
            } else {
                benchFailed = true
            }
        }
    }
}

private struct AnalysisLevelRow: View {
    let level: AnalysisLevel
    let selected: Bool
    let benchmarkMs: Double?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let est = AnalysisLevel.formatDuration(level.estimatedSeconds(plies: 80, benchmarkMsPerMove: benchmarkMs))
        let heading = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        HStack(alignment: .top, spacing: 14) {
            RoundMark(kind: selected ? .chosen : .empty, size: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                heading {
                    Text(level.title)
                        .font(.text(.headline, .semibold))
                        .foregroundStyle(Theme.ink)
                    Text("Depth \(level.depth)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.quiet)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                    Text(est)
                        .font(.number(.subheadline))
                        .foregroundStyle(Theme.ink)
                }
                detail("Catches:", level.catches)
                detail("May miss:", level.mayMiss)
            }
        }
        .row()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func detail(_ label: String, _ text: String) -> some View {
        (Text(label).fontWeight(.medium).foregroundStyle(Theme.ink) + Text(" " + text).foregroundStyle(Theme.quiet))
            .font(.footnote)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
