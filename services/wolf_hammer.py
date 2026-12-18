"""
services/wolf_hammer.py
-----------------------
Wolf Hammer (No Laying Up). Design: ``~/Downloads/handoff-for-code 27/
wolf-hammer/HANDOFF.md`` (15 Dec 2026). Four golfers, one foursome.

**The Wolf.** A fixed order (``WolfHammerGame.order``) gives the Wolf on the
first fifteen holes in play order; from the 16th the golfer furthest down in
money is Wolf (recomputed before each of 16, 17 and 18) and also sets the dot
at x1, x2 or x3 of the stake. The Wolf tees first, the others in reverse
honors.

| Call             | Multiplier | Sides |
| Blind            |     x4     | 1 v 3 |
| Wolf drive       |     x3     | 1 v 3 |
| a partner        |     x1     | 2 v 2 |
| Lone             |     x2     | 1 v 3 |

**Dots.** Every item is a dot for a SIDE and partners share them. Each side's
score is its dots minus the other side's (zero-sum per hole). Money = signed
dots x the dot value x the hole's multiplier; against a lone Wolf the Wolf wins
or loses it from EACH of the three.

**The hammer.** Either side may throw; the other answers straight away:
Take (+2, they now hold it), Reject (+1, the throwers win every dot riding,
whoever wins the hole), Boomerang taken (+4, the thrower holds it) or
Boomerang rejected (+3, the boomerangers win). Taken hammer dots go to the
side that wins the Hole dot; a tied hole cancels them. Only the side holding
the hammer can throw it (the first throw is either side's).

**Junk.** Ticked at setup. Counted by Halved (Hole, Birdie/Eagle/Albatross,
Rambo, KY, O.J., Dottie Pepper, Menage), par-or-better items entered after the
scores, and items that give the OTHER side a dot. "Par or better" and the
birdies follow the Hole dot's basis (strokes off the low man, or gross).

**Nothing derivable is stored.** Setup, the call, the late dot, the hammer log
and the hand-ticked junk are; dots, money and the running tab are derived on
every read from the scores.

Public API
~~~~~~~~~~
    setup_wolf_hammer(foursome, ...)        -> game
    set_call(foursome, hole, call, partner_id=None)
    set_late_mult(foursome, hole, mult)
    hammer_answer(foursome, hole, answer, first_thrower=None)
    hammer_undo(foursome, hole)
    tick_junk(foursome, hole, player_id, kinds)
    wolf_hammer_summary(foursome)           -> the leaderboard block
    wolf_hammer_hole_card(foursome, hole)   -> the score-entry card
    net_by_player(foursome)                 -> settled money, for settlement
"""

from decimal import Decimal

from django.db import transaction

from core.models import HandicapMode, Player
from games.models import (WolfHammerGame, WolfHammerHole, WolfHammerJunk)
from scoring.models import HoleScore

# ---------------------------------------------------------------------------
# The junk list (Paul's table). (slug, name, kind, rule, default-on)
#   c = counted by Halved, p = par or better (checklist), n = gives the other
#   side a dot (checklist, any score).
# ---------------------------------------------------------------------------

