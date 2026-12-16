"""
services/six_point_scotch.py
----------------------------
Six Point Scotch — a Fourball worth six points a hole.
Design: ``~/Downloads/handoff-for-code 26/six-point-scotch/HANDOFF.md``.

Two fixed sides of two for all 18 holes (exactly four golfers). A hole pays:

| Category                            | Points | Won by                              |
| Low ball                            |   2    | the side with the lower best net    |
| Low total                           |   2    | the side with the lower two nets    |
| Closest to the pin in regulation    |   1    | the picked golfer's side, if he made par (or nobody)|
| Birdie                              |   1    | a NATURAL (gross) birdie or better  |

A tied category is **cancelled**: it goes to nobody and does not carry. One side
taking all four categories (6–0) is the **Umby** and the hole pays 12 instead of
6 (a setup switch, on by default). A hole settles on the DIFFERENCE and the match
is the running sum. Money is a stake per point, each golfer winning or losing
it. Presses are optional (off / by hand / auto) and settle on their own
difference.

**Only setup, closest-to-the-pin picks and by-hand presses are stored.** The
hole's points, the match, auto presses and the money are all derived on every
read from the scores, so a corrected score re-derives all of it — and there is
no recalculation step to forget.

A hole **settles** only once every golfer has a score AND closest has been
answered (a golfer or Nobody). Until then it counts for nothing, which is what
lets the tray say `Not picked` instead of quietly paying a point to nobody.

Public API
~~~~~~~~~~
    setup_six_point_scotch(foursome, side1_ids, side2_ids, ...)
    pick_closest(foursome, hole, player_id=None, nobody=False) / clear_closest
    call_press(foursome, side)
    scotch_summary(foursome)        -> the leaderboard block
    scotch_hole_card(foursome, n)   -> the score-entry tray's card
    net_by_player(foursome)         -> settled money, for settlement
"""

from django.db import transaction

from core.models import HandicapMode
from games.models import ScotchClosest, ScotchGame, ScotchPress, ScotchTwist
from scoring.models import HoleScore
from services.fourball import _fourball_score_index

LOW_BALL, LOW_TOTAL, CLOSEST, BIRDIE = 2, 2, 1, 1
UMBY_POINTS = 12
CATEGORIES = (('low_ball', 'Low ball', LOW_BALL),
              ('low_total', 'Low total', LOW_TOTAL),
              ('closest', 'Closest to the pin', CLOSEST),
              ('birdie', 'Birdie', BIRDIE))


#: Twist level -> the multiplier on that hole's points.
TWIST_MULT = {0: 1, 1: 2, 2: 4}


class ScotchLocked(ValueError):
    """The sides cannot change once a score is in."""


class ScotchRefused(ValueError):
    """A press or pick that the game does not allow right now."""


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

@transaction.atomic
def setup_six_point_scotch(foursome, side1_ids, side2_ids, *,
                           handicap_mode=HandicapMode.STROKES_OFF,
                           net_percent=100, umby=True, stake=0,
                           press_mode='off', auto_press_at=6, twist=False):
    """Create (or update) the game. The sides are FIXED for 18, so they refuse
    to change once any real golfer has a score; everything else (handicap,
    stake, Umby, presses) stays editable."""
    s1 = list(dict.fromkeys(side1_ids))
    s2 = list(dict.fromkeys(side2_ids))
    if len(s1) != 2 or len(s2) != 2:
        raise ValueError('Each side must have exactly 2 golfers.')
    if set(s1) & set(s2):
        raise ValueError('A golfer cannot be on both sides.')
    roster = set(foursome.memberships.filter(player__is_phantom=False)
                 .values_list('player_id', flat=True))
    if len(roster) != 4:
        raise ValueError('Six Point Scotch needs exactly four golfers.')
    if not (set(s1) | set(s2)) <= roster:
        raise ValueError('Every golfer must be in this group.')

    if handicap_mode not in (HandicapMode.NET, HandicapMode.GROSS,
                             HandicapMode.STROKES_OFF):
        handicap_mode = HandicapMode.STROKES_OFF
    if press_mode not in ('off', 'hand', 'auto'):
        press_mode = 'off'
    net_percent = max(0, min(200, int(net_percent)))
    auto_press_at = max(1, min(36, int(auto_press_at or 6)))

    game = ScotchGame.objects.filter(foursome=foursome).first()
    if game is not None:
        changed = ({tuple(sorted(game.side1_ids)), tuple(sorted(game.side2_ids))}
                   != {tuple(sorted(s1)), tuple(sorted(s2))})
        if changed and HoleScore.objects.filter(
                foursome=foursome, gross_score__isnull=False,
                player__is_phantom=False).exists():
            raise ScotchLocked(
                'The sides are fixed for 18 holes once a score is in.')
    else:
        game = ScotchGame(foursome=foursome)

    from services.player_labels import card_order
    rank = card_order(foursome)
    game.side1_ids = sorted(s1, key=lambda p: rank.get(p, 99))
    game.side2_ids = sorted(s2, key=lambda p: rank.get(p, 99))
    game.handicap_mode = handicap_mode
    game.net_percent = net_percent
    game.umby = bool(umby)
    game.stake = stake or 0
    game.press_mode = press_mode
    game.auto_press_at = auto_press_at
    game.twist = bool(twist)
    game.save()
    return game


