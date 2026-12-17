import MediaPlayer
import SwiftUI

struct AudioPaneActions: View {
    let editor: MetadataEditor
    @State private var files = false
    @State private var music = false

    var body: some View {
        HStack(spacing: 12) {
            Menu {
                Section("Tracks") {
                    Menu {
                        Button("Remove All Tracks", systemImage: "scissors", role: .destructive) {
                            editor.audioTracks.removeAll()
                        }
                        Button("Cancel", systemImage: "arrow.uturn.backward", role: .cancel) {}
                    } label: {
                        Label("Remove…", systemImage: "scissors")
                            .foregroundStyle(Theme.status.destructive)
                    }
                }
            } label: {
                icon("ellipsis", disabled: editor.audioTracks.isEmpty)
            }
            .disabled(editor.audioTracks.isEmpty)
            .accessibilityLabel("More")
            .accessibilityIdentifier("menu.metadata.audio.more")

            Menu {
                Button("Add Music", systemImage: "music.note") { music = true }
                Button("Add File", systemImage: "doc") { files = true }
            } label: {
                icon("plus")
            }
            .accessibilityLabel("Add")
            .accessibilityIdentifier("menu.metadata.audioLink")
        }
        .tint(Theme.panel.primaryText)
        .disabled(!editor.isSingle || Restrictions.preventsMetadataEditing)
        .fullScreenCover(isPresented: $files) {
            AudioFilesPicker(selected: editor.audioTracks, close: { files = false }, apply: { selection in
                editor.setAudioTracks(selection)
                files = false
            }, filesChanged: { renamed, removed in
                editor.audioFilesChanged(renamed, removed)
            })
            .panelOverlay()
        }
        .sheet(isPresented: $music) {
            AudioMusicPicker(close: { music = false }, apply: { selected in
                editor.setAudioTracks(editor.audioTracks + selected)
            })
        }
    }

    private func icon(_ symbol: String, disabled: Bool = false) -> some View {
        Image(systemName: symbol)
            .font(.system(size: symbol == "ellipsis" ? 19 : 22, weight: symbol == "ellipsis" ? .bold : .regular))
            .foregroundStyle(disabled ? Theme.panel.disabledLabel : Theme.panel.primaryText)
            .frame(width: 44, height: 44)
            .background(Theme.panel.ink.opacity(0.12), in: Circle())
    }
}

struct AudioPane: View {
    let editor: MetadataEditor

    var body: some View {
        List {
            ForEach(editor.audioTracks, id: \.self) { track in
                LinkedAudioRow(track: track)
                    .frame(height: 84)
                    .panelListRow(insetLeading: 16, highlight: Theme.panel.metadataBackground)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Remove", systemImage: "xmark", role: .destructive) {
                            editor.audioTracks.removeAll { $0 == track }
                        }
                        .tint(Theme.status.destructive)
                    }
            }
            .onDelete { editor.audioTracks.remove(atOffsets: $0) }
            .onMove { editor.audioTracks.move(fromOffsets: $0, toOffset: $1) }
        }
        .darkPanelList()
        .padding(.horizontal, 32)
        .environment(\.editMode, .constant(.active))
        .disabled(!editor.isSingle || Restrictions.preventsMetadataEditing)
    }
}

private struct LinkedAudioRow: View {
    let track: ScoreTrack
    @State private var title: String?
    @State private var metadata: AudioFileItem?

    var body: some View {
        HStack(spacing: 16) {
            TrackCover(track: track, side: 54, placeholder: Color(white: 0.97), fallback: metadata?.coverLabel)
                .clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 1) {
                Text(title ?? track.displayName)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.panel.primaryText)
                if let subtitle = metadata?.artistAndAlbum, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.panel.secondaryText)
                }
            }
            .lineLimit(1)
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 0)
        }
        .task(id: track) {
            title = nil
            metadata = nil
            if case .music(let id) = track {
                let item = try? ScoreTrack.musicItem(id: id)
                title = item?.title
            } else if let item = await track.metadata(), !Task.isCancelled {
                metadata = item
            }
        }
    }
}
