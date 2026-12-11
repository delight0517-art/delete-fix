# Reconnection installation queue

`df-deploy install-app --app APP --bundle BUNDLE --device UDID` now registers the
signed candidate durably before attempting installation. Exit 0 means the queued
candidate installed; exit 75 means pending/blocked, never installation success.
The existing strict installer still checks the fresh installed version, signature,
bundle identity and installation readback. No unlock/trust prompts are bypassed.

- `df-deploy install-queue enqueue --app APP --bundle BUNDLE --device UDID`
  publishes a signed candidate without claiming installation.
- `df-deploy install-queue list` reads persistent state.
- `df-deploy install-queue drain` executes reachable-device pending requests.

The installed user LaunchAgent `dev.rogan.deletefix.install-queue` runs the
repository's `install_queue_watch.py`. It browses Apple's local
`_remotepairing._tcp` service and drains the queue once after a four-second quiet
period following device Add/Remove events, plus once at login. This coalesces
brief Bonjour flaps. There is no 30-second background timer. It uses
`install_queue.py` and the existing guarded installer. Delete Fix's GUI need not
be running. The Mac must be awake and the user session logged in. No network
service or notification/sound setting is changed. See
`~/Library/Logs/Delete Fix/install-queue*.log`.
When every queued candidate is already installed, event handling exits without
running `devicectl`.

The checked-in LaunchAgent template is
`dev.rogan.deletefix.install-queue.plist`; reload it after copying it to
`~/Library/LaunchAgents/` with `launchctl bootout gui/$(id -u)/dev.rogan.deletefix.install-queue`
and `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.rogan.deletefix.install-queue.plist`.

State lives in ~/.deletefix/install-queue.json, keyed by device + bundle. A newer
registered version replaces the previous candidate, including across worktrees.
The same output path becoming a newer signed build is refreshed at execution.
A new output path must be registered through install-app/enqueue; arbitrary build
folders are never guessed. Wrong bundle, lower versions, and changed binaries
reusing a version/build are refused. Missing/invalid candidates block safely.
Known CoreDevice connection failures keep the same signed candidate pending and
trigger one follow-up check after 20 seconds, even if Bonjour already reported a
reconnect. If this attempt also fails, the candidate remains queued for later
device events, with a 20-second cooldown between attempts. Other installer
errors retain the existing blocked behavior. Physical unlock, trust and
provisioning failures may still require user action.

The runner holds only its queue/installer locks, never a source/edit lease.
It makes no build copies and imposes no artifact-retention lock. Removal of a
queued artifact is safe: installation blocks until a valid replacement is
registered. A candidate registered during an in-flight install stays pending;
completion of the older install cannot erase it. Replacing a pending candidate
is atomic and fsynced. An already in-flight OS installation cannot be recalled;
the newer registered candidate is processed on the following drain.

Focused checks: `cd tools/df-deploy && python3 -m unittest test_install_queue test_install_queue_watch`.
