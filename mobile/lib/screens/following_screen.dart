/// screens/following_screen.dart
/// Settings > Following: requests waiting on me, golfers I follow, and the
/// golfers who follow me (handoff-follow-a-golfer).
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../api/client.dart';
import '../api/models.dart';
import '../providers/auth_provider.dart';
import '../theme/halved_brand.dart';
import '../widgets/error_view.dart';
import '../widgets/golfer_avatar.dart';

class FollowingScreen extends StatefulWidget {
  const FollowingScreen({super.key});

  @override
  State<FollowingScreen> createState() => _FollowingScreenState();
}

class _FollowingScreenState extends State<FollowingScreen> {
  FollowingData? _data;
  bool _failed = false;

  ApiClient get _client => context.read<AuthProvider>().client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await _client.getFollowing();
      if (mounted) setState(() { _data = d; _failed = false; });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
      }
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: Halved.surface,
      appBar: AppBar(
        backgroundColor: Halved.surface,
        elevation: 0,
        centerTitle: true,
        title: Text('Following',
            style: GoogleFonts.schibstedGrotesk(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: Halved.deepPine)),
      ),
      body: d == null
          ? Center(
              child: _failed
                  ? TextButton(onPressed: _load, child: const Text('Try again'))
                  : const CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
                children: [
                  if (d.requests.isNotEmpty)
                    _section('Requests', '${d.requests.length} waiting', [
                      for (final r in d.requests)
                        _row(r, 'wants to follow you',
                            action: 'Approve',
                            onTap: () => _run(() => _client.approveFollow(r.id)),
                            secondary: 'Not now',
                            onSecondary: () =>
                                _run(() => _client.deleteFollow(r.id))),
                    ]),
                  _section('You follow', '${d.following.length}', [
                    for (final f in d.following)
                      _row(
                          f,
                          f.isApproved
                              ? (f.playingNow ?? 'Not playing right now')
                              : 'Requested · waiting for ${f.name.split(' ').first}',
                          action: f.isApproved ? 'Unfollow' : 'Cancel',
                          onTap: () => _run(() => _client.deleteFollow(f.id))),
                    if (d.following.isEmpty)
                      _empty('Follow a golfer from My Golfers and his rounds '
                          'come to your lock screen.'),
                  ]),
                  _section('Follow you', '${d.followers.length}', [
                    for (final f in d.followers)
                      _row(f, 'Follows your rounds',
                          action: 'Remove',
                          danger: true,
                          onTap: () => _run(() => _client.deleteFollow(f.id))),
                    if (d.followers.isEmpty)
                      _empty('Nobody follows your rounds yet.'),
                  ]),
                ],
              ),
            ),
    );
  }

  Widget _section(String t, String trailing, List<Widget> rows) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            child: Row(children: [
              Expanded(
                  child: Text(t.toUpperCase(),
                      style:
                          Halved.body(color: Halved.muted, weight: FontWeight.w800))),
              Text(trailing, style: Halved.body(color: Halved.muted)),
            ]),
          ),
          Container(
            decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE7EDE8))),
            child: Column(children: rows),
          ),
        ],
      );

  Widget _empty(String t) => Padding(
      padding: const EdgeInsets.all(16),
      child: Text(t, style: Halved.body(color: Halved.muted)));

  Widget _row(FollowRow r, String sub,
          {required String action,
          required VoidCallback onTap,
          bool danger = false,
          String? secondary,
          VoidCallback? onSecondary}) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          GolferAvatar(name: r.name, onHalved: false, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(r.name,
                  style: Halved.body(
                      color: Halved.deepPine, weight: FontWeight.w700)),
              Text(sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Halved.body(color: Halved.muted)),
            ]),
          ),
          if (secondary != null)
            TextButton(
                onPressed: onSecondary,
                child: Text(secondary,
                    style: Halved.body(color: Halved.muted, weight: FontWeight.w700))),
          TextButton(
              onPressed: onTap,
              child: Text(action,
                  style: Halved.body(
                      color: danger ? const Color(0xFFB3261E) : Halved.pine,
                      weight: FontWeight.w800))),
        ]),
      );
}
