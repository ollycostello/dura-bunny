# dura-bunny app plan

dura-bunny is becoming a menu bar app anyone can download from GitHub releases. It installs its root helper the tidy way (SMAppService), signs with a free Apple Development certificate, and updates itself from new releases.

## Status

- [x] Bash version extended with available hours (the current `dura-bunny` script)
- [x] Step 0: proved SMAppService works with a free certificate, including from a downloaded copy (see "How we proved it")
- [x] v0.1.0 code written: `App/`, `Helper/`, `Shared/`, `build.sh`, `release.sh`
- [ ] First build on the Mac, fixing any compile errors (the code was written without a Swift compiler to hand)
- [ ] Switch over from the bash version (see "Switching over")
- [ ] Test checklist below
- [ ] First GitHub release, then test an update end to end
- [ ] Tidy up: move the bash files to `legacy/`, delete `spike/`, rewrite README for the app

## How it works

**`Dura-bunny.app`** (SwiftUI, menu bar only, no Dock icon)
- Panel (opens from the menu bar icon): status headline and line underneath (wording table below), the responsive-hours switch with from/until times and "While charging", Pause, Settings…, Check for updates with the version, and Quit Dura-bunny. While a change hasn't reached the helper yet it shows a spinner and "Pausing…", "Resuming…" or "Saving…".
- Icon: our own rabbit, the same in the menu bar and the app icon: front third gold, outlined all round (black on light, gold on dark). Faded when paused, plus a small orange dot when something needs attention. No other colour states. The app icon is drawn by `Resources/make-icon.py`.
- Settings window:
  - Available hours (on/off, from, until).
  - Watched apps (name, plus "while busy" or "while running").
  - Advanced: check interval, busy threshold, idle checks before sleep, battery floor.
  - General: launch at login and automatic update checks.
