# dura-bunny

dura-bunny keeps your Mac awake with the lid shut while Claude (or any other app you list) is working, and lets it sleep as normal once the work stops. Close the lid mid-task, put the laptop in your bag, and the task carries on.

## Why it exists

Keeping a Mac awake with the lid shut is harder than it sounds. `caffeinate -i` and the Claude desktop app's "Keep computer awake while Claude works" setting only stop idle sleep: closing the lid still sends the Mac to sleep. `caffeinate -s` only works on mains power. The one thing that works on battery too is `pmset -a disablesleep 1`, but left on it means the Mac never sleeps at all.

dura-bunny turns `disablesleep` on only while something you care about is working, and turns it off again afterwards.

## How it decides

A small root daemon checks every 30 seconds, and treats the Mac as working when any app on its list is:

- **busy**: the process, or anything it started, used more than a little CPU since the last check. This is how it watches `claude`, the Claude Code CLI behind every Claude session. Idle sessions keep their CLI running but barely touch the CPU, while a working one (streaming a reply or waiting on a build it started) uses several times more.
- **running**: the process exists at all. This is how it watches `caffeinate`, which Clanker runs hold while they're in flight.

It doesn't watch the Claude desktop app's own sleep hold, because the app can hold that for days at a time while no session is working.

Once nothing has been working for 3 minutes, lid sleep comes back on. The pause stops the Mac sleeping while the model thinks quietly between bursts of output. On battery below 15%, lid sleep comes back on whatever is working, so a forgotten task can't run the battery flat in your bag.

Whenever the daemon stops, crashes or is uninstalled, lid sleep goes back to normal.

When lid sleep comes back on and the lid is already shut (with no external display), dura-bunny sends the Mac to sleep straight away, since there's no new lid-close for macOS to react to.

## Available hours

To use the Mac as a runner you reach from your phone, set available hours:

```bash
sudo dura-bunny hours 08:00-22:00
```

Between those times, while it's on mains power, the Mac stays awake even with nothing working, so Claude Code's `claude remote-control` server or Antigravity's Remote Control stay reachable. On battery the hours don't count, so a laptop in a bag still sleeps once its work is done.

Outside the hours it works as before: awake while something is working, then sleep. Work still running at the end time finishes first, and the Mac sleeps 3 minutes after it stops.

Setting hours also schedules a daily wake (`pmset repeat`) a minute after the start time, so the Mac comes back on its own each morning. macOS keeps only one repeating schedule, so this replaces any other repeating wake or power-on you'd set. Hours that pass midnight, like `22:00-02:00`, work too.

```bash
dura-bunny hours                  # show the hours and the scheduled wake
sudo dura-bunny hours off         # clear them and cancel the wake
```

## Install

```bash
git clone <this repo> && cd dura-bunny
sudo ./install.sh
```

This installs `/usr/local/bin/dura-bunny` and a LaunchDaemon, starts it, and sets it to start whenever the Mac starts.

## Use

```bash
dura-bunny status                 # what it's doing now
dura-bunny check                  # which listed apps look busy right now
sudo dura-bunny hours 08:00-22:00 # stay reachable on mains power between these times
sudo dura-bunny autostart off     # don't start it when the Mac starts
sudo dura-bunny autostart on      # start it when the Mac starts
sudo dura-bunny stop              # stop it now
sudo dura-bunny start             # start it now
```

### Choosing apps

The list starts as `claude` (busy) and `caffeinate` (running). Add or remove apps by process name, which you can find in Activity Monitor:

```bash
dura-bunny apps
sudo dura-bunny apps add Cursor
sudo dura-bunny apps add rsync running
sudo dura-bunny apps remove caffeinate
```

Names are exact and case-sensitive, so `claude` (the CLI) never matches `Claude` (the desktop app). You can also edit `/Library/Application Support/dura-bunny/apps` directly; the daemon rereads it on every check.

### Tuning

`/Library/Application Support/dura-bunny/settings` holds the check interval, the CPU threshold for "busy", the grace period, the battery floor and the available hours, each explained in the file. Set the hours with `dura-bunny hours` rather than editing them, so the morning wake gets scheduled too. If an idle app keeps the Mac awake, or a working one doesn't, run `dura-bunny check` with it idle and then working to see its numbers, and set `BUSY_CS` between them.

The log of every switch is in `/var/log/dura-bunny.log`.

## Risks

While a task is working, the Mac really does stay awake with the lid shut. In a bag that means heat and battery drain until the task ends, the 3-minute grace runs out, or the battery reaches the floor. A session stuck burning CPU would keep it awake until the floor. macOS still throttles itself if it gets too hot, but a bag blocks airflow.

During available hours the Mac is awake and reachable through your Claude and Google accounts, so keep two-factor sign-in on for both. On mains power the battery isn't cycling, but sitting at full charge ages it; set Battery > Charging > Charge Limit to 80% (macOS Tahoe 26.4 or later).

If the Mac restarts (say, for an update) with FileVault on, it waits at the unlock screen until someone types the password, so nothing is reachable until then.

## Uninstall

```bash
sudo ./uninstall.sh
```

This stops the daemon, puts lid sleep back to normal, cancels the daily wake if you set available hours, and removes the script, the LaunchDaemon, your settings and the log.
