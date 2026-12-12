/// screens/poker_golf_setup_screen.dart
/// ------------------------------------
/// Setup for Poker Golf (design: handoff-poker-golf, screen 1). The ante and
/// the penalty, which events deal a card, whether birdies and eagles count
/// Gross or Net (SO), and which penalties go into the pot. One foursome, and
/// never beside Spots — the server refuses it and the note says so.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/poker_golf_models.dart';
import '../providers/auth_provider.dart';
import '../providers/round_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/error_view.dart';
import '../widgets/golf_app_bar.dart';
import '../widgets/golf_primary_button.dart';

class PokerGolfSetupScreen extends StatefulWidget {
  final int foursomeId;
  final bool returnToHub;
  const PokerGolfSetupScreen(
      {super.key, required this.foursomeId, this.returnToHub = false});

  @override
  State<PokerGolfSetupScreen> createState() => _PokerGolfSetupScreenState();
}

class _PokerGolfSetupScreenState extends State<PokerGolfSetupScreen> {
  final _ante = TextEditingController(text: '10');
  final _penalty = TextEditingController(text: '2');
  // Penalties start OFF (Paul, 9 Dec 2026).
  Set<String> _types = {'birdie', 'eagle', 'greenie', 'sandy', 'oneputt',
                        'chipin'};
  String _basis = 'gross';
  List<PokerCatalogEntry> _catalogue = const [];
  bool _loading = true;
  bool _saving = false;
  bool _editing = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ante.dispose();
    _penalty.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = await context
          .read<AuthProvider>()
          .client
          .getPokerGolf(widget.foursomeId);
      if (!mounted) return;
      setState(() {
        _catalogue = s.catalogue;
        _types = {...s.types};
        _basis = s.birdieBasis;
        _ante.text = _fmt(s.ante);
        _penalty.text = _fmt(s.penalty);
        _editing = s.configured;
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

  String _fmt(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  bool get _valid =>
      double.tryParse(_ante.text.trim()) != null &&
      double.tryParse(_penalty.text.trim()) != null &&
      _catalogue.any((c) => !c.penalty && _types.contains(c.slug));

  Future<void> _save() async {
    if (!_valid) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final rp = context.read<RoundProvider>();
    try {
      final client = context.read<AuthProvider>().client;
      final s = await client.postPokerGolfSetup(
        widget.foursomeId,
        ante: double.parse(_ante.text.trim()),
        penalty: double.parse(_penalty.text.trim()),
        types: _types.toList(),
        birdieBasis: _basis,
      );
      rp.setPokerGolfSummary(s);
      if (!mounted) return;
      if (widget.returnToHub) {
        await rp.loadRound(rp.round!.id);
        if (!mounted) return;
        Navigator.of(context).pop();
      } else {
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
      appBar: GolfAppBar(
          title: _editing ? 'Edit Poker Golf' : 'Poker Golf Setup'),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _catalogue.isEmpty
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
                      child: Column(children: [
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(friendlyError(_error!),
                                style: TextStyle(
                                    color: Theme.of(context).colorScheme.error)),
                          ),
                        GolfPrimaryButton(
                          label: (_editing || widget.returnToHub)
                              ? 'Save Configuration'
                              : 'Start Poker Golf',
                          loading: _saving,
                          onPressed: _valid ? _save : null,
                        ),
                      ]),
                    ),
                  ),
                ]),
    );
  }

  Widget _body() {
    final theme = Theme.of(context);
    final deals = [for (final c in _catalogue) if (!c.penalty) c];
    final pens = [for (final c in _catalogue) if (c.penalty) c];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: _money('Ante', _ante)),
          const SizedBox(width: 12),
          Expanded(child: _money('Penalty', _penalty)),
        ]),
        const SizedBox(height: 4),
        Text('Everyone antes into one pot. Penalties add to the same pot. '
            'The best hand takes it.',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        _section('CARDS ARE DEALT FOR'),
        for (final c in deals)
          CheckboxListTile(
            value: _types.contains(c.slug),
            onChanged: (on) => setState(() =>
                on == true ? _types.add(c.slug) : _types.remove(c.slug)),
            title: Text(c.label),
            secondary: _chip('${c.cards} card${c.cards == 1 ? '' : 's'}',
                const Color(0xFF1D9E75)),
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
          ),
        _section('BIRDIES, EAGLES AND SANDIES'),
        CheckboxListTile(
          value: _basis == 'net_so',
          onChanged: (v) => setState(() => _basis = v == true ? 'net_so' : 'gross'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Poker Golf uses strokes off'),
          subtitle: Text(_basis == 'net_so'
              ? 'Birdie, eagle and sandy are measured net, off the low golfer '
                  '(the group\u2019s allowance). A sandy needs net par or better.'
              : 'Unchecked plays it gross: birdie, eagle and sandy are measured '
                  'on the score as hit. A sandy needs par or better.'),
        ),
        _section('PENALTIES, INTO THE POT'),
        for (final c in pens)
          CheckboxListTile(
            value: _types.contains(c.slug),
            onChanged: (on) => setState(() =>
                on == true ? _types.add(c.slug) : _types.remove(c.slug)),
            title: Text(c.label),
            subtitle: Text(c.entry == 'tick' ? 'ticked by hand' : 'from scores'),
            secondary: _chip('penalty', const Color(0xFFD9822B)),
            controlAffinity: ListTileControlAffinity.leading,
            dense: true,
          ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Halved.deepPine.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
              'Spots is off while Poker Golf is on, and the other way round. '
              'If the 52-card deck runs out, the game settles on the spot.',
              style: theme.textTheme.bodySmall),
        ),
      ]),
    );
  }

  Widget _money(String label, TextEditingController c) => TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
            labelText: label, prefixText: '\$', border: const OutlineInputBorder()),
      );

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 4),
        child: Text(t,
            style: const TextStyle(
                fontSize: 11, letterSpacing: .6, fontWeight: FontWeight.w800)),
      );

  Widget _chip(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: c.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(999)),
        child: Text(t,
            style:
                TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)),
      );
}
