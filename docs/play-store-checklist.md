# Google Play — what it takes to get Halved approved

Written 2026-08-21, when the Android side was still the untouched Flutter
template: it built with a debug key, called itself `golf_mobile`, and wore the
stock Flutter logo. This is the counterpart of `go-live-checklist.md`, which
covers the App Store.

**Updated 2026-12-01 — HALVED GOLF IS LIVE ON GOOGLE PLAY.** Production access
was granted 30 Nov at the third application; `3.0.0 (70)` published on 1 Dec.
Read "LIVE" for what it took on the day and for what the closed track is for
now, and "APPROVED" for the four links that were iOS-only and are now wrong
(two are fixed). §0 still records why testers could not download for weeks, and
the answer is not what it looked like.

The order below is deliberate. The account clock (§1) is the only item with a
mandatory two-week wait in it, so it starts first and everything else happens
while it runs.

---

## 0. Where things stand

**2026-12-01 — LIVE.** `3.0.0 (70)` is public at
`play.google.com/store/apps/details?id=golf.halved.app`, in the **United States
and Canada**. It is the same build the November closed test ran on. See "LIVE"
below for the day itself and for what the closed track becomes.

**2026-11-30 — PRODUCTION ACCESS GRANTED**, at the third application. See
"APPROVED". The history that got here starts with the line beneath.

**2026-09-24 — APPROVED. Halved Golf `2.9.1+39` is live on Closed testing -
Alpha.** Submitted 19 Sep, approved the same day. The listing, all 11
app-content items, contact details and category are done. One tester opted in;
**eleven more needed** before the production clock starts.

### The thing that cost weeks: internal testing is NEVER reviewed

Testers reported the app "fails to download". The opt-in page read
`You're a tester for golf.halved.app (unreviewed)` and the download died there.
A couple of people got through, most did not — which made it look like an
account or opt-in problem, and it is not.

**Root cause: an internal testing track has no review step at all.** The app
sat `Active · Not reviewed` on internal indefinitely, and Play would not serve
an unreviewed listing to ordinary tester accounts.

Completing the store listing does NOT fix this from the internal track. Only a
**closed** (or open/production) track carries a `Send the release to Google for
review` step, and that is the only route to clearing `(unreviewed)`. The closed
track's own task list is where the missing step is visible:

```
SET UP YOUR TRACK          CREATE AND ROLL OUT A RELEASE
  Select countries           Create a new release
  Select testers             Preview and confirm the release
                             Send the release to Google for review   <-- here
```

Hours were also lost to a wrong diagnosis (incomplete App content items). They
were genuinely incomplete and worth finishing, but they were never why
downloads failed.

**How to tell it worked:** the dashboard header drops the
`Draft app · Temporary app name 'golf.halved.app (unreviewed)'` line and reads
plain `golf.halved.app`; both tracks lose their `Not reviewed` tag; Publishing
overview empties.

### The internal track is PAUSED (2026-09-24) — deliberately

It was still Active and still serving **25 (2.7.0)** from 30 Aug, a month
stale. It did not actually bite (Play served the higher version code, 39, and
will not downgrade an installed app), but it was pointed at old code with the
whole tester list holding its opt-in link. Paused because:

- **Internal opt-ins do not count** toward the 12 testers or the 14-day clock.
  Only closed does. A tester left on internal is one not being counted.
- It removes any ambiguity about which build a tester gets.
- Its opt-in link stops competing with the closed one.

`Resume track` on the Internal testing page puts it back. Takes up to an hour
to propagate.

### The links testers need

```
1. Opt in:   https://play.google.com/apps/testing/golf.halved.app
2. Install:  https://play.google.com/store/apps/details?id=golf.halved.app
```

Step 1 FIRST. The install link shows nothing useful to someone who has not
opted in — which is exactly the dead end the old testers hit.

**Do NOT tell testers to search the Play Store.** A closed-testing app is not
reliably searchable even for opted-in testers, and the ones who cannot find it
will report the app as missing.

The old internal join URL (`.../apps/internaltest/4701572945338269346`) is
**superseded** and its track is paused.

### Historical (2026-08-30 — first bundle uploaded)

