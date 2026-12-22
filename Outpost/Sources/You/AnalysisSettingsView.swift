import SwiftUI

/// Settings → Analysis: on-device speed benchmark and selectable engine depth levels.
struct AnalysisSettingsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var games: GamesStore
    @State private var benchmarking = false
    @State private var waiting = false
    @State private var benchFailed = false
    @State private var benchTask: Task<Void, Never>?

    private var selected: AnalysisLevel { store.state.settings.analysisLevel }
    private var benchmarkMs: Double? { store.state.settings.benchmarkMsPerMove }

    var body: some View {
        List {
            Group {
                Section {
                    speedCard
                        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                } header: {
                    Text("This iPhone")
                }

                Section {
                    ForEach(AnalysisLevel.allCases) { level in
                        Button { select(level) } label: {
                            AnalysisLevelRow(
                                level: level,
                                selected: level == selected,
                                benchmarkMs: benchmarkMs
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Analysis strength")
                } footer: {
                    Text("Estimated times are for a typical 40-move game on this device. Changing strength applies to new reviews; you can re-analyze any game from its review screen.")
                }
            }
            .listRowBackground(Theme.sheet)
        }
        .listStyle(.insetGrouped)
        .paperList()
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

    private var speedCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tierTint.opacity(0.14))
                    .frame(width: 44, height: 44)
                if benchmarking {
                    ProgressView()
                } else {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(tierTint)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(benchmarking ? (waiting ? "Waiting for your games" : "Testing speed…") : speedHeadline)
                        .font(.subheadline.weight(.semibold))
                    if !benchmarking, let ms = benchmarkMs {
                        Chip(text: DeviceSpeedTier(benchmarkMsPerMove: ms).rawValue, color: tierTint)
                    }
                }
                Text(speedSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if !benchmarking {
                Button("Re-test") {
                    Haptics.tap()
                    runBenchmark()
                }
                .buttonStyle(SmallButtonStyle())
            }
        }
    }

    private var tierTint: Color {
        guard let ms = benchmarkMs else { return Theme.accent }
        switch DeviceSpeedTier(benchmarkMsPerMove: ms) {
        case .veryFast: return Theme.success
        case .fast: return Theme.accent
        case .standard: return Theme.accent
        case .steady: return Theme.warning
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

    var body: some View {
        let est = AnalysisLevel.formatDuration(level.estimatedSeconds(plies: 80, benchmarkMsPerMove: benchmarkMs))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(level.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Depth \(level.depth)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(selected ? Theme.accent : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((selected ? Theme.accent : Color.secondary).opacity(0.13), in: Capsule())
                Spacer(minLength: 8)
                Text(est)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .opacity(selected ? 1 : 0)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    Text("Catches:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.success)
                    Text(level.catches)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .top, spacing: 6) {
                    Text("May miss:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(level.mayMiss)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
