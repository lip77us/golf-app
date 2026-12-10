# New-golfer funnel (`funnel` app)

Why: on 10 Dec 2026 Ryan asked what users 207 and 208 did after signing up.
The server could not say. There was no access log, no analytics SDK, and the
Slack feed only covers signups and rounds. This app records each step a
golfer takes, in our own Postgres, and posts a summary every Friday.

## What gets recorded

One `funnel.Event` row per step: user, event name, time, a few small props.
No phone numbers, emails, search text or locations. Rows are deleted with the
account (CASCADE).

| Event | Where it comes from |
| --- | --- |
| `signed_up` | `OtpVerifyView`, new phone only. Props: `platform`, and `invite_code` if a future app build sends one |
| `name_set`, `handicap_set`, `home_course_set` | `PlayerDetailView.patch`, own profile, value changed |
| `course_searched` (once a day) | `GET courses/find/` or `catalog/courses/` with `q` or `near` |
| `course_added` | catalog add, import, paste |
| `golfer_added` | `POST players/` |
| `invite_link_opened` (once a day) | `GET invite/` (the share sheet) |
| `follow_requested`, `game_suggested` | their POST endpoints |
| `round_created`, `round_joined` (once per round) | `POST rounds/`, `POST rounds/<id>/join/` |
| `score_entered` (once per group) | `POST foursomes/<id>/scores/` or team-play score |
| `round_finished` (once per round) | `RoundCompleteView`, when it marks the round complete |
| `app_opened` (once a day, Pacific) | any signed-in `/api/` call |

URL-based events come from `funnel/middleware.py` and only count 2xx
responses. Recording never raises: a failure is logged by exception type and
the request carries on.

## Commands

```bash
python manage.py backfill_events --dry-run   # what it would add
python manage.py backfill_events             # once, after the first deploy
python manage.py user_timeline 207 208       # "what did this golfer do?"
python manage.py funnel_weekly --dry-run     # print this week's summary
python manage.py funnel_weekly               # post it (once per week)
```

`user_timeline` also reads the app's own tables (handicap, roster, courses,
rounds, scores), so it answers for golfers who joined before events existed.
Backfilled rows carry `props.backfill = true`, and some of their times are
approximate.

## Friday summary: Railway cron

The summary goes to #halved-users through `SLACK_ACTIVITY_WEBHOOK_URL`. Set
`SLACK_FUNNEL_WEBHOOK_URL` to send it somewhere else. To set up the cron in
Railway:

1. In the Halved project, click **+ New**, then **GitHub Repo**, and pick the
   same repo and branch as the web service.
2. Under **Settings**, then **Deploy**, set the **Custom Start Command** to
   `python manage.py funnel_weekly`.
3. Set **Cron Schedule** to `5 17 * * 5`. That's Fridays at 17:05 UTC, which
   is 9:05 AM PST (10:05 AM in summer).
4. Under **Variables**, add `DATABASE_URL` (reference the Postgres service),
   `SECRET_KEY`, `SLACK_ACTIVITY_WEBHOOK_URL`, and any other variables settings
   needs at import (copy them from the web service).

The command exits when it's done, which a Railway cron needs. A second run in
the same week posts nothing (`funnel.WeeklySummary`), and `--force` overrides
that.

The summary reports the Fri–Thu week that just ended. It shows how far each
new golfer got (as of the run), who stopped where (user id and name, never a
phone number), the last 4 weeks of new golfers together, and the week's
active golfers, rounds created and rounds finished.

## Privacy policy

`website/privacy.html` gains a "How you use the App" section, and the
operations-channel paragraph now covers the weekly summary. Deploy the website
with the backend.

## Not done yet (needs an app build)

- Passing `invite_code` at signup when the app was opened from an
  `/i/<code>/` link. The server already accepts it.
- Screen-level detail (e.g. "opened the game picker but backed out"). That
  needs client events.