- Package name `golf.halved.app` is claimed and permanently bound to the listing.
  (Play briefly reported it as "already in use" during creation; that was the
  console being eventually consistent with itself, not a real collision. It
  cleared after ~30 seconds. Don't panic-rename on that error.)
- A tester must open a join link while signed into the Google account that is on
  the tester list — a device signed in as a different account silently does
  nothing.
- **2.7.0+25 was the live internal build**, installed on the moto g play from
  the Play Store (`installerPackageName=com.android.vending`), which proves the
  whole chain: upload keystore -> Play App Signing -> real device.
  (The first upload was accidentally a stale 2.6.1+25 bundle sitting on disk —
  `flutter build apk` does not refresh the `.aab`. **Rebuild the bundle
  immediately before every upload.**)
- Android App Links verified working -> §6.

### THE 14-DAY CLOCK — started 2026-09-26

**Twelfth tester opted in: Saturday 26 September 2026, ~21:19 PDT.** Confirmed
in Play Console the same evening — `Have at least 12 testers opted-in to your
closed test` went struck-through and its "N testers currently opted-in"
subtitle disappeared.

- **Earliest you can apply for production: Friday 10 October 2026.**
  Leave it to **Saturday 11 October** for a clean fourteen elapsed days —
  Google's wording is "opted in continuously for the *preceding* 14 days", and
  there is nothing to gain from testing the boundary.
- **Play shows a COUNT, never a countdown.** This entry is the only record of
  when the clock started; the console will not tell you.
- **It resets if the count drops below 12.** 17 names are on the list and ~12
  have opted in, so there is little margin. Nobody should tap
  `Leave test program` before 11 Oct.
- Shipping new builds into the closed track does NOT reset it (2.9.2+43 went
  out mid-clock). Only opting out does.

### THE CLOCK IS SATISFIED — 11 Oct 2026

Fifteen elapsed days against the required fourteen. Nothing below depends on
the calendar any more.

### DECLINED, AND THE CLOCK RESTARTED — reviewed Mon 12 Oct 2026, 9:10 PM

Applied 11 Oct, reviewed the next evening, and refused: *"your app requires
more testing before you can access production."* No reason beyond that, and
no question answered badly — the two criteria above it stay struck through,
so the application itself was fine.

**The fourteen days do not bank.** We served the clock from 26 Sep, applied
on day 15, and Google now wants *"at least 12 testers for 14 more days
**starting from the review date**"*. Time served before applying counts for
nothing once they decline, so a refusal costs a fortnight however long you
had already waited.

- **Earliest reapply: Monday 26 October 2026** (14 days from Mon 12 Oct,
  21:10). Leave it to **Tuesday 27 October** for the same reason the first
  clock was left to day 15 — there is nothing to gain from testing a
  boundary that Google measures and we cannot see.

**Nobody opted out — check this before anyone panics.** The console reads
"12 testers have currently been opted in for 3 days continuously", which
against a streak unbroken since 26 Sep looks like a reset. It is not: the
review was Monday 21:10, so three complete days had elapsed by Friday 16 Oct,
and 3 is exactly what a counter started at the review would show. The streak
itself is intact. **Confirm it the same way next time** — compare the figure
against days-since-review before reading it as a dropout, because the two
have very different costs.

**The margin problem is unchanged and now matters for another fortnight.**
17 names on the list, ~12 opted in. One `Leave test program` tap drops the
count below 12 and restarts the 14 days AGAIN, from whenever it recovers.
Recruiting two or three spare testers is the only thing on this page that
reduces risk rather than just waiting.

Shipping builds into the closed track still does not reset it. Only the
count falling below 12 does.

### DECLINED A SECOND TIME — reviewed Wed 28 Oct 2026, 3:20 PM

Reapplied Tue 27 Oct with answers rewritten to lead on what had changed
since the first review. Refused the next afternoon, identical wording, all
three criteria struck through again.

- **New clock: 14 days from Wed 28 Oct 15:20. Earliest Wed 11 Nov; the
  file says Thu 12 Nov**, for the same reason as every clock before it.
- The console reads "12 testers have currently been opted in for 1 day".
  **That is the restarted counter, not a dropout** — one complete day had
  elapsed by Thu 29 Oct. Same check as last time, same answer.

### WHY IT KEEPS BEING REFUSED — the thing that was invisible for five weeks

**Nine of the eleven Android testers have never entered a single score.**
Measured 29 Oct against production:

```
Charlie Wicke  never     Bill Sinn      never     Justin        never
David Webb     never     Bob Scott      never     Richard Feller never
Louis Epstein  never     Igor Kipnis    never     K Chan        never
rfelix         2 scores, 29 Sep
Paul Lipkin    186 scores -- but off the iPhone; the Android is WiFi-only
```

**Google cannot see the usage the application was describing.** The 45
rounds and 2,387 hole scores quoted in both applications are real and almost
entirely iOS. Play sees twelve people who opted in, installed, signed in and
then never used the app. *"Your app requires more testing"* is not
boilerplate — it is a literal reading of their data.

That is the whole explanation for the shape of both refusals: every criterion
struck through, reviewed inside a day, refused anyway. **The criteria measure
opt-ins; the decision measures engagement**, and the two have been diverging
since 26 Sep.

**So a third application with better answers fails the same way.** The
answers were never the problem, which is exactly why rewriting them changed
nothing. The next fortnight has to produce ANDROID ROUNDS, not more waiting.

- **Look at what Google sees** before planning anything: Play Console ->
  Closed testing -> Alpha -> the statistics view (installs, active users,
  retention). Both applications were made blind to it.
- **Ask four or five named testers for one round each, on their own phone.**
  Not "please test" — a specific round on a specific day. Four testers times
  one round is four times the Android usage of the preceding five weeks.
- **Verify before applying.** `scripts/android_testers.py` prints exactly the
  table above. Run it a week in; if the `never` column has not moved, do not
  apply on 12 Nov, because the outcome is already decided.

**The reason this took two refusals to find:** every measurement we had ran
against our own database, which is platform-blind and dominated by iOS. The
one number that mattered — did an Android tester open the app — was never
once asked for. Ask it first next time.

### APPLIED A THIRD TIME — submitted Sun 29 Nov 2026

The gap the second refusal exposed is closed, and that is the only thing
this application does differently. **The answers were never the problem**,
so the change is in the data behind them, not the prose.

**What moved, measured against production the morning it was submitted:**

```
                         29 Oct            29 Nov
Android tokens              11                14
...opened in last 30d        ?                10   <- Play's own MAU: 10
...with any scores           2                10
...never scored              9                 4
```

- **12 November rounds** had an Android tester in them — 5 courses, 8 betting
  formats (skins, nassau, rabbit, points 5-3-1, sixes, multi-skins, and both
  solo games), 1,134 hole scores in those rounds.
- **Round 560**, Tilden, 27 Nov: a 32-golfer, 16-group tournament scored
  live, **12 of its golfers on Android**.
- **Round 566 is in David Webb's OWN account** — a tester who set up and ran
  his own skins round rather than being added to one of mine. That is the
  single most persuasive row in the read, because nothing about it was
  arranged.

**What produced it** was the thing the 29 Oct diagnosis prescribed and
nothing cleverer: *ask named testers for one specific round each, on their
own phone.* Not "please test".

**Why it waited until the 30th** (and went on the 29th): Play Console
Statistics **lags about six days**. On 24 Nov the chart ended 18 Nov and
showed MAU **5** — the trough left by the September cohort ageing out of the
rolling 30-day window on 31 Oct — while the recovery to 10–12 was real and
invisible. Applying into that would have put the trough in front of the
reviewer. **This is an inference about what reviewers read, not a verified
fact**, but the cost of waiting a week was nil.

#### The answers as submitted — five fields, every one capped at 300 chars

Google added a fifth question this time, and it is the one the whole
situation answers: *what was different about your latest closed test.*

> **Different.** It produced use, not just installs. Before, most testers
> opened the app once and stopped, so there was little Android play to judge.
> I asked named testers for one specific round each, on their own phone: 10
> active this month, 12 rounds, 8 betting formats, a 32-golfer tournament
> scored live.

> **Engagement.** Android, this month: 10 testers active in 12 rounds, 5
> courses, 8 betting formats (skins, nassau, rabbit, 5-3-1, sixes), 1,134
> hole scores. One is a 32-golfer, 16-group tournament scored live on 27 Nov,
> 12 of its players on Android. One tester set up and ran his own round in
> his own account.

> **Feedback.** From the course while playing, not a form. A 14-group
> scramble could not be closed at all. A lost ball was credited to the wrong
> golfer on every shotgun round, which pays out wrong. A 60-golfer group list
> would not scroll past the fold. The chat keyboard stuck shut.

> **Changes made.** 324 code changes since the last review. The scramble that
> would not close: the override lived in one screen of eleven, so most rounds
> had no route to it; moved to shared code with tests. The shotgun lost-ball
> bug mispaid money and is fixed. Both came from reports made during play.

> **Readiness.** My bar was Android doing real work, not installs. It has: 10
> active Android testers, 12 rounds this month, a live 32-golfer tournament,
> and a tester running his own game in his own account. Scoring and
> settlement are covered by tests run on every change. Production differs in
> breadth, not depth.

**The "Different" answer concedes that the earlier tests were thin, on
purpose.** Two refusals with every criterion struck through means the
decision was reading engagement, so an answer defending those tests
contradicts what the reviewer saw. Naming the gap and the specific remedy is
the only version that reads as a diagnosis rather than a third attempt at the
wording.

**Rejected framings**, so they are not reached for if Google comes back:
*"Engagement, not headcount"* — punchier, but it nudges at their own
12-tester criterion measuring the wrong thing, which is not an argument worth
having inside an application. And leading on the 324 commits: that answers
*what did you fix*, which is question 3's job.

#### The one claim that is NOT verifiable, and was kept out

**`HoleScore` has no device field**, so nothing in our data says which phone
typed a given score. "10 testers active in 12 rounds" therefore means they
PLAYED in them — which is how the app works, one golfer scoring for the
group — not that each kept the card himself. The live figure quoted (10
active) is **Play's own**, from the console, so it reconciles with what a
reviewer sees.

**Do not upgrade this to "each tester scored on his own phone" if asked for
more.** It would be the one unsupported sentence in the file, and the
liveness proxy we do have — `DeviceToken.updated_at`, which `auto_now` makes
the last app launch — only proves the app was opened.

**The read is `scripts/android_testers.py`** for the never-scored table; the
phone-matched version is what the figures above come from, and the reason it
is needed is that **a golfer's scores sit on a login-less roster row in the
TD's account**, not on his own `Player` row. `Player.objects.filter(user_id=)`
under-reports badly — it said 5 when the truth was 9. Match on
`accounts.phone.normalize` across accounts; phone is the app's cross-account
identity key.

### APPROVED — Mon 30 Nov 2026

Production access granted, the day after the third application. **All three
decisions came back inside a day** (11 Oct → 12 Oct, 27 Oct → 28 Oct, 29 Nov →
30 Nov), so review latency was never the variable. Engagement was.

**What the grant is and is not.** It unlocks the Production track. It is NOT an
app review — the first production release goes through its own, and that one is
the slow one (days, where routine updates are hours to a day; see "Update
cadence" below for what pushes a later update back into the slow queue).

#### Promote the build the testers were ON, not HEAD

**The November test ran on `3.0.0`** (Paul, 30 Nov). So the big unseen-on-a-
device stretch is no longer unseen: the score-entry template rewrite (14 Nov),
the new home screen (17 Nov), course find and nine-hole courses are all IN
3.0.0, and ten Android testers put **12 rounds and 1,134 hole scores** through
them, a 32-golfer tournament among them. That build is the only Android build in
the project's history with real mileage on it.

**Which is the argument for shipping exactly that build.** A first production
release should be the most-exercised build there is, not the newest one — and
promoting a release already on the closed track is two clicks in the Console
(Promote release → Production), with no new bundle, no upload and no version-code
question.

An earlier draft of this section said HEAD was 143 commits past the tested build
and told the next reader not to promote it. **That was wrong** — it assumed the
testers were still on `2.14.2+64` (12 Nov), the last bundle any commit message
mentions. They were not.

**The closed track holds `3.0.0+70`, uploaded Fri 20 Nov 2026** (read off the
Console on 30 Nov; the pubspec bump `c77ea020` is 18 Nov, so it sat two days
before going up). Write the code down on every future upload — **nothing in this
repo records which bundle went to Play.** `7d16e1ca`'s own message complained
about that exact hole ("whether 63 reached it is not recorded anywhere") and then
the next upload went up unrecorded too, which is why the paragraph above had to
be rewritten.

**Most of the engagement that won the application happened on `+70` itself.**
Splitting the November Android rounds at the 20 Nov upload:

|                       | rounds | hole scores | Android golfers |
|-----------------------|-------:|------------:|----------------:|
| before 20 Nov         |      7 |         702 |               3 |
| **on/after 20 Nov**   |  **6** |     **504** |           **9** |

So the build being promoted carries **nine of the ten active Android testers**
and six rounds of real play, the 32-golfer / 16-group tournament of 27 Nov among
them. The pre-20 Nov rounds have more scores and fewer people — three golfers
doing the early work. The jump from 3 to 9 is the push that moved the
application, and it landed on this exact build.

(13 Android-involved rounds in November, not the 12 the application quoted on 29
Nov — there is one from 30 Nov as well.)

#### What is NOT in 3.0.0, and therefore not in the first release

27 `mobile/lib` commits landed after `3.0.0+70` (18 Nov), and the bulk of them
are **Oakmont SWAT** — an entire new tournament format, score entry, leaderboard
tab, lock-screen card and team editor — plus Claremont as its own picker entry,
two-man Scramble and Alternate Shot as 2v2 matches, the handicap number pads,
and Skip on the keypad screens. None of it has been on an Android phone.

A brand-new format is the last thing that belongs in a first production release,
so it ships as the first UPDATE instead: closed track, a round on it, then
promote. Updates review in hours rather than days, and 72 > 70 so the version
code is clear whenever it goes.

#### Countries: the United States, and only the United States

Decided 30 Nov 2026, from what the code assumes rather than from ambition.
**Country availability is editable at any time and triggers no review**, so
starting narrow costs nothing and widening is one setting.

- **`accounts/phone.py` `normalize()` is US/Canada-only, and fails DANGEROUSLY
  elsewhere.** It takes 10 digits → `+1`, 11 starting with 1 → `+1`, or an
  explicit `+`. A UK mobile (`07700 900123`, 11 digits starting 0) returns None
  and simply cannot sign in — the safe failure. **Australia's `0412 345 678` is
  ten digits**, so it silently becomes `+10412345678`: a bogus US number that
  passes, because nothing validates the area code. Phone is the SOLE sign-in
  path and the cross-account identity key (the Halved badge, shared rounds,
  handicap propagation), so that is not a failed login, it is a wrong identity.
  The module's own docstring flags international formats as a known risk.
  **Replacing it with `phonenumbers` is the real precondition for any country
  outside +1.**
- **Money is dollars, hardcoded** — 119 files carry a literal `$` and there is
  **zero `NumberFormat` usage**, though `intl` is in `pubspec.yaml`. A `$12`
  skin reads wrong to anybody settling in another currency.
- **Yards, not metres**, and English only, with no localization anywhere.
- Course data is thinnest outside North America, and CLAUDE.md already records
  private US clubs as the thin end of GolfCourseAPI.

**Canada is the only defensible addition** — +1 with 10-digit numbers means
normalization is genuinely correct, dollars read naturally and cards are in
yards. It is left out only because nobody asked: no tester there, no course data
checked, and **Twilio geo permissions are a console setting** that would have to
be confirmed or signups fail at the code. Add it the day somebody wants it.

#### The one thing to leave alone until then

**Do not raise `CLIENT_MIN_VERSION`** past whatever is in production until a
build carrying a platform-aware store link is live. It defaults to `2.1.0`
(`my_golf_app/settings.py:443`), so every 3.x build passes today — and that is
what keeps `appStoreUrl` harmless. Raise it, and the hard dialog sends every
blocked Android user to the iOS App Store. That makes the link below a
pre-condition of the next min-version bump rather than a blocker on launch.


#### Four things that were iOS-only and are now wrong

**Live on Google Play 1 Dec 2026**, so none of these is dormant any more.
Two of the four are fixed (3 Dec); the other two are below.

- **`Config.appStoreUrl` is the Apple link** (`mobile/lib/config.dart:73`), and
  it is what the HARD "Update Required" block opens — the dialog with no way
  past it. So the first time `CLIENT_MIN_VERSION` is raised, every stuck Android
  user is sent to the iOS App Store and cannot get out. **This is the one that
  bites, and it bites exactly when it is needed.**
- **`APP_DOWNLOAD_URL`** (`my_golf_app/settings.py`) serves the Apple link to
  everyone from the invite landing (`/i/<code>/`) and the receipt pages. Its own
  comment anticipates this. It is settable on Railway without a redeploy, but
  one URL cannot serve both platforms — **so point it at `/get/`**, which now
  exists and does the branching. An env var cannot read a User-Agent; that page
  can. **This is the highest-value fix of the four**: it is the link a golfer
  who was invited by a friend actually taps, and it reaches every Android user
  the launch just made eligible. Not done — it is a Railway variable, not a
  commit.
- ~~**`website/build-seo.py` `PLAY_PACKAGE = None`**~~ — **done, 3 Dec.** Set to
  `golf.halved.app`, which fixed the Play link and `operatingSystem` in the
  generated `<head>` block of **38 files at once**. The buttons were the bigger
  half and the earlier note here under-counted them badly: not "five in
  `index.html`" but **64 across 31 files**, because every game guide carries a
  hero CTA and a sticky bar. See "One page, not 64 buttons" below.
- **`halved_default` is declared in the manifest and never created.**
  `MainActivity.kt` is a bare `FlutterActivity`, so every push lands in FCM's
  fallback channel — the long-standing defect in `docs/android-qa-findings.md`,
  still true today. ~15 lines of Kotlin. Foreground pushes displaying nothing is
  the other half of it.

#### One page, not 64 buttons — `/get/`

A second badge beside every existing one would have been 64 edits and would
have **doubled the sticky CTA bar** on 29 guides, which is a layout change on
every one of them. So there is one page instead: `website/get/index.html`
carries both store badges and forwards a phone to its own store
(`location.replace`, so Back still works), while a desktop visitor sees both.
Verified by driving it under an Android user-agent: it lands on the live Play
listing.

**That shape was chosen because `APP_DOWNLOAD_URL` needs it anyway.** An env
var is one string for every reader and cannot branch on the device; a page can.
So the invite landing, the receipts and 61 guide buttons can all point at the
same URL and each golfer still reaches the right store.

What moved:

| | |
|---|---|
| Generated `<head>` block | 38 files, fixed by `PLAY_PACKAGE` alone |
| Guide buttons repointed at `/get/` | 61, across 30 files |
| **CTAs that went to the HOMEPAGE** | **14, across 7 guides** |
| Homepage | menu link, bottom CTA → `/get/`; hero gained a real Play badge |

The 14 are worth their own line: wolf, survivor, skins, oakmont-swat, nassau,
las-vegas and claremont have buttons reading *"Get Halved — free"* that pointed
at `/` — a download button that dumped you on marketing. Pre-existing, invisible
while there was no better destination, and these are the newest guides, so the
pattern was spreading.

**The homepage's bottom CTA was hidden from everyone but iOS.** It carried
`class="js-ios-only" style="display:none"` and a script revealed it on Apple
devices, so an Android or desktop visitor reached the foot of the page with no
download button at all. It is unconditional now, and the reveal script went with
it.

Three things to know before touching this again:

- **`/get/` is in `NOINDEX`.** It is a forwarder, not a destination: indexing it
  would compete with the homepage for *download halved*, and a redirect page in
  the sitemap is noise. `NOINDEX` also exempts it from the orphan-link warning.
- **`downloadUrl` in the app schema now points at `/get/`**, not the App Store.
  With two platforms, a `downloadUrl` naming one store contradicts an
  `operatingSystem` naming both.
- **Remove `dist/` before running the audit.** It is a byte-copy of the site, so
  `./build-seo.py --check` with it present counts every page twice and fails with
  duplicate-title errors. `build-zip.sh` does the removal itself, in the right
  order; running the audit by hand does not.

Audit after: **44 pages, 0 errors, 2 warnings** — both pre-existing on
`find-a-game`.

**Still Apple-only art.** The Play badge is drawn to match the site's existing
App Store badge, which is itself a hand-drawn SVG rather than Google's or
Apple's official asset. Both stores' brand guidelines ask for the official
badge art; swapping both in is a cosmetic follow-up.

#### What NOT to fix at launch

**`nearMeOffered` stays off on Android** (`mobile/lib/utils/near_me.dart`).
Courses near me is gated off there because the Data safety form declares no
Location and the merged manifest carries no location permission — both correct
and mutually consistent. Turning it on needs a manifest change AND a Data safety
update, and **redoing Data safety pushes an update into the slow review queue**.
It is a deliberate deferral, not an oversight.

Two of the old QA findings have aged out on their own: **finding 1** (back at the
launch screen landing on Tournaments) is gone because the post-splash root is now
`/home`, which pushes nothing on top of itself, and **finding 3** (View Scorecard
opening the segment draw) was fixed by the completed-round routing guard.
**Finding 2** — offline shows a truncated list with no indication and does not
recover on reconnect — has not been rechecked and is the one worth a look before
a wide rollout: it reads as lost history.


### LIVE — Tue 1 Dec 2026

`3.0.0 (70)`, United States and Canada. Confirmed by fetching the public
listing with no Play account involved: **Halved Golf · Paul Lipkin · Sports ·
Everyone 10+ · Updated Dec 1, 2026 · 10+ downloads**, with an Install button
and four screenshots.

```bash
curl -s -o /dev/null -w "%{http_code}\n" -A 'Mozilla/5.0' \
  "https://play.google.com/store/apps/details?id=golf.halved.app&gl=US&hl=en"
```

**200 means live.** A closed-testing app answers 404 there even to an opted-in
tester, so this one line distinguishes the two states from outside the Console,
with no sign-in. The 10+ is the existing testers carrying over, not new traffic.

**Nothing announced it.** Managed publishing was off, so the release published
itself the moment review passed. Expect to find out by looking.

#### The promote that stopped half-way — check the TRACK, not the overview

Promoting from the closed track created the release and left it **`Draft`**.
The Production page read `Inactive · Draft release: 3.0.0 (70) · 2 countries /
regions`, and *Create new release* was greyed out — not a fault, just the
console refusing to make a second release while a draft exists. **Edit release**
is the way back in, and the final button on a first production release reads
**Send change for review**, not *Start rollout*.

**The Publishing overview actively misleads here.** It showed one row —
`Production → Countries / regions → Add 2 countries` — because a track's country
list travels for review **separately from its release**. A reader sees
"Production … in review" and concludes the build is in review. It was not. Same
shape as the lesson in §0 that cost weeks: a release sits unreviewed because the
last send-for-review step was never pressed, and nothing says so. **Read the
track page.** `Draft` is the word to look for.

#### What the closed track is for now — KEEP IT

Decided 4 Dec 2026. Do not halt it, empty it or delete it.

- **It is the staging lane, and the next update is the one that most needs
  one.** Oakmont SWAT is an entire new tournament format, on top of everything
  else after 18 Nov. Upload there, leave it a few days, then promote — the flow
  that just worked, with no new bundle and no version-code question.
- **Always upload to closed FIRST and promote from it.** That is not only
  cadence: it makes the one tricky mechanic irrelevant. Play is supposed to
  serve each user the highest version code across the tracks they are eligible
  for, so a tester on an older closed build should still receive production —
  but promote-from-closed keeps closed ≥ production at all times, so the case
  never arises and nobody has to be right about it.
- **The tester list is the expensive part.** It took from 26 Sep (twelfth opt-in)
  to the end of November to assemble, the count dropping below twelve restarts
  the 14 days *from whenever it recovers*, and ten active Android golfers — nine
  of them on `+70` — are the whole Android feedback loop. Dismantling it to tidy
  up would be throwing away the one thing that was hard to get.

**The unknown this sidesteps:** no source — Google's own help pages included —
says whether production access can be *revoked* if the closed test is later
dismantled. Every one treats 12-testers/14-days as a gate for applying rather
than a standing obligation. Keeping the track is the answer that does not depend
on knowing, which is why it is the recommendation rather than a guess at the
policy.

Worth telling the testers: they are live, it is public, they helped get it
there. Nothing changes for them and they need not opt out.

### Still to do, in order of what blocks the calendar

- [x] **12 testers opted in** — done 26 Sep 2026. See the clock above.
- [x] **Sixes routing defect** — FIXED. It was one case of a general fault:
      fourteen branches of the round hub's one button could choose a `*-setup`
      route, and not one of them asked whether the round was over. Guarded once
      after the chain (`mobile/test/completed_round_routing_test.dart`). See
      CLAUDE.md, "A finished round never opens a setup screen".
- [x] **Apply for production access** — submitted 11 Oct (**declined 12
      Oct**), 27 Oct (**declined 28 Oct**), 29 Nov — **GRANTED Mon 30 Nov
      2026**. An earlier version of this line said the answers should be REUSED
      because the first refusal did not fault them. **That was wrong, and
      following it cost the second application**: the refusals were reading
      engagement, not prose. What finally moved it was Android testers with
      scores going from 2 of 11 to 10 of 14. The five answers are under
      "APPLIED A THIRD TIME"; what the grant does and does not cover is under
      "APPROVED".
- [x] **The first production release** — **`3.0.0 (70)` live 1 Dec 2026**, US
      and Canada. The build the November test actually ran on. Note the promote
      left it as a `Draft` and the Publishing overview made that look like a
      build in review; see "LIVE".
- [x] **Which version code is on each track** — closed `3.0.0+70` (20 Nov),
      production `3.0.0+70` (1 Dec). Keep doing this on every upload; no commit
      in this repo had ever recorded it. See "APPROVED".
- [ ] **The first UPDATE: Oakmont SWAT and everything after 18 Nov.** To the
      CLOSED track first, then promote — never straight to Production. See
      "What the closed track is for now".
- [ ] **The four iOS-only links and the push channel** — `PLAY_PACKAGE` and
      the site's buttons are **done (3 Dec)**; `APP_DOWNLOAD_URL` (one Railway
      variable, point it at `https://halved.golf/get/`) and the uncreated
      `halved_default` channel are not, and neither is `appStoreUrl`. All four are listed with their files under "APPROVED". The
      first one is a **pre-condition of the next `CLIENT_MIN_VERSION` bump**,
      not of launch — it is harmless until the gate is raised, and a dead end
      for every blocked Android user the moment it is.
- [ ] Confirm a REAL watch token opens the leaderboard (only a bogus token has
      been tested; it correctly fell through to the normal boot).
- [ ] The two push defects + QA finding 2 (the silent offline truncation) —
      `docs/android-qa-findings.md`. Findings 1 and 3 have since been fixed by
      other work; see "APPROVED".

### The evidence the production application rests on

Google's questionnaire asks what the closed test CHANGED, so the useful
record is not that the test ran but what came out of it.

- **The event.** `TPSGC 2026 Ryder Cup`, Tilden Park GC, 8 Oct 2026 —
  **48 players across 12 groups, 536 hole scores** entered live
  (tournament 58 / round 420 in production). Bigger than the 40 planned.
- **53 of the 128 commits between 19 Sep and 11 Oct are traceable to a
  tester report**, by their own commit messages. Two came from this
  tournament's own setup: `b19693f` (a tie on playing handicap was being
  broken by the order the names were clicked — found in the real draw, group
  6) and `a28ef28` (a cup round could not set its own group sizes, found
  building a 46-golfer field).
