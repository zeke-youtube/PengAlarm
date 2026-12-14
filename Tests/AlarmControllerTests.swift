import Foundation
import XCTest

@testable import PengAlarm

@MainActor
private final class FakeAlarmService: AlarmService {
    var access = AlarmAccess.authorized
    var permissionResult = AlarmAccess.authorized
    var records: [AlarmRecord] = []
    var attempts: [UUID] = []
    var cancelled: [UUID] = []
    var stopped: [UUID] = []
    var delays: [Int] = []
    var failures: [AlarmFailure] = []
    var commitBeforeError = false
    var loseSchedule = false
    var ignoreStop = false
    var ignoreCancel = false
    var snapshotFails = false
    var onDelay: (() -> Void)?
    var onSchedule: (() -> Void)?

    func requestAccess() async throws -> AlarmAccess {
        access = permissionResult
        return access
    }

    func snapshot() throws -> [AlarmRecord] {
        if snapshotFails { throw AlarmFailure.unavailable }
        return records
    }

    func schedule(id: UUID, plan: AlarmPlan) async throws -> AlarmRecord {
        attempts.append(id)
        let record = AlarmRecord(id: id, plan: plan, state: .scheduled)
        if !loseSchedule && (failures.isEmpty || commitBeforeError) { records.append(record) }
        onSchedule?()
        if !failures.isEmpty { throw failures.removeFirst() }
        return record
    }

    func cancel(id: UUID) {
        cancelled.append(id)
        if !ignoreCancel { records.removeAll { $0.id == id } }
    }

    func stop(id: UUID) {
        stopped.append(id)
        guard !ignoreStop, let index = records.firstIndex(where: { $0.id == id }) else { return }
        if case .regular(let time) = records[index].plan, time.daily {
            records[index].state = .scheduled
        } else {
            records.remove(at: index)
        }
    }
}

@MainActor
private final class Fixture {
    private let suite = "PengAlarmTests.\(UUID())"
    let service = FakeAlarmService()
    lazy var defaults = UserDefaults(suiteName: suite)!
    lazy var model = makeModel()

    func makeModel() -> AlarmController {
        AlarmController(service: service, defaults: defaults) { [service] delay in
            service.delays.append(delay)
            service.onDelay?()
        }
    }

    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    @discardableResult
    func ring(_ plan: AlarmPlan = .regular(AlarmTime())) -> UUID {
        let id = UUID()
        service.records.append(AlarmRecord(id: id, plan: plan, state: .alerting))
        model.receive(service.records)
        return id
    }
}

final class AlarmControllerTests: XCTestCase {
    @MainActor
    func testOneTimeAndDailyReplaceDisableAndOverlap() async throws {
        let f = Fixture()
        let once = AlarmTime(hour: 6, minute: 25, daily: false)
        f.model.save(time: once, enabled: true)
        f.model.triggerTest()
        f.model.save(time: AlarmTime(), enabled: true)
        await f.model.operation?.value
        XCTAssertEqual(f.service.records.map(\.plan), [.regular(once)])
        XCTAssertEqual(f.model.phase, .scheduled)
        let first = try XCTUnwrap(f.model.preferences.regularID)
        f.model.save(time: once, enabled: true)
        await f.model.operation?.value
        XCTAssertEqual(f.service.attempts, [first])
        f.model.save(time: AlarmTime(), enabled: true)
        await f.model.operation?.value
        XCTAssertEqual(f.service.cancelled, [first])
        XCTAssertEqual(f.service.records.map(\.plan), [.regular(AlarmTime())])
        f.model.save(time: once, enabled: false)
        XCTAssertFalse(f.model.preferences.enabled)
        XCTAssertTrue(f.service.records.isEmpty)
        XCTAssertEqual(f.model.phase, .disabled)
    }

