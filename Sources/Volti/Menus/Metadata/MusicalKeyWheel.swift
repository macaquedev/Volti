import SwiftUI

/// One native picker keeps the three columns under a single selection band.
struct MusicalKeyWheel: UIViewRepresentable {
    @Binding var selection: MusicalKey

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        picker.accessibilityIdentifier = "menu.metadata.key.wheel"
        for (column, row) in selection.rows.enumerated() {
            picker.selectRow(row, inComponent: column, animated: false)
        }
        return picker
    }

    func updateUIView(_ picker: UIPickerView, context: Context) {}

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        @Binding private var selection: MusicalKey

        init(selection: Binding<MusicalKey>) { self._selection = selection }

        func numberOfComponents(in pickerView: UIPickerView) -> Int { MusicalKey.columns.count }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            MusicalKey.columns[component].count
        }

        func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? {
            MusicalKey.columns[component][row]
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            selection.rows[component] = row
        }
    }
}