- The sharpest defect the period found was the **shotgun sweep** — a cup
  match reported as decided with four holes still to play, because six
  separate places read a hole NUMBER where they meant position in play
  order. One report, six fixes, two new test files.

**Do not paraphrase this into something generic when filling the form.** The
specifics are the whole reason it is persuasive; a vague answer to these
questions is the common rejection.

### The application as submitted — 11 Oct 2026

**Every field was capped at 300 characters.** That is the thing to know
before drafting anything: the useful answer is not a shortened essay but a
different object, and the first drafts written long all had to be thrown
away. Google asks four questions and wants evidence, not prose.

**Where the button is.** Not on the closed-test track page, not on the
Closed testing overview, and Production is locked until access is granted —
so the only route is the **Dashboard**, which carries an "Apply for
production access" card once both requirements are met. The requirement
lines (12 testers / 14 days) disappear from the testing pages once they are
satisfied, which makes the console look as though the feature moved.

**The Testers tab shows who you INVITED, not who opted in** (17 names, as
it has read all along). Play never discloses which ones accepted. The only
confirmation available is indirect and sufficient: *the Apply button does
not appear until Google agrees the count and the fortnight are met.*

The answers, verbatim:

> **Engagement.** Heavy and real: 30 rounds, 4 tournaments, 1,643 hole
> scores, a 48-player event scored live. Not all features — 9 of 31 formats,
> which is how a golf group behaves. Otherwise exactly as intended: one
> golfer scores for the group. Production differs in breadth, not depth.

