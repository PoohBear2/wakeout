import SwiftUI
import UniformTypeIdentifiers

/// The sound library: emoji shelf tabs across the top, bubbly rows below,
/// and a "+♪" bubble for importing your own music. Tapping a row plays it
/// AND makes it the alarm's sound — there is no confirm step; go back when
/// you've found the one.
///
/// Shelves follow the calendar (`Season.holidayShelves()`): in December
/// the Christmas and New Year shelves sit right after Trending; in October
/// it's Halloween.
struct SoundPickerView: View {
    @Binding var selectedID: String
    @Environment(\.dismiss) private var dismiss

    private let season = Season.current
    @State private var category: SoundCategory = .trending
    @State private var previewingID: String?
    @State private var showingImporter = false
    @State private var importError: String?
    /// A picked file is being checked and converted (off the main thread).
    @State private var importing = false
    /// Bumps when a custom sound is imported/deleted so the shelf reloads.
    @State private var customVersion = 0

    /// The sounds follow the calendar, not the look: Christmas shelves in
    /// December even on the Classic look (`season` only styles this screen).
    private let today = Season.forDate(Date())
    private var shelves: [SoundCategory] { SoundCategory.visible(holidays: Season.holidayShelves()) }

    private var rows: [AlarmSound] {
        _ = customVersion
        return AlarmSound.sounds(in: category, season: today, selectedID: selectedID)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            SeasonalBackdrop(season: season, subtle: true)

            VStack(spacing: 0) {
                shelfTabs
                    .padding(.top, 6)
                    .padding(.bottom, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        shelfHeader
                        if rows.isEmpty {
                            emptyShelf
                        } else {
                            ForEach(rows) { sound in
                                row(sound)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 150)
                    .readableColumn(Layout.narrowColumn)
                }
                .softScrollEdges(end: 40, tail: 70)
            }

            bottomBar

            if importing { importingCard }
        }
        .navigationTitle(L("Sound"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear {
            RingtonePlayer.shared.beginPreviewSession()
            // Open on the shelf the current sound lives on; a fresh alarm
            // (still on Classic) opens on Trending.
            let current = AlarmSound.resolve(selectedID)
            if current.id != AlarmSound.default.id, shelves.contains(current.category) {
                category = current.category
            }
        }
        .onDisappear {
            RingtonePlayer.shared.stopPreview()
            RingtonePlayer.shared.endPreviewSession()
            previewingID = nil
        }
        .task {
            // Clear the bouncing bars once a preview finishes on its own.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if previewingID != nil, !RingtonePlayer.shared.isPreviewing {
                    previewingID = nil
                }
            }
        }
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav, .aiff],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importPicked(url)
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert(L("Couldn't import that file"), isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button(L("OK"), role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    // MARK: - Pieces

    private var shelfTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shelves) { shelf in
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { category = shelf }
                        } label: {
                            EmojiChip(emoji: shelf.emoji, title: shelf.title,
                                      selected: shelf == category, season: season)
                        }
                        .buttonStyle(.plain)
                        .id(shelf)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .softScrollEdges(.horizontal, start: 36)
            .onChange(of: category) { _, shelf in
                withAnimation { proxy.scrollTo(shelf, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(category, anchor: .center) }
        }
    }

    private var shelfHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(category.emoji) \(category.title)")
                .font(.title2.weight(.heavy))
                .tracking(-0.3)
            if !category.blurb.isEmpty {
                Text(category.blurb)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
        .padding(.leading, 4)
    }

    private func row(_ sound: AlarmSound) -> some View {
        let selected = sound.id == selectedID
        let playing = previewingID == sound.id
        return Button {
            pick(sound)
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .strokeBorder(selected ? Color.clear : Color.secondary.opacity(0.35), lineWidth: 2)
                        .background(Circle().fill(selected ? AnyShapeStyle(season.gradient) : AnyShapeStyle(Color.clear)))
                        .frame(width: 26, height: 26)
                    if selected {
                        Circle().fill(.white).frame(width: 10, height: 10)
                    }
                }
                .scaleEffect(selected ? 1.08 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.5), value: selected)

                Text(sound.displayName)
                    .font(.body.weight(selected ? .bold : .medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if playing {
                    PlayingBars(color: season.accent)
                } else {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(selected ? season.accent : Color.secondary.opacity(0.5))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .bubbleCard(cornerRadius: 20, padding: 0)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(selected ? season.accent.opacity(0.55) : .clear, lineWidth: 1.5)
        )
        .contextMenu {
            if sound.isCustom {
                Button(role: .destructive) {
                    AlarmSound.deleteCustom(sound)
                    if selectedID == sound.id { selectedID = AlarmSound.default.id }
                    customVersion += 1
                } label: {
                    Label(L("Delete"), systemImage: "trash")
                }
            }
        }
    }

    private var emptyShelf: some View {
        VStack(spacing: 10) {
            Text(category == .myOwn ? "🎵" : "🫥")
                .font(.system(size: 44))
            Text(category == .myOwn ? L("No songs yet") : L("Nothing here yet"))
                .font(.headline)
            if category == .myOwn {
                Text(L("Tap the music button to import a song from Files."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button { showingImporter = true } label: {
                    Label(L("Import a song"), systemImage: "plus")
                }
                .buttonStyle(BubbleButtonStyle(season: season, compact: true))
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .bubbleCard()
    }

    /// Bottom of the screen: the import bubble.
    private var bottomBar: some View {
        Button { showingImporter = true } label: {
            Image(systemName: "music.note")
                .font(.title3.weight(.bold))
                .foregroundStyle(season.accent)
                .frame(width: 52, height: 52)
                .background(Circle().fill(.white))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "plus.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.white, season.accent)
                        .offset(x: 2, y: -2)
                }
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
        .accessibilityLabel(L("Import a song"))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    /// Shown while a picked song is being checked and made alarm-ready.
    private var importingCard: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(L("Importing…")).font(.headline)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    // MARK: - Actions

    /// Bring a picked file in. The importer decodes the whole song, checks
    /// it can actually ring and evens out its loudness — seconds of work for
    /// a long track, so it runs off the main thread behind a spinner. A file
    /// that can't ring is refused HERE, with the reason, instead of becoming
    /// an alarm nobody hears.
    private func importPicked(_ url: URL) {
        guard !importing else { return }
        RingtonePlayer.shared.stopPreview()
        previewingID = nil
        withAnimation { importing = true }
        Task.detached(priority: .userInitiated) {
            let result = Result { try AlarmSound.importCustom(from: url) }
            await MainActor.run {
                withAnimation { importing = false }
                switch result {
                case .success(let sound):
                    customVersion += 1
                    category = .myOwn
                    pick(sound)
                case .failure(let error):
                    importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    /// Tapping a sound makes it THE sound, and plays it. Tapping the one
    /// that's playing stops it.
    private func pick(_ sound: AlarmSound) {
        if previewingID == sound.id {
            selectedID = sound.id
            RingtonePlayer.shared.stopPreview()
            previewingID = nil
        } else if RingtonePlayer.shared.preview(fileName: sound.fileName) {
            selectedID = sound.id
            previewingID = sound.id
        } else {
            // It will not play here, so it would not ring either: say so
            // rather than set an alarm to a sound nobody will hear.
            previewingID = nil
            importError = L("That sound couldn't be played. Try importing it again.")
        }
    }
}

#Preview {
    NavigationStack {
        SoundPickerView(selectedID: .constant("jingle_bells"))
            .environmentObject(StoreManager.shared)
    }
}
