# Imported date conversion repair — 2026-12-11

Final integration review found three reachable trapping conversions from stored/imported Date values to Int: Manga.toNew, MangaObject.toNewManga, and CoreDataManager.getReadingHistory. Backup.load accepts finite JSON date seconds outside Int's representable range; BackupHistory.toObject preserves such dates. A later reading-history request previously converted them with Int(Double), which traps.

[Date.swift](Aidoku/Extensions/Foundation/Date.swift) now provides unixTimeSeconds using Int(exactly:) after rounding toward zero. Ordinary positive and negative fractional timestamps retain the previous truncation. Nonfinite and out-of-range values return nil. [Manga.swift](Aidoku/Core/Library/Models/Manga.swift) and [MangaObject.swift](Aidoku/Core/Database/Objects/MangaObject.swift) omit an unrepresentable nextUpdateTime in their runner models. [CoreDataManager+History.swift](Aidoku/Core/Database/CoreDataManager+History.swift) returns the existing -1 unknown-date sentinel while retaining the reading progress.

Three direct regressions were added to [DatabaseRegressionTests.swift](AidokuTests/DatabaseRegressionTests.swift), preserving its previous eight tests:

- Positive/negative fractional seconds and zero retain truncation; upper Int boundary, huge values, infinities and NaN return nil.
- Both production manga conversion methods handle valid, invalid and absent update dates.
- An actual JSON backup is loaded through Backup.load, restored through BackupHistory.toObject into an isolated in-memory Core Data store, then read through the asynchronous production getReadingHistory entry. The extreme date becomes -1 and its progress remains 7; an ordinary negative fractional timestamp remains -12.

Static source-wiring checks at 2026-12-11T13:56:13.535Z found all six assertions true: exact conversion, both model call sites, history sentinel, real backup restore/read entry, all three named regressions, and eleven total database tests. These are text assertions, not executed Swift behavior.

| File | Lines | SHA-256 |
|---|---:|---|
| [Date.swift](Aidoku/Extensions/Foundation/Date.swift) | 81 | `df7facf26a4efc49ba6c08e7ed92a528f1b637742db1ab5da769f039b4ce9026` |
| [Manga.swift](Aidoku/Core/Library/Models/Manga.swift) | 219 | `2abfa4e13ac05577332be1e25d1ae5748f2d26b96f73cb0379ac3fdf06766f00` |
| [MangaObject.swift](Aidoku/Core/Database/Objects/MangaObject.swift) | 213 | `6ea2506beb611df2c3c1c29a5be1edaffdbd21516eb91f6f8e8f7c122e42a84f` |
| [History](Aidoku/Core/Database/CoreDataManager+History.swift) | 348 | `249ead180dbf48f076cd0212c243ef755fed3c01ffebe751a2f5d6b359e9faf2` |
| [Database regressions](AidokuTests/DatabaseRegressionTests.swift) | 241 | `5fade3a32202b1015510e4935e4a620948cfc2871548e73cf5239ed6887c2019` |

The Swift tests have not been compiled or run: this iOS environment has no Swift/Xcode. Source wiring and text checks are static evidence only. Current-time-only conversions were not expanded into unrelated changes. No commit or push was performed.
