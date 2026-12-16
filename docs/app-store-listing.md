# Store listing copy — Halved (v3.3.0)

Reference for App Store Connect metadata. Keep gambling-trigger words OUT
(no "bet/wager/gambling/winnings/real money"); use "stakes/scoring/settle up".
Only list shipping, enabled games. Two traps there: **Scramble is
`enabled:false` as a casual game but DOES ship as a team-play format**, so the
"Scramble and Shamble team events" line is right; and **Quota Nassau has a
service, a screen and a play screen but no `GameMeta`**, so it is not
offerable and must not be listed. Check `game_catalog.dart` rather than the
services directory — this list had been missing 40 Balls and Better Ball since
they were release headlines.

**Three offerable casual games are deliberately not named**, checked 6 Nov
2026 by sweeping every `GameMeta` with `enabled` and `casual` against the
description: **Singles Match** (the list's "Match Play" bullet is a different
catalog entry, and reads as covering it), **One-Round Triple Cup** (covered by
"One-round team cup") and **Mini Singles Bracket** (covered by TOURNAMENTS'
"Singles"). At 16 characters of headroom none of them fits anyway. Re-run that
sweep rather than reading this line, which is only true of today's catalog.

**App Store copy is everything above `## Google Play`; the Play half is its
own section further down.** They are different fields with different limits
and the Android build omits two features, so the two are never the same text.

## Submitting 3.3.0 — everything that changes

3.2.0 was never accepted, so the 3.3.0 What's New carries its items (Poker Golf, Follow a golfer, Stop watching, stats) as well as the new games.

| Field | 3.3.0 |
| --- | --- |
| What's New | NEW — `docs/app-store-3.3.0.txt` (paste-ready, no hard wraps) |
| Promotional text | NEW — same file |
| Description | unchanged (the new games are not added to the game list) |
| Screenshots | **English (U.S.)** is now the primary language: upload the set there |
| Name · URLs · Category · Subtitle · Keywords | unchanged |

**Not named in the copy:** no new permission and no new data type, so App Privacy does not move. The copy avoids "pot", "bet" and "winnings".

## Submitting 3.2.0 — everything that changes

| Field | 3.2.0 |
| --- | --- |
| What's New | NEW — `docs/app-store-3.2.0.txt` (paste-ready, no hard wraps) |
| Promotional text | NEW — same file, 165 chars |
| Description | unchanged (Poker Golf is not added to the game list yet) |
| Screenshots | upload the new set for **English (U.S.)** too — see the language note in the release thread |
| Name · URLs · Category · Subtitle · Keywords | unchanged |

**Not named in the copy:** no new permission and no new data type, so App Privacy does not move. The copy avoids "pot", "bet" and "winnings": Poker Golf says "the best hand takes it".

## Submitting 3.1.0 — everything that changes

| Field | 3.1.0 |
| --- | --- |
| What's New | NEW — `docs/app-store-3.1.0.txt` (paste-ready, no hard wraps) |
| Promotional text | NEW — same file, 153 chars |
| Description | unchanged |
| Name · URLs · Category · Subtitle · Keywords | unchanged |

**Not named in the copy:** the two new games ship as 2v2 matches under Fourball's tables; no new permission, no new data type, so App Privacy does not move.

## Promotional text (170 max) — 3.1.0, 153 chars
New 2v2 matches in one foursome: Scramble and Alternate Shot. Plus Skip at the keypad, so you can score the golfers who are in and come back to the rest.

## What's New (v3.1.0)

TWO NEW MATCHES. Scramble and Alternate Shot are 2 v 2 matches inside one foursome, scored like any match: win the hole, go up, close it out as 3&2. Both have a lock-screen card and a live watch page, so the people following along see the match as it stands.

SCRAMBLE. Each pair plays one ball and posts one score a hole. The pair's handicap is 35% of the lower index plus 15% of the higher, and the pair with the higher allowance gets the difference in strokes on the hardest holes. Turn on a drive requirement and Halved tracks whose drive each pair used, and holds the next hole until both pairs have picked one.

ALTERNATE SHOT. One ball a pair, and partners take turns: whoever tees off alternates hole to hole from the first tee you choose. The pair's score is the one score they post, and the lower pair score wins the hole.

SKIP AT THE KEYPAD. Don't have a score for the golfer at the keypad yet? Tap Skip to Dave and score the others. A skipped golfer keeps a dashed box and a SKIPPED tag until his score is in, and the keypad comes back around to him. You still can't leave the hole until every score is in, so nothing gets lost. Skip works on every game, including Wolf, Rabbit, Survivor, Sequoya and Points.

ALSO
• Gross rounds no longer show the where-we-get-strokes link on the leaderboard
• After a Scramble or Alternate Shot match ends, the result reads once, not twice
• Reopening a Scramble match lands on the right hole
• New how-to guides for ten more formats on halved.golf

---

## Submitting 3.0.0 — everything that changes

| Field | 3.0.0 |
| --- | --- |
| What's New | NEW — `docs/app-store-3.0.0.txt` (paste-ready, no hard wraps) |
| Promotional text | NEW — same file, 157 chars |
| Description | unchanged |
| Name · URLs · Category | unchanged |
| Subtitle · Keywords | CHANGED in App Store Connect — see below; this file now matches the live values |

**Not named in the copy:** Courses near me is unchanged, the lock-screen cards are iOS-only already.

## Promotional text (170 max) — 3.0.0, 157 chars
A new home for your golf: your next round, your stats and your regulars on one screen. New menu, new player and course pickers, and a calmer look throughout.

## What's New (v3.0.0)

A NEW HOME. Halved now opens on a home screen that decides what you need: the round you are in (with Back to hole N), the tournament you are playing today, or a one-tap way to start a round — including Play it again with the same group and game. Your last five rounds sit underneath, with your average net, what you won or lost, and one fact worth knowing.

PROFILE AND YOUR STATS. Tap your avatar for your profile, your index and your home course. Your stats has a Money card first: your running total, and what you made by game, by partner, against each opponent and by course.

A NEW MENU. The menu now opens from the right: Rounds, Tournaments, My golfers, Your stats, and a card to text an invite to your group. Games on Halved opens the how-to-play guides, and Help and support is one tap away.

PICKING GOLFERS IS FASTER. One screen for who is playing: your regulars first, an always-open search, and a quick way to add a new golfer. It warns you when a name is already in your list and will not save the same mobile number twice. Golfer indexes show on every avatar, and Check today's indexes walks the whole field in one pass.

PICKING A COURSE AND A GAME. Find a course by name or near you. A new round starts on your home course, and Halved learns it after two rounds there. The game chips are worked out from what you play, with All games for the rest.

NINE-HOLE COURSES. Handicaps now halve your index for a nine's rating, and a nine can be played twice as an 18-hole round.

