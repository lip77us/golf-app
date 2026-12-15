"""
services/tilt.py
----------------
Tilt — a Stableford with a multiplier (No Laying Up).
Design: ``~/Downloads/handoff-for-code 26/tilt/HANDOFF.md`` (15 Dec 2026).

| Net to par            | Points | Multiplier for the NEXT hole |
| Albatross or better   |   16   | up 3                         |
| Eagle                 |    8   | up 2                         |
| Birdie                |    4   | up 1                         |
| Par                   |    2   | back to ×1                   |
| Bogey                 |    0   | back to ×1                   |
| Double bogey or worse |   −4   | back to ×1                   |

A hole scores **table value × the multiplier the golfer is on for that hole**,
negatives too (a net double on ×3 is −12). Every golfer starts at ×1. There is
no cap. Anything but a net birdie or better resets the next hole to ×1, but the
hole's own points still count at the multiplier he was on.

**Nothing about the multiplier is stored.** It is derived on every read by
walking each golfer's scored holes in his group's PLAY ORDER (shotgun-safe), so
a corrected score re-derives every later hole.

The score a hole is measured on (net with an allowance, or gross) is
:func:`services.stableford._build_stableford_totals`' own — the same allocator
the Stableford points use — so Tilt and Stableford cannot disagree about where
a stroke falls. That function is asked for the net-to-par of each hole rather
than for points: handing it ``points_fn=lambda d: d`` makes its per-hole map the
net-to-par, which is exactly what the multiplier walk needs.

Public API
~~~~~~~~~~
    tilt_standings(round_obj)   -> ranked rows
    tilt_summary(round_obj)     -> the leaderboard block
    tilt_hole_card(foursome, n) -> the score-entry tray's card
    plays_tilt(round_obj)       -> bool
"""

from collections import defaultdict

from core.handicap_math import round_half_up

# (net-to-par diff → base points). −3 or better is the albatross bucket.
TABLE = {'albatross': 16, 'eagle': 8, 'birdie': 4, 'par': 2, 'bogey': 0,
         'double': -4}


def base_points(diff: int) -> int:
    if diff <= -3:
        return TABLE['albatross']
    return {-2: TABLE['eagle'], -1: TABLE['birdie'], 0: TABLE['par'],
            1: TABLE['bogey']}.get(diff, TABLE['double'])


def multiplier_up(diff: int) -> int:
    """How far a hole raises the NEXT hole's multiplier: 0 unless it was a net
    birdie or better — one for a birdie, two for an eagle, three for an
    albatross (or better). An eagle counts as two birdies."""
    if diff >= 0:
        return 0
    return min(-diff, 3)


def walk(diffs_in_order: list) -> list:
    """[(hole, diff), ...] in play order → [dict per hole].

    Each dict: hole, diff, base, mult (the multiplier ON that hole), pts, nxt
    (the multiplier for the next hole).
    """
    out, mult = [], 1
    for hole, diff in diffs_in_order:
        base = base_points(diff)
        up = multiplier_up(diff)
        nxt = mult + up if up else 1
        out.append({'hole': hole, 'diff': diff, 'base': base, 'mult': mult,
                    'pts': base * mult, 'nxt': nxt})
        mult = nxt
    return out


def best_run(walked: list):
    """Most points over consecutive holes played ON a multiplier (×2 or more).
    Returns {'points', 'from', 'to'} or None when he never tilted."""
    best, cur = None, None
    for h in walked:
        if h['mult'] >= 2:
            if cur is None:
                cur = {'points': 0, 'from': h['hole'], 'to': h['hole']}
            cur['points'] += h['pts']
            cur['to'] = h['hole']
            if best is None or cur['points'] > best['points']:
                best = dict(cur)
        else:
            cur = None
    return best


def plays_tilt(round_obj) -> bool:
    """Tilt is a game this round is scored on — its own, or the tournament's
    when an individual-play Tilt event leaves the round's `active_games` silent."""
    if 'tilt' in (round_obj.active_games or []):
        return True
    from services.low_net_round import unstated_scoring_game
    return unstated_scoring_game(round_obj) == 'tilt'


