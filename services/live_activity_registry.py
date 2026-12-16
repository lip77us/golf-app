"""
services/live_activity_registry.py
----------------------------------
Which game owns the round's lock screen, and what its five slots say
(docs/design-review/handoff-live-activities/SPEC.md).

**One activity per round, owned by the primary game named at setup.** There is
no ranking of games by newsworthiness and nothing to arbitrate at runtime — the
group already answered it when they set the round up. A Nassau with a skins
side game gets the Nassau card and no skins card.

Every state carries a ``kind``. The Swift side switches layouts on it rather
than reading the header's display string, because two of these cards are not
the same composition: Nassau has two numbers where Sixes has one, and Rabbit's
run strip is a computed list where Sixes had three fixed pips.
"""
import logging

logger = logging.getLogger(__name__)


def primary_game(rnd) -> str:
    """The round's primary game slug.

    ``primary_game`` is null on tournament and legacy rounds, where the set was
    never an explicit pick — fall back to the first active game, the same rule
    the watch pages and the share card already use.
    """
    slug = rnd.primary_game or ''
    if not slug:
        # A Tilt tournament's rounds list only their side games; the event's
        # scoring method is the game the card is about.
        from services.low_net_round import unstated_scoring_game
        if unstated_scoring_game(rnd) == 'tilt':
            return 'tilt'
        games = rnd.active_games or []
        slug = games[0] if games else ''
    return slug


def foursome_for(rnd, user, slug):
    """The group whose board belongs on this user's lock screen, and the
    player_id the money line is written for.

    A golfer gets their own group.  A watcher — or a TD reading someone else's
    round — gets the first group running the game and no money line, because
    the money is the one slot that is personal; everything else on the card is
    the same string on every phone.
    """
    from accounts.phone import normalize
    phone = normalize(getattr(user, 'phone', None) or '') or None

    running = [fs for fs in rnd.foursomes.all()
               if slug in (set(fs.active_games or [])
                           | set(rnd.active_games or []))]
    for fs in running:
        for m in fs.memberships.all():
            mine = (m.player.user_id == user.id
                    or (phone and m.player.phone
                        and normalize(m.player.phone) == phone))
            if mine:
                return fs, m.player_id
    return (running[0] if running else None), None


def holes_played(foursome) -> int:
    """Holes the group has finished — a COUNT, walked in play order.

    Every golfer must have a score for a hole to count: a card reads 'thru 7'
    when the GROUP is through 7, and one player running ahead does not move it.

    **A count, not a hole number, and that distinction is the whole function.**
    It used to return `max(hole_number)`, which is the same integer on a round
    starting at the 1st and wrong on every other shape — and `hole_in_play()`
    consumes this as an INDEX into play order (`order[n]`), so the two
    disagreed silently:

    * A shotgun from 13, fifteen holes in, returned 18. `order[18]` is past the
      end of an eighteen-hole order, so `hole_in_play` returned None and every
      card decided the round was **finished** with three holes still to play.
    * A back-nine round broke sooner: three holes in returns 12, and a nine-hole
      order has nine entries, so the card gave up after three holes.

    Every lock-screen card in the app calls this, so it was wrong on all of
    them at once.

    Counted as a RUN from the start of play order rather than a bare tally: it
    is the group's position, and `order[n]` has to be the hole they are
    standing on. The no-gaps rule in score entry means the two agree in
    practice; stopping at the first gap is what keeps them agreeing if it ever
    does not.
    """
    from scoring.models import HoleScore
    from services.hole_plan import play_order
    counts = {}
    for hs in HoleScore.objects.filter(foursome=foursome,
                                       gross_score__isnull=False):
        counts[hs.hole_number] = counts.get(hs.hole_number, 0) + 1
    size = foursome.memberships.count()
    done = {h for h, n in counts.items() if n >= size}
    played = 0
    for hole in (play_order(foursome.round, foursome) or list(range(1, 19))):
        if hole not in done:
            break
        played += 1
    return played


def gross_to_par(summary, player_id):
    """The reader's own gross against par, from any game's summary.

    **The umbrella packet puts this on every state of every card** — it is the
    number a golfer checks without meaning to and the only personal figure a
    neutral board can afford. `None` when the reader is not playing (a watcher)
    or has no scores yet.

    One implementation on purpose. There were three, each guessing at the key
    a summary uses for its per-hole scores, and Nassau's guessed a key its own
    summary does not have (`players`, where it emits `scores`) — so the Nassau
    card silently dropped the gross figure from its footer for every reader,
    on every hole. A helper that returns None on a shape mismatch fails
    invisibly, which is exactly why there must only be one of it.

    The key varies by game and the alternatives are checked in order rather
    than normalised at the source, because these summaries are the app's own
    long-standing API shapes and are read by screens well outside this module.
    """
    if player_id is None:
        return None
    total, played = 0, 0
    for hole in (summary.get('holes') or []):
        par = hole.get('par')
        entries = (hole.get('scores') or hole.get('players')
                   or hole.get('entries') or [])
        for e in entries:
            if e.get('player_id') != player_id:
                continue
            gross = e.get('gross')
            if gross is not None and par:
                total  += gross - par
                played += 1
    return total if played else None


