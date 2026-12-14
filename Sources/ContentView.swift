import AlarmKit
import Foundation
import SwiftUI

private struct EmptyAlarmMetadata: AlarmMetadata { }

@MainActor
final class AlarmViewModel: ObservableObject {
    @Published private(set) var authorizationStatus = "Checking…"
    @Published private(set) var diagnostics = "Ready"
    @Published private(set) var scheduledAlarmCount = 0

    private let manager = AlarmManager.shared
    private let regularAlarmKey = "regularAlarmID"
    private var testAlarmID: UUID?

    init() {
        refreshDiagnostics()
        Task { await refreshAuthorization() }
    }

    func refreshAuthorization() async {
        authorizationStatus = String(describing: manager.authorizationState)
    }

    func requestAuthorization() {
        Task {
            do {
                let state = try await manager.requestAuthorization()
                authorizationStatus = String(describing: state)
                diagnostics = "AlarmKit authorization updated"
            } catch {
                diagnostics = "Authorization failed: \(error.localizedDescription)"
                await refreshAuthorization()
            }
        }
    }

    func triggerNow() {
        Task {
            do {
                let id = UUID()
                let alarm = try await manager.schedule(id: id, configuration: makeConfiguration(schedule: .fixed(Date().addingTimeInterval(5))))
                testAlarmID = alarm.id
                diagnostics = "Test alarm scheduled for 5 seconds from now"
                refreshDiagnostics()
            } catch { diagnostics = "Test alarm failed: \(error.localizedDescription)" }
        }
    }

    func stopTestAlarm() {
        guard let id = testAlarmID else { diagnostics = "No test alarm is currently tracked"; return }
        do {
            try manager.cancel(id: id)
            testAlarmID = nil
            diagnostics = "Test alarm cancelled"
            refreshDiagnostics()
        } catch { diagnostics = "Stop failed: \(error.localizedDescription)" }
    }

    func emergencyStop() {
        if let id = testAlarmID { try? manager.cancel(id: id) }
        if let id = UUID(uuidString: UserDefaults.standard.string(forKey: regularAlarmKey) ?? "") {
            try? manager.cancel(id: id)
        }
        testAlarmID = nil
        diagnostics = "Emergency stop requested"
        refreshDiagnostics()
    }

    func saveRegularAlarm(time: Date, enabled: Bool, repeatsDaily: Bool) {
        Task {
            let storedID = UUID(uuidString: UserDefaults.standard.string(forKey: regularAlarmKey) ?? "")
            let id = storedID ?? UUID()
            if let storedID { try? manager.cancel(id: storedID) }
            guard enabled else {
                UserDefaults.standard.removeObject(forKey: regularAlarmKey)
                diagnostics = "Regular alarm disabled"
                refreshDiagnostics()
                return
            }
            let components = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: time)
            let alarmTime = Alarm.Schedule.Relative.Time(hour: components.hour ?? 8, minute: components.minute ?? 0)
            let recurrence: Alarm.Schedule.Relative.Recurrence = repeatsDaily
                ? .weekly([.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday])
                : .never
            let schedule = Alarm.Schedule.relative(.init(time: alarmTime, repeats: recurrence))
            do {
                _ = try await manager.schedule(id: id, configuration: makeConfiguration(schedule: schedule))
                UserDefaults.standard.set(id.uuidString, forKey: regularAlarmKey)
                diagnostics = repeatsDaily ? "Daily alarm saved" : "One-time alarm saved"
                refreshDiagnostics()
            } catch { diagnostics = "Regular alarm failed: \(error.localizedDescription)" }
        }
    }

    func refreshDiagnostics() {
        scheduledAlarmCount = (try? manager.alarms.count) ?? 0
        authorizationStatus = String(describing: manager.authorizationState)
    }

    private func makeConfiguration(schedule: Alarm.Schedule) -> AlarmManager.AlarmConfiguration<EmptyAlarmMetadata> {
        let stopButton = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
        let alert = AlarmPresentation.Alert(title: "PengAlarm", stopButton: stopButton)
        let attributes = AlarmAttributes<EmptyAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: .orange)
        return AlarmManager.AlarmConfiguration(countdownDuration: nil, schedule: schedule, attributes: attributes, sound: .default)
    }
}

struct ContentView: View {
    @StateObject private var alarmModel = AlarmViewModel()
    @StateObject private var mathModel = MathChallengeModel()
    @AppStorage("alarmTime") private var alarmTime = Date(timeIntervalSince1970: 8 * 60 * 60)
    @AppStorage("alarmEnabled") private var alarmEnabled = false
    @AppStorage("alarmRepeatsDaily") private var repeatsDaily = true

