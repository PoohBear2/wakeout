import SwiftUI

/// Add / edit an alarm — bubbly cards over the seasonal wallpaper.
///
/// Passing `existing` = nil creates a new alarm; passing an alarm edits it.
///
/// Cards, top to bottom: time, repeat, the exercise (which move, how strict,
/// how much), sound, wake-up check, label.
struct SetAlarmView: View {
    @EnvironmentObject private var store: AlarmStore
    @Environment(\.dismiss) private var dismiss

    let existing: Alarm?
    /// Open with this exercise already chosen ("use for my alarm" from the
    /// catalog).
    var presetExercise: Exercise? = nil
    private let season = Season.current

    @State private var time: Date
    @State private var repeatDays: Set<Weekday>
    @State private var difficulty: Difficulty
    @State private var exercise: Exercise
    @State private var surprise: Bool
    @State private var wakeCheckMinutes: Int
    /// Reps, or seconds for a hold.
    @State private var pushupCount: Int
    /// Dance mode's music (see `DanceTrack`).
    @State private var song: String
    @State private var soundID: String
    @State private var label: String
    @State private var previewing = false
    /// Set on the first successful Save. During a main-thread hang the user's
    /// queued-up taps all replay at once when the thread recovers — without
    /// this guard, N queued Save taps created N alarms.
    @State private var didSave = false

    /// Everything the editor can change, in one comparable value — taken
    /// when the editor opens, and again when it closes, to tell whether the
    /// user edited anything.
    private struct Snapshot: Equatable {
        var hour: Int, minute: Int
        var repeatDays: Set<Weekday>
        var difficulty: Difficulty
        var exercise: Exercise
        var surprise: Bool
        var wakeCheckMinutes: Int
        var pushupCount: Int
        var song: String
        var soundID: String
        var label: String
    }

    /// The editor's values as it opened.
    private let opened: Snapshot

