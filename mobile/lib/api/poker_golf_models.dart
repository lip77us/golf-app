/// api/poker_golf_models.dart
/// --------------------------
/// What `GET /foursomes/{id}/poker-golf/` returns. The server deals, ranks and
/// settles; these only read what it says. **Nothing here ranks a hand or works
/// out a pot** — a second copy of the rules is how the tray and the board
/// would disagree.
library;

class PokerCard {
  final int rank;        // 2..14
  final String suit;     // s h d c
  final String label;    // `A♠`, `10♥`
  /// True when the card is part of the golfer's best five (the rest dim).
  final bool best;
  const PokerCard(
      {required this.rank,
      required this.suit,
      required this.label,
      this.best = true});

  bool get isRed => suit == 'h' || suit == 'd';
  String get face => label.substring(0, label.length - 1);
  String get symbol => label.substring(label.length - 1);

  factory PokerCard.fromJson(Map<String, dynamic> j) => PokerCard(
        rank: (j['rank'] as num).toInt(),
        suit: j['suit'] as String,
        label: j['label'] as String,
        best: j['best'] as bool? ?? true,
      );
}

class PokerBest {
  final String name;
  final int category;
  final List<PokerCard> five;
  const PokerBest(
      {required this.name, required this.category, required this.five});

  factory PokerBest.fromJson(Map<String, dynamic> j) => PokerBest(
        name: j['name'] as String? ?? '',
        category: (j['category'] as num?)?.toInt() ?? 0,
        five: [
          for (final c in (j['five'] as List? ?? []))
            PokerCard.fromJson(c as Map<String, dynamic>)
        ],
      );
}

class PokerPlayer {
  final int playerId;
  final String name;
  final String shortName;
  final List<PokerCard> cards;
  final int nCards;
  final PokerBest? best;
  final int penalties;
  final double penaltyAmount;
  final double net;
  final bool winner;
  const PokerPlayer({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.cards,
    required this.nCards,
    required this.best,
    required this.penalties,
    required this.penaltyAmount,
    required this.net,
    required this.winner,
  });

  factory PokerPlayer.fromJson(Map<String, dynamic> j) => PokerPlayer(
        playerId: (j['player_id'] as num).toInt(),
        name: j['name'] as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        cards: [
          for (final c in (j['cards'] as List? ?? []))
            PokerCard.fromJson(c as Map<String, dynamic>)
        ],
        nCards: (j['n_cards'] as num?)?.toInt() ?? 0,
        best: j['best'] == null
            ? null
            : PokerBest.fromJson(j['best'] as Map<String, dynamic>),
        penalties: (j['penalties'] as num?)?.toInt() ?? 0,
        penaltyAmount: (j['penalty_amount'] as num?)?.toDouble() ?? 0,
        net: (j['net'] as num?)?.toDouble() ?? 0,
        winner: j['winner'] as bool? ?? false,
      );
}

class PokerEvent {
  final int playerId;
  final String shortName;
  final String event;   // birdie eagle greenie sandy oneputt threeputt pocket
  final String label;
  final bool penalty;
  final List<PokerCard> cards;
  const PokerEvent({
    required this.playerId,
    required this.shortName,
    required this.event,
    required this.label,
    required this.penalty,
    required this.cards,
  });

  factory PokerEvent.fromJson(Map<String, dynamic> j) => PokerEvent(
        playerId: (j['player_id'] as num).toInt(),
        shortName: j['short_name'] as String? ?? '',
        event: j['event'] as String,
        label: j['label'] as String? ?? '',
        penalty: j['penalty'] as bool? ?? false,
        cards: [
          for (final c in (j['cards'] as List? ?? []))
            PokerCard.fromJson(c as Map<String, dynamic>)
        ],
      );
}

class PokerHole {
  final int hole;
  final List<PokerEvent> events;
  const PokerHole({required this.hole, required this.events});

  factory PokerHole.fromJson(Map<String, dynamic> j) => PokerHole(
        hole: (j['hole'] as num).toInt(),
        events: [
          for (final e in (j['events'] as List? ?? []))
            PokerEvent.fromJson(e as Map<String, dynamic>)
        ],
      );
}

class PokerCatalogEntry {
  final String slug;
  final String label;
  final int cards;
  final bool penalty;
  final String entry;   // tick | pick | score
  const PokerCatalogEntry(
      {required this.slug,
      required this.label,
      required this.cards,
      required this.penalty,
      required this.entry});