- Changes save straight away to `config.json`.
- **Registers the helper** with `SMAppService.daemon` on first launch.
  - "Operation not permitted" (error code 1) means it's waiting for approval, so the app opens Login Items.
  - If macOS is running a translocated copy (the app wasn't moved to Applications), the app says so instead of trying.
- **Updates:**
  1. Every 6 hours, or when you click Check for Updates, it asks the GitHub API for the latest release.
  2. If that release is newer and has a `Dura-bunny.zip` asset, the menu offers "Update to x.y.z".
  3. Installing downloads the zip, unzips it, and checks the new copy's signature is valid and from the same team ID as the running copy.
  4. Once the app quits, it swaps the new copy in and relaunches it.

**`dura-bunny-helper`** (inside the app at `Contents/MacOS/`; launchd runs it as root)
- Ports the bash logic:
  - **Watched apps:** busy (CPU used per check, including child processes) or running.
  - **Grace period:** sleep comes back after N idle checks.
  - **Available hours:** awake on mains power between the set times.
  - **Battery floor:** sleep comes back below it, whatever is working.
  - **Lid shut:** when it lets go with the lid shut and no external display, it runs `pmset sleepnow`.
  - **Pause:** never holds the Mac awake.
- Reads power and lid state from IOKit. Uses `pmset` for `disablesleep`, `sleepnow` and the daily wake.
- Checks every interval, and straight away after the Mac wakes: it ticks every 2 s and treats a jump in the wall clock as a wake. It also checks straight away when `config.json` changes, so changes apply within about 2 s.
- Keeps the daily wake (`pmset repeat wakeorpoweron`, a minute after the hours start) in step with the settings. It re-applies it hourly, and only cancels a wake it set itself.
- Writes `status.json` for the app and logs to `/Library/Logs/dura-bunny.log`.
- Exits when its own binary changes (after an app update), so launchd restarts it on the new version. Rebuilding can leave macOS not restarting it; the app notices the helper has gone quiet and registers it again (found 28 Dec: after a rebuild the menu stuck on "Starting…").
- Turns sleep back on whenever it stops.
- First run: creates `/Library/Application Support/com.ollycostello.dura-bunny/` and imports the bash version's `settings` and `apps` if they exist.

**How the app and helper share settings:** `config.json` is root-owned, group `admin`, mode 664, so the app can write it without a password. The helper clamps every value and accepts only plain process names, because any admin process could edit the file. Upgrading this to XPC between the two, checked by team ID, is a later improvement.

## Panel wording

| State | Headline | Line underneath |
|---|---|---|
| In hours, charging, idle | Responsive until 22:00 | Your phone can reach your agents |
| An agent working | Claude Code is working | Sleeps 3 min after it finishes (follows the setting) |
| Outside hours, idle | Resting until 08:00 | Sleeps when idle, so your phone can't reach it |
| In hours, on battery | Resting: on battery | Connect your charger to stay responsive until 22:00 |
| Hours turned off, idle | Resting | Stays awake only while your agents work |
| Paused | Paused | Sleeps as usual until you resume |
| Applying a change | Pausing… / Resuming… / Saving… | Confirming change |
| Starting up | Starting… | Getting ready |
| Reconnecting after an update | Reconnecting… | Getting things running again |
| Setup not finished | Setup needed | Finish setup so Dura-bunny can keep your Mac awake. |

User-facing name is "Dura-bunny". Say "While charging" / "While on battery" (capital W at the start), never "mains" or "plugged in". Never say "helper" in the UI. Never show raw process names like "caffeinate" or "claude" where a friendly name exists ("Keep-awake requests", "Claude Code").

## Repo layout

```
App/            SwiftUI menu bar app (AppModel, menu, settings)
Helper/         main.swift, the root helper
Shared/         Config, Status, paths, runCommand (compiled into both)
Resources/      Info.plist (version filled in by build.sh), helper launchd plist
build.sh        builds, signs and zips build/Dura-bunny.zip (universal)
release.sh      bumps VERSION, builds, tags, pushes, creates the GitHub release
VERSION         current version
docs/           private notes, gitignored (docs/signing.md)
spike/          the step 0 test app, to delete once v0.1.0 works
dura-bunny, install.sh, uninstall.sh, defaults/   the bash version, until switch-over
```

There's no Xcode project: `swiftc` builds both executables directly, the way the step 0 test did. Xcode is needed only for the signing certificate.

## How we proved it (step 0, 27 Dec 2026)

The question was whether SMAppService installs a root helper from an app signed with a free Apple Development certificate, rather than the paid program.

1. **Certificate.** In Xcode > Settings > Accounts, I added my Apple ID and created an Apple Development certificate for my Personal Team. Signing then failed with `unable to build chain to self-signed root` / `errSecInternalComponent`. The cause was a missing intermediate certificate: this Mac had only the old Apple WWDR one, and the certificate needs the G3 one. Installing `AppleWWDRCAG3.cer` fixed it. Full steps are in `docs/signing.md`.
2. **Test app** (`spike/`): a minimal app with a helper registered by `SMAppService.daemon`, signed helper-first then app. The helper logs its uid. The app registers on launch and writes `spike/result.txt`, so the results can be read without clicking anything. (Computer use can't click into a brand-new app until it's added to Claude's allowed apps.)
3. **Built locally, run from the build folder.** `register()` threw "Operation not permitted" (code 1). After allowing it in Login Items, the status changed to `enabled`, launchd showed the helper running, and the log showed `euid=0`. Lesson: code 1 here means "awaiting approval".
4. **Downloaded copy.** I put a zip with the quarantine flag (as a Safari download gets) in Downloads, unzipped it, dragged the app to Applications in Finder, then went through Open Anyway in Privacy & Security. `register()` succeeded with no new approval needed (it was remembered for the same app and team), the status was `enabled`, and the helper ran as root.
   - The first attempt copied the app into Applications with `ditto` from the Terminal. macOS then ran it from an AppTranslocation path, and registration failed. It has to be moved with Finder, as a real user would, and the app detects translocation and says so.

Result: the tidy install works with no paid account. A first install needs Open Anyway once and approval in Login Items once.

## Building

```bash
bash build.sh                        # makes build/Dura-bunny.app and build/Dura-bunny.zip; log in build.log
open build/Dura-bunny.app            # run it from the build folder for a quick try
```

## Releasing

One-time setup:
1. Make the GitHub repo public, so the app can see releases without signing in.
2. Install the GitHub CLI: `brew install gh && gh auth login`.

Each release:

```bash
./release.sh 1.1.0 "What changed"
```

This sets `VERSION`, commits, builds and signs, tags `v0.2.0`, pushes, and creates the GitHub release with `Dura-bunny.zip`. Installed copies offer the update within 6 hours, or straight away from Check for Updates.

Releases are built on this Mac because the signing certificate is here. CI comes later (see "Later").

## First install (anyone, including me)

1. Download `Dura-bunny.zip` from the latest GitHub release and open it.
2. Drag `Dura-bunny.app` into Applications in Finder. It must be Finder, not the Terminal.
3. Open it. When macOS blocks it, go to System Settings > Privacy & Security > Open Anyway, then confirm Open.
4. The app registers its helper and opens Login Items. Turn on dura-bunny under Allow in the Background.
5. The menu bar shows the hare. Set the available hours in Settings.

## Switching over from the bash version

1. Install the app as above. The helper imports the bash version's settings on its first run.
2. Remove the bash version: `sudo ./uninstall.sh`. It may cancel the daily wake, which the helper re-applies within an hour, or straight away if you toggle the available hours off and on.
3. Run `git mv dura-bunny install.sh uninstall.sh com.ollycostello.dura-bunny.plist defaults legacy/`, and update the README.

## Test checklist (v0.1.0)

- [ ] `bash build.sh` succeeds. Fix any compile errors first.
- [ ] First launch registers the helper and approval works. The menu shows "Normal sleep" with a hare.
- [ ] Settings changes reach the helper. `config.json` updates, and `status.json` and the menu follow within 10 s.
- [ ] Start a Claude Code task: the icon fills and the log says "holding sleep off: claude is working". It lets go about 3 minutes after the task ends.
- [ ] Shut the lid while held: it stays awake. When it lets go, the log says "lid is shut, sleeping now" and the Mac sleeps.
- [ ] Available hours on mains power: it holds awake with nothing working. On battery it doesn't.
- [ ] The morning wake: the next day, the log shows "holding sleep off: available hours…" just after the start time.
- [ ] Pause works, and Quit plus reopen keeps the settings.
- [ ] Launch at login works with the free certificate. If not, add the app in Login Items by hand and note it here.
- [ ] The settings window doesn't pop up by itself at launch.
- [ ] Update flow:
  1. Release v0.1.1.
  2. In v0.1.0, use Check for Updates, then Update.
  3. Check that the app relaunches as v0.1.1 without Open Anyway.
  4. Check that the helper log shows "helper binary changed, restarting", then "started 0.1.1", with no new Login Items approval.

## V1 test with friends

- [ ] Unproven: that the background daemon starts on someone else's Mac. Apple's SDK header says apps with daemons must be notarized; it only worked without on the Mac that signed it. Test with one friend before sending it wider. If it fails they see "Dura-bunny couldn't start".
- [ ] Check an idle Antigravity doesn't count as working.
- The name and gold/black look nod to Duracell. Fine among friends; rethink before sharing widely.
- Quitting the app lets the Mac sleep (the daemon checks the app is open).

## Later

- **GitHub Actions releases:**
  1. Export the certificate and key as a .p12.
  2. Store them as repo secrets (`docs/signing.md` has the outline).
  3. Import into a temporary keychain on a macOS runner and run `build.sh`.
  4. Trigger it on `v*` tags.
- **XPC between the app and helper**, with a team-ID check, replacing the admin-writable config file.
- **Optional:** Sparkle with EdDSA signatures in place of the built-in updater, if delta updates or release notes are wanted.
- **If sharing widely:** the Apple Developer Program (£79/year) for Developer ID signing and notarization, which removes Open Anyway. Nothing else would change.
- **Renew the certificate before 27 Dec 2027.** See `docs/signing.md`.