# ---------------------------------------------------------------------------
# Closest to the pin
# ---------------------------------------------------------------------------

@transaction.atomic
def pick_closest(foursome, hole: int, player_id=None, nobody=False):
    """Answer closest for a hole: a golfer, or Nobody. Tapping the current
    answer again is `clear_closest`'s job (the client sends a DELETE)."""
    game = _game(foursome)
    if not 1 <= int(hole) <= 18:
        raise ScotchRefused('No such hole.')
    if nobody:
        player_id = None
    elif player_id not in (game.side1_ids + game.side2_ids):
        raise ScotchRefused('That golfer is not in this match.')
    ScotchClosest.objects.update_or_create(
        game=game, hole_number=int(hole),
        defaults={'player_id': player_id, 'nobody': bool(nobody)})
    return game


@transaction.atomic
def clear_closest(foursome, hole: int):
    game = _game(foursome)
    ScotchClosest.objects.filter(game=game, hole_number=int(hole)).delete()
    return game


def _game(foursome) -> ScotchGame:
    game = ScotchGame.objects.filter(foursome=foursome).first()
    if game is None:
        raise ScotchRefused('No Six Point Scotch is set up for this group.')
    return game


# ---------------------------------------------------------------------------
# The hole
# ---------------------------------------------------------------------------

def _initials(player) -> str:
    """`PL` — the first letters of the first and last name."""
    parts = (player.name or '').split()
    if not parts:
        return (player.short_name or '?')[:2].upper()
    if len(parts) == 1:
        return parts[0][:2].upper()
    return (parts[0][0] + parts[-1][0]).upper()


def side_label(players) -> str:
    """`PL/LS` — both golfers' initials, so a side can never be read as one
    golfer and is never named by its colour."""
    return '/'.join(_initials(p) for p in players)


class _Ctx:
    """Everything the walk needs, read once."""

    def __init__(self, foursome, game):
        from services.hole_plan import play_order
        self.foursome = foursome
        self.game = game
        self.order = play_order(foursome.round, foursome) or list(range(1, 19))
        members = [m for m in foursome.memberships.select_related(
            'player', 'tee') if not m.player.is_phantom]
        self.members = {m.player_id: m for m in members}
        self.sides = {1: list(game.side1_ids), 2: list(game.side2_ids)}
        self.side_of = {p: n for n, ids in self.sides.items() for p in ids}
        self.index = _fourball_score_index(
            foursome, game.handicap_mode, game.net_percent)
        self.gross = {}
        for r in (HoleScore.objects
                  .filter(foursome=foursome, player_id__in=list(self.side_of))
                  .exclude(gross_score=None)
                  .values('player_id', 'hole_number', 'gross_score')):
            self.gross.setdefault(r['player_id'], {})[r['hole_number']] = \
                r['gross_score']
        self.closest = {c.hole_number: c for c in game.closest_picks.all()}
        self.hand_presses = list(game.presses.all())
        # A stored twist only counts while the game plays them.
        self.twists = ({t.hole_number: t.level for t in game.twists.all()}
                       if game.twist else {})

    def par(self, pid, hole):
        m = self.members.get(pid)
        if m is None or m.tee_id is None:
            return None
        return m.tee.hole(hole).get('par')

    def labels(self):
        by = {pid: m.player for pid, m in self.members.items()}
        return {n: side_label([by[p] for p in ids if p in by])
                for n, ids in self.sides.items()}