    @MainActor
    func testTriggerNowAndStopTestLeaveRegularUntouched() async throws {
        let f = Fixture()
        f.model.save(time: AlarmTime(), enabled: true)
        await f.model.operation?.value
        let start = Date.now
        f.model.triggerTest()
        f.model.triggerTest()
        await f.model.operation?.value
        f.model.triggerTest()
        await f.model.operation?.value
        XCTAssertEqual(f.service.attempts.count, 2)
        guard case .test(let date) = f.service.records.last?.plan else { return XCTFail("Missing test") }
        XCTAssertGreaterThanOrEqual(date.timeIntervalSince(start), 5)
        XCTAssertLessThanOrEqual(date.timeIntervalSinceNow, 5)
        let relaunched = f.makeModel()
        relaunched.refresh()
        XCTAssertEqual(relaunched.preferences.testID, f.model.preferences.testID)
        relaunched.stopTest()
        XCTAssertEqual(f.service.records.map(\.plan), [.regular(AlarmTime())])
    }

    @MainActor
    func testRetryBoundAndSameIdentifier() async {
        let f = Fixture()
        f.service.failures = Array(repeating: .transient("busy"), count: 5)
        var later = AlarmTime()
        later.pickerDate = Date.now.addingTimeInterval(3600)
        f.model.save(time: later, enabled: true)
        await f.model.operation?.value
        XCTAssertEqual(f.service.delays, [1, 2, 4])
        XCTAssertEqual(f.service.attempts.count, 4)
        XCTAssertEqual(Set(f.service.attempts).count, 1)
        XCTAssertEqual(f.model.retries, 3)
        XCTAssertEqual(f.model.phase, .error)
        XCTAssertFalse(f.model.preferences.enabled)
        XCTAssertFalse(f.model.busy)
    }

    @MainActor
    func testTransientThenSuccessAndAmbiguousCommit() async {
        for committed in [false, true] {
            let f = Fixture()
            f.service.failures = [.transient("interrupted")]
            f.service.commitBeforeError = committed
            var later = AlarmTime()
            later.pickerDate = Date.now.addingTimeInterval(3600)
            f.model.save(time: later, enabled: true)
            await f.model.operation?.value
            XCTAssertEqual(f.service.attempts.count, committed ? 1 : 2)
            XCTAssertEqual(Set(f.service.attempts).count, 1)
            XCTAssertEqual(f.service.records.count, 1)
            XCTAssertTrue(f.model.preferences.enabled)
            XCTAssertNil(f.model.errorMessage)
        }
    }

    @MainActor
    func testNeverRetryPermanentFailureOrMissingAcknowledgedAlarm() async {
        for lost in [true, false] {
            let f = Fixture()
            f.service.loseSchedule = lost
            if !lost { f.service.failures = [.limit] }
            f.model.triggerTest()
            await f.model.operation?.value
            XCTAssertEqual(f.service.attempts.count, 1)
            XCTAssertEqual(f.model.phase, .error)
            XCTAssertNotNil(f.model.errorMessage)
        }
    }

    @MainActor
    func testCancelRetryAndPermissionRevocation() async {
        for deny in [true, false] {
            let f = Fixture()
            f.service.failures = [.transient("busy")]
            f.service.onDelay = { [weak f] in
                if deny {
                    f?.service.access = .denied
                    f?.model.accessChanged()
                } else {
                    f?.model.cancelRequest()
                }
            }
            f.model.triggerTest()
            await f.model.operation?.value
            XCTAssertEqual(f.service.attempts.count, 1)
            XCTAssertTrue(f.service.records.isEmpty)
            XCTAssertFalse(f.model.busy)
            XCTAssertEqual(f.model.access, deny ? .denied : .authorized)
        }
    }

    @MainActor
    func testCancelInFlightEvenWhenServiceReturnsSuccess() async {
        let f = Fixture()
        f.service.onSchedule = { [weak f] in f?.model.stopTest() }
        f.model.triggerTest()
        await f.model.operation?.value
        XCTAssertEqual(f.service.attempts, f.service.cancelled)
        XCTAssertTrue(f.service.records.isEmpty)
    }

    @MainActor
    func testPermissionRequestAndDeniedScheduling() async {
        let f = Fixture()
        f.service.access = .undetermined
        f.service.permissionResult = .denied
        f.model.triggerTest()
        await f.model.operation?.value
        XCTAssertEqual(f.model.access, .denied)
        XCTAssertTrue(f.service.attempts.isEmpty)
        XCTAssertNotNil(f.model.errorMessage)
        f.service.access = .undetermined
        f.service.permissionResult = .authorized
        f.model.requestPermission()
        await f.model.operation?.value
        XCTAssertEqual(f.model.access, .authorized)
        XCTAssertNil(f.model.errorMessage)
    }

