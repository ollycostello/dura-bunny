# Dura-bunny

A menu bar app that keeps your Mac awake while your coding agents work, even with the lid shut, and lets it sleep when they're done.

- Stays awake while Claude Code, Antigravity or another app you choose is working.
- Optional **responsive hours**: stays awake between set times while charging, so your phone can reach your agents.
- **Pause** or quit it and your Mac sleeps as usual.

Needs macOS 14 or later and an administrator account.

## Install

This is an early test version. It isn't checked (notarized) by Apple, so macOS warns you the first time.

1. Download `Dura-bunny.zip` from the [latest release](https://github.com/ollycostello/dura-bunny/releases/latest) and open it.
2. Drag **Dura-bunny** into your Applications folder.
3. Open it. macOS says it can't check the app: click **Done**.
4. Open **System Settings > Privacy & Security**, scroll down, click **Open Anyway** and confirm.
5. In the window Dura-bunny opens, turn it on under **Allow in the Background**.

Look for the rabbit in your menu bar. Updates appear there too.

## Before you rely on it

- With the lid shut and an agent working, your Mac really is awake. In a bag that means heat and battery use until the work finishes. On battery it always sleeps below 15%.
- Responsive hours replace any other scheduled wake time on your Mac.
- If your Mac restarts, nothing can reach it until you log in.
- To keep the battery healthy while it's plugged in for long periods, set a Charge Limit in System Settings > Battery (macOS 26.4 or later).

## Uninstall

In Dura-bunny, open **Settings… > Uninstall Dura-bunny…**.

## Something wrong?

Send Olly a screenshot of the menu, and the file `/Library/Logs/dura-bunny.log` if it exists.

## Building it yourself

See [PLAN.md](PLAN.md). The older command-line version (`dura-bunny`, `install.sh`, `uninstall.sh`) is still in this repo; don't run both.
