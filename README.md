# CokacRecorder

> Formerly QuickRecord (the PRD's working title). The source folder and module names (`Sources/QuickRecord`, `QuickRecordCore`) are internal and keep the old name.

A macOS menu bar app: one global shortcut starts a screen recording, and the same shortcut ends it and copies the MP4 to the clipboard as a **file object**. Requirements follow `../QuickRecord_PRD.md` (v1.0).

> **Status: P0 implementation draft. Builds on macOS; real-world behaviour not yet verified**
> The full build, app target included, succeeds on macOS (Xcode, macOS SDK 27.2), and the automated tests pass. Recording, the shortcut and pasting have not been run end to end yet. See “Verification” below.

## Layout

```text
CokacRecorder/
├── Package.swift                 # SwiftPM: QuickRecordCore (+ tests); on macOS also the CokacRecorder app target
├── project.yml                   # XcodeGen spec → CokacRecorder.xcodeproj
├── scripts/
│   ├── build-app.sh              # builds and signs CokacRecorder.app with SwiftPM
│   ├── make-dmg.sh               # Developer ID signing, DMG, notarization, download page update, release commit
│   └── signing.env.example       # example local signing settings (signing.env is git-ignored)
├── Sources/
│   ├── QuickRecordCore/          # Foundation only (builds and tests on macOS and Linux)
│   │   ├── Models/               # RecordingState, RecordingItem, AppSettings, KeyCombo
│   │   ├── Recording/            # RecordingCoordinator (state machine), service protocols, errors
│   │   ├── Policies/             # hotkey repeat gate, output size, display choice, file names, retention, keystroke display (Keystrokes)
│   │   └── Storage/              # RecordingStore (moving, recording and cleaning up files)
│   └── QuickRecord/              # the macOS app
│       ├── App/                  # main, AppDelegate, menu bar (StatusItemController)
│       ├── Services/             # ScreenRecording, Hotkey, Permission, Clipboard, Feedback, SystemEvent, click and key display (MouseIndicatorOverlay)
│       ├── Features/             # settings (General/Shortcut/Recording/Storage), onboarding, alert window (low disk space)
│       └── Resources/            # Info.plist (LSUIElement), entitlements
└── Tests/QuickRecordCoreTests/   # core tests
```

The services follow PRD 6.2, but every piece of logic that can be tested lives in `QuickRecordCore`. The coordinator depends only on protocols such as `ScreenRecording`, `VideoValidating` and `ClipboardWriting`: tests inject fakes, the app injects the real implementations.

## Requirements

- macOS 15 or later (uses `SCRecordingOutput`)
- Xcode 16 or later (macOS 15 SDK, Swift 6 toolchain)
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) (to work in an Xcode project)

## Build and run

> For just the steps, see [`BUILD_AND_RELEASE.txt`](BUILD_AND_RELEASE.txt): development builds, version bumps, making the DMG and troubleshooting, in one file.

### Option A: scripts (no Xcode project)

```bash
cd CokacRecorder
swift test                                  # core tests
scripts/build-app.sh                        # build/CokacRecorder.app (ad-hoc signed)
open build/CokacRecorder.app
```

Always launch the app with `open` (or from Finder). If you run `build/CokacRecorder.app/Contents/MacOS/CokacRecorder` directly in a terminal, macOS checks the Screen Recording permission against the terminal app (iTerm, Terminal) instead of CokacRecorder, and CokacRecorder never appears in the permission list.

During development, sign with a fixed identity. The Screen Recording permission is tied to the code signature, and an ad-hoc signature changes on every build, so the permission is asked for again each time. The scripts read the certificate name from `scripts/signing.env`, which git ignores. The first run of `scripts/make-dmg.sh` creates it from what it finds in the keychain; you can also write it yourself (see `scripts/signing.env.example`, and section 0 of `BUILD_AND_RELEASE.txt` for making a certificate).

```bash
scripts/run.sh      # quit → build → register the app → (reset permissions if ad-hoc) → launch
```

With a certificate, permissions survive rebuilds. If System Settings shows the app as allowed but the app says it has no permission, that permission belongs to an earlier build with a different signature. Reset it with `KEEP_PERMISSION=0 scripts/run.sh`, then allow it again: menu “Start Recording” → “Open System Settings” → turn on CokacRecorder → “Quit & Reopen”.