    @MainActor
    func testPartialProgressSurvivesSystemDismissalAndRelaunch() async throws {
        let f = Fixture()
        f.model.setMath(difficulty: .extreme, count: 2)
        let id = f.ring(.regular(AlarmTime(daily: false)))
        let first = try XCTUnwrap(f.model.challenge)
        f.model.submit("?", session: first.id, index: 0)
        XCTAssertNotNil(f.model.challenge?.feedback)
        XCTAssertTrue(f.service.stopped.isEmpty)
        f.model.submit(String(first.question.answer), session: first.id, index: 0)
        f.model.submit(String(first.question.answer), session: first.id, index: 0)
        f.service.records = []
        f.model.receive([])
        f.model.alarmAction(id: id)
        XCTAssertEqual(f.model.phase, .pending)
        let relaunched = f.makeModel()
        relaunched.refresh()
        let next = try XCTUnwrap(relaunched.challenge)
        XCTAssertEqual(next.solved, 1)
        XCTAssertEqual(next.alarmID, id)
        XCTAssertEqual(next.difficulty, .extreme)
        relaunched.submit(String(next.question.answer), session: next.id, index: 1)
        XCTAssertNil(relaunched.challenge)
        XCTAssertTrue(f.service.stopped.isEmpty)
        XCTAssertTrue(f.service.attempts.isEmpty)
        XCTAssertNil(f.makeModel().challenge)
        XCTAssertFalse(relaunched.preferences.enabled)
    }

    @MainActor
    func testOnlyFinalCorrectAnswerStopsDailyAndVerifiesNextOccurrence() async throws {
        let f = Fixture()
        f.model.setMath(difficulty: .medium, count: 2)
        let id = f.ring()
        f.model.receive(f.service.records)
        XCTAssertTrue(f.model.history.contains { $0.contains("Ringing") })
        XCTAssertEqual(f.model.phase, .pending)
        let first = try XCTUnwrap(f.model.challenge)
        f.model.submit(String(first.question.answer), session: first.id, index: 0)
        let last = try XCTUnwrap(f.model.challenge)
        f.model.submit(String(last.question.answer + 1), session: last.id, index: 1)
        XCTAssertTrue(f.service.stopped.isEmpty)
        f.model.finish(session: last.id)
        XCTAssertNotNil(f.model.challenge)
        f.model.submit(String(last.question.answer), session: last.id, index: 1)
        XCTAssertEqual(f.service.stopped, [id])
        XCTAssertEqual(f.service.records.first?.state, .scheduled)
        XCTAssertTrue(f.model.preferences.enabled)
        XCTAssertNil(f.model.challenge)
        XCTAssertEqual(f.model.phase, .completed)
        f.model.alarmAction(id: id)
        XCTAssertNil(f.model.challenge)
        f.service.records[0].state = .alerting
        f.model.receive(f.service.records)
        XCTAssertEqual(f.model.challenge?.alarmID, id)
    }

    @MainActor
    func testUnconfirmedStopCanRetryWithoutMoreMath() async throws {
        let f = Fixture()
        f.model.setMath(difficulty: .hard, count: 1)
        let id = f.ring(.test(.now))
        f.service.ignoreStop = true
        let current = try XCTUnwrap(f.model.challenge)
        f.model.submit(String(current.question.answer), session: current.id, index: 0)
        XCTAssertEqual(f.model.challenge?.complete, true)
        XCTAssertNotNil(f.model.errorMessage)
        f.service.ignoreStop = false
        f.model.finish(session: current.id)
        XCTAssertNil(f.model.challenge)
        XCTAssertNil(f.model.errorMessage)
        XCTAssertEqual(f.service.stopped, [id, id])
    }

    @MainActor
    func testEmergencyExitWithUnconfirmedStopIsAnError() async throws {
        let f = Fixture()
        let id = f.ring()
        f.service.ignoreStop = true
        f.model.finish(session: try XCTUnwrap(f.model.challenge).id, emergency: true)
        XCTAssertNil(f.model.challenge)
        XCTAssertEqual(f.model.phase, .error)
        XCTAssertNotNil(f.model.errorMessage)
        XCTAssertEqual(f.model.ringing.map(\.id), [id])
        f.service.ignoreStop = false
        f.model.emergencyStopRinging()
        XCTAssertTrue(f.model.ringing.isEmpty)
        XCTAssertNil(f.model.errorMessage)
        XCTAssertTrue(f.model.preferences.enabled)
    }

