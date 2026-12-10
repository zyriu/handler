# Handler

Handler is a Something Need Doing (SND) macro for Final Fantasy XIV. It schedules ocean fishing and two Gold Saucer GATEs, Air Force One and Any Way the Wind Blows. Between those events, it collects retainer ventures, runs HeyKupo’s Heaven-on-High (HoH) hoard routine when time allows, and takes breaks.

## Install

1. In SND, import the [Handler launcher](https://github.com/zyriu/handler/blob/main/Handler.lua). SND loads the modules listed in its metadata before running the launcher. If you are upgrading, stop the old macro before starting Handler.
2. Configure AutoHook, AutoRetainer, Saucy, Lifestream, and vnavmesh as described below. Start Handler while idle inside your preferred inn. Stop the macro normally in SND to generate the session report.

If you use a fork, point the nine Handler dependency URLs in `Handler.lua` to your fork and branch, then import that launcher into SND. Keep the HeyKupo dependency pinned to v1.4.5.

If you subsequently edit a module on GitHub, make sure SND reloads the updated dependency (refresh/reload its GitHub macro/dependency cache as appropriate for your installed SND version). Changes on GitHub are not applied to a currently running session. For a stable release, pin your module URLs to the same Git tag or commit instead of `main`.

## Required configuration

- AutoHook: full-auto ocean fishing configured to return to your preferred inn. Disable any conflicting external scheduling. The scheduler enables AutoHook for the trip and disables it afterward.
- AutoRetainer: selected retainers ready for ventures, multi-mode disabled, close the retainer list and disable the plugin after processing; avoid waiting for retainers due within five minutes.
- Saucy: MappingTheRealm installed, Air Force One enabled, Any Way the Wind Blows with automatic movement enabled, Slice Is Right disabled, **Wait Between GATEs** selected, and its retainer bell trips disabled. Handler also requests Idle mode before starting Saucy.
- Set Lifestream’s inn shortcut to the same inn where you start Handler. Handler uses it to return for retainer visits and ocean fishing.
- For HoH, prepare a floor 11 save and matching gearset, enable vnavmesh, and select the save in the launcher's `SaveSlot` setting. Each call to the HoH routine runs one attempt.
- Begin with supervised tests of each activity. Use the switches in `config.lua` if necessary. Plugin versions and reflection interfaces can change.

## Files

| File | Purpose |
| --- | --- |
| `Handler.lua` | SND metadata, callbacks, launcher |
| `config.lua` | Feature switches and timing budgets |
| `core.lua` | Shared helpers, plugin interfaces, navigation, sound |
| `stats.lua` | Activity counters, Quick Exploration count, session report |
| `breaks.lua` | Break intervals, durations, and resumption after interruptions |
| `retainers.lua` | Bell and AutoRetainer handoff |
| `fishing.lua` | Ocean-fishing scheduling and AutoHook handoff |
| `gates.lua` | Saucy prediction, scheduling, runner and observed phase tracking |
| `hoh.lua` | Pinned upstream source integration, one-attempt rule, quiet mode, result hook |
| `scheduler.lua` | Startup, priority loop, cleanup |

## Session report

Normal SND stop calls `OnStop()`. Handler prints a concise summary to game chat, writes the detailed output to Dalamud's log (`/xllog`), and attempts to save a timestamped `Handler-YYYYMMDD-HHMMSS.txt` under SND's plugin configuration directory.

The report includes elapsed time, GATE entries and finishes, fishing trips boarded and returned, HoH attempts and hoards per hour, and time on break. GATE and fishing totals reflect observed participation and return.

**Quick Explorations completed** counts each retainer separately. Handler checks AutoRetainer at startup, at bell visits, periodically between activities, and on stop. A Quick Exploration counts when its timer has expired and the retainer is observed idle or on a new assignment. A venture already waiting at startup counts when collected during the run. If retainer data is unavailable, the report labels the count as partial or unavailable. A crash or forced termination may prevent the report from being written.

## HoH integration

The original source is loaded as an SND dependency, and the integration reads the matching v1.4.5 source from SND's dependency cache to apply exact-once replacements in memory. No upstream file is modified. `Runs` is hard-coded to one in the patched source. `QuietHoH` in `config.lua` suppresses routine output (including individual progress messages); errors still propagate. The result hook counts actual `taken` outcomes, not merely visits. Existing HoH data files and achievement tracking remain intact.

If startup reports that the pinned source could not be located or patched, download the original [v1.4.5 hoh_hoard.lua](https://raw.githubusercontent.com/HeyKupo/GetItDoneKupo/v1.4.5/HoH/hoh_hoard.lua) and place it in the SND plugin configuration folder as `Handler-hoh-v1.4.5.lua`. The integration checks that local path first. HoH is disabled for that session on patch failure (the other activities can continue); it does not call the unpatched 100-run default. Restart Handler after correcting the source.

## Limitations

Internal plugin APIs and some SND configuration/cache behavior have not been verified in a running game client. Time budgets are estimates. FFXIV unattended gameplay automation may violate the game's terms; timing changes do not establish any protection against account action.

Upstream HoH credit: HeyKupo, [GetItDoneKupo / HoH v1.4.5](https://github.com/HeyKupo/GetItDoneKupo/tree/v1.4.5/HoH). GATE prediction follows [Saucy](https://github.com/PunishXIV/Saucy)'s timeline logic. The archive contains integration code only, not upstream plugin binaries or a redistributed copy of the HoH source.
