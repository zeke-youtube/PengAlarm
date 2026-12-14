import SwiftUI
import UIKit

struct ContentView: View {
    let model: AlarmController

    var body: some View {
        TabView {
            Tab("Alarm", systemImage: "alarm.fill") { AlarmView(model: model) }
            Tab("Settings", systemImage: "gearshape.fill") { SettingsView(model: model) }
            if dev {
                Tab("Developer", systemImage: "hammer.fill") { DeveloperView(model: model) }
            }
        }
        .tint(.indigo)
        .fullScreenCover(isPresented: .constant(model.challenge != nil)) {
            ChallengeHost(model: model)
                .interactiveDismissDisabled()
        }
    }
}

private struct ChallengeHost: View {
    let model: AlarmController

    var body: some View {
        if let session = model.challenge {
            MathChallengeView(model: model, session: session)
                .id(session.id)
        }
    }
}

private struct LiveClock: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            VStack(spacing: 6) {
                Text(tick.date, format: .dateTime.hour().minute().second())
                    .font(.system(size: 100, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.22)
                    .accessibilityLabel(Text(tick.date, style: .time))
                Text(tick.date, format: .dateTime.weekday(.wide).month(.wide).day().year())
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical)
    }
}

private struct AlarmView: View {
    let model: AlarmController
    @State private var edit: AlarmTime?
    @Environment(\.timeZone) private var timeZone

    private var time: Binding<AlarmTime> {
        Binding(
            get: { edit ?? model.preferences.time },
            set: { newTime in
                if model.preferences.enabled {
                    edit = newTime
                } else {
                    model.setDisabledTime(newTime)
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                LiveClock()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                Section {
                    Toggle(
                        isOn: Binding(
                            get: { model.preferences.enabled },
                            set: { enabled in
                                model.save(time: time.wrappedValue, enabled: enabled)
                                edit = nil
                            }
                        )
                    ) {
                        Label(
                            model.preferences.enabled ? "Alarm on" : "Alarm off",
                            systemImage: model.preferences.enabled ? "alarm.fill" : "alarm"
                        )
                        .font(.headline)
                    }
                    DatePicker("Time", selection: time.pickerDate, displayedComponents: .hourAndMinute)
                    Toggle("Repeat daily", isOn: time.daily)
                    if let edit, edit != model.preferences.time {
                        Button("Save changes") {
                            model.save(time: edit, enabled: model.preferences.enabled)
                            self.edit = nil
                        }
                    }
                } footer: {
                    Text("Uses local time (\(timeZone.identifier)).")
                }
                .disabled(model.busy)

                Section {
                    if !model.ringing.isEmpty {
                        Label("Ringing", systemImage: "bell.and.waves.left.and.right.fill")
                        Button("Emergency Stop", role: .destructive) { model.emergencyStopRinging() }
                    }
                    if let next = model.nextAlarm(after: .now, includeTests: dev) {
                        LabeledContent("Next alarm") {
                            Text(next, format: .dateTime.weekday().month().day().hour().minute().second())
                        }
                    } else if !model.preferences.enabled {
                        Label("No upcoming alarm", systemImage: "bell.slash")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Difficulty", value: model.preferences.difficulty.rawValue)
                    LabeledContent("Questions", value: "\(model.preferences.count)")
                    if model.mathStatus != "Idle" {
                        LabeledContent("Challenge", value: model.mathStatus)
                    }
                }
                OperationStatus(model: model)
                if model.access != .authorized { PermissionSection(model: model) }
            }
            .navigationTitle("PengAlarm")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: model.preferences.enabled) { edit = nil }
        }
    }
}

struct OperationStatus: View {
    let model: AlarmController

    var body: some View {
        if model.busy {
            Section {
                ProgressView(model.retries == 0 ? "Contacting AlarmKit…" : "Retry \(model.retries) of 3…")
                Button("Cancel request", role: .cancel) { model.cancelRequest() }
            }
        }
        if let error = model.errorMessage {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }
}

private struct PermissionSection: View {
    @Environment(\.openURL) private var openURL
    let model: AlarmController

    var body: some View {
        Section("Alarm access") {
            LabeledContent("AlarmKit", value: model.access.rawValue)
            if model.access == .denied {
                Button("Open system Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else if model.access != .authorized {
                Button("Request permission") { model.requestPermission() }
                    .disabled(model.busy)
            }
        }
    }
}

private struct SettingsView: View {
    let model: AlarmController

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(
                        "Difficulty",
                        selection: Binding(
                            get: { model.preferences.difficulty },
                            set: { model.setMath(difficulty: $0, count: model.preferences.count) }
                        )
                    ) {
                        ForEach(MathDifficulty.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    Stepper(
                        "Questions: \(model.preferences.count)",
                        value: Binding(
                            get: { model.preferences.count },
                            set: { model.setMath(difficulty: model.preferences.difficulty, count: $0) }
                        ), in: MathChallenge.limits)
                } header: {
                    Text("Math challenge")
                } footer: {
                    Text(model.preferences.difficulty.detail)
                }
                PermissionSection(model: model)
                OperationStatus(model: model)
                Section("When the alarm rings") {
                    Text("Open PengAlarm or choose Solve Math. Answer all questions to finish in the app.")
                    Text(
                        "System Stop silences the alarm. A pending challenge stays in PengAlarm. Emergency Stop ends the challenge too."
                    )
                }
            }
            .navigationTitle("Settings")
        }
    }
}