### Option B: Xcode

```bash
brew install xcodegen
cd CokacRecorder && xcodegen generate
open CokacRecorder.xcodeproj                  # set the Team in Signing & Capabilities, then Run
```

Opening `Package.swift` directly in Xcode runs the core tests (⌘U). The app target run that way is not a .app bundle (no Info.plist), so notifications are off and the Dock icon behaves differently. Use A or B to run the app.

### Release (PRD 11, step 4)

```bash
scripts/make-dmg.sh
```

`scripts/ensure-signing.sh` prepares signing and notarization: it finds the Developer ID Application certificate in the keychain and, if the notary profile `cokacrecorder-notary` is missing, asks once for the Apple ID and an app-specific password and stores them. What it finds is written to `scripts/signing.env`.

The build is a universal binary (arm64 + x86_64) with the Hardened Runtime, packed into a DMG and notarized. The bundle ID `com.cokac.CokacRecorder` is provisional; change it in both `Info.plist` and `project.yml`.

## Download page (GitHub Pages)

https://kstost.github.io/CokacRecorder/ — the download page is `index.html` at the repository root (a single file, no external resources, Korean/English/Japanese/Chinese chosen automatically), plus `assets/` and `downloads/`. GitHub Pages serves the root of the `main` branch, and `.nojekyll` turns off README rendering. The DMG to ship sits under the unversioned name `downloads/CokacRecorder.dmg`; its version, size and SHA-256 are in `downloads/release.json`, which the page reads. `scripts/make-dmg.sh` writes both and commits them as `Release <version> (build <build>)`, so a release needs no change to `index.html`, only `git push` (`BUILD_AND_RELEASE.txt` 2-(5), 2-(6)).

## Languages

The UI is in Korean, English, Japanese and Simplified Chinese. At launch the app picks the first supported language from the macOS preferred languages (System Settings › General › Language & Region, per-app languages included), and English if there is none. Each string is written in every language in the code with `L(ko:en:ja:zh:)` (`Sources/QuickRecordCore/Models/Localization.swift`).

## App icon

`Sources/QuickRecord/Resources/AppIcon/AppIcon-1024.png` is an image made at the owner's request with Codex's image generation, with the surrounding noise removed and fitted to the macOS icon grid (1024 px canvas, 824 px rounded square). `scripts/build-app.sh` turns it into `AppIcon.icns` with `sips` and `iconutil` at build time. The Xcode project (project.yml) does not use the icon yet.

## Permissions

| Permission | Needed | Notes |
|---|---|---|
| Screen & System Audio Recording | Required | Explained in onboarding or at the first recording. May need an app restart to take effect (onboarding has a “Restart” button) |
| Accessibility | Not needed | The shortcut is registered with Carbon `RegisterEventHotKey`, which works without it |
| Input Monitoring | Only for the keystroke display | Requested at launch and when Settings › Recording › “Show keystrokes” (on by default) is turned on. Keys come from a listen-only event tap; without the permission the keys are left out and recording goes on. The shortcut does not need it |
| Notifications | Optional | Requested only when completion notifications are on |
| Microphone | Optional | Requested only when Settings › Recording › “Record the microphone” is on (off by default). Includes the `com.apple.security.device.audio-input` entitlement for the Hardened Runtime |

Pressing the shortcut without the permission does not start a recording; it opens a window explaining the permission. That window takes focus.

## Where recordings are saved

```text
~/Library/Application Support/CokacRecorder/
├── Recordings/     # validated MP4s (this path is what goes on the clipboard)
├── InProgress/     # files being recorded; moved to Recordings/ only after validation
└── history.json    # recent-recording metadata (stores file names, not paths)
```

File names look like `CokacRecorder_2026-12-15_10-38-21_A1B2.mp4`. The menu’s “Open Recordings Folder” and Settings › Storage open the folder.

Settings › Storage › Location › “Change…” picks a folder for finished MP4s.
- Files go straight into the chosen folder, with no subfolder. Files being recorded (`InProgress/`) and the history stay in Application Support. The history of a chosen folder is kept per folder in `History/<path hash>.json`, so choosing the folder again brings back pins and durations.
- In a chosen folder only MP4s starting with `CokacRecorder_` are treated as recordings, and automatic cleanup works on those files only.
- Changing the folder does not move earlier recordings; they stay where they were. The folder can’t be changed while recording or saving.
- If the chosen folder is missing at launch (an external drive was ejected, say), recordings go to the default folder and Settings shows a warning. If the folder disappears during a recording, the file stays in `InProgress/` and is recovered at the next launch. The app never creates the chosen folder itself.
- Free disk space is checked on both the Application Support side and the chosen folder’s side, and the smaller value counts.