def gross_total(summary, player_id) -> int:
    """The reader's gross TOTAL, from any game's summary — `83`, not `+11`.

    Beside `gross_to_par` and reading the same holes by the same key-fallback,
    for the reason written above it: four closing cards each grew their own
    version of this while it was being built, and two of them read the
    `scorecard` block — which carries the scores under `scores` where the
    `holes` block carries them under `entries`. Both returned 0 and drew an
    empty state slot, which is the invisible failure that comment is about.

    **The lesson did not take the first time it was written down.** One
    implementation, and every card calls it.
    """
    if player_id is None:
        return 0
    total = 0
    for hole in (summary.get('holes') or []):
        for e in (hole.get('scores') or hole.get('players')
                  or hole.get('entries') or []):
            if e.get('player_id') == player_id and e.get('gross'):
                total += e['gross']
    return total


def par_total(summary) -> int:
    """The par of the holes actually played — Survivor's closing card pairs
    the gross with it rather than making the reader supply the course."""
    return sum((h.get('par') or 0) for h in (summary.get('holes') or []))


def fmt_to_par(v) -> str:
    """`+7` / `E` / `−2`, the way a scoreboard writes it."""
    if v is None:
        return ''
    if v == 0:
        return 'E'
    return f'+{v}' if v > 0 else f'−{abs(v)}'


def hole_facts(foursome, player_id, hole) -> str:
    """The locked UPPER-RIGHT corner: `HOLE 13 · PAR 4 · 412`.

    **The yardage is from the tee THAT golfer is playing**, not the card's
    scratch tee, so two players in the same group legitimately see different
    numbers on the same hole. It is always the reader's own hole, never one
    being watched.

    Shared because this corner is going onto every card in the set, not just
    Survivor's — one implementation now is a sweep avoided later.
    """
    if not hole:
        return ''
    bits = [f'HOLE {hole}']
    tee = None
    for m in foursome.memberships.select_related('tee').all():
        if m.player_id == player_id:
            tee = m.tee
            break
    if tee is not None:
        try:
            info = tee.hole(hole)
        except Exception:
            info = {}
        if info.get('par'):
            bits.append(f'PAR {info["par"]}')
        if info.get('yards'):
            bits.append(str(info['yards']))
    return ' · '.join(bits)


def thru_line(holes_played, to_par) -> str:
    """The locked LOWER-RIGHT corner: `THRU 12 · +7`.

    Thru is the last hole FINISHED, which is why it trails the hole in play in
    the upper corner by one. The figure beside it is the round against GROSS
    par — not net, and not the game's own unit.

    The two corners read as a pair: upper right is the hole you are standing
    on, lower right is the round behind you. This half survives the always-on
    state, where the stake half of the footer is dropped.

    Also shared ahead of the sweep onto the other cards.
    """
    # Before any hole of the round is complete there is no THRU count and no
    # gross to par. The corner stays occupied without inventing a score:
    # `THRU 0 · E` would assert an even-par round nobody has played.
    if not holes_played:
        return 'TEE OFF'
    if to_par is None:
        return f'THRU {holes_played}'
    return f'THRU {holes_played} · {fmt_to_par(to_par)}'


# ---------------------------------------------------------------------------
# The stroke ribbon — the band across the top of every card
# ---------------------------------------------------------------------------
#
# `POPPING ON HOLE 13`, gold, when the reader gets a stroke on the hole he is
# about to play. Survivor was simply the first card to send one and Sequoya the
# second; the question it answers belongs to no game in particular — a golfer
# wants to know he is stroking on the hole in front of him whatever is being
# scored, and one told in two cards and left to work it out in the other five
# learns to distrust all seven.
#
# Three rules carry across every card, and each of them was learnt the hard way
# on one of the first three:
#
# 1. **Read the game's own ALLOCATOR, never the summary's played holes.** A
#    summary reports strokes as part of a SCORED hole, and the hole in play is
#    by definition not one — a ribbon built from the scorecard could never
#    fire. (Survivor's first version did exactly that.)
# 2. **Only a golfer who is playing gets one.** A watcher has no strokes, and a
#    phantom padding a three-ball is not a reader.
# 3. **Running states only.** A finished round has no hole in play, so the band
#    comes down rather than inventing a HOLE 19.
#
# Banker is the one card that does not use this: strokes there come off inside
# each one-on-one, so there is no field-wide allocation to report and its band
# has to name the matches. It keeps its own writer, and its own blue.


def hole_in_play(foursome, holes_played):
    """The hole the group is standing on, or None once the round is finished.

    Play ORDER, not `played + 1` — a back-nine round starts on 10, and the
    arithmetic form would put its first ribbon on hole 1, a hole nobody in that
    round will play.
    """
    from core.models import RoundStatus
    from services.hole_plan import play_order

    if foursome.round.status == RoundStatus.COMPLETE:
        return None
    order = play_order(foursome.round, foursome)
    n = holes_played or 0
    if not order or n >= len(order):
        return None
    return order[n]


