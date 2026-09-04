# Delete Fix — Project Blueprint

> **Purpose of this file.** A single, self-contained system-context document so an
> AI agent (or a new contributor) can start writing correct code **without**
> re-running `ls`, re-reading dozens of files, or re-deriving the architecture.
> Paste it into a new session as `<project_blueprint>…</project_blueprint>` and
> ask for the task directly. Keep it updated when the architecture changes —
> stale facts here are worse than none.
>
> Package: `app_delete_assistant` · App name: **Delete Fix** · Version source of
> truth: `pubspec.yaml` `version:` + `lib/desktop/app_build_identity.dart`.
> Last verified against the tree on 2026-06-01.

---

## 1. Project overview & tech stack

**What it is.** A **Flutter macOS desktop app** for the indie iOS developer's
reinstall loop: *drop a folder → build → install/launch on a connected iPhone →
delete stuck apps*. It also builds/installs Android, runs native Apple
(Xcode/SwiftPM) builds, and deploys websites. It is **not** a mobile app — there
is no iOS Delete Fix target in-repo. It shells out to Apple/Flutter toolchains.

**The defining trait: self-healing.** Delete Fix's central value is that build
failures are *detected, auto-repaired, and prevented from recurring* across four
layers (generator bash → terminal Python → in-app job → in-app hint). Treat the
self-heal system as the architectural core, not a side feature. See §6.

| Concern | Choice | Notes |
| --- | --- | --- |
| UI framework | **Flutter** (desktop, macOS) | Dart SDK `^3.11.5`. Material. |
| State management | **Plain `ChangeNotifier` / `ValueNotifier` / `ValueListenableBuilder`** | **No Riverpod/Provider/Bloc.** ~23 `ChangeNotifier` classes. Singletons with `.instance`. |
| Local persistence | **`shared_preferences` + `flutter_secure_storage` + JSON files on disk** | **No SQL DB, no Hive, no Isar.** "Stores"/"memory" = JSON under the cache dir. |
| Cache / artifacts dir | `~/Library/Caches/dev.rogan.deletefix/` | Generated `.sh` scripts, logs, crashes, `mac_apps.json`, container backups, path mirrors. |
| Device control | `xcrun devicectl` (`lib/desktop/devicectl_cli.dart`) | iPhone install/launch/delete/file-browse over USB tunnel. |
| Builds | shelled-out `flutter build`, `xcodebuild`, `pod`, Gradle | Run via `Process.start`, streamed into a `Job` log. |
| Multi-window | `desktop_multi_window` | AI chat, deploy backlog, launcher open as separate windows. |
| HTTP / AI | `http`, custom `lib/ai/` (Anthropic-style chat) | Secrets in `flutter_secure_storage`. |
| Drag & drop | `desktop_drop`, `cross_file` | The primary input surface. |

**Build identity (invariant, do not regress).** Every screen shows
`name · version+build`; build number is `YYMMDDHHMM` (e.g. `1.2.0+2606011154`).
Hub: `lib/desktop/app_build_identity.dart` (`AppBuildIdentity.instance`). Used by
corner badge, AppBar footer, job-log line stamps, failure banners, AI chat
footer. Rebuild command: `./scripts/build_release.sh` (the **user** runs this —
agents do not, unless asked).

---

## 2. Core directory structure

```
17AppDelete/
├── lib/
│   ├── main.dart                  # Entrypoint + boot sequence (§5). Multi-window router.
│   ├── desktop_home.dart          # ⚠️ 6,300-line god-file: the main window UI + most wiring.
│   ├── desktop/                   # ~210 files — the actual app. Almost everything lives here.
│   │   ├── jobs.dart              # ⚠️ 4,000 lines. Job/JobController + InstallerPipeline + recoveries.
│   │   ├── models.dart            # Pure data classes (FlutterProject, Job not here, DeviceFile, …).
│   │   ├── services.dart          # Toolchain probing/discovery service surface.
│   │   ├── devicectl_cli.dart     # All `xcrun devicectl` calls.
│   │   │
│   │   ├── self_heal_catalog.dart        # ← single source of truth for remedies (§6).
│   │   ├── self_heal_orchestrator.dart   # ← decides which remedy layer runs (dedup, build-gating).
│   │   ├── self_heal_remedy_ledger.dart  # ← per-project "postcondition met → skip" memory.
│   │   ├── build_auto_fix_registry.dart  # 23 in-app job autofix patterns.
│   │   ├── failure_patterns.dart         # 82 `failureLogLooksLike…` log detectors.
│   │   ├── failure_hints.dart / failure_playbook.dart   # In-app guidance per failure.
│   │   │
│   │   ├── *_terminal*.dart / *_recipe*.dart   # Generators that EMIT the cached .sh scripts.
│   │   │     iphone_build_terminal.dart, ios_manual_terminal_recipe.dart,
│   │   │     mac_build_terminal.dart, native_ios_terminal_orchestrator.dart,
│   │   │     terminal_autofix_wrapper.dart (wraps build body with autofix runner), …
│   │   ├── swift_*_fix/patches.dart      # Swift source/pbxproj autofix modules (Dart + embedded Python).
│   │   ├── xcode_*.dart                  # pbxproj mutators (info.plist collision, signing, module cache).
│   │   ├── *_store.dart / *_memory.dart / *_prefs.dart   # JSON/prefs persistence (§1).
│   │   └── ui/, *_screen.dart, *_sheet.dart, *_panel.dart  # UI surfaces.
│   │
│   ├── ai/                        # In-app AI chat (chat screen/window, api service, storage, job context).
│   └── l10n/                      # KO/EN strings (delete_fix_strings.dart), locale controller.
│
├── scripts/build_release.sh       # The ONLY release path. Build number = date +%y%m%d%H%M.
├── tools/df-deploy, make_icon.py  # Aux tooling, icon generation.
├── test/  (54 files)              # Unit tests; self-heal logic is well covered.
├── macos/                         # Flutter macOS runner.
├── .cursor/rules/*.mdc            # ← BINDING conventions (§6). alwaysApply rules.
└── .cursor_trace/                 # LATEST_CHANGES.md + blueprints (change log discipline).
```