JUNK = [
    ('hole', 'Hole', 'c',
     'Lowest score on the hole wins a dot. Strokes off or gross is set before '
     'the round. A tie is no dot.', True),
    ('birdie', 'Birdie', 'c',
     'A birdie is one dot, an eagle two, an albatross three.', True),
    ('rambo', 'Rambo', 'c',
     'The first dot of the day earns that side one more.', True),
    ('ky', 'KY', 'c',
     'A side with 7 or more dots on a hole, before counting KY, gets one '
     'more.', True),
    ('oj', 'O.J.', 'c',
     'A side that wins 10 or more dots on a hole gets one more, on top of '
     'KY.', True),
    ('dottie', 'Dottie Pepper', 'c',
     'Two golfers on the same side make birdie or better on the same hole.',
     True),
    ('menage', 'Ménage', 'c',
     'Three golfers on the same side make birdie or better on the same hole. '
     'Dottie Pepper is paid as well.', True),
    ('greenie', 'Greenie', 'p',
     'Closest to the pin in regulation on a par 3, and you make par or '
     'better.', True),
    ('sandy', 'Sandy', 'p', 'Par or better with a shot from a bunker.', True),
    ('poley', 'Poley', 'p',
     'Par or better, holing a putt from farther than the length of the '
     'flagstick.', True),
    ('bugler', 'Bugler', 'p',
     'An audible fart during a tee shot, and par or better.', False),
    ('creekie', 'Creekie', 'p',
     'Par or better after taking a penalty stroke from a hazard.', True),
    ('haas', 'Haas', 'p',
     'A visible splash in a water hazard, and par or better.', False),
    ('yo_adrian', 'Yo, Adrian', 'p',
     'Ball bounces off rocks (not the cart path), and par or better.', False),
    ('rattler', 'Rattler', 'p',
     'Ball hits the flagstick, not with the putter, and par or better.', True),
    ('offner', 'Offner', 'p',
     'Holed from off the green without the putter, for par or better.', True),
    ('hogan', 'Hogan', 'p',
     'Fairway and green in regulation, and par or better.', True),
    ('junkman', 'Junkman', 'p',
     'Missed the fairway and the green in regulation, and still par or '
     'better.', True),
    ('wasabi', 'Wasabi', 'p',
     'Approach finishes inside the flagstick’s length, and par or better.',
     True),
    ('double_wasabi', 'Double Wasabi', 'p',
     'Your tee shot on a par 4, or your second shot on a par 5, finishes '
     'inside the flagstick’s length, and par or better. Counts as a Wasabi '
     'too.',
     False),
    ('nascar', 'NASCAR', 'p',
     'Both feet in a bunker with the ball outside it, and par or better.',
     False),
    ('seve', 'Seve', 'p',
     'Ball in another hole’s fairway, in the short grass, and par or '
     'better.', True),
    ('star_wars', 'Star Wars', 'p',
     'A ball hit out of bounds, and still par or better.', False),
    ('taint', 'Taint', 'p',
     'Ball between two bunkers, reachable with a rake without moving your '
     'feet, and par or better.', False),
    ('moanback', 'Moanback', 'p',
     'Ball spins back past where it landed, and par or better.', False),
    ('adolf', 'Adolf', 'n',
     'Two shots from the same bunker. The other side gets a dot.', True),
    ('saddam', 'Saddam', 'n',
     'From one bunker into another. The other side gets a dot.', True),
    ('tc_chen', 'TC Chen', 'n',
     'A double hit. The other side gets a dot.', False),
    ('bin_laden', 'Bin Laden', 'n',
     'From a bunker into water or out of bounds. The other side gets a dot.',
     True),
]
JUNK_BY_SLUG = {j[0]: j for j in JUNK}
DEFAULT_JUNK = [j[0] for j in JUNK if j[4]]
ALWAYS_ON = 'hole'

#: The three items a golfer ticks, by kind.
TICKABLE = {j[0] for j in JUNK if j[2] in ('p', 'n')}

CALL_MULT = {'blind': 4, 'drive': 3, 'partner': 1, 'lone': 2}
CALL_LABEL = {'blind': 'Blind', 'drive': 'Wolf drive', 'partner': 'Partner',
              'lone': 'Lone'}

#: Hammer answers -> the dots one exchange adds.
ANSWER_DOTS = {'take': 2, 'reject': 1,
               'boomerang_take': 4, 'boomerang_reject': 3}

#: The last three holes of eighteen are the late holes.
LATE_FROM = 15

RAMBO, KY_AT, OJ_AT = 1, 7, 10


class WolfHammerLocked(ValueError):
    """The Wolf order cannot change once a score is in."""


class WolfHammerRefused(ValueError):
    """A call, throw or tick the game does not allow right now."""


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

@transaction.atomic
def setup_wolf_hammer(foursome, order, *, dot_value=1,
                      handicap_mode=HandicapMode.STROKES_OFF,
                      net_percent=100, junk=None):
    roster = [m.player_id for m in foursome.memberships.filter(
        player__is_phantom=False)]
    if len(roster) != 4:
        raise ValueError('Wolf Hammer needs exactly four golfers.')
    order = list(dict.fromkeys(order or []))
    if sorted(order) != sorted(roster):
        raise ValueError('The Wolf order must name each of the four golfers '
                         'once.')
    if handicap_mode not in (HandicapMode.STROKES_OFF, HandicapMode.GROSS):
        # There is deliberately no straight net: the Hole dot is a match
        # mechanism, played off the low man or gross.
        handicap_mode = HandicapMode.STROKES_OFF
    net_percent = max(0, min(200, int(net_percent)))
    junk = [s for s in (junk if junk is not None else DEFAULT_JUNK)
            if s in JUNK_BY_SLUG]
    if ALWAYS_ON not in junk:
        junk.insert(0, ALWAYS_ON)

    game = WolfHammerGame.objects.filter(foursome=foursome).first()
    if game is not None:
        if list(game.order) != order and HoleScore.objects.filter(
                foursome=foursome, gross_score__isnull=False,
                player__is_phantom=False).exists():
            raise WolfHammerLocked(
                'The Wolf order is fixed once a score is in.')
    else:
        game = WolfHammerGame(foursome=foursome)
    game.order = order
    game.dot_value = Decimal(str(dot_value or 0))
    game.handicap_mode = handicap_mode
    game.net_percent = net_percent
    game.junk = junk
    game.save()
    return game


