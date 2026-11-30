# Workout recommendation decision tree

The lobby coach prescribes one next session using completed rides from the last 35 days, the rider’s goal, and the recovery information available today. A workout scheduled for today on Intervals.icu takes precedence in the lobby.

```mermaid
flowchart TD
    A["Combine local and Intervals.icu rides"] --> B["Assess recent work, training history and today's recovery"]
    B --> C{"Rest today?"}
    C -->|Yes| D["Show recovery reason and zero recommended TSS"]
    C -->|No| E["Choose session type, target TSS and effort limits"]
    E --> F{"Varied library workout within 10% of target and all limits?"}
    F -->|Yes| G["Rank matching workouts and offer similar alternatives"]
    F -->|No| H["Build a structured workout and calculate its planned load"]
    G --> I["Preview the ride and load it on request"]
    H --> I
```

## Training history and recovery

The coach merges local FIT and Intervals.icu summaries for the same activity. A local recording can identify a demanding ride even when easy spinning lowers the whole-ride average. Three accumulated minutes at 105% of FTP or ten at 90% count as evidence. Recorded FTP takes precedence over the current FTP setting. When overlapping records have load, the coach keeps the Intervals.icu load and retains effort evidence from the FIT file.

Current fitness and fatigue from Intervals.icu provide a load baseline. An explicit weekly target takes precedence. With sufficient local history the coach can derive a range from the four weeks preceding the current seven-day window. Missing TSS stays unknown.

Only today's Intervals.icu wellness row is used for current readiness. The fitness model requires positive fitness (CTL) and an available fatigue (ATL) value. Form is `CTL − ATL` and relative form is `form / CTL`. [Recovery rules](../lib/utils/workout/workout_coach_recovery.dart)

| Result | Rule |
| --- | --- |
| Rest from modeled load | Form ≤ −30, or form ≤ −10 with relative form ≤ −0.40. |
| Ease off from modeled load | Form ≤ −5 with relative form at or below the goal threshold (returning −0.10, consistent −0.20, endurance −0.25, performance −0.30). |
| Rest from reported recovery | Fatigue or soreness rated 4, at least two adverse signals, or one adverse signal plus modeled ease-off. |

Adverse signals are fatigue or soreness rated at least 3, unusually low sleep, unusually high resting heart rate, or unusually low HRV. Sleep, heart rate, and HRV are compared with medians from at least seven measurements in the prior 28 days.

## Session choice

The coach sizes a session from the median load of recent rides. When those loads are missing, current fitness can supply a baseline for aerobic work. A hard ride within the past 48 hours calls for easy spinning. The weekly load budget, session duration, and recovery assessment can reduce the dose or call for rest. These cutoffs are coaching heuristics. [Prescription rules](../lib/utils/workout/workout_coach.dart)

| Goal | On a well-recovered day with adequate history |
| --- | --- |
| Ease back in | Gentle power steps sized for a return to riding. |
| Stay consistent | Aerobic riding with occasional controlled sustained work. |
| Build endurance | A longer aerobic ride, with sustained intervals available after recent aerobic work. |
| Improve performance | Short high-intensity or longer threshold intervals. A second quality day requires an intervening aerobic ride and a minimum of three completed rides in the past seven days. |

For example, a rested performance rider with a history of 50 TSS sessions can receive a 60 TSS target. Four 65 TSS rides alongside twelve 50 TSS rides support a target of 69 TSS. A single 300 TSS ride among the 50 TSS sessions leaves the target at 60. The coach uses a recent upper percentile to limit how much a single exceptional ride can influence progression.

Cycling trials have used a large share of easy riding alongside targeted quality sessions and have found adaptations from both shorter and longer intervals. These findings inform the separation of easy and demanding days and the choice of interval formats. [Neal et al., 2013](https://doi.org/10.1152/japplphysiol.00652.2012) · [Rønnestad et al., 2015](https://pubmed.ncbi.nlm.nih.gov/24382021/)

## Matching and generating workouts

Saved, built-in and connected library rides share the same eligibility checks. The work intervals determine the session type. A candidate must meet the prescribed duration, training load, overall intensity and peak power limits. It also needs a meaningful change in power within the main set. A constant-power effort with a warm-up and cooldown, a cadence-only change or a token surge is ineligible. Open-ended, free-ride and max-effort profiles lack a usable planned TSS.

Among matches within 10% of the target load, the coach ranks by load and intensity and rotates among similarly scored workouts. Swapping a suggestion preserves the session type and stays within 10% of the original ride’s load.

When the library lacks a match, the coach generates a ZWO workout. Recovery and endurance sessions use rolling power steps. Quality sessions combine sustained efforts or short surges with easier blocks. The generator adjusts duration and power and checks the resulting profile using the same normalized-power TSS estimator as the library. Generated workouts load through the usual ride preview and start controls. [Workout generator](../lib/utils/workout/workout_coach_generator.dart)