def governing_config(round_obj):
    """The game's own `TiltGame` on a casual round, else the TOURNAMENT's
    championship config when an individual-play Tilt event owns the scoring."""
    cfg = getattr(round_obj, 'tilt_config', None)
    if cfg is not None:
        return cfg
    t = getattr(round_obj, 'tournament', None)
    if (t is not None and t.is_individual_play
            and (t.scoring_method or 'stroke') == 'tilt'):
        return getattr(t, 'tilt_championship_config', None)
    return None


def _round_pays(round_obj) -> bool:
    """Only a casual round's OWN game pays per round; in a tournament the pot is
    the championship's and is settled when the last round closes."""
    return getattr(round_obj, 'tilt_config', None) is not None


def _settings(round_obj):
    cfg = governing_config(round_obj)
    mode = cfg.handicap_mode if cfg else 'net'
    npct = (cfg.net_percent if cfg else 100) or 100
    return cfg, mode, npct


def _walks(round_obj, mode, npct):
    """{player_id: {name, foursome_id, walked, gross, strokes}}."""
    from services.hole_plan import play_order
    from services.stableford import _build_stableford_totals
    from tournament.models import Foursome

    totals = _build_stableford_totals(
        round_obj, mode=mode, net_pct=npct, points_fn=lambda d: d)
    orders = {}
    for fs in Foursome.objects.filter(round=round_obj):
        orders[fs.pk] = play_order(round_obj, fs) or list(range(1, 19))

    out = {}
    for pid, d in totals.items():
        order = orders.get(d['foursome_id']) or list(range(1, 19))
        diffs = [(h, d['holes'][h]) for h in order if h in d['holes']]
        out[pid] = {
            'name': d['name'], 'foursome_id': d['foursome_id'],
            'walked': walk(diffs), 'gross': d.get('gross', {}),
            'strokes': d.get('strokes', {}),
        }
    return out


def tilt_standings(round_obj) -> list:
    """Ranked standings (HIGHER points = better) with the standard pool payout
    — entry per golfer, paid to places, ties split the places they share,
    excluded golfers ranked but unpaid."""
    cfg, mode, npct = _settings(round_obj)
    pays = _round_pays(round_obj)
    payouts_cfg = ({p['place']: float(p['amount']) for p in (cfg.payouts or [])}
                   if cfg and pays else {})
    excluded = set(cfg.excluded_player_ids or []) if cfg and pays else set()

    walks = _walks(round_obj, mode, npct)
    rows = []
    for pid, w in walks.items():
        walked = w['walked']
        rows.append((pid, {
            'name': w['name'], 'foursome_id': w['foursome_id'],
            'points': sum(h['pts'] for h in walked),
            'played': len(walked), 'walked': walked,
            'gross': w['gross'], 'strokes': w['strokes'],
        }))
    rows.sort(key=lambda kv: (1, 0) if kv[1]['played'] == 0
             else (0, -kv[1]['points']))

    def _rank_list(items):
        out, rank = [], 1
        for i, (pid, d) in enumerate(items):
            if i > 0:
                prev = items[i - 1][1]
                if (prev['played'] and d['played']
                        and d['points'] < prev['points']) \
                        or (prev['played'] and not d['played']):
                    rank = i + 1
            out.append((pid, d, rank))
        return out

    ranked = _rank_list(rows)
    eligible = [(pid, d) for pid, d in rows if pid not in excluded]
    prize_rank = {pid: r for pid, _d, r in _rank_list(eligible)}
    by_rank = defaultdict(list)
    for pid, r in prize_rank.items():
        by_rank[r].append(pid)
    prize_payout = {}
    for r, pids in by_rank.items():
        n = len(pids)
        total = sum(payouts_cfg.get(r + j, 0.0) for j in range(n))
        prize_payout[r] = round(total / n, 2) if total > 0 else None

    standings = []
    for pid, d, rank in ranked:
        walked = d['walked']
        last = walked[-1] if walked else None
        standings.append({
            'rank': rank, 'player_id': pid, 'player_name': d['name'],
            'total_points': d['points'], 'holes_played': d['played'],
            'foursome_id': d['foursome_id'], 'excluded': pid in excluded,
            'payout': (None if pid in excluded
                       else prize_payout.get(prize_rank.get(pid))),
            'holes': {h['hole']: h['pts'] for h in walked},
            'mult': {h['hole']: h['mult'] for h in walked},
            'nxt': {h['hole']: h['nxt'] for h in walked},
            'base': {h['hole']: h['base'] for h in walked},
            'gross': d['gross'], 'strokes': d['strokes'],
            # The multiplier the NEXT hole is played on (×1 = not on Tilt).
            'next_mult': last['nxt'] if last else 1,
            'best_run': best_run(walked),
        })
    return standings


