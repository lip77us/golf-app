"""
api/views.py
------------
All API views for the Golf App.

Endpoint map
~~~~~~~~~~~~
Auth
  POST   /api/auth/login/                  LoginView
  POST   /api/auth/logout/                 LogoutView
  GET    /api/auth/me/                     MeView

Reference data
  GET    /api/players/                     PlayerListView
  POST   /api/players/{id}/favorite/       PlayerFavoriteView
  DELETE /api/players/{id}/favorite/       PlayerFavoriteView
  GET    /api/tees/                        TeeListView

Tournaments
  GET    /api/tournaments/                 TournamentListView
  POST   /api/tournaments/                 TournamentListView
  GET    /api/tournaments/{id}/            TournamentDetailView

Rounds
  POST   /api/rounds/                      RoundCreateView
  GET    /api/rounds/{id}/                 RoundDetailView
  POST   /api/rounds/{id}/setup/           RoundSetupView

Foursomes & scoring
  GET    /api/foursomes/{id}/              FoursomeDetailView
  GET    /api/foursomes/{id}/scorecard/    ScorecardView
  POST   /api/foursomes/{id}/scores/       ScoreSubmitView

Leaderboard
  GET    /api/rounds/{id}/leaderboard/     LeaderboardView

Nassau game
  POST   /api/foursomes/{id}/nassau/setup/ NassauSetupView
  GET    /api/foursomes/{id}/nassau/       NassauResultView

Sixes game
  POST   /api/foursomes/{id}/sixes/setup/  SixesSetupView
  GET    /api/foursomes/{id}/sixes/        SixesResultView

Match Play
  GET    /api/foursomes/{id}/match-play/   MatchPlayResultView
"""

import logging
import re
from collections import defaultdict

from django.conf import settings
from django.contrib.auth import authenticate
from django.http import Http404, JsonResponse
from django.core.exceptions import ObjectDoesNotExist
from django.db import transaction
from django.shortcuts import get_object_or_404
from django.views.decorators.csrf import csrf_exempt

from rest_framework import status
from rest_framework.authtoken.models import Token
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework.permissions import AllowAny, IsAuthenticated

logger = logging.getLogger(__name__)

from accounts import otp as otp_service
from accounts.scoring_access import (
    foursome_for_scorer, foursome_for_reader, round_for_scorer, round_for_reader,
    tournament_for_reader, round_for_participant,
)
from accounts.scoping import (
    account_get_or_404,
    account_qs,
    IsAccountMember,
    IsAccountAdmin,
)
from core.models import (Player, Tee, Course, HandicapMode, GameType,
                         FavoriteGolfer)
from tournament.models import Tournament, Round, Foursome, FoursomeMembership
from scoring.models import HoleScore
from scoring.phantom import PhantomScoreProvider, get_algorithm, DEFAULT_ALGORITHM_ID
from services import game_settings

from .serializers import (
    SoloSetupSerializer,
    PlayerSerializer, PlayerCreateSerializer, TeeSerializer,
    TournamentSerializer, RoundSerializer, FoursomeSerializer,
    ScoreSubmitSerializer, RoundSetupSerializer,
    TournamentCreateSerializer, RoundCreateSerializer,
    NassauSetupSerializer, NassauPressSerializer,
    TripleNassauSetupSerializer, TripleNassauPressSerializer,
    AnnandaleFridaySetupSerializer, AnnandaleFridayPressSerializer,
    SixesSetupSerializer, CourseSerializer,
    Points531SetupSerializer, CasualRoundSummarySerializer,
    BetterBallSetupSerializer,
    HotSpotOrderSerializer, HotSpotSetupSerializer,
    IrishRumbleSetupSerializer, LowNetSetupSerializer,
    ThreePersonMatchSetupSerializer, MessageSerializer, VegasSetupSerializer,
    FourballSetupSerializer, HonorsSetupSerializer,
)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _recalculate_games(foursome: Foursome) -> None:
    """
    Run every active game calculator for the given foursome's round.
    Per-foursome games: skins, sixes, nassau, match_play.
    Per-round games:    stableford, pink_ball, low_net_round, irish_rumble, scramble.
    Safe to call after every score update — all calculators are idempotent.

    Active games resolution: union of round-level and foursome-level games.
    Round-level games (stableford, irish_rumble, pink_ball, stroke_play) apply
    to every foursome.  Per-foursome games (match_play, nassau, skins, sixes)
    are stored on the foursome itself.  Both sets must be recalculated so that
    a round combining e.g. match_play + irish_rumble correctly updates both.
    """
    round_obj    = foursome.round
    active_games = list(
        set(foursome.active_games or []) | set(round_obj.active_games or [])
    )

    # ---- Per-foursome ----
    if 'skins' in active_games:
        from services.skins import calculate_skins
        calculate_skins(foursome)

    if 'sixes' in active_games:
        from services.sixes import calculate_sixes
        calculate_sixes(foursome)

    # A foursome may hold more than one Nassau-family match (team Nassau +
    # Singles Match + Nassau Nine all share the NassauGame model, keyed by
    # game_type).  Recompute every configured match, driven off the rows so we
    # don't have to enumerate slugs here.
    if ('nassau' in active_games or 'nassau_nine' in active_games
            or 'match_18' in active_games):
        from services.nassau import calculate_all_nassau
        calculate_all_nassau(foursome)

    # Triple Nassau — a round-robin of three 1v1 Nassaus in its own container
    # (child rows are game_type triple_1/2/3, not enumerated above).
    if 'triple_nassau' in active_games or foursome.triple_nassau_games.exists():
        from services.triple_nassau import calculate_triple_nassau
        calculate_triple_nassau(foursome)

    # Annandale Friday — three better-ball Nassaus in their own container
    # (af_1/2/3). Keyed off the slug: its children are not 'nassau' rows, so
    # calculate_all_nassau above only reaches them when a plain Nassau is
    # also active, and must not be relied on to.
    if 'annandale_friday' in active_games:
        from services.annandale_friday import calculate_annandale_friday
        calculate_annandale_friday(foursome)

    # Tournament-level games (match_play, three_person_match) live on
    # tournament.active_games rather than the round or foursome, so they may
    # not appear in active_games even when a bracket/record exists.  Check
    # for a DB row as a reliable fallback — the setup views now also stamp
    # foursome.active_games so future setups don't need the fallback, but
    # existing rows created before that fix must still be handled.
    if 'match_play' in active_games or foursome.match_play_brackets.exists():
        # Route to the correct calculator based on bracket type.
        bracket = foursome.match_play_brackets.first()
        if bracket and bracket.bracket_type == 'cup_singles':
            from services.cup_singles import calculate_cup_singles
            calculate_cup_singles(foursome)
        else:
            from services.tournament_match_play import calculate_tournament_match_play
            calculate_tournament_match_play(foursome)

    # Non-cup casual singles (singles_nassau / singles_18) — use 1-v-1 18-hole
    # cup_singles bracket format so the leaderboard can show the same card as
    # Bandon Cup.  Auto-create the bracket on first score submission if needed.
    _casual_singles_key = (
        'singles_nassau' if 'singles_nassau' in active_games else
        'singles_18'     if 'singles_18'     in active_games else
        None
    )
    if _casual_singles_key and 'match_play' not in active_games:
        _is_cup_fs = False
        try:
            _ = foursome.ryder_cup_foursome_config
            _is_cup_fs = True
        except Exception:
            pass
        if not _is_cup_fs:
            from services.cup_singles import setup_cup_singles, calculate_cup_singles
            if not foursome.match_play_brackets.filter(bracket_type='cup_singles').exists():
                try:
                    setup_cup_singles(foursome, None, None, singles_matchups=[])
                except (ValueError, Exception):
                    pass
            calculate_cup_singles(foursome)

    if 'points_531' in active_games:
        from services.points_531 import calculate_points_531
        calculate_points_531(foursome)

    if 'honors' in active_games:
        from services.honors import calculate_honors
        calculate_honors(foursome)

    if 'vegas' in active_games:
        from services.vegas import calculate_vegas
        calculate_vegas(foursome)

    if {'fourball', 'scramble_match', 'alternate_shot_match'} & set(active_games):
        from services.fourball import calculate_fourball
        calculate_fourball(foursome)

    if 'wolf' in active_games:
        from services.wolf import calculate_wolf
        calculate_wolf(foursome)

    if 'rabbit' in active_games:
        from services.rabbit import calculate_rabbit
        calculate_rabbit(foursome)

    if 'survivor' in active_games:
        from services.survivor import calculate_survivor
        calculate_survivor(foursome)

    from games.models import ThreePersonMatch as _TPM
    _tpm_in_games = 'three_person_match' in active_games
    _tpm_exists   = _TPM.objects.filter(foursome=foursome).exists()
    if _tpm_in_games or _tpm_exists:
        from services.three_person_match import calculate_three_person_match
        calculate_three_person_match(foursome)

    # ---- Per-round ----
    # Recompute every Multi-Skins pool this round feeds — the one it hosts
    # AND any cross-round pool it's LINKED into (docs/multi-skins-cross-round.md),
    # even when this round's own active_games doesn't list multi_skins.
    from services.multi_skins import recalc_pools_for_round
    recalc_pools_for_round(round_obj)

    # Stableford standings are computed on the fly (config-aware) in
    # stableford_summary() below — no persisted recompute needed here.

    if 'pink_ball' in active_games:
        from services.red_ball import calculate_red_ball
        calculate_red_ball(round_obj)

    if 'irish_rumble' in active_games:
        from services.irish_rumble import calculate_irish_rumble
        calculate_irish_rumble(round_obj)

    if 'hot_spot' in active_games:
        from services.hot_spot import calculate_hot_spot
        calculate_hot_spot(round_obj)

    # **40 Balls has no recalc step.** The counts ARE the data — the group
    # chose them — and the card is derived from them and the scores at read
    # time. There is nothing stored that a new score could invalidate.

    if 'better_ball' in active_games:
        from services.better_ball import calculate_better_ball
        calculate_better_ball(round_obj)

    if 'scramble' in active_games:
        from services.scramble import calculate_scramble
        calculate_scramble(round_obj)

    if 'quota_nassau' in active_games:
        from services.quota_nassau import calculate_quota_nassau
        calculate_quota_nassau(foursome)

    if 'triple_cup' in active_games:
        from services.triple_cup import calculate_triple_cup
        calculate_triple_cup(foursome)

    # ── Ryder Cup points ───────────────────────────────────────────────────────
    # Auto-recalculate cup points whenever any game result changes so the
    # scoreboard stays current without requiring a manual trigger.
    try:
        _ = round_obj.ryder_cup_config   # raises DoesNotExist for non-cup rounds
        from services.ryder_cup import calculate_ryder_cup_points
        calculate_ryder_cup_points(round_obj)
    except Exception:
        pass  # not a cup round — skip silently

    # ── Lock screen ────────────────────────────────────────────────────────────
    # The board moves for all four golfers when any one of them posts, so the
    # push goes out from here rather than from the phone that scored — that
    # phone is the only one that already knows.
    #
    # Sent only to rounds with an activity registered, which is why this costs
    # nothing on the rounds that never raised one.  Swallowed whole: a stale
    # lock screen is a nuisance, a failed scoring request is not.
    #
    # Gated on the REGISTRY, not on a hardcoded slug: this read `'sixes' in
    # active_games` while the registry had been building Rabbit / Nassau /
    # Skins boards all along, so those rounds could raise a card and then never
    # receive a single update — a board frozen on hole 1, which reads as broken
    # rather than absent.
    _push_lock_screen(round_obj)


def _push_lock_screen(round_obj) -> None:
    """Send the round's Live Activity, if it has one.

    Extracted from `_recalculate_games` because **not every change a card must
    show is a score.** Banker's hole is declared before it is played — a
    maximum, three bets, a lock, a double, the banker's counter — and every one
    of those moves the money on the card. Riding only on the scoring path left
    the lock screen showing what was at risk while the phone already knew the
    result, and left a counter-double (the one event in that game where a
    golfer's money changes without his knowledge) invisible until somebody
    posted a score.
    """
    from services.live_activity_registry import round_has_board
    if round_has_board(round_obj):
        def _push():
            try:
                from services.live_activity_android import push_round_android
                from services.live_activity_push import (
                    push_round, push_start_to_absent)
                # Update the cards that exist, then raise one on every phone
                # that has not got one — the non-scoring golfers and any
                # watcher. Order matters only in that the start push reads the
                # registered-token table to know who to skip.
                push_round(round_obj)
                push_start_to_absent(round_obj)
                # The followers' ONE card, however many golfers they follow.
                from services.live_activity_following import push_followers
                push_followers(round_obj)
                # Android has no Live Activity, so its board is a notification
                # that rewrites itself in place. Same state, same recipients,
                # different surface — and off unless ANDROID_BOARD is set.
                push_round_android(round_obj)
            except Exception:
                logger.exception('live activity push failed for round %s',
                                 round_obj.id)

        # on_commit, not a bare call.  A try/except is NOT enough protection
        # here: this runs inside the scoring transaction, and Postgres aborts
        # the whole transaction on the first failed statement — so catching the
        # error in Python still leaves every later query failing with
        # InFailedSqlTransaction.  A missing table in the lock-screen code
        # would take the score post down with it.
        #
        # Deferring past the commit makes that structurally impossible, and is
        # more correct anyway: nothing should announce a board built from
        # scores that might still roll back.
        # on_commit defers past the commit; `run_off_request` takes it out of
        # the request thread as well. Both are needed: the first stops a board
        # being announced from scores that might roll back, the second stops
        # the scorer waiting on Apple before his score is acknowledged.
        from django.db import transaction as _txn
        from services.offload import run_off_request
        _txn.on_commit(
            lambda: run_off_request(_push, label=f'board push r{round_obj.id}'))


def _build_scorecard(foursome: Foursome) -> dict:
    """Build the scorecard dict for a foursome."""
    memberships  = list(foursome.memberships.select_related('player', 'tee').all())
    real_members = [m for m in memberships if not m.player.is_phantom]

    # Hole metadata (par, stroke_index, yards) lives on Tee.holes, not on
    # Course. Round has no direct FK to Tee, so use a representative Tee from
    # the memberships. Par and stroke_index are typically identical across
    # tees at the same course; yardage will reflect the chosen membership's tee.
    first_with_tee = next((m for m in memberships if m.tee_id), None)
    if first_with_tee is None:
        return {
            'foursome_id' : foursome.id,
            'group_number': foursome.group_number,
            'holes'       : [],
            'totals'      : [],
        }
    tee = first_with_tee.tee

    # Partial-round-aware stroke allocator, built once (predicting strokes on
    # unplayed holes below would otherwise rebuild it per cell = N+1).
    from scoring.handicap import make_strokes_fn
    strokes_fn = make_strokes_fn(foursome)

    score_map = {}
    for hs in HoleScore.objects.filter(foursome=foursome).select_related('player'):
        score_map[(hs.player_id, hs.hole_number)] = hs

    holes_out = []
    for hole_dict in sorted(tee.holes, key=lambda h: h['number']):
        hole_num     = hole_dict['number']
        stroke_index = hole_dict.get('stroke_index', 18)
        scores_for_hole = []
        for m in real_members:
            hs = score_map.get((m.player_id, hole_num))
            # For unplayed holes we predict handicap_strokes from the player's
            # OWN tee SI (can differ from the representative tee's SI on
            # courses with separate men's/women's allocations).
            if m.tee_id is not None:
                m_hole_info = m.tee.hole(hole_num)
                m_si        = m_hole_info.get('stroke_index', stroke_index)
                m_par       = m_hole_info.get('par', hole_dict.get('par', 4))
                m_yards     = m_hole_info.get('yards')
            else:
                m_si    = stroke_index
                m_par   = hole_dict.get('par', 4)
                m_yards = hole_dict.get('yards')
            scores_for_hole.append({
                'player_id'        : m.player_id,
                'player_name'      : m.player.name,
                'hole_number'      : hole_num,
                # THIS PLAYER'S OWN tee attributes on this hole — needed on
                # the client for mixed men's/women's foursomes where par,
                # yards, and SI commonly differ by tee.  The shared
                # `hole.par/yards/stroke_index` reflect only the first
                # player's tee, so without these the hole header shows
                # one player's numbers for everyone.
                'stroke_index'     : m_si,
                'par'              : m_par,
                'yards'            : m_yards,
                'gross_score'      : hs.gross_score       if hs else None,
                'handicap_strokes' : hs.handicap_strokes  if hs
                                     else (strokes_fn(m.playing_handicap, m.tee, hole_num)
                                           if m.tee_id is not None else 0),
                'net_score'        : hs.net_score         if hs else None,
                'stableford_points': hs.stableford_points if hs else None,
            })
        holes_out.append({
            'hole_number' : hole_num,
            'par'         : hole_dict['par'],
            'stroke_index': stroke_index,
            'yards'       : hole_dict.get('yards'),
            'scores'      : scores_for_hole,
        })

    # Inject phantom hole scores
    if foursome.has_phantom:
        from scoring.phantom import CROSS_FOURSOME_ALGORITHM_ID
        provider = PhantomScoreProvider(foursome)
        if provider.has_phantom:
            phantom_gross = provider.phantom_gross_scores()

            # For cross-foursome phantoms, include the phantom as a regular
            # score entry in each hole's `scores` list so the Flutter client
            # can detect when their score has arrived and block hole
            # submission accordingly.
            if provider.is_cross_foursome:
                phantom_m = foursome.memberships.filter(
                    player__is_phantom=True
                ).select_related('player', 'tee').first()
                if phantom_m:
                    phantom_si_map = {}
                    if phantom_m.tee_id:
                        for hd in phantom_m.tee.holes:
                            phantom_si_map[hd['number']] = hd.get('stroke_index', 18)

                    for h in holes_out:
                        hole_num   = h['hole_number']
                        gross      = phantom_gross.get(hole_num)
                        ph_si      = phantom_si_map.get(hole_num, 18)
                        ph_strokes = phantom_m.handicap_strokes_on_hole(ph_si, hole_num)
                        h['scores'].append({
                            'player_id'        : phantom_m.player_id,
                            'player_name'      : phantom_m.player.name,
                            'hole_number'      : hole_num,
                            'stroke_index'     : ph_si,
                            'par'              : h['par'],
                            'yards'            : None,
                            'gross_score'      : gross,
                            'handicap_strokes' : ph_strokes,
                            'net_score'        : (gross - ph_strokes) if gross is not None else None,
                            'stableford_points': None,
                            'is_phantom'       : True,
                        })
                        if hole_num in phantom_gross:
                            h['phantom'] = {
                                'gross_score'             : phantom_gross[hole_num],
                                'is_phantom'              : True,
                                'phantom_source_player_id': provider.get_source_player_id(hole_num),
                            }
            else:
                # Intra-foursome phantom: legacy h['phantom'] only
                for h in holes_out:
                    hole_num = h['hole_number']
                    if hole_num in phantom_gross:
                        h['phantom'] = {
                            'gross_score'             : phantom_gross[hole_num],
                            'is_phantom'              : True,
                            'phantom_source_player_id': provider.get_source_player_id(hole_num),
                        }

    totals = []
    for m in real_members:
        fg = bg = fn = bn = sf = 0
        for (pid, hnum), hs in score_map.items():
            if pid != m.player_id or hs.gross_score is None:
                continue
            if 1 <= hnum <= 9:
                fg += hs.gross_score or 0
                fn += hs.net_score   or 0
            else:
                bg += hs.gross_score or 0
                bn += hs.net_score   or 0
            sf += hs.stableford_points or 0
        totals.append({
            'player_id'       : m.player_id,
            'name'            : m.player.name,
            'front_gross'     : fg,
            'back_gross'      : bg,
            'total_gross'     : fg + bg,
            'front_net'       : fn,
            'back_net'        : bn,
            'total_net'       : fn + bn,
            'total_stableford': sf,
        })

    out = {
        'foursome_id' : foursome.id,
        'group_number': foursome.group_number,
        'holes'       : holes_out,
        'totals'      : totals,
        # The public page for this group's scorecard. Built here rather than
        # in the client because the server already owns share-URL shape (see
        # the watcher invite's watch_url) and the client has no base for it.
        'share_url'   : _scorecard_share_url(foursome),
    }

    # Where each golfer stands in the FIELD — the standing row's place, on an
    # individual-play STROKE tournament.
    #
    # **It rides the scorecard because the scorecard is what gets refetched.**
    # The round payload is loaded once on the way in, so a place hung off that
    # would be stale by the 3rd hole; this call already runs after every save,
    # which is exactly when a place changes.
    #
    # Gated rather than universal: a casual round's field IS the foursome, so
    # the row works it out on the card it already holds, and a tournament is
    # the only shape where the whole field has to be ranked to answer.
    # Stableford scoring has its own round-level summary and its own row.
    tournament = foursome.round.tournament
    if tournament is not None and tournament.is_individual_play:
        method = getattr(tournament, 'scoring_method', 'stroke') or 'stroke'
        if method == 'tilt':
            from services.tilt import field_standing as _tilt_field_standing
            rows = _tilt_field_standing(foursome.round)
        elif method == 'stableford':
            # This ROUND's points, which is what the board the pill opens
            # now shows. The championship total is a different number on a
            # different screen; quoting it here would be two answers to one
            # question on a multi-round event.
            from services.stableford import (
                field_standing as _stableford_field_standing,
            )
            rows = _stableford_field_standing(foursome.round)
        else:
            from services.low_net_round import field_standing as _ln_standing
            rows = _ln_standing(foursome.round)
        out['field_standing'] = {str(pid): v for pid, v in rows.items()}
        # **Which handicap this round is actually scored on.**
        #
        # `Round.handicap_mode` / `net_percent` are the ROUND's own defaults
        # and are not written from the tournament at creation — they read
        # net/100 on an event the TD set to gross or to 90%. The card's
        # stroke dots would then be drawn off a handicap nobody is playing.
        # Individual-play scoring is set once on the tournament and read back
        # everywhere, so it is read back here too; on Stableford the
        # championship config governs, which is the same resolver its points
        # come from.
        _h_mode, _h_pct = tournament.handicap_mode, tournament.net_percent
        if method in ('stableford', 'tilt'):
            if method == 'tilt':
                from services.tilt import governing_config
            else:
                from services.stableford import governing_config
            _cfg = governing_config(foursome.round)
            if _cfg is not None:
                _h_mode, _h_pct = _cfg.handicap_mode, _cfg.net_percent
        out['scoring'] = {
            'method'       : method,
            'handicap_mode': _h_mode,
            'net_percent'  : _h_pct,
        }
    return out


def _scorecard_share_url(foursome) -> str:
    token = getattr(foursome.round, 'watch_token', '') or ''
    if not token:
        return ''
    base = getattr(settings, 'PUBLIC_BASE_URL', '').rstrip('/')
    return f'{base}/watch/{token}/scorecard/?g={foursome.group_number}'


#: The three solo variants. One engine, one config and one leaderboard block
#: (`games['solo']`), so the slugs themselves never become tabs.
_SOLO_GAMES = frozenset({'solo_stroke', 'solo_nassau', 'solo_match'})


def _build_leaderboard(round_obj: Round) -> dict:
    """Call each active game's summary and return a dict keyed by game type."""
    active_games = round_obj.active_games or []
    foursomes    = list(round_obj.foursomes.all())
    games        = {}

    if 'skins' in active_games:
        from services.skins import skins_summary
        games['skins'] = {
            'label'   : 'Skins',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': skins_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'spots' in active_games:
        from services.spots import spots_summary
        games['spots'] = {
            'label'   : 'Spots',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': spots_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'six_point_scotch' in active_games:
        from services.six_point_scotch import scotch_summary
        games['six_point_scotch'] = {
            'label'   : 'Six Point Scotch',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': _sum}
                for fs in foursomes
                for _sum in [scotch_summary(fs)] if _sum is not None
            ],
        }

    if 'wolf_hammer' in active_games:
        from services.wolf_hammer import wolf_hammer_summary
        games['wolf_hammer'] = {
            'label'   : 'Wolf Hammer',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': _sum}
                for fs in foursomes
                for _sum in [wolf_hammer_summary(fs)] if _sum is not None
            ],
        }

    if 'poker_golf' in active_games:
        from services.poker_golf import poker_golf_summary
        games['poker_golf'] = {
            'label'   : 'Poker Golf',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': poker_golf_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'multi_skins' in active_games:
        from services.multi_skins import multi_skins_summary
        games['multi_skins'] = {
            'label': 'Multi-Group Skins',
            **multi_skins_summary(round_obj),
        }
    else:
        # Cross-round pool: if this round is LINKED into a pool hosted
        # elsewhere, surface that pool's summary here too so linked-foursome
        # members see the tab (visibility-generous, docs/multi-skins-cross-round.md).
        from games.models import MultiSkinsLinkedRound
        _lr = (MultiSkinsLinkedRound.objects
               .filter(round=round_obj).select_related('game').first())
        if _lr is not None:
            from services.multi_skins import _summary_for_game
            games['multi_skins'] = {
                'label'         : 'Multi-Group Skins',
                'host_round_id' : _lr.game.round_id,
                **_summary_for_game(_lr.game),
            }

    # A round inside an individual-play STABLEFORD tournament carries no
    # `active_games` of its own — the game is the TOURNAMENT's — so this board
    # drew a stroke-play tab and no points at all, on the one competition
    # being played. Reported 23 Sep 2026: *I don't see the stableford points
    # anywhere.* `stableford_summary` resolves the governing config, so the
    # tab is scored on the TD's table rather than a hardcoded scale.
    _t = round_obj.tournament
    _tournament_stableford = (
        _t is not None and _t.is_individual_play
        and (getattr(_t, 'scoring_method', 'stroke') or 'stroke') == 'stableford')
    if 'stableford' in active_games or _tournament_stableford:
        from services.stableford import stableford_summary
        games['stableford'] = {
            'label': 'Stableford',
            **stableford_summary(round_obj),
        }

    if 'tilt' in active_games or (
            _t is not None and _t.is_individual_play
            and (getattr(_t, 'scoring_method', 'stroke') or 'stroke') == 'tilt'):
        from services.tilt import tilt_summary
        games['tilt'] = {'label': 'Tilt', **tilt_summary(round_obj)}

    if 'pink_ball' in active_games:
        from services.red_ball import red_ball_summary
        games['pink_ball'] = {
            'label': 'Pink Ball',
            **red_ball_summary(round_obj),
        }

    # SWAT is scored by teams and has its own detail tab, so it gets no
    # per-golfer Stroke Play tab even when stroke play is among its games.
    _swat = 'oakmont_swat' in active_games
    if 'low_net_round' in active_games and not _swat:
        from services.low_net_round import low_net_round_summary
        games['low_net_round'] = {
            'label': 'Stroke Play',
            **low_net_round_summary(round_obj),
        }
    elif not _swat and not ({'triple_cup', 'scramble'} & set(active_games)) \
            and not _SOLO_GAMES & set(active_games) \
            and not _is_team_play_round(round_obj):
        # Every individual-ball round (casual OR tournament) gets a Low Net
        # "scores" tab — it's the only place to see each player's actual score,
        # even in a points-only game like Stableford. Excluded for team-ball
        # formats, where a per-golfer stroke total is not a score anybody
        # played: Triple Cup alt-shot, Scramble, and Foursome Play.
        #
        # Foursome Play needs saying for both its formats. A scramble has no
        # per-golfer ball at all. A shamble does, but the competition is the
        # team's counted best-N off a format allowance — ranking the four
        # individually invents a contest nobody entered.
        from services.low_net_round import low_net_round_summary
        games['low_net_round'] = {
            'label': 'Stroke Play',
            **low_net_round_summary(round_obj),
        }

    if 'irish_rumble' in active_games:
        from services.irish_rumble import irish_rumble_summary
        from tournament.models import RyderCupIrishRumblePairing
        # Check for cup-mode Irish Rumble (head-to-head pairings between
        # foursomes from opposing teams).  If pairings exist we display the
        # matchup results instead of the standard segment-ranking table.
        cup_ir_pairings = []
        try:
            rc = round_obj.ryder_cup_config
            cup_ir_pairings = list(
                RyderCupIrishRumblePairing.objects
                .filter(round_config=rc)
                .select_related('foursome_a', 'foursome_b', 'team_a', 'team_b')
            )
        except Exception:
            pass
        if cup_ir_pairings:
            pairings_out = []
            for p in cup_ir_pairings:
                pairings_out.append({
                    'foursome_a_id'  : p.foursome_a_id,
                    'group_a'        : p.foursome_a.group_number,
                    'team_a'         : p.team_a.name   if p.team_a else '',
                    'team_a_colour'  : p.team_a.colour if p.team_a else '',
                    'foursome_b_id'  : p.foursome_b_id,
                    'group_b'        : p.foursome_b.group_number,
                    'team_b'         : p.team_b.name   if p.team_b else '',
                    'team_b_colour'  : p.team_b.colour if p.team_b else '',
                    'front9_result'  : p.front9_result,
                    'back9_result'   : p.back9_result,
                    'overall_result' : p.overall_result,
                })
            games['irish_rumble'] = {
                'label'   : 'Irish Rumble',
                'is_cup'  : True,
                'pairings': pairings_out,
            }
        else:
            summary = irish_rumble_summary(round_obj)
            # For cup rounds, remove non-IR foursomes from the rankings so
            # that groups playing Singles / Quota Nassau / etc. don't appear
            # on the Irish Rumble leaderboard tab.
            ir_groups = set()
            for fs in foursomes:
                try:
                    if fs.ryder_cup_foursome_config.game_type == GameType.IRISH_RUMBLE:
                        ir_groups.add(fs.display_name)
                except Exception:
                    pass
            if ir_groups:
                for seg in summary.get('segments', []):
                    seg['results'] = [
                        r for r in seg.get('results', [])
                        if r.get('group') in ir_groups
                    ]
                summary['overall'] = [
                    r for r in summary.get('overall', [])
                    if r.get('group') in ir_groups
                ]
            games['irish_rumble'] = {
                'label': 'Irish Rumble',
                **summary,
            }

    if 'forty_balls' in active_games:
        from services.forty_balls import forty_balls_summary
        summary = forty_balls_summary(round_obj)
        if summary:
            games['forty_balls'] = {'label': '40 Balls', **summary}

    if 'oakmont_swat' in active_games:
        from services.swat import swat_summary
        summary = swat_summary(round_obj)
        if summary:
            games['oakmont_swat'] = {'label': 'SWAT', **summary}
            # The Gross tab reads the same block, so the two cannot disagree.
            games['oakmont_swat_gross'] = {'label': 'SWAT Detail', **summary}

    if 'better_ball' in active_games:
        # **The label is the game's own name**, not the slug's — the app titles
        # it from the ball count (`Best 2 of 4`) and a TD may have renamed it,
        # and a board headed `Better Ball` above rows counting two nets would
        # be the one surface disagreeing with every other.
        from services.better_ball import better_ball_summary
        summary = better_ball_summary(round_obj)
        games['better_ball'] = {
            'label': summary.get('name') or 'Better Ball',
            **summary,
        }

    if 'hot_spot' in active_games:
        from services.hot_spot import hot_spot_summary
        games['hot_spot'] = {
            'label': 'Hot Seat',
            **hot_spot_summary(round_obj),
        }

    # **Solo is one block for all three variants.** They are one engine and one
    # config; the variant decides which reading rides along, and the label is
    # the game's own name so the tab reads "Nassau", not "Solo".
    if any(g in active_games for g in
           ('solo_stroke', 'solo_nassau', 'solo_match')):
        from services.solo import solo_summary
        summary = solo_summary(round_obj)
        if summary.get('configured'):
            games['solo'] = {'label': summary['label'], **summary}

    if 'scramble' in active_games:
        from services.scramble import scramble_summary
        games['scramble'] = {
            'label'  : 'Scramble',
            'results': scramble_summary(round_obj),
        }

    if 'sixes' in active_games:
        from services.sixes import sixes_summary
        games['sixes'] = {
            'label'   : 'Sixes',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': sixes_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'triple_cup' in active_games:
        from services.triple_cup import (triple_cup_summary,
                                         triple_cup_board)
        games['triple_cup'] = {
            'label'   : 'One Round Ryder Cup',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 # tee_time + player_ids let the Cup Detail tab float the
                 # viewer's own group to the top and order the rest by start
                 # time (computing the summary once via the single-item loop).
                 'tee_time': fs.tee_time.strftime('%H:%M') if fs.tee_time else None,
                 'player_ids': list(
                     fs.memberships.values_list('player_id', flat=True)),
                 'summary': _tcs,
                 # What `TripleCupBoard` draws: the cup, the matches and the
                 # money, composed by the writer the score-entry tray uses.
                 'board': triple_cup_board(fs, _tcs)}
                for fs in foursomes
                for _tcs in (triple_cup_summary(fs),)
                if _tcs is not None
            ],
        }

    # A foursome can hold more than one Nassau-family match (team Nassau +
    # Singles Match + Nassau Nine), each a NassauGame row keyed by game_type.
    # Emit one leaderboard block/tab per configured type — driven off the rows,
    # so it works whether or not the client has split match_18 into its own
    # active_games slug yet.
    from services.nassau import nassau_summary
    for _gt, _label in (('nassau',      'Four Ball'),
                        ('match_18',    'Singles Match'),
                        ('nassau_nine', 'Nassau Nine')):
        nassau_groups = []
        for fs in foursomes:
            # For cup rounds, skip foursomes assigned to a different game type.
            cup_cfg = None
            if _gt == 'nassau':
                try:
                    cup_cfg = fs.ryder_cup_foursome_config
                    if cup_cfg.game_type != GameType.NASSAU:
                        continue  # Skip; plays singles/IR/skins/etc.
                except Exception:
                    cup_cfg = None  # Not a cup foursome — include normally

            summary = nassau_summary(fs, _gt)
            if summary is None:
                continue  # this foursome isn't playing this match type

            group_entry = {
                'foursome_id' : fs.id,
                'group_number': fs.group_number,
                'summary'     : summary,
            }
            # Augment with cup metadata if this is a cup nassau match
            if cup_cfg is not None:
                t1 = cup_cfg.team1
                t2 = cup_cfg.team2
                group_entry['is_cup_match']     = True
                group_entry['cup_point_value']  = float(cup_cfg.point_value)
                group_entry['team1_name']       = t1.name             if t1 else ''
                group_entry['team2_name']       = t2.name             if t2 else ''
                group_entry['team1_colour']     = (t1.colour or 'Red')  if t1 else 'Red'
                group_entry['team2_colour']     = (t2.colour or 'Blue') if t2 else 'Blue'
            nassau_groups.append(group_entry)
        if nassau_groups:
            games[_gt] = {'label': _label, 'by_group': nassau_groups}

    # Quota Nassau — also check per-foursome active_games for cup rounds
    _qn_active = 'quota_nassau' in active_games or any(
        'quota_nassau' in (fs.active_games or []) for fs in foursomes
    )
    if _qn_active:
        from services.quota_nassau import quota_nassau_summary
        quota_groups = []
        for fs in foursomes:
            cup_cfg = None
            try:
                cup_cfg = fs.ryder_cup_foursome_config
                if cup_cfg.game_type != GameType.QUOTA_NASSAU:
                    continue   # skip foursomes assigned to a different cup game
            except Exception:
                pass  # not a cup foursome — include (casual Quota Nassau TBD)

            summary = quota_nassau_summary(fs)
            entry = {
                'foursome_id' : fs.id,
                'group_number': fs.group_number,
                'summary'     : summary,
            }
            if cup_cfg is not None:
                t1 = cup_cfg.team1
                t2 = cup_cfg.team2
                entry['is_cup_match']    = True
                entry['cup_point_value'] = float(cup_cfg.point_value)
                entry['team1_name']      = t1.name   if t1 else ''
                entry['team2_name']      = t2.name   if t2 else ''
                entry['team1_colour']    = (t1.colour or 'Red')  if t1 else 'Red'
                entry['team2_colour']    = (t2.colour or 'Blue') if t2 else 'Blue'
            quota_groups.append(entry)
        if quota_groups:
            games['quota_nassau'] = {
                'label'   : 'Quota Nassau',
                'by_group': quota_groups,
            }

    # Triple Nassau — round-robin of three 1v1 Nassaus (one container/foursome).
    _tn_active = 'triple_nassau' in active_games or any(
        'triple_nassau' in (fs.active_games or []) for fs in foursomes
    )
    if _tn_active:
        from services.triple_nassau import triple_nassau_summary
        tn_groups = []
        for fs in foursomes:
            summary = triple_nassau_summary(fs)
            if summary is None:
                continue
            tn_groups.append({
                'foursome_id' : fs.id,
                'group_number': fs.group_number,
                'summary'     : summary,
            })
        if tn_groups:
            games['triple_nassau'] = {
                'label'   : 'Triple Nassau',
                'by_group': tn_groups,
            }

    # Annandale Friday — three better-ball Nassaus for a group of 5 or 6.
    _af_active = 'annandale_friday' in active_games or any(
        'annandale_friday' in (fs.active_games or []) for fs in foursomes
    )
    if _af_active:
        from services.annandale_friday import annandale_friday_summary
        af_groups = []
        for fs in foursomes:
            summary = annandale_friday_summary(fs)
            if summary is None:
                continue
            from services.annandale_friday import settings_chips
            af_groups.append({
                'foursome_id' : fs.id,
                'group_number': fs.group_number,
                'summary'     : summary,
                # Stated here, stakes included — `game_settings.attach`
                # never replaces a group's own chips.
                'settings'    : settings_chips(summary),
            })
        if af_groups:
            games['annandale_friday'] = {
                'label'   : 'Annandale Friday',
                'by_group': af_groups,
            }

    # Cup singles rounds store 'singles_18' or 'singles_nassau' in per-foursome
    # active_games rather than 'match_play' at the round level.  Trigger the
    # match_play / cup_singles processing block whenever any of these keys are
    # present, either on the round or on any of its foursomes.
    _all_fs_games = set()
    for _fs in foursomes:
        _all_fs_games.update(_fs.active_games or [])
    _mp_or_singles_active = (
        'match_play'     in active_games or
        'singles_18'     in active_games or
        'singles_nassau' in active_games or
        'singles_18'     in _all_fs_games or
        'singles_nassau' in _all_fs_games
    )
    if _mp_or_singles_active:
        from services.tournament_match_play import tournament_match_play_summary
        from services.cup_singles import cup_singles_summary
        from games.models import ThreePersonMatch as _TPM
        tpm_fs_ids = set(
            _TPM.objects
            .filter(foursome__round=round_obj)
            .values_list('foursome_id', flat=True)
        )
        mp_groups              = []
        singles_nassau_groups  = []   # cup_singles Nassau (cup rounds)
        singles_18_groups      = []   # cup_singles 18-hole (cup rounds)
        casual_sng_groups      = {}   # 'singles_nassau' | 'singles_18' → list
        for fs in foursomes:
            if fs.id in tpm_fs_ids:
                continue  # 3-person group plays 5-3-1, not bracket match play
            # For cup rounds, route each foursome to the correct section based
            # on its assigned game type.  Non-cup foursomes go to match_play
            # or casual singles depending on their active games.
            cup_game_type = None
            cup_cfg       = None
            try:
                cup_cfg       = fs.ryder_cup_foursome_config
                cup_game_type = cup_cfg.game_type
            except Exception:
                pass

            if cup_game_type in (GameType.SINGLES_NASSAU, GameType.SINGLES_18) and cup_cfg is not None:
                # Cup singles — route Nassau and 18-hole into separate buckets
                s = cup_singles_summary(fs)
                group_entry = {
                    'foursome_id'    : fs.id,
                    'group_number'   : fs.group_number,
                    'summary'        : s,
                    'is_cup_match'   : True,
                    'cup_point_value': float(cup_cfg.point_value),
                    'team1_name'     : cup_cfg.team1.name if cup_cfg.team1 else '',
                    'team2_name'     : cup_cfg.team2.name if cup_cfg.team2 else '',
                    'team1_colour'   : (cup_cfg.team1.colour or 'Red')  if cup_cfg.team1 else 'Red',
                    'team2_colour'   : (cup_cfg.team2.colour or 'Blue') if cup_cfg.team2 else 'Blue',
                }
                if cup_game_type == GameType.SINGLES_NASSAU:
                    singles_nassau_groups.append(group_entry)
                else:
                    singles_18_groups.append(group_entry)
            elif cup_game_type is not None:
                # Cup foursome playing a different game (Nassau, Irish Rumble,
                # Skins …) — skip; it will appear in its own section.
                continue
            else:
                # Non-cup foursome: check for casual singles games first.
                _fs_all = set(round_obj.active_games or []) | set(fs.active_games or [])
                _sng_key = (
                    'singles_nassau' if 'singles_nassau' in _fs_all else
                    'singles_18'     if 'singles_18'     in _fs_all else
                    None
                )
                if _sng_key and 'match_play' not in _fs_all:
                    # Try cup_singles bracket (auto-created by _recalculate_games)
                    s = cup_singles_summary(fs)
                    if s is not None:
                        casual_sng_groups.setdefault(_sng_key, []).append({
                            'foursome_id' : fs.id,
                            'group_number': fs.group_number,
                            'summary'     : s,
                            'is_cup_match': False,
                        })
                    else:
                        # Bracket not built yet — fall back to tournament view
                        s = tournament_match_play_summary(fs)
                        mp_groups.append({
                            'foursome_id' : fs.id,
                            'group_number': fs.group_number,
                            'summary'     : s,
                        })
                else:
                    # Regular tournament match play (non-cup, non-singles)
                    s = tournament_match_play_summary(fs)
                    mp_groups.append({
                        'foursome_id' : fs.id,
                        'group_number': fs.group_number,
                        'summary'     : s,
                    })

        if mp_groups:
            games['match_play'] = {'label': 'Mini Singles Bracket', 'by_group': mp_groups}
        if singles_nassau_groups:
            games['cup_singles'] = {'label': 'Singles', 'by_group': singles_nassau_groups}
        if singles_18_groups:
            games['cup_singles_18'] = {'label': 'Singles-18', 'by_group': singles_18_groups}
        for _sng_key, _sng_grps in casual_sng_groups.items():
            _lbl = 'Singles Nassau' if _sng_key == 'singles_nassau' else '18-Hole Singles'
            games[_sng_key] = {'label': _lbl, 'by_group': _sng_grps}

    # Three-Person Match — always include when any foursome has one configured,
    # even if 'three_person_match' is not explicitly in round.active_games.
    from games.models import ThreePersonMatch as _TPM
    tpm_qs = (
        _TPM.objects
        .filter(foursome__round=round_obj)
        .select_related('foursome')
    )
    if tpm_qs.exists():
        from services.three_person_match import three_person_match_summary
        games['three_person_match'] = {
            # The same game the setup and the score screen call Mini Singles.
            'label'   : ('Mini Singles' if 'match_play' in active_games
                         else 'Three-Person Match'),
            'by_group': [
                {
                    'foursome_id' : tpm.foursome_id,
                    'group_number': tpm.foursome.group_number,
                    'summary'     : three_person_match_summary(tpm.foursome),
                }
                for tpm in tpm_qs.order_by('foursome__group_number')
            ],
        }

    if 'points_531' in active_games:
        from services.points_531 import points_531_summary
        games['points_531'] = {
            'label'   : 'Points 5-3-1',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': points_531_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'honors' in active_games:
        from services.honors import honors_summary
        games['honors'] = {
            'label'   : 'Honors',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': honors_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'vegas' in active_games:
        from services.vegas import vegas_summary
        games['vegas'] = {
            'label'   : 'Las Vegas',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': vegas_summary(fs)}
                for fs in foursomes
            ],
        }

    for _slug, _label in (('fourball', 'Fourball'),
                          ('scramble_match', 'Two-man Scramble'),
                          ('alternate_shot_match', 'Alternate Shot')):
        if _slug not in active_games:
            continue
        from services.fourball import fourball_summary
        games[_slug] = {
            'label'   : _label,
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': fourball_summary(fs)}
                for fs in foursomes
                if fourball_summary(fs) is not None
            ],
        }

    if 'wolf' in active_games:
        from services.wolf import wolf_summary
        games['wolf'] = {
            'label'   : 'Wolf',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': wolf_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'rabbit' in active_games:
        from services.rabbit import rabbit_summary
        games['rabbit'] = {
            'label'   : 'Rabbit',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': rabbit_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'banker' in active_games:
        from services.banker import banker_summary
        games['banker'] = {
            'label'   : 'Banker',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': banker_summary(fs)}
                for fs in foursomes
            ],
        }
    if 'sequoya_threes' in active_games:
        from services.sequoya_threes import sequoya_threes_summary
        games['sequoya_threes'] = {
            'label'   : 'Sequoya 3s',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': sequoya_threes_summary(fs)}
                for fs in foursomes
            ],
        }

    if 'survivor' in active_games:
        from services.survivor import survivor_summary
        games['survivor'] = {
            'label'   : 'Survivor',
            'by_group': [
                {'foursome_id': fs.id, 'group_number': fs.group_number,
                 'summary': survivor_summary(fs)}
                for fs in foursomes
            ],
        }

    # Cross-game settlement ("who owes whom") — nets every per-player-settleable
    # game into one summary.  None when the round has no nettable game (e.g. a
    # team-only Nassau round), in which case there's no Settlement tab.
    # Wrapped defensively: settlement is a derived convenience view, so a bug in
    # one game's money shape must never 500 the leaderboard / score submission
    # (it did: a Fourball/Sixes money entry missing player_id) — degrade to no
    # Settlement tab and log instead.
    from services.settlement import round_settlement
    try:
        # Netted at min_games=1 and the 2+ rule applied here, rather than
        # asking twice.  The two questions are genuinely different:
        #
        #   the TAB  — worth showing only when 2+ games settled, since a single
        #              game's payouts already live on its own tab;
        #   the RECEIPT — exists whenever any money moved, because "Ben owes
        #              you $12" is as true of a skins-only round as of five
        #              games, and a skins-only round is the commonest casual
        #              round there is.
        #
        # Deriving the tab from the receipt's own call is what keeps them from
        # drifting apart: the receipt used to be reachable ONLY from the tab,
        # so every one-game round had a receipt that nothing could open.
        settlement = round_settlement(round_obj, min_games=1)
        if settlement is not None:
            if len(settlement['per_game']) >= 2:
                games['settlement'] = {'label': 'Settlement', **settlement}
            # A round that settles to nothing has no receipt — see
            # casual_receipt_payload, which refuses the same case.
            #
            # Casual only.  A tournament round's money is settled one level up,
            # by the TD, and offering a per-round receipt there would hand out
            # a second, smaller answer to the same question.
            games['receipt'] = {'available': bool(
                round_obj.tournament_id is None
                and any(round(float(p.get('net') or 0), 2) != 0
                        for p in settlement['players'])
            )}
    except Exception:
        import logging
        logging.getLogger(__name__).exception(
            'round_settlement failed for round %s', round_obj.id)

    # 12A — tell the Stroke Play tab whether any game uses Strokes-Off (so the
    # client shows the SO selector) and whether the round's PRIMARY game is SO
    # (so it defaults to SO). Computed here because this is the only place that
    # sees every game's block, and their handicap mode sits in several shapes
    # (top-level 'handicap_mode', nested 'handicap.mode', or per-foursome).
    # See docs/features/12a-scorecard-display-modes.md §2–§3.
    if 'low_net_round' in games:
        so_available = any(_block_uses_so(b) for b in games.values())
        primary_slug = round_obj.primary_game
        primary_is_so = (_block_uses_so(games.get(primary_slug))
                         if primary_slug else
                         games['low_net_round'].get('handicap_mode') == 'strokes_off')
        games['low_net_round']['so_available'] = so_available
        games['low_net_round']['primary_game_is_so'] = bool(primary_is_so)

    # 13 — the rules every board states: handicap mode and allowance, the
    # variant, presses, carry, payout style, loss cap. ONE writer, here,
    # rather than at the forty-six places a block is built — and in the
    # server's own words, so no client re-derives a label. See
    # services/game_settings.py for why the stake is not among them.
    game_settings.attach(games)

    progress = _field_progress(round_obj, foursomes)
    if progress is not None:
        # Not a game, so it is skipped by `_leaderboard_active_games` the way
        # `settlement` and `receipt` are — an older client that tabs off the
        # key set must not draw it as a junk tab.
        games['field_progress'] = progress

    return games


def _field_progress(round_obj, foursomes) -> dict | None:
    """What the board is MISSING — which groups are not in yet, and which of
    them are on paper.

    Paul, 3 Nov 2026, of a 60-player event run in Golf Genius on paper: *"In
    the Ryder Cup, there were a number of groups not using the app and it
    would have been nice to enter the scores as they came in so the group on
    the course had an accurate leaderboard."* The board was not wrong, it was
    INCOMPLETE — and nothing on it said so, which is worse than a gap you can
    see, because a golfer reads a position he is not actually in.

    `paper_card` and "no scores yet" are deliberately reported separately. A
    group that is behind might be on paper or might just be slow; the first is
    the TD's job and the second sorts itself out, and a reader wants to know
    which. A paper group that IS fully in needs no flag at all — how its card
    reached the app stops mattering the moment it is there.

    None on a single-group round, where there is no field to be missing from.
    """
    if len(foursomes) < 2:
        return None
    from services.group_field import holes_thru, scored_holes_by_foursome
    from services.hole_plan import play_order
    from services.multi_skins import parked_foursome_ids

    # A seat held for golfers who are playing in a LINKED round is not a
    # group still out on the course — it is a placeholder that will never
    # be filled. Reporting it as missing put "1 still out of 2" directly
    # above a board reading Final (9 Nov 2026).
    parked  = parked_foursome_ids(round_obj)
    if parked:
        foursomes = [fs for fs in foursomes if fs.id not in parked]
        if len(foursomes) < 2:
            return None

    scored  = scored_holes_by_foursome(round_obj)
    rows    = []
    done    = 0
    paper   = 0
    for fs in foursomes:
        expected = len(play_order(round_obj, fs)) or 18
        thru     = holes_thru(round_obj, fs, scored.get(fs.id, set())) or 0
        if fs.paper_card:
            paper += 1
        if thru >= expected:
            done += 1
            continue
        rows.append({
            'foursome_id' : fs.id,
            'group_number': fs.group_number,
            'name'        : fs.display_name,
            'thru'        : thru,
            'expected'    : expected,
            'paper_card'  : fs.paper_card,
        })
    rows.sort(key=lambda r: (not r['paper_card'], r['thru'],
                             r['group_number']))
    return {
        'groups'        : len(foursomes),
        'complete'      : done,
        'paper'         : paper,
        'paper_awaiting': sum(1 for r in rows if r['paper_card']),
        'awaiting'      : rows,
    }


def _summary_is_so(summ) -> bool:
    """A single game-summary dict is Strokes-Off, in either handicap shape."""
    if not isinstance(summ, dict):
        return False
    if summ.get('handicap_mode') == 'strokes_off':
        return True
    h = summ.get('handicap')
    return isinstance(h, dict) and h.get('mode') == 'strokes_off'


def _block_uses_so(block) -> bool:
    """True if a leaderboard game block is scored Strokes-Off.

    Game summaries expose the handicap mode in several shapes: top-level
    'handicap_mode', nested 'handicap': {'mode': ...}, OR per-group, where each
    group's summary is nested in a list. Games disagree on that list's key
    ('foursomes' vs 'by_group' vs …), so scan every list-of-dicts that carries a
    'summary'. Missing this is what hid the SO tab for a Points 5-3-1 round."""
    if not isinstance(block, dict):
        return False
    if _summary_is_so(block):
        return True
    for value in block.values():
        if not isinstance(value, list):
            continue
        for item in value:
            if isinstance(item, dict) and _summary_is_so(item.get('summary')):
                return True
    return False


def _leaderboard_active_games(round_obj, games_dict: dict) -> list:
    """
    Return the active_games list for a leaderboard response.

    Starts with round_obj.active_games and appends any game keys that were
    dynamically detected (e.g. three_person_match) so the Flutter tab bar
    always reflects what's actually in the games dict.
    """
    # **Dream Round is a TOURNAMENT game and never a round tab.** The individual
    # wizard writes side games onto the rounds, so a round in a Dream Round
    # event carries the slug — but this board has no Dream Round block to draw
    # (the game spans the whole event and is built by
    # `TournamentLeaderboardView`), so the tab came up lowercase and empty:
    # `dream_round` / `No data yet.` Reported from testing.
    #
    # The tournament board still reads the ROUNDS' lists to decide the event
    # plays it, which is a different question asked one level up.
    # **The three solo slugs are not tabs either**, for the same reason: the
    # board is ONE `solo` block for all three variants, so leaving the slug in
    # gave a solo Nassau round two tabs — `solo`, with the card, and
    # `solo_nassau`, with nothing in the games dict to draw.
    active = [g for g in (round_obj.active_games or [])
              if g != 'dream_round' and g not in _SOLO_GAMES]
    for key in games_dict:
        # 'settlement' is a derived cross-game summary, not a real game. Keep it
        # OUT of active_games so older clients (which tab off active_games and
        # don't know the key) don't render it as a raw-JSON junk tab. New
        # clients pin the Settlement tab explicitly from games['settlement'],
        # exactly like low_net_round.
        # 'receipt' is a capability flag, not a game either — it tells the
        # client whether to offer the casual receipt at all. Same reasoning,
        # same skip: a client that doesn't know the key must not render it.
        # 'field_progress' is what the board is MISSING — which groups are
        # not in yet and which of them are on paper. A fact about the round,
        # not a competition, so it skips for the same reason.
        if key in ('settlement', 'receipt', 'field_progress'):
            continue
        if key not in active:
            active.append(key)
    # **A group of three plays the Mini Singles as a three-man match, and its
    # board is the `three_person_match` block.** The round still lists
    # `match_play`, which for the bracket is the four-man board — with no
    # four-man group in the round it has no block, and the tab read "not set
    # up yet" beside a perfectly good one (Paul, 11 Nov 2026).
    if ('match_play' in active and 'match_play' not in games_dict
            and 'three_person_match' in games_dict):
        active.remove('match_play')
    return active


def _auto_setup_games(round_obj: Round, foursomes: list) -> None:
    """
    Auto-configure per-foursome game data immediately after the draw.
    Teams are assigned by handicap rank: players ranked 1st & 3rd form
    Team 1, 2nd & 4th form Team 2 (balanced pairing).
    Called when RoundSetupView receives auto_setup_games=True.
    """
    for fs in foursomes:
        # Union of round-level and foursome-level games (same logic as
        # _recalculate_games) so that per-foursome game configs are honoured.
        active = list(
            set(round_obj.active_games or []) | set(fs.active_games or [])
        )

        members = list(
            FoursomeMembership.objects
            .filter(foursome=fs, player__is_phantom=False)
            .order_by('course_handicap')
        )
        pids = [m.player_id for m in members]
        if len(pids) < 2:
            continue

        t1 = [pids[i] for i in range(0, len(pids), 2)]   # 1st, 3rd
        t2 = [pids[i] for i in range(1, len(pids), 2)]   # 2nd, 4th

        if 'nassau' in active:
            from services.nassau import setup_nassau
            setup_nassau(fs, t1, t2)

        if 'sixes' in active and len(pids) >= 4:
            from services.sixes import setup_sixes
            setup_sixes(fs, [
                {'start_hole': 1,  'end_hole': 6,
                 'team1_player_ids': [pids[0], pids[2]],
                 'team2_player_ids': [pids[1], pids[3]],
                 'team_select_method': 'random'},
                {'start_hole': 7,  'end_hole': 12,
                 'team1_player_ids': [pids[1], pids[3]],
                 'team2_player_ids': [pids[0], pids[2]],
                 'team_select_method': 'random'},
                {'start_hole': 13, 'end_hole': 18,
                 'team1_player_ids': [pids[0], pids[3]],
                 'team2_player_ids': [pids[1], pids[2]],
                 'team_select_method': 'random'},
            ])

        if 'match_play' in active:
            real_count = len(pids)
            if real_count >= 4:
                from services.tournament_match_play import setup_tournament_match_play
                setup_tournament_match_play(fs)
            elif real_count == 3:
                # 3-player foursomes play 5-3-1 points — not a bracket.
                # Don't pass handicap_mode so the service default (SO Low)
                # applies — match-play side games run independently from
                # the round-level handicap (which is typically Net for
                # multi-foursome tournament rounds).
                from services.three_person_match import setup_three_person_match
                setup_three_person_match(
                    fs,
                    net_percent=round_obj.net_percent,
                )
                # Stamp three_person_match in the foursome's own active_games so
                # _recalculate_games fires calculate_three_person_match on every
                # score submission without needing a DB fallback check.
                fs_games = list(fs.active_games or [])
                if 'three_person_match' not in fs_games:
                    fs_games.append('three_person_match')
                    fs.active_games = fs_games
                    fs.save(update_fields=['active_games'])


# ---------------------------------------------------------------------------
# Auth
# ---------------------------------------------------------------------------

class LoginView(APIView):
    """
    POST /api/auth/login/
    Body: { "account_name": "Golden Glove",
            "username":     "paul",
            "password":     "..." }

    Returns:
        { "token":            "...",
          "is_staff":         bool,
          "is_account_admin": bool,
          "account": { "id": ..., "name": "Golden Glove" },
          "player":  { id, name, handicap_index, is_phantom, email, phone } }

        `player` is omitted if the user has no linked Player profile
        (admins, etc.).

    The full player profile is returned so the client doesn't have to make
    a follow-up /auth/me/ call — that second round-trip was responsible for
    a mid-login failure mode where a transient hiccup on me() left the user
    half-logged-in and forced a re-login.
    """
    permission_classes = [AllowAny]

    def post(self, request):
        # Password login is deactivated — phone-OTP is the sole sign-in path.
        # Reversible via PASSWORD_LOGIN_ENABLED=true (settings). Returns 403 so
        # even older app builds that still show the password screen fail closed
        # with a clear message rather than authenticating.
        if not getattr(settings, 'PASSWORD_LOGIN_ENABLED', False):
            return Response(
                {'detail': 'Password sign-in is no longer supported. '
                           'Please sign in with your phone number.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        account_name = request.data.get('account_name', '').strip()
        username     = request.data.get('username', '').strip()
        password     = request.data.get('password', '').strip()

        if not account_name or not username or not password:
            return Response(
                {'detail': 'account_name, username and password are required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        user = authenticate(
            request,
            account_name=account_name,
            username=username,
            password=password,
        )
        if user is None:
            return Response(
                {'detail': 'Invalid credentials.'},
                status=status.HTTP_401_UNAUTHORIZED,
            )

        token, _ = Token.objects.get_or_create(user=user)

        body = {
            'token':            token.key,
            'username':         user.username,
            'is_staff':         user.is_staff,
            'is_account_admin': user.is_account_admin,
            'is_support': user.is_support,
            'account': {
                'id':   user.account_id,
                'name': user.account.name,
                'created_at': user.account.created_at,
            },
        }
        try:
            body['player'] = PlayerSerializer(user.player_profile).data
        except Exception:
            pass  # user has no linked Player profile
        return Response(body)


class OtpRequestView(APIView):
    """
    POST /api/auth/otp/request/
    Body: { "phone": "415-555-0123" }

    Sends a one-time login passcode by SMS.  Phone-first identity from the
    freemium design §12: the verified cell number is the primary credential.

    Returns:
        { "sent": true,
          "debug_code": "123456" }   # only present when settings.DEBUG

    `debug_code` lets dev / automated tests complete the flow without a real
    SMS provider; it is never included in production responses.
    """
    permission_classes = [AllowAny]

    def post(self, request):
        try:
            _phone, code = otp_service.request_code(request.data.get('phone', ''))
        except otp_service.OtpError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        body = {'sent': True}
        # `code` is None on the Twilio Verify backend (Twilio owns the code), so
        # only echo it for the local backend under DEBUG.
        if settings.DEBUG and code:
            body['debug_code'] = code
        return Response(body)


class OtpVerifyView(APIView):
    """
    POST /api/auth/otp/verify/
    Body: { "phone": "415-555-0123", "code": "123456", "name": "Paul" }

    Verifies the passcode and logs the user in.  An unknown phone SELF-CREATES
    an Account + admin User + linked Player (`name` seeds the new account /
    player; optional).

    Returns the same shape as LoginView plus `is_new_account`:
        { "token", "username", "is_staff", "is_account_admin",
          "account": {...}, "player": {...}, "is_new_account": bool }
    """
    permission_classes = [AllowAny]

    def post(self, request):
        try:
            user, is_new = otp_service.verify_code(
                request.data.get('phone', ''),
                request.data.get('code', ''),
                name=request.data.get('name', ''),
            )
        except otp_service.OtpError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)

        if is_new:
            from services import activity_feed
            activity_feed.user_registered(
                user, platform=request.data.get('platform'))
            # The funnel's first step.  `invite_code` is optional: an app build
            # that opened from an /i/<code>/ link can pass it, so the timeline
            # says who brought this golfer in.  Today's builds don't send it.
            from funnel.events import track
            props = {'platform': request.data.get('platform') or 'unknown'}
            invite = str(request.data.get('invite_code') or '').strip()[:12]
            if invite:
                props['invite_code'] = invite
            track(user, 'signed_up', props=props)

        token, _ = Token.objects.get_or_create(user=user)
        body = {
            'token':            token.key,
            'username':         user.username,
            'is_staff':         user.is_staff,
            'is_account_admin': user.is_account_admin,
            'is_support': user.is_support,
            'is_new_account':   is_new,
            'account': {
                'id':   user.account_id,
                'name': user.account.name,
                'created_at': user.account.created_at,
            },
        }
        try:
            body['player'] = PlayerSerializer(user.player_profile).data
        except Exception:
            pass  # user has no linked Player profile
        return Response(body)


class InviteView(APIView):
    """
    GET /api/invite/

    The caller's personal invite link + a ready-to-send message.  The mobile
    app feeds `share_text` into the native share sheet so the user texts it from
    their OWN phone (user-initiated → TCPA / App Store safe; freemium §12).

    Returns: { "code": "ABC23XYZ",
               "url": "https://.../i/ABC23XYZ/",
               "share_text": "Join me on Halved ... <url>" }
    """
    permission_classes = [IsAuthenticated]

    def get(self, request):
        code = request.user.ensure_invite_code()
        # **`PUBLIC_BASE_URL`, not the request host.** `build_absolute_uri`
        # returns whatever host the API was reached on — in production that is
        # the raw Railway domain, so the invite went out as
        # `web-production-….up.railway.app/i/ABC123/`: not the link domain, not
        # what the universal-link association covers, and not a URL anybody
        # would tap. Every other share surface in the app already builds from
        # this setting; this one was the exception.
        base = (getattr(settings, 'PUBLIC_BASE_URL', '') or '').rstrip('/')
        url  = (f'{base}/i/{code}/' if base
                else request.build_absolute_uri(f'/i/{code}/'))
        share_text = (
            'Join me on Halved — the easiest way to track golf bets with your '
            f'group. {url}'
        )
        return Response({'code': code, 'url': url, 'share_text': share_text})


class GameSuggestionView(APIView):
    """
    POST /api/game-suggestions/

    A user's request to add a new game. Free-form, with prompts for the
    details we need (players, rounds, per-hole scoring, betting). Stored for
    review in the Django admin; forwarding to info@halved.golf is a deferred
    enhancement (no server email backend is wired up yet).
    """
    permission_classes = [IsAuthenticated]

    def post(self, request):
        from api.serializers import GameSuggestionSerializer
        ser = GameSuggestionSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        # Require something descriptive so we don't store empty notes.
        if not any(str(d.get(f, '')).strip() for f in
                   ('game_name', 'notes', 'hole_scoring', 'betting')):
            return Response(
                {'detail': 'Please describe the game you have in mind.'},
                status=status.HTTP_400_BAD_REQUEST)

        player = getattr(request.user, 'player_profile', None)
        submitter_name = (getattr(player, 'name', '') or '').strip()
        # Email is required so we can follow up (falls back to the account email
        # if the form left it blank). The serializer's EmailField already
        # rejects a malformed address; this guards the empty case.
        contact_email = (d.get('contact_email')
                         or getattr(request.user, 'email', '') or '').strip()
        if not contact_email:
            return Response(
                {'detail': 'Please include an email address so we can follow up.'},
                status=status.HTTP_400_BAD_REQUEST)
        obj = ser.save(
            account=request.user.account,
            submitted_by=request.user,
            submitter_name=submitter_name,
            contact_email=contact_email,
        )
        # Deferred: notify info@halved.golf once a server email backend exists.
        return Response(GameSuggestionSerializer(obj).data,
                        status=status.HTTP_201_CREATED)


class LogoutView(APIView):
    """POST /api/auth/logout/ — invalidates the current token."""
    permission_classes = [IsAuthenticated]

    def post(self, request):
        try:
            request.user.auth_token.delete()
        except Exception:
            pass
        return Response(status=status.HTTP_204_NO_CONTENT)


class MeView(APIView):
    """
    GET   /api/auth/me/ — current user info (account, is_staff, optional player).
    PATCH /api/auth/me/ — update the user's own privacy toggles.

    PATCH currently accepts only ``discoverable_by_name``; it is deliberately an
    allow-list rather than a generic serializer update, so adding a field to the
    User model never silently makes it user-writable.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request):
        body = {
            'username':         request.user.username,
            'is_staff':         request.user.is_staff,
            'is_account_admin': request.user.is_account_admin,
            'is_support': request.user.is_support,
            'discoverable_by_name': request.user.discoverable_by_name,
            'account': {
                'id':   request.user.account_id,
                'name': request.user.account.name,
                'created_at': request.user.account.created_at,
            },
        }
        try:
            body['player'] = PlayerSerializer(request.user.player_profile).data
        except Exception:
            body['player'] = None
        return Response(body)

    def patch(self, request):
        if 'discoverable_by_name' not in request.data:
            return Response({'detail': 'Nothing to update.'},
                            status=status.HTTP_400_BAD_REQUEST)
        value = request.data['discoverable_by_name']
        if not isinstance(value, bool):
            return Response(
                {'detail': 'discoverable_by_name must be true or false.'},
                status=status.HTTP_400_BAD_REQUEST)
        request.user.discoverable_by_name = value
        request.user.save(update_fields=['discoverable_by_name'])
        return Response({'discoverable_by_name': value})


class DeleteAccountView(APIView):
    """
    DELETE /api/auth/delete-account/

    Self-service account deletion required by App Store Guideline 5.1.1(v):
    a logged-in user must be able to delete the account they created from
    inside the app.

    Behaviour (see CLAUDE.md "in-app account deletion" decision):
      * Deletes the caller's User + auth token (login is gone, can't sign in).
      * The linked Player is UNLINKED and anonymized — personal data
        (email / phone / name) is scrubbed but the row and its golf history
        are kept, because HoleScore / FoursomeMembership reference Player
        with on_delete=PROTECT and that history is shared with other golfers
        in the account.  Other players' scorecards keep rendering with a
        neutral "Former Player" label.
      * The Account (tenant) is left intact even if it becomes memberless —
        deleting it would cascade into PROTECT-locked scores.

    Guard: a sole admin of an account that still has other members may not
    delete themselves (it would orphan those members in an admin-less
    account).  They must promote another admin first.  A solo user — the
    only member of their account — can always delete.
    """
    permission_classes = [IsAuthenticated]

    def delete(self, request):
        user    = request.user
        account = user.account

        other_members = (
            type(user).objects
            .filter(account=account, is_active=True)
            .exclude(pk=user.pk)
        )
        if (
            user.is_account_admin
            and other_members.exists()
            and not other_members.filter(is_account_admin=True).exists()
        ):
            return Response(
                {'detail': 'You are the only admin in this account.  '
                           'Promote another member to admin before '
                           'deleting your account.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Unlink + anonymize the linked Player (keep protected history).
        try:
            player = user.player_profile
        except Exception:
            player = None
        if player is not None:
            player.user       = None
            player.name       = 'Former Player'
            player.short_name = 'FP'
            player.email      = ''
            player.phone      = ''
            player.save()

        # Clear the login phone before deleting so the number is freed for
        # re-registration immediately (deleting the row releases the unique
        # index too, but this is explicit and defensive).
        if user.phone is not None:
            user.phone = None
            user.phone_verified_at = None
            user.save(update_fields=['phone', 'phone_verified_at'])

        # Drop any push tokens for this device/user.
        user.device_tokens.all().delete()

        # Drop the auth token, then the user.
        try:
            user.auth_token.delete()
        except Exception:
            pass
        user.delete()

        return Response(status=status.HTTP_204_NO_CONTENT)


# ---------------------------------------------------------------------------
# Reference data
# ---------------------------------------------------------------------------

def _phone_taken_by(account, raw_phone, exclude_pk=None):
    """The golfer in [account] already holding [raw_phone], or None.

    **A number belongs to one golfer** (Paul, 14 Nov 2026: "I won't support
    that"). The phone is this app's cross-account identity key -- it is what
    lights the Halved badge, carries a handicap across, and finds a friend's
    rounds -- so two golfers on one number cannot both be right, and every
    lookup keyed on it (``by_phone``) would quietly pick one of them.

    Compared normalized, so ``(415) 555-0100`` and ``+14155550100`` are the
    same number. A blank or unparseable one never conflicts: plenty of golfers
    have no number. Phantoms are padding and never hold one.
    """
    from accounts.phone import normalize
    want = normalize(raw_phone or '')
    if not want:
        return None
    qs = (Player.objects.for_account(account).filter(is_phantom=False)
          .exclude(phone=''))
    if exclude_pk is not None:
        qs = qs.exclude(pk=exclude_pk)
    for p in qs:
        if normalize(p.phone) == want:
            return p
    return None


def _phone_taken_response(player):
    return Response(
        {'detail': f"That number is already {player.name}'s. "
                   'A number can belong to one golfer.',
         'phone': ['That number is already in use.'],
         'existing_player_id': player.pk},
        status=status.HTTP_400_BAD_REQUEST)


class PlayerListView(APIView):
    def get(self, request):
        players = list(
            Player.objects
            .for_account(request.user.account)
            .filter(is_phantom=False)
            .order_by('name')
        )
        # "On the app" = a registered user's verified phone matches this
        # golfer's normalized phone; that user's profile also carries the
        # authoritative handicap index for connected golfers.
        ctx = _on_app_context(players, request.user)
        # One-round guests (no Halved account, no GHIN) are listed only while
        # a round of theirs is still going.
        from services.guests import listable
        players = listable(players, ctx['on_app_phones'])
        data = PlayerSerializer(players, many=True, context=ctx).data
        return Response(data)

    def post(self, request):
        # Roster management (create) is admin-only, matching delete and
        # the member-management endpoints.  Non-admins get a read-only
        # roster in the app.
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can add players.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        ser = PlayerCreateSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        taken = _phone_taken_by(request.user.account,
                                ser.validated_data.get('phone'))
        if taken is not None:
            # A guest from an earlier round is no longer in anybody's list, so
            # the number is not "in use": adding him again IS the plan. Reuse
            # the row (every old score points at it) with the new details.
            from services.guests import listable
            if taken not in listable([taken]):
                for f in ('name', 'short_name', 'handicap_index', 'email', 'sex'):
                    if f in ser.validated_data:
                        setattr(taken, f, ser.validated_data[f])
                taken.save()
                return Response(
                    PlayerSerializer(taken, context=_on_app_context(
                        [taken], request.user)).data,
                    status=status.HTTP_201_CREATED)
            return _phone_taken_response(taken)
        # account is injected via save() so the client can never
        # spoof which tenant a new Player belongs to.
        player = ser.save(account=request.user.account)
        # Compute is_on_app / authoritative index so a golfer added via
        # "Add Halved golfer" is flagged immediately, not only after the
        # next My Golfers reload.
        return Response(
            PlayerSerializer(player, context=_on_app_context([player], request.user)).data,
            status=status.HTTP_201_CREATED,
        )


class PlayerDetailView(APIView):
    def get(self, request, pk):
        player = account_get_or_404(
            Player, request.user.account, pk=pk, is_phantom=False,
        )
        return Response(
            PlayerSerializer(player, context=_on_app_context([player], request.user)).data)

    def patch(self, request, pk):
        player = account_get_or_404(
            Player, request.user.account, pk=pk, is_phantom=False,
        )
        # Admins may edit anyone; every golfer may edit their OWN profile
        # (name / handicap / home course), which is what the Profile screen does.
        is_own = player.user_id == request.user.id
        if not (is_own or request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can edit players.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        before_index = player.handicap_index
        before_name = player.name
        before_home = player.home_course_id
        # Only a CHANGE of number is checked, so an unrelated edit to a golfer
        # who already shares a number (older data, or a couple's home phone)
        # is not suddenly refused.
        if 'phone' in request.data:
            from accounts.phone import normalize
            if normalize(request.data.get('phone') or '') != normalize(
                    player.phone or ''):
                taken = _phone_taken_by(request.user.account,
                                        request.data.get('phone'),
                                        exclude_pk=player.pk)
                if taken is not None:
                    return _phone_taken_response(taken)
        ser = PlayerSerializer(player, data=request.data, partial=True)
        ser.is_valid(raise_exception=True)
        player = ser.save()
        from services import activity_feed
        if (is_own and before_name == activity_feed.DEFAULT_PLAYER_NAME
                and player.name != before_name):
            activity_feed.profile_completed(request.user, player)
        if is_own:
            from funnel.events import track
            if (before_name == activity_feed.DEFAULT_PLAYER_NAME
                    and player.name != before_name):
                track(request.user, 'name_set')
            # New accounts start at 0.0 (accounts/otp.py), so any change of
            # number is the golfer entering theirs.
            if player.handicap_index != before_index:
                track(request.user, 'handicap_set')
            if (player.home_course_id is not None
                    and player.home_course_id != before_home):
                track(request.user, 'home_course_set')
        # Editing a CANONICAL profile (a real account member, Player.user set)
        # propagates the new index to friends' login-less copies; editing a
        # friend's copy (no linked user) stays local.
        if (player.user_id is not None
                and 'handicap_index' in request.data
                and player.handicap_index != before_index):
            propagate_canonical_index(player)
        return Response(
            PlayerSerializer(player, context=_on_app_context([player], request.user)).data)

    def delete(self, request, pk):
        """
        DELETE /api/players/{id}/ — remove a player from the roster.

        Admin-only (is_staff OR is_account_admin).  Players who have
        played any rounds are protected by FoursomeMembership /
        HoleScore FKs and can't be hard-deleted; we surface that as a
        clear 400 so the client can show a helpful message rather
        than a raw 500.

        Phantom rows are managed by round setup and never deletable
        from this endpoint.
        """
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can delete players.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        player = account_get_or_404(
            Player, request.user.account, pk=pk, is_phantom=False,
        )
        from django.db.models import ProtectedError
        try:
            player.delete()
        except ProtectedError:
            return Response(
                {'detail': f'{player.name} has played in rounds and '
                           'can\'t be removed.  Remove or archive '
                           'their rounds first.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        return Response(status=status.HTTP_204_NO_CONTENT)


class PlayerFavoriteView(APIView):
    """
    POST   /api/players/{id}/favorite/  — plant the flag.
    DELETE /api/players/{id}/favorite/  — pull it.

    A favorite is a private shortlist entry, not roster management, so this is
    open to every member of the account rather than admins only: a non-admin
    picking players for a casual round is exactly who the filter is for.  Both
    verbs are idempotent — the picker writes optimistically and an Undo tap can
    arrive after a retry, so a second set (or a second unset) is a no-op, not a
    409.

    Guests count.  A regular fourth who never signs up is the case the filter
    exists for, so there is no is_on_app gate here.
    """

    def post(self, request, pk):
        player = account_get_or_404(
            Player, request.user.account, pk=pk, is_phantom=False,
        )
        FavoriteGolfer.objects.get_or_create(owner=request.user, player=player)
        return Response(
            PlayerSerializer(
                player, context=_on_app_context([player], request.user)).data)

    def delete(self, request, pk):
        player = account_get_or_404(
            Player, request.user.account, pk=pk, is_phantom=False,
        )
        FavoriteGolfer.objects.filter(owner=request.user, player=player).delete()
        return Response(
            PlayerSerializer(
                player, context=_on_app_context([player], request.user)).data)


class CourseListView(APIView):
    def get(self, request):
        courses = (
            Course.objects
            .for_account(request.user.account)
            .prefetch_related('tees')
            .order_by('name')
        )
        return Response(CourseSerializer(courses, many=True).data)


class CourseDoubledView(APIView):
    """
    POST /api/courses/{id}/doubled/ — the 18-hole course that plays this
    NINE-hole one twice (services/doubled_course.py). Created on first ask and
    reused after; 400 for a course that is not a nine-hole one.
    """

    def post(self, request, pk):
        from services.doubled_course import (
            NotANineHoleCourse, get_or_create_doubled_course)
        course = account_get_or_404(Course, request.user.account, pk=pk)
        try:
            doubled = get_or_create_doubled_course(course)
        except NotANineHoleCourse as e:
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(CourseSerializer(doubled).data,
                        status=status.HTTP_201_CREATED)


class RecentCoursesView(APIView):
    """
    GET /api/courses/recent/

    Your most recently played DISTINCT courses (up to 3, newest first), drawn
    from BOTH your own account's rounds AND rounds in OTHER accounts you were
    added to as a phone-matched player (same source as your Completed-rounds
    list — PlayingRoundsView). A course you played in a friend's round is cloned
    into your account (idempotently, via the shared catalog) so the recents
    quick-pick can select it instantly for a new round — even though you didn't
    host that round and never opened the app during it. Empty list when you have
    no rounds at all.
    """
    def get(self, request):
        from tournament.models import Round, FoursomeMembership
        from accounts.phone import normalize
        from core.models import CatalogCourse
        from services.catalog import catalog_from_course, clone_catalog_to_account

        acct = request.user.account

        # identity_key -> {'sort': (date, created_at),
        #                  'own_id': int|None, 'cross': Course|None}
        # identity_key dedupes an own copy and a cross copy of the same course
        # (shared golf_api_id) into one entry, keeping the most recent play.
        best: dict = {}

        def _bump(key, sort, *, own_id=None, cross=None):
            cur = best.get(key)
            if cur is None:
                best[key] = {'sort': sort, 'own_id': own_id, 'cross': cross}
                return
            if sort > cur['sort']:
                cur['sort'] = sort
            if own_id is not None and cur['own_id'] is None:
                cur['own_id'] = own_id          # prefer an existing account copy
            if cross is not None and cur['cross'] is None:
                cur['cross'] = cross

        # --- Own-account rounds ---
        for r in (Round.objects.filter(account=acct)
                  .order_by('-date', '-created_at')
                  .values('course_id', 'course__golf_api_id', 'date', 'created_at')):
            key = r['course__golf_api_id'] or f"c{r['course_id']}"
            _bump(key, (r['date'], r['created_at']), own_id=r['course_id'])

        # --- Cross-account rounds I played in (phone-matched), same match as
        #     PlayingRoundsView. Only real (catalog-linked) courses are cloneable
        #     cross-account, so custom courses without a golf_api_id are skipped.
        my_phone = getattr(request.user, 'phone', None)
        if my_phone:
            rows = (
                FoursomeMembership.objects
                .exclude(foursome__round__account=acct)
                .exclude(player__phone='')
                .select_related('foursome__round__course', 'player', 'foursome__round')
                .order_by('-foursome__round__date')
            )
            seen_round = set()
            for m in rows:
                if normalize(m.player.phone) != my_phone:
                    continue
                r = m.foursome.round
                if r.id in seen_round:
                    continue
                seen_round.add(r.id)
                c = r.course
                if not c.golf_api_id:
                    continue
                _bump(c.golf_api_id, (r.date, r.created_at), cross=c)

        # Drop the golfer's home course — the picker pins it separately, so
        # including it here would just cost a recents slot (the client filters it
        # out, leaving fewer than 3). Match by the same identity key.
        try:
            pp = request.user.player_profile
            home_id = pp.home_course_id if pp else None
        except Exception:
            home_id = None
        if home_id:
            hc = Course.objects.filter(id=home_id).only('golf_api_id').first()
            if hc is not None:
                best.pop(hc.golf_api_id or f'c{home_id}', None)

        if not best:
            return Response([])

        # The 3 most recently played (excluding the home course), newest first.
        top = sorted(best.values(), key=lambda v: v['sort'], reverse=True)[:3]

        courses = []
        for info in top:
            if info['own_id'] is not None:
                c = (Course.objects.filter(id=info['own_id'])
                     .prefetch_related('tees').first())
                if c:
                    courses.append(c)
                continue
            # A course from a friend's round — clone it into my account so it's
            # selectable. Best-effort: a clone failure must not break recents.
            try:
                cross = info['cross']
                cat = CatalogCourse.objects.filter(golf_api_id=cross.golf_api_id).first()
                if cat is None:
                    cat, _ = catalog_from_course(cross)
                cloned, _ = clone_catalog_to_account(cat, acct)
                cloned = (Course.objects.filter(id=cloned.id)
                          .prefetch_related('tees').first())
                if cloned:
                    courses.append(cloned)
            except Exception:
                continue
        return Response(CourseSerializer(courses, many=True).data)


class PlayerRegularsView(APIView):
    """
    GET /api/players/regulars/

    How many FINISHED rounds this golfer has shared with each golfer in the
    account, for the Add players screen (``handoff-add-players``):

        {"golfers": [{"player_id": 12, "rounds": 9, "last_played": "2026-11-13"}]}

    Most rounds first, ties to the more recent.  The screen takes the top seven
    as **Your regulars**, orders the All golfers sheet by it, and reads the same
    counts for the *played once* line under a search result.

    * **Finished only** -- ``status == complete``.  A round somebody set up and
      abandoned, or is still playing, is not a golfer he plays with (the same
      rule as the home course and the game guess).
    * **Both of them in it** -- a membership for him and for the other golfer.
      Casual and tournament rounds both count: "finished the most rounds with".
    * **Own account only**, never phantoms, never himself.
    * A login with no golfer, or a golfer with no finished rounds, gets an
      empty list rather than an error.
    """

    def get(self, request):
        from collections import defaultdict
        from core.models import RoundStatus
        from tournament.models import FoursomeMembership

        try:
            pp = request.user.player_profile
        except Exception:
            pp = None
        if pp is None:
            return Response({'golfers': []})

        acct = request.user.account
        mine = set(
            FoursomeMembership.objects
            .filter(player=pp, foursome__round__account=acct,
                    foursome__round__status=RoundStatus.COMPLETE)
            .values_list('foursome__round_id', flat=True))
        if not mine:
            return Response({'golfers': []})

        rounds = defaultdict(set)
        last = {}
        for pid, rid, day in (
                FoursomeMembership.objects
                .filter(foursome__round_id__in=mine, player__is_phantom=False)
                .exclude(player=pp)
                .values_list('player_id', 'foursome__round_id',
                             'foursome__round__date')):
            rounds[pid].add(rid)
            if pid not in last or day > last[pid]:
                last[pid] = day

        # Most rounds first; among equals the more recent first.
        order = sorted(rounds, key=lambda pid: (-len(rounds[pid]),
                                                -last[pid].toordinal()))
        out = [{'player_id': pid, 'rounds': len(rounds[pid]),
                'last_played': last[pid].isoformat()} for pid in order]
        return Response({'golfers': out})


class GameHistoryView(APIView):
    """
    GET /api/rounds/game-history/

    The primary game of every FINISHED casual round this golfer played,
    newest first, so New Round can guess which game he wants
    (``handoff-game-selection-more-games``):

        {"games": [{"game": "nassau", "date": "2026-11-13"}, ...]}

    * **Finished only** -- ``status == complete``.  A round somebody set up and
      abandoned, or is still playing, is not a game he plays.
    * **Played in** -- the golfer holds a membership in it.  Own account only:
      a friend's round is not in this account's history.
    * **The stored primary, else the only game.**  Rounds made before
      ``primary_game`` existed carry none; a round with exactly one active game
      has an unambiguous primary, and one with several does not, so it is
      skipped rather than guessed (the same reason the primary is stored at
      all).
    * Tournament rounds are not casual and never count.
    * **All time**, no cap: "most played" is over his whole history, and one
      short row a round is cheap.
    """

    def get(self, request):
        from tournament.models import FoursomeMembership, Round
        from core.models import RoundStatus

        try:
            pp = request.user.player_profile
        except Exception:
            pp = None
        if pp is None:
            return Response({'games': []})

        round_ids = set(
            FoursomeMembership.objects
            .filter(player=pp, foursome__round__account=request.user.account,
                    foursome__round__tournament__isnull=True,
                    foursome__round__status=RoundStatus.COMPLETE)
            .values_list('foursome__round_id', flat=True))

        out = []
        for r in (Round.objects.filter(id__in=round_ids)
                  .order_by('-date', '-created_at')):
            game = r.primary_game
            if not game:
                active = list(r.active_games or [])
                game = active[0] if len(active) == 1 else None
            if game:
                out.append({'game': game, 'date': r.date.isoformat()})
        return Response({'games': out})


class RecentPlaysView(APIView):
    """
    GET /api/courses/recent-plays/

    The course finder's Recents: the last FIVE distinct courses this golfer
    played, newest first, **the home course included and flagged** (the
    older `/courses/recent/` hides it because the old picker pinned it
    separately and returns three).

    Each row carries the date of the last round there and the tees the golfer
    played from, because picking a recent returns its tees too:

        [{"course": {...CourseSerializer...}, "last_played": "2026-11-13",
          "tee_name": "White", "is_home": true}, ...]

    A round counts when this golfer has a real score in it (own account) or
    was a phone-matched player in a friend's round, which is cloned into the
    account the way `/courses/recent/` does so it is selectable at once.
    """
    LIMIT = 5

    def get(self, request):
        from accounts.phone import normalize
        from core.models import CatalogCourse
        from scoring.models import HoleScore
        from services.catalog import catalog_from_course, clone_catalog_to_account
        from tournament.models import FoursomeMembership, Round

        acct = request.user.account
        try:
            pp = request.user.player_profile
        except Exception:
            pp = None

        # identity key -> {'sort', 'own_id', 'cross', 'tee', 'date'}
        best: dict = {}

        def _bump(key, sort, date, tee, *, own_id=None, cross=None):
            cur = best.get(key)
            if cur is None:
                best[key] = {'sort': sort, 'date': date, 'tee': tee,
                             'own_id': own_id, 'cross': cross}
                return
            if sort > cur['sort']:
                cur.update(sort=sort, date=date, tee=tee)
            if own_id is not None and cur['own_id'] is None:
                cur['own_id'] = own_id
            if cross is not None and cur['cross'] is None:
                cur['cross'] = cross

        if pp is not None:
            scored = set(HoleScore.objects
                         .filter(player=pp, gross_score__isnull=False,
                                 foursome__round__account=acct)
                         .values_list('foursome__round_id', flat=True))
            tees = {}
            for m in (FoursomeMembership.objects
                      .filter(player=pp, foursome__round_id__in=scored)
                      .select_related('tee')):
                tees[m.foursome.round_id] = m.tee.tee_name if m.tee_id else ''
            for r in (Round.objects.filter(id__in=scored)
                      .select_related('course')
                      .order_by('-date', '-created_at')):
                key = r.course.golf_api_id or f'c{r.course_id}'
                _bump(key, (r.date, r.created_at), r.date,
                      tees.get(r.id, ''), own_id=r.course_id)

        my_phone = getattr(request.user, 'phone', None)
        if my_phone:
            rows = (FoursomeMembership.objects
                    .exclude(foursome__round__account=acct)
                    .exclude(player__phone='')
                    .select_related('foursome__round__course', 'player',
                                    'foursome__round', 'tee')
                    .order_by('-foursome__round__date'))
            seen_round = set()
            for m in rows:
                if normalize(m.player.phone) != my_phone:
                    continue
                r = m.foursome.round
                if r.id in seen_round or not r.course.golf_api_id:
                    continue
                seen_round.add(r.id)
                _bump(r.course.golf_api_id, (r.date, r.created_at), r.date,
                      m.tee.tee_name if m.tee_id else '', cross=r.course)

        home_id = pp.home_course_id if pp is not None else None
        out = []
        for info in sorted(best.values(), key=lambda v: v['sort'],
                           reverse=True)[:self.LIMIT]:
            course = None
            if info['own_id'] is not None:
                course = (Course.objects.filter(id=info['own_id'])
                          .prefetch_related('tees').first())
            else:
                try:
                    cross = info['cross']
                    cat = CatalogCourse.objects.filter(
                        golf_api_id=cross.golf_api_id).first()
                    if cat is None:
                        cat, _ = catalog_from_course(cross)
                    cloned, _ = clone_catalog_to_account(cat, acct)
                    course = (Course.objects.filter(id=cloned.id)
                              .prefetch_related('tees').first())
                except Exception:
                    course = None
            if course is None:
                continue
            out.append({
                'course'     : CourseSerializer(course).data,
                'last_played': info['date'].isoformat() if info['date'] else None,
                'tee_name'   : info['tee'],
                'is_home'    : bool(home_id and course.id == home_id),
            })
        return Response(out)


class CourseDetailView(APIView):
    """GET / DELETE /api/courses/{id}/."""

    def get(self, request, pk):
        course = account_get_or_404(
            Course, request.user.account, pk=pk,
            base=Course.objects.prefetch_related('tees'),
        )
        return Response(CourseSerializer(course).data)

    def delete(self, request, pk):
        """
        Admin-only.  Course → Tee is CASCADE, so deleting a Course
        also wipes its Tees.  Tee → FoursomeMembership is PROTECT,
        so a Course that's been used in any round can't be hard-
        deleted: we surface that as a clear 400 the client can show
        instead of a generic 500.
        """
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can delete courses.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        course = account_get_or_404(
            Course, request.user.account, pk=pk,
        )
        from django.db.models import ProtectedError
        try:
            course.delete()
        except ProtectedError:
            return Response(
                {'detail': f'{course.name} has been used in rounds and '
                           'can\'t be removed.  Delete or archive '
                           'those rounds first.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        return Response(status=status.HTTP_204_NO_CONTENT)


class TeeListView(APIView):
    def get(self, request):
        # Lazy catalog fan-out: pull any pending USGA re-rate / re-import into
        # this account's catalog-linked courses before listing.  Version-gated
        # per course, so it's a no-op (one integer compare each) unless the
        # catalog moved ahead — the tee picker is exactly where a stale slope
        # would mislead a course handicap.
        from services.catalog import sync_account_courses_from_catalog
        sync_account_courses_from_catalog(request.user.account)

        # Current revisions only — retired (superseded) tees stay reachable by
        # id for the rounds that used them, but aren't offered for new setups.
        tees = list(
            account_qs(Tee, request.user.account)
            .filter(superseded_by__isnull=True)
            .select_related('course__default_basis_tee')
            .order_by('course__name', 'tee_name')
        )

        # Group once so the serializer can answer "which golfers should be
        # offered this tee" without a query per row. Round setup reads THIS
        # endpoint, before any foursome exists, so the answer comes off each
        # course's own default basis.
        by_course = {}
        for t in tees:
            by_course.setdefault(t.course_id, []).append(t)
        return Response(TeeSerializer(
            tees, many=True,
            context={'course_tees_by_id': by_course}).data)


class TeeDetailView(APIView):
    """GET / DELETE /api/tees/{id}/."""

    def get(self, request, pk):
        tee = account_get_or_404(
            Tee, request.user.account, pk=pk,
            base=Tee.objects.select_related('course'),
        )
        return Response(TeeSerializer(tee).data)

    def delete(self, request, pk):
        """
        Admin-only.  Removes a single tee set from a course (useful
        when a course discontinues a colour, etc.).  Tee →
        FoursomeMembership is PROTECT, so a tee that's been
        assigned to any player in any round returns a clean 400.
        """
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can delete tees.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        tee = account_get_or_404(
            Tee, request.user.account, pk=pk,
            base=Tee.objects.select_related('course'),
        )
        from django.db.models import ProtectedError
        try:
            tee.delete()
        except ProtectedError:
            return Response(
                {'detail': f'The {tee.tee_name} tees at {tee.course.name} '
                           'have been used in rounds and can\'t be '
                           'removed.  Delete those rounds first.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        return Response(status=status.HTTP_204_NO_CONTENT)


# ---------------------------------------------------------------------------
# Tournaments
# ---------------------------------------------------------------------------

def _tournaments_i_play_in(user) -> set:
    """Ids of OTHER accounts' tournaments with a golfer carrying my verified
    phone in any round.

    The same identity rule PlayingRoundsView uses to put those rounds in my
    Rounds list, so the two lists cannot disagree about whether I am in an
    event.  The last four digits prefilter in SQL — they survive every format a
    phone arrives in, so they can only drop rows that cannot match — and
    normalize() makes the real decision.
    """
    from accounts.phone import normalize
    my_phone = getattr(user, 'phone', None)
    if not my_phone:
        return set()
    rows = (FoursomeMembership.objects
            .exclude(foursome__round__account=user.account)
            .filter(foursome__round__tournament__isnull=False,
                    player__phone__contains=my_phone[-4:])
            .values_list('player__phone', 'foursome__round__tournament_id'))
    return {tid for phone, tid in rows if normalize(phone) == my_phone}


class TournamentListView(APIView):
    def get(self, request):
        # Your own account's events, plus any other account's event you are
        # PLAYING in.  This used to be own-account only, so a golfer added to a
        # TD's tournament saw its round in Rounds but never the event itself
        # here — the Heart Health Scramble was invisible to the man who played
        # it.  Watching is deliberately not enough: followed events live in
        # Shared with me, as followed rounds do.
        ids = set(Tournament.objects.for_account(request.user.account)
                  .values_list('id', flat=True))
        # Opt-in, because the app sends no version with a request. A build
        # that predates `is_own` would draw a guest event with the TD's
        # controls — Edit tee times, Delete — gated on the reader being an
        # admin of HIS OWN account. The server refuses those actions, so
        # nothing breaks, but it offers them. Only a build that asks for
        # playing events knows how to withhold them.
        if request.query_params.get('include') == 'playing':
            ids |= _tournaments_i_play_in(request.user)
        tournaments = (
            Tournament.objects.filter(id__in=ids)
            .select_related('account')
            .prefetch_related('rounds__course')
            .order_by('-start_date')
        )
        return Response(TournamentSerializer(
            tournaments, many=True, context={'request': request}).data)

    def post(self, request):
        """POST /api/tournaments/ — create a new tournament (staff only)."""
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only staff members can create tournaments.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        ser = TournamentCreateSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        tournament = Tournament.objects.create(
            account      = request.user.account,
            name         = d['name'],
            start_date   = d['start_date'],
            active_games = d['active_games'],
            total_rounds = d['total_rounds'],
            # Individual-play scoring — set once here, read by every round and
            # every board. A cup posts the defaults and ignores them.
            scoring_method  = d['scoring_method'],
            handicap_mode   = d['handicap_mode'],
            net_percent     = d['net_percent'],
            rounds_to_count = d['rounds_to_count'],
            mini_singles_carve_pct = d['mini_singles_carve_pct'],
        )
        return Response(TournamentSerializer(tournament).data,
                        status=status.HTTP_201_CREATED)


class TournamentDetailView(APIView):
    def get(self, request, pk):
        tournament = account_get_or_404(
            Tournament, request.user.account, pk=pk,
            base=Tournament.objects.prefetch_related('rounds__course'),
        )
        return Response(TournamentSerializer(tournament).data)

    def delete(self, request, pk):
        """DELETE /api/tournaments/{id}/ — remove tournament and all associated data (staff only)."""
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only staff members can delete tournaments.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        tournament = account_get_or_404(
            Tournament, request.user.account, pk=pk,
        )
        # Round.tournament is on_delete=SET_NULL, so tournament.delete() alone
        # would ORPHAN the rounds (tournament→NULL) rather than remove them —
        # and orphaned rounds then resurface in the casual-rounds list
        # (CasualRoundListView filters tournament__isnull=True).  Explicitly
        # delete the rounds first so this endpoint honors its "all associated
        # data / all its rounds" contract (the mobile confirm dialog warns the
        # user their scores will be permanently lost).  Round deletion cascades
        # to foursomes / memberships / hole scores / per-game configs.
        with transaction.atomic():
            tournament.rounds.all().delete()
            tournament.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


# ---------------------------------------------------------------------------
# Tournament — Low Net Championship
# ---------------------------------------------------------------------------

def _day_bet_floor_problem(tournament, championship_payouts):
    """
    The guard from services/payout.py, applied against whichever day bet this
    tournament actually has. Returns a blocking reason or None.

    Individual play only — a cup has no day bet to size against.
    """
    if not tournament.is_individual_play:
        return None
    from games.models import DayBetConfig
    from services.payout import check_day_bet_floor
    day_bet = DayBetConfig.objects.filter(
        round__tournament=tournament).order_by('-round__round_number').first()
    if day_bet is None:
        return None
    return check_day_bet_floor(championship_payouts, day_bet.payouts)


class TournamentLowNetSetupView(APIView):
    """
    GET  /api/tournaments/{id}/low-net/setup/ — return current config or defaults.
    POST /api/tournaments/{id}/low-net/setup/ — create or update championship config.

    POST body (all optional):
        handicap_mode : 'net' | 'gross' | 'strokes_off'   (default 'net')
        net_percent   : int 0-200                           (default 100)
        entry_fee     : decimal                             (default 0.00)
        payouts       : [{"place": 1, "amount": 200.00}, ...]
        excluded_player_ids : [id, ...]  golfers ranked but not paid
    """
    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import LowNetChampionshipConfig
        from core.models import HandicapMode
        try:
            cfg = tournament.low_net_championship_config
            data = {
                'handicap_mode': cfg.handicap_mode,
                'net_percent'  : cfg.net_percent,
                'entry_fee'    : float(cfg.entry_fee),
                'payouts'      : cfg.payouts,
                'excluded_player_ids': cfg.excluded_player_ids or [],
            }
        except LowNetChampionshipConfig.DoesNotExist:
            data = {
                'handicap_mode': HandicapMode.NET,
                'net_percent'  : 100,
                'entry_fee'    : 0.00,
                'payouts'      : [],
                'excluded_player_ids': [],
            }
        return Response(data)

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import LowNetChampionshipConfig
        d = request.data
        payouts = d.get('payouts', [])

        # Nobody should be worse off for playing better. Winning 36-hole money
        # disqualifies a golfer from the day bet, so if the last paying
        # championship place pays less than day-bet 1st, finishing in the money
        # actively costs them money. Checked HERE and not only in the UI, so an
        # API caller cannot post a table that fails it.
        reason = _day_bet_floor_problem(tournament, payouts)
        if reason:
            return Response({'detail': reason},
                            status=status.HTTP_400_BAD_REQUEST)

        cfg, _ = LowNetChampionshipConfig.objects.update_or_create(
            tournament = tournament,
            defaults   = {
                'handicap_mode': d.get('handicap_mode', 'net'),
                'net_percent'  : int(d.get('net_percent', 100)),
                'entry_fee'    : d.get('entry_fee', 0.00),
                'payouts'      : payouts,
                'excluded_player_ids': d.get('excluded_player_ids', []) or [],
            },
        )
        return Response({
            'handicap_mode': cfg.handicap_mode,
            'net_percent'  : cfg.net_percent,
            'entry_fee'    : float(cfg.entry_fee),
            'payouts'      : cfg.payouts,
        }, status=status.HTTP_200_OK)


class DayBetSetupView(APIView):
    """
    GET  /api/rounds/{id}/day-bet/setup/ — current config or defaults.
    POST /api/rounds/{id}/day-bet/setup/ — create or update the day bet.

    POST body: ``entry_fee``, ``payouts``.

    The day bet lives on the FINAL round of a multi-round individual-play
    tournament. Posting it also re-runs the floor guard from the other side:
    day-bet 1st may not exceed the last paying championship place, or the
    36-hole DQ costs a golfer money.
    """
    def _round(self, request, pk):
        return account_get_or_404(Round, request.user.account, pk=pk)

    def get(self, request, pk):
        round_obj = self._round(request, pk)
        cfg = getattr(round_obj, 'day_bet_config', None)
        t = round_obj.tournament

        # Everything the setup screen needs to explain itself, resolved here
        # rather than on the phone: the floor it must clear is the
        # CHAMPIONSHIP's last paying place, which the client would otherwise
        # have to fetch and re-derive.
        champ = None
        if t is not None:
            champ = (getattr(t, 'low_net_championship_config', None)
                     or getattr(t, 'stableford_championship_config', None))

        field = 0
        if t is not None:
            from tournament.models import FoursomeMembership
            field = (FoursomeMembership.objects
                     .filter(foursome__round__tournament=t,
                             player__is_phantom=False)
                     .values('player_id').distinct().count())

        # **The pool is the ELIGIBLE count, not the field.** The championship
        # money winners do not pay in, and the Mini Singles day-2 finalists
        # are not in the bet at all — so eight golfers paying for two places
        # is a pot of six entries, not eight. `day_bet_summary` computes it
        # that way once the round exists; this is the same arithmetic before
        # anyone has teed off, when WHO is in the money is not knowable but
        # HOW MANY places pay already is.
        paying_places = sum(
            1 for p in ((champ.payouts if champ else []) or [])
            if (p.get('amount') or 0) > 0)
        finalists = 0
        if t is not None:
            try:
                from services.mini_singles import day2_finalist_ids
                finalists = len(day2_finalist_ids(t))
            except Exception:                            # noqa: BLE001
                finalists = 0
        expected_eligible = max(0, field - paying_places - finalists)

        reason = None
        if t is None:
            reason = 'The day bet belongs to a tournament round.'
        elif (t.total_rounds or 0) < 2:
            reason = ('The day bet needs more than one round — it pays a '
                      'great single round from somebody out of contention '
                      'for the 36-hole win.')
        elif round_obj.round_number != t.total_rounds:
            reason = (f'The day bet is the final round only. This is round '
                      f'{round_obj.round_number} of {t.total_rounds}.')

        return Response({
            'entry_fee'          : float(cfg.entry_fee) if cfg else 0.00,
            'payouts'            : cfg.payouts if cfg else [],
            'configured'         : cfg is not None,
            'eligible'           : reason is None,
            'reason'             : reason,
            'round_number'       : round_obj.round_number,
            'total_rounds'       : t.total_rounds if t else 0,
            'field_size'         : field,
            'paying_places'      : paying_places,
            'absent_count'       : finalists,
            # What the pot will actually be built from.
            'expected_eligible'  : expected_eligible,
            # The last paying championship place. Day-bet 1st may not exceed
            # it, or a golfer is better off DQ'ing the 36 holes.
            'championship_payouts': (champ.payouts if champ else []),
        })

    def post(self, request, pk):
        from games.models import DayBetConfig
        from services.payout import check_day_bet_floor

        round_obj  = self._round(request, pk)
        tournament = round_obj.tournament
        if tournament is None:
            return Response(
                {'detail': 'The day bet belongs to a tournament round.'},
                status=status.HTTP_400_BAD_REQUEST)
        if tournament.total_rounds < 2:
            return Response(
                {'detail': 'The day bet needs more than one round — it pays a '
                           'great single round from somebody out of contention '
                           'for the 36-hole win.'},
                status=status.HTTP_400_BAD_REQUEST)

        payouts = request.data.get('payouts', [])
        champ = getattr(tournament, 'low_net_championship_config', None) or \
            getattr(tournament, 'stableford_championship_config', None)
        if champ is not None:
            reason = check_day_bet_floor(champ.payouts, payouts)
            if reason:
                return Response({'detail': reason},
                                status=status.HTTP_400_BAD_REQUEST)

        cfg, _ = DayBetConfig.objects.update_or_create(
            round    = round_obj,
            defaults = {'entry_fee': request.data.get('entry_fee', 0.00),
                        'payouts'  : payouts},
        )
        return Response({'entry_fee': float(cfg.entry_fee),
                         'payouts'  : cfg.payouts})

    def delete(self, request, pk):
        """Turn the day bet off — the event simply does not play one.

        A TD who set it up and changed his mind had no way back: the setup
        screen could only save, and an entry of 0 is a configured bet worth
        nothing rather than no bet at all, which still draws a board and a
        tab. Deleting the config is the honest 'we are not playing this'.

        Nothing is lost. The day bet stores no results — its standings are
        derived from the round's scores every time they are asked for — so
        this removes a SETTING, not a record of anything played.
        """
        from games.models import DayBetConfig
        round_obj = self._round(request, pk)
        deleted, _ = DayBetConfig.objects.filter(round=round_obj).delete()
        return Response({'configured': False, 'deleted': bool(deleted)})


class DayBetView(APIView):
    """GET /api/rounds/{id}/day-bet/ — the day-bet board."""
    def get(self, request, pk):
        from services.day_bet import day_bet_summary
        round_obj = round_for_reader(request.user, pk)
        summary = day_bet_summary(round_obj)
        if summary is None:
            return Response({'configured': False})
        return Response(summary)


class TournamentLowNetView(APIView):
    """GET /api/tournaments/{id}/low-net/ — cumulative Low Net standings."""
    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from services.low_net_championship import low_net_championship_summary
        return Response(low_net_championship_summary(tournament))


class TournamentStablefordSetupView(APIView):
    """GET/POST /api/tournaments/{id}/stableford/setup/ — Stableford Championship
    config (editable 6-bucket table, Net%/Gross, pool payouts)."""
    _PTS = ['pts_albatross', 'pts_eagle', 'pts_birdie',
            'pts_par', 'pts_bogey', 'pts_double']

    def _dict(self, cfg):
        return {
            'configured'         : True,
            'handicap_mode'      : cfg.handicap_mode,
            'net_percent'        : cfg.net_percent,
            'entry_fee'          : float(cfg.entry_fee),
            'payouts'            : cfg.payouts or [],
            'excluded_player_ids': cfg.excluded_player_ids or [],
            **{k: getattr(cfg, k) for k in self._PTS},
        }

    @staticmethod
    def _num_players(tournament):
        from tournament.models import FoursomeMembership
        return (FoursomeMembership.objects
                .filter(foursome__round__tournament=tournament,
                        player__is_phantom=False)
                .values('player_id').distinct().count())

    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import StablefordChampionshipConfig
        cfg = StablefordChampionshipConfig.objects.filter(
            tournament=tournament).first()
        num = self._num_players(tournament)
        if cfg is not None:
            return Response({'num_players': num, **self._dict(cfg)})
        return Response({
            'num_players': num,
            'configured': False, 'handicap_mode': 'net', 'net_percent': 100,
            'entry_fee': 0.00, 'payouts': [], 'excluded_player_ids': [],
            'pts_albatross': 5, 'pts_eagle': 4, 'pts_birdie': 3,
            'pts_par': 2, 'pts_bogey': 1, 'pts_double': 0,
        })

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from api.serializers import StablefordChampionshipSetupSerializer
        ser = StablefordChampionshipSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from games.models import StablefordChampionshipConfig
        cfg, _ = StablefordChampionshipConfig.objects.update_or_create(
            tournament=tournament,
            defaults={
                'handicap_mode'      : d['handicap_mode'],
                'net_percent'        : d['net_percent'],
                'entry_fee'          : d['entry_fee'],
                'payouts'            : d['payouts'],
                'excluded_player_ids': d.get('excluded_player_ids', []),
                **{k: d[k] for k in self._PTS},
            },
        )
        if 'stableford_championship' not in (tournament.active_games or []):
            tournament.active_games = (list(tournament.active_games or [])
                                       + ['stableford_championship'])
            tournament.save(update_fields=['active_games'])
        return Response(self._dict(cfg), status=status.HTTP_201_CREATED)


class TournamentTiltSetupView(APIView):
    """GET/POST /api/tournaments/{id}/tilt/setup/ — Tilt as the tournament's
    scoring method: Net%/Gross and the standard pool. The table is fixed."""

    def _dict(self, cfg):
        return {
            'configured'         : True,
            'handicap_mode'      : cfg.handicap_mode,
            'net_percent'        : cfg.net_percent,
            'entry_fee'          : float(cfg.entry_fee),
            'payouts'            : cfg.payouts or [],
            'excluded_player_ids': cfg.excluded_player_ids or [],
        }

    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import TiltChampionshipConfig
        cfg = TiltChampionshipConfig.objects.filter(tournament=tournament).first()
        num = TournamentStablefordSetupView._num_players(tournament)
        if cfg is not None:
            return Response({'num_players': num, **self._dict(cfg)})
        return Response({
            'num_players': num, 'configured': False, 'handicap_mode': 'net',
            'net_percent': 100, 'entry_fee': 0.00, 'payouts': [],
            'excluded_player_ids': [],
        })

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from api.serializers import TiltSetupSerializer
        ser = TiltSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from games.models import TiltChampionshipConfig
        cfg, _ = TiltChampionshipConfig.objects.update_or_create(
            tournament=tournament,
            defaults={
                'handicap_mode'      : d['handicap_mode'],
                'net_percent'        : d['net_percent'],
                'entry_fee'          : d['entry_fee'],
                'payouts'            : d['payouts'],
                'excluded_player_ids': d.get('excluded_player_ids', []),
            },
        )
        if 'tilt_championship' not in (tournament.active_games or []):
            tournament.active_games = (list(tournament.active_games or [])
                                       + ['tilt_championship'])
            tournament.save(update_fields=['active_games'])
        return Response(self._dict(cfg), status=status.HTTP_201_CREATED)


class TournamentTiltView(APIView):
    """GET /api/tournaments/{id}/tilt/ — cumulative Tilt standings."""
    def get(self, request, pk):
        tournament = tournament_for_reader(request.user, pk)
        from services.tilt_championship import tilt_championship_summary
        return Response(tilt_championship_summary(tournament))


class RoadTripSetupView(APIView):
    """GET/POST/DELETE /api/tournaments/{id}/road-trip/setup/

    The trip's settings. DELETE turns the FORMAT off — a different act from
    turning one TITLE off, which is a POST with `net_on`/`gross_on`.
    """

    def _dict(self, tournament, cfg):
        from services.road_trip import road_trip_on
        base = {
            'on'             : road_trip_on(tournament),
            'total_rounds'   : tournament.total_rounds,
            'rounds_to_count': (tournament.rounds_to_count
                                or tournament.total_rounds),
            'counting_rule'  : tournament.counting_rule_label,
        }
        if cfg is None:
            return {**base, 'configured': False,
                    'net_on': True, 'gross_on': True,
                    'handicap_mode': 'updated',
                    'net_max_double_bogey': True,
                    'gross_max_double_bogey': False}
        return {
            **base,
            'configured'            : True,
            'net_on'                : cfg.net_on,
            'gross_on'              : cfg.gross_on,
            'handicap_mode'         : cfg.handicap_mode,
            'net_max_double_bogey'  : cfg.net_max_double_bogey,
            'gross_max_double_bogey': cfg.gross_max_double_bogey,
        }

    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import RoadTripConfig
        cfg = RoadTripConfig.objects.filter(tournament=tournament).first()
        return Response(self._dict(tournament, cfg))

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from api.serializers import RoadTripSetupSerializer
        ser = RoadTripSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from games.models import RoadTripConfig
        cfg, _ = RoadTripConfig.objects.update_or_create(
            tournament=tournament,
            defaults={
                'net_on'                : d['net_on'],
                'gross_on'              : d['gross_on'],
                'handicap_mode'         : d['handicap_mode'],
                'net_max_double_bogey'  : d['net_max_double_bogey'],
                'gross_max_double_bogey': d['gross_max_double_bogey'],
            },
        )
        # Record what everybody is playing off today, so `locked` has a
        # number to lock TO. Never overwrites an existing entry.
        from services.road_trip import apply_indexes, capture_starting_indexes
        capture_starting_indexes(tournament)
        # And push the resulting handicaps onto the rounds not yet played —
        # switching to `locked` on day four has to reach round five.
        apply_indexes(tournament)

        # **The trip REPLACES the championship it sits where.** A road trip is
        # its own best-m-of-n competition with its own two titles; leaving
        # `low_net` or `stableford_championship` on would put a second board
        # beside it ranking the same golfers by a different rule.
        active = [g for g in (tournament.active_games or [])
                  if g not in ('low_net', 'stableford_championship',
                           'tilt_championship')]
        if 'road_trip' not in active:
            active.append('road_trip')
        if active != (tournament.active_games or []):
            tournament.active_games = active
            tournament.save(update_fields=['active_games'])
        return Response(self._dict(tournament, cfg),
                        status=status.HTTP_201_CREATED)

    def delete(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import RoadTripConfig
        RoadTripConfig.objects.filter(tournament=tournament).delete()
        if 'road_trip' in (tournament.active_games or []):
            tournament.active_games = [g for g in tournament.active_games
                                       if g != 'road_trip']
            tournament.save(update_fields=['active_games'])
        return Response(status=status.HTTP_204_NO_CONTENT)


class RoundFieldGamesView(APIView):
    """POST /api/rounds/{id}/field-games/ — set a round's FIELD games.

    The organiser's games for one round, as against a group's own, which the
    group sets and settles for itself.

    **Editable any time before or during the round; final once it closes.**
    A game added mid-round is scored from hole 1 off the scores already
    entered — every engine in this app reads the round's holes rather than
    accumulating as it goes, so there is nothing to back-fill. What cannot
    happen is a change after the round is complete: those results have been
    read, and in a trip they have already been settled among the groups.

    Round-level only. A game the TD turns OFF is removed from
    `active_games`; its config row is LEFT where it is, so turning it back on
    in the same breath does not lose the stake and the payout table. A round
    that finishes with the game off simply never reads it.
    """
    #: The games a field plays together — every group scored on one board.
    #: A group's own games (Skins, Nassau, Wolf) are not here: the group sets
    #: them on its own screen and settles them itself.
    FIELD_GAMES = ('low_net_round', 'better_ball', 'irish_rumble',
                   'hot_spot', 'forty_balls')

    #: Four of those five rank the same groups into the SAME pool, so a round
    #: runs one of them.  Stroke Play is not here: it is an overlay the board
    #: emits for every individual-ball round and sits happily beside any of
    #: them.  The client enforces this from the catalog's own `excludes`
    #: (`applyGameToggle`), and it is repeated here because an endpoint that
    #: trusts the client for a rule is an endpoint without the rule.
    #:
    #: Note the four SERVICES still only guard Rumble <-> Better Ball
    #: (`refuse_if_better_ball` / `_refuse_if_rumble`); Hot Seat and 40 Balls
    #: guard nothing.  This gate is what keeps the pair out of
    #: `active_games` in the first place, by this route.
    ONE_OF_THESE = ('better_ball', 'irish_rumble', 'hot_spot', 'forty_balls',
                    'oakmont_swat')

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from core.models import RoundStatus as _RS
        if round_obj.status == _RS.COMPLETE:
            return Response(
                {'detail': f'Round {round_obj.round_number} is complete, so '
                           f'its side games are final.'},
                status=status.HTTP_409_CONFLICT)

        wanted = request.data.get('games')
        if not isinstance(wanted, list):
            return Response({'detail': 'games must be a list.'},
                            status=status.HTTP_400_BAD_REQUEST)
        bad = [g for g in wanted if g not in self.FIELD_GAMES]
        if bad:
            return Response(
                {'detail': f"Not a field game: {', '.join(map(str, bad))}."},
                status=status.HTTP_400_BAD_REQUEST)

        clash = [g for g in self.ONE_OF_THESE if g in wanted]
        if len(clash) > 1:
            from core.models import GameType
            names = [GameType(g).label for g in clash]
            named = ' and '.join([', '.join(names[:-1]), names[-1]])
            return Response(
                {'detail': '{} rank the same groups into the same pool, so a '
                           'round runs one of them.'.format(named)},
                status=status.HTTP_400_BAD_REQUEST)

        before = list(round_obj.active_games or [])
        # Everything that is NOT a field game is the group's and is left
        # exactly as it is — this endpoint speaks for the organiser only.
        keep = [g for g in before if g not in self.FIELD_GAMES]
        after = keep + [g for g in self.FIELD_GAMES if g in wanted]
        if after != before:
            round_obj.active_games = after
            round_obj.save(update_fields=['active_games'])
            _notify_field_games(round_obj, before, after)
        return Response({
            'round_id'    : round_obj.id,
            'round_number': round_obj.round_number,
            'active_games': after,
            'field_games' : [g for g in after if g in self.FIELD_GAMES],
            'editable'    : True,
        })


def _notify_field_games(round_obj, before, after):
    """Tell the group what the organiser changed.

    **The group is notified** (the packet's rule): a game that appears on the
    board mid-round without a word looks like a fault, and one that vanishes
    looks like money disappearing. Best-effort — a chat that will not post is
    not a reason to refuse the change the TD has already made.
    """
    # **The enum's labels, not a second copy of them.** This dict listed the
    # four games by hand and was indexed with `labels[g]`, so a game added to
    # FIELD_GAMES without being added here would raise a KeyError inside a
    # best-effort notify — a 500 on a change the TD had already made. The one
    # name that differs from the enum is Stroke Play, which is stored
    # `low_net_round`; and Hot Seat is why this matters, since its label moved
    # on 15 Oct 2026 while its slug did not.
    from core.models import GameType
    labels = {g: GameType(g).label for g in RoundFieldGamesView.FIELD_GAMES}
    labels['low_net_round'] = 'Stroke Play'
    fields = RoundFieldGamesView.FIELD_GAMES
    added   = [g for g in after if g in fields and g not in before]
    removed = [g for g in before if g in fields and g not in after]
    if not (added or removed):
        return
    parts = []
    if added:
        parts.append('added ' + ', '.join(labels[g] for g in added))
    if removed:
        parts.append('removed ' + ', '.join(labels[g] for g in removed))
    try:
        from django.utils import timezone
        from services.messaging import get_or_create_thread, post_event
        post_event(
            get_or_create_thread(round_obj),
            # Keyed on WHAT changed plus the minute it changed in. Keyed on
            # the resulting state alone, a TD who removed a game and put it
            # back would get no second notice — and the group would be told
            # once about a board that had moved twice. The minute collapses a
            # double-submit, which is the only duplicate worth swallowing.
            event_key=('field_games:{}:{}:{}:{}'.format(
                round_obj.id, ','.join(added), ','.join(removed),
                timezone.now().strftime('%Y%m%d%H%M'))),
            body=(f'Side games for round {round_obj.round_number}: '
                  + ' and '.join(parts) + '.'),
        )
    except Exception:
        # Best-effort: a chat that will not post is not a reason to refuse a
        # change the TD has already made.
        pass


class RoadTripHandicapsView(APIView):
    """GET/POST /api/tournaments/{id}/road-trip/handicaps/

    The trip's golfers and what they are playing off, and the organiser's
    manual adjustment.

    **An adjustment applies from the next UNPLAYED round.** Not from the round
    the organiser happens to be looking at: a round with scores on it has
    already been scored on the old number, and moving it would rewrite cards
    the group has signed for. The server decides which round that is rather
    than trusting a client that drew its screen a hole ago.

    **A reason is required**, and it is shown to the group. An index cut
    mid-trip is the organiser taking strokes off somebody in a competition he
    is losing money in; stating why is what keeps it a ruling rather than a
    rumour.
    """

    def _next_unplayed(self, tournament):
        """The first round with no scores — where an adjustment starts."""
        from scoring.models import HoleScore
        scored = set(
            HoleScore.objects
            .filter(foursome__round__tournament=tournament,
                    gross_score__isnull=False)
            .values_list('foursome__round_id', flat=True).distinct())
        for r in tournament.rounds.order_by('round_number'):
            if r.id not in scored:
                return r
        return None

    def _dict(self, tournament):
        from services.road_trip import _config, index_for
        from services.road_trip import road_trip_standings
        config = _config(tournament)
        if config is None:
            return {}
        nxt = self._next_unplayed(tournament)
        adjustments = list(tournament.road_trip_index_adjustments.all())

        # The field, and each golfer's average net so far — the figure the
        # adjust sheet puts the decision beside, because "cut him" with no
        # number attached is an argument rather than a ruling.
        net_board = road_trip_standings(tournament, 'net') or {}
        played, totals = {}, {}
        for group in ('ranked', 'qualifying', 'ineligible'):
            for row in net_board.get(group, []):
                cells = [c for c in row['cells'] if c['to_par'] is not None]
                if cells:
                    played[row['player_id']] = len(cells)
                    totals[row['player_id']] = sum(c['to_par'] for c in cells)

        seen, golfers = set(), []
        for fs in (Foursome.objects.filter(round__tournament=tournament)
                   .prefetch_related('memberships__player')):
            for m in fs.memberships.all():
                if m.player.is_phantom or m.player_id in seen:
                    continue
                seen.add(m.player_id)
                mine = [a for a in adjustments if a.player_id == m.player_id]
                latest = max(mine, key=lambda a: (a.from_round_number,
                                                  a.created_at)) if mine else None
                n = played.get(m.player_id, 0)
                golfers.append({
                    'player_id'   : m.player_id,
                    'name'        : m.player.name,
                    'index'       : float(m.player.handicap_index),
                    'trip_index'  : float(index_for(
                        tournament, m.player,
                        nxt.round_number if nxt else 1)),
                    'rounds_played': n,
                    'average_net_to_par': (round(totals[m.player_id] / n, 1)
                                           if n else None),
                    'adjusted'    : latest is not None,
                    'adjustment'  : None if latest is None else {
                        'from_round': latest.from_round_number,
                        'index'     : float(latest.handicap_index),
                        'reason'    : latest.reason,
                    },
                })
        golfers.sort(key=lambda g: g['name'])
        return {
            'handicap_mode': config.handicap_mode,
            'next_round'   : None if nxt is None else {
                'round_number': nxt.round_number,
                'course'      : nxt.course.name if nxt.course_id else '',
            },
            'golfers'      : golfers,
        }

    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        return Response(self._dict(tournament))

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import RoadTripConfig, RoadTripIndexAdjustment
        if not RoadTripConfig.objects.filter(tournament=tournament).exists():
            return Response({'detail': 'This tournament is not a road trip.'},
                            status=status.HTTP_400_BAD_REQUEST)

        from decimal import Decimal
        player_id = request.data.get('player_id')
        index     = request.data.get('handicap_index')
        reason    = (request.data.get('reason') or '').strip()
        if not reason:
            return Response(
                {'detail': 'A reason is required — it is shown to the group.'},
                status=status.HTTP_400_BAD_REQUEST)
        try:
            index = Decimal(str(index))
        except Exception:
            return Response({'detail': 'handicap_index must be a number.'},
                            status=status.HTTP_400_BAD_REQUEST)

        player = account_get_or_404(Player, request.user.account, pk=player_id)
        nxt = self._next_unplayed(tournament)
        if nxt is None:
            return Response(
                {'detail': 'Every round has been played, so there is nothing '
                           'left for an adjustment to apply to.'},
                status=status.HTTP_409_CONFLICT)

        RoadTripIndexAdjustment.objects.create(
            tournament=tournament, player=player,
            from_round_number=nxt.round_number,
            handicap_index=index, reason=reason)

        # The adjustment is not a note — it has to reach the rounds it
        # governs before they are scored.
        from services.road_trip import apply_indexes
        apply_indexes(tournament)
        return Response(self._dict(tournament),
                        status=status.HTTP_201_CREATED)


class RoadTripResultView(APIView):
    """GET /api/tournaments/{id}/road-trip/ — both titles, ranked."""
    def get(self, request, pk):
        tournament = tournament_for_reader(request.user, pk)
        from services.road_trip import road_trip_summary
        return Response(road_trip_summary(tournament))


class TournamentDreamRoundSetupView(APIView):
    """GET/POST/DELETE /api/tournaments/{id}/dream-round/setup/

    The TD's two pools. DELETE turns the GAME off — a different act from
    turning one POOL off, which is a POST with `gross_on`/`net_on`.
    """

    @staticmethod
    def _num_players(tournament):
        from tournament.models import FoursomeMembership
        return (FoursomeMembership.objects
                .filter(foursome__round__tournament=tournament,
                        player__is_phantom=False)
                .values('player_id').distinct().count())

    def _dict(self, tournament, cfg):
        from services.dream_round import dream_round_available, _round_meta
        ok, reason = dream_round_available(tournament)
        base = {
            'num_players': self._num_players(tournament),
            # The gate travels WITH the config so the setup screen says why it
            # cannot be saved rather than re-deriving the rule client-side.
            'available'  : ok,
            'unavailable_reason': reason,
            'rounds'     : _round_meta(tournament),
        }
        if cfg is None:
            return {
                **base,
                'configured': False,
                'gross_on': True, 'net_on': True,
                'gross_entry_fee': 0.00, 'gross_payouts': [],
                'net_entry_fee': 0.00, 'net_payouts': [],
                'excluded_player_ids': [],
            }
        return {
            **base,
            'configured'     : True,
            'gross_on'       : cfg.gross_on,
            'net_on'         : cfg.net_on,
            'gross_entry_fee': float(cfg.gross_entry_fee),
            'gross_payouts'  : cfg.gross_payouts or [],
            'net_entry_fee'  : float(cfg.net_entry_fee),
            'net_payouts'    : cfg.net_payouts or [],
            'excluded_player_ids': cfg.excluded_player_ids or [],
        }

    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import DreamRoundConfig
        cfg = DreamRoundConfig.objects.filter(tournament=tournament).first()
        return Response(self._dict(tournament, cfg))

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from services.dream_round import dream_round_available
        ok, reason = dream_round_available(tournament)
        if not ok:
            # Refused at the API, not only greyed in the client: the rule is
            # about the EVENT, and a round can be added or shortened after the
            # screen was drawn.
            return Response({'detail': reason},
                            status=status.HTTP_400_BAD_REQUEST)

        from api.serializers import DreamRoundSetupSerializer
        ser = DreamRoundSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from games.models import DreamRoundConfig
        cfg, _ = DreamRoundConfig.objects.update_or_create(
            tournament=tournament,
            defaults={
                'gross_on'       : d['gross_on'],
                'net_on'         : d['net_on'],
                'gross_entry_fee': d['gross_entry_fee'],
                'gross_payouts'  : d['gross_payouts'],
                'net_entry_fee'  : d['net_entry_fee'],
                'net_payouts'    : d['net_payouts'],
                'excluded_player_ids': d.get('excluded_player_ids', []),
            },
        )
        if 'dream_round' not in (tournament.active_games or []):
            tournament.active_games = (list(tournament.active_games or [])
                                       + ['dream_round'])
            tournament.save(update_fields=['active_games'])
        return Response(self._dict(tournament, cfg),
                        status=status.HTTP_201_CREATED)

    def delete(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        from games.models import DreamRoundConfig
        DreamRoundConfig.objects.filter(tournament=tournament).delete()
        if 'dream_round' in (tournament.active_games or []):
            tournament.active_games = [g for g in tournament.active_games
                                       if g != 'dream_round']
            tournament.save(update_fields=['active_games'])
        return Response(status=status.HTTP_204_NO_CONTENT)


class TournamentDreamRoundView(APIView):
    """GET /api/tournaments/{id}/dream-round/ — both pools, ranked, with the cards."""
    def get(self, request, pk):
        tournament = tournament_for_reader(request.user, pk)
        from services.dream_round import dream_round_summary
        return Response(dream_round_summary(tournament))


class TournamentStablefordView(APIView):
    """GET /api/tournaments/{id}/stableford/ — cumulative Stableford standings."""
    def get(self, request, pk):
        tournament = tournament_for_reader(request.user, pk)
        from services.stableford_championship import stableford_championship_summary
        return Response(stableford_championship_summary(tournament))


class TournamentLeaderboardView(APIView):
    """
    GET /api/tournaments/{id}/leaderboard/

    Returns all active tournament-level game standings in one payload.
    Supports: low_net (Low Net Championship), match_play (Match Play summary).
    Per-round game results (Irish Rumble, Pink Ball, etc.) live on the
    per-round leaderboard endpoint (/api/rounds/{id}/leaderboard/).
    """
    def get(self, request, pk):
        # Own-account OR a phone-matched participant (scorer included). Closes
        # the prior open-by-id read while keeping cross-account scorers/viewers.
        tournament = tournament_for_reader(
            request.user, pk,
            base=Tournament.objects.prefetch_related(
                'rounds__foursomes__memberships__player',
            ),
        )
        active_games = list(tournament.active_games or [])

        # **Dream Round is an EVENT game, but it can end up on the rounds.** The
        # wizard puts it on the tournament; the per-round game picker can put it
        # on a round, and a TD who did that has said his event plays it — where
        # he said it is not the point. Without this the tab never appears, the
        # gear never offers `Configure Dream Round`, and the game is unreachable
        # with its own rows sitting in the database. Reported from testing.
        if ('dream_round' not in active_games
                and any('dream_round' in (r.active_games or [])
                        for r in tournament.rounds.all())):
            active_games.append('dream_round')

        games: dict  = {}

        # Optional round_id filter — show standings for this round only
        round_id_filter = request.query_params.get('round_id')
        round_filter = None
        if round_id_filter:
            try:
                round_filter = int(round_id_filter)
            except (ValueError, TypeError):
                pass

        if 'low_net' in active_games:
            from services.low_net_championship import low_net_championship_summary
            games['low_net'] = {
                'label'  : 'Stroke Play Championship',
                **low_net_championship_summary(tournament, round_id=round_filter),
            }

        if 'stableford_championship' in active_games:
            from services.stableford_championship import stableford_championship_summary
            games['stableford_championship'] = {
                'label': 'Stableford Championship',
                **stableford_championship_summary(tournament),
            }

        if 'tilt_championship' in active_games:
            from services.tilt_championship import tilt_championship_summary
            games['tilt_championship'] = {
                'label': 'Tilt',
                **tilt_championship_summary(tournament),
            }

        # Dream Round — the ONE side game that spans the event, so it takes no
        # round suffix and sits between the championship and the per-round
        # side games.
        if 'dream_round' in active_games:
            from services.dream_round import dream_round_available, dream_round_summary
            summary = dream_round_summary(tournament)
            if summary:
                games['dream_round'] = {'label': 'Dream Round', **summary}
            else:
                # **The tab exists before the config does.** A game with no
                # board is how a TD finds the setup — hiding it until he has
                # configured it means he has to already know where to look.
                ok, reason = dream_round_available(tournament)
                games['dream_round'] = {
                    'label': 'Dream Round',
                    'pools': [],
                    'rounds': [],
                    'n_rounds': tournament.rounds.count(),
                    'n_courses': 0,
                    'course_legend': [],
                    'live_label': '',
                    'is_final': False,
                    'configured': False,
                    'available': ok,
                    'unavailable_reason': reason,
                }

        # **The way IN, independent of whether the game is on.** The tab and
        # the gear item both keyed off `active_games`, so an event created
        # without Dream Round had no path to it at all — and the setup POST is
        # what TURNS it on, so the only door was behind the door. Every other
        # tournament game is configured at create time or never; this is the
        # one that can be added later, and now can be. Reported from testing,
        # twice.
        from services.dream_round import dream_round_available as _ecl_ok
        _ok, _reason = _ecl_ok(tournament)
        dream_round_offer = {
            'available'  : _ok,
            'reason'     : _reason,
            'configured' : 'dream_round' in active_games,
            # Under two rounds the game is not a possibility to explain, it is
            # the wrong shape of event — the wizard hides the entry for the
            # same reason rather than disabling it.
            'offer'      : tournament.rounds.count() >= 2,
        }

        # Road Trip — the tournament's own championship when it is a trip,
        # so it takes the FIRST tab, where the stroke-play board would be.
        if 'road_trip' in active_games:
            from services.road_trip import road_trip_summary
            summary = road_trip_summary(tournament)
            if summary:
                games['road_trip'] = {'label': 'Road Trip', **summary}

        if 'match_play' in active_games:
            from services.tournament_match_play import tournament_match_play_summary
            brackets = []
            for round_obj in tournament.rounds.order_by('round_number'):
                for foursome in round_obj.foursomes.order_by('group_number'):
                    try:
                        summary = tournament_match_play_summary(foursome)
                        summary['round_number'] = round_obj.round_number
                        summary['group_number'] = foursome.group_number
                        brackets.append(summary)
                    except Exception:
                        pass  # foursome has no match play bracket yet
            block = {
                'label'   : 'Mini Singles Bracket',
                'brackets': brackets,
            }
            # The two-stage view, when the tournament runs the full game.
            from services.mini_singles import mini_singles_summary
            two_stage = mini_singles_summary(tournament)
            if two_stage is not None:
                block['mini_singles'] = two_stage
            games['match_play'] = block

        # The day bet is the LAST tab and is named for what it pays —
        # "Day bet · R2" — never a tournament name beside a cut-off word.
        from games.models import DayBetConfig
        from services.day_bet import day_bet_summary
        day_bet_cfg = (DayBetConfig.objects
                       .filter(round__tournament=tournament)
                       .select_related('round')
                       .order_by('-round__round_number').first())
        if day_bet_cfg is not None:
            summary = day_bet_summary(day_bet_cfg.round)
            if summary is not None:
                games['day_bet'] = {'label': summary['label'], **summary}

        game_settings.attach(games)

        return Response({
            'tournament_id'  : tournament.id,
            'tournament_name': tournament.name,
            'active_games'   : active_games,
            'dream_round_offer' : dream_round_offer,
            # The chip strip: mode, allowance and the counting rule, all read
            # from the tournament rather than guessed per board.
            'scoring'        : {
                'method'        : tournament.scoring_method,
                'handicap_mode' : tournament.handicap_mode,
                'net_percent'   : tournament.net_percent,
                'total_rounds'  : tournament.total_rounds,
                'rounds_to_count': tournament.rounds_to_count,
                'counting_rule' : tournament.counting_rule_label,
                # One line, once, on every net board.
                'cap_note'      : ('No hole counts for more than net double '
                                   'bogey — par + 2, plus any strokes you get '
                                   'on that hole.'),
            },
            # Same one writer as the casual board — a tournament tab must
            # not state its settings in different words.
            'games'          : games,
        })


class RoundHandicapBasisView(APIView):
    """
    GET    /api/rounds/{id}/handicap-basis/ — the basis for this round, where
           it comes from, and the tees that could be one.
    POST   — {"tee_id": N} sets it on the round and REMEMBERS it on the
             course; {"remember_on_course": false} declines the second half.
    DELETE — back to whatever the course or tournament says, and if neither,
             to the shipped per-group rule.

    **A round, not a foursome.** The basis governs every handicap in the
    round, so setting it from one group's screen would still move the other
    groups -- which is why this is OWN-ACCOUNT only rather than open to a
    designated scorer the way the tee editor is. A scorer keeps his own
    group's card; the field's reference is the TD's.

    This is the casual path as much as the tournament one. A casual round has
    no tournament to hold the setting, which is exactly why the default lives
    on the COURSE -- see `scoring.handicap.basis_rating_for`.
    """

    def _round(self, request, pk):
        from tournament.models import Round
        return account_get_or_404(
            Round, request.user.account, pk=pk,
            base=Round.objects.select_related(
                'course__default_basis_tee', 'handicap_basis_tee',
                'tournament__handicap_basis_tee'),
        )

    def _candidates(self, rnd):
        from core.models import Tee
        return (Tee.objects
                .filter(course_id=rnd.course_id, superseded_by__isnull=True)
                .select_related('course')
                .order_by('sex', '-course_rating'))

    def _row(self, t):
        return {'tee_id': t.id, 'tee_name': t.tee_name, 'sex': t.sex or '',
                'par': t.par, 'course_rating': float(t.course_rating),
                'slope': t.slope}

    def _payload(self, rnd):
        tee = _basis_tee_for_round(rnd)
        # Where it came from, because "why is this the basis" is the question
        # a TD asks when the number surprises him.
        if rnd.handicap_basis_tee_id:
            source = 'round'
        elif getattr(rnd.tournament, 'handicap_basis_tee_id', None):
            source = 'tournament'
        elif rnd.course.default_basis_tee_id:
            source = 'course'
        else:
            source = None
        return {
            'basis': self._row(tee) if tee else None,
            'source': source,
            'course_name': rnd.course.name,
            'candidates': [self._row(t) for t in self._candidates(rnd)],
            'locked': _round_has_real_score(rnd),
        }

    def get(self, request, pk):
        return Response(self._payload(self._round(request, pk)))

    def post(self, request, pk):
        rnd = self._round(request, pk)
        if _round_has_real_score(rnd):
            return Response(
                {'detail': 'Somebody has already teed off. Changing the basis '
                           'now would re-net holes that have been played.'},
                status=400)
        tee_id = request.data.get('tee_id')
        if tee_id in (None, ''):
            return Response({'detail': 'tee_id is required.'}, status=400)
        tee = self._candidates(rnd).filter(pk=tee_id).first()
        if tee is None:
            return Response(
                {'detail': 'That tee is not on this round\'s course.'},
                status=400)

        rnd.handicap_basis_tee = tee
        rnd.save(update_fields=['handicap_basis_tee'])
        if request.data.get('remember_on_course', True):
            course = rnd.course
            if course.default_basis_tee_id is None:
                course.default_basis_tee = tee
                course.save(update_fields=['default_basis_tee'])
        rnd.refresh_from_db()
        return Response(self._payload(rnd))

    def delete(self, request, pk):
        rnd = self._round(request, pk)
        if _round_has_real_score(rnd):
            return Response(
                {'detail': 'Somebody has already teed off.'}, status=400)
        rnd.handicap_basis_tee = None
        rnd.save(update_fields=['handicap_basis_tee'])
        rnd.refresh_from_db()
        return Response(self._payload(rnd))


def _round_has_real_score(rnd):
    """Has anybody who is not a phantom posted a gross score in this round.

    The same threshold the tee editor uses, and for the same reason: the
    basis decides how every hole is netted, so moving it after play has
    started rewrites results nobody asked to change. A phantom does not
    count -- setup writes its scores itself.
    """
    from scoring.models import HoleScore
    return HoleScore.objects.filter(
        foursome__round=rnd,
        gross_score__isnull=False,
        player__is_phantom=False,
    ).exists()


class RosterLastImportView(APIView):
    """
    GET /api/roster/last-import/ — when this account's roster last came from
    Golf Genius, and what that import did.

    **Its own endpoint rather than a field on the roster**, because
    `GET /players/` returns a LIST and `ApiClient.getPlayers` decodes one.
    Wrapping it to add a header would break every shipped app the moment it
    deployed, which is a bad trade for one line of text.

    Answers `{"synced": false}` rather than 404 when nobody has imported:
    "this roster has never come from Golf Genius" is a real answer and the
    screen draws nothing, where a 404 would read as a fault.

    Counts come from the run's own `result.log`, which is what the console
    receipt shows -- so the app and the receipt cannot disagree about what a
    given run did.
    """

    def get(self, request):
        from console.models import ImportRun
        run = (ImportRun.objects
               .filter(account=request.user.account,
                       status=ImportRun.STATUS_APPLIED)
               .select_related('user')
               .order_by('-applied_at', '-created_at')
               .first())
        if run is None:
            return Response({'synced': False})

        log = (run.result or {}).get('log') or {}
        by = run.user
        return Response({
            'synced'    : True,
            # applied_at is the moment the roster actually changed; created_at
            # is when the file was dropped, and a run previewed one evening and
            # applied the next morning would otherwise report the wrong day.
            'when'      : run.applied_at or run.created_at,
            'run_number': run.number,
            'filename'  : run.filename,
            'created'   : len(log.get('created') or []),
            'updated'   : len(log.get('updated') or []),
            'by'        : (by.get_full_name() or by.username) if by else '',
        })


def _basis_tee_for_round(round_obj):
    """The basis TEE (not its rating) -- same order as
    `scoring.handicap.basis_rating_for`: round -> tournament -> course.

    Two functions because the callers want different things from one answer:
    the handicap wants a number, the tee picker wants the row. The order is
    stated once in `basis_rating_for`'s docstring and mirrored here; if it
    ever grows a fourth tier, both move.
    """
    if round_obj is None:
        return None
    tee = getattr(round_obj, 'handicap_basis_tee', None)
    if tee is None:
        tour = getattr(round_obj, 'tournament', None)
        tee = getattr(tour, 'handicap_basis_tee', None) if tour else None
    if tee is None:
        course = getattr(round_obj, 'course', None)
        tee = getattr(course, 'default_basis_tee', None) if course else None
    return tee


class TournamentHandicapBasisView(APIView):
    """
    GET    /api/tournaments/{id}/handicap-basis/ — the basis, and the tees
           that could be one.
    POST   — {"tee_id": N} sets the tournament default;
             {"tee_id": N, "round_id": R} overrides one round.
    DELETE — {"round_id": R} clears that round's override, or no body clears
             the tournament default.

    **Why a tee and not a number.** A basis names a TEE ("we're playing off
    the White"); its course rating is read from the row, so a re-rating
    carries through and nobody is maintaining a copied figure. See
    `scoring.handicap.par_adjusted_playing_handicap` for what it does to the
    arithmetic.

    **Setting it does not move anybody on its own.** Playing handicaps are
    SNAPSHOTTED onto `FoursomeMembership` at setup, so an event already drawn
    keeps the numbers it was drawn with until those memberships are
    recomputed — which is the Tees & Handicaps screen, and is deliberately a
    separate, visible act rather than something a settings change does to a
    field behind the TD's back. The response says so in `applies_to`.
    """

    def _tournament(self, request, pk):
        from tournament.models import Tournament
        return account_get_or_404(Tournament, request.user.account, pk=pk)

    def _candidates(self, tournament):
        """Current tees on every course this tournament plays.

        Scoped to the courses in play because a basis from another course
        would be a rating measured on ground nobody is walking.
        """
        from core.models import Tee
        course_ids = list(tournament.rounds.values_list('course_id', flat=True))
        return (Tee.objects
                .filter(course_id__in=course_ids, superseded_by__isnull=True)
                .select_related('course')
                .order_by('course__name', 'sex', '-course_rating'))

    def _tee_row(self, t):
        return {'tee_id': t.id, 'course_id': t.course_id,
                'course_name': t.course.name, 'tee_name': t.tee_name,
                'sex': t.sex or '', 'par': t.par,
                'course_rating': float(t.course_rating), 'slope': t.slope}

    def get(self, request, pk):
        tour = self._tournament(request, pk)
        basis = tour.handicap_basis_tee
        rounds = []
        for r in tour.rounds.select_related('handicap_basis_tee__course').order_by('round_number'):
            rt = r.handicap_basis_tee
            rounds.append({
                'round_id': r.id, 'round_number': r.round_number,
                'basis': self._tee_row(rt) if rt else None,
            })
        # Where it would come from if the tournament had none -- the course's
        # own default is what a casual round here uses, and what seeds the
        # next event.
        course_defaults = []
        seen = set()
        for r in tour.rounds.select_related('course__default_basis_tee__course'):
            c = r.course
            if c.id in seen:
                continue
            seen.add(c.id)
            course_defaults.append({
                'course_id': c.id, 'course_name': c.name,
                'basis': self._tee_row(c.default_basis_tee)
                         if c.default_basis_tee_id else None,
            })

        return Response({
            'basis': self._tee_row(basis) if basis else None,
            'course_defaults': course_defaults,
            'rounds': rounds,
            'candidates': [self._tee_row(t) for t in self._candidates(tour)],
            # Said out loud because a TD who sets this on a drawn event and
            # sees nothing change would reasonably think it had not saved.
            'applies_to': 'Rounds set up from now on. An event already drawn '
                          'keeps its handicaps until you reopen Tees & '
                          'Handicaps for a group.',
        })

    def post(self, request, pk):
        from core.models import Tee
        tour = self._tournament(request, pk)
        tee_id = request.data.get('tee_id')
        if tee_id in (None, ''):
            return Response({'detail': 'tee_id is required.'}, status=400)
        valid = {t.id: t for t in self._candidates(tour)}
        tee = valid.get(int(tee_id))
        if tee is None:
            return Response(
                {'detail': 'That tee is not on a course this tournament '
                           'plays, so its rating describes ground nobody is '
                           'walking.'}, status=400)

        round_id = request.data.get('round_id')
        if round_id:
            rnd = tour.rounds.filter(pk=round_id).first()
            if rnd is None:
                return Response({'detail': 'No such round in this tournament.'},
                                status=404)
            rnd.handicap_basis_tee = tee
            rnd.save(update_fields=['handicap_basis_tee'])
        else:
            tour.handicap_basis_tee = tee
            tour.save(update_fields=['handicap_basis_tee'])

        # **Remember it on the COURSE unless told not to.** That is what
        # makes the next event here come out right with nobody setting it,
        # and what gives casual rounds the same basis. Only fills a blank --
        # a course that already has one is a deliberate answer, and a single
        # event is not grounds to overwrite it.
        if request.data.get('remember_on_course', True):
            course = tee.course
            if course.default_basis_tee_id is None:
                course.default_basis_tee = tee
                course.save(update_fields=['default_basis_tee'])
        return self.get(request, pk)

    def delete(self, request, pk):
        tour = self._tournament(request, pk)
        round_id = request.data.get('round_id') if request.data else None
        if round_id:
            rnd = tour.rounds.filter(pk=round_id).first()
            if rnd is None:
                return Response({'detail': 'No such round in this tournament.'},
                                status=404)
            rnd.handicap_basis_tee = None
            rnd.save(update_fields=['handicap_basis_tee'])
        else:
            tour.handicap_basis_tee = None
            tour.save(update_fields=['handicap_basis_tee'])
        return self.get(request, pk)


class TournamentFlightsView(APIView):
    """
    GET  /api/tournaments/{id}/flights/ — the current cut, and what one would be.
    POST /api/tournaments/{id}/flights/ — {"n_flights": N, "unindexed": [id, ...]}
         cuts and FREEZES it.
    DELETE — back to one board.

    `unindexed` names the golfers whose entered index is a guess. They drop out
    of the sizing and go to the bottom flight, while the index they hold keeps
    giving them strokes — see services.flights.tournament_field for why this is
    named here rather than stored on the golfer.

    The cut is frozen rather than derived: flights are made on handicap INDEX
    and sized off the field, so a live derivation would move a golfer between
    boards when his index changed or somebody withdrew.

    Because the sizing is a function of the field, this is meant to be run once
    PAIRINGS ARE FINAL — "frozen at entry" and "equal-sized" cannot both hold
    while golfers are still arriving. Re-running it is a fresh cut, not a patch.
    """
    def get(self, request, pk):
        from services.flights import (assign_flights, flight_sizes,
                                      tournament_field)
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        field = tournament_field(tournament)
        frozen = list(tournament.flights.select_related('player')
                      .values_list('player__name', 'flight',
                                   'index_at_assignment', 'player_id'))
        # What a cut would look like if it were taken now — so the TD can see
        # the split before committing to it. `?unindexed=1,2,3` previews the
        # effect of naming them without writing anything.
        raw = (request.query_params.get('unindexed') or '').replace(',', ' ')
        preview_unindexed = {int(x) for x in raw.split() if x.strip().isdigit()}
        n = int(request.query_params.get('n_flights') or tournament.flight_count or 2)
        preview_field = tournament_field(tournament, unindexed=preview_unindexed)
        preview = flight_sizes(assign_flights(preview_field, n), n)
        # The roster, so the TD can NAME the guesses. He is the only one who
        # knows whose number is invented — the database cannot tell an entered
        # index from an estimated one — so the picker has to show him the field
        # and let him point. Sorted by index, which is the order the cut reads
        # in and so the order a TD checks it in.
        from core.models import Player
        roster = {p.id: p.name for p in Player.objects.filter(
            id__in=[pid for pid, _ in field])}
        from services.flights import cut_is_locked
        return Response({
            'flight_count': tournament.flight_count or 0,
            # **Told, not derived.** A client counting scores itself would be
            # a second copy of the rule, and it would not know that phantoms
            # do not lock a cut.
            'locked'      : cut_is_locked(tournament),
            'field_size'  : len(field),
            'unindexed'   : sum(1 for _pid, idx in field if idx is None),
            'field'       : [
                {'player_id': pid, 'name': roster.get(pid, ''),
                 'index': str(idx) if idx is not None else None}
                for pid, idx in sorted(
                    field, key=lambda r: (r[1] is None, r[1] or 0))
            ],
            'preview_flights': n,
            'preview_sizes': preview,
            # Whose index was treated as a guess when the cut was made — a NULL
            # index_at_assignment IS that record.
            'unindexed_at_cut': [pid for _n, _f, idx, pid in frozen if idx is None],
            'assigned'    : [
                {'player_id': pid, 'name': name, 'flight': f,
                 'index': str(idx) if idx is not None else None}
                for name, f, idx, pid in frozen
            ],
        })

    def post(self, request, pk):
        from services.flights import FlightsLocked, flight_sizes, set_flights
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        try:
            n = int(request.data.get('n_flights'))
        except (TypeError, ValueError):
            return Response({'detail': 'n_flights is required.'}, status=400)
        if n < 1:
            return Response({'detail': 'n_flights must be at least 1.'}, status=400)
        unindexed = request.data.get('unindexed') or []
        if not isinstance(unindexed, (list, tuple)):
            return Response({'detail': 'unindexed must be a list of player ids.'},
                            status=400)
        try:
            unindexed = [int(x) for x in unindexed]
        except (TypeError, ValueError):
            return Response({'detail': 'unindexed must be a list of player ids.'},
                            status=400)
        try:
            assignment = set_flights(tournament, n, unindexed=unindexed)
        except FlightsLocked as e:
            # 409, not 400: the request is well-formed and would have been
            # accepted an hour ago. The client shows the reason rather than
            # treating it as a validation error the TD can correct.
            return Response({'detail': str(e), 'locked': True}, status=409)
        except ValueError as e:
            return Response({'detail': str(e)}, status=400)
        return Response({'flight_count': n,
                         'sizes': flight_sizes(assignment, n),
                         'unindexed': sorted(unindexed),
                         'assigned': len(assignment)})

    def delete(self, request, pk):
        from tournament.models import TournamentFlight
        from services.flights import cut_is_locked
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        # Clearing is a change too — it re-ranks the whole field onto one
        # board, which is exactly what the lock exists to prevent. Refused on
        # the same terms as a re-cut rather than left as a back door.
        if cut_is_locked(tournament) and (tournament.flight_count or 0) > 1:
            return Response(
                {'detail': 'The field has started playing under this cut, so '
                           'it cannot be cleared. Dropping to one board now '
                           'would re-rank everybody mid-round.',
                 'locked': True},
                status=409)
        TournamentFlight.objects.filter(tournament=tournament).delete()
        tournament.flight_count = 0
        tournament.save(update_fields=['flight_count'])
        return Response({'flight_count': 0})


class MiniSinglesSetupView(APIView):
    """
    GET  /api/tournaments/{id}/mini-singles/setup/ — config or defaults.
    POST /api/tournaments/{id}/mini-singles/setup/ — create or update.
    DELETE — switch the bracket off.

    Optional, at the TD's discretion. Nothing downstream may assume it exists:
    no carve-out is taken and no day-2 foursome is reserved unless this row is
    present, which is why DELETE is a real operation rather than a flag.
    """
    def get(self, request, pk):
        from services.mini_singles import check_field
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        cfg = getattr(tournament, 'mini_singles_config', None)
        n = FoursomeMembership.objects.filter(
            foursome__round__tournament=tournament, player__is_phantom=False,
        ).values('player_id').distinct().count()
        ok, groups, reason = check_field(n)
        return Response({
            'configured'     : cfg is not None,
            'handicap_mode'  : cfg.handicap_mode if cfg else 'strokes_off',
            'net_percent'    : cfg.net_percent if cfg else 100,
            'day1_entry_fee' : float(cfg.day1_entry_fee) if cfg else 0.00,
            'day1_payouts'   : cfg.day1_payouts if cfg else [],
            'day2_payouts'   : cfg.day2_payouts if cfg else [],
            'empty_seat_rule': cfg.empty_seat_rule if cfg else 'promote',
            'carve_pct'      : tournament.mini_singles_carve_pct,
            'field'          : {'golfers': n, 'groups': groups,
                                'fits': ok, 'reason': reason},
        })

    def post(self, request, pk):
        from games.models import MiniSinglesConfig
        from services.mini_singles import check_field
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)

        n = FoursomeMembership.objects.filter(
            foursome__round__tournament=tournament, player__is_phantom=False,
        ).values('player_id').distinct().count()
        ok, _groups, reason = check_field(n)
        # Only gate a field that has actually been built — a tournament being
        # configured before its groups exist has nothing to check yet.
        if n and not ok:
            return Response({'detail': reason},
                            status=status.HTTP_400_BAD_REQUEST)

        d = request.data
        cfg, _ = MiniSinglesConfig.objects.update_or_create(
            tournament = tournament,
            defaults   = {
                'handicap_mode'  : d.get('handicap_mode', 'strokes_off'),
                'net_percent'    : int(d.get('net_percent', 100)),
                'day1_entry_fee' : d.get('day1_entry_fee', 0.00),
                'day1_payouts'   : d.get('day1_payouts', []),
                'day2_payouts'   : d.get('day2_payouts', []),
                'empty_seat_rule': d.get('empty_seat_rule', 'promote'),
            },
        )
        if 'carve_pct' in d:
            tournament.mini_singles_carve_pct = int(d['carve_pct'])
            tournament.save(update_fields=['mini_singles_carve_pct'])
        return self.get(request, pk)

    def delete(self, request, pk):
        from games.models import MiniSinglesConfig
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        MiniSinglesConfig.objects.filter(tournament=tournament).delete()
        # The carve-out goes with it — nothing downstream may assume a bracket
        # that is switched off.
        tournament.mini_singles_carve_pct = 0
        tournament.save(update_fields=['mini_singles_carve_pct'])
        return Response(status=status.HTTP_204_NO_CONTENT)


class MiniSinglesView(APIView):
    """GET /api/tournaments/{id}/mini-singles/ — both stages, and the money."""
    def get(self, request, pk):
        from services.mini_singles import mini_singles_summary
        tournament = tournament_for_reader(request.user, pk)
        summary = mini_singles_summary(tournament)
        if summary is None:
            return Response({'configured': False})
        return Response(summary)


class MiniSinglesSyncView(APIView):
    """
    POST /api/tournaments/{id}/mini-singles/sync-day2/

    Fill the reserved champions' foursome from day 1 and build its bracket.
    Idempotent — safe to call whenever day-1 scores land.
    """
    def post(self, request, pk):
        from services.mini_singles import mini_singles_summary, sync_day2_champions
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        foursome = sync_day2_champions(tournament)
        return Response({
            'synced'      : foursome is not None,
            'foursome_id' : foursome.id if foursome else None,
            'summary'     : mini_singles_summary(tournament),
        })


class RoundReceiptView(APIView):
    """
    GET  /api/rounds/{id}/settlement/receipt/?note=...
    POST /api/rounds/{id}/settlement/receipt/   { "mode", "recipients" }

    The casual-round receipt.  A different document from the tournament one:
    there is no pot and no TD holding money, so the useful sentence is not the
    net but "Ben owes you $12" — the transfers, phrased from each golfer's own
    side.

    Read is open to anyone who can read the round's leaderboard (a casual round
    is settled by the people in it, not by a TD).  Recording a send is an
    own-account act, like every other write on the round.
    """

    def get(self, request, pk):
        from services.settlement_receipt import casual_receipt_payload
        round_obj = round_for_reader(request.user, pk)
        note = (request.query_params.get('note') or '').strip()
        payload = casual_receipt_payload(round_obj, note=note)
        if payload is None:
            # A round with no money in it has no receipt, and an empty one
            # would be worse than saying so.
            return Response(
                {'detail': 'Nothing to settle in this round.'},
                status=status.HTTP_404_NOT_FOUND)
        return Response(payload)

    def post(self, request, pk):
        from tournament.models import SettlementSend
        from core.models import Player
        from services.settlement_receipt import casual_receipt_payload
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)

        mode = request.data.get('mode')
        if mode not in dict(SettlementSend.MODE_CHOICES):
            return Response({'detail': f'Unknown send mode {mode!r}.'},
                            status=status.HTTP_400_BAD_REQUEST)

        payload = casual_receipt_payload(round_obj)
        if payload is None:
            return Response({'detail': 'Nothing to settle in this round.'},
                            status=status.HTTP_404_NOT_FOUND)
        if not payload['can_send']:
            return Response({'detail': 'This round is not finished, so a '
                                       'receipt must not go out.',
                             'blocking': payload['blocking']},
                            status=status.HTTP_400_BAD_REQUEST)

        try:
            recipients = max(0, int(request.data.get('recipients') or 0))
        except (TypeError, ValueError):
            recipients = 0

        # A personal send names its golfer, so the stamp can answer "have I
        # sent Ben his yet" rather than only "did a send happen".  He has to be
        # ON the receipt: a send recorded against someone who is not in the
        # round would stamp a card that never renders.
        player = None
        if mode == SettlementSend.MODE_PERSONAL:
            try:
                player_id = int(request.data.get('player_id'))
            except (TypeError, ValueError):
                return Response(
                    {'detail': 'A personal send must name the golfer it '
                               'went to.'},
                    status=status.HTTP_400_BAD_REQUEST)
            if player_id not in {g['player_id'] for g in payload['golfers']}:
                return Response(
                    {'detail': 'That golfer is not on this receipt.'},
                    status=status.HTTP_400_BAD_REQUEST)
            player = Player.objects.filter(pk=player_id).first()

        send = SettlementSend.objects.create(
            round=round_obj, mode=mode, recipients=recipients,
            player=player, sent_by=request.user)
        return Response({'mode': send.mode, 'recipients': send.recipients,
                         'player_id': send.player_id,
                         'sent_at': send.sent_at.isoformat()},
                        status=status.HTTP_201_CREATED)


class TournamentReceiptView(APIView):
    """
    GET  /api/tournaments/{id}/settlement/receipt/?note=...
    POST /api/tournaments/{id}/settlement/receipt/   { "mode", "recipients" }

    The golfer's side of settlement: what he owes, to whom, and what for —
    plus the exact text that would leave the app, composed on the server so
    the screen and the message cannot disagree (receipt handoff, rule 1).

    POST records that a send happened.  It does not send anything: the field
    summary goes out through the phone's own share sheet, from the TD's number,
    which is the same user-initiated route the invite flow uses.  Recording it
    is what lets the receipt say "Texted 6:12 PM to 14 golfers" and offer
    Resend instead of pretending nothing happened (rule 8).
    """

    def get(self, request, pk):
        from services.settlement_receipt import receipt_payload
        tournament = tournament_for_reader(request.user, pk)
        note = (request.query_params.get('note') or '').strip()
        # The D1 ticket (settle-up handoff §4 Group C) alongside the text
        # payload this endpoint has always returned.  Built here rather than
        # on a hook of its own because this is where the TD arrives once the
        # pools balance, and `build_field_receipt` is idempotent — a second
        # open returns the first receipt rather than minting a code.
        from services.receipt_field import build_field_receipt
        from services.receipt_build import receipt_url
        _d1 = build_field_receipt(tournament, scorer=_scorer_player(request))
        payload = receipt_payload(tournament, note=note)
        payload['receipt'] = ({'code': _d1.code,
                               'url': receipt_url(_d1.code),
                               'payload': _d1.payload} if _d1 else None)
        return Response(payload)

    def post(self, request, pk):
        from tournament.models import SettlementSend
        # Recording a send is a TD act, not a reader's — it changes what every
        # other viewer is told about this tournament.
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)

        mode = request.data.get('mode')
        if mode not in dict(SettlementSend.MODE_CHOICES):
            return Response(
                {'detail': f'Unknown send mode {mode!r}.'},
                status=status.HTTP_400_BAD_REQUEST)

        # The gate is the same one Settle uses: provisional money must not
        # leave the app, and a texted receipt is treated as final by everyone
        # who receives one.
        from services.tournament_settlement import tournament_settlement
        settled = tournament_settlement(tournament)
        if not settled['can_settle']:
            return Response(
                {'detail': 'This tournament cannot be settled yet, so a '
                           'receipt must not go out.',
                 'blocking': settled['blocking']},
                status=status.HTTP_400_BAD_REQUEST)

        try:
            recipients = max(0, int(request.data.get('recipients') or 0))
        except (TypeError, ValueError):
            recipients = 0
        send = SettlementSend.objects.create(
            tournament=tournament, mode=mode, recipients=recipients,
            sent_by=request.user)
        return Response(
            {'mode': send.mode, 'recipients': send.recipients,
             'sent_at': send.sent_at.isoformat()},
            status=status.HTTP_201_CREATED)


class TournamentSettlementView(APIView):
    """
    GET /api/tournaments/{id}/settlement/

    Every tournament-scope pot, one net number per golfer, and the TD's
    by-game balance check. Foursome side bets are deliberately absent — the TD
    never set them and never collected for them.
    """
    def get(self, request, pk):
        from services.tournament_settlement import tournament_settlement
        tournament = tournament_for_reader(request.user, pk)
        return Response(tournament_settlement(tournament))


class TournamentCupStandingsView(APIView):
    """
    GET /api/tournaments/{id}/cup-standings/

    Returns cumulative Ryder Cup (Nassau four-ball) points across all rounds
    in the tournament — both the running totals and a per-round breakdown.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        tournament = get_object_or_404(
            Tournament.objects.prefetch_related(
                'rounds__foursomes__memberships__player',
                'rounds__foursomes__ryder_cup_foursome_config__team1',
                'rounds__foursomes__ryder_cup_foursome_config__team2',
            ),
            pk=pk,
        )
        from services.cup_standings import cup_standings_summary
        return Response(cup_standings_summary(tournament))


# ---------------------------------------------------------------------------
# Rounds
# ---------------------------------------------------------------------------

from core.models import Course

class RoundCreateView(APIView):
    """POST /api/rounds/ — create a new round."""
    def post(self, request):
        ser = RoundCreateSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        course = account_get_or_404(
            Course, request.user.account, pk=d['course_id'],
        )
        tournament = None
        if d.get('tournament_id'):
            tournament = account_get_or_404(
                Tournament, request.user.account, pk=d['tournament_id'],
            )

        # Resolve the creating player from the authenticated user (may be None
        # for admin/staff accounts that have no linked Player profile).
        created_by = getattr(request.user, 'player_profile', None)

        # Holes played (docs/hole-flexibility.md) — clamp to the course size so
        # a 9-hole course can never claim 18. A start beyond the course size
        # falls back to hole 1.
        from services.hole_plan import DEFAULT_HOLE_COUNT
        tee_counts = [len(t.holes) for t in
                      course.tees.filter(superseded_by__isnull=True) if t.holes]
        universe = max(tee_counts) if tee_counts else DEFAULT_HOLE_COUNT
        num_holes = min(d.get('num_holes', 18) or 18, universe)
        starting_hole = d.get('starting_hole', 1) or 1
        if starting_hole > universe:
            starting_hole = 1

        round_obj = Round.objects.create(
            account           = request.user.account,
            tournament        = tournament,
            round_number      = d['round_number'],
            date              = d['date'],
            course            = course,
            status            = 'pending',
            active_games      = d['active_games'],
            primary_game      = d.get('primary_game') or None,
            game_point_values = d.get('game_point_values', {}),
            cup_group_counts  = d.get('cup_group_counts', {}),
            bet_unit          = d['bet_unit'],
            handicap_mode     = d.get('handicap_mode', 'net'),
            net_percent       = d.get('net_percent', 100),
            net_max_double_bogey = d.get('net_max_double_bogey', True),
            num_holes         = num_holes,
            starting_hole     = starting_hole,
            notes             = d['notes'],
            created_by        = created_by,
        )
        return Response(
            RoundSerializer(
                round_obj, context=round_payload_context(round_obj, request),
            ).data,
            status=status.HTTP_201_CREATED)


class RoundDetailView(APIView):
    # Shared queryset used by GET / PATCH / DELETE so the prefetches
    # stay in sync across handlers.
    _ROUND_QS = Round.objects.select_related('course').prefetch_related(
        'foursomes__memberships__player',
        'foursomes__ryder_cup_foursome_config',
    )

    def get(self, request, pk):
        # READ: own-account, a phone-matched participant/scorer, OR an invited
        # watcher (so a spectator can open the read-only scorecard from the
        # leaderboard). PATCH/DELETE below stay TD-only.
        round_obj = round_for_reader(request.user, pk, base=self._ROUND_QS)
        return Response(
            RoundSerializer(
                round_obj,
                context=round_payload_context(round_obj, request),
            ).data,
        )

    def patch(self, request, pk):
        """
        Partial update of a Round.  Currently used from the Sixes setup
        screen to let the user adjust the round-level bet_unit at the time
        they're starting a match.  RoundSerializer already exposes
        bet_unit as writable and excludes read-only fields, so we just
        delegate to it with partial=True.
        """
        round_obj = account_get_or_404(
            Round, request.user.account, pk=pk, base=self._ROUND_QS,
        )
        ser = RoundSerializer(round_obj, data=request.data, partial=True)
        ser.is_valid(raise_exception=True)
        ser.save()
        return Response(ser.data)

    def delete(self, request, pk):
        """
        DELETE /api/rounds/{id}/ — permanently remove a casual round.
        Only the player who created the round may delete it.
        """
        round_obj = account_get_or_404(
            Round, request.user.account, pk=pk,
        )
        requesting_player = getattr(request.user, 'player_profile', None)
        if round_obj.created_by_id is None or requesting_player is None:
            return Response(
                {'detail': 'Only the round creator can delete this round.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        if round_obj.created_by_id != requesting_player.id:
            return Response(
                {'detail': 'Only the round creator can delete this round.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        round_obj.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)


class RoundAddSideGameView(APIView):
    """
    POST /api/rounds/<pk>/side-games/  { "game": "skins" }

    Add a SIDE game to a casual round after it's created — side games are often
    agreed at the tee box, and on a small screen they scroll off the create
    screen. Appends the game id to `active_games` (idempotent); the caller then
    routes to that game's setup screen to configure it. Casual rounds only.
    """
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        if round_obj.tournament_id is not None:
            return Response(
                {'detail': 'Side games are added per foursome in a tournament.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        game = (request.data.get('game') or '').strip()
        if not game or game not in set(GameType.values):
            return Response(
                {'detail': 'A valid game id is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        games = list(round_obj.active_games or [])
        # Spots and Poker Golf are two versions of one idea — the same spots,
        # paid in stakes or dealt as cards — so a round plays one of them.
        pair = {'spots': 'Spots', 'poker_golf': 'Poker Golf'}
        if game in pair:
            other = next((g for g in pair if g != game and g in games), None)
            if other:
                return Response(
                    {'detail': f'{pair[game]} cannot be played with '
                               f'{pair[other]} — turn {pair[other]} off '
                               f'first.'},
                    status=status.HTTP_400_BAD_REQUEST)
        if game not in games:
            games.append(game)
            round_obj.active_games = games
            round_obj.save(update_fields=['active_games'])
        return Response(
            RoundSerializer(
                round_obj, context=round_payload_context(round_obj, request),
            ).data,
        )


class CasualRoundListView(APIView):
    """
    GET /api/rounds/casual/?status=in_progress   (default)
    GET /api/rounds/casual/?status=complete

    Returns casual rounds (no tournament) that include the authenticated
    user's player in any foursome, OR that he created himself (a TD who set
    a round up for others and is not playing), filtered by status.  Each item contains
    enough data for the Casual Rounds list screen: date, course, active
    games, players, current hole, and whether this user is the creator
    (so the client can show the delete button).
    """
    def get(self, request):
        requesting_player = getattr(request.user, 'player_profile', None)
        if requesting_player is None:
            return Response([])

        from django.db.models import Q
        # Accept ?status= query param; default to in_progress.
        requested_status = request.query_params.get('status', 'in_progress')
        if requested_status not in ('in_progress', 'complete', 'pending'):
            requested_status = 'in_progress'

        rounds = (
            Round.objects
            .for_account(request.user.account)
            .filter(
                Q(foursomes__memberships__player=requesting_player)
                # A round the TD set up for others still belongs on his list.
                | Q(created_by=requesting_player),
                tournament__isnull=True,
                status=requested_status,
            )
            .select_related('course', 'created_by')
            .prefetch_related(
                'foursomes__memberships__player',
            )
            .distinct()
            .order_by('-date', '-created_at')
        )

        results = []
        for r in rounds:
            # Collect all real players across all foursomes.
            players = []
            seen_ids = set()
            for fs in r.foursomes.all():
                for m in fs.memberships.all():
                    p = m.player
                    if not p.is_phantom and p.id not in seen_ids:
                        seen_ids.add(p.id)
                        players.append({
                            'id':         p.id,
                            'name':       p.name,
                            'short_name': p.display_short if hasattr(p, 'display_short') else p.name,
                        })

            # Current hole = highest hole_number where a real (non-phantom)
            # player has a gross_score (phantom scores are pre-filled, so
            # they're excluded).
            max_hole = _round_current_hole(r)

            # Pick the foursome that contains the requesting player.
            # Casual rounds used to always have a single foursome, but
            # Multi-Group Skins introduced multi-foursome casual rounds —
            # returning r.foursomes.first() always took the user to group
            # 1's score-entry regardless of which group they actually play
            # in.  Fall back to the first foursome only if no membership
            # matches (legacy admin-created rounds, edge cases).
            user_fs = next(
                (fs for fs in r.foursomes.all()
                 if any(m.player_id == requesting_player.id
                        for m in fs.memberships.all())),
                None,
            )
            chosen_fs = user_fs or r.foursomes.first()

            # Completed rounds carry a result: the caller's gross total and their
            # net settlement across every nettable game (so the list card shows
            # "82" + "+$24").  Skipped for in-progress rounds — those show the
            # stake instead (no mid-round settlement), and a partial gross is
            # not useful.
            my_gross = None
            my_net = None
            if r.status == 'complete':
                from scoring.models import HoleScore as _HS
                from django.db.models import Sum as _Sum
                from services import settlement
                # **No gross on a round with a shared ball** (Paul, 11 Nov
                # 2026). A Triple Cup plays six holes of alternate shot, so
                # the eighteen numbers on a golfer's card are not eighteen of
                # his own — the total is neither a real score nor a postable
                # one, and `82` on the card says it is. The same set the
                # board's Stroke Play tab is withheld for.
                shared_ball = {'triple_cup', 'scramble'} & set(
                    r.active_games or [])
                if chosen_fs is not None and not shared_ball:
                    my_gross = (
                        _HS.objects
                        .filter(foursome=chosen_fs, player=requesting_player,
                                gross_score__isnull=False)
                        .aggregate(total=_Sum('gross_score'))['total']
                    )
                my_net = settlement.player_round_net(
                    r, requesting_player.id, foursomes=list(r.foursomes.all()))

            results.append({
                'id':                   r.id,
                'date':                 r.date,
                'course_name':          r.course.name,
                'status':               r.status,
                'active_games':         r.active_games,
                'primary_game':         r.primary_game,
                'is_eighteen_hole_match': _round_is_eighteen_hole_match(r, chosen_fs),
                'is_claremont': _round_is_claremont(r),
                'bet_unit':             r.bet_unit,
                'current_hole':         max_hole or 0,
                'created_by_player_id': r.created_by_id,
                'foursome_id':          chosen_fs.id if chosen_fs else None,
                'players':              players,
                'my_player_id':         requesting_player.id,
                'my_gross':             my_gross,
                'my_net':               my_net,
            })

        ser = CasualRoundSummarySerializer(results, many=True)
        return Response(ser.data)


class HomeStatsView(APIView):
    """GET /api/home/stats/?n=  — the home screen's last-five-rounds card."""
    def get(self, request):
        player = getattr(request.user, 'player_profile', None)
        if player is None:
            return Response({'enough': False, 'rounds': []})
        from services.home_stats import home_stats
        try:
            n = int(request.query_params.get('n', 0))
        except ValueError:
            n = 0
        return Response(home_stats(request.user, player, n))


class PlayerStatsView(APIView):
    """GET /api/stats/?window=20|year|all&course=&game=&include=casual|tournament|all"""
    def get(self, request):
        player = getattr(request.user, 'player_profile', None)
        if player is None:
            return Response({'count': 0})
        from services.player_stats import player_stats
        q = request.query_params
        try:
            course = int(q.get('course') or 0) or None
        except ValueError:
            course = None
        return Response(player_stats(
            request.user, player,
            window=q.get('window', '20'), course_id=course,
            game=q.get('game') or None,
            include=q.get('include', 'casual')))


class ProfileSummaryView(APIView):
    """GET /api/profile/summary/  — 'On Halved since 2025 · 41 rounds'."""
    def get(self, request):
        player = getattr(request.user, 'player_profile', None)
        if player is None:
            return Response({'rounds': 0, 'since': None})
        from services.player_stats import profile_summary
        return Response(profile_summary(request.user, player))


# Shared round-summary helpers (used by the casual list + the cross-account
# playing/scoring/watching feeds so they all describe a round the same way).

def _round_current_hole(rnd):
    """How many holes the leading group has played; 0 = not started.

    **A COUNT, not a hole number.** This returned the highest hole number any
    real player had scored, which is the same figure on a round that starts on
    the 1st and a wrong one on every shotgun: a group starting on 13 and
    playing six holes has scored hole 18, so the rounds list said "Through 18"
    on a round with twelve holes still to play — a round that looks finished.
    Found on a shotgun from 13 at Ranch Solano, 17 Sep 2026.

    The leaderboard already carries a note about this exact class of mistake
    ("the summary reported Through 18 on a round two holes old"); it was fixed
    there and not here.

    Counted PER FOURSOME and maxed, because on a shotgun each group is on its
    own six holes — counting distinct hole numbers across the round would add
    two groups' progress together and report twelve for a round where every
    group has played six.

    Phantom scores are pre-filled for all 18 holes, so they are excluded.
    """
    from scoring.models import HoleScore as HS
    rows = (
        HS.objects
        .filter(foursome__round=rnd, gross_score__isnull=False,
                player__is_phantom=False)
        .values_list('foursome_id', 'hole_number')
        .distinct()
    )
    per_group = {}
    for fs_id, hole in rows:
        per_group.setdefault(fs_id, set()).add(hole)
    return max((len(h) for h in per_group.values()), default=0)


def _round_is_claremont(rnd) -> bool:
    """A Nassau round whose saved game is Claremont (variant='claremont').
    Claremont is its own game in the picker and a Nassau with a variant on the
    server, so every list that names a round's game needs this."""
    if 'nassau' not in (rnd.active_games or []):
        return False
    from games.models import NassauGame
    return NassauGame.objects.filter(foursome__round=rnd,
                                     game_type='nassau',
                                     variant='claremont').exists()


def _round_is_eighteen_hole_match(rnd, foursome=None):
    """A (singles) 18-Hole Match = an Overall-only Nassau played 1-v-1.

    Overall-only (no front/back bet) distinguishes it from a Singles Nassau;
    the two-player roster distinguishes it from Fourball (the 2-v-2 18-hole
    match). A 2-v-2 Overall-only Nassau is therefore NOT an 18-Hole Match.
    """
    if 'nassau' not in (rnd.active_games or []):
        return False
    fs = foursome or rnd.foursomes.first()
    if fs is None:
        return False
    ng = fs.nassau_games.filter(game_type='nassau').first()
    if ng is None:
        return False
    if not (ng.play_overall and not ng.play_front and not ng.play_back):
        return False
    real = sum(1 for m in fs.memberships.all() if not m.player.is_phantom)
    return real == 2


# How long a COMPLETED follow stays on "Shared with me" before it ages off.
# Live (in-progress / pending) follows are always kept; a watcher doesn't care
# about a game that finished a week ago, so completed ones drop after this many
# days (measured from the round's play date).
SHARED_WATCH_RETENTION_DAYS = 7


class SharedRoundsView(APIView):
    """
    GET /api/rounds/shared-with-me/?status=in_progress|complete|pending

    Read-only cross-account follows (Friends Phase 2a): casual rounds and
    tournaments in OTHER accounts that the caller was invited to WATCH (a
    Watcher record keyed by their VERIFIED phone).  Tapping a result opens the
    existing read-only leaderboard.

    NOTE: rounds you're a PLAYER in are intentionally NOT here — those live in
    your own active list (see PlayingRoundsView) and move to its Completed tab
    when closed.  "Shared with me" is purely for non-playing spectators, and
    completed follows drop off once they're from a previous date so the list
    doesn't grow without bound.
    """
    def get(self, request):
        from django.utils import timezone
        from tournament.models import Watcher, Tournament

        my_phone = getattr(request.user, 'phone', None)  # E.164, or None (legacy)
        if not my_phone:
            return Response([])

        # Rounds this user has taken off their own lists. Neither cross-account
        # list ages a live follow off, so without this a round that was set up
        # and abandoned sits on the Active tab for good.
        hidden = set(request.user.hidden_rounds.values_list('round_id', flat=True))

        status = request.query_params.get('status')
        def _status_ok(s):
            return status not in ('in_progress', 'complete', 'pending') or s == status

        # Completed follows drop off the observing lists SHARED_WATCH_RETENTION_DAYS
        # after the round's play date — not the same day it ended.  A short window
        # (rather than "before today") also absorbs the client/server timezone skew
        # that was dropping a round the instant it finished: a game played in the
        # evening Pacific time carries today's LOCAL date, but the server's UTC
        # clock has already rolled to tomorrow, so a "d >= today" test failed
        # immediately.  Live (in_progress / pending) follows always stay.
        import datetime as _dt
        cutoff = timezone.now().date() - _dt.timedelta(days=SHARED_WATCH_RETENTION_DAYS)
        def _recent_enough(s, d):
            return s != 'complete' or (d is not None and d >= cutoff)

        # Why each watched round / tournament is on the list: a follow puts
        # `following <Name>` on the row and changes what Stop watching asks.
        why_r, why_t = {}, {}
        for w in (Watcher.objects.filter(phone=my_phone)
                  .select_related('invited_by')):
            row = {'via_follow': w.via_follow,
                   'followed_name': (w.invited_by.name
                                     if w.via_follow and w.invited_by_id else None)}
            (why_t if w.tournament_id else why_r)[
                w.tournament_id or w.round_id] = row

        results = []
        seen_rounds = set()
        # Tournament rows are built FIRST (they suppress round rows) and
        # appended LAST, so the response keeps its long-standing order:
        # rounds, then tournaments.
        t_rows: list = []
        shown_t: set = set()

        def _round_row(r):
            """One watched ROUND.

            **`is_tournament` stays False even for a tournament round**, and
            the tournament is named in its own fields instead. Reported by a
            TD on 20 Oct: a watcher found his 40 Balls round on the Rounds
            menu rather than under Tournaments, which is where he had told
            him to look.

            Flipping the flag is the obvious fix and breaks the shipped app.
            `utils/shared_round.openWatchedRound` reads `id` as the
            TOURNAMENT id whenever the flag is true — `joinTournament(r.id)`,
            `TournamentLeaderboardScreen(tournamentId: r.id)` — so a round id
            sent under a true flag opens the wrong event or 404s on every
            phone already out there.

            So the row carries `tournament_id` beside the flag. A client that
            understands it files the round under Tournaments and still opens
            the ROUND; one that does not sees exactly what it sees today.
            That is the same shape `active_games` and `upstream` were added
            in, and `mobile/test/api_compatibility_test.dart` is why it
            matters.
            """
            t = r.tournament
            return {
                'id':            r.id,
                'date':          r.date,
                'course_name':   r.course.name,
                'status':        r.status,
                'active_games':  r.active_games,
                'is_eighteen_hole_match': _round_is_eighteen_hole_match(r),
                'is_claremont': _round_is_claremont(r),
                'current_hole':  _round_current_hole(r),
                'group_label':   (r.created_by.name if r.created_by_id else None)
                                 or r.account.name,
                'your_name':     None,
                'is_tournament': False,
                # Null on a casual round, which is most of them.
                'tournament_id':   t.id if t else None,
                'tournament_name': t.name if t else None,
                'round_number':    r.round_number if t else None,
                # A Foursome Play round carries NO round-level games, so the
                # generic board builds no tabs and falls through to
                # "No championship games configured" over an event that is
                # configured fine. `utils/round_leaderboard_route.dart` is the
                # one place that decision lives, and it needs this to make it
                # — the watcher path could not ask before.
                'is_team_play_round': _is_team_play_round(r),
                **why_r.get(r.id, {'via_follow': False, 'followed_name': None}),
            }

        # **The tournaments read FIRST, because they suppress round rows.**
        #
        # A tournament watch link deliberately writes TWO `Watcher` rows — one
        # for the round, one for the tournament — because `tournament_for_reader`
        # checks `Watcher.objects.filter(tournament_id=...)`, which a round row
        # can never satisfy (the 11 Oct 2026 "No such tournament" fix).
        #
        # That was invisible while the two rows surfaced on DIFFERENT lists.
        # Then `belongsUnderTournaments` (`isTournament || tournamentId != null`)
        # moved watched tournament ROUNDS under Tournaments so a TD's watcher
        # would stop finding a 40 Balls round under Rounds — and both rows
        # started matching it. Reported 2 Nov 2026 as two identical Observing
        # cards for one event, told apart only by `· Round 1`.
        #
        # Each fix is right alone. The collision is resolved here rather than
        # on the phone because it is one line on the server and reaches every
        # installed build at once.
        watch_t_ids = list(
            Watcher.objects.filter(phone=my_phone, tournament__isnull=False)
            .values_list('tournament_id', flat=True))

        # 1. Tournaments I'm a WATCHER of (whole-event, read-only).
        if watch_t_ids:
            for t in (
                Tournament.objects.filter(id__in=watch_t_ids)
                .exclude(account=request.user.account)
                .select_related('account')
                .prefetch_related('rounds__course')
            ):
                rounds = list(t.rounds.all())
                t_status = ('complete'
                            if rounds and all(rr.status == 'complete' for rr in rounds)
                            else 'in_progress')
                t_date = max((rr.date for rr in rounds if rr.date), default=None)
                if not _status_ok(t_status) or not _recent_enough(t_status, t_date):
                    continue
                t_rows.append({
                    'id':            t.id,
                    'date':          rounds[0].date if rounds else None,
                    'course_name':   rounds[0].course.name if rounds else '',
                    'status':        t_status,
                    'active_games':  t.active_games,
                    'group_label':   t.name,
                    'your_name':     None,
                    'is_tournament': True,
                    **why_t.get(t.id, {'via_follow': False,
                                       'followed_name': None}),
                })
                shown_t.add(t.id)

        # 2. Casual rounds I'm a WATCHER of.
        watch_round_ids = list(
            Watcher.objects.filter(phone=my_phone, round__isnull=False)
            .values_list('round_id', flat=True))
        if watch_round_ids:
            qs = (
                Round.objects.filter(id__in=watch_round_ids)
                .exclude(account=request.user.account)
                .select_related('course', 'account', 'created_by',
                                'tournament')
                .order_by('-date', '-created_at')
            )
            for r in qs:
                if (r.id in seen_rounds or r.id in hidden
                        or not _status_ok(r.status)
                        or not _recent_enough(r.status, r.date)):
                    continue
                # The tournament row supersedes this one — see above. The
                # EVENT's board is the right destination, and the round is
                # reachable from it. A round watched WITHOUT its tournament
                # (somebody sent one round's link) still surfaces, which is
                # the case `belongsUnderTournaments` was added for.
                #
                # **`shown_t`, not `watch_t_ids`** — suppress only against a
                # tournament row that was actually EMITTED. The two lists are
                # filtered separately, so `?status=complete` on a live event
                # drops the tournament row while keeping a finished round's;
                # suppressing on the watch alone would have left that golfer
                # looking at nothing.
                if r.tournament_id and r.tournament_id in shown_t:
                    seen_rounds.add(r.id)
                    continue
                results.append(_round_row(r))
                seen_rounds.add(r.id)

        return Response(results + t_rows)


class ScoringForMeView(APIView):
    """
    GET /api/rounds/scoring-for-me/

    Multi-foursome rounds in OTHER accounts where a member flagged `is_scorer`
    carries the caller's VERIFIED phone — i.e. rounds a TD designated me to
    score. Phone-matched (delegated cross-account scoring). Returns the parent
    round + `your_foursome_id` so the app opens straight to my group.
    """
    def get(self, request):
        from accounts.phone import normalize

        my_phone = getattr(request.user, 'phone', None)
        if not my_phone:
            return Response([])

        rows = (
            FoursomeMembership.objects
            .filter(is_scorer=True)
            .exclude(foursome__round__account=request.user.account)
            .exclude(player__phone='')
            .select_related(
                'foursome__round__course', 'foursome__round__account',
                'foursome__round__tournament', 'foursome__round__created_by',
                'player',
            )
            .order_by('-foursome__round__date')
        )

        results, seen = [], set()
        for m in rows:
            if normalize(m.player.phone) != my_phone:
                continue
            r = m.foursome.round
            if r.id in seen:
                continue
            seen.add(r.id)
            t = r.tournament
            group_label = (
                (t.name if t is not None else None)
                or (r.created_by.name if r.created_by_id else None)
                or r.account.name
            )
            results.append({
                'id':               r.id,
                'date':             r.date,
                'course_name':      r.course.name,
                'status':           r.status,
                'active_games':     r.active_games,
                'is_eighteen_hole_match': _round_is_eighteen_hole_match(r, m.foursome),
                'is_claremont': _round_is_claremont(r),
                'current_hole':     _round_current_hole(r),
                'group_label':      group_label,
                'is_tournament':    t is not None,
                'your_foursome_id': m.foursome_id,
            })
        return Response(results)


def _resolve_support_round(q: str):
    """Resolve a Round from a watch token, a /watch/<token>/ URL, or a numeric
    round id. Returns the Round or None."""
    from tournament.models import Round
    if not q:
        return None
    if '/watch/' in q:
        q = q.split('/watch/', 1)[1].strip('/').split('/')[0]
    q = q.strip()
    base = Round.objects.select_related('course', 'tournament', 'account')
    if q.isdigit():
        return base.filter(pk=int(q)).first()
    return base.filter(watch_token=q.upper()).first()


class SupportRoundLookupView(APIView):
    """
    GET /api/support/round/?q=<watch-token | /watch/ URL | round-id>

    Support staff (User.is_support) or superusers only. Resolves a round the
    caller may not own, LOGS the access (SupportAccessLog), and returns a
    lightweight summary + the round id so the app can open it READ-ONLY through
    the normal leaderboard screen (round_for_reader now admits support staff).
    Grants no write access.
    """
    def get(self, request):
        u = request.user
        if not (getattr(u, 'is_support', False) or u.is_superuser):
            return Response({'detail': 'Support access required.'},
                            status=status.HTTP_403_FORBIDDEN)
        q = (request.query_params.get('q') or '').strip()
        rnd = _resolve_support_round(q)
        if rnd is None:
            return Response({'detail': 'No round found for that token or id.'},
                            status=status.HTTP_404_NOT_FOUND)
        from accounts.models import SupportAccessLog
        SupportAccessLog.objects.create(
            user=u, round=rnd,
            account_name=getattr(rnd.account, 'name', '') or '',
            query=q[:64],
        )
        t = rnd.tournament
        return Response({
            'round_id':        rnd.id,
            'watch_token':     rnd.watch_token,
            'date':            rnd.date,
            'status':          rnd.status,
            'course_name':     rnd.course.name if rnd.course_id else None,
            'account_name':    getattr(rnd.account, 'name', ''),
            'active_games':    rnd.active_games or [],
            'num_foursomes':   rnd.foursomes.count(),
            'is_tournament':   t is not None,
            'tournament_name': t.name if t is not None else None,
        })


def _watch_link_bits(round_obj=None, tournament=None):
    """``(watch_url, course_name, game_label)`` for a round or a tournament.

    **The URL is built from `PUBLIC_BASE_URL`, not from the API host.** Only
    `link.halved.golf` carries the iOS Associated Domains entitlement, so a
    link built off the Railway host opens Safari and never the app — which is
    exactly what the leaderboard's "Copy round link" does. That is harmless
    there (it is pasted into another round, and only the token is read) and
    would be the whole bug for a link meant to be texted.

    Watch tokens live on Round, so a tournament links its in-progress round,
    or its first.
    """
    from django.conf import settings
    from services.game_names import public_game_name

    watch_round = round_obj
    if watch_round is None and tournament is not None:
        watch_round = (tournament.rounds.filter(status='in_progress').first()
                       or tournament.rounds.first())

    watch_url = None
    if watch_round is not None and watch_round.watch_token:
        watch_url = (f'{settings.PUBLIC_BASE_URL}'
                     f'/watch/{watch_round.watch_token}/')

    course_name = ''
    game_label = ''
    if watch_round is not None:
        course_name = (watch_round.course.name
                       if watch_round.course_id else '') or ''
        slug = watch_round.primary_game or ''
        if not slug:
            games = watch_round.active_games or []
            slug = games[0] if games else ''
        if slug:
            # public_game_name, not GameType.label: the label is an internal
            # disambiguator and one of them ("Low Net (Round)") reached a real
            # share message.
            game_label = public_game_name(slug)
    return watch_url, course_name, game_label


def watch_share_text(round_obj=None, tournament=None, *, who=''):
    """The sentence that goes in the text, with the link on its own line.

    Written HERE, not on the phone, for the same reason the settlement
    receipt is: the message and anything else that quotes it must not be able
    to disagree. The link goes last and alone so every messaging client
    previews it.
    """
    url, course, game = _watch_link_bits(round_obj, tournament)
    if not url:
        return None
    name = tournament.name if tournament is not None else ''
    lead = f'{who} is playing' if who else "We're playing"
    if name:
        what = name
    elif game and course:
        what = f'{game} at {course}'
    elif course:
        what = course
    elif game:
        what = game
    else:
        what = 'a round'
    return f'{lead} {what}. Follow the live scores:\n{url}'


class WatchLinkView(APIView):
    """
    GET /api/rounds/{id}/watch-link/
    GET /api/tournaments/{id}/watch-link/

    The link and the sentence to text, for sharing the round with a GROUP
    rather than inviting one person at a time.

    `inviteWatcher` exists and is the right tool for one named spectator: it
    records the Watcher row up front and texts that person. This is the other
    shape — hand the link to the share sheet, pick an existing group thread,
    and send it to a mix of Halved and non-Halved people at once. Nobody is
    recorded here, and nobody needs to be: `WatchTokenResolveView` files a
    Halved recipient as a watcher the moment they open it, and anyone else
    reads the web page, which is possession-gated and consults no Watcher row
    at all.

    Readable by anyone who can read the round. Possession of the link is the
    permission, so this only hands back what the holder could already copy.
    """
    def get(self, request, pk):
        is_tournament = request.path.rstrip('/').split('/')[-2] == 'tournaments' \
            or '/tournaments/' in request.path
        if is_tournament:
            t = tournament_for_reader(request.user, pk)
            url, course, game = _watch_link_bits(tournament=t)
            text = watch_share_text(tournament=t)
            label = t.name
        else:
            rnd = round_for_reader(request.user, pk)
            url, course, game = _watch_link_bits(round_obj=rnd)
            text = watch_share_text(round_obj=rnd)
            label = course or (rnd.tournament.name if rnd.tournament else '')
        if not url:
            return Response(
                {'detail': 'This round has no watch link yet.'},
                status=status.HTTP_404_NOT_FOUND)
        return Response({
            'watch_url': url,
            'share_text': text,
            'course_name': course,
            'game_label': game,
            'label': label,
        })


class WatchTokenResolveView(APIView):
    """
    GET /api/watch/<token>/resolve/

    Called by the app when it's opened via a universal watch link
    (https://halved.golf/watch/<token>/).  Resolves the round from the token,
    records the caller as a watcher (by their verified phone — so the round
    also surfaces under "Observing" and round_for_reader admits them), and
    returns the ids the app needs to open the read-only leaderboard.
    """
    def get(self, request, token):
        from tournament.models import Round, Watcher
        rnd = (Round.objects.select_related('tournament')
               .filter(watch_token=(token or '').upper()).first())
        if rnd is None:
            return Response({'detail': 'No round found for that link.'},
                            status=status.HTTP_404_NOT_FOUND)

        # Record the opener as a watcher unless they're already playing in it.
        phone = getattr(request.user, 'phone', None)
        if phone:
            from accounts.phone import normalize
            norm = normalize(phone)
            if norm:
                _, part_phones = _round_participant_keys(rnd)
                if norm not in part_phones:
                    prof = getattr(request.user, 'player_profile', None)
                    defaults = {'name': (prof.name if prof else 'Watcher'),
                                'invited_by': prof}
                    # **A TOURNAMENT link has to grant a TOURNAMENT watcher.**
                    #
                    # This recorded a ROUND watcher whatever the link was,
                    # then told the app `is_tournament: true` and handed it
                    # the tournament id — and the app opens the tournament
                    # leaderboard, whose gate asks
                    # `Watcher.objects.filter(tournament_id=...)`. A round row
                    # never matched it, so every tournament watch link opened
                    # to "No such tournament." The web page was fine, because
                    # that is possession-gated and never consults Watcher at
                    # all; only a phone with the app installed took this path.
                    #
                    # `Watcher` sets exactly one of round/tournament, so this
                    # is a separate row rather than both columns. The round
                    # row is still written for a tournament link as well: it
                    # is what surfaces the individual round under Observing,
                    # and the two answer different questions.
                    Watcher.objects.get_or_create(
                        round=rnd, tournament=None, phone=norm,
                        defaults=defaults)
                    if rnd.tournament_id:
                        Watcher.objects.get_or_create(
                            round=None, tournament=rnd.tournament,
                            phone=norm, defaults=defaults)
        t = rnd.tournament
        return Response({
            'round_id':        rnd.id,
            'is_tournament':   t is not None,
            'tournament_id':   t.id if t is not None else None,
            'tournament_name': t.name if t is not None else None,
        })


class PlayingRoundsView(APIView):
    """
    GET /api/rounds/playing-for-me/

    Rounds in OTHER accounts where a player carrying my VERIFIED phone is a
    member — i.e. games a TD/friend added me to as a PLAYER (single foursome,
    multi-group skins, or tournament). Unlike `scoring-for-me` (designated
    scorers only), this is ANY phone-matched participant: the round shows up in
    my own active list so I can open it, follow my group, and read the
    leaderboard. (Whether I can ENTER scores is still gated server-side by
    scorer designation, so this never silently double-scores a shared group.)
    Watchers are NOT here — non-playing spectators stay in `shared-with-me`.
    Returns the round + `your_foursome_id` so the app opens straight to my group.
    """
    def get(self, request):
        from accounts.phone import normalize

        my_phone = getattr(request.user, 'phone', None)
        if not my_phone:
            return Response([])

        hidden = set(
            request.user.hidden_rounds.values_list('round_id', flat=True))

        rows = (
            FoursomeMembership.objects
            .exclude(foursome__round__account=request.user.account)
            .exclude(player__phone='')
            .select_related(
                'foursome__round__course', 'foursome__round__account',
                'foursome__round__tournament', 'foursome__round__created_by',
                'player', 'foursome',
            )
            .prefetch_related('foursome__round__foursomes')
            .order_by('-foursome__round__date')
        )

        results, seen = [], set()
        for m in rows:
            if normalize(m.player.phone) != my_phone:
                continue
            r = m.foursome.round
            if r.id in seen or r.id in hidden:
                continue
            # Any round I'm a player in — single foursome, multi-group, or
            # tournament — belongs in my active list (a player expects to see
            # the game they were added to, not just follow it read-only). A
            # non-playing watcher is excluded here (no FoursomeMembership) and
            # still surfaces via shared-with-me.
            seen.add(r.id)
            t = r.tournament
            group_label = (
                (t.name if t is not None else None)
                or (r.created_by.name if r.created_by_id else None)
                or r.account.name
            )
            results.append({
                'id':               r.id,
                'date':             r.date,
                'course_name':      r.course.name,
                'status':           r.status,
                'active_games':     r.active_games,
                'is_eighteen_hole_match': _round_is_eighteen_hole_match(r, m.foursome),
                'is_claremont': _round_is_claremont(r),
                'current_hole':     _round_current_hole(r),
                'group_label':      group_label,
                'is_tournament':    t is not None,
                'your_foursome_id': m.foursome_id,
            })
        return Response(results)


class RoundHideView(APIView):
    """
    POST   /api/rounds/{id}/hide/   — take this round off MY lists
    DELETE /api/rounds/{id}/hide/   — put it back

    **It removes the round from your list, not you from their round.** A round
    in somebody else's account is their data — their draw, and possibly scores
    that `FoursomeMembership` PROTECTs — so "remove myself" cannot mean
    editing it. What it changes is only what you are shown.

    Reversible, and the `Watcher` row is left alone, so an invitation is never
    half-destroyed by somebody tidying their own list.

    Your OWN account's rounds are refused: hiding one would make it
    unreachable rather than tidy. Complete or delete it instead.
    """
    def post(self, request, pk):
        from tournament.models import HiddenRound
        rnd = round_for_reader(request.user, pk)
        if rnd.account_id == request.user.account_id:
            return Response(
                {'detail': "This is your own round — complete or delete it "
                           "rather than hiding it."},
                status=400)
        HiddenRound.objects.get_or_create(user=request.user, round=rnd)
        return Response({'hidden': True})

    def delete(self, request, pk):
        from tournament.models import HiddenRound
        rnd = round_for_reader(request.user, pk)
        HiddenRound.objects.filter(user=request.user, round=rnd).delete()
        return Response({'hidden': False})


class RoundStopWatchingView(APIView):
    """
    POST   /api/rounds/{id}/stop-watching/   body {mode?: 'round'|'unfollow'}
    DELETE /api/rounds/{id}/stop-watching/   — undo (re-creates the row exactly)

    **Really stops watching** — unlike `RoundHideView`, which only hides the
    round and leaves the `Watcher` row, so the lock-screen card and the
    notifications kept coming.  Deletes the caller's watcher row, ends his
    Live Activity, and tells nobody.  `mode: 'unfollow'` (only for a watch
    that exists because he follows the golfer) also deletes the follow.

    Authorised by the Watcher row itself, not `round_for_reader`: the point
    is that afterwards he can no longer read the round, which is also why undo
    cannot use it either.
    """
    def post(self, request, pk):
        from services.watching import StopWatchingError, stop_round
        rnd = get_object_or_404(Round, pk=pk)
        mode = request.data.get('mode') or 'round'
        if mode not in ('round', 'unfollow'):
            return Response({'detail': 'mode must be round or unfollow.'},
                            status=status.HTTP_400_BAD_REQUEST)
        try:
            return Response(stop_round(request.user, rnd, mode))
        except StopWatchingError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_404_NOT_FOUND)

    def delete(self, request, pk):
        from services.watching import StopWatchingError, undo
        try:
            return Response(undo(request.user, round_id=pk))
        except StopWatchingError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_404_NOT_FOUND)


class TournamentStopWatchingView(APIView):
    """The same for a tournament: POST stops (every round's row too), DELETE
    undoes."""
    def post(self, request, pk):
        from services.watching import StopWatchingError, stop_tournament
        t = get_object_or_404(Tournament, pk=pk)
        mode = request.data.get('mode') or 'round'
        if mode not in ('round', 'unfollow'):
            return Response({'detail': 'mode must be round or unfollow.'},
                            status=status.HTTP_400_BAD_REQUEST)
        try:
            return Response(stop_tournament(request.user, t, mode))
        except StopWatchingError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_404_NOT_FOUND)

    def delete(self, request, pk):
        from services.watching import StopWatchingError, undo
        try:
            return Response(undo(request.user, tournament_id=pk))
        except StopWatchingError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_404_NOT_FOUND)


class RoundJoinView(APIView):
    """
    POST /api/rounds/<pk>/join/

    Called when someone opens a shared round, to mirror the connection into
    their account (idempotent; own-account = no-op):
      * a PARTICIPANT gets the TD added to "My Golfers" + the course copied in;
      * a WATCHER just gets the person who invited them added to "My Golfers".
    """
    def post(self, request, pk):
        rnd = round_for_reader(request.user, pk)
        if rnd.account_id == request.user.account_id:
            return Response({'td_added': False, 'course_added': False})
        from services.friends_sync import (
            sync_shared_round, ensure_watch_connection)
        try:
            round_for_participant(request.user, pk)
        except Http404:
            return Response(ensure_watch_connection(request.user, round=rnd))
        return Response(sync_shared_round(request.user, rnd))


class TournamentJoinView(APIView):
    """
    POST /api/tournaments/<pk>/join/

    Called when a watcher opens a shared tournament — adds the person who
    invited them to "My Golfers". Idempotent; own-account = no-op.
    """
    def post(self, request, pk):
        t = tournament_for_reader(request.user, pk)
        if t.account_id == request.user.account_id:
            return Response({'inviter_added': False})
        from services.friends_sync import ensure_watch_connection
        return Response(ensure_watch_connection(request.user, tournament=t))


def _add_watcher(request, *, round_obj=None, tournament=None):
    """Shared body for the round/tournament watcher-add endpoints. Resolves the
    watcher's phone+name (from a roster golfer via player_id, or a raw phone),
    ensures they're in the inviter's My Golfers roster, and records the Watcher.
    """
    from accounts.phone import normalize
    from core.models import Player
    from tournament.models import Watcher
    from services.friends_sync import ensure_roster_player

    phone_raw = (request.data.get('phone') or '').strip()
    name      = (request.data.get('name') or '').strip()
    player_id = request.data.get('player_id')
    # Whether to withhold the number from the response.  We echo `phone` so the
    # client can open a pre-addressed SMS composer, but a golfer added from a
    # name search carries a number the inviter has never seen — handing it back
    # here would undo that.  The invite itself is unaffected: matching happens
    # server-side, and an on-Halved watcher is notified by push anyway.
    hide_phone = False
    if player_id:
        p = account_get_or_404(Player, request.user.account, pk=player_id)
        phone_raw = (p.phone or phone_raw).strip()
        name = name or p.name
        hide_phone = bool(p.phone_from_directory
                          and not (request.data.get('phone') or '').strip())
    if not name:
        return Response({'detail': 'A name is required to invite a watcher.'},
                        status=status.HTTP_400_BAD_REQUEST)
    if not phone_raw:
        return Response(
            {'detail': 'A phone number is required to invite a watcher.'},
            status=status.HTTP_400_BAD_REQUEST)
    norm = normalize(phone_raw)
    if not norm:
        return Response({'detail': 'Enter a valid phone number.'},
                        status=status.HTTP_400_BAD_REQUEST)

    # A current PLAYER can't also be a watcher — that would double-list the round
    # (once as "playing", once as "observing"). Playing supersedes watching.
    part_phones = set()
    if round_obj is not None:
        _, part_phones = _round_participant_keys(round_obj)
    elif tournament is not None:
        for r in tournament.rounds.all():
            _, ph = _round_participant_keys(r)
            part_phones |= ph
    if norm in part_phones:
        where = 'tournament' if tournament is not None else 'round'
        return Response(
            {'detail': f'{name} is already playing in this {where}.'},
            status=status.HTTP_400_BAD_REQUEST)

    # Put the watcher in the inviter's roster (so they can be re-invited / seen).
    # roster_created distinguishes a brand-new golfer from a phone match against
    # an existing one — the client uses it (with roster_name) to tell the user
    # exactly what happened, since a match keeps the existing (possibly older)
    # name rather than silently renaming it.
    roster_player, roster_created = ensure_roster_player(
        request.user.account, phone_raw, name)
    inviter = getattr(request.user, 'player_profile', None)
    watcher, created = Watcher.objects.get_or_create(
        round=round_obj, tournament=tournament, phone=norm,
        defaults={'name': name, 'invited_by': inviter},
    )

    # If the watcher is already on Halved, notify them IN-APP (push) — the
    # inviter shouldn't have to send them a "download Halved" text. `is_on_app`
    # is returned so the client can skip the download share for them.
    from accounts.models import User as _User
    target = _User.objects.filter(phone=norm).first()
    is_on_app = target is not None
    if created and target is not None:
        try:
            from services.push import send_push, tokens_for_users
            toks = tokens_for_users([target], 'watch_invite')
            if toks:
                who  = inviter.name if inviter else 'Someone'
                what = (round_obj.course.name if round_obj
                        else (tournament.name if tournament else 'a round'))
                send_push(toks, 'Invited to watch',
                          f'{who} invited you to follow {what}.',
                          {'type': 'watch_invite'})
        except Exception:  # best-effort — never block the invite
            import logging
            logging.getLogger(__name__).exception('watch-invite push failed')

    # Public watch link (a halved.golf universal link — opens the app to this
    # round for installed users once deep-linking is live, else the read-only
    # web watch page).  For a tournament, link the in-progress round's page (or
    # the first round) since watch tokens live on Round.
    from django.conf import settings
    base = settings.PUBLIC_BASE_URL
    watch_url = None
    watch_round = round_obj
    if watch_round is None and tournament is not None:
        watch_round = (tournament.rounds.filter(status='in_progress').first()
                       or tournament.rounds.first())
    if watch_round is not None and watch_round.watch_token:
        watch_url = f'{base}/watch/{watch_round.watch_token}/'

    # Course + game names for the invite text ("I'm playing Nassau at Tilden
    # Park"). The client has only a round id at this point — the invite sheet is
    # opened from a leaderboard that never loaded the round itself — so sending
    # them here saves it a second request purely to write a sentence.
    course_name = ''
    game_label = ''
    if watch_round is not None:
        course_name = (watch_round.course.name
                       if watch_round.course_id else '') or ''
        slug = watch_round.primary_game or ''
        if not slug:
            games = watch_round.active_games or []
            slug = games[0] if games else ''
        if slug:
            # public_game_name, not GameType.label: the label is an internal
            # disambiguator and one of them ("Low Net (Round)") reached a real
            # share message. It returns '' for a slug the enum doesn't know --
            # better to say nothing than print a raw slug at someone.
            from services.game_names import public_game_name
            game_label = public_game_name(slug)

    return Response(
        {'watcher_id': watcher.id, 'created': created, 'is_on_app': is_on_app,
         'player_id': roster_player.id if roster_player else None,
         'roster_name': roster_player.name if roster_player else None,
         'roster_created': roster_created,
         'watch_url': watch_url,
         'course_name': course_name,
         'game_label': game_label,
         'download_url': settings.APP_DOWNLOAD_URL,
         # '' means "we matched them, but you don't have their number" — the
         # client offers to collect one rather than silently skipping the text.
         'phone': '' if hide_phone else norm},
        status=status.HTTP_201_CREATED if created else status.HTTP_200_OK)


class RoundWatcherView(APIView):
    """
    POST /api/rounds/<pk>/watchers/   body {phone | player_id, name}

    Invite a non-playing spectator to follow this (casual) round in-app,
    read-only. Allowed to anyone already involved with the round — a participant
    OR an existing watcher (so the viral chain continues).
    """
    def post(self, request, pk):
        rnd = round_for_reader(request.user, pk)
        return _add_watcher(request, round_obj=rnd)


class TournamentWatcherView(APIView):
    """
    POST /api/tournaments/<pk>/watchers/   body {phone | player_id, name}

    Invite a spectator to follow a whole tournament in-app, read-only. Allowed
    to any participant or existing watcher of the tournament.
    """
    def post(self, request, pk):
        t = tournament_for_reader(request.user, pk)
        return _add_watcher(request, tournament=t)


def _round_participant_keys(rnd):
    """(player_ids, normalized_phones) of the non-phantom players in a round."""
    from accounts.phone import normalize
    ids, phones = set(), set()
    for fs in rnd.foursomes.all():
        for m in fs.memberships.all():
            p = m.player
            if p.is_phantom:
                continue
            ids.add(p.id)
            if p.phone:
                n = normalize(p.phone)
                if n:
                    phones.add(n)
    return ids, phones


def _on_app_context(players, user=None):
    """Serializer context for a set of golfers: which are On Halved (their
    normalized phone matches a registered user's verified phone), and — when a
    `user` is given — which of them are on that user's favorites shortlist.

    Both are batched into one query each so a 128-golfer roster costs two
    lookups rather than 128."""
    from accounts.phone import normalize
    from django.contrib.auth import get_user_model

    normalized = {normalize(p.phone) for p in players if p.phone}
    normalized.discard(None)
    on_app_phones = set()
    if normalized:
        on_app_phones = set(
            get_user_model().objects
            .filter(phone__in=normalized)
            .values_list('phone', flat=True)
        )
    ctx = {'on_app_phones': on_app_phones}
    if user is not None and getattr(user, 'is_authenticated', False):
        ctx['favorite_ids'] = set(
            FavoriteGolfer.objects
            .filter(owner=user, player_id__in=[p.id for p in players])
            .values_list('player_id', flat=True)
        )
    return ctx


def round_payload_context(round_obj, request=None):
    """Context a ROUND payload's nested `PlayerSerializer`s need.

    `is_on_app` is a context-fed field: without `on_app_phones` it answers
    False for every golfer, and only the roster endpoint was filling it. So a
    round payload said nobody was on Halved — which is how the hub's Groups
    screen came to tell a TD that six golfers who ARE on Halved were not, and
    refuse to save his draw over it.

    One query for the whole round rather than one per golfer, which is the
    same bargain `_on_app_context` already makes for a 128-name roster.
    """
    players = [m.player
               for fs in round_obj.foursomes.all()
               for m in fs.memberships.all()]
    ctx = _on_app_context(players, getattr(request, 'user', None))
    if request is not None:
        ctx['request'] = request
    return ctx


def propagate_canonical_index(canonical):
    """Push a registered golfer's OWN profile index out to the login-less
    copies of them that friends added in other accounts (matched by normalized
    phone).  This is the write-time half of the handicap model: a golfer's copy
    is always locally editable, but when the golfer updates their OWN index it
    overwrites their friends' copies.  Friends may re-edit afterwards; the next
    self-edit overwrites again.  Returns the number of copies updated.

    `canonical` must be a real account member's profile (Player.user set).
    Phone is free-text per copy, so we normalize-match in Python; the guest-copy
    set is small, but a normalized-phone column would let this filter in SQL.
    """
    from accounts.phone import normalize
    n = normalize(canonical.phone)
    if not n:
        return 0
    copies = []
    for p in (Player.objects
              .filter(user__isnull=True, is_phantom=False)
              .exclude(pk=canonical.pk)
              .exclude(phone='')
              .only('id', 'phone', 'handicap_index')):
        if normalize(p.phone) == n and p.handicap_index != canonical.handicap_index:
            p.handicap_index = canonical.handicap_index
            copies.append(p)
    if copies:
        Player.objects.bulk_update(copies, ['handicap_index'])
    return len(copies)


def _watcher_candidates_response(request, exclude_ids, exclude_phones):
    """My roster minus anyone already PLAYING (matched by id or normalized
    phone) — so you don't invite a player to 'watch'."""
    from accounts.phone import normalize
    from .serializers import PlayerSerializer

    roster = list(
        Player.objects.for_account(request.user.account)
        .filter(is_phantom=False).order_by('name'))
    candidates = [
        p for p in roster
        if p.id not in exclude_ids
        and not (p.phone and normalize(p.phone) in exclude_phones)
    ]
    data = PlayerSerializer(candidates, many=True,
                            context=_on_app_context(candidates, request.user)).data
    return Response(data)


class RoundWatcherCandidatesView(APIView):
    """
    GET /api/rounds/<pk>/watcher-candidates/

    My Golfers eligible to invite as watchers of this round — excludes anyone
    already playing in it OR already watching it.
    """
    def get(self, request, pk):
        from tournament.models import Watcher
        rnd = round_for_reader(request.user, pk)
        ids, phones = _round_participant_keys(rnd)
        # Already-watching golfers shouldn't be offered again (Watcher.phone is
        # stored normalized, same form as the participant phones).
        phones |= set(
            Watcher.objects.filter(round=rnd).values_list('phone', flat=True))
        return _watcher_candidates_response(request, ids, phones)


class TournamentWatcherCandidatesView(APIView):
    """
    GET /api/tournaments/<pk>/watcher-candidates/
    Excludes players in any round AND existing watchers of the tournament.
    """
    def get(self, request, pk):
        from tournament.models import Watcher
        t = tournament_for_reader(request.user, pk)
        ids, phones = set(), set()
        for r in t.rounds.all():
            i, ph = _round_participant_keys(r)
            ids |= i
            phones |= ph
        phones |= set(
            Watcher.objects.filter(tournament=t).values_list('phone', flat=True))
        return _watcher_candidates_response(request, ids, phones)


#: Shortest ?name= fragment we will search for.  Two characters would let a
#: caller walk the whole member base with a couple of hundred requests; three
#: makes bulk enumeration tedious without hurting real searches ("Lib", "Kim").
NAME_SEARCH_MIN_CHARS = 3
#: Hard cap on ?name= results.  The add-player sheet only shows a handful, and
#: an uncapped query is a directory dump.
NAME_SEARCH_LIMIT = 10


class HalvedUserLookupView(APIView):
    """
    GET /api/halved-users/lookup/?phone=<number>   → {found, name, ...}
    GET /api/halved-users/lookup/?name=<fragment>  → {results: [...]}

    Find a registered Halved member so you can add them to a round even if
    they're not in your roster yet.  Two modes, with deliberately different
    privacy rules:

    ``?phone=`` — exact match on a full, normalized number.  Knowing someone's
    number is already evidence of a real-world connection, so this mode ignores
    the ``discoverable_by_name`` opt-out.

    ``?name=`` — case-insensitive substring match, and the only browsable path
    into the member base.  It is fenced accordingly: a
    ``NAME_SEARCH_MIN_CHARS``-character minimum, a ``NAME_SEARCH_LIMIT`` cap,
    and only members who have left ``discoverable_by_name`` on.  Golfers already
    in the caller's roster are excluded — the client shows those under "Your
    golfers" from its own list, and returning them here would double them up.

    Neither mode EVER returns a phone number: the response is only enough to
    confirm the right person and seed a local golfer (their handicap follows via
    the usual phone match).  ``?phone=`` answers {found:false} when nothing
    matches; ``?name=`` answers {results: []}.
    """
    def get(self, request):
        from accounts.phone import normalize
        from django.contrib.auth import get_user_model

        raw = (request.query_params.get('phone') or '').strip()
        name_q = (request.query_params.get('name') or '').strip()
        if name_q:
            return self._by_name(request, name_q)

        n = normalize(raw) if raw else None
        if not n:
            return Response({'found': False})
        u = (get_user_model().objects.filter(phone=n)
             .select_related('player_profile').first())
        if u is None:
            return Response({'found': False})
        prof = getattr(u, 'player_profile', None)
        name = ((prof.name if prof else '') or u.get_full_name()
                or u.username)
        return Response({
            'found': True,
            'name': name,
            'short_name': (prof.short_name if prof else '') or '',
            'sex': (prof.sex if prof else 'M') or 'M',
            'handicap_index': str(prof.handicap_index) if prof else '0.0',
        })

    def _by_name(self, request, q):
        """Substring search over opted-in members.  See the class docstring."""
        from django.contrib.auth import get_user_model
        from django.db.models import Q

        if len(q) < NAME_SEARCH_MIN_CHARS:
            return Response({
                'results': [],
                'detail': f'Enter at least {NAME_SEARCH_MIN_CHARS} characters.',
            })

        # Everyone the caller already has — matched on phone, the same key the
        # rest of the app uses to tie a roster Player to a Halved member.
        # NORMALIZE first: roster numbers are stored as typed ("917-806-3363")
        # while a member's login phone is E.164 ("+19178063363"), so comparing
        # them raw silently matches nothing and the golfer comes back as a
        # stranger you're invited to add a second time.
        from accounts.phone import normalize as _norm
        own_phones = {
            _norm(p) for p in (
                Player.objects
                .filter(account=request.user.account)
                .exclude(phone='')
                .values_list('phone', flat=True)
            )
        }
        own_phones.discard(None)

        qs = (get_user_model().objects
              .filter(discoverable_by_name=True)
              .filter(phone_verified_at__isnull=False)
              .filter(Q(player_profile__name__icontains=q)
                      | Q(first_name__icontains=q)
                      | Q(last_name__icontains=q))
              .exclude(pk=request.user.pk)
              .exclude(phone__in=own_phones)
              .select_related('player_profile',
                              'player_profile__home_course')
              .order_by('player_profile__name', 'pk')
              .distinct()[:NAME_SEARCH_LIMIT])

        results = []
        for u in qs:
            prof = getattr(u, 'player_profile', None)
            course = getattr(prof, 'home_course', None) if prof else None
            city = getattr(course, 'city', '') or ''
            state = getattr(course, 'state', '') or ''
            results.append({
                # Opaque handle for AddHalvedGolferToRosterView.  The client
                # needs SOME way to say "add that one" without us handing it a
                # phone number, and this is the whole of what it can do with it.
                'id': u.pk,
                'name': ((prof.name if prof else '') or u.get_full_name()
                         or u.username),
                'short_name': (prof.short_name if prof else '') or '',
                'sex': (prof.sex if prof else 'M') or 'M',
                'handicap_index': str(prof.handicap_index) if prof else '0.0',
                # Coarse location only, and only when they've set a home
                # course.  Enough to tell two Libbys apart; not a home address.
                'location': ', '.join(p for p in (city, state) if p),
            })
        return Response({'results': results})


class AddHalvedGolferToRosterView(APIView):
    """
    POST /api/halved-users/add-to-roster/   {id}

    Copy a member found via ``?name=`` search into the caller's My Golfers.

    This exists because name search never returns a phone number, and the phone
    is what ties a roster Player to the Halved member it represents — it is how
    their handicap follows them, and how the search knows to stop offering
    someone you already have.  The phone-number flow can create the Player
    client-side precisely because the caller typed the number in.  Here the
    server does the copy so the connection is made without the number ever
    reaching the client.

    ``id`` is the opaque handle from a name-search result.  It only works for
    members who are still name-discoverable, so a stale id from before someone
    opted out cannot be used to add them.  Idempotent: if the caller already has
    a golfer with that phone, that existing Player comes back untouched.

    The copied number is flagged ``phone_from_directory`` so PlayerSerializer
    keeps it hidden — the caller found this member by name and still has no
    business seeing their number.

    Admin-only, matching PlayerListView.post: this creates a roster row, and
    roster management is an admin action.  Today every signup is an admin of
    its own account, so this rarely bites; it matters for the multi-member
    accounts the User model already allows.
    """
    def post(self, request):
        from decimal import Decimal

        from django.contrib.auth import get_user_model

        if not (request.user.is_staff or request.user.is_account_admin):
            return Response({'detail': 'Only admins can add players.'},
                            status=status.HTTP_403_FORBIDDEN)

        try:
            uid = int(request.data.get('id'))
        except (TypeError, ValueError):
            return Response({'detail': 'id required.'},
                            status=status.HTTP_400_BAD_REQUEST)

        u = (get_user_model().objects
             .filter(pk=uid,
                     discoverable_by_name=True,
                     phone_verified_at__isnull=False)
             .exclude(pk=request.user.pk)
             .select_related('player_profile')
             .first())
        if u is None or not u.phone:
            return Response({'detail': 'No such golfer.'},
                            status=status.HTTP_404_NOT_FOUND)

        # Same normalization trap as the search filter: a roster golfer holding
        # "917-806-3363" IS the member whose login phone is "+19178063363", and
        # comparing raw would create a duplicate instead of returning them.
        from accounts.phone import normalize as _norm
        existing = next(
            (p for p in Player.objects.filter(account=request.user.account)
                                      .exclude(phone='')
             if _norm(p.phone) == u.phone),
            None)
        if existing is not None:
            return Response(PlayerSerializer(
                existing, context=_on_app_context([existing], request.user)).data)

        prof = getattr(u, 'player_profile', None)
        player = Player.objects.create(
            account=request.user.account,
            name=((prof.name if prof else '') or u.get_full_name()
                  or u.username),
            short_name=(prof.short_name if prof else '') or '',
            sex=(prof.sex if prof else 'M') or 'M',
            handicap_index=(prof.handicap_index if prof else Decimal('0.0')),
            phone=u.phone,
            phone_from_directory=True,
        )
        # Same reasoning as PlayerListView.post: compute is_on_app now so the
        # golfer carries the Halved badge immediately, not after a reload.
        return Response(
            PlayerSerializer(player, context=_on_app_context([player], request.user)).data,
            status=status.HTTP_201_CREATED)


class DeviceRegisterView(APIView):
    """
    POST /api/devices/register/   {token, platform}

    Register (or move) this device's push token to the current user. Idempotent;
    a token always belongs to exactly one user (handles a shared device).
    """
    def post(self, request):
        from accounts.models import DeviceToken
        token = (request.data.get('token') or '').strip()
        platform = (request.data.get('platform') or '').strip()
        if not token:
            return Response({'detail': 'token required'},
                            status=status.HTTP_400_BAD_REQUEST)
        DeviceToken.objects.update_or_create(
            token=token,
            defaults={'user': request.user, 'platform': platform})
        return Response({'ok': True})


class DeviceUnregisterView(APIView):
    """POST /api/devices/unregister/  {token} — drop a token (e.g. on logout)."""
    def post(self, request):
        from accounts.models import DeviceToken
        token = (request.data.get('token') or '').strip()
        if token:
            DeviceToken.objects.filter(
                token=token, user=request.user).delete()
        return Response({'ok': True})


class NotificationPrefsView(APIView):
    """
    GET  /api/notification-prefs/  → all categories (defaults overlaid by mine)
    PATCH same body {category: bool, ...} → merge into my prefs
    """
    def get(self, request):
        from services.push import NOTIFICATION_CATEGORIES
        prefs = dict(NOTIFICATION_CATEGORIES)
        prefs.update(request.user.notification_prefs or {})
        return Response(prefs)

    def patch(self, request):
        from services.push import NOTIFICATION_CATEGORIES
        cur = dict(request.user.notification_prefs or {})
        for k, v in (request.data or {}).items():
            if k in NOTIFICATION_CATEGORIES:
                cur[k] = bool(v)
        request.user.notification_prefs = cur
        request.user.save(update_fields=['notification_prefs'])
        merged = dict(NOTIFICATION_CATEGORIES); merged.update(cur)
        return Response(merged)


class ScorerDesignateView(APIView):
    """
    POST /api/foursomes/<pk>/scorer/
    Body: {"player_id": int, "is_scorer": true}

    TD designates (or clears, is_scorer=false) a foursome member as its scorer —
    delegated cross-account score entry. Own-account only; ≥1 scorer allowed.
    The designated member should be on the app (phone-matched), but that isn't
    enforced (they can install day-of).
    """
    def post(self, request, pk):
        foursome = account_get_or_404(Foursome, request.user.account, pk=pk)
        player_id = request.data.get('player_id')
        flag = bool(request.data.get('is_scorer', True))
        m = foursome.memberships.filter(player_id=player_id).first()
        if m is None:
            return Response(
                {'detail': 'That player is not in this foursome.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        m.is_scorer = flag
        m.save(update_fields=['is_scorer'])
        scorer_ids = list(
            foursome.memberships.filter(is_scorer=True)
            .values_list('player_id', flat=True)
        )
        return Response({'foursome_id': foursome.id,
                         'scorer_player_ids': scorer_ids})


class PaperCardView(APIView):
    """
    POST /api/foursomes/<pk>/paper-card/
    Body: {"paper_card": true}

    The TD marks a group as scoring on PAPER — it will not enter its own
    scores, so he transcribes the card. Own-account only: it is a statement
    about how the TD is running his event, not something a group decides for
    itself.

    It is DECLARED rather than derived, and that is the point. A group with no
    scores yet might be on paper or might just be slow, and those are
    different facts — the first is the TD's job and the second sorts itself
    out. Deriving it from "has no on-app golfer" would be wrong the other way
    too: a group can be all app users and still hand in a paper card.
    """
    def post(self, request, pk):
        foursome = account_get_or_404(Foursome, request.user.account, pk=pk)
        flag = bool(request.data.get('paper_card', True))
        if flag != foursome.paper_card:
            foursome.paper_card = flag
            foursome.save(update_fields=['paper_card'])
        return Response({'foursome_id': foursome.id,
                         'paper_card': foursome.paper_card})


class RoundSetupView(APIView):
    """
    POST /api/rounds/{id}/setup/
    Body: {
        "players": [{"player_id": 1, "tee_id": 1}, ...],
        "handicap_allowance": 1.0,
        "randomise": true,
        "auto_setup_games": false
    }
    Draws foursomes, creates phantom scores, and optionally auto-configures
    Nassau/Sixes/MatchPlay teams by handicap rank.
    """
    @transaction.atomic
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = RoundSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.round_setup import (RoundRegroupLocked,
                                          create_phantom_hole_scores,
                                          setup_round)
        try:
            foursomes = setup_round(
                round_obj,
                players            = d['players'],
                handicap_allowance = d['handicap_allowance'],
                randomise          = d['randomise'],
            )
        except (RoundRegroupLocked, ValueError) as exc:
            # 400 rather than letting it 500: a TD redrawing a round that has
            # started is making an ordinary mistake, not hitting a bug. A
            # group over the size the round allows (ValueError) is the same
            # kind of mistake and was a 500.
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)

        # Pre-populate phantom player scores and initialise rotation config.
        from scoring.phantom import get_algorithm, DEFAULT_ALGORITHM_ID
        for fs in foursomes:
            if fs.has_phantom:
                create_phantom_hole_scores(fs)
                # Initialise phantom_config (rotation order) so services like
                # Irish Rumble that derive scores on-the-fly via PhantomScoreProvider
                # work correctly without requiring a separate frontend initPhantom call.
                phantom_m = fs.memberships.filter(player__is_phantom=True).first()
                if phantom_m and not phantom_m.phantom_config:
                    real_ms   = list(fs.memberships.filter(player__is_phantom=False))
                    real_ids  = [m.player_id for m in real_ms]
                    real_hcps = [m.playing_handicap for m in real_ms]
                    algo = get_algorithm(DEFAULT_ALGORITHM_ID)
                    phantom_m.phantom_config    = algo.initial_config(real_ids)
                    phantom_m.playing_handicap  = algo.compute_playing_handicap(
                        phantom_m.phantom_config, real_hcps
                    )
                    phantom_m.save(update_fields=['phantom_config', 'playing_handicap'])

        # Persist caller-supplied active_games before marking in_progress
        # (so _auto_setup_games reads the right game list).
        update_fields = ['status']
        if d.get('active_games'):
            round_obj.active_games = d['active_games']
            update_fields.append('active_games')

        round_obj.status = 'in_progress'
        round_obj.save(update_fields=update_fields)

        # Notify followers a multi-group round has started (once; best-effort).
        from services.push import maybe_notify_round_started
        maybe_notify_round_started(round_obj)
        from services.messaging_events import emit_round_started
        emit_round_started(round_obj)

        if d['auto_setup_games']:
            _auto_setup_games(round_obj, foursomes)

        round_obj = (
            Round.objects
            .select_related('course')
            .prefetch_related(
                'foursomes__memberships__player',
                'foursomes__ryder_cup_foursome_config',
            )
            .get(pk=pk)
        )
        return Response(
            RoundSerializer(
                round_obj, context=round_payload_context(round_obj, request),
            ).data,
            status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# Foursomes
# ---------------------------------------------------------------------------

class FoursomeDetailView(APIView):
    def get(self, request, pk):
        foursome = get_object_or_404(
            Foursome.objects.prefetch_related('memberships__player'),
            pk=pk,
        )
        return Response(FoursomeSerializer(foursome).data)

    def patch(self, request, pk):
        """TD action — update this group's editable fields. Body may include:
          * "name": custom group name (blank clears → 'Group N')
          * "starting_hole": this group's SHOTGUN start (1..course holes;
            null/blank clears → inherit the round's default)
          * "shotgun_slot": display-only tee-slot label (e.g. "A"/"B") shown as
            "7A"/"7B" when two groups share a hole; blank clears
        Only the keys present in the body are touched."""
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only the organizer can edit a group.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        foursome = foursome_for_scorer(request.user, pk)
        updated = []

        if 'name' in request.data:
            name = (request.data.get('name') or '').strip()
            if len(name) > 50:
                return Response(
                    {'detail': 'Group name must be 50 characters or fewer.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            foursome.name = name
            updated.append('name')

        if 'starting_hole' in request.data:
            raw = request.data.get('starting_hole')
            if raw in (None, ''):
                foursome.starting_hole = None
            else:
                from services.hole_plan import course_hole_count
                universe = course_hole_count(foursome.round)
                try:
                    sh = int(raw)
                except (TypeError, ValueError):
                    return Response(
                        {'detail': 'starting_hole must be a whole number.'},
                        status=status.HTTP_400_BAD_REQUEST,
                    )
                if not (1 <= sh <= universe):
                    return Response(
                        {'detail': f'starting_hole must be 1–{universe}.'},
                        status=status.HTTP_400_BAD_REQUEST,
                    )
                foursome.starting_hole = sh
            updated.append('starting_hole')

        if 'shotgun_slot' in request.data:
            foursome.shotgun_slot = (
                (request.data.get('shotgun_slot') or '').strip().upper()[:2]
            )
            updated.append('shotgun_slot')

        if updated:
            foursome.save(update_fields=updated)
        return Response(FoursomeSerializer(foursome).data)


class FoursomeActiveGamesView(APIView):
    """
    PATCH /api/foursomes/{id}/active-games/
    Body: { "active_games": ["irish_rumble", "pink_ball"] }

    Sets the per-foursome game override list.  Empty list means "inherit from round".
    Staff only — regular players cannot reassign games mid-round.
    """
    def patch(self, request, pk):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only staff members can configure foursome games.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        foursome = foursome_for_scorer(request.user, pk)
        games = request.data.get('active_games', [])
        if not isinstance(games, list):
            return Response(
                {'detail': 'active_games must be a list.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        foursome.active_games = games
        foursome.save(update_fields=['active_games'])
        return Response({
            'foursome_id' : foursome.id,
            'group_number': foursome.group_number,
            'active_games': foursome.active_games,
        })


class FoursomeSetupUndoView(APIView):
    """
    POST   /api/foursomes/{id}/tees/undo/   — put the last setup edit back
    GET    /api/foursomes/{id}/tees/undo/   — is there one, and what is it

    **One step, not a stack.** The prior values of every row the last edit
    touched, replaced by the next edit — so a second edit makes the first
    permanent. That is the whole design: it covers the case that matters, a
    fat-fingered index caught immediately, and it does not pretend to be a
    history.

    It restores the ROWS, not the setting. `handicap_strokes` and `net_score`
    are stored rather than computed, so once an edit has overwritten them there
    is nothing left to derive the old numbers from — re-deriving would compute
    them under settings that no longer exist anywhere.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        undo = getattr(foursome, 'setup_undo', None)
        return Response({
            'available' : undo is not None,
            'note'      : undo.note if undo else '',
            'created_at': undo.created_at if undo else None,
        })

    @transaction.atomic
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        undo = getattr(foursome, 'setup_undo', None)
        if undo is None:
            return Response(
                {'detail': 'There is nothing to undo — the last setup change '
                           'has already been undone, or replaced by a later '
                           'one.'},
                status=status.HTTP_400_BAD_REQUEST)

        from services import setup_edit
        note     = undo.note
        restored = setup_edit.restore(foursome, undo.payload)
        # The round did not stand still. Holes played BETWEEN the edit and the
        # undo were scored under the new setting and are not in the snapshot,
        # so restoring only what was captured would leave them allocated off a
        # tee the golfer is no longer on — the "hole 1 used one index and hole 4
        # used another" corruption, arriving through the back door.
        #
        # A rescore over everything fixes exactly those: the allocation is a
        # pure function of (playing handicap, tee, hole), so on the captured
        # holes it recomputes the value just restored and writes nothing. It is
        # the holes it has never seen that it puts right.
        setup_edit.rescore(foursome)
        # The step is SPENT. Leaving it would let a second press re-apply
        # values the round has moved past, and an undo of an undo is a second
        # step — which this deliberately is not.
        undo.delete()
        _recalculate_games(foursome)

        return Response({
            'foursome_id'   : foursome.id,
            'rows_restored' : restored,
            'undone'        : note,
            'undo_available': False,
            'scorecard'     : _build_scorecard(foursome),
        })


class FoursomeTeesView(APIView):
    """
    PATCH /api/foursomes/{id}/tees/
    Body: { "tees":      [{"player_id": int, "tee_id": int}, ...],
            "handicaps": [{"player_id": int,
                           "playing_handicap_override": int|null}, ...] }

    Both lists are optional and independent — a request may set tees, forced
    handicaps, or both.  `playing_handicap_override: null` clears a forced
    handicap and returns that golfer to a computed one.

    Reassigns each player's tee for this foursome and recomputes their
    course_handicap + playing_handicap from the new tee's slope and
    rating.  The original round-level handicap_allowance ratio is
    preserved (we infer it from the existing playing/course ratio).

    Refuses the request past the EDIT CEILING (`services/edit_window`) — the
    first three holes are the window, and Banker has none at all. Inside it the
    change is accepted and the round is RESCORED from hole 1: changing a tee
    changes the stroke-index allocation, and `handicap_strokes` / `net_score`
    are stored rather than computed, so the already-scored rows are rewritten
    and every game recalculated on top. Applying it going forward only would
    leave the round scored under two different allocations, which is not a real
    result.

    The prior values of every row it touched are kept for ONE step of undo
    (`POST .../tees/undo/`) — once `handicap_strokes` is overwritten there is
    nothing left to derive the old one from. A second edit replaces that step
    and so makes the first permanent; the response says whether one is standing
    so the client can say it BEFORE the second edit rather than after.

    GET returns the tees AVAILABLE at this foursome's course (for the
    tee-box editor's dropdown) — sourced from the round's course, not the
    viewer's account, so a cross-account scorer sees the right options.
    Both GET and PATCH allow the round's TD OR a designated scorer.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(
            request.user, pk,
            base=Foursome.objects.select_related('round__course'),
        )
        from core.models import Tee
        from .serializers import TeeSerializer
        tees = list(
            Tee.objects
            .filter(course=foursome.round.course, superseded_by__isnull=True)
            .select_related('course')
            .order_by('sort_priority', 'tee_name')
        )

        # **What each golfer should be OFFERED**, which is not the same as the
        # order above. `sort_priority` is maintained per course and at Tilden
        # it gets the women wrong -- WHITE sits at 12 against RED's 15, so a
        # woman is offered White when most of them play Red.
        #
        # Suggestions only. The response still carries the whole list in the
        # shipped order, and a null suggestion means "no basis set here, use
        # what you always used" -- so a client that ignores this key behaves
        # exactly as it does today.
        # **The response stays a LIST.** `ApiClient.getFoursomeCourseTees`
        # decodes one, so wrapping it in an object would break every shipped
        # app the moment this deployed. The suggestion rides on each ROW,
        # where an older `fromJson` simply ignores it.
        #
        # The context carries the ROUND's basis, which may override the
        # course default, and the tee list so the serializer does not go
        # back to the database once per row.
        basis = _basis_tee_for_round(foursome.round)
        ctx = {'course_tees_by_id': {foursome.round.course_id: tees}}
        if basis is not None:
            ctx['basis_by_course'] = {foursome.round.course_id: basis}
        return Response(TeeSerializer(tees, many=True, context=ctx).data)

    @transaction.atomic
    def patch(self, request, pk):
        foursome = foursome_for_scorer(
            request.user, pk,
            base=Foursome.objects.prefetch_related('memberships__player'),
        )

        # The edit ceiling, shared with every game that locks on it. Phantom
        # scores don't spend the window — a phantom padding a three-ball is not
        # somebody playing — which `scored_holes` already handles.
        from services.edit_window import (ceiling_for, closed_reason,
                                          edits_open, scored_holes)
        if not edits_open(foursome):
            if ceiling_for(foursome) == 0:
                from services.edit_window import banker_closed_reason
                detail = banker_closed_reason('Tees and handicaps')
            else:
                detail = closed_reason(
                    'Tees and handicaps',
                    'the holes already played were scored against them')
            return Response({'detail': detail},
                            status=status.HTTP_400_BAD_REQUEST)
        played = scored_holes(foursome)

        tees_data  = request.data.get('tees', []) or []
        hcaps_data = request.data.get('handicaps', []) or []
        if not isinstance(tees_data, list) or not isinstance(hcaps_data, list):
            return Response(
                {'detail': 'tees and handicaps must be lists.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        # Either list on its own is a complete request — forcing a handicap is
        # not a tee change and must not require a redundant tee assignment.
        if not tees_data and not hcaps_data:
            return Response(
                {'detail': 'Send tees, handicaps, or both — '
                           'tees as {player_id, tee_id} entries, handicaps as '
                           '{player_id, playing_handicap_override} entries.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        from scoring.handicap import (basis_rating_for,
                                      par_adjusted_playing_handicap)
        from services import setup_edit

        # BEFORE any write. Scoped to the whole foursome rather than the
        # golfers named in the request, because a tee change can shift the
        # group's lowest par and so re-derive every real member's par-adjusted
        # playing handicap — an undo that restored only the named golfer would
        # leave the others on numbers nobody chose.
        before = setup_edit.snapshot(foursome) if played else None

        memberships = {
            m.player_id: m
            for m in foursome.memberships.select_related('tee', 'player').all()
        }

        # Recover each real player's handicap allowance BEFORE any tee change,
        # backing out the current mixed-par adjustment so it isn't folded into
        # the ratio (allowance is otherwise 1.0 in practice).
        real_now = [m for m in memberships.values()
                    if not m.player.is_phantom and m.tee]
        old_min_par = min((m.tee.par for m in real_now), default=0)
        # The reference has to be the SAME one the recompute below re-adds,
        # or the recovered allowance absorbs the difference and every golfer
        # drifts by it. None = the shipped per-group rule.
        basis_rating = basis_rating_for(foursome.round)
        old_ref = basis_rating if basis_rating is not None else old_min_par
        allowance_by_pid = {}
        for m in real_now:
            base = m.playing_handicap - (m.tee.par - old_ref)
            allowance_by_pid[m.player_id] = (
                base / m.course_handicap
                if m.course_handicap and m.course_handicap > 0 else 1.0)

        updated = []
        for item in tees_data:
            if not isinstance(item, dict):
                continue
            pid = item.get('player_id')
            tid = item.get('tee_id')
            if pid is None or tid is None:
                continue
            m = memberships.get(pid)
            if m is None:
                continue
            m.tee             = get_object_or_404(Tee, pk=tid)
            m.course_handicap = m.player.course_handicap(m.tee)
            updated.append(m.player_id)

        # Forced playing handicaps, from an externally-managed card.
        #
        # Applied AFTER the tee loop and read again in the recompute below, so
        # a golfer whose tee changed in the same request does not have his
        # override quietly replaced by a freshly computed number — which is the
        # exact way an override dies unnoticed.
        for item in hcaps_data:
            if not isinstance(item, dict):
                continue
            pid = item.get('player_id')
            m   = memberships.get(pid)
            if m is None:
                continue
            raw = item.get('playing_handicap_override')
            if raw in (None, ''):
                # Back to computed. `course_handicap` was overwritten with the
                # forced number when it was set, so it has to be rebuilt from
                # the tee here — otherwise clearing an override leaves the old
                # forced figure sitting in the CH the hub displays.
                if m.playing_handicap_override is not None and m.tee_id:
                    m.course_handicap = m.player.course_handicap(m.tee)
                m.playing_handicap_override = None
            else:
                try:
                    m.playing_handicap_override = int(raw)
                except (TypeError, ValueError):
                    return Response(
                        {'detail': f'Playing handicap for player {pid} must be '
                                   f'a whole number.'},
                        status=status.HTTP_400_BAD_REQUEST)
            if pid not in updated:
                updated.append(pid)

        # Recompute par-adjusted playing handicaps across the WHOLE foursome —
        # a tee change can shift the group's lowest par, so every real member's
        # adjustment is re-derived and saved.
        real = [m for m in memberships.values()
                if not m.player.is_phantom and m.tee]
        new_min_par = min((m.tee.par for m in real), default=0)
        for m in real:
            if m.playing_handicap_override is not None:
                # The override IS the playing handicap. Recomputing it from the
                # index is what the golfer asked us to stop doing, and a tee
                # change must not undo that.
                m.playing_handicap = m.playing_handicap_override
                m.course_handicap  = m.playing_handicap_override
            else:
                m.playing_handicap = par_adjusted_playing_handicap(
                    m.course_handicap, m.tee.par, new_min_par,
                    allowance_by_pid.get(m.player_id, 1.0),
                    basis_rating=basis_rating)
            m.save(update_fields=['tee', 'course_handicap', 'playing_handicap',
                                  'playing_handicap_override'])

        # ── Retroactive rescore, and the one step back ──────────────────────
        rescored = 0
        if before is not None:
            # Every real member, not just `updated`: a tee change moves the
            # group's lowest par, so a golfer nobody edited can come out with a
            # different playing handicap and must be rescored with them.
            rescored = setup_edit.rescore(foursome)
            _recalculate_games(foursome)
            setup_edit.store_undo(foursome, before, request.user)

        undo = getattr(foursome, 'setup_undo', None)
        return Response({
            'foursome_id'      : foursome.id,
            'updated_player_ids': updated,
            'holes_rescored'   : rescored,
            # Whether a step back is standing, and what it would put back. The
            # client shows this BEFORE the next edit — a second one replaces it,
            # and discovering that afterwards is too late to be useful.
            'undo_available'   : undo is not None,
            'undo_note'        : (undo.note if undo else ''),
            'scorecard'        : _build_scorecard(foursome),
        })


# ---------------------------------------------------------------------------
# Scorecard
# ---------------------------------------------------------------------------

class ScorecardView(APIView):
    def get(self, request, pk):
        # READ-only: admit watchers/spectators (and "Shared with me" participants)
        # too, so the scorecard is reachable from the leaderboard, not just by a
        # scorer mid-round.
        foursome = foursome_for_reader(
            request.user, pk,
            base=Foursome.objects
                    .select_related('round__course')
                    .prefetch_related('memberships__player'),
        )
        return Response(_build_scorecard(foursome))


# ---------------------------------------------------------------------------
# Score submission
# ---------------------------------------------------------------------------

class PhantomInitView(APIView):
    """
    POST /api/foursomes/<pk>/phantom/init/
    
    Idempotent — safe to call repeatedly.  If the phantom membership already
    has a config (non-empty phantom_config), this is a no-op and just returns
    the current source_by_hole mapping.

    Initialises the phantom player's algorithm config (e.g. the random
    rotation order) and sets their playing_handicap to the average of the
    real players' playing handicaps.

    Response:
        {
          "phantom_player_id": int,
          "playing_handicap": int,
          "algorithm": str,
          "source_by_hole": {1: player_id, 2: player_id, ...}
        }
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        if not foursome.has_phantom:
            return Response({'detail': 'This foursome has no phantom player.'},
                            status=400)

        phantom_m = foursome.memberships.filter(player__is_phantom=True).first()
        if phantom_m is None:
            return Response({'detail': 'Phantom membership not found.'}, status=404)

        real_memberships = list(foursome.memberships.filter(player__is_phantom=False))
        real_player_ids  = [m.player_id for m in real_memberships]
        real_hcaps       = [m.playing_handicap for m in real_memberships]

        algo_id   = phantom_m.phantom_algorithm or DEFAULT_ALGORITHM_ID
        algorithm = get_algorithm(algo_id)

        # Idempotent: only initialise config if not already set
        if not phantom_m.phantom_config:
            phantom_m.phantom_config = algorithm.initial_config(real_player_ids)

        # Always recalculate playing_handicap from current real players
        phantom_m.playing_handicap = algorithm.compute_playing_handicap(
            phantom_m.phantom_config, real_hcaps
        )
        phantom_m.save(update_fields=['phantom_config', 'playing_handicap'])

        source_by_hole = {
            h: algorithm.get_source_player_id(h, phantom_m.phantom_config)
            for h in range(1, 19)
        }

        return Response({
            'phantom_player_id': phantom_m.player_id,
            'playing_handicap' : phantom_m.playing_handicap,
            'algorithm'        : algo_id,
            'source_by_hole'   : source_by_hole,
        })


def _hole_tray_summaries(foursome: Foursome, hole_number: int = 0) -> dict:
    """What a hole tray draws, returned WITH the save.

    The tray reports the hole just posted, so a second request for it only
    made the golfer wait longer for a figure the server had just computed.

    Never fails the save: a score that posted must not come back as a 500 and
    sit in the phone's retry queue because a read-out broke. The savepoint is
    what makes that true, since a failed query would otherwise abort the
    scoring transaction whatever Python caught. The client falls back to
    fetching when the key is missing.
    """
    active = set(foursome.round.active_games or []) | set(foursome.active_games or [])
    # **What a tournament round is scored on, when its games do not say.** A
    # stroke-play event's rounds carry only their SIDE games, so the tray's
    # own gate would never fire on the round the tray is for.
    from services.low_net_round import unstated_scoring_game
    scored_on = unstated_scoring_game(foursome.round)
    if scored_on:
        active.add(scored_on)
    wants = {'annandale_friday', 'sixes', 'rabbit', 'survivor',
             'low_net_round', 'points_531', 'wolf', 'vegas',
             'fourball', 'scramble_match', 'alternate_shot_match',
             'match_18', 'nassau', 'nassau_nine', 'skins',
             'sequoya_threes', 'triple_cup', 'match_play',
             'stableford', 'tilt', 'six_point_scotch', 'wolf_hammer',
             'triple_nassau',
             'three_person_match'} & active
    if {'solo_stroke', 'solo_nassau', 'solo_match'} & active:
        wants = wants | {'solo'}
    # A three-golfer Match Play group plays the three-man Mini Singles, and
    # `match_play` is what the round lists — the group's own game is only
    # stamped `three_person_match` on a tournament round.
    if 'match_play' in active:
        wants = wants | {'three_person_match'}
    # **The skins POOL, only where it owns the entry screen.** A pool rides
    # as a side game on a sixty-player tournament, where its card would be a
    # pool summary computed on every posted score for a tray nobody draws
    # (the round's own game owns the entry there). The client fetches the
    # card by GET when this does not send one, so the gate costs latency at
    # worst and never the tray.
    rnd = foursome.round
    if 'multi_skins' in active and (
            rnd.primary_game == 'multi_skins'
            or (not rnd.primary_game and not scored_on
                and list(rnd.active_games or []) == ['multi_skins'])):
        wants = wants | {'multi_skins'}
    if 'oakmont_swat' in active:
        wants = wants | {'oakmont_swat'}
    if not wants:
        return {}
    from services.skins import skins_summary
    out = {}
    try:
        with transaction.atomic():
            # Oakmont SWAT's tray: the team's balls, the phantom card and the
            # hole against every other team.
            if 'oakmont_swat' in wants and hole_number:
                from services.swat import swat_hole_card
                card = swat_hole_card(foursome, hole_number)
                if card:
                    out['swat_hole'] = card
            if 'annandale_friday' in wants:
                from services.annandale_friday import annandale_friday_summary
                summary = annandale_friday_summary(foursome)
                if summary:
                    out['annandale_friday'] = summary
            # Skins' tray reports ONE hole: what it was worth, who took
            # it and what rides on.
            if 'skins' in wants and hole_number:
                from services.skins import skins_hole_card
                card = skins_hole_card(foursome, hole_number)
                if card:
                    out['skins_hole'] = card
            # The pool's card is the Skins card over the whole field.
            if 'multi_skins' in wants and hole_number:
                from services.multi_skins import multi_skins_hole_card
                card = multi_skins_hole_card(foursome, hole_number)
                if card:
                    out['multi_skins_hole'] = card
            # Sixes' tray reports ONE hole, so it is the card for the hole
            # just posted rather than the whole summary.
            if 'sixes' in wants and hole_number:
                from services.sixes import sixes_hole_card
                card = sixes_hole_card(foursome, hole_number)
                if card:
                    out['sixes_hole'] = card
            # Rabbit's tray reports ONE hole too.
            if 'rabbit' in wants and hole_number:
                from services.rabbit import rabbit_hole_card
                card = rabbit_hole_card(foursome, hole_number)
                if card:
                    out['rabbit_hole'] = card
            # …and Survivor's.
            if 'survivor' in wants and hole_number:
                from services.survivor import survivor_hole_card
                card = survivor_hole_card(foursome, hole_number)
                if card:
                    out['survivor_hole'] = card
            # …and Stroke Play's, which reports the hole AND where it left
            # each golfer on the board.
            if 'low_net_round' in wants and hole_number:
                from services.low_net_round import stroke_play_hole_card
                card = stroke_play_hole_card(foursome, hole_number)
                if card:
                    out['stroke_play_hole'] = card
            # …and Points 5-3-1's, which reports the hole's 5-3-1 split and
            # where the round stands AFTER it.
            if 'points_531' in wants and hole_number:
                from services.points_531 import points_531_hole_card
                card = points_531_hole_card(foursome, hole_number)
                if card:
                    out['points_531_hole'] = card
            # …and Wolf's, which reports the hole's call, its sides and
            # where the round stands AFTER it.
            if 'wolf' in wants and hole_number:
                from services.wolf import wolf_hole_card
                card = wolf_hole_card(foursome, hole_number)
                if card:
                    out['wolf_hole'] = card
            # …and Las Vegas', which reports the two numbers, the rules
            # that moved them and where the round stands AFTER the hole.
            if 'vegas' in wants and hole_number:
                from services.vegas import vegas_hole_card
                card = vegas_hole_card(foursome, hole_number)
                if card:
                    out['vegas_hole'] = card
            # …and Fourball's, which reports the best balls, the match and
            # whether the hole still counts.
            # Stableford's tray is Stroke Play's, with points.
            if 'stableford' in wants and hole_number:
                from services.stableford import stableford_hole_card
                card = stableford_hole_card(foursome, hole_number)
                if card:
                    out['stableford_hole'] = card
            # Six Point Scotch's tray: the four categories, the hole's
            # difference, the match and the money.
            if 'six_point_scotch' in wants and hole_number:
                from services.six_point_scotch import scotch_hole_card
                card = scotch_hole_card(foursome, hole_number)
                if card:
                    out['six_point_scotch_hole'] = card
            # Wolf Hammer: the call, the hammer, the junk and the money.
            if 'wolf_hammer' in wants and hole_number:
                from services.wolf_hammer import wolf_hammer_hole_card
                card = wolf_hammer_hole_card(foursome, hole_number)
                if card:
                    out['wolf_hammer_hole'] = card
            # Tilt's tray is Stableford's, with the multiplier.
            if 'tilt' in wants and hole_number:
                from services.tilt import tilt_hole_card
                card = tilt_hole_card(foursome, hole_number)
                if card:
                    out['tilt_hole'] = card
            # Mini Singles' tray: the matches live on this hole and the
            # bracket as of it. Empty for a group with no four-golfer
            # bracket (a threesome plays a different game under this slug).
            if 'match_play' in wants and hole_number:
                from services.tournament_match_play import (
                    mini_singles_hole_card)
                card = mini_singles_hole_card(foursome, hole_number)
                if card:
                    out['mini_singles_hole'] = card
            # Triple Cup's tray: the hole, the match it belongs to and the
            # cup as of that hole.
            if 'triple_cup' in wants and hole_number:
                from services.triple_cup import triple_cup_hole_card
                card = triple_cup_hole_card(foursome, hole_number)
                if card:
                    out['triple_cup_hole'] = card
            if {'fourball', 'scramble_match',
                    'alternate_shot_match'} & wants and hole_number:
                from services.fourball import fourball_hole_card
                card = fourball_hole_card(foursome, hole_number)
                if card:
                    out['fourball_hole'] = card
            # …and Singles Match's, which is Fourball's card with one
            # golfer a side.
            if 'match_18' in wants and hole_number:
                from services.nassau import singles_hole_card
                card = singles_hole_card(foursome, hole_number)
                if card:
                    out['singles_hole'] = card
            # …and Nassau's, which carries every bet, every press and the
            # Claremont bottom game.
            # Nassau Nine is the same card over one match, so it rides the
            # same key and the same tray.
            if ({'nassau', 'nassau_nine'} & wants) and hole_number:
                from services.nassau import nassau_hole_card
                card = nassau_hole_card(foursome, hole_number)
                if card:
                    out['nassau_hole'] = card
            # …and Sequoya 3s', which reports the hole, every bet in its
            # match and each golfer's money AS OF that hole.
            if 'sequoya_threes' in wants and hole_number:
                from services.sequoya_threes import sequoya_hole_card
                card = sequoya_hole_card(foursome, hole_number)
                if card:
                    out['sequoya_hole'] = card
            # …and the solo games': one golfer against par, as of the hole.
            if 'solo' in wants and hole_number:
                from services.solo import solo_hole_card
                card = solo_hole_card(foursome, hole_number)
                if card:
                    out['solo_hole'] = card
            # …and the three-man Mini Singles': points, the play-on, the
            # finals and the money, AS OF the hole.
            if 'three_person_match' in wants and hole_number:
                from services.three_person_match import three_person_hole_card
                card = three_person_hole_card(foursome, hole_number)
                if card:
                    out['three_person_hole'] = card
            # …and Triple Nassau's: three Nassau cards and the money across
            # each golfer's two matches.
            if 'triple_nassau' in wants and hole_number:
                from services.triple_nassau import triple_nassau_hole_card
                card = triple_nassau_hole_card(foursome, hole_number)
                if card:
                    out['triple_nassau_hole'] = card
            if 'skins' in active:
                out['skins'] = skins_summary(foursome)
    except Exception:
        logger.exception('hole tray summaries failed for foursome %s', foursome.id)
        return {}
    return out


def _round_has_cross_foursome_phantom(round_obj) -> bool:
    """Whether any phantom in this round is fed by another group's golfer.

    Asked ONCE so `propagate_phantom_score` is not called at all on a round
    that has no such phantom — which is most of them. It costs two queries a
    score, invisible on one hole and 200 on a transcribed card.
    """
    from scoring.phantom import CROSS_FOURSOME_ALGORITHM_ID
    return FoursomeMembership.objects.filter(
        foursome__round=round_obj,
        player__is_phantom=True,
        phantom_algorithm=CROSS_FOURSOME_ALGORITHM_ID,
    ).exists()


def _write_hole_scores(foursome, membership_map, hole_number, scores,
                       has_phantoms: bool | None = None) -> dict:
    """Write one hole's gross scores and propagate to any phantom.

    **Extracted so there is one writer**, because a second copy of this would
    be a second copy of the handicap allocation — a per-player stroke index
    off that player's own tee, scaled for a partial round — and this codebase
    has the scars from exactly that shape (`record_hole`'s rotation, the four
    `gross_total` traversals). The per-hole endpoint calls it once; the
    whole-card endpoint calls it per hole and recalculates once at the end.

    Returns {foursome_id: Foursome} for every OTHER foursome whose phantom
    this donor feeds, so the caller can refresh their stored results.
    """
    from scoring.phantom import propagate_phantom_score

    for s in scores:
        pid         = s['player_id']
        gross       = s['gross_score']
        m           = membership_map[pid]

        # gross_score=None → CLEAR this player's score on this hole. The
        # client only sends this for the trailing/current hole, so the round
        # stays a contiguous run (no mid-round gap). Deleting the row (rather
        # than nulling gross) keeps "scored?" checks simple everywhere.
        if gross is None:
            HoleScore.objects.filter(
                foursome=foursome, player_id=pid, hole_number=hole_number,
            ).delete()
            continue

        # Per-player SI: pulled from THIS player's tee, not a shared one.
        player_hole_info = m.tee.hole(hole_number)
        stroke_index     = player_hole_info.get('stroke_index', 18)
        # Pass hole_number so a partial round scales + re-ranks the handicap.
        hcp_strokes = m.handicap_strokes_on_hole(stroke_index, hole_number)

        hs, _ = HoleScore.objects.get_or_create(
            foursome    = foursome,
            player_id   = pid,
            hole_number = hole_number,
            defaults    = {'handicap_strokes': hcp_strokes},
        )
        hs.gross_score      = gross
        hs.handicap_strokes = hcp_strokes
        hs.save()

    # Propagate scores to any cross-foursome phantom in the same round.
    # A real player's gross score may be the donor for a phantom in another
    # foursome — if so, write the phantom's HoleScore now so the Nassau
    # calculator picks it up. Collect the affected phantom foursomes so the
    # caller can recalc THEIRS — otherwise a donor change (incl. a
    # retroactive edit/clear) refreshes only the phantom's raw score, and
    # that foursome's stored result stays stale until it posts again (which
    # may be never, if it's finished).
    phantom_foursomes: dict = {}   # id -> Foursome
    if has_phantoms is None:
        has_phantoms = _round_has_cross_foursome_phantom(foursome.round)
    if not has_phantoms:
        return phantom_foursomes
    for s in scores:
        try:
            for fs in propagate_phantom_score(
                foursome.round, hole_number, s['player_id'], s['gross_score']
            ):
                phantom_foursomes[fs.id] = fs
        except Exception:
            pass  # never block score submission due to phantom propagation
    return phantom_foursomes


class ScoreSubmitView(APIView):
    """
    POST /api/foursomes/{id}/scores/

    Body:
    {
        "hole_number": 7,
        "scores": [
            {"player_id": 1, "gross_score": 5},
            {"player_id": 2, "gross_score": 4}
        ],
        "pink_ball_lost": false
    }

    Saves HoleScores, recalculates all active games, and returns the updated
    scorecard, plus the hole tray's summaries on an Annandale Friday round.
    """

    @transaction.atomic
    def post(self, request, pk):
        foursome = foursome_for_scorer(
            request.user, pk,
            base=Foursome.objects
                    .select_related('round__course')
                    .prefetch_related('memberships__player'),
        )

        ser = ScoreSubmitSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        hole_number    = ser.validated_data['hole_number']
        scores         = ser.validated_data['scores']
        pink_ball_lost = ser.validated_data['pink_ball_lost']

        membership_map = {m.player_id: m for m in foursome.memberships.select_related('tee').all()}

        # Sanity check: every player must have a tee assigned, because SI (and
        # par) can differ between tees at the same course (e.g. men's vs
        # women's tees, or forward tees playing a par-4 as a par-5). Handicap
        # stroke allocation must use each player's own tee.
        missing_tee = [
            pid for pid, m in membership_map.items() if m.tee_id is None
        ]
        if missing_tee:
            return Response(
                {'detail': f'Players missing tee assignment: {missing_tee}'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        errors = [
            f"Player {s['player_id']} is not in this foursome."
            for s in scores
            if s['player_id'] not in membership_map
        ]
        if errors:
            return Response({'detail': errors}, status=status.HTTP_400_BAD_REQUEST)

        # Asked before this post writes anything. Two groups posting their first
        # hole in the same instant can both read True, and the cost of that is
        # one repeated line in a Slack channel.
        from services import activity_feed
        first_score = (
            activity_feed.rounds_enabled()
            and any(s['gross_score'] is not None for s in scores)
            and not HoleScore.objects.filter(
                foursome__round_id=foursome.round_id,
                player__is_phantom=False,
            ).exists()
        )
        from services import following
        newly_started = following.scorers_not_started(
            foursome, [s['player_id'] for s in scores
                       if s['gross_score'] is not None])

        phantom_foursomes = _write_hole_scores(
            foursome, membership_map, hole_number, scores)

        # Pink ball lost flag.
        #
        # **Through `record_hole`, which is the one place the rotation rule
        # lives.** This block used to hand-roll the row with
        # `pink_order[hole_number - 1]` — indexing the rotation by hole NUMBER
        # where the rule is the hole's POSITION in the group's own play order.
        # On a shotgun the two differ, so the loss was filed against the wrong
        # carrier and carried the wrong golfer's net: exactly the bug
        # `services/red_ball.py` fixed and whose test file documents at length
        # (`RotationDivergenceTests`), reintroduced here because this was a
        # second writer of the same row.
        #
        # Still SET-ONLY. Every shipped client sends `pink_ball_lost: false` on
        # every ordinary score post, so honouring a false here would silently
        # un-lose a ball the moment somebody edited a score on that hole. The
        # undo is its own route (`PinkBallLostView`), which only a client that
        # knows about it can call.
        if pink_ball_lost and 'pink_ball' in (foursome.round.active_games or []):
            from services.hole_plan import play_order as _pb_play_order
            from services.red_ball import carrier_on_hole, record_hole
            pink_order = foursome.pink_ball_order or []
            carrier_pk = carrier_on_hole(
                pink_order, _pb_play_order(foursome.round, foursome), hole_number)
            if carrier_pk is not None:
                pink_hs = HoleScore.objects.filter(
                    foursome=foursome, player_id=carrier_pk,
                    hole_number=hole_number,
                ).first()
                record_hole(foursome.round, foursome, hole_number,
                            net_score=pink_hs.net_score if pink_hs else None,
                            ball_lost=True)

        _recalculate_games(foursome)

        # Recalc any OTHER foursome whose phantom this donor feeds, so its stored
        # result reflects the change now (not on its own next post). Best-effort.
        for fs in phantom_foursomes.values():
            if fs.id != foursome.id:
                try:
                    _recalculate_games(fs)
                except Exception:
                    pass

        # Slice 3: emit server events (birdies now; skins/matches next) — runs
        # after recalc, fully best-effort (never blocks the score response).
        #
        # Off the request, like the board push: 168 of a six-golfer Annandale
        # post's 478 queries were this, and the scorer was waiting on them to
        # see the result of the hole. It reads the round again rather than
        # sharing this request's objects, because it runs on another thread.
        from services.messaging_events import emit_score_events
        from services.offload import run_off_request
        foursome_id = foursome.id

        def _emit():
            fresh = (Foursome.objects
                     .select_related('round__course')
                     .get(pk=foursome_id))
            emit_score_events(fresh, hole_number, scores)

        transaction.on_commit(lambda: run_off_request(
            _emit, label=f'score events f{foursome_id} h{hole_number}'))

        if first_score:
            activity_feed.round_started(foursome.round)

        if newly_started:
            transaction.on_commit(
                lambda: following.on_first_scores(foursome, newly_started))

        # **No leaderboard here.** It cost 137 queries and most of the response
        # and no client has ever read it: both callers discard this body.
        return Response({
            'scorecard': _build_scorecard(foursome),
            **_hole_tray_summaries(foursome, hole_number),
        })


class FoursomeCardView(APIView):
    """
    POST /api/foursomes/{id}/card/ — a whole paper scorecard in one request.

    Body: {"scores": [{"player_id": 12, "hole_number": 1, "gross_score": 5}, …]}

    **Why this exists.** A 60-player event run in Golf Genius on paper has
    groups that are not using Halved at all, and the TD is the only person who
    can get their scores in — so the group still on the course is reading a
    leaderboard that is missing a third of the field. He could already do it:
    `foursome_for_scorer` gives him every foursome in his own round and the hub
    has always drawn him an Enter Scores button on each one. What he could not
    do is do it QUICKLY — the per-hole endpoint means eighteen requests per
    card, each recalculating every game in the round, which on a round with a
    skins pool is some 800 queries for one card.

    So: the same writer, looped over the holes, and **one recalculation at the
    end.**

    **A partial card is the normal case**, not an error. Transcribing for a
    skins pool means entering the pool's golfers and leaving their partners
    alone. Note what that costs in the pool: a hole counts only once EVERY
    participant has a score on it, so a participant left blank removes that
    hole from the pool for everybody, including the golfers who entered it
    themselves. Enter a pool member's card in full or not at all.

    **It announces nothing.** `emit_score_events` is per hole, so a card
    entered after the group has finished would fire a burst of eighteen — a
    birdie alert for a putt holed two hours ago is noise, and the result
    announcements would all land at once. The round-started line is the one
    exception, because the round really did start.
    """

    @transaction.atomic
    def post(self, request, pk):
        foursome = foursome_for_scorer(
            request.user, pk,
            base=Foursome.objects
                    .select_related('round__course')
                    .prefetch_related('memberships__player'),
        )
        from api.serializers import FoursomeCardSerializer
        ser = FoursomeCardSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        rows = ser.validated_data['scores']

        membership_map = {m.player_id: m
                          for m in foursome.memberships.select_related('tee')}

        # Same two refusals the per-hole endpoint makes, and for the same
        # reason: stroke index and par come off each golfer's OWN tee.
        missing_tee = [pid for pid, m in membership_map.items()
                       if m.tee_id is None]
        if missing_tee:
            return Response(
                {'detail': f'Players missing tee assignment: {missing_tee}'},
                status=status.HTTP_400_BAD_REQUEST)
        strangers = sorted({r['player_id'] for r in rows
                            if r['player_id'] not in membership_map})
        if strangers:
            return Response(
                {'detail': [f'Player {pid} is not in this foursome.'
                            for pid in strangers]},
                status=status.HTTP_400_BAD_REQUEST)

        from services import activity_feed
        first_score = (
            activity_feed.rounds_enabled()
            and any(r['gross_score'] is not None for r in rows)
            and not HoleScore.objects.filter(
                foursome__round_id=foursome.round_id,
                player__is_phantom=False,
            ).exists()
        )
        from services import following
        newly_started = following.scorers_not_started(
            foursome, [r['player_id'] for r in rows
                       if r['gross_score'] is not None])

        by_hole: dict = defaultdict(list)
        for r in rows:
            by_hole[r['hole_number']].append(
                {'player_id': r['player_id'], 'gross_score': r['gross_score']})

        phantom_foursomes: dict = {}
        # Asked once for the whole card rather than once per hole.
        has_phantoms = _round_has_cross_foursome_phantom(foursome.round)
        for hole_number in sorted(by_hole):
            phantom_foursomes.update(_write_hole_scores(
                foursome, membership_map, hole_number, by_hole[hole_number],
                has_phantoms=has_phantoms))

        # ONCE, which is the whole point of the endpoint.
        _recalculate_games(foursome)
        for fs in phantom_foursomes.values():
            if fs.id != foursome.id:
                try:
                    _recalculate_games(fs)
                except Exception:
                    pass

        if first_score:
            activity_feed.round_started(foursome.round)

        if newly_started:
            transaction.on_commit(
                lambda: following.on_first_scores(foursome, newly_started))

        return Response({
            'holes_written': len(rows),
            'scorecard'    : _build_scorecard(foursome),
        }, status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# Round completion
# ---------------------------------------------------------------------------

def _scorer_player(request):
    """The golfer tapping Finish round, for the receipt's stamp.

    His own ``Player`` row, not the account's — a receipt says who settled it,
    and in a shared account that is a person rather than a tenant.
    """
    from core.models import Player
    return Player.objects.filter(user=request.user).first()


def _receipt_block(round_obj) -> dict | None:
    """The frozen payload plus its link, or None."""
    from tournament.models import Receipt
    from services.receipt_build import receipt_url
    receipt = Receipt.objects.filter(round=round_obj).first()
    if not receipt:
        return None
    return {'code': receipt.code,
            'url': receipt_url(receipt.code),
            'payload': receipt.payload}


class RoundCompleteView(APIView):
    """
    POST /api/rounds/{id}/complete/
    Marks the round as complete and returns the final leaderboard.
    Safe to call multiple times (idempotent on status).

    For multi-foursome cup rounds, status flips only when *every*
    foursome has finished — i.e. each foursome has at least one
    non-null gross score on all 18 holes.  This prevents the first
    foursome to finish from locking sibling groups out of scoring.
    Single-foursome rounds (casual play, one-group cup days) flip
    on the first call, same as before.
    """
    def post(self, request, pk):
        # Owner or a designated scorer may reach the round; strangers poking
        # another account's round id get a 404 (closes the previously-open
        # get_object_or_404).
        round_obj = round_for_scorer(
            request.user, pk,
            base=Round.objects
                 .select_related('course', 'tournament')
                 .prefetch_related('foursomes__memberships__player'),
        )

        # Closing a CUP round ends it for the whole field — that is the TD's
        # power, not a group scorer's ("entering a card and closing a round are
        # different powers").  Casual rounds keep the scorer-can-finish flow.
        try:
            _ = round_obj.ryder_cup_config
            is_cup = True
        except Exception:
            is_cup = False
        if is_cup and round_obj.account_id != request.user.account_id:
            return Response(
                {'detail': 'Only the tournament director can complete a cup round.'},
                status=403,
            )

        all_done = self._all_foursomes_done(round_obj)
        # Single-foursome rounds (casual play, one-group cup days) complete on
        # this explicit user request even with holes unscored — finishing early
        # (a match closed out, or a casual round cut short) is a deliberate action
        # the score-entry soft-gate already warns about, and the only caller is a
        # "Complete Round" / "Finish round" tap.  Multi-foursome rounds still wait
        # for every group so the first to finish can't lock the others out.
        single_foursome = round_obj.foursomes.count() == 1

        # **The TD can close a round the field has not finished.**
        #
        # The guard above exists to stop ONE GROUP's "Complete Round" locking
        # its eleven siblings out of scoring — a real hazard, and entirely a
        # hazard about a SCORER. The TD is a different person with different
        # powers: the cup branch above already refuses a non-TD outright. He
        # is the one who knows that groups 7 and 9 went home, and before this
        # he had no way to say so — the round silently stayed open, the
        # tournament stayed in Active, and the only feedback was a four-second
        # snackbar. (TPSGC 2026 Ryder Cup, 11 Oct 2026: twelve groups, four
        # short, closed by hand over SSH.)
        #
        # Own-account only, and only when asked for explicitly. A scorer
        # passing `force` gets the ordinary wait.
        is_td = round_obj.account_id == request.user.account_id
        forced = bool(request.data.get('force')) and is_td

        if (all_done or single_foursome or forced) and \
                round_obj.status != 'complete':
            round_obj.status = 'complete'
            round_obj.save(update_fields=['status'])
            # Notify followers the multi-group round is final (once; best-effort).
            from services.push import maybe_notify_round_complete
            maybe_notify_round_complete(round_obj)
            from services.messaging_events import emit_round_complete
            emit_round_complete(round_obj)
            from services import activity_feed
            activity_feed.round_finished(round_obj)
            from funnel.events import track
            track(request.user, 'round_finished',
                  props={'round_id': round_obj.pk},
                  once=f'round:{round_obj.pk}')
            # A course played twice becomes the golfer's home course, if he
            # has none. A preference must never break finishing a round.
            try:
                from services.home_course import promote_home_courses
                promote_home_courses(round_obj)
            except Exception:  # pragma: no cover
                logger.exception('home course promotion, round %s',
                                 round_obj.id)

        # **Settle whenever the round IS complete, not only on the flip.**
        #
        # Settling inside the flip branch looked right — a second tap cannot
        # flip twice, so it could not mint twice.  What it could not do is
        # CORRECT itself.  Tilden, 7 Nov 2026: Finish round was slow, the
        # first tap settled while the last five holes were still in the
        # phone's sync queue, and the second tap found the round already
        # complete and did nothing.  Four golfers kept a receipt stamped
        # Final whose every figure was $10 out.
        #
        # A second tap is the scorer asking again, usually because something
        # has arrived since.  `build_round_receipt` mints only when the money
        # actually differs, so an ordinary double tap still returns the same
        # code — the idempotency lives there now, where it can tell the two
        # cases apart.
        #
        # Guarded on the round being COMPLETE rather than called outright: a
        # multi-group round whose other groups are still out must not settle
        # on a Complete tap that did not close it.
        receipt = None
        if round_obj.status == 'complete':
            from services.receipt_build import settle_round
            receipt = settle_round(round_obj, scorer=_scorer_player(request))

        # Finalise cup points whenever this is called — partial-round
        # calls still want their group's points reflected on the live
        # leaderboard even before the round flips to complete.
        try:
            _ = round_obj.ryder_cup_config
            from services.ryder_cup import calculate_ryder_cup_points
            calculate_ryder_cup_points(round_obj)
        except Exception:
            pass

        lb_games = _build_leaderboard(round_obj)
        return Response({
            'round_id'    : round_obj.id,
            'status'      : round_obj.status,
            'round_date'  : str(round_obj.date),
            'course'      : str(round_obj.course),
            'active_games': _leaderboard_active_games(round_obj, lb_games),
            'games'       : lb_games,
            # Surfaces "your group is done, others still playing" to the
            # mobile client so it can show a friendly banner instead of
            # the Final Results banner.
            'all_foursomes_done': all_done,
            # Which groups are holding it open, so the client can NAME them
            # when it offers the TD the force. "Some groups have not
            # finished" is not something a TD can act on; "Groups 7, 9 and
            # 10" is.
            'groups_outstanding': self._groups_outstanding(round_obj),
            # Whether this caller may force it — the client must not offer a
            # button that will be ignored.
            'can_force_complete': is_td and not all_done and not single_foursome,
            # Round over (handoff §1) is drawn from this.  Null when there is
            # nothing to settle, which is a real answer rather than an empty
            # ticket: everyone square, or a game that paid nobody.
            'receipt': _receipt_block(round_obj),
        })

    @staticmethod
    def _groups_outstanding(round_obj) -> list:
        """`[{group_number, name, holes_scored, holes_expected}]` for the
        groups that have not finished. Empty when the round is ready."""
        from scoring.models import HoleScore
        from services.multi_skins import parked_foursome_ids
        # The dialog must name the same groups the gate waits on, or a TD
        # reads a list he cannot act on.
        parked = parked_foursome_ids(round_obj)
        out = []
        for fs in round_obj.foursomes.all():
            if fs.id in parked:
                continue
            expected = RoundCompleteView._expected_holes(fs)
            if not expected:
                continue
            scored = set(
                HoleScore.objects
                .filter(foursome=fs, player__is_phantom=False,
                        gross_score__isnull=False)
                .values_list('hole_number', flat=True))
            missing = expected - scored
            if missing:
                out.append({
                    'group_number' : fs.group_number,
                    'name'         : fs.display_name,
                    'holes_scored' : len(expected & scored),
                    'holes_expected': len(expected),
                })
        return sorted(out, key=lambda g: g['group_number'])

    @staticmethod
    def _all_foursomes_done(round_obj) -> bool:
        """True when every foursome has at least one non-null gross
        score on every hole it's *expected* to play.  Alt-shot holes only
        have one partner posting, so this counts hole coverage rather than
        per-player completeness — matches the mobile-side check that
        already exempts the dimmed alt-shot partner.

        Mid-round withdrawals shrink the expected set: a hole abandoned at
        the withdrawal (``withdrew_killed_next_hole``) is exempt for the
        whole group, and a hole no remaining player is active for is exempt
        too — so the round can still complete once everyone still playing
        has finished."""
        from scoring.models import HoleScore
        from services.multi_skins import parked_foursome_ids
        foursomes = list(round_obj.foursomes.prefetch_related('memberships'))
        # Same rule the board uses: a seat held for golfers scoring in a
        # LINKED round is never going to post here, so waiting on it means
        # the round can never be completed by anybody short of the force.
        parked = parked_foursome_ids(round_obj)
        if parked:
            foursomes = [fs for fs in foursomes if fs.id not in parked]
        if not foursomes:
            return False

        # A one-ball team format posts no per-golfer HoleScore at all — the
        # hole is one TeamHoleScore row for the ball the team played in. Reading
        # coverage off HoleScore left a scramble, an alternate shot, a Scotch
        # and a Chapman permanently unfinishable, whatever the teams entered.
        config = getattr(
            getattr(round_obj, 'tournament', None), 'team_play_config', None)
        one_ball = config is not None and config.plays_one_ball

        for fs in foursomes:
            expected = RoundCompleteView._expected_holes(fs)
            if one_ball:
                from games.models import TeamHoleScore
                holes = set(
                    TeamHoleScore.objects
                    .filter(foursome=fs, team=None, gross_score__isnull=False)
                    .values_list('hole_number', flat=True)
                )
            else:
                holes = set(
                    HoleScore.objects
                    .filter(foursome=fs, gross_score__isnull=False)
                    .values_list('hole_number', flat=True)
                )
            if expected - holes:
                return False
        return True

    @staticmethod
    def _expected_holes(fs) -> set:
        """Holes a foursome must have a score on to be 'done', accounting
        for mid-round withdrawals (killed holes + game-over holes excluded).

        The base set is the round's holes in play (services/hole_plan) rather
        than a hardcoded 1..18, so a 9-hole / partial / shotgun round completes
        on exactly the holes it plays. (Withdrawal bookkeeping still compares by
        hole number, which matches play order for ascending partial rounds; a
        withdrawal inside a wrapped shotgun order is a rare combined edge case.)
        """
        from services.hole_plan import holes_in_play
        members = list(fs.memberships.all())
        # Holes abandoned at a withdrawal — voided for everyone.
        killed = {
            m.withdrew_after_hole + 1
            for m in members
            if m.withdrew_after_hole is not None
            and m.withdrew_killed_next_hole
            and m.withdrew_after_hole + 1 <= 18
        }
        expected = set()
        for h in holes_in_play(fs.round, fs):
            if h in killed:
                continue
            # At least one member must still be active on this hole.
            if any(m.withdrew_after_hole is None or h <= m.withdrew_after_hole
                   for m in members):
                expected.add(h)
        return expected


class RoundReopenView(APIView):
    """
    POST /api/rounds/{id}/reopen/
    Flips a completed round back to in_progress so scores can be edited.
    Idempotent — already-open rounds are returned unchanged.
    """
    def post(self, request, pk):
        round_obj = get_object_or_404(
            Round.objects
                 .select_related('course')
                 .prefetch_related('foursomes__memberships__player'),
            pk=pk,
        )
        if round_obj.status == 'complete':
            round_obj.status = 'in_progress'
            round_obj.save(update_fields=['status'])

        return Response({
            'round_id'  : round_obj.id,
            'status'    : round_obj.status,
            'round_date': str(round_obj.date),
            'course'    : str(round_obj.course),
        })


class FoursomeRemovePlayerView(APIView):
    """
    POST /api/foursomes/{id}/remove-player/    body: {"player_id": int}

    Tournament-director "no-show" tool — drop a player from a foursome
    AT THE TEE BOX (before any scoring), shrinking the group from
    4-player → 3-player or 3-player → 2-player and reconfiguring any
    Triple Cup game on the foursome to match.

    Refused when:
      • A REAL player in the foursome has posted a gross score.
        (A donor phantom's score does not count — it arrives when
        another group posts, not when this one tees off.)
      • The removal would leave the foursome with <2 real players.
      • The removal would push a downstream short-roster foursome
        below its donor-pool floor — the response carries the same
        error format setup uses so the mobile UI can render it
        verbatim, and the tournament director knows exactly what
        backfill move to make next.

    On success the response includes the refreshed Round + foursome
    composition so the mobile client can refresh its dashboard without
    a second round-trip.
    """
    def post(self, request, pk):
        from django.db import transaction
        from scoring.models import HoleScore
        from scoring.phantom import validate_donor_foursomes
        from tournament.models import Foursome, FoursomeMembership
        from core.models import GameType

        player_id = request.data.get('player_id')
        if not isinstance(player_id, int):
            return Response(
                {'detail': 'player_id (int) is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        foursome = get_object_or_404(
            Foursome.objects.select_related('round')
                .prefetch_related('memberships__player'),
            pk=pk,
        )

        # Locate the membership being removed.  404 keeps the TD honest —
        # silently no-op-ing here would hide UI bugs that send the wrong id.
        membership = (
            foursome.memberships
            .select_related('player')
            .filter(player_id=player_id, player__is_phantom=False)
            .first()
        )
        if membership is None:
            return Response(
                {'detail': f'Player {player_id} is not in foursome '
                           f'{foursome.id} (or is a phantom).'},
                status=status.HTTP_404_NOT_FOUND,
            )

        # Refuse once scoring has started — partial-round removals are
        # a much harder problem (need to retire that player's posted
        # scores from running match-play results) and not in scope.
        #
        # A PHANTOM's score is not this group starting.  A threesome in a
        # cup round carries a cross-foursome donor phantom, and that
        # phantom's HoleScore lands when the DONOR group posts — so an
        # unguarded .exists() locked every threesome in the round the
        # moment the first group teed off, which is exactly when no-shows
        # get reported.  Same rule the Sixes team lock and the edit window
        # already use: a phantom padding a short group never locks it.
        # `gross_score__isnull=False` for the same reason they carry it —
        # a row can exist before a number does.
        if HoleScore.objects.filter(
                foursome=foursome,
                gross_score__isnull=False,
                player__is_phantom=False).exists():
            return Response(
                {'detail': 'Cannot remove a player after scoring has begun. '
                           'Reopen + reset the foursome first, or finish '
                           'the round and adjust afterwards.'},
                status=status.HTTP_409_CONFLICT,
            )

        # New size after removal.
        real_count = sum(
            1 for m in foursome.memberships.all() if not m.player.is_phantom
        )
        new_size = real_count - 1
        if new_size < 2:
            return Response(
                {'detail': '2-player foursomes cannot drop to 1.  The '
                           'tournament directors options are: leave the '
                           'foursome intact (player joins via backfill), '
                           'or delete the foursome.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Pre-flight: if this foursome has a Triple Cup game, removing
        # the lone member of either side would leave us with team1=N,
        # team2=0 (or vice versa) — not a valid TC config.  Catch it
        # here with a friendly message instead of letting
        # _build_match_plan raise deep in the savepoint.  The team
        # rosters come from match 1 (foursome-wide A vs B split).
        try:
            _tc_game = foursome.triple_cup_game
        except Exception:
            _tc_game = None
        if _tc_game is not None:
            _first = _tc_game.matches.order_by('match_number').first()
            _t1_ids: list = []
            _t2_ids: list = []
            if _first is not None:
                _t1 = _first.teams.filter(team_number=1).first()
                _t2 = _first.teams.filter(team_number=2).first()
                if _t1:
                    _t1_ids = list(
                        _t1.players.filter(is_phantom=False)
                        .values_list('id', flat=True))
                if _t2:
                    _t2_ids = list(
                        _t2.players.filter(is_phantom=False)
                        .values_list('id', flat=True))
            _t1_after = [pid for pid in _t1_ids if pid != player_id]
            _t2_after = [pid for pid in _t2_ids if pid != player_id]
            if not _t1_after or not _t2_after:
                empty_side = (
                    'Team 1' if not _t1_after else 'Team 2'
                )
                # Look up the team's TournamentTeam name if available
                # so the message reads more naturally for cup rounds.
                try:
                    cfg = foursome.ryder_cup_foursome_config
                    if not _t1_after and cfg.team1:
                        empty_side = cfg.team1.name
                    elif not _t2_after and cfg.team2:
                        empty_side = cfg.team2.name
                except Exception:
                    pass
                return Response(
                    {'detail': f'Cannot remove {membership.player.name} — '
                               f'they are the only {empty_side} player in '
                               f'this foursome.  Each cup match needs at '
                               f'least one player on each side.  Pick '
                               f'someone from the other team, or remove '
                               f'the whole foursome from the round.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )

        # Pre-flight: simulate the post-removal donor pool and reject if
        # any downstream short-roster group would lose its required
        # priors.  We commit the membership delete first under SAVEPOINT,
        # validate, and rollback on failure.  Cleaner than re-implementing
        # the donor math inline.
        round_obj = foursome.round
        with transaction.atomic():
            sid = transaction.savepoint()
            membership.delete()
            errors = validate_donor_foursomes(round_obj)
            if errors:
                transaction.savepoint_rollback(sid)
                return Response(
                    {'detail': 'No donor scores are available. A group playing '
                               'a golfer short takes its phantom partner’s scores '
                               'from a full group teeing off ahead of it, and '
                               'this change would leave a short group without '
                               'one. Swap the short group to a later tee '
                               'position, then remove the player.',
                     'errors': errors},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            transaction.savepoint_commit(sid)

            # Re-configure any Triple Cup game on this foursome so its
            # match plan matches the new roster.  4→3 brings in the
            # cross-foursome phantom; 3→2 swaps to the F9/B9/Overall
            # Nassau shape.  Other game types (Nassau/Skins/etc.) are
            # left untouched — their scoring is roster-driven and
            # adapts naturally.
            try:
                tc_game = foursome.triple_cup_game
            except Exception:
                tc_game = None
            if tc_game is not None:
                from services.triple_cup import reconfigure_triple_cup
                # Recover the existing team split from match 1 (the
                # foursome-wide A-vs-B layout — fourball for 4/3-player,
                # "Front 9" for 2-player TC), drop the removed player,
                # and let the shared helper rebuild the TC match plan
                # and manage the phantom lifecycle for the new size.
                first_match = tc_game.matches.order_by('match_number').first()
                team1_ids   = []
                team2_ids   = []
                if first_match is not None:
                    t1 = first_match.teams.filter(team_number=1).first()
                    t2 = first_match.teams.filter(team_number=2).first()
                    if t1:
                        team1_ids = list(
                            t1.players.filter(is_phantom=False)
                            .values_list('id', flat=True)
                        )
                    if t2:
                        team2_ids = list(
                            t2.players.filter(is_phantom=False)
                            .values_list('id', flat=True)
                        )
                team1_ids = [pid for pid in team1_ids if pid != player_id]
                team2_ids = [pid for pid in team2_ids if pid != player_id]
                reconfigure_triple_cup(foursome, team1_ids, team2_ids)

            # Refresh every derived summary against the new roster: the
            # Triple Cup match results and, on a cup round, the cup-level
            # RyderCupMatchPoints (calculate_ryder_cup_points wipes and
            # rebuilds them, self-healing a 4→3 match-count change).  Mirrors
            # WithdrawPlayerView; without it the cup scoreboard keeps the
            # pre-removal point rows.  Idempotent and a no-op for whatever
            # isn't active, so it's safe to call unconditionally.
            _recalculate_games(foursome)

        # Return a compact response — mobile re-fetches the round +
        # leaderboard separately rather than parsing a giant payload here.
        return Response({
            'foursome_id'      : foursome.id,
            'removed_player_id': player_id,
            'new_size'         : new_size,
            'group_number'     : foursome.group_number,
        })


class WithdrawPlayerView(APIView):
    """
    POST /api/foursomes/{id}/withdraw-player/
        body: {
            "player_id"     : int,
            "after_hole"    : int,            # last hole they completed (0..17)
            "kill_next_hole": bool,           # group abandoned hole after_hole+1
            "sixes_segment_action": "void"|"solo"   # Sixes only
        }

    Mid-round withdrawal ("can't continue") — the OPPOSITE of remove-player:
    the player and all their posted scores are KEPT; they're simply not
    expected on holes after ``after_hole``.  The rest of the group keeps
    scoring and the round can complete.  See docs/mid-round-withdrawal.md.

    Unlike FoursomeRemovePlayerView this is allowed (in fact intended) once
    scoring has begun.  Auth is the delegated-scoring resolver so the group's
    designated scorer can record a WD from their own account.
    """
    def post(self, request, pk):
        from accounts.scoring_access import foursome_for_scorer

        foursome = foursome_for_scorer(request.user, pk)

        player_id  = request.data.get('player_id')
        after_hole = request.data.get('after_hole')
        kill_next  = bool(request.data.get('kill_next_hole', False))
        sixes_action = request.data.get('sixes_segment_action')

        if not isinstance(player_id, int):
            return Response({'detail': 'player_id (int) is required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        if not isinstance(after_hole, int) or not (0 <= after_hole <= 17):
            return Response(
                {'detail': 'after_hole (int 0..17) is required — the last '
                           'hole the player completed before withdrawing.'},
                status=status.HTTP_400_BAD_REQUEST)
        if sixes_action not in (None, 'void', 'solo'):
            return Response(
                {'detail': "sixes_segment_action must be 'void' or 'solo'."},
                status=status.HTTP_400_BAD_REQUEST)

        membership = (
            foursome.memberships
            .select_related('player')
            .filter(player_id=player_id, player__is_phantom=False)
            .first()
        )
        if membership is None:
            return Response(
                {'detail': f'Player {player_id} is not in foursome '
                           f'{foursome.id} (or is a phantom).'},
                status=status.HTTP_404_NOT_FOUND)

        membership.withdrew_after_hole       = after_hole
        membership.withdrew_killed_next_hole = kill_next
        membership.save(update_fields=['withdrew_after_hole',
                                       'withdrew_killed_next_hole'])

        # Sixes void/solo: apply the TD's per-WD choice to the affected +
        # remaining segments before recalculating.  Defaults to 'void' (the
        # safe choice) if Sixes is active but no action was supplied.
        active_games = (set(foursome.active_games or [])
                        | set(foursome.round.active_games or []))
        if 'sixes' in active_games:
            from services.sixes import apply_withdrawal_to_sixes
            apply_withdrawal_to_sixes(
                foursome, player_id, after_hole,
                action=sixes_action or 'void',
            )

        _recalculate_games(foursome)

        from services.messaging_events import emit_withdrawal
        emit_withdrawal(foursome, membership.player, after_hole,
                        killed_next=kill_next)

        return Response({
            'foursome_id'        : foursome.id,
            'player_id'          : player_id,
            'withdrew_after_hole': after_hole,
            'killed_hole'        : (after_hole + 1) if kill_next
                                   and after_hole + 1 <= 18 else None,
            'group_number'       : foursome.group_number,
        })


class ReinstatePlayerView(APIView):
    """
    POST /api/foursomes/{id}/reinstate-player/   body: {"player_id": int}

    Undo a mistaken withdrawal — clears ``withdrew_after_hole`` and the
    killed-hole flag, and un-voids any Sixes segments that were voided by
    the withdrawal.  Idempotent.
    """
    def post(self, request, pk):
        from accounts.scoring_access import foursome_for_scorer

        foursome  = foursome_for_scorer(request.user, pk)
        player_id = request.data.get('player_id')
        if not isinstance(player_id, int):
            return Response({'detail': 'player_id (int) is required.'},
                            status=status.HTTP_400_BAD_REQUEST)

        membership = (
            foursome.memberships
            .filter(player_id=player_id, player__is_phantom=False)
            .first()
        )
        if membership is None:
            return Response(
                {'detail': f'Player {player_id} is not in foursome {foursome.id}.'},
                status=status.HTTP_404_NOT_FOUND)

        membership.withdrew_after_hole       = None
        membership.withdrew_killed_next_hole = False
        membership.save(update_fields=['withdrew_after_hole',
                                       'withdrew_killed_next_hole'])

        active_games = (set(foursome.active_games or [])
                        | set(foursome.round.active_games or []))
        if 'sixes' in active_games:
            # No withdrawals left → un-void every segment.
            still_out = foursome.memberships.filter(
                withdrew_after_hole__isnull=False).exists()
            if not still_out:
                foursome.sixes_segments.filter(is_void=True).update(is_void=False)

        _recalculate_games(foursome)

        return Response({
            'foursome_id': foursome.id,
            'player_id'  : player_id,
            'reinstated' : True,
        })


class FoursomeSwapPositionView(APIView):
    """
    POST /api/foursomes/{id}/swap-position/
    body: { "target_group_number": int }   (or "other_foursome_id": int)

    Tournament-director "shift the schedule" tool — swaps this
    foursome's tee position (group_number + tee_time) with the
    foursome currently at the target position.  Useful when:
      • A foursome is late: bump them later so the rest of the field
        keeps moving.
      • A short-roster group needs more donor variety: shift it after
        more 4-player groups have teed off.
      • Wizard left groups in the wrong order: rearrange after the
        fact without rebuilding the round.

    Refused when:
      • Either foursome has any HoleScore (scoring has begun).
      • Target position doesn't exist in the round.
      • Post-swap donor pool validation fails (the new order would
        leave a short-roster group without enough full priors).
    """
    def post(self, request, pk):
        from django.db import transaction
        from scoring.models import HoleScore
        from scoring.phantom import validate_donor_foursomes
        from tournament.models import Foursome

        target = request.data.get('target_group_number')
        other_id = request.data.get('other_foursome_id')
        if target is None and other_id is None:
            return Response(
                {'detail': 'Either target_group_number or '
                           'other_foursome_id is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        this_fs = get_object_or_404(Foursome, pk=pk)
        round_obj = this_fs.round

        if other_id is not None:
            other_fs = get_object_or_404(
                Foursome.objects.filter(round=round_obj),
                pk=other_id,
            )
        else:
            if not isinstance(target, int):
                return Response(
                    {'detail': 'target_group_number must be an int.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            if target == this_fs.group_number:
                return Response(
                    {'detail': 'Foursome is already at that position.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            other_fs = (
                Foursome.objects
                .filter(round=round_obj, group_number=target)
                .first()
            )
            if other_fs is None:
                return Response(
                    {'detail': f'No foursome at group position {target} '
                               f'in this round.'},
                    status=status.HTTP_404_NOT_FOUND,
                )

        if this_fs.pk == other_fs.pk:
            return Response(
                {'detail': 'Cannot swap a foursome with itself.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Pre-play only on both sides — same rule as remove/move.
        # A donor PHANTOM's score is not either group starting: it lands
        # when the donor group posts.  Swapping tee positions is the
        # documented recovery for a no-show in the earliest group, so an
        # unguarded check disabled the fix for the very bug it follows.
        if HoleScore.objects.filter(
            foursome__in=[this_fs, other_fs],
            gross_score__isnull=False,
            player__is_phantom=False,
        ).exists():
            return Response(
                {'detail': 'Cannot swap positions after scoring has '
                           'begun in either foursome.'},
                status=status.HTTP_409_CONFLICT,
            )

        # Swap group_number + tee_time atomically.  group_number has a
        # unique_together('round','group_number') constraint, so we
        # temporarily park this_fs at a sentinel value to avoid the
        # collision mid-swap.
        with transaction.atomic():
            sid = transaction.savepoint()
            this_gn   = this_fs.group_number
            this_tee  = this_fs.tee_time
            other_gn  = other_fs.group_number
            other_tee = other_fs.tee_time
            # Park at a high sentinel — also guarded against the very
            # unlikely case of an existing group at INT_MAX.
            sentinel = (
                Foursome.objects
                .filter(round=round_obj)
                .order_by('-group_number')
                .values_list('group_number', flat=True)
                .first() or 0
            ) + 1000
            this_fs.group_number = sentinel
            this_fs.save(update_fields=['group_number'])
            other_fs.group_number = this_gn
            other_fs.tee_time     = this_tee
            other_fs.save(update_fields=['group_number', 'tee_time'])
            this_fs.group_number = other_gn
            this_fs.tee_time     = other_tee
            this_fs.save(update_fields=['group_number', 'tee_time'])

            errors = validate_donor_foursomes(round_obj)
            if errors:
                transaction.savepoint_rollback(sid)
                return Response(
                    {'detail': 'This tee order leaves a short group with no '
                               'donors. A group playing a golfer short takes its '
                               'phantom partner’s scores from a full group '
                               'teeing off ahead of it — this swap would put a '
                               'short group with none ahead of it. Keep at '
                               'least one full group teeing off first.',
                     'errors': errors},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            transaction.savepoint_commit(sid)

        return Response({
            'foursome_id'        : this_fs.id,
            'new_group_number'   : this_fs.group_number,
            'new_tee_time'       : str(this_fs.tee_time)
                                   if this_fs.tee_time else None,
            'swapped_with_id'    : other_fs.id,
            'swapped_with_group' : other_fs.group_number,
        })


class RoundAddPlayerView(APIView):
    """
    POST /api/rounds/{id}/add-player/
    body: { "player_id": int, "tee_id": int?, "group_number": int? }

    A golfer who turns up after the round was drawn — the latecomer, and the
    reason the hub needs this at all: the create flow is the only place a
    casual round's field could be set, so a Multi-Group Skins pool could not
    take somebody on the first tee.

    **His OWN new group is always safe**, which is what makes this work
    mid-round where a regroup cannot: it touches nothing that already exists.
    `services.multi_skins.reconcile_pool_seating` has seated cross-round
    participants that way for a while; this is the same move, asked for
    directly and with a tee the TD picks.

    Joining an EXISTING group is refused once that group has scored a hole.
    Not a technicality: his tee can lower the group's minimum par, which
    re-derives every other member's par-adjusted playing handicap, and those
    are the numbers their played holes were scored against.

    Refused when: the golfer is already in the round, the target group is
    full (a group is a foursome), the round is complete, or the course has
    no tee to seat him on.
    """
    def post(self, request, pk):
        from django.db import transaction
        from django.db.models import Max
        from scoring.handicap import (basis_rating_for,
                                      par_adjusted_playing_handicap)
        from scoring.models import HoleScore
        from tournament.models import Foursome, FoursomeMembership, RoundStatus

        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        if round_obj.status == RoundStatus.COMPLETE:
            return Response({'detail': 'This round is finished.'},
                            status=status.HTTP_400_BAD_REQUEST)

        player_id = request.data.get('player_id')
        if not isinstance(player_id, int):
            return Response({'detail': 'player_id (int) is required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        player = account_get_or_404(Player, request.user.account, pk=player_id)

        if FoursomeMembership.objects.filter(
                foursome__round=round_obj, player_id=player_id).exists():
            return Response(
                {'detail': f'{player.name} is already in this round.'},
                status=status.HTTP_400_BAD_REQUEST)

        tee_id = request.data.get('tee_id')
        if tee_id:
            tee = account_get_or_404(Tee, request.user.account, pk=tee_id)
        else:
            from services.multi_skins import _default_tee_for
            tee = _default_tee_for(round_obj.course, player)
        if tee is None:
            return Response(
                {'detail': 'This course has no tee to put him on.'},
                status=status.HTTP_400_BAD_REQUEST)

        group_number = request.data.get('group_number')
        with transaction.atomic():
            foursome = None
            if isinstance(group_number, int):
                foursome = (round_obj.foursomes
                            .prefetch_related('memberships__player')
                            .filter(group_number=group_number).first())
            if foursome is not None:
                reals = [m for m in foursome.memberships.all()
                         if not m.player.is_phantom]
                from services.round_setup import FOURSOME, max_group_size
                cap = max_group_size(round_obj)
                if len(reals) >= cap:
                    return Response(
                        {'detail': (f'Group {group_number} is full — a group '
                                    'is a foursome.' if cap == FOURSOME else
                                    f'Group {group_number} is full — this '
                                    f'game is at most {cap} on a card.')},
                        status=status.HTTP_400_BAD_REQUEST)
                if HoleScore.objects.filter(
                        foursome=foursome, gross_score__isnull=False,
                        player__is_phantom=False).exists():
                    return Response(
                        {'detail': f'Group {group_number} has already teed '
                                   f'off, so {player.name} cannot join their '
                                   'card. Put him on one of his own.'},
                        status=status.HTTP_409_CONFLICT)
            else:
                nxt = (round_obj.foursomes.aggregate(
                    m=Max('group_number'))['m'] or 0) + 1
                foursome = Foursome.objects.create(
                    round=round_obj, group_number=nxt)

            # The WHS mixed-par adjustment is relative to the lowest par in
            # the GROUP, so it is read after he is seated — on a group of one
            # that is simply his own tee.
            pars = [m.tee.par for m in foursome.memberships.select_related('tee')
                    if m.tee_id] + [tee.par]
            course_hcp = player.course_handicap(tee)
            FoursomeMembership.objects.create(
                foursome=foursome, player=player, tee=tee,
                course_handicap=course_hcp,
                playing_handicap=par_adjusted_playing_handicap(
                    course_hcp, tee.par, min(pars), 1.0,
                    basis_rating=basis_rating_for(round_obj)),
            )

            # A skins pool is a roster, not the round's field — somebody can
            # play without anteing. He is added because the ONE way into this
            # endpoint is a TD adding him to a pool round, and a golfer seated
            # in it who is not in the pool would be scoring for nothing.
            game = getattr(round_obj, 'multi_skins_game', None)
            if game is not None:
                game.participants.add(player)

        round_obj.refresh_from_db()
        return Response(
            RoundSerializer(
                round_obj, context=round_payload_context(round_obj, request),
            ).data,
            status=status.HTTP_201_CREATED)


class RoundMovePlayerView(APIView):
    """
    POST /api/rounds/{id}/move-player/
    body: {
        "player_id"        : int,
        "from_foursome_id" : int,
        "to_foursome_id"   : int,
    }

    Tournament-director "rebalance at the tee box" tool — move a
    player from one foursome to another before scoring begins.

    The case it is for: a golfer is stuck in traffic and the other three
    are ready, so he goes to a later tee time and they play on. That is why
    BOTH sides must be unplayed — not a technicality, but the line between
    this and a withdrawal. Once a group has teed off, a golfer leaving it is
    `withdrew_after_hole`, which already exists and settles the money; moving
    him would instead rewrite a group that has scored holes as four.  Both
    foursomes' TC games (if any) reconfigure to match the new
    rosters: A shrinks (4→3 phantom add, 3→2 Nassau swap), B grows
    (3→4 phantom strip, 2→3 phantom add).  The player keeps their
    tee assignment and (in cup mode) their TournamentTeam.

    Refused when:
      • Either foursome has any HoleScore (scoring has begun).
      • From-foursome would drop below 2 real players.
      • To-foursome would exceed 4 real players.
      • Removal would empty a team in from-foursome OR addition
        would push a team in to-foursome above 2 — TC matches need
        a 1–2 / 1–2 split per side.
      • Donor-pool validator rejects the post-move composition.

    On success: 200 with the refreshed group sizes.
    """
    def _swap(self, request, round_obj, from_fs, to_fs, from_membership,
              swap_with_id):
        """Trade two golfers between two groups, atomically.

        Neither group changes size, so none of the move's size or donor
        guards can fire — the only thing that still has to hold is that
        neither group has started, for the same reason as a move: a group
        that has scored holes as a given four must not be rewritten.

        Cup teams are deliberately NOT reconfigured here. A swap across cup
        sides would change what each match is, which is a pairing decision
        rather than a late arrival, so it is refused instead of guessed at.
        """
        from django.db import transaction
        from scoring.models import HoleScore
        from tournament.models import FoursomeMembership

        other = (to_fs.memberships
                 .select_related('player', 'tee')
                 .filter(player_id=swap_with_id, player__is_phantom=False)
                 .first())
        if other is None:
            return Response(
                {'detail': f'Player {swap_with_id} is not in group '
                           f'{to_fs.group_number} (or is a phantom).'},
                status=status.HTTP_404_NOT_FOUND)

        if HoleScore.objects.filter(
            foursome__in=[from_fs, to_fs],
            gross_score__isnull=False,
            player__is_phantom=False,
        ).exists():
            return Response(
                {'detail': 'Cannot swap golfers after scoring has begun in '
                           'either group. Once a group has teed off, a '
                           'golfer leaving it is a withdrawal.'},
                status=status.HTTP_409_CONFLICT)

        if (getattr(from_fs, 'triple_cup_game', None) is not None
                or getattr(to_fs, 'triple_cup_game', None) is not None):
            return Response(
                {'detail': 'Cup groups cannot be swapped here — it would '
                           'change what each match is. Redraw the round '
                           'instead.'},
                status=status.HTTP_400_BAD_REQUEST)

        # Each keeps his OWN tee and handicaps: a swap moves the golfer, not
        # the tee box, and his playing handicap is per-tee.
        a = {'player_id': from_membership.player_id, 'tee': from_membership.tee,
             'ch': from_membership.course_handicap,
             'ph': from_membership.playing_handicap}
        b = {'player_id': other.player_id, 'tee': other.tee,
             'ch': other.course_handicap, 'ph': other.playing_handicap}
        with transaction.atomic():
            from_membership.delete()
            other.delete()
            FoursomeMembership.objects.create(
                foursome=to_fs, player_id=a['player_id'], tee=a['tee'],
                course_handicap=a['ch'], playing_handicap=a['ph'])
            FoursomeMembership.objects.create(
                foursome=from_fs, player_id=b['player_id'], tee=b['tee'],
                course_handicap=b['ch'], playing_handicap=b['ph'])

        return Response({
            'swapped': [a['player_id'], b['player_id']],
            'from_foursome_id': from_fs.id,
            'to_foursome_id': to_fs.id,
        })

    def post(self, request, pk):
        from django.db import transaction
        from scoring.models import HoleScore
        from scoring.phantom import validate_donor_foursomes
        from services.triple_cup import reconfigure_triple_cup
        from tournament.models import (
            Foursome, FoursomeMembership, TournamentTeam,
        )

        player_id        = request.data.get('player_id')
        from_foursome_id = request.data.get('from_foursome_id')
        to_foursome_id   = request.data.get('to_foursome_id')
        swap_with_id     = request.data.get('swap_with_player_id')
        if not all(
            isinstance(v, int)
            for v in (player_id, from_foursome_id, to_foursome_id)
        ):
            return Response(
                {'detail': 'player_id, from_foursome_id, '
                           'to_foursome_id are all required (int).'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if from_foursome_id == to_foursome_id:
            return Response(
                {'detail': 'from and to foursomes must be different.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # **Account-scoped**, like every other round-level TD view. This one
        # used a bare `get_object_or_404(Round, pk=pk)`, so any authenticated
        # user could rearrange any account's groups. It had no caller, which
        # is almost certainly why nobody noticed; wiring it up is what makes
        # that matter.
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from_fs = get_object_or_404(
            Foursome.objects
                .filter(round=round_obj)
                .prefetch_related('memberships__player'),
            pk=from_foursome_id,
        )
        to_fs = get_object_or_404(
            Foursome.objects
                .filter(round=round_obj)
                .prefetch_related('memberships__player'),
            pk=to_foursome_id,
        )

        # Player must currently be in from_fs (and be real).
        from_membership = (
            from_fs.memberships
            .select_related('player', 'tee')
            .filter(player_id=player_id, player__is_phantom=False)
            .first()
        )
        if from_membership is None:
            return Response(
                {'detail': f'Player {player_id} is not in foursome '
                           f'{from_fs.group_number} (or is a phantom).'},
                status=status.HTTP_404_NOT_FOUND,
            )

        # ── Swap ────────────────────────────────────────────────────────
        # **The move's own donor rule is why this exists.** A group playing
        # short takes its phantom's scores from a full group teeing off
        # ahead of it, so the FIRST group cannot go short — and the first
        # group is exactly where the golfer stuck in traffic usually is.
        # Moving him out is refused by `validate_donor_foursomes`, correctly.
        #
        # A swap changes nobody's size, so the donor pool is untouched and
        # the first group tees off on time with four. It is the right
        # primitive for a late arrival: he trades places with somebody in a
        # later group.
        if swap_with_id is not None:
            return self._swap(request, round_obj, from_fs, to_fs,
                              from_membership, swap_with_id)

        # Both sides must be pre-play.  Either side having scores
        # already would corrupt match results; refuse rather than try
        # to invent semantics for mid-round roster swaps.
        if HoleScore.objects.filter(
            foursome__in=[from_fs, to_fs],
            gross_score__isnull=False,
            player__is_phantom=False,
        ).exists():
            return Response(
                {'detail': 'Cannot move a player after scoring has begun '
                           'in either foursome.  Reopen the round and '
                           'clear scores first, or finish play and '
                           'adjust afterwards.'},
                status=status.HTTP_409_CONFLICT,
            )

        # Size guards.
        from_real_count = sum(
            1 for m in from_fs.memberships.all() if not m.player.is_phantom
        )
        to_real_count = sum(
            1 for m in to_fs.memberships.all() if not m.player.is_phantom
        )
        if from_real_count - 1 < 2:
            return Response(
                {'detail': f'Cannot remove from group '
                           f'{from_fs.group_number} — it would drop below '
                           f'2 players.  Move another player out of a '
                           f'larger group first.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        from services.round_setup import max_group_size
        _cap = max_group_size(to_fs.round)
        if to_real_count + 1 > _cap:
            return Response(
                {'detail': f'Cannot add to group {to_fs.group_number} — '
                           f'it already has {_cap} players.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Compute post-move TC team rosters for both foursomes (only
        # for TC games — Nassau/Skins/etc. adapt naturally to roster
        # changes without a reconfig step).
        def _read_tc_teams(fs):
            try:
                tc = fs.triple_cup_game
            except Exception:
                return None
            first = tc.matches.order_by('match_number').first()
            if first is None:
                return [], []
            t1 = first.teams.filter(team_number=1).first()
            t2 = first.teams.filter(team_number=2).first()
            t1_ids = list(t1.players.filter(is_phantom=False)
                          .values_list('id', flat=True)) if t1 else []
            t2_ids = list(t2.players.filter(is_phantom=False)
                          .values_list('id', flat=True)) if t2 else []
            return t1_ids, t2_ids

        from_tc = _read_tc_teams(from_fs)
        to_tc   = _read_tc_teams(to_fs)

        # Determine which team the moving player belongs to.  In cup
        # mode this is fixed by their TournamentTeam.  In casual mode
        # the from-side's TC team membership is the source of truth.
        moving_on_team = None
        if from_tc is not None:
            f_t1, f_t2 = from_tc
            if player_id in f_t1:
                moving_on_team = 1
            elif player_id in f_t2:
                moving_on_team = 2

        # Build post-move rosters.
        if from_tc is not None:
            f_t1_after = [pid for pid in from_tc[0] if pid != player_id]
            f_t2_after = [pid for pid in from_tc[1] if pid != player_id]
            if not f_t1_after or not f_t2_after:
                empty_side = 'Team 1' if not f_t1_after else 'Team 2'
                try:
                    cfg = from_fs.ryder_cup_foursome_config
                    if not f_t1_after and cfg.team1:
                        empty_side = cfg.team1.name
                    elif not f_t2_after and cfg.team2:
                        empty_side = cfg.team2.name
                except Exception:
                    pass
                return Response(
                    {'detail': f'Cannot move {from_membership.player.name} — '
                               f'they are the only {empty_side} player in '
                               f'group {from_fs.group_number}.  Each cup '
                               f'match needs at least one player on each '
                               f'side.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
        else:
            f_t1_after = f_t2_after = None

        if to_tc is not None:
            t_t1_after = list(to_tc[0])
            t_t2_after = list(to_tc[1])
            # Place the moving player on the matching team if known;
            # for cup mode also consult the to-foursome's TournamentTeam
            # config so the player lands on the right side even if
            # the to-foursome currently has no team1 or team2 members.
            target_team = moving_on_team
            if target_team is None:
                # Look up the player's TournamentTeam against the
                # to-foursome's cup config.
                try:
                    cfg = to_fs.ryder_cup_foursome_config
                    if cfg.team1 and cfg.team1.players.filter(
                        pk=player_id
                    ).exists():
                        target_team = 1
                    elif cfg.team2 and cfg.team2.players.filter(
                        pk=player_id
                    ).exists():
                        target_team = 2
                except Exception:
                    pass
            if target_team is None:
                # Casual mode + no signal from from-side either —
                # default to whichever side has fewer players.
                target_team = 1 if len(t_t1_after) <= len(t_t2_after) else 2
            if target_team == 1:
                t_t1_after.append(player_id)
            else:
                t_t2_after.append(player_id)
            if len(t_t1_after) > 2 or len(t_t2_after) > 2:
                full_side = (
                    'Team 1' if len(t_t1_after) > 2 else 'Team 2'
                )
                try:
                    cfg = to_fs.ryder_cup_foursome_config
                    if len(t_t1_after) > 2 and cfg.team1:
                        full_side = cfg.team1.name
                    elif len(t_t2_after) > 2 and cfg.team2:
                        full_side = cfg.team2.name
                except Exception:
                    pass
                return Response(
                    {'detail': f'Cannot add {from_membership.player.name} '
                               f'to group {to_fs.group_number} — '
                               f'{full_side} would have 3 players (cup '
                               f'matches cap each side at 2).'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
        else:
            t_t1_after = t_t2_after = None

        # All checks passed — perform the move atomically.
        with transaction.atomic():
            sid = transaction.savepoint()
            # Move the membership: same player + tee, new foursome.
            # Preserve handicap values — the player's course/playing
            # handicap is per-tee, and we're not changing tees.
            from_tee              = from_membership.tee
            course_hcp            = from_membership.course_handicap
            playing_hcp           = from_membership.playing_handicap
            from_membership.delete()
            FoursomeMembership.objects.create(
                foursome         = to_fs,
                player_id        = player_id,
                tee              = from_tee,
                course_handicap  = course_hcp,
                playing_handicap = playing_hcp,
            )

            errors = validate_donor_foursomes(round_obj)
            if errors:
                transaction.savepoint_rollback(sid)
                return Response(
                    {'detail': 'No donor scores are available. A group playing '
                               'a golfer short takes its phantom partner’s scores '
                               'from a full group teeing off ahead of it, and '
                               'this move would leave a short group without '
                               'one. Keep at least one full group teeing off '
                               'ahead of any short group.',
                     'errors': errors},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            transaction.savepoint_commit(sid)

            # Reconfigure TC on both foursomes if they had a TC game.
            if from_tc is not None:
                reconfigure_triple_cup(from_fs, f_t1_after, f_t2_after)
            if to_tc is not None:
                reconfigure_triple_cup(to_fs, t_t1_after, t_t2_after)

        return Response({
            'player_id'       : player_id,
            'from_foursome_id': from_fs.id,
            'to_foursome_id'  : to_fs.id,
            'from_new_size'   : from_real_count - 1,
            'to_new_size'     : to_real_count + 1,
        })


# ---------------------------------------------------------------------------
# Leaderboard
# ---------------------------------------------------------------------------

class LeaderboardView(APIView):
    def get(self, request, pk):
        # Own-account, a designated scorer, OR a phone-matched participant
        # (preserves Friends Phase 2a "Shared with me"). Closes the prior
        # open-by-id read.
        round_obj = round_for_reader(
            request.user, pk,
            base=Round.objects.select_related('course', 'tournament')
                    .prefetch_related('foursomes'),
        )
        t          = round_obj.tournament
        # Cup competitions store their display name on the TeamTournament
        # row (e.g. "ETC Cup"); fall back to None when this tournament
        # isn't running a cup, so the client can choose how to display.
        cup_name = None
        if t is not None:
            tt = getattr(t, 'team_tournament', None)
            if tt is not None:
                cup_name = tt.cup_name
        lb_games   = _build_leaderboard(round_obj)
        is_cup_rnd = hasattr(round_obj, 'ryder_cup_config')
        return Response({
            'round_id'              : round_obj.id,
            'round_date'            : str(round_obj.date),
            'course'                : str(round_obj.course),
            'status'                : round_obj.status,
            # The owning account — lets the app flag a cross-account (support /
            # shared) read-only view without trusting how the round was opened.
            'account_id'            : round_obj.account_id,
            'account_name'          : getattr(round_obj.account, 'name', ''),
            'is_cup_round'          : is_cup_rnd,
            'active_games'          : _leaderboard_active_games(round_obj, lb_games),
            'tournament_id'         : t.id   if t else None,
            'tournament_name'       : t.name if t else None,
            'cup_name'              : cup_name,
            'tournament_active_games': t.active_games or [] if t else [],
            # Authoritative, not re-derived on the client. This board is shared
            # by casual, cup and team-play rounds; only an INDIVIDUAL-play
            # tournament settles through services/tournament_settlement, so
            # only it may point at that screen.
            'tournament_individual_play': bool(t.is_individual_play) if t else False,
            'games'                 : lb_games,
        })


# ---------------------------------------------------------------------------
# Nassau 9-9-18
# ---------------------------------------------------------------------------

class NassauSetupView(APIView):
    """
    POST /api/foursomes/{id}/nassau/setup/
    Body: {
        "team1_player_ids": [...],
        "team2_player_ids": [...],
        "handicap_mode":   "net" | "gross" | "strokes_off",
        "net_percent":     100,
        "press_mode":      "none" | "manual" | "auto" | "both",
        "press_unit":      5.00
    }
    Creates (or replaces) the NassauGame for this foursome, then
    re-runs calculate_nassau so any pre-existing hole scores are
    reflected immediately.  Safe to call repeatedly.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = NassauSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.nassau import setup_nassau, calculate_nassau, nassau_summary
        # Which match this is: a team Nassau (default), a Singles Match, or a
        # Nassau Nine.  A foursome can hold one of each at once, so setup only
        # replaces the SAME game_type.
        single_match = d.get('single_match', False)
        game_type = d.get('game_type') or ('nassau_nine' if single_match else 'nassau')
        setup_nassau(
            foursome,
            team1_ids     = d['team1_player_ids'],
            team2_ids     = d['team2_player_ids'],
            handicap_mode = d.get('handicap_mode', 'strokes_off'),
            net_percent   = d.get('net_percent', 100),
            press_mode    = d.get('press_mode', 'none'),
            press_unit    = d.get('press_unit', '0.00'),
            variant       = d.get('variant', 'none'),
            play_front    = d.get('play_front', True),
            play_back     = d.get('play_back', True),
            play_overall  = d.get('play_overall', True),
            single_match  = single_match,
            loss_cap      = d.get('loss_cap'),
            game_type     = game_type,
        )
        calculate_nassau(foursome, game_type)
        return Response(nassau_summary(foursome, game_type), status=status.HTTP_201_CREATED)


class NassauPressView(APIView):
    """
    POST /api/foursomes/{id}/nassau/press/
    Body: { "start_hole": 7, "side": "top" }

    Called by the losing team to declare a manual press.  The winning
    team always accepts — no pending/rejection state needed.
    Returns the updated nassau summary.

    `side` is 'bottom' for Claremont's 2-points-a-hole game, which is a
    separate bet with its own press band; it defaults to 'top'.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = NassauPressSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from services.nassau import (add_manual_press, nassau_summary,
                                      resolve_nassau_game_type)
        start_hole = ser.validated_data['start_hole']
        game_type  = resolve_nassau_game_type(
            foursome, ser.validated_data.get('game_type'))
        try:
            add_manual_press(foursome, start_hole, game_type=game_type,
                             side=ser.validated_data.get('side') or 'top')
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        # Announce the new press to the round feed (best-effort — never blocks).
        from services.messaging_events import emit_nassau_press_called
        emit_nassau_press_called(foursome, start_hole, game_type=game_type)

        payload = nassau_summary(foursome, game_type)
        # **The card comes back with the press**, because calling one changes
        # the bet lines the tray is showing — and the button has to vanish
        # from the same frame it was tapped in. Same bargain the save makes.
        if game_type in (None, 'nassau', 'nassau_nine'):
            try:
                from services.nassau import nassau_hole_card
                # The hole the press was called FROM is the one before its
                # start in the group's play order — not `start - 1`, which
                # off a shotgun is a hole not yet played.
                from services.hole_plan import play_order
                _order = play_order(foursome.round, foursome) or []
                _at = _order.index(start_hole) if start_hole in _order else 0
                card = nassau_hole_card(
                    foursome,
                    _order[_at - 1] if _at > 0 else max(1, start_hole - 1))
                if card:
                    payload = {**payload, 'nassau_hole': card}
            except Exception:    # pragma: no cover - a read-out must not
                logger.exception(  # fail a press that was saved
                    'nassau hole card failed for foursome %s', foursome.id)
        return Response(payload)


class NassauResultView(APIView):
    """
    GET /api/foursomes/{id}/nassau/?game=<nassau|match_18|nassau_nine>

    `game` selects which of the foursome's Nassau-family matches to return
    (defaults to the team Nassau).  Legacy clients omit it → 'nassau'.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.nassau import nassau_summary
        # None → the resolver picks the foursome's primary Nassau match, so a
        # legacy client with no ?game still resolves a Nassau-Nine-only round.
        game_type = request.query_params.get('game')
        summary = nassau_summary(foursome, game_type)
        if summary is None:
            return Response(
                {'detail': 'No Nassau game set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


# ---------------------------------------------------------------------------
# Triple Nassau — round-robin of three 1v1 Nassaus
# ---------------------------------------------------------------------------

class TripleNassauSetupView(APIView):
    """
    POST /api/foursomes/{id}/triple-nassau/setup/
    Body: {
        "player_ids":    [p1, p2, p3],
        "handicap_mode": "net" | "gross" | "strokes_off",
        "net_percent":   100,
        "press_mode":    "none" | "manual" | "auto" | "both",
        "press_unit":    5.00,
        "loss_cap":      null | 200.00,
        "bet_unit":      10.00        # optional; sets Round.bet_unit
    }
    Creates (or replaces) the foursome's Triple Nassau container + its three
    child 1v1 matches, then recalculates so existing scores reflect immediately.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = TripleNassauSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        if d.get('bet_unit') is not None:
            rnd = foursome.round
            rnd.bet_unit = d['bet_unit']
            rnd.save(update_fields=['bet_unit'])

        from services.triple_nassau import (
            setup_triple_nassau, calculate_triple_nassau, triple_nassau_summary,
        )
        try:
            setup_triple_nassau(
                foursome,
                player_ids    = d['player_ids'],
                handicap_mode = d.get('handicap_mode', 'strokes_off'),
                net_percent   = d.get('net_percent', 100),
                press_mode    = d.get('press_mode', 'none'),
                press_unit    = d.get('press_unit', '0.00'),
                loss_cap      = d.get('loss_cap'),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        calculate_triple_nassau(foursome)
        return Response(triple_nassau_summary(foursome),
                        status=status.HTTP_201_CREATED)


class TripleNassauPressView(APIView):
    """
    POST /api/foursomes/{id}/triple-nassau/press/
    Body: { "game_type": "triple_1", "start_hole": 7 }

    Declares a manual press in ONE of the three matches.  Presses fire per
    match, so pressing your match with Dave doesn't touch your match with Sam.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = TripleNassauPressSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.nassau import add_manual_press
        from services.triple_nassau import (
            calculate_triple_nassau, triple_nassau_summary,
        )
        try:
            add_manual_press(
                foursome,
                ser.validated_data['start_hole'],
                game_type=ser.validated_data['game_type'],
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)
        calculate_triple_nassau(foursome)
        payload = triple_nassau_summary(foursome)
        # The card comes back with the press, as it does with a save: the
        # dashed `P1 manual starts 8` chip and the button going away are the
        # same frame. The hole it was called from is the one before its
        # start in the group's play order.
        try:
            from services.triple_nassau import triple_nassau_hole_card
            from services.hole_plan import play_order
            start = ser.validated_data['start_hole']
            order = play_order(foursome.round, foursome) or []
            at = order.index(start) if start in order else 0
            card = triple_nassau_hole_card(
                foursome, order[at - 1] if at > 0 else max(1, start - 1))
            if card:
                payload = {**payload, 'triple_nassau_hole': card}
        except Exception:    # pragma: no cover - a read-out must not fail
            logger.exception(  # a press that was saved
                'triple nassau hole card failed for foursome %s', foursome.id)
        return Response(payload)


class TripleNassauResultView(APIView):
    """GET /api/foursomes/{id}/triple-nassau/ — the Triple Nassau summary."""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.triple_nassau import triple_nassau_summary
        summary = triple_nassau_summary(foursome)
        if summary is None:
            return Response(
                {'detail': 'No Triple Nassau set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


# ---------------------------------------------------------------------------
# Annandale Friday — three better-ball Nassaus for a group of 5 or 6
# ---------------------------------------------------------------------------

class AnnandaleFridaySetupView(APIView):
    """
    GET  /api/foursomes/{id}/annandale-friday/setup/ — the saved config, or
         the defaults with `configured: false`, so the setup screen opens on
         what the round will get.
    POST /api/foursomes/{id}/annandale-friday/setup/
    Body: {
        "teams":                [[p1, p2], [p3, p4], [p5, p6]],
        "handicap_mode":        "strokes_off" | "net" | "gross",
        "net_percent":          100,
        "second_ball_tiebreak": false,
        "claremont":            false,
        "auto_press":           true,
        "manual_press":         false,
        "press_unit":           10.00,
        "bet_unit":             10.00        # optional; sets Round.bet_unit
    }
    Refuses with the setup screen's own sentence when the teams don't fit the
    shape for 5 or 6, and once the teams are locked.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.annandale_friday import annandale_friday_summary
        s = annandale_friday_summary(foursome)
        if s is not None:
            return Response({'configured': True, **s})
        return Response({
            'configured'          : False,
            'handicap_mode'       : 'strokes_off',
            'net_percent'         : 100,
            'second_ball_tiebreak': False,
            'claremont'           : False,
            'auto_press'          : True,
            'manual_press'        : False,
            'bet_unit'            : float(foursome.round.bet_unit),
            'press_unit'          : 0.0,
            'teams'               : [],
        })

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = AnnandaleFridaySetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.annandale_friday import (
            AnnandaleLocked, AnnandaleShapeError,
            setup_annandale_friday, annandale_friday_summary,
        )
        with transaction.atomic():
            if d.get('bet_unit') is not None:
                rnd = foursome.round
                rnd.bet_unit = d['bet_unit']
                rnd.save(update_fields=['bet_unit'])
            try:
                setup_annandale_friday(
                    foursome,
                    teams                = d['teams'],
                    handicap_mode        = d['handicap_mode'],
                    net_percent          = d['net_percent'],
                    second_ball_tiebreak = d['second_ball_tiebreak'],
                    claremont            = d['claremont'],
                    auto_press           = d['auto_press'],
                    manual_press         = d['manual_press'],
                    press_unit           = d['press_unit'],
                )
            except (AnnandaleShapeError, AnnandaleLocked) as exc:
                transaction.set_rollback(True)
                return Response({'detail': str(exc)},
                                status=status.HTTP_400_BAD_REQUEST)
        return Response(annandale_friday_summary(foursome),
                        status=status.HTTP_201_CREATED)


class AnnandaleFridayPressView(APIView):
    """
    POST /api/foursomes/{id}/annandale-friday/press/
    Body: { "match": 2, "start_hole": 8 }

    A manual press in ONE match, from start_hole to the end of that nine.
    Allowed when a side is 1 down or the match is level, and only when the
    game has manual presses on.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = AnnandaleFridayPressSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.annandale_friday import (
            AnnandalePressRefused, press_annandale, annandale_friday_summary,
        )
        try:
            press_annandale(foursome, ser.validated_data['match'],
                            ser.validated_data['start_hole'])
        except AnnandalePressRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(annandale_friday_summary(foursome))


class AnnandaleFridayResultView(APIView):
    """GET /api/foursomes/{id}/annandale-friday/ — the summary."""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.annandale_friday import annandale_friday_summary
        summary = annandale_friday_summary(foursome)
        if summary is None:
            return Response(
                {'detail': 'No Annandale Friday set up for this group.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


# ---------------------------------------------------------------------------
# Sixes
# ---------------------------------------------------------------------------

class SixesSetupView(APIView):
    """
    POST /api/foursomes/{id}/sixes/setup/
    Body: { "segments": [{...}, ...] }
    See services/sixes.py for segment dict format.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = SixesSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from services.sixes import setup_sixes, SixesLocked
        data     = ser.validated_data
        try:
            segments = setup_sixes(
                foursome,
                data['segments'],
                handicap_mode       = data.get('handicap_mode', 'net'),
                net_percent         = data.get('net_percent', 100),
                scoring_format      = data.get('scoring_format', 'classic'),
                handicap_allocation = data.get('handicap_allocation', 'per_segment'),
            )
        except SixesLocked as exc:
            # Teams and segment bounds are locked past the 4-hole edit
            # ceiling — the played holes were scored against them. Inside it a
            # redraw is allowed and rescores those holes. Settings-only edits
            # go through at any hole.
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response({'segments_created': len(segments)}, status=status.HTTP_201_CREATED)


class SixesSegmentTeamsView(APIView):
    """
    POST /api/foursomes/{id}/sixes/segment-teams/
    Body: { "segment_number": 2,
            "team1_player_ids": [pk, pk], "team2_player_ids": [pk, pk],
            "team_select_method": "random" | "loser_choice" }

    The group picking match 2's partners when match 1 is decided
    (`handoff-solo-games` §3). Thin on purpose: the rule — which pairings are
    legal, which segment is locked, and that the LAST match is forced to the
    remainder — lives in `services.sixes.set_segment_teams`, so every caller
    is covered and the view and the service cannot disagree about when a
    change is allowed.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.sixes import (SixesLocked, set_segment_teams,
                                    sixes_summary)
        try:
            number = int(request.data.get('segment_number'))
        except (TypeError, ValueError):
            return Response({'error': 'segment_number is required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        method = request.data.get('team_select_method') or 'loser_choice'
        if method not in ('long_drive', 'random', 'remainder', 'loser_choice'):
            method = 'loser_choice'
        try:
            set_segment_teams(
                foursome,
                segment_number=number,
                team1_player_ids=request.data.get('team1_player_ids') or [],
                team2_player_ids=request.data.get('team2_player_ids') or [],
                team_select_method=method,
            )
        except SixesLocked as e:
            return Response({'error': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(sixes_summary(foursome))


class SixesExtraTeamsView(APIView):
    """
    POST /api/foursomes/{id}/sixes/extra-teams/
    Body: { "team1_player_ids": [pk, pk], "team2_player_ids": [pk, pk] }

    Sets teams on the existing is_extra=True segment without touching any
    standard segments or hole results.  Returns the full sixes summary.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from games.models import SixesSegment, SixesTeam
        from services.sixes import sixes_summary

        # When an extra match itself ends early, calculate_sixes spawns a
        # SECOND extra (segment_number = 5, 6, ...).  The request targets
        # the newest unconfigured extra — i.e. the one with no teams yet.
        # Using .filter(is_extra=True).first() would land on the earliest
        # extra and overwrite its teams (which then looks halved on the
        # leaderboard because the new SixesTeam rows default is_winner=False
        # while the segment's status is still 'complete' from the prior
        # calc).  So: find the highest segment_number extra whose teams
        # haven't been set.
        extras = (SixesSegment.objects
                  .filter(foursome=foursome, is_extra=True)
                  .prefetch_related('teams')
                  .order_by('-segment_number'))
        seg = next(
            (e for e in extras if e.teams.count() == 0),
            None,
        )
        if seg is None:
            return Response(
                {'error': 'No unconfigured extra segment found for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )

        t1_ids = request.data.get('team1_player_ids', [])
        t2_ids = request.data.get('team2_player_ids', [])
        if len(t1_ids) != 2 or len(t2_ids) != 2:
            return Response(
                {'error': 'Each team must have exactly 2 player IDs.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # No existing teams to replace (we deliberately picked a seg with
        # .teams.count() == 0), but .delete() is a no-op safety net in
        # case of a race where teams were created between our select
        # and this write.
        seg.teams.all().delete()

        t1 = SixesTeam.objects.create(
            segment=seg, team_number=1, team_select_method='loser_choice')
        t1.players.set(t1_ids)

        t2 = SixesTeam.objects.create(
            segment=seg, team_number=2, team_select_method='loser_choice')
        t2.players.set(t2_ids)

        # Re-run calculate_sixes AFTER the teams are saved.  Otherwise, any
        # hole scores already on file for this extra segment sit idle —
        # status stays 'pending' until another score submission triggers
        # a recalc.  Concretely: the user taps Done on hole 18 (which
        # submits the hole 18 scores and fires calculate_sixes once), THEN
        # sets the Match 5 teams.  Without this recalc, Match 5 has teams
        # but no SixesHoleResult rows, so the leaderboard shows "Pending"
        # despite every hole being scored.
        from services.sixes import calculate_sixes
        calculate_sixes(foursome)

        # **Drawing the teams is a change the card must show, and it is not a
        # score.** Without this the board stays on `TEAMS NOT SET` until the
        # next hole is posted — and when the draw happens on the LAST hole,
        # which is when a group usually gets to it, no next hole ever comes and
        # the extra match never appears on anybody's lock screen at all. Same
        # reasoning as Banker's declared hole.
        _push_lock_screen(foursome.round)

        return Response(sixes_summary(foursome), status=status.HTTP_200_OK)


class SixesResultView(APIView):
    """GET /api/foursomes/{id}/sixes/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.sixes import sixes_summary
        return Response(sixes_summary(foursome))


class SurvivorHoleCardView(APIView):
    """GET /api/foursomes/{id}/survivor/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `survivor_hole`, so this is only for a hole the screen opens
    without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.survivor import survivor_hole_card
        return Response(survivor_hole_card(foursome, int(hole)))


class RabbitHoleCardView(APIView):
    """GET /api/foursomes/{id}/rabbit/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `rabbit_hole`, so this is only for a hole the screen opens
    without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.rabbit import rabbit_hole_card
        return Response(rabbit_hole_card(foursome, int(hole)))


class SoloHoleCardView(APIView):
    """GET /api/foursomes/{id}/solo/hole/{hole}/

    One hole's score-entry card for a solo round. The POST that saves a
    score returns the same shape under `solo_hole`.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.solo import solo_hole_card
        return Response(solo_hole_card(foursome, int(hole)))


class ThreePersonHoleCardView(APIView):
    """GET /api/foursomes/{id}/three-person-match/hole/{hole}/

    One hole's score-entry card for the three-man Mini Singles. The POST that
    saves a score returns the same shape under `three_person_hole`.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.three_person_match import three_person_hole_card
        return Response(three_person_hole_card(foursome, int(hole)))


class TripleNassauHoleCardView(APIView):
    """GET /api/foursomes/{id}/triple-nassau/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the
    same shape under `triple_nassau_hole`.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.triple_nassau import triple_nassau_hole_card
        return Response(triple_nassau_hole_card(foursome, int(hole)))


class NassauHoleCardView(APIView):
    """GET /api/foursomes/{id}/nassau/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the
    same shape under `nassau_hole`.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.nassau import nassau_hole_card
        return Response(nassau_hole_card(foursome, int(hole)))


class SkinsHoleCardView(APIView):
    """GET /api/foursomes/{id}/skins/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the
    same shape under `skins_hole`.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.skins import skins_hole_card
        return Response(skins_hole_card(foursome, int(hole)))


class MultiSkinsHoleCardView(APIView):
    """GET /api/foursomes/{id}/multi-skins/hole/{hole}/

    One hole's score-entry card for the skins pool the foursome's round
    hosts — the Skins card's shape, over the whole field. The POST that
    saves a score returns it under `multi_skins_hole` when the pool is the
    round's primary game.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.multi_skins import multi_skins_hole_card
        return Response(multi_skins_hole_card(foursome, int(hole)))


class SinglesHoleCardView(APIView):
    """GET /api/foursomes/{id}/singles/hole/{hole}/

    One hole's score-entry card for a Singles Match. The POST that saves a
    score returns the same shape under `singles_hole`.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.nassau import singles_hole_card
        return Response(singles_hole_card(foursome, int(hole)))


class FourballHoleCardView(APIView):
    """GET /api/foursomes/{id}/fourball/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `fourball_hole`, so this is only for a hole the screen opens
    without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.fourball import fourball_hole_card
        return Response(fourball_hole_card(foursome, int(hole)))


class SwatHoleCardView(APIView):
    """GET /api/foursomes/{id}/swat/hole/{hole}/ — the SWAT tray's card."""
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.swat import swat_hole_card
        return Response(swat_hole_card(foursome, int(hole)))


class StablefordHoleCardView(APIView):
    """GET /api/foursomes/{id}/stableford/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `stableford_hole`, so this is only for a hole the screen
    opens without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.stableford import stableford_hole_card
        return Response(stableford_hole_card(foursome, int(hole)))


class MiniSinglesHoleCardView(APIView):
    """GET /api/foursomes/{id}/match-play/hole/{hole}/

    One hole's score-entry card for the Mini Singles bracket. The POST that
    saves a score returns the same shape under `mini_singles_hole`, so this
    is only for a hole the screen opens without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.tournament_match_play import mini_singles_hole_card
        return Response(mini_singles_hole_card(foursome, int(hole)))


class TripleCupHoleCardView(APIView):
    """GET /api/foursomes/{id}/triple-cup/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `triple_cup_hole`, so this is only for a hole the screen opens
    without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.triple_cup import triple_cup_hole_card
        return Response(triple_cup_hole_card(foursome, int(hole)))


class VegasHoleCardView(APIView):
    """GET /api/foursomes/{id}/vegas/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `vegas_hole`, so this is only for a hole the screen opens
    without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.vegas import vegas_hole_card
        return Response(vegas_hole_card(foursome, int(hole)))


class WolfHoleCardView(APIView):
    """GET /api/foursomes/{id}/wolf/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `wolf_hole`, and so does the one that sets the call, so this
    is only for a hole the screen opens without posting either.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.wolf import wolf_hole_card
        return Response(wolf_hole_card(foursome, int(hole)))


class Points531HoleCardView(APIView):
    """GET /api/foursomes/{id}/points-531/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `points_531_hole`, so this is only for a hole the screen opens
    without posting.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.points_531 import points_531_hole_card
        return Response(points_531_hole_card(foursome, int(hole)))


class StrokePlayHoleCardView(APIView):
    """GET /api/foursomes/{id}/stroke-play/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `stroke_play_hole`, so this is only for a hole the screen
    opens without posting — scrolling back, or picking up a round somebody
    else is scoring.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.low_net_round import stroke_play_hole_card
        return Response(stroke_play_hole_card(foursome, int(hole)))


class SixesHoleCardView(APIView):
    """GET /api/foursomes/{id}/sixes/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `sixes_hole`, so this is only for a hole the screen opens
    without posting — scrolling back, or picking up a round somebody else is
    scoring.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.sixes import sixes_hole_card
        return Response(sixes_hole_card(foursome, int(hole)))


# ---------------------------------------------------------------------------
# Points 5-3-1
# ---------------------------------------------------------------------------

class Points531SetupView(APIView):
    """
    POST /api/foursomes/{id}/points_531/setup/
    Body: { "handicap_mode": "net" | "gross" | "strokes_off",
            "net_percent":  0..200 }

    Creates (or replaces) the Points531Game for this foursome, then
    re-runs calculate_points_531 so any hole scores already on file are
    reflected in the first summary the UI fetches.  Safe to call
    repeatedly — setup_points_531 and calculate_points_531 are both
    idempotent.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = Points531SetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from services.points_531 import (
            setup_points_531, calculate_points_531, points_531_summary,
        )
        data = ser.validated_data
        setup_points_531(
            foursome,
            handicap_mode  = data.get('handicap_mode', 'net'),
            net_percent    = data.get('net_percent', 100),
            loss_cap       = data.get('loss_cap'),
            payout_style   = data.get('payout_style', 'per_point'),
            per_point_mode = data.get('per_point_mode', 'average'),
        )
        # Score any pre-existing hole entries right away so the first
        # UI fetch isn't blank.  calculate_points_531 is a no-op if
        # there are no scores yet.
        calculate_points_531(foursome)
        return Response(
            points_531_summary(foursome),
            status=status.HTTP_201_CREATED,
        )


class Points531ResultView(APIView):
    """GET /api/foursomes/{id}/points_531/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.points_531 import points_531_summary
        return Response(points_531_summary(foursome))


# ---------------------------------------------------------------------------
# Honors (side-game-only carry-token points game)
# ---------------------------------------------------------------------------

class HonorsSetupView(APIView):
    """
    POST /api/foursomes/{id}/honors/setup/
    Body: { "handicap_mode": "net" | "gross" | "strokes_off",
            "net_percent":  0..200, "loss_cap": null|number,
            "payout_style": "pool"|"per_point",
            "per_point_mode": "average"|"all"|"first" }

    Creates (or replaces) the HonorsGame for this foursome, then re-runs
    calculate_honors so any hole scores already on file are reflected in
    the first summary the UI fetches.  Both are idempotent.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = HonorsSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from services.honors import (
            setup_honors, calculate_honors, honors_summary,
        )
        data = ser.validated_data
        setup_honors(
            foursome,
            handicap_mode  = data.get('handicap_mode', 'net'),
            net_percent    = data.get('net_percent', 100),
            loss_cap       = data.get('loss_cap'),
            payout_style   = data.get('payout_style', 'per_point'),
            per_point_mode = data.get('per_point_mode', 'average'),
            participant_player_ids = data.get('participant_player_ids', []),
            stake          = data.get('stake'),
        )
        calculate_honors(foursome)
        return Response(
            honors_summary(foursome),
            status=status.HTTP_201_CREATED,
        )


class HonorsResultView(APIView):
    """GET /api/foursomes/{id}/honors/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.honors import honors_summary
        return Response(honors_summary(foursome))


# ---------------------------------------------------------------------------
# Las Vegas
# ---------------------------------------------------------------------------

class VegasSetupView(APIView):
    """
    POST /api/foursomes/{id}/vegas/setup/
    Body: handicap_mode, net_percent, net_max_double_bogey, birdie_mode
    ('flip'|'multiplier'), carryover, loss_cap, team1_player_ids[2],
    team2_player_ids[2]. Idempotent; recalcs any scores already on file.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = VegasSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.vegas import setup_vegas, calculate_vegas, vegas_summary
        setup_vegas(
            foursome,
            team1_ids            = d['team1_player_ids'],
            team2_ids            = d['team2_player_ids'],
            handicap_mode        = d.get('handicap_mode', 'net'),
            net_percent          = d.get('net_percent', 100),
            net_max_double_bogey = d.get('net_max_double_bogey', True),
            birdie_mode          = d.get('birdie_mode', 'flip'),
            carryover            = d.get('carryover', False),
            loss_cap             = d.get('loss_cap'),
        )
        calculate_vegas(foursome)
        return Response(vegas_summary(foursome), status=status.HTTP_201_CREATED)


class VegasResultView(APIView):
    """GET /api/foursomes/{id}/vegas/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.vegas import vegas_summary
        return Response(vegas_summary(foursome))


# ---------------------------------------------------------------------------
# Fourball (2v2 best-ball match play)
# ---------------------------------------------------------------------------

class FourballSetupView(APIView):
    """
    POST /api/foursomes/{id}/fourball/setup/
    Body: team1_player_ids[2], team2_player_ids[2], handicap_mode
    ('net'|'gross'|'strokes_off'), net_percent, bet_amount?. Idempotent;
    recalcs any scores already on file and returns the summary.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = FourballSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.fourball import (
            setup_fourball, calculate_fourball, fourball_summary,
        )
        try:
            setup_fourball(
                foursome,
                team1_ids     = d['team1_player_ids'],
                team2_ids     = d['team2_player_ids'],
                handicap_mode = d.get('handicap_mode', 'net'),
                net_percent   = d.get('net_percent', 100),
                bet_amount    = d.get('bet_amount'),
                ball_format   = d.get('ball_format', 'best_ball'),
                allowance_pct = d.get('allowance_pct'),
                team1_first_tee = d.get('team1_first_tee'),
                team2_first_tee = d.get('team2_first_tee'),
                drive_rule      = d.get('drive_rule', 'none'),
                drives_required = d.get('drives_required', 1),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        calculate_fourball(foursome)
        return Response(fourball_summary(foursome),
                        status=status.HTTP_201_CREATED)


class FourballDriveView(APIView):
    """
    POST /api/foursomes/{id}/fourball/drive/
    Body: team (1|2), hole, player_id (null clears).

    Whose tee shot a side used on a hole, for a two-man scramble's drive
    quota. Never blocks a score. Returns that hole's card, whose `drive`
    block carries the updated tracker.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        try:
            team = int(request.data.get('team'))
            hole = int(request.data.get('hole'))
        except (TypeError, ValueError):
            return Response({'detail': 'team and hole are required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        pid = request.data.get('player_id')
        from services.fourball import (set_drive, fourball_hole_card,
                                       DriveRefused)
        try:
            set_drive(foursome, team, hole, int(pid) if pid is not None else None)
        except DriveRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response({'fourball_hole': fourball_hole_card(foursome, hole)})


class FourballResultView(APIView):
    """GET /api/foursomes/{id}/fourball/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.fourball import fourball_summary
        summary = fourball_summary(foursome)
        if summary is None:
            return Response(
                {'detail': 'No Fourball game set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


# ---------------------------------------------------------------------------
# Skins
# ---------------------------------------------------------------------------

class SkinsSetupView(APIView):
    """
    POST /api/foursomes/{id}/skins/setup/
    Body: {
        "handicap_mode": "net" | "gross" | "strokes_off",
        "net_percent":   0..200,
        "carryover":     true | false,
        "allow_junk":    true | false
    }

    Creates (or replaces) the SkinsGame for this foursome, then
    re-runs calculate_skins so any hole scores already on file are
    reflected in the first summary the UI fetches.  Safe to call
    repeatedly.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SkinsSetupSerializer
        ser = SkinsSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from services.skins import setup_skins, calculate_skins, skins_summary
        from services.spot_types import legacy_default_types
        d = ser.validated_data
        try:
            setup_skins(
                foursome,
                handicap_mode  = d.get('handicap_mode', 'net'),
                net_percent    = d.get('net_percent', 100),
                carryover      = d.get('carryover', True),
                allow_junk     = d.get('allow_junk', False),
                # Same three cases as Spots, and the same reason. ABSENT means a
                # client that has never heard of junk types — the shipped app —
                # and it gets the defaults WITHOUT birdie and eagle, because
                # those are read off the scores and would move money its screens
                # cannot draw. A client that SENDS types can render them.
                junk_types     = (d['junk_types'] if 'junk_types' in d
                                  else legacy_default_types()),
                junk_greenie_carry = d.get('junk_greenie_carry', True),
                junk_birdie_basis  = d.get('junk_birdie_basis', 'gross'),
                junk_net_percent   = d.get('junk_net_percent', 100),
                payout_style   = d.get('payout_style', 'pool'),
                per_point_mode = d.get('per_point_mode', 'first'),
                per_point_rate = d.get('per_point_rate', 0),
                pool_ante      = d.get('pool_ante'),
                loss_cap       = d.get('loss_cap'),
                participant_player_ids = d.get('participant_player_ids', []),
                # Absent means plain skins, which is what the shipped app
                # plays -- these two only move money for a client that asked
                # for them.
                skin_minimum   = d.get('skin_minimum', 'none'),
                birdie_steal   = d.get('birdie_steal', False),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        calculate_skins(foursome)
        return Response(skins_summary(foursome), status=status.HTTP_201_CREATED)


class SkinsResultView(APIView):
    """GET /api/foursomes/{id}/skins/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.skins import skins_summary
        return Response(skins_summary(foursome))


class SkinsJunkView(APIView):
    """
    POST /api/foursomes/{id}/skins/junk/
    Body: {
        "hole_number": 1..18,
        "junk_entries": [{"player_id": N, "junk_count": N}, ...]
    }

    Upserts SkinsPlayerHoleResult rows for the given hole.  Entries
    with junk_count=0 are deleted (so the scorer can zero out a
    mistake without leaving orphan rows).  Returns the updated summary.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SkinsJunkSerializer
        ser = SkinsJunkSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from games.models import SkinsGame, SkinsPlayerHoleResult
        try:
            game = foursome.skins_game
        except SkinsGame.DoesNotExist:
            return Response(
                {'detail': 'Skins game not set up for this foursome.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        from services.skins import skins_summary, tally_skins_junk
        tally_skins_junk(
            foursome,
            hole_number=ser.validated_data['hole_number'],
            entries=ser.validated_data['junk_entries'],
        )
        return Response(skins_summary(foursome))


class SkinsGreenieView(APIView):
    """
    POST   /api/foursomes/{id}/skins/greenie/
      Body: {"hole_number": 1..18, "player_id": N | null}
      `null` is **Nobody**, which is what rolls the carry to the next par 3.

    DELETE /api/foursomes/{id}/skins/greenie/
      Body: {"hole_number": 1..18} — back to UNDECIDED, which is not the
      same as Nobody: an undecided hole adds nothing to the next one.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SkinsGreenieSerializer
        ser = SkinsGreenieSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from games.models import SkinsGame
        from services.skins import pick_skins_greenie, skins_summary
        try:
            pick_skins_greenie(foursome,
                               hole_number=ser.validated_data['hole_number'],
                               player_id=ser.validated_data.get('player_id'))
        except SkinsGame.DoesNotExist:
            return Response(
                {'detail': 'Skins game not set up for this foursome.'},
                status=status.HTTP_400_BAD_REQUEST)
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(skins_summary(foursome))

    def delete(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        hole = request.data.get('hole_number')
        if not isinstance(hole, int) or not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1-18.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from games.models import SkinsGame
        from services.skins import clear_skins_greenie, skins_summary
        try:
            clear_skins_greenie(foursome, hole_number=hole)
        except SkinsGame.DoesNotExist:
            return Response(
                {'detail': 'Skins game not set up for this foursome.'},
                status=status.HTTP_400_BAD_REQUEST)
        return Response(skins_summary(foursome))


# ---------------------------------------------------------------------------
# Spots (capture add-on — separate pot, tallied like junk)
# ---------------------------------------------------------------------------

class SpotsSetupView(APIView):
    """
    POST /api/foursomes/{id}/spots/setup/
    Body: {"bet_unit": "1.00"?, "payout_style": "pay_around"|"pool"}
    Creates (or replaces) the SpotsGame. Safe to call repeatedly.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        if 'poker_golf' in (foursome.round.active_games or []):
            return Response(
                {'detail': 'Spots cannot be played with Poker Golf — turn '
                           'Poker Golf off first.'},
                status=status.HTTP_400_BAD_REQUEST)
        from api.serializers import SpotsSetupSerializer
        ser = SpotsSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.spots import (legacy_default_types, setup_spots,
                                    spots_summary)
        d = ser.validated_data
        try:
            setup_spots(
                foursome,
                bet_unit       = d.get('bet_unit'),
                payout_style   = d.get('payout_style', 'per_point'),
                per_point_mode = d.get('per_point_mode', 'all'),
                loss_cap       = d.get('loss_cap'),
                # Three cases, and they are genuinely different.
                #   present       — the TD's own picks.
                #   EMPTY list    — refused by the service; a game with
                #                   nothing in play can only pay nobody. So
                #                   `d.get('types')` is wrong here, since it
                #                   would turn [] into None.
                #   absent        — a client that has never heard of types,
                #                   i.e. the shipped app. It gets the
                #                   defaults WITHOUT birdie and eagle: those
                #                   are read off the scores, and paying for a
                #                   spot the caller cannot draw moves money
                #                   for a reason nobody on that screen can
                #                   see. **This is what makes the window
                #                   between this deploy and the app release
                #                   safe** rather than merely known.
                types          = (d['types'] if 'types' in d
                                  else legacy_default_types()),
                greenie_carry  = d.get('greenie_carry', True),
                birdie_basis   = d.get('birdie_basis', 'gross'),
                net_percent    = d.get('net_percent', 100),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(spots_summary(foursome), status=status.HTTP_201_CREATED)


class SpotsResultView(APIView):
    """GET /api/foursomes/{id}/spots/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.spots import spots_summary
        return Response(spots_summary(foursome))


class SpotsTallyView(APIView):
    """
    POST /api/foursomes/{id}/spots/tally/
    Body: {"hole_number": 1..18,
           "entries": [{"player_id": N, "types": ["sandy", "chippy"]}, ...]}

    Sets which types each named golfer ticked on one hole. The list is the
    whole truth for that golfer on that hole, so an empty one clears him;
    golfers not named are untouched.

    **The shape changed on 15 Oct 2026** — it was `{"player_id": N,
    "count": N}`. Nothing was lost: zero Spots games existed anywhere, so
    there was no data and no client posting counts in anger.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SpotsTallySerializer
        ser = SpotsTallySerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        # No pre-check for an existing SpotsGame: tally_spots auto-creates it with
        # defaults on the first tally, so recording a spot on a Spots side game
        # that was added but never explicitly configured just works (the hub's
        # "Edit Spots" tunes stake/payout later).
        from services.spots import tally_spots, spots_summary
        tally_spots(
            foursome,
            hole_number=ser.validated_data['hole_number'],
            entries=ser.validated_data['entries'],
        )
        return Response(spots_summary(foursome))


class SpotsGreenieView(APIView):
    """
    POST   /api/foursomes/{id}/spots/greenie/
      Body: {"hole_number": 1..18, "player_id": N | null}
      `null` is **Nobody**, which is what rolls the carry to the next par 3.

    DELETE /api/foursomes/{id}/spots/greenie/
      Body: {"hole_number": 1..18} — back to UNDECIDED, which is not the
      same as Nobody: an undecided hole adds nothing to the next one.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SpotsGreenieSerializer
        ser = SpotsGreenieSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.spots import pick_greenie, spots_summary
        try:
            pick_greenie(foursome,
                         hole_number=ser.validated_data['hole_number'],
                         player_id=ser.validated_data.get('player_id'))
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(spots_summary(foursome))

    def delete(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        hole = request.data.get('hole_number')
        if not isinstance(hole, int) or not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1-18.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from services.spots import clear_greenie, spots_summary
        clear_greenie(foursome, hole_number=hole)
        return Response(spots_summary(foursome))


# ---------------------------------------------------------------------------
# Poker Golf (Spots that deal playing cards — one foursome, never with Spots)
# ---------------------------------------------------------------------------

class ScotchSetupView(APIView):
    """POST /api/foursomes/{id}/six-point-scotch/setup/ — create or update.
    The sides are fixed once a score is in; everything else stays editable."""

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import ScotchSetupSerializer
        ser = ScotchSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from services.six_point_scotch import (
            scotch_summary, setup_six_point_scotch)
        try:
            setup_six_point_scotch(
                foursome, d['side1_ids'], d['side2_ids'],
                handicap_mode=d['handicap_mode'],
                net_percent=d['net_percent'], umby=d['umby'],
                stake=d['stake'], press_mode=d['press_mode'],
                auto_press_at=d['auto_press_at'], twist=d['twist'])
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        rnd = foursome.round
        if 'six_point_scotch' not in (rnd.active_games or []):
            rnd.active_games = list(rnd.active_games or []) + ['six_point_scotch']
            rnd.save(update_fields=['active_games'])
        return Response(scotch_summary(foursome),
                        status=status.HTTP_201_CREATED)


class ScotchResultView(APIView):
    """GET /api/foursomes/{id}/six-point-scotch/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.six_point_scotch import scotch_summary
        s = scotch_summary(foursome)
        return Response(s if s is not None else {})


class ScotchHoleCardView(APIView):
    """GET /api/foursomes/{id}/six-point-scotch/hole/{hole}/"""
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.six_point_scotch import scotch_hole_card
        return Response(scotch_hole_card(foursome, int(hole)))


def _scotch_answer(foursome, hole):
    """What a closest / press call hands back: the card for the hole (the tray
    must not cost a second request) and the match."""
    from services.six_point_scotch import scotch_hole_card, scotch_summary
    return {'six_point_scotch_hole': scotch_hole_card(foursome, int(hole)),
            'summary': scotch_summary(foursome)}


class ScotchClosestView(APIView):
    """POST   …/six-point-scotch/closest/ {hole_number, player_id|nobody}
    DELETE …/six-point-scotch/closest/ {hole_number} — back to unanswered."""

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import ScotchClosestSerializer
        ser = ScotchClosestSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from services.six_point_scotch import ScotchRefused, pick_closest
        try:
            pick_closest(foursome, d['hole_number'], d.get('player_id'),
                         nobody=d['nobody'])
        except ScotchRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(_scotch_answer(foursome, d['hole_number']))

    def delete(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        hole = request.data.get('hole_number')
        if not isinstance(hole, int) or not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1-18.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from services.six_point_scotch import ScotchRefused, clear_closest
        try:
            clear_closest(foursome, hole)
        except ScotchRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(_scotch_answer(foursome, hole))


class ScotchPressView(APIView):
    """POST   …/six-point-scotch/press/ {side, hole_number} — press by hand.
    DELETE …/six-point-scotch/press/ {side, hole_number} — take it back."""

    def _go(self, request, pk, fn):
        foursome = foursome_for_scorer(request.user, pk)
        side = request.data.get('side')
        hole = request.data.get('hole_number') or 1
        if side not in (1, 2):
            return Response({'detail': 'side must be 1 or 2.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from services import six_point_scotch as sps
        try:
            getattr(sps, fn)(foursome, side)
        except sps.ScotchRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(_scotch_answer(foursome, hole))

    def post(self, request, pk):
        return self._go(request, pk, 'call_press')

    def delete(self, request, pk):
        return self._go(request, pk, 'take_back_press')


class ScotchTwistView(APIView):
    """POST …/six-point-scotch/twist/ {hole_number, level} — level 0 none,
    1 twist (×2, the trailing side), 2 re-twist (×4, the leading side)."""

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        hole = request.data.get('hole_number')
        if not isinstance(hole, int):
            return Response({'detail': 'hole_number is required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from services import six_point_scotch as sps
        try:
            sps.set_twist(foursome, hole, request.data.get('level'))
        except sps.ScotchRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(_scotch_answer(foursome, hole))


class WolfHammerSetupView(APIView):
    """GET/POST /api/foursomes/{id}/wolf-hammer/setup/ — the Wolf order is
    fixed once a score is in; the rest stays editable."""

    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.wolf_hammer import DEFAULT_JUNK, JUNK
        game = getattr(foursome, 'wolf_hammer_game', None) \
            if hasattr(foursome, 'wolf_hammer_game') else None
        return Response({
            'configured': game is not None,
            'order': list(game.order) if game else [],
            'dot_value': float(game.dot_value) if game else 1.0,
            'handicap_mode': game.handicap_mode if game else 'strokes_off',
            'net_percent': game.net_percent if game else 100,
            'junk': list(game.junk) if game else DEFAULT_JUNK,
            'catalogue': [{'slug': s, 'label': n, 'kind': k, 'rule': r,
                           'default': d} for s, n, k, r, d in JUNK],
        })

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import WolfHammerSetupSerializer
        ser = WolfHammerSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from services.wolf_hammer import setup_wolf_hammer, wolf_hammer_summary
        try:
            setup_wolf_hammer(
                foursome, d['order'], dot_value=d['dot_value'],
                handicap_mode=d['handicap_mode'],
                net_percent=d['net_percent'], junk=d.get('junk'))
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        rnd = foursome.round
        if 'wolf_hammer' not in (rnd.active_games or []):
            rnd.active_games = list(rnd.active_games or []) + ['wolf_hammer']
            rnd.save(update_fields=['active_games'])
        return Response(wolf_hammer_summary(foursome),
                        status=status.HTTP_201_CREATED)


class WolfHammerResultView(APIView):
    """GET /api/foursomes/{id}/wolf-hammer/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.wolf_hammer import wolf_hammer_summary
        s = wolf_hammer_summary(foursome)
        return Response(s if s is not None else {})


class WolfHammerHoleCardView(APIView):
    """GET /api/foursomes/{id}/wolf-hammer/hole/{hole}/"""
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.wolf_hammer import wolf_hammer_hole_card
        return Response(wolf_hammer_hole_card(foursome, int(hole)))


def _wolf_hammer_answer(foursome, hole):
    """What a call / hammer / junk write hands back: the card for the hole
    (the tray must not cost a second request) and the board."""
    from services.wolf_hammer import wolf_hammer_hole_card, wolf_hammer_summary
    return {'wolf_hammer_hole': wolf_hammer_hole_card(foursome, int(hole)),
            'summary': wolf_hammer_summary(foursome)}


class _WolfHammerWrite(APIView):
    """One endpoint shape: resolve the foursome, run `act`, answer with the
    card. A refusal is a 400 whose `detail` is the sentence to show."""

    def act(self, foursome, hole, data):
        raise NotImplementedError

    def _go(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        hole = request.data.get('hole_number')
        if not isinstance(hole, int) or not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1-18.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from services.wolf_hammer import WolfHammerRefused
        try:
            self.act(foursome, hole, request.data)
        except WolfHammerRefused as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(_wolf_hammer_answer(foursome, hole))


class WolfHammerCallView(_WolfHammerWrite):
    """POST …/wolf-hammer/call/ {hole_number, call, partner_id?}"""
    def act(self, foursome, hole, data):
        from services.wolf_hammer import set_call
        set_call(foursome, hole, data.get('call') or '',
                 data.get('partner_id'))

    def post(self, request, pk):
        return self._go(request, pk)


class WolfHammerDotView(_WolfHammerWrite):
    """POST …/wolf-hammer/dot/ {hole_number, mult} — the late dot (16-18)."""
    def act(self, foursome, hole, data):
        from services.wolf_hammer import set_late_mult
        set_late_mult(foursome, hole, data.get('mult'))

    def post(self, request, pk):
        return self._go(request, pk)


class WolfHammerHammerView(_WolfHammerWrite):
    """POST   …/wolf-hammer/hammer/ {hole_number, answer, first_thrower?}
    DELETE …/wolf-hammer/hammer/ {hole_number} — undo the last press."""
    undo = False

    def act(self, foursome, hole, data):
        from services.wolf_hammer import hammer_answer, hammer_undo
        if self.undo:
            hammer_undo(foursome, hole)
        else:
            hammer_answer(foursome, hole, data.get('answer'),
                          data.get('first_thrower'))

    def post(self, request, pk):
        return self._go(request, pk)

    def delete(self, request, pk):
        self.undo = True
        return self._go(request, pk)


class WolfHammerJunkView(_WolfHammerWrite):
    """POST …/wolf-hammer/junk/ {hole_number, player_id, kinds} — the whole
    truth of one golfer's ticked junk on the hole."""
    def act(self, foursome, hole, data):
        from services.wolf_hammer import WolfHammerRefused, tick_junk
        pid = data.get('player_id')
        if not isinstance(pid, int):
            raise WolfHammerRefused('player_id is required.')
        tick_junk(foursome, hole, pid, data.get('kinds') or [])

    def post(self, request, pk):
        return self._go(request, pk)


class PokerGolfSetupView(APIView):
    """POST /api/foursomes/{id}/poker-golf/setup/ — create or update.

    The stored seed survives an update, so editing the ante does not redeal.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import PokerGolfSetupSerializer
        ser = PokerGolfSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from services.poker_golf import (PokerGolfExcluded, poker_golf_summary,
                                         setup_poker_golf)
        try:
            setup_poker_golf(
                foursome, ante=d['ante'], penalty=d['penalty'],
                types=d.get('types'), birdie_basis=d['birdie_basis'],
                net_percent=d['net_percent'])
        except (PokerGolfExcluded, ValueError) as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(poker_golf_summary(foursome),
                        status=status.HTTP_201_CREATED)


class PokerGolfResultView(APIView):
    """GET /api/foursomes/{id}/poker-golf/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.poker_golf import poker_golf_summary
        return Response(poker_golf_summary(foursome))


class PokerGolfTickView(APIView):
    """POST /api/foursomes/{id}/poker-golf/tick/ — the sheet's Done."""
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import PokerGolfTickSerializer
        ser = PokerGolfTickSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.poker_golf import poker_golf_summary, tally_ticks
        try:
            tally_ticks(foursome, ser.validated_data['hole_number'],
                        ser.validated_data['entries'])
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(poker_golf_summary(foursome))


class PokerGolfGreenieView(APIView):
    """POST/DELETE /api/foursomes/{id}/poker-golf/greenie/ — no carry."""
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import PokerGolfGreenieSerializer
        ser = PokerGolfGreenieSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.poker_golf import pick_greenie, poker_golf_summary
        try:
            pick_greenie(foursome, ser.validated_data['hole_number'],
                         ser.validated_data.get('player_id'))
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(poker_golf_summary(foursome))

    def delete(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        hole = request.data.get('hole_number')
        if not isinstance(hole, int) or not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1-18.'},
                            status=status.HTTP_400_BAD_REQUEST)
        from services.poker_golf import clear_greenie, poker_golf_summary
        clear_greenie(foursome, hole)
        return Response(poker_golf_summary(foursome))


# ---------------------------------------------------------------------------
# Wolf
# ---------------------------------------------------------------------------

class WolfSetupView(APIView):
    """
    POST /api/foursomes/{id}/wolf/setup/
    Body: {
        "handicap_mode": "net"|"gross"|"strokes_off", "net_percent": 0..200,
        "wolf_order": [player_id, ...],
        "lone_wolf_points": 3, "blind_wolf_points": 6, "team_win_points": 1,
        "wolf_loses_ties": false, "non_wolf_bonus": false,
        "last_place_wolf_1718": true
    }

    Creates (or replaces) the Wolf game, then runs calculate_wolf so any
    scores/decisions already on file are reflected in the first summary.
    Idempotent.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import WolfSetupSerializer
        ser = WolfSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.wolf import setup_wolf, calculate_wolf, wolf_summary
        setup_wolf(
            foursome,
            handicap_mode        = d.get('handicap_mode', 'net'),
            net_percent          = d.get('net_percent', 100),
            wolf_order           = d.get('wolf_order') or [],
            lone_wolf_points     = d.get('lone_wolf_points', 3),
            blind_wolf_points    = d.get('blind_wolf_points', 6),
            team_win_points      = d.get('team_win_points', 1),
            wolf_loses_ties       = d.get('wolf_loses_ties', False),
            non_wolf_bonus        = d.get('non_wolf_bonus', False),
            last_place_wolf_1718  = d.get('last_place_wolf_1718', True),
            require_lone_or_blind = d.get('require_lone_or_blind', False),
            loss_cap              = d.get('loss_cap'),
        )
        calculate_wolf(foursome)
        return Response(wolf_summary(foursome), status=status.HTTP_201_CREATED)


class WolfResultView(APIView):
    """GET /api/foursomes/{id}/wolf/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.wolf import wolf_summary
        return Response(wolf_summary(foursome))


class WolfOrderView(APIView):
    """
    POST /api/foursomes/{id}/wolf/order/
    Body: { "wolf_order": [player_id, ...] }

    Updates only the rotation order (decisions/results survive).  Returns
    the refreshed summary.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import WolfOrderSerializer
        ser = WolfOrderSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from games.models import WolfGame
        try:
            foursome.wolf_game
        except WolfGame.DoesNotExist:
            return Response(
                {'detail': 'Wolf game not set up for this foursome.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        from services.wolf import (
            set_wolf_order, wolf_summary, WolfOrderLocked,
        )
        try:
            set_wolf_order(foursome, ser.validated_data['wolf_order'])
        except WolfOrderLocked as e:
            return Response(
                {'detail': e.message},
                status=status.HTTP_400_BAD_REQUEST,
            )
        return Response(wolf_summary(foursome))


class WolfDecisionView(APIView):
    """
    POST /api/foursomes/{id}/wolf/decision/
    Body: { "hole_number": 1..18, "decision": "partner"|"lone"|"blind"|"pending",
            "partner_id": <player_id, only for 'partner'> }

    Upserts the Wolf's decision for a hole, re-runs calculate_wolf, and
    returns the refreshed summary.  'pending' clears a previously-set
    decision.  A partner pick is validated against the resolved Wolf for
    that hole (must be a different real player; 4-player games only).
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import WolfDecisionSerializer
        ser = WolfDecisionSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from games.models import WolfGame, WolfHoleDecision
        try:
            game = foursome.wolf_game
        except WolfGame.DoesNotExist:
            return Response(
                {'detail': 'Wolf game not set up for this foursome.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        hole      = d['hole_number']
        decision  = d['decision']
        partner_id = d.get('partner_id')

        from services.wolf import (
            resolve_wolf_for_hole, partner_locked_for_hole,
            calculate_wolf, wolf_summary, _real_members,
        )
        real_ids = [m.player_id for m in _real_members(foursome)]

        if decision == 'partner':
            if len(real_ids) != 4:
                return Response(
                    {'detail': 'Partner picks are only allowed in 4-player Wolf.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            wolf = resolve_wolf_for_hole(foursome, hole)
            if partner_id not in real_ids or partner_id == wolf:
                return Response(
                    {'detail': 'Partner must be a real player other than the Wolf.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            if partner_locked_for_hole(foursome, hole):
                return Response(
                    {'detail': 'This is the Wolf’s last turn in the first 16 holes '
                               'and they must go Lone or Blind.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )

        if decision == 'pending':
            WolfHoleDecision.objects.filter(game=game, hole_number=hole).delete()
        else:
            WolfHoleDecision.objects.update_or_create(
                game=game, hole_number=hole,
                defaults={
                    'decision'  : decision,
                    'partner_id': partner_id if decision == 'partner' else None,
                },
            )

        calculate_wolf(foursome)
        # **The card comes back with the call**, because setting one is what
        # settles the hole: the sides, the points and the standing all move,
        # and a second request for them only makes the group wait for figures
        # the server has just computed. Same bargain the save makes.
        from services.wolf import wolf_hole_card
        payload = wolf_summary(foursome)
        try:
            card = wolf_hole_card(foursome, hole)
            if card:
                payload = {**payload, 'wolf_hole': card}
        except Exception:        # pragma: no cover - a read-out must not
            logger.exception(   # fail a call that was saved
                'wolf hole card failed for foursome %s hole %s',
                foursome.id, hole)
        return Response(payload)


# ---------------------------------------------------------------------------
# Rabbit
# ---------------------------------------------------------------------------

class RabbitSetupView(APIView):
    """
    POST /api/foursomes/{id}/rabbit/setup/
    Body: { "handicap_mode": "net"|"gross"|"strokes_off", "net_percent": 0..200,
            "accumulate": true|false, "num_segments": 1|2|3 }

    Creates (or replaces) the Rabbit game, then runs calculate_rabbit so any
    scores already on file are reflected in the first summary.  Idempotent.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import RabbitSetupSerializer
        ser = RabbitSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.rabbit import setup_rabbit, calculate_rabbit, rabbit_summary
        setup_rabbit(
            foursome,
            handicap_mode       = d.get('handicap_mode', 'net'),
            net_percent         = d.get('net_percent', 100),
            accumulate          = d.get('accumulate', True),
            num_segments        = d.get('num_segments', 1),
            handicap_allocation = d.get('handicap_allocation', 'full_round'),
            extra_rabbits       = d.get('extra_rabbits', False),
            carry               = d.get('carry', False),
        )
        calculate_rabbit(foursome)
        return Response(rabbit_summary(foursome), status=status.HTTP_201_CREATED)


class RabbitResultView(APIView):
    """GET /api/foursomes/{id}/rabbit/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.rabbit import rabbit_summary
        return Response(rabbit_summary(foursome))


# ---------------------------------------------------------------------------
# Survivor
# ---------------------------------------------------------------------------

class BankerSetupView(APIView):
    """
    POST /api/foursomes/{id}/banker/setup/

    Creates or reconfigures the game and opens the first hole. Idempotent —
    nothing about a RESULT is stored, so a re-setup re-scores rather than
    double-counting.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import BankerSetupSerializer
        ser = BankerSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        real = [m for m in foursome.memberships.select_related('player').all()
                if not m.player.is_phantom]
        if len(real) < 3:
            return Response(
                {'detail': 'Banker needs at least three golfers — one banking '
                           'and somebody to bet against him.'},
                status=status.HTTP_400_BAD_REQUEST)
        if d['first_banker_id'] not in {m.player_id for m in real}:
            return Response({'detail': 'The first banker has to be in this '
                                       'group.'},
                            status=status.HTTP_400_BAD_REQUEST)

        from services.banker import (BankerSetupLocked, setup_banker,
                                     banker_summary)
        try:
            setup_banker(
                foursome,
                first_banker_id  = d['first_banker_id'],
                min_bet          = d.get('min_bet', 5),
                max_bet          = d.get('max_bet', 50),
                handicap_mode    = d.get('handicap_mode', 'strokes_off'),
                net_percent      = d.get('net_percent', 100),
                rotation_rule    = d.get('rotation_rule', 'ask'),
                allow_player_double = d.get('allow_player_double', True),
                allow_counter       = d.get('allow_counter', True),
                par3_triples        = d.get('par3_triples', True),
                birdie_bonus        = d.get('birdie_bonus', True),
                loss_caps        = d.get('loss_caps'),
                hole_cap_enabled = d.get('hole_cap_enabled', False),
                hole_cap_amount  = d.get('hole_cap_amount'),
            )
        except BankerSetupLocked as e:
            # Who banks and what the strokes are were priced into every bet
            # already struck. The wager band, doubles and caps still move —
            # they govern holes nobody has bet on yet.
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        except ValueError as e:
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(banker_summary(foursome),
                        status=status.HTTP_201_CREATED)


class BankerResultView(APIView):
    """GET /api/foursomes/{id}/banker/ — the hole in play, the ledger, the
    money."""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.banker import banker_summary
        summary = banker_summary(foursome)
        if summary is None:
            return Response({'detail': 'No Banker game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        return Response(summary)


class BankerHoleView(APIView):
    """
    POST /api/foursomes/{id}/banker/hole/

    One declaration on the hole in play — the maximum, the bets, the lock, a
    double, the counter. **The service owns the sequence**, so the rules hold
    however the call arrives and not only when the UI behaves: no bet before a
    maximum, no bet outside the band, nothing above the lock moving afterwards,
    and no double once the first score is in.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import BankerHoleSerializer
        ser = BankerHoleSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        hole = d['hole_number']

        from services.banker import (BankerLocked, banker_summary, lock_bets,
                                     place_bet, set_counter, set_double,
                                     set_hole_max)
        try:
            if d.get('max_bet') is not None:
                set_hole_max(foursome, hole, d['max_bet'])
            for row in d.get('bets') or []:
                place_bet(foursome, hole, int(row['player_id']),
                          row['amount'])
            if d.get('double') is not None:
                set_double(foursome, hole, d['double'], True)
            if d.get('undouble') is not None:
                set_double(foursome, hole, d['undouble'], False)
            if d.get('counter') is not None:
                set_counter(foursome, hole, d['counter'])
            if d.get('lock'):
                lock_bets(foursome, hole)
        except BankerLocked as e:
            # 409, not 400: the request was well formed and arrived too late.
            return Response({'detail': str(e)},
                            status=status.HTTP_409_CONFLICT)
        except (ValueError, KeyError, TypeError) as e:
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        except ObjectDoesNotExist:
            return Response({'detail': 'No Banker game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        # The money on this hole just moved without a score being posted, so
        # the lock screen has to hear about it here — see `_push_lock_screen`.
        _push_lock_screen(foursome.round)
        return Response(banker_summary(foursome))


class BankerAdvanceView(APIView):
    """
    POST /api/foursomes/{id}/banker/advance/

    Opens the next hole. On a tie for the low net this is where the group's
    answer arrives — the app asks rather than guessing, because the traditional
    tiebreak is who holed out first and no phone saw the balls drop.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import BankerAdvanceSerializer
        ser = BankerAdvanceSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.banker import banker_summary, open_next_hole
        try:
            open_next_hole(foursome, d['after_hole'],
                           banker_id  = d.get('banker_id'),
                           tie_reason = d.get('tie_reason') or '')
        except ValueError as e:
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        except ObjectDoesNotExist:
            return Response({'detail': 'No Banker game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        # A new hole means a new banker, which is the card's headline fact.
        _push_lock_screen(foursome.round)
        return Response(banker_summary(foursome), status=status.HTTP_201_CREATED)


class BankerSettlementView(APIView):
    """GET /api/foursomes/{id}/banker/settlement/ — the receipts.

    Unlike every other game in the set, Banker's debts really ARE pairwise:
    every bet was one named golfer against one named golfer for an agreed
    number, so the app can honestly itemise rather than only netting.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.banker import banker_settlement
        out = banker_settlement(foursome)
        if out is None:
            return Response({'detail': 'No Banker game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        return Response(out)


class SequoyaThreesSetupView(APIView):
    """
    POST /api/foursomes/{id}/sequoya-threes/setup/
    Body: { "side1_player_ids": [id, id], "handicap_mode", "net_percent",
            "bet_amount", "press_mode" }

    Creates or replaces the game. Idempotent — every bet result is derived from
    the scores on file, so a re-setup re-scores rather than double-counting.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SequoyaThreesSetupSerializer
        ser = SequoyaThreesSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        real = [m for m in foursome.memberships.select_related('player').all()
                if not m.player.is_phantom]
        if len(real) != 4:
            return Response(
                {'detail': 'Sequoya 3s needs exactly four golfers — six 2v2 '
                           'matches have no other shape.'},
                status=status.HTTP_400_BAD_REQUEST)
        ids = {m.player_id for m in real}
        if not set(d['side1_player_ids']) <= ids:
            return Response(
                {'detail': 'Match 1 must pair two golfers from this group.'},
                status=status.HTTP_400_BAD_REQUEST)

        from services.sequoya_threes import (SequoyaLocked,
                                             setup_sequoya_threes,
                                             sequoya_threes_summary)
        try:
            setup_sequoya_threes(
                foursome, d['side1_player_ids'],
                handicap_mode = d.get('handicap_mode', 'net'),
                net_percent   = d.get('net_percent', 100),
                bet_amount    = d.get('bet_amount', 5),
                press_mode    = d.get('press_mode', 'auto'),
            )
        except SequoyaLocked as exc:
            # The pairing is locked past the edit ceiling — every match is
            # derived from it, so a redraw re-decides the settled ones too.
            # Settings-only saves still go through.
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(sequoya_threes_summary(foursome),
                        status=status.HTTP_201_CREATED)


class SequoyaThreesResultView(APIView):
    """GET /api/foursomes/{id}/sequoya-threes/ — the six matches and the money."""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.sequoya_threes import sequoya_threes_summary
        summary = sequoya_threes_summary(foursome)
        if summary is None:
            return Response({'detail': 'No Sequoya 3s game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        return Response(summary)


class SequoyaThreesPressView(APIView):
    """
    POST /api/foursomes/{id}/sequoya-threes/press/

    A press called by hand. The service owns the rules — trailing side only,
    from the second hole of a match, one per match, opening on the NEXT hole —
    so they hold however the call arrives, not only when the UI behaves.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SequoyaThreesPressSerializer
        ser = SequoyaThreesPressSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.sequoya_threes import (call_press,
                                             sequoya_threes_summary)
        try:
            call_press(foursome,
                       match_index  = d['match_index'],
                       side         = d['side'],
                       called_by_id = d.get('called_by_id'),
                       current_hole = d['current_hole'])
        except ValueError as e:
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        except ObjectDoesNotExist:
            return Response({'detail': 'No Sequoya 3s game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        # The card rides back with the summary: calling a press is the other
        # thing that changes what this hole's tray reads, and a second
        # request for it is a button that stays up after it was pressed.
        from services.sequoya_threes import sequoya_hole_card
        return Response({**sequoya_threes_summary(foursome),
                         'sequoya_hole': sequoya_hole_card(
                             foursome, d['current_hole'])},
                        status=status.HTTP_201_CREATED)


class SequoyaThreesHoleCardView(APIView):
    """GET /api/foursomes/{id}/sequoya-threes/hole/{hole}/

    One hole's score-entry card. The POST that saves a score returns the same
    shape under `sequoya_hole`, and so does the one that calls a press, so
    this is only for a hole the screen opens without posting either.
    """
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.sequoya_threes import sequoya_hole_card
        return Response(sequoya_hole_card(foursome, int(hole)))


class SequoyaThreesSettlementView(APIView):
    """
    GET /api/foursomes/{id}/sequoya-threes/settlement/

    The four nets, the fewest handovers that clear them, and one receipt per
    golfer. 404 when the game is not set up — an invented empty settlement is
    worse than saying there is nothing to settle.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.sequoya_threes import sequoya_threes_settlement
        payload = sequoya_threes_settlement(foursome)
        if payload is None:
            return Response({'detail': 'No Sequoya 3s game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        return Response(payload)


class SequoyaThreesPressRemoveView(APIView):
    """
    POST /api/foursomes/{id}/sequoya-threes/press/remove/

    Take back a hand-called press. A POST rather than a DELETE because the
    caller needs the recomputed summary back — the banner has to stop showing
    a bet that no longer exists.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        try:
            match_index = int(request.data.get('match_index'))
        except (TypeError, ValueError):
            return Response({'detail': 'match_index is required.'},
                            status=status.HTTP_400_BAD_REQUEST)

        from services.sequoya_threes import (remove_press,
                                             sequoya_threes_summary)
        try:
            remove_press(foursome, match_index=match_index)
        except ValueError as e:
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        except ObjectDoesNotExist:
            return Response({'detail': 'No Sequoya 3s game set up.'},
                            status=status.HTTP_404_NOT_FOUND)
        return Response(sequoya_threes_summary(foursome))


class SurvivorSetupView(APIView):
    """
    POST /api/foursomes/{id}/survivor/setup/
    Body: { "handicap_mode": "net"|"gross"|"strokes_off", "net_percent": 0..200,
            "zombie_option": true|false }

    Creates (or replaces) the Survivor game, then runs calculate_survivor so
    any scores already on file are reflected in the first summary.  Idempotent.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import SurvivorSetupSerializer
        ser = SurvivorSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.survivor import (
            setup_survivor, calculate_survivor, survivor_summary)
        setup_survivor(
            foursome,
            handicap_mode = d.get('handicap_mode', 'net'),
            net_percent   = d.get('net_percent', 100),
            zombie_option = d.get('zombie_option', True),
        )
        calculate_survivor(foursome)
        return Response(survivor_summary(foursome), status=status.HTTP_201_CREATED)


class SurvivorResultView(APIView):
    """GET /api/foursomes/{id}/survivor/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.survivor import survivor_summary
        return Response(survivor_summary(foursome))


# ---------------------------------------------------------------------------
# Triple Cup (One-Round Ryder Cup)
# ---------------------------------------------------------------------------

class TripleCupSetupView(APIView):
    """
    POST /api/foursomes/{id}/triple-cup/setup/
    Body: {
        "team1_player_ids": [pk, ...],   # 1 or 2 entries
        "team2_player_ids": [pk, ...],   # 1 or 2 entries
        "handicap_mode":      "net" | "gross" | "strokes_off",
        "net_percent":        0..200,
        "alt_shot_low_pct":   0..100,    # default 50 (USGA)
        "alt_shot_high_pct":  0..100,    # default 50 (USGA)
        "phantom_score_mode": "net_par" | "net_bogey"
    }

    Creates (or replaces) the TripleCupGame for this foursome and re-runs
    calculate_triple_cup so the first summary the UI fetches already
    reflects any hole scores already on file.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import TripleCupSetupSerializer
        ser = TripleCupSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.triple_cup import (
            setup_triple_cup, calculate_triple_cup, triple_cup_summary,
        )
        try:
            setup_triple_cup(
                foursome,
                team1_ids                  = d['team1_player_ids'],
                team2_ids                  = d['team2_player_ids'],
                handicap_mode              = d.get('handicap_mode', 'net'),
                net_percent                = d.get('net_percent', 100),
                fourball_percent           = d.get('fourball_percent'),
                singles_percent            = d.get('singles_percent'),
                alt_shot_low_pct           = d.get('alt_shot_low_pct', 50),
                alt_shot_high_pct          = d.get('alt_shot_high_pct', 50),
                foursomes_first            = d.get('foursomes_first', False),
                foursomes_team1_first_tee  = d.get('foursomes_team1_first_tee'),
                foursomes_team2_first_tee  = d.get('foursomes_team2_first_tee'),
            )
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        calculate_triple_cup(foursome)
        # `with_cup` on the CLIENT-facing responses only — see
        # `triple_cup_summary`, whose cup block would otherwise recurse
        # through `cup_standings_summary` and back.
        return Response(triple_cup_summary(foursome, with_cup=True),
                        status=status.HTTP_201_CREATED)


class TripleCupResultView(APIView):
    """GET /api/foursomes/{id}/triple-cup/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.triple_cup import triple_cup_summary
        summary = triple_cup_summary(foursome, with_cup=True)
        if summary is None:
            return Response(
                {'detail': 'No Triple Cup game set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


class TripleCupFoursomesTeeOffView(APIView):
    """
    POST /api/foursomes/{id}/triple-cup/foursomes-tee-off/
    Body: { "team1_first_tee": <player_id|null>,
            "team2_first_tee": <player_id|null> }

    Sets (or clears) the alt-shot first-tee-off player on the
    foursomes match.  Used by the score-entry prompt that fires on
    hole 7 when the team hasn't decided yet — which is the cup
    convention (matches set in advance, tee-off decided on the
    first alt-shot hole).
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from games.models import TripleCupGame, TripleCupMatch

        try:
            game = foursome.triple_cup_game
        except TripleCupGame.DoesNotExist:
            return Response(
                {'detail': 'No Triple Cup game set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )

        try:
            match = game.matches.get(segment='foursomes')
        except TripleCupMatch.DoesNotExist:
            return Response(
                {'detail': 'This Triple Cup game has no foursomes segment.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Validate each requested first-tee player is actually on the
        # matching side of the foursomes match.
        def _validate(team_num, requested):
            if requested is None:
                return None
            team = match.teams.filter(team_number=team_num).first()
            allowed = set(team.players.values_list('id', flat=True)) if team else set()
            if requested not in allowed:
                raise ValueError(
                    f'Player {requested} is not on team{team_num} of '
                    f'the foursomes match.'
                )
            return requested

        try:
            t1 = _validate(1, request.data.get('team1_first_tee'))
            t2 = _validate(2, request.data.get('team2_first_tee'))
        except ValueError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)

        if 'team1_first_tee' in request.data:
            match.team1_first_tee_player_id = t1
        if 'team2_first_tee' in request.data:
            match.team2_first_tee_player_id = t2
        match.save(update_fields=[
            'team1_first_tee_player', 'team2_first_tee_player',
        ])

        # Recalculate doesn't depend on tee-off (scoring uses
        # min-of-team-grosses regardless), but refreshing keeps the
        # summary's hole-by-hole player view consistent if any scores
        # already exist.
        from services.triple_cup import calculate_triple_cup, triple_cup_summary
        calculate_triple_cup(foursome)
        return Response(triple_cup_summary(foursome, with_cup=True))


# ---------------------------------------------------------------------------
# Multi-Foursome Skins (Round-scoped)
# ---------------------------------------------------------------------------

class MultiSkinsSetupView(APIView):
    """
    POST /api/rounds/{pk}/multi-skins/setup/
    Body: {
        "handicap_mode":   "net" | "gross" | "strokes_off",
        "net_percent":     0..200,
        "bet_unit":        "10.00",          (optional)
        "participant_ids": [12, 13, 17, ...] (>= 2 player IDs in this round)
    }

    Replaces any existing Multi-Skins game on the round.  Also adds
    'multi_skins' to round.active_games so the calculator fires on
    subsequent score submissions.
    """
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from api.serializers import MultiSkinsSetupSerializer
        ser = MultiSkinsSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from services.multi_skins import (
            setup_multi_skins, calculate_multi_skins, multi_skins_summary,
            not_in_round_ids, not_on_app_ids,
        )
        # **A tournament pool's roster is this round's own golfers.** The
        # on-app clause below is for a CASUAL pool, whose other participants
        # play in their own rounds and are linked in by watch link — that is
        # how their scores are found. A tournament round already holds the
        # whole field, so an outsider would ante into a pool he has no card
        # in, and seating him would mean appending a group to the TD's draw.
        if round_obj.tournament_id:
            outside = not_in_round_ids(round_obj, d['participant_ids'])
            if outside:
                return Response(
                    {'detail': 'A skins pool in a tournament is played by '
                               'golfers in this round — their scores come '
                               'off the cards their groups are already '
                               'keeping. Add them to a group first.',
                     'not_in_round_ids': outside},
                    status=status.HTTP_400_BAD_REQUEST)
        # A golfer from OUTSIDE this round is found in his own round by
        # phone, so he has to be on Halved. One seated in THIS round is found
        # by his membership and needs no match — see `not_on_app_ids`, which
        # is passed the round for exactly that reason.
        bad = not_on_app_ids(d['participant_ids'], round_obj)
        if bad:
            return Response(
                {'detail': 'A golfer who is not playing in this round has to '
                           'be on Halved to join the pool — that is how his '
                           'scores are found in his own round. Invite them, '
                           'or add them to a group in this round.',
                 'not_on_app_ids': bad},
                status=status.HTTP_400_BAD_REQUEST)
        setup_multi_skins(
            round_obj,
            participant_ids = d['participant_ids'],
            handicap_mode   = d.get('handicap_mode', 'net'),
            net_percent     = d.get('net_percent', 100),
            bet_unit        = d.get('bet_unit'),
            skin_minimum    = d.get('skin_minimum', 'none'),
            birdie_steal    = d.get('birdie_steal', False),
        )
        active = list(round_obj.active_games or [])
        if 'multi_skins' not in active:
            active.append('multi_skins')
            round_obj.active_games = active
            round_obj.save(update_fields=['active_games'])
        calculate_multi_skins(round_obj)
        return Response(multi_skins_summary(round_obj),
                        status=status.HTTP_201_CREATED)


class MultiSkinsResultView(APIView):
    """GET /api/rounds/{pk}/multi-skins/"""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.multi_skins import multi_skins_summary
        return Response(multi_skins_summary(round_obj))


# ---------------------------------------------------------------------------
# Cross-round Multi-Group Skins pool (docs/multi-skins-cross-round.md)
# The pool is hosted on a round's MultiSkinsGame; other rounds LINK into it by
# pasting the host round's /watch/<token>/ spectator link.  Token possession
# grants access (not account-scoped) — the join record is the read grant.
# ---------------------------------------------------------------------------

def _same_course(round_a, round_b) -> bool:
    """True if two rounds are on the same real-world course.  Same account →
    same Course row; cross-account → the account clones share a golf_api_id
    (copy-on-add keeps that catalog identity).  Manual (non-catalog) courses
    only match within an account."""
    if round_a.course_id == round_b.course_id:
        return True
    ga = round_a.course.golf_api_id
    gb = round_b.course.golf_api_id
    return bool(ga) and ga == gb


def _pool_by_token(token):
    """Resolve the host round + its MultiSkinsGame from a watch token, or 404
    (also 404 if the round exists but hosts no pool)."""
    from django.http import Http404
    from games.models import MultiSkinsGame
    round_obj = Round.objects.filter(watch_token=token).first()
    if round_obj is None:
        raise Http404('No such pool.')
    try:
        game = round_obj.multi_skins_game
    except MultiSkinsGame.DoesNotExist:
        raise Http404('That round is not a Multi-Group Skins pool.')
    return round_obj, game


class SkinsPoolResolveView(APIView):
    """GET /api/skins-pool/<token>/ — resolve a pool by the host round's watch
    token.  Optional ?round_id= previews the overlap a link would bring in."""
    permission_classes = [IsAuthenticated]

    def get(self, request, token):
        from services.multi_skins import _summary_for_game, pool_overlap
        host_round, game = _pool_by_token(token)

        overlap_ids = None
        rid = request.query_params.get('round_id')
        if rid:
            mine = account_get_or_404(Round, request.user.account, pk=rid)
            overlap_ids = pool_overlap(game, mine)

        roster = [
            {'player_id': p.id, 'name': p.name, 'short_name': p.short_name}
            for p in game.participants.all()
        ]
        return Response({
            'host_round_id'   : host_round.id,
            'course'          : {'id': host_round.course_id,
                                 'name': host_round.course.name},
            'bet_unit'        : float(game.bet_unit),
            'handicap'        : {'mode': game.handicap_mode,
                                 'net_percent': game.net_percent},
            'roster'          : roster,
            'linked_round_ids': [lr.round_id for lr in game.linked_rounds.all()],
            'overlap_ids'     : overlap_ids,
            'summary'         : _summary_for_game(game),
        })


class SkinsPoolJoinView(APIView):
    """POST /api/skins-pool/<token>/join/  body {round_id}
    Link one of MY rounds into the pool.  Enforces same-course + ≥1 overlap."""
    permission_classes = [IsAuthenticated]

    def post(self, request, token):
        from games.models import MultiSkinsLinkedRound
        from services.multi_skins import (
            pool_overlap, recalc_pools_for_round, reconcile_pool_seating,
            _summary_for_game,
        )
        host_round, game = _pool_by_token(token)

        rid = request.data.get('round_id')
        if not rid:
            return Response({'detail': 'round_id is required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        mine = account_get_or_404(Round, request.user.account, pk=rid)

        if mine.id == host_round.id:
            return Response(
                {'detail': 'That round already hosts this pool.'},
                status=status.HTTP_400_BAD_REQUEST)
        if not _same_course(mine, host_round):
            return Response(
                {'detail': 'A linked round must be on the same course as the '
                           'pool.',
                 'pool_course': host_round.course.name,
                 'round_course': mine.course.name},
                status=status.HTTP_400_BAD_REQUEST)

        overlap = pool_overlap(game, mine)
        if not overlap:
            return Response(
                {'detail': 'None of this round\'s players are in the pool.'},
                status=status.HTTP_400_BAD_REQUEST)

        MultiSkinsLinkedRound.objects.get_or_create(
            game=game, round=mine,
            defaults={'linked_by': getattr(request.user, 'player_profile', None)},
        )
        # The overlapping players now play in the linked round — drop the solo
        # groups the pool auto-made for them in the host round.
        reconcile_pool_seating(game)
        recalc_pools_for_round(mine)
        return Response({'overlap_ids': overlap,
                         'summary': _summary_for_game(game)},
                        status=status.HTTP_201_CREATED)


class SkinsPoolUnlinkView(APIView):
    """POST /api/skins-pool/<token>/unlink/  body {round_id}"""
    permission_classes = [IsAuthenticated]

    def post(self, request, token):
        from games.models import MultiSkinsLinkedRound
        from services.multi_skins import (
            _calculate_game, reconcile_pool_seating, _summary_for_game,
        )
        _host, game = _pool_by_token(token)

        rid = request.data.get('round_id')
        mine = account_get_or_404(Round, request.user.account, pk=rid)
        MultiSkinsLinkedRound.objects.filter(game=game, round=mine).delete()
        # Participants who were only in that round now have nowhere to score —
        # re-seat them in a host solo group.
        reconcile_pool_seating(game)
        _calculate_game(game)
        return Response({'summary': _summary_for_game(game)})


class SkinsPoolMineView(APIView):
    """GET /api/skins-pool/mine/ — pools my account hosts or is linked into."""
    permission_classes = [IsAuthenticated]

    def get(self, request):
        from games.models import MultiSkinsGame, MultiSkinsLinkedRound
        from services.multi_skins import _summary_for_game
        acct = request.user.account

        games = {}
        for g in (MultiSkinsGame.objects
                  .filter(round__account=acct)
                  .select_related('round', 'round__course')):
            games[g.id] = g
        for lr in (MultiSkinsLinkedRound.objects
                   .filter(round__account=acct)
                   .select_related('game__round', 'game__round__course')):
            games[lr.game_id] = lr.game

        out = []
        for g in games.values():
            out.append({
                'host_round_id': g.round_id,
                'watch_token'  : g.round.watch_token,
                'course'       : g.round.course.name,
                'status'       : g.status,
                'summary'      : _summary_for_game(g),
            })
        return Response({'pools': out})


# ---------------------------------------------------------------------------
# Match Play
# ---------------------------------------------------------------------------

class MatchPlayResultView(APIView):
    """GET /api/foursomes/{id}/match-play/"""
    def get(self, request, pk):
        import logging
        _log = logging.getLogger(__name__)

        foursome = foursome_for_scorer(request.user, pk)

        # Cup Singles — detected by RyderCupFoursomeConfig game_type.
        _cup_cfg = None
        try:
            _cup_cfg = foursome.ryder_cup_foursome_config
        except Exception:
            pass  # No cup config — fall through to standard match play

        if _cup_cfg is not None:
            from core.models import GameType as GT
            if _cup_cfg.game_type in (GT.SINGLES_NASSAU, GT.SINGLES_18):
                from services.cup_singles import (
                    cup_singles_summary, setup_cup_singles, calculate_cup_singles
                )
                summary = cup_singles_summary(foursome)
                if summary is None:
                    # Bracket not created yet — auto-create now using
                    # alternating-position fallback (team membership optional).
                    try:
                        setup_cup_singles(foursome, _cup_cfg.team1, _cup_cfg.team2,
                                          singles_matchups=[])
                        calculate_cup_singles(foursome)
                        existing  = list(foursome.active_games or [])
                        game_key  = _cup_cfg.game_type  # already the string value
                        if game_key not in existing:
                            existing.append(game_key)
                            foursome.active_games = existing
                            foursome.save(update_fields=['active_games'])
                        summary = cup_singles_summary(foursome)
                    except Exception as _e:
                        _log.error(
                            'cup singles auto-setup failed for foursome %s: %s',
                            foursome.id, _e, exc_info=True
                        )
                if summary is None:
                    return Response(
                        {'detail': 'Cup singles bracket not set up for this foursome.'},
                        status=status.HTTP_404_NOT_FOUND,
                    )
                return Response(summary)

        from services.tournament_match_play import (
            tournament_match_play_summary,
            setup_tournament_match_play,
            calculate_tournament_match_play,
        )
        summary = tournament_match_play_summary(foursome)
        if summary is None:
            return Response(
                {'detail': 'No match play bracket set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


class MatchPlaySetupView(APIView):
    """
    POST /api/foursomes/{id}/match-play/setup/

    (Re-)initialise the match play bracket for a foursome.  Players are
    seeded by playing_handicap (lowest vs highest, second vs third).
    Handicap mode is inherited from the round — no extra body params needed.

    Accepts an optional JSON body:
        { "recalculate": true }   (default true)
    If recalculate is true, an immediate calculate pass is run so the
    bracket reflects any scores already on file.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)

        # Cup foursomes with SINGLES or MATCH_PLAY game type use cup_singles setup
        try:
            cup_cfg = foursome.ryder_cup_foursome_config
            from core.models import GameType as GT
            if cup_cfg.game_type in (GT.SINGLES_NASSAU, GT.SINGLES_18):
                from services.cup_singles import (
                    setup_cup_singles,
                    calculate_cup_singles,
                    cup_singles_summary,
                )
                # Preserve explicit matchups from any existing bracket so that
                # a 1v2 (or 2v1) group keeps both matches when re-setup is called.
                existing_matchups = []
                try:
                    from games.models import MatchPlayBracket
                    existing_bracket = MatchPlayBracket.objects.filter(
                        foursome=foursome, bracket_type='cup_singles'
                    ).prefetch_related('matches__player1', 'matches__player2').first()
                    if existing_bracket:
                        existing_matchups = [
                            {'player1_id': m.player1_id, 'player2_id': m.player2_id}
                            for m in existing_bracket.matches.all()
                        ]
                except Exception:
                    pass
                try:
                    setup_cup_singles(
                        foursome, cup_cfg.team1, cup_cfg.team2,
                        singles_matchups=existing_matchups or None,
                    )
                except ValueError as exc:
                    return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)
                game_key = cup_cfg.game_type  # 'singles_nassau' or 'singles_18'
                games = list(foursome.active_games or [])
                if game_key not in games:
                    games.append(game_key)
                    foursome.active_games = games
                    foursome.save(update_fields=['active_games'])
                recalculate = request.data.get('recalculate', True)
                if recalculate:
                    calculate_cup_singles(foursome)
                summary = cup_singles_summary(foursome)
                return Response(summary, status=status.HTTP_201_CREATED)
        except Exception:
            pass  # Not a cup foursome — fall through to regular setup

        from services.tournament_match_play import (
            setup_tournament_match_play,
            calculate_tournament_match_play,
            tournament_match_play_summary,
        )
        entry_fee     = request.data.get('entry_fee', 0.00)
        payout_config = request.data.get('payout_config', {})
        seed_order    = request.data.get('seed_order', None)   # optional list of player PKs
        # Optional per-bracket handicap override.  When omitted the service
        # falls back to the round's handicap_mode / net_percent so a setup
        # POST that doesn't carry these fields keeps the previous behaviour.
        handicap_mode = request.data.get('handicap_mode', None)
        net_percent   = request.data.get('net_percent', None)
        try:
            setup_tournament_match_play(
                foursome,
                entry_fee=entry_fee,
                payout_config=payout_config,
                seed_order=seed_order,
                handicap_mode=handicap_mode,
                net_percent=net_percent,
            )
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_400_BAD_REQUEST)

        # Ensure 'match_play' is in foursome.active_games so that
        # _recalculate_games fires calculate_tournament_match_play after every
        # score submission.
        games = list(foursome.active_games or [])
        if 'match_play' not in games:
            games.append('match_play')
            foursome.active_games = games
            foursome.save(update_fields=['active_games'])

        recalculate = request.data.get('recalculate', True)
        if recalculate:
            calculate_tournament_match_play(foursome)

        summary = tournament_match_play_summary(foursome)
        return Response(summary, status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# Three-Person Match
# ---------------------------------------------------------------------------

class ThreePersonMatchResultView(APIView):
    """GET /api/foursomes/{id}/three-person-match/"""
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.three_person_match import (
            three_person_match_summary,
            setup_three_person_match,
        )
        summary = three_person_match_summary(foursome)

        # Lazy auto-create: rounds with match_play active and a 3-real-player
        # foursome are auto-dispatched to TPM in setup_round, but rounds
        # created BEFORE that wiring (or where match_play was added later)
        # may not have a TPM record yet.  Create one on first GET so the
        # score-entry screen stops 404'ing.  Uses the service default
        # (SO Low) — admin can change via the setup screen.
        if summary is None:
            round_obj  = foursome.round
            active     = list(round_obj.active_games or [])
            real_count = sum(
                1 for m in foursome.memberships.all()
                if not m.player.is_phantom
            )
            if 'match_play' in active and real_count == 3:
                setup_three_person_match(
                    foursome, net_percent=round_obj.net_percent,
                )
                # Stamp three_person_match in fs active_games so the
                # _recalculate hook fires calculate_three_person_match.
                fs_games = list(foursome.active_games or [])
                if 'three_person_match' not in fs_games:
                    fs_games.append('three_person_match')
                    foursome.active_games = fs_games
                    foursome.save(update_fields=['active_games'])
                summary = three_person_match_summary(foursome)

        if summary is None:
            return Response(
                {'detail': 'No Three-Person Match set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


class ThreePersonMatchSetupView(APIView):
    """
    POST /api/foursomes/{id}/three-person-match/setup/

    (Re-)initialise the Three-Person Match for a foursome.  Requires
    exactly 3 real players.  Accepts:
        {
            "handicap_mode": "net" | "gross" | "strokes_off",
            "net_percent":   0..200,
            "entry_fee":     float,
            "payout_config": {"1st": float, "2nd": float, "3rd": float}
        }
    Returns the full summary after an immediate calculate pass.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = ThreePersonMatchSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        from services.three_person_match import (
            setup_three_person_match,
            calculate_three_person_match,
            three_person_match_summary,
        )
        d = ser.validated_data
        setup_three_person_match(
            foursome,
            handicap_mode = d.get('handicap_mode', 'net'),
            net_percent   = d.get('net_percent', 100),
            entry_fee     = float(d.get('entry_fee', 0.00)),
            payout_config = d.get('payout_config', {}),
        )

        # Ensure 'three_person_match' is in foursome.active_games so that
        # _recalculate_games fires calculate_three_person_match after every
        # score submission (same reason as the match_play fix above).
        games = list(foursome.active_games or [])
        if 'three_person_match' not in games:
            games.append('three_person_match')
            foursome.active_games = games
            foursome.save(update_fields=['active_games'])

        calculate_three_person_match(foursome)
        return Response(
            three_person_match_summary(foursome),
            status=status.HTTP_201_CREATED,
        )


# ---------------------------------------------------------------------------
# Irish Rumble setup (round-level)
# ---------------------------------------------------------------------------

_IR_DEFAULT_SEGMENTS = [
    {'start_hole': 1,  'end_hole': 6,  'balls_to_count': 1},
    {'start_hole': 7,  'end_hole': 12, 'balls_to_count': 2},
    {'start_hole': 13, 'end_hole': 17, 'balls_to_count': 3},
    {'start_hole': 18, 'end_hole': 18, 'balls_to_count': 4},
]


class FortyBallsSetupView(APIView):
    """GET/POST /api/rounds/{id}/forty-balls/setup/

    **The exclusive three.** A round runs one of 40 Balls, Irish Rumble or
    Better Ball, never two: they score the same group nets and a round carrying
    two of them would collect two entries for one set of numbers. Turning this
    on turns the other two off, server-side — the wizard's toggle is a
    convenience, and a round can be edited from more than one place.
    """

    #: The settings a PICK was made against. A group chose 2 balls on the 1st
    #: having looked at four nets; change the allowance, the mode or the cap
    #: afterwards and those are different numbers, so the choice it made was a
    #: choice about something else. Banker's window is zero for exactly this
    #: reason — every hole is priced when it is played — and 40 Balls is the
    #: same shape one level up.
    _PRICED_IN = ('handicap_mode', 'net_percent', 'net_max_double_bogey')

    @staticmethod
    def _picked(round_obj) -> bool:
        from games.models import FortyBallsHoleCount
        return FortyBallsHoleCount.objects.filter(
            foursome__round=round_obj).exists()

    @staticmethod
    def _joining_too_late(round_obj, cfg, group_ids) -> list:
        """Refusal lines for groups that would be ADDED with no room left.

        **A group may leave at any time and may only join while it can still
        spend its budget.** Removing one is clean — the pool is derived on
        every read, so it stops being ranked and stops being charged. A group
        added with four holes left owes forty balls into room for sixteen,
        which is exactly the DQ state, and a TD who ticked a box and watched
        the group appear already out would have nothing to read.

        Tested by asking the engine's own picker state rather than by a rule
        of its own, and asked BEFORE anything is written: nothing it reads
        depends on the pool, so this needs no transaction and the POST cannot
        half-land.

        Returns [] when every join is legal, which is every join before the
        round starts.
        """
        from services.forty_balls import group_size, joining_state

        field  = {fs.pk: fs for fs in round_obj.foursomes.all()}
        wanted = {g for g in group_ids if g in field}
        held   = (set(cfg.groups.values_list('pk', flat=True))
                  if cfg is not None else set())
        # An empty narrowing IS the whole field, both before and after — so
        # "newly in" is measured against what the pool actually held, never
        # against the id list.
        was_in = held or set(field)
        now_in = wanted or set(field)

        refused = []
        for pk in sorted(now_in - was_in):
            fs = field[pk]
            if not group_size(fs):
                continue
            st = joining_state(fs)
            if st['dq']:
                refused.append(
                    f"{fs.display_name} owes {st['left']} balls with room "
                    f"for {st['capacity']}")
        return refused

    def _dict(self, round_obj, cfg):
        from services.forty_balls import budget, group_size
        from services.group_field import pool_foursomes
        # Which groups are PLAYING — a subset in a sixty-player event, the
        # whole field everywhere else. Reported per group rather than as a
        # separate id list so the screen draws the field it is narrowing.
        in_pool = {fs.pk for fs in pool_foursomes(round_obj, cfg)}
        groups = [
            {'foursome_id' : fs.pk,
             'group_number': fs.group_number,
             'size'        : group_size(fs),
             'budget'      : budget(fs),
             'in_pool'     : fs.pk in in_pool,
             'label'       : fs.display_name,
             # **Full names here**, short ones everywhere else. This asks a
             # TD which of fifteen groups he means before anybody has hit a
             # shot, and `P Lip` over `P Lee` is a coin toss — the same call
             # Hot Seat's order sheet makes.
             'players'     : ', '.join(
                 m.player.name for m in fs.memberships.all()
                 if not m.player.is_phantom)}
            for fs in round_obj.foursomes.order_by('group_number')
        ]
        locked = self._picked(round_obj)
        base = {
            'sparse'       : any(not g['in_pool'] for g in groups),
            'n_in_pool'    : sum(1 for g in groups if g['in_pool']),
            # The setup card reads the budgets off Groups & tees and states
            # them; the TD sets nothing here.
            'groups'     : groups,
            # **The golfers in the POOL, not in the round** — this is what
            # the payout card multiplies the entry by, so on a sparse pool
            # the field's count would have the TD setting a table against a
            # pot twice the size of the one that will be collected.
            # Identical on a full field, which is every round before this.
            'num_players': sum(g['size'] for g in groups if g['in_pool']),
            # **The scoring half is spent once the first count is picked.**
            # The money is not: an entry fee is not something a hole was
            # played against, so it stays open all round.
            'scoring_locked': locked,
            'scoring_lock_note': (
                'Balls have been counted against these settings, so they are '
                'fixed for the round. The entry and the payouts can still '
                'change.' if locked else ''),
        }
        if cfg is None:
            return {**base, 'configured': False,
                    'handicap_mode': 'net', 'net_percent': 100,
                    'net_max_double_bogey': True,
                    'entry_fee': 0.00, 'payouts': []}
        return {
            **base,
            'configured'   : True,
            'handicap_mode': cfg.handicap_mode,
            'net_percent'  : cfg.net_percent,
            'net_max_double_bogey': cfg.net_max_double_bogey,
            'entry_fee'    : float(cfg.entry_fee),
            'payouts'      : cfg.payouts or [],
        }

    def get(self, request, pk):
        round_obj = get_object_or_404(
            Round.objects.prefetch_related('foursomes__memberships__player'),
            pk=pk)
        from games.models import FortyBallsConfig
        cfg = FortyBallsConfig.objects.filter(round=round_obj).first()
        return Response(self._dict(round_obj, cfg))

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from api.serializers import FortyBallsSetupSerializer
        ser = FortyBallsSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        # One group game per round. These four rank the same groups into the
        # same pool, and this is the layer that holds whichever route the
        # round was assembled by — the pickers and the field-games endpoint
        # enforce it too, but neither covers a round built another way.
        from services.group_field import (GroupGameExcluded,
                                          refuse_if_another_one_pool_game)
        try:
            refuse_if_another_one_pool_game(round_obj, 'forty_balls')
        except GroupGameExcluded as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)

        from games.models import FortyBallsConfig
        existing = FortyBallsConfig.objects.filter(round=round_obj).first()
        if existing is not None and self._picked(round_obj):
            changed = [f for f in self._PRICED_IN
                       if getattr(existing, f) != d[f]]
            if changed:
                # 409 like every other 'the round has moved on' refusal — the
                # body was fine, the round's state is the answer.
                return Response(
                    {'detail':
                        'Balls have already been counted on these settings, '
                        'so how a score is measured cannot change now. The '
                        'entry and the payouts still can.'},
                    status=status.HTTP_409_CONFLICT)
        # **Which groups are playing.** `None` means the request said nothing
        # about it — every shipped build — so the pool is left exactly as it
        # is; `[]` means the whole field.
        group_ids = d.get('group_ids')
        if group_ids is not None:
            from services.group_field import not_in_round_group_ids
            strays = not_in_round_group_ids(round_obj, group_ids)
            if strays:
                return Response(
                    {'detail':
                        f'{len(strays)} of those groups are not in this '
                        f'round, so they cannot be in its 40 Balls pool.',
                     'group_ids': strays},
                    status=status.HTTP_400_BAD_REQUEST)
            late = self._joining_too_late(round_obj, existing, group_ids)
            if late:
                return Response(
                    {'detail':
                        'Added too late: ' + '; '.join(late) +
                        '. A group gets ten balls a golfer and the holes it '
                        'has left cannot absorb them, so it would be out of '
                        '40 Balls the moment it joined.'},
                    status=status.HTTP_409_CONFLICT)

        cfg, _ = FortyBallsConfig.objects.update_or_create(
            round=round_obj,
            defaults={
                'handicap_mode': d['handicap_mode'],
                'net_percent'  : d['net_percent'],
                'net_max_double_bogey': d['net_max_double_bogey'],
                'entry_fee'    : d['entry_fee'],
                'payouts'      : d['payouts'],
            },
        )
        if group_ids is not None:
            field = set(round_obj.foursomes.values_list('pk', flat=True))
            cfg.groups.set([g for g in dict.fromkeys(group_ids) if g in field])
        # Turning ITSELF on stays: configuring a game is how 40 Balls is
        # started, and `test_post_saves_and_turns_the_game_on` pins it. What
        # went is turning its PEERS off — it used to strip Irish Rumble and
        # Better Ball from `active_games` silently (and never knew about Hot
        # Seat). All four refuse now instead, so a round already playing one
        # has been turned back at the guard above and never reaches this.
        active = list(round_obj.active_games or [])
        if 'forty_balls' not in active:
            active.append('forty_balls')
        if active != (round_obj.active_games or []):
            round_obj.active_games = active
            round_obj.save(update_fields=['active_games'])
        return Response(self._dict(round_obj, cfg),
                        status=status.HTTP_201_CREATED)


class FortyBallsResultView(APIView):
    """GET /api/rounds/{id}/forty-balls/ — the board."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.forty_balls import forty_balls_summary
        return Response(forty_balls_summary(round_obj))


class FortyBallsCountView(APIView):
    """GET/POST /api/foursomes/{id}/forty-balls/count/

    GET reports the picker's state for one hole (`?hole=11`); POST records the
    group's pick. Scorer-gated like every other per-foursome score write.
    """
    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from services.forty_balls import group_card, hole_state
        hole = request.query_params.get('hole')
        card = group_card(foursome)
        if hole:
            try:
                return Response({'state': hole_state(foursome, int(hole)),
                                 'card': card})
            except (TypeError, ValueError):
                pass
        return Response({'card': card})

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import FortyBallsCountSerializer
        from services.forty_balls import (FortyBallsLocked,
                                          FortyBallsNotPlaying, group_card,
                                          hole_state, set_count)
        ser = FortyBallsCountSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        try:
            set_count(foursome, d['hole_number'], d['count'])
        except FortyBallsNotPlaying as e:
            # 400 rather than 409: this is not the round having moved on, it
            # is a group that was never in the pool, so re-reading will not
            # change the answer. Caught separately because neither exception
            # catches the other — `except` on a subclass does not catch the
            # base, and this codebase has already paid for that once.
            return Response({'detail': str(e)},
                            status=status.HTTP_400_BAD_REQUEST)
        except FortyBallsLocked as e:
            # 409, not 400: the body was well formed and the refusal is about
            # the round's state, which is a different thing for a client to
            # handle — it re-reads rather than re-prompts.
            return Response({'detail': str(e)},
                            status=status.HTTP_409_CONFLICT)
        return Response({'state': hole_state(foursome, d['hole_number']),
                         'card': group_card(foursome)})


class IrishRumbleSetupView(APIView):
    """
    GET  /api/rounds/{id}/irish-rumble/setup/  — return current config or defaults
    POST /api/rounds/{id}/irish-rumble/setup/  — create or update config
    """

    def _config_dict(self, config):
        return {
            'configured'   : True,
            'handicap_mode': config.handicap_mode,
            'net_percent'  : config.net_percent,
            'entry_fee'    : float(config.entry_fee),
            'payouts'      : config.payouts or [],
            'segments'     : config.segments,
            'variant'      : config.variant,
            'custom_balls' : config.custom_balls,
        }

    @staticmethod
    def _count_players(round_obj):
        return sum(
            1
            for fs in round_obj.foursomes.all()
            for m in fs.memberships.all()
            if not m.player.is_phantom
        )

    def get(self, request, pk):
        round_obj = get_object_or_404(
            Round.objects.prefetch_related('foursomes__memberships__player'),
            pk=pk,
        )
        num_players   = self._count_players(round_obj)
        is_tournament = round_obj.tournament_id is not None
        from games.models import IrishRumbleConfig
        try:
            config = round_obj.irish_rumble_config
            data   = self._config_dict(config)
        except IrishRumbleConfig.DoesNotExist:
            data = {
                'configured'   : False,
                'handicap_mode': round_obj.handicap_mode,
                'net_percent'  : round_obj.net_percent,
                'entry_fee'    : 0.00,
                'payouts'      : [],
                'segments'     : _IR_DEFAULT_SEGMENTS,
                'variant'      : 'classic',
                'custom_balls' : None,
            }
        data['num_players']          = num_players
        data['is_tournament_round']  = is_tournament
        data['round_handicap_mode']  = round_obj.handicap_mode
        data['round_net_percent']    = round_obj.net_percent
        # Per-foursome real-player counts so the mobile setup screen can
        # show "splits to $X (foursome) / $Y (threesome)" helper text
        # under each payout field.  Drives Irish Rumble's group-total
        # payout UI.
        data['group_sizes']          = [
            sum(1 for m in fs.memberships.all() if not m.player.is_phantom)
            for fs in round_obj.foursomes.all()
        ]
        # Course pars per hole — drives the Shuffle variant preview and
        # the Custom variant's per-hole editor.  Ordered list of 18 ints
        # so the mobile client can address by 0-indexed hole.
        from services.irish_rumble import par_by_hole_for_round
        par_map = par_by_hole_for_round(round_obj)
        data['hole_pars'] = [par_map.get(h, 4) for h in range(1, 19)]
        return Response(data)

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = IrishRumbleSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        # One group game per round: these four rank the same groups into the
        # same pool. Guarded in every direction, because the TD can reach the
        # four setups in any order.
        from services.group_field import (GroupGameExcluded,
                                          refuse_if_another_one_pool_game)
        try:
            refuse_if_another_one_pool_game(round_obj, 'irish_rumble')
        except GroupGameExcluded as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)

        # For tournament rounds, the handicap mode is set at the round level
        # and cannot be overridden per-game.
        if round_obj.tournament_id:
            hcap_mode   = round_obj.handicap_mode
            net_pct     = round_obj.net_percent
        else:
            hcap_mode   = d['handicap_mode']
            net_pct     = d['net_percent']

        # Derive the segments list from the chosen variant + course pars.
        # The scoring code reads segments verbatim, so each variant just
        # produces a different segments JSON at save time.
        from services.irish_rumble import (
            compute_segments, par_by_hole_for_round,
        )
        variant      = d.get('variant', 'classic')
        custom_balls = d.get('custom_balls') if variant == 'custom' else None
        par_by_hole  = par_by_hole_for_round(round_obj)
        segments     = compute_segments(variant, par_by_hole, custom_balls)

        from games.models import IrishRumbleConfig
        config, _ = IrishRumbleConfig.objects.update_or_create(
            round    = round_obj,
            defaults = {
                'handicap_mode': hcap_mode,
                'net_percent'  : net_pct,
                'entry_fee'    : d['entry_fee'],
                'payouts'      : d['payouts'],
                'segments'     : segments,
                'variant'      : variant,
                'custom_balls' : custom_balls,
            },
        )
        # Level true threesomes with a borrowed-4th phantom (whole-field donor
        # rotation) so every group counts the configured number of balls.
        # Idempotent — safe to re-run on every setup save.
        from services.irish_rumble import ensure_irish_rumble_phantom
        ensure_irish_rumble_phantom(round_obj)

        # Recalculate if there are already hole scores on file
        from services.irish_rumble import calculate_irish_rumble
        try:
            calculate_irish_rumble(round_obj)
        except Exception:
            pass  # No scores yet — calculation will run after first score save

        return Response(self._config_dict(config), status=status.HTTP_201_CREATED)


class BetterBallSetupView(APIView):
    """
    GET  /api/rounds/{id}/better-ball/setup/  — current config or defaults
    POST /api/rounds/{id}/better-ball/setup/  — create or update

    The GET carries what the screen needs to READ BACK a choice the TD has not
    made yet: the name and allowance this count would give him, so the `Auto`
    tags show a real value rather than a blank waiting on a save.
    """

    def _config_dict(self, config):
        from services.better_ball import default_allowance, default_name
        return {
            'configured'    : True,
            'balls_to_count': config.balls_to_count,
            'name'          : config.display_name(),
            'name_is_auto'  : not config.name,
            'handicap_mode' : config.handicap_mode,
            'net_percent'   : config.net_percent,
            'recommended_net_percent': default_allowance(config.balls_to_count),
            'entry_fee'     : float(config.entry_fee),
            'payouts'       : config.payouts or [],
        }

    def get(self, request, pk):
        from games.models import BetterBallConfig, IrishRumbleConfig
        from services.better_ball import default_allowance, default_name
        round_obj = get_object_or_404(
            Round.objects.prefetch_related('foursomes__memberships__player'),
            pk=pk,
        )
        try:
            data = self._config_dict(round_obj.better_ball_config)
        except BetterBallConfig.DoesNotExist:
            data = {
                'configured'    : False,
                'balls_to_count': 2,
                'name'          : default_name(2),
                'name_is_auto'  : True,
                'handicap_mode' : round_obj.handicap_mode,
                'net_percent'   : default_allowance(2),
                'recommended_net_percent': default_allowance(2),
                'entry_fee'     : 0.00,
                'payouts'       : [],
            }
        # The name and allowance at every count, so the stepper renames the
        # field on the tap rather than after a round trip. Four strings and
        # four integers is not a thing to build a request for.
        data['names_by_count']     = {n: default_name(n) for n in range(1, 5)}
        data['allowance_by_count'] = {n: default_allowance(n)
                                      for n in range(1, 5)}
        data['num_players'] = sum(
            1 for fs in round_obj.foursomes.all()
            for m in fs.memberships.all() if not m.player.is_phantom)
        data['is_tournament_round'] = round_obj.tournament_id is not None
        # Per-group real-player counts, so a payout field can say "splits to
        # $23.33 each (3 ways)" under a levelled threesome.
        data['group_sizes'] = [
            sum(1 for m in fs.memberships.all() if not m.player.is_phantom)
            for fs in round_obj.foursomes.all()]
        # The game this one excludes, so the screen can say why it is closed
        # instead of failing on save.
        data['irish_rumble_configured'] = IrishRumbleConfig.objects.filter(
            round=round_obj).exists()
        return Response(data)

    def post(self, request, pk):
        from services.better_ball import (calculate_better_ball,
                                          setup_better_ball)
        # `GroupGameExcluded`, not the old `BetterBallExcluded`: the shared
        # guard raises the BASE, and `except` on a subclass does not catch it.
        # The old names survive as subclasses for any outside importer, but
        # nothing raises them any more.
        from services.group_field import GroupGameExcluded
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = BetterBallSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        # A tournament round sets the handicap mode at round level; a game
        # cannot override it. Same rule Irish Rumble follows.
        mode = (round_obj.handicap_mode if round_obj.tournament_id
                else d['handicap_mode'])
        try:
            config = setup_better_ball(
                round_obj,
                balls_to_count = d['balls_to_count'],
                name           = d.get('name') or '',
                handicap_mode  = mode,
                net_percent    = d.get('net_percent'),
                entry_fee      = d['entry_fee'],
                payouts        = d['payouts'],
            )
        except GroupGameExcluded as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)

        calculate_better_ball(round_obj)
        return Response(self._config_dict(config),
                        status=status.HTTP_201_CREATED)


class BetterBallResultView(APIView):
    """GET /api/rounds/{id}/better-ball/ → the group-vs-field board.

    Carries each group's borrowed-4th donor status (`overall[].phantom`) the
    way Irish Rumble's does, so score entry can show a threesome its pending
    borrowed holes without parsing the whole leaderboard payload.
    """
    def get(self, request, pk):
        from services.better_ball import better_ball_summary
        round_obj = round_for_reader(request.user, pk)
        return Response(better_ball_summary(round_obj))


class IrishRumbleResultView(APIView):
    """GET /api/rounds/{id}/irish-rumble/ → segment + overall standings.

    Carries the per-group borrowed-4th donor status (`overall[].phantom`) so the
    score-entry screen can show a threesome its borrowed-ball / pending holes
    without parsing the whole leaderboard payload."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.irish_rumble import irish_rumble_summary
        return Response(irish_rumble_summary(round_obj))


# ---------------------------------------------------------------------------
# Hot Spot (round-level config, per-foursome anchor order)
# ---------------------------------------------------------------------------

class HotSpotSetupView(APIView):
    """
    GET  /api/rounds/{id}/hot-spot/setup/  — current config or defaults
    POST /api/rounds/{id}/hot-spot/setup/  — create or update

    No anchor order here. Each group sets its own on the first tee, so that is
    a per-foursome write (`HotSpotOrderView`) rather than an organiser choice.
    """

    def _config_dict(self, config):
        return {
            'configured'   : True,
            'scoring'      : config.scoring,
            'handicap_mode': config.handicap_mode,
            'net_percent'  : config.net_percent,
            'finish_rule'  : config.finish_rule,
            'entry_fee'    : float(config.entry_fee),
            'payouts'      : config.payouts or [],
        }

    def get(self, request, pk):
        round_obj = get_object_or_404(
            Round.objects.prefetch_related('foursomes__memberships__player'),
            pk=pk)
        from games.models import HotSpotConfig
        try:
            data = self._config_dict(round_obj.hot_spot_config)
        except HotSpotConfig.DoesNotExist:
            data = {
                'configured'   : False,
                'scoring'      : 'to_par',
                'handicap_mode': 'net',
                'net_percent'  : 85,
                'finish_rule'  : 'keep_rotating',
                'entry_fee'    : 0.00,
                'payouts'      : [],
            }
        data['num_players'] = sum(
            1 for fs in round_obj.foursomes.all()
              for m in fs.memberships.all() if not m.player.is_phantom)
        data['is_tournament_round'] = round_obj.tournament_id is not None
        # Per-group real-player counts, so the money card can say what a
        # group prize splits to — the same helper Irish Rumble's screen uses.
        data['group_sizes'] = [
            sum(1 for m in fs.memberships.all() if not m.player.is_phantom)
            for fs in round_obj.foursomes.all()]
        return Response(data)

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = HotSpotSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from services.group_field import GroupGameExcluded
        from services.hot_spot import setup_hot_spot
        try:
            config = setup_hot_spot(
                round_obj,
                scoring       = d['scoring'],
                handicap_mode = d['handicap_mode'],
                net_percent   = d['net_percent'],
                finish_rule   = d['finish_rule'],
                entry_fee     = d['entry_fee'],
                payouts       = d['payouts'],
            )
        except GroupGameExcluded as exc:
            # The service raises, so the refusal is a 400 here rather than an
            # uncaught 500. One group game per round — see `group_field`.
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(self._config_dict(config), status=status.HTTP_200_OK)


class SoloSetupView(APIView):
    """
    GET  /api/rounds/{id}/solo/setup/ — current config, or the defaults.
    POST /api/rounds/{id}/solo/setup/ — create or update it.

    Own-account: a solo round has one golfer and he is the organiser.
    """
    def get(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        cfg = getattr(round_obj, 'solo_game', None)
        from services.solo import _solo_membership
        fs = round_obj.foursomes.first()
        m = _solo_membership(fs) if fs else None
        return Response({
            'configured' : cfg is not None,
            'variant'    : cfg.variant if cfg else 'stroke',
            'net_percent': cfg.net_percent if cfg else 100,
            'auto_press' : cfg.auto_press if cfg else False,
            # The setup screen names the golfer and his course handicap, and
            # derives the stroke count from them — sent here so it needs no
            # second request to write its one sentence.
            'player_name'     : m.player.name if m else '',
            'course_handicap' : m.course_handicap if m else None,
            'tee_name'        : (m.tee.tee_name if m and m.tee_id else ''),
            # Score entry is addressed by FOURSOME, and a solo round has
            # exactly one — sent here so Start Round does not have to load the
            # whole round to find it, and cannot reach for the round id
            # instead (which is a different number and a different foursome).
            'foursome_id'     : fs.id if fs else None,
        })

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = SoloSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from services.solo import setup_solo, solo_summary
        setup_solo(round_obj, variant=d['variant'],
                   net_percent=d['net_percent'],
                   auto_press=d['auto_press'])
        return Response(solo_summary(round_obj),
                        status=status.HTTP_201_CREATED)


class SoloResultView(APIView):
    """GET /api/rounds/{id}/solo/ — the board: holes, and the one reading
    that matches the variant."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.solo import solo_summary
        return Response(solo_summary(round_obj))


class HotSpotResultView(APIView):
    """GET /api/rounds/{id}/hot-spot/ → the board plus each group's card."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.hot_spot import hot_spot_summary
        return Response(hot_spot_summary(round_obj))


class HotSpotOrderView(APIView):
    """POST /api/foursomes/{id}/hot-spot/order/ — the group's anchor order.

    `foursome_for_scorer`, not own-account: the group sets this on its own
    first tee and a designated scorer is exactly who does it.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = HotSpotOrderSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        from services.hot_spot import (HotSpotLocked, calculate_hot_spot,
                                       set_anchor_order)
        try:
            order = set_anchor_order(foursome, ser.validated_data['player_ids'])
        except HotSpotLocked as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        calculate_hot_spot(foursome.round)
        return Response({'player_ids': order})


# ---------------------------------------------------------------------------
# Low Net setup (round-level)
# ---------------------------------------------------------------------------

class LowNetSetupView(APIView):
    """
    GET  /api/rounds/{id}/low-net/setup/  — return current config or defaults
    POST /api/rounds/{id}/low-net/setup/  — create or update config
    """

    def _config_dict(self, config):
        return {
            'configured'         : True,
            'handicap_mode'      : config.handicap_mode,
            'net_percent'        : config.net_percent,
            'entry_fee'          : float(config.entry_fee),
            'payouts'            : config.payouts or [],
            'excluded_player_ids': config.excluded_player_ids or [],
            'participant_player_ids': config.participant_player_ids or [],
        }

    @staticmethod
    def _count_players(round_obj):
        """Count real (non-phantom) players across all foursomes in the round."""
        return sum(
            1
            for fs in round_obj.foursomes.all()
            for m in fs.memberships.all()
            if not m.player.is_phantom
        )

    @staticmethod
    def _championship_placers(round_obj):
        """
        Return players who won prize money in the tournament's Low Net
        Championship standings, suggested for exclusion from day-2 prizes.
        Only called when the round belongs to a tournament.
        """
        if not round_obj.tournament_id:
            return []
        try:
            from services.low_net_championship import low_net_championship_standings
            # Need the tournament object with the right prefetch
            from tournament.models import Tournament
            tournament = Tournament.objects.prefetch_related(
                'rounds__foursomes__memberships__player'
            ).get(pk=round_obj.tournament_id)
            standings = low_net_championship_standings(tournament)
            return [
                {
                    'player_id'  : s['player_id'],
                    'player_name': s['player_name'],
                    'rank'       : s['rank'],
                    'payout'     : s['payout'],
                }
                for s in standings
                if s['payout'] is not None
            ]
        except Exception:
            return []

    def get(self, request, pk):
        round_obj = get_object_or_404(
            Round.objects
                 .select_related('tournament')
                 .prefetch_related('foursomes__memberships__player'),
            pk=pk,
        )
        num_players   = self._count_players(round_obj)
        is_tournament = round_obj.tournament_id is not None
        from games.models import LowNetRoundConfig
        try:
            config = round_obj.low_net_config
            data   = {'num_players': num_players, **self._config_dict(config)}
        except LowNetRoundConfig.DoesNotExist:
            data = {
                'num_players'        : num_players,
                'configured'         : False,
                'handicap_mode'      : round_obj.handicap_mode,
                'net_percent'        : round_obj.net_percent,
                'entry_fee'          : 0.00,
                'payouts'            : [],
                'excluded_player_ids': [],
            }
        data['is_tournament_round']  = is_tournament
        data['round_handicap_mode']  = round_obj.handicap_mode
        data['round_net_percent']    = round_obj.net_percent
        data['championship_placers'] = self._championship_placers(round_obj)
        return Response(data)

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = LowNetSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        if round_obj.tournament_id:
            hcap_mode = round_obj.handicap_mode
            net_pct   = round_obj.net_percent
        else:
            hcap_mode = d['handicap_mode']
            net_pct   = d['net_percent']

        from games.models import LowNetRoundConfig
        config, _ = LowNetRoundConfig.objects.update_or_create(
            round    = round_obj,
            defaults = {
                'handicap_mode'      : hcap_mode,
                'net_percent'        : net_pct,
                'entry_fee'          : d['entry_fee'],
                'payouts'            : d['payouts'],
                'excluded_player_ids': d.get('excluded_player_ids', []),
                'participant_player_ids': d.get('participant_player_ids', []),
            },
        )
        return Response(self._config_dict(config), status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# Stableford setup (round-level) + result
# ---------------------------------------------------------------------------

class StablefordSetupView(APIView):
    """
    GET  /api/rounds/{id}/stableford/setup/  → current config (or defaults).
    POST same — save the points table + handicap (net%/gross) + money, mark the
    round's `stableford` game active.
    """
    _PTS = ['pts_albatross', 'pts_eagle', 'pts_birdie',
            'pts_par', 'pts_bogey', 'pts_double']

    def _config_dict(self, config):
        return {
            'configured'         : True,
            'handicap_mode'      : config.handicap_mode,
            'net_percent'        : config.net_percent,
            'payout_style'       : config.payout_style,
            'per_point_rate'     : float(config.per_point_rate),
            'per_point_mode'     : config.per_point_mode,
            'loss_cap'           : (float(config.loss_cap)
                                    if config.loss_cap is not None else None),
            'entry_fee'          : float(config.entry_fee),
            'payouts'            : config.payouts or [],
            'excluded_player_ids': config.excluded_player_ids or [],
            'participant_player_ids': config.participant_player_ids or [],
            **{k: getattr(config, k) for k in self._PTS},
        }

    @staticmethod
    def _count_players(round_obj):
        return sum(
            1 for fs in round_obj.foursomes.all()
            for m in fs.memberships.all() if not m.player.is_phantom
        )

    def get(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from games.models import StablefordGame
        config = StablefordGame.objects.filter(round=round_obj).first()
        num = self._count_players(round_obj)
        if config is not None:
            return Response({'num_players': num, **self._config_dict(config)})
        return Response({
            'num_players'        : num,
            'configured'         : False,
            'handicap_mode'      : round_obj.handicap_mode
                                   if round_obj.handicap_mode in ('net', 'gross')
                                   else 'net',
            'net_percent'        : round_obj.net_percent,
            'payout_style'       : 'pool',
            'per_point_rate'     : 0.00,
            'per_point_mode'     : 'average',
            'loss_cap'           : None,
            'entry_fee'          : 0.00,
            'payouts'            : [],
            'excluded_player_ids': [],
            'pts_albatross': 5, 'pts_eagle': 4, 'pts_birdie': 3,
            'pts_par': 2, 'pts_bogey': 1, 'pts_double': 0,
        })

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from api.serializers import StablefordSetupSerializer
        ser = StablefordSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        from games.models import StablefordGame
        config, _ = StablefordGame.objects.update_or_create(
            round=round_obj,
            defaults={
                'handicap_mode'      : d['handicap_mode'],
                'net_percent'        : d['net_percent'],
                'payout_style'       : d['payout_style'],
                'per_point_rate'     : d['per_point_rate'],
                'per_point_mode'     : d['per_point_mode'],
                'loss_cap'           : d.get('loss_cap'),
                'entry_fee'          : d['entry_fee'],
                'payouts'            : d['payouts'],
                'excluded_player_ids': d.get('excluded_player_ids', []),
                'participant_player_ids': d.get('participant_player_ids', []),
                **{k: d[k] for k in self._PTS},
            },
        )
        if 'stableford' not in (round_obj.active_games or []):
            round_obj.active_games = list(round_obj.active_games or []) + ['stableford']
            round_obj.save(update_fields=['active_games'])
        return Response(self._config_dict(config),
                        status=status.HTTP_201_CREATED)


class StablefordResultView(APIView):
    """GET /api/rounds/{id}/stableford/ → ranked standings + table + pool."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.stableford import stableford_summary
        return Response(stableford_summary(round_obj))


# ---------------------------------------------------------------------------
# Tilt setup (round-level) + result + hole card
# ---------------------------------------------------------------------------

class TiltSetupView(APIView):
    """
    GET  /api/rounds/{id}/tilt/setup/  → current config (or defaults).
    POST same — handicap (net% or gross) + the standard pool; marks the
    round's `tilt` game active. The points table is fixed and not stored.
    """

    @staticmethod
    def _config_dict(config):
        return {
            'configured'         : True,
            'handicap_mode'      : config.handicap_mode,
            'net_percent'        : config.net_percent,
            'entry_fee'          : float(config.entry_fee),
            'payouts'            : config.payouts or [],
            'excluded_player_ids': config.excluded_player_ids or [],
        }

    @staticmethod
    def _count_players(round_obj):
        return sum(1 for fs in round_obj.foursomes.all()
                   for m in fs.memberships.all() if not m.player.is_phantom)

    def get(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from games.models import TiltGame
        config = TiltGame.objects.filter(round=round_obj).first()
        num = self._count_players(round_obj)
        if config is not None:
            return Response({'num_players': num, **self._config_dict(config)})
        return Response({
            'num_players': num, 'configured': False,
            'handicap_mode': (round_obj.handicap_mode
                              if round_obj.handicap_mode in ('net', 'gross')
                              else 'net'),
            'net_percent': round_obj.net_percent,
            'entry_fee': 0.00, 'payouts': [], 'excluded_player_ids': [],
        })

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from api.serializers import TiltSetupSerializer
        ser = TiltSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from games.models import TiltGame
        config, _ = TiltGame.objects.update_or_create(
            round=round_obj,
            defaults={
                'handicap_mode'      : d['handicap_mode'],
                'net_percent'        : d['net_percent'],
                'entry_fee'          : d['entry_fee'],
                'payouts'            : d['payouts'],
                'excluded_player_ids': d.get('excluded_player_ids', []),
            },
        )
        if 'tilt' not in (round_obj.active_games or []):
            round_obj.active_games = list(round_obj.active_games or []) + ['tilt']
            round_obj.save(update_fields=['active_games'])
        return Response(self._config_dict(config),
                        status=status.HTTP_201_CREATED)


class TiltResultView(APIView):
    """GET /api/rounds/{id}/tilt/ → ranked standings + the pot."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.tilt import tilt_summary
        return Response(tilt_summary(round_obj))


class TiltHoleCardView(APIView):
    """GET /api/foursomes/{id}/tilt/hole/{hole}/ — the tray's card for a hole
    the screen did not get with a save."""
    def get(self, request, pk, hole):
        foursome = foursome_for_scorer(request.user, pk)
        from services.tilt import tilt_hole_card
        return Response(tilt_hole_card(foursome, int(hole)))


# ---------------------------------------------------------------------------
# Pink Ball setup (round-level) + per-foursome order
# ---------------------------------------------------------------------------

class PinkBallSetupView(APIView):
    """
    GET  /api/rounds/{id}/pink-ball/setup/
        Returns current config (game_name, entry_fee, payouts) plus each
        foursome's current ball order and player list.

    POST /api/rounds/{id}/pink-ball/setup/
        Save game_name, entry_fee, and payouts. The name is REQUIRED — the
        app never asks the colour, and Save does not fire until the ball has
        a name (spec §6).
    """

    @staticmethod
    def _foursome_data(fs):
        real_members = (
            fs.memberships.filter(player__is_phantom=False)
                          .select_related('player')
                          .order_by('id')
        )
        from games.models import PinkBallResult
        result = PinkBallResult.objects.filter(round=fs.round, foursome=fs).first()
        return {
            'foursome_id'      : fs.pk,
            'group_number'     : fs.group_number,
            'players'          : [
                {'id': m.player.pk, 'name': m.player.name,
                 'short_name': m.player.short_name}
                for m in real_members
            ],
            'order'            : fs.pink_ball_order or [],
            'eliminated_on_hole': result.eliminated_on_hole if result else None,
        }

    @staticmethod
    def _count_players(round_obj):
        return sum(
            1
            for fs in round_obj.foursomes.all()
            for m in fs.memberships.all()
            if not m.player.is_phantom
        )

    def get(self, request, pk):
        round_obj = get_object_or_404(
            Round.objects.prefetch_related('foursomes__memberships__player'),
            pk=pk,
        )
        num_players = self._count_players(round_obj)
        from games.models import PinkBallConfig
        try:
            config      = round_obj.pink_ball_config
            configured  = True
            game_name   = config.game_name
            entry_fee   = float(config.entry_fee)
            payouts     = config.payouts or []
        except PinkBallConfig.DoesNotExist:
            configured  = False
            # No default and no memory of last week: the field starts empty
            # every tournament.
            game_name   = ''
            entry_fee   = 0.00
            payouts     = []

        foursomes_data = [
            self._foursome_data(fs)
            for fs in round_obj.foursomes.order_by('group_number')
        ]
        return Response({
            'configured' : configured,
            'game_name'  : game_name,
            # Back-compat for builds shipped before the colour became a name
            # (migration games/0067). They read 'ball_color' and fall back to
            # 'Pink' when it is absent, which would silently rename every
            # group's game. Echoing it keeps installed builds honest; drop
            # this once no build in the wild reads it.
            'ball_color' : game_name,
            'entry_fee'  : entry_fee,
            'payouts'    : payouts,
            'num_players': num_players,
            'foursomes'  : foursomes_data,
        })

    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from api.serializers import PinkBallSetupSerializer
        ser = PinkBallSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data
        from games.models import PinkBallConfig
        config, _ = PinkBallConfig.objects.update_or_create(
            round    = round_obj,
            defaults = {
                'game_name' : d['game_name'],
                'entry_fee' : d['entry_fee'],
                'payouts'   : d['payouts'],
            },
        )
        return Response({
            'configured': True,
            'game_name' : config.game_name,
            # Legacy echo, same as the GET above — see migration games/0067.
            'ball_color': config.game_name,
            'entry_fee' : float(config.entry_fee),
            'payouts'   : config.payouts or [],
        }, status=status.HTTP_201_CREATED)


# ---------------------------------------------------------------------------
# Course import from GolfCourseAPI (golfcourseapi.com)
# ---------------------------------------------------------------------------

class GolfApiSearchView(APIView):
    """
    GET /api/courses/golf-api/search/?q={query}

    Proxies a course-name search to GolfCourseAPI and annotates each result
    with whether the course already exists in the local database.
    Staff only — regular players don't manage the course library.
    """
    def get(self, request):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only staff members can search for courses.'},
                status=status.HTTP_403_FORBIDDEN,
            )
        query = request.query_params.get('q', '').strip()
        if len(query) < 2:
            return Response(
                {'detail': 'Please enter at least 2 characters to search.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        from services.golf_api_client import search_courses
        try:
            courses = search_courses(query)
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
        except Exception as exc:
            import traceback, logging
            logging.getLogger(__name__).error('GolfCourseAPI search error:\n%s', traceback.format_exc())
            return Response(
                {'detail': str(exc)},
                status=status.HTTP_502_BAD_GATEWAY,
            )

        # Annotate with local DB existence.
        # Match on the canonical course name we'd assign on import.
        from core.models import Course as CourseModel
        existing_names = set(
            CourseModel.objects
            .for_account(request.user.account)
            .values_list('name', flat=True)
        )
        for c in courses:
            c['already_imported'] = _course_display_name(c) in existing_names

        return Response({'courses': courses})


class GolfApiCourseDetailView(APIView):
    """
    GET /api/courses/golf-api/courses/{course_id}/

    Fetches a single course from GolfCourseAPI (tees + holes) and annotates
    with local-DB existence.  Used by the mobile app to preview tee sets
    before committing to an import.
    """
    def get(self, request, course_id):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only staff members can fetch course details.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        from services.golf_api_client import fetch_course
        try:
            course = fetch_course(course_id)
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
        except Exception as exc:
            import traceback, logging
            logging.getLogger(__name__).error('GolfCourseAPI detail error:\n%s', traceback.format_exc())
            return Response(
                {'detail': f'Golf API error: {exc}'},
                status=status.HTTP_502_BAD_GATEWAY,
            )

        from core.models import Course as CourseModel
        existing_names = set(
            CourseModel.objects
            .for_account(request.user.account)
            .values_list('name', flat=True)
        )
        course['already_imported'] = _course_display_name(course) in existing_names

        return Response(course)


#: `Bridges (The)` -> `The Bridges`. Upstream files clubs under a trailing
#: parenthesised article, the way a library would.
_TRAILING_ARTICLE = re.compile(r'^(.*?),?\s*\((the|an|a)\)\s*$', re.IGNORECASE)


def _uninvert(name: str) -> str:
    """Put a trailing parenthesised article back at the front.

    **Reported from San Ramon, 18 Oct 2026.** The Bridges Golf Club "did not
    come up". It did -- second in the list -- as `Bridges (The)`, sitting
    between "Waushara Country Club — Bridges" and "The Bridges — Winona, MN",
    and it reads as a different course from the one you played. The row has
    to be recognisable, not merely present.

    This is the only fix of the three I made that addresses what he actually
    typed: stripping a LEADING article helps somebody who types "The
    Bridges", and he typed "Bridges".
    """
    m = _TRAILING_ARTICLE.match((name or '').strip())
    if not m:
        return (name or '').strip()
    stem, article = m.group(1).strip(), m.group(2)
    # `(The)` on its own is not a name to invert.
    return f'{article.capitalize()} {stem}' if stem else (name or '').strip()


def _course_display_name(api_course: dict) -> str:
    """
    Build the canonical name we store locally for a course returned by
    GolfCourseAPI.  If club_name and course_name differ (the club has
    multiple courses), we disambiguate; otherwise we use club_name alone.

    Both halves are un-inverted first, so a course is stored and shown under
    the name a golfer would say out loud.
    """
    club   = _uninvert(api_course.get('club_name')   or '')
    course = _uninvert(api_course.get('course_name') or '')
    if course and course != club:
        return f'{club} — {course}'
    return club


class CoursePasteView(APIView):
    """
    POST /api/courses/paste/

    Hand-import a course (or re-rate an existing one's tees) from a
    pasted scorecard.  See services.course_paste for the input
    format.

    Body:
        {
          "name":              "Pebble Beach",   # required when not replacing
          "replace_course_id": null|int,         # update tees in-place on this course
          "paste":             "<multi-line blob>",
          "dry_run":           false             # true → just parse + return preview
        }

    Returns the same shape CourseDetailView does (CourseSerializer
    with nested tees), so the client can render the updated state.
    On dry_run=true returns the parsed structure WITHOUT a Course
    being persisted, so the mobile preview can show what would be
    saved before the user commits.
    """
    def post(self, request):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can paste-import courses.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        body          = request.data or {}
        paste_text    = (body.get('paste') or '').strip()
        if not paste_text:
            return Response(
                {'detail': 'Provide a "paste" string with tee specs '
                           'and 18 hole rows.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        from services.course_paste import (
            parse_paste, apply_parse, CoursePasteError,
        )

        try:
            parsed = parse_paste(paste_text)
        except CoursePasteError as exc:
            # parse_paste raises a DRF ValidationError so we can let
            # it bubble to a 400 directly — but we want the message
            # to land on a `paste` key the mobile can highlight.
            detail = exc.detail if isinstance(exc.detail, list) \
                else [exc.detail]
            return Response(
                {'paste': detail},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if body.get('dry_run'):
            return Response({
                'preview': True,
                'tees':    [
                    {
                        'name':          t['name'],
                        'slope':         t['slope'],
                        'course_rating': str(t['course_rating']),
                        'par':           t['par'],
                        'sex':           t['sex'],
                    }
                    for t in parsed['tees']
                ],
                'holes':   parsed['holes'],
            })

        replace_id = body.get('replace_course_id')
        if replace_id:
            course = account_get_or_404(
                Course, request.user.account, pk=replace_id,
            )
            updated = apply_parse(
                request.user.account, parsed, replace_course=course,
            )
        else:
            name = (body.get('name') or '').strip()
            if not name:
                return Response(
                    {'name': 'Course name is required when creating '
                             'a new course.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            updated = apply_parse(
                request.user.account, parsed, course_name=name,
            )

        # Re-fetch to load the freshly-attached tees.
        updated.refresh_from_db()
        return Response(
            CourseSerializer(updated).data,
            status=status.HTTP_201_CREATED if not replace_id
                   else status.HTTP_200_OK,
        )


class TeePasteView(APIView):
    """
    POST /api/courses/{pk}/tees/paste/

    Add (or re-rate) a single tee on an existing course using its
    own per-hole par + stroke index + yards.  Use this when:
      * combo tees aren't in the GolfCourseAPI catalogue,
      * men's and women's stroke indexes differ on the same hole,
      * one specific tee got re-rated by USGA and the others stayed
        the same.

    Body:
        {
          "name":          "White",      # required
          "slope":         130,
          "course_rating": "70.1",
          "sex":           "M" | "W" | null,
          "paste":         "<18 hole rows>",
          "dry_run":       false
        }

    Hole rows: 18 lines of "<hole> <par> <si> <yards>".  An
    optional first row of column headers ("Hole Par SI Yards") is
    accepted and ignored.

    Returns the parent course's full payload (CourseSerializer)
    so the client refreshes the per-course tees list in one shot.
    Matching tees update IN PLACE — the Tee pk is preserved, so
    rounds played on that tee aren't disturbed.
    """
    def post(self, request, pk):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can paste tees.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        course = account_get_or_404(
            Course, request.user.account, pk=pk,
        )

        body = request.data or {}
        name   = (body.get('name') or '').strip()
        if not name:
            return Response(
                {'name': 'Tee name is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        try:
            slope  = int(body.get('slope'))
            from decimal import Decimal
            rating = Decimal(str(body.get('course_rating')))
        except (TypeError, ValueError):
            return Response(
                {'detail': 'slope must be an int and course_rating a '
                           'number.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        sex_raw = body.get('sex')
        if sex_raw in ('M', 'W', None, ''):
            sex = sex_raw or None
        elif sex_raw in ('U', 'unisex'):
            sex = None
        else:
            return Response(
                {'sex': 'sex must be "M", "W", or null.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        paste = (body.get('paste') or '').strip()
        if not paste:
            return Response(
                {'paste': 'Provide 18 hole rows in the paste.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        from services.course_paste import (
            parse_single_tee_holes, apply_single_tee, CoursePasteError,
        )

        try:
            holes = parse_single_tee_holes(paste)
        except CoursePasteError as exc:
            detail = exc.detail if isinstance(exc.detail, list) \
                else [exc.detail]
            return Response(
                {'paste': detail},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if not (55 <= slope <= 155):
            return Response(
                {'slope': f'Slope {slope} must be 55-155.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        from decimal import Decimal as _D
        if not (_D('60') <= rating <= _D('80')):
            return Response(
                {'course_rating': f'Rating {rating} must be 60-80.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if body.get('dry_run'):
            return Response({
                'preview': True,
                'tee': {
                    'name':          name,
                    'slope':         slope,
                    'course_rating': str(rating),
                    'sex':           sex,
                    'par':           sum(h['par'] for h in holes),
                },
                'holes': holes,
            })

        apply_single_tee(
            course,
            tee_name=name, slope=slope, course_rating=rating,
            sex=sex, holes=holes,
        )
        course.refresh_from_db()
        return Response(
            CourseSerializer(course).data,
            status=status.HTTP_200_OK,
        )


class CourseImportView(APIView):
    """
    POST /api/courses/import/
    Body:
        {
            "course_id"   : 99,      # GolfCourseAPI numeric course ID (required)
            "force_update": false    # True = overwrite tees if course already exists
        }

    Fetches the full course from GolfCourseAPI, creates (or updates) the
    local Course and Tee records, and returns the saved Course with its tees.

    Already-exists behaviour
    ~~~~~~~~~~~~~~~~~~~~~~~~
    * force_update = false (default): returns HTTP 409 with the existing
      course data so the mobile can offer the user a Skip/Update choice.
    * force_update = true: deletes all existing Tee rows for the course and
      re-creates them from the API data.  The Course row itself is preserved
      (rounds referencing it stay intact).
    """
    @transaction.atomic
    def post(self, request):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only staff members can import courses.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        course_id    = request.data.get('course_id')
        force_update = bool(request.data.get('force_update', False))

        if not course_id:
            return Response(
                {'detail': 'course_id is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        from services.golf_api_client import fetch_course
        try:
            api_course = fetch_course(course_id)
        except ValueError as exc:
            return Response({'detail': str(exc)}, status=status.HTTP_503_SERVICE_UNAVAILABLE)
        except Exception as exc:
            return Response(
                {'detail': f'Golf API error: {exc}'},
                status=status.HTTP_502_BAD_GATEWAY,
            )

        course_name = _course_display_name(api_course)
        if not course_name:
            return Response(
                {'detail': 'API returned a course with no name.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Quality gate — reject courses with broken hole data (e.g. all-18
        # stroke indexes) BEFORE they poison the shared catalog and every
        # account that later copies from it.  Runs before any DB write.
        from services.course_quality import (
            assert_course_quality, CourseQualityError,
        )
        try:
            assert_course_quality(api_course)
        except CourseQualityError as exc:
            # Announce it.  A refusal writes NOTHING -- that is the gate doing
            # its job -- so without this there is no record that anybody tried,
            # and the view's own log line below describes successful imports
            # only.  A golf club once had to email us because a member could
            # not add their own course and we could not identify him.
            from core.models import (
                CatalogCourse as _CatalogCourse, Course as _Course,
            )
            from services.catalog import (
                clone_catalog_to_account as _clone_to_account,
            )
            from services.course_import_report import report_import_refusal
            from .serializers import CourseSerializer as _CourseSerializer

            # A KNOWN-GOOD COPY WE ALREADY HOLD BEATS AN UPSTREAM REGRESSION.
            # The shared catalog is where every other add path reads from --
            # the picker's `catalog` branch clones it without re-running this
            # gate -- so serving it here is the same trust decision, not a new
            # one.  What it buys is that somebody else's bad edit upstream can
            # no longer block a member from a course we demonstrably have.
            # The operator is still told, because the upstream record is still
            # wrong and our copy may be missing tees added since.
            held = (_CatalogCourse.objects
                    .filter(golf_api_id=str(course_id)).first())
            if held is not None and held.tees.exists():
                report_import_refusal(request.user, course_id, course_name,
                                      exc.problems, served_from_catalog=True)
                mine = (_Course.objects
                        .for_account(request.user.account)
                        .filter(golf_api_id=str(course_id)).first())
                if mine is not None and not force_update:
                    # The same 409 the normal path returns, so "already exists
                    # -- use Update" keeps working rather than reading as a
                    # fresh import that did nothing.
                    return Response(
                        {'already_exists': True,
                         'course': _CourseSerializer(mine).data},
                        status=status.HTTP_409_CONFLICT,
                    )
                course_obj, _ = _clone_to_account(
                    held, request.user.account,
                    replace_tees=bool(force_update),
                )
                return Response(
                    {
                        'course' : _CourseSerializer(course_obj).data,
                        'warning': (
                            f'Added from our own copy of {course_name}. The '
                            f'course database has a problem with this record '
                            f'and we have been notified.'
                        ),
                        'problems': exc.problems,
                    },
                    status=status.HTTP_201_CREATED,
                )

            report_import_refusal(request.user, course_id, course_name,
                                  exc.problems)

            # `detail` is what the GOLFER reads -- friendlyError() hands it
            # straight to a red snackbar -- so it must be about his situation,
            # not about ours.  It briefly led with the gate's own first problem,
            # which is accurate and unreadable: a member was shown a sentence
            # about handicap allocation and an 18-integer stroke-index array,
            # in red, for four seconds.  The technical reason lives in
            # `problems`, which the operator alert and the console render.
            #
            # "We have been told" is only honest because report_import_refusal
            # above actually tells somebody.  Do not keep this wording if that
            # call ever goes away.
            return Response(
                {
                    'detail': (
                        f"We don't have complete scorecard data for "
                        f"{course_name} yet, so it can't be added. We've been "
                        f"told about it and will get it fixed."
                    ),
                    'problems': exc.problems,
                },
                status=status.HTTP_422_UNPROCESSABLE_ENTITY,
            )

        from core.models import Course as CourseModel, Tee as TeeModel
        from services.catalog import (
            upsert_catalog_course, clone_catalog_to_account,
        )
        from .serializers import CourseSerializer

        # Detect an existing copy in THIS account — prefer the stable
        # golf_api_id, fall back to name for courses imported before it existed.
        existing = (
            CourseModel.objects
            .for_account(request.user.account)
            .filter(golf_api_id=str(course_id))
            .first()
            or CourseModel.objects
            .for_account(request.user.account)
            .filter(name=course_name)
            .first()
        )

        if existing and not force_update:
            return Response(
                {
                    'already_exists': True,
                    'course'        : CourseSerializer(existing).data,
                },
                status=status.HTTP_409_CONFLICT,
            )

        import logging as _logging
        _log = _logging.getLogger(__name__)
        tees = api_course.get('tees', [])
        _log.info(
            'CourseImportView: course_id=%s name=%r tee_count=%d',
            course_id, course_name, len(tees),
        )
        incomplete_tees = [
            t.get('name', '?') for t in tees if len(t.get('holes', [])) != 18
        ]
        for name in incomplete_tees:
            _log.warning('Tee "%s" imported without full 18-hole data.', name)

        # A tee whose STATED total disagrees with the sum of its holes.  This
        # goes to US and never into `result` -- a golfer does not care that a
        # total is four yards out, and yards feed the display and the combo-tee
        # indicator rather than scoring.  `result['warning']` below is the
        # user-facing channel and must stay free of this.
        from services.course_quality import yardage_notes
        from services.course_import_report import report_yardage_notes
        report_yardage_notes(request.user, course_id, course_name,
                             yardage_notes(api_course))

        # ── Upsert the shared catalog, then copy-on-add into this account ─────
        catalog_course = upsert_catalog_course(api_course, course_id, course_name)
        # Backfill provenance on a legacy name-matched copy so future re-imports
        # dedupe by golf_api_id.
        if existing is not None and not existing.golf_api_id:
            existing.golf_api_id = str(course_id)
            existing.save(update_fields=['golf_api_id'])
        course_obj, created = clone_catalog_to_account(
            catalog_course, request.user.account,
            replace_tees=existing is not None,  # force_update path refreshes tees
        )

        tee_count = TeeModel.objects.filter(course=course_obj).count()
        result = {
            'already_exists' : existing is not None,
            'created'        : created,
            'tees_imported'  : tee_count,
            'course'         : CourseSerializer(course_obj).data,
        }
        if incomplete_tees:
            result['warning'] = (
                f'The following tees were imported without full hole data '
                f'(slope/rating/par are correct, but per-hole handicap '
                f'allocation will be unavailable): {", ".join(incomplete_tees)}'
            )
        return Response(result, status=status.HTTP_201_CREATED)


class CatalogCourseListView(APIView):
    """
    GET /api/catalog/courses/?q=<text>

    Search the SHARED course catalog (deduped across all accounts by
    golf_api_id) by name or city.  This is the fast, free, network-shared source
    a user adds courses from — a friend's imported course shows up here with no
    re-import.  Each result carries `already_in_account` so the UI can show what
    the caller has already added.
    """
    def get(self, request):
        from django.db.models import Q
        from core.models import CatalogCourse, Course as CourseModel
        from .serializers import CatalogCourseSerializer

        q = (request.query_params.get('q') or '').strip()
        qs = CatalogCourse.objects.all()
        if q:
            qs = qs.filter(Q(name__icontains=q) | Q(city__icontains=q))
        qs = qs.prefetch_related('tees')[:50]

        owned_api_ids = set(
            CourseModel.objects
            .for_account(request.user.account)
            .exclude(golf_api_id__isnull=True)
            .values_list('golf_api_id', flat=True)
        )
        data = CatalogCourseSerializer(
            qs, many=True, context={'owned_api_ids': owned_api_ids},
        ).data
        return Response({'courses': data})


class CatalogCourseAddView(APIView):
    """
    POST /api/catalog/courses/<pk>/add/

    Copy-on-add: clone a shared catalog course into the caller's account
    (no GolfCourseAPI call).  Idempotent — returns the existing copy if the
    account already has it.  The clone is account-owned, so tee priority and
    any edits stay local.
    """
    def post(self, request, pk):
        from core.models import CatalogCourse
        from services.catalog import clone_catalog_to_account
        from .serializers import CourseSerializer

        catalog_course = get_object_or_404(CatalogCourse, pk=pk)
        course, created = clone_catalog_to_account(
            catalog_course, request.user.account,
        )
        return Response(
            {'created': created, 'course': CourseSerializer(course).data},
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )


class CourseFindView(APIView):
    """
    GET /api/courses/find/?q=<text>

    Unified, one-box course search.  Merges three sources into a single deduped
    list so the user just types a course name and picks — no visible "search the
    catalog, then search the full database" steps:
      1. the caller's own account courses (instant select, no add),
      2. the shared catalog (clone-on-add, no GolfCourseAPI call),
      3. a live GolfCourseAPI search (imported with its tees on selection).

    GET /api/courses/find/?near=home[&radius=<miles>]

    GET /api/courses/find/?near=me&lat=<deg>&lng=<deg>[&radius=<miles>]

    The same three sources ranked by DISTANCE instead of matched on text,
    from the golfer's home course or from the device. Radius defaults to 25
    miles and is clamped to 50, which is the API's own ceiling.

    **`near=me` is the one that carries a privacy declaration** — the
    position is cut to two decimal places before anything is done with it,
    and its distances come back in whole miles because that is the
    resolution the anchor justifies. It returns the nearest
    `_NEAR_ME_LIMIT` rows; the merged list at 25 miles runs to twenty-odd,
    which is a list you work through rather than a list you glance at. `docs/location-permission.md` is the
    record. `near=home` predates it and has no client surface.
    Dedup is by golf_api_id, then by (name, city), preferring the cheapest add
    path (account > catalog > api) so a course in more than one source appears
    once.  The GolfCourseAPI call is BEST-EFFORT: if it errors or times out, the
    local results still return — the picker never breaks on a slow upstream.

    Each result carries `source` + the id the client needs to add it:
      * source=account → course_id  (already owned; just select it)
      * source=catalog → catalog_id (POST /catalog/courses/<id>/add/)
      * source=api     → golf_api_id (POST /courses/import/)
    """
    #: Rows a `?near=me` search returns — the design's "top 10".
    #:
    #: Trimmed from the MERGED list, not from the upstream slice: local and
    #: catalog rows are in the ranking too, so capping the API call alone
    #: would still hand back twenty-odd. The upstream call still asks for its
    #: full 25 — quota is charged per request, not per row, so asking for
    #: fewer saves nothing and costs dedup headroom when a row is dropped as
    #: a duplicate of one we already own.
    #:
    #: `?near=home` keeps the old 60. It has no client surface, and a cap is
    #: a presentation choice that belongs with the screen that presents.
    _NEAR_ME_LIMIT = 10

    #: Degrees of latitude to a mile. Longitude shrinks towards the poles,
    #: which is why the box below divides by cos(lat).
    _MILES_PER_DEG_LAT = 69.0

    def _bbox(self, lat, lng, radius_miles):
        """A SQL-able superset of the circle, to avoid haversine-ing the world.

        Deliberately a SUPERSET: it over-selects at the corners and the real
        distance filters those out. A box that tried to be exact would drop
        courses that are genuinely inside the radius.
        """
        import math
        dlat = radius_miles / self._MILES_PER_DEG_LAT
        # cos() collapses to 0 at the poles and would make the box infinite.
        cos  = max(math.cos(math.radians(float(lat))), 0.01)
        dlng = radius_miles / (self._MILES_PER_DEG_LAT * cos)
        lat, lng = float(lat), float(lng)
        return lat - dlat, lat + dlat, lng - dlng, lng + dlng

    def _near_home(self, request):
        """`?near=home` — the same three sources, ranked by distance.

        **Anchored on the golfer's own home course, never on the device.**
        The app asks for no location permission and declares none, and
        keeping that true is worth more than the convenience of a GPS fix
        (see `docs/` and the privacy section of CLAUDE.md). A future
        `?near=me` with explicit coordinates is a separate, deliberate
        decision that carries an App Privacy declaration, a privacy-policy
        rewrite and a Play Data-safety update with it.

        Never errors on a golfer who has not set one up: it answers with an
        empty list and a sentence saying what to do, because this is a
        picker and a picker that throws is worse than one that is empty.
        """
        from core.models import CatalogCourse, Course as CourseModel
        from services.geo import haversine_miles

        player = getattr(request.user, 'player_profile', None)
        home   = getattr(player, 'home_course', None) if player else None
        if home is None:
            return Response({'courses': [], 'anchor': None,
                             'detail': 'Set a home course to see courses near you.'})
        if home.latitude is None or home.longitude is None:
            return Response({'courses': [], 'anchor': None,
                             'detail': f'{home.name} has no map position, so there '
                                       'is nothing to measure from. A course added '
                                       'by hand carries no coordinates; one found '
                                       'through the course database does.'})

        radius = self._radius(request)
        return self._ranked_by_distance(
            request,
            float(home.latitude), float(home.longitude), radius,
            anchor={'course_id': home.id, 'name': home.name,
                    'radius_miles': radius, 'coarse': False},
            # The anchor is a stored course position, so a tenth of a mile is
            # a figure we actually have. `?near=me`'s is not — see `_near_me`.
            places=1,
        )

    def _radius(self, request):
        """Miles, defaulted to 25 and clamped to the API's own 50 ceiling."""
        try:
            radius = int(request.query_params.get('radius') or 25)
        except (TypeError, ValueError):
            radius = 25
        return max(1, min(radius, 50))

    def _near_me(self, request):
        """`?near=me&lat=&lng=` — the same three sources, from the device.

        **The position is coarsened again here** (`geo.coarse_position`), not
        trusted from the client: see that function for why the server has to
        own that guarantee rather than inherit it.

        Distances come back in WHOLE miles, which is the one way this differs
        from `?near=home`. At ~1.1 km of anchor slack a tenth is a digit we
        do not have, and printing one invites "that is not 2.4 miles" from a
        golfer standing in the car park.

        A malformed coordinate is a **400**, deliberately unlike the missing
        home course above: that is a state the golfer is in and a picker
        answers it with a sentence, where this is a client fault and an empty
        list would hide it.
        """
        from services.geo import coarse_position

        lat, lng = coarse_position(request.query_params.get('lat'),
                                   request.query_params.get('lng'))
        if lat is None or lng is None:
            return Response(
                {'detail': 'near=me needs a valid lat and lng.'},
                status=status.HTTP_400_BAD_REQUEST)

        radius = self._radius(request)
        return self._ranked_by_distance(
            request, lat, lng, radius,
            anchor={'course_id': None, 'name': None,
                    'radius_miles': radius, 'coarse': True},
            places=0,
            limit=self._NEAR_ME_LIMIT,
        )

    def _ranked_by_distance(self, request, lat, lng, radius, anchor, places,
                            limit=60):
        """The three sources merged and ranked by distance from (lat, lng).

        Shared by both anchors so there is one dedup, one best-effort
        upstream call and one sort. `places` is the resolution the ANCHOR
        justifies — rows are built and sorted on the real distance and
        quantised once at the end, so rounding to whole miles cannot
        reorder the list.
        """

        from core.models import CatalogCourse, Course as CourseModel
        from services.course_quality import country_contradiction
        from services.geo import haversine_miles

        lo_lat, hi_lat, lo_lng, hi_lng = self._bbox(lat, lng, radius)
        account = request.user.account

        out, seen_api, seen_name = [], set(), set()

        def name_key(name, city):
            return f'{(name or "").strip().lower()}|{(city or "").strip().lower()}'

        def within(obj):
            d = haversine_miles(lat, lng, obj.latitude, obj.longitude)
            return d if (d is not None and d <= radius) else None

        # 1. The account's own courses — already owned, so instant select.
        own = (CourseModel.objects.for_account(account)
               .filter(doubled_of__isnull=True,   # a played-twice copy is not a venue
                       latitude__range=(lo_lat, hi_lat),
                       longitude__range=(lo_lng, hi_lng))
               .prefetch_related('tees'))
        for c in own:
            d = within(c)
            if d is None:
                continue
            out.append({
                'source': 'account', 'name': c.name, 'distance': d,
                'city': c.city, 'state': c.state, 'country': c.country,
                'course_id': c.id, 'catalog_id': None,
                'golf_api_id': c.golf_api_id or '', 'in_account': True,
                'tee_count': sum(1 for t in c.tees.all() if t.is_current),
            })
            if c.golf_api_id:
                seen_api.add(str(c.golf_api_id))
            seen_name.add(name_key(c.name, c.city))

        # 2. The shared catalog — clone-on-add, and costs no API call.
        cat = (CatalogCourse.objects
               .filter(latitude__range=(lo_lat, hi_lat),
                       longitude__range=(lo_lng, hi_lng))
               .prefetch_related('tees'))
        for cc in cat:
            d = within(cc)
            if d is None or str(cc.golf_api_id) in seen_api:
                continue
            if name_key(cc.name, cc.city) in seen_name:
                continue
            out.append({
                'source': 'catalog', 'name': cc.name, 'distance': d,
                'city': cc.city, 'state': cc.state, 'country': cc.country,
                'course_id': None, 'catalog_id': cc.id,
                'golf_api_id': cc.golf_api_id, 'in_account': False,
                'tee_count': cc.tees.count(),
            })
            seen_api.add(str(cc.golf_api_id))
            seen_name.add(name_key(cc.name, cc.city))

        # 3. Live proximity — best-effort, exactly like the search branch.
        try:
            from services.golf_api_client import courses_near
            api_courses = courses_near(lat, lng, radius=radius)
        except Exception:
            import logging, traceback
            logging.getLogger(__name__).warning(
                'CourseFind(near): GolfCourseAPI proximity failed; returning '
                'local results only:\n%s', traceback.format_exc())
            api_courses = []
        for ac in api_courses:
            aid = str(ac.get('id') or '').strip()
            if not aid or aid in seen_api:
                continue
            # A row that disagrees with itself about which country it is in
            # has nothing to offer a list ranked purely by position. Logged
            # rather than dropped quietly: this hides a course, and if the
            # rule ever eats a real one we want to be able to see that it
            # did. Name search is unaffected.
            contradiction = country_contradiction(ac)
            if contradiction:
                import logging
                logging.getLogger(__name__).warning(
                    'CourseFind(near): dropped %r — %s',
                    _course_display_name(ac), contradiction)
                continue
            name = _course_display_name(ac)
            if name_key(name, ac.get('city')) in seen_name:
                continue
            out.append({
                'source': 'api', 'name': name, 'distance': ac.get('distance'),
                'city': ac.get('city', ''), 'state': ac.get('state', ''),
                'country': ac.get('country', ''),
                'course_id': None, 'catalog_id': None, 'golf_api_id': aid,
                'in_account': False, 'tee_count': None,
            })
            seen_api.add(aid)
            seen_name.add(name_key(name, ac.get('city')))

        # Nearest first. A row whose distance the API omitted sorts last
        # rather than first, which is where `None` would otherwise land.
        # Sorted on the REAL distance, before quantising, so two courses a
        # few hundred yards apart cannot swap places merely because both
        # round to the same whole mile.
        out.sort(key=lambda r: (r['distance'] is None, r['distance'] or 0.0))
        for row in out:
            if row['distance'] is not None:
                row['distance'] = (round(row['distance'], places) if places
                                   else int(round(row['distance'])))
        return Response({'courses': out[:limit], 'anchor': anchor})

    def get(self, request):
        from django.db.models import Q
        from core.models import CatalogCourse, Course as CourseModel

        near = (request.query_params.get('near') or '').strip().lower()
        if near == 'home':
            return self._near_home(request)
        if near == 'me':
            return self._near_me(request)

        q = (request.query_params.get('q') or '').strip()
        if len(q) < 2:
            return Response({'courses': []})

        # The account and catalog halves match on the same terms the upstream
        # search gets, so a leading article does not quietly exclude a course
        # already owned. "The Bridges" has to find a row stored as
        # "Bridges (The)" here too. See services.golf_api_client.search_terms.
        from services.golf_api_client import search_terms
        q_local = search_terms(q)

        account = request.user.account
        out = []
        seen_api = set()    # golf_api_id strings already represented
        seen_name = set()   # "name|city" lowercased — dedup across sources w/o a shared id

        def name_key(name, city):
            return f'{(name or "").strip().lower()}|{(city or "").strip().lower()}'

        # 1. The caller's own courses — instant select.
        own = (CourseModel.objects
               .for_account(account)
               .filter(doubled_of__isnull=True)   # a played-twice copy is not a venue
               .filter(Q(name__icontains=q_local) | Q(city__icontains=q_local))
               .prefetch_related('tees')
               .order_by('name')[:25])
        for c in own:
            out.append({
                'source': 'account', 'name': c.name,
                'city': c.city, 'state': c.state, 'country': c.country,
                'course_id': c.id, 'catalog_id': None,
                'golf_api_id': c.golf_api_id or '',
                'in_account': True,
                # Current revisions only (uses the prefetched list, no extra query).
                'tee_count': sum(1 for t in c.tees.all() if t.is_current),
            })
            if c.golf_api_id:
                seen_api.add(str(c.golf_api_id))
            seen_name.add(name_key(c.name, c.city))

        # 2. Shared catalog — clone-on-add (free).
        cat = (CatalogCourse.objects
               .filter(Q(name__icontains=q_local) | Q(city__icontains=q_local))
               .prefetch_related('tees')
               .order_by('name')[:50])
        for cc in cat:
            if str(cc.golf_api_id) in seen_api:
                continue
            if name_key(cc.name, cc.city) in seen_name:
                continue
            out.append({
                'source': 'catalog', 'name': cc.name,
                'city': cc.city, 'state': cc.state, 'country': cc.country,
                'course_id': None, 'catalog_id': cc.id,
                'golf_api_id': cc.golf_api_id,
                'in_account': False, 'tee_count': cc.tees.count(),
            })
            seen_api.add(str(cc.golf_api_id))
            seen_name.add(name_key(cc.name, cc.city))

        # 3. Live GolfCourseAPI — best-effort; imported on selection.
        # **Best effort, but no longer SILENT.** A failure here returns a
        # shorter list that looks like a complete answer, so a course the
        # golfer is certain exists simply is not there and nothing explains
        # it. Reported 18 Oct 2026 as exactly that shape, and unprovable
        # afterwards because the logs had rotated -- which is the argument
        # for telling the client rather than only the log.
        upstream = 'ok'
        try:
            from services.golf_api_client import search_courses
            api_courses = search_courses(q)
        except Exception:
            import logging
            import traceback
            upstream = 'unavailable'
            logging.getLogger(__name__).warning(
                'CourseFind: GolfCourseAPI search failed; returning local '
                'results only:\n%s', traceback.format_exc())
            api_courses = []
        for ac in api_courses:
            aid = str(ac.get('id') or '').strip()
            if not aid or aid in seen_api:
                continue
            name = _course_display_name(ac)
            if name_key(name, ac.get('city')) in seen_name:
                continue
            out.append({
                'source': 'api', 'name': name,
                'city': ac.get('city', ''), 'state': ac.get('state', ''),
                'country': ac.get('country', ''),
                'course_id': None, 'catalog_id': None, 'golf_api_id': aid,
                'in_account': False, 'tee_count': None,
            })
            seen_api.add(aid)
            seen_name.add(name_key(name, ac.get('city')))

        # `upstream` is a sibling key: `findCourses` reads `courses` and a
        # client that has never heard of this ignores it.
        return Response({'courses': out[:60], 'upstream': upstream})


class PinkBallLostView(APIView):
    """
    POST /api/foursomes/{id}/pink-ball/lost/
        Body: {"hole_number": 12, "lost": true}

    The ball game ends for this group on that hole — or, with `lost: false`,
    it does not after all. The packet's switch can be undone until the group
    leaves the hole, and that undo is why this route exists: the flag also
    rides on the score POST, but only ever to SET, because every shipped build
    sends `pink_ball_lost: false` on every ordinary hole and honouring that
    would un-lose a ball whenever somebody corrected a score.

    Writes through `services.red_ball.record_hole`, the one place the rotation
    rule lives, so the row is filed against the carrier whose hole it actually
    is (`api/test_pink_ball_lost.py`).
    """

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import PinkBallLostSerializer
        ser = PinkBallLostSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        hole = ser.validated_data['hole_number']
        lost = ser.validated_data['lost']

        rnd = foursome.round
        if 'pink_ball' not in (rnd.active_games or []):
            return Response(
                {'detail': 'This round is not playing the ball game.'},
                status=status.HTTP_400_BAD_REQUEST)

        from services.hole_plan import play_order
        from services.red_ball import carrier_on_hole, record_hole

        holes = play_order(rnd, foursome)
        carrier_pk = carrier_on_hole(
            foursome.pink_ball_order or [], holes, hole)
        if carrier_pk is None:
            return Response(
                {'detail': f'Hole {hole} is not one this group plays.'},
                status=status.HTTP_400_BAD_REQUEST)

        hs = HoleScore.objects.filter(
            foursome=foursome, player_id=carrier_pk, hole_number=hole).first()
        record_hole(rnd, foursome, hole,
                    net_score=hs.net_score if hs else None, ball_lost=lost)
        _recalculate_games(foursome)

        # The ball's own module, not the Stroke Play card — that card returns
        # {} on a round with no Stroke Play, and the ball game stands on its own.
        from services.red_ball import ball_on_hole
        return Response({'ball': ball_on_hole(foursome, hole)})


class PinkBallFoursomeOrderView(APIView):
    """
    POST /api/foursomes/{id}/pink-ball/order/
        Body: {"order": [player_pk, ...]}  (exactly 18 entries)
        Saves the custom rotation for this foursome.
    """

    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        from api.serializers import PinkBallOrderSerializer
        ser = PinkBallOrderSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        order = ser.validated_data['order']

        # Validate: all PKs must be real players in this foursome
        real_ids = set(
            foursome.memberships.filter(player__is_phantom=False)
                                .values_list('player_id', flat=True)
        )
        for pid in order:
            if pid not in real_ids:
                from rest_framework.exceptions import ValidationError as DRFValidationError
                raise DRFValidationError(
                    f'Player {pid} is not a real member of this foursome.'
                )

        foursome.pink_ball_order = order
        foursome.save(update_fields=['pink_ball_order'])
        return Response({'order': order})


# ---------------------------------------------------------------------------
# Version check — called by the mobile app on startup to verify compatibility
# GET /api/version/   (no authentication required)
# ---------------------------------------------------------------------------

class VersionCheckView(APIView):
    """
    Returns the server version and the minimum client version that this server
    is willing to talk to.

    Response:
        {
          "server_version":    "1.1.0",
          "min_client_version": "1.1.0"
        }

    The Flutter app compares its own hardcoded version against
    min_client_version.  If the client is older, it shows a blocking
    "please update" dialog.  Raise CLIENT_MIN_VERSION in settings.py
    whenever a server change breaks older clients.
    """
    permission_classes = []   # public — no token required
    authentication_classes = []

    def get(self, request):
        from django.conf import settings as django_settings
        return Response({
            'server_version':     getattr(django_settings, 'SERVER_VERSION',     '1.0.0'),
            'min_client_version': getattr(django_settings, 'CLIENT_MIN_VERSION', '1.0.0'),
        })


# ---------------------------------------------------------------------------
# Health check — used by Railway to confirm the app is running
# ---------------------------------------------------------------------------

def health_check(request):
    return JsonResponse({'status': 'ok'})


# ---------------------------------------------------------------------------
# Debug / admin helper — list singles_18 matches
# GET /api/debug/singles-matches/?player=ryan
# GET /api/debug/singles-matches/?round=6
# Lists every cup_singles bracket with player names, IDs, handicaps, and
# per-match stroke differentials.  Read-only, no auth required.
# ---------------------------------------------------------------------------
def debug_singles_matches(request):
    from games.models import MatchPlayBracket
    from tournament.models import Foursome, FoursomeMembership

    player_q     = (request.GET.get('player') or '').strip().lower()
    round_number = request.GET.get('round')

    # All foursomes with a cup_singles bracket or singles_18 in active_games
    bracket_fs_ids = set(
        MatchPlayBracket.objects
        .filter(bracket_type='cup_singles')
        .values_list('foursome_id', flat=True)
    )
    singles_fs_ids = set(
        Foursome.objects
        .filter(active_games__contains=['singles_18'])
        .values_list('id', flat=True)
    )
    all_ids = bracket_fs_ids | singles_fs_ids

    qs = Foursome.objects.filter(pk__in=all_ids).select_related(
        'round__tournament'
    ).order_by('round__round_number', 'group_number')

    if round_number:
        qs = qs.filter(round__round_number=round_number)

    if player_q:
        matching_fs = FoursomeMembership.objects.filter(
            player__name__icontains=player_q,
            player__is_phantom=False,
        ).values_list('foursome_id', flat=True)
        qs = qs.filter(pk__in=matching_fs)

    results = []
    for fs in qs:
        members = list(
            FoursomeMembership.objects
            .filter(foursome=fs, player__is_phantom=False)
            .select_related('player')
        )

        try:
            bracket = (
                MatchPlayBracket.objects
                .prefetch_related(
                    'matches__player1',
                    'matches__player2',
                    'matches__hole_results',
                )
                .get(foursome=fs, bracket_type='cup_singles')
            )
            matches_out = []
            player_ids_in_matches = set()
            for m in bracket.matches.all():
                player_ids_in_matches.add(m.player1_id)
                player_ids_in_matches.add(m.player2_id)
                hcp1 = next(
                    (mb.playing_handicap for mb in members if mb.player_id == m.player1_id), None
                )
                hcp2 = next(
                    (mb.playing_handicap for mb in members if mb.player_id == m.player2_id), None
                )
                diff_p1 = max(0, (hcp1 or 0) - (hcp2 or 0))
                diff_p2 = max(0, (hcp2 or 0) - (hcp1 or 0))
                matches_out.append({
                    'match_id'        : m.id,
                    'player1'         : m.player1.name,
                    'player1_id'      : m.player1_id,
                    'player1_hcp'     : hcp1,
                    'player1_strokes' : diff_p1,
                    'player2'         : m.player2.name,
                    'player2_id'      : m.player2_id,
                    'player2_hcp'     : hcp2,
                    'player2_strokes' : diff_p2,
                    'holes_played'    : m.hole_results.count(),
                    'result'          : m.result,
                    'status'          : m.status,
                })

            missing = [
                {'name': mb.player.name, 'id': mb.player_id}
                for mb in members
                if mb.player_id not in player_ids_in_matches
            ]
            bracket_info = {
                'bracket_id'    : bracket.id,
                'bracket_status': bracket.status,
                'match_count'   : len(matches_out),
                'matches'       : matches_out,
                'players_missing_from_matches': missing,
                'warning'       : (
                    'One or more players have no match — likely a 1v2 setup bug'
                    if missing else None
                ),
            }
        except MatchPlayBracket.DoesNotExist:
            bracket_info = {'bracket_id': None, 'warning': 'No cup_singles bracket'}

        results.append({
            'foursome_id'  : fs.id,
            'group_number' : fs.group_number,
            'round_number' : fs.round.round_number if fs.round else None,
            'round_id'     : fs.round_id,
            'tournament'   : fs.round.tournament.name if (fs.round and fs.round.tournament) else None,
            'active_games' : fs.active_games,
            'players'      : [
                {'name': mb.player.name, 'id': mb.player_id, 'hcp': mb.playing_handicap}
                for mb in members
            ],
            'bracket'      : bracket_info,
        })

    return JsonResponse({'count': len(results), 'foursomes': results}, json_dumps_params={'indent': 2})


# ---------------------------------------------------------------------------
# POST /api/debug/singles-matches/<foursome_id>/fix/
# Body: {"pairs": [[player1_id, player2_id], ...]}
# Re-creates the cup_singles bracket with the given pairings and recalculates.
# ---------------------------------------------------------------------------
@csrf_exempt
def debug_fix_singles_match(request, foursome_id):
    import json
    from django.db import transaction
    from tournament.models import Foursome

    if request.method != 'POST':
        return JsonResponse({'error': 'POST required'}, status=405)

    try:
        foursome = Foursome.objects.select_related('round').get(pk=foursome_id)
    except Foursome.DoesNotExist:
        return JsonResponse({'error': f'No foursome with id={foursome_id}'}, status=404)

    try:
        body = json.loads(request.body)
        raw_pairs = body.get('pairs', [])
    except (json.JSONDecodeError, AttributeError):
        return JsonResponse({'error': 'Invalid JSON body'}, status=400)

    if not raw_pairs:
        return JsonResponse({'error': '"pairs" list is required, e.g. [[10,5],[9,5]]'}, status=400)

    singles_matchups = [
        {'player1_id': int(p[0]), 'player2_id': int(p[1])}
        for p in raw_pairs
    ]

    try:
        with transaction.atomic():
            from services.cup_singles import setup_cup_singles, calculate_cup_singles
            from games.models import MatchPlayBracket

            setup_cup_singles(foursome, None, None, singles_matchups=singles_matchups)
            calculate_cup_singles(foursome)

            bracket = (
                MatchPlayBracket.objects
                .prefetch_related('matches__player1', 'matches__player2', 'matches__hole_results')
                .get(foursome=foursome, bracket_type='cup_singles')
            )

            from tournament.models import FoursomeMembership
            members = {
                m.player_id: m.playing_handicap
                for m in FoursomeMembership.objects.filter(
                    foursome=foursome, player__is_phantom=False
                )
            }

            matches_out = []
            for m in bracket.matches.all():
                hcp1 = members.get(m.player1_id, 0)
                hcp2 = members.get(m.player2_id, 0)
                matches_out.append({
                    'match_id'        : m.id,
                    'player1'         : m.player1.name,
                    'player1_id'      : m.player1_id,
                    'player1_hcp'     : hcp1,
                    'player1_strokes' : max(0, hcp1 - hcp2),
                    'player2'         : m.player2.name,
                    'player2_id'      : m.player2_id,
                    'player2_hcp'     : hcp2,
                    'player2_strokes' : max(0, hcp2 - hcp1),
                    'holes_played'    : m.hole_results.count(),
                    'result'          : m.result,
                    'status'          : m.status,
                })

            # Refresh Ryder Cup standings
            cup_updated = False
            try:
                from services.ryder_cup import calculate_ryder_cup_points
                calculate_ryder_cup_points(foursome.round)
                cup_updated = True
            except Exception:
                pass

            return JsonResponse({
                'ok'                  : True,
                'foursome_id'         : foursome_id,
                'bracket_id'          : bracket.id,
                'bracket_status'      : bracket.status,
                'matches'             : matches_out,
                'cup_standings_updated': cup_updated,
            }, json_dumps_params={'indent': 2})

    except Exception as exc:
        return JsonResponse({'error': str(exc)}, status=500)


# ===========================================================================
# TEAM TOURNAMENT  (Ryder Cup / Presidents Cup / custom cup name)
# ===========================================================================
#
# Endpoint map
# ~~~~~~~~~~~~
# POST  /api/tournaments/<pk>/team-tournament/setup/
#       Create (or replace) the TeamTournament and its team stubs.
#
# GET   /api/tournaments/<pk>/team-tournament/
#       Return current standings + roster.
#
# POST  /api/tournaments/<pk>/team-tournament/teams/<team_pk>/players/
#       Add a player to a team (draft pick).
#
# DELETE /api/tournaments/<pk>/team-tournament/teams/<team_pk>/players/<player_pk>/
#       Remove a player from a team.
#
# POST  /api/tournaments/<pk>/team-tournament/draft-complete/
#       Lock rosters.
#
# POST  /api/rounds/<pk>/ryder-cup/setup/
#       Configure Ryder Cup scoring for one round (game types, pairings, points).
#
# GET   /api/rounds/<pk>/ryder-cup/
#       Return per-round Ryder Cup points and match breakdown.
#
# POST  /api/rounds/<pk>/ryder-cup/calculate/
#       Recalculate all Ryder Cup points for a round from current game results.
#
# POST  /api/foursomes/<pk>/quota-nassau/setup/
#       Create/replace the Quota Nassau game for this foursome.
#
# GET   /api/foursomes/<pk>/quota-nassau/
#       Return the Quota Nassau summary (hole-by-hole + segment results).
# ===========================================================================

from tournament.models import (
    TeamTournament, TournamentTeam,
    RyderCupRoundConfig, RyderCupFoursomeConfig,
    RyderCupIrishRumblePairing,
)
from services.ryder_cup import calculate_ryder_cup_points, ryder_cup_summary
from services.quota_nassau import (
    setup_quota_nassau, calculate_quota_nassau, quota_nassau_summary,
)
from .serializers import (
    TeamTournamentSetupSerializer, TeamPlayerSerializer,
    RyderCupRoundSetupSerializer, QuotaNassauSetupSerializer,
)


# ---------------------------------------------------------------------------
# Helper: auto-calculate quota (36 - course_handicap_index) from membership
# ---------------------------------------------------------------------------

def _quota_for_player(foursome, player_id: int) -> int:
    """
    Quota = 36 − course_handicap_index (rounded integer).
    Reads course_handicap from the stored FoursomeMembership so it's
    consistent with how handicaps were calculated at round setup time.
    """
    try:
        m = foursome.memberships.get(player_id=player_id)
        return max(0, 36 - m.course_handicap)
    except Exception:
        return 18   # sensible fallback if membership not found


# ---------------------------------------------------------------------------
# Team Tournament setup
# ---------------------------------------------------------------------------

class TeamTournamentSetupView(APIView):
    """
    POST /api/tournaments/<pk>/team-tournament/setup/

    Creates a TeamTournament for an existing Tournament (or replaces it
    if one already exists).  Accepts cup_name so the competition can be
    named anything — 'Ryder Cup', 'Bandon Cup 2026', etc.

    Deleting the existing TeamTournament cascades to TournamentTeam rows,
    so all previous rosters are cleared.  Call before the draft begins.
    """
    permission_classes = [IsAuthenticated]

    @transaction.atomic
    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        ser = TeamTournamentSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        # Replace any existing TeamTournament for this tournament
        TeamTournament.objects.filter(tournament=tournament).delete()

        tt = TeamTournament.objects.create(
            tournament       = tournament,
            cup_name         = d['cup_name'],
            players_per_team = d['players_per_team'],
            draft_complete   = False,
            tc_fourball_percent  = d.get('tc_fourball_percent'),
            tc_singles_percent   = d.get('tc_singles_percent'),
            tc_alt_shot_low_pct  = d.get('tc_alt_shot_low_pct'),
            tc_alt_shot_high_pct = d.get('tc_alt_shot_high_pct'),
        )
        for team_data in d['teams']:
            TournamentTeam.objects.create(
                tournament  = tt,
                team_number = team_data['team_number'],
                name        = team_data['name'],
                colour      = team_data.get('colour', ''),
                short_code  = team_data.get('short_code', ''),
            )

        return Response(
            _team_tournament_detail(tt),
            status=status.HTTP_201_CREATED,
        )


class TeamTournamentDetailView(APIView):
    """
    GET /api/tournaments/<pk>/team-tournament/

    Returns the current standings (ryder_cup_summary) and team rosters.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        tt = get_object_or_404(TeamTournament, tournament=tournament)
        return Response(ryder_cup_summary(tt))

    def patch(self, request, pk):
        """Update the side size (players_per_team) without touching rosters.

        Side size is the single input group count derives from, so it's set on
        the draft — not at creation, where no roster exists yet.
        """
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        tt = get_object_or_404(TeamTournament, tournament=tournament)
        try:
            n = int(request.data.get('players_per_team'))
        except (TypeError, ValueError):
            return Response({'detail': 'players_per_team must be an integer.'},
                            status=status.HTTP_400_BAD_REQUEST)
        if n < 1:
            return Response({'detail': 'players_per_team must be at least 1.'},
                            status=status.HTTP_400_BAD_REQUEST)
        tt.players_per_team = n
        tt.save(update_fields=['players_per_team'])
        return Response(ryder_cup_summary(tt))


class TeamTournamentDraftCompleteView(APIView):
    """
    POST /api/tournaments/<pk>/team-tournament/draft-complete/

    Locks team rosters.  Once draft_complete=True the UI should prevent
    further player moves.  No body required.
    """
    permission_classes = [IsAuthenticated]

    def post(self, request, pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        tt = get_object_or_404(TeamTournament, tournament=tournament)
        tt.draft_complete = True
        tt.save(update_fields=['draft_complete'])
        return Response({'draft_complete': True, 'cup_name': tt.cup_name})


class TeamPlayerView(APIView):
    """
    POST   /api/tournaments/<pk>/team-tournament/teams/<team_pk>/players/
        Add player_id to this team's roster.
        Body: {"player_id": 5}

    DELETE /api/tournaments/<pk>/team-tournament/teams/<team_pk>/players/<player_pk>/
        Remove player from this team's roster.
    """
    permission_classes = [IsAuthenticated]

    def post(self, request, pk, team_pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        tt         = get_object_or_404(TeamTournament, tournament=tournament)
        team       = get_object_or_404(TournamentTeam, pk=team_pk, tournament=tt)

        if tt.draft_complete:
            return Response(
                {'detail': 'Draft is complete. Rosters are locked.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        ser = TeamPlayerSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        player_id = ser.validated_data['player_id']
        player    = account_get_or_404(
            Player, request.user.account, pk=player_id,
        )

        # Remove player from any other team in this tournament first
        for other_team in tt.teams.exclude(pk=team.pk):
            other_team.players.remove(player)

        team.players.add(player)
        return Response(_team_roster(team))

    def delete(self, request, pk, team_pk, player_pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        tt         = get_object_or_404(TeamTournament, tournament=tournament)
        team       = get_object_or_404(TournamentTeam, pk=team_pk, tournament=tt)

        if tt.draft_complete:
            return Response(
                {'detail': 'Draft is complete. Rosters are locked.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        player = account_get_or_404(
            Player, request.user.account, pk=player_pk,
        )
        team.players.remove(player)
        return Response(_team_roster(team))


class TeamRenameView(APIView):
    """
    PATCH /api/tournaments/<pk>/team-tournament/teams/<team_pk>/
        Rename a team.
        Body: {"name": "Blue Team"}
    """
    permission_classes = [IsAuthenticated]

    def patch(self, request, pk, team_pk):
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        tt         = get_object_or_404(TeamTournament, tournament=tournament)
        team       = get_object_or_404(TournamentTeam, pk=team_pk, tournament=tt)

        name = request.data.get('name', '').strip()
        if not name:
            return Response(
                {'detail': 'Team name cannot be empty.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        team.name = name
        team.save(update_fields=['name'])
        return Response({'id': team.pk, 'name': team.name})


# ---------------------------------------------------------------------------
# Ryder Cup round config
# ---------------------------------------------------------------------------

class RyderCupRoundSetupView(APIView):
    """
    POST /api/rounds/<pk>/ryder-cup/setup/

    Configure Ryder Cup scoring for a round.  Creates:
      - RyderCupRoundConfig (point value, multiplier, notes)
      - RyderCupFoursomeConfig for every foursome listed in `foursomes`
      - RyderCupIrishRumblePairing for every entry in `irish_rumble_pairings`

    Replaces any existing config for this round.
    The round must already belong to a Tournament that has a TeamTournament.
    """
    permission_classes = [IsAuthenticated]

    @transaction.atomic
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)

        if not round_obj.tournament_id:
            return Response(
                {'detail': 'This round is not linked to a tournament.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        try:
            tt = round_obj.tournament.team_tournament
        except TeamTournament.DoesNotExist:
            return Response(
                {'detail': 'This tournament does not have a team competition set up yet.'},
                status=status.HTTP_400_BAD_REQUEST,
            )

        ser = RyderCupRoundSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)
        d = ser.validated_data

        # Replace existing config (cascades to foursome configs + pairings)
        RyderCupRoundConfig.objects.filter(round=round_obj).delete()

        round_format = d.get('round_format', 'custom')
        rc = RyderCupRoundConfig.objects.create(
            round              = round_obj,
            tournament         = tt,
            nassau_point_value = d['nassau_point_value'],
            point_multiplier   = d['point_multiplier'],
            notes              = d['notes'],
            round_format       = round_format,
        )

        # Per-foursome configs
        # Collect phantom foursomes to configure after all Nassau games are set up
        # (donors from other foursomes need their memberships to exist first).
        _phantom_foursomes_to_configure: list = []

        for fs_data in d.get('foursomes', []):
            foursome = get_object_or_404(Foursome, pk=fs_data['foursome_id'])
            team1 = get_object_or_404(TournamentTeam, pk=fs_data['team1_id'], tournament=tt) if fs_data.get('team1_id') else None
            team2 = get_object_or_404(TournamentTeam, pk=fs_data['team2_id'], tournament=tt) if fs_data.get('team2_id') else None
            # 'triple_cup' round format locks every foursome to TC —
            # the wizard payload may omit per-foursome game_type
            # (and historic payloads that include it are overridden
            # to keep the round internally consistent).
            if round_format == 'triple_cup':
                fs_data['game_type'] = GameType.TRIPLE_CUP
            RyderCupFoursomeConfig.objects.create(
                foursome     = foursome,
                round_config = rc,
                game_type    = fs_data['game_type'],
                team1        = team1,
                team2        = team2,
                point_value  = fs_data.get('point_value', '1.00'),
            )

            # Auto-setup Nassau game for cup nassau foursomes
            if fs_data['game_type'] == GameType.NASSAU:
                from services.nassau import setup_nassau
                foursome_player_ids = set(
                    foursome.memberships.filter(player__is_phantom=False)
                    .values_list('player_id', flat=True)
                )
                t1_ids = [p.pk for p in team1.players.all() if p.pk in foursome_player_ids] if team1 else []
                t2_ids = [p.pk for p in team2.players.all() if p.pk in foursome_player_ids] if team2 else []

                # Detect which team's real players are under-represented —
                # that team has the phantom. Include the phantom in the Nassau
                # team (it participates in best-ball via cross-foursome scores).
                if foursome.has_phantom:
                    real_pids = set(foursome.memberships.filter(
                        player__is_phantom=False
                    ).values_list('player_id', flat=True))
                    t1_all_pids = set(team1.players.values_list('id', flat=True)) if team1 else set()
                    t2_all_pids = set(team2.players.values_list('id', flat=True)) if team2 else set()
                    phantom_pid = foursome.memberships.filter(
                        player__is_phantom=True
                    ).values_list('player_id', flat=True).first()
                    if phantom_pid:
                        t1_real_count = len(real_pids & t1_all_pids)
                        t2_real_count = len(real_pids & t2_all_pids)
                        # Phantom fills the under-represented team
                        if t1_real_count < t2_real_count:
                            t1_ids = t1_ids + [phantom_pid]
                            phantom_team = team1
                        else:
                            t2_ids = t2_ids + [phantom_pid]
                            phantom_team = team2
                    else:
                        phantom_team = None
                else:
                    phantom_team = None

                # Delete any existing team Nassau for this foursome to avoid
                # duplicates (scoped to game_type so a coexisting Singles Match
                # survives; setup_nassau re-creates the 'nassau' row).
                from games.models import NassauGame
                NassauGame.objects.filter(foursome=foursome,
                                          game_type='nassau').delete()
                setup_nassau(
                    foursome,
                    t1_ids,
                    t2_ids,
                    handicap_mode=round_obj.handicap_mode,
                    net_percent=round_obj.net_percent,
                )

                # If this foursome has a Four Ball phantom, configure the
                # cross-foursome rotation after ALL foursome configs have
                # been created (deferred to after loop). Store for later.
                print(f'[nassau setup] foursome={foursome.id} has_phantom={foursome.has_phantom} phantom_team={phantom_team}')
                if foursome.has_phantom and phantom_team is not None:
                    _phantom_foursomes_to_configure.append(
                        (foursome, phantom_team)
                    )
                    print(f'[nassau setup] queued phantom setup for foursome {foursome.id}')

                # Ensure 'nassau' is in the foursome's active_games so
                # the score entry screen loads the Nassau summary.
                existing_games = list(foursome.active_games or [])
                if 'nassau' not in existing_games:
                    existing_games.append('nassau')
                    foursome.active_games = existing_games
                    foursome.save(update_fields=['active_games'])

            # Irish Rumble: flag active_games so _recalculate_games fires the
            # calculator after every score submission.
            elif fs_data['game_type'] == GameType.IRISH_RUMBLE:
                existing_games = list(foursome.active_games or [])
                if 'irish_rumble' not in existing_games:
                    existing_games.append('irish_rumble')
                    foursome.active_games = existing_games
                    foursome.save(update_fields=['active_games'])

            # Cup singles (18-hole overall only, pv×2 per foursome).
            elif fs_data['game_type'] == GameType.SINGLES_18:
                from services.cup_singles import setup_cup_singles
                _matchups = fs_data.get('singles_matchups') or []
                try:
                    setup_cup_singles(foursome, team1, team2,
                                      singles_matchups=_matchups)
                except (ValueError, Exception) as _e:
                    import logging
                    logging.getLogger(__name__).warning(
                        'cup singles setup failed for foursome %s: %s', foursome.id, _e)
                existing_games = list(foursome.active_games or [])
                if 'singles_18' not in existing_games:
                    existing_games.append('singles_18')
                    foursome.active_games = existing_games
                    foursome.save(update_fields=['active_games'])

            # Cup singles Nassau (F9/B9/Overall per match, pv×6 per foursome).
            elif fs_data['game_type'] == GameType.SINGLES_NASSAU:
                from services.cup_singles import setup_cup_singles
                _matchups = fs_data.get('singles_matchups') or []
                try:
                    setup_cup_singles(foursome, team1, team2,
                                      singles_matchups=_matchups)
                except (ValueError, Exception) as _e:
                    import logging
                    logging.getLogger(__name__).warning(
                        'cup singles setup failed for foursome %s: %s', foursome.id, _e)
                existing_games = list(foursome.active_games or [])
                if 'singles_nassau' not in existing_games:
                    existing_games.append('singles_nassau')
                    foursome.active_games = existing_games
                    foursome.save(update_fields=['active_games'])

            elif fs_data['game_type'] == GameType.QUOTA_NASSAU:
                # Auto-pair: team1[i] vs team2[i] cross-team 1v1 matches
                from services.quota_nassau import setup_quota_nassau
                real_pids_qn = set(
                    foursome.memberships.filter(player__is_phantom=False)
                    .values_list('player_id', flat=True)
                )
                t1_players = [p for p in (team1.players.all() if team1 else [])
                              if p.pk in real_pids_qn]
                t2_players = [p for p in (team2.players.all() if team2 else [])
                              if p.pk in real_pids_qn]

                # Detect phantom: same logic as Nassau — fill under-represented team
                qn_phantom_team = None
                if foursome.has_phantom:
                    t1_all_pids = set(team1.players.values_list('id', flat=True)) if team1 else set()
                    t2_all_pids = set(team2.players.values_list('id', flat=True)) if team2 else set()
                    phantom_pid_qn = foursome.memberships.filter(
                        player__is_phantom=True
                    ).values_list('player_id', flat=True).first()
                    if phantom_pid_qn:
                        t1_real_count = len(real_pids_qn & t1_all_pids)
                        t2_real_count = len(real_pids_qn & t2_all_pids)
                        if t1_real_count < t2_real_count:
                            # Phantom fills Team 1 — append a fake player object
                            from core.models import Player as _Player
                            _ph_player = _Player.objects.get(pk=phantom_pid_qn)
                            t1_players = t1_players + [_ph_player]
                            qn_phantom_team = team1
                        else:
                            from core.models import Player as _Player
                            _ph_player = _Player.objects.get(pk=phantom_pid_qn)
                            t2_players = t2_players + [_ph_player]
                            qn_phantom_team = team2

                # Pre-compute phantom quota: 36 − round(avg donor course_handicap)
                phantom_quota_qn = None
                if foursome.has_phantom and qn_phantom_team is not None:
                    from tournament.models import FoursomeMembership as _FM
                    _team_pids = set(
                        qn_phantom_team.players.values_list('id', flat=True)
                    )
                    _donor_hcps = list(
                        _FM.objects
                        .filter(
                            foursome__round=round_obj,
                            player_id__in=_team_pids,
                            player__is_phantom=False,
                        )
                        .exclude(foursome=foursome)
                        .values_list('course_handicap', flat=True)
                    )
                    if _donor_hcps:
                        _avg = sum(_donor_hcps) / len(_donor_hcps)
                        phantom_quota_qn = max(0, 36 - round(_avg))

                def _quota_qn(player):
                    if getattr(player, 'is_phantom', False):
                        return phantom_quota_qn if phantom_quota_qn is not None else 18
                    return _quota_for_player(foursome, player.pk)

                pairings = []
                for i in range(min(len(t1_players), len(t2_players))):
                    p1 = t1_players[i]
                    p2 = t2_players[i]
                    pairings.append({
                        'player1_id'   : p1.pk,
                        'player1_quota': _quota_qn(p1),
                        'player2_id'   : p2.pk,
                        'player2_quota': _quota_qn(p2),
                    })
                if pairings:
                    setup_quota_nassau(foursome, pairings)

                print(f'[quota_nassau setup] foursome={foursome.id} has_phantom={foursome.has_phantom} phantom_team={qn_phantom_team}')
                if foursome.has_phantom and qn_phantom_team is not None:
                    _phantom_foursomes_to_configure.append(
                        (foursome, qn_phantom_team)
                    )
                    print(f'[quota_nassau setup] queued phantom setup for foursome {foursome.id}')

                existing_games = list(foursome.active_games or [])
                if 'quota_nassau' not in existing_games:
                    existing_games.append('quota_nassau')
                    foursome.active_games = existing_games
                    foursome.save(update_fields=['active_games'])

            # Triple Cup: 1 fourball + 1 alt-shot + 2 singles per
            # foursome, 4 cup-points each.  Even foursomes only for
            # now — 2v1 cup handling (with cross-foursome donor for
            # the fourball phantom) comes in the follow-up phase.
            elif fs_data['game_type'] == GameType.TRIPLE_CUP:
                from services.triple_cup import setup_triple_cup
                real_pids_tc = set(
                    foursome.memberships.filter(player__is_phantom=False)
                    .values_list('player_id', flat=True)
                )
                t1_ids = [p.pk for p in (team1.players.all() if team1 else [])
                          if p.pk in real_pids_tc]
                t2_ids = [p.pk for p in (team2.players.all() if team2 else [])
                          if p.pk in real_pids_tc]
                try:
                    # **The cup round's own Triple Cup allowances.** This
                    # used to pass the round's single `net_percent` and
                    # nothing else, so a cup Triple Cup could not be given
                    # the four-ball/singles split at all and its alt-shot sat
                    # on the USGA 50/50 default with no way to change it —
                    # while the casual setup screen had both. Read off the
                    # round config, which is where a cup TD sets them.
                    # **Off the CUP, not the round.** A multi-day cup plays
                    # the same allowances every day; reading them per round
                    # would let two days of one cup disagree.
                    _cfg = getattr(round_obj, 'ryder_cup_config', None)
                    _tt = _cfg.tournament if _cfg is not None else None
                    _tc = (_tt.triple_cup_allowances() if _tt is not None
                           else {})
                    setup_triple_cup(
                        foursome,
                        team1_ids     = t1_ids,
                        team2_ids     = t2_ids,
                        handicap_mode = round_obj.handicap_mode,
                        net_percent   = round_obj.net_percent,
                        **_tc,
                    )
                except (ValueError, Exception) as _e:
                    import logging
                    logging.getLogger(__name__).warning(
                        'triple_cup setup failed for foursome %s: %s',
                        foursome.id, _e,
                    )
                existing_games = list(foursome.active_games or [])
                if 'triple_cup' not in existing_games:
                    existing_games.append('triple_cup')
                    foursome.active_games = existing_games
                    foursome.save(update_fields=['active_games'])

        # Configure cross-foursome phantom rotation for Four Ball foursomes.
        # Done after the main loop so all foursomes have memberships and the
        # donor players (from other foursomes on the same team) are in the DB.
        # Donor pool = the 3 earliest-teeing foursomes only, so first
        # validate that those 3 are full 4-player groups; otherwise the
        # short-roster groups later in the round have nothing to pull
        # from.  Surfaces clear errors instead of mysterious empty
        # phantom scores at game time.
        phantom_setup_results = []
        if _phantom_foursomes_to_configure:
            from scoring.phantom import (
                setup_cross_foursome_phantom,
                validate_donor_foursomes,
            )
            donor_errors = validate_donor_foursomes(round_obj)
            if donor_errors:
                # Module-level Response/status imports — early-return
                # rolls back the @transaction.atomic on this post().
                return Response(
                    {'detail': 'Donor foursome validation failed.',
                     'errors': donor_errors},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            for _ph_fs, _ph_team in _phantom_foursomes_to_configure:
                try:
                    ok = setup_cross_foursome_phantom(_ph_fs, _ph_team, round_obj)
                    phantom_setup_results.append({
                        'foursome_id': _ph_fs.id,
                        'team': _ph_team.name if _ph_team else None,
                        'success': ok,
                    })
                    print(f'[phantom setup] foursome={_ph_fs.id} team={_ph_team.name if _ph_team else None} ok={ok}')
                except Exception as _e:
                    import logging, traceback
                    logging.getLogger(__name__).warning(
                        'cross-foursome phantom setup failed for foursome %s: %s',
                        _ph_fs.id, _e,
                    )
                    print(f'[phantom setup] EXCEPTION foursome={_ph_fs.id}: {_e}\n{traceback.format_exc()}')
                    phantom_setup_results.append({
                        'foursome_id': _ph_fs.id,
                        'error': str(_e),
                        'success': False,
                    })
        else:
            print(f'[phantom setup] no phantom foursomes to configure (_phantom_foursomes_to_configure is empty)')

        # Ensure 'quota_nassau' appears in round.active_games when any
        # foursome is configured for it (so _build_leaderboard picks it up).
        has_qn = any(
            fs_d['game_type'] == GameType.QUOTA_NASSAU
            for fs_d in d.get('foursomes', [])
        )
        if has_qn:
            round_games = list(round_obj.active_games or [])
            if 'quota_nassau' not in round_games:
                round_games.append('quota_nassau')
                round_obj.active_games = round_games
                round_obj.save(update_fields=['active_games'])

        # Same treatment for Triple Cup so leaderboard + recalc fire.
        has_tc = any(
            fs_d['game_type'] == GameType.TRIPLE_CUP
            for fs_d in d.get('foursomes', [])
        )
        if has_tc:
            round_games = list(round_obj.active_games or [])
            if 'triple_cup' not in round_games:
                round_games.append('triple_cup')
                round_obj.active_games = round_games
                round_obj.save(update_fields=['active_games'])

        # Auto-create IrishRumbleConfig for cup rounds that include Irish Rumble
        # foursomes.  Without this, calculate_irish_rumble() and the ryder_cup
        # points extractor both silently return [] and the leaderboard shows
        # "Irish Rumble not configured for this round."
        has_ir = any(
            fs_d['game_type'] == GameType.IRISH_RUMBLE
            for fs_d in d.get('foursomes', [])
        )
        if has_ir:
            from games.models import IrishRumbleConfig
            from services.irish_rumble import (
                compute_segments, par_by_hole_for_round,
            )
            # Variant is chosen by the TD at group-setup time (round-level).
            # Fall back to the classic escalating 1/2/3/4 default when the
            # client sends nothing (older clients / no explicit pick).
            ir_variant = d.get('irish_rumble_variant') or 'classic'
            ir_custom  = (d.get('irish_rumble_custom_balls')
                          if ir_variant == 'custom' else None)
            par_by_hole = par_by_hole_for_round(round_obj)
            ir_segments = compute_segments(ir_variant, par_by_hole, ir_custom)
            IrishRumbleConfig.objects.update_or_create(
                round = round_obj,
                defaults = dict(
                    handicap_mode = round_obj.handicap_mode,
                    net_percent   = round_obj.net_percent,
                    entry_fee     = 0,
                    payouts       = [],
                    variant       = ir_variant,
                    custom_balls  = ir_custom,
                    segments      = ir_segments,
                ),
            )

        # Irish Rumble cross-group pairings
        for ir_data in d.get('irish_rumble_pairings', []):
            RyderCupIrishRumblePairing.objects.create(
                round_config  = rc,
                foursome_a    = get_object_or_404(Foursome, pk=ir_data['foursome_a_id']),
                foursome_b    = get_object_or_404(Foursome, pk=ir_data['foursome_b_id']),
                team_a        = get_object_or_404(TournamentTeam, pk=ir_data['team_a_id'], tournament=tt),
                team_b        = get_object_or_404(TournamentTeam, pk=ir_data['team_b_id'], tournament=tt),
            )

        # ── Auto-populate format_declarations ─────────────────────────────────
        # Compute total possible points from the foursome game types so the
        # standings screen never needs a manual admin override.
        #
        # Irish Rumble: every *pair* of foursomes produces 1 set of points
        # (pv × 1). The number of pairings equals len(irish_rumble_pairings)
        # when pairings are explicit, or foursome_count // 2 as a fallback.
        # All other games: each foursome produces its own multiplied points.
        from collections import Counter
        foursomes_payload = d.get('foursomes', [])
        game_counts = Counter(str(fs_d['game_type']) for fs_d in foursomes_payload)
        pv_str = str(round(float(d['nassau_point_value']), 2))

        declarations = []
        for game_type_str, count in game_counts.items():
            if game_type_str == GameType.IRISH_RUMBLE:
                # Each IR foursome pair is one contest; use explicit pairings
                # count if available, otherwise divide foursome count by 2.
                ir_pairings = d.get('irish_rumble_pairings', [])
                units = len(ir_pairings) if ir_pairings else (count // 2)
            else:
                # nassau, quota_nassau, singles_nassau, singles_18:
                # each foursome is an independent contest.
                units = count
            if units > 0:
                declarations.append({
                    'game_type'  : game_type_str,
                    'units'      : units,
                    'point_value': pv_str,
                })

        rc.format_declarations = declarations
        rc.save(update_fields=['format_declarations'])

        resp = _round_ryder_config(rc)
        resp['_phantom_setup_debug'] = phantom_setup_results
        return Response(resp, status=status.HTTP_201_CREATED)


class RyderCupRoundResultView(APIView):
    """
    GET  /api/rounds/<pk>/ryder-cup/
        Return the current Ryder Cup points breakdown for this round.

    POST /api/rounds/<pk>/ryder-cup/calculate/
        (Re)calculate Ryder Cup points from current game results.
        Call this after scores have been entered and game calculators run.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        # Cross-account read: shared-round participants/watchers load the cup
        # config too (mirror CupRoundLiveView / LeaderboardView).
        round_obj = round_for_reader(request.user, pk)
        try:
            rc = round_obj.ryder_cup_config
        except RyderCupRoundConfig.DoesNotExist:
            return Response(
                {'detail': 'No Ryder Cup config for this round.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(_round_ryder_config(rc))


class CupRoundLiveView(APIView):
    """
    GET /api/rounds/<pk>/cup-live/

    Live Ryder Cup standings for a specific round, computed directly from
    game models (no stored RyderCupMatchPoints required).  Always returns
    fresh data — the leaderboard Cup tab calls this on every open.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        # Cross-account read: a participant/watcher in another account (shared
        # round) must be able to load cup standings — mirror LeaderboardView.
        round_obj = round_for_reader(request.user, pk)
        from services.cup_standings import cup_round_live_summary
        summary = cup_round_live_summary(round_obj)
        if summary is None:
            return Response(
                {'detail': 'No cup config for this round.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


class RyderCupChangeGameView(APIView):
    """
    POST /api/rounds/<pk>/ryder-cup/change-game/

    Swap the cup game for every foursome in this round without
    rebuilding from scratch.  Real-world need: cup tournaments
    routinely shift formats day-to-day — Day 2 might flip from
    Singles Nassau to Four Ball without changing the player roster
    or team draft.

    Body:
      {
        "game_type":   "nassau"|"quota_nassau"|"singles_nassau"|"singles_18",
        "point_value": "1.00"   # optional; defaults to keeping each
                                # foursome's existing point_value
      }

    What it preserves
      * FoursomeMembership rows (players + tees stay put)
      * TournamentTeam membership (drives team1/team2 derivation)
      * The RyderCupRoundConfig row itself (multiplier, notes, etc.)

    What it replaces
      * Each foursome's per-game model (NassauGame / QuotaNassauGame /
        cup_singles MatchPlayBracket) — old scoring data for the
        previous game is wiped.  This matches the existing setup
        wizard's behaviour for the same swap.

    What it rejects (400 / 501)
      * Irish Rumble and match_play targets need extra structural
        info (cross-foursome pairings, brackets) — use the full
        wizard.

    Admin-only.
    """
    permission_classes = [IsAuthenticated]

    @transaction.atomic
    def post(self, request, pk):
        if not (request.user.is_staff or request.user.is_account_admin):
            return Response(
                {'detail': 'Only admins can change the cup game.'},
                status=status.HTTP_403_FORBIDDEN,
            )

        round_obj = account_get_or_404(Round, request.user.account, pk=pk)

        body = request.data or {}
        game_type = (body.get('game_type') or '').strip()
        if not game_type:
            return Response(
                {'game_type': 'game_type is required.'},
                status=status.HTTP_400_BAD_REQUEST,
            )
        pv_raw = body.get('point_value')
        point_value = None
        if pv_raw not in (None, ''):
            try:
                from decimal import Decimal
                point_value = Decimal(str(pv_raw))
            except Exception:
                return Response(
                    {'point_value': 'point_value must be a number.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )

        from services.cup_change_game import change_round_game
        try:
            summary = change_round_game(
                round_obj,
                game_type=game_type,
                point_value=point_value,
            )
        except NotImplementedError as exc:
            return Response(
                {'detail': str(exc)},
                status=status.HTTP_501_NOT_IMPLEMENTED,
            )

        return Response(summary)


class RyderCupRoundCalculateView(APIView):
    """
    POST /api/rounds/<pk>/ryder-cup/calculate/
    Trigger a point recalculation.  Returns the updated round breakdown.
    """
    permission_classes = [IsAuthenticated]

    @transaction.atomic
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        try:
            rc = round_obj.ryder_cup_config
        except RyderCupRoundConfig.DoesNotExist:
            return Response(
                {'detail': 'No Ryder Cup config for this round.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        # Rebuild every game's intermediate results from raw hole scores first
        # (e.g. MatchPlayHoleResult for cup-singles foursomes), then finalize
        # cup points.  This ensures a manual score edit in the admin is picked
        # up without needing a full score re-submission.
        for foursome in round_obj.foursomes.prefetch_related(
            'memberships', 'match_play_brackets'
        ):
            _recalculate_games(foursome)
        # _recalculate_games calls calculate_ryder_cup_points once per foursome;
        # run it one final time to guarantee all foursomes are reflected.
        calculate_ryder_cup_points(round_obj)
        return Response(_round_ryder_config(rc))


# ---------------------------------------------------------------------------
# Quota Nassau game
# ---------------------------------------------------------------------------

class QuotaNassauSetupView(APIView):
    """
    POST /api/foursomes/<pk>/quota-nassau/setup/

    Create (or replace) the QuotaNassauGame for this foursome.
    If player_quota values are omitted they are auto-calculated from the
    stored course_handicap on FoursomeMembership (36 − course_handicap).
    """
    permission_classes = [IsAuthenticated]

    @transaction.atomic
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        ser = QuotaNassauSetupSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        pairings = []
        for p in ser.validated_data['pairings']:
            pairings.append({
                'player1_id'   : p['player1_id'],
                'player2_id'   : p['player2_id'],
                'player1_quota': (
                    p.get('player1_quota')
                    if p.get('player1_quota') is not None
                    else _quota_for_player(foursome, p['player1_id'])
                ),
                'player2_quota': (
                    p.get('player2_quota')
                    if p.get('player2_quota') is not None
                    else _quota_for_player(foursome, p['player2_id'])
                ),
            })

        game = setup_quota_nassau(foursome, pairings)

        # Mark the game as active on the foursome
        active = list(foursome.active_games or [])
        if 'quota_nassau' not in active:
            active.append('quota_nassau')
            foursome.active_games = active
            foursome.save(update_fields=['active_games'])

        return Response(
            quota_nassau_summary(foursome),
            status=status.HTTP_201_CREATED,
        )


class QuotaNassauResultView(APIView):
    """
    GET /api/foursomes/<pk>/quota-nassau/
    Return the current Quota Nassau summary for this foursome.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        summary  = quota_nassau_summary(foursome)
        if summary is None:
            return Response(
                {'detail': 'No Quota Nassau game set up for this foursome.'},
                status=status.HTTP_404_NOT_FOUND,
            )
        return Response(summary)


# ---------------------------------------------------------------------------
# Team tournament internal helpers
# ---------------------------------------------------------------------------

def _team_roster(team: TournamentTeam) -> dict:
    return {
        'team_id'    : team.pk,
        'team_number': team.team_number,
        'name'       : team.name,
        'colour'     : team.colour,
        'short_code' : team.short_code,
        'players'    : [
            {'player_id': p.id, 'name': p.name, 'short_name': p.short_name}
            # **By name.** A cup team is a ROSTER, not a side on one card,
            # so there is no membership order to follow — and
            # `TournamentTeam.players` has none of its own, so this list
            # reshuffled between requests.
            for p in team.players.order_by('name')
        ],
    }


def _team_tournament_detail(tt: TeamTournament) -> dict:
    return {
        'id'              : tt.pk,
        'cup_name'        : tt.cup_name,
        'players_per_team': tt.players_per_team,
        'draft_complete'  : tt.draft_complete,
        'teams'           : [_team_roster(t) for t in tt.teams.order_by('team_number')],
    }


def _round_ryder_config(rc: RyderCupRoundConfig) -> dict:
    """Serialise a RyderCupRoundConfig + its current match points."""
    match_groups: dict = {}
    for mp in rc.match_points.select_related(
        'team1', 'team2', 'foursome', 'player1', 'player2'
    ).all():
        source_key = ('fs', mp.foursome_id) if mp.foursome_id else ('ir', mp.irish_rumble_pairing_id)
        key = (source_key, mp.game_type, mp.player1_id, mp.player2_id)
        match_groups.setdefault(key, []).append(mp)

    SEGMENT_ORDER = ['front9', 'back9', 'overall']
    matches_out = []
    for _key, segs in match_groups.items():
        first = segs[0]
        matches_out.append({
            'game_type': first.game_type,
            'group'    : first.foursome.group_number if first.foursome_id else None,
            'team1'    : first.team1.name,
            'team2'    : first.team2.name,
            'player1'  : first.player1.short_name if first.player1_id else None,
            'player2'  : first.player2.short_name if first.player2_id else None,
            'segments' : [
                {
                    'segment': mp.segment,
                    'result' : mp.result,
                    't1_pts' : float(mp.team1_points),
                    't2_pts' : float(mp.team2_points),
                }
                for mp in sorted(
                    segs,
                    key=lambda x: SEGMENT_ORDER.index(x.segment)
                    if x.segment in SEGMENT_ORDER else 99,
                )
            ],
        })

    # Per-team totals for this round only
    team_totals: dict = {}
    for mp in rc.match_points.select_related('team1', 'team2').all():
        team_totals.setdefault(mp.team1.name, 0.0)
        team_totals.setdefault(mp.team2.name, 0.0)
        team_totals[mp.team1.name] = round(team_totals[mp.team1.name] + float(mp.team1_points), 2)
        team_totals[mp.team2.name] = round(team_totals[mp.team2.name] + float(mp.team2_points), 2)

    return {
        'round_id'          : rc.round_id,
        'nassau_point_value': float(rc.nassau_point_value),
        'point_multiplier'  : float(rc.point_multiplier),
        'notes'             : rc.notes,
        'team_totals'       : [
            {'team': name, 'points': pts} for name, pts in team_totals.items()
        ],
        'matches': matches_out,
    }


# ---------------------------------------------------------------------------
# Tee-time bulk update
# ---------------------------------------------------------------------------

class TeeTimeBulkView(APIView):
    """
    PATCH /api/rounds/<pk>/tee-times/

    Body: {"tee_times": [{"group_number": 1, "tee_time": "08:00"},
                         {"group_number": 2, "tee_time": "08:10"}, ...]}

    Sets the tee_time on each Foursome identified by group_number.
    Passing null for tee_time clears it.
    Returns the updated foursomes.
    """
    def patch(self, request, pk):
        from api.serializers import TeeTimeBulkSerializer, FoursomeSerializer
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        ser = TeeTimeBulkSerializer(data=request.data)
        ser.is_valid(raise_exception=True)

        updated = []
        for entry in ser.validated_data['tee_times']:
            try:
                fs = Foursome.objects.get(round=round_obj,
                                         group_number=entry['group_number'])
                fs.tee_time = entry['tee_time']
                fs.save(update_fields=['tee_time'])
                updated.append(fs)
            except Foursome.DoesNotExist:
                pass  # silently skip unknown group numbers

        return Response(FoursomeSerializer(updated, many=True).data)


# ---------------------------------------------------------------------------
# Messaging — round message feed (chat + server event cards)
# ---------------------------------------------------------------------------

class RoundMessagesView(APIView):
    """
    GET  /api/rounds/<pk>/messages/?since=<id>  → {messages, unread, my_player_id}
    POST /api/rounds/<pk>/messages/  {body}     → post a chat message (201)

    Audience = the leaderboard reader set (round participants across foursomes +
    invited watchers), via round_for_reader.
    """
    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        from accounts.scoring_access import round_for_reader
        from services import messaging
        rnd = round_for_reader(request.user, pk)
        thread = messaging.get_or_create_thread(rnd)
        try:
            since = int(request.query_params.get('since', 0))
        except (TypeError, ValueError):
            since = 0
        msgs = messaging.list_messages(thread, since_id=since)
        player = getattr(request.user, 'player_profile', None)
        return Response({
            'messages':     MessageSerializer(msgs, many=True).data,
            'unread':       messaging.unread_count(thread, request.user),
            'my_player_id': player.id if player else None,
        })

    def post(self, request, pk):
        from accounts.scoring_access import round_for_reader
        from services import messaging
        rnd = round_for_reader(request.user, pk)
        body = (request.data.get('body') or '').strip()
        if not body:
            return Response({'detail': 'Message body required.'},
                            status=status.HTTP_400_BAD_REQUEST)
        thread = messaging.get_or_create_thread(rnd)
        author = getattr(request.user, 'player_profile', None)
        msg = messaging.post_user_message(thread, author, body)
        # Your own message shouldn't count as unread for you.
        messaging.mark_read(thread, request.user, msg.id)
        return Response(MessageSerializer(msg).data,
                        status=status.HTTP_201_CREATED)


class RoundMessagesReadView(APIView):
    """POST /api/rounds/<pk>/messages/read/  {last_seen_id}  → {unread}"""
    permission_classes = [IsAuthenticated]

    def post(self, request, pk):
        from accounts.scoring_access import round_for_reader
        from services import messaging
        rnd = round_for_reader(request.user, pk)
        thread = messaging.get_or_create_thread(rnd)
        messaging.mark_read(thread, request.user,
                            request.data.get('last_seen_id', 0))
        return Response({'unread': messaging.unread_count(thread, request.user)})


class RoundLiveActivityStateView(APIView):
    """
    GET /api/rounds/<pk>/live-activity/state/[?final=1]  → {course_name, state}

    The opening frame, fetched once when the activity starts, and the closing
    one when the round is signed.  Everything between those two arrives by
    push: the server owns the five slots because when any one golfer posts a
    score, the other three phones have to move.

    ``{}`` means "nothing to show" — not a Sixes round, or no segment has begun
    — and the app treats that as "don't start".  Deciding it here keeps the
    client from having to know what makes a round eligible.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request, pk):
        from accounts.scoring_access import round_for_reader
        from services.live_activity_push import is_enabled
        from services.live_activity_registry import activity_state
        rnd = round_for_reader(request.user, pk)
        # Off means no phone starts one at all — see is_enabled().  Answering
        # {} is the same "nothing to show" the app already handles, so the
        # switch needs no app release to flip in either direction.
        if not is_enabled():
            return Response({})

        want_final = str(request.query_params.get('final', '')).lower() \
            in ('1', 'true', 'yes')
        state = activity_state(rnd, request.user, final=want_final)
        if not state:
            return Response({})
        from services.live_activity_push import STALE_AFTER
        return Response({
            'course_name': rnd.course.name if rnd.course_id else '',
            'state'      : state,
            # The opening frame needs the same window the pushes carry, or the
            # first board is the one that never goes stale.
            'stale_after_seconds': STALE_AFTER,
        })


class LiveActivityStartTokenView(APIView):
    """
    POST   /api/live-activity/start-token/  {token}  → {ok: true}
    DELETE /api/live-activity/start-token/  {token?} → {ok: true}

    The push-to-start token, which is NOT round-scoped: iOS issues one per app
    install for the activity type, and the server uses it to raise a card on a
    phone that has not opened the round.  That is what puts the board on the
    lock screens of the three golfers who are not entering scores.

    Posted at launch and again whenever iOS reissues, so this upserts on the
    token.  DELETE on sign-out — the token outlives a session and would
    otherwise raise a board on a phone whose owner has signed out.
    """

    permission_classes = [IsAuthenticated]

    def post(self, request):
        from tournament.models import LiveActivityStartToken
        token  = (request.data.get('token') or '').strip()
        status_ = (request.data.get('status') or '').strip()
        if not token:
            # A phone with no token can still say WHY, and that is worth
            # recording rather than rejecting: "Live Activities are switched
            # off" and "iOS never issued one" are different problems, and from
            # the server they are otherwise identical silences.
            if status_:
                # "Waiting for iOS to issue one" is the NORMAL state at launch —
                # the token arrives asynchronously a moment later — so it logs
                # as information. A phone that cannot get one is the warning.
                waiting = request.data.get('waiting') is True
                (logger.info if waiting else logger.warning)(
                    'live-activity: user %s has no start token yet — %s',
                    request.user.pk, status_[:120])
                return Response({'ok': True, 'recorded': False})
            return Response({'detail': 'token is required.'}, status=400)
        # Keyed on the token, not the user: a phone handed to a different
        # golfer must not leave the previous one addressable on it.
        info = {'user': request.user}
        # What the phone can see, so a card that never appears can be told
        # apart: iOS too old, Live Activities switched off, or a push Apple
        # accepted and the phone dropped. Older builds send none of it.
        if request.data.get('ios_version') is not None:
            info['ios_version'] = str(request.data.get('ios_version'))[:60]
        if request.data.get('app_version') is not None:
            info['app_version'] = str(request.data.get('app_version'))[:30]
        if isinstance(request.data.get('activities_enabled'), bool):
            info['activities_enabled'] = request.data['activities_enabled']
        LiveActivityStartToken.objects.update_or_create(
            token=token, defaults=info)
        # Logged loudly on purpose: this arriving is the ONE signal that the
        # whole iOS half worked — the observer installed, iOS issued a
        # push-to-start token, and the phone reached this server. Its absence
        # is otherwise indistinguishable from a phone that never ran the code.
        logger.info('live-activity: start token registered for user %s (%s…)',
                    request.user_id if hasattr(request, 'user_id')
                    else request.user.pk, token[:12])
        return Response({'ok': True})

    def delete(self, request):
        from tournament.models import LiveActivityStartToken
        token = (request.data.get('token') or '').strip()
        qs = LiveActivityStartToken.objects.filter(user=request.user)
        if token:
            qs = qs.filter(token=token)
        qs.delete()
        return Response({'ok': True})


class RoundLiveActivityTokenView(APIView):
    """
    POST   /api/rounds/<pk>/live-activity/token/  {token}  → {ok: true}
    DELETE /api/rounds/<pk>/live-activity/token/           → {ok: true}

    iOS hands the app a push token per Live Activity, and may reissue it while
    the activity is running, so the app posts here every time it changes and we
    upsert rather than append.  DELETE is the app saying the activity is over:
    a push to an ended activity is discarded by APNs, so the row is only a way
    to waste a request.

    Read access is enough to register.  A watcher following the round on their
    lock screen wants the same board the players see; the only slot that
    differs between the four golfers is the money line.
    """

    permission_classes = [IsAuthenticated]

    def post(self, request, pk):
        from accounts.scoring_access import round_for_reader
        from tournament.models import LiveActivityToken
        rnd   = round_for_reader(request.user, pk)
        token = (request.data.get('token') or '').strip()
        if not token:
            return Response({'detail': 'token is required.'}, status=400)
        LiveActivityToken.objects.update_or_create(
            round=rnd, user=request.user, defaults={'token': token})
        return Response({'ok': True})

    def delete(self, request, pk):
        from accounts.scoring_access import round_for_reader
        from tournament.models import LiveActivityToken
        rnd = round_for_reader(request.user, pk)
        LiveActivityToken.objects.filter(round=rnd, user=request.user).delete()
        return Response({'ok': True})


# ---------------------------------------------------------------------------
# TEAM PLAY  (docs/design-review/handoff-team-play/SPEC.md)
# ---------------------------------------------------------------------------

class TeamPlaySetupView(APIView):
    """
    GET  /api/tournaments/{id}/team-play/setup/ — the config, or the defaults.
    POST /api/tournaments/{id}/team-play/setup/ — create or update it.

    One row holds every choice the TD makes across wizard steps 3–7, because
    they are read together everywhere afterwards: the format decides the card,
    the ball count decides the shamble allowance, and the allowance decides the
    board.

    **The format locks at the first score.**  A one-number card cannot be
    re-read as four, so a POST that would change the format or the counts after
    a score has landed is refused rather than silently ignored.
    """

    # The fields a locked config still accepts. Money is argued about after the
    # round as often as before it, and none of it can invalidate a score.
    UNLOCKED_FIELDS = {
        'entry_fee', 'places_paid', 'split_pcts', 'drive_penalty',
    }
    LOCKED_FIELDS = {
        'team_size', 'team_format', 'ball_count_mode', 'ball_count_fixed',
        'ball_counts',
    }

    def get(self, request, pk):
        from tournament.models import TeamPlayConfig
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        cfg = getattr(tournament, 'team_play_config', None)
        if cfg is None:
            cfg = TeamPlayConfig(tournament=tournament)
            configured = False
        else:
            configured = True
        return Response({
            'configured'            : configured,
            'team_size'             : cfg.team_size,
            'team_format'           : cfg.team_format,
            # Server-owned lists: the size decides which formats are legal and
            # the FORMAT decides which drive rules are, so the wizard cannot
            # offer a combination the scoring cannot honour.
            'formats'               : list(
                cfg.FORMATS_BY_SIZE.get(cfg.team_size, ())),
            'drive_rules'           : list(cfg.drive_rules_allowed),
            'requires_drive_pick'   : cfg.requires_drive_pick,
            'ball_count_mode'       : cfg.ball_count_mode,
            'ball_count_fixed'      : cfg.ball_count_fixed,
            'ball_counts'           : cfg.ball_counts or {},
            'drive_rule'            : cfg.drive_rule,
            'drives_required'       : cfg.drives_required,
            'drive_penalty'         : cfg.drive_penalty,
            'handicap_mode'         : cfg.handicap_mode,
            'allowance_override_pct': cfg.allowance_override_pct,
            'entry_fee'             : float(cfg.entry_fee or 0),
            'places_paid'           : cfg.places_paid,
            'split_pcts'            : cfg.split_pcts or [],
            'locked'                : cfg.is_locked,
        })

    def post(self, request, pk):
        from tournament.models import TeamPlayConfig
        from services.team_play_state import sync_teams
        tournament = account_get_or_404(Tournament, request.user.account, pk=pk)
        d = request.data

        existing = getattr(tournament, 'team_play_config', None)
        if existing is not None and existing.is_locked:
            changing = {
                f for f in self.LOCKED_FIELDS
                if f in d and d[f] != getattr(existing, f)
            }
            if changing:
                return Response(
                    {'detail': 'Format is locked — the first score has been '
                               'entered. A one-number card cannot be re-read '
                               'as four.',
                     'fields': sorted(changing)},
                    status=status.HTTP_409_CONFLICT,
                )

        # The split has to reach 100 or the pool will not balance at
        # settlement. Named in dollars on the screen; refused here so an API
        # caller cannot post a table the UI would have blocked.
        split = d.get('split_pcts')
        if split:
            total = sum(int(p) for p in split)
            if total != 100:
                return Response(
                    {'detail': f'Split totals {total}% — it has to reach 100 '
                               f'or the pool will not balance at settlement.'},
                    status=status.HTTP_400_BAD_REQUEST,
                )

        # The team size decides which formats are legal, and a mismatch is
        # nonsense rather than a preference: there is no two-golfer shamble and no
        # four-golfer Chapman. Refused here so an API caller cannot post a shape
        # the scoring has no card for.
        size = int(d.get('team_size', getattr(existing, 'team_size', 4)) or 4)
        if size not in TeamPlayConfig.FORMATS_BY_SIZE:
            return Response(
                {'detail': 'team_size must be 4 (fours) or 2 (pairs).'},
                status=status.HTTP_400_BAD_REQUEST)
        allowed = TeamPlayConfig.FORMATS_BY_SIZE[size]
        fmt = d.get('team_format', getattr(existing, 'team_format', None))
        if fmt is not None and fmt not in allowed:
            label = 'pairs' if size == 2 else 'fours'
            return Response(
                {'detail': f'{fmt} is not a {label} format. '
                           f'{label.capitalize()} play '
                           f'{", ".join(allowed)}.'},
                status=status.HTTP_400_BAD_REQUEST)

        defaults = {'team_size': size}
        for field in ('team_format', 'ball_count_mode', 'drive_rule',
                      'drive_penalty', 'handicap_mode'):
            if field in d:
                defaults[field] = d[field]
        for field in ('ball_count_fixed', 'drives_required', 'places_paid'):
            if field in d:
                defaults[field] = int(d[field])

        # The tee-shot control does three different jobs and the FORMAT picks
        # which. Best ball and Chapman have both golfers driving every hole with no
        # choice to record, so there is nothing a quota could count; alternate
        # shot has a rota, which is a schedule and not a quota at all. Coerced
        # rather than refused — a TD switching format should not have to go
        # back and un-set a rule that no longer exists.
        probe = TeamPlayConfig(
            team_size   = size,
            team_format = defaults.get(
                'team_format', getattr(existing, 'team_format', None)
                or TeamPlayConfig.FORMAT_SCRAMBLE),
        )
        rules = probe.drive_rules_allowed
        current_rule = defaults.get(
            'drive_rule', getattr(existing, 'drive_rule', None)
            or TeamPlayConfig.DRIVE_NONE)
        if current_rule not in rules:
            defaults['drive_rule'] = rules[0]

        # A window can only be asked for as many drives as it has holes to
        # give, shared between the golfers: two each per nine for a foursome, four
        # for a pair. Above that the quota is impossible before a ball is
        # struck — a different thing from the shortfall the tracker warns
        # about, which the team chose. Clamped rather than refused, like the
        # drive rule above: switching size or rule should not send the TD back
        # to un-set a number that used to be legal.
        probe.drive_rule = defaults.get(
            'drive_rule', getattr(existing, 'drive_rule', None)
            or TeamPlayConfig.DRIVE_NONE)
        cap = probe.max_drives_per_golfer
        wanted = defaults.get(
            'drives_required', getattr(existing, 'drives_required', 1) or 1)
        if wanted > cap:
            defaults['drives_required'] = cap
        elif wanted < 1:
            defaults['drives_required'] = 1
        if 'ball_counts' in d:
            defaults['ball_counts'] = d['ball_counts'] or {}
        if 'split_pcts' in d:
            defaults['split_pcts'] = [int(p) for p in (d['split_pcts'] or [])]
        if 'entry_fee' in d:
            defaults['entry_fee'] = d['entry_fee'] or 0
        if 'allowance_override_pct' in d:
            v = d['allowance_override_pct']
            defaults['allowance_override_pct'] = None if v in (None, '') else int(v)

        TeamPlayConfig.objects.update_or_create(
            tournament=tournament, defaults=defaults,
        )
        # Marking the shape on the tournament is what keeps it out of
        # is_individual_play — a team event must not inherit the always-on cap,
        # the field-wide allowance or best-N counting.
        games = list(tournament.active_games or [])
        if 'team_play' not in games:
            games.append('team_play')
            tournament.active_games = games
            tournament.save(update_fields=['active_games'])

        sync_teams(tournament)
        return self.get(request, pk)


class TeamPlayView(APIView):
    """
    GET /api/tournaments/{id}/team-play/

    The read model: the config, the field, and every team with its worked
    allowance and drive state. One call, because the build-teams screen shows
    all six teams' figures against each other and the balance strip is the
    whole argument for the screen.
    """
    def get(self, request, pk):
        from services.team_play_state import team_play_summary
        tournament = tournament_for_reader(request.user, pk)
        summary = team_play_summary(tournament)
        if summary is None:
            return Response({'configured': False})
        return Response(summary)


class TeamPlayTeamView(APIView):
    """
    POST /api/foursomes/{id}/team-play/team/ — rename a team.

    Colour is assigned regardless and is NOT settable here: it does real work
    on the leaderboard and the scorecard, and a TD renaming their team should not
    be able to leave two teams sharing a block.

    **Blank resets to the default** — `Group N` for a foursome, the two
    surnames for a pair. Not the colour: `team_dict` is explicit that an
    unnamed team is `Group N` and the colour identifies the row rather than
    naming it, and clearing a name should give back the thing the wizard
    showed.

    **A pair is named on its own row, not on the Foursome.** Two pairs share a
    playing group, so `Foursome.name` is the GROUP's name and cannot also be
    one of theirs.
    """
    def post(self, request, pk):
        from services.team_play_state import (
            apply_default_name, ensure_team_state, team_name,
        )
        foursome = foursome_for_scorer(request.user, pk)
        from services.team_play_state import PAIR_NAME_MAX
        config = getattr(foursome.round.tournament, 'team_play_config', None)
        slot = _team_slot(request, foursome, config)
        # A foursome keeps the ball game's 16; a pair gets the wider cap its
        # own surnames need.
        cap = PAIR_NAME_MAX if (config and config.is_pairs) else 16
        name = (request.data.get('name') or '').strip()[:cap]
        state = ensure_team_state(foursome, slot=slot)
        pairs = config is not None and config.is_pairs

        if pairs:
            state.name = name
        else:
            foursome.name = name
            foursome.save(update_fields=['name'])
        # A pair's surname default follows the roster until somebody types over
        # it; after that a swapped golfer must not drag the name with them.
        state.name_is_default = not name
        state.save(update_fields=['name', 'name_is_default'])
        if config is not None:
            apply_default_name(foursome, config, state, slot=slot)

        return Response({
            'foursome_id': foursome.id,
            'slot'   : slot,
            'name'   : (team_name(foursome, config, slot=slot)
                        if config is not None
                        else (foursome.name or f'Group {foursome.group_number}')),
            'colour' : state.colour,
        })


class TeamPlaySplitView(APIView):
    """
    POST /api/foursomes/{id}/team-play/split/ — who is paired with whom inside
    a playing group.

    Four golfers go off one tee time as one group; in a pairs event that group
    holds TWO teams, and this says which two golfers are which. The default is the
    order the TD dragged them into on Groups & Tees — first two, then the next
    two — and this is how they changes it without rebuilding the round.

    Body: ``{"slots": {"<player_id>": 1 | 2}}``. Every real golfer in the
    group must be named, because a split that leaves somebody out is a golfer
    on no team.
    """
    def post(self, request, pk):
        foursome = foursome_for_scorer(request.user, pk)
        config = getattr(foursome.round.tournament, 'team_play_config', None)
        if config is None or not config.is_pairs:
            return Response(
                {'detail': 'Only a pairs event splits a playing group — a '
                           'foursome event has one team per group.'},
                status=status.HTTP_400_BAD_REQUEST)
        if config.is_locked:
            return Response(
                {'detail': 'The first score has been entered. Re-pairing now '
                           'would move scores between teams.'},
                status=status.HTTP_409_CONFLICT)

        raw = request.data.get('slots') or {}
        members = list(foursome.memberships.filter(player__is_phantom=False))
        wanted = {}
        for m in members:
            v = raw.get(str(m.player_id), raw.get(m.player_id))
            if v is None:
                return Response(
                    {'detail': f'{m.player.name} is not in the split. Every '
                               f'golfer in the group has to be on a team.'},
                    status=status.HTTP_400_BAD_REQUEST)
            if int(v) not in (1, 2):
                return Response({'detail': 'A slot is 1 or 2.'},
                                status=status.HTTP_400_BAD_REQUEST)
            wanted[m.player_id] = int(v)

        # A team of one is a golfer with no partner. It is allowed to EXIST —
        # the odd-field block names them and the wizard waits on it — but it
        # cannot be created deliberately here while a legal split is available.
        counts = {}
        for v in wanted.values():
            counts[v] = counts.get(v, 0) + 1
        if len(members) == 4 and sorted(counts.values()) != [2, 2]:
            return Response(
                {'detail': 'Four golfers split two and two.'},
                status=status.HTTP_400_BAD_REQUEST)

        for m in members:
            if m.team_play_slot != wanted[m.player_id]:
                m.team_play_slot = wanted[m.player_id]
                m.save(update_fields=['team_play_slot'])

        from services.team_play_state import sync_teams
        sync_teams(foursome.round.tournament)
        from services.team_play_state import team_dict, team_slots
        return Response({
            'foursome_id': foursome.id,
            'teams': [team_dict(foursome, config, s)
                      for s in team_slots(foursome, config)],
        })


class TeamPlayDriveView(APIView):
    """
    POST /api/foursomes/{id}/team-play/drive/ — record whose drive was taken.

    It never blocks: the team may knowingly take the shortfall, and by default
    a shortfall costs nothing. The warning is the card's job, and it fires two
    holes before the quota fails rather than on 18.
    """
    def post(self, request, pk):
        from tournament.models import TeamDrivePick
        from services.team_play_state import drive_state
        foursome = foursome_for_scorer(request.user, pk)
        hole      = int(request.data.get('hole_number') or 0)
        player_id = request.data.get('player_id')

        if not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1–18.'},
                            status=status.HTTP_400_BAD_REQUEST)

        config0 = getattr(foursome.round.tournament, 'team_play_config', None)
        slot = _team_slot(request, foursome, config0)

        if player_id in (None, ''):
            TeamDrivePick.objects.filter(
                foursome=foursome, slot=slot, hole_number=hole).delete()
        else:
            member = foursome.memberships.filter(
                player_id=int(player_id), player__is_phantom=False,
                team_play_slot=slot).first()
            if member is None:
                # The phantom has no tee shot — its ball is played by whoever
                # is not driving, which is a different question.
                return Response(
                    {'detail': 'That golfer is not on this team.'},
                    status=status.HTTP_400_BAD_REQUEST)
            TeamDrivePick.objects.update_or_create(
                foursome=foursome, slot=slot, hole_number=hole,
                defaults={'player': member.player},
            )

        if config0 is None:
            return Response({'detail': 'This round is not a Foursome Play event.'},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(drive_state(foursome, config0, slot))


class TeamPlayPairsView(APIView):
    """
    POST /api/foursomes/{id}/team-play/pairs/ — the alternating-pairs rota.

    Set by the team on the 1st tee, before the first score, and then **fixed
    for eighteen holes**. A rota that can be re-cut mid-round is not a rota, so
    a second POST is refused rather than quietly overwriting the first.
    """
    def post(self, request, pk):
        from django.utils import timezone
        from services.team_play_state import ensure_team_state
        foursome = foursome_for_scorer(request.user, pk)
        cfg = getattr(foursome.round.tournament, 'team_play_config', None)
        slot = _team_slot(request, foursome, cfg)
        state = ensure_team_state(foursome, slot=slot)

        if state.pairs_are_set:
            return Response(
                {'detail': 'The rota is set for the round. Four golfers decide who '
                           'is with whom on the 1st tee, and a rota that can be '
                           're-cut mid-round is not a rota.'},
                status=status.HTTP_409_CONFLICT,
            )

        pairs = request.data.get('pairs') or []
        member_ids = set(
            foursome.memberships.filter(player__is_phantom=False,
                                        team_play_slot=slot)
            .values_list('player_id', flat=True)
        )
        flat = [pid for pair in pairs for pid in pair]
        if not pairs or any(pid not in member_ids for pid in flat):
            return Response({'detail': 'Every driver must be on this team.'},
                            status=status.HTTP_400_BAD_REQUEST)

        state.drive_pairs       = [[int(p) for p in pair] for pair in pairs]
        state.drive_pairs_set_at = timezone.now()
        state.save(update_fields=['drive_pairs', 'drive_pairs_set_at'])

        from services.team_play_state import drive_state
        return Response(drive_state(foursome, cfg, slot) if cfg else {})


class TeamPlayScoreView(APIView):
    """
    POST /api/foursomes/{id}/team-play/score/ — a scramble hole.

    One number for the ball the team played. Four boxes with three ignored is
    the easiest way to get a scramble card wrong, so there is only ever one
    value here; a shamble posts four ordinary per-golfer scores through the
    normal score endpoint instead.
    """
    def post(self, request, pk):
        from services.team_play_scoring import submit_team_score, team_round
        foursome = foursome_for_scorer(request.user, pk)
        config = getattr(foursome.round.tournament, 'team_play_config', None)
        if config is None:
            return Response({'detail': 'This round is not a Foursome Play event.'},
                            status=status.HTTP_400_BAD_REQUEST)
        if not config.plays_one_ball:
            return Response(
                {'detail': f'{config.get_team_format_display()} records a score '
                           f'per golfer — post them through the normal score '
                           f'endpoint.'},
                status=status.HTTP_400_BAD_REQUEST)

        hole = int(request.data.get('hole_number') or 0)
        if not 1 <= hole <= 18:
            return Response({'detail': 'hole_number must be 1–18.'},
                            status=status.HTTP_400_BAD_REQUEST)

        slot = _team_slot(request, foursome, config)
        submit_team_score(foursome, hole, request.data.get('gross_score'),
                          slot=slot)
        return Response(team_round(foursome, config, slot))


class TeamPlayCardView(APIView):
    """
    GET /api/foursomes/{id}/team-play/card/?hole=7

    The hole as the card draws it. For a shamble that means the four scores
    with the counting ones flagged — a golfer who shot 5 must see instantly that
    their 5 was not used, or the total looks wrong and someone re-enters it.
    """
    def get(self, request, pk):
        from services.team_play_state import (
            _real_memberships, drive_control_kind, drive_state,
            resolved_counts, tee_note,
        )
        from services.team_play_scoring import (
            field_standing, golfers_by_hole, net_to_par_by_hole, shamble_hole,
            team_hole_scores, team_round,
        )
        foursome = foursome_for_reader(request.user, pk)
        config = getattr(foursome.round.tournament, 'team_play_config', None)
        if config is None:
            return Response({'detail': 'This round is not a Foursome Play event.'},
                            status=status.HTTP_400_BAD_REQUEST)

        # The holes this group actually plays, in the order it plays them —
        # a shotgun group starting on 9 runs 9…18, 1…8. Computed here from
        # services.hole_plan so the card never has to re-derive the wrap.
        from services.hole_plan import play_order
        order = play_order(foursome.round, foursome)

        raw = request.query_params.get('hole')
        if raw:
            hole = int(raw)
        else:
            # No hole asked for: open on the first one this group has not
            # finished, so a card resumes where the group is rather than at
            # the top of the course.
            hole = _first_unplayed_team_hole(foursome, config, order)

        # Par / SI / yards for BOTH formats. The scramble needs them as much as
        # the shamble does — the picker anchors on par, and a card that guesses
        # 4 centres the strip wrong on every par 3 and par 5.
        from services.team_play_state import hole_data
        info = next(
            (h for h in hole_data(foursome) if h.get('number') == hole), {})

        from services.team_play_state import (
            team_initials, team_name, team_slots,
        )
        from scoring.handicap import _strokes_on_hole

        slots = team_slots(foursome, config)

        # Where each team stands in the FIELD — the one fact the card cannot
        # work out for itself, because it holds one playing group and a place
        # is a fact about all of them. Computed once for the whole card rather
        # than per team, and through the same ranking the board uses so the
        # standing row and the board it links to cannot disagree.
        standings = field_standing(foursome.round.tournament, config)

        def _team_block(slot):
            """One team's half of the card.

            **The card belongs to the playing GROUP, not the team.** Four
            golfers go off one tee with one scorer, so one person enters
            everything on it — and in pairs that is two teams' worth. Each
            block is self-contained so the client draws them one under the
            other without knowing which is which.
            """
            rnd = team_round(foursome, config, slot)
            team_strokes = 0
            if (config.plays_one_ball and rnd.get('allowance')
                    and info.get('stroke_index')):
                team_strokes = _strokes_on_hole(
                    rnd['allowance'], info['stroke_index'])

            state = next((st for st in foursome.team_play_states.all()
                          if st.slot == slot), None)
            block = {
                'slot'         : slot,
                'name'         : team_name(foursome, config, slot=slot),
                # `B & P` — the label the group scorecard can actually fit.
                'short_name'   : team_initials(foursome, config, slot=slot),
                'colour'       : state.colour if state else '',
                'team_strokes' : team_strokes,
                # Where the strokes fall, across the WHOLE round. Seeing which
                # holes carry one is half the reason the card sits under the
                # entry — a dot on the hole you happen to be standing on tells
                # you nothing about the two coming up.
                #
                # A one-ball format has a single team figure, so this is the
                # team's. An own-ball format keeps handicaps per golfer, so it
                # is keyed by player and the card shows whichever golfer is
                # selected.
                'strokes_by_hole': _team_strokes_by_hole(
                    foursome, config, rnd, slot),
                'golfer_strokes' : _golfer_strokes_by_hole(
                    foursome, config, slot),
                'net_to_par_by_hole': net_to_par_by_hole(
                    foursome, config, rnd),
                'golfers_by_hole': golfers_by_hole(foursome, config, slot),
                'round'        : rnd,
                'drive'        : drive_state(foursome, config, slot),
                # What the tee-shot control DOES — a record, an instruction, a
                # rota, or nothing at all.
                'drive_control': drive_control_kind(config),
                # …and the sentence it answers with. Alternate shot, on EVERY
                # tee: "Maiolini tees." A pair that loses track plays a hole
                # out of order and the round is gone.
                'tee_note'     : tee_note(foursome, config, hole, slot),
                'requires_drive_pick': config.requires_drive_pick,
                'drive_options': _team_drive_options(
                    foursome, config, hole, slot),
                # Who is ON this team. A pairs group holds two, and the card
                # has to be able to say which one the reader plays for — a
                # one-ball format sends no per-golfer rows, so without this
                # there is nothing on the block to match him against.
                'player_ids': [m.player_id
                               for m in _real_memberships(foursome, slot)],
                'standing': standings.get((foursome.id, slot)),
            }
            if config.plays_one_ball:
                block['team_score'] = team_hole_scores(foursome, slot).get(hole)
            else:
                block['shamble'] = shamble_hole(
                    foursome, hole, resolved_counts(foursome, config),
                    config, slot)
            return block

        teams = [_team_block(slot) for slot in slots]

        body = {
            'format'    : config.team_format,
            'team_size' : config.team_size,
            'hole'      : hole,
            'play_order': order,
            'par'       : info.get('par'),
            'stroke_index': info.get('stroke_index'),
            'yards'     : info.get('yards'),
            'group_name': foursome.name or f'Group {foursome.group_number}',
            # Par by hole, so the scorecard under the entry can draw its PAR
            # row without a second call.
            'pars'      : {str(h['number']): h.get('par')
                           for h in hole_data(foursome)},
            'stroke_indexes': {str(h['number']): h.get('stroke_index')
                               for h in hole_data(foursome)},
            # One entry per team on this card. A foursome event always sends
            # exactly one; a pairs group sends one or two.
            'teams'     : teams,
        }
        # The first team's fields stay at the top level as well, so a client
        # that predates the two-pair card still reads a whole, correct card for
        # the team it knows about.
        body.update({k: v for k, v in teams[0].items() if k != 'slot'})
        return Response(body)


def _team_slot(request, foursome, config) -> int:
    """Which team inside the playing group this write is for.

    A four-golfer event has exactly one, so the parameter is absent and the answer
    is 1 — which is what every existing caller sends by not sending it. A pairs
    group of four holds two, and the card names the one it is writing.

    An out-of-range slot falls back to the first team actually in the group
    rather than 400ing: the group may have shrunk to one pair since the card
    loaded, and refusing a score because of that would be the app losing a
    number a golfer already made.
    """
    from services.team_play_state import team_slots
    raw = request.data.get('slot', request.query_params.get('slot'))
    try:
        slot = int(raw)
    except (TypeError, ValueError):
        slot = 1
    if config is None:
        return 1
    available = team_slots(foursome, config)
    return slot if slot in available else (available[0] if available else 1)


def _team_drive_options(foursome, config, hole, slot=1):
    """`[{player_id, name, picked}]` — the chips the card draws, and which one
    is on.

    Empty only when the control is absent — best ball and Chapman have both golfers
    driving every hole, so there is nobody to tap.

    A ROTA sends the roster too, with nothing picked. Nothing is chosen on the
    hole, but the card that sets the rota on the 1st tee needs the names, and
    that card is the one thing the fours build left open — the endpoint was
    written and nothing called it.
    """
    from services.team_play_state import (
        _real_memberships, drive_control_kind, drive_picks,
    )

    if drive_control_kind(config) not in ('record', 'instruction', 'rota'):
        return []
    picked = drive_picks(foursome, slot).get(hole)
    return [
        {'player_id': m.player_id, 'name': m.player.name,
         'picked': m.player_id == picked}
        for m in _real_memberships(foursome, slot)
    ]


def _team_strokes_by_hole(foursome, config, rnd, slot=1):
    """`{hole: strokes}` for the TEAM — one-ball formats only, where a single
    figure covers the side. Empty on an own-ball format, whose strokes belong
    to golfers."""
    from scoring.handicap import _strokes_on_hole
    from services.team_play_state import hole_data

    if not config.plays_one_ball or not rnd.get('allowance'):
        return {}
    return {
        str(h['number']): _strokes_on_hole(
            rnd['allowance'], h.get('stroke_index', h['number']))
        for h in hole_data(foursome)
    }


def _golfer_strokes_by_hole(foursome, config, slot=1):
    """`{player_id: {hole: strokes}}` for an own-ball format, off each golfer's
    own playing handicap. Empty on a one-ball format, which has no per-golfer
    ball."""
    from scoring.handicap import _strokes_on_hole
    from services.team_play_state import hole_data

    if config.plays_one_ball:
        return {}
    from services.team_handicap import player_own_ball_handicap
    from services.team_play_state import allowance_label

    holes = hole_data(foursome)
    gross_only = config.handicap_mode == 'gross'
    pct = allowance_label(foursome, config).get('pct') or 100

    out = {}
    for m in foursome.memberships.select_related('player').filter(
            team_play_slot=slot):
        hcp = 0 if gross_only else player_own_ball_handicap(
            m.course_handicap, pct)
        out[str(m.player_id)] = {
            str(h['number']): _strokes_on_hole(
                hcp, h.get('stroke_index', h['number']))
            for h in holes
        }
    return out


def _is_team_play_round(round_obj) -> bool:
    """True when this round belongs to a configured Foursome Play tournament."""
    t = round_obj.tournament
    return bool(t and t.is_team_play and hasattr(t, 'team_play_config'))


def _first_unplayed_team_hole(foursome, config, order):
    """The first hole in play order this team has not finished.

    A one-ball hole is finished when its number is in; an own-ball hole when
    every ball on it is. Falls back to the group's starting hole once the round
    is complete, so a finished card opens where it began rather than nowhere.
    """
    from services.team_play_state import resolved_counts
    from services.team_play_scoring import shamble_hole, team_hole_scores

    from services.team_play_state import team_slots
    slots = team_slots(foursome, config)

    if config.plays_one_ball:
        scored = [team_hole_scores(foursome, s) for s in slots]
        for h in order:
            # The card is the GROUP's, so it opens on the first hole any team
            # on it has not finished — one card, two pairs, and the group
            # walks the course together.
            if any(sc.get(h) is None for sc in scored):
                return h
    else:
        counts = resolved_counts(foursome, config)
        for h in order:
            if any(not shamble_hole(foursome, h, counts, config, s)['complete']
                   for s in slots):
                return h
    return order[0] if order else 1


class TeamPlayLeaderboardView(APIView):
    """GET /api/tournaments/{id}/team-play/leaderboard/ — six rows, one column."""
    def get(self, request, pk):
        from services.team_play_scoring import leaderboard
        tournament = tournament_for_reader(request.user, pk)
        board = leaderboard(tournament)
        if board is None:
            return Response({'configured': False})
        return Response(board)


class TeamPlaySettlementView(APIView):
    """GET /api/tournaments/{id}/team-play/settlement/ — one pool, three places."""
    def get(self, request, pk):
        from services.team_play_scoring import settlement
        tournament = tournament_for_reader(request.user, pk)
        body = settlement(tournament)
        if body is None:
            return Response({'configured': False})
        return Response(body)


# ---------------------------------------------------------------------------
# Oakmont SWAT
# ---------------------------------------------------------------------------

class SwatSnakeView(APIView):
    """POST /api/swat/teams/preview/ — the Teams screen's deal.

    Body: ``{"player_ids": [...], "allow_fivesomes": false,
    "teams": [[id, ...], ...]?}``. With no ``teams`` it is the snake deal;
    with them it is the TD's arrangement, checked and named. Never writes, and
    runs before any round exists (the wizard asks while it is still drawing).
    """
    def post(self, request):
        from services.swat import SwatError, preview_teams
        ids = request.data.get('player_ids') or []
        owned = set(Player.objects.filter(
            account=request.user.account, pk__in=ids).values_list('pk', flat=True))
        if len(owned) != len(set(ids)):
            return Response({'detail': 'Unknown golfer.'},
                            status=status.HTTP_400_BAD_REQUEST)
        try:
            data = preview_teams(
                list(ids), allow_fivesomes=bool(request.data.get('allow_fivesomes')),
                teams=request.data.get('teams'))
        except SwatError as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response(data)


class SwatSetupView(APIView):
    """GET/POST /api/rounds/{id}/swat/setup/ — the stake and the fivesome switch."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from games.models import SwatConfig
        cfg = SwatConfig.objects.filter(round=round_obj).first()
        return Response({
            'configured': cfg is not None,
            'stake': float(cfg.stake) if cfg else 6.0,
            'allow_fivesomes': bool(cfg and cfg.allow_fivesomes),
            'edited': bool(cfg and cfg.edited)})

    @transaction.atomic
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from services.group_field import GroupGameExcluded
        from services.swat import SwatError, setup_swat
        try:
            cfg = setup_swat(
                round_obj, stake=request.data.get('stake', 6),
                allow_fivesomes=bool(request.data.get('allow_fivesomes')))
        except (SwatError, GroupGameExcluded, ArithmeticError) as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        return Response({'configured': True, 'stake': float(cfg.stake),
                         'allow_fivesomes': cfg.allow_fivesomes},
                        status=status.HTTP_201_CREATED)


class SwatTeamsView(APIView):
    """POST /api/rounds/{id}/swat/teams/ — write the teams as the groups.

    Body: ``{"teams": [[player_id, ...], ...], "tees": {player_id: tee_id},
    "handicap_allowance": 1.0}``. Refused once a score is posted. Also draws
    the phantom order, so it is the moment the round "starts" for SWAT.
    """
    @transaction.atomic
    def post(self, request, pk):
        round_obj = account_get_or_404(Round, request.user.account, pk=pk)
        from services.round_setup import RoundRegroupLocked
        from services.swat import SwatError, apply_teams
        teams = request.data.get('teams') or []
        tees = {int(k): int(v) for k, v in (request.data.get('tees') or {}).items()}
        try:
            apply_teams(round_obj, teams, tees,
                        allowance=float(request.data.get('handicap_allowance', 1.0)))
        except (SwatError, RoundRegroupLocked, ValueError) as exc:
            return Response({'detail': str(exc)},
                            status=status.HTTP_400_BAD_REQUEST)
        from services.swat import swat_summary
        return Response(swat_summary(round_obj), status=status.HTTP_201_CREATED)


class SwatResultView(APIView):
    """GET /api/rounds/{id}/swat/ — the SWAT board."""
    def get(self, request, pk):
        round_obj = round_for_reader(request.user, pk)
        from services.swat import swat_summary
        return Response(swat_summary(round_obj))


# ── Follow a golfer ─────────────────────────────────────────────────────────

def _follow_row(f, *, other, with_phone=False):
    """One row of Settings > Following, from the caller's side.  `other` is the
    user at the far end.  Playing-now is the golfer's round in progress."""
    from services.following import display_name
    row = {'id': f.id, 'user_id': other.id, 'name': display_name(other),
           'status': f.status, 'since': f.created_at.isoformat()}
    if with_phone:
        row['phone'] = other.phone
    return row


def _playing_now(user):
    """{'course', 'thru', 'round_id'} for the user's round in progress, else
    None.  `thru` counts holes he has a score on."""
    from core.models import Player
    from scoring.models import HoleScore
    from tournament.models import Round
    pids = list(Player.objects.filter(user=user).values_list('id', flat=True))
    if not pids:
        return None
    rnd = (Round.objects.filter(status='in_progress',
                                foursomes__memberships__player_id__in=pids)
           .select_related('course').order_by('-id').first())
    if rnd is None:
        return None
    thru = (HoleScore.objects.filter(foursome__round_id=rnd.id,
                                     player_id__in=pids)
            .values('hole_number').distinct().count())
    if not thru:
        return None
    return {'round_id': rnd.id, 'course': rnd.course.name, 'thru': thru}


class FollowingView(APIView):
    """GET /api/following/ — requests waiting on me, golfers I follow, and my
    followers.  `follower_count` feeds the round-setup line."""
    permission_classes = [IsAuthenticated]

    def get(self, request):
        from accounts.models import Follow
        u = request.user
        requests_ = Follow.objects.filter(golfer=u, status=Follow.REQUESTED)
        followers = Follow.objects.filter(golfer=u, status=Follow.APPROVED)
        following = Follow.objects.filter(follower=u)
        out_following = []
        for f in following.select_related('golfer'):
            row = _follow_row(f, other=f.golfer, with_phone=True)
            if f.status == Follow.APPROVED:
                row['playing_now'] = _playing_now(f.golfer)
            out_following.append(row)
        return Response({
            'requests':       [_follow_row(f, other=f.follower)
                               for f in requests_.select_related('follower')],
            'following':      out_following,
            'followers':      [_follow_row(f, other=f.follower)
                               for f in followers.select_related('follower')],
            'follower_count': followers.count(),
        })


class FollowRequestView(APIView):
    """POST /api/following/request/ {player_id} — ask to follow a roster golfer
    who is on Halved.  Returns the follow and whether it took effect at once."""
    permission_classes = [IsAuthenticated]

    def post(self, request):
        from core.models import Player
        from services import following
        player = account_get_or_404(
            Player, request.user.account, pk=request.data.get('player_id'))
        try:
            f, created = following.request_follow(request.user, player)
        except following.FollowError as e:
            return Response({'detail': str(e)}, status=status.HTTP_400_BAD_REQUEST)
        return Response({'id': f.id, 'status': f.status, 'created': created},
                        status=status.HTTP_201_CREATED if created
                        else status.HTTP_200_OK)


class FollowDetailView(APIView):
    """POST /api/following/<id>/ — approve (golfer only).
    DELETE — decline, unfollow or remove a follower (either side); the other
    side is not told."""
    permission_classes = [IsAuthenticated]

    def _get(self, request, pk):
        from django.db.models import Q
        from accounts.models import Follow
        f = Follow.objects.filter(pk=pk).filter(
            Q(follower=request.user) | Q(golfer=request.user)).first()
        if f is None:
            raise Http404
        return f

    def post(self, request, pk):
        from services import following
        f = self._get(request, pk)
        try:
            following.approve(f, request.user)
        except following.FollowError as e:
            return Response({'detail': str(e)}, status=status.HTTP_403_FORBIDDEN)
        return Response({'id': f.id, 'status': f.status})

    def delete(self, request, pk):
        from services import following
        f = self._get(request, pk)
        following.remove(f, request.user)
        return Response(status=status.HTTP_204_NO_CONTENT)


class FoursomePrivateView(APIView):
    """POST /api/foursomes/<id>/private-from-followers/ {player_id, private} —
    hide (or show) this golfer's round from HIS followers."""
    permission_classes = [IsAuthenticated]

    def post(self, request, pk):
        from services import following
        foursome = foursome_for_scorer(request.user, pk)
        m = get_object_or_404(foursome.memberships, player_id=request.data.get('player_id'))
        following.set_private(m, bool(request.data.get('private')))
        return Response({'player_id': m.player_id,
                         'private': m.private_from_followers})


class FollowingActivityTokenView(APIView):
    """POST/DELETE /api/live-activity/following-token/ {token} — the update
    token of the user's Following card.  Not round-scoped, because that card
    lists every golfer he follows (the app posts it as round 0)."""
    permission_classes = [IsAuthenticated]

    def post(self, request):
        from tournament.models import FollowingActivity
        token = (request.data.get('token') or '').strip()
        if not token:
            return Response({'detail': 'token is required.'}, status=400)
        FollowingActivity.objects.update_or_create(
            user=request.user, defaults={'token': token})
        return Response({'ok': True})

    def delete(self, request):
        from tournament.models import FollowingActivity
        FollowingActivity.objects.filter(user=request.user).update(token='')
        return Response({'ok': True})


class FollowingActivityStateView(APIView):
    """GET /api/live-activity/following-state/ — the opening frame of the user's
    Following card, in the same shape as a round's (`{course_name, state,
    stale_after_seconds}`; `{}` when nobody he follows is playing).

    The app asks for it when it opens and starts the activity LOCALLY. A start
    push cannot be relied on for this (iPhone push-to-start has never converted
    in production), and a local start is how a watched round's card already
    reaches a phone: the observer opens the app, and the card goes up."""
    permission_classes = [IsAuthenticated]

    def get(self, request):
        from services.live_activity_following import following_state
        from services.live_activity_push import STALE_AFTER, is_enabled
        if not is_enabled():
            return Response({})
        state = following_state(request.user)
        if not state:
            return Response({})
        return Response({'course_name': '', 'state': state,
                         'stale_after_seconds': STALE_AFTER})
