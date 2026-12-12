"""
services/poker_golf.py
----------------------
Poker Golf — Spots where each spot deals a PLAYING CARD instead of paying a
stake.  The best poker hand at the end takes the pot.  Design:
``handoff-poker-golf`` (8 Dec 2026).  A side game for ONE foursome, never
beside Spots.

**Nothing dealt is stored.**  One 52-card deck is shuffled once from a stored
seed; every card-dealing event, in hole order, then the card order of the
golfers, then each golfer's events in the order of ``EVENTS``, takes the next
card.  The deal is re-derived on every read from the scores, ticks and greenie
picks, so a correction changes the hands quietly — the same reason Survivor's
legs and Spots' greenie worth are derived.

Events
  deal cards   birdie 1 · eagle (or better) 2 · greenie 1 · sandy 1 · one-putt 1
               · chip-in (holed from off the green, a "0 putt") 2
  penalties    ball in pocket (from the score) · 3-putt (ticked)

Each spot counts on its own: a one-putt birdie deals 2.  An eagle is 2, not
2 + 1.  Birdie, eagle and sandy are all measured on ONE basis the group picks at
setup — Gross, or Net with strokes off — and a sandy (par or better after
the bunker) deals only once the score is in and makes par on that basis.

Hands: the best five of what a golfer holds.  Fewer than five compare as they
are, in normal poker order with kickers counted, and a longer hand wins only
when every card so far is equal (AA2 beats AA; AA beats a pair of 4s in 6).
Straights and flushes need five.

Money: an ante per golfer into one pot; penalties add to the same pot at
their own price.  The best hand takes it and equal hands split it.  A golfer
with no cards cannot win while anyone holds one; if nobody holds a card the
ante and penalties are handed back.

Deck empty: the game settles the moment the 52nd card goes out, on the hands
as they stand.  Spots after that — on the same hole or later — deal nothing,
and penalties stop too.  If the deck lasts it settles after the 18th.
"""

import random
from itertools import combinations

from django.db import transaction

from core.models import MatchStatus, RoundStatus
from games.models import PokerGolfGame, PokerGolfGreenie, PokerGolfTick
from services.settle_up import split_cents
from services.spot_types import (active_roster_by_hole, greenie_plan,
                                 par_si_by_hole, derived_from_scores)

RANKS = '23456789TJQKA'
SUITS = ('s', 'h', 'd', 'c')
SYMBOL = {'s': '♠', 'h': '♥', 'd': '♦', 'c': '♣'}
RANK_NAME = {14: 'Ace', 13: 'King', 12: 'Queen', 11: 'Jack', 10: 'Ten',
             9: 'Nine', 8: 'Eight', 7: 'Seven', 6: 'Six', 5: 'Five',
             4: 'Four', 3: 'Three', 2: 'Two'}

#: The order a golfer's events take cards in on one hole — the design's order.
DEAL_EVENTS = ('birdie', 'eagle', 'greenie', 'sandy', 'oneputt', 'chipin')
PENALTY_EVENTS = ('pocket', 'threeputt')
EVENTS = DEAL_EVENTS + PENALTY_EVENTS

CARDS_FOR = {'birdie': 1, 'eagle': 2, 'greenie': 1, 'sandy': 1, 'oneputt': 1,
             'chipin': 2}
LABEL = {'birdie': 'Birdie', 'eagle': 'Eagle or better', 'greenie': 'Greenie',
         'sandy': 'Sandy', 'oneputt': 'One-putt', 'chipin': 'Chip-in',
         'threeputt': '3-putt',
         'pocket': 'Ball in pocket'}
#: What a golfer ticks by hand on a hole (the rest come off the score or the
#: greenie pick).
TICK_EVENTS = ('sandy', 'oneputt', 'chipin', 'threeputt')

DECK_SIZE = 52


def default_types() -> list:
    # Penalties are optional and OFF by default (Paul, 9 Dec 2026).
    return list(DEAL_EVENTS)


def normalise_types(types) -> list:
    wanted = {str(t) for t in (types or [])}
    return [e for e in EVENTS if e in wanted]


# ---------------------------------------------------------------------------
# Cards
# ---------------------------------------------------------------------------