def _stroke_index(round_obj) -> dict:
    from services.stableford import _stableford_stroke_index
    return _stableford_stroke_index(round_obj)


def tilt_summary(round_obj) -> dict:
    """The leaderboard block: ranked standings, the fixed table, the pot, and
    the same per-hole scorecard shape Stableford sends (plus the multiplier on
    each hole, so the points-by-hole card can tint a hole played on ×2)."""
    from services.stableford import _stableford_scorecard
    cfg, mode, npct = _settings(round_obj)
    standings = tilt_standings(round_obj)
    pays = _round_pays(round_obj)
    entry = float(cfg.entry_fee) if cfg and pays else 0.0
    card = _stableford_scorecard(round_obj, standings)
    by_pid = {s['player_id']: s for s in standings}
    for h in card['holes']:
        for sc in h['scores']:
            sc['mult'] = (by_pid.get(sc['player_id'], {})
                          .get('mult') or {}).get(h['hole'])
    from services.game_settings import handicap_chip
    chips = [c for c in (handicap_chip(mode, npct, always_percent=True),
                         'Tilt resets on anything but a birdie') if c]
    if entry and pays:
        paid = sum(1 for p in (cfg.payouts or []) if float(p.get('amount') or 0) > 0)
        chips.append(f'${entry:,.0f} entry' + (f' · pays {paid}' if paid else ''))
    return {
        'status'       : round_obj.status,
        'settings'     : chips,
        'handicap_mode': mode,
        'net_percent'  : npct,
        'payout_style' : 'pool',
        'entry_fee'    : entry,
        'pool'         : round(entry * len(standings), 2),
        'table'        : dict(TABLE),
        'results'      : standings,
        'stroke_index' : _stroke_index(round_obj),
        'scorecard'    : card,
        'final'        : round_obj.status == 'complete',
    }


# ---------------------------------------------------------------------------
# The score-entry card — ONE hole
# ---------------------------------------------------------------------------

def _signed(n: int) -> str:
    return f'+{n}' if n > 0 else f'−{abs(n)}' if n < 0 else '0'


def _ord(n: int) -> str:
    suffix = 'th' if 10 <= n % 100 <= 20 else {1: 'st', 2: 'nd', 3: 'rd'}.get(
        n % 10, 'th')
    return f'{n}{suffix}'