TOURNAMENT DIRECTORS. A new bar on the round view for Overview and Groups, a clear Set up the round when a round has no groups, and the same circles screen for choosing the field.

ONE SCORE ENTRY FOR EVERY GAME. Every game now enters scores the same way: the course as the title, the leaderboard a tap away, your own row, a big keypad, and the box that tells you what the hole just did. Rabbit, Survivor, Wolf, Sequoya, Points, Nassau and the rest are on it, as are Stableford, the Mini Singles Bracket and the Triple Cup.

ONE SET OF COLORS. The two sides in every match are Pine and Clay (and Slate for a third), on the phone, the lock screen and the web.

LOCK SCREENS. New cards for the solo games, Nassau Nine, Mini Singles and Multi-Group Skins.

ALSO
• Leaderboards show where each golfer gets strokes, and the Stroke Play board carries the scorecard
• A ball game round enters on the same screen as its Stroke Play or Stableford
• Creating a tournament twice no longer happens when a step fails and you retry
• Rounds you were invited to and never played can be hidden from your list

---

## Submitting 2.14.1 — everything that changes

| Field | 2.14.1 |
| --- | --- |
| What's New | NEW — below |
| Promotional text | NEW — below (editable later without review) |
| Description | unchanged — 3,984 of 4,000, and see the note below |
| App Privacy · Privacy policy page | unchanged |
| Name · Subtitle · Keywords · Privacy URL · Support URL · Category | unchanged since 2.11.0 |

**A paste-ready copy is `docs/app-store-2.14.1.txt`** — the same two fields
with no hard wraps, which is how App Store Connect keeps them (the live
2.14.0 notes are one line a paragraph). The What's New below is wrapped for
reading; pasting it would put a line break every 78 characters.

**2.14.0 reached the App Store on 10 Nov 2026**, so this What's New carries
one version's work: everything after the `v2.14.0` tag.

**The backend for all of it is already live** (checked 10 Nov 2026: the hole
card routes this build calls answer 401 in production rather than 404), so
nothing has to be deployed before submitting.

**After 2.14.1 is LIVE, set `RECEIPT_UNIVERSAL_LINK=1` on Railway.** Until
then a texted receipt link opens the web page in the browser, which is what
the copy below promises ("on any phone — no app needed"). The app claim is
held off deliberately: iOS reads the association file for every installed
build, and 2.14.0 cannot route `/r/<code>`, so claiming the path while it is
the public version would open the app and show nothing. Checked the same day:
the live file still lists `/watch/*` alone.

**The copy says "a single text to the golfers who are not on Halved yet"**,
not "to everyone", because that is who the composer is addressed to — a
golfer on Halved is sent the receipt by push instead. It does NOT mention the
push: production holds no iOS device tokens, so on an iPhone that half does
not arrive, and the listing must not promise it.

**The description is left alone on purpose.** SETTLE UP still reads "the
Settlement tab nets every game into one summary", which is still true, and at
16 characters of headroom naming the receipt there means cutting something.
Worth doing with the next description pass rather than squeezed in here.

**Gambling-trigger words:** Banker's bets are "stakes" throughout, and a
Nassau's are "presses" and "matches". The script that wrote both files
refuses the copy if one of the five words is in it.

## Promotional text (170 max, editable without review) — 2.14.1, 166 chars
New: finish a round and Halved writes one receipt — who owes whom, in the fewest payments — ready to text to the group. Plus the new score entry on eleven more games.

## What's New (v2.14.1)

THE ROUND ENDS IN A RECEIPT. Finish a round and Halved nets every game into
one ticket: where each golfer finished, what each game did, and the fewest
payments that square the group. One tap opens a single text to the golfers who
are not on Halved yet, with a link that shows the same receipt on any phone —
no app needed. Played for fun? The same link goes out as the results.

THE NEW SCORE ENTRY, ON ELEVEN MORE GAMES. The big keypad and the box that
tells you what the hole just did are now on NASSAU, NASSAU NINE, SKINS, MULTI-
GROUP SKINS, WOLF, LAS VEGAS, FOURBALL, SINGLES MATCH, POINTS 5-3-1, BANKER
and SEQUOYA 3s. Each reports the hole in its own terms: the presses riding in
a Nassau, what a skin is worth and who took it, the two numbers in Las Vegas
and what a birdie did to them, the three matches against the banker.

WOLF: THE CALL NO LONGER HOLDS UP THE SCORES. Pick the partner on the tee,
after the drives, or once everyone has holed out. When the hole is settled the
call locks, so a tap meant for the next hole cannot change the last one.

BANKER ON ONE SCREEN. The maximum, the three stakes, the doubles and the
scores are all on the score screen now, stakes first. A golfer who has not
chosen a stake shows a button to set one, not a number nobody picked.

NASSAU PRESSES. Press by hand when you are one down, before the automatic
press arrives at two. In Claremont the bottom game can be pressed by hand too.

LAS VEGAS. When both teams go under par on a hole, the flips cancel.

SCORECARDS ARE ON THE LEADERBOARD. The round's card moved off the score screen
and onto each game's board, with "gets 10" beside every name so you can see
who is stroking and how many.

ALSO
• Finish round waits for scores that are still sending, so the receipt is
  right the first time
• Sixes: when a match ends early, the next hole belongs to the next match and
  asks for its teams
• A Nassau that closes out early reads correctly on a shotgun start, and a
  press over one hole settles
• A skins pool across a round's groups settles, with its own line on the
  receipt
• Golfers who have not teed off are no longer shown tied for first
• A golfer playing in a linked round shows his scores on the Stroke Play
  board, and his seat is not listed as a group still out
• Skins: a golfer keeps his color on the board when he wins a skin
• A side's two names read in the same order every time

---

## Submitting 2.14.0 — everything that changes

| Field | 2.14.0 |
| --- | --- |
| What's New | NEW — below |
| Promotional text | NEW — below (editable later without review) |
| **Privacy policy page** | **CHANGED — must be live BEFORE you submit.** See below |
| App Privacy | unchanged — reasoning below, and it is worth reading once |
| Description | **CHANGED** — 3,984 of 4,000. Four edits, below |
| Name · Subtitle · Keywords · Privacy URL · Support URL · Category | unchanged since 2.11.0 |

**The privacy policy changed and the page has to be live first.** 6 Nov 2026:
the new-signup notice to the operator's own Slack channel now carries the
golfer's phone number, so section 4 discloses the channel and what reaches
it, and section 11's flat *"we share it only with our SMS delivery provider"*
was amended because this made it untrue. Both say the number is there for
**internal Halved support only** — not marketing, not a list, not passed on.
Deploy is `cd website && ./build-zip.sh && npx wrangler deploy`. Review reads
the listing URL, and a binary that sends a number somewhere the page does not
mention is a 5.1.1 finding — the same sequencing 2.13.0 needed for location.

