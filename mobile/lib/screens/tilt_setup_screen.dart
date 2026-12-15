/// screens/tilt_setup_screen.dart
/// Casual Tilt setup (`~/Downloads/handoff-for-code 26/tilt`): the FIXED points
/// table, the Tilt rule in one note, Net/Gross + allowance, then the standard
/// pot block — entry per golfer, paid places, balance, Auto-suggest, and Not
/// paid (golfers who play and rank but take no prize).
///
/// Nothing here edits the table: Tilt's points are fixed, which is what makes
/// two groups' Tilt scores comparable.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/error_view.dart';
import '../widgets/handicap_mode_selector.dart';
import '../widgets/payout_config_field.dart';

/// The fixed table, best to worst — the same one the server scores on.
const kTiltTable = <(String, int)>[
  ('Albatross', 16),
  ('Eagle', 8),
  ('Birdie', 4),
  ('Par', 2),
  ('Bogey', 0),
  ('Double+', -4),
];

/// The table and the rule in a card — shared with the tournament Scoring step.
class TiltRuleCard extends StatelessWidget {
  /// A tournament adds: every round starts at ×1.
  final bool tournament;
  const TiltRuleCard({super.key, this.tournament = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget cell(String label, int pts) => Expanded(
          child: Column(children: [
            Text(pts < 0 ? '−${-pts}' : '$pts',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: pts < 0 ? const Color(0xFFB4562A) : Halved.deepPine)),
            const SizedBox(height: 2),
            Text(label,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall),
          ]),
        );
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: theme.colorScheme.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Tilt points',
              style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary)),
          const SizedBox(height: 10),
          Row(children: [for (final (l, p) in kTiltTable) cell(l, p)]),
          const Divider(height: 24),
          Text('A net birdie puts you on Tilt.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
              'The next hole counts ×2, and ×3 after another birdie — an eagle '
              'is two steps. Anything but a birdie takes you off Tilt, back to '
              '×1. The multiplier applies to everything on the hole, minus '
              'points too: a net double on ×3 costs 12.'
              '${tournament ? ' Every round starts at ×1.' : ''}',
              style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant, height: 1.4)),
        ]),
      ),
    );
  }
}

class TiltSetupScreen extends StatefulWidget {
  final int roundId;

  /// Set when Tilt is a TOURNAMENT's scoring method (edited from its
  /// leaderboard): the same screen against the championship's config, with no
  /// round to return to and no golfer list to exclude from.
  final int? tournamentId;

  /// Opened from round creation or "Edit Configuration": saves and returns to
  /// the hub instead of jumping to scoring.
  final bool returnToHub;

  const TiltSetupScreen({
    super.key,
    this.roundId = 0,
    this.tournamentId,
    this.returnToHub = false,
  });

  @override
  State<TiltSetupScreen> createState() => _TiltSetupScreenState();
}

class _TiltSetupScreenState extends State<TiltSetupScreen> {
  String _mode = 'net';
  int _netPercent = 100;
  final _entryCtrl = TextEditingController(text: '20');
  bool _noStakes = false;
  int _numPlayers = 0;
  int _numPayouts = 1;
  final _payoutCtrls =
      List<TextEditingController>.generate(4, (_) => TextEditingController());
  Set<int> _excluded = {};

