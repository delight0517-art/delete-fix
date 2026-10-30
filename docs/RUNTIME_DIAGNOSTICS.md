# Runtime CPU and activity diagnostics

Delete Fix writes bounded, local JSONL samples to `~/Library/Logs/Delete Fix/runtime-activity-YYYY-MM-DD.jsonl`. Each row attributes aggregate CPU and RSS to the exact app PID and its current descendant process tree. It records owned PID/count, lifecycle state, active-operation count, and coarse workload counters. It does not record process names, command arguments, paths, account data, or device IDs. Sampling is once per minute, capped at 512 KiB per day, and old files are pruned after seven days.

```sh
tail -n 5 "$HOME/Library/Logs/Delete Fix/runtime-activity-$(date +%F).jsonl"
```

For UI edits, use `./scripts/run_hot_reload.sh` and press `r` in the Flutter terminal. This starts a safe Debug session that refuses to run beside the installed app; iPhone discovery, install, delete, and backup actions are disabled in that session. It is a separate development runtime, not an update to `/Applications/Delete Fix.app`. Stop it with `q`; only treat the runtime logger as available after the build containing it is installed and reopened.

`cpuUnit` is logical-core percent. `cpuPercent` can be null for the first sample or if no process has a preceding CPU baseline. It is a process-tree measure; it cannot identify a Dart widget or function by itself. Pair a sustained CPU reading with the lifecycle and active workload fields, then use a short macOS `sample <pid> 2 1` capture when function-level call-stack evidence is needed.