**App Privacy does NOT move, and the reason is worth stating.** Apple's
*App Functionality* purpose covers customer support by its own definition, so
using a number already declared under Contact Info → Phone Number to identify
an account and help that golfer adds no data type and no new purpose. Nothing
here is advertising, analytics or tracking. **Confirm once in App Store
Connect** that Phone Number is declared with App Functionality among its
purposes; if it somehow is not, that is the correction rather than a new
entry.

**What 2.13.0 already shipped, so do not re-announce it:** the leaderboard
after completing a Foursome Play round, picking par being visible on the
course, Rabbit's carry, a side game's own stake, the skins-value reading, the
big-field speed-up and the sync-warning fix. All of those are in 2.13.0's
What's New below.

**2.13.0 did reach the App Store**, so this What's New carries one version's
work rather than two.

## Promotional text (170 max, editable without review) — 2.14.0, 158 chars
New: a bigger keypad and a result box that tells you what the hole just did — now on Sixes, Rabbit, Survivor and Stroke Play. Plus type in a whole paper card.

## What's New (v2.14.0)

A NEW WAY TO ENTER SCORES. The keypad is bigger, it marks birdies and bogeys
as you go, and it knows which holes you get a stroke on. When the last score
goes in, a box rises to tell you what the hole actually did — who won it, what
it did to the match, where you stand now — instead of leaving you to work it
out. Tap "Edit scores" and stay there until you are done, rather than fixing
one number at a time. This is the same move to a new design we started with
the boards: it is now on SIXES, RABBIT, SURVIVOR and STROKE PLAY, and more
games will follow.

SIXES: THE GROUP PICKS THE TEAMS. When a match finishes, the next pairing is
yours to make. Spin for it, or set it by hand from the two pairings that keep
everybody partnering everybody — and the card tells you who you are playing
with next, on the hole it changes.

TYPE IN A WHOLE CARD. For a group that scored on paper: open the card, type
nine holes down one column, tap the next name, and save the lot in one go.
The round's leaderboard now also says how much of the field is in and which
groups are still out, so you can see what is left to collect.

A SKINS POOL INSIDE A TOURNAMENT. A skins game can now run across a
tournament's own groups. Tick who is in from the draw you already made —
twenty of sixty if that is the game — and the scores those golfers are already
entering feed the pool. No second round to set up and no groups to re-enter.

40 BALLS FOR SOME OF THE GROUPS. Choose which groups are playing it. The
board shows only those, the pot counts only those, and nobody else is charged.

STROKE PLAY BOARD. Rebuilt: rank, the golfer, the round columns, the total and
the prize, with a tap to open any golfer's own eighteen holes. A multi-round
event shows the rounds that count and strikes through the ones that do not.
Prize money reads as projected until the last group is in.

ALSO
• Your course handicap now sits beside your index on the Skins, Stroke Play,
  Points, Rabbit and Nassau boards, so a net score can be checked
• Survivor's phases have names: The Island, where somebody goes out, and The
  Duel between the two left standing
• A tournament director can close a round when groups never entered a score,
  and is told which groups those are
• Clear now clears a score instead of leaving a zero behind
• Remove a round somebody invited you to and never played, from your own list
• Choosing who shares a scorecard works with a long list: it scrolls, and
  both it and "Add a golfer" have a search
• A round you were invited to WATCH shows once, not twice
• Round chat: drag the messages down to put the keyboard away
• A skins pool pays whole dollars that add up to the pot
• The rules a round is played under read the same on every board

---

## Submitting 2.13.0 — everything that changes

| Field | 2.13.0 |
| --- | --- |
| What's New | NEW — below |
| Promotional text | NEW — below (editable later without review) |
| **App Privacy** | **CHANGED — Location → Coarse Location added.** Done 19 Oct 2026 |
| Description | unchanged — see the note below before you decide otherwise |
| Name · Subtitle · Keywords · Privacy URL · Support URL · Category | unchanged since 2.11.0 |

**App Privacy is in the table because it is the one that is easy to miss**,
and because it is not on the version page: it is App Store Connect → App
Privacy, answered once for the app rather than per build. One data type —
**Location → Coarse Location**, purpose **App Functionality**, *not* linked
to the user's identity, *not* used for tracking — and nothing else moves.
`docs/location-permission.md` is the whole record, including why Coarse is
earned rather than asserted.

**The privacy policy changed too, and is already live** at
https://halved.golf/privacy (19 Oct 2026). The URL field does not move; the
page behind it does, and it had to be live *before* this build is submitted,
because review reads the listing URL and a policy that does not mention
location against a binary that asks for it is a 5.1.1 finding.

**Why the description is NOT changing**, though "Courses near me" would
reasonably belong in it: it stands at **3,888 of 4,000**, so a sentence about
finding courses near you means cutting something else, and that is a
deliberate edit rather than a release-day one. Worth doing at 2.13 with the
room measured first.

**2.12.1 never reached the App Store, so this What's New carries it.** 2.12.0
is the version live (confirmed by Paul, 30 Oct 2026), and courses near me, the
handicap basis tee, the Golf Genius sync line and the course-search fixes were
built after it. Golfers on 2.12.0 have seen none of them, so do not trim them
as old news.

**The listing's primary language is English (Australia).** English (U.S.) was
deleted on 16 Oct 2026 so each field is filled once rather than twice; the
reason the flip could not simply be done, and the order to do it in at 2.13,
are in `docs/go-live-checklist.md`. Nothing on a product page shows a
customer which English it is.

## Promotional text (170 max, editable without review) — 2.13.0, 143 chars
New: Annandale Friday for five or six on one card, Courses near me, and a new look for leaderboards and lock screens, rolling out game by game.

## What's New (v2.13.0)

A NEW LOOK, GAME BY GAME. We are moving Halved to a new design, starting with
leaderboards and lock screens. The new boards show where every hole went and
end with one clear ledger of who is up, and the rules you agreed to sit at the
top, so nobody has to ask. More games will follow.

ANNANDALE FRIDAY. A new game for a group of five or six on one card. Split
into teams and every team plays the others in its own Nassau, with presses,
scored from one screen. Skins, Spots and Stroke Play can run alongside it.

COURSES NEAR ME. Tap "Courses near me" under the search box and Halved lists
the ten closest, nearest first, with the distance beside each. It reads your
approximate location only when you tap that button, never in the background,
and does not keep it. Say no and nothing else changes: type a name the way you
always have.

ONE HANDICAP BASIS FOR THE WHOLE FIELD. A tournament now declares the tee its
handicaps are figured from, so every golfer's strokes come off one reference
instead of shifting with whoever is in his group. You set it where you assign
tees, and a course remembers its own, so casual rounds get it too.

