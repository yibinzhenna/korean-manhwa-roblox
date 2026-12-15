# First-session and return-loop analytics

These Roblox custom events are sent by the server. Each is attempted once per
saved player profile, regardless of session. `CustomField01` is `New` on the
first visit and `Returning` when the loaded profile shows a previous visit or
progress. It is the cohort of the **session in which the event happened**, not
an acquisition source. No extra player or session IDs are sent.

| Event | Server condition | Numeric value |
| --- | --- | --- |
| `FirstSessionJoined` | A fresh profile is ready. | 1 |
| `FirstReturnJoined` | The first observed join with a returning profile. For pre-instrumentation players this is not necessarily visit two. | 1 |
| `TutorialStarted` | The server publishes an active onboarding guide; this does not imply the client rendered it. | 1 |
| `TutorialCompleted` | The guide reaches its terminal step without an explicit skip. This is guide progress, not a reward grant. | 1 |
| `TutorialSkipped` | The server accepts Skip on an active guide, including at the final step. Mutually exclusive with completion. | 1 |
| `FirstHallPull` | The Hall successfully grants the first pull batch and settles its cost. Opening the Hall does not count. | Pulls in that batch |
| `FirstStorylineAttempt` | The server dispatches an eligible Normal Storyline challenge to the arena bridge. Rejected requests outside the bridge don't count; the arena can still fail to start. | Storyline stage |
| `FirstStorylineClear` | Normal Storyline progress first advances, not an idle arena or Hard clear. | Seconds from profile ready to the clear in that session |
| `FirstIdleSpoilsClaim` | The server reports the first successful Idle Spoils chest collection via its existing bounty progress signal. | 1 |
| `FirstReturnSpoilsClaim` | The server settles the first successful Idle Spoils chest on any returning visit. Can coincide with the first chest; is not the automatic `ReturnGift` or the separate `SignInReturn`. | 1 |

Join precedes session milestones, tutorial start precedes its observed outcome,
and Storyline attempt precedes clear. Hall, Storyline and Spoils are independent
choices: no missing action is inferred from later actions in a single linear
funnel. Keep using the existing onboarding and `StoryProgress` funnels for
guide steps and **idle arena** milestones respectively.

The analytics flags are stored in the normal player profile. Existing saved
pulls, Storyline clears and guide progress aren't replayed. Pre-instrumentation
unsuccessful attempts and chest claims have no historical marker, so their
events mean first observed. Deduplication is best effort if the profile load or
save fails, or the server crashes before a save. Analytics delivery is not
retried; logging failure never blocks progression or rewards.

## Creator Hub dashboard recipe

1. In **Analytics → Explore**, select the custom events and start a baseline at the release date
   and use the same date range for all comparisons. Split by `CustomField01`
   where relevant. Use Roblox's platform/device breakdown where offered and the
   platform and source breakdowns on the **Acquisition** dashboard where
   available. Report unsupported breakdowns separately; do not infer or attach
   them to the custom events.
2. For first-visit conversion compare `New` **event counts**, not value
   sums, against `FirstSessionJoined`: tutorial start, completion and skip
   (also compare outcomes against starts), first Hall pull, and first Storyline
   attempt and clear. Compare first clear against first attempt as a progression
   guard. Track the average numeric value of `FirstStorylineClear` for `New`
   players alongside the clear rate; faster clears among fewer players are not
   necessarily an improvement.
3. On the **Retention** dashboard, record native D1 and D7 retention by
   acquisition cohort when available; compare only cohorts old enough to have
   reached the day in question. Use `FirstReturnJoined` and
   `FirstReturnSpoilsClaim` counts to monitor chest adoption, not as retention
   proxies. Their events can occur on different days, so don't divide daily
   counts to claim a return-visit conversion rate.
4. Compare matched pre-/post-change windows for the existing onboarding and
   `StoryProgress` funnel rates (or use the first stable post-release window
   as the baseline for new events). Check that early stage milestones and first
   Storyline clears don't regress while pull conversion and D1/D7 improve.
   Report differences in sample size and device/acquisition mix.