  factory PokerCatalogEntry.fromJson(Map<String, dynamic> j) =>
      PokerCatalogEntry(
        slug: j['slug'] as String,
        label: j['label'] as String? ?? '',
        cards: (j['cards'] as num?)?.toInt() ?? 0,
        penalty: j['penalty'] as bool? ?? false,
        entry: j['entry'] as String? ?? 'score',
      );
}

class PokerGreenieHole {
  final int hole;
  final int? winnerId;
  final String? winnerShort;
  final bool decided;
  final bool missed;
  final bool pendingScore;
  const PokerGreenieHole(
      {required this.hole,
      this.winnerId,
      this.winnerShort,
      this.decided = false,
      this.missed = false,
      this.pendingScore = false});

  factory PokerGreenieHole.fromJson(Map<String, dynamic> j) =>
      PokerGreenieHole(
        hole: (j['hole'] as num).toInt(),
        winnerId: (j['winner_id'] as num?)?.toInt(),
        winnerShort: j['winner_short'] as String?,
        decided: j['decided'] as bool? ?? false,
        missed: j['missed'] as bool? ?? false,
        pendingScore: j['pending_score'] as bool? ?? false,
      );
}

class PokerGolfSummary {
  final bool configured;
  final String status;
  final double ante;
  final double penalty;
  final List<String> types;
  final List<PokerCatalogEntry> catalogue;
  final String birdieBasis;
  final int netPercent;
  final int dealt;
  final int left;
  final bool settled;
  final bool deckEmpty;
  final int? settledOn;
  final double antes;
  final int anteCount;
  final double penalties;
  final int penaltyCount;
  final double pot;
  final List<int> winners;
  final bool refunded;
  final List<PokerPlayer> players;
  final List<PokerHole> holes;
  final List<({int hole, String shortName, String label})> lost;
  final ({int hole, String shortName, PokerCard card})? lastCard;
  final List<({int playerId, int hole, String kind})> ticks;
  final List<PokerGreenieHole> greenie;

  /// A sandy only deals when the score makes par or better (gross, or net on
  /// the game's basis). `sandyOk` is the server's answer per scored hole.
  final List<({int playerId, int hole, bool ok})> sandyOk;

  /// Ticks that cannot be true (a one-putt beside a greenie and a 3; a 3-putt
  /// on a par 3 with a par or a greenie), with the server's reason.
  final List<({int playerId, int hole, String kind, String reason})>
      tickBlocked;

  const PokerGolfSummary({
    required this.configured,
    required this.status,
    required this.ante,
    required this.penalty,
    required this.types,
    required this.catalogue,
    required this.birdieBasis,
    required this.netPercent,
    required this.dealt,
    required this.left,
    required this.settled,
    required this.deckEmpty,
    required this.settledOn,
    required this.antes,
    required this.anteCount,
    required this.penalties,
    required this.penaltyCount,
    required this.pot,
    required this.winners,
    required this.refunded,
    required this.players,
    required this.holes,
    required this.lost,
    required this.lastCard,
    required this.ticks,
    required this.greenie,
    this.sandyOk = const [],
    this.tickBlocked = const [],
  });

  /// Why [kind] cannot be ticked for him on [hole], or null if it can.
  String? blockedReason(int playerId, int hole, String kind) {
    for (final x in tickBlocked) {
      if (x.playerId == playerId && x.hole == hole && x.kind == kind) {
        return x.reason;
      }
    }
    return null;
  }

  /// Did he make par or better on the hole? Null while his score is not in.
  bool? madeParOn(int playerId, int hole) {
    for (final x in sandyOk) {
      if (x.playerId == playerId && x.hole == hole) return x.ok;
    }
    return null;
  }

  bool plays(String slug) => types.contains(slug);

  PokerPlayer? player(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }

  /// What the group dealt on one hole, empty before anything happened.
  PokerHole? holeLog(int hole) {
    for (final h in holes) {
      if (h.hole == hole) return h;
    }
    return null;
  }

  /// The hand-ticked kinds a golfer has on a hole — what the sheet opens on.
  Set<String> ticksFor(int playerId, int hole) => {
        for (final t in ticks)
          if (t.playerId == playerId && t.hole == hole) t.kind
      };

