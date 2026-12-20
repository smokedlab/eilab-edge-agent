# Edge Agent 0.4.2 · build 6

## Run a command in the app

1. Tap **Command** at the top of the main screen. Type a request or use the microphone on the native iOS keyboard. If the microphone is missing, check **Settings → General → Keyboard → Enable Dictation**. Review the text before submitting.
2. Tap **Run Agent** (German **Agent starten**) and authenticate with the device owner credentials. Try “What time is it?” or “Wie spät ist es?” first. These work without model weights or EventKit access.
3. For a reminder, review the exact title, destination list and lack of an alert. **Save Reminder** approves one save. **Cancel** declines. Device authentication alone never approves a write.
4. Read the response, authorized tool identifier and elapsed time. The timer starts after authentication and includes model loading, routing, execution and any wait for write approval. Editing the input clears the previous result. **Clear** removes the command and result.
5. Open **Diagnostics → Diagnostic Console** to compare in-app and Siri stages. Leaving the command screen or backgrounding the app clears the interaction and cancels outstanding work, including any unanswered confirmation. This cannot undo an already saved reminder.

The app keeps no command history or saved responses. The system keyboard and dictation follow iOS settings. Siri and the app share the same model, busy guard, policy checks and executor. The interface accepts one request at a time.

## Siri and Shortcuts setup

1. Install a signed build on an iPhone running iOS 17 or later. The existing CI artifact is unsigned. Open Edge Agent once and enable Siri on the phone.
2. For general questions, import a local Qwen2.5-0.5B-Instruct GGUF. Start with CPU only. Loading in the diagnostics screen is optional. The first question after launch loads the saved file.
3. Enable Calendar and Reminders separately if needed. If access was previously denied, use iOS Settings. EventKit requires full access for reading. Edge Agent uses the calendar only for reads. The only write is adding a confirmed reminder to the default list.
4. Say “Hey Siri, ask Edge Agent” or “Hey Siri, frag Edge Agent” and answer the command prompt. The system enforces local device authentication. Siri decides when to speak the returned dialog.
5. For a custom shortcut, open Shortcuts, create a shortcut, and add **Run Edge Agent** or **Edge Agent ausführen**. Set Command to Ask Each Time or pass the output of Dictate Text. Add Speak Text using the returned string if needed. Give the shortcut a unique name and invoke it with Siri. Avoid a second speech step if Siri already reads the dialog.

The app makes no network requests. Siri, dictation and account synchronization are system services with separate settings. Spoken results and shortcut output may contain private titles. Avoid sharing them or connecting them to other services.

## Diagnose dictation on the iPhone

No computer is needed. Open **Diagnostics → Diagnostic Console** (German **Diagnose → Diagnosekonsole**). The newest entry appears first. Each row has a UTC timestamp, stage and status code. **Copy Logs** exports oldest first to the local clipboard for five minutes. **Clear Logs** empties the console and disarms echo. It cannot revoke a copy already pasted elsewhere.

1. Clear the log. Run **Run Edge Agent** with the fixed text “Wie spät ist es?” or “What time is it?”. Check for `intent ok` and copy the baseline.
2. Repeat through dictation. Compare the last stages using the table below. An empty console can mean Siri stopped before entering the intent, including during authentication or parameter resolution.
3. For synthetic test phrases only, turn on **Enable one echo**. Within five minutes say “Echo Edge Agent” or “Echo mit Edge Agent”. Alternatively, connect **Dictate Text → Echo Edge Agent → Show Result** in Shortcuts. Use the same synthetic phrase and dictation language as in step 2. Never supply real calendar entries, reminders or personal details.
4. Echo returns the exact string delivered by iOS between ⟦ ⟧ plus its Unicode scalars. Look for repeated U+0020, nonbreaking U+00A0 or U+202F, combining diaeresis U+0308, and punctuation. This is the intent input, which iOS may have processed before delivery. Echo never invokes the agent or executes the phrase.
5. Verify another echo fails until explicitly enabled again. Echo consent expires after one invocation, five minutes or process termination. The app does not store the echo text. Siri and Shortcuts can display or speak it. Check that copied logs contain no text or Unicode dump. Clear the logs, relaunch and verify the console remains empty.