**Naming conventions that tell you a file's role:**
`*_terminal.dart`/`*_recipe.dart` → generates a bash script; `*_store.dart`/
`*_memory.dart`/`*_prefs.dart` → persistence; `*_screen.dart`/`*_sheet.dart`/
`*_panel.dart` → UI; `*_fix.dart`/`*_patches.dart`/`*_recovery` → self-heal;
`failure_*` → detection/guidance.

---

## 3. Data flow & architecture rules

### The pipeline (drop → fresh app on phone)

```
User drops folder/.app/.ipa/.sh on the window  (desktop_home.dart, desktop_drop)
        │
        ▼
Scan & classify source roots → List<FlutterProject>        (services.dart, project_store.dart)
   ProjectKind: flutter | swiftPm | xcode | xcworkspace | unknown
        │
        ▼
JobController.add(...) → Job (ChangeNotifier)               (jobs.dart)
   UI binds to Job/JobController via ValueListenable/AnimatedBuilder; the job
   drawer streams Job.appendLine(...) output in real time.
        │
        ▼
InstallerPipeline / native build orchestrators              (jobs.dart, *_terminal.dart)
   Either (a) run the build IN-APP via Process.start, or
          (b) GENERATE a cached .sh under ~/Library/Caches/dev.rogan.deletefix/
              and launch it in Terminal (wrapped by terminal_autofix_wrapper).
        │
        ▼
Install + launch on device                                  (devicectl_cli.dart)
        │
        ▼ (on non-zero exit)
SELF-HEAL  ── detect → repair → retry once → guide          (§6)
```

### Hard rules (do not violate)

1. **Never block the UI isolate with shell work or large file IO.** All builds,
   `devicectl`, `xcodebuild`, pod installs, and log scans run **async** via
   `Process.start`/`Process.run` and stream into a `Job`. The UI thread only
   renders job state. (There is currently **no** use of `Isolate`/`compute` —
   heaviness is offloaded to *child processes*, not background isolates. If you
   add CPU-bound Dart work — e.g. parsing a multi-MB log synchronously — move it
   to `compute()`; do not run it inline in a build callback.)

2. **Generator-first, never patch only the artifact.** If a cached `.sh` or a
   `project.pbxproj` is wrong, fix the **Dart that emits it** so the next
   regeneration is correct — then add runtime self-recovery + in-app detection.
   Editing the downstream artifact and stopping is a forbidden anti-pattern.

3. **One remedy per failure per pass.** Self-heal remedies are coordinated by
   `SelfHealOrchestrator` + `SelfHealCatalog` so fixes never stack (see §6).
   Adding a new fix means adding a catalog entry, not an ad-hoc call site.

4. **Idempotent + sweep-all + validate-at-write.** Every self-healing block must
   be safe to run twice (check postcondition before mutating), must enumerate
   **all** Xcode build configs (Debug/Release/Profile) not just the first match,
   and must validate generated artifacts (`bash -n`, plist lint, JSON parse)
   before handing them off.

5. **Every persisted/logged line carries build identity.** Use
   `AppBuildIdentity.stampJobLogLine` / `logStamp` / `failureBanner`. Failures go
   through `FailureLogStore` with `recordedAt` + `appVersionWhenRecorded`.

---

## 4. Core models & "schema"

There is no relational schema — persistence is JSON blobs keyed in prefs/files.
The load-bearing **data models** (`lib/desktop/models.dart` unless noted):

