import Foundation

struct AlarmPreferences: Equatable {
    var time = AlarmTime()
    var enabled = false
    var regularID: UUID?
    var testID: UUID?
    var difficulty = MathDifficulty.easy
    var count = 5

    subscript(kind: AlarmKind) -> UUID? {
        get { kind == .regular ? regularID : testID }
        set {
            if kind == .regular { regularID = newValue } else { testID = newValue }
        }
    }

    init() {}

    init(defaults: UserDefaults) {
        if let hour = defaults.object(forKey: "alarmHour") as? Int,
            let minute = defaults.object(forKey: "alarmMinute") as? Int,
            (0...23).contains(hour), (0...59).contains(minute)
        {
            time.hour = hour
            time.minute = minute
        } else if let legacy = defaults.object(forKey: "alarmTime") as? Date,
            legacy != Date(timeIntervalSince1970: 8 * 3600)
        {
            time.pickerDate = legacy
        }
        time.daily = defaults.object(forKey: "alarmRepeatsDaily") as? Bool ?? true
        regularID = defaults.string(forKey: "regularAlarmID").flatMap(UUID.init(uuidString:))
        testID = defaults.string(forKey: "testAlarmID").flatMap(UUID.init(uuidString:))
        if testID == regularID { testID = nil }
        enabled = regularID != nil && defaults.bool(forKey: "alarmEnabled")
        difficulty = defaults.string(forKey: "mathDifficulty").flatMap(MathDifficulty.init(rawValue:)) ?? .easy
        if let value = defaults.object(forKey: "mathQuestionCount") as? Int,
            MathChallenge.limits.contains(value)
        {
            count = value
        }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(time.hour, forKey: "alarmHour")
        defaults.set(time.minute, forKey: "alarmMinute")
        defaults.set(time.daily, forKey: "alarmRepeatsDaily")
        defaults.set(enabled, forKey: "alarmEnabled")
        defaults.set(regularID?.uuidString, forKey: "regularAlarmID")
        defaults.set(testID?.uuidString, forKey: "testAlarmID")
        defaults.set(difficulty.rawValue, forKey: "mathDifficulty")
        defaults.set(count, forKey: "mathQuestionCount")
        defaults.removeObject(forKey: "alarmTime")
    }
}

// Persist real progress without persisting the user's answer or any practice session.
private struct ChallengeProgress: Codable {
    let id: UUID
    let difficulty: MathDifficulty
    let total: Int
    let solved: Int
}

extension MathChallenge {
    static func restore(from defaults: UserDefaults) -> [MathChallenge] {
        guard let data = defaults.data(forKey: "pendingChallenges"),
            let progress = try? JSONDecoder().decode([ChallengeProgress].self, from: data)
        else { return [] }
        var ids = Set<UUID>()
        return progress.compactMap { item in
            guard limits.contains(item.total), (0...item.total).contains(item.solved),
                ids.insert(item.id).inserted
            else { return nil }
            return MathChallenge(alarmID: item.id, difficulty: item.difficulty, count: item.total, solved: item.solved)
        }
    }

    static func save(_ challenges: [MathChallenge], to defaults: UserDefaults) {
        let progress = challenges.compactMap { session -> ChallengeProgress? in
            guard let id = session.alarmID else { return nil }
            return ChallengeProgress(
                id: id, difficulty: session.difficulty, total: session.total, solved: session.solved)
        }
        defaults.set(try? JSONEncoder().encode(progress), forKey: "pendingChallenges")
    }
}
