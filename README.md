# Handler

Handler is a Something Need Doing (SND) macro for Final Fantasy XIV. Choose a session’s activities in SND’s macro settings. Handler can catch timed big fish from your GatherBuddy Reborn list with your own AutoHook presets, run two Gold Saucer GATEs (Air Force One and Any Way the Wind Blows), board ocean fishing voyages, collect retainer ventures (with optional post-retainer inventory cleanup), and farm Heaven-on-High (HoH) hoards.

## Install

1. In SND, import [Handler.lua](https://github.com/zyriu/handler/blob/main/Handler.lua) (or paste its contents into a normal SND macro). `Handler.lua` is a self-contained single-file bundle with `dependencies: []`, so SND does not need to fetch multiple remote module files or hit GitHub’s API rate limit on restarts. If you are upgrading from an older multi-dependency version, stop the old macro and re-import `Handler.lua`.
2. Under **Activities**, set each activity’s priority (`1` is highest, `0` disables the activity). Configure the plugins those activities use, then start Handler anywhere while idle.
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

Each activity has a priority number from `1` (highest) to `9`, with `0` disabling it (`BigFishPriority`, `GatesPriority`, `FishingPriority`, `RetainersPriority`, `HoHPriority`). For example, setting `GatesPriority` to `0`, `RetainersPriority` to `0`, `FishingPriority` to `1`, and `HoHPriority` to `2` disables GATEs and retainers, gives Ocean Fishing highest priority, and runs HoH second. Ties follow the default order of Big Fish, GATEs, Fishing, Retainers, HoH. Handler reads settings at startup and prints the activity order. A missing plugin skips the affected activities for that session.

When two event windows overlap, the higher-ranked activity gets the next departure. If fishing is open and a higher-ranked GATE is still in the future, Handler can board and finish the voyage. Each time the character becomes free, Handler checks the windows again. An always-ready HoH ranked first can occupy the whole session.

Lower-ranked HoH attempts and retainer visits must fit before higher-ranked events, including travel and the safety buffer. Pending breaks run between activities when they fit. Enable breaks and achievement tracking independently in the macro settings.

## Big fish

Set `BigFishPriority` above `0` to have Handler catch the timed fish on your active GatherBuddy Reborn (GBR) auto-gather lists. It is off by default; `1` is recommended because the windows are rare. For each fish, Handler:

1. Reads its next window from GBR, including the windows of its intuition and mooch fish, and skips fish you already have enough of.
2. Leaves early enough for travel and prep. A lower-ranked GATE or voyage that would run into the departure is passed over.
3. Lets GBR travel to the spot with GBR's own AutoHook use temporarily switched off, then stops GBR and restores its settings.
4. Selects your AutoHook preset and starts fishing. AutoHook does the rest, including switching between staged presets.
5. Stops when the fish is caught or the window is over, restores your AutoHook preset, and returns to the inn.

**Preset names.** The preset, or the folder holding its stages, must contain the fish's full name, in any case (or be its item ID): `The Ruby Dragon`, a shared one like `Skyfrond + Moonmarking Saucer`, or `The Ruby Dragon - 1 - Angler Stacks`, `The Ruby Dragon - 2 - ...`. An exact name wins over a partial one. Handler starts the lowest-numbered stage; your presets must switch to the later ones and pick the bait. A fish without a matching preset is skipped and named in the log.

**Prep time** is estimated from the number of stages, intuition fish and mooches, up to 15 minutes. To set it exactly, add the fish to `BigFishPrepOverrides` in `config.lua` (in seconds) and rebuild, or edit the same table in the bundled `Handler.lua`.

Spearfishing, ocean fish and fish without a window are ignored. GBR must have auto-gather stopped when Handler starts, a navigation plugin, a Fisher gearset, and its fish data collection option enabled, which it requires for fishing. Keep bait stocked.

## Required configuration

- Ocean fishing requires AutoHook, Lifestream, and vnavmesh. Configure AutoHook's full-auto ocean fishing to return to your preferred inn and disable conflicting external scheduling. Handler automatically enables AutoHook and its ocean Full Auto (`OceanTrip.FullAuto` and `AutoOceanFish`) for the trip, and disables AutoHook and `OceanTrip.FullAuto` afterward.
- If AutoRetainer is loaded, disable multi-mode for every Handler session. For retainer visits, select the retainers to process, configure AutoRetainer to close the list and disable itself afterward, and turn off waiting for retainers due within five minutes.
- Saucy: MappingTheRealm installed, Air Force One enabled, Any Way the Wind Blows with automatic movement enabled, Slice Is Right disabled, no games added under **Games Between GATEs**, and its retainer bell trips and open tournaments disabled. Handler also temporarily enforces idle mode (clearing between-GATE games, retainer bell trips, and open tournaments) while running a GATE and restores those settings afterward.
- Configure Lifestream’s inn shortcut for your preferred inn. Handler can start anywhere while idle and uses Lifestream’s inn shortcut to travel to an inn for retainer visits and ocean fishing.
- For HoH, prepare a floor 11 save and matching gearset, enable vnavmesh, and select the save in the launcher's `SaveSlot` setting. Each call to the HoH routine runs one attempt.
- Begin with supervised tests of each activity. Select one activity in SND to test it on its own. Plugin versions and reflection interfaces can change.

## Files

| File | Purpose |
| --- | --- |
| `Handler.lua` | Generated self-contained SND macro bundle (`dependencies: []`) |
| `launcher.lua` | SND metadata template, callbacks, and entrypoint |
| `build.py` | Bundles `launcher.lua` and all modules into `Handler.lua` |
| `config.lua` | Fallback settings, travel times, macro names, and duration estimates |
| `core.lua` | Shared helpers, plugin interfaces, navigation, sound |
| `stats.lua` | Activity counters, Quick Exploration count, session report |
| `gm.lua` | Anti-GM watcher (nearby GM scan, GM chat, Mordion Gaol), alerts, emergency stop |
| `achievements.lua` | Modular achievement progress reader, Hoard/Tank goal tracking, job selector |
| `breaks.lua` | Human-like break intervals, durations, skipped-GATE scheduling, and resumption |
| `cleanup.lua` | Post-retainer handoff to the local `Clean Inventory` SND macro |
| `retainers.lua` | Bell and AutoRetainer handoff |
| `fishing.lua` | Ocean-fishing scheduling and AutoHook handoff |
| `bigfish.lua` | Big fish windows, GBR travel, AutoHook preset handoff |
| `gates.lua` | Saucy prediction, scheduling, runner and observed phase tracking |
| `hoh.lua` | Heaven-on-High entry, hoard search, exit, and result tracking |
| `scheduler.lua` | Startup, priority loop, cleanup |

## Session report

When you stop Handler normally in SND, it prints the session report in game chat and logs a copy to Dalamud's log (`/xllog`).

The report includes elapsed time, GATE entries and finishes, reasons for missed GATEs, big fish caught, fishing trips boarded and returned, HoH attempts and hoards per hour, and time on break. GATE and fishing totals reflect observed participation and return.

**Quick Explorations completed** counts each retainer separately. With Retainers selected, Handler checks AutoRetainer at startup, at bell visits, periodically between activities, and on stop. A Quick Exploration counts when its timer has expired and the retainer is observed idle or on a new assignment. A venture already waiting at startup counts when collected during the run. If retainer data is unavailable, the report labels the count as partial or unavailable. A crash or forced termination may prevent the report from being written.

## Inventory cleanup

Under **Session**, `EnableInventoryCleanup` (off by default) triggers your local SND macro named `Clean Inventory` (`/snd run "Clean Inventory"`) after a bell visit where AutoRetainer reported ready ventures and then cleared them.

- The cleanup logic and dry-run toggle stay in your local `Clean Inventory` SND macro rather than in this repository.
- Handler waits for `Clean Inventory` to finish (watching for its `[Inventory Cleanup]` completion echo, with an idle fallback if no echo is sent while desynthesis is inactive).
- If a higher-priority GATE or ocean fishing departure approaches, or if you stop Handler, Handler sends `/snd stop "Clean Inventory"` and waits for any active desynthesis animation to clear before moving on.
- To change the target macro name (`InventoryCleanupMacro`) or handoff timeouts, edit `config.lua` and rebuild `Handler.lua` with `python3 build.py`.

## Breaks

Under **Session**, `EnableBreaks` (on by default) schedules longer, human-like breaks between activities without causing missed GATEs or ocean fishing voyages:

- **Intervals & durations**: By default, breaks become due after ~55–135 minutes of active time and last ~6–24 minutes (weighted around ~12–18 minutes). Configure `BreakIntervals`, `BreakDurations`, `BreakSkippedGateThreshold`, `BreakOverdueClampAfter`, and `BreakMinFitDuration` in `config.lua`.
- **GATE & fishing protection**: Breaks check every enabled timed activity (GATEs and ocean fishing) regardless of priority order and will not start if they would overlap the next departure.
- **Skipped-GATE windows**: When GATEs are enabled and an unsupported GATE (such as Slice Is Right, Cliffhanger, or Leap of Faith) creates a ~35-minute gap while a break is approaching (65%+ into the active interval), Handler opportunistically takes a clean break during that window.

## Anti-GM alerts

Under **Safety**, Handler includes an anti-GM watcher modeled after `AutoFateGrind` / `AutoHuntGrinder`'s `GmAlertWatcher`:

- **Detection**:
  - Scans nearby player characters in `Svc.Objects` for GM `OnlineStatus` IDs (`1`–`3`), throttled by `GMScanInterval` (default `0.5s`).
  - Watches `OnChatMessage` for GM chat channels (`XivChatType` `80`–`94`: `GmTell`, `GmSay`, `GmShout`, `GmYell`, `GmParty`, `GmFreeCompany`, `GmLinkshell1`–`8`, `GmNoviceNetwork`).
  - Checks for entry into Mordion Gaol (`TerritoryType` `176`).
- **Reactions**:
  - `EnableGMAlert` (default on) toggles monitoring.
  - `GMAlertStopRun` (default on) immediately halts Handler and active automation plugins (Saucy, AutoHook, vnavmesh, HoH, AutoRetainer, and Clean Inventory).
  - Unmutes game sound, shows a Dalamud toast, prints a red chat alert, flashes the game window icon, and emits a single alert beep + in-game `<se.6>` echo (`GMAlertToast`, `GMAlertChat`, `GMAlertSound`, `GMAlertBeepCount`, `GMAlertBeepDurationMs`, `GMAlertBeepFrequencyHz` in `config.lua`).
  - `GMAlertCommands` in `config.lua` runs optional slash-prefixed chat commands (such as `"/logout"`).
  - `GMAlertKillGame` (default off) hard-terminates FFXIV via `/xlkill` as a last resort.

## Achievement tracking

Select achievement trackers in SND’s **Achievements** settings. Their target tiers and tank gearsets are configurable in `config.lua`. Handler reads *For the Hoard* from the current character’s achievements. Under **Heaven-on-High**, `StopOnAchievement` can stop HoH on *For the Hoard VII* even when the general hoard tracker is off.

- **`EnableHoardAchievements`**: checks *For the Hoard* (up to `HoardTargetTier`, default `VII` / 30,000). If complete, Handler notifies you and disables HoH for the session.
- **`EnableTankAchievements`**: checks *But Somebody's Gotta Do It* (`PLD`/`WAR`/`DRK`, controlled by `IncludeLegacyTankMounts`; Gunbreaker has no legacy achievement) and *Tank You, \<Job\>* (`PLD`/`WAR`/`DRK`/`GNB` up to `TankTargetTier`, default `VI` / 900). Picks the next incomplete tank job in `TankJobPriority` order, exposes `Handler.GetTankGoal()` and `Handler.SwitchToTankJob(job)` (using `TankGearsets`) for AutoDuty integration, and prompts you once all configured tank achievements are complete.

On startup, Handler queries achievement progress via SND 15.16+'s native `Player.Achievements` API (completely headless, no `/achievements` window needed), falling back to `FFXIVClientStructs` (opening `/achievements` once if not yet loaded) on older SND builds. If the fallback cannot bind on a given client patch, Handler logs a diagnostic dump to `/xllog` and `Handler-ach-diag.txt` without aborting other activities.

## HoH integration

Handler includes an editable copy of HeyKupo’s v1.4.5 hoard routine in `hoh.lua`, bundled into `Handler.lua` by `build.py`.

HoH initializes on first use and reuses its setup across entries. Each entry records its result before leaving the floor. Handler checks priorities and breaks after every exit and can immediately choose HoH again. Routine totals appear in the final Handler report. The persistent tally is saved per result, and `RecordSpots` enables detailed floor data collection. Edit `HoHActionDelays` in `config.lua` to tune the pauses before selecting the entry option, choosing a save, confirming entry, and using Intuition. Set `QuietHoH` to `false` for routine progress messages. Edit `BreakIntervals` and `BreakDurations` in `config.lua` (or `breaks.lua`) to change how often Handler rests between activities and for how long. After editing any module, run `python3 build.py` to update `Handler.lua`.

## Limitations

Internal plugin APIs and some SND configuration/cache behavior have not been verified in a running game client. Time budgets are estimates. FFXIV unattended gameplay automation may violate the game's terms; timing changes do not establish any protection against account action.

The HoH routine is adapted from HeyKupo’s MIT-licensed script. The license is included in `hoh.lua`. [GetItDoneKupo v1.4.5](https://github.com/HeyKupo/GetItDoneKupo/tree/v1.4.5/HoH)

GATE prediction follows [Saucy](https://github.com/PunishXIV/Saucy)'s timeline logic.