SKINS
• Set what it takes to win a skin: a net par or better, a gross par or better,
  or let a gross birdie steal the hole
• A skin's value now reads the way you think of it: five golfers at $5 is a
  $25 skin

ALSO
• Rabbit can carry: a rabbit nobody holds rolls into the next one, if you turn
  it on
• Team events with a big field load much faster
• The leaderboard no longer goes missing after you complete a Foursome Play
  round
• A round no longer warns about missing scores that are only waiting to sync
• A side game now keeps its own stake, separate from the main game's
• My Golfers says when it last synced from Golf Genius and what changed
• Course search reads better: "The Bridges" no longer hides as "Bridges (The)",
  and if the course database cannot be reached, the list says so
• The greenie's full rule now reads on the setup screens: on the green from the
  tee, closest to the hole, and a par

## Google Play — What's new

**500 characters per language, per release.** Far shorter than the App Store's
What's New, so this is a different object rather than a trim of it: name the
games and stop. The audience is the closed test — people who know what a Sixes
match is.

**Two features are deliberately never named here**, and both would do damage:

- **Courses near me.** iOS only; `nearMeOffered` gates it off for Android until
  the manifest line and the Play Data-safety answers land together. Naming it
  sends testers hunting a pill that is not there, and invites a Data-safety
  question about a permission the build does not request.
- **The lock-screen cards.** Those are iOS Live Activities. Android's
  equivalent is a notification behind `ANDROID_BOARD=1`, which is off.

**Set the release NAME too** — internal only, defaults to the version code.
`2.13.0 (61)` reads better than `61` when you are working out which upload was
which.

### 2.13.0+61 — closed track, 1 Nov 2026 (486 chars)

New game — Annandale Friday: five or six golfers, three better-ball Nassaus at once.

Score entry is rebuilt on Sixes, Rabbit, Survivor and Stroke Play — a big keypad, and the hole's result the moment the last score is in.

New boards for Skins, Stroke Play, Points, Rabbit, Sequoya and Nassau, each naming the rules you agreed to on the first tee.

Skins can require a minimum score and let birdies steal. Spots and junk are named, not just counted.

Tell me anything that reads wrong.

**The closing line earns its characters.** The production-access application
rested on *"53 of 128 code changes came from tester reports"*, and Google asked
specifically about feedback — so a note that asks for it is building the
evidence for the next application. **Production access was NOT granted on the
11 Oct 2026 application**, so there will be a next one.

**219 commits since the previous Android artifact** (`2.11.0+48`, 11 Oct 2026),
which is why this went to the closed track rather than being promoted: no
Android phone had opened Annandale Friday, the rebuilt boards or the
keypad-and-tray score entry.

## Promotional text — previous (2.12.1, 161 chars; never public)
New: Courses near me — tap once and the courses closest to you are listed nearest first. Halved asks for your location only on that tap, never in the background.

## Promotional text — previous (2.12.0, 164 chars)
New: name your spots. Tick greenie, sandy, chippy or your own before you tee off, and an unclaimed greenie carries to the next par 3. Skins junk works the same way.

## Promotional text — previous (2.11.2, 161 chars)
New: play on your own against par — stroke play, a Nassau or a match, with presses par fights back in. Plus Six's teams the group picks and skins groups you set.

## What's New (v2.12.1 — never reached the App Store; folded into 2.13.0)

COURSES NEAR ME. Looking for somewhere you have not played? Tap "Courses near
me" under the search box and Halved lists the ten closest, nearest first, with
the distance beside each.

It reads your location only when you tap that button — never when you open the
app, never when you start a round, never in the background. One reading, used
for that one search, and not kept afterwards. It asks for an approximate
location rather than a precise one, because finding courses within 25 miles
does not require knowing which fairway you are standing on. Say no and nothing
else changes: type a name the way you always have.

ONE HANDICAP BASIS FOR THE WHOLE FIELD. A tournament now declares the tee its
handicaps are figured from — the men's White, say — so every golfer's strokes
come off one reference instead of shifting with whoever happens to be in his
group. You set it where you assign tees, and the next event starts from the
one you used last. A course remembers its own, so casual rounds get it too.
That basis tee is then offered as the default when you assign tees, with women
starting one tee shorter, which beats defaulting to whatever sat first in the
list.

MY GOLFERS SHOWS ITS LAST SYNC. The roster now says when it last came in from
Golf Genius and what changed — "Synced from Golf Genius Oct 15 · 2 added, 72
updated" — so you can tell at a glance whether the indexes in front of you are
current.

FINDING A COURSE BY NAME
• A club filed under a different word now reads properly in the results. "The
  Bridges" is stored upstream as "Bridges (The)", which was easy to scroll
  straight past
• When the course database cannot be reached, the list says so, instead of
  quietly showing only the courses you already have — which looked exactly
  like "your course is not in there"

ALSO
• The greenie's full rule now reads on the setup screens: on the green from
  the tee, closest to the hole, and a par

## What's New (v2.12.0)

Say what you are playing for before anyone tees off.

SPOTS — named, not just counted. Halved used to tally your extras without
knowing what they were, so the argument on the 18th was never "how many did
he have" but "we weren't playing pollies". Now the group ticks the list when
the game is set up: greenie, sandy, poley, chippy, barky, Hogan and snake,
with anything else going in as Other — the list belongs to your group, not
to us. On the hole, tap + Spots beside a golfer and tick what he made, one
of each per hole. Birdies and eagles are read off the card and never
entered; an eagle counts two and does not stack with the birdie. A snake
counts against you. The leaderboard names them, so a total reads "chippy on
2, birdie on 2, greenie on 7" rather than a number nobody can check.

THE GREENIE CARRIES. Par 3s only, and one winner or nobody. Three things at
once: on the green in one from the tee, closest to the hole, and a par. So
closest and then three putts pays nobody.
When no one keeps it, it rolls to the next par 3 worth double, and again
after that. Miss the last par 3 of the round and it is void. Correct a score
later and every par 3 after it moves to match.

SKINS JUNK — the same list, the same sheet. A junk is still worth a skin,
and the two carries run separately: a tied hole carries the skin, an
unclaimed par 3 carries the greenie, and either can happen without the
other. Rounds already played keep the junk they were settled with.

HOT SPOT IS NOW HOT SEAT. The same game — one golfer anchors the hole and
his score counts whatever it is, and the seat rotates. Only the name moved.

ALSO IN THIS RELEASE
• 40 Balls' two figures ask different questions now: one is pace — how many
  a hole to reach 40, and how many of the 40 are chosen — and the other is
  where you stand, net and balls to spare
• Hot Seat can be set as a Road Trip game
• A round plays one group game. Irish Rumble, Better Ball, Hot Seat and 40
  Balls rank the same groups the same way, so choosing a second one now
  turns the first off instead of quietly running both