    var body: some View {
        TabView {
            HomeView(alarmModel: alarmModel).tabItem { Label("Alarm", systemImage: "alarm.fill") }
            SettingsView(alarmModel: alarmModel, alarmTime: $alarmTime, alarmEnabled: $alarmEnabled, repeatsDaily: $repeatsDaily)
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
            if dev { DeveloperView(alarmModel: alarmModel, mathModel: mathModel).tabItem { Label("Developer", systemImage: "hammer.fill") } }
        }
        .tint(.orange)
        .sheet(isPresented: $mathModel.isPresented) {
            MathChallengeView(model: mathModel, emergencyStop: alarmModel.emergencyStop)
        }
    }
}

private struct HomeView: View {
    @ObservedObject var alarmModel: AlarmViewModel
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 8) {
                        Text(context.date, format: .dateTime.hour().minute().second())
                            .font(.system(size: 64, weight: .medium, design: .rounded)).monospacedDigit().minimumScaleFactor(0.55)
                        Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day().year())
                            .font(.headline).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 32)
                VStack(spacing: 12) {
                    Button { alarmModel.triggerNow() } label: { Label("Trigger Now · 5 seconds", systemImage: "bolt.fill").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                    Button(role: .destructive) { alarmModel.stopTestAlarm() } label: { Label("Stop Alarm", systemImage: "stop.fill").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                }.padding(.horizontal)
                Spacer()
            }.navigationTitle("PengAlarm")
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var alarmModel: AlarmViewModel
    @Binding var alarmTime: Date
    @Binding var alarmEnabled: Bool
    @Binding var repeatsDaily: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section("Regular alarm") {
                    Toggle("Enabled", isOn: $alarmEnabled)
                    DatePicker("Time", selection: $alarmTime, displayedComponents: .hourAndMinute)
                    Toggle("Repeat daily", isOn: $repeatsDaily)
                    Button("Save alarm") { alarmModel.saveRegularAlarm(time: alarmTime, enabled: alarmEnabled, repeatsDaily: repeatsDaily) }
                }
                Section("Authorization") {
                    LabeledContent("AlarmKit", value: alarmModel.authorizationStatus)
                    Button("Request permission") { alarmModel.requestAuthorization() }
                }
                Section("Diagnostics") {
                    LabeledContent("Scheduled alarms", value: "\(alarmModel.scheduledAlarmCount)")
                    Text(alarmModel.diagnostics).font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Settings")
        }
    }
}

private struct DeveloperView: View {
    @ObservedObject var alarmModel: AlarmViewModel
    @ObservedObject var mathModel: MathChallengeModel
    @AppStorage("mathDifficulty") private var difficultyRawValue = MathDifficulty.easy.rawValue
    @AppStorage("mathQuestionCount") private var questionCount = 5
    var body: some View {
        NavigationStack {
            List {
                Section("Developer diagnostics") {
                    LabeledContent("Authorization", value: alarmModel.authorizationStatus)
                    LabeledContent("Alarm count", value: "\(alarmModel.scheduledAlarmCount)")
                    Text(alarmModel.diagnostics).font(.footnote).foregroundStyle(.secondary)
                }
                Section("Math challenge") {
                    Picker("Difficulty", selection: $difficultyRawValue) {
                        ForEach(MathDifficulty.allCases) { difficulty in
                            Text(difficulty.rawValue).tag(difficulty.rawValue)
                        }
                    }
                    Stepper("Questions: \(questionCount)", value: $questionCount, in: 1...20)
                    Text(MathDifficulty(rawValue: difficultyRawValue)?.detail ?? "")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Test Math") {
                        let difficulty = MathDifficulty(rawValue: difficultyRawValue) ?? .easy
                        mathModel.start(difficulty: difficulty, questionCount: questionCount)
                    }
                }
                Button("Refresh diagnostics") { alarmModel.refreshDiagnostics() }
            }.navigationTitle("Developer")
        }
    }
}

private struct MathChallengeView: View {
    @ObservedObject var model: MathChallengeModel
    let emergencyStop: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                ProgressView(value: Double(model.questionNumber), total: Double(model.questionCount))
                Text(model.progressText).font(.subheadline).foregroundStyle(.secondary)
                Text(model.question.text)
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .multilineTextAlignment(.center)
                    .padding(.top, 20)
                TextField("Answer", text: $model.answerText)
                    .keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
                    .font(.title2)
                    .multilineTextAlignment(.center)
                    .submitLabel(.done)
                    .onSubmit { model.submit() }
                    .accessibilityHint(model.needsNegativeInput ? "A negative answer may be required" : "Enter a whole number")
                if !model.incorrectFeedback.isEmpty {
                    Label(model.incorrectFeedback, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                        .accessibilityAddTraits(.isStaticText)
                }
                Button("Check answer") { model.submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.answerText.isEmpty)
                Spacer()
            }
            .padding()
            .navigationTitle("Math Challenge")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Emergency Stop", role: .destructive) {
                        emergencyStop()
                        model.emergencyStop()
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }
}

#Preview { ContentView() }