def _hole_result(ctx: _Ctx, hole: int) -> dict:
    """One hole: its status, the four categories and the points."""
    pids = ctx.side_of
    nets = {p: ctx.index.get(p, {}).get(hole) for p in pids}
    scored = all(v is not None for v in nets.values())
    ans = ctx.closest.get(hole)

    out = {'hole': hole, 'scored': scored, 'answered': ans is not None,
           'settled': scored and ans is not None, 'categories': [],
           's1': 0, 's2': 0, 'umby': False, 'diff': 0}
    cats = {}

    if scored:
        best = {n: min(nets[p] for p in ctx.sides[n]) for n in (1, 2)}
        total = {n: sum(nets[p] for p in ctx.sides[n]) for n in (1, 2)}
        cats['low_ball'] = ({'winner': 1 if best[1] < best[2] else 2,
                             'a': best[1], 'b': best[2]}
                            if best[1] != best[2] else
                            {'winner': None, 'a': best[1], 'b': best[2],
                             'why': f'tied, net {best[1]} each'})
        cats['low_total'] = ({'winner': 1 if total[1] < total[2] else 2,
                              'a': total[1], 'b': total[2]}
                             if total[1] != total[2] else
                             {'winner': None, 'a': total[1], 'b': total[2],
                              'why': f'tied, {total[1]} each'})
        # A natural birdie: gross under THAT golfer's own par.
        bird = {}
        for n in (1, 2):
            bird[n] = None
            for p in ctx.sides[n]:
                par = ctx.par(p, hole)
                g = ctx.gross.get(p, {}).get(hole)
                if par is not None and g is not None and g <= par - 1:
                    bird[n] = p
                    break
        if bird[1] and bird[2]:
            cats['birdie'] = {'winner': None, 'player': None,
                              'why': 'birdies on both sides'}
        elif bird[1] or bird[2]:
            n = 1 if bird[1] else 2
            cats['birdie'] = {'winner': n, 'player': bird[n],
                              'gross': ctx.gross[bird[n]][hole]}
        else:
            cats['birdie'] = {'winner': None, 'player': None,
                              'why': 'no birdie'}
    if ans is not None:
        if ans.nobody or ans.player_id is None:
            cats['closest'] = {'winner': None, 'player': None, 'nobody': True,
                               'why': 'nobody on in regulation'}
        else:
            # On in regulation is not enough: he must also make par or better
            # (gross, on his own tee). A missed par voids the point — it does
            # not pass to anybody else, and it does not carry.
            par = ctx.par(ans.player_id, hole)
            g = ctx.gross.get(ans.player_id, {}).get(hole)
            if par is not None and g is not None and g > par:
                cats['closest'] = {
                    'winner': None, 'player': ans.player_id,
                    'nobody': False, 'missed': True,
                    'why': f'{_first(ctx, ans.player_id)} missed par'}
            else:
                cats['closest'] = {'winner': ctx.side_of.get(ans.player_id),
                                   'player': ans.player_id, 'nobody': False}

    for key, label, pts in CATEGORIES:
        c = cats.get(key)
        out['categories'].append({'key': key, 'label': label, 'points': pts,
                                  **(c or {'pending': True})})

    if out['settled']:
        won = {1: 0, 2: 0}
        for key, _l, pts in CATEGORIES:
            w = cats[key]['winner']
            if w:
                won[w] += pts
        umby = None
        if ctx.game.umby:
            for n in (1, 2):
                if all(cats[k]['winner'] == n for k, _l, _p in CATEGORIES):
                    umby = n
        if umby:
            won = {1: UMBY_POINTS if umby == 1 else 0,
                   2: UMBY_POINTS if umby == 2 else 0}
        out.update(s1=won[1], s2=won[2], umby=bool(umby),
                   umby_side=umby, diff=won[1] - won[2])
    # Twist: whichever side wins the points wins them multiplied. Everything
    # downstream (the match, presses, money) reads these figures, so the
    # multiplier lives here and nowhere else.
    mult = TWIST_MULT.get(ctx.twists.get(hole, 0), 1)
    out['twist_level'] = ctx.twists.get(hole, 0)
    out['mult'] = mult
    if out['settled'] and mult > 1:
        out.update(s1=out['s1'] * mult, s2=out['s2'] * mult,
                   diff=out['diff'] * mult)
    return out


