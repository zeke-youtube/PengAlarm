import Foundation

enum MathDifficulty: String, CaseIterable, Codable, Identifiable, Sendable {
    case easy = "Easy"
    case medium = "Medium"
    case hard = "Hard"
    case extreme = "Extreme"

    var id: String { rawValue }
    var detail: String {
        switch self {
        case .easy: "Addition and subtraction"
        case .medium: "Multiplication and exact division"
        case .hard: "Multi-step arithmetic"
        case .extreme: "Complex arithmetic with parentheses"
        }
    }
}

struct MathQuestion: Equatable, Sendable {
    let text: String
    let answer: Int

    func isCorrect(_ candidate: Int) -> Bool { candidate == answer }

    func feedback(for input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        guard let number = Int(value) else { return "Enter a whole number." }
        return isCorrect(number) ? nil : "Not quite. Try again."
    }

    static func generate<R: RandomNumberGenerator>(difficulty: MathDifficulty, using rng: inout R) -> MathQuestion {
        switch difficulty {
        case .easy:
            let left = Int.random(in: 0...50, using: &rng)
            let right = Int.random(in: 0...50, using: &rng)
            if Bool.random(using: &rng) {
                return MathQuestion(text: "\(left) + \(right)", answer: left + right)
            }
            return MathQuestion(text: "\(left) − \(right)", answer: left - right)
        case .medium:
            if Bool.random(using: &rng) {
                let left = Int.random(in: 2...12, using: &rng)
                let right = Int.random(in: 2...12, using: &rng)
                return MathQuestion(text: "\(left) × \(right)", answer: left * right)
            }
            let divisor = Int.random(in: 2...12, using: &rng)
            let quotient = Int.random(in: 1...12, using: &rng)
            return MathQuestion(text: "\(divisor * quotient) ÷ \(divisor)", answer: quotient)
        case .hard:
            let left = Int.random(in: 1...20, using: &rng)
            let middle = Int.random(in: 1...12, using: &rng)
            let right = Int.random(in: 1...12, using: &rng)
            if Bool.random(using: &rng) {
                return MathQuestion(text: "\(left) + \(middle) × \(right)", answer: left + middle * right)
            }
            return MathQuestion(text: "\(left) × \(middle) − \(right)", answer: left * middle - right)
        case .extreme:
            let left = Int.random(in: 1...15, using: &rng)
            let middle = Int.random(in: 1...15, using: &rng)
            let multiplier = Int.random(in: 1...10, using: &rng)
            let right = Int.random(in: 0...20, using: &rng)
            if Bool.random(using: &rng) {
                return MathQuestion(
                    text: "(\(left) + \(middle)) × \(multiplier) − \(right)",
                    answer: (left + middle) * multiplier - right)
            }
            return MathQuestion(
                text: "(\(left) − \(middle)) × \(multiplier) + \(right)", answer: (left - middle) * multiplier + right)
        }
    }
}

struct MathChallenge: Identifiable, Equatable {
    static let limits = 1...20

    let id = UUID()
    // Practice has no alarm identity and cannot control an AlarmKit alarm.
    let alarmID: UUID?
    let difficulty: MathDifficulty
    let total: Int
    private(set) var solved: Int
    private(set) var question: MathQuestion
    private(set) var feedback: String?

    var complete: Bool { solved == total }

    init(alarmID: UUID? = nil, difficulty: MathDifficulty, count: Int, solved: Int = 0) {
        self.alarmID = alarmID
        self.difficulty = difficulty
        total = min(max(count, Self.limits.lowerBound), Self.limits.upperBound)
        self.solved = (0...total).contains(solved) ? solved : 0
        var rng = SystemRandomNumberGenerator()
        question = .generate(difficulty: difficulty, using: &rng)
    }

    // Both the return key and the on-screen button can submit the same question.
    mutating func submit(_ input: String, at index: Int) {
        guard !complete, index == solved else { return }
        feedback = question.feedback(for: input)
        guard feedback == nil else { return }
        solved += 1
        if !complete {
            var rng = SystemRandomNumberGenerator()
            question = .generate(difficulty: difficulty, using: &rng)
        }
    }
}