> **Feedback.** From the course, not a form — they reported while playing. A
> match read as decided with four holes still to play; handicap ties broke by
> click order; an order sheet had no way to drag; a side bet could be switched
> on but not off.

> **Changes made.** 53 of 128 code changes came from tester reports. The
> biggest: a match decided four holes early turned out to be the same mistake
> in six separate places — all six fixed together, with new tests. The rest
> were fixes to ordering, handicap ties and settings that couldn't be turned
> off.

> **Readiness.** I set the bar before the test: run a full-size event on it.
> It then scored a 48-player tournament across 12 groups live — 536 hole
> scores, leaderboard and settlement used throughout, nobody fell back to
> paper. That was the test I'd have failed it on.

**Two claims were deliberately NOT made**, and should not be added if Google
comes back asking for more:

- *that the late reports had gone cosmetic.* They had not — `A tie is not a
  clean win` and `The day bet's board balances to the cent` are both
  money-correctness fixes from 10 Oct, the day before submission.
- *that 9 of 31 formats was a shortfall.* It is stated plainly and then
  explained, because a reviewer who sees "testers used all features" reads a
  form that was filled in rather than answered.

### The production candidate — 2.11.0+48

Built 11 Oct 2026, `flutter build appbundle --release`, 76 MB, signed with
the upload key (the `key.properties` warning was confirmed ABSENT — its
presence is the failure that shows up as a Play rejection rather than a build
error).