def full_round_strokes(foursome, *, handicap_mode, net_percent=100,
                    holes=None) -> dict:
    """``{pid: {hole: strokes}}`` for a game that allocates over the FULL round.

    The plain case, shared by Nassau, Skins and the match card. Sixes and
    Rabbit spread strokes over a segment's own window and hand in their own
    allocation instead; passing this one would report a stroke on a hole their
    engines do not give it on.

    Gross returns an empty allocation rather than None, so a caller never has
    to branch on the mode before asking.
    """
    from core.models import HandicapMode
    from scoring.handicap import (_strokes_on_hole, effective_hcp_for,
                                  _effective_hcp)
    from services.hole_plan import play_order

    members = [m for m in foursome.memberships.select_related('player', 'tee')
               if not getattr(m.player, 'is_phantom', False) and m.tee_id]
    alloc = {m.player_id: {} for m in members}
    if handicap_mode == HandicapMode.GROSS:
        return alloc

    npct  = net_percent or 100
    order = holes if holes is not None else play_order(foursome.round, foursome)

    # Strokes-off-low is measured against the group's lowest PLAYING handicap,
    # before the allowance — the same anchor every engine uses, so the ribbon
    # cannot disagree with the stroke dots on the score screen.
    phcps = [m.playing_handicap for m in members
             if m.playing_handicap is not None]
    low = min(phcps) if phcps else 0

    for m in members:
        if handicap_mode == HandicapMode.STROKES_OFF:
            hcp = _effective_hcp(max(0, (m.playing_handicap or 0) - low), npct)
        else:
            hcp = effective_hcp_for(m, npct)
        if hcp <= 0:
            continue
        per = alloc[m.player_id]
        for h in order:
            try:
                si = m.tee.hole(h).get('stroke_index', 18)
            except Exception:
                continue
            s = _strokes_on_hole(hcp, si)
            if s:
                per[h] = s
    return alloc


# ---------------------------------------------------------------------------
# The four-across strip — one column per golfer
# ---------------------------------------------------------------------------
#
# **Four names go across, not down.** Four stacked rows of place / name / score
# / thru measured 201pt against the 160 ceiling — clipped on device — and the
# same four figures cost 62pt as a strip. Wolf established the shape; the
# Stableford foursome and the Stroke Play flight proved it retroactively, and
# it is now the set's answer to any four-name card
# (`~/Downloads/handoff-lock-screens 2/shared/HEIGHT-AUDIT.md`, finding 3).
#
# Built here rather than in each card because three of them share it, and a
# column assembled three ways is three vocabularies for one row.


def surname(name: str) -> str:
    """`MORAN` — a column is about sixty points and a first name spends it on
    nothing. Caps, last word, and a single-word name is already a surname."""
    parts = (name or '').strip().split()
    return (parts[-1] if parts else '').upper()


def strip_column(*, name: str, figure: str, label: str = '', note: str = '',
                 rule: str = '', is_reader: bool = False,
                 is_leader: bool = False) -> dict:
    """One column of the strip.

    `rule` is Wolf's side marker — `blue` for the wolf's side, `orange` for the
    field, empty for unclaimed — and stays empty on every card that has no
    sides. `label` is `WOLF` / `NEXT` there and the place (`1ST`) on the
    personal cards; it is sent even when empty so the columns stay level.
    """
    col = {
        'label' : label,
        'name'  : surname(name),
        'figure': figure,
        'is_reader': bool(is_reader),
        'is_leader': bool(is_leader),
    }
    # Optional keys are omitted rather than sent empty: the Swift decodes them
    # as `String?` and an empty string would draw an empty row of its own.
    if note:
        col['note'] = note
    if rule:
        col['rule'] = rule
    return col


def combo_tee(foursome, player_id, hole) -> str:
    """The tee this golfer plays on the hole in play — only on a COMBO set.

    `White`, the name alone: no colour chip and no yardage. Tee names ARE
    colours, so a coloured chip reading "White" asks the eye to reconcile two
    at once, and the yardage is on the card already.

    **Only the combo golfer sees it.** For everyone else this returns '' and
    the row is not drawn, which is what lets a third element onto a surface
    deliberately capped at two: the two-item rule holds exactly as specified
    for every reader who is not on a combo.

    Because the parent set is fixed at setup, this is present on all eighteen
    holes or none — it never appears and disappears mid-round.
    """
    if player_id is None or not hole:
        return ''
    from services.combo_tees import is_combo, tee_map
    for m in foursome.memberships.select_related('tee', 'player'):
        if m.player_id != player_id or m.tee_id is None:
            continue
        if not is_combo(m.tee):
            return ''
        return tee_map(m.tee).get(int(hole), '')
    return ''