• + Spots and + Junk read as buttons, and are easier to hit
• Sixes picks the same opening pair however the groups were entered

## What's New (v2.11.2)

**App Store submission. The last public release was v2.10.0 (2 Oct 2026) —
v2.11.0 was rejected before review completed and v2.11.1 was TestFlight only,
so everything in the v2.11.0 note below reaches the public for the first time
here, alongside the new games.**

Golf on your own, and two games that now ask the group instead of deciding
for it.

PLAYING ALONE — three games where the opponent is par. Stroke Play is your
net total against it. Nassau plays the front nine, the back nine and all 18 as
three matches against it. Match Play is one eighteen-hole match, with the
closing score shown when it is settled early. One slider sets how many strokes
you take — below or above your full handicap, because nobody is paying — and
the card marks every hole you won against par and every hole it won against
you. Turn presses on and a new match opens whenever either side goes two down:
par presses back, so a practice round plays like a full match against a
scratch player.

SIX'S — the group picks the second match. The teams used to be drawn when the
game was set up and the slot machine only uncovered them. Now, when the first
match is decided, the two remaining pairings are on screen: spin for one, or
set them yourself. The third match is whatever is left, so everybody partners
everybody exactly once.

MULTI-GROUP SKINS — say who shares a scorecard. A pool spread over a dozen
foursomes is mostly golfers playing on their own card, but the few who are
out together want one between them so somebody keeps the score. You set that
when the round is created and change it from the round's own page afterwards,
and a golfer who turns up on the first tee can be added to a card of his own
without disturbing anybody who has teed off. A guest with no account can play
in the pool as long as somebody on his card is keeping score.

ALSO IN THIS RELEASE
• The app opens straight away even when the network is slow to answer, rather
  than waiting on it before drawing anything
• Starting a round on your own is two steps — there is nobody to pick
• A scorecard's names stay put when you scroll it sideways, on every board in
  the app, and each opens on the hole you are playing
• Every card shows the nine totals you would write on paper
• Three handicap strokes on a hole are drawn as three, not two

## What's New (v2.11.0)

**App Store submission. The last public release was v2.10.0 (2 Oct 2026) —
v2.10.1 was TestFlight only, so its cup fixes are folded in below and reach
the public for the first time here.**

A new game, and a release about running the event rather than scoring it.

HOT SPOT — one golfer anchors each hole and his score counts whatever it is;
the team adds the best net of the other three. The anchor rotates, so over
eighteen holes everybody carries the group four or five times. Each group sets
its own order on the first tee, the screen tells you whose hole it is, and a
position locks as soon as it has been played — so you can still fix the back
three after you have teed off.

RUNNING THE EVENT
• Change the groups for any round nobody has teed off in. Round 2 opens with
  the draw you already made, so moving the leaders into the last group is two
  drags rather than building it again
• A golfer stuck in traffic can swap with somebody in a later group — both
  groups keep their size, so the first group tees off on time
• Close a round when some groups will not be posting. It names them and says
  how far each got, and the round can be reopened afterwards
• Side games belong to the round, and every screen now says so. Round 1 and
  round 2 are set up the same way, and either can be changed later

CUP PLAY (first public release of these — they shipped to TestFlight for the
8 October Ryder Cup)
• The groups you build are the groups you get — a foursome, a threesome and a
  twosome survive the save instead of being rebalanced
• Drop a no-show from a group that has not teed off, even after the first
  group is away. A borrowed score in a threesome no longer reads as that
  group having started
• A two-player cup group is worth the same four points as any other: it plays
  a Nassau, with the Overall counting double
• Alternate shot can take half the combined handicap, off by default
• A tie on playing handicap in the singles draw is settled the same way every
  time, rather than by the order you tapped
• The cup leaderboard loads quickly on a full field

THE FINAL-ROUND SIDE GAME
• It can be switched on and off like any other side game, from either the
  round or the setup wizard
• A golfer who ties for the last paying place in the championship is not
  treated as a clean winner — he plays the side game and pays in, and the
  prize grows with him
• The prize table is shared in the proportions you set, and what the board
  pays now always equals what was collected

ALSO IN THIS RELEASE
• Shotgun starts: "Thru" counts the holes a group has played rather than the
  highest hole number, so a group off the 7th no longer reads as finished
  after two
• A board that has nothing on it says whether the game has been set up, rather
  than that there is no data
• 40 Balls shows how far each group has got beside its name
• Wolf, Nassau and Skins get the scorecard the rest of the app uses
• A Better Ball tournament reaches its own setup screen
• Choosing one flight no longer opens on two
• Round 2 starts with the field the tournament already has, instead of asking
  you to pick everybody again

## What's New (v2.10.1 — TestFlight only, 8 Oct 2026)
Cup play fixes, from a tournament director setting up a 46-golfer Ryder Cup.

• The groups you build are the groups you get — a foursome, a threesome and a
  twosome now survive the save instead of being rebalanced
• Drop a no-show from a group that has not teed off, even after the first
  group is away. A borrowed score in a threesome no longer reads as that
  group having started
• A two-player cup group is worth the same four points as any other: it plays
  a Nassau, with the Overall counting double

## What's New (v2.10.0)
Three new ways to run an event.

40 BALLS — a foursome gets 40 balls for the round and a threesome 30, and
spends them hole by hole AFTER the scores are in. Two balls on a hole counts
the best two nets against two pars; spend four on the one everybody birdied and
the closing stretch is thin. The group sees what it has and decides what each
hole is worth. The budget is what you started with — losing a player does not
reduce it.

DREAM ROUND — the best score on every hole number, across every round of the
event. Eighteen bests make a card. Scored against that round's par, so two
courses can be compared, with gross and net ranked and paid separately. Every
improvement shows on the board as it lands.

ROAD TRIP — several courses over several days, with the best rounds counting.
Net and Gross each pick their own best, scored to par so a hard course is not
a penalty. A round still being played can never knock out a finished one, and
a golfer who can no longer reach the count is shown rather than hidden.

WATCH ANY GAME — send someone the round link and they can follow along in a
browser with no app. Survivor, Rabbit, Honors, Spots, Fourball, Triple Nassau,
Better Ball, Sequoya 3s, Quota Nassau, Banker and Foursome Play all have a page
of their own now, so nothing you can start opens a link that shows nothing.

TRIPLE CUP
• One handicap allowance per segment — 90% in the four-balls, 40% of the
  combined handicaps in alternate shot, full index in the singles, all settable
• The allowances belong to the cup, so a multi-day event uses one set
• Every match says what it is played off, on the screen you score on
• The phantom has a row on the scorecard, so you can see what it made without
  going back a hole
• A mid-round withdrawal is answered per segment: the alternate-shot survivor
  plays off twice his handicap, and a singles side plays two matches against one

