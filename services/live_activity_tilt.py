"""
services/live_activity_tilt.py
------------------------------
The Tilt lock screen (`~/Downloads/handoff-for-code 26/tilt`, screen 5):
Stableford's personal card, with one line added.

It is **the same card kind** (`stableford`), so every installed build already
draws it — the headline is the reader's points total, the state slot is the
place (`1ST BY 15` / `2ND +3 TO 1ST`), and the footer is the pot.

What Tilt adds is the line under the headline, in the sides slot:

* **On Tilt:** `×3 ON TRIPLE TILT FOR THE 13TH`, mint — the multiplier his next
  hole plays on is the one fact he cannot read off a running total.
* **Off Tilt:** who leads and their multiplier. **Points take "with", never
  "on"** (`Paul is 2nd with 31`, `Dave leads with 30, on ×3`): "on" is kept for
  the multiplier, so the two never read as the same word.

**No pushes.** A golfer always knows his own multiplier; the card carries it.
Final: the money becomes the headline and the footer names his best run
(`BEST RUN +36 ON 11–13`).

The ranking is the ROUND's (`tilt_summary`), flights-narrowed like Stableford's;
a tournament round pays nothing per round, so its headline stays the points.
"""
from services.live_activity_registry import (hole_facts, hole_in_play,
                                             thru_line)
from services.live_activity_stableford import (_dismisses, _flight, _footer,
                                               _ordinal, _row_for,
                                               _state_slot)

KIND = 'stableford'

_NAMES = {2: 'DOUBLE TILT', 3: 'TRIPLE TILT'}


def _on(mult: int) -> str:
    """`×3 ON TRIPLE TILT` — beyond triple it is just `×5 ON TILT`."""
    return f'×{mult} ON {_NAMES.get(mult, "TILT")}'


def _with_mult(row) -> str:
    m = row.get('next_mult') or 1
    return f', on ×{m}' if m >= 2 else ''


def _line(results, mine, hole) -> list:
    """The one line under the headline, as a `sides` entry."""
    scored = [r for r in results if r.get('total_points') is not None
              and r.get('holes_played')]
    if mine is not None and (mine.get('next_mult') or 1) >= 2 and hole:
        return [{'names': f'{_on(mine["next_mult"])} FOR THE '
                          f'{_ordinal(hole)}',
                 'colour': 'mint', 'leading': True}]
    if not scored:
        return []
    others = [r for r in scored if r is not mine]
    if mine is not None and (mine.get('rank') or 0) == 1 and others:
        nxt = others[0]
        text = (f'{nxt.get("player_name", "")} is '
                f'{_ordinal(nxt.get("rank") or 2).lower()} with '
                f'{nxt.get("total_points"):g}{_with_mult(nxt)}')
    else:
        lead = max(scored, key=lambda r: r.get('total_points') or 0)
        text = (f'{lead.get("player_name", "")} leads with '
                f'{lead.get("total_points"):g}{_with_mult(lead)}')
    return [{'names': text, 'colour': '', 'leading': False}]


def _state(results, mine):
    return _state_slot(results, mine)


def tilt_activity_state(round_obj, foursome, *, player_id=None,
                        thru=None) -> dict:
    from services.live_activity_registry import gross_to_par
    from services.tilt import tilt_summary

    summary = tilt_summary(round_obj)
    results = summary.get('results') or []
    if not results:
        return {}
    results, _flight_label = _flight(round_obj, results, player_id)
    mine = _row_for(results, player_id)

    played = thru or 0
    hole = hole_in_play(foursome, played)
    to_par = gross_to_par(summary.get('scorecard') or summary, player_id)
    pts = (mine or {}).get('total_points')
    return {
        'kind'  : KIND,
        'header': {'game': 'TILT',
                   'segment': hole_facts(foursome, player_id, hole)},
        'who'   : (mine or {}).get('player_name', ''),
        'number': {'text': '' if pts is None else f'{pts:g} PTS',
                   'colour': 'orange' if (pts or 0) < 0 else 'mint'},
        'sides' : _line(results, mine, hole),
        'state' : _state(results, mine),
        'pips'  : [],
        'final' : None,
        'footer': {**_footer(summary, mine, played, to_par), 'money': ''},
        'thru'  : thru_line(played, to_par),
    }


def _run_text(run) -> str:
    if not run:
        return ''
    a, b = run.get('from'), run.get('to')
    span = f'{a}' if a == b else f'{a}–{b}'
    pts = run.get('points') or 0
    return f'BEST RUN {"+" if pts >= 0 else "−"}{abs(pts)} ON {span}'


def tilt_final_state(round_obj, foursome, *, player_id=None) -> dict:
    """Sign-off: **the money becomes the headline** when there is a pot, and
    the footer names his best run. With no pot the headline stays the total."""
    from services.live_activity_registry import gross_to_par
    from services.tilt import tilt_summary

    summary = tilt_summary(round_obj)
    results = summary.get('results') or []
    if not results:
        return {}
    results, flight = _flight(round_obj, results, player_id)
    mine = _row_for(results, player_id)
    if mine is None:
        return {}

    pts = mine.get('total_points')
    rank = mine.get('rank') or 0
    gross = sum((mine.get('gross') or {}).values())
    payout = float(mine.get('payout') or 0)
    fee = float(summary.get('entry_fee') or 0)
    net = payout - fee if fee else 0.0
    headline = (f'{"+" if net >= 0 else "−"}${abs(net):,.0f}' if fee
                else f'{pts:g} PTS')
    placed = f'{_ordinal(rank).lower()} of {len(results)} · {pts:g} pts'
    return {
        'kind'  : KIND,
        'header': {'game': 'TILT',
                   'segment': (f'{flight} FLIGHT COMPLETE' if flight
                               else 'ROUND COMPLETE')},
        'who'   : mine.get('player_name', ''),
        'closed': True,
        'number': {'text': headline,
                   'colour': ('orange' if (net < 0 if fee else (pts or 0) < 0)
                              else 'mint')},
        'sides' : [{'names': placed, 'colour': '', 'leading': False}],
        'state' : {'word': f'{gross:g}' if gross else '', 'to_play': 'GROSS'},
        'pips'  : [],
        'final' : None,
        'footer': {'context': _dismisses([_run_text(mine.get('best_run'))]),
                   'money': ''},
        'thru'  : thru_line(18, gross_to_par(
            summary.get('scorecard') or summary, player_id)),
    }
