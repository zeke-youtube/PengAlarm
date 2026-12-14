import XCTest
@testable import PengAlarm

final class MathQuestionTests: XCTestCase {
    func testEasyQuestionsUseAdditionOrSubtractionWithValidatedAnswers() {
        var generator = SeededGenerator(seed: 1)
        for _ in 0..<50 {
            let question = MathQuestion.generate(difficulty: .easy, using: &generator)
            XCTAssertEqual(evaluateSimple(question.text), question.answer)
            XCTAssertTrue(question.text.contains("+") || question.text.contains("−"))
        }
    }

    func testMediumQuestionsHaveExactIntegerDivisionWhenDivisionIsUsed() {
        var generator = SeededGenerator(seed: 2)
        for _ in 0..<50 {
            let question = MathQuestion.generate(difficulty: .medium, using: &generator)
            if question.text.contains("÷") {
                let parts = question.text.split(separator: " ")
                XCTAssertEqual(Int(parts[0])! % Int(parts[2])!, 0)
            }
            XCTAssertGreaterThanOrEqual(question.answer, 1)
        }
    }

    func testAnswerValidationAcceptsOnlyTheGeneratedAnswer() {
        var generator = SeededGenerator(seed: 4)
        let question = MathQuestion.generate(difficulty: .extreme, using: &generator)
        XCTAssertTrue(question.isCorrect(question.answer))
        XCTAssertFalse(question.isCorrect(question.answer + 1))
    }

    func testHardAndExtremeQuestionsContainMultipleOperations() {
        var generator = SeededGenerator(seed: 3)
        for difficulty in [MathDifficulty.hard, .extreme] {
            let question = MathQuestion.generate(difficulty: difficulty, using: &generator)
            XCTAssertGreaterThan(question.text.filter { "×÷+−".contains($0) }.count, 1)
            if difficulty == .extreme { XCTAssertTrue(question.text.contains("(")) }
        }
    }

    private func evaluateSimple(_ text: String) -> Int {
        let tokens = text.split(separator: " ")
        let left = Int(tokens[0])!
        let right = Int(tokens[2])!
        return tokens[1] == "+" ? left + right : left - right
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = 2862933555777941757 &* state &+ 3037000493
        return state
    }
}
