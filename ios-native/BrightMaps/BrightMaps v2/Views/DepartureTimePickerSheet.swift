import SwiftUI

// MARK: - DepartureTimePickerSheet
/// Modal sheet for selecting departure time. Changes the shade routing result
/// since shadow geometry is solar-position dependent.
struct DepartureTimePickerSheet: View {
    @Binding var selectedDate: Date
    let onConfirm: (Date) -> Void
    let onCancel: () -> Void

    private var minDate: Date { Date() }
    private var maxDate: Date { Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date() }

    var body: some View {
        VStack(spacing: 0) {
            // Handle
            Capsule()
                .fill(Color.secondary.opacity(0.3))
                .frame(width: 36, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 16)

            // Header
            HStack {
                Button("Cancel") { onCancel() }
                    .font(.brightBody)
                    .foregroundStyle(Color.labelSecondary)

                Spacer()

                VStack(spacing: 2) {
                    Text("Departure Time")
                        .font(.brightHeadline)
                    Text("Shade changes throughout the day")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelTertiary)
                }

                Spacer()

                Button("Done") { onConfirm(selectedDate) }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            Divider()

            // Date picker
            DatePicker(
                "",
                selection: $selectedDate,
                in: minDate...maxDate,
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding(.horizontal, 8)

            // Context note
            HStack(spacing: 6) {
                Image(systemName: "sun.horizon.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(hex: "F59E0B"))
                Text("Routes at \(timeLabel) will show shade based on actual sun position")
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .background(Color(UIColor.systemBackground))
    }

    private var timeLabel: String {
        let f = DateFormatter()
        f.timeStyle = .short
        return f.string(from: selectedDate)
    }
}