def stroke_ribbon(foursome, player_id, hole, alloc) -> str:
    """`POPPING ON HOLE 13`, or '' — the shared band, given an allocation.

    The allocation comes from the caller because only the game knows how it
    spreads strokes; everything else about the band is the same on every card
    and lives here.
    """
    if player_id is None or not hole:
        return ''
    playing = any(m.player_id == player_id
                  and not getattr(m.player, 'is_phantom', False)
                  for m in foursome.memberships.select_related('player'))
    if not playing:
        return ''          # a watcher is not playing, so nothing pops for him
    return (f'POPPING ON HOLE {hole}'
            if ((alloc or {}).get(player_id) or {}).get(hole) else '')


# The band's second form — `POPPING  YOU · DAN · CHRIS`
# (`handoff-foursome-formats/HANDOFF.md` §5, decided 22 Sep 2026).
#
# `POPPING ON HOLE 7` is about the reader alone, and it sits directly above a
# header that already says `HOLE 7`. **One golfer in the group is holding a
# phone**, so what the band should carry is what the group asks on the tee:
# who gets a stroke on this hole, all of them. Dropping the hole number is what
# buys the room for the names.
#
# Three rules, all of them the design's:
#
# 1. **The reader is `YOU` and is always first** — he knows his name, and it is
#    shorter than any surname.
# 2. **Short names, capped at 5 characters**, so four golfers fit the band's
#    ~44pt and there is no truncation rule to write.
# 3. **Filled means a stroke of yours is in play**; a gold outline means there
#    are strokes in your group and none of them is yours. One hue, two fills,
#    and the case that is not about him is the quieter row. That is what
#    `filled` carries — the widget owns the two treatments.
#
# **No band at all when nobody in the group pops** — not an empty one. The card
# is shorter on those holes and that is correct.
#
# **Scope: `triple_cup` only.** The band is shared and the other cards are not
# all as comfortable — Survivor, Skins and Nassau are over the 160pt ceiling
# already. Every other card keeps `stroke_ribbon` above.

BAND_NAME_CAP = 5


def group_stroke_band(foursome, player_id, hole, alloc) -> dict | None:
    """`{'text': 'POPPING  YOU ×2 · DAN', 'filled': True}`, or None.

    Same three rules as `stroke_ribbon` — read the game's own allocator, only
    a playing golfer is a reader, running states only — and the same argument
    for living here: only the game knows how it spreads strokes, everything
    else about the band is the same wherever it is drawn.

    A phantom padding a group is never named: it has no card and gets no
    strokes anybody in the group can use on the tee.
    """
    if player_id is None or not hole:
        return None

    members = [m for m in foursome.memberships.select_related('player')
               if not getattr(m.player, 'is_phantom', False)]
    if not any(m.player_id == player_id for m in members):
        return None        # a watcher is not playing, so nothing pops for him

    def strokes(pid) -> int:
        return int(((alloc or {}).get(pid) or {}).get(hole) or 0)

    # Reader first; everyone else in the group's card order.
    ordered = ([m for m in members if m.player_id == player_id]
               + [m for m in members if m.player_id != player_id])

    names = []
    for m in ordered:
        n = strokes(m.player_id)
        if n <= 0:
            continue
        if m.player_id == player_id:
            label = 'YOU'
        else:
            short = (m.player.short_name or m.player.name or '').strip()
            label = short[:BAND_NAME_CAP].upper()
        names.append(f'{label} ×{n}' if n > 1 else label)

    if not names:
        return None        # nobody pops — no band, rather than an empty one

    # Two spaces after the label: it is a separate span in the drawing, at
    # reduced opacity, and a build that has not learnt that still reads it as
    # a label rather than as the first name.
    return {'text': 'POPPING  ' + ' · '.join(names),
            'filled': strokes(player_id) > 0}


# ---------------------------------------------------------------------------
# The registry
# ---------------------------------------------------------------------------

def _sixes(foursome, player_id, *, final):
    from services.live_activity import sixes_activity_state, sixes_final_state
    if final:
        return sixes_final_state(foursome, player_id=player_id)
    return sixes_activity_state(foursome, player_id=player_id,
                                thru=holes_played(foursome))


# slug -> builder.  A game absent from here has no card, which is the answer
# for every side game and for the shapes design has not drawn — Triple Nassau
# among them, where three simultaneous pairings will not fit two rows.
def _rabbit(foursome, player_id, *, final):
    from services.live_activity_rabbit import (rabbit_activity_state,
                                               rabbit_final_state)
    if final:
        return rabbit_final_state(foursome, player_id=player_id)
    return rabbit_activity_state(foursome, player_id=player_id,
                                 thru=holes_played(foursome))


def _nassau(foursome, player_id, *, final):
    from services.live_activity_nassau import (nassau_activity_state,
                                               nassau_final_state)
    if final:
        return nassau_final_state(foursome, player_id=player_id)
    return nassau_activity_state(foursome, player_id=player_id,
                                 thru=holes_played(foursome))


def _skins(foursome, player_id, *, final):
    from services.live_activity_skins import (skins_activity_state,
                                              skins_final_state)
    if final:
        return skins_final_state(foursome, player_id=player_id)
    return skins_activity_state(foursome, player_id=player_id,
                                thru=holes_played(foursome))


