import AVFAudio
import SwiftUI

struct DeveloperView: View {
    let model: AlarmController
    @State private var confirmReset = false
    @State private var sound: AVAudioPlayer?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Trigger Now") { model.triggerTest() }
                        .disabled(model.busy || model.alarms.contains { $0.plan?.kind == .test })
                    Button("Stop Test Alarm", role: .destructive) { model.stopTest() }
                        .disabled(model.scheduling != .test && !model.alarms.contains { $0.plan?.kind == .test })
                    Button("Test Math") { model.practice() }
                    Button("Test Sound") { playTone() }
                } footer: {
                    Text(
                        "Trigger Now schedules an AlarmKit alert in five seconds. Test Sound plays a short media tone at the current volume."
                    )
                }
                OperationStatus(model: model)
                Section("Diagnostics") {
                    LabeledContent("Authorization", value: model.access.rawValue)
                    LabeledContent("Scheduled alarms", value: "\(model.alarms.filter { $0.state == .scheduled }.count)")
                    LabeledContent("App state", value: model.phase.rawValue)
                    LabeledContent("Math", value: model.mathStatus)
                    LabeledContent("Retries", value: "\(model.retries) / 3")
                    ForEach(AlarmKind.allCases, id: \.self) { kind in
                        if let id = model.preferences[kind] {
                            LabeledContent("Last \(kind.rawValue.lowercased()) ID", value: id.uuidString)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                    Button("Refresh Diagnostics") { model.refresh() }
                }
                Section("AlarmKit records") {
                    if model.alarms.isEmpty { Text("No records").foregroundStyle(.secondary) }
                    ForEach(model.alarms) { record in
                        VStack(alignment: .leading) {
                            LabeledContent(record.plan?.kind.rawValue ?? "Unknown", value: record.state.rawValue)
                            Text(record.id.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                            if record.state == .scheduled, let date = record.plan?.next(after: .now) {
                                Text(date, format: .dateTime.month().day().hour().minute().second())
                            }
                        }
                    }
                }
                Section("Recent transitions and errors") {
                    ForEach(Array(model.history.enumerated()), id: \.offset) { _, event in
                        Text(event).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                }
                Button("Reset Local Data", role: .destructive) { confirmReset = true }
                    .disabled(model.busy)
                    .confirmationDialog(
                        "Cancel PengAlarm alarms and reset preferences?", isPresented: $confirmReset,
                        titleVisibility: .visible
                    ) {
                        Button("Reset Local Data", role: .destructive) {
                            sound?.stop()
                            model.reset()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "This removes all PengAlarm schedules and saved math progress. System permission stays unchanged."
                        )
                    }
            }
            .navigationTitle("Developer")
        }
    }

    private func playTone() {
        do {
            sound?.stop()
            sound = try AVAudioPlayer(data: Self.tone)
            if sound?.play() != true { throw SoundError() }
        } catch { model.report(error) }
    }

    private struct SoundError: LocalizedError {
        var errorDescription: String? { "Could not play the test tone. Check the audio output and try again." }
    }

    // A half-second mono PCM preview, independent of AlarmKit and its volume.
    private static let tone: Data = {
        let rate = 22_050
        let frames = rate / 2
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(36 + frames * 2))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(rate))
        append(UInt32(rate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(Data("data".utf8))
        append(UInt32(frames * 2))
        for frame in 0..<frames {
            let wave = sin(2 * Double.pi * 660 * Double(frame) / Double(rate))
            let envelope = sin(Double.pi * Double(frame) / Double(frames))
            append(Int16(7_000 * wave * envelope))
        }
        return data
    }()
}