def deck(seed: int) -> list:
    """The shuffled deck for `seed`: a list of (rank 2..14, suit) tuples.

    `random.Random(seed)` is stable across runs and platforms for one Python
    version, and the seed is stored, so the same round always deals the same.
    """
    cards = [(r, s) for r in range(2, 15) for s in SUITS]
    random.Random(int(seed)).shuffle(cards)
    return cards


def card_json(c) -> dict:
    r, s = c
    face = '10' if r == 10 else RANKS[r - 2]
    return {'rank': r, 'suit': s, 'label': face + SYMBOL[s]}


def _plural(r: int) -> str:
    return 'Sixes' if r == 6 else RANK_NAME[r] + 's'


def _score(cards) -> list:
    """Rank key for up to five cards: compared lexicographically, with the
    longer hand winning only when every card so far is equal."""
    counts = {}
    for r, _ in cards:
        counts[r] = counts.get(r, 0) + 1
    groups = sorted(counts, key=lambda r: (-counts[r], -r))
    order = [g for g in groups for _ in range(counts[g])]
    n = len(cards)
    flush = straight = False
    top = 0
    if n == 5:
        flush = len({s for _, s in cards}) == 1
        uniq = sorted(groups, reverse=True)
        if len(uniq) == 5:
            if uniq[0] - uniq[4] == 4:
                straight, top = True, uniq[0]
            elif uniq == [14, 5, 4, 3, 2]:
                straight, top = True, 5
    c0 = counts[groups[0]]
    c1 = counts[groups[1]] if len(groups) > 1 else 0
    if straight and flush:
        cat = 8
    elif c0 == 4:
        cat = 7
    elif c0 == 3 and c1 == 2:
        cat = 6
    elif flush:
        cat = 5
    elif straight:
        cat = 4
    elif c0 == 3:
        cat = 3
    elif c0 == 2 and c1 == 2:
        cat = 2
    elif c0 == 2:
        cat = 1
    else:
        cat = 0
    return [cat, top] if straight else [cat] + order


def _name(sc: list) -> str:
    cat = sc[0]
    if cat == 8:
        return ('Royal flush' if sc[1] == 14
                else f'Straight flush, {RANK_NAME[sc[1]]} high')
    if cat == 7:
        return f'Four {_plural(sc[1])}'
    if cat == 6:
        return f'Full house, {_plural(sc[1])} over {_plural(sc[4])}'
    if cat == 5:
        return f'Flush, {RANK_NAME[sc[1]]} high'
    if cat == 4:
        return f'Straight, {RANK_NAME[sc[1]]} high'
    if cat == 3:
        return f'Three {_plural(sc[1])}'
    if cat == 2:
        return f'Two pair, {_plural(sc[1])} and {_plural(sc[3])}'
    if cat == 1:
        return f'Pair of {_plural(sc[1])}'
    return f'{RANK_NAME[sc[1]]} high'


def best_hand(cards) -> dict:
    """{'score', 'five', 'name'} — the best five of `cards` (fewer if fewer)."""
    cards = list(cards)
    if not cards:
        return {'score': [-1], 'five': [], 'name': 'No cards'}
    if len(cards) <= 5:
        sc = _score(cards)
        return {'score': sc, 'five': cards, 'name': _name(sc)}
    best_sc, best_five = None, None
    for five in combinations(cards, 5):
        sc = _score(five)
        if best_sc is None or sc > best_sc:    # list compare: longer wins ties
            best_sc, best_five = sc, list(five)
    return {'score': best_sc, 'five': best_five, 'name': _name(best_sc)}


# ---------------------------------------------------------------------------
# Setup and capture
# ---------------------------------------------------------------------------

class PokerGolfExcluded(ValueError):
    """Poker Golf cannot be played beside Spots."""