  bool _loading = true;
  bool _saving = false;
  bool _editing = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _entryCtrl.addListener(() {
      if ((double.tryParse(_entryCtrl.text.trim()) ?? 0) > 0 && _noStakes) {
        _noStakes = false;
      }
      setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    for (final c in _payoutCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  List<({int id, String name})> get _players {
    final round = context.read<RoundProvider>().round;
    if (round == null) return const [];
    final seen = <int>{};
    final out = <({int id, String name})>[];
    for (final fs in round.foursomes) {
      for (final m in fs.memberships) {
        if (m.player.isPhantom || !seen.add(m.player.id)) continue;
        out.add((id: m.player.id, name: m.player.name));
      }
    }
    return out;
  }

  double get _fee => double.tryParse(_entryCtrl.text.trim()) ?? 0.0;

  /// The pot is the entry from every golfer, which is the server's own figure.
  double get _pool => _fee * _numPlayers;

  bool get _stakeChosen => _noStakes || _fee > 0;

  String _fmt(num n) => n == n.roundToDouble() ? n.toInt().toString() : '$n';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final c0 = context.read<AuthProvider>().client;
      final cfg = widget.tournamentId != null
          ? await c0.getTournamentTiltSetup(widget.tournamentId!)
          : await c0.getTiltConfig(widget.roundId);
      if (!mounted) return;
      setState(() {
        _numPlayers = cfg['num_players'] as int? ?? 0;
        _mode = cfg['handicap_mode'] == 'gross' ? 'gross' : 'net';
        _netPercent = cfg['net_percent'] as int? ?? 100;
        _entryCtrl.text = _fmt(cfg['entry_fee'] as num? ?? 20);
        _excluded = {
          for (final e in (cfg['excluded_player_ids'] as List? ?? const []))
            (e as num).toInt()
        };
        final payouts = (cfg['payouts'] as List? ?? const []);
        _editing = cfg['configured'] == true;
        if (payouts.isEmpty) {
          _numPayouts = 1;
          _payoutCtrls[0].text = _fmt(_pool);
          for (var i = 1; i < 4; i++) {
            _payoutCtrls[i].text = '0';
          }
        } else {
          _numPayouts = payouts.length.clamp(1, 4);
          for (var i = 0; i < 4; i++) {
            _payoutCtrls[i].text = i < payouts.length
                ? _fmt(double.tryParse(
                        payouts[i]['amount']?.toString() ?? '') ??
                    0)
                : '0';
          }
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  void _suggest() {
    final amounts = suggestPayouts(_pool.round(), _numPayouts);
    setState(() {
      for (var i = 0; i < 4; i++) {
        _payoutCtrls[i].text = '${amounts[i]}';
      }
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final rp = context.read<RoundProvider>();
      final client = context.read<AuthProvider>().client;
      // An entry with no prize amounts pays nobody, and the board then shows
      // everyone losing their entry. The prizes default to the pot when the
      // screen opens, but that is read BEFORE the entry is typed, so a fee
      // entered afterwards leaves them at $0. Fill the standard split rather
      // than save a pot nobody can win.
      var amounts = <double>[
        for (var i = 0; i < _numPayouts; i++)
          double.tryParse(_payoutCtrls[i].text.trim()) ?? 0.0
      ];
      if (_fee > 0 && amounts.every((a) => a <= 0)) {
        final s = suggestPayouts(_pool.round(), _numPayouts);
        amounts = [for (var i = 0; i < _numPayouts; i++) s[i].toDouble()];
      }
      final payouts = <Map<String, dynamic>>[
        if (_fee > 0)
          for (var i = 0; i < _numPayouts; i++)
            {'place': i + 1, 'amount': amounts[i]},
      ];
      if (widget.tournamentId != null) {
        await client.postTournamentTiltSetup(
          widget.tournamentId!,
          handicapMode: _mode,
          netPercent: _netPercent,
          entryFee: _fee,
          payouts: payouts,
        );
        if (mounted) Navigator.of(context).pop();
        return;
      }
      await client.postTiltSetup(
        widget.roundId,
        handicapMode: _mode,
        netPercent: _netPercent,
        entryFee: _fee,
        payouts: payouts,
        excludedPlayerIds: _excluded.toList(),
      );
      if (widget.returnToHub) {
        await rp.loadRound(widget.roundId);
        if (!mounted) return;
        Navigator.of(context).pop();
        return;
      }
      if (!mounted) return;
      final fs = rp.round?.foursomes;
      if (fs != null && fs.isNotEmpty) {
        Navigator.of(context)
            .pushReplacementNamed('/score-entry', arguments: fs.first.id);
      } else {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? 'Edit Tilt' : 'Tilt Setup')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_error != null && !_saving)
              ? ErrorView(
                  message: friendlyError(_error!),
                  isNetwork: isNetworkError(_error!),
                  onRetry: _load)
              : Column(children: [
                  Expanded(child: _body()),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: FilledButton(
                          onPressed: (_saving || !_stakeChosen) ? null : _save,
                          child: _saving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : Text(
                                  (_editing || widget.returnToHub)
                                      ? 'Save Configuration'
                                      : 'Start Round',
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ),
                  ),
                ]),
    );
  }

  Widget _card(ThemeData theme, {required Widget child}) => Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: theme.colorScheme.outline),
        ),
        child: Padding(padding: const EdgeInsets.all(14), child: child),
      );

  Widget _body() {
    final theme = Theme.of(context);
    final header = theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.bold, color: theme.colorScheme.primary);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const TiltRuleCard(),
        const SizedBox(height: 16),
        HandicapModeSelector(
          mode: _mode,
          netPercent: _netPercent,
          allowStrokesOff: true,
          onModeChanged: (m) => setState(() => _mode = m),
          onPercentChanged: (p) => setState(() => _netPercent = p),
        ),
        const SizedBox(height: 16),
        _card(
          theme,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('The pot', style: header),
            const SizedBox(height: 8),
            TextField(
              controller: _entryCtrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                  labelText: 'Entry — each golfer',
                  prefixText: '\$ ',
                  border: OutlineInputBorder(),
                  isDense: true),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Play for fun — no stakes'),
              value: _noStakes,
              onChanged: (v) => setState(() {
                _noStakes = v ?? false;
                if (_noStakes) _entryCtrl.text = '0';
              }),
            ),
            if (_fee > 0) ...[
              const SizedBox(height: 2),
              Text('$_numPlayers golfers · pot \$${_pool.toStringAsFixed(0)}',
                  style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
              PayoutConfigField(
                pool: _pool.round(),
                numPayouts: _numPayouts,
                payoutCtrls: _payoutCtrls,
                onNumPayoutsChanged: (n) => setState(() => _numPayouts = n),
                onPayoutChanged: () => setState(() {}),
                onSuggest: _suggest,
              ),
              const SizedBox(height: 4),
              Text('Ties split the places they share.',
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
            ],
          ]),
        ),
        if (widget.tournamentId == null && _fee > 0 && _players.length > 1) ...[
          const SizedBox(height: 16),
          _card(
            theme,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Not paid', style: header),
              Text('Plays and ranks, takes no prize.',
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant)),
              for (final p in _players)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _excluded.contains(p.id),
                  title: Text(p.name),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      _excluded.add(p.id);
                    } else {
                      _excluded.remove(p.id);
                    }
                  }),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }
}
