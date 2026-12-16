/// screens/wolf_hammer_setup_screen.dart
/// -------------------------------------
/// Setup for Wolf Hammer (`~/Downloads/handoff-for-code 27/wolf-hammer`,
/// screens 1 and 2). The Wolf order (a Spin, or drag), the dot value, the Hole
/// dot's strokes-off-or-gross, and the junk list: three groups of ticks, the
/// Hole dot locked on, default-on items first. Exactly four golfers.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/models.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/error_view.dart';
import '../widgets/section_card.dart';
import '../widgets/stake_field.dart';

/// No Laying Up's video, where Wolf Hammer comes from.
const String kWolfHammerVideo =
    'https://nolayingup.com/videos/the-mixed-bag/the-mixed-bag/wolf-hammer';

/// The Wolf's holes by position in the order, as the setup row says them.
List<int> wolfHolesFor(int position) =>
    [for (var h = position + 1; h <= 15; h += 4) h];

class WolfHammerSetupScreen extends StatefulWidget {
  final int foursomeId;
  final bool returnToHub;
  const WolfHammerSetupScreen({
    super.key,
    required this.foursomeId,
    this.returnToHub = false,
  });

  @override
  State<WolfHammerSetupScreen> createState() => _WolfHammerSetupScreenState();
}

class _WolfHammerSetupScreenState extends State<WolfHammerSetupScreen> {
  String _mode = 'strokes_off';
  int _netPercent = 100;
  bool _stakeOk = false;
  bool _wasConfigured = false;
  final _stakeCtrl = TextEditingController();

  List<Membership> _order = const [];
  List<({String slug, String label, String kind, String rule, bool dflt})>
      _catalogue = const [];
  Set<String> _junk = {};
  final Set<String> _open = {};

  bool _loading = true;
  bool _saving = false;
  bool _editing = false;
  bool _orderLocked = false;
  bool _spinning = false;
  Object? _error;
  Timer? _spin;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _spin?.cancel();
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
      _orderLocked = fs?.hasAnyScore ?? false;
      final s = await client.getWolfHammerSetup(widget.foursomeId);
      _catalogue = [
        for (final c in (s['catalogue'] as List? ?? const []))
          (
            slug: c['slug'] as String,
            label: c['label'] as String,
            kind: c['kind'] as String,
            rule: c['rule'] as String,
            dflt: c['default'] as bool? ?? false,
          )
      ];
      _junk = {for (final j in (s['junk'] as List? ?? const [])) '$j'};
      if (s['configured'] == true) {
        _editing = true;
        _wasConfigured = true;
        _mode = (s['handicap_mode'] as String?) ?? 'strokes_off';
        _netPercent = (s['net_percent'] as num?)?.toInt() ?? 100;
        final v = (s['dot_value'] as num?)?.toDouble() ?? 0;
        if (v > 0) {
          _stakeCtrl.text = v.toStringAsFixed(v % 1 == 0 ? 0 : 2);
        }
        final byId = {for (final m in _members) m.player.id: m};
        _order = [
          for (final id in (s['order'] as List? ?? const []))
            byId[(id as num).toInt()]
        ].whereType<Membership>().toList();
      }
      if (_order.length != 4) _order = List.of(_members);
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

  bool get _valid =>
      _members.length == 4 &&
      _order.length == 4 &&
      (_stakeOk || _wasConfigured);