@transaction.atomic
def setup_poker_golf(foursome, ante=10, penalty=2, types=None,
                     birdie_basis='gross', net_percent=100) -> PokerGolfGame:
    """Create (or update) the game.  The seed survives an update, so editing
    the ante mid-round does not redeal the hands."""
    if 'spots' in (foursome.round.active_games or []):
        raise PokerGolfExcluded(
            'Poker Golf cannot be played with Spots — turn Spots off first.')
    picked = default_types() if types is None else normalise_types(types)
    if not [t for t in picked if t in DEAL_EVENTS]:
        raise ValueError('Pick at least one event that deals a card.')
    if birdie_basis not in ('gross', 'net_so'):
        birdie_basis = 'gross'
    defaults = dict(
        ante=ante, penalty=penalty, types=picked, birdie_basis=birdie_basis,
        net_percent=max(50, min(130, int(net_percent or 100))))
    game, created = PokerGolfGame.objects.get_or_create(
        foursome=foursome,
        defaults=dict(defaults, seed=random.SystemRandom().randrange(1, 2**31)))
    if not created:
        for k, v in defaults.items():
            setattr(game, k, v)
        game.save()
    return game


def _game_or_default(foursome) -> PokerGolfGame:
    try:
        return foursome.poker_golf_game
    except PokerGolfGame.DoesNotExist:
        return setup_poker_golf(foursome)


def _real_ids(foursome) -> set:
    return {m.player_id for m in
            foursome.memberships.filter(player__is_phantom=False)}


@transaction.atomic
def tally_ticks(foursome, hole_number: int, entries: list) -> PokerGolfGame:
    """Set which hand-ticked events each named golfer has on one hole.

    ``[{'player_id': 3, 'kinds': ['sandy', 'threeputt']}, ...]`` — the list is
    the WHOLE truth for that golfer on that hole, so the sheet's Done is a
    plain save.  Only ticked kinds are accepted: birdie, eagle and ball in
    pocket come off the score and the greenie is a pick.
    """
    game = _game_or_default(foursome)
    real = _real_ids(foursome)
    allowed = set(TICK_EVENTS) & set(game.types or [])
    blocked = tick_blocked(foursome, game)
    for e in entries:
        pid = e.get('player_id')
        if pid not in real:
            continue
        picked = {str(k) for k in (e.get('kinds') or [])} & allowed
        if {'oneputt', 'chipin'} <= picked:
            raise ValueError(
                'A chip-in is holed from off the green with no putts, so it '
                'cannot sit beside a one-putt. Tick one or the other.')
        for k in sorted(picked):
            if (pid, hole_number, k) in blocked:
                raise ValueError(blocked[(pid, hole_number, k)])
        qs = PokerGolfTick.objects.filter(
            game=game, player_id=pid, hole_number=hole_number)
        qs.filter(kind__in=allowed).exclude(kind__in=picked).delete()
        for k in picked:
            PokerGolfTick.objects.get_or_create(
                game=game, player_id=pid, hole_number=hole_number, kind=k)
    if game.status == MatchStatus.PENDING:
        game.status = MatchStatus.IN_PROGRESS
        game.save(update_fields=['status'])
    return game


@transaction.atomic
def pick_greenie(foursome, hole_number: int, player_id=None) -> PokerGolfGame:
    game = _game_or_default(foursome)
    if player_id is not None and player_id not in _real_ids(foursome):
        raise ValueError('That golfer is not playing in this group.')
    if player_id is not None:
        # Would this pick contradict a tick he already has on the hole?
        sc = _gross_scores(foursome).get((player_id, hole_number))
        ticks = set(PokerGolfTick.objects.filter(
            game=game, player_id=player_id, hole_number=hole_number
        ).values_list('kind', flat=True))
        if 'oneputt' in ticks and sc is not None \
                and sc != ONE_PUTT_GREENIE_SCORE:
            raise ValueError(
                f'He has a one-putt on this hole, and a greenie is on in '
                f'one — a {sc} is {sc - 1} putts. Untick the one-putt first.')
        for k, why in (('sandy', 'was in a bunker'),
                       ('chipin', 'chipped in from off the green')):
            if k in ticks:
                raise ValueError(
                    f'He has a {LABEL[k]} on this hole, and a greenie is on '
                    f'the green from the tee — he cannot have {why}. Untick '
                    f'the {LABEL[k]} first.')
        if 'threeputt' in ticks:
            raise ValueError(
                'He has a 3-putt on this hole, and a greenie is on in one — '
                'three putts would make it a bogey. Untick the 3-putt first.')
    PokerGolfGreenie.objects.update_or_create(
        game=game, hole_number=hole_number, defaults={'player_id': player_id})
    if game.status == MatchStatus.PENDING:
        game.status = MatchStatus.IN_PROGRESS
        game.save(update_fields=['status'])
    return game


