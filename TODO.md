# Stickits handoff · December 10, 2026

The native app, Xcode project, eight tests, MIT license, installation guide, and GitHub release workflow are in this repository. The app implements desktop notes, pinning, collapse, rich text, checklists, notifications, and task adapters for Apple Reminders, Google Tasks, and Microsoft To Do.

## 1. Fix the test-host crash first

- [x] The teardown crash is fixed. `NoteWindow.detach()` resigns the editor, replaces the SwiftUI host with an empty view, removes it, and closes the window before SwiftData can reset the note. Quit and delete both use that path. `discardNote` is the shared delete sequence.
- [x] `testDeletingAnOpenNoteDetachesTheEditor` types into the open editor, deletes the note, then runs the main loop. Window tests keep the in-memory container alive until after detach and that loop.
- [x] The README test command passed all eight tests on December 10, 2026. `build/tests.log` contains no fatal error, and the host did not restart.

## 2. Verify the app on macOS

- [ ] Quit and relaunch the release app with a mixed-format note. Check task order, formatting, window position, pin state, and collapsed size. Test pinning across real Spaces and full-screen apps, and check that notes remain reachable after unplugging a display.
- [ ] Schedule a notification, quit Stickits, and click the delivered notification. Verify that it opens the right task in a collapsed note. Check rescheduling and cancellation after completion. The automated test covers request construction.
- [ ] Exercise all three providers with test accounts. Configure Google and Microsoft desktop OAuth registrations using the README. Verify browser sign-in, list selection, date changes, completion and reopening from both sides, and recovery after an interrupted save. The automated provider tests use simulated responses. No live account verification has been performed.

## 3. Package and publish

- [x] Rebuilt after the teardown fix. `build/release/Stickits-0.1.0-macOS.dmg` is a universal ad-hoc signed image with a matching `.sha256`.
- [ ] Download or transfer the fresh DMG to a clean Mac, verify its checksum, drag the app to Applications, follow the documented first-launch approval, and create a note without Xcode.
- [ ] The initial commit is `8c6a71b` on `master`. Choose and configure the GitHub remote, and set the OAuth registration variables described in the README. When ready to publish, push the source and the matching `v0.1.0` tag. Verify that the release workflow attaches the DMG and checksum. The local repository has no remote yet.
