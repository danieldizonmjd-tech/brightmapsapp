import SwiftUI

struct SaveRouteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var departureTime = Date()
    @State private var notifyMinutes = 20

    let destinationName: String
    let onSave: (String, Date, Int) -> Void

    init(destinationName: String, onSave: @escaping (String, Date, Int) -> Void) {
        self.destinationName = destinationName
        self.onSave = onSave
        _name = State(initialValue: destinationName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Route") {
                    TextField("Name", text: $name)
                    DatePicker("Usual departure", selection: $departureTime, displayedComponents: .hourAndMinute)
                    Stepper("Notify me before leaving", value: $notifyMinutes, in: 10...60, step: 5)
                }
            }
            .navigationTitle("Save Route")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(name, departureTime, notifyMinutes)
                        dismiss()
                    }
                }
            }
        }
    }
}

#Preview {
    SaveRouteSheet(destinationName: "Grant Park") { _, _, _ in }
}