ALSO IN THIS RELEASE
• Flights are asked for in the create wizard and cut when the tournament is
  created, rather than waiting on the championship screen — and once the cut is
  taken it can no longer be re-cut out from under golfers already playing
• Quota Nassau can be picked again — the mixed-cup planner had dropped it, so
  it could not be reached at all
• Pink Ball has a scorecard, names the carrier once instead of twice, and its
  rotation follows position in the round rather than hole number
• The standing bar reaches the cup and tournament screens
• Set the tee times from the round hub — one time propagates to the groups
  below it
• Stroke dots on the holes still to come in Fourball and Multi-Group Skins, so
  you can see where your strokes fall before you get there
• Invite a watcher from the score entry screen, not only the leaderboard
• A halved Sixes match now counts as finished, so the round no longer sticks
• Five screens were showing the wrong golfer's par and stroke index
• Scorecards with an OUT column scroll every time, not only the first
• Shotgun starts: a position marker on every screen that names a hole, and the
  withdrawal rule and hole numbering in Skins, 40 Balls and Spots now count the
  holes actually played

## Name
Halved Golf
(The standalone "Halved" was already taken on the App Store — names must be
globally unique. In-app name / home-screen CFBundleDisplayName stays "Halved".)

## Subtitle (30 max) — live (set in App Store Connect, Nov 2026)
Golf Scorecard: Skins & Nassau

## Subtitle — previous
Skins, Nassau & golf games

## Privacy Policy URL
https://halved.golf/privacy

## Support URL (required on the version page)
https://halved.golf/support

## Primary category
Sports  (Secondary: optional, e.g. Utilities)

## Keywords (100 max) — live (set in App Store Connect, Nov 2026)
wolf,banker,vegas,sixes,stableford,handicap,foursome,tournament,rabbit,scramble,shamble,games,junk
(`scorecard` moved into the subtitle, so it comes out here; `survivor` was
dropped and `rabbit`, `games` and `junk` added.)

## Keywords — previous (2.9.1, 99 chars)
banker,vegas,wolf,sixes,stableford,handicap,foursome,scorecard,tournament,survivor,scramble,shamble
(Added `scramble` and `shamble`: Pairs Play and Foursome Play both run them
now, and a golfer looking for a scramble app searches the format by name.
Dropped `spots` — a small add-on nobody searches for — and `matchplay`, which
the description already carries and which competes with far bigger apps.)

## Keywords — previous (2.8.3, 98 chars)
banker,vegas,wolf,sixes,stableford,spots,handicap,foursome,matchplay,scorecard,tournament,survivor
(Added `banker` and dropped `settle` to fit it. A game NAME is worth more than
a verb: somebody searching `banker` is looking for exactly this app, and
nobody finds a golf app by searching `settle`.)
(`sequoya` is deliberately out — it is our name for the format, not a term
anybody searches. It earns its place in the description instead.)
(Dropped `stakes` back at 2.6.0 — a gambling-adjacent word we'd rather not
lead on.)
(Skins/Nassau are already in the subtitle, so they're omitted here — Apple
indexes the subtitle words anyway; keywords spend the budget on new terms.)

## Promotional text — previous (2.11.0, 159 chars; never public)
New: Hot Spot — every hole has an anchor whose score counts good or bad, and it rotates, so everyone carries the group. Plus redraw your groups between rounds.

## Promotional text — previous (v2.10.0, 158 chars)
New: 40 Balls — 40 for the round, spent hole by hole after the scores are in. Spend big early and the closing stretch is thin. Plus Dream Round and Road Trip.

## Promotional text — previous (v2.9.1, 164 chars)
New: every game shows where you stand right under its title — your match, your place, your points — one tap from the full leaderboard. Plus Better Ball and flights.

## Promotional text — previous (v2.8.3, 166 chars)
New: Banker — one golfer takes on the other three at once, and the stakes can
double twice on a single hole. Plus Sequoya 3s, six short matches, partners
rotating.

## Promotional text — previous (v2.7.x, 162 chars)
New: Survivor — worst score is knocked out, and the last two standing duel for
the hole. Plus fully developed tournaments for singles, pairs, foursomes and teams.

## Description (4000 max) — CURRENT, going up with 2.14.0 (3,984 chars)

**One living section, not one per version.** Unlike What's New and the
promotional text there is no history kept here: this is the description, and
editing it is how it changes. If you are looking for "the 2.11.2 description",
it is this.

**APPLIED for 2.12.0 — the Spots bullet.** It read "a side game for
one-putts, sandies, barkies and more". Two things were wrong with that. A
one-putt is not one of the types the game offers (greenie, sandy, poley,
birdie, eagle, chippy, barky, Hogan, snake, Other), so it named something a
golfer would look for and not find — and **Paul ruled on 16 Oct 2026 that a
one-putt is not a spot at all: "too easy to achieve"**, which is the real
reason it is not in `SPOT_META` and never was.

**3,984 of 4,000, measured rather than added up — 16 characters of
headroom.** That is the tightest this has ever been: the next game bullet
does not fit without cutting something, so measure BEFORE adding one.

**The command this file used to carry measured ITSELF.** It did
`s.index('Halved keeps score for the games')`, which matches the copy of that
string inside the command on this very line — 19 lines above the description —
so it swept up the prose below it and reported 4,961 for a 3,888-character
description. Anchor on the line, not on a substring of the whole file:

```sh
python3 -c "import pathlib;L=pathlib.Path('docs/app-store-listing.md').read_text().split(chr(10));i=next(n for n,l in enumerate(L) if l.startswith('Halved keeps score for the games'));j=next(n for n in range(i,len(L)) if L[n].startswith('## '));print(len(chr(10).join(L[i:j]).rstrip()))"
```

**The website still says it**, in about eight places including the indexed
title and meta description of `/games/spots/`. Not changed here — that is
public SEO copy and a separate decision.

Changed since 2.11.0, in four separate lots, newest first:
* **2.14.0** — four changes, from the ASO pass (6 Nov 2026): the **Annandale
  Friday** bullet (it shipped in 2.13.0 and the list never caught up —
  `casual: true`, `canBePrimary: true`, `sizes: {5, 6}`, and `enabled`
  defaults true, so it is offerable); **Courses near me** named in FIND YOUR
  COURSE FAST ("the ten closest" is `_NEAR_ME_LIMIT = 10` exactly, and
  "nearest first" is the sort that code comments itself); and two tightenings
  that lose no claim — the team-events sentence and SETTLE UP's last line.
  Nothing was removed;
* **Hot Spot is now Hot Seat** (15 Oct 2026) — the game is unchanged, and
  the new name is the same eight characters, so it moved no count.
  The bullet is the only place the description names it. The What's New and
  promotional texts ABOVE keep the old name: they are a record of what was
  actually submitted, not living copy;
