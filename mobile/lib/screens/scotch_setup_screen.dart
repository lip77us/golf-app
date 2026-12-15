/// screens/scotch_setup_screen.dart
/// --------------------------------
/// Setup for Six Point Scotch (`~/Downloads/handoff-for-code 26/six-point-
/// scotch`, screen 1): the two sides (fixed for 18), the six points and the
/// Umby switch, the handicap, a stake per point, and Presses Off / By hand /
/// Auto. Exactly four golfers. Unstaked by default.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/error_view.dart';
import '../widgets/handicap_mode_selector.dart';
import '../widgets/section_card.dart';
import '../widgets/team_splitter_4.dart';

class ScotchSetupScreen extends StatefulWidget {
  final int foursomeId;
  final bool returnToHub;
  const ScotchSetupScreen({
    super.key,
    required this.foursomeId,
    this.returnToHub = false,
  });

  @override
  State<ScotchSetupScreen> createState() => _ScotchSetupScreenState();
}

class _ScotchSetupScreenState extends State<ScotchSetupScreen> {
  String _mode = 'strokes_off';
  int _netPercent = 100;
  bool _umby = true;
  bool _twist = false;
  String _press = 'off';
  int _autoAt = 6;
  final _stakeCtrl = TextEditingController();

  List<Membership> _ordered = const [];   // [0,1] = side 1, [2,3] = side 2
  bool _loading = true;
  bool _saving = false;
  bool _editing = false;
  bool _sidesLocked = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _stakeCtrl.dispose();
    super.dispose();
  }

  List<Membership> get _members {
    final rp = context.read<RoundProvider>();
    final fs = rp.round?.foursomes
        .where((f) => f.id == widget.foursomeId)
        .firstOrNull;
    return fs == null
        ? const []
        : fs.memberships.where((m) => !m.player.isPhantom).toList();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = context.read<AuthProvider>().client;
      final rp = context.read<RoundProvider>();
      final fs = rp.round?.foursomes
          .where((f) => f.id == widget.foursomeId)
          .firstOrNull;
      _sidesLocked = fs?.hasAnyScore ?? false;
      try {
        final s = await client.getScotchSummary(widget.foursomeId);
        if (s.isNotEmpty) {
          _editing = true;
          _mode = (s['handicap_mode'] as String?) ?? 'strokes_off';
          _netPercent = (s['net_percent'] as num?)?.toInt() ?? 100;
          _umby = s['umby'] as bool? ?? true;
          _twist = s['twist'] as bool? ?? false;
          _press = (s['press_mode'] as String?) ?? 'off';
          _autoAt = (s['auto_press_at'] as num?)?.toInt() ?? 6;
          final stake = (s['stake'] as num?)?.toDouble() ?? 0;
          if (stake > 0) {
            _stakeCtrl.text = stake.toStringAsFixed(stake % 1 == 0 ? 0 : 2);
          }
          final byId = {for (final m in _members) m.player.id: m};
          final sides = [
            for (final e in (s['sides'] as List? ?? const []))
              [for (final id in (e['player_ids'] as List)) (id as num).toInt()]
          ];
          if (sides.length == 2) {
            _ordered = [
              for (final id in [...sides[0], ...sides[1]]) byId[id]
            ].whereType<Membership>().toList();
          }
        }
      } catch (_) {/* no game yet */}
      if (_ordered.length != 4) _ordered = List.of(_members);
      setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  bool get _valid => _members.length == 4 && _ordered.length == 4;

  Future<void> _save() async {
    if (!_valid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final rp = context.read<RoundProvider>();
      await context.read<AuthProvider>().client.postScotchSetup(
            widget.foursomeId,
            side1: [_ordered[0].player.id, _ordered[1].player.id],
            side2: [_ordered[2].player.id, _ordered[3].player.id],
            handicapMode: _mode,
            netPercent: _netPercent,
            umby: _umby,
            twist: _twist,
            stake: double.tryParse(_stakeCtrl.text.trim()) ?? 0,
            pressMode: _press,
            autoPressAt: _autoAt,
          );
      if (widget.returnToHub) {
        await rp.loadRound(rp.round!.id);
        if (!mounted) return;
        Navigator.of(context).pop();
      } else {
        if (!mounted) return;
        Navigator.of(context)
            .pushReplacementNamed('/score-entry', arguments: widget.foursomeId);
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
      appBar: AppBar(
          title: Text(_editing ? 'Edit Six Point Scotch' : 'Six Point Scotch')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && !_saving
              ? ErrorView(
                  message: friendlyError(_error!),
                  isNetwork: isNetworkError(_error!),
                  onRetry: _load)
              : Column(children: [
                  Expanded(child: _body()),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: (_valid && !_saving) ? _save : null,
                          child: _saving
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : Text(_editing || widget.returnToHub
                                  ? 'Save Configuration'
                                  : 'Start Round'),
                        ),
                      ),
                    ),
                  ),
                ]),
    );
  }

  Widget _body() {
    if (_members.length != 4) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
            child: Text('Six Point Scotch needs exactly four golfers '
                '(two sides of two).',
                textAlign: TextAlign.center)),
      );
    }
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SectionCard(
          title: 'Sides',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                _sidesLocked
                    ? 'The sides are fixed for 18 holes, and a score is in.'
                    : 'Drag to set the two sides — fixed for all 18 holes.',
                style: muted),
            const SizedBox(height: 8),
            IgnorePointer(
              ignoring: _sidesLocked,
              child: Opacity(
                opacity: _sidesLocked ? .5 : 1,
                child: TeamSplitter4(
                  players: _ordered,
                  onChanged: (o) => setState(() => _ordered = o),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'Six points a hole',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _rule('Low ball', '2', 'the lower best net'),
            _rule('Low total', '2', 'the lower two nets added'),
            _rule('Closest to the pin', '1', 'in regulation — picked every hole'),
            _rule('Birdie', '1', 'natural (gross) only'),
            const SizedBox(height: 6),
            Text('A tied category is cancelled — it goes to nobody and does '
                'not carry. A hole settles on the difference.',
                style: muted),
            const Divider(height: 22),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Umby'),
              subtitle: Text('Take all six and the hole pays 12', style: muted),
              value: _umby,
              onChanged: (v) => setState(() => _umby = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Twist'),
              subtitle: Text(
                  'The side leading tees off first. The side behind can twist '
                  'the hole to ×2 after seeing those shots; the leaders can '
                  're-twist it to ×4',
                  style: muted),
              value: _twist,
              onChanged: (v) => setState(() => _twist = v),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        HandicapModeSelector(
          mode: _mode,
          netPercent: _netPercent,
          onModeChanged: (m) => setState(() => _mode = m),
          onPercentChanged: (p) => setState(() => _netPercent = p),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'Stake',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Per point — each golfer wins or loses it. Leave it blank to '
                'play for fun.', style: muted),
            const SizedBox(height: 10),
            SizedBox(
              width: 180,
              child: TextField(
                controller: _stakeCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: const InputDecoration(
                    labelText: 'Per point',
                    prefixText: '\$ ',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'Presses',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('A press is a new bet on the points from the next hole to '
                'the 18th, at the same stake.', style: muted),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'off', label: Text('Off')),
                ButtonSegment(value: 'hand', label: Text('By hand')),
                ButtonSegment(value: 'auto', label: Text('Auto')),
              ],
              selected: {_press},
              onSelectionChanged: (s) => setState(() => _press = s.first),
            ),
            if (_press == 'auto') ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: Text('Starts when a side is $_autoAt points behind',
                      style: muted),
                ),
                IconButton(
                    onPressed: _autoAt > 1
                        ? () => setState(() => _autoAt--)
                        : null,
                    icon: const Icon(Icons.remove)),
                Text('$_autoAt',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                IconButton(
                    onPressed: _autoAt < 36
                        ? () => setState(() => _autoAt++)
                        : null,
                    icon: const Icon(Icons.add)),
              ]),
            ] else if (_press == 'hand')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                    'The side that is behind can press after any hole.',
                    style: muted),
              ),
          ]),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _rule(String name, String pts, String how) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(
              width: 22,
              child: Text(pts,
                  style: const TextStyle(
                      color: Halved.deepPine,
                      fontWeight: FontWeight.w800,
                      fontSize: 16))),
          const SizedBox(width: 8),
          Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          Expanded(
              child: Text(how,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Halved.muted, fontSize: 12.5))),
        ]),
      );
}