    @MainActor
    func testStopIntentAfterColdLaunchAndStaleAlertEvents() async throws {
        let f = Fixture()
        f.model.triggerTest()
        await f.model.operation?.value
        var record = try XCTUnwrap(f.service.records.first)
        record.state = .alerting
        f.service.records = []
        let relaunched = f.makeModel()
        relaunched.alarmAction(id: record.id)
        relaunched.refresh()
        let session = try XCTUnwrap(relaunched.challenge)
        relaunched.finish(session: session.id, emergency: true)
        relaunched.receive([record])
        relaunched.alarmAction(id: record.id)
        XCTAssertNil(relaunched.challenge)
        XCTAssertNil(f.makeModel().challenge)
        XCTAssertTrue(f.service.stopped.isEmpty)
        XCTAssertEqual(f.service.attempts.count, 1)
    }

    @MainActor
    func testObservedAcceptanceAndRemovalAbortRetry() async {
        let f = Fixture()
        f.service.failures = [.transient("busy")]
        f.service.onDelay = { [weak f] in
            guard let f, let id = f.service.attempts.first else { return }
            f.model.receive([AlarmRecord(id: id, plan: .test(.now), state: .scheduled)])
            f.model.receive([])
        }
        f.model.triggerTest()
        await f.model.operation?.value
        XCTAssertTrue(f.service.records.isEmpty)
        XCTAssertEqual(f.service.attempts.count, 1)
        XCTAssertNotNil(f.model.errorMessage)
    }

    @MainActor
    func testPracticeAndEmergencyAreScoped() async throws {
        let f = Fixture()
        f.model.save(time: AlarmTime(), enabled: true)
        await f.model.operation?.value
        f.model.setMath(difficulty: .easy, count: 1)
        f.model.practice()
        let practice = try XCTUnwrap(f.model.challenge)
        f.model.submit(String(practice.question.answer), session: practice.id, index: 0)
        f.model.practice()
        f.model.finish(session: try XCTUnwrap(f.model.challenge).id, emergency: true)
        XCTAssertTrue(f.service.stopped.isEmpty && f.service.cancelled.isEmpty)
        f.model.practice()
        let testID = f.ring(.test(.now))
        f.model.finish(session: practice.id, emergency: true)
        XCTAssertEqual(f.model.challenge?.alarmID, testID)
        f.model.finish(session: try XCTUnwrap(f.model.challenge).id, emergency: true)
        XCTAssertEqual(f.service.stopped, [testID])
        XCTAssertTrue(f.model.preferences.enabled)
        XCTAssertTrue(f.service.cancelled.isEmpty)
        XCTAssertNil(f.model.challenge)
    }

    @MainActor
    func testConcurrentAlertIDsKeepSeparateProgress() async throws {
        let f = Fixture()
        let first = f.ring()
        let second = f.ring(.test(.now))
        f.model.finish(session: try XCTUnwrap(f.model.challenge).id, emergency: true)
        XCTAssertEqual(f.service.stopped, [first])
        XCTAssertEqual(f.model.challenge?.alarmID, second)
        f.model.finish(session: try XCTUnwrap(f.model.challenge).id, emergency: true)
        XCTAssertEqual(f.service.stopped, [first, second])
        XCTAssertNil(f.model.challenge)
    }

