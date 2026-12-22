import SwiftUI

/// The day's plan: one big next step, and the others as a short checklist.
struct TodayCard: View {
    let plan: DailyPlan
    var start: (DailyPlan.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("TODAY").font(.caption.weight(.bold)).tracking(0.6).foregroundStyle(Theme.accent)
                Spacer()
                if plan.doneCount > 0 {
                    Text("\(plan.doneCount) of \(plan.steps.count) done").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let next = plan.next {
                HStack(spacing: 14) {
                    Image(systemName: next.symbol)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 54, height: 54)
                        .background(Theme.accent, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(next.title).font(.title3.bold())
                        Text(next.subtitle).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                Button(next.cta) { start(next.action) }.buttonStyle(PrimaryButtonStyle())
            } else {
                Label("That's everything for today", systemImage: "checkmark.seal.fill")
                    .font(.title3.bold()).foregroundStyle(Theme.success)
            }
            let rest = plan.steps.filter { $0.kind != plan.next?.kind }
            if !rest.isEmpty {
                VStack(spacing: 12) {
                    ForEach(rest) { step in
                        Button { start(step.action) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(step.isDone ? Theme.success : Color.secondary.opacity(0.5))
                                Text(step.isDone ? Self.doneTitle(step.kind) : step.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(step.isDone ? .secondary : .primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityValue(step.isDone ? "Done" : "Not done")
                    }
                }
            }
            if plan.isFullDay, plan.next != nil {
                Text("That's a full day already. Anything more is extra.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private static func doneTitle(_ kind: DailyPlan.Kind) -> String {
        switch kind {
        case .fresh: "Daily mix"
        case .learn: "Learned something"
        case .play: "Played or reviewed a game"
        }
    }
}
