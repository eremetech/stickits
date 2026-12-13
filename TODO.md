# Stickits release checks

## Verified for 0.2.0 on December 13, 2026

- All 17 native tests passed. They cover Settings selection, single- and double-click behavior, collapsed geometry, Graphite defaults, artwork persistence, and provider requests with simulated accounts.
- A real run-loop timer fired for a rescheduled task and applied the reminder outline to a collapsed note. Cancelled and completed tasks stayed quiet.
- Built the universal DMG and verified its signature, architectures, and disk image. Opened a store from the published 0.1.0 app with the packaged 0.2.0 app. The title, checklist, completion state, and window frame survived the upgrade.

## Verified on December 12, 2026

- All nine native tests passed, including opening, editing, and deleting a note, and expanding a note after its saved display disappears. The test host exited cleanly.
- Mounted the local release DMG read-only, copied the app to a temporary Applications folder, checked its ad-hoc signature and both architectures, and launched it with an isolated note store.
- Quit and relaunched the packaged app. Window Server confirmed the pinned, collapsed title strip at the expected size. The on-disk store retained the note’s expanded frame, paper color, rich text, checklist order, and completion state.
- Used another app’s full-screen Space to check both pin modes. The pinned note stayed out of full screen by default and appeared above the other app when the setting was enabled.

## Still needs a live check

- On a clean Mac, download the published DMG in a browser, verify the checksum, drag the app to Applications, and exercise the first-launch approval. Physically disconnect an external display with a note on it.
- Grant notifications, schedule an alert, quit Stickits, and click the delivered notification. Confirm the right task opens in a collapsed note. Also check rescheduling and cancellation. The automated tests cover notification request construction.
- Use dedicated iCloud, Google, and Microsoft test accounts to verify list selection, date and completion changes in both directions, and offline recovery. The existing Google and Microsoft tests use simulated provider responses.
- To bundle Google and Microsoft sign-in registrations for all users, configure the GitHub Actions settings in the README before building a subsequent release. The connect dialog accepts a client ID in builds without a bundled registration.
