# Delete Fix Space Keeper uninstall-contract candidate

Observed: 2026-11-05 KST

## Candidate

- Canonical source: `main@4fd5e52957cbf12ca336de33281480f2493fc106`; uninstall contract change `5be941a`.
- Built with `./scripts/build_release.sh --no-install` under `storage-guard` (4 GiB peak budget).
- Candidate: `build/macos/Build/Products/Release/Delete Fix.app`, version `1.2.0`, build `2611050554`, bundle `dev.rogan.deletefix`.
- Embedded `SpaceKeeper/UninstallContract.json` SHA-256: `607173aad623eef6b6f5f41eca613d00fedbb30dce7ea816a09953f305f1588c`; byte-identical to the canonical source contract. It declares four components, including the `dev.rogan.deletefix.install-queue` LaunchAgent as `review-only`.
- `codesign --verify --deep --strict` passed; Team ID `V3J8MR637G`. Executable SHA-256: `d5c75fa8e8f395a6e0fa75432168ba57bf0a234cd3405e29d72cced2118f6855`.

## Existing install and retention

- Installed `/Applications/Delete Fix.app` remains version `1.2.0`, build `2611042140`, strict signature valid. Its embedded contract has three components and SHA-256 `e540d9b87a08ffbb8af8a6f63726d9dac0c2e0bc71a12fa7f669af38ce7727c7`; it does not declare the install-queue LaunchAgent.
- The old generated Release output at the same candidate path was build `2611042140` with the same contract hash as the installed copy. It was replaced in place; the installed copy remains intact as recovery source. No additional rollback bundle was created.
- Capacity: `46.76 GiB` free before the guarded build; `46.68 GiB` after. The operation budget retained the required 20 GiB reserve.

## Deferred install

- Candidate was not installed or launched. At readback, Delete Fix was running and its local install queue contained one pending iPhone install. The current app and queue remain untouched.
- Recheck after Delete Fix exits normally and the pending queue is resolved. Then install using the project updater and verify the installed bundle's contract hash and runtime inventory. Do not remove the app while it is running or while the install queue is pending.
