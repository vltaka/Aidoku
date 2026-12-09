# Performance and correctness audit — 2026-12-09

## Scope and status

This is the first repair batch of an ongoing repository audit. It is **not** a statement that every source file has been reviewed or that the app is free of defects. The changes prioritize downloads, reader loading, source pagination, UI timers, tracker synchronization, backups, migration, and image processing.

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
- Bound text-pagination look-ahead instead of copying the whole remaining chapter on each page. Guard delayed reader restoration and page loads against newer chapter/user navigation.
- Propagate Webtoon image-processing cancellation and reject stale page-load results.
- Serialize pagination requests, reject stale query/listing results, deduplicate by key, and bound automatic empty-page requests.
- Stop and reuse carousel timers appropriately; handle empty carousel data and duplicate-page mapping.
- Index waterfall attributes by column and binary-search visible ranges instead of scanning every loaded item per query. Periodically remove expired cover-recovery entries.

## Added regression coverage

Swift tests cover source pagination and filter changes, reader chapter-cache identity and stale responses, carousel boundaries, indexed waterfall queries, bounded log history, background-task completion claims, and long Unicode pagination. New test files are included through the existing filesystem-synchronized Xcode test group.

## Verification actually performed

- Source/diff review, including follow-up corrections to cancellation and revision handling.
- Repository-wide Swift conflict-marker scan and added-line trailing-whitespace check.
- Independent waterfall-index comparison with full-scan results (20 layouts, 12,000 items per layout, 1,000 queries per layout).
- Independent tracker-drain model checks for five cases: same-key replacement during upload; failed entry plus newly queued entry; restored failure retried once per drain; a later batch entry replaced before upload; and a replaced entry whose upload fails.

The algorithm models do not execute the Swift implementation. **Swift compilation, the Swift test suite, simulator/device tests, frame rate, CPU, memory, and thermal measurements were not run:** this iOS-hosted environment has no Swift compiler, Xcode, or Instruments.

## Remaining work

- Review remaining dictionary/import, history, settings, provider/tracker implementations, persistence, and networking paths in depth.
- Run the native build and test suite. Exercise slow/cancelled requests, rapid pause/resume/cancel, disk-full/compression failures, migration, and background-task expiration on supported hardware.
- Measure scrolling, reader pagination, upscaling peak memory, and background energy use on device before claiming user-visible performance or temperature improvements.
- The initial download-cache scan still performs synchronous filesystem enumeration on the main actor; changing its synchronous public query contract needs a separate design and validation pass.
