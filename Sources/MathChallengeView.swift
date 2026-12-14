import SwiftUI

struct MathChallengeView: View {
    let model: AlarmController
    let session: MathChallenge
    @State private var answer = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text(session.alarmID == nil ? "Practice" : session.difficulty.rawValue)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(session.solved), total: Double(session.total))
                        .accessibilityLabel("Questions solved")
                        .accessibilityValue("\(session.solved) of \(session.total)")
                    if session.complete {
                        Label("All answers correct", systemImage: "checkmark.circle.fill")
                        Button("Retry Stop") { model.finish(session: session.id) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Text("Question \(session.solved + 1) of \(session.total)")
                            .font(.subheadline)
                        Text(session.question.text)
                            .font(.system(size: 48, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.36)
                            .accessibilityLabel(spokenQuestion)
                        HStack {
                            Button {
                                if answer.hasPrefix("-") {
                                    answer.removeFirst()
                                } else {
                                    answer.insert("-", at: answer.startIndex)
                                }
                                focused = true
                            } label: {
                                Image(systemName: "plusminus").frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("Change answer sign")
                            .buttonStyle(.bordered)
                            TextField("Answer", text: $answer)
                                .focused($focused)
                                .keyboardType(.numberPad)
                                .textFieldStyle(.roundedBorder)
                                .font(.title2.monospacedDigit())
                                .multilineTextAlignment(.center)
                                .onSubmit(submit)
                        }
                        if let feedback = session.feedback {
                            Label(feedback, systemImage: "exclamationmark.circle.fill")
                                .foregroundStyle(.red)
                        }
                        Button(action: submit) {
                            Text("Check answer").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(answer.isEmpty)
                    }
                    if let error = model.errorMessage, session.alarmID != nil {
                        Text(error).foregroundStyle(.red)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: 500)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Math")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Emergency Stop", role: .destructive) {
                        model.finish(session: session.id, emergency: true)
                    }
                }
            }
        }
        .onAppear { focused = !session.complete }
    }

    private var spokenQuestion: String {
        session.question.text
            .replacingOccurrences(of: "−", with: "minus")
            .replacingOccurrences(of: "×", with: "times")
            .replacingOccurrences(of: "÷", with: "divided by")
            .replacingOccurrences(of: "(", with: "open parenthesis ")
            .replacingOccurrences(of: ")", with: " close parenthesis")
    }

    private func submit() {
        guard !answer.isEmpty else { return }
        model.submit(answer, session: session.id, index: session.solved)
        answer = ""
        focused = model.challenge?.complete == false
    }
}