**Roughly 77 MB of that bundle is `BUNDLE-METADATA/…/debugsymbols/`**, which
Play strips and never serves; each device downloads one ABI. The AAB's size
is not the install size and is not worth optimising.

**It goes to the CLOSED track first, not straight to production.** There were
128 commits between the build the testers had been running and this one, so
promoting it unseen would put a build into production that no Android phone
had ever opened. The production-access review takes days, which is the window
to test it in — the sequence costs nothing and removes the whole risk.

### Update cadence, once in production

**Every update goes to the closed track first and is promoted from there**, for
the reasons under "What the closed track is for now" — it is a staging pass, and
it keeps closed at or above production so no tester can be stranded on an older
build.

The first review is the slow one. Routine updates are typically hours to a day
or two. What pushes an update back into slow review: changing target audience
or age rating, adding sensitive permissions, redoing the content rating or Data
safety declarations, or switching app category. New games, fixes, screenshots
and description edits touch none of those.

---

## 1. The developer account, and the 14-day clock

**Do this first.** A **personal** developer account registered after
2023-11-13 cannot publish to production until it has run a **closed test with
at least 12 testers opted in continuously for 14 days**. The clock starts when
the *twelfth* tester opts in — not when the track is created, and it resets if
you drop below twelve. Organization accounts are exempt, but need a registered
legal entity and a D-U-N-S number, which takes longer to obtain than the 14
days it would save. Personal is the faster route for Halved.