def _match(foursome, player_id, *, final, slug):
    from services.live_activity_match import (match_activity_state,
                                              match_final_state)
    if final:
        return match_final_state(foursome, slug=slug, player_id=player_id)
    return match_activity_state(foursome, slug=slug, player_id=player_id,
                                thru=holes_played(foursome))


def _survivor(foursome, player_id, *, final):
    from services.live_activity_survivor import (survivor_activity_state,
                                                 survivor_final_state)
    if final:
        return survivor_final_state(foursome, player_id=player_id)
    return survivor_activity_state(foursome, player_id=player_id,
                                   thru=holes_played(foursome))


def _sequoya(foursome, player_id, *, final):
    from services.live_activity_sequoya import (sequoya_activity_state,
                                                sequoya_final_state)
    if final:
        return sequoya_final_state(foursome, player_id=player_id)
    return sequoya_activity_state(foursome, player_id=player_id,
                                  thru=holes_played(foursome))


def _stableford(foursome, player_id, *, final):
    from services.live_activity_stableford import (stableford_activity_state,
                                                   stableford_final_state)
    if final:
        return stableford_final_state(foursome.round, foursome,
                                      player_id=player_id)
    return stableford_activity_state(
        foursome.round, foursome, player_id=player_id,
        thru=holes_played(foursome))


def _tilt(foursome, player_id, *, final):
    from services.live_activity_tilt import (tilt_activity_state,
                                             tilt_final_state)
    if final:
        return tilt_final_state(foursome.round, foursome, player_id=player_id)
    return tilt_activity_state(
        foursome.round, foursome, player_id=player_id,
        thru=holes_played(foursome))


def _stroke_play(foursome, player_id, *, final):
    from services.live_activity_stroke_play import (stroke_play_activity_state,
                                                    stroke_play_final_state)
    if final:
        return stroke_play_final_state(foursome.round, foursome,
                                       player_id=player_id)
    return stroke_play_activity_state(
        foursome.round, foursome, player_id=player_id,
        thru=holes_played(foursome))


def _points(foursome, player_id, *, final):
    from services.live_activity_points import (points_activity_state,
                                               points_final_state)
    if final:
        return points_final_state(foursome, player_id=player_id)
    return points_activity_state(foursome, player_id=player_id,
                                 thru=holes_played(foursome))


def _wolf(foursome, player_id, *, final):
    from services.live_activity_wolf import (wolf_activity_state,
                                             wolf_final_state)
    if final:
        return wolf_final_state(foursome, player_id=player_id)
    return wolf_activity_state(foursome, player_id=player_id,
                               thru=holes_played(foursome))


def _triple_cup(foursome, player_id, *, final):
    from services.live_activity_triple_cup import (triple_cup_activity_state,
                                                   triple_cup_final_state)
    if final:
        return triple_cup_final_state(foursome, player_id=player_id)
    return triple_cup_activity_state(foursome, player_id=player_id,
                                     thru=holes_played(foursome))


def _triple_nassau(foursome, player_id, *, final):
    from services.live_activity_triple_nassau import (
        triple_nassau_activity_state, triple_nassau_final_state)
    if final:
        return triple_nassau_final_state(foursome, player_id=player_id)
    return triple_nassau_activity_state(foursome, player_id=player_id,
                                        thru=holes_played(foursome))


def _annandale_friday(foursome, player_id, *, final):
    from services.live_activity_annandale_friday import (
        annandale_friday_activity_state, annandale_friday_final_state)
    if final:
        return annandale_friday_final_state(foursome, player_id=player_id)
    return annandale_friday_activity_state(foursome, player_id=player_id,
                                           thru=holes_played(foursome))


def _las_vegas(foursome, player_id, *, final):
    from services.live_activity_las_vegas import (las_vegas_activity_state,
                                                  las_vegas_final_state)
    if final:
        return las_vegas_final_state(foursome, player_id=player_id)
    return las_vegas_activity_state(foursome, player_id=player_id,
                                    thru=holes_played(foursome))


def _banker(foursome, player_id, *, final):
    from services.live_activity_banker import (banker_activity_state,
                                               banker_final_state)
    if final:
        return banker_final_state(foursome, player_id=player_id)
    return banker_activity_state(foursome, player_id=player_id,
                                 thru=holes_played(foursome))


def _multi_skins(foursome, player_id, *, final):
    from services.live_activity_multi_skins import (
        multi_skins_activity_state, multi_skins_final_state)
    if final:
        return multi_skins_final_state(foursome, player_id=player_id)
    return multi_skins_activity_state(foursome, player_id=player_id,
                                      thru=holes_played(foursome))


def _mini_singles(foursome, player_id, *, final):
    from services.live_activity_mini_singles import (
        mini_singles_activity_state, mini_singles_final_state)
    if final:
        return mini_singles_final_state(foursome, player_id=player_id)
    return mini_singles_activity_state(foursome, player_id=player_id,
                                       thru=holes_played(foursome))