* 2.12.0 — Multi-Group Skins now reads "in whatever groups you are
  playing in", and the solo games got a line;
* `be43d72`, after the 2.11.0 copy was written — the headline games it had
  been missing since 2.9.1 went back in (Hot Spot, 40 Balls, Better Ball,
  Fourball, Honors, Triple Nassau, Nassau Nine, Dream Round, Road Trip).

Halved keeps score for the games golfers really play. Set up a round, pick your
games, enter scores hole by hole, and Halved does the rest — live results,
handicaps, a shareable spectator web page, and an easy settle-up at the end.

GAMES YOU CAN PLAY
• Hot Seat — one golfer anchors each hole and his score counts whatever it is;
  the team adds the best net of the other three, and the anchor rotates
• 40 Balls — a group gets 40 balls for the round and spends 0 to 4 a hole,
  picked after the scores are in
• Better Ball — you pick how many of the group's nets count, and it is that
  many on every hole
• Banker — one golfer takes the hole on against the other three, each in its
  own match, with doubles called at a ball in the air
• Sequoya 3s — six three-hole matches, partners rotating every third hole
• Skins, with optional carryover
• Nassau — front, back, overall, with presses
• Las Vegas — 2v2 team game
• Sixes — 2v2 best ball with rotating partners
• Wolf
• Rabbit
• Survivor — three players, last one standing takes the hole
• Fourball — 2v2 match play, the better ball of each pair counting
• Honors — win a hole outright and you hold the honor, scoring every hole
  until somebody takes it off you
• Triple Nassau — three golfers, every pair playing its own match
• Annandale Friday — five or six golfers on one card, split into teams that
  play three better-ball Nassaus
• Nassau Nine — one match over the holes you actually play, with presses: the
  Nassau for a nine-hole or back-nine round
• Points 5-3-1
• Stableford, with a custom points table
• Spots — greenies, sandies, chippies and the rest, from a list your group
  agrees on
• Match Play
• Stroke Play
• Multi-Group Skins across foursomes, in whatever groups you are playing in
• On your own against par — stroke play, a Nassau or an 18-hole match
• One-round team cup
• Scramble and Shamble team events
• Two-golfer teams — best ball, alternate shot, Scotch, Chapman

CASUAL ROUNDS
Playing with friends? Start a round, choose one or more games, and assign
players and tees. Halved tracks every hole and shows who's ahead in real time.

PLAY WITH FRIENDS
Add a golfer by phone number and send a text invite in one tap. When a friend
adds you to a round — or invites you to watch one — it shows up right on your own
Casual Rounds and Tournaments lists, clearly flagged so you know whether you're
playing or just following along.

GROUP CHAT & LIVE FEED
Every round has a group chat and a live feed that calls out birdies and key
moments as they happen — so the whole group can follow the action, even players
in other groups.

TOURNAMENTS
Running something bigger? Halved supports multiple foursomes, several games at
once, and multi-round events — with live leaderboards, team cup play, and
formats like Irish Rumble, Pink Ball, and Singles. Dream Round takes the best
score on every hole number across the whole event and makes one card of them;
Road Trip plays several courses over several days with the best rounds
counting, scored to par so a hard course is not a penalty. Team events put small teams
or pairs against the whole field on one board, each with its own allowance.

FIND YOUR COURSE FAST
Start typing a course name and pick it from one list — your own courses, a
shared catalog, and a full course database, all in a single search. Or tap
Courses near me for the ten closest, nearest first.

HANDICAPS YOUR WAY
Score net (with an adjustable handicap percentage), gross, or
strokes-off-the-low-player — set per game to match how your group plays. Every
scorecard shows exactly where each player gets a stroke, hole by hole, so the
handicap is never a mystery.

SETTLE UP
At the end of the round, the Settlement tab nets every game into one summary and
shows exactly who owes whom — plus the fewest payments to square up. No
spreadsheets, no napkin math.

Halved is built for friendly play among friends. It tracks informal stakes for
scoring purposes only and does not process payments.

## What's New (v2.9.1)
Where you stand, without leaving the hole.

THE STANDING BAR — every game now carries a second line under its title: where
you stand this second, and a Leaderboard button that says so in a word instead
of an icon. Each game answers the question it actually makes you ask on the
tee — your match in Sixes and Fourball, your place in Stroke Play and
Stableford, your points in Wolf and 5-3-1, who is holding it in Rabbit,
whether you are still in it in Survivor. Tournaments answer it against the
whole field.

BETTER BALL — the best of your team's balls counts on every hole, with the
count fixed for the round and named in the title. Irish Rumble's engine, held
still.

FLIGHTS — cut one field into two by index, each flight ranked and paid on its
own board. The cut is previewed before it is taken, and frozen once it is.

MORE LOCK SCREEN CARDS — Stableford, Stroke Play, Points 5-3-1, Wolf, Las
Vegas, Triple Nassau and Triple Cup join the ones already there, and every card
now tells you when you are getting a stroke on the hole you are walking to.
Each signs off with the result at the end of the round.

SCORECARDS
• Names stay put when you scroll — the label column no longer slides away
• Every card opens on the hole you are playing, not on the 1st
• OUT, IN and TOT on every scorecard in the app
• All your strokes show as dots, not just the first two
• A chip names which tee each hole plays from on a combo set

ALSO IN THIS RELEASE
• Correct a wrong tee or a wrong playing handicap through the first three
  holes, with one step back — the round rescores itself
• Shotgun starts corrected throughout: how far you are through, close-outs and
  cup points all count the holes actually played
• Stableford tournaments show their points on the round board
• Favorites and search in the golfer picker, so the same four are one tap away
• A finished round always opens its scorecard, never a setup screen

## What's New (v2.8.3)
Two new games.

BANKER — one golfer banks the hole and the other three take him on, each in
their own match. Name a maximum on the tee, then double on your own shot, or
counter all three at once. Strokes come off inside each match, so the banker
can be giving a shot in one and taking one in another on the same hole. A full
receipt at the end, hole by hole.

SEQUOYA 3s — six three-hole matches with partners rotating every third hole,
so you play alongside everybody twice. Presses, an automatic press, and a
settle-up that shows every match that made the difference.

Both games run on your lock screen while you play.

ALSO IN THIS RELEASE
• Favorites in the golfer picker — flag the people you always play with and
  find them first
• Survivor rebuilt: clearer score entry, a card that fits the lock screen, and
  Zombie mode on the board
• Lock screen cards for singles matches and fourballs
• Force a playing handicap when the group is scoring off an outside card
• Faster scorecards, and the label column stays put when you scroll

## What's New (v2.7.1)
Your lock screen keeps the match now.

• **The match on your lock screen** — Sixes, Skins, Nassau and Rabbit put a live
  board on your lock screen and Dynamic Island: the number that matters, who is
  up, and what the hole is worth. It updates as the group scores.