def _game(foursome):
    try:
        return foursome.wolf_hammer_game
    except WolfHammerGame.DoesNotExist:
        raise WolfHammerRefused('Wolf Hammer is not set up for this group.')


def _hole_row(game, hole, create=True):
    if create:
        row, _ = WolfHammerHole.objects.get_or_create(
            game=game, hole_number=hole)
        return row
    return WolfHammerHole.objects.filter(game=game, hole_number=hole).first()


def _check_hole(foursome, hole):
    from services.hole_plan import play_order
    order = play_order(foursome.round, foursome) or list(range(1, 19))
    if hole not in order:
        raise WolfHammerRefused('That hole is not in play.')
    return order


# ---------------------------------------------------------------------------
# The call, the late dot, the hammer, the junk
# ---------------------------------------------------------------------------

@transaction.atomic
def set_call(foursome, hole, call, partner_id=None):
    game = _game(foursome)
    _check_hole(foursome, hole)
    if call not in ('', None, 'blind', 'drive', 'lone', 'partner'):
        raise WolfHammerRefused('Unknown call.')
    row = _hole_row(game, hole)
    row.call = call or ''
    row.partner = None
    if call == 'partner':
        wolf = _wolf_for(foursome, game, hole)
        roster = set(game.order)
        if partner_id not in roster or partner_id == wolf:
            raise WolfHammerRefused('Pick one of the other golfers.')
        row.partner = Player.objects.get(pk=partner_id)
    row.save()
    return row


@transaction.atomic
def set_late_mult(foursome, hole, mult):
    game = _game(foursome)
    order = _check_hole(foursome, hole)
    if not _is_late(order, hole):
        raise WolfHammerRefused('Only the 16th to the 18th set the dot.')
    if mult not in (1, 2, 3):
        raise WolfHammerRefused('The dot is x1, x2 or x3.')
    row = _hole_row(game, hole)
    row.late_mult = mult
    row.save(update_fields=['late_mult'])
    return row


def _state_of_hammer(log, first):
    """Walk the log: who threw, who holds it, what is riding, and whether it is
    over (a reject ends it, and names the winner)."""
    holder = None
    riding = 0
    over = False
    winner = None
    entries = []
    thrower = first
    for i, e in enumerate(log):
        by = thrower if i == 0 else holder
        ans = e['answer']
        dots = ANSWER_DOTS[ans]
        riding += dots
        other = 3 - by
        if ans == 'take':
            holder = other
        elif ans == 'boomerang_take':
            holder = by
        elif ans == 'reject':
            over, winner = True, by
        else:  # boomerang_reject
            over, winner = True, other
        entries.append({'n': i + 1, 'by': by, 'answer': ans, 'dots': dots,
                        'riding': riding})
    nxt = None
    if not over:
        nxt = first if not log else holder
    return {'entries': entries, 'holder': holder, 'riding': riding,
            'over': over, 'winner': winner, 'next_by': nxt}


@transaction.atomic
def hammer_answer(foursome, hole, answer, first_thrower=None):
    game = _game(foursome)
    _check_hole(foursome, hole)
    if answer not in ANSWER_DOTS:
        raise WolfHammerRefused('Unknown answer.')
    row = _hole_row(game, hole)
    if not row.call:
        raise WolfHammerRefused('Make the Wolf’s call first: the hammer is '
                                'thrown between the two sides.')
    log = list(row.hammer or [])
    if not log:
        if first_thrower in (1, 2):
            row.first_thrower = first_thrower
        if row.first_thrower not in (1, 2):
            raise WolfHammerRefused('Say which side threw first.')
    st = _state_of_hammer(log, row.first_thrower)
    if st['over']:
        raise WolfHammerRefused('The hammer was rejected; this hole is over.')
    log.append({'answer': answer})
    row.hammer = log
    row.save()
    return row


