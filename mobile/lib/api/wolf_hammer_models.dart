/// api/wolf_hammer_models.dart
/// ---------------------------
/// What `GET /foursomes/{id}/wolf-hammer/hole/{n}/` and `…/wolf-hammer/`
/// return. The server counts every dot, applies every multiplier and settles
/// the money; these only read what it says. **Nothing here works out a dot or
/// a dollar** — a second copy of the rules is how the tray and the board would
/// disagree.
library;

int _i(Object? v, [int d = 0]) => (v as num?)?.toInt() ?? d;
double _d(Object? v, [double d = 0]) => (v as num?)?.toDouble() ?? d;
String _s(Object? v, [String d = '']) => (v as String?) ?? d;

Map<String, dynamic> _m(Object? v) =>
    (v as Map?)?.cast<String, dynamic>() ?? const {};

List<Map<String, dynamic>> _l(Object? v) =>
    [for (final e in (v as List?) ?? const []) _m(e)];

class WhPlayer {
  final int playerId;
  final String first;
  final String short;
  final int? side;
  final int? par;
  final int strokes;
  final int? gross;
  final int? net;
  final bool parOrBetter;
  final bool isWolf;
  const WhPlayer({
    required this.playerId,
    required this.first,
    required this.short,
    required this.side,
    required this.par,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.parOrBetter,
    required this.isWolf,
  });

  factory WhPlayer.fromJson(Map<String, dynamic> j) => WhPlayer(
        playerId: _i(j['player_id']),
        first: _s(j['first']),
        short: _s(j['short']),
        side: (j['side'] as num?)?.toInt(),
        par: (j['par'] as num?)?.toInt(),
        strokes: _i(j['strokes']),
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        parOrBetter: j['par_or_better'] as bool? ?? false,
        isWolf: j['is_wolf'] as bool? ?? false,
      );
}

class WhButton {
  final String answer;
  final String label;
  final int dots;
  const WhButton(
      {required this.answer, required this.label, required this.dots});

  factory WhButton.fromJson(Map<String, dynamic> j) => WhButton(
        answer: _s(j['answer']),
        label: _s(j['label']),
        dots: _i(j['dots']),
      );
}

class WhLogLine {
  final int n;
  final String text;
  final int dots;
  const WhLogLine({required this.n, required this.text, required this.dots});

  factory WhLogLine.fromJson(Map<String, dynamic> j) => WhLogLine(
        n: _i(j['n']),
        text: _s(j['text']),
        dots: _i(j['dots']),
      );
}

class WhHammer {
  final int riding;
  final int? holder;
  final String holderLabel;
  final bool over;
  final int? winner;
  final String winnerLabel;
  final int? nextBy;
  final bool needsFirst;
  final String question;
  final List<WhButton> buttons;
  final List<WhLogLine> log;
  final bool cancelled;
  final List<({int side, String label})> firstOptions;
  const WhHammer({
    required this.riding,
    required this.holder,
    required this.holderLabel,
    required this.over,
    required this.winner,
    required this.winnerLabel,
    required this.nextBy,
    required this.needsFirst,
    required this.question,
    required this.buttons,
    required this.log,
    required this.cancelled,
    required this.firstOptions,
  });

  static const empty = WhHammer(
      riding: 0,
      holder: null,
      holderLabel: '',
      over: false,
      winner: null,
      winnerLabel: '',
      nextBy: null,
      needsFirst: true,
      question: '',
      buttons: [],
      log: [],
      cancelled: false,
      firstOptions: []);

  factory WhHammer.fromJson(Map<String, dynamic> j) => WhHammer(
        riding: _i(j['riding']),
        holder: (j['holder'] as num?)?.toInt(),
        holderLabel: _s(j['holder_label']),
        over: j['over'] as bool? ?? false,
        winner: (j['winner'] as num?)?.toInt(),
        winnerLabel: _s(j['winner_label']),
        nextBy: (j['next_by'] as num?)?.toInt(),
        needsFirst: j['needs_first'] as bool? ?? false,
        question: _s(j['question']),
        buttons: [for (final b in _l(j['buttons'])) WhButton.fromJson(b)],
        log: [for (final b in _l(j['log'])) WhLogLine.fromJson(b)],
        cancelled: j['cancelled'] as bool? ?? false,
        firstOptions: [
          for (final o in _l(j['first_options']))
            (side: _i(o['side']), label: _s(o['label']))
        ],
      );
}