  /// Cards and penalties a golfer has on a hole, for the row's badges.
  ({int cards, List<String> penaltyLabels}) badgesFor(int playerId, int hole) {
    var cards = 0;
    final pens = <String>[];
    final h = holeLog(hole);
    if (h != null) {
      for (final e in h.events) {
        if (e.playerId != playerId) continue;
        if (e.penalty) {
          pens.add(e.label);
        } else {
          cards += e.cards.length;
        }
      }
    }
    return (cards: cards, penaltyLabels: pens);
  }

  PokerGreenieHole? greenieFor(int hole) {
    for (final g in greenie) {
      if (g.hole == hole) return g;
    }
    return null;
  }

  factory PokerGolfSummary.fromJson(Map<String, dynamic> j) {
    final pot = (j['pot'] as Map?)?.cast<String, dynamic>() ?? const {};
    final deck = (j['deck'] as Map?)?.cast<String, dynamic>() ?? const {};
    final lc = j['last_card'] as Map<String, dynamic>?;
    return PokerGolfSummary(
      configured: j['configured'] as bool? ?? false,
      status: j['status'] as String? ?? 'pending',
      ante: (j['ante'] as num?)?.toDouble() ?? 10,
      penalty: (j['penalty'] as num?)?.toDouble() ?? 2,
      types: [for (final t in (j['types'] as List? ?? [])) t as String],
      catalogue: [
        for (final c in (j['catalogue'] as List? ?? []))
          PokerCatalogEntry.fromJson(c as Map<String, dynamic>)
      ],
      birdieBasis: j['birdie_basis'] as String? ?? 'gross',
      netPercent: (j['net_percent'] as num?)?.toInt() ?? 100,
      dealt: (deck['dealt'] as num?)?.toInt() ?? 0,
      left: (deck['left'] as num?)?.toInt() ?? 52,
      settled: j['settled'] as bool? ?? false,
      deckEmpty: j['deck_empty'] as bool? ?? false,
      settledOn: (j['settled_on'] as num?)?.toInt(),
      antes: (pot['antes'] as num?)?.toDouble() ?? 0,
      anteCount: (pot['ante_count'] as num?)?.toInt() ?? 0,
      penalties: (pot['penalties'] as num?)?.toDouble() ?? 0,
      penaltyCount: (pot['penalty_count'] as num?)?.toInt() ?? 0,
      pot: (pot['total'] as num?)?.toDouble() ?? 0,
      winners: [for (final w in (j['winners'] as List? ?? [])) (w as num).toInt()],
      refunded: j['refunded'] as bool? ?? false,
      players: [
        for (final p in (j['players'] as List? ?? []))
          PokerPlayer.fromJson(p as Map<String, dynamic>)
      ],
      holes: [
        for (final h in (j['holes'] as List? ?? []))
          PokerHole.fromJson(h as Map<String, dynamic>)
      ],
      lost: [
        for (final x in (j['lost'] as List? ?? []))
          (
            hole: ((x as Map)['hole'] as num).toInt(),
            shortName: x['short_name'] as String? ?? '',
            label: x['label'] as String? ?? '',
          )
      ],
      lastCard: lc == null
          ? null
          : (
              hole: (lc['hole'] as num).toInt(),
              shortName: lc['short_name'] as String? ?? '',
              card: PokerCard.fromJson(lc['card'] as Map<String, dynamic>),
            ),
      ticks: [
        for (final t in (j['ticks'] as List? ?? []))
          (
            playerId: ((t as Map)['player_id'] as num).toInt(),
            hole: (t['hole'] as num).toInt(),
            kind: t['kind'] as String,
          )
      ],
      greenie: [
        for (final g in ((j['greenie'] as Map?)?['holes'] as List? ?? []))
          PokerGreenieHole.fromJson(g as Map<String, dynamic>)
      ],
      tickBlocked: [
        for (final x in (j['tick_blocked'] as List? ?? []))
          (
            playerId: ((x as Map)['player_id'] as num).toInt(),
            hole: (x['hole'] as num).toInt(),
            kind: x['kind'] as String? ?? '',
            reason: x['reason'] as String? ?? '',
          )
      ],
      sandyOk: [
        for (final x in (j['sandy_ok'] as List? ?? []))
          (
            playerId: ((x as Map)['player_id'] as num).toInt(),
            hole: (x['hole'] as num).toInt(),
            ok: x['ok'] as bool? ?? false,
          )
      ],
    );
  }
}
