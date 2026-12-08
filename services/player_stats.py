"""Your stats — what scoring already records, shown back to the golfer.

Every round YOU played: your own account's, and rounds in other accounts where
a player carrying your verified phone number was a member (the same match the
Playing list uses). Casual rounds by default; tournaments are an option
(`include`), and their money — which is settled per EVENT, not per round — is
reported separately. A shared-ball round (Triple Cup, scramble, cup, team play)
has no personal score and is skipped. A round of fewer than nine holes still
counts for MONEY (a match ended early can have a payout) but not for scoring.
One pass builds a row per round; everything the screen shows is a fold over
those rows, so the filters cannot disagree with the totals.
"""
from collections import Counter, defaultdict

SHARED_BALL = {'triple_cup', 'scramble'}
INCLUDES = ('casual', 'tournament', 'all')


def _course_key(course):
    """The same real course in two accounts is two rows; the API id is what
    says they are one."""
    return course.golf_api_id or f'id{course.id}'


def _person_key(player):
    """One friend is one Player row per account they were added to."""
    from accounts.phone import normalize
    return normalize(player.phone) if player.phone else f'p{player.id}'


def my_round_pairs(user, player, include='casual'):
    """[(round, me)] for every finished round this golfer played, newest first.

    `me` is the golfer's Player ROW IN THAT ROUND'S ACCOUNT — settlement and
    scoring key on it, and in a friend's account it is a different row.
    """
    from accounts.phone import normalize
    from tournament.models import FoursomeMembership, Round

    def wanted(r):
        if include == 'all':
            return True
        return (r.tournament_id is not None) == (include == 'tournament')

    base = (Round.objects.filter(status='complete')
            .select_related('course', 'tournament')
            .prefetch_related('foursomes__memberships__player'))
    pairs = {}
    for r in base.filter(account=user.account,
                         foursomes__memberships__player=player).distinct():
        pairs[r.id] = (r, player)
    phone = getattr(user, 'phone', None)
    if phone:
        mine_elsewhere = {}
        for m in (FoursomeMembership.objects
                  .exclude(foursome__round__account=user.account)
                  .exclude(player__phone='')
                  .filter(foursome__round__status='complete',
                          player__phone__contains=phone[-4:])
                  .select_related('player', 'foursome')):
            if normalize(m.player.phone) == phone:
                mine_elsewhere.setdefault(m.foursome.round_id, m.player)
        for r in base.filter(id__in=list(mine_elsewhere)):
            pairs[r.id] = (r, mine_elsewhere[r.id])
    return sorted((pm for pm in pairs.values() if wanted(pm[0])),
                  key=lambda pm: (pm[0].date, pm[0].created_at), reverse=True)


def _skippable(r):
    """A round with no personal score for anybody."""
    if SHARED_BALL & set(r.active_games or []):
        return True
    t = r.tournament
    if t is not None and not t.is_individual_play:
        return True
    return False


def _round_rows(user, player, include='casual'):
    from services import settlement
    from scoring.models import HoleScore

    rows = []
    for r, me in my_round_pairs(user, player, include):
        if _skippable(r):
            continue
        fs = next((f for f in r.foursomes.all()
                   if any(m.player_id == me.id for m in f.memberships.all())), None)
        if fs is None:
            continue
        m = next(m for m in fs.memberships.all() if m.player_id == me.id)
        scores = list(HoleScore.objects.filter(
            foursome=fs, player=me, gross_score__isnull=False))
        tee = m.tee
        holes = []
        for sc in scores:
            par = (tee.hole(sc.hole_number) or {}).get('par') or 0
            if par:
                holes.append({'n': sc.hole_number, 'par': par, 'gross': sc.gross_score})
        gross = sum(h['gross'] for h in holes)
        par = sum(h['par'] for h in holes)
        net = sum((sc.net_score if sc.net_score is not None else sc.gross_score)
                  for sc in scores)
        is_t = r.tournament_id is not None
        sett = None
        if not is_t:
            try:
                sett = settlement.round_settlement(r, min_games=1)
            except Exception:
                sett = None
        scored = len(scores) >= 9 and bool(holes)
        # A short round with no money behind it says nothing at all.
        if not scored and not (sett and r.bet_unit):
            continue
        others = [x.player for x in fs.memberships.all()
                  if x.player_id != me.id and not x.player.is_phantom]
        rows.append({
            'round': r, 'me': me, 'holes': holes, 'gross': gross, 'par': par,
            'net_to_par': net - par, 'full': len(holes) >= 17, 'scored': scored,
            'sett': sett, 'others': others, 'staked': bool(r.bet_unit),
            'games': list(r.active_games or []),
            'primary': r.primary_game, 'tournament': is_t,
        })
    return rows


