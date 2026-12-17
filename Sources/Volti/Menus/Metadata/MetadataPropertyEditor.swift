import SwiftUI

struct MetadataPropertyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MetadataPropertyDraft
    @State private var confirmDiscard = false
    @State private var addingSymbol = false
    @FocusState private var editingLabel: Bool

    init(field: MetadataField) {
        _draft = State(initialValue: MetadataPropertyDraft(field))
    }

    var body: some View {
        CenteredCard(width: 580, height: 640) {
            VStack(spacing: 0) {
                header
                if draft.field != .title { label }
                symbols
            }
            .background(Theme.panel.metadataBackground)
        }
        .ignoresSafeArea(.container)
        .background {
            Theme.panel.scrim.ignoresSafeArea().contentShape(Rectangle()).onTapGesture { close() }
        }
        .interactiveDismissDisabled(draft.isChanged)
    }

    private var header: some View {
        CardHeader(title: draft.field == .title ? "Title" : "Edit Property", topInset: 10, height: 64) {
            CircleIconButton(symbol: "xmark", label: "Close", fill: Theme.panel.selectedRow, action: close)
                .accessibilityIdentifier("metadata.property.cancel")
                .background {
                    PanelPrompt(isPresented: $confirmDiscard, title: "Are you sure?", action: "Discard Changes",
                                destructive: true, style: .actionSheet) { _ in dismiss() }
                }
        } trailing: {
            FilledCheckButton(label: "Save", isEnabled: draft.isChanged && !Restrictions.preventsMetadataEditing) {
                MetadataProperties.shared.save(draft)
                dismiss()
            }
            .accessibilityIdentifier("metadata.property.save")
        }
        .padding(.horizontal, -6)
    }

    private var label: some View {
        HStack(spacing: 4) {
            TextField(draft.original.defaultTitle, text: $draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .foregroundStyle(Theme.panel.primaryText)
                .autocorrectionDisabled()
                .focused($editingLabel)
                .onSubmit { editingLabel = false }
                .accessibilityIdentifier("metadata.property.label")
            if editingLabel {
                Button { draft.title = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.panel.primaryText)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 19)
        .padding(.trailing, 4)
        .frame(height: 44)
        .background(Theme.panel.selectedRow, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.panel.controlOutline))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var symbols: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 10) {
                    ForEach(draft.symbols, id: \.self) { symbol in
                        symbolButton(symbol)
                    }
                    Button {
                        editingLabel = false
                        addingSymbol = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 23))
                            .foregroundStyle(Theme.panel.secondaryText, Theme.panel.selectedRow)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add Symbol")
                    .accessibilityIdentifier("metadata.property.addSymbol")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background {
                AddPropertySymbolPrompt(isPresented: $addingSymbol) { name in
                    draft.select(name)
                    withAnimation { scroll.scrollTo(name) }
                }
            }
        }
    }

    private func symbolButton(_ name: String) -> some View {
        let selected = draft.symbol == name
        return Button {
            editingLabel = false
            draft.select(name)
        } label: {
            Image.metadataSymbol(name, pointSize: 24)
                .foregroundStyle(selected ? Color.white : Theme.panel.accent)
                .frame(width: 44, height: 44)
                .background(selected ? Theme.panel.accent : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("metadata.property.symbol.\(name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func close() {
        editingLabel = false
        if draft.isChanged { confirmDiscard = true } else { dismiss() }
    }
}

/// Use the very same resolved symbol for the inline preview and Add validation.
private struct AddPropertySymbolPrompt: View {
    @Binding var isPresented: Bool
    let add: (String) -> Void
    @State private var preview = UIImageView(frame: CGRect(x: 0, y: 0, width: 41, height: 24))

    var body: some View {
        PanelPrompt(isPresented: $isPresented, title: "Add Symbol",
                    message: "Enter the name of the symbol you'd like to use, exactly as it appears in Apple's SF Symbols app.",
                    initialValue: "", action: "Add", configureField: { field in
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
            preview.contentMode = .scaleAspectFit
            preview.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19)
            preview.tintColor = .label
            field.rightView = preview
            field.rightViewMode = .always
        }, isValid: { name in
            preview.image = name.isEmpty ? nil : UIImage(systemName: name)
            return preview.image != nil
        }, submit: add)
    }
}