  Future<void> _save() async {
    if (!_valid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final rp = context.read<RoundProvider>();
      await context.read<AuthProvider>().client.postWolfHammerSetup(
            widget.foursomeId,
            order: [for (final m in _order) m.player.id],
            dotValue: double.tryParse(_stakeCtrl.text.trim()) ?? 0,
            handicapMode: _mode,
            netPercent: _netPercent,
            junk: [
              for (final c in _catalogue)
                if (_junk.contains(c.slug) || c.slug == 'hole') c.slug
            ],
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

  /// Spin: a quick reel of random orders that settles on one.
  void _spinOrder() {
    if (_spinning || _orderLocked) return;
    final rnd = Random();
    var ticks = 0;
    setState(() => _spinning = true);
    _spin = Timer.periodic(const Duration(milliseconds: 90), (t) {
      ticks++;
      HapticFeedback.selectionClick();
      setState(() => _order = List.of(_order)..shuffle(rnd));
      if (ticks >= 9) {
        t.cancel();
        setState(() => _spinning = false);
      }
    });
  }

  void _setAll(bool on) => setState(() {
        _junk = on
            ? {for (final c in _catalogue) c.slug}
            : {for (final c in _catalogue) if (c.dflt) c.slug};
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(_editing ? 'Edit Wolf Hammer' : 'Wolf Hammer')),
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
            child: Text('Wolf Hammer needs exactly four golfers.',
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
          title: 'Wolf order',
          trailing: _orderLocked
              ? null
              : TextButton.icon(
                  onPressed: _spinning ? null : _spinOrder,
                  icon: const Icon(Icons.casino_outlined, size: 18),
                  label: const Text('Spin')),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                _orderLocked
                    ? 'The order is fixed, and a score is in.'
                    : 'Spin for an order, or drag to set it. Wolf on holes '
                        '1–15 by this order.',
                style: muted),
            const SizedBox(height: 8),
            IgnorePointer(
              ignoring: _orderLocked,
              child: Opacity(
                opacity: _orderLocked ? .5 : 1,
                child: ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorder: (a, b) => setState(() {
                    final l = List.of(_order);
                    if (b > a) b--;
                    l.insert(b, l.removeAt(a));
                    _order = l;
                  }),
                  children: [
                    for (var i = 0; i < _order.length; i++)
                      ListTile(
                        key: ValueKey(_order[i].player.id),
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                            radius: 14,
                            backgroundColor: Halved.deepPine,
                            child: Text('${i + 1}',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 13))),
                        title: Text(_order[i].player.name),
                        subtitle: Text(
                            'Wolf on ${wolfHolesFor(i).join(', ')}',
                            style: muted),
                        trailing: ReorderableDragStartListener(
                          index: i,
                          child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(Icons.drag_handle)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        StakeField(
          controller: _stakeCtrl,
          label: 'Dot value',
          helpText: 'What one dot is worth. The Wolf’s call multiplies it, '
              'and from the 16th the Wolf sets it at ×1, ×2 or ×3.',
          onChanged: (v) => setState(() => _stakeOk = v),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'From the 16th',
          child: Text(
              'The golfer furthest down in money is Wolf on 16, 17 and 18, '
              'and sets the dot at ×1, ×2 or ×3 of this stake. The Wolf’s '
              'call stacks on top.',
              style: muted),
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: 'Hole dot',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Low score on the hole wins a dot; a tie is no dot. '
                'There is no straight net.', style: muted),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'strokes_off', label: Text('Strokes off')),
                ButtonSegment(value: 'gross', label: Text('Gross')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            if (_mode == 'strokes_off') ...[
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    child: Text('Off the low man, at $_netPercent%',
                        style: muted)),
                IconButton(
                    onPressed: _netPercent > 10
                        ? () => setState(() => _netPercent -= 5)
                        : null,
                    icon: const Icon(Icons.remove)),
                Text('$_netPercent%',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                IconButton(
                    onPressed: _netPercent < 100
                        ? () => setState(() => _netPercent += 5)
                        : null,
                    icon: const Icon(Icons.add)),
              ]),
            ],
          ]),
        ),
        const SizedBox(height: 12),
        _junkCard(muted),
        const SizedBox(height: 16),
        _credit(muted),
      ],
    );
  }

  /// Wolf Hammer is No Laying Up's game; say so, and link the video.
  Widget _credit(TextStyle? muted) => Center(
        child: InkWell(
          onTap: () => launchUrl(Uri.parse(kWolfHammerVideo),
              mode: LaunchMode.externalApplication),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'Wolf Hammer comes from '),
                TextSpan(
                    text: 'No Laying Up’s The Mixed Bag',
                    style: TextStyle(
                        decoration: TextDecoration.underline,
                        color: Halved.pine,
                        fontWeight: FontWeight.w600)),
                const TextSpan(text: '. Watch the video for the original rules.'),
              ]),
              textAlign: TextAlign.center,
              style: muted,
            ),
          ),
        ),
      );

  Widget _junkCard(TextStyle? muted) {
    const sections = [
      ('c', 'Counted by Halved', 'automatic'),
      ('p', 'Par or better', 'after scores'),
      ('n', 'Gives the other side a dot', 'after scores'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text('${_junk.length} in play',
            style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      Text('Tick what your group plays. The Hole dot and the hammer are '
          'always on. Tap i for the rule.', style: muted),
      const SizedBox(height: 8),
      Row(children: [
        OutlinedButton(
            onPressed: () => _setAll(true), child: const Text('Check all')),
        const SizedBox(width: 8),
        OutlinedButton(
            onPressed: () => _setAll(false),
            child: const Text('Reset to defaults')),
      ]),
      const SizedBox(height: 8),
      for (final sec in sections) _junkSection(sec.$1, sec.$2, sec.$3, muted),
    ]);
  }

  Widget _junkSection(String kind, String title, String note, TextStyle? muted) {
    final all = _catalogue.where((c) => c.kind == kind).toList();
    final on = all.where((c) => c.dflt).toList();
    final off = all.where((c) => !c.dflt).toList();
    Widget row(c) {
      final locked = c.slug == 'hole';
      final ticked = locked || _junk.contains(c.slug);
      final open = _open.contains(c.slug);
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: locked
              ? null
              : () => setState(() {
                    ticked ? _junk.remove(c.slug) : _junk.add(c.slug);
                  }),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              locked
                  ? const Icon(Icons.lock_outline, size: 22)
                  : Icon(
                      ticked
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      color: ticked ? Halved.deepPine : null),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(c.label,
                      style: const TextStyle(fontWeight: FontWeight.w600))),
              if (locked) Text('Always on', style: muted),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'The rule',
                icon: const Icon(Icons.info_outline, size: 20),
                onPressed: () => setState(() {
                  open ? _open.remove(c.slug) : _open.add(c.slug);
                }),
              ),
            ]),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: 32, bottom: 6),
            child: Text(c.rule, style: muted),
          ),
      ]);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SectionCard(
        title: title,
        trailing: Text(note, style: muted),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final c in on) row(c),
          if (on.isNotEmpty && off.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Text('OFF BY DEFAULT',
                  style: muted?.copyWith(
                      fontWeight: FontWeight.w700, letterSpacing: .6)),
            ),
          for (final c in off) row(c),
        ]),
      ),
    );
  }
}