@transaction.atomic
def clear_greenie(foursome, hole_number: int) -> PokerGolfGame:
    game = _game_or_default(foursome)
    PokerGolfGreenie.objects.filter(
        game=game, hole_number=hole_number).delete()
    return game


# ---------------------------------------------------------------------------
# The deal
# ---------------------------------------------------------------------------

def _pockets(foursome, real_members, par_si) -> set:
    """{(player_id, hole)} where the ball went in the pocket: a net score
    worse than net double bogey, read off the score."""
    from scoring.models import HoleScore
    out = set()
    rows = HoleScore.objects.filter(
        foursome=foursome, player__is_phantom=False).exclude(gross_score=None)
    for r in rows:
        par = par_si.get(r.hole_number, (0, 0))[0]
        if not par:
            continue
        if int(r.gross_score) - int(r.handicap_strokes or 0) > par + 2:
            out.add((r.player_id, r.hole_number))
    return out


ONE_PUTT_GREENIE_SCORE = 2


def _gross_scores(foursome) -> dict:
    from scoring.models import HoleScore
    return {(r.player_id, r.hole_number): int(r.gross_score)
            for r in HoleScore.objects.filter(
                foursome=foursome, player__is_phantom=False
            ).exclude(gross_score=None)}


def tick_blocked(foursome, game, par_si=None) -> dict:
    """{(player_id, hole, kind): reason} — ticks that cannot be true.

    * **One-putt beside a greenie.**  A greenie is on the green in ONE, so
      the score is 1 + his putts: a 3 is two putts, and the only score a
      greenie and a one-putt agree on is a 2.  (Paul, 8 Dec: Jim had both on
      a par 3 with a 3.)
    * **A sandy or a chip-in beside a greenie** (Paul, 8 Dec): a greenie is on
      the green from the tee, so he was neither in a bunker nor chipping in
      from off the green.  No score needed.
    * **A 3-putt on a par 3** (Paul, 8 Dec) cannot sit beside a par or
      better — he would have had to be on in none — or beside a greenie.

    Asked only where there is something to contradict: the one-putt rule
    waits for the score, the 3-putt rule fires at once on a greenie.
    """
    out = {}
    scores = _gross_scores(foursome)
    if par_si is None:
        real_members = list(foursome.memberships.select_related('player', 'tee')
                            .filter(player__is_phantom=False))
        par_si = par_si_by_hole(real_members)
    greenie_of = {g.hole_number: g.player_id for g in game.greenies.all()
                  if g.player_id is not None}
    for hole, pid in greenie_of.items():
        sc = scores.get((pid, hole))
        if sc is not None and sc != ONE_PUTT_GREENIE_SCORE:
            out[(pid, hole, 'oneputt')] = (
                f'A greenie is on in one, so a {sc} is '
                f'{sc - 1} putts — not a one-putt.')
        out[(pid, hole, 'sandy')] = (
            'A greenie is on the green from the tee — not in a bunker.')
        out[(pid, hole, 'chipin')] = (
            'A greenie is on the green from the tee — not holed from off '
            'the green.')
        if par_si.get(hole, (0, 0))[0] == 3:
            out[(pid, hole, 'threeputt')] = (
                'On a par 3 a greenie is on in one — three putts would '
                'make it a bogey, not a greenie.')
    for (pid, hole), sc in scores.items():
        if par_si.get(hole, (0, 0))[0] == 3 and sc <= 3:
            out[(pid, hole, 'threeputt')] = (
                f'A 3-putt on a par 3 cannot be a {sc} — that is par or '
                f'better.')
    return out


def par_check(foursome, game, real_members, par_si) -> dict:
    """{(player_id, hole): True/False} — did he make par or better, on the
    game's basis (gross, or net with strokes off)?  Only SCORED holes appear,
    so a missing key means "the score is not in yet"."""
    from scoring.models import HoleScore
    from services.spot_types import so_strokes_by_hole
    so = (so_strokes_by_hole(real_members, game.net_percent, par_si)
          if game.birdie_basis == 'net_so' else {})
    out = {}
    rows = HoleScore.objects.filter(
        foursome=foursome, player__is_phantom=False).exclude(gross_score=None)
    for r in rows:
        par = par_si.get(r.hole_number, (0, 0))[0]
        if not par:
            continue
        score = int(r.gross_score)
        if game.birdie_basis == 'net_so':
            score -= so.get(r.player_id, {}).get(r.hole_number, 0)
        out[(r.player_id, r.hole_number)] = score <= par
    return out


