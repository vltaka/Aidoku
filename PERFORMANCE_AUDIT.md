# Performance and correctness audit — 2026-12-11

## Scope and status

This audit has accumulated multiple repair batches across downloads, reader loading, source pagination, UI timers, tracker synchronization, backups, migration, persistence, dictionaries/OCR, networking, and image processing. All 476 production Swift paths now have explicit full-file review evidence, reconciled by path in the current coverage appendix. Confirmed defects in the reviewed scope and final static integration are complete. Submission follows the user’s required order: finish the review first, then commit and push the existing audit branch. Native validation remains outstanding.

Coverage reports currently present:
- Reader: 50 production Swift files (`Aidoku/AUDIT_COVERAGE_READER_ASSIST1.md`).
- Browse/Search/Source: 68 files (`AUDIT_COVERAGE_BROWSE_SOURCE_ASSIST2.md`), with readers explicitly attributed in that report.
- Library/Favorites/Manga/Migration/Vocab: 29 production Swift files (`AUDIT_COVERAGE_FEATURES_ASSIST3.md`).
- Core Library/Backup/Downloads/Logging/Upscaling: 55 files (`AUDIT_COVERAGE_REMAINING_ASSIST2.md`).
- Settings/Core utilities/Dictionary and App: the 76-file final scope is reconciled in `AUDIT_COVERAGE_REMAINING_ASSIST1.md`, including its 42 directly reviewed files and the 32 Settings/Updates plus 2 App files reviewed by child scopes.
- Extensions: 8 previously missing full-file reviews are recorded in `AUDIT_EXTENSIONS_FINAL.md`.
- Unique inventory and coverage provenance: `AUDIT_COVERAGE_REMAINING_ASSIST1.md` now includes a current 476-path full-file source table with zero evidence gaps. The prior 395-path scope plus Sources 38 (`AUDIT_SOURCES_FINAL.md`), Tracking 35 (`AUDIT_TRACKING_FINAL.md`), and Extensions 8 gives 476 unique production paths. Earlier partial snapshots remain historical; overlapping supplements do not add paths twice.

Do not treat this report as proof that every file or runtime path is defect-free.