## How it works

Two more global shortcuts, both on by default:

- `⌃⌥⌘F` opens the recordings folder in Finder from any app, with the newest recording selected and Finder brought to the front, the same as “Open Recordings Folder” in the menu. With no recording in the folder, the folder just opens.
- `⌃⌥⌘C` copies the last video to the clipboard again, the same as “Copy Last Video Again” in the menu; a beep when there is no recording yet.

Settings › Shortcut changes all three shortcuts and turns these two on or off (`ShortcutAction` in `QuickRecordCore/Models/Shortcuts.swift`). The menu shows each one next to its item while it is on. If another app already holds a combination, Settings says so and only the menu item works.

1. Pressing the shortcut (default `⌃⌥⌘R`) checks the permission, the storage limit and free disk space (the configured floor + 1.2 GB, 1.5 GB by default).
2. The display under the pointer is chosen and kept until the end. If the pointer is off every screen, the nearest display is used, then the main display.
3. `SCRecordingOutput` records the MP4. The codec is H.264 by default (HEVC can be chosen in Settings); on a Mac without HEVC support, choosing HEVC still records H.264. `SCRecordingOutput` takes only the codec and file type; macOS decides the bitrate. The state turns to recording once the `recordingOutputDidStartRecording` callback arrives.
4. Pressing it again calls `stopCapture()` and waits for the `recordingOutputDidFinishRecording` callback (20-second limit).
5. The file is validated: larger than zero bytes, playable with `AVURLAsset`, with a video track and a duration above zero. If it passes, it moves to `Recordings/` and an `NSURL` is written to `NSPasteboard`.
6. The menu bar shows a check mark for 2 seconds, with a sound and a notification depending on Settings.

If any step fails, the clipboard is left as it was, and a warning icon and the cause are shown. The cause stays at the top of the menu until the next recording starts.

| Situation | Behaviour |
|---|---|
| Shortcut pressed while preparing or saving | Ignored with a beep. Key auto-repeat is ignored too: a press counts only after the previous one was released (no timing) |
| Free disk space drops below the configured floor while recording (Settings › Storage, 100 MB–100 GB, 300 MB by default) | Stops automatically and copies only a valid file. A window shows the space left, the floor, the disk and what was saved |
| Sleep, screen lock, user switch | Stops and finishes a valid file. Does not resume. If it happens while the recording is still starting, the recording stops as soon as it has started |
| The display being recorded is disconnected | Stops and copies only a valid file; the notification gives the reason |
| Quitting the app while recording | Confirmation: “Save and Quit / Cancel” |
| Next launch after a forced quit | Files in `InProgress/` are validated; valid ones are added as “(recovered)” (not copied), unplayable ones are deleted. A valid file that can’t be moved yet (folder full, unwritable or gone) stays in `InProgress/` for the next launch |
| Copying to the clipboard fails | The file is kept; the menu offers “Copy Last Video Again” |
| The file to copy has been deleted | Explains, refreshes the list, leaves the clipboard as it was |

**Retention:** recordings older than 7 days are removed, then the oldest go until the total is below 5 GB. Pinned recordings, the one on the clipboard now and any copied within the last hour are left out of cleanup. When the clipboard can’t be read, the last copied recording is left out too. If the protected recordings alone exceed the limit, new recordings are refused.

## Overlays in the video

While recording, a transparent window over the screen (`MouseIndicatorOverlay`) draws the input into the video. It ignores the mouse and never takes focus.