def _events_by_hole(foursome, game, real_members, par_si) -> dict:
    """{hole: {player_id: [event slug, ...]}} — every dealing and penalty
    event, each golfer's list already in the design's order."""
    in_play = set(game.types or [])
    found: dict = {}

    def add(pid, hole, ev):
        found.setdefault(hole, {}).setdefault(pid, set()).add(ev)

    for pid, holes in derived_from_scores(
            foursome, types=[t for t in in_play if t in ('birdie', 'eagle')],
            basis=game.birdie_basis, net_percent=game.net_percent,
            par_si=par_si).items():
        for hole, got in holes.items():
            for slug, _worth in got:
                add(pid, hole, slug)

    if 'greenie' in in_play:
        plan = greenie_plan(foursome, greenies=game.greenies.all(),
                            carry=False)
        for hole, (pid, _worth) in plan['awards'].items():
            add(pid, hole, 'greenie')

    pars = par_check(foursome, game, real_members, par_si)
    blocked = tick_blocked(foursome, game, par_si)
    for t in game.ticks.all():
        if t.kind not in in_play:
            continue
        # An impossible tick (a one-putt beside a greenie and a 3, a 3-putt
        # on a par 3 with a par) deals nothing and charges nothing.
        if (t.player_id, t.hole_number, t.kind) in blocked:
            continue
        # A sandy is a par or better after the bunker: it deals only once the
        # score is in and qualifies. The tick is kept, so a corrected score
        # brings the card back.
        if (t.kind == 'sandy'
                and not pars.get((t.player_id, t.hole_number), False)):
            continue
        add(t.player_id, t.hole_number, t.kind)

    if 'pocket' in in_play:
        for pid, hole in _pockets(foursome, real_members, par_si):
            add(pid, hole, 'pocket')

    return {h: {pid: [e for e in EVENTS if e in evs]
                for pid, evs in per.items()}
            for h, per in found.items()}


def deal(foursome, game, real_members=None, par_si=None) -> dict:
    """Walk the round and deal.  Returns the raw deal, nothing formatted."""
    from services.withdrawal import play_plan
    if real_members is None:
        real_members = list(foursome.memberships.select_related('player', 'tee')
                            .filter(player__is_phantom=False))
    if par_si is None:
        par_si = par_si_by_hole(real_members)
    order, _positions = play_plan(foursome)
    card_order = [m.player_id for m in real_members]   # membership order
    events = _events_by_hole(foursome, game, real_members, par_si)

    cards = deck(game.seed)
    pos = 0
    hands = {pid: [] for pid in card_order}
    penalties = {pid: 0 for pid in card_order}
    log, lost = [], []
    empty_on = None
    last = None

    for hole in order:
        per = events.get(hole, {})
        for pid in card_order:
            for ev in per.get(pid, []):
                if empty_on is not None:
                    if ev in DEAL_EVENTS:
                        lost.append({'hole': hole, 'player_id': pid,
                                     'event': ev})
                    continue            # penalties stop with the deck
                if ev in PENALTY_EVENTS:
                    penalties[pid] += 1
                    log.append({'hole': hole, 'player_id': pid, 'event': ev,
                                'cards': [], 'penalty': True})
                    continue
                got = []
                for _ in range(CARDS_FOR[ev]):
                    if pos < DECK_SIZE:
                        c = cards[pos]
                        pos += 1
                        hands[pid].append(c)
                        got.append(c)
                        last = {'hole': hole, 'player_id': pid, 'card': c}
                    else:
                        lost.append({'hole': hole, 'player_id': pid,
                                     'event': ev})
                log.append({'hole': hole, 'player_id': pid, 'event': ev,
                            'cards': got, 'penalty': False})
                if pos >= DECK_SIZE and empty_on is None:
                    empty_on = hole
    return {'hands': hands, 'penalties': penalties, 'log': log, 'lost': lost,
            'dealt': pos, 'empty_on': empty_on, 'last': last,
            'card_order': card_order}


