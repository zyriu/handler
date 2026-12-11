# Handler

Handler is a Something Need Doing (SND) macro for Final Fantasy XIV. Choose a session’s activities in SND’s macro settings. Handler can run two Gold Saucer GATEs (Air Force One and Any Way the Wind Blows), board ocean fishing voyages, collect retainer ventures (with optional post-retainer inventory cleanup), and farm Heaven-on-High (HoH) hoards.

## Install

1. In SND, import [Handler.lua](https://github.com/zyriu/handler/blob/main/Handler.lua) (or paste its contents into a normal SND macro). `Handler.lua` is a self-contained single-file bundle with `dependencies: []`, so SND does not need to fetch multiple remote module files or hit GitHub’s API rate limit on restarts. If you are upgrading from an older multi-dependency version, stop the old macro and re-import `Handler.lua`.
2. Under **Activities**, check the activities you want, then edit the single `PriorityOrder` field. Configure the plugins those activities use. Start idle inside your preferred inn when fishing or collecting retainers. A GATEs-only or HoH-only session can start elsewhere while idle.
3. If the macro is named `Handler`, use `/snd run Handler` to start and `/snd stop Handler` to stop and print the session report.

### Building from source

The individual `.lua` files in this repository are the editable source modules. After editing any module or `launcher.lua`, rebuild the single-file `Handler.lua` bundle before committing or importing into SND:

```sh
python3 build.py
```

Use `python3 build.py --check` to verify that `Handler.lua` matches the source modules. To enable the repository pre-commit hook on a fresh clone:

```sh
git config core.hooksPath .githooks
```

## Session priorities

The first name in `PriorityOrder` has the highest priority. For example, `GATEs, Fishing, HoH` gives GATEs first choice. Unchecked activities are skipped. Checked activities omitted from the field follow in the default order of GATEs, Fishing, Retainers, HoH. If upgrading from numeric priorities, enter your preferred order once. Handler reads settings at startup and prints the activity order. A missing plugin skips the affected activities for that session.

When two event windows overlap, the higher-ranked activity gets the next departure. If fishing is open and a higher-ranked GATE is still in the future, Handler can board and finish the voyage. Each time the character becomes free, Handler checks the windows again. An always-ready HoH ranked first can occupy the whole session.

Lower-ranked HoH attempts and retainer visits must fit before higher-ranked events, including travel and the safety buffer. Sixth Sense uses its own, longer time estimate. Pending breaks run between activities when they fit. Enable breaks and achievement tracking independently in the macro settings.

## Required configuration

- Ocean fishing requires AutoHook, Lifestream, and vnavmesh. Configure AutoHook's full-auto ocean fishing to return to your preferred inn and disable conflicting external scheduling. The scheduler enables AutoHook for the trip and disables it afterward.
- If AutoRetainer is loaded, disable multi-mode for every Handler session. For retainer visits, select the retainers to process, configure AutoRetainer to close the list and disable itself afterward, and turn off waiting for retainers due within five minutes.
- Saucy: MappingTheRealm installed, Air Force One enabled, Any Way the Wind Blows with automatic movement enabled, Slice Is Right disabled, **Wait Between GATEs** selected, and its retainer bell trips disabled. Handler also requests Idle mode before starting Saucy.
- Set Lifestream’s inn shortcut to the same inn where you start Handler. Handler uses it to return for retainer visits and ocean fishing.
- For HoH, prepare a floor 11 save and matching gearset, enable vnavmesh, and select the save in the launcher's `SaveSlot` setting. Each call to the HoH routine runs one attempt.
- Begin with supervised tests of each activity. Select one activity in SND to test it on its own. Plugin versions and reflection interfaces can change.

## Files

| File | Purpose |
| --- | --- |
| `Handler.lua` | Generated self-contained SND macro bundle (`dependencies: []`) |
| `launcher.lua` | SND metadata template, callbacks, and entrypoint |
| `build.py` | Bundles `launcher.lua` and all modules into `Handler.lua` |
| `config.lua` | Fallback settings, travel times, cleanup thresholds, and duration estimates |
| `core.lua` | Shared helpers, plugin interfaces, navigation, sound |
| `stats.lua` | Activity counters, Quick Exploration count, session report |
| `achievements.lua` | Modular achievement progress reader, Hoard/Tank goal tracking, job selector |
| `breaks.lua` | Break intervals, durations, and resumption after interruptions |
| `cleanup.lua` | Post-retainer inventory desynthesis for bags 1–4 |
| `retainers.lua` | Bell and AutoRetainer handoff |
| `fishing.lua` | Ocean-fishing scheduling and AutoHook handoff |
| `gates.lua` | Saucy prediction, scheduling, runner and observed phase tracking |
| `hoh.lua` | Heaven-on-High entry, hoard search, exit, and result tracking |
| `scheduler.lua` | Startup, priority loop, cleanup |

## Session report

When you stop Handler normally in SND, it prints the session report in game chat and logs a copy to Dalamud's log (`/xllog`).

The report includes elapsed time, GATE entries and finishes, fishing trips boarded and returned, HoH attempts and hoards per hour, and time on break. GATE and fishing totals reflect observed participation and return.

**Quick Explorations completed** counts each retainer separately. With Retainers selected, Handler checks AutoRetainer at startup, at bell visits, periodically between activities, and on stop. A Quick Exploration counts when its timer has expired and the retainer is observed idle or on a new assignment. A venture already waiting at startup counts when collected during the run. If retainer data is unavailable, the report labels the count as partial or unavailable. A crash or forced termination may prevent the report from being written.

## Inventory cleanup

Under **Inventory Cleanup**, `EnableInventoryCleanup` runs an optional desynthesis pass on bags 1–4 (`Inventory1`–`Inventory4`, never Armory Chest) after a bell visit where AutoRetainer reported ready ventures and then cleared them.

- Starts with `InventoryCleanupDryRun` enabled by default so you can inspect `WOULD DESYNTH` / `KEEP` entries in `/xllog` before turning on live desynthesis.
- Preserves Armoire-eligible items unless Allagan Tools reports a stored copy and AutoRetainer confirms it from the current character’s loaded cabinet. If live cabinet data is unavailable, Handler keeps the item.
- Desynthesizes level 100 equipment or equipment that still grants desynthesis XP below `DesynthCap` (default `780`).
- Pauses cleanly between items if a higher-priority GATE or ocean fishing departure is approaching, or if fewer than 3 free inventory slots remain.
- Configure `DesynthCap`, `InventoryCleanupMaxActions`, and `InventoryCleanupProtectedItems` in `config.lua`, then rebuild `Handler.lua` with `python3 build.py`. A zero action limit skips live desynthesis and still allows dry-run previews.

## Achievement tracking

Select achievement trackers in SND’s **Achievements** settings. Their target tiers and tank gearsets are configurable in `config.lua`. Handler reads *For the Hoard* and *The Trouble with Buried* from the current character’s achievements. Under **Heaven-on-High**, `StopOnAchievement` can stop HoH on the active mode’s final achievement even when the general hoard tracker is off.

- **`EnableHoardAchievements`**: checks *For the Hoard* (up to `HoardTargetTier`, default `VII` / 30,000) and optionally *The Trouble with Buried* (`I`–`II`, controlled by `RequireSixthSense`). If all configured Hoard achievements are complete, Handler notifies you and disables HoH for the session.
- **`EnableTankAchievements`**: checks *But Somebody's Gotta Do It* (`PLD`/`WAR`/`DRK`, controlled by `IncludeLegacyTankMounts`; Gunbreaker has no legacy achievement) and *Tank You, \<Job\>* (`PLD`/`WAR`/`DRK`/`GNB` up to `TankTargetTier`, default `VI` / 900). Picks the next incomplete tank job in `TankJobPriority` order, exposes `Handler.GetTankGoal()` and `Handler.SwitchToTankJob(job)` (using `TankGearsets`) for AutoDuty integration, and prompts you once all configured tank achievements are complete.

On startup, Handler queries achievement progress via SND 15.16+'s native `Player.Achievements` API (completely headless, no `/achievements` window needed), falling back to `FFXIVClientStructs` (opening `/achievements` once if not yet loaded) on older SND builds. If the fallback cannot bind on a given client patch, Handler logs a diagnostic dump to `/xllog` and `Handler-ach-diag.txt` without aborting other activities.

## HoH integration

Handler includes an editable copy of HeyKupo’s v1.4.5 hoard routine in `hoh.lua`, bundled into `Handler.lua` by `build.py`.

HoH initializes on first use and reuses its setup across entries. Each entry records its result before leaving the floor. Handler checks priorities and breaks after every exit and can immediately choose HoH again. Routine totals appear in the final Handler report. The persistent tally is saved per result, and `RecordSpots` enables detailed floor data collection. Edit `HoHActionDelays` in `config.lua` to tune the pauses before selecting the entry option, choosing a save, confirming entry, and using Intuition. Set `QuietHoH` to `false` for routine progress messages. Edit `Interval()` and `Duration()` in `breaks.lua` to change how often Handler rests between activities and for how long. After editing any module, run `python3 build.py` to update `Handler.lua`.

## Limitations

Internal plugin APIs and some SND configuration/cache behavior have not been verified in a running game client. Time budgets are estimates. FFXIV unattended gameplay automation may violate the game's terms; timing changes do not establish any protection against account action.

The HoH routine is adapted from HeyKupo’s MIT-licensed script. The license is included in `hoh.lua`. [GetItDoneKupo v1.4.5](https://github.com/HeyKupo/GetItDoneKupo/tree/v1.4.5/HoH)

GATE prediction follows [Saucy](https://github.com/PunishXIV/Saucy)'s timeline logic.
