"""
services/live_activity_wolf_hammer.py
-------------------------------------
The Wolf Hammer lock screen (`~/Downloads/handoff-for-code 27/wolf-hammer`,
screen 9): **money is the headline**, then place, who is Wolf on the next
hole, who leads, and what the last hole paid in dots.

It declares the kind the installed app already draws (`match`), so nothing
waits on a build. A projection of :func:`services.wolf_hammer.wolf_hammer_summary`
and the hole card; it counts no dot and settles no dollar. **No pushes**: the
four are together on every shot.

The headline is the reader's own tab, signed — blue when up, orange when down,
neutral at level (the match card's palette; the design's mint / clay).
"""
from services.live_activity_registry import hole_facts, hole_in_play, thru_line
from services.live_activity_six_point_scotch import _gross_summary

KIND = 'match'


def _cash(v) -> str:
    v = float(v or 0)
    body = f'{abs(v):,.2f}'.rstrip('0').rstrip('.')
    return '$0' if not v else ('−$' if v < 0 else '+$') + body


def _place(players, player_id) -> str:
    """`1ST`, `2ND`, `T2` — ties share a place."""
    mine = next((p for p in players if p['player_id'] == player_id), None)
    if mine is None:
        return ''
    better = sum(1 for p in players if p['net'] > mine['net'])
    tied = sum(1 for p in players if p['net'] == mine['net']) > 1
    n = better + 1
    if tied:
        return f'T{n}'
    return {1: '1ST', 2: '2ND', 3: '3RD', 4: '4TH'}.get(n, f'{n}TH')


def wolf_hammer_activity_state(foursome, *, player_id=None, thru=None) -> dict:
    from services.live_activity_registry import gross_to_par
    from services.wolf_hammer import (wolf_hammer_hole_card,
                                      wolf_hammer_summary)

    summary = wolf_hammer_summary(foursome)
    if not summary:
        return {}
    played = thru or 0
    hole = hole_in_play(foursome, played)
    players = summary['players']
    me = next((p for p in players if p['player_id'] == player_id), None)
    net = float(me['net']) if me else 0.0
    colour = 'blue' if net > 0 else 'orange' if net < 0 else 'neutral'

    wolf_line = ''
    if hole:
        card = wolf_hammer_hole_card(foursome, hole) or {}
        wolf = (card.get('wolf') or {}).get('first') or ''
        if wolf:
            wolf_line = f'{wolf} is Wolf on {hole}'
    leader = players[0] if players else None
    lead = ''
    if leader and leader['net'] > 0 and leader['player_id'] != player_id:
        lead = f'{leader["first"]} leads {_cash(leader["net"])}'
    elif leader and leader['player_id'] == player_id and leader['net'] > 0:
        lead = f'You lead {_cash(leader["net"])}'
    dot = f'${summary["dot_value"]:g} a dot' if summary.get('dot_value') else ''
    sides = [{'names': ' · '.join(x for x in (wolf_line, lead, dot) if x),
              'colour': '', 'leading': False}]

    last = next((h for h in reversed(summary['holes']) if h['settled']), None)
    ctx = ''
    if last and player_id is not None:
        c = last['cells'].get(str(player_id), 0)
        sign = '+' if c > 0 else '−' if c < 0 else ''
        ctx = f'LAST HOLE · {sign}{abs(int(c))} DOTS' if c else 'LAST HOLE · EVEN'

    return {
        'kind'  : KIND,
        'header': {'game': 'WOLF HAMMER',
                   'segment': hole_facts(foursome, player_id, hole)},
        'number': {'text': _cash(net), 'colour': colour},
        'sides' : sides,
        'state' : {'word': _place(players, player_id),
                   'to_play': f'THRU {summary["thru"]}'},
        'pips'  : [],
        'final' : None,
        'footer': {'context': ctx, 'money': ''},
        'thru'  : thru_line(played, gross_to_par(
            _gross_summary(foursome, player_id), player_id)),
    }


def wolf_hammer_final_state(foursome, *, player_id=None) -> dict:
    """The money, and who to see."""
    from services.wolf_hammer import wolf_hammer_summary
    summary = wolf_hammer_summary(foursome)
    if not summary:
        return {}
    card = wolf_hammer_activity_state(foursome, player_id=player_id, thru=18)
    if not card:
        return {}
    players = summary['players']
    me = next((p for p in players if p['player_id'] == player_id), None)
    net = float(me['net']) if me else 0.0
    if net > 0:
        loser = min(players, key=lambda p: p['net'])
        collect = f'Collect from {loser["first"]}'
    elif net < 0:
        winner = players[0]
        collect = f'Pay {winner["first"]}'
    else:
        collect = 'All square — nothing to settle'
    card['header']['segment'] = 'ROUND COMPLETE'
    card['closed'] = True
    card['number'] = {'text': _cash(net), 'colour': 'neutral'}
    card['state'] = {'word': _place(players, player_id), 'to_play': 'FINAL'}
    card['sides'] = [{'names': f'{players[0]["first"]} won the day '
                               f'{_cash(players[0]["net"])}'
                      if players else '', 'colour': '', 'leading': False}]
    card['footer'] = {'context': f'{collect} · 5 min', 'money': ''}
    return card
