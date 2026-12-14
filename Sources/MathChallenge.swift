import Foundation
import Combine

enum MathDifficulty: String, CaseIterable, Codable, Identifiable {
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

    static func generate<R: RandomNumberGenerator>(difficulty: MathDifficulty, using rng: inout R) -> MathQuestion {
        switch difficulty {
        case .easy:
            let left = Int.random(in: 0...50, using: &rng)
            let right = Int.random(in: 0...50, using: &rng)
            if Bool.random(using: &rng) {
                return MathQuestion(text: "(left) + (right)", answer: left + right)
            }
            return MathQuestion(text: "(left) − (right)", answer: left - right)
        case .medium:
            if Bool.random(using: &rng) {
                let left = Int.random(in: 2...12, using: &rng)
                let right = Int.random(in: 2...12, using: &rng)
                return MathQuestion(text: "(left) × (right)", answer: left * right)
            }
            let divisor = Int.random(in: 2...12, using: &rng)
            let quotient = Int.random(in: 1...12, using: &rng)
            return MathQuestion(text: "(divisor * quotient) ÷ (divisor)", answer: quotient)
        case .hard:
            let left = Int.random(in: 1...20, using: &rng)
            let middle = Int.random(in: 1...12, using: &rng)
            let right = Int.random(in: 1...12, using: &rng)
            if Bool.random(using: &rng) {
                return MathQuestion(text: "(left) + (middle) × (right)", answer: left + middle * right)
            }
            return MathQuestion(text: "(left) × (middle) − (right)", answer: left * middle - right)
        case .extreme:
            let left = Int.random(in: 1...15, using: &rng)
            let middle = Int.random(in: 1...15, using: &rng)
            let multiplier = Int.random(in: 1...10, using: &rng)
            let right = Int.random(in: 0...20, using: &rng)
            if Bool.random(using: &rng) {
                return MathQuestion(text: "((left) + (middle)) × (multiplier) − (right)", answer: (left + middle) * multiplier - right)
            }
            return MathQuestion(text: "((left) − (middle)) × (multiplier) + (right)", answer: (left - middle) * multiplier + right)
        }
    }
}

@MainActor
final class MathChallengeModel: ObservableObject {
    @Published private(set) var question: MathQuestion
    @Published private(set) var questionNumber = 1
    @Published private(set) var incorrectFeedback = ""
    @Published var isPresented = false
    @Published var answerText = ""

    private(set) var difficulty: MathDifficulty = .easy
    private(set) var questionCount = 5
    private var generator = SystemRandomNumberGenerator()

    init() {
        question = .generate(difficulty: .easy, using: &generator)
    }

    var progressText: String { "Question \(questionNumber) of \(questionCount)" }
    var needsNegativeInput: Bool { question.answer < 0 || question.text.contains("−") }

    func start(difficulty: MathDifficulty, questionCount: Int) {
        self.difficulty = difficulty
        self.questionCount = min(max(questionCount, 1), 20)
        questionNumber = 1
        answerText = ""
        incorrectFeedback = ""
        question = .generate(difficulty: difficulty, using: &generator)
        isPresented = true
    }

    func submit() {
        guard let answer = Int(answerText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            incorrectFeedback = "Enter a whole number."
            return
        }
        guard question.isCorrect(answer) else {
            incorrectFeedback = "Not quite — try again."
            return
        }
        if questionNumber == questionCount {
            isPresented = false
            incorrectFeedback = ""
            return
        }
        questionNumber += 1
        answerText = ""
        incorrectFeedback = ""
        question = .generate(difficulty: difficulty, using: &generator)
    }

    func emergencyStop() {
        isPresented = false
        answerText = ""
        incorrectFeedback = ""
    }
}