@transaction.atomic
def hammer_undo(foursome, hole):
    game = _game(foursome)
    row = _hole_row(game, hole, create=False)
    if row is None or not row.hammer:
        raise WolfHammerRefused('Nothing to undo.')
    row.hammer = list(row.hammer)[:-1]
    if not row.hammer:
        row.first_thrower = None
    row.save()
    return row


@transaction.atomic
def tick_junk(foursome, hole, player_id, kinds):
    """The WHOLE truth of the hand-ticked junk for one golfer on one hole."""
    game = _game(foursome)
    _check_hole(foursome, hole)
    roster = set(game.order)
    if player_id not in roster:
        raise WolfHammerRefused('That golfer is not in this game.')
    kinds = [k for k in dict.fromkeys(kinds or [])]
    for k in kinds:
        if k not in TICKABLE or k not in (game.junk or []):
            raise WolfHammerRefused(f'{k} is not in play.')
    WolfHammerJunk.objects.filter(
        game=game, hole_number=hole, player_id=player_id).exclude(
        kind__in=kinds).delete()
    for k in kinds:
        WolfHammerJunk.objects.get_or_create(
            game=game, hole_number=hole, player_id=player_id, kind=k)
    return kinds


# ---------------------------------------------------------------------------
# Context and the walk
# ---------------------------------------------------------------------------

def _is_late(order, hole):
    return len(order) == 18 and order.index(hole) >= LATE_FROM


class _Ctx:
    def __init__(self, foursome, game):
        from services.fourball import _fourball_score_index
        from services.hole_plan import play_order
        from services.live_activity_registry import full_round_strokes
        self.foursome = foursome
        self.game = game
        self.order = play_order(foursome.round, foursome) or list(range(1, 19))
        members = [m for m in foursome.memberships.select_related(
            'player', 'tee') if not m.player.is_phantom]
        self.members = {m.player_id: m for m in members}
        self.rota = [p for p in game.order if p in self.members]
        self.junk = set(game.junk or [])
        mode = game.handicap_mode
        self.index = _fourball_score_index(foursome, mode, game.net_percent)
        self.alloc = full_round_strokes(
            foursome, handicap_mode=mode, net_percent=game.net_percent)
        self.gross = {}
        for r in (HoleScore.objects.filter(foursome=foursome)
                  .exclude(gross_score=None)
                  .values('player_id', 'hole_number', 'gross_score')):
            self.gross.setdefault(r['player_id'], {})[r['hole_number']] = \
                r['gross_score']
        self.rows = {h.hole_number: h for h in game.holes.all()}
        self.ticks = {}
        for t in game.junk_ticks.all():
            self.ticks.setdefault((t.hole_number, t.player_id),
                                  set()).add(t.kind)

    def par(self, pid, hole):
        m = self.members.get(pid)
        if m is None or m.tee_id is None:
            return None
        return m.tee.hole(hole).get('par')

    def labels(self):
        from services.six_point_scotch import side_label
        by = {pid: m.player for pid, m in self.members.items()}
        return by, side_label


def _wolf_for(foursome, game, hole):
    """The Wolf on a hole, as the walk would pick him."""
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    for h in walked['holes']:
        if h['hole'] == hole:
            return h['wolf']
    return None


def _walk(ctx: _Ctx) -> dict:
    running = {p: 0.0 for p in ctx.rota}
    rambo_open = True
    holes = []
    for pos, hole in enumerate(ctx.order):
        late = len(ctx.order) == 18 and pos >= LATE_FROM
        if late and ctx.rota:
            # Furthest down in money; a tie keeps the rotation's order.
            wolf = min(ctx.rota,
                       key=lambda p: (running[p], ctx.rota.index(p)))
            down = running[wolf]
        else:
            wolf = ctx.rota[pos % len(ctx.rota)] if ctx.rota else None
            down = None
        h = _hole_result(ctx, hole, pos, wolf, late, down, rambo_open)
        if h['settled']:
            for p, amt in h['money'].items():
                running[p] += amt
        if h['scored'] and h['base_dots'] > 0:
            rambo_open = False
        h['running'] = dict(running)
        holes.append(h)
    return {'holes': holes, 'running': running}


def _sides(wolf, call, partner_id, rota):
    if not call or wolf is None:
        return None
    others = [p for p in rota if p != wolf]
    if call == 'partner':
        if partner_id not in others:
            return None
        return {1: [wolf, partner_id],
                2: [p for p in others if p != partner_id]}
    return {1: [wolf], 2: others}