# ---------------------------------------------------------------------------
# The walk: the match and the presses
# ---------------------------------------------------------------------------

def _walk(ctx: _Ctx) -> dict:
    """Walk the holes in play order, settling each and carrying the match and
    every press. Auto presses are decided HERE, after each settled hole."""
    g = ctx.game
    holes = [_hole_result(ctx, h) for h in ctx.order]
    pos_of = {h: i for i, h in enumerate(ctx.order)}

    # presses: {id, side, start, auto}; a by-hand one is stored, an auto one is
    # derived below.
    presses = [{'side': p.side, 'start': p.start_hole, 'auto': False,
                'pk': p.pk} for p in ctx.hand_presses
               if p.start_hole in pos_of]

    def bet_diff(side, start_pos, upto_pos):
        """The running difference of a bet from `side`'s point of view over the
        settled holes from start_pos through upto_pos."""
        tot = 0
        for h in holes[start_pos:upto_pos + 1]:
            if h['settled']:
                tot += h['diff'] if side == 1 else -h['diff']
        return tot

    match = 0
    run = []
    live_through = -1
    for i, h in enumerate(holes):
        # Who tees off first: the side leading the match going into the hole.
        h['leader_before'] = 1 if match > 0 else 2 if match < 0 else None
        if not h['settled']:
            run.append(match)
            h['match'] = match
            continue
        live_through = i
        match += h['diff']
        h['match'] = match
        run.append(match)
        if g.press_mode == 'auto' and i + 1 < len(holes):
            for side in (1, 2):
                latest = [p for p in presses if p['side'] == side
                          and pos_of[p['start']] <= i + 1]
                if latest:
                    ref = max(latest, key=lambda p: pos_of[p['start']])
                    deficit = -bet_diff(side, pos_of[ref['start']], i)
                    started_after = pos_of[ref['start']] > i
                else:
                    deficit = -bet_diff(side, 0, i)
                    started_after = False
                nxt = ctx.order[i + 1]
                if (deficit >= g.auto_press_at and not started_after
                        and not any(p['side'] == side and p['start'] == nxt
                                    for p in presses)):
                    presses.append({'side': side, 'start': nxt,
                                    'auto': True, 'pk': None})

    out_presses = []
    for p in sorted(presses, key=lambda p: (pos_of[p['start']], p['side'])):
        sp = pos_of[p['start']]
        a = sum(h['s1'] for h in holes[sp:] if h['settled'])
        b = sum(h['s2'] for h in holes[sp:] if h['settled'])
        played = sum(1 for h in holes[sp:] if h['settled'])
        out_presses.append({
            'side': p['side'], 'from_hole': p['start'], 'auto': p['auto'],
            's1': a, 's2': b, 'diff': a - b, 'holes_played': played,
            'started': live_through >= sp,
        })
    return {'holes': holes, 'match': match, 'presses': out_presses,
            'live_through': live_through, 'pos_of': pos_of}


def _press_offer(ctx: _Ctx, walked: dict) -> dict:
    """Whether a side may press by hand right now, and from where."""
    g = ctx.game
    holes, pos_of = walked['holes'], walked['pos_of']
    thru = walked['live_through']
    if g.press_mode != 'hand' or thru < 0 or thru + 1 >= len(holes):
        return {}
    nxt_hole = ctx.order[thru + 1]
    out = {}
    for side in (1, 2):
        mine = [p for p in walked['presses'] if p['side'] == side]
        if any(p['from_hole'] == nxt_hole for p in mine):
            out[side] = {'called': True, 'from_hole': nxt_hole}
            continue
        if mine:
            ref = max(mine, key=lambda p: pos_of[p['from_hole']])
            diff = ref['diff'] if side == 1 else -ref['diff']
            # `diff` is s1 − s2; from side 2's view the sign flips.
            deficit = -diff
        else:
            deficit = -(walked['match'] if side == 1 else -walked['match'])
        if deficit > 0:
            out[side] = {'called': False, 'from_hole': nxt_hole,
                         'down': deficit}
    return out