def _swat(foursome, player_id, *, final):
    from services.live_activity_swat import (swat_activity_state,
                                             swat_final_state)
    if final:
        return swat_final_state(foursome, player_id=player_id)
    return swat_activity_state(foursome, player_id=player_id,
                               thru=holes_played(foursome))


def _nassau_nine(foursome, player_id, *, final):
    from services.live_activity_nassau_nine import (
        nassau_nine_activity_state, nassau_nine_final_state)
    if final:
        return nassau_nine_final_state(foursome, player_id=player_id)
    return nassau_nine_activity_state(foursome, player_id=player_id,
                                      thru=holes_played(foursome))


def _scotch(foursome, player_id, *, final):
    from services.live_activity_six_point_scotch import (scotch_activity_state,
                                                         scotch_final_state)
    if final:
        return scotch_final_state(foursome, player_id=player_id)
    return scotch_activity_state(foursome, player_id=player_id,
                                 thru=holes_played(foursome))


def _wolf_hammer(foursome, player_id, *, final):
    from services.live_activity_wolf_hammer import (
        wolf_hammer_activity_state, wolf_hammer_final_state)
    if final:
        return wolf_hammer_final_state(foursome, player_id=player_id)
    return wolf_hammer_activity_state(foursome, player_id=player_id,
                                      thru=holes_played(foursome))


def _solo(foursome, player_id, *, final):
    from services.live_activity_solo import (solo_activity_state,
                                             solo_final_state)
    if final:
        return solo_final_state(foursome, player_id=player_id)
    return solo_activity_state(foursome, player_id=player_id,
                               thru=holes_played(foursome))


def _foursome(foursome, player_id, *, final, slug):
    """Scramble, Shamble, Better Ball and Irish Rumble — one card.

    All four put a GROUP on the board against a field of groups, and the three
    figures a golfer wants off the tee are the same in every one of them: his
    team's net to par, his place, and the leader with the gap. Four builders
    differing by a title would drift apart within a release, so the slug picks
    an adapter and the composition is shared.
    """
    from services import live_activity_foursome as fs
    build = {'scramble'    : fs.scramble_state,
             'better_ball' : fs.better_ball_state,
             'irish_rumble': fs.irish_rumble_state}[slug]
    return build(foursome, player_id=player_id, final=final,
                 thru=None if final else holes_played(foursome))


BUILDERS = {
    'sixes'   : _sixes,
    'banker'  : _banker,
    'sequoya_threes': _sequoya,
    'survivor': _survivor,
    'rabbit'  : _rabbit,
    'nassau'  : _nassau,
    'skins'   : _skins,
    # Singles and fourball are ONE card — a single match between two sides over
    # eighteen holes, differing only in how many names sit on a side. Two
    # builders differing by a conjunction would drift apart within a release,
    # so both slugs land on the same one and it declares `kind = 'match'`.
    'match_18': _match,
    'fourball': _match,
    'scramble_match': _match,
    'alternate_shot_match': _match,
    # Stableford is a ROUND-level game — every foursome plays it — but the card
    # is still built per foursome, because the locked corner is the reader's
    # own hole and his own tee's yardage.
    'stableford': _stableford,
    # Tilt is Stableford's personal card with one line added, so it draws as
    # that kind on every installed build.
    'tilt': _tilt,
    # Stroke Play rides the `low_net_round` slug; the card is named for what
    # the app calls the game on screen.
    'low_net_round': _stroke_play,
    'points_531': _points,
    'wolf'      : _wolf,
    'triple_cup': _triple_cup,
    # Las Vegas. Two fixed pairs and a number a golfer cannot work out in his
    # head — the card carries arithmetic, not news, which puts it with
    # Stableford rather than with Sixes.
    'vegas'     : _las_vegas,
    # Triple Nassau. The registry used to say three simultaneous pairings
    # would not fit, and the grid version proved it at 148pt and unreadable.
    # What fits is ONE bet at a time across three columns — 122pt, second
    # clearest in the set.
    'triple_nassau': _triple_nassau,
    # Annandale Friday. Three TEAM Nassaus on one card of five or six, so it
    # takes the Triple Nassau card as it stands with two-line team labels.
    'annandale_friday': _annandale_friday,
    # nassau_nine still rides the NassauGame model as one match but is a
    # PARTIAL round — its holes-remaining is not 18 minus played, so it does
    # not fit this card's state slot and is not drawn.
    #
    # The four foursome formats land on ONE card, the way singles and fourball
    # land on `match`. What differs between them is a title and one header
    # corner; what they share is the whole composition.
    # The three solo games borrow the Stroke Play, Nassau and Match cards with
    # Par as the opponent, so each declares an existing kind (set by the
    # builder) and needs no new layout.
    # Nassau Nine: one bet over a nine, so the match card's single number with
    # Nassau's press chip and exposure range. The holes-remaining clock is the
    # bet's own (`6 TO PLAY` / `HOLES 1–9`), never the round's.
    # Mini Singles (`match_play`): the match card for the reader's own match,
    # one footer line for the other. Groups of four and three; the round-robin
    # variant is a different card (see the packet's Open list).
    'match_play'  : _mini_singles,
    # Multi-Group Skins: holes closing out across a whole field. Its own kind,
    # so it is held in UNSHIPPED_KINDS until the build carrying the layout.
    'multi_skins' : _multi_skins,
    'nassau_nine' : _nassau_nine,
    'six_point_scotch': _scotch,
    'wolf_hammer': _wolf_hammer,
    # Oakmont SWAT: Nassau's card with a row per opposing team, so it
    # declares `kind = 'nassau'` and needs no layout of its own.
    'oakmont_swat': _swat,
    'solo_stroke' : _solo,
    'solo_nassau' : _solo,
    'solo_match'  : _solo,
    'scramble'    : _foursome,
    'better_ball' : _foursome,
    'irish_rumble': _foursome,
    #
    # **Shamble is drawn but not registered, and the reason is not this card.**
    # The packet lists it as the fourth game on this layout, and the layout
    # would serve it unchanged — but a shamble in this app is a TEAM PLAY
    # format, and `team_play` is a marker on `tournament.active_games` with no
    # `GameMeta` and no round-level slug. `primary_game(rnd)` can therefore
    # never return `shamble`, so a builder keyed on it is a branch nothing can
    # reach.
    #
    # Giving it a card needs the prior question answered first: what slug owns
    # a Team Play ROUND's lock screen. That is a Team Play decision, not a
    # foursome-formats one, and guessing it here would put a dead key in the
    # contract that reads as a shipped feature.
    # `services.live_activity_foursome.shamble_state` is written and tested
    # against the Team Play board, so registering it is one line on the day
    # that question is answered.
}