- [ ] Register at play.google.com/console — $25, one time, plus identity and
      address verification (a few days; can be slower).
- [ ] Line up **12 real people with Google accounts and Android phones**. They
      must accept the opt-in link and actually install. Golf group first.
- [ ] Create the closed-testing track, upload the first bundle, send the
      opt-in link, and **start the 14 days as early as possible**.

Everything below can proceed in parallel with that fortnight.

---

## 2. Repo work — done 2026-08-21

Recorded here because these are the decisions, not just the diffs.

- **Application ID: `golf.halved.app`.** Replaced the template's
  `com.lipkin.us.golf_mobile`. This is permanent — Play binds the listing to
  it at first upload and it can never be changed afterwards, so it was worth
  fixing before the first upload rather than living with a scaffold name
  forever. The Kotlin package and `namespace` moved with it. (iOS keeps its own
  `us.lipkin.golfapp`; the two never have to match.)
- **`android:label` is now `Halved`** — it was `golf_mobile`, which is what
  would have appeared under the home-screen icon.
- **Launcher icon.** Was the stock Flutter logo, byte-identical to the
  template's. Now generated by `flutter_launcher_icons` as a proper adaptive
  icon: `#0B1F1A` background layer plus a transparent foreground, with a
  monochrome layer so Android 13+ themed icons work. The foreground art is
  generated from `assets/icon/halved_icon.png` — see §7 for why the scale is
  what it is.