class WhCall {
  final String value;
  final int? partnerId;
  final int mult;
  final int lateMult;
  final int totalMult;
  final String text;
  final Map<String, double> prices;
  final bool isSet;
  const WhCall({
    required this.value,
    required this.partnerId,
    required this.mult,
    required this.lateMult,
    required this.totalMult,
    required this.text,
    required this.prices,
    required this.isSet,
  });

  factory WhCall.fromJson(Map<String, dynamic> j) => WhCall(
        value: _s(j['value']),
        partnerId: (j['partner_id'] as num?)?.toInt(),
        mult: _i(j['mult'], 1),
        lateMult: _i(j['late_mult'], 1),
        totalMult: _i(j['total_mult'], 1),
        text: _s(j['text']),
        prices: {
          for (final e in _m(j['prices']).entries) e.key: _d(e.value)
        },
        isSet: j['is_set'] as bool? ?? false,
      );
}

class WhLate {
  final int? wolfId;
  final String wolfFirst;
  final double down;
  final String line;
  final int lateMult;
  final List<({int mult, double value})> options;
  const WhLate({
    required this.wolfId,
    required this.wolfFirst,
    required this.down,
    required this.line,
    required this.lateMult,
    required this.options,
  });

  factory WhLate.fromJson(Map<String, dynamic> j) => WhLate(
        wolfId: (j['wolf_id'] as num?)?.toInt(),
        wolfFirst: _s(j['wolf_first']),
        down: _d(j['down']),
        line: _s(j['line']),
        lateMult: _i(j['late_mult'], 1),
        options: [
          for (final o in _l(j['options']))
            (mult: _i(o['mult'], 1), value: _d(o['value']))
        ],
      );
}

class WhJunkItem {
  final String slug;
  final String label;
  final String kind; // 'p' par or better · 'n' gives the other side a dot
  final String rule;
  final bool ticked;
  final bool blocked;
  const WhJunkItem({
    required this.slug,
    required this.label,
    required this.kind,
    required this.rule,
    required this.ticked,
    required this.blocked,
  });

  bool get costsADot => kind == 'n';

  factory WhJunkItem.fromJson(Map<String, dynamic> j) => WhJunkItem(
        slug: _s(j['slug']),
        label: _s(j['label']),
        kind: _s(j['kind']),
        rule: _s(j['rule']),
        ticked: j['ticked'] as bool? ?? false,
        blocked: j['blocked'] as bool? ?? false,
      );
}

class WhChecklist {
  final int playerId;
  final List<String> ticked;
  final List<WhJunkItem> items;
  const WhChecklist(
      {required this.playerId, required this.ticked, required this.items});

  factory WhChecklist.fromJson(Map<String, dynamic> j) => WhChecklist(
        playerId: _i(j['player_id']),
        ticked: [for (final k in (j['ticked'] as List?) ?? const []) '$k'],
        items: [for (final x in _l(j['items'])) WhJunkItem.fromJson(x)],
      );
}

class WhCounted {
  final String kind;
  final String label;
  final int dots;
  final int? who;
  final int side;
  final String sideLabel;
  const WhCounted({
    required this.kind,
    required this.label,
    required this.dots,
    required this.who,
    required this.side,
    required this.sideLabel,
  });

  factory WhCounted.fromJson(Map<String, dynamic> j) => WhCounted(
        kind: _s(j['kind']),
        label: _s(j['label']),
        dots: _i(j['dots']),
        who: (j['who'] as num?)?.toInt(),
        side: _i(j['side']),
        sideLabel: _s(j['label_side']),
      );
}

