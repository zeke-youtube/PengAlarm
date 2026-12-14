import Foundation
import Observation

@MainActor
@Observable
final class AlarmController {
    private let service: any AlarmService
    private let defaults: UserDefaults
    private let sleep: (Int) async throws -> Void

    private(set) var preferences: AlarmPreferences {
        didSet { if preferences != oldValue { preferences.save(to: defaults) } }
    }
    private(set) var alarms: [AlarmRecord] = []
    private(set) var access: AlarmAccess
    private(set) var phase: AlarmPhase = .disabled
    private(set) var errorMessage: String?
    private(set) var history: [String] = []
    private(set) var retries = 0
    private(set) var busy = false
    private(set) var scheduling: AlarmKind?
    private(set) var mathStatus = "Idle"
    private var queue: [MathChallenge] {
        didSet { MathChallenge.save(queue, to: defaults) }
    }

    @ObservationIgnored private(set) var operation: Task<Void, Never>?
    private var submittedID: UUID?
    private var observedSubmission = false

    var challenge: MathChallenge? { queue.first }
    var ringing: [AlarmRecord] { alarms.filter { $0.state == .alerting } }

    func nextAlarm(after now: Date, includeTests: Bool) -> Date? {
        alarms.compactMap { record -> Date? in
            guard record.state == .scheduled, let plan = record.plan,
                includeTests || plan.kind == .regular,
                let next = plan.next(after: now), next > now
            else { return nil }
            return next
        }.min()
    }

