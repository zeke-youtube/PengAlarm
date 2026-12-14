# PengAlarm v1 QA

## Run the checks

Run `swift test` or `swift test -c release` with Swift 6. The package builds Sources/Core and runs the same XCTest files as the XcodeGen test target. Its in-memory alarm service simulates success, failure and AlarmKit state changes. It does not load Apple frameworks, change system alarms or test a device.

On a Mac with Xcode 26.1 or newer and XcodeGen, run `xcodegen generate` from the repository root. Build the PengAlarm scheme and run its tests. The deployment target remains iOS and iPadOS 26.0. The 26.0 branch supplies a Stop button. [The newer alert initializer](https://developer.apple.com/documentation/alarmkit/alarmpresentation/alert-swift.struct/init%28title%3Asecondarybutton%3Asecondarybuttonbehavior%3A%29) supplies the system button from 26.1. Verify the built app's Info.plist has a nonempty NSAlarmKitUsageDescription before requesting access.

## Alarm behavior

- A regular alarm uses local hour and minute with a relative one-time schedule or all seven weekdays. Changing an enabled schedule requires Save changes. Replacement first confirms cancellation of the old schedule. If the new request fails, check the error and enabled state before relying on it. PengAlarm never silently restores a cancelled schedule.
- A test uses a separate fixed date five seconds after access is granted. Test Sound is a short media preview. Use Trigger Now to test the system alarm sound.
- Each scheduling request uses one UUID. Recognized temporary system errors can retry after 1, 2 and 4 seconds. A retry is skipped if its target time would pass. The controller checks current records before another attempt. It never replays a known successful or observed schedule after that UUID disappears. Limit, permission, unknown and verification errors require attention.
- The app observes [alarmUpdates](https://developer.apple.com/documentation/alarmkit/alarmmanager/alarmupdates-swift.property) and authorization changes, and refreshes [the system snapshot](https://developer.apple.com/documentation/alarmkit/alarmmanager/alarms) on activation. Live clock ticks do not query AlarmKit. Recovery identifies legacy relative schedules as regular alarms and fixed schedules as tests. The app retains a ringing instance or the saved UUID when removing duplicate scheduled entries.
- Seeing an alert starts an in-app challenge. Solve Math requests foreground access. The system Stop action can record pending math through its intent. System dismissal never depends on an answer. A pending session retains the solved count and difficulty across relaunch, with a new question for the unfinished step. A real alert supersedes practice. Simultaneous alarm UUIDs have separate challenges.
- On completion or emergency exit PengAlarm checks that UUID and only calls [stop](https://developer.apple.com/documentation/alarmkit/alarmmanager/stop%28id%3A%29) if it is still alerting. A repeating alarm should be scheduled again by iOS. A one-shot should disappear. A failed verification offers Retry Stop or emergency exit. [Cancellation](https://developer.apple.com/documentation/alarmkit/alarmmanager/cancel%28id%3A%29) removes a schedule, including future repetitions. Reset Local Data intentionally cancels all PengAlarm alarms and clears PengAlarm preferences after confirmation.

## Platform limits

iOS presents the alert while the app is in the background, locked or terminated. PengAlarm cannot force its SwiftUI screen onto the Lock Screen, keep running while suspended, or require math before system dismissal. [Apple's AlarmKit FAQ](https://developer.apple.com/forums/thread/797158) covers physical controls, dismissal intents and alarm persistence. [App Intent modes](https://developer.apple.com/documentation/appintents/appintent/supportedmodes) control how an action requests foreground or background execution. Opening the app may require unlocking.

If the app misses the whole alert and receives no intent, it cannot distinguish a dismissal from a removed schedule using a missing UUID alone. It does not invent a challenge or start another alarm. Alarms saved by older versions retain their original system actions until explicitly replaced. Automatic delivery, intent execution, audio, device permissions and visual layout need device verification.

## Device checklist

These checks are pending on an iPhone and iPad. Use a dedicated test installation for reset and cancellation tests.

| Scenario | Expected result |
| --- | --- |
| Deny access, then grant in Settings | No schedule or retry while denied. Access updates on return. |
| Tap Trigger Now repeatedly | One test UUID. A real alert after five seconds. Stop Test Alarm before it fires removes only the test. |
| Foreground, background, locked and terminated | Repeat the test in each state. Check system Stop, Solve Math, unlock and return. Record which events and intents were delivered. |
| Incorrect, negative and rapid duplicate answers | Feedback stays visible. Progress advances once per correct question. Swiping cannot dismiss math. |
| Final correct answer and emergency exit | Only the matching alert stops. Check AlarmKit records, the next daily occurrence and any errors. |
| Dismiss through the system midway | Return to the pending challenge, finish and confirm silence. No replacement alarm. |
| Relaunch or change time zone | Local time is preserved. Enabled state and IDs match the system. A completed one-shot stays off. |
| Standalone Test Math | Completion and emergency exit leave scheduled alarms unchanged. |
| Transient error and repeated failures | Check the bounded retry tests with the injected service. Inspect diagnostics if an actual device failure occurs. |
| Reset data | Cancel the confirmation once, then confirm. Check preferences, alarm records and unchanged system permission. |
| Rotation, appearance and accessibility | Check narrow and wide layouts, large text, light and dark appearance, VoiceOver, the sign button, keyboard and Emergency Stop. |
| Developer flag disabled | Rebuild with dev set to false and confirm the Developer tab and all test tools are absent. |