def _hole_result(ctx, hole, pos, wolf, late, down, rambo_open) -> dict:
    row = ctx.rows.get(hole)
    call = row.call if row else ''
    partner_id = row.partner_id if row else None
    sides = _sides(wolf, call, partner_id, ctx.rota)
    late_mult = (row.late_mult if row else 1) if late else 1
    call_mult = CALL_MULT.get(call, 1)
    mult = call_mult * late_mult

    nets = {p: ctx.index.get(p, {}).get(hole) for p in ctx.rota}
    scored = bool(ctx.rota) and all(v is not None for v in nets.values())
    out = {'hole': hole, 'pos': pos, 'late': late, 'wolf': wolf,
           'down': down, 'call': call, 'partner': partner_id,
           'sides': sides, 'call_mult': call_mult, 'late_mult': late_mult,
           'mult': mult, 'scored': scored,
           'settled': bool(scored and sides), 'items': {1: [], 2: []},
           'd1': 0, 'd2': 0, 'signed': 0, 'money': {}, 'cells': {},
           'base_dots': 0, 'blocked': [], 'hammer': None,
           'rambo_taken': False}

    hammer = _state_of_hammer(list(row.hammer or []) if row else [],
                              row.first_thrower if row else None)
    out['hammer'] = hammer
    if not scored or not sides:
        return out

    side_of = {p: n for n, ids in sides.items() for p in ids}
    items = {1: [], 2: []}

    def add(side, slug, label, dots, who=None):
        items[side].append({'kind': slug, 'label': label, 'dots': dots,
                            'who': who})

    # The Hole dot — best of each side; a tie is no dot.
    best = {n: min(nets[p] for p in ids) for n, ids in sides.items()}
    hole_winner = (1 if best[1] < best[2] else 2) if best[1] != best[2] else None
    if hole_winner:
        win = min(sides[hole_winner], key=lambda p: nets[p])
        add(hole_winner, 'hole', 'Hole', 1, win)
    out['hole_winner'] = hole_winner

    # Birdie / eagle / albatross, and the same-side pairs they make.
    under = {}
    for p in ctx.rota:
        par = ctx.par(p, hole)
        under[p] = (par - nets[p]) if par is not None else 0
    if 'birdie' in ctx.junk:
        for p in ctx.rota:
            d = under[p]
            if d >= 1:
                label = {1: 'Birdie', 2: 'Eagle'}.get(d, 'Albatross')
                add(side_of[p], 'birdie', label, min(d, 3), p)
    for n, ids in sides.items():
        cnt = sum(1 for p in ids if under[p] >= 1)
        if 'dottie' in ctx.junk and cnt >= 2:
            add(n, 'dottie', 'Dottie Pepper', 1)
        if 'menage' in ctx.junk and cnt >= 3:
            add(n, 'menage', 'Ménage', 1)

    # Hand-ticked junk.
    for p in ctx.rota:
        kinds = set(ctx.ticks.get((hole, p), ()))
        # A Double Wasabi is a Wasabi too (Paul, 18 Dec 2026). Derived here,
        # not stored, so unticking the Double takes the Wasabi with it, and
        # ticking both still pays one Wasabi.
        if 'double_wasabi' in kinds:
            kinds.add('wasabi')
        for kind in sorted(kinds):
            if kind not in ctx.junk or kind not in JUNK_BY_SLUG:
                continue
            _s, name, k, _r, _d = JUNK_BY_SLUG[kind]
            if k == 'p':
                par = ctx.par(p, hole)
                ok = under[p] >= 0
                if kind == 'greenie' and par != 3:
                    ok = False
                if ok:
                    add(side_of[p], kind, name, 1, p)
                else:
                    out['blocked'].append({'player_id': p, 'kind': kind})
            else:  # gives the other side a dot
                add(3 - side_of[p], kind, name, 1, p)

    # The hammer. A reject names its winner whatever the hole did; otherwise
    # what is riding goes to the Hole dot's winner, and a tie cancels it.
    riding = hammer['riding']
    out['hammer_cancelled'] = False
    if riding:
        if hammer['over']:
            add(hammer['winner'], 'hammer', 'Hammer', riding)
        elif hole_winner:
            add(hole_winner, 'hammer', 'Hammer', riding)
        else:
            out['hammer_cancelled'] = True

    d = {n: sum(i['dots'] for i in items[n]) for n in (1, 2)}
    out['base_dots'] = d[1] + d[2]

    # Rambo: the first dot of the day. Whoever is ahead on that hole takes it.
    if rambo_open and 'rambo' in ctx.junk and d[1] != d[2]:
        n = 1 if d[1] > d[2] else 2
        add(n, 'rambo', 'Rambo', RAMBO)
        d[n] += RAMBO
        out['rambo_taken'] = True

    # KY and O.J.: thresholds on the dots BEFORE either, so KY never counts
    # toward its own 7 and a side on 10 earns both.
    pre = dict(d)
    for n in (1, 2):
        if 'ky' in ctx.junk and pre[n] >= KY_AT:
            add(n, 'ky', 'KY', 1)
            d[n] += 1
        if 'oj' in ctx.junk and pre[n] >= OJ_AT:
            add(n, 'oj', 'O.J.', 1)
            d[n] += 1

    out['items'] = items
    out['d1'], out['d2'] = d[1], d[2]
    out['signed'] = d[1] - d[2]

    # Money. A dot's value is the stake x the Wolf's late dot; the call
    # multiplies it. A lone Wolf wins or loses the figure from EACH of three.
    val = float(ctx.game.dot_value) * mult
    signed = out['signed']
    money, cells = {}, {}
    for n, ids in sides.items():
        side_signed = signed if n == 1 else -signed
        for p in ids:
            if len(sides[1]) == 1 and n == 1:
                money[p] = side_signed * val * 3
                cells[p] = side_signed * mult * 3
            else:
                money[p] = side_signed * val
                cells[p] = side_signed * mult
    out['money'] = {p: round(v, 2) for p, v in money.items()}
    out['cells'] = cells
    return out


