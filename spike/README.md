# SMAppService test

One question: can an app signed with a free Apple Development certificate, downloaded like a release would be, install a helper with SMAppService that runs as root? If yes, the dura-bunny app can install its helper the tidy way. If no, it uses the password-prompt installer instead.

This test leaves out the menu bar, Sparkle and GitHub Actions. They only matter if this passes.

## 1. Get the free certificate (once)

1. Install Xcode from the App Store.
2. Open Xcode > Settings > Accounts, click +, and sign in with your Apple ID. You don't need the paid Developer Program.
3. Select your "(Personal Team)", click Manage Certificates, click +, and choose Apple Development.
4. Check it's there: `security find-identity -v -p codesigning` should list an "Apple Development: …" line.

## 2. Build

```bash
cd ~/Code/dura-bunny/spike
bash build.sh
```

The output is also saved to `build.log` in the same folder.

## 3. Make it look downloaded

A real download from GitHub gets macOS's quarantine flag, which is what triggers Gatekeeper. This adds the same flag:

```bash
xattr -w com.apple.quarantine "0081;$(printf %x "$(date +%s)");Safari;" build/DuraTest.zip
open build/DuraTest.zip
```

Archive Utility unzips it and copies the flag onto the app. Move `DuraTest.app` to Applications. (Uploading the zip to a GitHub release and downloading it in Safari is the same test, if you'd rather do it for real.)

## 4. Run it

1. Open DuraTest from Applications. When macOS blocks it, go to System Settings > Privacy & Security and click Open Anyway.
2. Click **Register**. The status should change to "requires approval".
3. Click **Open Login Items** and turn on DuraTest under "Allow in the Background".
4. Click **Refresh**.

## 5. Read the result

**Pass**, if all of these are true:
- The status shows "enabled".
- The log shows `euid=0` and an `alive` line every minute.
- `sudo launchctl print system/com.ollycostello.duratest.helper | grep state` shows `state = running`.

**Fail**, if any of these happen:
- Register shows an error, such as `Operation not permitted`. Note the error code.
- Login Items lists the helper as being from an "unidentified developer" and it never starts.
- The status stays at "requires approval" after you've allowed it.

Also note how Login Items names it, and whether macOS showed a "Background item added" notice.

## 6. Clean up

Click **Unregister**, quit, delete DuraTest from Applications, then run `sudo rm /Library/Logs/duratest-helper.log`.
