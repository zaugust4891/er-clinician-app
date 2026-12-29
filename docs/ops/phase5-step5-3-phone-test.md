# Test substep 5.3 on your iPhone

Run **A** to verify a shift in the phone’s persistent store. Run **B–D** to check
the board, sync, switch and closeout states with repeatable sample data. Use
synthetic data throughout. [Substep 5.3 requirements](../planning/phase5/phase5-step5-implementation-steps.md#substep-53--shift-board-add-patient-switch-patient-end-shift)

## Before you start

1. Connect and unlock your iPhone. In Xcode, open `ios/ErNote.xcodeproj`, select the
   **ErNote** scheme in **Debug**, and choose your physical iPhone as the run destination.
   If this is your first device run, complete the signing, pairing and Developer Mode setup.
   [Physical iPhone setup](ios-development.md#physical-iphone-signing-smoke-and-the-step-2-drill)
2. Use a test installation with no live clinical shift and no server configured. If you see
   an earlier synthetic shift, end it before starting. Use the fixture passes if the
   installation contains clinical work.
3. For **A**, clear launch arguments in **Product → Scheme → Edit Scheme → Run → Arguments**.
   Run the app. The board should say **Local core** and **Local only**.
4. Before recording, tap **Settings (gear) → Development connection**. In **Recording source**,
   set **Source** to **Synthetic speech**, then return to the board. This feeds the real
   recorder a sample without using the microphone. Set it again after any relaunch
   if you plan to record.

## A. Complete a shift in the phone’s persistent store

Use these two visits. Enter the complaints as shown so you can check the roster after relaunch.

| Room | Chief complaint |
| --- | --- |
| RM 9 | Synthetic ankle pain |
| RM 2 | Synthetic headache |

1. [ ] **Open a shift.** Confirm the board says **No open shift**. Tap **Start shift**.
   The board says **No patients yet** and offers **Add patient**.
2. [ ] **Create RM 9 without recording.** Open **Add patient**. With the complaint
   blank, both create buttons are disabled. Enter RM 9 and its complaint, then tap
   **Create only**. The board returns to **All**. RM 9 is **Registered**, with the
   complaint you entered and no active patient.
3. [ ] **Create RM 2 and open its consent.** Add RM 2 with **Create and record**. Its
   **Consent and mode** sheet opens over its chart and waits for your input. Tap
   **Use solo dictation**, then **Record** in the sheet's dock. The sheet closes and the top
   strip says **Recording RM 2**. Wait a few seconds before switching so the recorder has
   audio to save.
4. [ ] **Read a different chart during recording.** RM 2's chart is open under the strip.
   Its dock offers **Pause**. Return to the board and tap
   RM 9. Its chart opens and the strip still says **Recording RM 2**.
5. [ ] **Prepare a switch, then start it.** On RM 9’s chart, tap **Switch**. At
   standard text sizes, RM 9 starts selected in the sheet. At accessibility text
   sizes, tap RM 9 yourself. The sheet names the RM 2 recording that a switch will
   stop. Tap **Switch and record** while RM 9’s ambient consent is still **Unknown**.
   RM 9’s **Consent and mode** sheet opens and RM 2 keeps recording.
   Under **Ambient consent** tap **Declined**, then under **Mode** tap **Solo dictation**.
   RM 2's recording does not lock RM 9's mode. Confirm RM 2 still appears in the live strip
   and the dock says **Switch and record stops the RM 2 recording.**, then tap
   **Switch and record**. The sheet closes and the strip changes to **Recording RM 9**.
6. [ ] **Select without starting another recording.** After a few seconds, tap
   **Switch**, choose RM 2 and tap **Select only**. RM 2’s chart opens and
   the recording strip disappears. On RM 2’s **Consent and mode** sheet, look for
   **Stopped when you switched patients** beside **Resume**, then tap **Done**. Back on the board, RM 2 is **Active**.
   With a local-only install, saved audio should show **Waiting to upload**.
7. [ ] **Check filters and persistence.** Tap **Needs review** and **Signed**.
   Both show zero for these visits. Tap **All** and check both rows and their order.
   Close the app from the app switcher and reopen it from the home screen. The shift,
   rows, order and active patient are still there. The recording strip stays off.
8. [ ] **Open closeout from a filtered board.** Select **Signed**, then tap
   **Shift options → End shift**. Closeout still lists both visits under
   **Needs you before you leave** and shows **Signed 0** and **Unsigned 2**.
   **Counts from this iPhone** identifies the source of the counts. The processing
   count depends on the audio saved in the shift.
9. [ ] **Review and return.** Tap either outstanding row’s **Review note** link.
   The correct **Note** tab opens. Tap Back and confirm you return to closeout
   with both visits still listed.
10. [ ] **End and verify.** Tap **End shift with 2 unsigned notes**. The board says
    **No open shift** and offers **Start shift**. Close and reopen the app from the
    home screen again. It still says **No open shift**.

## B. Check board and switch states with sample data

For each row, enter `-ErNoteFixture` and the fixture name as separate enabled
launch arguments in Xcode’s **Run → Arguments** tab. Stop and rerun from Xcode to
reset the sample data between scenarios. The board says **Synthetic preview**.
These fixtures use in-memory data and simulate recording and sync states.
Use an unshared copy of the scheme if you want to keep the fixture arguments
between runs without changing the checked-in scheme.

| Check | Fixture | Steps and expected result |
| --- | --- | --- |
| [ ] Empty board and switcher | `emptyShift` | Confirm **No patients yet** and **Add patient**. Create one synthetic visit. Open **Switch patient**, choose the visit and tap **Select only**. On that chart, tap **Switch**. The sheet says **Nobody to switch to** and offers **Add patient**. |
| [ ] Filters and row states | `fivePatients` | Confirm **All 5**, **Needs review 2** (RM 12 and RM 3), and **Signed 1** (Hall 2). Check that **Recording RM 7** stays pinned through all filters. Return to **All** and verify the original order, room labels, complaints, phase badges and status lines. |
| [ ] Switch selection and locked notes | `fivePatients` | Open **Switch patient** from the board. Check **Recent** before the other patients and confirm RM 7 is excluded. Tap RM 4 and confirm RM 7 keeps recording until you choose an action. Choose Hall 2 and confirm **Select only** is available while **Switch and record** is disabled with a reason. |
| [ ] Processing | `processing` | Confirm **5 patients · 3 processing**. Check **Awaiting transcript** on RM 7, **Waiting to upload** on RM 4 and **Awaiting merge** on RM 12, each with a pipeline bar. |
| [ ] Offline add and validation | `offlineQueue` | Confirm **Server unreachable**, **11 changes queued**, a last-sync time and the recording strip above the banner. Select **Signed**, then open **Add patient**. Check the save-to-phone notice and that whitespace alone keeps both buttons disabled. Enter a synthetic complaint, leave Room blank and tap **Create only**. Verify the new row has a fallback patient label, the filter returns to **All**, and RM 7 keeps recording. |
| [ ] Other sync notices | `networkBlocked`, `signInNeeded`, `syncConflict` | Relaunch each fixture separately. Expect **Network blocking the server**, **Sign in to resume syncing**, and **1 change needs review**, respectively. Verify the notices appear below the live strip. |
| [ ] Interrupted recording | `interrupted` | Open **Switch patient**, then choose RM 4. Both actions are blocked. Tap **Open RM 7** and verify its dock offers **Recover recording**. |
| [ ] Recording still stopping | `stopping` | Open **Switch patient** and choose RM 4. The sheet explains that RM 7 has not finished stopping. **Select only** is available and **Switch and record** is disabled. |
| [ ] Failed switch-and-record | `storageLow` | Choose RM 4 and tap **Switch and record**. An alert identifies RM 4 as not recording, RM 7 as stopped and low storage as the reason. |

To check the form’s length limits, paste 1,025 ASCII characters into Chief complaint
or 129 ASCII characters into Room. The relevant field shows an error and save stays
disabled until you shorten it. The limits are 1,024 and 128 UTF-8 bytes.

The fixtures need no server, so the sync banners omit **Try again**. Actual retry
and upload testing runs separately against the local server stack. [Phone sync and recording drills](ios-development.md#the-phone-t15)

## C. Check end-shift closeout with sample data

Use the same fixture launch steps. Open **Shift options → End shift** on each board.
For repeated closeout checks, you can add `-ErNoteOpenCloseout` as a third launch
argument to open closeout directly.

| Check | Fixture | Steps and expected result |
| --- | --- | --- |
| [ ] Outstanding and done | `processing` | Select **Signed** before opening closeout. Expect **Signed 1**, **Unsigned 4**, **Processing 3**. Expect RM 7, RM 4, RM 12 and RM 3 under **Needs you before you leave**, each with its status. Hall 2 is under **Done**. Open a review row, go Back and check **End shift with 4 unsigned notes**. Processing can overlap the signing totals. |
| [ ] Offline with live recording | `offlineQueue` | Look for **Counts from this iPhone** and **11 changes queued**. Open RM 4’s **Review note**, then go Back. **Recording RM 7** stays visible throughout. The end action warns that ending stops the RM 7 recording. Tap **End shift with 4 unsigned notes** and confirm the board says **No open shift** with the live strip gone. |
| [ ] All signed | `closeoutComplete` | Expect **Signed 5**, **Unsigned 0**, **Processing 0**, an all-clear message and five rows under **Done**. Tap **End shift** and confirm the board says **No open shift**. |
| [ ] Empty shift | `emptyShift` | Expect all counts at zero and **No patients on this shift**. **End shift** returns to the board with no open shift. |
| [ ] Recover from closeout | `interrupted` | RM 7’s outstanding row says **Recording interrupted**. Tap **Open recording** and confirm RM 7’s dock offers **Recover recording**. |
| [ ] Save failure | `closeoutFailure` | Scroll down, then tap **End shift with 4 unsigned notes**. Closeout stays open and brings **The local store could not be read or saved.** into view. The action is available again. |

## D. Check appearance, Dynamic Type and VoiceOver

1. [ ] **Light and Dark.** Run `fivePatients` and `offlineQueue`. In each appearance,
   visit the board, Add patient, Switch patient and End shift. Check that labels and
   status symbols remain readable. If necessary, reset the app’s appearance override
   to **Match iPhone** under **Settings (gear) → Component gallery → Appearance**.
2. [ ] **Largest text.** On the phone, go to **Settings → Accessibility → Display &
   Text Size → Larger Text**, turn on **Larger Accessibility Sizes** and move the
   slider to the end. Repeat the `offlineQueue` pass. In closeout, scroll through all
   three counts, the sync details and the review rows. The recording name, stop warning
   and end action stay readable while you scroll. In both sheets, scroll to reach
   any secondary action.
3. [ ] **VoiceOver.** On the board, switch filters and listen for the counts and the
   active patient. At large text sizes, check that the board’s sync notice is read
   once. In the switcher, listen for the selected row and the reason an action is
   disabled. In closeout, confirm the unsigned count and recording consequence are
   spoken before ending.
4. Restore your preferred appearance, text size and VoiceOver settings. Remove the
   fixture arguments from the Xcode scheme before your next persistent-store run.

## Record the result

Log each pass, failure or skipped check with the date, iPhone model, iOS version,
Xcode version, commit and whether you had uncommitted changes. For a failure,
record the step number, the fixture or real-store mode, what you expected and what
the phone showed. [Device evidence](ios-development.md#device-evidence)