# ---------------------------------------------------------------------------
# Money for settlement, and shared bits
# ---------------------------------------------------------------------------

def net_by_player(foursome) -> dict:
    game = WolfHammerGame.objects.filter(foursome=foursome).first()
    if game is None:
        return {}
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    return {p: round(v, 2) for p, v in walked['running'].items()}


def _money(n) -> str:
    n = round(n, 2)
    t = f'{abs(n):,.0f}' if n == int(n) else f'{abs(n):,.2f}'
    return f'+${t}' if n > 0 else f'−${t}' if n < 0 else '$0'


def _dollar(n) -> str:
    n = round(n, 2)
    return f'${n:,.0f}' if n == int(n) else f'${n:,.2f}'


def _dots(n) -> str:
    return f'{n} dot' + ('' if abs(n) == 1 else 's')


def _names(ctx):
    from services.player_labels import first_names
    by = {pid: m.player for pid, m in ctx.members.items()}
    return by, first_names(by)


def _side_labels(ctx, sides, by):
    from services.six_point_scotch import side_label
    if not sides:
        return {1: '', 2: ''}
    return {n: side_label([by[p] for p in ids]) for n, ids in sides.items()}


def _hammer_view(h, labels):
    """The hammer card: the log in words, who holds it, and the next
    question with its four buttons."""
    st = h['hammer']
    lines = []
    for e in st['entries']:
        by, other = labels[e['by']], labels[3 - e['by']]
        text = {
            'take': f"{by} threw · {other} took",
            'reject': f"{by} threw · {other} rejected",
            'boomerang_take':
                f"{by} threw · {other} boomeranged · {by} took it back",
            'boomerang_reject':
                f"{by} threw · {other} boomeranged · {by} rejected it",
        }[e['answer']]
        lines.append({'n': e['n'], 'text': f"{e['n']} {text} +{e['dots']}",
                      'dots': e['dots'], 'by': e['by'],
                      'answer': e['answer']})
    nxt = st['next_by']
    needs_first = (not st['entries'] and nxt is None)
    buttons, question = [], ''
    if nxt:
        other = 3 - nxt
        if st['entries']:
            question = (f"{labels[nxt]} hold the hammer. When they throw it, "
                        f"how did {labels[other]} answer?")
        else:
            question = f"{labels[nxt]} throw. How did {labels[other]} answer?"
        buttons = [
            {'answer': 'take', 'label': f"{labels[other]} take", 'dots': 2},
            {'answer': 'reject', 'label': f"{labels[other]} reject",
             'dots': 1},
            {'answer': 'boomerang_take',
             'label': f"Boomerang, {labels[nxt]} take", 'dots': 4},
            {'answer': 'boomerang_reject',
             'label': f"Boomerang, {labels[nxt]} reject", 'dots': 3},
        ]
    return {'riding': st['riding'], 'holder': st['holder'],
            'holder_label': labels.get(st['holder'], ''),
            'over': st['over'], 'winner': st['winner'],
            'winner_label': labels.get(st['winner'], ''),
            'next_by': nxt, 'needs_first': needs_first,
            'question': question, 'buttons': buttons, 'log': lines,
            'cancelled': bool(h.get('hammer_cancelled')),
            'first_options': [{'side': n, 'label': labels[n]}
                              for n in (1, 2)]}


