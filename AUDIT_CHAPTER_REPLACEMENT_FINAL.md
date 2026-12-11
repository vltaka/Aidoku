# Chapter replacement integration repair — 2026-12-11

The final diff review found that the optimized `setChapters` loop destructured `[AidokuRunner.Chapter]` elements as `(offset, chapter)` without calling `enumerated()`. This is a type error, independent of runtime behavior. The loop now enumerates the input explicitly.

The creation pass previously iterated dictionary values, making the returned newly created chapter list unordered. It now walks the original input once and uses the existing-ID dictionary to skip duplicates. The first occurrence supplies metadata and source order; repeated IDs do not create additional objects. Existing chapters still update in place, unlocked chapters are recreated, and stale/duplicate database rows are removed. The two passes remain linear in the input and persisted chapter counts, with no per-new-chapter manga lookup.

Changed production path: [CoreDataManager+Chapter.swift](Aidoku/Core/Database/CoreDataManager+Chapter.swift).

[DatabaseRegressionTests.swift](AidokuTests/DatabaseRegressionTests.swift) adds two direct production tests:

1. Nonalphabetic input order, duplicate IDs with different metadata, persisted source-order gaps, and an idempotent second replacement.
2. Locked duplicate/stale rows replaced by one unlocked chapter, with the existing reading history linked to the new row.

The existing six tests are preserved. Native Swift compilation and Core Data test execution have **not** run in this iOS environment. Text checks and source inspection do not substitute for the native build.

No commit or push was performed.
