import Foundation

enum AlarmAccess: String {
    case undetermined = "Not requested"
    case authorized = "Authorized"
    case denied = "Denied"
    case unknown = "Unknown"
}

enum AlarmPhase: String {
    case disabled = "Disabled"
    case scheduled = "Scheduled"
    case ringing = "Ringing"
    case pending = "Math challenge pending"
    case completed = "Math challenge completed"
    case stopped = "Stopped"
    case error = "Error"
}

enum AlarmKind: String, CaseIterable, Codable {
    case regular = "Regular"
    case test = "Test"
}

struct AlarmTime: Equatable {
    var hour = 8
    var minute = 0
    var daily = true

    func next(after now: Date, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        calendar.nextDate(
            after: now, matching: DateComponents(hour: hour, minute: minute, second: 0),
            matchingPolicy: .nextTime, repeatedTimePolicy: .first
        )
    }

    // Use a day with a real occurrence of this time, including across DST gaps.
    var pickerDate: Date {
        get {
            let calendar = Calendar.autoupdatingCurrent
            return calendar.nextDate(
                after: calendar.startOfDay(for: .now).addingTimeInterval(-1),
                matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .strict
            ) ?? .now
        }
        set {
            hour = Calendar.autoupdatingCurrent.component(.hour, from: newValue)
            minute = Calendar.autoupdatingCurrent.component(.minute, from: newValue)
        }
    }
}

enum AlarmPlan: Equatable {
    case regular(AlarmTime)
    case test(Date)

    var kind: AlarmKind {
        switch self {
        case .regular: .regular
        case .test: .test
        }
    }

    func next(after now: Date) -> Date? {
        switch self {
        case .regular(let time): time.next(after: now)
        case .test(let date): date
        }
    }

    func matches(_ actual: AlarmPlan?) -> Bool {
        // The system may store fixed dates at a coarser precision.
        if case .test(let requested) = self, case .test(let saved) = actual {
            return abs(saved.timeIntervalSince(requested)) < 1
        }
        return actual == self
    }
}

struct AlarmRecord: Identifiable, Equatable {
    enum State: String { case scheduled, alerting, paused, countdown, unknown }
    let id: UUID
    let plan: AlarmPlan?
    var state: State
}

enum AlarmFailure: LocalizedError {
    case denied, unavailable, limit, missing, conflict, stillActive, notCancelled, expired
    case transient(String)

    var errorDescription: String? {
        switch self {
        case .denied: "Alarm access is off. Allow alarms for PengAlarm in system Settings."
        case .unavailable: "Alarm access is unavailable. Check permission and try again."
        case .limit: "The system alarm limit was reached. Remove an alarm and try again."
        case .missing: "AlarmKit did not confirm the schedule. Check the alarm before relying on it."
        case .conflict: "Another alarm is active. Stop it before changing the schedule."
        case .stillActive: "AlarmKit has not confirmed the stop. Try again or use the system Stop button."
        case .notCancelled: "AlarmKit still lists this alarm. Try cancelling again."
        case .expired: "The alarm time passed before scheduling finished. Please try again."
        case .transient(let reason): reason
        }
    }
}

@MainActor
protocol AlarmService: AnyObject {
    var access: AlarmAccess { get }
    func requestAccess() async throws -> AlarmAccess
    func snapshot() throws -> [AlarmRecord]
    func schedule(id: UUID, plan: AlarmPlan) async throws -> AlarmRecord
    func cancel(id: UUID) throws
    func stop(id: UUID) throws
}