# Builders that need to know which slug selected them, because one card serves
# more than one game.
_SLUG_AWARE = {'match_18', 'fourball',
               'scramble_match', 'alternate_shot_match',
               'scramble', 'better_ball', 'irish_rumble'}

# slug -> the card `kind` its builder declares, where that differs from the
# slug. Only needed for a builder serving several games.
CARD_KIND = {'match_18': 'match', 'fourball': 'match',
             'scramble_match': 'match', 'alternate_shot_match': 'match',
             'oakmont_swat': 'nassau',
             'match_play': 'match',
             'nassau_nine': 'match',
             'six_point_scotch': 'match',
             'wolf_hammer': 'match',
             'solo_stroke': 'stroke_play', 'solo_nassau': 'nassau',
             'solo_match': 'match',
             'sequoya_threes': 'sequoya',
             'low_net_round': 'stroke_play',
             'tilt': 'stableford',
             'points_531': 'points',
             'scramble': 'foursome',
             'better_ball': 'foursome', 'irish_rumble': 'foursome'}

# Cards no client in the wild can draw yet.
#
# The Swift switches on `kind` and falls back to "Update Halved to follow this
# round here" for anything it does not know. That fallback is right for an
# activity ALREADY on a lock screen when a new card ships — it is NOT a licence
# to START one the installed app cannot render. Doing that turns "this game has
# no board" into a lock-screen nag pointing at an update that does not exist,
# which is strictly worse than the nothing it replaced.
#
# `survivor` is here from the day it was written, which is the intended shape:
# a card enters this set with its builder and leaves with its build.
#
# `match` shipped server-side on 2026-09-02 while the newest build was 2.7.1+26,
# whose known set is sixes/rabbit/nassau/skins — so every fourball and singles
# match raised the unsupported card on the current TestFlight.
#
# **A kind leaves this set in the same commit that bumps the build carrying its
# layout, and not before.** Until the client declares what it can draw (the
# durable fix — neither token model records a version today), this list is the
# only thing standing between a server deploy and every installed phone.
#
# It emptied at 2.8.0+27, the build that carries the sixes/rabbit/nassau/skins/
# match/survivor layouts. `sequoya` went in on the day its builder was written
# and left in the same commit that bumped the build carrying its layout —
# 2.8.1+32 — which is the intended shape, and the reason this set still exists
# rather than being deleted: the next card written before its build goes here.
#
# `banker` was that next card. It needed more of the client than Sequoya did —
# the kind string, two palette entries (gold for the role, amber for the
# counter) and a blue tone on the stroke ribbon — and it left in the same
# commit that bumped the build carrying them, 2.8.2+33. The set is empty again
# and stays here for the card after it.
# `stableford` is the first of five cards from the lock-screens bundle (Wolf,
# Points, Stableford, Stroke Play, Triple Cup). Each goes in here the day its
# builder is written and leaves in the commit that bumps the build carrying its
# Swift layout — which for these five matters more than usual: they are games
# that have NO card today, so an ungated kind would replace nothing at all with
# a lock-screen nag pointing at an update that does not exist.
# Empty as of 2.9.0+37, the build that draws all seven. They came off
# together because they went on together — the layouts landed across one
# stretch of work and no build carried any of them until this one.
# `foursome` is the next one, and it goes in the day its builder is written —
# which is the shape this set exists for. Scramble, Shamble, Better Ball and
# Irish Rumble have NO card today, so an ungated kind would replace nothing at
# all with a lock-screen nag pointing at an update that does not exist. It
# comes out in the commit that bumps the build carrying `FoursomeBoardView`,
# and not before.
# `annandale_friday` went in the day its builder was written (30 Oct 2026)
# and came out in 2.13.0+58, the build carrying its layout. Safe the same day:
# the game itself first ships in that build, so no installed phone can be
# playing one without the layout.
# `multi_skins` goes in the day its builder is written (12 Nov 2026): the game
# has NO card today, so an ungated kind would replace nothing at all with a
# lock-screen nag. It comes out in the commit that bumps the build carrying
# the kind in `known` (the Swift side already lists it, drawn by the shared
# board layout).
# `following` is the rows / summary card of services/live_activity_following.py;
# its layout lands in the next build. Empty otherwise as of 3.1.0+72 (8 Dec 2026). `foursome` had been left on the gate
# for months after its layout shipped (the Swift has drawn it since 2.9.x), and
# `multi_skins` came off with the first build carrying its layout — so Scramble,
# Shamble, Better Ball, Irish Rumble and Multi-Group Skins were building a
# state and never sending it.
UNSHIPPED_KINDS: set = {'following'}


