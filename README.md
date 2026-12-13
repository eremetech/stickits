# Stickits

Stickits is a native macOS menu-bar app for desktop notes. Write a paragraph, turn it into a checklist, and give individual tasks deadlines or notifications. Pin the notes you want to keep visible as you switch apps.

<img src="docs/desktop-note.png" width="326" alt="A pinned desktop note with dated tasks, an alert, an overdue task and a completed count">

## Install

Requires macOS 15 or later on Apple silicon or Intel.

1. Open the [latest GitHub release](https://github.com/eremetech/stickits/releases/latest) and download the `Stickits-…-macOS.dmg` asset.
2. Open the disk image, drag **Stickits** to **Applications**, and launch it. The note icon in the menu bar opens your notes and settings.
3. The app is ad-hoc signed. If macOS asks for approval after the first launch attempt, use **System Settings → Privacy & Security → Open Anyway** and confirm. Managed Macs may restrict this option. [Apple’s first-launch guide](https://support.apple.com/en-us/102445)

The accompanying `.sha256` file lets you verify the download. In the download folder, run `shasum -a 256 -c Stickits-0.2.0-macOS.dmg.sha256`.

## Use your notes

| Action | How |
| --- | --- |
| Create or find a note | Use the menu-bar note icon. Press ⌘N while editing to create another. |
| Rename, move, or collapse | Choose **Rename** in the note’s ••• menu. Drag the title strip to move it. Double-click the strip to collapse or expand. |
| Collapse to a desktop icon | Choose **Desktop icon** or **Title bar** in **Settings → Desktop → Collapse notes into** or in the note’s ••• menu. New installations use desktop icons. Double-click the note header to collapse. Drag its icon to move it, then double-click to reopen at the original size. |
| Choose an icon or completion mark | Open **••• → Customize icons…** on a note. Choose **Desktop icon** or **Done mark**, then pick a symbol, type or paste an emoji, or import a picture. The Mac keeps a small local copy. **Reset** restores the default for that choice. |
| Keep a note on top | Click its pin. In Settings, choose the current desktop, all desktops, or all desktops including supported full-screen apps. |
| Start a checklist | Place the cursor in a paragraph, then choose **Toggle checklist** in the ••• menu or press ⇧⌘L. Return creates another task. Return on an empty task resumes prose. |
| Reopen a task | Click **Show** next to the completed count below the open tasks, then click the task’s checkbox. It returns to its original position. |
| Format text | Select text and choose **••• → Format text** for font, size, emphasis, and ink color. |
| Color a note | Choose a color in **••• → Note color**, or **Choose Color…** for any color. New notes use Graphite in both light and dark appearance. Select System to follow the Mac’s appearance. |
| Set a deadline or alert | Point at a task and click its calendar or bell, or click an existing date or alert. A deadline and a local notification can be set independently. A past-due date turns red. When an alert fires while Stickits is running, its note or collapsed icon briefly pulses. Reduce Motion uses a steady outline. Click the macOS notification to reveal the task. |

Notes autosave on this Mac in `~/Library/Application Support/org.stickits.desktop/`. **Open Stickits at login** restores your notes when you sign in. Pending local notifications are scheduled with macOS and follow system notification and Focus settings.

## Connect a task list

Open **Stickits Settings → Task accounts**, connect a service, and choose a default list. You can override the destination for new tasks in a note’s ••• menu. Assign a deadline to sync a task. A linked task stays in its original list when the default changes.

| Service | Where the task appears | Setup |
| --- | --- | --- |
| iCloud | Apple Reminders and the **Scheduled Reminders** calendar when enabled | Enable iCloud Reminders on the Mac, click **Choose lists**, allow Reminders access, and select an iCloud list. Other writable EventKit reminder lists are also available. |
| Google | Google Tasks and the **Tasks** calendar when enabled | Connect the Google account in Settings and select a task list. Google exposes the due day through its API. Stickits keeps the notification time locally. |
| Outlook | Microsoft To Do and the **To Do** pane in Outlook’s My Day | Connect a personal Microsoft account or a work/school account with To Do access and choose a list. |

Only linked task titles, deadline dates, completion state, and a per-task identifier go to the selected service. Note bodies, formatting, and notification times stay local. The app checks for changes while running, on activation, and after edits. It retains pending changes offline. Completing or reopening a linked task works from either side. Removing a deadline in Stickits removes its linked provider task. Deleting a provider task keeps the local checkbox and clears its deadline.

[Apple Reminders in Calendar](https://support.apple.com/guide/reminders/create-reminders-in-calendar-remn2ff3b312/mac) · [Google Calendar tasks](https://support.google.com/calendar/answer/9901136) · [Outlook My Day](https://support.microsoft.com/en-gb/outlook/calendar/use-my-day-with-to-do-in-outlook)

### Register desktop sign-in for a build

The local app and Apple Reminders work immediately. A distributor needs Google and Microsoft application registrations for browser sign-in. Builds without a configured client ID accept one in the connect dialog. Each account has its own Keychain entry for tokens.

- **Google.** Enable the Google Tasks API in a Google Cloud project, configure the OAuth consent screen, and create a **Desktop app** OAuth client. Use the client ID and, if the registration requires one, its desktop client secret in the connect dialog. Add test users during development and complete Google’s public consent/verification process for broad distribution. Stickits uses PKCE, an ephemeral IPv4 loopback redirect, and the Google Tasks scope. [Google desktop sign-in](https://developers.google.com/identity/protocols/oauth2/native-app)
- **Microsoft.** Register a public client in Microsoft Entra ID for organizational and personal Microsoft accounts. Add a **Mobile and desktop applications** redirect URI of `http://localhost` and delegated Microsoft Graph permission `Tasks.ReadWrite`. Stickits requests `offline_access` and uses PKCE. Use the application (client) ID in the connect dialog. Organizational policy may require administrator consent. [Microsoft desktop app registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-registration)

Set the repository Actions variables `STICKITS_GOOGLE_CLIENT_ID` and `STICKITS_MICROSOFT_CLIENT_ID` to preconfigure release builds. If your Google desktop registration requires the desktop client secret, set the Actions secret `STICKITS_GOOGLE_DESKTOP_KEY` as well. This installed-app credential is embedded in the distributed app and can be extracted. Use only a Desktop client. The packaging script accepts environment variables of the same names. Keep account refresh tokens out of the repository.

## Build and test

Open `Stickits.xcodeproj` in Xcode 16 or newer, select the shared **Stickits** scheme, and run on My Mac. The project uses Apple frameworks and has no third-party package dependencies.

```sh
xcodebuild -project Stickits.xcodeproj -scheme Stickits \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  -parallel-testing-enabled NO test
bash scripts/package.sh
```

The package script builds both architectures, verifies the app signature and disk image, and writes the DMG and checksum to `build/release/`. To publish from a GitHub repository, set the app marketing version and push a matching tag such as `v0.2.0`. The release workflow runs the tests and attaches both files to the tag’s GitHub Release.

For a release check with real accounts, create a dated task for each service, edit its date and completion remotely, and reopen it in Stickits. Disconnect during a save and check for a single task after reconnecting. Check notification delivery with the app quit and click the banner to reveal the task. Check pinning across Spaces and full-screen apps, disconnect an external display, and install the downloaded DMG on a clean Mac.

## License

MIT. See [LICENSE](LICENSE).

