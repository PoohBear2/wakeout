import SwiftUI
import AudioToolbox

/// Shown full-screen when an alarm fires. Finishing the reps is the normal way
/// off; a delayed emergency exit (inside the challenge view) is the only escape.
///
/// M7: hands off to the celebration screen on completion.
/// (Snooze and the reset button were removed per feedback.)
struct RingingView: View {
    @EnvironmentObject private var engine: AlarmEngine
    let alarm: Alarm

    var body: some View {
        ZStack {
            if let info = engine.completion {
                CelebrationView(info: info) { engine.finishCelebration() }
            } else {
                ExerciseChallengeView(
                    exercise: alarm.exercise,
                    targetAmount: alarm.amount,
                    difficulty: alarm.difficulty,
                    showsClose: false,
                    onFinished: { engine.completeChallenge(for: alarm) },
                    onFormReport: { engine.recordFormReport($0) },
                    onEmergencyExit: { engine.graceExit(for: alarm) }
                )
                .onAppear {
                    // The engine's ring watchdog keeps the tone (and a
                    // vibration pulse) going for the whole challenge — this
                    // is just the immediate first assertion when the cover lands.
                    RingtonePlayer.shared.startRinging(fileName: AlarmSound.resolve(alarm.sound).fileName,
                                                       calm: alarm.isBedtime,
                                                       fadeIn: TimeInterval(alarm.gentleWakeSeconds))
                    if !alarm.isBedtime { vibrate() }
                }
            }
        }
    }

    private func vibrate() {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }
}

#Preview {
    RingingView(alarm: Alarm(hour: 7, minute: 30, pushupCount: 10))
        .environmentObject(AlarmEngine.shared)
}