@transaction.atomic
def call_press(foursome, side: int):
    """Press by hand: a new bet from the next hole to the last, by the side that
    is behind on the match (or on its latest press)."""
    game = _game(foursome)
    if game.press_mode != 'hand':
        raise ScotchRefused('Presses are not by hand in this match.')
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    offer = _press_offer(ctx, walked).get(int(side))
    if not offer:
        raise ScotchRefused('That side is not behind, so it cannot press.')
    if offer.get('called'):
        raise ScotchRefused('That press is already on.')
    ScotchPress.objects.create(game=game, side=int(side),
                               start_hole=offer['from_hole'])
    return game


def _twist_state(ctx: _Ctx, walked: dict, hole: int) -> dict:
    """What a hole may do about twisting right now."""
    g = ctx.game
    pos = walked['pos_of'].get(hole)
    if not g.twist or pos is None:
        return {'on': False}
    h = walked['holes'][pos]
    level = ctx.twists.get(hole, 0)
    leader = h.get('leader_before')
    trailing = None if leader is None else (2 if leader == 1 else 1)
    open_ = not h['scored']          # the scores being in closes the hole
    return {
        'on': True, 'level': level, 'mult': TWIST_MULT[level],
        'leader': leader, 'trailing': trailing, 'open': open_,
        'can_set': open_ and leader is not None,
    }


@transaction.atomic
def set_twist(foursome, hole: int, level: int):
    """Set a hole's twist: 0 = none, 1 = ×2 (the trailing side twisted),
    2 = ×4 (the leading side re-twisted). Chosen directly, like Wolf's call,
    and changeable until the hole's scores are in. Refused when nobody is
    trailing — a level match has no side that tees off first."""
    game = _game(foursome)
    if not game.twist:
        raise ScotchRefused('Twists are not on in this match.')
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    hole = int(hole)
    if hole not in walked['pos_of']:
        raise ScotchRefused('No such hole.')
    try:
        level = int(level)
    except (TypeError, ValueError):
        level = -1
    if level not in TWIST_MULT:
        raise ScotchRefused('A hole is not twisted, twisted or re-twisted.')
    st = _twist_state(ctx, walked, hole)
    if not st['open']:
        raise ScotchRefused('The scores are in, so the hole can no longer be '
                            'twisted.')
    if level > 0 and st['leader'] is None:
        raise ScotchRefused('The match is level, so nobody is trailing.')
    if level == 0:
        ScotchTwist.objects.filter(game=game, hole_number=hole).delete()
    else:
        ScotchTwist.objects.update_or_create(
            game=game, hole_number=hole, defaults={'level': level})
    return game


@transaction.atomic
def take_back_press(foursome, side: int):
    """Undo a by-hand press, until a hole has been played under it."""
    game = _game(foursome)
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    for p in game.presses.filter(side=int(side)).order_by('-start_hole'):
        started = next((q for q in walked['presses']
                        if q['side'] == p.side and q['from_hole'] == p.start_hole
                        and not q['auto']), None)
        if started and started['holes_played'] == 0:
            p.delete()
            return game
    raise ScotchRefused('There is no press to take back.')


# ---------------------------------------------------------------------------
# Money
# ---------------------------------------------------------------------------

def _money(ctx: _Ctx, walked: dict) -> dict:
    """{player_id: {'net', 'match', 'press'}} — points × stake, each golfer
    winning or losing it. Zero-sum by construction."""
    stake = float(ctx.game.stake or 0)
    match = walked['match']
    press = {1: 0, 2: 0}
    for p in walked['presses']:
        press[1] += p['diff']
        press[2] -= p['diff']
    out = {}
    for pid, side in ctx.side_of.items():
        m = match if side == 1 else -match
        out[pid] = {'match': m, 'press': press[side],
                    'net': round((m + press[side]) * stake, 2)}
    return out