- **Notification icon.** Android draws only the *alpha* of the status-bar icon
  and tints it, so a full-colour launcher icon renders as a white square.
  `res/drawable-*/ic_notification.png` is a flat white silhouette of the mark,
  wired up with `default_notification_icon` / `_color` / `_channel_id`
  meta-data in the manifest.
- **`INTERNET` is declared explicitly** in the main manifest. It was only ever
  arriving via the Firebase libraries' merged manifests (debug and profile have
  their own), which meant dropping Firebase would have silently shipped a
  release build with no network.
- **Android App Links** intent-filter added for
  `https://link.halved.golf/watch/*`, with the matching `assetlinks.json` route
  on the backend — see §6.
- **Release signing** reads `android/key.properties` (gitignored) — see §3.

Verified after the changes: the release bundle builds, the merged manifest
carries `package="golf.halved.app"`, `android:label="Halved"`,
`targetSdkVersion="36"`, `minSdkVersion="24"`, and a permission set of
`INTERNET`, `ACCESS_NETWORK_STATE`, `POST_NOTIFICATIONS`, `WAKE_LOCK`,
`c2dm.permission.RECEIVE` — and the debug build installs and launches on a
Pixel 8 / API 35 emulator under the new package.

That permission list matters for more than tidiness: **no SMS permission
appears anywhere**. The invite flow hands off through an `ACTION_SENDTO`
intent (`packages/halved_sms`) rather than holding `SEND_SMS` itself, so Play's
Permissions Declaration Form — the usual rejection trap for an app that texts
invitations — never comes into play. Keep it that way.

---

## 3. The upload keystore

Play rejects debug-signed bundles. Create the keystore once:

```sh
keytool -genkey -v -keystore ~/.android-keystores/halved-upload.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias halved-upload
```

Then write `mobile/android/key.properties` (gitignored):

```properties
storeFile=/Users/<you>/.android-keystores/halved-upload.jks
storePassword=<store password>
keyAlias=halved-upload
keyPassword=<key password>
```

Without that file the build still works — it falls back to the debug key and
logs a warning — so a missing keystore shows up as a Play rejection rather
than a build failure. Check the warning is absent before uploading.

**Back the `.jks` and its passwords up somewhere durable and off this machine.**
Under Play App Signing the `.jks` is the *upload* key, so losing it is
recoverable (Google can reset it) but slow; losing it while also not enrolled
in Play App Signing would end the ability to update the listing at all.

Build the artefact Play wants:

```sh
flutter build appbundle --release
```

---

## 4. Firebase — DONE 2026-08-22

The original `google-services.json` had been downloaded for a **mistyped**
package (`com.lipkin.usgolf_mobile`, missing a dot), which failed every Android
build with *"No matching client found for package name"* — including plain debug
builds, which is why the Android side appeared to work only until Firebase
landed in the repo.

Resolved: `golf.halved.app` registered in project `halved-f5327`
(`mobilesdk_app_id` `1:1013357037229:android:86b5d4ac6a041e7da4a824`), the
mistyped registration deleted, and a single-client `google-services.json`
committed. Verified end to end on 2026-08-22 — a `DeviceToken` row landed with
`platform='android'`, and a real push was delivered and displayed with the
correct silhouette icon and mint tint.

Note the backend needed nothing: `FCM_SERVICE_ACCOUNT_JSON` is a **project-level**
service account, so it already covered the new app.

Two defects remain, both confirmed on device and neither a Play blocker — see
`android-qa-findings.md`: foreground pushes display nothing, and notifications
land in FCM's fallback channel because `halved_default` is never created.

---

## 5. Play Console — store listing and declarations

Reuse the App Store copy in `app-store-listing.md`, including its discipline of
keeping betting vocabulary out. Play's content rating and its Real-Money
Gambling policy are separate things: Halved never moves money — it keeps score
and tells people what to settle between themselves — so it is not a gambling
app, but listing copy that reads like a betting product invites the reviewer to
treat it as one.

**All of §5 was completed and approved on 2026-09-19.** Kept as the record of
what was declared, and of the things the original notes got wrong.

- [x] **Graphics** — `docs/store/play/icon-512.png` and
      `feature-graphic-1024x500.png`. Play-only; Apple has no equivalent.
      Neither may carry an alpha channel.
- [x] **Screenshots** — `docs/store/play/screenshots/` (4 at 1080x1920).
      Captured from an **emulator**, not the moto g play: that device is
      720x1600, and Play refuses a screenshot whose long side exceeds twice its
      short side (2.222) and wants 1080px minimum. The `Pixel8_API35` AVD is
      1080x2400 and fails the same ratio test — set `hw.lcd.height=1920` in
      `~/.android/avd/Pixel8_API35.avd/config.ini` (and delete `skin.name` /
      `skin.path`, or the skin forces the old size back) for a true 9:16.
      Clean status bar via SysUI demo mode:
      `adb shell settings put global sysui_demo_allowed 1` then broadcast
      `com.android.systemui.demo` with `command enter` / `battery` / `clock` /
      `network` / `notifications`. Still do not reuse the iOS shots.
      **2 screenshots is the hard minimum; 4 at 1080px is the threshold for
      promotional eligibility** — an earlier note here said 4 was required.
- [x] **Short description** (80) and full description (4000) —
      `play-store-listing.md`. Play has NO keywords field, so the game names
      from Apple's keyword list have to appear in the prose. **Do not carry
      across the App Store copy's lock-screen/Live Activities line — iOS only.**
- [x] **Privacy policy URL**: `https://halved.golf/privacy`.
- [x] **Data safety form** — declared: Name, Email address, Phone number,
      Other info (the `Player.sex` men's/women's tee toggle), Other in-app
      messages (round chat), Other actions (scores, rounds, handicap index),
      and Device or other IDs (the FCM token). Collected yes, **shared no**
      throughout — Twilio and Firebase are service providers, and watch links
      and texted invites are user-initiated; both are exempt from "sharing".
      Purpose App functionality everywhere, plus Account management on Name and
      Phone number. Nothing is ephemeral.
      **User IDs is NOT declared** — phone-OTP is the sole sign-in path and no
      username is ever transmitted.
- [x] **Content rating** — the IARC questionnaire. Answer the gambling
      questions honestly: no real-money wagering, no simulated gambling
      mechanics, no purchase of chips or credits.