def settle(game, hands, penalties, settled: bool) -> dict:
    """Pot, winners and each golfer's net, in exact cents."""
    ids = list(hands)
    ante = int(round(float(game.ante) * 100))
    pen = int(round(float(game.penalty) * 100))
    bests = {pid: best_hand(hands[pid]) for pid in ids}
    pot = ante * len(ids) + pen * sum(penalties.values())
    holders = [pid for pid in ids if hands[pid]]
    winners = []
    if holders:
        top = max(bests[pid]['score'] for pid in holders)
        winners = [pid for pid in holders if bests[pid]['score'] == top]
    paid = {pid: ante + pen * penalties[pid] for pid in ids}
    take = {pid: 0 for pid in ids}
    if winners:
        for pid, share in zip(winners, split_cents(pot, len(winners))):
            take[pid] = share
    else:
        take = dict(paid)           # nobody holds a card: hand it all back
    return {'bests': bests, 'pot': pot, 'winners': winners,
            'net': {pid: take[pid] - paid[pid] for pid in ids},
            'ante_cents': ante, 'pen_cents': pen,
            'settled': settled}


# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

def _dollars(cents) -> float:
    return round(cents / 100, 2)


def _empty(foursome) -> dict:
    members = list(foursome.memberships.select_related('player')
                   .filter(player__is_phantom=False))
    return {
        'status': MatchStatus.PENDING, 'configured': False,
        'ante': 10.0, 'penalty': 2.0, 'types': default_types(),
        'catalogue': _catalogue(),
        'birdie_basis': 'gross', 'net_percent': 100,
        'sandy_ok': [], 'tick_blocked': [],
        'deck': {'dealt': 0, 'left': DECK_SIZE, 'total': DECK_SIZE},
        'settled': False, 'settled_on': None,
        'pot': {'antes': 0.0, 'ante_count': len(members), 'penalties': 0.0,
                'penalty_count': 0, 'total': 0.0},
        'players': [{'player_id': m.player_id, 'name': m.player.name,
                     'short_name': m.player.short_name or m.player.name,
                     'cards': [], 'n_cards': 0, 'best': None,
                     'penalties': 0, 'net': 0.0, 'winner': False}
                    for m in members],
        'holes': [], 'ticks': [], 'lost': [], 'last_card': None,
        'greenie': {'holes': [], 'next': None},
    }


def _catalogue() -> list:
    return [{'slug': e, 'label': LABEL[e],
             'cards': CARDS_FOR.get(e, 0),
             'penalty': e in PENALTY_EVENTS,
             'entry': ('tick' if e in TICK_EVENTS
                       else 'pick' if e == 'greenie' else 'score')}
            for e in EVENTS]