- **`FlutterProject`** — a discovered source project (despite the name, also
  represents native Apple projects). Fields: `packageName`, `rootPath`, `kind`
  (`ProjectKind`), `productName`, `iosBundleIds`, `macosBundleIds`,
  `recentMacAppPath`, `lastModified`. Helpers: `matchesBundleId`, `folderName`.
- **`ProjectKind`** enum — `flutter` | `swiftPm` | `xcode` | `xcworkspace` | `unknown`.
- **`Job`** (`jobs.dart:80`, extends `ChangeNotifier`) — one unit of work shown in
  the drawer. `JobStatus { running, success, failed, cancelled }`. Carries a
  streamed log (`appendLine`), an optional `JobRetrySpec`, and `JobAction`s
  (buttons that trigger in-app recovery from the failure sheet).
- **`JobController`** (`jobs.dart:781`, singleton `ChangeNotifier`) — owns the job
  list; `add({title, subtitle})` creates jobs.
- **`InstalledIosApp`**, **`DeviceFile`**, **`CrashHeader`**,
  **`AppSandboxBackupResult`** — parsed from `devicectl --json-output`.
- **`SelfHealRemedySpec`** (`self_heal_catalog.dart`) — the remedy record (id,
  layer, exclusion group, priority, generator capability, `fixedSinceBuild`,
  `mutatesPbxproj`, ledger key). See §6.

**Persistence stores** (each is a `*_store`/`*_memory`/`*_prefs` JSON/prefs blob,
loaded in the boot sequence): `FailureLogStore`, `FailurePatternMemory`,
`BuildSolutionMemory`, `DeployTrackStore`, `ProjectStore`, `SelfHealRemedyLedger`,
`build_routing_prefs`, `recovery_prefs`, `ui_nag_prefs`, `job_log_persistence`,
plus per-platform `*_build_memory_gate`.

---

## 5. Core business logic & lifecycle

**Boot sequence** (`lib/main.dart` → `_deleteFixMain`), in order — each `await`
is a store/controller bootstrap, so respect ordering when adding new ones:

```
LocaleController.load → AppBuildIdentity.ensureLoaded → FailureLogStore.init
→ FailurePatternMemory.bootstrap → BuildSolutionMemory.bootstrap
→ DeployTrackStore.load → MemorySafeModeController.bootstrap
→ UiNagPrefs.refreshCache → JobController.refreshUiNagPrefs
→ CrashSessionTracker.installGlobalHandlers → ZombieBuildSelfCheck.start
→ (macOS multi-window routing)
```

- **Crash safety.** `main()` wraps everything in `runZonedGuarded`;
  `CrashSessionTracker` records uncaught errors and offers a crash-recovery
  sheet on next launch.
- **Zombie-build self-check.** `ZombieBuildSelfCheck` detects when
  `/Applications/Delete Fix.app` is newer than the running instance and nudges a
  「지금 재실행」 (relaunch) banner — the app insists on being the freshest build.
- **Multi-window.** `desktop_multi_window` routes AI chat / deploy backlog /
  launcher windows; `main.dart` dispatches on the window args.
- **Job lifecycle.** Create via `JobController.add` → stream output via
  `Job.appendLine` (auto-stamped) → terminal status → on failure, the failure
  log sheet exposes `JobAction` recovery buttons.