- [x] **Target audience** — 16 and older. Not "Designed for Families".
- [x] **Data deletion** — the App content -> Data deletion URL is
      **`https://halved.golf/delete-account.html`** (source
      `website/delete-account.html`, linked from privacy.html and support.html,
      listed in sitemap.xml). The old note here said to use `/support`; that
      page mentions deletion but does not meet the requirement, which wants a
      page dedicated to it covering what is deleted, what is retained, and how
      to request it without the app installed.
      **The same URL serves both the account-deletion and the partial-data
      questions.** Separately, Data safety's "delete some data without deleting
      the account" question is **Yes** (rounds, tournaments, golfers and
      courses are each individually deletable) and takes no URL.
- [x] **App access** — login-gated, so reviewers need the demo phone + OTP
      bypass. `seed_demo` has been run against prod and
      `REVIEW_BYPASS_PHONE`/`REVIEW_BYPASS_CODE` are set on Railway.
- [x] **Ads**: none. **Financial features**: none — none declared.
- [x] **Advertising ID**: **No** — verified against the merged manifest rather
      than assumed (`build/app/intermediates/merged_manifest/.../AndroidManifest.xml`
      has no `AD_ID`; permissions are INTERNET, ACCESS_NETWORK_STATE,
      POST_NOTIFICATIONS, WAKE_LOCK and the FCM receive permission). Firebase
      Messaging did not drag the ads identifier in, which it sometimes does.
      **Its radios are ordered `No` then `Yes`** — the reverse of every other
      yes/no in the console, and easy to mis-click.
- [x] **App category**: Sports. Contact email **`support@halved.golf`**, not a
      personal address — that field is PUBLIC on the listing. Website
      `https://halved.golf`, phone blank. No tag fits a golf scorekeeper; tags
      are optional and do not block review.

### The asset library, which is where an hour went

Uploading the graphics repeatedly appeared to work and left the fields red.
Two undocumented rules:

- **Clicking an asset's filename does nothing — only the thumbnail selects it.**
- **Selecting is not applying.** With something selected the panel's bottom bar
  changes from `Upload | Add from Drive` to `Manage tags | Add`, and that
  **Add** is the confirm. Without it the tile looks chosen and the field stays
  red.

"Asset deduplicated" on a drag-and-drop means the file is already in the
library and is fine — not an error. The panel also filters by what fits the
ACTIVE field, so the 1024x500 feature graphic is invisible while the 1:1 icon
slot is open and looks like it was never uploaded. Check which field is
highlighted before pressing Add; it is easy to drop an asset into the wrong one.

**Use the classic `main-store-listing` form, not the two-step Assets/Review
wizard** — the wizard's asset picker is where all of the above bites hardest.

---

## 6. Android App Links — DONE 2026-08-30

Verified working: a tap on `https://link.halved.golf/watch/<token>/` opens
Halved instead of the browser, confirmed on the moto g play with
`pm get-app-links` reporting `link.halved.golf: verified`.

`ANDROID_CERT_FINGERPRINTS` on Railway carries **three** SHA-256 fingerprints:

| Fingerprint starts | Certificate | Why it's listed |
|---|---|---|
| `22:1E:0E:6E` | `deployment_cert` | What Play signs distribution APKs with **today** — the one devices actually carry |
| `A0:BF:D7:20` | your upload key | So a sideloaded `adb install` build also verifies |
| `57:C6:FD:20` | `hybrid_classical_cert` | Future-proofing, in case Play migrates to the quantum-ready key |

**The trap, which cost an hour:** the App signing page's prominent
"SHA-256 certificate fingerprint" copy button sits under a card labelled
*App signing key — In use — Quantum-ready (beta)*, and it hands you the
**hybrid** key (`57:C6`), which is **not** what is deployed. Publishing that
alone leaves verification failing with `Domain verification state: 1024`,
while `pm get-app-links` shows the device carrying `22:1E`.

Don't trust the copy button. Click **Download certificates**, unzip, and
fingerprint the files yourself:

```sh
keytool -printcert -file deployment_cert.der | grep SHA256
```

`deployment_cert.der` is the one that must be in `assetlinks.json`. The zip also
contains `hybrid_classical_cert.der` and `hybrid_pqc_cert.der`; the PQC one is
not used for App Links at all.

Two more things that wasted time and will again:

- **Verification is asynchronous and backs off after a failure.** After fixing
  the fingerprints, `pm verify-app-links --re-verify golf.halved.app` reported
  `1024` for another minute or so before flipping to `verified`. Wait a couple
  of minutes before concluding it's still broken.
- **A sideloaded build cannot be replaced by the Play build.** They carry
  different signatures (your upload key vs Google's deployment key), so Android
  refuses the swap. Uninstall the `adb install` copy before installing from Play.

---

## 7. Regenerating the icons

`dart run flutter_launcher_icons` in `mobile/` rebuilds every platform's icons
from `pubspec.yaml`. The Android adaptive layers are pre-generated art, not the
raw brand icon, for a reason worth not rediscovering:

An adaptive icon is a 108dp layer of which the launcher shows the middle 72dp
and may mask it to a **circle** of 66dp. `flutter_launcher_icons` additionally
insets each layer by 16%. The mark's pennant reaches into a corner, so it clips
against a circular mask well before a square one — at a source fill of 0.78 the
flag tip was cut off. 0.70 lands the mark at roughly 48% of the finished layer,
comfortably inside the circle. The generation script lives in this checklist's
history; regenerate by re-running it against `assets/icon/halved_icon.png` if
the brand art ever changes, and **check the result against a circular mask**
before shipping it.

---

## 8. Device QA before the first upload

> **Run 2026-08-30 on a real moto g play (2024), Android 14 — results in
> `android-qa-findings.md`.** Back-stack behaviour and layout passed; two
> real defects found (back at the launch screen doesn't exit; offline
> silently truncates the rounds list and doesn't recover on reconnect).
> The items below marked untested there still need a supervised pass.

Emulator smoke-testing is not enough for the platform-specific parts:

- [ ] **Hardware back button** through the whole navigation stack — the single
      most common Android bug in an iOS-first Flutter app. Back must unwind
      screens, not drop straight out of the app, and must not strand a
      half-finished round.
- [ ] Phone login over real SMS.
- [ ] The Android 13+ runtime notification permission prompt, then a real push.
- [ ] The SMS invite hand-off: it leaves Halved for the messaging app (Android
      has no in-app compose sheet), and the back button must return cleanly.
- [ ] Share sheet, offline queue and reconnect, and a full round end to end.