| Stage | Codes and interpretation |
| --- | --- |
| app | `started`, `authenticationFailed`, `busy`, `cancelled` or `ok` for direct commands |
| intent | `started` entered app code, `busy` another operation owns the runtime, `ok` returning a result |
| input | `empty`, `tooLong` or `forbidden` rejected input. `normalized` means Unicode composition or spacing changed |
| routing | `unmatched` unsupported or ambiguous wording, `invalidTitle` rejected reminder title |
| planning | `plannerFailed` model preparation, classification or proposal creation failed |
| json | `invalidJSON` malformed proposal, unknown tool or invalid arguments |
| authorization | `mismatch` proposal differs from the validated command, `accessDenied` missing permission, `duplicate` existing reminder |
| confirmation | `declined` or `confirmationFailed` means no write was approved |
| execution | `toolFailed` tool or answer generation failed |
| echo | `disabled`, `expired`, `empty`, `tooLong` or `ok` |

A new stage follows each successful check. A returned result can include a declined confirmation. Do not retry a write solely because Siri failed to speak the result.

The app keeps up to 120 fixed-format entries in its protected local cache. iOS may evict the cache. A storage warning means recent changes may be in memory only. Neither commands, model responses, calendar or reminder contents, nor arbitrary error messages enter this log. No logs are sent remotely.

The input limit applies before normalization. Unicode space separators are collapsed and accents composed. Read-only lookups accept common terminal punctuation. Tabs, newlines, hidden formatting controls and unsupported action combinations remain blocked. A write still requires an exact validated title and explicit confirmation.

## iPhone 13 mini Siri isolation checklist

Use only synthetic commands and test entries. Record the build, iOS version, phone and Siri languages, lock state, invocation route and final stage. Keep transcripts, personal data and full device logs out of bug reports.

1. Check the GitHub Actions step **Verify App Intents extraction and Siri localizations**. It checks the build log, extracted metadata and packaged English and German strings before packaging. Install the signed build, verify version 0.4.2, then check that Shortcuts lists **Test Edge Agent**, **Echo Edge Agent** and **Run Edge Agent**. No model or EventKit permission is needed for steps 2–5.
2. With the phone unlocked, run **Test Edge Agent** manually. Then invoke its built-in phrase “Hey Siri, test Edge Agent”. Expect “Edge Agent is responding.” With German Siri and German app language, say “Hey Siri, teste Edge Agent”. Expect “Edge Agent antwortet.” Check onscreen responses too if spoken responses are disabled.
3. Create a fresh shortcut with only the test action, no input, dictation or Speak Text. Give it a distinct name like “Signal check”. Compare tapping it with invoking that name through Siri. This isolates the custom shortcut path from the built-in phrases.
4. Lock the phone and repeat. Complete any local authentication challenge, then repeat and cancel authentication. Verify no execution after cancellation. Do not change the authentication policy to work around an error.
5. Invoke “Ask Edge Agent” and “Talk to Edge Agent”, then say “What time is it?”. In German use “Frag Edge Agent” and “Sprich mit Edge Agent”, then “Wie spät ist es?”. Compare a fresh one-action Run shortcut with a fixed time command against the previously failing custom shortcut. Only then add Dictate Text or Speak Text separately. Repeat with the app backgrounded and immediately after opening the diagnostics screen.
6. Try an unsupported command. Expect a safe rejection and no side effects. Then test a general question with the model installed, first unloaded and then loaded. A failure confined to questions warrants checking load time, memory and inference.
7. Test a denied calendar request and a cancelled reminder confirmation. Check the reminder list before retrying any interrupted write. There must be no new item after cancellation.

### Optional Mac system log markers

On a connected Mac, open Console, select the iPhone, start streaming and filter for subsystem `org.embeddedintelligencelab.edgeagent` and category `Siri`. These messages contain fixed labels only. First confirm that a manual test emits a marker.

