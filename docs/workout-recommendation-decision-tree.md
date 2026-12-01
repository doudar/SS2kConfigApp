# Workout recommendation decision tree

The lobby coach prescribes the next session using the active rider’s completed rides from the last 35 days, coaching configuration, and available recovery information. A workout scheduled for today on Intervals.icu takes precedence in the lobby.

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

When a rider starts an in-app workout, the app remembers the coach or calendar workout prescribed for that day and the rider’s FTP. On save, it compares measured power with the work intervals and shows the result. Skipping a repetition or ending early counts toward partial completion. Missing power can leave a repetition unscored. Choosing another workout records a substitution. The substitute contributes its own recorded duration, load, and intensity. Imported activities with no matching local recording still contribute to training history.

Only today's Intervals.icu wellness row is used for current readiness. The fitness model requires positive fitness (CTL) and an available fatigue (ATL) value. Form is `CTL − ATL` and relative form is `form / CTL`. [Recovery rules](../lib/utils/workout/workout_coach_recovery.dart)

| Result | Rule |
| --- | --- |
| Rest from modeled load | Form ≤ −30, or form ≤ −10 with relative form ≤ −0.40. |
| Ease off from modeled load | Form ≤ −5 with relative form at or below the goal threshold (returning −0.10, consistent −0.20, endurance −0.25, performance −0.30). |
| Rest from reported recovery | Fatigue or soreness rated 4, at least two adverse signals, or one adverse signal plus modeled ease-off. |

Adverse signals are fatigue or soreness rated at least 3, unusually low sleep, unusually high resting heart rate, or unusually low HRV. Sleep, heart rate, and HRV are compared with medians from at least seven measurements in the prior 28 days.

## Session choice

The coach sizes a session from the median load of recent rides. When those loads are missing, current fitness can supply a baseline for aerobic work. A hard ride within the past 48 hours calls for easy spinning. The weekly load budget, session duration, and recovery assessment can reduce the dose or call for rest. These cutoffs are coaching heuristics. [Prescription rules](../lib/utils/workout/workout_coach.dart)

| Training principle | Session emphasis with adequate history |
| --- | --- |
| Recovery first | Gentle power steps sized for a return to riding. |
| Consistency | Aerobic riding with occasional controlled sustained work. |
| Aerobic endurance | A longer aerobic ride, with sustained intervals available after recent aerobic work. |
| Progressive overload | Short high-intensity or longer threshold intervals. Outside a concentrated interval block, a second quality day requires recovery spacing and at least three rides in the seven-day window. With Push further, two full days off can also provide the recovery between efforts. |

Polarized and pyramidal plans use recent session counts to decide when to schedule demanding work. Sweet spot uses sustained intervals at 88–94% of FTP before any individual power adjustment. Block periodization alternates a quality emphasis with a lighter week. Reverse periodization moves from shorter quality work toward aerobic duration. With Push further, prior threshold work counts toward recovery spacing, while the polarized planner tracks recent high-intensity work separately when deciding whether intervals are due. An established rider can gain one additional riding day in a regular training week, up to six days. An event date introduces a taper and post-event recovery. Forecast rides count toward prospective load and recovery spacing. Completed rides establish the athlete’s demonstrated capacity.

Under **Power prescription**, critical power and measured MLSS can anchor targets in watts. Power-duration mode interpolates available best-effort data and, when CP and W′ are available, budgets work above CP across repetitions. The metabolic option interpolates between FatMax, measured threshold, and maximal aerobic power entered from a test report. The app recalculates the resulting workout’s estimated TSS. Riders can inspect its profile before loading it. The W′ reserve and power ceilings are prescription heuristics. [Differential W′ model](https://pmc.ncbi.nlm.nih.gov/articles/PMC5362642/)

For example, a rested performance rider with a history of 50 TSS sessions can receive a 60 TSS target. Four 65 TSS rides alongside twelve 50 TSS rides support a target of 69 TSS. A single 300 TSS ride among the 50 TSS sessions leaves the target at 60. The coach uses a recent upper percentile to limit how much a single exceptional ride can influence progression.

Cycling trials have used a large share of easy riding alongside targeted quality sessions and have found adaptations from both shorter and longer intervals. These findings inform the separation of easy and demanding days and the choice of interval formats. [Neal et al., 2013](https://doi.org/10.1152/japplphysiol.00652.2012) · [Rønnestad et al., 2015](https://pubmed.ncbi.nlm.nih.gov/24382021/)

## Rider time preferences

The **Training calendar** opens on today and shows one week per page through the corresponding date next month, using the last day of shorter months. Each page shows calendar dates, the training phases covered, scheduled workouts, and forecast ride time. Future days assume the preceding rides go ahead. Riders can inspect or load a workout from a later week. Recorded rides feed the next forecast when they return to the calendar.

The coach subtracts completed riding from the local day’s preferred minutes. Monday defaults to flexible rest. With Push further, Sunday off and adequate training history and recovery can free Monday for a ride. Choosing **Rest day** for Monday makes the day off fixed. Tuesday through Friday default to 45 minutes. Saturday and Sunday default to 90 minutes each. A weekday can inherit the daily preference, have its own duration, reserve a rest day, or use **Coach decides** to leave its duration open. When fewer than five preferred minutes remain, the coach suggests rest. The maximum per session applies separately to every suggested ride, including alternatives, warm-up, recoveries and cooldown.

When available time is short, the coach lowers the TSS target at the intended intensity. A suitable library workout can exceed the remaining preferred time by up to 10%, capped at five minutes, if it fits the session maximum. Generated rides fit the remaining preferred minutes. Calendar entries keep their prescribed durations and the rider sees any time conflicts.

## Matching and generating workouts

Saved, built-in and connected library rides share the same eligibility checks. The work intervals determine the session type. A candidate must meet the prescribed duration, training load, overall intensity and peak power limits. It also needs a meaningful change in power within the main set. A constant-power effort with a warm-up and cooldown, a cadence-only change or a token surge is ineligible. Open-ended, free-ride and max-effort profiles lack a usable planned TSS.

Among matches within 10% of the target load, the coach ranks by load and intensity and rotates among similarly scored workouts. The forecast favors different workout profiles across the week, and the daily card can generate a substitute when the library has no alternative. Swapping a suggestion preserves the session type and stays within 10% of the original ride’s load.

When the library lacks a match, the coach generates a ZWO workout. Recovery and endurance sessions rotate among seven pacing patterns, including lengthening pulls and a stepped descent and climb. The rotation changes across weeks even for a rider who always trains on the same weekday. Each generated session includes a briefing and timed riding cues. Sustained work can use equal, lengthening, descending or alternating-power intervals. High-intensity options include grouped 30/30s and three-minute repetitions with equal recovery. The coach considers the three-minute format outside a taper when the rider has completed high-intensity work in the previous 28 days. If a format falls short of the target load, the coach tries the other eligible patterns within the same time and power limits. The generator adjusts duration and power and checks the resulting profile using the same normalized-power TSS estimator as the library. Generated workouts load through the usual ride preview and start controls. [Workout generator](../lib/utils/workout/workout_coach_generator.dart)