• **It reaches the whole group, not just the scorer.** Whoever is keeping the
  card already knows the state — everyone else was the one who needed it. The
  board now appears for every golfer in the round, and for anyone you have
  invited to watch, without them opening anything.

• **A rebuilt Skins board** — it names who is winning and how far back you are,
  in skins rather than a placing. When a carry finally breaks it leads with the
  golfer who took it. Pool games show what a skin is worth right now, and junk
  points count as what they are: an equal share of the same pot.

• **Sixes score entry is tidier** — shorter match cards, and the scorecard now
  sits under them so you can read the holes you just played without leaving the
  screen.

• **The draw stays a draw** — the leaderboard no longer shows the pairings for
  matches 2 and 3 before the group has spun for them.

• **Inviting a watcher is quicker** — search your golfers by name or number, and
  filter to the ones already on Halved.

Fixes

• Lock-screen boards could fail to register on some phones and never appear.

## What's New (v2.7.0)
Team tournaments, and a rebuilt tournament for individual play:

• Team tournaments — run a Saturday scramble or shamble with as many teams as
  you like, all on one leaderboard. Pick the format, decide whether every
  golfer has to give a drive, and Halved works each team's allowance from the
  tees you set and shows it applied to your own teams before you commit.
• Two-golfer teams — the same event for pairs, with five formats: scramble,
  best ball, alternate shot, Scotch and Chapman. Two pairs go off together on
  one tee time with one card, scored apart. Each format sets its own
  allowance, and every one is shown before you choose so you can see that the
  same two golfers get four strokes in a scramble and twelve in an alternate
  shot.
• Alternate shot keeps the order for you — the pair sets who tees on the odd
  holes before the first shot, and the card names the tee on every hole after
  that.
• Individual tournaments, rebuilt — a clearer eight-step setup, best-N-of-M
  scoring across rounds, a Mini Singles bracket in every group, an optional
  final-round day bet, and a settlement screen that shows exactly who owes whom
  and why, game by game.
• Survivor's Zombie Option — switch it on and a knocked-out golfer plays on as
  the Zombie. Beat the field on the next hole and you are back in.
• Better sharing — a shared round link now opens a real page with the scorecard
  on it, and previews with a proper card instead of a bare link.

Fixes

• A scramble round can be completed. One score per hole meant the round never
  read as finished, so it could not be closed out.
• Every stroke a team receives now shows on the card. A hole carrying three
  strokes was drawing the same single mark as a hole carrying one.
• Tee sheets name the event and list who is in each group.
• A new tournament starts as an individual event rather than a cup.

## What's New (v2.6.0) — previous
A brand-new game, and a cup that's easier to build:

• Survivor — a new game for three players. Everyone plays the hole and the
  worst score is knocked out; the two left standing then play the next hole
  head-to-head to take it. Win one and a fresh Survivor starts on the very next
  hole, so a full round can play out up to nine of them. Net, gross or
  strokes-off-the-low-player, and the group chat calls each result as it lands.
• A rebuilt cup setup — choose the games and points round by round, with a plan
  that shows what's still to fill in before you can start. Mixed formats in one
  cup are now the default, with the classic Triple Cup a one-tap preset.
• Clearer cup leaderboards — see where every stroke falls before you play the
  hole, with singles strokes anchored on the pairing you're actually against.
• Rabbit — handicap strokes now stay exactly where they were set at the start of
  the round; a leg that's already won is called out instead of looking live; and
  the leaderboard shows the full scorecard with each hole's winner highlighted.
• Sixes — corrected the stroke dots on holes handed from one match to the next.
• Bigger type, intact layouts — very large system font sizes no longer push
  screens out of shape.
• Fixes — the keyboard can always be dismissed when adding or searching for
  players, so the button underneath is never out of reach.

## What's New (v2.5.1) — previous
New games and a cleaner home screen:

• Triple Nassau — a brand-new game. Play three 1-on-1 Nassaus at once (you
  against each of the other three). One setup, per-pair handicaps, and a
  dedicated screen showing every match, its presses, and who owes whom.
• Sixes team draws — let the slot machine pick your partners. Draw the Segment 1
  teams at setup, watch the Segment 2 pairing reveal itself at the turn, and draw
  the teams for an extra match too. Prefer to choose? Just drag.
• A cleaner Rounds list — every round is now a tidy card with the game, live
  progress, your score, and the money you won or lost. A new filter keeps rounds
  you played separate from ones you're just watching.
• Rabbit improvements — extra "rabbits" when a leg ends early, fairer handicap
  allocation, and clearer wording when a hole is halved.
• Stroke Play, your way — view the leaderboard as Gross, Net, or Strokes-off.
• Polish & fixes — Cup match cards tinted by the leading team, more reliable
  course adds with clearer errors, and assorted layout fixes.

## What's New (v2.3.2) — previous
See where every stroke falls:

• Stroke dots, everywhere — every scorecard and score-entry screen now shows
  exactly which holes each player gets a handicap stroke on, across all your
  games: Vegas, Wolf, Rabbit, Sixes, Stableford, the Mini Singles Bracket and
  the one-round cup.
• The Stroke Play tab now lays out each player's full-round strokes hole by
  hole — all 18 — even before you tee off.
• Wolf: the tee shows who's getting a stroke before the Wolf picks a partner.
• Support for nine-hole play as well as shotgun starts.
• Set a home course once and it's ready every time you start a round.
• The leaderboard refreshes the moment you open it.
• Fixes: correct strokes when men and women play different tees, Strokes-Off-Low
  scoring in the Mini Singles Bracket, and the final match no longer starts
  before the semifinals are decided.

## What's New (v2.3.0) — previous
See exactly who owes whom:

• New Settlement tab — nets every game in your round into one who-owes-whom
  summary, and shows the fewest payments needed to settle up.
• Choose how each game splits the pot — Pool, Pay the leader, or Pay everyone
  above you — now consistent across Skins, Spots and Points 5-3-1, with an
  optional cap on losses.
• Cleaner, unified game-setup screens.
• Simpler Nassau setup — presses and variants tucked under Advanced.
• Fixes and polish across Nassau, Stableford and the scorecard.

## What's New (v2.2.0) — previous
A new side game and quicker setup:

• New: Spots — track one-putts, sandies, barkies, or whatever your group counts,
  as a separate side game. Add or subtract per hole; it never touches your main
  game. Play it alongside Nassau, Sixes, Points, Wolf, Rabbit and more.
• Suggest a Game — got a format we don't have yet? Send it to us from the app.
• Recent courses — your last courses are one tap away when you start a round.
• "18-Hole Match" is now "Singles Match."
• Stroke Play can ride along as a side game, with the same simple payout setup as
  Stableford.
• Various fixes and polish.
