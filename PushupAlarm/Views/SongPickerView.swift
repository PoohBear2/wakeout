import SwiftUI
import UniformTypeIdentifiers

/// What to dance to: our own four tracks, a different one each time, or any
/// song the user has imported. Tapping a row plays it and chooses it.
struct SongPickerView: View {
    @Binding var selectedID: String

    private let season = Season.current
    @State private var playingID: String?
    @State private var showingImporter = false
    @State private var importing = false
    @State private var importError: String?
    /// Bumps after an import so the list reloads.
    @State private var version = 0

    private var own: [DanceTrack] {
        _ = version
        return AlarmSound.custom.map(DanceTrack.imported)
    }

    var body: some View {
        ZStack {
            SeasonalBackdrop(season: season, subtle: true)
            ScrollView {
                VStack(spacing: 10) {
                    row(id: DanceTrack.mixID, title: L("Mix it up"), subtitle: L("A different track each time."),
                        icon: "shuffle") {
                        stop()
                        selectedID = DanceTrack.mixID
                    }
                    ForEach(DanceTrack.all) { track in
                        row(id: track.id, title: track.title, subtitle: nil, icon: nil) { pick(track) }
                    }
                    BubbleHeader(emoji: "🎧", title: L("My songs"))
                        .padding(.top, 10)
                    ForEach(own) { track in
                        row(id: track.id, title: track.title, subtitle: nil, icon: nil) { pick(track) }
                    }
                    Button { showingImporter = true } label: {
                        Label(L("Import a song"), systemImage: "plus")
                    }
                    .buttonStyle(BubbleButtonStyle(season: season, compact: true))
                    .padding(.top, 4)
                    Text(L("Any song file you have in Files works. It stays on your phone."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .readableColumn(Layout.narrowColumn)
            }
            .softScrollEdges(reaching: .bottom)
            if importing {
                Color.black.opacity(0.25).ignoresSafeArea()
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(L("Importing…")).font(.headline)
                }
                .padding(28)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
        }
        .navigationTitle(L("Dance music"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { RingtonePlayer.shared.beginPreviewSession() }
        .onDisappear {
            stop()
            RingtonePlayer.shared.endPreviewSession()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                if playingID != nil, !RingtonePlayer.shared.isPreviewing { playingID = nil }
            }
        }
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav, .aiff],
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { bringIn(url) }
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .alert(L("Couldn't import that file"), isPresented: Binding(
            get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button(L("OK"), role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private func row(id: String, title: String, subtitle: String?, icon: String?, action: @escaping () -> Void) -> some View {
        let selected = id == selectedID
        return Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(selected ? AnyShapeStyle(season.accent) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(selected ? .bold : .medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if playingID == id, !id.isEmpty {
                    PlayingBars(color: season.accent)
                } else {
                    Image(systemName: icon ?? "play.circle.fill")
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
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(selected ? season.accent.opacity(0.55) : .clear, lineWidth: 1.5))
    }

    private func pick(_ track: DanceTrack) {
        if playingID == track.id {
            stop()
            selectedID = track.id
        } else if RingtonePlayer.shared.preview(fileName: track.fileName) {
            selectedID = track.id
            playingID = track.id
        } else {
            playingID = nil
            importError = L("That sound couldn't be played. Try importing it again.")
        }
    }

    private func stop() {
        RingtonePlayer.shared.stopPreview()
        playingID = nil
    }

    /// Checked, converted and evened out off the main thread, exactly as in
    /// the sound picker.
    private func bringIn(_ url: URL) {
        guard !importing else { return }
        stop()
        withAnimation { importing = true }
        Task.detached(priority: .userInitiated) {
            let result = Result { try AlarmSound.importCustom(from: url) }
            await MainActor.run {
                withAnimation { importing = false }
                version += 1
                switch result {
                case .success(let sound): pick(.imported(sound))
                case .failure(let error):
                    importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }
}

#Preview {
    NavigationStack { SongPickerView(selectedID: .constant("")) }
}