# ---------------------------------------------------------------------------
# The leaderboard block
# ---------------------------------------------------------------------------

def wolf_hammer_summary(foursome) -> dict | None:
    game = WolfHammerGame.objects.filter(foursome=foursome).first()
    if game is None:
        return None
    ctx = _Ctx(foursome, game)
    walked = _walk(ctx)
    by, first = _names(ctx)
    from services.six_point_scotch import _initials
    thru = sum(1 for h in walked['holes'] if h['settled'])
    tot_dots = {p: 0 for p in ctx.rota}
    holes_out = []
    for h in walked['holes']:
        for p, c in h['cells'].items():
            tot_dots[p] += c
        holes_out.append({
            'hole': h['hole'], 'settled': h['settled'], 'late': h['late'],
            'wolf_id': h['wolf'],
            'wolf_short': _initials(by[h['wolf']]) if h['wolf'] else '',
            'call': h['call'], 'mult': h['mult'],
            'hammer': bool(h['hammer']['entries']),
            'cells': {str(p): c for p, c in h['cells'].items()},
            'money': {str(p): m for p, m in h['money'].items()},
        })
    players = []
    for p in ctx.rota:
        m = ctx.members[p]
        players.append({
            'player_id': p, 'name': m.player.name, 'first': first[p],
            'short': _initials(m.player),
            'dots': tot_dots[p],
            'net': round(walked['running'][p], 2),
        })
    players.sort(key=lambda r: (-r['net'], ctx.rota.index(r['player_id'])))
    from services.game_settings import handicap_chip
    chips = [c for c in (
        handicap_chip(game.handicap_mode, game.net_percent),
        f"${float(game.dot_value):g} a dot",
        f"{len(game.junk or [])} junk in play") if c]
    return {
        'status': foursome.round.status,
        'handicap_mode': game.handicap_mode, 'net_percent': game.net_percent,
        'dot_value': float(game.dot_value), 'junk': list(game.junk or []),
        'order': list(game.order), 'thru': thru,
        'players': players, 'holes': holes_out, 'settings': chips,
    }


# ---------------------------------------------------------------------------
# The score-entry card
# ---------------------------------------------------------------------------

