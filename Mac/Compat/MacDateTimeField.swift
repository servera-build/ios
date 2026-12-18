import AppKit
import SwiftUI

/// A date and time field down to the second, held to a range. SwiftUI's `DatePicker` stops at minutes on macOS.
struct MacDateTimeField: NSViewRepresentable {
    @Binding var selection: Date
    let range: ClosedRange<Date>
    /// Without its own bezel and stepper, inside a field drawn around it.
    var plain = false

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        picker.datePickerMode = .single
        picker.isBezeled = !plain
        if plain {
            picker.datePickerStyle = .textField
            picker.isBordered = false
            picker.drawsBackground = false
            picker.font = .systemFont(ofSize: 13)
        }
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        picker.setAccessibilityLabel("Point in time")
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.parent = self
        picker.minDate = range.lowerBound
        picker.maxDate = range.upperBound
        if picker.dateValue != selection { picker.dateValue = selection }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: MacDateTimeField
        init(parent: MacDateTimeField) { self.parent = parent }

        @MainActor @objc func changed(_ sender: NSDatePicker) {
            parent.selection = sender.dateValue
        }
    }
}