- **Self-heal lifecycle** is the heart (see §6): on a failing build log,
  `SelfHealOrchestrator.planJobRemediations` chooses at most one remedy per
  exclusion group, skips remedies the generator already baked in
  (`fixedSinceBuild` vs the script's generator build number), and skips remedies
  whose postcondition the `SelfHealRemedyLedger` says still holds.

---

## 6. Self-healing architecture, tech debt & conventions

### The self-heal system (the thing to understand before touching anything)

Four layers, one catalog. **Source of truth: `lib/desktop/self_heal_catalog.dart`**
(`SelfHealCatalog.remedies`). Each remedy is a `SelfHealRemedySpec` tagged with:

- **Layer** (`SelfHealLayer`): `generatorBash` (baked into the emitted `.sh`),
  `terminalPython` (embedded Python autofix run by `terminal_autofix_wrapper`),
  `inAppJob` (`BuildAutoFixPattern` in `build_auto_fix_registry.dart`), or
  `inAppHints` (`failure_hints.dart`).
- **Exclusion group** (`SelfHealExclusionGroup`): e.g. `iosBundleId`,
  `iosSigning`, `iosNativeAssets`, `iosXcodeStructure`, `iosSwiftCompile`,
  `iosInstall`. **Only one remedy per group runs per healing pass.**
- **Build-number gating**: `fixedSinceBuild` / `supersedesWhenGeneratorAtLeast`
  (`YYMMDDHHMM`). If the generator that produced the running script already
  embeds the fix, the orchestrator skips the duplicate terminal/job layer.
- **`mutatesPbxproj`**: only one pbxproj mutator may run per pass.
- **`ledgerRemedyId`**: skip an expensive remedy when its postcondition still
  holds (`SelfHealRemedyLedger`).

`SelfHealOrchestrator` consumes all of this: `planJobRemediations` (in-app) and
`terminalAutofixRunOrder` (script). It parses the generator build from the log
header (`generator=Delete Fix · …+<build>`).

**Worked example — the Swift "missing Target Membership" remedy** (the most
recent addition, a good template for new fixes): a `.swift` file exists on disk
but is absent from `project.pbxproj`, so `ScreenTimeBridge.swift` fails with
`Cannot find 'X' in scope`. Fix lives in `swift_target_membership_fix.dart` as a
Dart `remediate()` **and** an embedded self-contained Python autofix; it's wired
into `terminal_autofix_wrapper.dart`'s `_pythonAutofixes` (id `swifttarget`) and
registered in the catalog as `ios_swift_target_membership` (group
`iosSwiftCompile`, `mutatesPbxproj: true`). It anchors pbxproj insertions on the
*referencing* file's lines so the new file joins the correct target, backs up the
pbxproj, and is idempotent. **This dual-surface (Dart + embedded Python) + catalog
entry + test is the standard shape for any new build-failure fix.**

### Binding conventions (from `.cursor/rules/*.mdc`, `alwaysApply`)

1. **Self-healing by default** (`self-healing-by-default.mdc`). For *every*
   diagnosed error ship all three: (a) root-cause fix at the generator/source,
   (b) runtime self-recovery (the artifact heals its own bad preconditions), and
   (c) in-app detection (a `failureLogLooksLike…` matcher + a `failure_hints`
   line). Never a one-off cached-script edit. Self-recovery patterns to reach
   for: **auto-mirror** unsafe paths (comma/space → symlink under the cache
   dir), **sweep-all** Xcode configs, **backup + trap-restore** on pbxproj edits,
   **idempotent re-run**, **validate-at-write** (`bash -n`), **pattern+hint pair**.
2. **No duplicate remedies** (`self-heal-catalog-no-duplicates.mdc`). Add to the
   catalog; honor exclusion groups and `mutatesPbxproj`; never re-implement a fix
   the generator already does for that build.
3. **Build identity everywhere** (`delete-fix-build-identity-and-blueprint.mdc`).
   Corner badge + AppBar footer must stay; new log/error paths attach identity;
   **a Cursor agent ends every reply with the `version+build` line** so the user
   can tell if their installed build is current. (This Claude Code session need
   not append that footer unless asked, but must not remove the in-app badges.)
4. **User builds Delete Fix** (`user-builds-delete-fix.mdc`). Do **not** run
   `./scripts/build_release.sh` unless asked; tell the user a rebuild is required
   for new self-healing to take effect.
5. **Blueprint Architect discipline.** Stability over destructive refactors. **Do
   not delete whole files or large logic blocks unless the user says
   `REPLACE_ENTIRE_FILE`** — treat existing code as load-bearing. Log major
   refactors in `.cursor_trace/LATEST_CHANGES.md`.

### Known tech debt (be careful here)

- **God files.** `desktop_home.dart` (~6,300 lines) and `jobs.dart` (~4,000
  lines) concentrate UI + wiring + recovery logic. Extend by adding focused
  sibling modules and wiring in, **not** by growing these further; do not
  wholesale-rewrite them.
- **No DI / no state-mgmt library.** State is hand-rolled `ChangeNotifier`
  singletons (`.instance`). Match this pattern; do not introduce Riverpod/Provider
  ad hoc.
- **Two parallel autofix surfaces.** Several Swift/pbxproj fixes exist as both
  Dart (in-app job) and embedded Python (terminal). Keep them in sync — they
  share one catalog entry; a change to one usually needs the other.
- **Cached scripts can be stale.** Scripts in
  `~/Library/Caches/dev.rogan.deletefix/` may predate the installed app; the
  orchestrator detects this via build-number gating and surfaces a "regenerate"
  hint. Don't assume a user's cached `.sh` contains your latest fix.

---

### Quick start for a new task

1. Find the failure class: search `failure_patterns.dart` (82 matchers) and
   `self_heal_catalog.dart`.
2. If new: add a `failureLogLooksLike…` matcher + a `failure_hints` line, the
   actual fix as a generator block and/or a `terminal_autofix_wrapper` Python
   module and/or a `build_auto_fix_registry` pattern, **and** a `SelfHealCatalog`
   entry in the right exclusion group. Add a test under `test/`.
3. Keep it idempotent, sweep-all, backed-up, validated.
4. Tell the user to rerun `./scripts/build_release.sh` (you don't).