    @MainActor
    func testRecoverOrphanAndRemoveLegacyDuplicates() async {
        let f = Fixture()
        let saved = UUID()
        f.defaults.set(saved.uuidString, forKey: "regularAlarmID")
        let time = AlarmTime(hour: 12, minute: 45, daily: false)
        f.service.records = [
            AlarmRecord(id: UUID(), plan: .regular(AlarmTime()), state: .scheduled),
            AlarmRecord(id: saved, plan: .regular(time), state: .scheduled),
            AlarmRecord(id: UUID(), plan: .test(.now), state: .scheduled),
            AlarmRecord(id: UUID(), plan: .test(.now), state: .scheduled),
        ]
        f.model.refresh()
        XCTAssertEqual(f.service.records.count, 2)
        XCTAssertEqual(f.model.preferences.regularID, saved)
        XCTAssertEqual(f.model.preferences.time, time)
        XCTAssertEqual(f.makeModel().preferences, f.model.preferences)
        f.service.snapshotFails = true
        f.model.refresh()
        XCTAssertEqual(f.model.phase, .error)
        XCTAssertEqual(f.model.alarms.count, 2)
        f.service.snapshotFails = false
        f.service.records.removeAll()
        f.model.refresh()
        XCTAssertFalse(f.model.preferences.enabled)
        XCTAssertTrue(f.service.attempts.isEmpty)
    }

    @MainActor
    func testFailedCancelDoesNotCreateSecondRegularAlarm() async {
        let f = Fixture()
        f.model.save(time: AlarmTime(), enabled: true)
        await f.model.operation?.value
        f.service.ignoreCancel = true
        f.model.save(time: AlarmTime(hour: 7), enabled: true)
        await f.model.operation?.value
        XCTAssertEqual(f.service.attempts.count, 1)
        XCTAssertNotNil(f.model.errorMessage)
        XCTAssertTrue(f.model.preferences.enabled)
        XCTAssertEqual(f.model.preferences.time.hour, 8)
    }

    @MainActor
    func testInvalidPreferencesAndReset() async {
        let f = Fixture()
        f.defaults.set("broken", forKey: "regularAlarmID")
        f.defaults.set("Nope", forKey: "mathDifficulty")
        f.defaults.set(90, forKey: "mathQuestionCount")
        f.defaults.set(-1, forKey: "alarmHour")
        f.defaults.set(70, forKey: "alarmMinute")
        f.defaults.set(true, forKey: "alarmEnabled")
        f.defaults.set(Data([1, 2]), forKey: "pendingChallenges")
        f.defaults.set(true, forKey: "unrelated")
        XCTAssertEqual(f.model.preferences, AlarmPreferences())
        XCTAssertNil(f.model.challenge)
        f.model.setMath(difficulty: .hard, count: 50)
        f.model.save(time: AlarmTime(hour: 0, minute: 59, daily: false), enabled: false)
        XCTAssertEqual(f.makeModel().preferences, f.model.preferences)
        XCTAssertEqual(f.model.preferences.count, 20)
        f.ring()
        f.model.reset()
        XCTAssertTrue(f.service.records.isEmpty)
        XCTAssertNil(f.makeModel().challenge)
        XCTAssertEqual(f.makeModel().preferences, AlarmPreferences())
        XCTAssertTrue(f.defaults.bool(forKey: "unrelated"))
    }

    @MainActor
    func testNextAlarmUsesEarliestScheduledRecord() async throws {
        let f = Fixture()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var time = AlarmTime()
        time.pickerDate = now.addingTimeInterval(3600)
        let testDate = now.addingTimeInterval(5)
        f.service.records = [
            AlarmRecord(id: UUID(), plan: .regular(time), state: .scheduled),
            AlarmRecord(id: UUID(), plan: .test(testDate), state: .scheduled),
        ]
        f.model.refresh()
        XCTAssertEqual(f.model.nextAlarm(after: now, includeTests: true), testDate)
        XCTAssertEqual(f.model.nextAlarm(after: now, includeTests: false), time.next(after: now))
        f.service.records[1].state = .alerting
        f.model.receive(f.service.records)
        XCTAssertEqual(f.model.nextAlarm(after: now, includeTests: true), time.next(after: now))
    }

    func testLocalTimeFollowsTimeZoneAndRollsToTomorrow() throws {
        let time = AlarmTime()
        var calendar = Calendar(identifier: .gregorian)
        for offset in [8, 0, -5] {
            calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: offset * 3600))
            let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 9)))
            let next = try XCTUnwrap(time.next(after: now, calendar: calendar))
            XCTAssertEqual(calendar.component(.hour, from: next), 8)
            XCTAssertEqual(calendar.component(.day, from: next), 1)
            XCTAssertEqual(calendar.component(.year, from: next), 2027)
        }
    }
}