def wolf_hammer_hole_card(foursome, hole: int) -> dict:
    game = WolfHammerGame.objects.filter(foursome=foursome).first()
    if game is None:
        return {}
    ctx = _Ctx(foursome, game)
    if hole not in ctx.order:
        return {}
    walked = _walk(ctx)
    h = walked['holes'][ctx.order.index(hole)]
    by, first = _names(ctx)
    from services.six_point_scotch import _initials
    from services.wolf import _tee_order
    labels = _side_labels(ctx, h['sides'], by)
    wolf = h['wolf']
    phcp = {p: (ctx.members[p].playing_handicap or 0) for p in ctx.rota}
    tee = _tee_order(hole, wolf, ctx.rota, ctx.index, phcp, ctx.rota,
                     ctx.order) if wolf else []
    par_here = None
    for p in ctx.rota:
        par_here = ctx.par(p, hole)
        if par_here:
            break

    dot_val = float(game.dot_value) * h['late_mult']
    prices = {c: round(m * dot_val, 2) for c, m in CALL_MULT.items()}

    players = []
    for p in ctx.rota:
        m = ctx.members[p]
        strokes = (ctx.alloc.get(p) or {}).get(hole, 0)
        gross = ctx.gross.get(p, {}).get(hole)
        net = ctx.index.get(p, {}).get(hole)
        par = ctx.par(p, hole)
        side = None
        if h['sides']:
            side = 1 if p in h['sides'][1] else 2
        players.append({
            'player_id': p, 'first': first[p], 'short': _initials(m.player),
            'side': side, 'par': par, 'strokes': strokes, 'gross': gross,
            'net': net,
            'par_or_better': (net is not None and par is not None
                              and net <= par),
            'is_wolf': p == wolf,
        })

    # The checklist: for each golfer the items he can be ticked for.
    catalogue = [{'slug': s, 'label': n, 'kind': k, 'rule': r}
                 for s, n, k, r, _d in JUNK if s in ctx.junk]
    checklist = []
    blocked = {(b['player_id'], b['kind']) for b in h['blocked']}
    for pl in players:
        pid = pl['player_id']
        ticked = sorted(ctx.ticks.get((hole, pid), ()))
        avail = []
        for s, n, k, r, _d in JUNK:
            if s not in ctx.junk or k == 'c':
                continue
            if k == 'p':
                if pl['net'] is not None and not pl['par_or_better']:
                    continue
                if s == 'greenie' and par_here != 3:
                    continue
            avail.append({'slug': s, 'label': n, 'kind': k, 'rule': r,
                          'ticked': s in ticked,
                          'blocked': (pid, s) in blocked})
        checklist.append({'player_id': pid, 'ticked': ticked,
                          'items': avail})

    counted = []
    for n in (1, 2):
        for it in h['items'][n]:
            counted.append({**it, 'side': n,
                            'label_side': labels.get(n, '')})

    signed = h['signed']
    result_text = ''
    money_rows = []
    if h['settled']:
        lone = len(h['sides'][1]) == 1
        result_text = (f"{_signed(signed)} / {_signed(-signed)} · "
                       f"×{h['mult']} · {_dollar(float(game.dot_value) * h['late_mult'])} a dot"
                       + (' · from each of three' if lone else ''))
        for p in ctx.rota:
            money_rows.append({'player_id': p, 'first': first[p],
                               'amount': h['money'].get(p, 0.0),
                               'running': round(h['running'][p], 2)})

    late = None
    if h['late']:
        d = h['down']
        late = {
            'wolf_id': wolf, 'wolf_first': first.get(wolf, ''),
            'down': round(d or 0, 2),
            'line': (f"{first.get(wolf, '')} is Wolf · furthest down "
                     f"({_money(d or 0)})"),
            'late_mult': h['late_mult'],
            'options': [{'mult': m, 'value': round(float(game.dot_value) * m, 2)}
                        for m in (1, 2, 3)],
        }

    sides_view = None
    if h['sides']:
        sides_view = {str(n): {'label': labels[n], 'ids': ids}
                      for n, ids in h['sides'].items()}

    if not wolf:
        call_text = ''
    elif not h['call']:
        call_text = (f"{first[wolf]} is Wolf · tees first · then "
                     + ', '.join(first[p] for p in tee if p != wolf))
    else:
        if h['call'] == 'partner':
            call_text = (f"{first[wolf]} took {first.get(h['partner'], '')} · "
                         f"two on two · ×{h['mult']}")
        else:
            call_text = (f"{first[wolf]} went {CALL_LABEL[h['call']].lower()}"
                         f" · one against three · ×{h['mult']}")

    hv = _hammer_view(h, labels if h['sides'] else {1: 'Wolf’s side',
                                                    2: 'The others'})
    return {
        'hole': hole, 'par': par_here, 'label': 'Wolf Hammer',
        'handicap_mode': game.handicap_mode, 'net_percent': game.net_percent,
        'dot_value': float(game.dot_value),
        'effective_dot': dot_val,
        'junk': sorted(ctx.junk), 'catalogue': catalogue,
        'wolf': {'id': wolf, 'first': first.get(wolf, ''),
                 'short': _initials(by[wolf]) if wolf else ''},
        'tee_order': [{'player_id': p, 'first': first[p]} for p in tee],
        'call': {'value': h['call'], 'partner_id': h['partner'],
                 'mult': h['call_mult'], 'late_mult': h['late_mult'],
                 'total_mult': h['mult'], 'text': call_text,
                 'prices': prices, 'is_set': bool(h['call'])},
        'late': late, 'sides': sides_view,
        'players': players, 'hammer': hv,
        'checklist': checklist, 'counted': counted,
        'dots': {'1': h['d1'], '2': h['d2']}, 'signed': signed,
        'hole_winner': h.get('hole_winner'),
        'result': {'text': result_text, 'money': money_rows},
        # The tab as it stands through this hole (before it, until it settles),
        # best first — what the leaderboard line on score entry says.
        'tab': [{'player_id': p, 'first': first[p],
                 'running': round(h['running'][p], 2)}
                for p in sorted(ctx.rota, key=lambda q: (
                    -h['running'][q], ctx.rota.index(q)))],
        'scored': h['scored'], 'settled': h['settled'],
        'needs_call': h['scored'] and not h['call'],
        'rambo': h['rambo_taken'],
    }


def _signed(n) -> str:
    return f'+{n}' if n > 0 else f'−{abs(n)}' if n < 0 else '0'
