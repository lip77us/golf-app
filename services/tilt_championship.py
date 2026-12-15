"""
services/tilt_championship.py
-----------------------------
Tilt as a tournament's scoring method: total Tilt points across the rounds that
COUNT (every round, or the best N — services/round_counting.py). Mirrors the
Stableford Championship, with one difference that is the whole game: **every
round starts at x1**. Nothing carries between rounds, so each round is walked
on its own by :func:`services.tilt._walks` and the totals are simply added.

Pool-paid on the counting rounds, paid places, ties split the places they share,
excluded golfers ranked but unpaid — the same flights-aware ranking the
Stableford Championship uses (`services.flights.rank_in_flights`).
"""
from services.flights import cut_index_map, flight_blocks
from services.round_counting import select_counting_rounds


def _config(tournament):
    return getattr(tournament, 'tilt_championship_config', None)


def _aggregate_rounds(tournament, mode, npct) -> dict:
    from services.tilt import _walks, best_run
    rounds = list(tournament.rounds.order_by('round_number'))
    per_player: dict = {}
    for round_obj in rounds:
        expected = round_obj.num_holes or 18
        for pid, w in _walks(round_obj, mode, npct).items():
            walked = w['walked']
            if not walked:
                continue
            entry = per_player.setdefault(pid, {'name': w['name'], 'rows': []})
            entry['rows'].append({
                'points': sum(h['pts'] for h in walked),
                'holes': len(walked),
                'is_complete': len(walked) >= expected,
                'label': f'R{round_obj.round_number}',
                'number': round_obj.round_number,
                'best_run': best_run(walked),
                'next_mult': walked[-1]['nxt'],
                'live': round_obj.status != 'complete',
                'hole_detail': [
                    {'hole': h['hole'], 'points': h['pts'], 'mult': h['mult'],
                     'gross': (w.get('gross') or {}).get(h['hole']),
                     'strokes': (w.get('strokes') or {}).get(h['hole'], 0)}
                    for h in walked],
            })

    aggregated: dict = {}
    for pid, entry in per_player.items():
        rows = entry['rows']
        counts = select_counting_rounds(
            rows, tournament.rounds_to_count, key=lambda r: -r['points'])
        runs = [r['best_run'] for r in rows if r['best_run']]
        aggregated[pid] = {
            'name': entry['name'],
            'points': sum(r['points'] for r, c in zip(rows, counts) if c),
            'holes_played': sum(r['holes'] for r, c in zip(rows, counts) if c),
            'rounds_played': len(rows),
            'round_totals': [r['points'] for r in rows],
            'round_labels': [r['label'] for r in rows],
            'round_numbers': [r['number'] for r in rows],
            'round_holes': [r['hole_detail'] for r in rows],
            'round_counts': counts,
            'round_complete': [r['is_complete'] for r in rows],
            'current_round': rows[-1]['number'],
            'current_thru': rows[-1]['holes'],
            # The chip shows only during a round, and only on the live one.
            'next_mult': rows[-1]['next_mult'] if rows[-1]['live'] else 1,
            'best_run': max(runs, key=lambda b: b['points'], default=None),
        }
    return aggregated


def tilt_championship_standings(tournament) -> list:
    config = _config(tournament)
    if config is not None:
        mode, npct = config.handicap_mode, config.net_percent or 100
        payouts_cfg = {p['place']: float(p['amount'])
                       for p in (config.payouts or [])}
        excluded = set(config.excluded_player_ids or [])
    else:
        mode, npct, payouts_cfg, excluded = 'net', 100, {}, set()

    aggregated = _aggregate_rounds(tournament, mode, npct)
    if not aggregated:
        return []

    from services.flights import flight_map, rank_in_flights
    flights = flight_map(tournament)
    ranked_f, payouts = rank_in_flights(
        aggregated,
        sort_key=lambda kv: -kv[1]['points'],
        rank_key=lambda kv: kv[1]['points'],
        flight_of=lambda pid: flights.get(pid, 1),
        payouts_cfg=payouts_cfg,
        eligible=set(aggregated) - set(excluded),
    )
    flight_of = {pid: f for pid, _d, _r, f in ranked_f}

    standings = []
    for pid, data, rank, _flight in ranked_f:
        is_excluded = pid in excluded
        standings.append({
            'rank': rank,
            'flight': flight_of.get(pid) if flights else None,
            'player_id': pid,
            'player_name': data['name'],
            'total_points': data['points'],
            'holes_played': data['holes_played'],
            'rounds_played': data['rounds_played'],
            'current_round': data.get('current_round'),
            'current_thru': data.get('current_thru', 0),
            'round_totals': data['round_totals'],
            'round_labels': data['round_labels'],
            'round_numbers': data['round_numbers'],
            'round_holes': data['round_holes'],
            'round_counts': data['round_counts'],
            'round_complete': data['round_complete'],
            'next_mult': data['next_mult'],
            'excluded': is_excluded,
            'payout': None if is_excluded else payouts.get(pid),
        })
    return standings


def tilt_championship_summary(tournament) -> dict:
    from services.game_settings import handicap_chip
    from services.tilt import TABLE
    config = _config(tournament)
    standings = tilt_championship_standings(tournament)
    entry_fee = float(config.entry_fee) if config else 0.0
    payouts_cfg = (config.payouts or []) if config is not None else []
    _index_at_cut = cut_index_map(tournament)
    mode = config.handicap_mode if config else 'net'
    npct = (config.net_percent if config else 100) or 100
    chips = [c for c in (handicap_chip(mode, npct, always_percent=True),
                         'Every round starts at ×1',
                         tournament.counting_rule_label) if c]
    return {
        'handicap_mode': mode,
        'net_percent': npct,
        'settings': chips,
        'entry_fee': entry_fee,
        'pool': round(entry_fee * len(standings), 2),
        'total_rounds': tournament.rounds.count(),
        'rounds_played': max((s['rounds_played'] for s in standings), default=0),
        'rounds_to_count': tournament.rounds_to_count,
        'counting_rule': tournament.counting_rule_label,
        'flight_count': tournament.flight_count or 0,
        'flights': flight_blocks(tournament, standings, payouts_cfg),
        'table': dict(TABLE),
        # Every round closed: the prize stops being a projection.
        'final': bool(standings) and not tournament.rounds.exclude(
            status='complete').exists()
                 and tournament.rounds.count() >= (tournament.total_rounds or 1),
        'results': [{**s_, 'index': _index_at_cut.get(s_.get('player_id'))}
                    for s_ in standings],
    }