class WhMoneyRow {
  final int playerId;
  final String first;
  final double amount;
  final double running;
  const WhMoneyRow({
    required this.playerId,
    required this.first,
    required this.amount,
    required this.running,
  });

  factory WhMoneyRow.fromJson(Map<String, dynamic> j) => WhMoneyRow(
        playerId: _i(j['player_id']),
        first: _s(j['first']),
        amount: _d(j['amount']),
        running: _d(j['running']),
      );
}

class WhSide {
  final String label;
  final List<int> ids;
  const WhSide({required this.label, required this.ids});

  factory WhSide.fromJson(Map<String, dynamic> j) => WhSide(
        label: _s(j['label']),
        ids: [for (final n in (j['ids'] as List?) ?? const []) _i(n)],
      );
}

class WolfHammerCard {
  final int hole;
  final int? par;
  final String handicapMode;
  final int netPercent;
  final double dotValue;
  final double effectiveDot;
  final int? wolfId;
  final String wolfFirst;
  final String wolfShort;
  final List<({int playerId, String first})> teeOrder;
  final WhCall call;
  final WhLate? late;
  final Map<int, WhSide> sides;
  final List<WhPlayer> players;
  final WhHammer hammer;
  final List<WhChecklist> checklist;
  final List<WhCounted> counted;
  final int dots1;
  final int dots2;
  final int signed;
  final String resultText;
  final List<WhMoneyRow> money;

  /// The tab through this hole, best first (before it, until it settles).
  final List<({int playerId, String first, double running})> tab;
  final bool scored;
  final bool settled;
  final bool needsCall;
  final List<({String slug, String label, String kind, String rule})>
      catalogue;

  const WolfHammerCard({
    required this.hole,
    required this.par,
    required this.handicapMode,
    required this.netPercent,
    required this.dotValue,
    required this.effectiveDot,
    required this.wolfId,
    required this.wolfFirst,
    required this.wolfShort,
    required this.teeOrder,
    required this.call,
    required this.late,
    required this.sides,
    required this.players,
    required this.hammer,
    required this.checklist,
    required this.counted,
    required this.dots1,
    required this.dots2,
    required this.signed,
    required this.resultText,
    required this.money,
    required this.tab,
    required this.scored,
    required this.settled,
    required this.needsCall,
    required this.catalogue,
  });

  WhPlayer? player(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }

  WhChecklist? checklistFor(int id) {
    for (final c in checklist) {
      if (c.playerId == id) return c;
    }
    return null;
  }

  /// The side a golfer is on for the hole's call, or null until it is made.
  int? sideOf(int id) => player(id)?.side;

  String sideLabel(int side) => sides[side]?.label ?? '';

  factory WolfHammerCard.fromJson(Map<String, dynamic> j) {
    final dots = _m(j['dots']);
    final w = _m(j['wolf']);
    final result = _m(j['result']);
    final sidesRaw = _m(j['sides']);
    return WolfHammerCard(
      hole: _i(j['hole']),
      par: (j['par'] as num?)?.toInt(),
      handicapMode: _s(j['handicap_mode'], 'strokes_off'),
      netPercent: _i(j['net_percent'], 100),
      dotValue: _d(j['dot_value']),
      effectiveDot: _d(j['effective_dot']),
      wolfId: (w['id'] as num?)?.toInt(),
      wolfFirst: _s(w['first']),
      wolfShort: _s(w['short']),
      teeOrder: [
        for (final t in _l(j['tee_order']))
          (playerId: _i(t['player_id']), first: _s(t['first']))
      ],
      call: WhCall.fromJson(_m(j['call'])),
      late: j['late'] is Map ? WhLate.fromJson(_m(j['late'])) : null,
      sides: {
        for (final e in sidesRaw.entries)
          int.parse(e.key): WhSide.fromJson(_m(e.value))
      },
      players: [for (final p in _l(j['players'])) WhPlayer.fromJson(p)],
      hammer: j['hammer'] is Map
          ? WhHammer.fromJson(_m(j['hammer']))
          : WhHammer.empty,
      checklist: [for (final c in _l(j['checklist'])) WhChecklist.fromJson(c)],
      counted: [for (final c in _l(j['counted'])) WhCounted.fromJson(c)],
      dots1: _i(dots['1']),
      dots2: _i(dots['2']),
      signed: _i(j['signed']),
      resultText: _s(result['text']),
      money: [for (final r in _l(result['money'])) WhMoneyRow.fromJson(r)],
      tab: [
        for (final t in _l(j['tab']))
          (
            playerId: _i(t['player_id']),
            first: _s(t['first']),
            running: _d(t['running'])
          )
      ],
      scored: j['scored'] as bool? ?? false,
      settled: j['settled'] as bool? ?? false,
      needsCall: j['needs_call'] as bool? ?? false,
      catalogue: [
        for (final c in _l(j['catalogue']))
          (
            slug: _s(c['slug']),
            label: _s(c['label']),
            kind: _s(c['kind']),
            rule: _s(c['rule'])
          )
      ],
    );
  }
}

