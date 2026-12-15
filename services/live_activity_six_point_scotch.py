"""
services/live_activity_six_point_scotch.py
------------------------------------------
The Six Point Scotch lock screen
(`~/Downloads/handoff-for-code 26/six-point-scotch`, screen 6).

A match card: the headline is the running point difference in the leading side's
colour, the state slot names the side that leads, two sides lines, and the
footer carries the stake and the reader's money. It declares the kind the
installed app already draws (`match`), so nothing waits on a build.

A projection of :func:`services.six_point_scotch.scotch_summary`; it decides no
golf. **Sides are fixed for the 18, so colour is too**: the reader's side blue,
the other orange (a watcher gets side 1 as blue). Sides are named by initials
(`PL/LS`), never by colour.

Only the Umby pushes (`services/live_activity_scotch_push.py`).
"""
from services.live_activity_registry import hole_facts, hole_in_play, thru_line

KIND = 'match'


def _cash(v) -> str:
    v = float(v or 0)
    body = f'{abs(v):,.2f}'.rstrip('0').rstrip('.')
    return ('−$' if v < 0 else '+$') + body


def _signed(n) -> str:
    n = int(n or 0)
    return 'AS' if n == 0 else f'{"+" if n > 0 else "−"}{abs(n)}'


def _gross_summary(foursome, player_id) -> dict:
    """`{'holes': [{par, scores:[{player_id, gross}]}]}` for the reader — the
    shape the shared `gross_to_par` reads, built from his own scores and his
    own tee's par."""
    from scoring.models import HoleScore
    if player_id is None:
        return {}
    tee = None
    for m in foursome.memberships.select_related('tee').all():
        if m.player_id == player_id:
            tee = m.tee
    holes = []
    for hs in HoleScore.objects.filter(foursome=foursome, player_id=player_id,
                                       gross_score__isnull=False):
        try:
            par = tee.hole(hs.hole_number).get('par') if tee else None
        except Exception:
            par = None
        holes.append({'par': par, 'scores': [
            {'player_id': player_id, 'gross': hs.gross_score}]})
    return {'holes': holes}


def _reader(summary, player_id):
    """`(side, me, them, my_margin_sign)` — side 1 for a neutral reader."""
    side = 1
    for p in summary.get('players') or []:
        if p.get('player_id') == player_id:
            side = p.get('side') or 1
    return side, 3 - side


def scotch_activity_state(foursome, *, player_id=None, thru=None) -> dict:
    from services.live_activity_registry import gross_to_par
    from services.six_point_scotch import scotch_summary

    summary = scotch_summary(foursome)
    if not summary:
        return {}
    played = thru or 0
    hole = hole_in_play(foursome, played)
    me, them = _reader(summary, player_id)
    sign = 1 if me == 1 else -1
    margin = (summary.get('match') or 0) * sign          # + = reader's side up
    labels = {s['side']: s['label'] for s in summary['sides']}
    pts = summary.get('points') or {}
    left = max(18 - int(summary.get('thru') or 0), 0)
    stake = float(summary.get('stake') or 0)

    colour = 'blue' if margin > 0 else 'orange' if margin < 0 else 'neutral'
    mine = {'names': f'{labels[me]} · {pts.get(str(me), pts.get(me, 0))}',
            'colour': 'blue', 'leading': margin > 0}
    theirs = {'names': f'{labels[them]} · {pts.get(str(them), pts.get(them, 0))}',
              'colour': 'orange', 'leading': margin < 0}
    sides = [theirs, mine] if margin < 0 else [mine, theirs]

    leader = (labels[me] if margin > 0 else labels[them] if margin < 0 else '')
    state = {'word': f'{leader} LEADS' if leader else 'ALL SQUARE',
             'to_play': f'{left} TO PLAY'}
    card = {
        'kind'  : KIND,
        'header': {'game': 'SIX POINT SCOTCH',
                   'segment': hole_facts(foursome, player_id, hole)},
        'number': {'text': _signed(abs(margin)).replace('−', '+')
                   if margin else 'AS', 'colour': colour},
        'sides' : sides,
        'state' : state,
        'pips'  : [],
        'final' : None,
        'footer': {'context': f'${stake:,.0f} a point' if stake else '',
                   'money': ''},
        'thru'  : thru_line(played, gross_to_par(
            _gross_summary(foursome, player_id), player_id)),
    }
    if stake and player_id is not None:
        mine_row = next((p for p in summary['players']
                         if p['player_id'] == player_id), None)
        if mine_row:
            card['footer']['money'] = _cash(mine_row.get('net'))
    return card


def scotch_final_state(foursome, *, player_id=None) -> dict:
    """The money, the gross, who to see."""
    from services.live_activity_registry import gross_to_par
    from services.six_point_scotch import scotch_summary

    summary = scotch_summary(foursome)
    if not summary:
        return {}
    card = scotch_activity_state(foursome, player_id=player_id, thru=18)
    if not card:
        return {}
    me, them = _reader(summary, player_id)
    labels = {s['side']: s['label'] for s in summary['sides']}
    stake = float(summary.get('stake') or 0)
    row = next((p for p in summary['players']
                if p['player_id'] == player_id), None)
    net = float((row or {}).get('net') or 0)
    margin = (summary.get('match') or 0) * (1 if me == 1 else -1)
    gross = sum(e['gross'] for h in _gross_summary(foursome, player_id)['holes']
                for e in h['scores'])
    bits = [f'match {_signed(margin)}'.replace('−', '−')]
    for p in summary.get('presses') or []:
        d = (p.get('diff') or 0) * (1 if me == 1 else -1)
        bits.append(f'press {_signed(d)}')
    if stake and net > 0:
        collect = f'Collect from {labels[them]}'
    elif stake and net < 0:
        collect = f'Pay {labels[them]}'
    else:
        collect = 'All square — nothing to settle' if stake else 'Good round'
    card['header']['segment'] = 'ROUND COMPLETE'
    card['closed'] = True
    card['number'] = {'text': _cash(net) if stake and net else
                      ('EVEN' if stake else _signed(abs(margin)).replace('−', '+')
                       if margin else 'AS'),
                      'colour': 'neutral'}
    card['state'] = {'word': f'{gross}' if gross else '', 'to_play': 'GROSS'}
    card['sides'] = [{'names': ' · '.join(bits), 'colour': '',
                      'leading': False}]
    card['footer'] = {'context': f'{collect} · 5 min', 'money': ''}
    return card
