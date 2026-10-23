import SwiftUI

/// Add / edit an alarm.
///
/// Passing `existing` = nil creates a new alarm; passing an alarm edits it.
///
/// Milestone 5: the Sound section is backed by the real `AlarmSound` library with
/// tap-to-preview. Milestone 6: non-Classic sounds are locked for free users and
/// tapping one opens the paywall; free users keep one wake-up alarm at a time.
struct SetAlarmView: View {
    @EnvironmentObject private var store: AlarmStore
    @EnvironmentObject private var storeManager: StoreManager
    @Environment(\.dismiss) private var dismiss

    let existing: Alarm?

    @State private var time: Date
    @State private var repeatDays: Set<Weekday>
    @State private var difficulty: Difficulty
    @State private var pushupCount: Int
    @State private var soundID: String
    /// Set on the first successful Save. During a main-thread hang the user's
    /// queued-up taps all replay at once when the thread recovers — without
    /// this guard, N queued Save taps created N alarms.
    @State private var didSave = false
    /// The free-tier limit was hit at save time (see `save`).
    @State private var showingLimitPaywall = false

    init(existing: Alarm?) {
        self.existing = existing

        // A new alarm starts from the onboarding quiz's answers (wake time,
        // goal-based rep count) when they exist.
        let quizWake = OnboardingQuiz.wakeTime
        var comps = DateComponents()
        comps.hour = existing?.hour ?? quizWake?.hour ?? 7
        comps.minute = existing?.minute ?? quizWake?.minute ?? 0
        _time = State(initialValue: Calendar.current.date(from: comps) ?? Date())
        _repeatDays = State(initialValue: existing?.repeatDays ?? [])
        _difficulty = State(initialValue: existing?.difficulty ?? .standard)
        _pushupCount = State(initialValue: existing?.pushupCount
                             ?? OnboardingQuiz.goal?.suggestedReps
                             ?? Difficulty.standard.defaultReps)
        _soundID = State(initialValue: AlarmSound.resolve(existing?.sound).id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(L("Time"), selection: $time, displayedComponents: .hourAndMinute)
                        .environment(\.locale, AppLanguage.current.locale)
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                } header: {
                    Text(L("Time")).techLabel()
                }

                Section {
                    WeekdaySelector(selection: $repeatDays)
                        .padding(.vertical, 4)
                } header: {
                    Text(L("Ring only on days")).techLabel()
                } footer: {
                    Text(repeatDays.isEmpty
                         ? L("No days selected. Rings once, at the next time shown above.")
                         : L("Rings weekly on the selected days only."))
                }

                Section {
                    Picker(L("Difficulty"), selection: $difficulty) {
                        ForEach(Difficulty.allCases) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    Stepper(L("Reps: %d", pushupCount), value: $pushupCount, in: 1...100)
                        .monospacedDigit()
                } header: {
                    Text(L("Challenge")).techLabel()
                } footer: {
                    Text(difficulty.detail)
                }

                Section {
                    NavigationLink {
                        SoundPickerView(selectedID: $soundID)
                    } label: {
                        HStack {
                            Text(L("Sound"))
                            Spacer()
                            Text(AlarmSound.resolve(soundID).displayName)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(L("Sound")).techLabel()
                } footer: {
                    Text(L("Plays over the silent switch when the alarm rings."))
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .navigationTitle(existing == nil ? L("Add Alarm") : L("Edit Alarm"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) { save() }
                        .fontWeight(.semibold)
                }
            }
            .onChange(of: difficulty) { _, newValue in
                // Changing the tier suggests its default rep count.
                pushupCount = newValue.defaultReps
            }
            .sheet(isPresented: $showingLimitPaywall) { PaywallView(context: .secondAlarm) }
        }
    }

    private func save() {
        guard !didSave else { return }
        didSave = true
        let comps = Calendar.current.dateComponents([.hour, .minute], from: time)
        var alarm = existing ?? Alarm(hour: comps.hour ?? 7, minute: comps.minute ?? 0)
        alarm.hour = comps.hour ?? 7
        alarm.minute = comps.minute ?? 0
        alarm.repeatDays = repeatDays
        alarm.difficulty = difficulty
        alarm.pushupCount = pushupCount
        alarm.sound = soundID
        alarm.isEnabled = true

        if existing == nil {
            // Re-check the free-tier limit at save time — the + button checks
            // it too, but replayed queued taps can race past that gate.
            guard storeManager.canAddAlarm(currentCount: store.wakeAlarms.count) else {
                // Don't silently drop the alarm: show why, and let a
                // purchase made from the sheet save it on the next tap.
                didSave = false
                showingLimitPaywall = true
                return
            }
            store.add(alarm)
            Analytics.logOnce(.firstAlarmSet, ["reps": alarm.pushupCount])
        } else {
            store.update(alarm)
        }
        dismiss()
    }
}

/// Full-screen sound list: tap a row to select AND hear it. Non-Classic sounds
/// are locked for free users (tapping opens the paywall).
private struct SoundPickerView: View {
    @Binding var selectedID: String
    @EnvironmentObject private var storeManager: StoreManager
    @State private var showingPaywall = false

    var body: some View {
        List(AlarmSound.pickable) { sound in
            let locked = storeManager.isSoundLocked(sound)
            Button {
                if locked {
                    showingPaywall = true
                } else {
                    selectedID = sound.id
                    RingtonePlayer.shared.preview(fileName: sound.fileName)
                }
            } label: {
                HStack {
                    Image(systemName: locked ? "lock.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    Text(sound.displayName)
                        .foregroundStyle(locked ? .secondary : .primary)
                    Spacer()
                    if locked {
                        Text("PRO")
                            .font(.caption2.weight(.bold))
                            .tracking(1.0)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Theme.gradient, in: Capsule())
                            .foregroundStyle(.white)
                    } else if sound.id == selectedID {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle(L("Sound"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { RingtonePlayer.shared.stopPreview() }
        .sheet(isPresented: $showingPaywall) {
            PaywallView()
        }
    }
}

/// A row of tappable day circles for choosing repeat days.
private struct WeekdaySelector: View {
    @Binding var selection: Set<Weekday>

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Weekday.allCases) { day in
                let isOn = selection.contains(day)
                Button {
                    if isOn { selection.remove(day) } else { selection.insert(day) }
                } label: {
                    Text(day.shortLabel)
                        .font(.caption.weight(.bold))
                        .tracking(0.5)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            Capsule().fill(isOn ? AnyShapeStyle(Theme.gradient)
                                                : AnyShapeStyle(Color.gray.opacity(0.14)))
                        )
                        .overlay(Capsule().strokeBorder(
                            isOn ? Color.clear : Color.gray.opacity(0.25), lineWidth: 1))
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

#Preview {
    SetAlarmView(existing: nil)
        .environmentObject(AlarmStore())
        .environmentObject(StoreManager.shared)
}