def tournament_money(user, player, rows):
    """Net money per FINISHED tournament this golfer is in. Tournament money is
    settled across the event, so it is read once per event, and only when every
    round is closed — until then it is provisional and would mislead."""
    from services.tournament_settlement import tournament_settlement
    seen, out = set(), []
    for r in rows:
        t = r['round'].tournament
        if t is None or t.id in seen:
            continue
        seen.add(t.id)
        try:
            ts = tournament_settlement(t)
        except Exception:
            continue
        if ts.get('provisional'):
            continue
        mine = next((g for g in ts['golfers'] if g['player_id'] == r['me'].id), None)
        if mine is None or not (mine['staked'] or mine['won']):
            continue
        out.append({'name': t.name, 'date': str(r['round'].date),
                    'net': mine['net'], 'course': r['round'].course.name})
    return out


def _fmt(n):
    return 'E' if n == 0 else f'{n:+.1f}'.replace('+0.0', 'E')


def player_stats(user, player, *, window='20', course_id=None, game=None,
                 include='casual'):
    from services.settlement import _LABELS

    include = include if include in INCLUDES else 'casual'
    allrows = _round_rows(user, player, include)
    courses = {}
    for r in allrows:
        courses.setdefault(_course_key(r['round'].course), (r['round'].course_id, r['round'].course.name))
    want_key = None
    if course_id:
        want_key = next((k for k, (cid, _n) in courses.items() if cid == course_id), None)
    played = sorted({g for r in allrows for g in r['games']})

    rows = allrows
    if want_key:
        rows = [r for r in rows if _course_key(r['round'].course) == want_key]
    if game:
        rows = [r for r in rows if game in r['games']]
    if window == 'year':
        import datetime
        y = datetime.date.today().year
        rows = [r for r in rows if r['round'].date.year == y]
    elif window == '20':
        rows = rows[:20]

    out = {'count': len(rows), 'filters': {
        'courses': [{'id': cid, 'name': n} for cid, n in sorted(courses.values(), key=lambda x: x[1])],
        'games': [{'id': g, 'name': _LABELS.get(g, g)} for g in played],
    }}
    if not rows:
        return out
    out['include'] = include
    srows = [r for r in rows if r['scored']]

    if srows:
        holes = [h for r in srows for h in r['holes']]
        mix = Counter()
        for h in holes:
            d = h['gross'] - h['par']
            mix['eagle' if d <= -2 else 'birdie' if d == -1 else 'par' if d == 0
                else 'bogey' if d == 1 else 'double'] += 1
        total = len(holes)
        full = [r for r in srows if r['full']]
        by_par = {}
        for p in (3, 4, 5):
            hs = [h['gross'] - h['par'] for h in holes if h['par'] == p]
            by_par[str(p)] = round(sum(hs) / len(hs), 1) if hs else None
        best = min(full, key=lambda r: r['gross']) if full else None
        out['scoring'] = {
            'avg_gross': round(sum(r['gross'] for r in full) / len(full), 1) if full else None,
            'best_gross': best['gross'] if best else None,
            'avg_net_to_par': round(sum(r['net_to_par'] for r in srows) / len(srows), 1),
            'birdies': mix['birdie'] + mix['eagle'],
            'birdies_per_round': round((mix['birdie'] + mix['eagle']) / len(srows), 1),
            'mix': {k: round(100 * mix[k] / total, 1)
                    for k in ('eagle', 'birdie', 'par', 'bogey', 'double')},
            'par_avg': by_par,
        }


    # Money by game (rounds with a stake only).
    money = defaultdict(lambda: {'rounds': 0, 'won': 0, 'net': 0.0})
    for r in rows:
        if not r['staked'] or not r['sett']:
            continue
        for g in r['sett']['per_game']:
            v = (g['nets'] or {}).get(r['me'].id)
            if v is None:
                continue
            e = money[g['game']]
            e['rounds'] += 1
            e['net'] += v
            e['won'] += 1 if v > 0 else 0
    games = [{'game': g, 'label': _LABELS.get(g, g), 'rounds': e['rounds'],
              'won': e['won'], 'net': round(e['net'], 2)}
             for g, e in money.items()]
    games.sort(key=lambda e: -abs(e['net']))
    out['money'] = {'total': round(sum(e['net'] for e in games), 2), 'games': games}

    # The Money card: the same stake-only rounds, read four ways.
    money_rows = []   # (row, my_net) oldest -> newest
    for r in reversed(rows):
        if not r['staked'] or not r['sett']:
            continue
        mine = next((p['net'] for p in r['sett']['players']
                     if p['player_id'] == r['me'].id), None)
        if mine is None:
            continue
        money_rows.append((r, mine))
    run, series = 0.0, []
    for _r, m in money_rows:
        run += m
        series.append(round(run, 2))
    by_partner, by_opponent, by_course = {}, {}, {}
    for r, m in money_rows:
        by_course.setdefault(r['round'].course.name, [0.0, 0])
        by_course[r['round'].course.name][0] += m
        by_course[r['round'].course.name][1] += 1
        for o in r['others']:
            e = by_partner.setdefault(o.name, [0.0, 0])
            e[0] += m
            e[1] += 1
        names = {o.id: o.name for o in r['others']}
        for t in r['sett']['transfers']:
            if t['from'] == r['me'].id:
                other, amt = names.get(t['to'], t['to_name']), -t['amount']
            elif t['to'] == r['me'].id:
                other, amt = names.get(t['from'], t['from_name']), t['amount']
            else:
                continue
            e = by_opponent.setdefault(other, [0.0, 0])
            e[0] += amt
            e[1] += 1

    def _items(d):
        out_ = [{'name': k, 'net': round(v[0], 2), 'rounds': v[1]}
                for k, v in d.items()]
        out_.sort(key=lambda e: -abs(e['net']))
        return out_

    out['money'].update({
        'series': series,
        'record': {'won': sum(1 for _r, m in money_rows if m > 0),
                   'lost': sum(1 for _r, m in money_rows if m < 0)},
        'views': {
            'game': [{'name': g['label'], 'net': g['net'], 'rounds': g['rounds']}
                     for g in games],
            'partner': _items(by_partner),
            'opponent': _items(by_opponent),
            'course': _items(by_course),
        },
    })

    # Tournament money is settled per event, so it is read once per event and
    # reported beside the round money rather than inside it.
    tm = tournament_money(user, player, rows) if include != 'casual' else []
    if tm:
        total_t = round(sum(t['net'] for t in tm), 2)
        out['money']['tournaments'] = tm
        out['money']['total'] = round(out['money']['total'] + total_t, 2)
        out['money']['views']['game'].append(
            {'name': 'Tournaments', 'net': total_t, 'rounds': len(tm)})
        by_c = {}
        for t in tm:
            e = by_c.setdefault(t['course'], [0.0, 0])
            e[0] += t['net']
            e[1] += 1
        cv = {i['name']: i for i in out['money']['views']['course']}
        for name, (net, n) in by_c.items():
            if name in cv:
                cv[name]['net'] = round(cv[name]['net'] + net, 2)
                cv[name]['rounds'] += n
            else:
                out['money']['views']['course'].append(
                    {'name': name, 'net': round(net, 2), 'rounds': n})
        out['money']['views']['course'].sort(key=lambda e: -abs(e['net']))
        out['money']['record']['won'] += sum(1 for t in tm if t['net'] > 0)
        out['money']['record']['lost'] += sum(1 for t in tm if t['net'] < 0)

    # Who you play — rounds together, how you do on net, money between you.
    # A friend is one Player row per account, so he is keyed by his phone.
    pals = {}
    for r in rows:
        me_id = r['me'].id
        for o in r['others']:
            e = pals.setdefault(_person_key(o), {
                'player_id': o.id, 'name': o.name, 'rounds': 0, 'beat': 0,
                'money': 0.0})
            e['rounds'] += 1
            sett = r['sett']
            if sett:
                for t in sett['transfers']:
                    if t['from'] == me_id and t['to'] == o.id:
                        e['money'] -= t['amount']
                    elif t['to'] == me_id and t['from'] == o.id:
                        e['money'] += t['amount']
                nets = {p['player_id']: p['net'] for p in sett['players']}
                if nets.get(me_id, 0) > nets.get(o.id, 0):
                    e['beat'] += 1
    people = sorted(pals.values(), key=lambda e: -e['rounds'])[:5]
    out['people'] = [{'player_id': e['player_id'], 'name': e['name'],
                      'rounds': e['rounds'], 'beat': e['beat'],
                      'money': round(e['money'], 2)}
                     for e in people if e['rounds'] >= 2]

    # Courses and holes.
    by_course = defaultdict(list)
    for r in srows:
        by_course[_course_key(r['round'].course)].append(r)
    cs = []
    for key, rs in by_course.items():
        per_hole = defaultdict(list)
        for r in rs:
            for h in r['holes']:
                per_hole[h['n']].append(h['gross'] - h['par'])
        avgs = {n: sum(v) / len(v) for n, v in per_hole.items() if len(v) >= 2}
        fulls = [r for r in rs if r['full']]
        cid, cname = courses.get(key, (rs[0]['round'].course_id, ''))
        cs.append({
            'course_id': cid, 'name': cname, 'rounds': len(rs),
            'avg_gross': round(sum(r['gross'] for r in fulls) / len(fulls), 1) if fulls else None,
            'best_hole': (lambda n: {'hole': n, 'avg': round(avgs[n], 1)})(min(avgs, key=avgs.get)) if avgs else None,
            'worst_hole': (lambda n: {'hole': n, 'avg': round(avgs[n], 1)})(max(avgs, key=avgs.get)) if avgs else None,
        })
    cs.sort(key=lambda c: -c['rounds'])
    out['courses'] = cs
    return out


def profile_summary(user, player):
    pairs = my_round_pairs(user, player, 'all')
    first = min((r.date for r, _me in pairs), default=None)
    return {'rounds': len(pairs), 'since': first.year if first else None}