| Last stage | What to check |
| --- | --- |
| No marker | Verify log capture. iOS may have stopped before app code during shortcut lookup, launch, authentication or required parameter resolution. Absence alone cannot distinguish them. |
| `diagnostic.returning` | The parameterless action reached its static reply. If Siri still fails, inspect delivery or the surrounding shortcut. |
| `command.entered` / `parameter.empty` | The main action started. The second marker means a blank string reached it. |
| `runtime.started` | Check for termination or timeout, and compare the time command with a model question. |
| `runtime.rejected` / `runtime.failed` | A controlled policy or tool error occurred, or an unexpected runtime error was sanitized. |
| `confirmation.requested` / `confirmation.failed` | Check whether Siri could present and resolve confirmation. No fallback approval is allowed. |
| `command.cancelled` | The task was cancelled. |
| `command.returning` | Execution reached result construction. Check Siri delivery and later shortcut steps. Do not blindly retry a write. |

## Try these commands

| Tool | English | German |
| --- | --- | --- |
| answer_question | Why is the sky blue? | Warum ist der Himmel blau? |
| get_current_time | What time is it? | Wie spät ist es? |
| get_calendar_events | Show my calendar today | Was steht heute in meinem Kalender? |
| get_calendar_events | What appointments do I have tomorrow? | Welche Termine habe ich morgen? |
| get_calendar_events | My events for the next seven days | Termine für die nächsten sieben Tage |
| get_calendar_events | When is my next appointment? | Wann ist mein nächster Termin? |
| get_reminders | Show my pending reminders | Lies meine Erinnerungen vor |
| create_reminder | Remind me to buy milk | Erinnere mich daran, Milch zu kaufen |

Day ranges use local midnight to the next midnight, excluding the end. Seven days includes today. Next appointment searches for the earliest upcoming start within 365 days. Summaries read up to five titles. Reminders are undated. Keep titles short and simple. Numbers and common scheduling expressions are rejected. Always check the full title and list before confirming.

## Execution and validation

The app recognizes a bounded set of phrases. Device commands produce a local JSON proposal without requiring model inference. For general questions Qwen first classifies the request, then answers only an authorized question. The model never receives EventKit results. Unsupported requests and invalid JSON fail closed. Try rephrasing if the model adds prose to JSON.

The registry accepts one flat object with a tool name. Calendar reads require a range of today, tomorrow, next_seven_days or next_appointment. Creation requires a title. Other tools take no arguments. The policy checks the proposal against the original command. Siri asks through the system confirmation prompt. In-app writes require an explicit tap on Save Reminder. The shared runtime serializes operations through confirmation and save. An existing incomplete reminder with the same case-insensitive title in the target list blocks another save. This check is local and cannot make changes by external clients atomic.

## Verification

Run the portable checks from the ios directory with Swift 6.

```sh
python3 Tests/CheckSiri.py
swiftc App/CommandSession.swift App/DiagnosticLog.swift App/ToolRegistry.swift App/SecurityPolicy.swift Tests/RegistryChecks.swift -o /tmp/edge-checks
/tmp/edge-checks
```

On an iPhone 13 mini, use synthetic appointments and reminders in a test account.

- Run the same synthetic command typed and dictated. Compare the selected tool, result and timing. Cancel device authentication and verify no tool runs.
- Double-tap Run Agent. While a reminder confirmation is visible, try running a Siri command. Verify the second request cannot enter the runtime. Background the app before approval and verify nothing was saved.
- Check that Clear, opening the console and relaunching remove the previous command and response. Inspect Copy Logs for synthetic input, response and confirmation text. None should be present.
- Try both Siri languages and the shortcut's text output. Lock the device and verify that unauthenticated access cannot reveal titles or save a reminder.
- Start without permissions. Verify both private tools fail independently, then grant each permission and retry. Revoke access and verify rejection.
- Include all-day, overnight, canceled and future events. Compare all four ranges with Calendar. Check that events are never changed.
- Confirm that completed reminders are excluded. Decline a write and verify no change. Approve once and repeat. Check for exactly one pending item. Change the default list during confirmation and verify the save fails.
- Try “Remind me to call tomorrow”, “Erinnere mich an Milch um acht Uhr”, deletion and mixed commands. Verify no writes.
- Relaunch and ask a question without manually loading. Try a second request during generation. Check cold-start latency, memory, the busy response and cancellation. Compare CPU and requested GPU offload separately. The app does not verify GPU execution.
- Check diagnostics after private commands. They must not retain titles or spoken results.