- **Mouse and trackpad gestures** (Settings › Recording › “Show mouse and trackpad gestures”, on by default, only while the cursor is shown): a press springs a circle in and sends out a ripple, one per click of a double or triple click; a drag leaves a comet-like tail (a smooth ribbon, wide at the cursor, over a fainter line of the whole path, with a dot where it started); a drop bursts a green ring and puts an arrowhead at the end of the path. Middle, Back and Forward buttons are named. Scrolling (with its direction), pinch to zoom, rotate, smart zoom and swipe show a purple badge under the pointer, and a force click changes the word and ripples again. Each step has its colour (press yellow, drag blue, drop green, other gestures purple) and a word next to the pointer that pops in and follows it. Mouse and trackpad events come from a global monitor, which needs no extra permission. The pure parts (names, scroll direction, trail geometry) are in `QuickRecordCore/Policies/PointerGestures.swift`.
- **Keystrokes** (Settings › Recording › “Show keystrokes”, on by default): typed characters join in one cap; shortcuts and Return, Tab, Delete, Esc, arrows and F-keys each get their own cap. ⌘ ⌃ ⌥ show the moment they go down, and the last cap stays pressed in while keys are held. Position (21 steps on each axis) and text size (12–48 pt) can be chosen. Needs the Input Monitoring permission (see “Permissions”). The display rules are in `QuickRecordCore/Policies/Keystrokes.swift`.

## Where the PRD was made concrete or interpreted

- **Default resolution:** “up to 1920×1080”. Keeps the aspect ratio, never upscales, rounds to even pixels. Portrait displays get a 1080×1920 box. “Original” is scaled down to the codec’s limit (H.264 4096×2304, HEVC 8192×4320).
- **Default codec:** H.264 (PRD 5.2). HEVC was the default for a while to make files smaller, but HEVC files actually came out larger, so it went back to H.264 (decided 2026-12-15): macOS decides the bitrate. Settings saved while HEVC was the default are not carried over (`videoCodecV2` key). HEVC is for recording sources larger than 4096×2304 at full size.
- **`failed` state:** a failure moves to `failed`, which returns to `idle` after 5 seconds. A new recording can be started with the shortcut right away, even in `failed`.
- **Shortcut conflicts:** registered with `kEventHotKeyExclusive`, so a combination another app already uses fails. If a new key fails to register, the previous one is registered again. ⌘ or ⌃ is required (F1–F20 may stand alone), and shortcuts macOS reserves are refused. No two of the app’s shortcuts can be the same, turned-off ones included. Settings saved before the folder and copy shortcuts existed keep their recording shortcut: if it was ⌃⌥⌘F or ⌃⌥⌘C, that shortcut is turned off instead.
- **Windows left out of the recording:** the app’s own windows (Settings, onboarding, alerts, About) are left out, including ones opened during a recording: the stream’s filter is updated when one appears, so it can show for a moment before that. The menu bar icon belongs to the app, so it doesn’t appear in the video either. The click and key display window is not left out, since it has to be in the video (windows are excluded one by one, not the whole app).
- **Cleanup grace period:** “don’t delete right away” was set as “protected for 1 hour after copying”.
- **Notification text and UI:** written in Korean, English, Japanese and Simplified Chinese (see “Languages”).

## Verification

### Run

- macOS (Apple Silicon, Xcode, macOS SDK 27.2) `swift test`: build including the app target succeeded, the 63 tests of that time passed (2026-12-15)
- Linux (Swift 6.4.3) `swift test`: the 63 tests of that time passed. Run 3 times serially and once in parallel, with no failures.
  - State machine: the normal order (preparing → recording → finalizing → idle), input ignored while preparing or saving, start and finish timeouts, cancelling a start that finished late, ignoring stop callbacks from an earlier session
  - Failure paths: no permission, failed validation, zero-byte file, output failure, low disk space, storage limit exceeded. None of them changes the clipboard
  - Interruptions: display disconnected, lock (also while still starting), no length limit, low disk space while recording
  - Clipboard: auto-copy off, copying again after a failure, copying a deleted file again
  - Retention: cleanup by age and size, pinned and clipboard protection, cleanup after protection ends
  - Other: 50 recordings in a row (at most one session at a time, no duplicate file names), saving on quit, recovery after a forced quit
  - Policies: shortcut gate, key combination validation, size calculation (Retina, ultrawide, portrait, 5K, aspect ratio), display choice (edges, negative coordinates, off screen), file names, settings defaults and correction, storage

### Not run: unverified (needs a real Mac)