    init(
        service: any AlarmService, defaults: UserDefaults = .standard,
        sleep: @escaping (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.service = service
        self.defaults = defaults
        self.sleep = sleep
        preferences = AlarmPreferences(defaults: defaults)
        access = service.access
        queue = MathChallenge.restore(from: defaults)
        if !queue.isEmpty { updateMathStatus() }
    }

    func setMath(difficulty: MathDifficulty, count: Int) {
        preferences.difficulty = difficulty
        preferences.count = min(20, max(1, count))
    }

    private func log(_ text: String) {
        history.insert("\(Date.now.formatted(date: .omitted, time: .standard))  \(text)", at: 0)
        if history.count > 30 { history.removeLast() }
    }

    private func transition(_ next: AlarmPhase, id: UUID? = nil) {
        guard next != phase || id != nil else { return }
        phase = next
        log(next.rawValue + (id.map { " · \($0.uuidString)" } ?? ""))
    }

    func report(_ error: Error) {
        errorMessage = error.localizedDescription
        transition(.error)
        let detail = error as NSError
        log("\(detail.domain) (\(detail.code)) · \(error.localizedDescription)")
    }

    func refresh() {
        do {
            try synchronize()
            if access == .authorized { errorMessage = nil }
        } catch { report(error) }
    }

    func accessChanged() {
        if service.access == .denied { operation?.cancel() }
        refresh()
    }

    // The stream can be queued while the app is suspended. Keep observed alerts,
    // then use a current snapshot before deciding what is still scheduled.
    func receive(_ updates: [AlarmRecord]) {
        for record in updates {
            if record.id == submittedID { observedSubmission = true }
            if record.state == .alerting { alarmAction(id: record.id) }
        }
        do { try synchronize() } catch { report(error) }
    }

    private func synchronize() throws {
        access = service.access
        guard access == .authorized else {
            alarms = []
            preferences.enabled = false
            if access == .denied { throw AlarmFailure.denied }
            return
        }
        var current = try service.snapshot()
        // Relative alarms are PengAlarm's regular slot. Fixed alarms are tests.
        // Recover orphaned IDs from earlier versions and retire extra schedules.
        for kind in AlarmKind.allCases {
            let group = current.filter { $0.plan?.kind == kind }
            guard group.count > 1 else { continue }
            let keep =
                group.first { $0.state == .alerting }
                ?? group.first { $0.id == preferences[kind] } ?? group[0]
            for extra in group where extra.id != keep.id && extra.state == .scheduled {
                try service.cancel(id: extra.id)
                log("Removed duplicate \(kind.rawValue) · \(extra.id)")
            }
            current = try service.snapshot()
        }
        let previous = alarms
        alarms = current
        if current.contains(where: { $0.id == submittedID }) { observedSubmission = true }
        for kind in AlarmKind.allCases {
            if let item = current.first(where: { $0.plan?.kind == kind }) {
                preferences[kind] = item.id
                if case .regular(let time) = item.plan { preferences.time = time }
            }
        }
        preferences.enabled = current.contains { $0.plan?.kind == .regular }
        for record in current where !previous.contains(record) {
            log("AlarmKit \(record.state.rawValue) · \(record.id)")
            if record.state == .alerting {
                if previous.contains(where: { $0.id == record.id && $0.state == .scheduled }) {
                    enqueue(id: record.id)
                } else {
                    alarmAction(id: record.id)
                }
            }
        }
        for old in previous where !current.contains(where: { $0.id == old.id }) {
            transition(.stopped, id: old.id)
        }
        if !queue.isEmpty {
            updateMathStatus()
        } else if !ringing.isEmpty {
            transition(.ringing)
        } else if !current.isEmpty {
            transition(.scheduled)
        } else if phase != .stopped && phase != .completed {
            transition(.disabled)
        }
        if AlarmKind.allCases.contains(where: { kind in current.filter { $0.plan?.kind == kind }.count > 1 }) {
            throw AlarmFailure.conflict
        }
    }

    func requestPermission() {
        begin(kind: nil) { try await self.authorize() }
    }

    private func authorize() async throws {
        access = service.access
        if access == .undetermined { access = try await service.requestAccess() }
        guard access == .authorized else {
            throw access == .denied ? AlarmFailure.denied : AlarmFailure.unavailable
        }
        try Task.checkCancellation()
        try synchronize()
    }

    func setDisabledTime(_ time: AlarmTime) {
        guard !busy, !preferences.enabled else { return }
        preferences.time = time
    }

    func save(time: AlarmTime, enabled: Bool) {
        guard !busy else { return }
        guard enabled else {
            do {
                if service.access == .authorized {
                    try synchronize()
                    if let current = alarms.first(where: { $0.plan?.kind == .regular }) {
                        try cancelVerified(current.id)
                    }
                }
                preferences.time = time
                preferences.enabled = false
                if queue.isEmpty && alarms.isEmpty { transition(.disabled) }
                errorMessage = nil
            } catch { report(error) }
            return
        }
        begin(kind: .regular) {
            try await self.authorize()
            let plan = AlarmPlan.regular(time)
            if let old = self.alarms.first(where: { $0.plan?.kind == .regular }) {
                guard old.plan != plan else { return }
                guard old.state == .scheduled else { throw AlarmFailure.conflict }
                try self.cancelVerified(old.id)
            }
            self.preferences.time = time
            try await self.schedule(plan)
        }
    }

    func triggerTest() {
        begin(kind: .test) {
            try await self.authorize()
            guard !self.alarms.contains(where: { $0.plan?.kind == .test }) else { return }
            try await self.schedule(.test(Date.now.addingTimeInterval(5)))
        }
    }

    private func begin(kind: AlarmKind?, work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        scheduling = kind
        retries = 0
        errorMessage = nil
        operation = Task {
            defer {
                self.submittedID = nil
                self.observedSubmission = false
                self.scheduling = nil
                self.busy = false
                self.operation = nil
            }
            do {
                try Task.checkCancellation()
                try await work()
            } catch {
                if !Task.isCancelled { self.report(error) }
            }
            if Task.isCancelled { self.cleanUpCancelledRequest() }
        }
    }

    func cancelRequest() {
        operation?.cancel()
    }

    private func cleanUpCancelledRequest() {
        do {
            // A daemon may commit an alarm even if its caller was cancelled.
            if let id = submittedID, try service.snapshot().contains(where: { $0.id == id }) {
                try cancelVerified(id)
                queue.removeAll { $0.alarmID == id }
            }
            try synchronize()
            log("Request cancelled")
        } catch { report(error) }
    }

    private func schedule(_ plan: AlarmPlan) async throws {
        let id = UUID()
        preferences[plan.kind] = id
        submittedID = id
        let deadline = plan.next(after: .now)
        let delays = [1, 2, 4]

        while true {
            try Task.checkCancellation()
            try synchronize()
            if alarms.contains(where: { $0.id == id && plan.matches($0.plan) }) { return }
            guard access == .authorized else { throw AlarmFailure.unavailable }
            guard !observedSubmission else { throw AlarmFailure.missing }
            guard !alarms.contains(where: { $0.plan?.kind == plan.kind }) else { throw AlarmFailure.conflict }
            guard let deadline, deadline > .now else { throw AlarmFailure.expired }
            do {
                let accepted = try await service.schedule(id: id, plan: plan)
                guard accepted.id == id else { throw AlarmFailure.missing }
                observedSubmission = true
                if accepted.state == .alerting { enqueue(id: id) }
            } catch {
                try Task.checkCancellation()
                try synchronize()
                if alarms.contains(where: { $0.id == id && plan.matches($0.plan) }) { return }
                guard case AlarmFailure.transient = error, retries < delays.count,
                    !observedSubmission, access == .authorized
                else { throw error }
                let delay = delays[retries]
                guard Date.now.addingTimeInterval(Double(delay)) < deadline else { throw AlarmFailure.expired }
                retries += 1
                log("Retry \(retries) in \(delay)s · \(error.localizedDescription)")
                try await sleep(delay)
                continue
            }
            try Task.checkCancellation()
            try synchronize()
            // A successful call followed by a missing UUID could mean dismissal.
            // Never replay an acknowledged alarm.
            guard alarms.contains(where: { $0.id == id && plan.matches($0.plan) }) else {
                throw AlarmFailure.missing
            }
            return
        }
    }

    private func cancelVerified(_ id: UUID) throws {
        try service.cancel(id: id)
        try synchronize()
        guard !alarms.contains(where: { $0.id == id }) else { throw AlarmFailure.notCancelled }
    }

    private func stopIfRinging(_ id: UUID) throws {
        let before = try service.snapshot().first { $0.id == id }
        if before?.state == .alerting {
            do { try service.stop(id: id) } catch {
                // The system button can win the race with the last answer.
                if try service.snapshot().contains(where: { $0.id == id && $0.state == .alerting }) {
                    throw error
                }
            }
        }
        try synchronize()
        let after = alarms.first { $0.id == id }
        guard after?.state != .alerting else { throw AlarmFailure.stillActive }
        if before?.state == .alerting {
            if case .regular(let time) = before?.plan, time.daily {
                guard after?.state == .scheduled else { throw AlarmFailure.missing }
            } else if after != nil {
                throw AlarmFailure.stillActive
            }
        }
        log("Stop verified · \(id)")
    }

    func emergencyStopRinging() {
        if let session = challenge {
            finish(session: session.id, emergency: true)
            return
        }
        errorMessage = nil
        for record in ringing {
            do { try stopIfRinging(record.id) } catch { report(error) }
        }
        if errorMessage != nil { transition(.error) }
    }

    func stopTest() {
        if scheduling == .test {
            cancelRequest()
            return
        }
        do {
            try synchronize()
            guard let test = alarms.first(where: { $0.plan?.kind == .test }) else { return }
            if test.state == .alerting { try stopIfRinging(test.id) } else { try cancelVerified(test.id) }
            errorMessage = nil
        } catch { report(error) }
    }

    func practice() {
        guard queue.isEmpty else { return }
        queue = [MathChallenge(difficulty: preferences.difficulty, count: preferences.count)]
        updateMathStatus()
    }

    // Also called by the two system button intents if the app missed .alerting.
    func alarmAction(id: UUID) {
        guard id == preferences.regularID || id == preferences.testID else { return }
        if submittedID == id { observedSubmission = true }
        if let finished = defaults.dictionary(forKey: "finishedAlarms")?[id.uuidString] as? Date,
            Calendar.autoupdatingCurrent.isDateInToday(finished)
        {
            return
        }
        enqueue(id: id)
    }

    private func enqueue(id: UUID) {
        guard !queue.contains(where: { $0.alarmID == id }) else { return }
        transition(.ringing, id: id)
        queue.removeAll { $0.alarmID == nil }
        queue.append(MathChallenge(alarmID: id, difficulty: preferences.difficulty, count: preferences.count))
        updateMathStatus()
    }

    private func updateMathStatus() {
        guard let first = challenge else { return }
        mathStatus = first.complete ? "Solved · waiting for stop" : "\(first.solved) of \(first.total) solved"
        transition(first.complete ? .completed : .pending)
    }

    func submit(_ answer: String, session: UUID, index: Int) {
        guard let active = challenge, active.id == session, !active.complete,
            active.solved == index
        else { return }
        queue[0].submit(answer, at: index)
        updateMathStatus()
        if queue[0].complete { finish(session: session) }
    }

    func finish(session: UUID, emergency: Bool = false) {
        guard let active = challenge, active.id == session, emergency || active.complete else { return }
        var stopFailed = false
        if let id = active.alarmID {
            do {
                try stopIfRinging(id)
                errorMessage = nil
            } catch {
                report(error)
                // Keep a solved challenge available for retry. Emergency exit
                // must remain usable even if the daemon is unreachable.
                if !emergency { return }
                stopFailed = true
            }
            var finished = defaults.dictionary(forKey: "finishedAlarms") as? [String: Date] ?? [:]
            finished = finished.filter { Calendar.autoupdatingCurrent.isDateInToday($0.value) }
            finished[id.uuidString] = .now
            defaults.set(finished, forKey: "finishedAlarms")
        }
        queue.removeFirst()
        mathStatus = emergency ? "Emergency exit" : "Completed"
        if !stopFailed { transition(emergency ? .stopped : .completed, id: active.alarmID) }
        updateMathStatus()
    }

    func reset() {
        guard !busy else { return }
        do {
            for alarm in try service.snapshot() { try service.cancel(id: alarm.id) }
            alarms = try service.snapshot()
            guard alarms.isEmpty else { throw AlarmFailure.notCancelled }
            preferences = AlarmPreferences()
            preferences.save(to: defaults)
            defaults.removeObject(forKey: "finishedAlarms")
            queue = []
            history = []
            mathStatus = "Idle"
            errorMessage = nil
            retries = 0
            transition(.disabled)
            access = service.access
        } catch { report(error) }
    }
}