/// The leaderboard block: the tab (money), Dots by hole, and the hole sheet.
class WhBoardPlayer {
  final int playerId;
  final String name;
  final String first;
  final String short;
  final double dots;
  final double net;
  const WhBoardPlayer({
    required this.playerId,
    required this.name,
    required this.first,
    required this.short,
    required this.dots,
    required this.net,
  });

  factory WhBoardPlayer.fromJson(Map<String, dynamic> j) => WhBoardPlayer(
        playerId: _i(j['player_id']),
        name: _s(j['name']),
        first: _s(j['first']),
        short: _s(j['short']),
        dots: _d(j['dots']),
        net: _d(j['net']),
      );
}

class WhBoardHole {
  final int hole;
  final bool settled;
  final bool late;
  final int? wolfId;
  final String wolfShort;
  final String call;
  final int mult;
  final bool hammer;
  final Map<int, double> cells;
  final Map<int, double> money;
  const WhBoardHole({
    required this.hole,
    required this.settled,
    required this.late,
    required this.wolfId,
    required this.wolfShort,
    required this.call,
    required this.mult,
    required this.hammer,
    required this.cells,
    required this.money,
  });

  factory WhBoardHole.fromJson(Map<String, dynamic> j) => WhBoardHole(
        hole: _i(j['hole']),
        settled: j['settled'] as bool? ?? false,
        late: j['late'] as bool? ?? false,
        wolfId: (j['wolf_id'] as num?)?.toInt(),
        wolfShort: _s(j['wolf_short']),
        call: _s(j['call']),
        mult: _i(j['mult'], 1),
        hammer: j['hammer'] as bool? ?? false,
        cells: {
          for (final e in _m(j['cells']).entries) int.parse(e.key): _d(e.value)
        },
        money: {
          for (final e in _m(j['money']).entries) int.parse(e.key): _d(e.value)
        },
      );
}

class WolfHammerSummary {
  final String status;
  final String handicapMode;
  final int netPercent;
  final double dotValue;
  final List<String> junk;
  final int thru;
  final List<WhBoardPlayer> players;
  final List<WhBoardHole> holes;
  final List<String> settings;
  const WolfHammerSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.dotValue,
    required this.junk,
    required this.thru,
    required this.players,
    required this.holes,
    required this.settings,
  });

  factory WolfHammerSummary.fromJson(Map<String, dynamic> j) =>
      WolfHammerSummary(
        status: _s(j['status']),
        handicapMode: _s(j['handicap_mode'], 'strokes_off'),
        netPercent: _i(j['net_percent'], 100),
        dotValue: _d(j['dot_value'], 1),
        junk: [for (final k in (j['junk'] as List?) ?? const []) '$k'],
        thru: _i(j['thru']),
        players: [for (final p in _l(j['players'])) WhBoardPlayer.fromJson(p)],
        holes: [for (final h in _l(j['holes'])) WhBoardHole.fromJson(h)],
        settings: [for (final s in (j['settings'] as List?) ?? const []) '$s'],
      );
}
