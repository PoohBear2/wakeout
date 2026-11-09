import SwiftUI

/// Practice: the same camera challenge an alarm shows, but open-ended. Do as
/// much as you like, with live tracking, then tap Finish. The session is
/// then treated like any finished alarm:
///   • the coach's form report is saved (the Coach tab updates);
///   • the amount is logged as a completed session, so it counts toward
///     totals, days completed and the daily streak;
///   • the celebration screen shows the new streak and total.
///
/// Free tier: the free exercises can be practised without limit. A Pro
/// exercise can be TRIED a few times (`StoreManager.freeWorkoutLimit`); a
/// try is spent on its first counted rep.
struct FreeWorkoutView: View {
    var exercise: Exercise = .pushup

    @EnvironmentObject private var engine: AlarmEngine
    @EnvironmentObject private var storeManager: StoreManager
    @Environment(\.dismiss) private var dismiss
    @State private var spent = false
    @State private var celebration: CelebrationInfo?
    /// Fixed when the camera opens, so the hint doesn't change mid-session.
    @State private var trialNumber: Int?

    /// "Free try 1 of 2" — only when a free user is trying a Pro exercise.
    private var hint: String? {
        guard let trialNumber else { return nil }
        return L("Free try %d of %d", trialNumber, StoreManager.freeWorkoutLimit)
    }

    var body: some View {
        Group {
            if let celebration {
                CelebrationView(info: celebration) { dismiss() }
            } else {
                ExerciseChallengeView(
                    exercise: exercise,
                    showsClose: true,
                    onFormReport: { engine.recordFormReport($0) },
                    isFreeWorkout: true,
                    freeWorkoutHint: hint,
                    onFreeWorkoutFirstRep: {
                        guard !spent else { return }
                        spent = true
                        storeManager.registerWorkoutStarted(exercise)
                    },
                    onFreeWorkoutFinished: { amount in
                        if let info = engine.completeFreeWorkout(reps: amount, exercise: exercise) {
                            celebration = info
                        } else {
                            dismiss()
                        }
                    }
                )
            }
        }
        .onAppear {
            if trialNumber == nil, storeManager.isExerciseLocked(exercise) {
                trialNumber = min(storeManager.freeWorkoutsUsed + 1, StoreManager.freeWorkoutLimit)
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