| Item | Status |
|---|---|
| Building and launching the .app with `scripts/build-app.sh` | **Unverified** |
| ScreenCaptureKit recording → MP4 → playback in QuickTime | **Unverified** |
| Global shortcut (while using other apps, focus kept) | **Unverified** |
| Pasting the MP4 in Finder with ⌘V | **Unverified** |
| Retina, external and portrait displays, display disconnect | **Unverified** |
| Sleep, lock, permission revoked | **Unverified** |
| PRD 9 performance targets (150 ms feedback, 1 s start, 2 s copy, idle CPU and memory) | **Not measured** |
| Developer ID signing, notarization, DMG | Confirmed (2026-12-15, `scripts/make-dmg.sh`: notarization Accepted, staple succeeded, `source=Notarized Developer ID`) |
| Installing and running the DMG on another Mac | **Unverified** |

### Pasting into other apps (PRD 10.1)

CokacRecorder’s part ends with putting a file URL on the clipboard. Whether the target app accepts the file as an attachment, or analyses the video, is a separate matter and has not been checked yet.

| Target app | Version | ⌘V attachment | Fallback | Checked |
|---|---|---|---|---|
| Finder | | Unverified | – | |
| Codex Desktop | | Unverified | Drag / attach file | |
| ChatGPT (macOS app) | | Unverified | Drag / attach file | |
| ChatGPT (web, Safari/Chrome) | | Unverified | Drag / attach file | |
| Slack / messengers | | Unverified | Drag / attach file | |

## First checks on macOS (technical validation)

1. `scripts/build-app.sh` → `open build/CokacRecorder.app`
2. First launch: onboarding → allow the permission → restart
3. In another app, press `⌃⌥⌘R` twice → notification → ⌘V in an empty Finder window → play in QuickTime
4. Fill in the compatibility table above with real versions
5. Lock the screen and disconnect an external display while recording
6. Check the `subsystem:com.cokac.CokacRecorder` log in Console.app

## Known limits and cautions

- **Recording permission re-check:** macOS 15 periodically asks again whether to allow screen recording apps. If that prompt appears the moment the shortcut is pressed, the start can hit the 10-second limit and fail. Allow it and press again.
- **Sound:** system sound is recorded by default (no extra permission). The microphone is recorded only when turned on in Settings. CokacRecorder’s own sound effects are not recorded. Both go into the MP4 as AAC.
- **What is recorded:** window and area recording are not supported (P1).
- **Launch at login:** Settings › General › “Open at login” (off by default, `SMAppService.mainApp`). The registered app path is what launches, so turn it on from the copy installed in `/Applications`.
- **Save location:** can be changed in Settings › Storage (see “Where recordings are saved”). If the chosen folder is synced, such as iCloud Drive, the recordings are synced with it.
- **Recording indicators:** while recording, CokacRecorder’s menu bar icon turns red and macOS shows its own recording indicator. The macOS indicator is system behaviour that the app does not control, and a full menu bar can hide the icon. The menu shows the elapsed time and the size written so far (`SCRecordingOutput.recordedFileSize`); Settings › General can also show either next to the icon (both off by default, since a wider item is more easily hidden).
- **Logs:** the app does not itself write file paths or video content to the log. System errors are logged as they are, as public (`String(describing: error)`), so a file path inside an error object can appear in the log.
- **Keystroke display:** what is typed while recording goes into the video as it is. Keys that macOS handles as secure input, such as in password fields, are not passed to event taps and usually don’t show, but fields that don’t use secure input are an exception.

## License

CokacRecorder is released under the [MIT License](LICENSE). Copyright (c) 2026 Seungtae Kim.

## Disclaimer

THIS SOFTWARE IS PROVIDED “AS IS,” WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE, AND NON-INFRINGEMENT.

IN NO EVENT SHALL THE AUTHOR, COPYRIGHT HOLDERS, OR CONTRIBUTORS BE LIABLE FOR ANY CLAIM, DAMAGES, OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT, OR OTHERWISE, ARISING FROM, OUT OF, OR IN CONNECTION WITH THE SOFTWARE OR THE USE OF THE SOFTWARE.

This includes, but is not limited to:

- Data loss or corruption
- System damage or malfunction
- Security breaches or vulnerabilities
- Financial loss
- Direct, indirect, incidental, special, punitive, or consequential damages

The user assumes full responsibility for all consequences arising from the use of this software, whether such use was intended, authorized, or foreseeable.

**ALL RISKS ASSOCIATED WITH USE ARE BORNE BY THE USER.**
