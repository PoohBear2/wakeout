import SwiftUI

/// Practice: the same camera challenge an alarm shows, but open-ended. Do as
/// much as you like, with live tracking, then tap Finish. The session is
/// then treated like any finished alarm:
///   • the coach's form report is saved (the Coach tab updates);
///   • the amount is logged as a completed session, so it counts toward
///     totals, days completed and the daily streak;
///   • the celebration screen shows the new streak and total.
struct FreeWorkoutView: View {
    var exercise: Exercise = .pushup

    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var storeManager: StoreManager
    @Environment(\.dismiss) private var dismiss
    @State private var started = false
    @State private var celebration: CelebrationInfo?

    var body: some View {
        Group {
            if let celebration {
                CelebrationView(info: celebration) { dismiss() }
            } else {
                ChallengeRouter(setup: ChallengeSetup(
                    exercise: exercise,
                    showsClose: true,
                    onFormReport: { engine.recordFormReport($0) },
                    isFreeWorkout: true,
                    onFreeWorkoutFirstRep: {
                        guard !started else { return }
                        started = true
                        storeManager.registerWorkoutStarted(exercise)
                    },
                    onFreeWorkoutFinished: { amount in
                        if let info = engine.completeFreeWorkout(reps: amount, exercise: exercise) {
                            celebration = info
                        } else {
                            dismiss()
                        }
                    }
                ))
            }
        }
    }
}

#Preview {
    FreeWorkoutView(exercise: .squat)
        .environmentObject(AlarmEngine.shared)
        .environmentObject(StoreManager.shared)
        .environmentObject(StatsStore())
}