def tilt_hole_card(foursome, hole: int) -> dict:
    """What the Tilt tray draws for ONE hole.

    The Stableford card's own shape (so the client reads it into the same model
    and draws it with the same tray) plus the multiplier: who is ON a
    multiplier for this hole, what the hole paid at it, what the NEXT hole is on,
    and one sentence for each golfer whose multiplier changed.

    The points and the multiplier are the engine's (:func:`tilt_standings`);
    this decides nothing. Returns ``{}`` when the round plays no Tilt.
    """
    from scoring.handicap import make_strokes_fn
    from services.hole_plan import play_order as _play_order
    from services.low_net_round import _first_name, ball_on_hole, _rumble_block

    round_obj = foursome.round
    if not plays_tilt(round_obj):
        return {}

    cfg, mode, npct = _settings(round_obj)
    gross_game = mode == 'gross'
    rows = {r['player_id']: r for r in tilt_standings(round_obj)}
    order = _play_order(round_obj, foursome) or list(range(1, 19))
    members = [m for m in foursome.memberships.select_related('player', 'tee')
               if not m.player.is_phantom]
    if not members:
        return {}
    strokes_fn = make_strokes_fn(foursome)
    pos = order.index(hole) if hole in order else 0

    so_low = min((m.playing_handicap or 0 for m in members), default=0)

    def _strokes(m):
        if gross_game or m.tee_id is None:
            return 0
        if mode == 'strokes_off':
            eff = round_half_up(
                max(0, (m.playing_handicap or 0) - so_low) * npct / 100)
            return strokes_fn(eff, m.tee, hole)
        eff = round_half_up((m.playing_handicap or 0) * npct / 100)
        return strokes_fn(eff, m.tee, hole)

    par_here, players, notes = None, [], []
    for m in members:
        r = rows.get(m.player_id) or {}
        par = (m.tee.hole(hole).get('par') if m.tee_id else None) or 4
        par_here = par_here or par
        gross = (r.get('gross') or {}).get(hole)
        strokes = ((r.get('strokes') or {}).get(hole) if gross is not None
                   else None)
        if strokes is None:
            strokes = _strokes(m)
        on = _entering(r, order, pos) if r else 1
        pts = (r.get('holes') or {}).get(hole) if gross is not None else None
        mult_here = (r.get('mult') or {}).get(hole) if gross is not None else None
        nxt = _after(r, order, pos) if (r and gross is not None) else None
        diff = None if gross is None else gross - strokes - par
        base = None if diff is None else base_points(diff)
        name = _first_name(m.player.name)
        # What happened to his multiplier on this hole, in one sentence.
        change = ''
        if nxt is not None:
            hole_next = _ord(order[pos + 1]) if pos + 1 < len(order) else None
            if hole_next:
                if nxt > on and nxt >= 2:
                    change = (f'{name} goes on ×{nxt} for the {hole_next}.'
                              if on == 1 else
                              f'{name} goes up to ×{nxt} for the {hole_next}.')
                elif on >= 2 and nxt == 1:
                    kind = ('par' if diff == 0 else 'bogey' if diff == 1
                            else 'double' if diff >= 2 else '')
                    change = (f'{name}’s {kind} takes him off Tilt.'
                              if kind else f'{name} is off Tilt.')
        if change:
            notes.append(change)
        players.append({
            'player_id': m.player_id, 'name': m.player.name, 'first': name,
            'short': (m.player.short_name or '').strip() or m.player.name,
            'course_handicap': m.course_handicap, 'par': par,
            'strokes': strokes, 'gross': gross,
            'net': None if gross is None else gross - strokes,
            'capped': False, 'cap_max': None,
            'points': pts,
            'points_text': '' if pts is None else _signed(pts),
            'points_low': pts is not None and pts <= 0,
            'floor_gross': par + strokes + 2,
            'floor_text': '',
            # The multiplier he is ON for this hole, what it did, and what the
            # next hole is on.
            'tilt': {'on': on, 'here': mult_here, 'next': nxt,
                     'base': base, 'change': change},
        })

    after = {pid: r['total_points'] for pid, r in rows.items()
             if r.get('holes_played')}
    before = dict(after)
    for p in players:
        pid = p['player_id']
        if p['points'] is None or pid not in after:
            continue
        if (rows[pid].get('holes_played') or 0) <= 1:
            before.pop(pid, None)
            continue
        before[pid] = after[pid] - p['points']

    def _place(tbl, pid):
        if pid not in tbl:
            return None, False
        v = tbl[pid]
        return (sum(1 for x in tbl.values() if x > v) + 1,
                sum(1 for x in tbl.values() if x == v) > 1)

    final = bool(order) and hole == order[-1]
    standing = []
    for p in sorted(players, key=lambda p: (
            (1, 0) if p['player_id'] not in after
            else (0, -after[p['player_id']]))):
        pid = p['player_id']
        r = rows.get(pid) or {}
        pa, tied = _place(after, pid)
        pb, _ = _place(before, pid)
        thru = r.get('holes_played') or 0
        total = r.get('total_points') if thru else None
        pace_at = 2 * thru
        t = p['tilt']
        next_hole = order[pos + 1] if pos + 1 < len(order) else None
        line, tone = '', ''
        if t['next'] is not None and next_hole is not None:
            if t['next'] >= 2:
                line = (f"up to ×{t['next']} for {next_hole}"
                        if t['on'] >= 2 else
                        f"on Tilt ×{t['next']} for {next_hole}")
                tone = 'on'
            else:
                line, tone = 'off Tilt', 'off'
        standing.append({
            'tilt': {'here': t['here'], 'next': t['next'], 'line': line,
                     'tone': tone},
            'player_id': pid, 'name': p['name'], 'short': p['short'],
            'place': pa,
            'place_text': None if pa is None else ('T' if tied else '') + str(pa),
            'moved': None if (final or pa is None or pb is None) else pb - pa,
            'to_par': None, 'thru': thru, 'gross': p['gross'],
            'net': p['net'], 'capped': False, 'strokes': p['strokes'],
            'par': p['par'],
            'points_text': p['points_text'] if p['points'] is not None else '',
            'total': total,
            'total_text': '' if total is None else _signed(total) if total < 0
                          else str(total),
            'pace': (None if total is None else 'ahead' if total > pace_at
                     else 'on' if total == pace_at else 'behind'),
        })

    leader = None
    started = [r for r in rows.values() if r.get('holes_played')]
    here_ids = {p['player_id'] for p in players}
    if started:
        top = max(started, key=lambda r: r['total_points'])
        if top['player_id'] not in here_ids:
            leader = {'name': top['player_name'], 'to_par': None,
                      'thru': top.get('holes_played') or 0,
                      'text': f"{top['total_points']} pts"}

    field = len({m.player_id
                 for fs in round_obj.foursomes.prefetch_related(
                     'memberships__player')
                 for m in fs.memberships.all() if not m.player.is_phantom})
    return {
        'hole': hole, 'par': par_here, 'handicap_mode': mode,
        'net_percent': npct, 'show_net': not gross_game, 'cap': False,
        'final': final, 'group': len(players), 'field': field,
        'players': players, 'standing': standing,
        'cap_notes': [], 'leader': leader,
        'ball': ball_on_hole(foursome, hole),
        'rumble': _rumble_block(foursome, hole),
        'points': True, 'label': 'Tilt', 'table_label': 'Tilt points',
        'signed': True,
        'tilt': {'changes': notes},
    }


