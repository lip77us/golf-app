"""
services/live_activity_scotch_push.py
-------------------------------------
Six Point Scotch's one push: **the Umby** — a side took all six points, so the
hole paid twelve. To the four golfers (the same alert, in the second person for
the side that took it). Nothing else pushes: a press or a lead change is the
reader's own match, in front of him.

**Fired once**, via `ScotchGame.announced` (NULL until the first score is
pushed, which records a baseline WITHOUT announcing it — the Annandale Friday
mechanism, so a round under way when this ships does not ring four phones with
its history). Several Umbys landing on one score announce the latest.
"""


def scotch_alerts(round_obj) -> dict:
    """`{player_id: alert}` for the Umbys this posted score produced.

    Called ONCE per posted score — it records what it announced."""
    from games.models import ScotchGame
    from services.six_point_scotch import scotch_summary

    alerts: dict = {}
    for game in (ScotchGame.objects.filter(foursome__round=round_obj,
                                           umby=True)
                 .select_related('foursome')):
        summary = scotch_summary(game.foursome)
        if not summary:
            continue
        umbys = [h for h in summary['holes'] if h.get('umby')]
        current = [h['hole'] for h in umbys]
        if game.announced is None:
            game.announced = sorted(current)
            game.save(update_fields=['announced'])
            continue
        fresh = [h for h in umbys if h['hole'] not in set(game.announced)]
        if not fresh:
            continue
        game.announced = sorted(set(game.announced) | set(current))
        game.save(update_fields=['announced'])

        latest = fresh[-1]
        taker = 1 if (latest.get('s1') or 0) > (latest.get('s2') or 0) else 2
        labels = {s['side']: s['label'] for s in summary['sides']}
        names = {s['side']: ' & '.join(s['names']) for s in summary['sides']}
        pts = max(latest.get('s1') or 0, latest.get('s2') or 0)
        match = summary.get('match') or 0
        stake = float(summary.get('stake') or 0)
        for p in summary['players']:
            mine = p['side']
            margin = match * (1 if mine == 1 else -1)
            standing = (f'{labels[mine]} {"+" if margin > 0 else "−" if margin < 0 else ""}'
                        f'{abs(margin)}' if margin else 'All square')
            who = 'You took' if mine == taker else f'{names[taker]} took'
            if stake:
                standing += (f' · {"+" if p["net"] >= 0 else "−"}'
                             f'${abs(p["net"]):,.0f}')
            alerts[p['player_id']] = {
                'title': f'Umby on {latest["hole"]}',
                'body': f'{who} all six: {pts} points. {standing}.',
            }
    return alerts
