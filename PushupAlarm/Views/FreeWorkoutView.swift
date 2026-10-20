import SwiftUI

/// Free workout, opened from the alarm list's workout button (next to "+").
///
/// The same camera challenge an alarm shows, but open-ended: count as many
/// pushups as you like, with live form tracking, then tap Finish. The session
/// is then treated like any finished alarm or bedtime session:
///   • the AI coach's form report is saved, so the Form tile on the alarm
///     list updates to the latest feedback;
///   • the reps are logged as a completed session, so they count toward
///     total pushups, days completed and the daily streak;
///   • the celebration screen shows the new streak and total.
struct FreeWorkoutView: View {
    @EnvironmentObject private var engine: AlarmEngine
    @Environment(\.dismiss) private var dismiss

    @State private var celebration: CelebrationInfo?

    var body: some View {
        if let celebration {
            CelebrationView(info: celebration) { dismiss() }
        } else {
            PushupChallengeView(
                showsClose: true,
                onFormReport: { engine.recordFormReport($0) },
                isFreeWorkout: true,
                onFreeWorkoutFinished: { reps in
                    if let info = engine.completeFreeWorkout(reps: reps) {
                        celebration = info
                    } else {
                        dismiss()
                    }
                }
            )
        }
    }
}

#Preview {
    FreeWorkoutView()
        .environmentObject(AlarmEngine.shared)
}