def card_kind(slug: str) -> str:
    """The card a slug draws — usually itself."""
    return CARD_KIND.get(slug, slug)


def board_recipients(rnd) -> set:
    """User ids that should carry this round's board on their lock screen.

    Everyone the round is legitimately readable by, computed FORWARD from the
    round rather than by asking `round_for_reader` once per user — the caller
    is inside a scoring request and the candidate set is four golfers and a
    couple of watchers, while the set of users holding a start token is the
    whole app.

    Three ways in, matching the read rules exactly:
      * a golfer whose Player carries a linked user;
      * a golfer matched by verified phone (the cross-account link the rest of
        the friend model runs on — a friend added by name and number);
      * an invited watcher, likewise phone-matched.

    A watcher belongs here on purpose.  The board is the same string on every
    phone except the money line, and `foursome_for` already withholds that from
    anyone who is not playing.
    """
    from django.contrib.auth import get_user_model
    from accounts.phone import normalize
    from tournament.models import Watcher

    user_ids = set()
    phones   = set()

    # **One query for the whole round's roster, not one per golfer.** This
    # runs inside a SCORING request — every posted score reaches it — and the
    # loop walked `fs.memberships.all()` then touched `m.player` with no
    # select_related, so a 12-group cup spent ~50 queries here per score. The
    # docstring's "four golfers and a couple of watchers" is true of a casual
    # round and badly wrong of a cup.
    from tournament.models import FoursomeMembership
    for user_id, phone in (
        FoursomeMembership.objects
        .filter(foursome__round=rnd)
        .values_list('player__user_id', 'player__phone')
    ):
        if user_id:
            user_ids.add(user_id)
        if phone:
            p = normalize(phone)
            if p:
                phones.add(p)

    # A follower (`via_follow`) has ONE card for every golfer he follows, not
    # a card per round -- see services/live_activity_following.py.
    for w in Watcher.objects.filter(round=rnd, via_follow=False):
        p = normalize(w.phone or '')
        if p:
            phones.add(p)

    if phones:
        User = get_user_model()
        user_ids.update(
            User.objects.filter(phone__in=phones).values_list('id', flat=True))

    return user_ids


def round_has_board(rnd) -> bool:
    """True when this round's primary game has a lock-screen board at all.

    The cheap gate callers use before doing any work — `activity_state` is the
    authority and answers `{}` for anything it cannot build, but a caller
    sitting inside a scoring request wants to know without loading a foursome.

    Adding a game to the lock screen is a builder in BUILDERS and the matching
    `hasLiveActivity` flag on the client's catalog entry — nothing else needs
    to learn the list.
    """
    slug = primary_game(rnd)
    return slug in BUILDERS and card_kind(slug) not in UNSHIPPED_KINDS


def activity_state(rnd, user, *, final=False) -> dict:
    """The five slots for whoever owns this round, or ``{}``.

    ``{}`` means "nothing to show" and the app treats it as "do not start" —
    not a game with a card, no group running it, or nothing played yet.
    Deciding it here keeps the client from having to know which games qualify.
    """
    slug = primary_game(rnd)
    build = BUILDERS.get(slug)
    if build is None:
        return {}
    # Withheld rather than drawn badly — see UNSHIPPED_KINDS.
    if card_kind(slug) in UNSHIPPED_KINDS:
        return {}

    foursome, player_id = foursome_for(rnd, user, slug)
    if foursome is None:
        return {}

    if slug in _SLUG_AWARE:
        state = build(foursome, player_id, final=final, slug=slug)
    else:
        state = build(foursome, player_id, final=final)
    if not state:
        return {}
    # The discriminator rides on every state, so the Swift never has to infer
    # the layout from a string meant for a human.
    #
    # `setdefault`, not assignment: a builder serving several games declares
    # the CARD it draws, and the Swift should switch on that rather than learn
    # that two slugs mean one layout.
    state.setdefault('kind', slug)
    return state
