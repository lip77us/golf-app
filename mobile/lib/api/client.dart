/// api/client.dart
/// Typed HTTP client for the Golf App Django API.
/// All methods throw ApiException on non-2xx responses.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../config.dart';
import 'models.dart';
import 'poker_golf_models.dart';
import 'wolf_hammer_models.dart';
import '../utils/add_players.dart' show SharedRounds;
import '../utils/coarse_position.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;
  const ApiException(this.statusCode, this.message);

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Thrown when the server returns 401 — session has expired.
class AuthException extends ApiException {
  const AuthException(String message) : super(401, message);
}

/// Thrown when the device cannot reach the server (no network, timeout, etc.).
class NetworkException extends ApiException {
  const NetworkException(String message) : super(0, message);
}

typedef SessionExpiredCallback = void Function();

class ApiClient {
  final String? token;

  /// Called once when a 401 is received. Use this to trigger a logout/redirect.
  final SessionExpiredCallback? onSessionExpired;

  // 30 s is generous but necessary: a cold Django dev server (or a just-
  // restarted autoreloader) can take well over 10 s to respond to the
  // first request after startup.  A too-tight timeout here causes the
  // client to give up before the server replies, even though the server
  // ultimately returns 200 — which looked like a "login failed, try
  // again" bug from the user's perspective.
  static const _timeout = Duration(seconds: 30);

  const ApiClient({this.token, this.onSessionExpired});