def _entering(r, order, pos) -> int:
    """The multiplier he stands on entering the hole at `pos` in `order`: what
    the last scored hole BEFORE it left him on."""
    mult = 1
    for h in order[:pos]:
        if h in r['nxt']:
            mult = r['nxt'][h]
    return mult


def _after(r, order, pos) -> int:
    """The multiplier for the hole AFTER `order[pos]`."""
    h = order[pos]
    return r['nxt'][h] if h in r['nxt'] else _entering(r, order, pos)


def field_standing(round_obj) -> dict:
    """Each golfer's place in the ROUND's field, keyed by player id — the shape
    Stableford's twin sends (`metric: 'points'`), so the score-entry standing row
    needs nothing new. This round, not the championship."""
    rows = tilt_standings(round_obj)
    roster = {m.player_id for fs in round_obj.foursomes.all()
              for m in fs.memberships.select_related('player')
              if not m.player.is_phantom}
    started = [r for r in rows if r['holes_played']]
    at_rank = {}
    for r in started:
        at_rank[r['rank']] = at_rank.get(r['rank'], 0) + 1
    field = len(roster | {r['player_id'] for r in rows})
    out = {pid: {'metric': 'points', 'rank': None, 'tied': False,
                 'field': field, 'points': None, 'thru': 0} for pid in roster}
    for r in rows:
        playing = bool(r['holes_played'])
        out[r['player_id']] = {
            'metric': 'points',
            'rank': r['rank'] if playing else None,
            'tied': playing and at_rank.get(r['rank'], 0) > 1,
            'field': field,
            'points': r['total_points'] if playing else None,
            'thru': r['holes_played'] or 0,
        }
    return out