Follow-up: the native archive of `790e3b7` failed with 13 distinct compiler-error locations in [run 48810840181](https://github.com/vltaka/Aidoku/actions/runs/48810840181). This targeted follow-up repairs the reported default-argument, optional-type-inference, marker-protocol cast and actor-isolation errors, plus the pure Settings transaction helper's isolation warning ([build failure follow-up](<BUILD_FAILURE_48810840181.md>)). A new successful native build is still required; the earlier text/model checks did not establish compilation success. EOF/hash tables below and in linked audit reports describe the previous audit snapshot.

## Changes

- Replace background-download busy polling with a cancellable waiter. Coordinate each system task's completion with a thread-safe, per-task gate, including expiration before actor initialization. Cancel pending system requests when the user pauses, reject late callbacks, and clear pending state on early expiration.
- Keep a single download worker. Wait for cancellation before cleanup or replacement, defer resume while cleanup is active, deduplicate queued chapters before touching temporary files, and protect new source queues from stale task completion.
- Count failed page writes as failures; only announce successful downloads after final move/compression succeeds. Clear download-cache state when removing all downloads.
- Back off overdue library refresh attempts when refresh cannot proceed, including empty-library and network-policy skips.
- Drain tracker page updates by revision. Preserve progress queued during network requests, keep failed revisions for a later retry, and do not retry an unchanged revision repeatedly within one drain. Apply chapter offsets before comparing tracker progress and use the candidate progress for completion state.
- Correct the legacy Wasm HTTP chunk slice and guard index overflow.
- Use full chapter identifiers during source migration and finish the migration notification after all migration requests.
- Treat backup writes as fallible: atomically write, report failure, and only update successful-backup metadata after success.
- Bound stored/pending logs and serialize remote log delivery.
- Process legacy multiarray upscaling tiles sequentially rather than accumulating asynchronous intermediate buffers. Clamp edge reads, bound destination writes, and validate Float32 planar RGB shapes/strides before pointer conversion.
- Bound text-pagination look-ahead instead of copying the whole remaining chapter on each page. Guard delayed reader restoration and page loads against newer chapter/user navigation; use each preload call's returned pages rather than shared preloaded state, and reject stale adjacent-chapter loads.
- Propagate Webtoon image-processing cancellation and reject stale page-load results.
- Serialize pagination requests, reject stale query/listing results, deduplicate by key, and bound automatic empty-page requests.
- Stop and reuse carousel timers appropriately; handle empty carousel data and duplicate-page mapping.
- Index waterfall attributes by column and binary-search visible ranges instead of scanning every loaded item per query. Periodically remove expired cover-recovery entries.
- Harden dictionary import/update/delete transactions, history search/load generations, Core Data clear/deduplication and integer boundaries, OCR character-to-box alignment, and migration ordering/cancellation.
- Validate backup integer widths before restore, wait for restore work to settle, preserve successful-backup metadata on failure, and retry failed automatic backups with bounded delay.
- Encode form bodies strictly, set OAuth token content types, honor URLSession timeout arguments, and cancel the correct source-list reload task.
- Validate the Kavita OIDC callback host/path and handle it only once; keep cookies isolated and filter them by host, path, secure transport, and expiry. Match WKWebView cookies on DNS label boundaries and JSON-serialize local-storage keys before embedding them in JavaScript.
- Preserve deferred download deletions across failures and refresh manga download state when a deletion fails; ensure the legacy-source notice observes the completed source-list load; serialize source package imports and destructive source removals across their filesystem replacement windows.
- Wait for WebKit cache-removal completion before finishing source-cache clearing. Allow cancelled initial source-home loads to retry, reject queued partial-home events after a full response, and reset interrupted listing loads.
- Encode generic PKCE token requests as form data, require a successful HTTP response and a nonempty access token, and prevent duplicate login sessions.
- Use rendered page text for pagination fallback instead of slicing raw Markdown with rendered UTF-16 offsets.
- Reject incomplete custom-source backups and malformed category field types during decoding; preflight custom-source restoration and check object creation before saving. Convert nonfinite/out-of-range volume numbers without trapping, preserving truncation for valid fractional values.
- Preserve legacy base64 image pages, manga summary URLs and tags, and compare chapter identity fields directly instead of comparing hash values.
- Bound live log subscription buffers, create the initial log snapshot and subscription in one actor operation, and propagate export failures to prevent sharing a missing or stale log file. Clearing replaces the cancelled UI observation and atomically clears/registers/returns the new store snapshot; pre-clear buffered entries cannot populate the replacement observation (`AUDIT_LOG_CLEAR_FINAL.md`).
- Break Search hosting-controller callback retain cycles, reject stale source-list loads, and restart the current query when the source set changes.
- Retain and cancel self-hosted setup submissions on exit, reject cancelled authentication responses before source creation, and discard OIDC callbacks after close/removal. Serialize custom-source identifier allocation and database writes; return failure on save errors and publish settings/state only after a successful save.

- Guard Source/Home header refreshes and bookmark database results against superseded requests and newer library notifications. Include display fields and item counts in Home content/layout tokens; share listing bookmarks with its child list.
- Replace the Home grid's recurring 1.5-second pagination wakeup with entry-driven loading. Skip at most three empty/duplicate pages per request and expose an explicit Continue action when the batch makes no progress, including an empty first batch.
- Normalize regional source-language identifiers before filtering and remove the legacy All placeholder from the language menu. Keep dictionary media owners alive through synchronous borrowed-data callbacks and explicitly copy media that escapes the callback.
- Build manga-detail download statuses with one directory snapshot on DownloadManager's actor instead of scanning the same archive directory per chapter on the main actor. Reject superseded/cancelled snapshots and preserve keys changed by download notifications during the scan, without repeatedly rescanning on progress events. Add storage fixtures for archive case, dotted/sanitized identifiers, staging, failure precedence, metadata and missing directories.
- Guard manga-detail history, bookmark and downloaded-chapter snapshots against newer requests or migration; retain intervening UI edits and invalidate snapshots after a whole-list clear. Replace quadratic downloaded-chapter membership checks with a key set and use one consistent sort order for mixed/missing/nonfinite chapter metadata. Preserve existing chapters when source refresh fails and roll back failed refresh saves before reporting success.
- Compare complete Settings download snapshots, including equal-size retry failure state, chapter metadata, manga title and cover. Sort chapter snapshots before comparison to avoid republishing the same displayed order. Two additional direct-entry regression methods cover these paths (`AUDIT_DOWNLOAD_SNAPSHOTS_FINAL.md`).
- Capture the manual system-translation host's configuration generation when building its SwiftUI task and reject an outdated generation before consuming the queue. A delayed old-language host can no longer adopt the replacement language's generation (`AUDIT_TRANSLATION_HOST_FINAL.md`); native TranslationSession behavior remains untested.
- Enumerate the optimized chapter-replacement input explicitly and create new chapters in original input order, preserving first-occurrence metadata, duplicate removal and linear complexity. Two database regressions cover order/idempotence and unlocked replacement with retained history (`AUDIT_CHAPTER_REPLACEMENT_FINAL.md`).
- Convert imported/stored dates to Unix seconds with exact Int conversion after truncation. Manga runner conversions omit unrepresentable dates; reading history returns its existing unknown-date sentinel without losing progress. Three regressions include a real backup decode/restore/read entry (`AUDIT_DATE_CONVERSION_FINAL.md`).

- Apply category/group moves and batch deletions once in a fresh background context, resolving actual objects within one kind and rejecting stale/ambiguous snapshots. Publish list/lock changes only after save; preserve hidden malformed groups and unrelated view-context edits ([category transaction report](<AUDIT_CATEGORY_TRANSACTIONS_FINAL.md>)).
- Keep Cloudflare's real challenge lock through cleanup, coalesce hosts, install completion before navigation, and reject old UUID callbacks. Six regression declarations exercise the production actor with controlled side effects; real WebKit remains untested ([Cloudflare report](<AUDIT_CLOUDFLARE_FINAL.md>)).
- Restore the old source package on installation/persistence failure, propagate local import save failure, and retain recoverable archives for scan retry. OAuth sessions now invalidate stale refresh/login results on logout or account change, use singleflight refresh, and propagate service read/write failures ([Sources](<AUDIT_SOURCES_FINAL.md>), [Tracking](<AUDIT_TRACKING_FINAL.md>)).

- Reject enhanced-tracking work from obsolete source generations. Keep the Core Data check and synchronous save in one guarded commit, publish notifications after unlocking, retain queue revisions across network awaits, discard unverifiable restored enhanced updates, and adapt source-removal throws/reset/reload boundaries ([enhanced tracking report](<AUDIT_TRACKING_ENHANCED_FINAL.md>)).

## Added regression coverage

Swift tests cover source pagination/filter changes, global-search source replacement/removal with late responses, reader cache identity and stale responses, carousel and waterfall boundaries, bounded log history, background-task completion and cancellation, download storage/cache invalidation, backup integer validation, database/dictionary regressions, OCR alignment, JSON values, blocking tasks, and text pagination. New test files use the existing filesystem-synchronized Xcode test group; they have **not** been run in this environment.

## Verification actually performed

- Source/diff review, including follow-up corrections to cancellation and revision handling.
- Final repository-wide text scan at 2026-12-11T15:08:45.608Z: 530 Swift files, comprising 476 production, 53 test files and 1 support file; 277 `@Test` declarations and 10 XCTest methods. Macro counting includes `@MainActor @Test` on the same line. No conflict markers, trailing whitespace or missing final newlines. These are text checks, not Swift syntax/type checking.
- Independent waterfall-index comparison with full-scan results (20 layouts, 12,000 items per layout, 1,000 queries per layout).
- Independent tracker-drain model checks for five cases: same-key replacement during upload; failed entry plus newly queued entry; restored failure retried once per drain; a later batch entry replaced before upload; and a replaced entry whose upload fails.

The algorithm models do not execute the Swift implementation. **Swift compilation, the Swift test suite, simulator/device tests, frame rate, CPU, memory, and thermal measurements were not run:** this iOS-hosted environment has no Swift compiler, Xcode, or Instruments.

## Remaining work and known risks

- Full-file coverage reconciliation is complete: 476/476 unique production paths, zero missing evidence. Sources replacement/save rollback and OAuth lifecycle/service error repairs are implemented. Category/group batch transactions and Cloudflare cleanup generations have been reviewed with regression source and text/model checks. Enhanced-tracking generation checks now cover registration, core binding, page/history commits, persisted queue restoration and source lifecycle; Settings reports registration/deletion failures ([enhanced tracking](<AUDIT_TRACKING_ENHANCED_FINAL.md>)). Final static integration is complete. Settings clear/save failure gates and download/history revisions have a completed repair report ([Settings](<AUDIT_SETTINGS_FIXES_FINAL.md>)). Reading coverage, completed repairs, text checks, and native runtime validation are separate results.
- Run self-hosted setup through slow/cancelled basic, API-key, OIDC, and no-login flows, including closing an OIDC sheet during cookie retrieval and leaving while a source mutation is queued. A database commit already in progress may finish; cancellation guards prevent a cancelled request from starting a later creation. Verify concurrent same-name custom-source creation and a failed database save on device.
- Compare overlapping edge tiles from the legacy upscaler on real images; seams remain a visual-quality risk, not a confirmed defect.
- Verify the new Markdown fallback, nonfinite/fractional volume, custom-source/category backup rejection, legacy conversion, live-log buffering/snapshot, and export-failure regression tests in a native test run. Tracker fixtures now use a unique source identity; pagination assertions also cover both ends of the rendered text.
- Pause/cancel can still wait for source-extension calls that ignore cancellation; request deadlines and extension cancellation behavior need device/network testing. `TitleTranslation` also waits for its task group to settle after timeout, so an unresponsive system translation call may delay return.
- Dictionary importer path traversal remains dependent on the third-party importer enforcing destination-directory constraints; Core Data duplicate relationship selection needs testing against real stores, especially duplicate library/local-file records.
- Run the native build and test suite. Exercise slow/cancelled requests, rapid pause/resume/cancel, disk-full/compression failures, migration, and background-task expiration on supported hardware.
- Measure scrolling, reader pagination, upscaling peak memory, and background energy use on device before claiming user-visible performance or temperature improvements.
- DownloadCache is now an actor: initial enumeration and cache mutation run off the main actor, with async query callers adapted. Manga-detail filtering and locked-chapter selection consume the loaded status snapshot. The synchronous getDownloadStatus compatibility path remains in some terminal notifications/other callers and still needs native latency measurement; actor/Sendable changes have not been compiled here.
- The required full-file review and static integration are complete; proceed with the authorized audit-branch commit and push. Native compilation/test/device verification remains a distinct next step.
