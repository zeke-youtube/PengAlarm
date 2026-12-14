import AlarmKit
import AppIntents
import Foundation
import SwiftUI

private struct PengMetadata: AlarmMetadata {}

@MainActor
final class AlarmKitService: AlarmService {
    static let controller = AlarmController(service: AlarmKitService())
    private static var alarmTask: Task<Void, Never>?
    private static var permissionTask: Task<Void, Never>?

    // One pair for the entire app, including multiple iPad windows.
    static func resumeMonitoring() {
        alarmTask?.cancel()
        permissionTask?.cancel()
        alarmTask = Task {
            guard !Task.isCancelled else { return }
            let updates = AlarmManager.shared.alarmUpdates
            controller.accessChanged()
            for await alarms in updates {
                guard !Task.isCancelled else { return }
                controller.receive(alarms.map { record($0) })
            }
        }
        permissionTask = Task {
            for await _ in AlarmManager.shared.authorizationUpdates {
                guard !Task.isCancelled else { return }
                controller.accessChanged()
            }
        }
    }

    var access: AlarmAccess { Self.permission(AlarmManager.shared.authorizationState) }

    private static func permission(_ state: AlarmManager.AuthorizationState) -> AlarmAccess {
        switch state {
        case .notDetermined: .undetermined
        case .denied: .denied
        case .authorized: .authorized
        @unknown default: .unknown
        }
    }

    func requestAccess() async throws -> AlarmAccess {
        Self.permission(try await AlarmManager.shared.requestAuthorization())
    }

    func snapshot() throws -> [AlarmRecord] {
        try AlarmManager.shared.alarms.map { Self.record($0) }
    }

    func stop(id: UUID) throws { try AlarmManager.shared.stop(id: id) }
    func cancel(id: UUID) throws { try AlarmManager.shared.cancel(id: id) }

    private static let weekdays: [Locale.Weekday] = [
        .monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday,
    ]

    private static func record(_ alarm: Alarm) -> AlarmRecord {
        let state: AlarmRecord.State =
            switch alarm.state {
            case .alerting: .alerting
            case .scheduled: .scheduled
            case .countdown: .countdown
            case .paused: .paused
            @unknown default: .unknown
            }
        var plan: AlarmPlan?
        switch alarm.schedule {
        case .fixed(let date): plan = .test(date)
        case .relative(let relative):
            let time = relative.time
            switch relative.repeats {
            case .never: plan = .regular(AlarmTime(hour: time.hour, minute: time.minute, daily: false))
            case .weekly(let days) where Set(days) == Set(weekdays):
                plan = .regular(AlarmTime(hour: time.hour, minute: time.minute, daily: true))
            default: break
            }
        default: break
        }
        return AlarmRecord(id: alarm.id, plan: plan, state: state)
    }

    func schedule(id: UUID, plan: AlarmPlan) async throws -> AlarmRecord {
        let schedule: Alarm.Schedule
        switch plan {
        case .regular(let time):
            schedule = .relative(
                .init(
                    time: .init(hour: time.hour, minute: time.minute),
                    repeats: time.daily ? .weekly(Self.weekdays) : .never
                ))
        case .test(let date):
            schedule = .fixed(date)
        }

        let solve = AlarmButton(text: "Solve Math", textColor: .white, systemImageName: "function")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(
                title: "PengAlarm", secondaryButton: solve, secondaryButtonBehavior: .custom)
        } else {
            alert = AlarmPresentation.Alert(
                title: "PengAlarm",
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                secondaryButton: solve, secondaryButtonBehavior: .custom
            )
        }
        let attributes = AlarmAttributes<PengMetadata>(
            presentation: AlarmPresentation(alert: alert), metadata: nil, tintColor: .orange
        )
        let configuration = AlarmManager.AlarmConfiguration<PengMetadata>.alarm(
            schedule: schedule, attributes: attributes,
            stopIntent: RememberAlarmIntent(id: id), secondaryIntent: SolveAlarmIntent(id: id)
        )
        do {
            let alarm = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
            return Self.record(alarm)
        } catch AlarmManager.AlarmError.maximumLimitReached {
            throw AlarmFailure.limit
        } catch {
            // Only retry recognized, temporary system failures. Never guess at
            // undocumented numeric AlarmKit error codes.
            if (error as? CocoaError)?.code == .xpcConnectionInterrupted {
                throw AlarmFailure.transient(error.localizedDescription)
            }
            if let posix = error as? POSIXError, [.EAGAIN, .EINTR, .ETIMEDOUT, .EBUSY].contains(posix.code) {
                throw AlarmFailure.transient(error.localizedDescription)
            }
            throw error
        }
    }
}

// The system owns dismissal. Neither intent starts or reschedules an alarm.
struct RememberAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Remember alarm challenge" }
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Alarm ID") var alarmID: String
    init() {}
    init(id: UUID) { alarmID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            await AlarmKitService.controller.alarmAction(id: id)
        }
        return .result()
    }
}

struct SolveAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Solve alarm math" }
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .foreground }

    @Parameter(title: "Alarm ID") var alarmID: String
    init() {}
    init(id: UUID) { alarmID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) {
            await AlarmKitService.controller.alarmAction(id: id)
        }
        return .result()
    }
}