def poker_golf_summary(foursome) -> dict:
    try:
        game = foursome.poker_golf_game
    except PokerGolfGame.DoesNotExist:
        return _empty(foursome)

    real_members = list(foursome.memberships.select_related('player', 'tee')
                        .filter(player__is_phantom=False))
    par_si = par_si_by_hole(real_members)
    d = deal(foursome, game, real_members, par_si)

    round_done = foursome.round.status == RoundStatus.COMPLETE
    settled = d['empty_on'] is not None or round_done
    if not settled:
        # "After the 18th": every hole in the group's order has every golfer
        # scored — the same test the other games use for a finished round.
        from scoring.models import HoleScore
        from services.withdrawal import play_plan
        order, _ = play_plan(foursome)
        scored = {}
        for h, pid in HoleScore.objects.filter(
                foursome=foursome, player__is_phantom=False
        ).exclude(gross_score=None).values_list('hole_number', 'player_id'):
            scored.setdefault(h, set()).add(pid)
        need = _real_ids(foursome)
        settled = bool(order) and all(
            scored.get(h, set()) >= active
            for h, active in _active_by_hole(real_members, foursome, order))
    res = settle(game, d['hands'], d['penalties'], settled)

    short = {m.player_id: m.player.short_name or m.player.name
             for m in real_members}
    name = {m.player_id: m.player.name for m in real_members}
    first_best = {pid: res['bests'][pid] for pid in d['card_order']}

    def cards_json(cs):
        return [card_json(c) for c in cs]

    players = []
    for pid in d['card_order']:
        b = first_best[pid]
        five = {card_json(c)['label'] for c in b['five']}
        players.append({
            'player_id': pid, 'name': name[pid], 'short_name': short[pid],
            'cards': [dict(card_json(c), best=card_json(c)['label'] in five)
                      for c in d['hands'][pid]],
            'n_cards': len(d['hands'][pid]),
            'best': ({'name': b['name'], 'category': b['score'][0],
                      'five': cards_json(b['five'])}
                     if d['hands'][pid] else None),
            'penalties': d['penalties'][pid],
            'penalty_amount': _dollars(res['pen_cents'] * d['penalties'][pid]),
            'net': _dollars(res['net'][pid]) if settled else 0.0,
            'winner': pid in res['winners'],
        })
    players.sort(key=lambda p: (
        first_best[p['player_id']]['score'] if p['n_cards'] else [-1]),
        reverse=True)

    by_hole: dict = {}
    for e in d['log']:
        by_hole.setdefault(e['hole'], []).append({
            'player_id': e['player_id'], 'short_name': short[e['player_id']],
            'event': e['event'], 'label': LABEL[e['event']],
            'penalty': e['penalty'], 'cards': cards_json(e['cards'])})
    holes = [{'hole': h, 'events': by_hole[h]} for h in sorted(by_hole)]
    lost = [{'hole': x['hole'], 'player_id': x['player_id'],
             'short_name': short[x['player_id']], 'event': x['event'],
             'label': LABEL[x['event']]} for x in d['lost']]

    greenie = {'holes': [], 'next': None}
    if 'greenie' in (game.types or []):
        plan = greenie_plan(foursome, greenies=game.greenies.all(),
                            carry=False)
        greenie = {'holes': [dict(h, winner_short=short.get(h['winner_id']))
                             for h in plan['holes']],
                   'next': plan['next']}

    n_pen = sum(d['penalties'].values())
    last = d['last']
    return {
        'status': (MatchStatus.COMPLETE if settled
                   else MatchStatus.IN_PROGRESS
                   if (d['dealt'] or n_pen) else game.status),
        'configured': True,
        'ante': float(game.ante), 'penalty': float(game.penalty),
        'types': list(game.types or []), 'catalogue': _catalogue(),
        'birdie_basis': game.birdie_basis, 'net_percent': game.net_percent,
        'tick_blocked': [
            {'player_id': pid, 'hole': h, 'kind': k, 'reason': why}
            for (pid, h, k), why in sorted(
                tick_blocked(foursome, game, par_si).items())],
        'sandy_ok': [{'player_id': pid, 'hole': h, 'ok': ok}
                     for (pid, h), ok in sorted(
                         par_check(foursome, game, real_members,
                                   par_si).items())],
        'deck': {'dealt': d['dealt'], 'left': DECK_SIZE - d['dealt'],
                 'total': DECK_SIZE},
        'settled': settled, 'settled_on': d['empty_on'],
        'deck_empty': d['empty_on'] is not None,
        'pot': {'antes': _dollars(res['ante_cents'] * len(d['card_order'])),
                'ante_count': len(d['card_order']),
                'penalties': _dollars(res['pen_cents'] * n_pen),
                'penalty_count': n_pen, 'total': _dollars(res['pot'])},
        'winners': res['winners'],
        'refunded': settled and not res['winners'],
        'players': players, 'holes': holes, 'lost': lost,
        'last_card': (None if not last else {
            'hole': last['hole'], 'player_id': last['player_id'],
            'short_name': short[last['player_id']],
            'card': card_json(last['card'])}),
        'ticks': [{'player_id': t.player_id, 'hole': t.hole_number,
                   'kind': t.kind} for t in game.ticks.all()],
        'greenie': greenie,
    }


def _active_by_hole(real_members, foursome, order):
    roster = active_roster_by_hole(real_members, foursome)
    return [(h, set(roster.get(h, []))) for h in order]


def net_by_player(foursome) -> dict:
    """{player_id: dollars} for settlement; zero until the game settles."""
    s = poker_golf_summary(foursome)
    if not s.get('settled'):
        return {p['player_id']: 0.0 for p in s['players']}
    return {p['player_id']: p['net'] for p in s['players']}