def net_by_player(foursome) -> dict:
    game = ScotchGame.objects.filter(foursome=foursome).first()
    if game is None or not float(game.stake or 0):
        return {}
    ctx = _Ctx(foursome, game)
    return {pid: v['net'] for pid, v in _money(ctx, _walk(ctx)).items()}


# ---------------------------------------------------------------------------
# The leaderboard block
# ---------------------------------------------------------------------------

def _first(ctx, pid) -> str:
    m = ctx.members.get(pid)
    return (m.player.name or '').split()[0] if m else ''


def _reason(cat, ctx) -> str:
    """The line under a category, in words the tray draws."""
    if cat.get('pending'):
        return ''
    k = cat['key']
    if cat.get('winner') is None:
        return cat.get('why', 'cancelled')
    if k in ('low_ball', 'low_total'):
        a, b = ((cat['a'], cat['b']) if cat['winner'] == 1
                else (cat['b'], cat['a']))
        return f'net {a} v {b}' if k == 'low_ball' else f'{a} v {b} net'
    if k == 'closest':
        return _first(ctx, cat['player'])
    return f"{_first(ctx, cat['player'])}’s natural {cat['gross']}"


def scotch_summary(foursome) -> dict | None:
    game = ScotchGame.objects.filter(foursome=foursome).first()
    if game is None:
        return None
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    labels = ctx.labels()
    money = _money(ctx, walked)
    thru = sum(1 for h in walked['holes'] if h['settled'])
    pts = {1: sum(h['s1'] for h in walked['holes'] if h['settled']),
           2: sum(h['s2'] for h in walked['holes'] if h['settled'])}
    umbys = [h['hole'] for h in walked['holes'] if h['umby']]
    holes_out = []
    for h in walked['holes']:
        holes_out.append({
            'hole': h['hole'], 'settled': h['settled'],
            'scored': h['scored'], 'answered': h['answered'],
            's1': h['s1'] if h['settled'] else None,
            's2': h['s2'] if h['settled'] else None,
            'diff': h['diff'] if h['settled'] else None,
            'match': h['match'] if h['settled'] else None,
            'umby': h['umby'], 'mult': h.get('mult', 1),
        })
    names = {pid: m.player for pid, m in ctx.members.items()}
    leader = (1 if walked['match'] > 0 else 2 if walked['match'] < 0 else None)
    return {
        'status': foursome.round.status,
        'handicap_mode': game.handicap_mode,
        'net_percent': game.net_percent,
        'umby': game.umby, 'stake': float(game.stake or 0),
        'twist': game.twist,
        'press_mode': game.press_mode, 'auto_press_at': game.auto_press_at,
        'sides': [
            {'side': n, 'label': labels[n],
             'player_ids': ctx.sides[n],
             'names': [(names[p].name or '').split()[0] for p in ctx.sides[n]
                       if p in names]}
            for n in (1, 2)],
        'thru': thru,
        'match': walked['match'], 'leader': leader,
        'points': pts,
        'umbys': umbys,
        'holes': holes_out,
        'presses': [{**p, 'label': labels[p['side']]}
                    for p in walked['presses']],
        'press_offer': {str(k): v for k, v in
                        _press_offer(ctx, walked).items()},
        'players': [
            {'player_id': pid, 'name': names[pid].name,
             'short_name': names[pid].short_name,
             'side': ctx.side_of[pid], **money[pid]}
            for pid in (ctx.sides[1] + ctx.sides[2]) if pid in names],
        'settings': _settings(game),
    }


def _settings(game) -> list:
    from services.game_settings import handicap_chip
    chips = []
    hc = handicap_chip(game.handicap_mode, game.net_percent)
    if hc:
        chips.append(hc)
    chips.append('Umby on' if game.umby else 'Umby off')
    if float(game.stake or 0):
        s = float(game.stake)
        chips.append(f'${s:,.0f} a point' if s == int(s) else f'${s:,.2f} a point')
    if game.twist:
        chips.append('Twists')
    chips.append({'off': 'No presses', 'hand': 'Presses by hand',
                  'auto': f'Auto presses at {game.auto_press_at}'}[
                      game.press_mode])
    return chips


# ---------------------------------------------------------------------------
# The score-entry card — ONE hole
# ---------------------------------------------------------------------------