  // ---- low-level helpers ----

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    if (token != null) 'Authorization': 'Token $token',
  };

  Future<dynamic> _get(String path) async {
    final uri = Uri.parse('${Config.baseUrl}$path');
    try {
      final res = await http.get(uri, headers: _headers).timeout(_timeout);
      return _handle(res);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const NetworkException(
          'Server is taking too long to respond. Please try again.');
    } on SocketException {
      throw const NetworkException('No connection. Check your network.');
    } catch (e) {
      throw NetworkException('Unexpected error: $e');
    }
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('${Config.baseUrl}$path');
    try {
      final res = await http.post(
        uri,
        headers: _headers,
        body: jsonEncode(body),
      ).timeout(_timeout);
      return _handle(res);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const NetworkException(
          'Server is taking too long to respond. Please try again.');
    } on SocketException {
      throw const NetworkException('No connection. Check your network.');
    } catch (e) {
      throw NetworkException('Unexpected error: $e');
    }
  }

  Future<dynamic> _patch(String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('${Config.baseUrl}$path');
    try {
      final res = await http.patch(
        uri,
        headers: _headers,
        body: jsonEncode(body),
      ).timeout(_timeout);
      return _handle(res);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const NetworkException(
          'Server is taking too long to respond. Please try again.');
    } on SocketException {
      throw const NetworkException('No connection. Check your network.');
    } catch (e) {
      throw NetworkException('Unexpected error: $e');
    }
  }

  /// DELETE, optionally with a body, returning the decoded response.
  ///
  /// It returned `void` and took no body until Spots needed to clear a
  /// greenie pick — an endpoint that deletes one hole's answer and hands back
  /// the recomputed summary, because the carry on every LATER par 3 moves
  /// with it. Both additions are backward compatible: the sixteen existing
  /// callers pass no body and ignore the return.
  Future<dynamic> _delete(String path, {Map<String, dynamic>? body}) async {
    final uri = Uri.parse('${Config.baseUrl}$path');
    try {
      final res = await http
          .delete(uri,
              headers: _headers,
              body: body == null ? null : jsonEncode(body))
          .timeout(_timeout);
      return _handle(res);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const NetworkException(
          'Server is taking too long to respond. Please try again.');
    } on SocketException {
      throw const NetworkException('No connection. Check your network.');
    } catch (e) {
      throw NetworkException('Unexpected error: $e');
    }
  }

  dynamic _handle(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return null;
      return jsonDecode(res.body);
    }
    String message;
    try {
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      message = (body['detail'] ?? body.values.first).toString();
      // Validation endpoints (e.g. the course-import quality gate) return a
      // `problems` list naming exactly what's wrong — append it so the reason
      // reaches the user instead of a bare "failed".
      final problems = body['problems'];
      if (problems is List && problems.isNotEmpty) {
        message = '$message — ${problems.map((p) => p.toString()).join('; ')}';
      }
    } catch (_) {
      // Non-JSON body — most commonly Django's HTML debug page in dev mode
      // (DEBUG=True returns a several-thousand-line stacktrace).  Dumping
      // that into the user-facing error overflowed the screen by 15k
      // pixels.  Treat anything that smells like HTML as opaque; for short
      // plain-text bodies, keep them since they're often useful.
      final body = res.body.trim();
      final looksLikeHtml = body.startsWith('<') ||
          body.toLowerCase().contains('<!doctype html');
      if (body.isEmpty || looksLikeHtml) {
        // **A 404 here is not a server fault and says so.** Every lookup
        // in this API resolves inside the caller's own account, so a 404
        // means the thing is gone or was never theirs — most often a
        // screen still holding the id of something deleted or rebuilt
        // elsewhere. "Check the server log" is advice a TD standing on a
        // tee cannot take, and it reads as a crash when nothing crashed.
        //
        // Only in this branch: a 404 carrying a real JSON `detail` has
        // already set `message` above, and that one is better than this.
        message = res.statusCode == 404
            ? 'That is no longer there — it may have been deleted or '
                'rebuilt somewhere else. Go back and open it again.'
            : 'Server error (HTTP ${res.statusCode}). '
                'Check the server log for details.';
      } else if (body.length > 240) {
        message = '${body.substring(0, 240)}…';
      } else {
        message = body;
      }
    }
    if (res.statusCode == 401) {
      onSessionExpired?.call();
      throw AuthException(message);
    }
    throw ApiException(res.statusCode, message);
  }

  // ---- Version check ----

  /// Fetches the server's version info.  No auth token required.
  /// Returns a map with keys: server_version, min_client_version.
  Future<Map<String, dynamic>> getVersion() async {
    final data = await _get('/version/');
    return data as Map<String, dynamic>;
  }

  // ---- Auth ----

  Future<AuthResult> login({
    required String accountName,
    required String username,
    required String password,
  }) async {
    final data = await _post('/auth/login/', {
      'account_name': accountName,
      'username':     username,
      'password':     password,
    });
    return AuthResult.fromJson(data as Map<String, dynamic>);
  }

  /// Phone-first login step 1: request an SMS one-time passcode.
  /// Returns the server's `debug_code` (only present in dev/DEBUG) so the
  /// flow can be completed without a real SMS provider; null in production.
  Future<String?> requestOtp({required String phone}) async {
    final data = await _post('/auth/otp/request/', {'phone': phone});
    return (data as Map<String, dynamic>)['debug_code'] as String?;
  }

  /// Phone-first login step 2: verify the passcode.  An unknown phone
  /// self-creates an account (`AuthResult.isNewAccount == true`).  `name`
  /// seeds the new account/player and is ignored for an existing phone.
  Future<AuthResult> verifyOtp({
    required String phone,
    required String code,
    String? name,
  }) async {
    final data = await _post('/auth/otp/verify/', {
      'phone': phone,
      'code':  code,
      if (name != null) 'name': name,
      'platform': Platform.isIOS ? 'ios' : 'android',
    });
    return AuthResult.fromJson(data as Map<String, dynamic>);
  }

  Future<void> logout() async {
    await _post('/auth/logout/', {});
  }

  /// Self-service account deletion (App Store Guideline 5.1.1(v)).
  /// Deletes the caller's login and anonymizes their player profile,
  /// keeping shared golf history.  Throws [ApiException] if the caller
  /// is the only admin of an account that still has other members.
  Future<void> deleteMyAccount() async {
    await _delete('/auth/delete-account/');
  }

  // ---- Account-member management ----

  Future<List<Member>> getAccountMembers() async {
    final data = await _get('/account/members/');
    return (data as List)
        .map((m) => Member.fromJson(m as Map<String, dynamic>))
        .toList();
  }

  Future<Member> createAccountMember({
    required String username,
    required String password,
    String email     = '',
    String firstName = '',
    String lastName  = '',
    bool   isAccountAdmin = false,
  }) async {
    final data = await _post('/account/members/', {
      'username':         username,
      'password':         password,
      'email':            email,
      'first_name':       firstName,
      'last_name':        lastName,
      'is_account_admin': isAccountAdmin,
    });
    return Member.fromJson(data as Map<String, dynamic>);
  }

  /// PATCH /api/account/members/{id}/.  Pass only the fields you want
  /// to change — omitted fields are left alone server-side.  Pass
  /// `password` (≥8 chars) to reset; omit to leave the hash alone.
  Future<Member> updateAccountMember(
    int memberId, {
    String? email,
    String? firstName,
    String? lastName,
    bool?   isAccountAdmin,
    bool?   isActive,
    String? password,
  }) async {
    final body = <String, dynamic>{};
    if (email          != null) body['email']            = email;
    if (firstName      != null) body['first_name']       = firstName;
    if (lastName       != null) body['last_name']        = lastName;
    if (isAccountAdmin != null) body['is_account_admin'] = isAccountAdmin;
    if (isActive       != null) body['is_active']        = isActive;
    if (password       != null) body['password']         = password;
    final data = await _patch('/account/members/$memberId/', body);
    return Member.fromJson(data as Map<String, dynamic>);
  }

  Future<void> deleteAccountMember(int memberId) async {
    await _delete('/account/members/$memberId/');
  }

  Future<MeResult> me() async {
    final data = await _get('/auth/me/');
    return MeResult.fromJson(data as Map<String, dynamic>);
  }

  /// The caller's personal invite link + share text (Friends Phase 1).
  Future<InviteInfo> getInvite() async {
    final data = await _get('/invite/');
    return InviteInfo.fromJson(data as Map<String, dynamic>);
  }

  // ── Follow a golfer ────────────────────────────────────────────────────
  Future<FollowingData> getFollowing() async =>
      FollowingData.fromJson(await _get('/following/') as Map<String, dynamic>);

  /// Ask to follow a roster golfer who is on Halved.  Returns the new status
  /// (`approved` when each of you already has the other, else `requested`).
  Future<String> requestFollow(int playerId) async {
    final d = await _post('/following/request/', {'player_id': playerId});
    return (d as Map<String, dynamic>)['status'] as String;
  }

  Future<void> approveFollow(int id) async => _post('/following/$id/', {});

  /// Decline, unfollow or remove a follower — the same call for all three.
  Future<void> deleteFollow(int id) async => _delete('/following/$id/');

  Future<void> setPrivateFromFollowers(
          int foursomeId, int playerId, bool isPrivate) async =>
      _post('/foursomes/$foursomeId/private-from-followers/',
          {'player_id': playerId, 'private': isPrivate});

  /// Submit a "suggest a new game" note. Stored server-side for review.
  Future<void> submitGameSuggestion({
    String gameName = '',
    String numPlayers = '',
    String numRounds = '',
    String holeScoring = '',
    String betting = '',
    String notes = '',
    String contactEmail = '',
  }) async {
    await _post('/game-suggestions/', {
      'game_name':    gameName,
      'num_players':  numPlayers,
      'num_rounds':   numRounds,
      'hole_scoring': holeScoring,
      'betting':      betting,
      'notes':        notes,
      'contact_email': contactEmail,
    });
  }

  // ---- Reference data ----

  Future<List<PlayerProfile>> getPlayers() async {
    final data = await _get('/players/');
    return (data as List)
        .map((p) => PlayerProfile.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  Future<PlayerProfile> createPlayer({
    required String name,
    required String handicapIndex,
    String email = '',
    String phone = '',
    String sex = 'M',
    // Optional 5-char display label.  Omitted → server auto-fills from
    // initials.  Empty-string is also safe (server treats it as blank).
    String? shortName,
    // Choose one path for the linked login:
    //   * `userId`               — link to an existing account member.
    //   * `username` + `password` — create a brand-new member.
    //   * none of the above       — Player has no linked login.
    // Passing both userId and username/password is rejected by the API.
    int?    userId,
    String? username,
    String? password,
  }) async {
    final data = await _post('/players/', {
      'name': name,
      'handicap_index': handicapIndex,
      'sex': sex,
      if (shortName != null && shortName.isNotEmpty) 'short_name': shortName,
      if (email.isNotEmpty) 'email': email,
      if (phone.isNotEmpty) 'phone': phone,
      if (userId != null) 'user_id': userId,
      if (username != null && username.isNotEmpty) 'username': username,
      if (password != null && password.isNotEmpty) 'password': password,
    });
    return PlayerProfile.fromJson(data as Map<String, dynamic>);
  }

  /// DELETE /api/players/{id}/.  Admin-only.  Returns 400 if the
  /// player has played in any rounds (FoursomeMembership / HoleScore
  /// FKs are PROTECT) — surface the API's `detail` message to the
  /// user in that case.
  Future<void> deletePlayer(int id) async {
    await _delete('/players/$id/');
  }

  // ---- Banker ------------------------------------------------------------

  Future<BankerSummary> getBanker(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/banker/');
    return BankerSummary.fromJson((data as Map).cast<String, dynamic>());
  }

  Future<BankerSummary> postBankerSetup(
    int foursomeId, {
    required int firstBankerId,
    required double minBet,
    required double maxBet,
    String handicapMode = 'strokes_off',
    int netPercent = 100,
    String rotationRule = 'ask',
    bool allowPlayerDouble = true,
    bool allowCounter = true,
    bool par3Triples = true,
    bool birdieBonus = true,
    bool holeCapEnabled = false,
    double? holeCapAmount,
    Map<int, double> lossCaps = const {},
  }) async {
    final data = await _post('/foursomes/$foursomeId/banker/setup/', {
      'first_banker_id'    : firstBankerId,
      'min_bet'            : minBet,
      'max_bet'            : maxBet,
      'handicap_mode'      : handicapMode,
      'net_percent'        : netPercent,
      'rotation_rule'      : rotationRule,
      'allow_player_double': allowPlayerDouble,
      'allow_counter'      : allowCounter,
      'par3_triples'       : par3Triples,
      'birdie_bonus'       : birdieBonus,
      'hole_cap_enabled'   : holeCapEnabled,
      if (holeCapAmount != null) 'hole_cap_amount': holeCapAmount,
      if (lossCaps.isNotEmpty)
        'loss_caps': lossCaps.map((k, v) => MapEntry(k.toString(), v)),
    });
    return BankerSummary.fromJson((data as Map).cast<String, dynamic>());
  }

  /// One declaration on the hole in play — the maximum, the bets, the lock, a
  /// double, the counter. The server owns the sequence, so a late call comes
  /// back 409 rather than quietly moving money after the banker teed off.
  Future<BankerSummary> postBankerHole(
    int foursomeId, {
    required int holeNumber,
    double? maxBet,
    List<Map<String, dynamic>>? bets,
    bool? lock,
    int? double_,
    int? undouble,
    bool? counter,
  }) async {
    final data = await _post('/foursomes/$foursomeId/banker/hole/', {
      'hole_number': holeNumber,
      if (maxBet != null)   'max_bet' : maxBet,
      if (bets != null)     'bets'    : bets,
      if (lock != null)     'lock'    : lock,
      if (double_ != null)  'double'  : double_,
      if (undouble != null) 'undouble': undouble,
      if (counter != null)  'counter' : counter,
    });
    return BankerSummary.fromJson((data as Map).cast<String, dynamic>());
  }

  /// Open the next hole. `bankerId` answers a tie for the bank; `tieReason`
  /// records why, and travels all the way to the receipt.
  Future<BankerSummary> postBankerAdvance(
    int foursomeId, {
    required int afterHole,
    int? bankerId,
    String? tieReason,
  }) async {
    final data = await _post('/foursomes/$foursomeId/banker/advance/', {
      'after_hole': afterHole,
      if (bankerId != null)  'banker_id' : bankerId,
      if (tieReason != null) 'tie_reason': tieReason,
    });
    return BankerSummary.fromJson((data as Map).cast<String, dynamic>());
  }

  Future<BankerSettlement> getBankerSettlement(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/banker/settlement/');
    return BankerSettlement.fromJson((data as Map).cast<String, dynamic>());
  }

  Future<PlayerProfile> updatePlayer(
    int id, {
    String? name,
    String? handicapIndex,
    String? email,
    String? phone,
    String? sex,
    // Pass a non-null value to update short_name.  Empty string clears
    // it on the server (which then re-derives from initials on save).
    String? shortName,
    // Member-link rebinding:
    //   userId != null         → link this Player to that member.
    //   unlinkUser = true      → clear the existing link.
    //   neither (the default)  → leave the link unchanged.
    int?    userId,
    bool    unlinkUser = false,
    // Home course:
    //   homeCourseId != null   → set this golfer's home course.
    //   clearHomeCourse = true  → clear it.
    //   neither (the default)   → leave it unchanged.
    int?    homeCourseId,
    bool    clearHomeCourse = false,
  }) async {
    final body = <String, dynamic>{
      if (name != null) 'name': name,
      if (handicapIndex != null) 'handicap_index': handicapIndex,
      if (email != null) 'email': email,
      if (phone != null) 'phone': phone,
      if (sex != null) 'sex': sex,
      if (shortName != null) 'short_name': shortName,
      if (unlinkUser) 'user_id': null
      else if (userId != null) 'user_id': userId,
      if (clearHomeCourse) 'home_course_id': null
      else if (homeCourseId != null) 'home_course_id': homeCourseId,
    };
    final data = await _patch('/players/$id/', body);
    return PlayerProfile.fromJson(data as Map<String, dynamic>);
  }

  /// Which tee a round's handicaps are measured from.
  Future<RoundHandicapBasis> getRoundHandicapBasis(int roundId) async {
    final data = await _get('/rounds/$roundId/handicap-basis/');
    return RoundHandicapBasis.fromJson(data as Map<String, dynamic>);
  }

  /// Set it, and remember it on the course unless told otherwise — that is
  /// what stops the next round here needing the same answer.
  Future<RoundHandicapBasis> setRoundHandicapBasis(
      int roundId, int teeId, {bool rememberOnCourse = true}) async {
    final data = await _post('/rounds/$roundId/handicap-basis/', {
      'tee_id': teeId,
      'remember_on_course': rememberOnCourse,
    });
    return RoundHandicapBasis.fromJson(data as Map<String, dynamic>);
  }

  Future<RoundHandicapBasis> clearRoundHandicapBasis(int roundId) async {
    final data = await _delete('/rounds/$roundId/handicap-basis/');
    return RoundHandicapBasis.fromJson(data as Map<String, dynamic>);
  }

  /// When the roster last came from Golf Genius.
  ///
  /// Its own call rather than a field on `getPlayers`, which decodes a LIST
  /// -- wrapping that response to carry one line of text would break every
  /// shipped app.
  Future<RosterLastImport> getRosterLastImport() async {
    final data = await _get('/roster/last-import/');
    return RosterLastImport.fromJson(data as Map<String, dynamic>);
  }

  Future<List<TeeInfo>> getTees() async {
    final data = await _get('/tees/');
    return (data as List)
        .map((t) => TeeInfo.fromJson(t as Map<String, dynamic>))
        .toList();
  }

  /// Resolve a universal watch link's token → the round/tournament to open
  /// (and record the caller as a watcher). Used by the deep-link handler when
  /// the app is opened via https://halved.golf/watch/<token>/.
  Future<Map<String, dynamic>> resolveWatchToken(String token) async {
    final data = await _get('/watch/$token/resolve/');
    return data as Map<String, dynamic>;
  }

  /// A settled receipt by its short code (settle-up handoff §1).
  ///
  /// Possession-gated like the watch page: the link is texted to golfers who
  /// are not in the app and pushed to ones who are, and neither has an
  /// account this round could be authorised against.
  Future<ReceiptTicket> getReceipt(String code) async {
    final data = await _get('/receipts/$code/');
    return ReceiptTicket.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// Tees available at a foursome's COURSE (for the tee-box editor). Sourced
  /// from the round's course, not the viewer's account — so a cross-account
  /// scorer (TD or designated scorer) gets the right options.
  Future<List<TeeInfo>> getFoursomeCourseTees(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/tees/');
    return (data as List)
        .map((t) => TeeInfo.fromJson(t as Map<String, dynamic>))
        .toList();
  }

  // ---- Tournaments ----

  /// Your account's events — plus, with [includePlaying], any other account's
  /// event you are playing in.
  ///
  /// Off by default, and only the Tournaments tab turns it on. Anywhere that
  /// picks an event to ACT on — the wizard's "Existing" list, which adds a
  /// round — must never be offered one it does not own.
  Future<List<Tournament>> getTournaments({bool includePlaying = false}) async {
    final data = await _get(
        includePlaying ? '/tournaments/?include=playing' : '/tournaments/');
    return (data as List)
        .map((t) => Tournament.fromJson(t as Map<String, dynamic>))
        .toList();
  }

  Future<Tournament> getTournament(int id) async {
    final data = await _get('/tournaments/$id/');
    return Tournament.fromJson(data as Map<String, dynamic>);
  }

  Future<Tournament> createTournament({
    required String name,
    required String startDate,   // 'YYYY-MM-DD'
    List<String> activeGames = const [],
    int totalRounds = 1,
    // Individual-play scoring, set ONCE for the tournament — every round and
    // every board reads from here. A cup posts the defaults and ignores them.
    String scoringMethod = 'stroke',   // stroke | stableford
    String handicapMode  = 'net',      // net | gross (no strokes-off field-wide)
    int    netPercent    = 100,
    int?   roundsToCount,              // null = every round counts
    int    miniSinglesCarvePct = 0,
  }) async {
    final data = await _post('/tournaments/', {
      'name'         : name,
      'start_date'   : startDate,
      'active_games' : activeGames,
      'total_rounds' : totalRounds,
      'scoring_method': scoringMethod,
      'handicap_mode' : handicapMode,
      'net_percent'   : netPercent,
      'rounds_to_count': roundsToCount,
      'mini_singles_carve_pct': miniSinglesCarvePct,
    });
    return Tournament.fromJson(data as Map<String, dynamic>);
  }

  // ---- Mini Singles Bracket (two-stage) --------------------------------

  Future<Map<String, dynamic>> getMiniSinglesSetup(int tournamentId) async =>
      Map<String, dynamic>.from(
          await _get('/tournaments/$tournamentId/mini-singles/setup/') as Map);

  Future<Map<String, dynamic>> postMiniSinglesSetup(
    int tournamentId, {
    String handicapMode = 'strokes_off',
    int    netPercent   = 100,
    required double day1EntryFee,
    required List<Map<String, dynamic>> day1Payouts,
    required List<Map<String, dynamic>> day2Payouts,
    String emptySeatRule = 'promote',
    required int carvePct,
  }) async {
    final data = await _post('/tournaments/$tournamentId/mini-singles/setup/', {
      'handicap_mode'  : handicapMode,
      'net_percent'    : netPercent,
      'day1_entry_fee' : day1EntryFee.toStringAsFixed(2),
      'day1_payouts'   : day1Payouts,
      'day2_payouts'   : day2Payouts,
      'empty_seat_rule': emptySeatRule,
      'carve_pct'      : carvePct,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// Switch the bracket off. A real delete rather than a flag — nothing
  /// downstream may assume a bracket that is off, and the carve-out goes with
  /// it.
  Future<void> deleteMiniSingles(int tournamentId) async {
    await _delete('/tournaments/$tournamentId/mini-singles/setup/');
  }

  Future<Map<String, dynamic>> getMiniSingles(int tournamentId) async =>
      Map<String, dynamic>.from(
          await _get('/tournaments/$tournamentId/mini-singles/') as Map);

  /// Fill the reserved champions' foursome from day 1. Idempotent.
  Future<Map<String, dynamic>> syncMiniSinglesDay2(int tournamentId) async =>
      Map<String, dynamic>.from(await _post(
          '/tournaments/$tournamentId/mini-singles/sync-day2/', {}) as Map);

  // ---- Flights ----------------------------------------------------------

  /// The current cut, the roster, and **what a cut would look like if taken
  /// now** — the preview is the point. A cut is frozen once taken, so seeing
  /// the split first is the difference between a decision and a discovery.
  ///
  /// `nFlights` and `unindexed` only steer the preview; neither writes.
  Future<Map<String, dynamic>> getFlights(
    int tournamentId, {
    int? nFlights,
    List<int>? unindexed,
  }) async {
    final q = <String>[];
    if (nFlights != null) q.add('n_flights=$nFlights');
    if (unindexed != null && unindexed.isNotEmpty) {
      q.add('unindexed=${unindexed.join(',')}');
    }
    final qs = q.isEmpty ? '' : '?${q.join('&')}';
    return Map<String, dynamic>.from(
        await _get('/tournaments/$tournamentId/flights/$qs') as Map);
  }

  /// Cut the field and FREEZE it. Re-running is a fresh cut, not a patch —
  /// equal sizing is a function of the whole field, so a late entry resizes
  /// everything.
  ///
  /// `unindexed` names the golfers whose entered index is a guess. They drop
  /// out of the sizing and go to the bottom flight, while the index they hold
  /// keeps giving them strokes.
  Future<Map<String, dynamic>> setFlights(
    int tournamentId, {
    required int nFlights,
    List<int> unindexed = const [],
  }) async =>
      Map<String, dynamic>.from(await _post(
          '/tournaments/$tournamentId/flights/',
          {'n_flights': nFlights, 'unindexed': unindexed}) as Map);

  /// Back to one board.
  Future<void> clearFlights(int tournamentId) async {
    await _delete('/tournaments/$tournamentId/flights/');
  }

  // ---- Day bet ----------------------------------------------------------
  // The final round's 18-hole side bet. Its defining rule is what it does
  // NOT charge: the championship money winners play it and appear on the
  // board, but cannot collect and get their entry back at settlement.
  //
  // The setup GET carries `eligible` / `reason`, the field size and the
  // CHAMPIONSHIP's payouts, so the screen can explain the floor — day-bet
  // 1st may not exceed the last paying championship place — without a
  // second fetch.

  Future<Map<String, dynamic>> getDayBetSetup(int roundId) async =>
      Map<String, dynamic>.from(
          await _get('/rounds/$roundId/day-bet/setup/') as Map);

  Future<Map<String, dynamic>> postDayBetSetup(
    int roundId, {
    required double entryFee,
    required List<Map<String, dynamic>> payouts,
  }) async {
    final data = await _post('/rounds/$roundId/day-bet/setup/', {
      'entry_fee': entryFee.toStringAsFixed(2),
      'payouts'  : payouts,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// Turn the day bet off — the event does not play one.
  ///
  /// An entry of 0 is a configured bet worth nothing, which still draws
  /// a board and a tab. This removes the SETTING; the day bet stores no
  /// results (standings derive from the round's scores), so nothing
  /// played is lost.
  Future<void> deleteDayBetSetup(int roundId) async {
    await _delete('/rounds/$roundId/day-bet/setup/');
  }

  Future<Map<String, dynamic>> getDayBet(int roundId) async =>
      Map<String, dynamic>.from(await _get('/rounds/$roundId/day-bet/') as Map);

  // ---- Tournament settlement -------------------------------------------

  Future<Map<String, dynamic>> getTournamentSettlement(int tournamentId) async =>
      Map<String, dynamic>.from(
          await _get('/tournaments/$tournamentId/settlement/') as Map);

  /// The golfer's side of settlement: itemised receipts, the field-summary
  /// text, and the send gate.
  ///
  /// The MESSAGE is composed on the server, not here — the receipt view and
  /// the text must not be able to disagree, so only one of them may build a
  /// string (receipt handoff, rule 1). `note` travels because it counts toward
  /// the segment total and appends to both payloads.
  Future<Map<String, dynamic>> getSettlementReceipt(
    int tournamentId, {
    String note = '',
  }) async {
    final q = note.isEmpty ? '' : '?note=${Uri.encodeQueryComponent(note)}';
    return Map<String, dynamic>.from(
        await _get('/tournaments/$tournamentId/settlement/receipt/$q') as Map);
  }

  /// Record that a receipt actually left the app.
  ///
  /// Nothing is sent from here — the field summary goes out through the
  /// phone's own share sheet, from the TD's number, which is the same
  /// user-initiated route the invite flow uses. This is what lets the receipt
  /// say "Texted 6:12 PM to 14 golfers" and offer Resend (rule 8).
  Future<Map<String, dynamic>> recordSettlementSend(
    int tournamentId, {
    required String mode,
    required int recipients,
  }) async =>
      Map<String, dynamic>.from(await _post(
        '/tournaments/$tournamentId/settlement/receipt/',
        {'mode': mode, 'recipients': recipients},
      ) as Map);

  /// The casual-round receipt. A different document from the tournament one:
  /// no pot and no TD holding money, so the sentence that matters is not the
  /// net but "Ben owes you $12".
  ///
  /// Returns null when the round has nothing nettable — a round with no money
  /// in it has no receipt, and an empty one would be worse than saying so.
  Future<Map<String, dynamic>?> getRoundReceipt(
    int roundId, {
    String note = '',
  }) async {
    final q = note.isEmpty ? '' : '?note=${Uri.encodeQueryComponent(note)}';
    try {
      return Map<String, dynamic>.from(
          await _get('/rounds/$roundId/settlement/receipt/$q') as Map);
    } on ApiException catch (e) {
      // 404 is the honest answer for a round with no money in it, not a
      // failure — the caller shows nothing rather than an error.
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Record that a receipt left the app. [playerId] names the golfer a
  /// `personal` send went to — the server requires it for that mode, so the
  /// stamp can say "sent to Ben" rather than only "a send happened".
  Future<Map<String, dynamic>> recordRoundSettlementSend(
    int roundId, {
    required String mode,
    required int recipients,
    int? playerId,
  }) async =>
      Map<String, dynamic>.from(await _post(
        '/rounds/$roundId/settlement/receipt/',
        {
          'mode': mode,
          'recipients': recipients,
          if (playerId != null) 'player_id': playerId,
        },
      ) as Map);

  // ---- Sequoya 3s ----

  Future<SequoyaThreesSummary> getSequoyaThrees(int foursomeId) async =>
      SequoyaThreesSummary.fromJson(Map<String, dynamic>.from(
          await _get('/foursomes/$foursomeId/sequoya-threes/') as Map));

  /// Only MATCH 1's pairing is sent — matches 2 and 3 are the other two splits
  /// and 4-6 repeat them, so there is nothing else to choose.
  Future<SequoyaThreesSummary> postSequoyaThreesSetup(
    int foursomeId, {
    required List<int> side1PlayerIds,
    required String handicapMode,
    int netPercent = 100,
    required String betAmount,
    required String pressMode,
  }) async =>
      SequoyaThreesSummary.fromJson(Map<String, dynamic>.from(
          await _post('/foursomes/$foursomeId/sequoya-threes/setup/', {
            'side1_player_ids': side1PlayerIds,
            'handicap_mode'   : handicapMode,
            'net_percent'     : netPercent,
            'bet_amount'      : betAmount,
            'press_mode'      : pressMode,
          }) as Map));

  /// Call a press by hand. It opens on the hole AFTER the call.
  ///
  /// The hole's card comes back beside the summary: calling a press is the
  /// other thing that changes what that hole's tray reads, so a second
  /// request for it would leave the button up after it was pressed.
  Future<({SequoyaThreesSummary summary, SequoyaHoleCard? hole})>
      postSequoyaThreesPress(
    int foursomeId, {
    required int matchIndex,
    required int side,
    required int currentHole,
    int? calledById,
  }) async {
    final map = Map<String, dynamic>.from(
        await _post('/foursomes/$foursomeId/sequoya-threes/press/', {
          'match_index' : matchIndex,
          'side'        : side,
          'current_hole': currentHole,
          if (calledById != null) 'called_by_id': calledById,
        }) as Map);
    final card = map['sequoya_hole'];
    return (
      summary: SequoyaThreesSummary.fromJson(map),
      hole: card is Map && card.isNotEmpty
          ? SequoyaHoleCard.fromJson(card.cast<String, dynamic>())
          : null,
    );
  }

  /// GET /api/foursomes/{id}/sequoya-threes/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `sequoya_hole`, and so does calling a press.
  Future<SequoyaHoleCard?> getSequoyaHoleCard(int foursomeId, int hole) async {
    final data =
        await _get('/foursomes/$foursomeId/sequoya-threes/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return SequoyaHoleCard.fromJson(map);
  }

  /// Take back a hand-called press. A POST, not a DELETE, because the caller
  /// needs the recomputed summary back.
  Future<SequoyaThreesSummary> postSequoyaThreesPressRemove(
    int foursomeId, {
    required int matchIndex,
  }) async =>
      SequoyaThreesSummary.fromJson(Map<String, dynamic>.from(
          await _post('/foursomes/$foursomeId/sequoya-threes/press/remove/', {
            'match_index': matchIndex,
          }) as Map));

  Future<SequoyaSettlement> getSequoyaThreesSettlement(int foursomeId) async =>
      SequoyaSettlement.fromJson(Map<String, dynamic>.from(
          await _get('/foursomes/$foursomeId/sequoya-threes/settlement/')
              as Map));

  Future<void> deleteTournament(int id) async {
    await _delete('/tournaments/$id/');
  }

  Future<Map<String, dynamic>> getTournamentLeaderboard(int tournamentId, {int? roundId}) async {
    final query = roundId != null ? '?round_id=$roundId' : '';
    final data = await _get('/tournaments/$tournamentId/leaderboard/$query');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> getTournamentCupStandings(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/cup-standings/');
    return Map<String, dynamic>.from(data as Map);
  }

  /// Live cup standings for a specific round (Irish Rumble + Nassau + Singles).
  Future<Map<String, dynamic>> getCupRoundLiveSummary(int roundId) async {
    final data = await _get('/rounds/$roundId/cup-live/');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<LowNetChampionshipSetup> getTournamentLowNetSetup(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/low-net/setup/');
    return LowNetChampionshipSetup.fromJson(data as Map<String, dynamic>);
  }

  Future<LowNetChampionshipSetup> postTournamentLowNetSetup(
      int tournamentId, LowNetChampionshipSetup setup) async {
    final data = await _post(
        '/tournaments/$tournamentId/low-net/setup/', setup.toJson());
    return LowNetChampionshipSetup.fromJson(data as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getTournamentStablefordSetup(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/stableford/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> postTournamentStablefordSetup(
    int tournamentId, {
    required String                     handicapMode,
    required int                        netPercent,
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
    required Map<String, int>           pointsTable,
  }) async {
    final data = await _post('/tournaments/$tournamentId/stableford/setup/', {
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'entry_fee'    : entryFee.toStringAsFixed(2),
      'payouts'      : payouts,
      'pts_albatross': pointsTable['albatross'],
      'pts_eagle'    : pointsTable['eagle'],
      'pts_birdie'   : pointsTable['birdie'],
      'pts_par'      : pointsTable['par'],
      'pts_bogey'    : pointsTable['bogey'],
      'pts_double'   : pointsTable['double'],
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> postTournamentTiltSetup(
    int tournamentId, {
    required String                     handicapMode,
    required int                        netPercent,
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
  }) async {
    final data = await _post('/tournaments/$tournamentId/tilt/setup/', {
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'entry_fee'    : entryFee.toStringAsFixed(2),
      'payouts'      : payouts,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> getTournamentTiltSetup(int tournamentId) async =>
      Map<String, dynamic>.from(
          await _get('/tournaments/$tournamentId/tilt/setup/') as Map);

  // ---- Oakmont SWAT (main tournament game) ----

  /// The Teams screen's deal. With [teams] it is the TD's own arrangement,
  /// checked and named; without, the snake order. Never writes.
  Future<Map<String, dynamic>> swatPreview(
    List<int> playerIds, {
    bool allowFivesomes = false,
    List<List<int>>? teams,
  }) async {
    final data = await _post('/swat/teams/preview/', {
      'player_ids'      : playerIds,
      'allow_fivesomes' : allowFivesomes,
      if (teams != null) 'teams': teams,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> getSwatSetup(int roundId) async {
    final data = await _get('/rounds/$roundId/swat/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> postSwatSetup(
    int roundId, {required double stake, required bool allowFivesomes}) async {
    final data = await _post('/rounds/$roundId/swat/setup/', {
      'stake': stake, 'allow_fivesomes': allowFivesomes});
    return Map<String, dynamic>.from(data as Map);
  }

  /// Writes the teams as the round's groups and draws the phantom order.
  /// Refused once a score is posted.
  Future<Map<String, dynamic>> postSwatTeams(
    int roundId, {
    required List<List<int>> teams,
    required Map<int, int>   tees,
  }) async {
    final data = await _post('/rounds/$roundId/swat/teams/', {
      'teams': teams,
      'tees' : {for (final e in tees.entries) '${e.key}': e.value},
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// The SWAT tray's card for one hole of this team's group.
  Future<Map<String, dynamic>> getSwatHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/swat/hole/$hole/');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> getSwat(int roundId) async {
    final data = await _get('/rounds/$roundId/swat/');
    return Map<String, dynamic>.from(data as Map);
  }

  // ---- 40 Balls (tournament group game) ----

  /// The TD's settings plus each group's derived budget. There is no ball plan
  /// to fetch: the counts are the group's, picked hole by hole.
  Future<Map<String, dynamic>> getFortyBallsSetup(int roundId) async {
    final data = await _get('/rounds/$roundId/forty-balls/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  /// Saving this turns Irish Rumble and Better Ball OFF for the round — the
  /// server does it, because the rule is about the round rather than about
  /// this screen.
  Future<Map<String, dynamic>> postFortyBallsSetup(
    int roundId, {
    required String                     handicapMode,
    required int                        netPercent,
    required bool                       netMaxDoubleBogey,
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
    /// Which groups are playing. **`[]` is the whole field; OMIT it to leave
    /// the pool alone** — the server reads an absent list as "unchanged", so
    /// a caller that has no opinion must not send one.
    List<int>?                          groupIds,
  }) async {
    final data = await _post('/rounds/$roundId/forty-balls/setup/', {
      'handicap_mode'        : handicapMode,
      'net_percent'          : netPercent,
      'net_max_double_bogey' : netMaxDoubleBogey,
      'entry_fee'            : entryFee.toStringAsFixed(2),
      'payouts'              : payouts,
      if (groupIds != null) 'group_ids': groupIds,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<FortyBallsSummary> getFortyBalls(int roundId) async {
    final data = await _get('/rounds/$roundId/forty-balls/');
    return FortyBallsSummary.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// The picker's state for one hole, and the group's card.
  Future<FortyBallsHoleState> getFortyBallsHole(
      int foursomeId, int hole) async {
    final data = await _get(
        '/foursomes/$foursomeId/forty-balls/count/?hole=$hole');
    return FortyBallsHoleState.fromJson(
        Map<String, dynamic>.from(data as Map));
  }

  /// Record the group's pick. Throws on 409 — the hole is not fully scored, is
  /// settled, or the group is out; the caller re-reads rather than re-prompts.
  Future<FortyBallsHoleState> postFortyBallsCount(
      int foursomeId, int hole, int count) async {
    final data = await _post('/foursomes/$foursomeId/forty-balls/count/', {
      'hole_number': hole,
      'count'      : count,
    });
    return FortyBallsHoleState.fromJson(
        Map<String, dynamic>.from(data as Map));
  }

  // ---- Road Trip (tournament shape: best m of n, two titles) ----

  /// The trip's own settings. `total_rounds` / `rounds_to_count` come back
  /// with them but belong to the TOURNAMENT and are set with the rest of the
  /// event — n and m are the tournament's whether or not it is a trip.
  Future<Map<String, dynamic>> getRoadTripSetup(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/road-trip/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> postRoadTripSetup(
    int tournamentId, {
    required bool   netOn,
    required bool   grossOn,
    required String handicapMode,        // 'locked' | 'updated'
    required bool   netMaxDoubleBogey,
    required bool   grossMaxDoubleBogey,
  }) async {
    final data = await _post('/tournaments/$tournamentId/road-trip/setup/', {
      'net_on'                : netOn,
      'gross_on'              : grossOn,
      'handicap_mode'         : handicapMode,
      'net_max_double_bogey'  : netMaxDoubleBogey,
      'gross_max_double_bogey': grossMaxDoubleBogey,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// Turn the FORMAT off. Turning one TITLE off is a POST — the server
  /// refuses the state where neither is on.
  Future<void> deleteRoadTripSetup(int tournamentId) =>
      _delete('/tournaments/$tournamentId/road-trip/setup/');

  /// The trip's golfers, what each plays off, and where an adjustment would
  /// start. The server decides that round — a client that drew its screen a
  /// hole ago would name the wrong one.
  Future<Map<String, dynamic>> getRoadTripHandicaps(int tournamentId) async {
    final data =
        await _get('/tournaments/$tournamentId/road-trip/handicaps/');
    return Map<String, dynamic>.from(data as Map);
  }

  /// Adjust one golfer's index from the next unplayed round. The reason is
  /// required and is shown to the group.
  Future<Map<String, dynamic>> adjustRoadTripIndex(
    int tournamentId, {
    required int    playerId,
    required double handicapIndex,
    required String reason,
  }) async {
    final data = await _post(
        '/tournaments/$tournamentId/road-trip/handicaps/', {
      'player_id'     : playerId,
      'handicap_index': handicapIndex,
      'reason'        : reason,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> getRoadTrip(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/road-trip/');
    return Map<String, dynamic>.from(data as Map);
  }

  /// Set a round's FIELD games — the organiser's, as against a group's own.
  /// 409 once the round is complete: those results have been read.
  Future<Map<String, dynamic>> setRoundFieldGames(
      int roundId, List<String> games) async {
    final data = await _post('/rounds/$roundId/field-games/', {'games': games});
    return Map<String, dynamic>.from(data as Map);
  }

  // ---- Dream Round (tournament, multi-round side game) ----

  /// The TD's two pools, plus the availability gate and the round list the
  /// setup screen draws. `available` / `unavailable_reason` come from the
  /// server so the rule lives in ONE place — the client states the reason, it
  /// does not derive it.
  Future<Map<String, dynamic>> getDreamRoundSetup(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/dream-round/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> postDreamRoundSetup(
    int tournamentId, {
    required bool                       grossOn,
    required bool                       netOn,
    required double                     grossEntryFee,
    required List<Map<String, dynamic>> grossPayouts,
    required double                     netEntryFee,
    required List<Map<String, dynamic>> netPayouts,
  }) async {
    final data = await _post('/tournaments/$tournamentId/dream-round/setup/', {
      'gross_on'       : grossOn,
      'net_on'         : netOn,
      'gross_entry_fee': grossEntryFee.toStringAsFixed(2),
      'gross_payouts'  : grossPayouts,
      'net_entry_fee'  : netEntryFee.toStringAsFixed(2),
      'net_payouts'    : netPayouts,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// Turn the GAME off. Turning one POOL off is a POST — the server refuses
  /// the state where neither is on.
  Future<void> deleteDreamRoundSetup(int tournamentId) =>
      _delete('/tournaments/$tournamentId/dream-round/setup/');

  Future<DreamRoundSummary> getDreamRound(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/dream-round/');
    return DreamRoundSummary.fromJson(Map<String, dynamic>.from(data as Map));
  }

  // ---- Rounds ----

  Future<Round> getRound(int id) async {
    final data = await _get('/rounds/$id/');
    return Round.fromJson(data as Map<String, dynamic>);
  }

  /// Add a side game to a casual round from the hub (e.g. agreed at the tee
  /// box). Appends [game] to active_games and returns the updated round.
  Future<Round> addSideGame(int roundId, String game) async {
    final data = await _post('/rounds/$roundId/side-games/', {'game': game});
    return Round.fromJson(data as Map<String, dynamic>);
  }

  /// Casual rounds the authenticated user is part of.
  /// [status] is 'in_progress' (default) or 'complete'.
  Future<List<CasualRoundSummary>> getCasualRounds({
    String status = 'in_progress',
  }) async {
    final data = await _get('/rounds/casual/?status=$status');
    return (data as List)
        .map((r) => CasualRoundSummary.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// Read-only cross-account history: rounds in OTHER accounts a friend added
  /// your (phone-matched) player to. [status] optional ('' = all).
  Future<List<SharedRoundSummary>> getSharedRounds({String status = ''}) async {
    final q = status.isEmpty ? '' : '?status=$status';
    final data = await _get('/rounds/shared-with-me/$q');
    return (data as List)
        .map((r) => SharedRoundSummary.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// Rounds (in other accounts) a TD designated me to score (Friends Phase 2b).
  Future<List<ScoringRound>> getScoringForMe() async {
    final data = await _get('/rounds/scoring-for-me/');
    return (data as List)
        .map((r) => ScoringRound.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  // ---- Round message feed (chat + server events) ----

  /// Fetch the round's message thread. Pass [since] (the highest message id you
  /// already have) for an incremental catch-up; omit/0 for the full thread.
  /// Returns the page plus the caller's unread count and own player id.
  Future<RoundMessagesResult> getMessages(int roundId, {int since = 0}) async {
    final q = since > 0 ? '?since=$since' : '';
    final data = await _get('/rounds/$roundId/messages/$q');
    return RoundMessagesResult.fromJson((data as Map).cast<String, dynamic>());
  }

  /// Post a human chat message to the round thread. Returns the created message
  /// (the server also auto-advances the poster's read marker).
  Future<ChatMessage> postMessage(int roundId, String body) async {
    final data = await _post('/rounds/$roundId/messages/', {'body': body});
    return ChatMessage.fromJson((data as Map).cast<String, dynamic>());
  }

  /// Advance the caller's read marker to [lastSeenId]; returns the new unread
  /// count.
  Future<int> markMessagesRead(int roundId, int lastSeenId) async {
    final data = await _post(
        '/rounds/$roundId/messages/read/', {'last_seen_id': lastSeenId});
    return (data as Map)['unread'] as int? ?? 0;
  }

  /// Support staff only: resolve a round by watch token, /watch/ URL, or numeric
  /// id for READ-ONLY review. Returns a summary {round_id, account_name, …};
  /// the lookup is audited server-side. Throws on 403 (not support) / 404.
  Future<Map<String, dynamic>> supportLookupRound(String query) async {
    final data = await _get(
        '/support/round/?q=${Uri.encodeQueryComponent(query.trim())}');
    return (data as Map).cast<String, dynamic>();
  }

  /// Multi-foursome rounds (tournaments / multi-group skins) in OTHER accounts
  /// that a friend/TD added me to — I can open these to score my own group and
  /// read the whole-field leaderboard (no scorer designation needed).
  /// The home screen's "Your last 5 rounds" card.
  Future<Map<String, dynamic>> getHomeStats({int rotate = 0}) async {
    final data = await _get('/home/stats/?n=$rotate');
    return (data as Map).cast<String, dynamic>();
  }

  /// Your stats. [window] is '20', 'year' or 'all'; [include] is 'casual',
  /// 'tournament' or 'all'.
  Future<Map<String, dynamic>> getPlayerStats(
      {String window = '20', int? courseId, String? game,
      String include = 'casual'}) async {
    final q = ['window=$window', if (courseId != null) 'course=$courseId',
        if (game != null) 'game=$game', 'include=$include'].join('&');
    final data = await _get('/stats/?$q');
    return (data as Map).cast<String, dynamic>();
  }

  /// "On Halved since 2025 · 41 rounds".
  Future<Map<String, dynamic>> getProfileSummary() async {
    final data = await _get('/profile/summary/');
    return (data as Map).cast<String, dynamic>();
  }

  Future<List<ScoringRound>> getPlayingForMe() async {
    final data = await _get('/rounds/playing-for-me/');
    return (data as List)
        .map((r) => ScoringRound.fromJson(r as Map<String, dynamic>))
        .toList();
  }

  /// Called when I open a shared round: idempotently mirrors it into my account
  /// (participant → TD + course; watcher → the person who invited me). Safe to
  /// call on every open.
  Future<void> joinRound(int roundId) async {
    await _post('/rounds/$roundId/join/', {});
  }

  /// Called when I open a shared tournament I'm watching — adds the person who
  /// invited me to My Golfers. Idempotent.
  Future<void> joinTournament(int tournamentId) async {
    await _post('/tournaments/$tournamentId/join/', {});
  }

  /// Register this device's push (FCM) token for the current user.
  Future<void> registerDevice(String token, String platform) async {
    await _post('/devices/register/', {'token': token, 'platform': platform});
  }

  /// Drop this device's push token (on logout).
  Future<void> unregisterDevice(String token) async {
    await _post('/devices/unregister/', {'token': token});
  }

  /// Look up a registered Halved member by phone number. Exact match on the
  /// full number, and it finds members who have switched name search off —
  /// knowing the number is its own proof of connection.
  /// Returns {found, name, short_name, sex, handicap_index}.
  Future<Map<String, dynamic>> lookupHalvedUser(String phone) async {
    final data = await _get(
        '/halved-users/lookup/?phone=${Uri.encodeQueryComponent(phone)}');
    return (data as Map).cast<String, dynamic>();
  }

  /// Search Halved members by name — the "On Halved" group of the add-player
  /// sheet. Server-side rules worth knowing about here: fewer than 3 characters
  /// returns empty with a `detail` message, results are capped at 10, members
  /// who opted out of name search are omitted, and anyone already in My Golfers
  /// is filtered out (the caller shows those from its own roster instead).
  ///
  /// Each row: {name, short_name, sex, handicap_index, location}. `location` is
  /// a coarse "City, ST" from the member's home course, blank when unset.
  /// Phone numbers are never returned.
  Future<List<Map<String, dynamic>>> searchHalvedUsersByName(
      String query) async {
    final data = await _get(
        '/halved-users/lookup/?name=${Uri.encodeQueryComponent(query)}');
    final results = (data as Map)['results'] as List? ?? const [];
    return results
        .map((r) => (r as Map).cast<String, dynamic>())
        .toList();
  }

  /// Copy a member found by name search into My Golfers.
  ///
  /// The server does the copy because it has to carry across the member's phone
  /// — the key that makes their handicap authoritative, lights the Halved
  /// badge, and stops them showing up in future searches — without handing that
  /// number to us. Idempotent: adding someone already in the roster returns the
  /// existing golfer.
  Future<PlayerProfile> addHalvedUserToRoster(int id) async {
    final data = await _post('/halved-users/add-to-roster/', {'id': id});
    return PlayerProfile.fromJson((data as Map).cast<String, dynamic>());
  }

  /// Flip this user's "findable by name" setting. Phone lookup is unaffected.
  Future<bool> setDiscoverableByName(bool value) async {
    final data = await _patch('/auth/me/', {'discoverable_by_name': value});
    return ((data as Map)['discoverable_by_name'] as bool?) ?? value;
  }

  /// My Golfers eligible to invite as watchers of a round/tournament —
  /// excludes anyone already playing in it.
  Future<List<PlayerProfile>> getRoundWatcherCandidates(int roundId) async {
    final data = await _get('/rounds/$roundId/watcher-candidates/');
    return (data as List)
        .map((p) => PlayerProfile.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  Future<List<PlayerProfile>> getTournamentWatcherCandidates(
      int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/watcher-candidates/');
    return (data as List)
        .map((p) => PlayerProfile.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  /// Invite a non-playing watcher to a round (by roster golfer or raw phone).
  /// Returns the response, incl. `is_on_app` — true when the watcher already
  /// has Halved (so the caller can skip the download-link share for them).
  Future<Map<String, dynamic>> addRoundWatcher(int roundId,
      {int? playerId, String? phone, String? name}) async {
    final data = await _post('/rounds/$roundId/watchers/', {
      if (playerId != null) 'player_id': playerId,
      if (phone != null) 'phone': phone,
      if (name != null && name.isNotEmpty) 'name': name,
    });
    return (data as Map).cast<String, dynamic>();
  }

  /// Invite a non-playing watcher to a whole tournament. Returns the response
  /// (incl. `is_on_app`).
  Future<Map<String, dynamic>> addTournamentWatcher(int tournamentId,
      {int? playerId, String? phone, String? name}) async {
    final data = await _post('/tournaments/$tournamentId/watchers/', {
      if (playerId != null) 'player_id': playerId,
      if (phone != null) 'phone': phone,
      if (name != null && name.isNotEmpty) 'name': name,
    });
    return (data as Map).cast<String, dynamic>();
  }

  /// TD designates (or clears) a foursome member as its scorer.
  Future<void> setFoursomeScorer(int foursomeId, int playerId,
      {bool isScorer = true}) async {
    await _post('/foursomes/$foursomeId/scorer/',
        {'player_id': playerId, 'is_scorer': isScorer});
  }

  /// The TD marks a group as scoring on PAPER — it will enter nothing of its
  /// own and he transcribes the card. Own-account only, server-side.
  Future<void> setPaperCard(int foursomeId, bool on) async {
    await _post('/foursomes/$foursomeId/paper-card/', {'paper_card': on});
  }

  /// A whole paper scorecard in ONE request.
  ///
  /// `rows` are flat (player, hole, gross) triples, because a PARTIAL card is
  /// the normal case here: transcribing for a skins pool means entering the
  /// pool's golfers and leaving their partners alone. The server writes them
  /// through the same writer the per-hole endpoint uses and recalculates once
  /// at the end, which is the whole reason this is not eighteen posts.
  Future<Map<String, dynamic>> postFoursomeCard(
      int foursomeId, List<Map<String, int?>> rows) async {
    final data = await _post('/foursomes/$foursomeId/card/', {'scores': rows});
    return (data as Map).cast<String, dynamic>();
  }

  /// Permanently delete a casual round.  Only the creator may call this;
  /// the server returns 403 for anyone else.
  Future<void> deleteCasualRound(int roundId) async {
    final uri = Uri.parse('${Config.baseUrl}/rounds/$roundId/');
    try {
      final res = await http.delete(uri, headers: _headers).timeout(_timeout);
      if (res.statusCode == 204) return;
      _handle(res); // throws ApiException for non-2xx
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const NetworkException('Server is taking too long to respond. Please try again.');
    } on SocketException {
      throw const NetworkException('No connection. Check your network.');
    } catch (e) {
      throw NetworkException('Unexpected error: $e');
    }
  }

  Future<List<CourseInfo>> getCourses() async {
    final data = await _get('/courses/');
    return (data as List)
        .map((c) => CourseInfo.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  /// The 18-hole course that plays this NINE-hole one twice — created on the
  /// first ask and reused after. The server refuses a course that is not a
  /// nine-hole one.
  Future<CourseInfo> doubleCourse(int courseId) async {
    final data = await _post('/courses/$courseId/doubled/', {});
    return CourseInfo.fromJson(data as Map<String, dynamic>);
  }

  /// The account's most recently played distinct courses (up to 3, newest
  /// first). Drives the course picker's recents quick-pick. Empty for a brand
  /// new account with no rounds.
  /// The course finder's Recents: five at most, newest first, home course
  /// included and flagged, each with its last date and tees.
  /// Finished rounds shared with each golfer in the account — the Add players
  /// screen's regulars and its *played once* line. Empty for a new account.
  Future<Map<int, SharedRounds>> getRegulars() async {
    final data = await _get('/players/regulars/');
    final out = <int, SharedRounds>{};
    for (final g in ((data as Map)['golfers'] as List? ?? const [])) {
      final m = (g as Map).cast<String, dynamic>();
      final id = m['player_id'];
      if (id is! int) continue;
      out[id] = SharedRounds((m['rounds'] as num?)?.toInt() ?? 0,
          DateTime.tryParse(m['last_played'] as String? ?? ''));
    }
    return out;
  }

  /// The primary game of each finished casual round this golfer played,
  /// newest first. Drives the game guess on New Round.
  Future<List<GameHistoryEntry>> getGameHistory() async {
    final data = await _get('/rounds/game-history/');
    return ((data as Map)['games'] as List)
        .map((g) => GameHistoryEntry.fromJson(g as Map<String, dynamic>))
        .where((g) => g.game.isNotEmpty)
        .toList();
  }

  Future<List<RecentPlay>> getRecentPlays() async {
    final data = await _get('/courses/recent-plays/');
    return (data as List)
        .map((c) => RecentPlay.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  Future<List<CourseInfo>> getRecentCourses() async {
    final data = await _get('/courses/recent/');
    return (data as List)
        .map((c) => CourseInfo.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  /// Search the shared course catalog (deduped across accounts). Fast + free —
  /// no GolfCourseAPI call. Includes courses any account has imported.
  Future<List<CatalogCourse>> searchCatalog(String query) async {
    final data = await _get(
      '/catalog/courses/?q=${Uri.encodeComponent(query)}',
    );
    final list = (data as Map<String, dynamic>)['courses'] as List? ?? [];
    return list
        .map((c) => CatalogCourse.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  /// Copy-on-add: clone a catalog course into the caller's account (no API
  /// call). Returns the account's own CourseInfo (idempotent).
  Future<CourseInfo> addCatalogCourse(int catalogId) async {
    final data = await _post('/catalog/courses/$catalogId/add/', {});
    final m = data as Map<String, dynamic>;
    return CourseInfo.fromJson(m['course'] as Map<String, dynamic>);
  }

  /// Unified one-box course search: merges the account's own courses, the
  /// shared catalog, and a live GolfCourseAPI search into one deduped list.
  /// Best-effort on the API side — local results still return if it's down.
  /// Unified course search.
  ///
  /// Returns whether the course database answered as well as the hits,
  /// because a failure there SHORTENS the list and otherwise says nothing —
  /// which reads as "your course is not in there" rather than "we could not
  /// ask". `ApiClient` is const, so this cannot be stashed on the client.
  /// Courses near a position, nearest first — `?near=me`.
  ///
  /// **The coordinates are rounded to two decimal places here**, by
  /// `coarsenForPrivacy`, and the server rounds again. Two decimals is about
  /// 1.1 km and the number is a privacy decision: Apple reads three or more
  /// decimal places as *Precise Location*, so sending more would contradict
  /// the Coarse declaration whatever accuracy iOS granted. See
  /// `docs/location-permission.md`.
  ///
  /// Not a `CourseSearchResult`: the near search has no `upstream` flag to
  /// report, and a degraded proximity result is reported by the list being
  /// short rather than by a banner.
  Future<List<CourseHit>> findCoursesNear(double lat, double lng,
      {int radiusMiles = 25}) async {
    final data = await _get('/courses/find/?near=me'
        '&lat=${coarsenForPrivacy(lat)}'
        '&lng=${coarsenForPrivacy(lng)}'
        '&radius=$radiusMiles');
    final list = (data as Map<String, dynamic>)['courses'] as List? ?? [];
    return list
        .map((c) => CourseHit.fromJson(c as Map<String, dynamic>))
        .toList();
  }

  Future<CourseSearchResult> findCourses(String query) async {
    final data = await _get(
      '/courses/find/?q=${Uri.encodeComponent(query)}',
    );
    final map  = data as Map<String, dynamic>;
    final list = map['courses'] as List? ?? [];
    return CourseSearchResult(
      hits: list
          .map((c) => CourseHit.fromJson(c as Map<String, dynamic>))
          .toList(),
      // Absent on an older server, which means it never failed loudly —
      // treat that as fine rather than warning on every search.
      localOnly: map['upstream'] == 'unavailable',
    );
  }

  /// Import an api-sourced search hit (fetches its tees from GolfCourseAPI,
  /// upserts the shared catalog, clones into the account) and return the
  /// account's own CourseInfo.
  Future<CourseInfo> importApiCourse(String golfApiId) async {
    // GolfCourseAPI ids are NOT always numeric — some are alphanumeric slugs
    // (e.g. California GC is '1z16d412').  Pass the id through as-is; parsing it
    // to an int threw a FormatException before the request even left the app,
    // which surfaced as the useless generic "couldn't add that course".
    final res = await importCourse(golfApiId);
    return CourseInfo.fromJson(res['course'] as Map<String, dynamic>);
  }

  Future<CourseInfo> getCourse(int id) async {
    final data = await _get('/courses/$id/');
    return CourseInfo.fromJson(data as Map<String, dynamic>);
  }

  /// DELETE /api/courses/{id}/.  Admin-only.  Cascades to the course's
  /// tees; returns 400 if any tee has been used in a round (the
  /// FoursomeMembership FK is PROTECT).  Surface the API's `detail`
  /// to the user.
  Future<void> deleteCourse(int id) async {
    await _delete('/courses/$id/');
  }

  /// DELETE /api/tees/{id}/.  Admin-only.  Same PROTECT story as
  /// deleteCourse — surface the `detail` on 400.
  Future<void> deleteTee(int id) async {
    await _delete('/tees/$id/');
  }

  /// GET /api/tees/{id}/.  Returns full tee data including the
  /// 18-hole JSON blob — used by the per-tee edit screen.
  Future<TeeInfo> getTee(int id) async {
    final data = await _get('/tees/$id/');
    return TeeInfo.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/courses/{courseId}/tees/paste/.  Admin-only.  Adds
  /// a new tee or updates one in place (matched by name, CI).  Use
  /// [dryRun] to fetch a preview without persisting.
  Future<Map<String, dynamic>> pasteTee({
    required int    courseId,
    required String name,
    required int    slope,
    required double courseRating,
    String? sex,
    required String paste,
    bool    dryRun = false,
  }) async {
    final data = await _post('/courses/$courseId/tees/paste/', {
      'name':          name,
      'slope':         slope,
      'course_rating': courseRating,
      'sex':           sex,
      'paste':         paste,
      'dry_run':       dryRun,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// POST /api/courses/paste/.  Admin-only.
  ///
  /// Either creates a new course (pass `name`) or re-rates an
  /// existing one (pass `replaceCourseId`) from a pasted scorecard
  /// blob.  Set `dryRun: true` to get back the parsed structure
  /// without persisting — used to populate a preview step.
  ///
  /// On parse errors the API returns 400 with `{paste: [...]}`;
  /// surface those as inline field errors.
  Future<Map<String, dynamic>> pasteCourse({
    String? name,
    int?    replaceCourseId,
    required String paste,
    bool    dryRun = false,
  }) async {
    assert(name != null || replaceCourseId != null,
        'pasteCourse needs either name (create) or replaceCourseId (update).');
    final body = <String, dynamic>{
      'paste':   paste,
      'dry_run': dryRun,
      if (name != null) 'name': name,
      if (replaceCourseId != null) 'replace_course_id': replaceCourseId,
    };
    final data = await _post('/courses/paste/', body);
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Round> createRound({
    int? tournamentId,
    required int courseId,
    required String date,          // 'YYYY-MM-DD'
    List<String> activeGames = const [],
    String? primaryGame,
    Map<String, double> gamePointValues = const {},
    Map<String, int>    cupGroupCounts  = const {},
    int roundNumber = 1,
    String handicapMode = 'net',
    int netPercent = 100,
    bool netMaxDoubleBogey = true,
    int numHoles = 18,
    int startingHole = 1,
  }) async {
    final data = await _post('/rounds/', {
      'course_id'          : courseId,
      'date'               : date,
      'active_games'       : activeGames,
      if (primaryGame != null) 'primary_game': primaryGame,
      'round_number'       : roundNumber,
      'handicap_mode'      : handicapMode,
      'net_percent'        : netPercent,
      'net_max_double_bogey': netMaxDoubleBogey,
      'num_holes'          : numHoles,
      'starting_hole'      : startingHole,
      if (gamePointValues.isNotEmpty) 'game_point_values': gamePointValues,
      if (cupGroupCounts.isNotEmpty)  'cup_group_counts' : cupGroupCounts,
      if (tournamentId != null) 'tournament_id': tournamentId,
    });
    return Round.fromJson(data as Map<String, dynamic>);
  }

  /// Partial update of a round.  Used by the game-setup screens (bet
  /// unit, net-double-bogey cap).  Adding more fields just means passing
  /// them in the map.
  Future<Round> updateRound(
    int roundId, {
    double? betUnit,
    bool?   netMaxDoubleBogey,
    List<String>? activeGames,
  }) async {
    final body = <String, dynamic>{};
    if (betUnit != null)            body['bet_unit'] = betUnit;
    if (netMaxDoubleBogey != null)  body['net_max_double_bogey'] = netMaxDoubleBogey;
    // Side games are per ROUND and often differ between rounds, so they have
    // to be changeable after the round exists — round 1's were previously set
    // once in the create wizard and then unreachable. `active_games` is
    // already writable on RoundSerializer, so this needed no server change.
    // An EMPTY list is a real value here (turn everything off), which is why
    // it is a nullable parameter rather than a default of `const []`.
    if (activeGames != null)        body['active_games'] = activeGames;
    final data = await _patch('/rounds/$roundId/', body);
    return Round.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/rounds/{id}/add-player/
  ///
  /// A golfer who turns up after the round was drawn. His OWN new group is
  /// always safe — it touches nothing that exists — which is why this works
  /// mid-round where a regroup does not. Omit [groupNumber] for that; pass
  /// one to put him on a card that has not teed off.
  Future<Round> addPlayerToRound(
    int roundId, {
    required int playerId,
    int? teeId,
    int? groupNumber,
  }) async {
    final data = await _post('/rounds/$roundId/add-player/', {
      'player_id': playerId,
      if (teeId != null) 'tee_id': teeId,
      if (groupNumber != null) 'group_number': groupNumber,
    });
    return Round.fromJson(data as Map<String, dynamic>);
  }

  Future<Round> setupRound(
    int roundId, {
    /// Each entry: {"player_id": int, "tee_id": int}.  Add an optional
    /// "group_number": int per entry to force explicit foursome
    /// composition (backend takes the explicit-groups path when ANY
    /// entry carries the field — must be present on ALL of them then).
    required List<Map<String, int>> players,
    double handicapAllowance = 1.0,
    bool randomise = true,
    bool autoSetupGames = false,
    List<String> activeGames = const [],
  }) async {
    final body = <String, dynamic>{
      'players'            : players,
      'handicap_allowance' : handicapAllowance,
      'randomise'          : randomise,
      'auto_setup_games'   : autoSetupGames,
    };
    if (activeGames.isNotEmpty) body['active_games'] = activeGames;
    final data = await _post('/rounds/$roundId/setup/', body);
    return Round.fromJson(data as Map<String, dynamic>);
  }

  /// [force] closes a multi-group round the field has not finished.
  ///
  /// TD only, and the server decides that — a scorer passing it gets the
  /// ordinary wait, which is the hazard the wait exists for. Read
  /// `canForceComplete` off the response before offering it.
  Future<Leaderboard> completeRound(int roundId, {bool force = false}) async {
    final data = await _post('/rounds/$roundId/complete/',
        force ? {'force': true} : {});
    return Leaderboard.fromJson(data as Map<String, dynamic>);
  }

  /// The watch link and the sentence to text, for sharing with a GROUP.
  ///
  /// The URL comes from the SERVER because only `link.halved.golf` carries
  /// the iOS Associated Domains entitlement — a URL built from
  /// `Config.baseUrl` points at the API host, opens Safari and never the
  /// app. (That is what `_copyRoundLink` does, harmlessly, because it is
  /// pasted into another round and only the token is read.)
  Future<Map<String, dynamic>> getWatchLink({
    int? roundId,
    int? tournamentId,
  }) async {
    assert((roundId == null) != (tournamentId == null));
    final path = roundId != null
        ? '/rounds/$roundId/watch-link/'
        : '/tournaments/$tournamentId/watch-link/';
    final data = await _get(path);
    return Map<String, dynamic>.from(data as Map);
  }

  Future<void> reopenRound(int roundId) async {
    await _post('/rounds/$roundId/reopen/', {});
  }

  /// TD-only "no-show" tool — remove a real player from a foursome
  /// before scoring begins.  The backend reconfigures any Triple Cup
  /// game on the foursome (4→3 brings in the cross-foursome phantom;
  /// 3→2 swaps to F9/B9/Overall Nassau) and revalidates the donor
  /// pool for the rest of the round.  Throws on 4xx — the error body
  /// carries human-readable detail/errors for the UI to surface.
  Future<Map<String, dynamic>> removeFoursomePlayer(
    int foursomeId,
    int playerId,
  ) async {
    final data = await _post(
      '/foursomes/$foursomeId/remove-player/',
      {'player_id': playerId},
    );
    return data as Map<String, dynamic>;
  }

  /// Mid-round withdrawal ("can't continue").  Keeps the player and their
  /// posted scores; they're simply not expected on holes after [afterHole].
  /// [killNextHole] voids the hole the group abandoned at the withdrawal.
  /// [sixesAction] ('void' | 'solo') is only used when Sixes is active.
  Future<Map<String, dynamic>> withdrawPlayer(
    int foursomeId,
    int playerId,
    int afterHole, {
    bool killNextHole = false,
    String? sixesAction,
  }) async {
    final data = await _post(
      '/foursomes/$foursomeId/withdraw-player/',
      {
        'player_id'     : playerId,
        'after_hole'    : afterHole,
        'kill_next_hole': killNextHole,
        if (sixesAction != null) 'sixes_segment_action': sixesAction,
      },
    );
    return data as Map<String, dynamic>;
  }

  /// Undo a mistaken withdrawal — clears the WD flags and un-voids any
  /// Sixes segments that were voided by it.
  Future<Map<String, dynamic>> reinstatePlayer(
    int foursomeId,
    int playerId,
  ) async {
    final data = await _post(
      '/foursomes/$foursomeId/reinstate-player/',
      {'player_id': playerId},
    );
    return data as Map<String, dynamic>;
  }

  /// TD-only "rebalance at the tee box" tool — move a player from
  /// one foursome to another.  Both sides' TC games reconfigure
  /// automatically (4↔3 phantom add/strip, 3↔2 Nassau swap).  Same
  /// pre-play-only constraint as removeFoursomePlayer.
  /// [swapWithPlayerId] trades the two golfers instead of moving one.
  ///
  /// **Usually the one you want for a late arrival.** A group playing short
  /// takes its phantom's scores from a full group teeing off AHEAD of it, so
  /// the first group cannot go short — and the first group is where the
  /// golfer stuck in traffic is. A plain move out of it is refused by the
  /// donor-pool validator; a swap changes nobody's size, so it is not.
  Future<Map<String, dynamic>> moveRoundPlayer(
    int roundId, {
    required int playerId,
    required int fromFoursomeId,
    required int toFoursomeId,
    int? swapWithPlayerId,
  }) async {
    final data = await _post(
      '/rounds/$roundId/move-player/',
      {
        'player_id'       : playerId,
        'from_foursome_id': fromFoursomeId,
        'to_foursome_id'  : toFoursomeId,
        if (swapWithPlayerId != null)
          'swap_with_player_id': swapWithPlayerId,
      },
    );
    return data as Map<String, dynamic>;
  }

  /// TD-only "shift the schedule" tool — swap this foursome's tee
  /// position (group_number + tee_time) with the foursome at the
  /// target position.  Donor-pool revalidated post-swap.
  Future<Map<String, dynamic>> swapFoursomePosition(
    int foursomeId, {
    required int targetGroupNumber,
  }) async {
    final data = await _post(
      '/foursomes/$foursomeId/swap-position/',
      {'target_group_number': targetGroupNumber},
    );
    return data as Map<String, dynamic>;
  }

  // ---- Foursomes ----

  Future<Foursome> getFoursome(int id) async {
    final data = await _get('/foursomes/$id/');
    return Foursome.fromJson(data as Map<String, dynamic>);
  }

  // ---- Scorecard ----

  Future<Scorecard> getScorecard(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/scorecard/');
    return Scorecard.fromJson(data as Map<String, dynamic>);
  }

  /// Submit scores for all players on one hole.
  /// Returns updated {scorecard, leaderboard}.
  Future<Map<String, dynamic>> submitScores({
    required int foursomeId,
    required int holeNumber,
    required List<Map<String, int?>> scores, // [{player_id, gross_score?}, ...]
                                             // gross_score null = clear (delete)
    bool pinkBallLost = false,
  }) async {
    final data = await _post('/foursomes/$foursomeId/scores/', {
      'hole_number': holeNumber,
      'scores': scores,
      'pink_ball_lost': pinkBallLost,
    });
    return data as Map<String, dynamic>;
  }

  // ---- Leaderboard ----

  Future<Leaderboard> getLeaderboard(int roundId) async {
    final data = await _get('/rounds/$roundId/leaderboard/');
    return Leaderboard.fromJson(data as Map<String, dynamic>);
  }

  // ---- Nassau ----

  /// GET /api/foursomes/{id}/nassau/?game=<gameType>
  ///
  /// [gameType] selects which of the foursome's Nassau-family matches to fetch
  /// ('nassau', 'match_18', 'nassau_nine').  Null → the server resolves the
  /// foursome's primary match (back-compatible).
  Future<NassauSummary> getNassauSummary(int foursomeId,
      {String? gameType}) async {
    final q = gameType == null ? '' : '?game=$gameType';
    final data = await _get('/foursomes/$foursomeId/nassau/$q');
    return NassauSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/nassau/setup/
  ///
  /// Creates (or replaces) the NassauGame.  Returns the full summary
  /// so the caller doesn't need a second GET.
  Future<NassauSummary> postNassauSetup(
    int foursomeId, {
    required List<int> team1Ids,
    required List<int> team2Ids,
    String handicapMode = 'net',
    int    netPercent   = 100,
    String pressMode    = 'none',
    double pressUnit    = 0.0,
    String variant      = 'none',  // 'none' | 'tiebreak_2nd' | 'claremont'
    bool   playFront    = true,
    bool   playBack     = true,
    bool   playOverall  = true,
    bool   singleMatch  = false,   // Nassau Nine: one match over played holes
    double? lossCap,               // presses/Claremont only; null = uncapped
    String? gameType,              // 'nassau' | 'match_18' | 'nassau_nine'
  }) async {
    final data = await _post('/foursomes/$foursomeId/nassau/setup/', {
      'team1_player_ids': team1Ids,
      'team2_player_ids': team2Ids,
      'handicap_mode'   : handicapMode,
      'net_percent'     : netPercent,
      'press_mode'      : pressMode,
      'press_unit'      : pressUnit,
      'variant'         : variant,
      'play_front'      : playFront,
      'play_back'       : playBack,
      'play_overall'    : playOverall,
      'single_match'    : singleMatch,
      'loss_cap'        : lossCap?.toStringAsFixed(2),
      if (gameType != null) 'game_type': gameType,
    });
    return NassauSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/nassau/press/
  ///
  /// Losing team calls a manual press starting at [startHole].
  /// The winning team always accepts.
  ///
  /// [side] is `'bottom'` for Claremont's 2-points-a-hole game, which is a
  /// separate bet with its own press band. The server defaults to `'top'`,
  /// so a build that does not send it presses exactly what it always did.
  ///
  /// Comes back with the hole card alongside the summary, for the same
  /// reason a score POST does: calling a press is the other thing that
  /// changes what the bets read, so the tray must not have to wait on a
  /// second request to redraw its chips.
  Future<({NassauSummary summary, NassauHoleCard? hole})> postNassauPress(
    int foursomeId, {
    required int startHole,
    String? gameType,
    String side = 'top',
  }) async {
    final data = await _post('/foursomes/$foursomeId/nassau/press/', {
      'start_hole': startHole,
      if (gameType != null) 'game_type': gameType,
      'side': side,
    });
    final map = (data as Map).cast<String, dynamic>();
    final card = map['nassau_hole'];
    return (
      summary: NassauSummary.fromJson(map),
      hole: card is Map
          ? NassauHoleCard.fromJson(card.cast<String, dynamic>())
          : null,
    );
  }

  // ---- Triple Nassau (round-robin of three 1v1 Nassaus) ----

  Future<TripleNassauSummary> getTripleNassauSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/triple-nassau/');
    return TripleNassauSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/triple-nassau/setup/ — one setup drives all three
  /// pairings.  Returns the full summary.
  Future<TripleNassauSummary> postTripleNassauSetup(
    int foursomeId, {
    required List<int> playerIds,   // exactly 3, in display order
    String  handicapMode = 'strokes_off',
    int     netPercent   = 100,
    String  pressMode    = 'none',
    double  pressUnit    = 0.0,
    double? lossCap,
    double? betUnit,                // sets Round.bet_unit when given
  }) async {
    final data = await _post('/foursomes/$foursomeId/triple-nassau/setup/', {
      'player_ids'   : playerIds,
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'press_mode'   : pressMode,
      'press_unit'   : pressUnit,
      'loss_cap'     : lossCap?.toStringAsFixed(2),
      if (betUnit != null) 'bet_unit': betUnit.toStringAsFixed(2),
    });
    return TripleNassauSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/triple-nassau/press/ — manual press in ONE match.
  Future<TripleNassauSummary> postTripleNassauPress(
    int foursomeId, {
    required String gameType,   // triple_1 | triple_2 | triple_3
    required int    startHole,
  }) async {
    final data = await _post('/foursomes/$foursomeId/triple-nassau/press/', {
      'game_type' : gameType,
      'start_hole': startHole,
    });
    return TripleNassauSummary.fromJson(data as Map<String, dynamic>);
  }

  /// A manual press in one match, returning the summary AND the hole card
  /// the press was called from — the dashed chip and the button going away
  /// are the same frame.
  Future<(TripleNassauSummary, TripleNassauHoleCard?)> pressTripleNassau(
    int foursomeId, {
    required String gameType,
    required int    startHole,
  }) async {
    final data = await _post('/foursomes/$foursomeId/triple-nassau/press/', {
      'game_type' : gameType,
      'start_hole': startHole,
    }) as Map<String, dynamic>;
    final card = data['triple_nassau_hole'];
    return (
      TripleNassauSummary.fromJson(data),
      card is Map<String, dynamic> ? TripleNassauHoleCard.fromJson(card) : null,
    );
  }

  /// GET /api/foursomes/{id}/triple-nassau/hole/{hole}/ — for a hole opened
  /// without posting; a save returns the same shape under
  /// `triple_nassau_hole`.
  Future<TripleNassauHoleCard?> getTripleNassauHoleCard(
      int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/triple-nassau/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return TripleNassauHoleCard.fromJson(map);
  }

  // ---- Annandale Friday (a group of 5 or 6, three better-ball Nassaus) ----

  Future<AnnandaleFridaySummary> getAnnandaleFridaySummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/annandale-friday/');
    return AnnandaleFridaySummary.fromJson(data as Map<String, dynamic>);
  }

  /// GET …/annandale-friday/setup/ — the saved config, or the defaults with
  /// `configured: false`, so the setup screen opens on what the round gets.
  Future<Map<String, dynamic>> getAnnandaleFridaySetup(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/annandale-friday/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  /// POST …/annandale-friday/setup/ — one set of options for all three
  /// Nassaus. A split that does not fit 5 or 6 comes back as an
  /// [ApiException] whose message is the setup screen's own sentence.
  Future<AnnandaleFridaySummary> postAnnandaleFridaySetup(
    int foursomeId, {
    required List<List<int>> teams,
    String  handicapMode       = 'strokes_off',
    int     netPercent         = 100,
    bool    secondBallTiebreak = false,
    bool    claremont          = false,
    bool    autoPress          = true,
    bool    manualPress        = false,
    double  pressUnit          = 0.0,
    double? betUnit,
  }) async {
    final data = await _post('/foursomes/$foursomeId/annandale-friday/setup/', {
      'teams'               : teams,
      'handicap_mode'       : handicapMode,
      'net_percent'         : netPercent,
      'second_ball_tiebreak': secondBallTiebreak,
      'claremont'           : claremont,
      'auto_press'          : autoPress,
      'manual_press'        : manualPress,
      'press_unit'          : pressUnit.toStringAsFixed(2),
      if (betUnit != null) 'bet_unit': betUnit.toStringAsFixed(2),
    });
    return AnnandaleFridaySummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST …/annandale-friday/press/ — a manual press in ONE match (1–3).
  Future<AnnandaleFridaySummary> postAnnandaleFridayPress(
    int foursomeId, {
    required int match,
    required int startHole,
  }) async {
    final data = await _post('/foursomes/$foursomeId/annandale-friday/press/', {
      'match'     : match,
      'start_hole': startHole,
    });
    return AnnandaleFridaySummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Sixes ----

  Future<Map<String, dynamic>> getSixes(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/sixes/');
    return data as Map<String, dynamic>;
  }

  Future<SixesSummary> getSixesSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/sixes/');
    return SixesSummary.fromJson(data as Map<String, dynamic>);
  }

  /// GET /api/foursomes/{id}/rabbit/hole/{hole}/
  ///
  /// One hole's score-entry card. A save already returns this shape under
  /// `rabbit_hole`, so this is for a hole opened without posting.
  /// GET /api/foursomes/{id}/points-531/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `points_531_hole`.
  Future<PointsHoleCard?> getPointsHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/points-531/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return PointsHoleCard.fromJson(map);
  }

  Future<RabbitHoleCard?> getRabbitHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/rabbit/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return RabbitHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/survivor/hole/{hole}/
  ///
  /// One hole's score-entry card. A save already returns this shape under
  /// `survivor_hole`, so this is for a hole opened without posting.
  Future<SurvivorHoleCard?> getSurvivorHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/survivor/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return SurvivorHoleCard.fromJson(map);
  }

  /// POST/DELETE /api/rounds/{id}/hide/ — take a round off MY lists, or put
  /// it back.
  ///
  /// It removes the round from your list, NOT you from their round: a round
  /// in somebody else's account is their data. Reversible, which is why the
  /// screen offers an Undo rather than a confirmation.
  Future<void> setRoundHidden(int roundId, bool hidden) async {
    if (hidden) {
      await _post('/rounds/$roundId/hide/', const {});
    } else {
      await _delete('/rounds/$roundId/hide/');
    }
  }

  /// POST /api/rounds/{id}/stop-watching/ (or /tournaments/{id}/…) — REALLY
  /// stop watching: the watcher row goes, the Live Activity ends, nobody is
  /// told. [unfollow] also unfollows the golfer (only for a follow-sourced
  /// watch). Unlike [setRoundHidden], which only hides the round.
  Future<void> stopWatching(int id,
      {required bool tournament, bool unfollow = false}) async {
    await _post(
        '/${tournament ? 'tournaments' : 'rounds'}/$id/stop-watching/',
        {'mode': unfollow ? 'unfollow' : 'round'});
  }

  /// DELETE …/stop-watching/ — Undo: re-creates the watcher row exactly.
  Future<void> undoStopWatching(int id, {required bool tournament}) async {
    await _delete('/${tournament ? 'tournaments' : 'rounds'}/$id/stop-watching/');
  }

  /// GET /api/foursomes/{id}/sixes/hole/{hole}/
  ///
  /// One hole's score-entry card. A save already returns this shape under
  /// `sixes_hole`, so this is for a hole the screen opens without posting —
  /// scrolling back, or picking up a round somebody else is scoring.
  /// Returns null when Sixes is not set up on this foursome.
  /// GET /api/foursomes/{id}/stroke-play/hole/{hole}/
  ///
  /// One hole's Stroke Play entry card. A save brings the same shape back
  /// with it, so this is for a hole the screen opens without posting.
  Future<StrokePlayHoleCard?> getStrokePlayHoleCard(
      int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/stroke-play/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return StrokePlayHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/stableford/hole/{hole}/
  ///
  /// The Stableford card — the Stroke Play card's shape, with points. A save
  /// brings the same shape back under `stableford_hole`.
  Future<StrokePlayHoleCard?> getStablefordHoleCard(
      int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/stableford/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return StrokePlayHoleCard.fromJson(map);
  }

  /// POST /api/foursomes/{id}/pink-ball/lost/
  ///
  /// The ball game ends for this group on [hole] — or, with `lost: false`, it
  /// does not after all. The undo is the whole reason this route exists: the
  /// flag also rides on the score POST, but only ever to SET, because every
  /// shipped build sends `pink_ball_lost: false` on every ordinary hole and
  /// honouring that would un-lose a ball whenever somebody fixed a score.
  ///
  /// Returns the ball's state afterwards, so the switch reads the server's
  /// answer rather than its own optimism.
  Future<BallOnHole?> setPinkBallLost(int foursomeId,
      {required int hole, required bool lost}) async {
    final data = await _post('/foursomes/$foursomeId/pink-ball/lost/',
        {'hole_number': hole, 'lost': lost});
    final map = (data as Map).cast<String, dynamic>();
    if (map['ball'] == null) return null;
    return BallOnHole.fromJson((map['ball'] as Map).cast<String, dynamic>());
  }

  Future<SixesHoleCard?> getSixesHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/sixes/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return SixesHoleCard.fromJson(map);
  }

  /// POST /api/foursomes/{id}/sixes/setup/
  ///
  /// [segments] is a list of segment dicts, each with:
  ///   start_hole, end_hole, team_select_method,
  ///   team1_player_ids, team2_player_ids
  ///
  /// [handicapMode] is 'net' (default) or 'gross'.  [netPercent] is
  /// only meaningful when handicapMode == 'net' (100 = full handicap,
  /// 90 = 90% allowance, etc.).
  Future<void> postSixesSetup(
    int foursomeId,
    List<Map<String, dynamic>> segments, {
    String handicapMode       = 'net',
    int    netPercent         = 100,
    String scoringFormat      = 'classic',
    // Straight up (round-wide SI) — the Sixes default since
    // 17 Sep 2026. Rabbit keeps per-segment; the two games share the
    // mechanic but not the default.
    String handicapAllocation = 'full_round',
  }) async {
    await _post('/foursomes/$foursomeId/sixes/setup/', {
      'segments'            : segments,
      'handicap_mode'       : handicapMode,
      'net_percent'         : netPercent,
      'scoring_format'      : scoringFormat,
      'handicap_allocation' : handicapAllocation,
    });
  }

  /// POST /api/foursomes/{id}/sixes/segment-teams/
  ///
  /// The group's own pick for one match — match 2, when match 1 is decided.
  /// The LAST match is forced to the pairing left over and is set by the
  /// server, not sent from here: two places deriving it is how they come to
  /// disagree.
  Future<SixesSummary> postSixesSegmentTeams(
    int foursomeId, {
    required int segmentNumber,
    required List<int> team1Ids,
    required List<int> team2Ids,
    String teamSelectMethod = 'loser_choice',
  }) async {
    final data = await _post(
      '/foursomes/$foursomeId/sixes/segment-teams/',
      {
        'segment_number': segmentNumber,
        'team1_player_ids': team1Ids,
        'team2_player_ids': team2Ids,
        'team_select_method': teamSelectMethod,
      },
    );
    return SixesSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/sixes/extra-teams/
  ///
  /// Sets teams on the existing is_extra=True segment without disturbing any
  /// standard segments or hole results.  Returns the updated SixesSummary.
  Future<SixesSummary> postSixesExtraTeams(
    int foursomeId,
    List<int> team1Ids,
    List<int> team2Ids,
  ) async {
    final data = await _post(
      '/foursomes/$foursomeId/sixes/extra-teams/',
      {'team1_player_ids': team1Ids, 'team2_player_ids': team2Ids},
    );
    return SixesSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Points 5-3-1 ----

  /// GET /api/foursomes/{id}/points_531/
  ///
  /// Returns the full Points 5-3-1 summary as a raw map so screens can
  /// parse it via [Points531Summary.fromJson].  Unlike Sixes there is
  /// no extra-teams endpoint because Points 5-3-1 has no teams.
  Future<Map<String, dynamic>> getPoints531(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/points_531/');
    return data as Map<String, dynamic>;
  }

  Future<Points531Summary> getPoints531Summary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/points_531/');
    return Points531Summary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/points_531/setup/
  ///
  /// Create (or replace) the Points 5-3-1 game for this foursome.
  /// [handicapMode] is 'net' | 'gross' | 'strokes_off'; [netPercent]
  /// is only applied when handicapMode == 'net'.  Returns the fresh
  /// summary so the caller doesn't need a second GET.
  Future<Points531Summary> postPoints531Setup(
    int foursomeId, {
    String  handicapMode  = 'net',
    int     netPercent    = 100,
    double? lossCap,
    String  payoutStyle   = 'per_point',
    String  perPointMode  = 'average',
  }) async {
    final data = await _post('/foursomes/$foursomeId/points_531/setup/', {
      'handicap_mode' : handicapMode,
      'net_percent'   : netPercent,
      // null = uncapped; the backend treats a missing/null cap as the
      // 36×bet_unit theoretical max (never binds).
      'loss_cap'      : lossCap,
      'payout_style'  : payoutStyle,
      'per_point_mode': perPointMode,
    });
    return Points531Summary.fromJson(data as Map<String, dynamic>);
  }

  // ── Honors (side-game-only carry-token points game) ──────────────────────

  Future<HonorsSummary> getHonorsSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/honors/');
    return HonorsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/honors/setup/
  ///
  /// Create (or replace) the Honors side game for this foursome.  Returns
  /// the fresh summary so the caller doesn't need a second GET.
  Future<HonorsSummary> postHonorsSetup(
    int foursomeId, {
    String  handicapMode  = 'strokes_off',
    int     netPercent    = 100,
    double? lossCap,
    String  payoutStyle   = 'per_point',
    String  perPointMode  = 'average',
    List<int> participantPlayerIds = const [],
    double? stake,
  }) async {
    final data = await _post('/foursomes/$foursomeId/honors/setup/', {
      if (stake != null) 'stake': stake,
      'handicap_mode' : handicapMode,
      'net_percent'   : netPercent,
      'loss_cap'      : lossCap,
      'payout_style'  : payoutStyle,
      'per_point_mode': perPointMode,
      'participant_player_ids': participantPlayerIds,
    });
    return HonorsSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Triple Cup (One Round Ryder Cup) ----

  /// GET /api/foursomes/{id}/triple-cup/
  Future<TripleCupSummary> getTripleCupSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/triple-cup/');
    return TripleCupSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/triple-cup/setup/
  ///
  /// Creates (or replaces) the Triple Cup game.  team1/team2 player
  /// IDs must total 2, 3, or 4 — the backend derives the match plan
  /// (4 matches for 2v2/2v1, 3 for 1v1) from the resulting shape.
  Future<TripleCupSummary> postTripleCupSetup(
    int foursomeId, {
    required List<int> team1Ids,
    required List<int> team2Ids,
    String handicapMode             = 'net',
    int    netPercent               = 100,
    /// Null means "use netPercent" — the server's own fallback, so an
    /// unspecified segment behaves exactly as it did before segments existed.
    int?   fourballPercent,
    int?   singlesPercent,
    int    altShotLowPct            = 50,
    int    altShotHighPct           = 50,
    bool   foursomesFirst           = false,
    int?   foursomesTeam1FirstTee,
    int?   foursomesTeam2FirstTee,
  }) async {
    final data = await _post('/foursomes/$foursomeId/triple-cup/setup/', {
      'team1_player_ids'           : team1Ids,
      'team2_player_ids'           : team2Ids,
      'handicap_mode'              : handicapMode,
      'net_percent'                : netPercent,
      if (fourballPercent != null) 'fourball_percent' : fourballPercent,
      if (singlesPercent != null)  'singles_percent'  : singlesPercent,
      'alt_shot_low_pct'           : altShotLowPct,
      'alt_shot_high_pct'          : altShotHighPct,
      'foursomes_first'            : foursomesFirst,
      if (foursomesTeam1FirstTee != null)
        'foursomes_team1_first_tee': foursomesTeam1FirstTee,
      if (foursomesTeam2FirstTee != null)
        'foursomes_team2_first_tee': foursomesTeam2FirstTee,
    });
    return TripleCupSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/triple-cup/foursomes-tee-off/
  ///
  /// Sets (or clears) the alt-shot first-tee-off player on each side
  /// of the Triple Cup foursomes match.  Either field may be null to
  /// clear that team's choice.  Returns the refreshed TC summary.
  Future<TripleCupSummary> postTripleCupFoursomesTeeOff(
    int foursomeId, {
    int? team1FirstTee,
    int? team2FirstTee,
  }) async {
    final data = await _post(
      '/foursomes/$foursomeId/triple-cup/foursomes-tee-off/',
      {
        'team1_first_tee': team1FirstTee,
        'team2_first_tee': team2FirstTee,
      },
    );
    return TripleCupSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Skins ----

  /// GET /api/foursomes/{id}/skins/
  Future<SkinsSummary> getSkinsSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/skins/');
    return SkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/skins/setup/
  Future<SkinsSummary> postSkinsSetup(
    int foursomeId, {
    String handicapMode = 'net',
    int    netPercent   = 100,
    bool   carryover    = true,
    bool   allowJunk    = false,
    /// `null` means "a client that has never heard of junk types" and the
    /// server gives it the defaults WITHOUT birdie and eagle. Do not collapse
    /// it with `[]` — an empty list with junk ON is a switch that counts
    /// nothing.
    List<String>? junkTypes,
    bool   junkGreenieCarry = true,
    String junkBirdieBasis  = 'gross',
    int    junkNetPercent   = 100,
    String  payoutStyle  = 'pool',
    String  perPointMode = 'first',
    double  perPointRate = 0.0,
    /// A side game's own ante. Null means the round's stake, which is right
    /// only when Skins IS the round's game.
    double? poolAnte,
    double? lossCap,
    List<int> participantPlayerIds = const [], // [] = all
    /// 'none' | 'net_par' | 'gross_par' — the lowest score that can win a
    /// skin. Gross par is the stricter one: a net par made off a stroke is a
    /// gross bogey and fails it.
    String skinMinimum = 'none',
    /// A gross birdie beats a net birdie — not a net eagle, which still
    /// wins on net. `services/skin_rules.py` owns the rule and its words.
    bool   birdieSteal  = false,
  }) async {
    final data = await _post('/foursomes/$foursomeId/skins/setup/', {
      'handicap_mode' : handicapMode,
      'net_percent'   : netPercent,
      'carryover'     : carryover,
      'allow_junk'    : allowJunk,
      if (junkTypes != null) 'junk_types': junkTypes,
      'junk_greenie_carry': junkGreenieCarry,
      'junk_birdie_basis' : junkBirdieBasis,
      'junk_net_percent'  : junkNetPercent,
      'payout_style'  : payoutStyle,
      'per_point_mode': perPointMode,
      'per_point_rate': perPointRate,
      if (poolAnte != null) 'pool_ante': poolAnte,
      if (lossCap != null) 'loss_cap': lossCap,
      'participant_player_ids': participantPlayerIds,
      'skin_minimum'  : skinMinimum,
      'birdie_steal'  : birdieSteal,
    });
    return SkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/skins/junk/
  ///
  /// Sets which junk types each named golfer made on [holeNumber]. Each entry
  /// is `{'player_id': int, 'types': [slug, ...]}` and the list is the WHOLE
  /// truth for that golfer on that hole — what is left out is unticked, and
  /// an empty list clears him.
  Future<SkinsSummary> postSkinsJunk(
    int foursomeId, {
    required int                           holeNumber,
    required List<Map<String, dynamic>>    junkEntries,
  }) async {
    final data = await _post('/foursomes/$foursomeId/skins/junk/', {
      'hole_number' : holeNumber,
      'junk_entries': junkEntries,
    });
    return SkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// Who took the greenie on a par 3 — `playerId: null` is **Nobody**, which
  /// rolls the carry to the next par 3.
  Future<SkinsSummary> postSkinsGreenie(
    int foursomeId, {
    required int holeNumber,
    required int? playerId,
  }) async {
    final data = await _post('/foursomes/$foursomeId/skins/greenie/', {
      'hole_number': holeNumber,
      'player_id'  : playerId,
    });
    return SkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// Un-answer a par 3 — undecided, which is not the same as Nobody.
  Future<SkinsSummary> deleteSkinsGreenie(
    int foursomeId, {
    required int holeNumber,
  }) async {
    final data = await _delete('/foursomes/$foursomeId/skins/greenie/',
        body: {'hole_number': holeNumber});
    return SkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Poker Golf ----

  /// GET /api/foursomes/{id}/poker-golf/
  Future<PokerGolfSummary> getPokerGolf(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/poker-golf/');
    return PokerGolfSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/poker-golf/setup/ — the stored seed survives an
  /// edit, so changing the ante does not redeal.
  Future<PokerGolfSummary> postPokerGolfSetup(
    int foursomeId, {
    required double ante,
    required double penalty,
    required List<String> types,
    required String birdieBasis,
    int netPercent = 100,
  }) async {
    final data = await _post('/foursomes/$foursomeId/poker-golf/setup/', {
      'ante'        : ante.toStringAsFixed(2),
      'penalty'     : penalty.toStringAsFixed(2),
      'types'       : types,
      'birdie_basis': birdieBasis,
      'net_percent' : netPercent,
    });
    return PokerGolfSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST …/poker-golf/tick/ — the whole truth for the golfers named.
  Future<PokerGolfSummary> postPokerGolfTick(
    int foursomeId, {
    required int holeNumber,
    required List<Map<String, dynamic>> entries,
  }) async {
    final data = await _post('/foursomes/$foursomeId/poker-golf/tick/', {
      'hole_number': holeNumber,
      'entries'    : entries,
    });
    return PokerGolfSummary.fromJson(data as Map<String, dynamic>);
  }

  Future<PokerGolfSummary> postPokerGolfGreenie(
    int foursomeId, {
    required int holeNumber,
    required int? playerId,
  }) async {
    final data = await _post('/foursomes/$foursomeId/poker-golf/greenie/', {
      'hole_number': holeNumber,
      'player_id'  : playerId,
    });
    return PokerGolfSummary.fromJson(data as Map<String, dynamic>);
  }

  Future<PokerGolfSummary> deletePokerGolfGreenie(
    int foursomeId, {
    required int holeNumber,
  }) async {
    final data = await _delete('/foursomes/$foursomeId/poker-golf/greenie/',
        body: {'hole_number': holeNumber});
    return PokerGolfSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Spots ----

  /// GET /api/foursomes/{id}/spots/
  Future<SpotsSummary> getSpotsSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/spots/');
    return SpotsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/spots/setup/
  /// `types` OMITTED (null) means "leave it to the defaults", which is what a
  /// game switched on in the picker and never configured gets. An EMPTY list
  /// is a different thing and the server refuses it, so do not collapse the
  /// two by passing `types ?? []`.
  Future<SpotsSummary> postSpotsSetup(
    int foursomeId, {
    double? betUnit,
    String  payoutStyle  = 'per_point',
    String  perPointMode = 'all',
    double? lossCap,
    List<String>? types,
    bool    greenieCarry = true,
    String  birdieBasis  = 'gross',
    int     netPercent   = 100,
  }) async {
    final data = await _post('/foursomes/$foursomeId/spots/setup/', {
      if (betUnit != null) 'bet_unit': betUnit.toStringAsFixed(2),
      'payout_style'  : payoutStyle,
      'per_point_mode': perPointMode,
      if (lossCap != null) 'loss_cap': lossCap,
      if (types != null) 'types': types,
      'greenie_carry' : greenieCarry,
      'birdie_basis'  : birdieBasis,
      'net_percent'   : netPercent,
    });
    return SpotsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/spots/tally/ — upsert per-player counts for a hole
  /// ([entries] = list of {player_id, count}; count=0 deletes).
  /// Set which types each named golfer ticked on one hole.
  ///
  /// Each entry is `{'player_id': int, 'types': [slug, ...]}` and the list is
  /// the WHOLE truth for that golfer on that hole — what is left out is
  /// unticked, which is what makes the sheet's Done button a plain save
  /// rather than a diff. An empty list clears him.
  Future<SpotsSummary> postSpotsTally(
    int foursomeId, {
    required int                        holeNumber,
    required List<Map<String, dynamic>> entries,
  }) async {
    final data = await _post('/foursomes/$foursomeId/spots/tally/', {
      'hole_number': holeNumber,
      'entries'    : entries,
    });
    return SpotsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// Who took the greenie on a par 3 — `playerId: null` is **Nobody**, which
  /// is what rolls the carry to the next par 3.
  Future<SpotsSummary> postSpotsGreenie(
    int foursomeId, {
    required int holeNumber,
    required int? playerId,
  }) async {
    final data = await _post('/foursomes/$foursomeId/spots/greenie/', {
      'hole_number': holeNumber,
      'player_id'  : playerId,
    });
    return SpotsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// Un-answer a par 3 — back to undecided, which is NOT the same as Nobody:
  /// an undecided hole adds nothing to the next one.
  Future<SpotsSummary> deleteSpotsGreenie(
    int foursomeId, {
    required int holeNumber,
  }) async {
    final data = await _delete('/foursomes/$foursomeId/spots/greenie/',
        body: {'hole_number': holeNumber});
    return SpotsSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Wolf ----

  /// GET /api/foursomes/{id}/wolf/
  Future<WolfSummary> getWolfSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/wolf/');
    return WolfSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/wolf/setup/
  ///
  /// Create (or replace) the Wolf game.  [wolfOrder] is the rotation of
  /// real player ids the Wolf cycles through.  Point values + option
  /// toggles default to the classic configuration.
  Future<WolfSummary> postWolfSetup(
    int foursomeId, {
    String     handicapMode      = 'net',
    int        netPercent        = 100,
    List<int>  wolfOrder         = const [],
    int        loneWolfPoints    = 3,
    int        blindWolfPoints   = 6,
    int        teamWinPoints     = 1,
    bool       wolfLosesTies     = false,
    bool       nonWolfBonus      = false,
    bool       lastPlaceWolf1718 = true,
    bool       requireLoneOrBlind = false,
    double?    lossCap,
  }) async {
    final data = await _post('/foursomes/$foursomeId/wolf/setup/', {
      'handicap_mode'         : handicapMode,
      'net_percent'           : netPercent,
      'wolf_order'            : wolfOrder,
      'lone_wolf_points'      : loneWolfPoints,
      'blind_wolf_points'     : blindWolfPoints,
      'team_win_points'       : teamWinPoints,
      'wolf_loses_ties'       : wolfLosesTies,
      'non_wolf_bonus'        : nonWolfBonus,
      'last_place_wolf_1718'  : lastPlaceWolf1718,
      'require_lone_or_blind' : requireLoneOrBlind,
      'loss_cap'              : lossCap?.toStringAsFixed(2),
    });
    return WolfSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Las Vegas (2v2) ----

  /// GET /api/foursomes/{id}/vegas/
  Future<VegasSummary> getVegasSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/vegas/');
    return VegasSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/vegas/setup/  — fix the two teams + options.
  Future<VegasSummary> postVegasSetup(
    int foursomeId, {
    required List<int> team1PlayerIds,
    required List<int> team2PlayerIds,
    String handicapMode      = 'net',
    int    netPercent        = 100,
    bool   netMaxDoubleBogey = true,
    String birdieMode        = 'flip',
    bool   carryover         = false,
    double? lossCap,
  }) async {
    final data = await _post('/foursomes/$foursomeId/vegas/setup/', {
      'team1_player_ids'    : team1PlayerIds,
      'team2_player_ids'    : team2PlayerIds,
      'handicap_mode'       : handicapMode,
      'net_percent'         : netPercent,
      'net_max_double_bogey': netMaxDoubleBogey,
      'birdie_mode'         : birdieMode,
      'carryover'           : carryover,
      'loss_cap'            : lossCap?.toStringAsFixed(2),
    });
    return VegasSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Fourball (2v2 best-ball match play) ----

  /// GET /api/foursomes/{id}/fourball/
  Future<FourballSummary> getFourballSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/fourball/');
    return FourballSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/fourball/setup/ — fix the two teams + options.
  Future<FourballSummary> postFourballSetup(
    int foursomeId, {
    required List<int> team1PlayerIds,
    required List<int> team2PlayerIds,
    String  handicapMode = 'net',
    int     netPercent   = 100,
    double? betAmount,
    String  ballFormat = 'best_ball',
    int?    allowancePct,
    int?    team1FirstTee,
    int?    team2FirstTee,
    String  driveRule = 'none',
    int     drivesRequired = 1,
  }) async {
    final data = await _post('/foursomes/$foursomeId/fourball/setup/', {
      'drive_rule'      : driveRule,
      'drives_required' : drivesRequired,
      'ball_format'     : ballFormat,
      if (allowancePct != null) 'allowance_pct': allowancePct,
      if (team1FirstTee != null) 'team1_first_tee': team1FirstTee,
      if (team2FirstTee != null) 'team2_first_tee': team2FirstTee,
      'team1_player_ids': team1PlayerIds,
      'team2_player_ids': team2PlayerIds,
      'handicap_mode'   : handicapMode,
      'net_percent'     : netPercent,
      if (betAmount != null) 'bet_amount': betAmount.toStringAsFixed(2),
    });
    return FourballSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/wolf/order/
  ///
  /// Update only the rotation order (decisions/results survive).
  Future<WolfSummary> postWolfOrder(
    int foursomeId, {
    required List<int> wolfOrder,
  }) async {
    final data = await _post('/foursomes/$foursomeId/wolf/order/', {
      'wolf_order': wolfOrder,
    });
    return WolfSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/wolf/decision/
  ///
  /// Record the Wolf's choice on [holeNumber].  [decision] is
  /// 'partner' | 'lone' | 'blind' | 'pending' (pending clears it).
  /// [partnerId] is required for 'partner' and ignored otherwise.
  /// **Returns the hole's CARD as well as the summary**, because setting the
  /// call is what settles a hole whose scores are already in: the sides, the
  /// points and the standing all move, and a second request for them would
  /// only make the group wait for figures the server has just computed.
  Future<({WolfSummary summary, WolfHoleCard? hole})> postWolfDecision(
    int foursomeId, {
    required int    holeNumber,
    required String decision,
    int?            partnerId,
  }) async {
    final data = await _post('/foursomes/$foursomeId/wolf/decision/', {
      'hole_number': holeNumber,
      'decision'   : decision,
      if (partnerId != null) 'partner_id': partnerId,
    });
    final map = data as Map<String, dynamic>;
    final card = map['wolf_hole'];
    return (
      summary: WolfSummary.fromJson(map),
      hole: card is Map
          ? WolfHoleCard.fromJson(card.cast<String, dynamic>())
          : null,
    );
  }

  /// GET /api/foursomes/{id}/singles/hole/{hole}/
  ///
  /// A Singles Match is the Fourball card with one golfer a side, so it
  /// comes back as the same shape.
  Future<FourballHoleCard?> getSinglesHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/singles/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return FourballHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/match-play/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `mini_singles_hole`. Null for a group with no
  /// four-golfer bracket.
  Future<MiniSinglesHoleCard?> getMiniSinglesHoleCard(
      int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/match-play/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return MiniSinglesHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/solo/hole/{hole}/ — the solo score-entry card,
  /// for a hole opened without posting (a save returns it as `solo_hole`).
  Future<SoloHoleCard?> getSoloHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/solo/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return SoloHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/three-person-match/hole/{hole}/ — the three-man
  /// Mini Singles card, for a hole opened without posting.
  Future<MiniSinglesThreeCard?> getMiniSinglesThreeCard(
      int foursomeId, int hole) async {
    final data =
        await _get('/foursomes/$foursomeId/three-person-match/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return MiniSinglesThreeCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/triple-cup/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `triple_cup_hole`.
  Future<TripleCupHoleCard?> getTripleCupHoleCard(
      int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/triple-cup/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return TripleCupHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/fourball/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `fourball_hole`.
  /// POST /api/foursomes/{id}/fourball/drive/ — whose tee shot [team] used on
  /// [hole] (null clears). Returns that hole's card with the updated tracker.
  Future<FourballHoleCard?> postFourballDrive(
      int foursomeId, {required int team, required int hole,
      required int? playerId}) async {
    final data = await _post('/foursomes/$foursomeId/fourball/drive/', {
      'team': team, 'hole': hole, 'player_id': playerId,
    });
    final card = (data as Map)['fourball_hole'];
    if (card is! Map || card.isEmpty) return null;
    return FourballHoleCard.fromJson(card.cast<String, dynamic>());
  }

  Future<FourballHoleCard?> getFourballHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/fourball/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return FourballHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/skins/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `skins_hole`.
  Future<SkinsHoleCard?> getSkinsHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/skins/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return SkinsHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/multi-skins/hole/{hole}/
  ///
  /// The skins POOL's card — the Skins card's shape over the whole field.
  /// A save returns it under `multi_skins_hole` when the pool is the round's
  /// primary; this is also how a card catches up with a hole another group
  /// has settled since, because nothing pushes that.
  Future<SkinsHoleCard?> getMultiSkinsHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/multi-skins/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return SkinsHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/nassau/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `nassau_hole`, and so does a press.
  Future<NassauHoleCard?> getNassauHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/nassau/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return NassauHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/vegas/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `vegas_hole`.
  Future<VegasHoleCard?> getVegasHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/vegas/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return VegasHoleCard.fromJson(map);
  }

  /// GET /api/foursomes/{id}/wolf/hole/{hole}/
  ///
  /// Only for a hole the screen opens WITHOUT posting — a save returns the
  /// same shape under `wolf_hole`, and so does setting the call.
  Future<WolfHoleCard?> getWolfHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/wolf/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return WolfHoleCard.fromJson(map);
  }

  // ---- Rabbit ----

  /// GET /api/foursomes/{id}/rabbit/
  Future<RabbitSummary> getRabbitSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/rabbit/');
    return RabbitSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/rabbit/setup/
  ///
  /// Create (or replace) the Rabbit game.  [accumulate] toggles the
  /// lead-buffer vs lose-on-first-loss behavior; [numSegments] is 1, 2 or 3.
  Future<RabbitSummary> postRabbitSetup(
    int foursomeId, {
    String handicapMode = 'net',
    int    netPercent   = 100,
    bool   accumulate   = true,
    int    numSegments  = 1,
    String handicapAllocation = 'full_round',
    bool   extraRabbits = false,
    bool   carry = false,
  }) async {
    final data = await _post('/foursomes/$foursomeId/rabbit/setup/', {
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'accumulate'   : accumulate,
      'num_segments' : numSegments,
      'handicap_allocation': handicapAllocation,
      'extra_rabbits': extraRabbits,
      'carry'        : carry,
    });
    return RabbitSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Survivor ----

  /// GET /api/foursomes/{id}/survivor/
  Future<SurvivorSummary> getSurvivorSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/survivor/');
    return SurvivorSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/foursomes/{id}/survivor/setup/
  ///
  /// Create (or replace) the Survivor game.  The handicap is the only thing
  /// to configure — how many Survivors there are, how long each runs, and
  /// where the boundaries fall all come out of the scores.
  Future<SurvivorSummary> postSurvivorSetup(
    int foursomeId, {
    String handicapMode = 'net',
    int    netPercent   = 100,
    /// Off by default. When on, the eliminated player keeps playing and can
    /// come back in by going low outright on a decider hole.
    bool   zombieOption = true,
  }) async {
    final data = await _post('/foursomes/$foursomeId/survivor/setup/', {
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'zombie_option': zombieOption,
    });
    return SurvivorSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Multi-Foursome Skins (round-scoped) ----

  /// GET /api/rounds/{id}/multi-skins/
  Future<MultiSkinsSummary> getMultiSkinsSummary(int roundId) async {
    final data = await _get('/rounds/$roundId/multi-skins/');
    return MultiSkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/rounds/{id}/multi-skins/setup/
  Future<MultiSkinsSummary> postMultiSkinsSetup(
    int roundId, {
    required List<int> participantIds,
    String   handicapMode = 'net',
    int      netPercent   = 100,
    double?  betUnit,
    String   skinMinimum  = 'none',
    bool     birdieSteal  = false,
  }) async {
    final body = <String, dynamic>{
      'handicap_mode'  : handicapMode,
      'net_percent'    : netPercent,
      'participant_ids': participantIds,
      'skin_minimum'   : skinMinimum,
      'birdie_steal'   : birdieSteal,
    };
    if (betUnit != null) body['bet_unit'] = betUnit.toStringAsFixed(2);
    final data = await _post('/rounds/$roundId/multi-skins/setup/', body);
    return MultiSkinsSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Cross-round Multi-Group Skins pool (docs/multi-skins-cross-round.md) ----

  /// Extract the pool token from a pasted spectator link OR a bare token.
  /// Accepts `https://halved.golf/watch/<TOKEN>/`, `.../watch/<TOKEN>`, or just
  /// `<TOKEN>`. Returns the uppercased token, or null if nothing usable.
  static String? parsePoolToken(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return null;
    // Pull the segment after "watch" if it's a URL/path; else treat as a token.
    final uri = Uri.tryParse(s);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final segs = uri.pathSegments;
      final i = segs.indexOf('watch');
      if (i >= 0 && i + 1 < segs.length) s = segs[i + 1];
    }
    s = s.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    return s.isEmpty ? null : s;
  }

  /// GET /api/skins-pool/<token>/ — resolve a pool by the host round's watch
  /// token. Pass [roundId] to also get the overlap of that round with the roster.
  Future<SkinsPoolResolve> resolveSkinsPool(String token, {int? roundId}) async {
    final q = roundId != null ? '?round_id=$roundId' : '';
    final data = await _get('/skins-pool/$token/$q');
    return SkinsPoolResolve.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/skins-pool/<token>/join/ — link one of MY rounds into the pool.
  /// Returns the refreshed pool summary. Throws ApiException on 400/404 (wrong
  /// course, no overlap, foreign round).
  Future<MultiSkinsSummary> joinSkinsPool(String token, int roundId) async {
    final data = await _post('/skins-pool/$token/join/', {'round_id': roundId});
    final map = data as Map<String, dynamic>;
    return MultiSkinsSummary.fromJson(map['summary'] as Map<String, dynamic>);
  }

  /// POST /api/skins-pool/<token>/unlink/ — remove my round from the pool.
  Future<MultiSkinsSummary> unlinkSkinsPool(String token, int roundId) async {
    final data = await _post('/skins-pool/$token/unlink/', {'round_id': roundId});
    final map = data as Map<String, dynamic>;
    return MultiSkinsSummary.fromJson(map['summary'] as Map<String, dynamic>);
  }

  /// GET /api/skins-pool/mine/ — pools my account hosts or is linked into.
  Future<List<MySkinsPool>> getMySkinsPools() async {
    final data = await _get('/skins-pool/mine/');
    final map = data as Map<String, dynamic>;
    return (map['pools'] as List? ?? [])
        .map((p) => MySkinsPool.fromJson(p as Map<String, dynamic>))
        .toList();
  }

  // ---- Match Play ----

  Future<Map<String, dynamic>> getMatchPlay(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/match-play/');
    return data as Map<String, dynamic>;
  }

  /// Configure entry fee, payouts, and bracket seedings; returns the full
  /// match play summary.  Safe to call before play starts.
  ///
  /// [seedOrder] — optional list of player IDs in desired seed order
  /// (index 0 = seed 1, plays seed 4 in Semi 1).  Omit to use the
  /// default automatic handicap seeding.
  Future<Map<String, dynamic>> postMatchPlaySetup(
    int foursomeId, {
    double               entryFee     = 0,
    Map<String, double>  payoutConfig = const {},
    List<int>?           seedOrder,
    /// Per-bracket handicap mode override.  When null the backend keeps
    /// whatever the bracket already has (or falls back to round mode for
    /// a fresh bracket).  Use 'net' / 'gross' / 'strokes_off'.
    String?              handicapMode,
    int?                 netPercent,
  }) async {
    final body = <String, dynamic>{
      'entry_fee'    : entryFee,
      'payout_config': {for (final e in payoutConfig.entries) e.key: e.value},
    };
    if (seedOrder    != null) body['seed_order']    = seedOrder;
    if (handicapMode != null) body['handicap_mode'] = handicapMode;
    if (netPercent   != null) body['net_percent']   = netPercent;
    final data = await _post('/foursomes/$foursomeId/match-play/setup/', body);
    return data as Map<String, dynamic>;
  }

  // ---- Three-Person Match ----

  /// Fetch the current Three-Person Match summary for a foursome.
  Future<ThreePersonMatchSummary> getThreePersonMatch(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/three-person-match/');
    return ThreePersonMatchSummary.fromJson(data as Map<String, dynamic>);
  }

  /// Set up (or replace) the Three-Person Match for a foursome.
  Future<ThreePersonMatchSummary> postThreePersonMatchSetup(
    int foursomeId, {
    String               handicapMode = 'net',
    int                  netPercent   = 100,
    double               entryFee     = 0.0,
    Map<String, double>  payoutConfig = const {},
  }) async {
    final data = await _post('/foursomes/$foursomeId/three-person-match/setup/', {
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'entry_fee'    : entryFee,
      'payout_config': {for (final e in payoutConfig.entries) e.key: e.value},
    });
    return ThreePersonMatchSummary.fromJson(data as Map<String, dynamic>);
  }

  // ---- Irish Rumble setup (round-level) ----

  Future<Map<String, dynamic>> getIrishRumbleConfig(int roundId) async {
    final data = await _get('/rounds/$roundId/irish-rumble/setup/');
    return data as Map<String, dynamic>;
  }

  /// Irish Rumble standings — segments + overall, including each group's
  /// borrowed-4th donor status (`overall[].phantom`).  Used by score entry to
  /// show a leveled threesome its borrowed-ball / pending holes.
  Future<Map<String, dynamic>> getIrishRumbleResult(int roundId) async {
    final data = await _get('/rounds/$roundId/irish-rumble/');
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> postIrishRumbleSetup(
    int roundId, {
    required String                      handicapMode,
    required int                         netPercent,
    required double                      entryFee,
    required List<Map<String, dynamic>>  payouts,
    String                               variant     = 'classic',
    List<int>?                           customBalls,
  }) async {
    final body = <String, dynamic>{
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'entry_fee'    : entryFee.toStringAsFixed(2),
      'payouts'      : payouts,
      'variant'      : variant,
    };
    if (variant == 'custom' && customBalls != null) {
      body['custom_balls'] = customBalls;
    }
    final data = await _post('/rounds/$roundId/irish-rumble/setup/', body);
    return data as Map<String, dynamic>;
  }

  // ---- Better Ball setup (round-level) ----

  /// The config, or the defaults this round WOULD get — plus the name and
  /// allowance at every count, so the stepper renames its readback on the tap
  /// rather than after a round trip.
  ///
  /// Also carries `irish_rumble_configured`: the two games are mutually
  /// exclusive, and the screen says why it is closed rather than letting the
  /// TD fill a form that cannot be saved.
  Future<Map<String, dynamic>> getBetterBallConfig(int roundId) async {
    final data = await _get('/rounds/$roundId/better-ball/setup/');
    return data as Map<String, dynamic>;
  }

  /// The group-vs-field board, including each group's borrowed-4th donor
  /// status (`overall[].phantom`), the way Irish Rumble's does.
  Future<Map<String, dynamic>> getBetterBallResult(int roundId) async {
    final data = await _get('/rounds/$roundId/better-ball/');
    return data as Map<String, dynamic>;
  }

  /// [name] empty means "follow the count"; [netPercent] null means the same.
  /// Both are values rather than omissions — clearing a name he typed is how
  /// a TD hands the naming back to the app, and an omitted field could not
  /// say that.
  Future<Map<String, dynamic>> postBetterBallSetup(
    int roundId, {
    required int                         ballsToCount,
    required String                      handicapMode,
    required double                      entryFee,
    required List<Map<String, dynamic>>  payouts,
    String                               name        = '',
    int?                                 netPercent,
  }) async {
    final data = await _post('/rounds/$roundId/better-ball/setup/', {
      'balls_to_count': ballsToCount,
      'name'          : name,
      'handicap_mode' : handicapMode,
      'net_percent'   : netPercent,
      'entry_fee'     : entryFee.toStringAsFixed(2),
      'payouts'       : payouts,
    });
    return data as Map<String, dynamic>;
  }

  // ── Hot Spot ──────────────────────────────────────────────────────────
  // Same family as Irish Rumble and Better Ball, and the same two round-level
  // calls. The third is the odd one: the anchor ORDER belongs to each GROUP,
  // who set it on their own first tee, so it is a per-foursome write.

  Future<Map<String, dynamic>> getHotSpotConfig(int roundId) async {
    final data = await _get('/rounds/$roundId/hot-spot/setup/');
    return data as Map<String, dynamic>;
  }

  /// The board plus each group's card — `groups[].holes[]` carries the anchor,
  /// the scores and which player ids COUNTED, so the card can tint without
  /// re-deriving the rule the server already applied.
  Future<Map<String, dynamic>> getHotSpotResult(int roundId) async {
    final data = await _get('/rounds/$roundId/hot-spot/');
    return data as Map<String, dynamic>;
  }

  /// The solo round's config, plus the golfer the setup screen names.
  Future<Map<String, dynamic>> getSoloSetup(int roundId) async {
    final d = await _get('/rounds/$roundId/solo/setup/');
    return Map<String, dynamic>.from(d as Map);
  }

  /// Three fields, and that is the whole game. No handicap mode (always net)
  /// and no stake (always for fun) — see `SoloGame`. `autoPress` is read by
  /// the Nassau alone; the other two variants store it and ignore it.
  Future<Map<String, dynamic>> postSoloSetup(
    int roundId, {
    required String variant,
    required int netPercent,
    bool autoPress = false,
  }) async {
    final d = await _post('/rounds/$roundId/solo/setup/', {
      'variant': variant,
      'net_percent': netPercent,
      'auto_press': autoPress,
    });
    return Map<String, dynamic>.from(d as Map);
  }

  Future<Map<String, dynamic>> getSoloResult(int roundId) async {
    final d = await _get('/rounds/$roundId/solo/');
    return Map<String, dynamic>.from(d as Map);
  }

  Future<Map<String, dynamic>> postHotSpotSetup(
    int roundId, {
    required String                     scoring,
    required String                     handicapMode,
    required int                        netPercent,
    required String                     finishRule,
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
  }) async {
    final data = await _post('/rounds/$roundId/hot-spot/setup/', {
      'scoring'      : scoring,
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'finish_rule'  : finishRule,
      'entry_fee'    : entryFee.toStringAsFixed(2),
      'payouts'      : payouts,
    });
    return data as Map<String, dynamic>;
  }

  /// Set a group's anchor order. Every REAL golfer, once, in order — the
  /// borrowed 4th never anchors and is not named. 400 once a score is in.
  Future<List<int>> postHotSpotOrder(int foursomeId,
                                     List<int> playerIds) async {
    final data = await _post('/foursomes/$foursomeId/hot-spot/order/',
                             {'player_ids': playerIds});
    return ((data as Map<String, dynamic>)['player_ids'] as List)
        .map((e) => e as int).toList();
  }

  // ---- Course import (GolfCourseAPI) ----

  /// Search golf courses by name via GolfCourseAPI.
  /// Returns a list of course maps:
  ///   [{ id (int), club_name, course_name, city, state, country, already_imported }]
  Future<List<Map<String, dynamic>>> searchGolfApiCourses(String query) async {
    final data    = await _get('/courses/golf-api/search/?q=${Uri.encodeComponent(query)}');
    final courses = (data as Map<String, dynamic>)['courses'] as List? ?? [];
    return courses.map((c) => Map<String, dynamic>.from(c as Map)).toList();
  }

  /// Fetch full course detail (tees + holes) from GolfCourseAPI.
  /// [courseId] is the id returned by searchGolfApiCourses (may be an
  /// alphanumeric slug, not just a number).
  Future<Map<String, dynamic>> getGolfApiCourse(Object courseId) async {
    // Object, not int — GolfCourseAPI ids can be alphanumeric slugs.
    final data = await _get('/courses/golf-api/courses/$courseId/');
    return data as Map<String, dynamic>;
  }

  /// Import a course from GolfCourseAPI into the local database.
  ///
  /// Returns { already_exists, created, tees_imported, course: {...} }
  /// Throws ApiException(409) when the course exists and forceUpdate=false —
  /// the caller can catch that and offer the user Skip / Update.
  Future<Map<String, dynamic>> importCourse(
    Object courseId, {          // int OR alphanumeric GolfCourseAPI id string
    bool forceUpdate = false,
  }) async {
    final body = <String, dynamic>{
      'course_id'   : courseId,
      'force_update': forceUpdate,
    };
    final data = await _post('/courses/import/', body);
    return data as Map<String, dynamic>;
  }

  // ---- Foursome per-game override ----

  Future<Map<String, dynamic>> patchFoursomeActiveGames(
    int foursomeId, {
    required List<String> activeGames,
  }) async {
    final data = await _patch('/foursomes/$foursomeId/active-games/', {
      'active_games': activeGames,
    });
    return data as Map<String, dynamic>;
  }

  /// Set a group's custom name (TD action). Blank clears it → "Group N".
  Future<Foursome> setFoursomeName(int foursomeId, String name) async {
    final data = await _patch('/foursomes/$foursomeId/', {'name': name});
    return Foursome.fromJson(data as Map<String, dynamic>);
  }

  /// Set this group's SHOTGUN start (TD action): [startingHole] (1..course
  /// holes; null clears → inherit the round's), and an optional display-only
  /// tee-slot label ([shotgunSlot], e.g. "A"/"B"). Returns the updated foursome.
  Future<Foursome> setFoursomeShotgun(
    int foursomeId, {
    required int? startingHole,
    String? shotgunSlot,
  }) async {
    final body = <String, dynamic>{'starting_hole': startingHole};
    if (shotgunSlot != null) body['shotgun_slot'] = shotgunSlot;
    final data = await _patch('/foursomes/$foursomeId/', body);
    return Foursome.fromJson(data as Map<String, dynamic>);
  }

  /// Reassign each player's tee for a foursome.  Server-side this also
  /// recomputes course_handicap + playing_handicap from the new tee.
  ///
  /// Throws ApiException(400) past the EDIT CEILING — the first three scored
  /// holes are the window, and a Banker round has none at all. Inside it the
  /// change is accepted and the round is RESCORED from hole 1; the response
  /// carries `holes_rescored` and whether a one-step `undo` is now standing.
  /// Reassign tees and/or force playing handicaps for one foursome.
  ///
  /// Both lists are optional and independent — forcing a handicap is not a tee
  /// change and does not require a redundant tee assignment. A `handicaps`
  /// entry of `{'player_id': n, 'playing_handicap_override': null}` clears a
  /// forced handicap and returns that golfer to a computed one.
  Future<Map<String, dynamic>> patchFoursomeTees(
    int foursomeId, {
    List<Map<String, int>> tees = const [],
    List<Map<String, dynamic>> handicaps = const [],
  }) async {
    final data = await _patch('/foursomes/$foursomeId/tees/', {
      if (tees.isNotEmpty) 'tees': tees,
      if (handicaps.isNotEmpty) 'handicaps': handicaps,
    });
    return data as Map<String, dynamic>;
  }

  /// Is there a setup change to undo, and what would it put back?
  ///
  /// One step, never a stack — a second edit replaces it, which is why the
  /// screen asks BEFORE offering a second save rather than after.
  Future<Map<String, dynamic>> getFoursomeSetupUndo(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/tees/undo/');
    return data as Map<String, dynamic>;
  }

  /// Put the last tee / forced-handicap change back, scores and all.
  ///
  /// Restores the stored prior rows rather than recomputing them: once
  /// `handicap_strokes` has been overwritten there is nothing left to derive
  /// the old value from. The step is spent afterwards.
  Future<Map<String, dynamic>> undoFoursomeSetup(int foursomeId) async {
    final data = await _post('/foursomes/$foursomeId/tees/undo/', {});
    return data as Map<String, dynamic>;
  }

  // ---- Low Net setup (round-level) ----

  Future<Map<String, dynamic>> getLowNetConfig(int roundId) async {
    final data = await _get('/rounds/$roundId/low-net/setup/');
    return data as Map<String, dynamic>;
  }

  // ── Six Point Scotch ───────────────────────────────────────────────────────

  Future<Map<String, dynamic>> postScotchSetup(
    int foursomeId, {
    required List<int> side1,
    required List<int> side2,
    required String handicapMode,
    required int netPercent,
    required bool umby,
    required double stake,
    required String pressMode,
    int autoPressAt = 6,
    bool twist = false,
  }) async {
    final data = await _post('/foursomes/$foursomeId/six-point-scotch/setup/', {
      'side1_ids'    : side1,
      'side2_ids'    : side2,
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'umby'         : umby,
      'stake'        : stake.toStringAsFixed(2),
      'press_mode'   : pressMode,
      'auto_press_at': autoPressAt,
      'twist'        : twist,
    });
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getScotchSummary(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/six-point-scotch/');
    return (data as Map).cast<String, dynamic>();
  }

  Future<ScotchHoleCard?> getScotchHoleCard(int foursomeId, int hole) async {
    final data =
        await _get('/foursomes/$foursomeId/six-point-scotch/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return ScotchHoleCard.fromJson(map);
  }

  Future<Map<String, dynamic>> postScotchClosest(
      int foursomeId, int hole,
      {int? playerId, bool nobody = false}) async {
    final data = await _post('/foursomes/$foursomeId/six-point-scotch/closest/', {
      'hole_number': hole,
      if (nobody) 'nobody': true else 'player_id': playerId,
    });
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> clearScotchClosest(
      int foursomeId, int hole) async {
    final data = await _delete(
        '/foursomes/$foursomeId/six-point-scotch/closest/',
        body: {'hole_number': hole});
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> scotchPress(int foursomeId, int hole, int side,
      {bool takeBack = false}) async {
    final path = '/foursomes/$foursomeId/six-point-scotch/press/';
    final body = {'side': side, 'hole_number': hole};
    final data =
        takeBack ? await _delete(path, body: body) : await _post(path, body);
    return (data as Map).cast<String, dynamic>();
  }

  // ── Wolf Hammer ────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> getWolfHammerSetup(int foursomeId) async {
    final data = await _get('/foursomes/$foursomeId/wolf-hammer/setup/');
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> postWolfHammerSetup(
    int foursomeId, {
    required List<int> order,
    required double dotValue,
    required String handicapMode,
    required int netPercent,
    required List<String> junk,
  }) async {
    final data = await _post('/foursomes/$foursomeId/wolf-hammer/setup/', {
      'order'        : order,
      'dot_value'    : dotValue.toStringAsFixed(2),
      'handicap_mode': handicapMode,
      'net_percent'  : netPercent,
      'junk'         : junk,
    });
    return (data as Map).cast<String, dynamic>();
  }

  Future<WolfHammerCard?> getWolfHammerHoleCard(int foursomeId, int hole) async {
    final data =
        await _get('/foursomes/$foursomeId/wolf-hammer/hole/$hole/');
    final map = (data as Map).cast<String, dynamic>();
    if (map.isEmpty) return null;
    return WolfHammerCard.fromJson(map);
  }

  Future<Map<String, dynamic>> postWolfHammerCall(
      int foursomeId, int hole, String call, {int? partnerId}) async {
    final data = await _post('/foursomes/$foursomeId/wolf-hammer/call/', {
      'hole_number': hole,
      'call'       : call,
      if (partnerId != null) 'partner_id': partnerId,
    });
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> postWolfHammerDot(
      int foursomeId, int hole, int mult) async {
    final data = await _post('/foursomes/$foursomeId/wolf-hammer/dot/',
        {'hole_number': hole, 'mult': mult});
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> postWolfHammerHammer(
      int foursomeId, int hole, String answer, {int? firstThrower}) async {
    final data = await _post('/foursomes/$foursomeId/wolf-hammer/hammer/', {
      'hole_number': hole,
      'answer'     : answer,
      if (firstThrower != null) 'first_thrower': firstThrower,
    });
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> undoWolfHammerHammer(
      int foursomeId, int hole) async {
    final data = await _delete('/foursomes/$foursomeId/wolf-hammer/hammer/',
        body: {'hole_number': hole});
    return (data as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> postWolfHammerJunk(
      int foursomeId, int hole, int playerId, List<String> kinds) async {
    final data = await _post('/foursomes/$foursomeId/wolf-hammer/junk/', {
      'hole_number': hole,
      'player_id'  : playerId,
      'kinds'      : kinds,
    });
    return (data as Map).cast<String, dynamic>();
  }

  /// Twist a hole: level 0 none, 1 twist (×2), 2 re-twist (×4).
  Future<Map<String, dynamic>> scotchTwist(
      int foursomeId, int hole, int level) async {
    final data = await _post('/foursomes/$foursomeId/six-point-scotch/twist/',
        {'hole_number': hole, 'level': level});
    return (data as Map).cast<String, dynamic>();
  }

  // ── Tilt (a Stableford with a multiplier) ─────────────────────────────────

  Future<Map<String, dynamic>> getTiltConfig(int roundId) async {
    final data = await _get('/rounds/$roundId/tilt/setup/');
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> postTiltSetup(
    int roundId, {
    required String                     handicapMode,
    required int                        netPercent,
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
    List<int>                           excludedPlayerIds = const [],
  }) async {
    final data = await _post('/rounds/$roundId/tilt/setup/', {
      'handicap_mode'      : handicapMode,
      'net_percent'        : netPercent,
      'entry_fee'          : entryFee.toStringAsFixed(2),
      'payouts'            : payouts,
      'excluded_player_ids': excludedPlayerIds,
    });
    return data as Map<String, dynamic>;
  }

  /// One hole's Tilt card — the Stableford card's shape plus the multiplier.
  Future<StrokePlayHoleCard?> getTiltHoleCard(int foursomeId, int hole) async {
    final data = await _get('/foursomes/$foursomeId/tilt/hole/$hole/');
    final map = data as Map<String, dynamic>;
    if (map.isEmpty) return null;
    return StrokePlayHoleCard.fromJson(map);
  }

  Future<Map<String, dynamic>> getStablefordResult(int roundId) async {
    final data = await _get('/rounds/$roundId/stableford/');
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getStablefordConfig(int roundId) async {
    final data = await _get('/rounds/$roundId/stableford/setup/');
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> postStablefordSetup(
    int roundId, {
    required String                     handicapMode,
    required int                        netPercent,
    required String                     payoutStyle, // 'pool' | 'per_point'
    required double                     perPointRate,
    required String                     perPointMode, // 'average' | 'all' | 'first'
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
    required Map<String, int>           pointsTable, // keys: albatross..double
    List<int>                           excludedPlayerIds = const [],
    List<int>                           participantPlayerIds = const [], // [] = all
    double?                             lossCap, // per_point only; null = uncapped
  }) async {
    final data = await _post('/rounds/$roundId/stableford/setup/', {
      'handicap_mode'      : handicapMode,
      'net_percent'        : netPercent,
      'payout_style'       : payoutStyle,
      'per_point_rate'     : perPointRate.toStringAsFixed(2),
      'per_point_mode'     : perPointMode,
      'loss_cap'           : lossCap?.toStringAsFixed(2),
      'entry_fee'          : entryFee.toStringAsFixed(2),
      'payouts'            : payouts,
      'excluded_player_ids': excludedPlayerIds,
      'participant_player_ids': participantPlayerIds,
      'pts_albatross'      : pointsTable['albatross'],
      'pts_eagle'          : pointsTable['eagle'],
      'pts_birdie'         : pointsTable['birdie'],
      'pts_par'            : pointsTable['par'],
      'pts_bogey'          : pointsTable['bogey'],
      'pts_double'         : pointsTable['double'],
    });
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> postLowNetSetup(
    int roundId, {
    required String                     handicapMode,
    required int                        netPercent,
    required double                     entryFee,
    required List<Map<String, dynamic>> payouts,
    List<int>                           excludedPlayerIds = const [],
    List<int>                           participantPlayerIds = const [], // [] = all
  }) async {
    final data = await _post('/rounds/$roundId/low-net/setup/', {
      'handicap_mode'      : handicapMode,
      'net_percent'        : netPercent,
      'entry_fee'          : entryFee.toStringAsFixed(2),
      'payouts'            : payouts,
      'excluded_player_ids': excludedPlayerIds,
      'participant_player_ids': participantPlayerIds,
    });
    return data as Map<String, dynamic>;
  }

  // ---- Pink Ball setup (round-level) ----

  Future<Map<String, dynamic>> getPinkBallSetup(int roundId) async {
    final data = await _get('/rounds/$roundId/pink-ball/setup/');
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> postPinkBallSetup(
    int roundId, {
    // What the group CALLS the game — the app never asks the colour. 16
    // characters, required: Save does not fire until the ball has a name.
    required String                      gameName,
    required double                      entryFee,
    required List<Map<String, dynamic>>  payouts,
  }) async {
    final data = await _post('/rounds/$roundId/pink-ball/setup/', {
      'game_name' : gameName,
      'entry_fee' : entryFee.toStringAsFixed(2),
      'payouts'   : payouts,
    });
    return data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> postPinkBallOrder(
    int foursomeId, {
    required List<int> order,
  }) async {
    final data = await _post('/foursomes/$foursomeId/pink-ball/order/', {
      'order': order,
    });
    return data as Map<String, dynamic>;
  }

  // ---- Team Tournament (Ryder Cup) ----

  /// GET /api/tournaments/<id>/team-tournament/
  /// Returns the full summary (teams, total points, per-round breakdown).
  /// Throws ApiException(404) when no team tournament has been set up.
  Future<TeamTournamentSummary> getTeamTournament(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/team-tournament/');
    return TeamTournamentSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/tournaments/<id>/team-tournament/setup/
  /// Creates (or replaces) the cup config + team shells.
  /// [teams] is a list of {name, team_number, colour?, short_code?}
  Future<Map<String, dynamic>> postTeamTournamentSetup(
    int tournamentId, {
    required String             cupName,
    required int                playersPerTeam,
    required List<Map<String, dynamic>> teams,
    /// Triple Cup allowances — one answer for the whole cup, because a
    /// multi-day cup plays the same ones every day. Null means "as before".
    int? tcFourballPercent,
    int? tcSinglesPercent,
    int? tcAltShotLowPct,
    int? tcAltShotHighPct,
  }) async {
    final data = await _post('/tournaments/$tournamentId/team-tournament/setup/', {
      'cup_name'        : cupName,
      'players_per_team': playersPerTeam,
      'teams'           : teams,
      if (tcFourballPercent != null) 'tc_fourball_percent' : tcFourballPercent,
      if (tcSinglesPercent != null)  'tc_singles_percent'  : tcSinglesPercent,
      if (tcAltShotLowPct != null)   'tc_alt_shot_low_pct' : tcAltShotLowPct,
      if (tcAltShotHighPct != null)  'tc_alt_shot_high_pct': tcAltShotHighPct,
    });
    return data as Map<String, dynamic>;
  }

  /// POST /api/tournaments/<id>/team-tournament/draft-complete/
  /// Locks the rosters.
  Future<void> postDraftComplete(int tournamentId) async {
    await _post('/tournaments/$tournamentId/team-tournament/draft-complete/', {});
  }

  /// PATCH /api/tournaments/<id>/team-tournament/ — update the side size
  /// (players per team) without touching rosters.  Returns the fresh summary.
  Future<TeamTournamentSummary> updatePlayersPerTeam(
      int tournamentId, int playersPerTeam) async {
    final data = await _patch('/tournaments/$tournamentId/team-tournament/', {
      'players_per_team': playersPerTeam,
    });
    return TeamTournamentSummary.fromJson(data as Map<String, dynamic>);
  }

  /// POST /api/tournaments/<id>/team-tournament/teams/<teamId>/players/
  /// Adds [playerId] to the team.  Automatically removes the player from any
  /// other team in this tournament.
  Future<Map<String, dynamic>> postAddTeamPlayer(
    int tournamentId, int teamId, int playerId,
  ) async {
    final data = await _post(
      '/tournaments/$tournamentId/team-tournament/teams/$teamId/players/',
      {'player_id': playerId},
    );
    return data as Map<String, dynamic>;
  }

  /// DELETE /api/tournaments/<id>/team-tournament/teams/<teamId>/players/<playerId>/
  Future<void> deleteTeamPlayer(
    int tournamentId, int teamId, int playerId,
  ) async {
    await _delete(
      '/tournaments/$tournamentId/team-tournament/teams/$teamId/players/$playerId/',
    );
  }

  /// PATCH /api/tournaments/<id>/team-tournament/teams/<teamId>/
  /// Renames the team.
  Future<void> patchTeamName(int tournamentId, int teamId, String name) async {
    await _patch(
      '/tournaments/$tournamentId/team-tournament/teams/$teamId/',
      {'name': name},
    );
  }

  // ---- Ryder Cup round config ----

  /// GET /api/rounds/<id>/ryder-cup/
  Future<Map<String, dynamic>> getRyderCupRound(int roundId) async {
    final data = await _get('/rounds/$roundId/ryder-cup/');
    return data as Map<String, dynamic>;
  }

  /// POST /api/rounds/<id>/ryder-cup/setup/
  /// [foursomes] = [{foursome_id, game_type, team1_id?, team2_id?}, ...]
  /// [irishRumblePairings] = [{foursome_a_id, foursome_b_id, team_a_id, team_b_id}, ...]
  /// POST /api/rounds/{id}/ryder-cup/change-game/.  Admin-only.
  ///
  /// Swaps the cup game for every foursome in this round without
  /// rebuilding the player roster.  Supported targets: nassau,
  /// quota_nassau, singles_nassau, singles_18.  Other games (irish_rumble,
  /// match_play) return 501; use the full Cup Round Setup wizard.
  ///
  /// Returns `{changed: int, skipped: List<int>}`.  `skipped` lists
  /// group numbers whose foursomes couldn't be auto-teamed (e.g. all
  /// players belong to one team).
  Future<Map<String, dynamic>> postRyderCupChangeGame(
    int roundId, {
    required String gameType,
    String? pointValue,
  }) async {
    final body = <String, dynamic>{
      'game_type': gameType,
      if (pointValue != null) 'point_value': pointValue,
    };
    final data = await _post(
      '/rounds/$roundId/ryder-cup/change-game/', body,
    );
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> postRyderCupRoundSetup(
    int roundId, {
    required double nassauPointValue,
    required double pointMultiplier,
    String notes = '',
    /// 'custom' (default — admin picks game_type per foursome) or
    /// 'triple_cup' ("One Day Ryder Cup" preset that locks every
    /// foursome to Triple Cup; the backend auto-fills game_type).
    String roundFormat = 'custom',
    required List<Map<String, dynamic>> foursomes,
    List<Map<String, dynamic>> irishRumblePairings = const [],
    /// Irish Rumble balls variant for the round (round-level config):
    /// 'classic' | 'arizona_shuffle' | 'shuffle' | 'custom'.  Only consulted
    /// when the round includes an Irish Rumble foursome.
    String? irishRumbleVariant,
    /// Per-hole balls (18 ints) — only sent/used when variant == 'custom'.
    List<int>? irishRumbleCustomBalls,
  }) async {
    final data = await _post('/rounds/$roundId/ryder-cup/setup/', {
      'nassau_point_value'  : nassauPointValue,
      'point_multiplier'    : pointMultiplier,
      'notes'               : notes,
      'round_format'        : roundFormat,
      'foursomes'           : foursomes,
      'irish_rumble_pairings': irishRumblePairings,
      if (irishRumbleVariant != null)
        'irish_rumble_variant': irishRumbleVariant,
      if (irishRumbleCustomBalls != null)
        'irish_rumble_custom_balls': irishRumbleCustomBalls,
    });
    return data as Map<String, dynamic>;
  }

  /// POST /api/rounds/<id>/ryder-cup/calculate/
  /// Triggers a points recalculation from current game results.
  Future<Map<String, dynamic>> postRyderCupCalculate(int roundId) async {
    final data = await _post('/rounds/$roundId/ryder-cup/calculate/', {});
    return data as Map<String, dynamic>;
  }

  /// PATCH /api/rounds/<id>/tee-times/
  /// Sets tee times on foursomes identified by group_number.
  /// [entries] = [{group_number: 1, tee_time: "08:00"}, ...]
  /// Pass tee_time as null to clear a group's tee time.
  Future<List<Foursome>> setTeeTimes(
    int roundId,
    List<Map<String, dynamic>> entries,
  ) async {
    final data = await _patch('/rounds/$roundId/tee-times/',
        {'tee_times': entries});
    return (data as List)
        .map((f) => Foursome.fromJson(f as Map<String, dynamic>))
        .toList();
  }

  // ---- Phantom player ----

  /// Idempotent — safe to call on every score-entry screen load.
  Future<PhantomInitResult> initPhantom(int foursomeId) async {
    final data = await _post('/foursomes/$foursomeId/phantom/init/', {});
    return PhantomInitResult.fromJson(data as Map<String, dynamic>);
  }

  // ---- Quota Nassau ----

  Future<QuotaNassauSummary?> getQuotaNassauSummary(int foursomeId) async {
    try {
      final data = await _get('/foursomes/$foursomeId/quota-nassau/');
      return QuotaNassauSummary.fromJson(data as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<QuotaNassauSummary> postQuotaNassauSetup(
    int foursomeId,
    List<Map<String, dynamic>> pairings,
  ) async {
    final data = await _post('/foursomes/$foursomeId/quota-nassau/setup/', {
      'pairings': pairings,
    });
    return QuotaNassauSummary.fromJson(data as Map<String, dynamic>);
  }
  // ── Team Play ──────────────────────────────────────────────────────────
  // docs/design-review/handoff-team-play/SPEC.md — many four-golfer teams, one
  // round, one leaderboard.

  /// The TD's settings, or the defaults when nothing is configured yet.
  Future<Map<String, dynamic>> getTeamPlaySetup(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/team-play/setup/');
    return Map<String, dynamic>.from(data as Map);
  }

  /// Save wizard steps 3–7. Only the keys present are written, so each step
  /// can post its own answer without carrying the others.
  ///
  /// Throws when the format is locked (the first score has landed) or the
  /// split does not reach 100 — both refused server-side so an API caller
  /// cannot post a table the screen would have blocked.
  Future<Map<String, dynamic>> postTeamPlaySetup(
    int tournamentId, {
    /// Four or two. The size decides which formats are legal, and the server
    /// refuses a mismatch — there is no two-golfer shamble and no four-golfer
    /// Chapman.
    int?    teamSize,
    String? teamFormat,
    String? ballCountMode,
    int?    ballCountFixed,
    Map<String, int>? ballCounts,
    String? driveRule,
    int?    drivesRequired,
    String? drivePenalty,
    String? handicapMode,
    int?    allowanceOverridePct,
    bool    clearAllowanceOverride = false,
    double? entryFee,
    int?    placesPaid,
    List<int>? splitPcts,
  }) async {
    final body = <String, dynamic>{
      if (teamSize       != null) 'team_size'       : teamSize,
      if (teamFormat     != null) 'team_format'     : teamFormat,
      if (ballCountMode  != null) 'ball_count_mode' : ballCountMode,
      if (ballCountFixed != null) 'ball_count_fixed': ballCountFixed,
      if (ballCounts     != null) 'ball_counts'     : ballCounts,
      if (driveRule      != null) 'drive_rule'      : driveRule,
      if (drivesRequired != null) 'drives_required' : drivesRequired,
      if (drivePenalty   != null) 'drive_penalty'   : drivePenalty,
      if (handicapMode   != null) 'handicap_mode'   : handicapMode,
      if (clearAllowanceOverride) 'allowance_override_pct': null
      else if (allowanceOverridePct != null)
        'allowance_override_pct': allowanceOverridePct,
      if (entryFee   != null) 'entry_fee'  : entryFee.toStringAsFixed(2),
      if (placesPaid != null) 'places_paid': placesPaid,
      if (splitPcts  != null) 'split_pcts' : splitPcts,
    };
    final data = await _post('/tournaments/$tournamentId/team-play/setup/', body);
    return Map<String, dynamic>.from(data as Map);
  }

  /// Every team with its worked allowance and drive state — one call, because
  /// the build-teams screen shows all six figures against each other.
  Future<TeamPlaySummary> getTeamPlay(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/team-play/');
    return TeamPlaySummary.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// Rename a team. The colour is not settable — it does real work on the
  /// board and the card, and two teams must never share a block.
  Future<void> postTeamPlayTeamName(int foursomeId, String name,
          {int slot = 1}) =>
      _post('/foursomes/$foursomeId/team-play/team/',
            {'name': name, 'slot': slot});

  /// Record whose drive the team took. Never blocks — the team may knowingly
  /// take the shortfall. Pass a null [playerId] to clear the hole.
  Future<TeamPlayDrive> postTeamPlayDrive(
    int foursomeId, {
    required int hole,
    required int? playerId,
    int slot = 1,
  }) async {
    final data = await _post('/foursomes/$foursomeId/team-play/drive/', {
      'hole_number': hole,
      'player_id'  : playerId,
      'slot'       : slot,
    });
    return TeamPlayDrive.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// The alternating-pairs rota, set by the team on the 1st tee and then fixed
  /// for eighteen holes. A second call is refused — a rota that can be re-cut
  /// mid-round is not a rota.
  Future<TeamPlayDrive> postTeamPlayPairs(
    int foursomeId, List<List<int>> pairs, {int slot = 1}) async {
    final data = await _post('/foursomes/$foursomeId/team-play/pairs/',
        {'pairs': pairs, 'slot': slot});
    return TeamPlayDrive.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// Who is paired with whom inside a playing group. Four golfers go off one
  /// tee time; in a pairs event that group holds TWO teams, and this says
  /// which two golfers are which.
  Future<Map<String, dynamic>> postTeamPlaySplit(
    int foursomeId, Map<int, int> slotByPlayer) async {
    final data = await _post('/foursomes/$foursomeId/team-play/split/', {
      'slots': slotByPlayer.map((k, v) => MapEntry(k.toString(), v)),
    });
    return Map<String, dynamic>.from(data as Map);
  }

  /// A scramble hole: one number for the ball the team played.
  Future<TeamPlayRound> postTeamPlayScore(
    int foursomeId, {
    required int hole,
    required int? gross,
    int slot = 1,
  }) async {
    final data = await _post('/foursomes/$foursomeId/team-play/score/', {
      'slot'       : slot,
      'hole_number': hole,
      'gross_score': gross,
    });
    return TeamPlayRound.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// The hole as the card draws it — one number, or four with the counting
  /// ones flagged.
  /// Omit [hole] to let the server resume — it opens on the first hole this
  /// group has not finished, in ITS play order, which is not hole 1 for a
  /// shotgun start.
  Future<TeamPlayCard> getTeamPlayCard(int foursomeId, [int? hole]) async {
    final q = hole == null ? '' : '?hole=$hole';
    final data = await _get('/foursomes/$foursomeId/team-play/card/$q');
    return TeamPlayCard.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<TeamPlayLeaderboard> getTeamPlayLeaderboard(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/team-play/leaderboard/');
    return TeamPlayLeaderboard.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<TeamPlaySettlement> getTeamPlaySettlement(int tournamentId) async {
    final data = await _get('/tournaments/$tournamentId/team-play/settlement/');
    return TeamPlaySettlement.fromJson(Map<String, dynamic>.from(data as Map));
  }

  /// Register a Live Activity's APNs push token for a round.
  ///
  /// This is the ACTIVITY's token, not the device's — Live Activity updates are
  /// addressed to it, and iOS may reissue it mid-round, so the native side
  /// sends it every time it changes rather than once at start.
  Future<void> registerLiveActivityToken({
    required int roundId,
    required String token,
  }) =>
      // Round 0 is the Following card, which lists every golfer you follow
      // and so belongs to no round.
      roundId == 0
          ? _post('/live-activity/following-token/', {'token': token})
          : _post('/rounds/$roundId/live-activity/token/', {'token': token});

  /// Tell the server the Live Activity is over, so nothing pushes to it.
  Future<void> clearLiveActivityToken({required int roundId}) =>
      roundId == 0
          ? _delete('/live-activity/following-token/')
          : _delete('/rounds/$roundId/live-activity/token/');

  /// Register this install's push-to-start token.
  ///
  /// Deliberately NOT round-scoped: iOS issues one per app install for the
  /// activity type, whether or not anything is running, and the server uses it
  /// to raise a card on a phone that has never opened the round. That is what
  /// puts the board on the lock screens of the golfers who are not scoring.
  ///
  /// [diagnostics] is what the phone can see about itself (iOS version, app
  /// build, whether Live Activities are on), so a push that raises no card can
  /// be explained from the server.
  Future<void> registerLiveActivityStartToken({
    required String token,
    Map<String, dynamic> diagnostics = const {},
  }) =>
      _post('/live-activity/start-token/', {'token': token, ...diagnostics});

  /// Drop it on sign-out — the token outlives the session.
  Future<void> clearLiveActivityStartToken() =>
      _delete('/live-activity/start-token/');

  /// Say why this phone has NO push-to-start token.
  ///
  /// From the server, "Live Activities are switched off" and "iOS never issued
  /// one" look identical — both are simply an absent row. This makes the phone
  /// state its reason so the difference is visible where the round is.
  /// [waiting] true means the app is correctly armed and iOS simply has not
  /// handed a token over yet — the normal state for a second or two after
  /// launch, and not something to log as a fault.
  Future<void> reportLiveActivityStatus(String status,
          {bool waiting = false}) =>
      _post('/live-activity/start-token/',
            {'status': status, 'waiting': waiting});

  /// The Live Activity's opening frame — or, with [isFinal], its closing one.
  ///
  /// Returns null when there is nothing to show: not a Sixes round, or no
  /// segment has begun.  Eligibility is decided on the server so the app never
  /// has to know what makes a round qualify.
  Future<Map<String, dynamic>?> getLiveActivityState({
    required int roundId,
    bool isFinal = false,
  }) async {
    // Round 0 is the Following card (every golfer you follow).
    final data = roundId == 0
        ? await _get('/live-activity/following-state/')
        : await _get('/rounds/$roundId/live-activity/state/'
            '${isFinal ? '?final=1' : ''}');
    final map = Map<String, dynamic>.from(data as Map);
    return map.isEmpty ? null : map;
  }

}
