import SwiftUI
import UniformTypeIdentifiers

/// File Sharing images are import sources. A stamp keeps independent artwork.
struct StampImageBrowser: View {
    let onAdd: ([Data]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var files = [DiskFile]()
    @State private var selection = OrderedSelection<DiskFile>()
    private enum Operation: Equatable {
        case open([DiskFile])
        case delete([DiskFile])
    }
    @State private var operation: Operation?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(title: "", topInset: 10, horizontalInset: 10, height: 64) {
                CircleIconButton(symbol: "xmark", label: "Close", iconSize: 22,
                                 fill: Theme.panel.headerControl) { dismiss() }
            } trailing: {
                actions
                PillTextButton(title: "Open", isEnabled: !selection.isEmpty) {
                    operation = .open(selection.order)
                }
            }
            SidebarTitle(title: "Images")
                .padding(.horizontal, 16)
                .frame(height: 53)
                .offset(y: -2.5)
            List(files, id: \.url) { file in
                row(file)
                    .panelListRow(highlight: Theme.panel.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !Restrictions.preventsDeleting {
                            DeleteSwipeButton { remove([file]) }
                        }
                    }
            }
            .darkPanelList()
        }
        .tint(Theme.panel.primaryText)
        .disabled(operation != nil)
        .onAppear { reload() }
        .task(id: operation) {
            guard let operation, !Task.isCancelled else { return }
            defer { self.operation = nil }
            switch operation {
            case .open(let chosen): await open(chosen)
            case .delete(let chosen): await trash(chosen)
            }
        }
        .alert("Image Error", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK") {}
        } message: { Text(failure ?? "") }
    }

    private var actions: some View {
        Menu {
            Section {
                Button("Select All", systemImage: "checkmark.circle") { selection = OrderedSelection(files) }
                    .disabled(selection.order.count == files.count)
                Button("Select None", systemImage: "circle") { selection = OrderedSelection() }
                    .disabled(selection.isEmpty)
            }
            if !selection.isEmpty, !Restrictions.preventsDeleting {
                Section {
                    let chosen = selection.order
                    PanelDeleteMenu { remove(chosen) }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 22))
                .frame(width: 44, height: 44)
                .background(Theme.panel.headerControl, in: Circle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel("More")
    }

    private func row(_ file: DiskFile) -> some View {
        let selected = selection.contains(file)
        return Button { selection.toggle(file) } label: {
            HStack(spacing: 6) {
                Thumbnail(file: file)
                    .frame(width: 44, height: 44)
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.panel.accent)
                }
            }
            .font(.system(size: 17))
            .foregroundStyle(Theme.panel.primaryText)
            .padding(.leading, 6)
            .padding(.trailing, 18.5)
            .frame(height: 52.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .alignmentGuide(.listRowSeparatorLeading) { _ in 56 }
        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 16 }
    }

    private struct Thumbnail: View {
        let file: DiskFile
        @State private var image: UIImage?

        var body: some View {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
                else { Image(systemName: "photo").foregroundStyle(Theme.panel.secondaryText) }
            }
            .accessibilityHidden(true)
            .task(id: file) {
                image = nil
                guard let source = try? await file.readImage() else { return }
                let preview = await source.byPreparingThumbnail(ofSize: CGSize(width: 88, height: 88))
                if !Task.isCancelled { image = preview }
            }
        }
    }

    private func open(_ chosen: [DiskFile]) async {
        do {
            var pngs: [Data] = []
            for file in chosen {
                let image = try await file.readImage()
                try Task.checkCancellation()
                guard let png = CustomStamps.normalizedPNG(image) else { throw CocoaError(.fileReadCorruptFile) }
                pngs.append(png)
            }
            guard !Task.isCancelled else { return }
            guard onAdd(pngs) else { throw CocoaError(.fileWriteUnknown) }
            dismiss()
        } catch {
            if !Task.isCancelled { reload(after: error) }
        }
    }

    private func remove(_ chosen: [DiskFile]) {
        guard operation == nil, !chosen.isEmpty else { return }
        operation = .delete(chosen)
    }

    private func trash(_ chosen: [DiskFile]) async {
        guard !Restrictions.preventsDeleting else { return }
        do {
            try await Task.detached(priority: .userInitiated) {
                // Check the entire selection before moving any source to the trash.
                for file in chosen { try file.validateImage(at: file.url) }
                for file in chosen { try file.trashReviewedImage() }
            }.value
            let removed = Set(chosen)
            files.removeAll { removed.contains($0) }
            selection.subtract(chosen)
        } catch { reload(after: error) }
    }

    private func reload(after error: Error? = nil) {
        selection = OrderedSelection()
        failure = error?.localizedDescription
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: .documentsDirectory,
                includingPropertiesForKeys: [], options: .skipsHiddenFiles)
            files = urls.compactMap { url -> DiskFile? in
                guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return nil }
                return try? DiskFile(url: url.absoluteURL)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            files = []
            failure = error.localizedDescription
        }
    }
}

private extension DiskFile {
    /// Files can replace a listed image while the browser or confirmation is open.
    /// Coordinate the check and operation together and reject changed input bytes.
    func withReviewedImage<T>(deleting: Bool = false, _ perform: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        var result: Result<T, Error>?
        func access(_ location: URL) {
            result = Result {
                try validateImage(at: location)
                let value = try perform(location)
                if !deleting { try validateImage(at: location) }
                return value
            }
        }
        if deleting {
            coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &error, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error, byAccessor: access)
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    func trashReviewedImage() throws {
        // trashItem coordinates its own write. Calling it inside the coordinated
        // deletion blocks both writers. Keep the reviewed file at a unique path
        // until the system has moved it to Recently Deleted.
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
            .appendingPathComponent("Volti Images " + UUID().uuidString, isDirectory: true)
        let staged = folder.appendingPathComponent(name)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { _ = rmdir(folder.path) }
        do {
            try withReviewedImage(deleting: true) {
                try manager.moveItem(at: $0, to: staged)
            }
            guard try DiskFile(url: staged).matchesAfterMove(self) else { throw CocoaError(.fileReadUnknown) }
            try manager.trashItem(at: staged, resultingItemURL: nil)
        } catch {
            // Restore only the reviewed file, without overwriting a new original.
            if let retained = try? DiskFile(url: staged), retained.matchesAfterMove(self) {
                try? manager.moveItem(at: staged, to: url)
            }
            if manager.fileExists(atPath: staged.path) {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey:
                        "Couldn’t finish deleting \(name). Check the folder “\(folder.lastPathComponent)” in Files."
                ])
            }
            throw error
        }
    }

    func readImage() async throws -> UIImage {
        try await Task.detached(priority: .userInitiated) {
            let data = try withReviewedImage { try Data(contentsOf: $0) }
            guard let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            return image
        }.value
    }

    func validateImage(at location: URL) throws {
        guard try DiskFile(url: location.absoluteURL) == self else {
            throw CocoaError(.fileReadUnknown, userInfo: [
                NSLocalizedDescriptionKey: "The image changed. Select it again."
            ])
        }
    }
}