    private var snapshot: Snapshot {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Snapshot(hour: comps.hour ?? 7, minute: comps.minute ?? 0,
                        repeatDays: repeatDays, difficulty: difficulty, exercise: exercise,
                        surprise: surprise, wakeCheckMinutes: wakeCheckMinutes,
                        pushupCount: pushupCount, song: song, soundID: soundID,
                        label: label.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Quick-pick emoji for the label. Seasonal first.
    private var labelEmoji: [String] {
        [season.emoji, "🐥", "☀️", "💪", "🔥", "☕️", "🏃", "📚", "🧘", "🎯"]
    }

    init(existing: Alarm?, presetExercise: Exercise? = nil) {
        self.existing = existing
        self.presetExercise = presetExercise

        // A new alarm starts from the onboarding quiz's answers (wake time,
        // goal-based rep count) when they exist.
        let quizWake = OnboardingQuiz.wakeTime
        var comps = DateComponents()
        comps.hour = existing?.hour ?? quizWake?.hour ?? 7
        comps.minute = existing?.minute ?? quizWake?.minute ?? 0
        _time = State(initialValue: Calendar.current.date(from: comps) ?? Date())
        _repeatDays = State(initialValue: existing?.repeatDays ?? [])
        let tier = existing?.difficulty ?? .standard
        let startExercise = presetExercise ?? existing?.exercise ?? .pushup
        _difficulty = State(initialValue: tier)
        _exercise = State(initialValue: startExercise)
        _surprise = State(initialValue: presetExercise == nil && (existing?.surprise ?? false))
        _wakeCheckMinutes = State(initialValue: existing?.wakeCheckMinutes ?? 0)
        // A preset exercise starts from its own usual amount; otherwise the
        // alarm's amount, or (first alarm) the onboarding quiz's suggestion.
        let amount: Int
        if let presetExercise, presetExercise != existing?.exercise {
            amount = presetExercise.defaultAmount(for: tier)
        } else if let existing {
            amount = existing.amount
        } else if startExercise == .pushup, let quiz = OnboardingQuiz.goal?.suggestedReps {
            amount = quiz
        } else {
            amount = startExercise.defaultAmount(for: tier)
        }
        _pushupCount = State(initialValue: amount)
        _song = State(initialValue: existing?.song ?? DanceTrack.mixID)
        _soundID = State(initialValue: AlarmSound.resolve(existing?.sound).id)
        _label = State(initialValue: existing?.label ?? "")
        opened = Snapshot(hour: comps.hour ?? 7, minute: comps.minute ?? 0,
                          repeatDays: existing?.repeatDays ?? [], difficulty: tier,
                          exercise: startExercise,
                          surprise: presetExercise == nil && (existing?.surprise ?? false),
                          wakeCheckMinutes: existing?.wakeCheckMinutes ?? 0,
                          pushupCount: amount,
                          song: existing?.song ?? DanceTrack.mixID,
                          soundID: AlarmSound.resolve(existing?.sound).id,
                          label: (existing?.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                SeasonalBackdrop(season: season, subtle: true)

                ScrollView {
                    VStack(spacing: 14) {
                        timeCard
                        repeatCard
                        challengeCard
                        soundCard
                        wakeCheckCard
                        labelCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 124)
                    .readableColumn(Layout.narrowColumn)
                }
                .softScrollEdges(tail: 74)

                Button { save() } label: {
                    Text(existing == nil ? L("Set alarm") : L("Save changes"))
                }
                .buttonStyle(BubbleButtonStyle(season: season))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .frame(maxWidth: Layout.narrowColumn)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(existing == nil ? L("Add Alarm") : L("Edit Alarm"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        saveEditsOnClose()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                    }
                    .accessibilityLabel(L("Close"))
                }
            }
            .onChange(of: difficulty) { _, newValue in
                // Changing the tier suggests its usual amount.
                pushupCount = exercise.defaultAmount(for: newValue)
            }
            .onChange(of: exercise) { _, newValue in
                pushupCount = newValue.defaultAmount(for: difficulty)
            }
            .onDisappear { RingtonePlayer.shared.stopPreview() }
        }
        // On the NavigationStack, not its content: this fires only when the
        // whole editor goes away (X, or the sheet swiped down) — not when a
        // picker is pushed on top.
        .onDisappear { saveEditsOnClose() }
    }

    // MARK: - Cards

    private func cardTitle(_ emoji: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Text(emoji)
            Text(text)
                .font(.headline.weight(.bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timeCard: some View {
        VStack(spacing: 4) {
            cardTitle("⏰", L("Time"))
            DatePicker(L("Time"), selection: $time, displayedComponents: .hourAndMinute)
                .environment(\.locale, AppLanguage.current.locale)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .frame(height: 170)
                .clipped()
        }
        .bubbleCard()
    }

    private var repeatCard: some View {
        VStack(spacing: 12) {
            cardTitle("🔁", L("Repeat"))
            WeekdayBubbles(selection: $repeatDays, season: season)
            HStack(spacing: 8) {
                quickRepeat(L("Every day"), days: Set(Weekday.allCases))
                quickRepeat(L("Weekdays"), days: [.monday, .tuesday, .wednesday, .thursday, .friday])
                quickRepeat(L("Weekends"), days: [.saturday, .sunday])
            }
            Text(repeatDays.isEmpty
                 ? L("No days selected. Rings once, at the next time shown above.")
                 : L("Rings weekly on the selected days only."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .bubbleCard()
    }

    private func quickRepeat(_ title: String, days: Set<Weekday>) -> some View {
        let on = repeatDays == days
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                repeatDays = on ? [] : days
            }
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(on ? AnyShapeStyle(season.gradient) : AnyShapeStyle(Color.secondary.opacity(0.12))))
                .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    /// The exercise, how strict, how much.
    private var challengeCard: some View {
        VStack(spacing: 12) {
            cardTitle("🤸", L("Exercise"))
            NavigationLink {
                ExercisePickerView(exercise: $exercise, surprise: $surprise)
            } label: {
                HStack(spacing: 12) {
                    if surprise {
                        Text("🎲")
                            .font(.system(size: 26))
                            .frame(width: 50, height: 50)
                            .background(season.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        ExerciseBadge(exercise: exercise, size: 50)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(surprise ? L("Surprise me") : exercise.title)
                            .font(.body.weight(.bold))
                            .foregroundStyle(.primary)
                        Text(surprise ? L("A different exercise every morning.") : exercise.tagline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if surprise || exercise.hasAmount { HStack(spacing: 8) {
                ForEach(Difficulty.allCases) { level in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { difficulty = level }
                    } label: {
                        ChoicePill(title: level.title, selected: level == difficulty, season: season)
                    }
                    .buttonStyle(.plain)
                }
            } }
            if surprise {
                Text(L("Each exercise uses its usual amount."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if exercise == .hunt {
                huntRow
            } else {
                HStack {
                    Text(exercise.amountLabel)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button {
                        pushupCount = max(exercise.amountRange.lowerBound, pushupCount - exercise.amountStep)
                    } label: {
                        Image(systemName: "minus")
                            .font(.body.weight(.bold))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.secondary.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    Text(exercise.kind == .hold ? Exercise.clockText(Double(pushupCount)) : "\(pushupCount)")
                        .font(.title2.weight(.heavy))
                        .monospacedDigit()
                        .frame(minWidth: 58)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: pushupCount)
                    Button {
                        pushupCount = min(exercise.amountRange.upperBound, pushupCount + exercise.amountStep)
                    } label: {
                        Image(systemName: "plus")
                            .font(.body.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(season.gradient))
                    }
                    .buttonStyle(.plain)
                }
                Text(exercise.tierDetail(difficulty))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if exercise == .dance { songRow }
            }
        }
        .bubbleCard()
    }

    /// Dance mode: what to dance to.
    private var songRow: some View {
        NavigationLink {
            SongPickerView(selectedID: $song)
        } label: {
            linkRow(icon: "music.note", title: L("Dance music"), value: DanceTrack.title(of: song))
        }
        .buttonStyle(.plain)
    }

    /// The hunt: what the machine may land on. One list for all alarms.
    private var huntRow: some View {
        VStack(spacing: 10) {
            NavigationLink { HuntItemsView() } label: {
                linkRow(icon: "checklist", title: L("Items I own"),
                        value: "\(HuntStore.available().count)/\(HuntItem.allCases.count)")
            }
            .buttonStyle(.plain)
            Text(L("The machine picks one of them. One photo turns the alarm off."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func linkRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(season.accent)
                .frame(width: 24)
            Text(title).font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.secondary.opacity(0.10)))
        .contentShape(Rectangle())
    }

    /// Wake-up check: "Still up?" a few minutes after the alarm is beaten;
    /// no answer and it rings again.
    private var wakeCheckCard: some View {
        VStack(spacing: 12) {
            HStack {
                cardTitle("👀", L("Wake-up check"))
                Toggle("", isOn: Binding(
                    get: { wakeCheckMinutes > 0 },
                    set: { on in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            wakeCheckMinutes = on ? 5 : 0
                        }
                    }))
                .labelsHidden()
                .tint(season.accent)
            }
            if wakeCheckMinutes > 0 {
                HStack(spacing: 8) {
                    ForEach([1, 3, 5, 10], id: \.self) { mins in
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { wakeCheckMinutes = mins }
                        } label: {
                            ChoicePill(title: L("%d min", mins), selected: mins == wakeCheckMinutes, season: season)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text(wakeCheckMinutes > 0
                 ? L("Asks “Still up?” %d min after you finish. No tap in %d sec and it rings again.",
                     wakeCheckMinutes, Int(AlarmEngine.wakeCheckAnswerWindow))
                 : L("Checks you're still up after the alarm."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .bubbleCard()
    }

    private var soundCard: some View {
        let sound = AlarmSound.resolve(soundID)
        return VStack(spacing: 12) {
            cardTitle("🎵", L("Sound"))
            HStack(spacing: 12) {
                Button {
                    if previewing {
                        RingtonePlayer.shared.stopPreview()
                        previewing = false
                    } else {
                        RingtonePlayer.shared.preview(fileName: sound.fileName)
                        previewing = true
                    }
                } label: {
                    Image(systemName: previewing ? "stop.fill" : "play.fill")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(season.gradient))
                        .shadow(color: season.accent.opacity(0.35), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(previewing ? L("Stop preview") : L("Preview sound"))

                NavigationLink {
                    SoundPickerView(selectedID: $soundID)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sound.displayName)
                                .font(.body.weight(.bold))
                                .foregroundStyle(.primary)
                            Text("\(sound.category.emoji) \(sound.category.title)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if previewing { PlayingBars(color: season.accent) }
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded {
                    RingtonePlayer.shared.stopPreview()
                    previewing = false
                })
            }
            Text(L("Plays over the silent switch when the alarm rings."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .bubbleCard()
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if previewing, !RingtonePlayer.shared.isPreviewing { previewing = false }
            }
        }
    }

    private var labelCard: some View {
        VStack(spacing: 12) {
            cardTitle("🏷️", L("Label"))
            TextField(L("Wake up early"), text: $label)
                .textFieldStyle(.plain)
                .font(.body.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.secondary.opacity(0.10)))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(labelEmoji, id: \.self) { e in
                        Button {
                            // Replace a leading emoji, or prepend one.
                            var rest = label
                            if let first = rest.unicodeScalars.first, first.properties.isEmoji, first.value > 0x238C {
                                rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                            }
                            label = rest.isEmpty ? e : "\(e) \(rest)"
                        } label: {
                            Text(e)
                                .font(.title3)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(label.hasPrefix(e) ? AnyShapeStyle(season.gradient) : AnyShapeStyle(Color.secondary.opacity(0.12))))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
                .padding(.trailing, 24)
            }
            .softScrollEdges(.horizontal)
        }
        .bubbleCard()
    }

    // MARK: - Save

    /// Closing the editor keeps the edits: an EXISTING alarm that was
    /// changed is saved whether the user taps "Save changes", taps X, or
    /// swipes the sheet away. (A new alarm is only created by "Set alarm" —
    /// closing an Add screen adds nothing.) An alarm that wasn't touched is
    /// left exactly as it is, so opening and closing the editor never
    /// switches a turned-off alarm back on.
    private func saveEditsOnClose() {
        guard existing != nil, !didSave, snapshot != opened else { return }
        didSave = true
        RingtonePlayer.shared.stopPreview()
        store.update(draft())
    }

    private func save() {
        guard !didSave else { return }
        didSave = true
        RingtonePlayer.shared.stopPreview()
        let alarm = draft()

        if existing == nil {
            store.add(alarm)
            Analytics.logOnce(.firstAlarmSet, ["reps": alarm.amount, "exercise": alarm.exercise.rawValue])
        } else {
            store.update(alarm)
        }
        dismiss()
    }

    /// The alarm as the editor currently describes it (switched on).
    private func draft() -> Alarm {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: time)
        var alarm = existing ?? Alarm(hour: comps.hour ?? 7, minute: comps.minute ?? 0)
        alarm.hour = comps.hour ?? 7
        alarm.minute = comps.minute ?? 0
        alarm.repeatDays = repeatDays
        alarm.difficulty = difficulty
        alarm.exercise = exercise
        alarm.surprise = surprise
        alarm.wakeCheckMinutes = wakeCheckMinutes
        alarm.pushupCount = pushupCount
        alarm.song = song
        alarm.sound = soundID
        alarm.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        // A new alarm is on, and so is one whose time or days were just
        // changed (that is setting an alarm). But an alarm that was OFF
        // stays off when only its sound, label or exercise is edited —
        // off is off until the user says otherwise.
        if let existing {
            let rescheduled = existing.hour != alarm.hour || existing.minute != alarm.minute
                || existing.repeatDays != alarm.repeatDays
            alarm.isEnabled = existing.isEnabled || rescheduled
        } else {
            alarm.isEnabled = true
        }
        return alarm
    }
}

/// Choose the alarm's exercise: every move in the catalog, looping, grouped
/// by what it wakes up — plus "Surprise me". Tapping a row selects it and
/// goes back.
struct ExercisePickerView: View {
    @Binding var exercise: Exercise
    @Binding var surprise: Bool
    @Environment(\.dismiss) private var dismiss
    private let season = Season.current

    var body: some View {
        ZStack {
            SeasonalBackdrop(season: season, subtle: true)
            ScrollView {
                VStack(spacing: 16) {
                    Button {
                        surprise = true
                        dismiss()
                    } label: {
                        row(icon: AnyView(
                                Text("🎲").font(.system(size: 28))
                                    .frame(width: 56, height: 56)
                                    .background(season.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))),
                            title: L("Surprise me"),
                            subtitle: L("A different exercise every morning."),
                            selected: surprise)
                    }
                    .buttonStyle(.plain)

                    ForEach(Exercise.Group.allCases) { group in
                        VStack(spacing: 10) {
                            BubbleHeader(emoji: group.emoji, title: group.title)
                            ForEach(Exercise.allCases.filter { $0.group == group }) { item in
                                Button {
                                    exercise = item
                                    surprise = false
                                    dismiss()
                                } label: {
                                    row(icon: AnyView(ExerciseBadge(exercise: item, size: 56)),
                                        title: item.title, subtitle: item.tagline,
                                        selected: !surprise && item == exercise)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges(reaching: .bottom)
        }
        .navigationTitle(L("Exercise"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }

    private func row(icon: AnyView, title: String, subtitle: String, selected: Bool) -> some View {
        HStack(spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.bold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(season.accent)
            }
        }
        .bubbleCard(cornerRadius: 22, padding: 12)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(selected ? season.accent.opacity(0.6) : .clear, lineWidth: 2))
        .contentShape(RoundedRectangle(cornerRadius: 22))
    }
}

/// A row of tappable day bubbles for choosing repeat days.
struct WeekdayBubbles: View {
    @Binding var selection: Set<Weekday>
    var season: Season = .current

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Weekday.allCases) { day in
                let isOn = selection.contains(day)
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) {
                        if isOn { selection.remove(day) } else { selection.insert(day) }
                    }
                } label: {
                    Text(day.shortLabel)
                        .font(.caption.weight(.heavy))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(
                            Circle().fill(isOn ? AnyShapeStyle(season.gradient)
                                               : AnyShapeStyle(Color.secondary.opacity(0.12)))
                        )
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .scaleEffect(isOn ? 1.08 : 1)
                        .shadow(color: isOn ? season.accent.opacity(0.35) : .clear, radius: 6, y: 3)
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