def _money_text(n) -> str:
    n = round(n, 2)
    t = f'{abs(n):,.0f}' if n == int(n) else f'{abs(n):,.2f}'
    return f'+${t}' if n > 0 else f'−${t}' if n < 0 else '$0'


def _signed_diff(label, diff) -> str:
    return 'all square' if not diff else f'{label} {"+" if diff > 0 else "−"}{abs(diff)}'


def scotch_hole_card(foursome, hole: int) -> dict:
    """Everything the Six Point Scotch tray draws for ONE hole.

    The categories, the Umby, the difference and the match are the engine's
    (:func:`_hole_result` / :func:`_walk`); this decides nothing. Reopening an
    earlier hole reports the match and the money AS OF it.
    """
    from scoring.handicap import make_strokes_fn
    from core.handicap_math import round_half_up

    game = ScotchGame.objects.filter(foursome=foursome).first()
    if game is None:
        return {}
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    labels = ctx.labels()
    order, pos_of = ctx.order, walked['pos_of']
    if hole not in pos_of:
        return {}
    pos = pos_of[hole]
    h = walked['holes'][pos]
    names = {pid: m.player for pid, m in ctx.members.items()}

    # Stroke allocation for the dots + keypad (the game's own mode).
    from services.live_activity_registry import full_round_strokes
    alloc = full_round_strokes(foursome, handicap_mode=game.handicap_mode,
                               net_percent=game.net_percent, holes=order)
    par_here = None
    players = []
    for pid in ctx.sides[1] + ctx.sides[2]:
        m = ctx.members.get(pid)
        if m is None:
            continue
        par = ctx.par(pid, hole) or 4
        par_here = par_here or par
        gross = ctx.gross.get(pid, {}).get(hole)
        strokes = (alloc.get(pid) or {}).get(hole, 0)
        players.append({
            'player_id': pid, 'name': m.player.name,
            'first': (m.player.name or '').split()[0],
            'short': (m.player.short_name or '').strip() or m.player.name,
            'side': ctx.side_of[pid], 'par': par, 'strokes': strokes,
            'gross': gross,
            'net': None if gross is None else gross - strokes,
            'course_handicap': m.course_handicap,
        })

    cats = []
    for c in h['categories']:
        winner = c.get('winner')
        cancelled = (not c.get('pending')) and winner is None
        tag = ('' if c.get('pending') else
               'cancelled' if cancelled else
               f"{labels[winner]} {c['points']}")
        cats.append({
            'key': c['key'], 'label': c['label'], 'points': c['points'],
            'winner': winner, 'cancelled': cancelled,
            'pending': bool(c.get('pending')),
            'reason': _reason({**c}, ctx) if not c.get('pending') else '',
            'tag': tag,
        })
    # `_reason` wants the key, which the category dict from `_hole_result`
    # already carries.

    ans = ctx.closest.get(hole)
    closest = {'answered': ans is not None,
               'player_id': ans.player_id if ans else None,
               'nobody': bool(ans and ans.nobody)}

    # The match and the presses AS OF this hole.
    match_asof = h.get('match', 0) if h['settled'] else (
        walked['holes'][pos - 1].get('match', 0) if pos else 0)
    press_asof = {1: 0, 2: 0}
    for p in walked['presses']:
        sp = pos_of[p['from_hole']]
        if sp > pos:
            continue
        end = pos if h['settled'] else pos - 1
        d = sum(x['diff'] for x in walked['holes'][sp:end + 1] if x['settled'])
        press_asof[1] += d
        press_asof[2] -= d
    stake = float(game.stake or 0)
    money = []
    for pid in ctx.sides[1] + ctx.sides[2]:
        if pid not in names:
            continue
        side = ctx.side_of[pid]
        m_ = match_asof if side == 1 else -match_asof
        total = (m_ + press_asof[side])
        money.append({'player_id': pid, 'name': names[pid].name,
                      'first': (names[pid].name or '').split()[0],
                      'side': side, 'points': total,
                      'net': round(total * stake, 2),
                      'text': _money_text(total * stake) if stake else ''})

    settled_count = sum(1 for x in walked['holes'][:pos + 1] if x['settled'])
    lead = 1 if match_asof > 0 else 2 if match_asof < 0 else None
    hole_line = None
    if h['settled']:
        hole_line = {
            's1': h['s1'], 's2': h['s2'], 'diff': h['diff'],
            'umby': h['umby'], 'umby_side': h.get('umby_side'),
            'mult': h.get('mult', 1),
            'text': (f"{labels[1]} {h['s1']} – {h['s2']} {labels[2]}"
                     + (f" · {labels[1 if h['diff'] > 0 else 2]} "
                        f"+{abs(h['diff'])}" if h['diff'] else ' · all square')
                     + (f" · ×{h['mult']}" if h.get('mult', 1) > 1 else '')),
            'umby_text': (f"UMBY · {labels[h['umby_side']]} TOOK ALL SIX "
                          f"{UMBY_POINTS}" if h['umby'] else ''),
        }

    # A press offer is only ever for the NEXT hole, once this one has settled
    # and nothing later has.
    offer = {}
    if h['settled'] and pos == walked['live_through']:
        for side, o in _press_offer(ctx, walked).items():
            down = o.get('down', 0)
            word = f'{down} down' if down else 'behind'
            offer[str(side)] = {
                'called': o['called'], 'from_hole': o['from_hole'],
                'down': down,
                'text': (f"Press on. Starts on hole {o['from_hole']}, "
                         f"{_stake_text(stake)} a point."
                         if o['called'] else
                         f"{labels[side]} is {word}. A press is a new bet on "
                         f"the points from hole {o['from_hole']} to the "
                         f"{_ord(order[-1])}, {_stake_text(stake)} a point."),
            }

    tw = _twist_state(ctx, walked, hole)
    if tw['on']:
        lead_l = labels.get(tw['leader']) if tw['leader'] else None
        trail_l = labels.get(tw['trailing']) if tw['trailing'] else None
        if tw['level'] == 2:
            tw['text'] = (f"Re-twisted ×4 — {trail_l} twisted, {lead_l} "
                          f"answered.")
        elif tw['level'] == 1:
            tw['text'] = (f"Twisted ×2 by {trail_l}. {lead_l} can re-twist "
                          f"to ×4 after {trail_l} hits.")
        elif tw['leader'] is None:
            tw['text'] = 'Match is level — nobody is trailing to twist.'
        else:
            tw['text'] = (f"{lead_l} tees off first. After seeing those "
                          f"shots, {trail_l} can twist the hole to ×2.")
        tw['leader_label'] = lead_l
        tw['trailing_label'] = trail_l
    final = hole == order[-1]
    return {
        'twist': tw,
        'hole': hole, 'par': par_here, 'label': 'Six Point Scotch',
        'handicap_mode': game.handicap_mode, 'net_percent': game.net_percent,
        'umby_on': game.umby, 'stake': stake, 'press_mode': game.press_mode,
        'final': final,
        'sides': [{'side': n, 'label': labels[n],
                   'names': [_first(ctx, p) for p in ctx.sides[n]],
                   'player_ids': ctx.sides[n]} for n in (1, 2)],
        'players': players,
        'categories': cats,
        'closest': closest,
        'closest_options': [{'player_id': p['player_id'], 'first': p['first'],
                             'side': p['side']} for p in players],
        'complete': h['scored'],
        'needs_closest': h['scored'] and not h['answered'],
        'settled': h['settled'],
        'hole_line': hole_line,
        'press': offer,
        'match': {'after': settled_count, 'value': match_asof, 'leader': lead,
                  'text': ('All square' if not match_asof else
                           f"{labels[lead]} +{abs(match_asof)}"),
                  'presses': [{'side': p['side'], 'from_hole': p['from_hole'],
                               'label': labels[p['side']], 'auto': p['auto']}
                              for p in walked['presses']
                              if pos_of[p['from_hole']] <= pos]},
        'money': money,
    }


def _stake_text(stake) -> str:
    if not stake:
        return 'for fun'
    return f'${stake:,.0f}' if stake == int(stake) else f'${stake:,.2f}'


def _ord(n: int) -> str:
    suffix = 'th' if 10 <= n % 100 <= 20 else {1: 'st', 2: 'nd', 3: 'rd'}.get(
        n % 10, 'th')
    return f'{n}{suffix}'
