import XCTest

@testable import PengAlarm

final class MathQuestionTests: XCTestCase {
    func testEveryGeneratedExpressionAndAnswer() throws {
        var rng = SeededGenerator(seed: 123)
        for difficulty in MathDifficulty.allCases {
            var forms = Set<String>()
            for _ in 0..<250 {
                let question = MathQuestion.generate(difficulty: difficulty, using: &rng)
                let text = question.text
                let parts = text.split(separator: " ")
                let numbers = try parts.enumerated().compactMap { index, token -> Int? in
                    guard index.isMultiple(of: 2) else { return nil }
                    let digits = token.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                    return try XCTUnwrap(Int(digits), "Invalid interpolation: \(text)")
                }
                let ops = String(text.filter { "+−×÷".contains($0) })
                forms.insert(ops)
                let expected: Int
                switch (difficulty, ops, numbers.count) {
                case (.easy, "+", 2): expected = numbers[0] + numbers[1]
                case (.easy, "−", 2): expected = numbers[0] - numbers[1]
                case (.medium, "×", 2): expected = numbers[0] * numbers[1]
                case (.medium, "÷", 2):
                    guard numbers[1] > 0 else { return XCTFail("Zero divisor") }
                    XCTAssertEqual(numbers[0] % numbers[1], 0)
                    expected = numbers[0] / numbers[1]
                case (.hard, "+×", 3): expected = numbers[0] + numbers[1] * numbers[2]
                case (.hard, "×−", 3): expected = numbers[0] * numbers[1] - numbers[2]
                case (.extreme, "+×−", 4): expected = (numbers[0] + numbers[1]) * numbers[2] - numbers[3]
                case (.extreme, "−×+", 4): expected = (numbers[0] - numbers[1]) * numbers[2] + numbers[3]
                default: return XCTFail("Unexpected expression: \(text)")
                }
                XCTAssertEqual(text.hasPrefix("(") && parts[2].hasSuffix(")"), difficulty == .extreme)
                XCTAssertTrue(question.isCorrect(expected), text)
                XCTAssertFalse(question.isCorrect(expected + 1), text)
            }
            XCTAssertEqual(forms.count, 2)
        }
    }

    func testNegativeAndInvalidInput() {
        let question = MathQuestion(text: "3 − 8", answer: -5)
        for invalid in ["", "-", "abc", "1.0", "9223372036854775808", "0"] {
            XCTAssertNotNil(question.feedback(for: invalid))
        }
        XCTAssertNil(question.feedback(for: " −5 "))
        XCTAssertNil(question.feedback(for: "-5"))
    }

    func testBoundsProgressAndDuplicateSubmission() {
        XCTAssertEqual(MathChallenge(difficulty: .medium, count: 0).total, 1)
        var session = MathChallenge(difficulty: .hard, count: .max)
        XCTAssertEqual(session.total, 20)
        for index in 0..<20 {
            XCTAssertFalse(session.complete)
            session.submit(String(session.question.answer + 1), at: index)
            XCTAssertEqual(session.solved, index)
            session.submit(String(session.question.answer), at: index)
            session.submit(String(session.question.answer), at: index)
            XCTAssertEqual(session.solved, index + 1)
        }
        XCTAssertTrue(session.complete)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = 2_862_933_555_777_941_757 &* state &+ 3_037_000_493
        return state
    }
}
