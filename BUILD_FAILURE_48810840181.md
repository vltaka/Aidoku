# Build failure follow-up — run 48810840181

The native archive of commit `790e3b7b36f7f77708c26092d99f171a763c183a` failed in the Build step. [GitHub Actions run](https://github.com/vltaka/Aidoku/actions/runs/48810840181). The job log contains 13 source diagnostics at distinct file/line locations; repeated rendered diagnostic lines are not counted twice. Packaging and artifact upload were skipped.

| Scope | Reported errors | Repair |
| --- | ---: | --- |
| [DownloadManager](<Aidoku/Core/Downloads/DownloadManager.swift>) | 1 | Resolve the metadata migration default through the concrete type instead of covariant `Self`. |
| [MangaManager](<Aidoku/Core/Library/Services/MangaManager.swift>) | 9 | Remove the marker-protocol conditional cast; pass `BGTask` and narrow to `ProgressReporting` only when using progress. Run progress installation and refresh cleanup in actor-isolated methods, with UI work on the main actor. Read the target category inside the manager actor. |
| [TrackerManager](<Aidoku/Core/Tracking/TrackerManager.swift>) | 2 | Give registration/history if-expressions an explicit `EnhancedTrackingGenerationToken?` context for their nil branch. |
| [TitleTranslation](<Aidoku/Features/Settings/TitleTranslation.swift>) | 1 | Resolve the source-language provider default through the concrete bridge type instead of covariant `Self`. |

The same log also identified synchronous calls from background Core Data closures to a main-actor-inferred helper. [SettingsView](<Aidoku/Features/Settings/SettingsView.swift>) marks its clear/save/rollback-only `commitClearTransaction` helper `nonisolated`; the helper does not read UI state.

Refresh lifecycle requirements retained by the repair: install the worker before awaiting it; join an existing worker; keep completion ownership until progress/UI cleanup finishes; let expiration cancel only the owned refresh; cancel the pending progress task before clearing the callback; clear the in-progress flag and reschedule after cleanup. The background-task one-shot completion gate is retained.

Local snapshot at `2026-12-11T15:39:52.483Z`: all 13 text contracts passed, including explicit optional contexts, concrete-type defaults, absence of the marker-protocol composition/cast, the nonisolated transaction helper, changed-file hygiene and a scan of all 530 Swift files. No conflict markers, trailing whitespace or missing final newlines were found. These checks do not type-check Swift. Both updated reports' local Markdown links resolve.

Validation scope: the failure was observed on GitHub's Xcode runner. Local validation is source/diff review and text contracts only, not a Swift compile or test execution. The iOS-hosted editing environment has no Swift compiler, Xcode or Instruments. A new native build is required to establish whether the repaired commit archives successfully. Other warnings in the failed log are not claimed resolved by this targeted patch. The earlier audit EOF/hash tables are historical snapshots of the previous commit, not hashes of this follow-up.
