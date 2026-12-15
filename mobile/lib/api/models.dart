/// api/models.dart
/// Dart data classes mirroring the Django API responses.
/// All fromJson constructors handle null-safety explicitly.

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

import '../utils/team_allowance.dart' show kTeamFormatNames, playsOneBall;

// ---------------------------------------------------------------------------
// Shared formatting helpers
// ---------------------------------------------------------------------------

extension BetUnitFormat on num {
  /// Show whole-dollar amounts without cents ("5"), fractions with two
  /// decimal places ("2.50").  Used on every bet-unit display in the app.
  String formatBet() =>
      this % 1 == 0 ? toInt().toString() : toStringAsFixed(2);
}

// ---------------------------------------------------------------------------
// Auth
// ---------------------------------------------------------------------------

/// Account that the logged-in user belongs to.  The tenant boundary —
/// every Player / Course / Tournament / Round the API returns is owned
/// by this Account.
class AccountInfo {
  final int    id;
  final String name;
  /// When the account (tenant) was created. Used to age off the "Start your
  /// first round" onboarding entry 15 days in. Null if the auth response
  /// predates this field.
  final DateTime? createdAt;

  const AccountInfo({required this.id, required this.name, this.createdAt});

  factory AccountInfo.fromJson(Map<String, dynamic> j) => AccountInfo(
        id:        j['id']   as int,
        name:      j['name'] as String,
        createdAt: j['created_at'] == null
            ? null
            : DateTime.tryParse(j['created_at'] as String),
      );
}

/// One row from /api/account/members/.  Represents an active or
/// inactive user in the current account; admins use this to manage
/// roster + roles.
class Member {
  final int     id;
  final String  username;
  final String  email;
  final String  firstName;
  final String  lastName;
  final bool    isAccountAdmin;
  final bool    isActive;
  final bool    hasPlayerProfile;
  final String? dateJoined;
  final String? lastLogin;

  const Member({
    required this.id,
    required this.username,
    required this.email,
    required this.firstName,
    required this.lastName,
    required this.isAccountAdmin,
    required this.isActive,
    required this.hasPlayerProfile,
    this.dateJoined,
    this.lastLogin,
  });

  String get displayName {
    final full = ('$firstName $lastName').trim();
    return full.isEmpty ? username : full;
  }

  factory Member.fromJson(Map<String, dynamic> j) => Member(
        id:               j['id']               as int,
        username:         j['username']         as String,
        email:            j['email']            as String? ?? '',
        firstName:        j['first_name']       as String? ?? '',
        lastName:         j['last_name']        as String? ?? '',
        isAccountAdmin:   j['is_account_admin'] as bool?   ?? false,
        isActive:         j['is_active']        as bool?   ?? true,
        hasPlayerProfile: j['has_player_profile'] as bool? ?? false,
        dateJoined:       j['date_joined']      as String?,
        lastLogin:        j['last_login']       as String?,
      );
}

class AuthResult {
  final String token;
  /// Login id (Django User.username).  Surfaced so the drawer can
  /// render "Paul Lipkin (paul)" without an extra /auth/me/ round-trip.
  final String username;

  /// Full player profile for this user, included directly in the login
  /// response so we don't have to follow up with a /auth/me/ call.  Null
  /// when the authenticated user has no linked Player (admin/staff).
  final PlayerProfile? player;

  /// True when the Django User has is_staff=True. Staff can create/delete
  /// tournaments regardless of whether they also have a linked player.
  final bool isStaff;

  /// True when this user is an admin within their Account.  Distinct from
  /// is_staff (Django admin site access).  Used to gate the future Manage
  /// Members screen.
  final bool isAccountAdmin;

  /// True for Halved support staff — unlocks the read-only "Support: open
  /// round" tool for diagnosing reported issues across accounts.
  final bool isSupport;

  /// The Account this user belongs to.
  final AccountInfo account;

  /// True when this verify call just SELF-CREATED a brand-new account (the
  /// phone wasn't known before).  The phone-login flow uses it to route a new
  /// user through profile setup instead of straight to the tournaments list.
  /// Always false for password login.
  final bool isNewAccount;

  const AuthResult({
    required this.token,
    required this.username,
    required this.account,
    this.player,
    this.isStaff        = false,
    this.isAccountAdmin = false,
    this.isSupport      = false,
    this.isNewAccount   = false,
  });

  factory AuthResult.fromJson(Map<String, dynamic> j) => AuthResult(
        token:          j['token']    as String,
        username:       j['username'] as String? ?? '',
        isStaff:        j['is_staff']         as bool? ?? false,
        isAccountAdmin: j['is_account_admin'] as bool? ?? false,
        isSupport:      j['is_support']       as bool? ?? false,
        isNewAccount:   j['is_new_account']   as bool? ?? false,
        account:        AccountInfo.fromJson(
                          j['account'] as Map<String, dynamic>),
        player:         j['player'] is Map<String, dynamic>
            ? PlayerProfile.fromJson(j['player'] as Map<String, dynamic>)
            : null,
      );
}

/// Result of GET /api/auth/me/.
class MeResult {
  final String username;
  final bool isStaff;
  final bool isAccountAdmin;
  final bool isSupport;

  /// Whether other members can find this user by NAME when adding players to a
  /// round.  Defaults true; switching it off removes you from name results
  /// only — anyone who already knows your number can still look you up by it.
  final bool discoverableByName;

  final AccountInfo account;
  final PlayerProfile? player;

  const MeResult({
    required this.username,
    required this.account,
    this.isStaff        = false,
    this.isAccountAdmin = false,
    this.isSupport      = false,
    this.discoverableByName = true,
    this.player,
  });

  factory MeResult.fromJson(Map<String, dynamic> j) => MeResult(
        username:       j['username'] as String? ?? '',
        isStaff:        j['is_staff']         as bool? ?? false,
        isAccountAdmin: j['is_account_admin'] as bool? ?? false,
        isSupport:      j['is_support']       as bool? ?? false,
        discoverableByName:
                        j['discoverable_by_name'] as bool? ?? true,
        account:        AccountInfo.fromJson(
                          j['account'] as Map<String, dynamic>),
        player:         j['player'] is Map<String, dynamic>
            ? PlayerProfile.fromJson(j['player'] as Map<String, dynamic>)
            : null,
      );
}

/// Result of GET /api/invite/ — the user's personal invite link + a
/// ready-to-send message for the native share sheet.
class InviteInfo {
  final String code;
  final String url;
  final String shareText;

  const InviteInfo({
    required this.code,
    required this.url,
    required this.shareText,
  });

  factory InviteInfo.fromJson(Map<String, dynamic> j) => InviteInfo(
        code:      j['code']       as String? ?? '',
        url:       j['url']        as String? ?? '',
        shareText: j['share_text'] as String? ?? '',
      );
}

// ---------------------------------------------------------------------------
// Reference data
// ---------------------------------------------------------------------------

class PlayerProfile {
  final int id;
  final String name;
  /// Short display label (≤ 5 chars) used wherever the UI would otherwise
  /// compute initials on the fly (e.g. Sixes team abbreviations).  The
  /// server auto-fills this from the player's initials when left blank,
  /// so it should always be present on responses; local cache / older
  /// payloads fall back to a computed initials string via [displayShort].
  final String shortName;
  final String handicapIndex;
  final bool isPhantom;
  final String email;
  final String phone;
  /// 'M' or 'W' — picks the default tee during round setup. Older
  /// server responses without the field fall back to 'M'.
  final String sex;
  /// ID of the Account member linked to this Player (so they can log
  /// in and record their own scores), or null when the Player has no
  /// linked login.  Editing this via PATCH /api/players/{id}/ is how
  /// the player form's "Linked App User" picker rebinds.
  final int? userId;

  /// True when this golfer has signed up (a registered user's verified phone
  /// matches this golfer's phone). Only populated by GET /api/players/.
  final bool isOnApp;

  /// Not on Halved and no GHIN: a one-round guest.
  final bool isGuest;

  /// This golfer's home course (personal preference), or null when unset.
  /// Pinned to the top of the course picker's default list. `homeCourseName`
  /// is a display label so we don't need a second fetch to render it.
  final int? homeCourseId;
  final String homeCourseName;

  const PlayerProfile({
    required this.id,
    required this.name,
    this.shortName = '',
    required this.handicapIndex,
    required this.isPhantom,
    required this.email,
    this.phone = '',
    this.sex = 'M',
    this.userId,
    this.isOnApp = false,
    this.isGuest = false,
    this.homeCourseId,
    this.homeCourseName = '',
  });

  factory PlayerProfile.fromJson(Map<String, dynamic> j) => PlayerProfile(
        id: j['id'] as int,
        name: j['name'] as String,
        shortName: (j['short_name'] as String?) ?? '',
        handicapIndex: j['handicap_index']?.toString() ?? '0.0',
        isPhantom: j['is_phantom'] as bool? ?? false,
        email: j['email'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        sex: j['sex'] as String? ?? 'M',
        userId: j['user_id'] as int?,
        isOnApp: j['is_on_app'] as bool? ?? false,
        isGuest: j['is_guest'] as bool? ?? false,
        homeCourseId: j['home_course_id'] as int?,
        homeCourseName: prettyCourseName(j['home_course_name'] as String? ?? ''),
      );

  /// Compute a safe fallback initials string from a full name.  Matches
  /// the server-side Player.default_short_name_for() algorithm: first
  /// letters of up to the first two whitespace-separated words,
  /// uppercase, clamped to 5 characters.
  static String computeInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    final take = parts.take(2).where((p) => p.isNotEmpty);
    final s = take.map((p) => p[0].toUpperCase()).join();
    return s.length > 5 ? s.substring(0, 5) : s;
  }

  /// Preferred short label for this player.  Returns [shortName] if set,
  /// otherwise falls back to computed initials — keeps old cached rows
  /// and offline-drafted players working until the next server sync.
  String get displayShort =>
      shortName.isNotEmpty ? shortName : computeInitials(name);

  /// Index to show in the UI — this account's own (editable) copy.  A connected
  /// golfer's index is kept current by server-side propagation on self-edit.
  String get displayHandicap => handicapIndex;
}

/// Tidy a course name for display. GolfCourseAPI title-cases everything, so the
/// "Golf Course" / "Country Club" abbreviations come back as "Gc"/"Cc" — fix
/// those standalone tokens to the conventional "GC"/"CC". Display-only; the
/// course is matched server-side by golf_api_id, never by name.
String prettyCourseName(String raw) => raw.replaceAllMapped(
      RegExp(r'\b(Gc|Cc)\b'),
      (m) => m[1]!.toUpperCase(),
    );

class CourseInfo {
  final int id;
  final String name;
  final String city;
  final String state;
  /// Tees configured on this course.  Populated by GET /courses/
  /// (which prefetches them); empty when this CourseInfo was
  /// inflated from a thinner payload (e.g. round.course).
  final List<CourseTeeSummary> tees;

  /// Where the course is, when the server knows — used to preselect the
  /// course you are standing at (`utils/default_course.dart`). Never sent
  /// anywhere: the match happens on the phone.
  final double? latitude;
  final double? longitude;

  /// Set on the 18-hole course derived from a nine-hole one so it can be
  /// played twice — the id of that nine. Null for every real course.
  final int? doubledOf;

  const CourseInfo({
    required this.id,
    required this.name,
    this.city = '',
    this.state = '',
    this.tees = const [],
    this.latitude,
    this.longitude,
    this.doubledOf,
  });

  /// "City, ST" (or '' when unknown) for display/disambiguation.
  String get location =>
      [city, state].where((s) => s.isNotEmpty).join(', ');

  factory CourseInfo.fromJson(Map<String, dynamic> j) => CourseInfo(
        id: j['id'] as int,
        name: prettyCourseName(j['name'] as String),
        city: j['city'] as String? ?? '',
        state: j['state'] as String? ?? '',
        tees: (j['tees'] as List? ?? const [])
            .map((t) => CourseTeeSummary.fromJson(t as Map<String, dynamic>))
            .toList(),
        // DRF sends a Decimal as a string ("37.891234"), so parse either.
        latitude: double.tryParse('${j['latitude'] ?? ''}'),
        longitude: double.tryParse('${j['longitude'] ?? ''}'),
        doubledOf: j['doubled_of'] as int?,
      );

  @override
  bool operator ==(Object other) => other is CourseInfo && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// A course in the shared catalog (GET /api/catalog/courses/).
class CatalogCourse {
  final int id;
  final String name;
  final String city;
  final String state;
  final int teeCount;
  final bool alreadyInAccount;

  const CatalogCourse({
    required this.id,
    required this.name,
    this.city = '',
    this.state = '',
    this.teeCount = 0,
    this.alreadyInAccount = false,
  });

  String get location =>
      [city, state].where((s) => s.isNotEmpty).join(', ');

  factory CatalogCourse.fromJson(Map<String, dynamic> j) => CatalogCourse(
        id: j['id'] as int,
        name: prettyCourseName(j['name'] as String),
        city: j['city'] as String? ?? '',
        state: j['state'] as String? ?? '',
        teeCount: j['tee_count'] as int? ?? 0,
        alreadyInAccount: j['already_in_account'] as bool? ?? false,
      );
}

/// One row in the unified one-box course search (GET /courses/find/), merging
/// the account's own courses, the shared catalog, and a live GolfCourseAPI
/// search. `source` decides how the client adds it on tap:
///   * 'account' → already owned; select [courseId] directly.
///   * 'catalog' → clone via addCatalogCourse([catalogId]).
///   * 'api'     → import via importApiCourse([golfApiId]).
/// One row of the course finder's Recents: a course this golfer played, when
/// he last played it, and the tees he played from.
///
/// Picking one returns its tees too, so the form can pre-select them.
class RecentPlay {
  final CourseInfo course;
  final DateTime? lastPlayed;
  final String teeName;
  final bool isHome;

  const RecentPlay({
    required this.course,
    this.lastPlayed,
    this.teeName = '',
    this.isHome = false,
  });

  factory RecentPlay.fromJson(Map<String, dynamic> j) => RecentPlay(
        course: CourseInfo.fromJson(j['course'] as Map<String, dynamic>),
        lastPlayed: DateTime.tryParse(j['last_played'] as String? ?? ''),
        teeName: j['tee_name'] as String? ?? '',
        isHome: j['is_home'] as bool? ?? false,
      );
}

/// One finished casual round in this golfer's history: the PRIMARY game he
/// played and when. New Round reads the list to guess which game he wants
/// (`utils/game_suggestions.dart`).
class GameHistoryEntry {
  final String game;
  final DateTime? date;

  const GameHistoryEntry({required this.game, this.date});

  factory GameHistoryEntry.fromJson(Map<String, dynamic> j) => GameHistoryEntry(
        game: j['game'] as String? ?? '',
        date: DateTime.tryParse(j['date'] as String? ?? ''),
      );
}

class CourseHit {
  final String source; // 'account' | 'catalog' | 'api'
  final String name;
  final String city;
  final String state;
  final String country;
  final int? courseId; // source == account
  final int? catalogId; // source == catalog
  final String golfApiId; // source == api (also set on the others when known)
  final bool inAccount;
  final int? teeCount; // null when unknown (api results carry no tee count)

  /// Whole miles from the anchor, on a `near=me` search only; null otherwise.
  ///
  /// **Whole, not a tenth, and the server decides that** — the position it
  /// measured from is cut to two decimal places (~1.1 km), so a tenth would
  /// be a digit nobody has. Parsed as a `num` because `?near=home` reports a
  /// tenth from an exact course position; this client never asks for that.
  final int? distanceMiles;

  const CourseHit({
    required this.source,
    required this.name,
    this.city = '',
    this.state = '',
    this.country = '',
    this.courseId,
    this.catalogId,
    this.golfApiId = '',
    this.inAccount = false,
    this.teeCount,
    this.distanceMiles,
  });

  String get location => [city, state].where((s) => s.isNotEmpty).join(', ');

  factory CourseHit.fromJson(Map<String, dynamic> j) => CourseHit(
        source: j['source'] as String? ?? 'api',
        name: prettyCourseName(j['name'] as String? ?? ''),
        city: j['city'] as String? ?? '',
        state: j['state'] as String? ?? '',
        country: j['country'] as String? ?? '',
        courseId: j['course_id'] as int?,
        catalogId: j['catalog_id'] as int?,
        golfApiId: j['golf_api_id'] as String? ?? '',
        inAccount: j['in_account'] as bool? ?? false,
        teeCount: j['tee_count'] as int?,
        distanceMiles: (j['distance'] as num?)?.round(),
      );
}


/// Compact tee shape nested inside CourseInfo for the manage-courses
/// screen.  No `holes` payload — pull that via `getTees()` if you
/// actually need per-hole par/SI/yards.
class CourseTeeSummary {
  final int     id;
  final String  teeName;
  final int     slope;
  final double  courseRating;
  final int     par;
  final String? sex;
  final int     sortPriority;

  const CourseTeeSummary({
    required this.id,
    required this.teeName,
    required this.slope,
    required this.courseRating,
    required this.par,
    this.sex,
    this.sortPriority = 100,
  });

  factory CourseTeeSummary.fromJson(Map<String, dynamic> j) => CourseTeeSummary(
        id:           j['id'] as int,
        teeName:      j['tee_name'] as String,
        slope:        j['slope'] as int,
        courseRating: double.parse(j['course_rating'].toString()),
        par:          j['par'] as int,
        sex:          j['sex'] as String?,
        sortPriority: j['sort_priority'] as int? ?? 100,
      );
}

class TeeInfo {
  final int id;
  final CourseInfo course;
  final String teeName;
  final int slope;
  final double courseRating;
  final int par;
  /// 'M', 'W', or null (unisex — playable by either sex).  Used to
  /// filter the default-tee picker during round setup.
  final String? sex;
  /// Lower = more default.  Among tees matching a player's sex (plus
  /// unisex tees), the one with the lowest sort_priority is the
  /// pre-selected default.  Defaults to 100 for backward compatibility.
  final int sortPriority;
  /// Per-hole data: 18 dicts with {number, par, stroke_index, yards}.
  /// Populated by GET /api/tees/{id}/; empty when this TeeInfo was
  /// inflated from a list payload (which omits the blob to keep the
  /// list response small).
  final List<Map<String, dynamic>> holes;

  /// Sexes this tee is the suggested default for, derived from the course's
  /// handicap basis. Empty when no basis is set — which is every account
  /// that has not named one, so the shipped `sortPriority` ordering stands
  /// until somebody does.
  final List<String> suggestedForSex;

  /// This is the tee handicaps are measured from.
  final bool isBasis;

  const TeeInfo({
    required this.id,
    required this.course,
    required this.teeName,
    required this.slope,
    required this.courseRating,
    required this.par,
    this.sex,
    this.sortPriority = 100,
    this.holes = const [],
    this.suggestedForSex = const [],
    this.isBasis = false,
  });

  factory TeeInfo.fromJson(Map<String, dynamic> j) => TeeInfo(
        id: j['id'] as int,
        course: CourseInfo.fromJson(j['course'] as Map<String, dynamic>),
        teeName: j['tee_name'] as String,
        slope: j['slope'] as int,
        courseRating: double.parse(j['course_rating'].toString()),
        par: j['par'] as int,
        sex: j['sex'] as String?,
        sortPriority: j['sort_priority'] as int? ?? 100,
        holes: (j['holes'] as List? ?? const [])
            .map((h) => Map<String, dynamic>.from(h as Map))
            .toList(),
        suggestedForSex: ((j['suggested_for_sex'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        isBasis: j['is_basis'] == true,
      );

  String get display => '${course.name} — $teeName';

  /// Total yardage across the 18 holes.  0 when this tee was inflated from a
  /// payload that omits per-hole data (e.g. a nested list); the `/tees/`
  /// endpoint includes holes, so setup screens get a real total.
  int get totalYards =>
      holes.fold(0, (s, h) => s + ((h['yards'] as num?)?.toInt() ?? 0));
}

// ---------------------------------------------------------------------------
// Tournament / Round hierarchy
// ---------------------------------------------------------------------------

class RoundSummary {
  final int id;
  final int courseId;
  final int roundNumber;
  final String date;
  final String courseName;
  final String status;
  final List<String> activeGames;
  final double betUnit;
  /// Cup point values per game type, e.g. {'nassau': 1.0, 'singles': 2.0}.
  /// Set at wizard time; applied automatically in CupRoundSetupScreen.
  final Map<String, double> gamePointValues;
  /// Mixed-cup per-game plan — foursome-equivalent units to build for each game,
  /// e.g. {'nassau': 3, 'singles_18': 1}.  Drives the group-builder worklist.
  final Map<String, int> cupGroupCounts;
  /// Whether this round's groups can still be redrawn — i.e. nobody has
  /// posted a score. NOT the same as `status == 'pending'`, which is what the
  /// Set up button used to gate on: setting a round up flips it to
  /// in_progress, so that test shut the door the instant the draw was saved,
  /// hours before anybody teed off.
  ///
  /// Defaults TRUE on a pending round so an older server, which sends
  /// neither, still offers the first setup.
  final bool canRegroup;

  const RoundSummary({
    required this.id,
    required this.courseId,
    required this.roundNumber,
    required this.date,
    required this.courseName,
    required this.status,
    required this.activeGames,
    required this.betUnit,
    this.gamePointValues = const {},
    this.cupGroupCounts = const {},
    this.canRegroup = false,
  });

  factory RoundSummary.fromJson(Map<String, dynamic> j) => RoundSummary(
        id             : j['id'] as int,
        courseId       : j['course_id'] as int? ?? 0,
        roundNumber    : j['round_number'] as int,
        date           : j['date'] as String,
        courseName     : prettyCourseName(j['course_name'] as String? ?? ''),
        status         : j['status'] as String,
        activeGames    : List<String>.from(j['active_games'] as List? ?? []),
        betUnit        : double.parse(j['bet_unit'].toString()),
        gamePointValues: (j['game_point_values'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, (v as num).toDouble())),
        cupGroupCounts : (j['cup_group_counts'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, (v as num).toInt())),
        // An older server sends neither field. Falling back to the pending
        // test keeps exactly the shipped behaviour there rather than hiding
        // the first setup.
        canRegroup     : j['can_regroup'] as bool? ??
            (j['status'] as String? ?? '') == 'pending',
      );

  String get statusLabel {
    switch (status) {
      case 'in_progress': return 'In Progress';
      case 'complete':    return 'Complete';
      default:            return 'Pending';
    }
  }
}

class Tournament {
  final int id;
  final String name;
  final String startDate;
  final String? endDate;
  final List<RoundSummary> rounds;
  final int totalRounds;
  final List<String> activeGames;
  /// False for another account's event you are PLAYING in. The card uses it
  /// to withhold the TD's controls: a guest is often an admin of his own
  /// account, so admin alone would put Delete on somebody else's tournament.
  /// Defaults to true, so an older server reads exactly as it always did.
  final bool isOwn;
  /// Whose event it is, for a guest. Null on your own.
  final String? hostName;

  /// Whether this event can play a Dream Round, and whether it already is —
  /// `{available, reason, configured, offer}`.
  ///
  /// **From the server, not worked out here.** The rule is
  /// `services.dream_round.dream_round_available`; a phone re-deriving it from
  /// [rounds] would be a second copy of it. Empty on an older server, which
  /// reads as no offer and draws no button.
  final Map<String, dynamic> dreamRoundOffer;

  const Tournament({
    required this.id,
    required this.name,
    required this.startDate,
    this.endDate,
    required this.rounds,
    this.totalRounds = 1,
    this.activeGames = const [],
    this.isOwn = true,
    this.hostName,
    this.dreamRoundOffer = const {},
  });

  factory Tournament.fromJson(Map<String, dynamic> j) => Tournament(
        id: j['id'] as int,
        name: j['name'] as String,
        startDate: j['start_date'] as String,
        endDate: j['end_date'] as String?,
        rounds: (j['rounds'] as List? ?? [])
            .map((r) => RoundSummary.fromJson(r as Map<String, dynamic>))
            .toList(),
        totalRounds: j['total_rounds'] as int? ?? 1,
        activeGames: (j['active_games'] as List? ?? [])
            .map((g) => g as String)
            .toList(),
        isOwn: j['is_own'] as bool? ?? true,
        hostName: j['host_name'] as String?,
        dreamRoundOffer: Map<String, dynamic>.from(
            (j['dream_round_offer'] as Map?) ?? const {}),
      );
}

/// Low Net Championship configuration (tournament-level).
class LowNetChampionshipSetup {
  final String handicapMode;
  final int netPercent;
  final double entryFee;
  final List<Map<String, dynamic>> payouts;

  const LowNetChampionshipSetup({
    required this.handicapMode,
    required this.netPercent,
    required this.entryFee,
    required this.payouts,
  });

  factory LowNetChampionshipSetup.fromJson(Map<String, dynamic> j) =>
      LowNetChampionshipSetup(
        handicapMode: j['handicap_mode'] as String? ?? 'net',
        netPercent: j['net_percent'] as int? ?? 100,
        entryFee: (j['entry_fee'] as num? ?? 0).toDouble(),
        payouts: (j['payouts'] as List? ?? [])
            .map((p) => Map<String, dynamic>.from(p as Map))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'handicap_mode': handicapMode,
        'net_percent': netPercent,
        'entry_fee': entryFee,
        'payouts': payouts,
      };
}

/// Lightweight summary of an in-progress casual round, used in the
/// Casual Rounds list screen.
class CasualRoundSummary {
  final int    id;
  final String date;
  final String courseName;
  final String status;
  final List<String> activeGames;
  /// True when the Nassau is Overall-only — i.e. the "18-Hole Match" shortcut —
  /// so the list shows "18-Hole Match" instead of "Nassau".
  final bool   isEighteenHoleMatch;
  /// A Nassau whose saved game is Claremont — named Claremont everywhere.
  final bool   isClaremont;
  final double betUnit;
  /// Highest hole number with any score entered; 0 = not started yet.
  final int    currentHole;
  /// Player ID of whoever created the round; null for legacy rounds.
  final int?   createdByPlayerId;
  /// The single foursome for this casual round; null if not yet set up.
  final int?   foursomeId;
  /// All real players across all foursomes.
  final List<CasualRoundPlayer> players;
  /// Stored primary game (null on legacy rounds → derive from activeGames).
  final String? primaryGame;
  /// The requesting player's id, so the card can list them first.
  final int?   myPlayerId;
  /// My gross total — populated on COMPLETED rounds only (null in-progress).
  final int?   myGross;
  /// My net settlement across every nettable game — COMPLETED rounds only
  /// (null in-progress; null too when no nettable game is configured).
  final double? myNet;

  const CasualRoundSummary({
    required this.id,
    required this.date,
    required this.courseName,
    required this.status,
    required this.activeGames,
    this.isEighteenHoleMatch = false,
    this.isClaremont = false,
    required this.betUnit,
    required this.currentHole,
    this.createdByPlayerId,
    this.foursomeId,
    required this.players,
    this.primaryGame,
    this.myPlayerId,
    this.myGross,
    this.myNet,
  });

  factory CasualRoundSummary.fromJson(Map<String, dynamic> j) =>
      CasualRoundSummary(
        id:                  j['id'] as int,
        date:                j['date'] as String,
        courseName:          prettyCourseName(j['course_name'] as String),
        status:              j['status'] as String,
        activeGames:         List<String>.from(j['active_games'] as List? ?? []),
        isEighteenHoleMatch: j['is_eighteen_hole_match'] as bool? ?? false,
        isClaremont: j['is_claremont'] as bool? ?? false,
        betUnit:             double.parse(j['bet_unit'].toString()),
        currentHole:         j['current_hole'] as int? ?? 0,
        createdByPlayerId:   j['created_by_player_id'] as int?,
        foursomeId:          j['foursome_id'] as int?,
        players:             (j['players'] as List? ?? [])
            .map((p) => CasualRoundPlayer.fromJson(p as Map<String, dynamic>))
            .toList(),
        primaryGame:         j['primary_game'] as String?,
        myPlayerId:          j['my_player_id'] as int?,
        myGross:             j['my_gross'] as int?,
        myNet:               (j['my_net'] as num?)?.toDouble(),
      );
}

/// A read-only round from ANOTHER account that a friend added you to
/// (GET /api/rounds/shared-with-me/). Tapping it opens the leaderboard.
class SharedRoundSummary {
  final int    id;
  final String date;
  final String courseName;
  final String status;
  final List<String> activeGames;
  /// True when this round's Nassau is really the "18-Hole Match" shortcut
  /// (Overall-only, heads-up). Defaults false for tournament follows.
  final bool isEighteenHoleMatch;
  /// A Nassau whose saved game is Claremont — named Claremont everywhere.
  final bool isClaremont;
  /// Highest hole a real player has scored; 0 = not started, null = unknown
  /// (e.g. a tournament follow that carries status, not hole progress).
  final int? currentHole;
  /// Source group label — the round creator's name, or the account name.
  final String groupLabel;
  /// The name of the player (in that group) that matched your phone.
  final String yourName;
  /// True when [id] is a TOURNAMENT id (a whole event you're watching) rather
  /// than a single round — routes to the tournament leaderboard.
  final bool isTournament;

  /// The event a watched ROUND belongs to, when it belongs to one.
  ///
  /// **Separate from [isTournament] on purpose.** That flag says what [id]
  /// IS, and `openWatchedRound` reads it that way — so a tournament round
  /// cannot be marked with it without sending a round id where a tournament
  /// id is expected. This says what the round is PART of, which is a
  /// different question and the one the list screens need: a round of an
  /// event belongs under Tournaments, and still opens the round's own board.
  final int?    tournamentId;
  final String? tournamentName;
  final int?    roundNumber;

  /// A Foursome Play round, whose board is the tournament's team table.
  /// Read ONLY through `roundLeaderboardRoute` — the generic round board
  /// builds its tabs from the round's games, a Foursome Play round has none,
  /// and it falls through to "No championship games configured".
  final bool    isTeamPlayRound;

  /// True when the row is here because I FOLLOW a golfer in it (rather than
  /// being invited). Changes what Stop watching asks — see
  /// `utils/stop_watching.dart` — and puts `following <Name>` on the row.
  final bool    viaFollow;
  final String? followedName;

  /// Where this row belongs: the Tournaments list, or Casual Rounds.
  ///
  /// The one place the two screens ask, so they cannot drift into showing a
  /// row twice or not at all.
  bool get belongsUnderTournaments => isTournament || tournamentId != null;

  /// What to call it in a list. A tournament round says which event and which
  /// round, because `Paul Lipkin` under Tournaments names a person where the
  /// reader is looking for an event.
  String get listLabel {
    if (tournamentName == null) return groupLabel;
    return roundNumber == null
        ? tournamentName!
        : '$tournamentName · Round $roundNumber';
  }

  const SharedRoundSummary({
    required this.id,
    required this.date,
    required this.courseName,
    required this.status,
    required this.activeGames,
    this.isEighteenHoleMatch = false,
    this.isClaremont = false,
    this.currentHole,
    required this.groupLabel,
    required this.yourName,
    this.isTournament = false,
    this.tournamentId,
    this.tournamentName,
    this.roundNumber,
    this.isTeamPlayRound = false,
    this.viaFollow = false,
    this.followedName,
  });

  factory SharedRoundSummary.fromJson(Map<String, dynamic> j) =>
      SharedRoundSummary(
        id:           j['id'] as int,
        date:         j['date'] as String? ?? '',
        courseName:   prettyCourseName(j['course_name'] as String? ?? ''),
        status:       j['status'] as String? ?? '',
        activeGames:  List<String>.from(j['active_games'] as List? ?? []),
        isEighteenHoleMatch: j['is_eighteen_hole_match'] as bool? ?? false,
        isClaremont: j['is_claremont'] as bool? ?? false,
        currentHole:  j['current_hole'] as int?,
        groupLabel:   j['group_label'] as String? ?? '',
        yourName:     j['your_name'] as String? ?? '',
        isTournament: j['is_tournament'] as bool? ?? false,
        // Absent on an older server, which simply means every watched round
        // keeps filing as casual — what it did before these existed.
        tournamentId:   j['tournament_id'] as int?,
        tournamentName: j['tournament_name'] as String?,
        roundNumber:    j['round_number'] as int?,
        isTeamPlayRound: j['is_team_play_round'] as bool? ?? false,
        viaFollow:    j['via_follow'] as bool? ?? false,
        followedName: j['followed_name'] as String?,
      );
}

/// A round in ANOTHER account that a TD designated me to score
/// (GET /api/rounds/scoring-for-me/). Opening it goes to the round screen.
class ScoringRound {
  final int    id;
  final String date;
  final String courseName;
  final String status;
  final List<String> activeGames;
  /// True when this round's Nassau is really the "18-Hole Match" shortcut
  /// (Overall-only, heads-up). Defaults false for tournament rounds.
  final bool   isEighteenHoleMatch;
  /// A Nassau whose saved game is Claremont — named Claremont everywhere.
  final bool   isClaremont;
  /// Highest hole a real player has scored; 0 = not started, null = unknown.
  final int?   currentHole;
  final String groupLabel;
  final bool   isTournament;
  /// The foursome I'm scoring.
  final int    yourFoursomeId;

  const ScoringRound({
    required this.id,
    required this.date,
    required this.courseName,
    required this.status,
    required this.activeGames,
    this.isEighteenHoleMatch = false,
    this.isClaremont = false,
    this.currentHole,
    required this.groupLabel,
    required this.isTournament,
    required this.yourFoursomeId,
  });

  factory ScoringRound.fromJson(Map<String, dynamic> j) => ScoringRound(
        id:             j['id'] as int,
        date:           j['date'] as String? ?? '',
        courseName:     prettyCourseName(j['course_name'] as String? ?? ''),
        status:         j['status'] as String? ?? '',
        activeGames:    List<String>.from(j['active_games'] as List? ?? []),
        isEighteenHoleMatch: j['is_eighteen_hole_match'] as bool? ?? false,
        isClaremont: j['is_claremont'] as bool? ?? false,
        currentHole:    j['current_hole'] as int?,
        groupLabel:     j['group_label'] as String? ?? '',
        isTournament:   j['is_tournament'] as bool? ?? false,
        yourFoursomeId: j['your_foursome_id'] as int? ?? 0,
      );
}

/// One message in a round's chat/event feed
/// (GET/POST /api/rounds/<id>/messages/). Maps to the backend `Message`:
/// a human `user` post or a server `event` announcement.
class ChatMessage {
  /// Server message id. For an outbound message still queued locally (not yet
  /// confirmed by the server) this is a NEGATIVE synthetic id derived from the
  /// local queue row, so optimistic bubbles sort after real ones and never
  /// collide with server ids.
  final int    id;
  /// 'user' (human chat) or 'event' (server announcement).
  final String kind;
  final int?   authorId;
  final String? authorName;
  final String? authorShort;
  final String body;
  /// Event payload (type, hole, player, value …) — drives rich event rendering.
  /// Empty for human chat.
  final Map<String, dynamic> data;
  final DateTime createdAt;
  /// True for an optimistic local copy that hasn't been confirmed by the server
  /// yet (still in the outbound SyncService queue). Rendered as "sending…".
  final bool   pending;

  const ChatMessage({
    required this.id,
    required this.kind,
    this.authorId,
    this.authorName,
    this.authorShort,
    required this.body,
    this.data = const {},
    required this.createdAt,
    this.pending = false,
  });

  bool get isEvent => kind == 'event';

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id:          j['id'] as int,
        kind:        j['kind'] as String? ?? 'user',
        authorId:    j['author_id'] as int?,
        authorName:  j['author_name'] as String?,
        authorShort: j['author_short'] as String?,
        body:        j['body'] as String? ?? '',
        data:        (j['data'] as Map?)?.cast<String, dynamic>() ?? const {},
        createdAt:   DateTime.tryParse(j['created_at'] as String? ?? '')
                         ?.toLocal() ??
                     DateTime.now(),
        pending:     false,
      );

  /// JSON shape used to cache server messages locally (round it through
  /// fromJson on read). Mirrors the API payload.
  Map<String, dynamic> toCacheJson() => {
        'id':           id,
        'kind':         kind,
        'author_id':    authorId,
        'author_name':  authorName,
        'author_short': authorShort,
        'body':         body,
        'data':         data,
        'created_at':   createdAt.toUtc().toIso8601String(),
      };
}

/// The GET /api/rounds/<id>/messages/ payload: the message page plus the
/// caller's unread count and their own player id (to right-align own bubbles).
class RoundMessagesResult {
  final List<ChatMessage> messages;
  final int unread;
  final int? myPlayerId;

  const RoundMessagesResult({
    required this.messages,
    required this.unread,
    this.myPlayerId,
  });

  factory RoundMessagesResult.fromJson(Map<String, dynamic> j) =>
      RoundMessagesResult(
        messages: (j['messages'] as List? ?? [])
            .map((m) => ChatMessage.fromJson(m as Map<String, dynamic>))
            .toList(),
        unread:     j['unread'] as int? ?? 0,
        myPlayerId: j['my_player_id'] as int?,
      );
}

class CasualRoundPlayer {
  final int    id;
  final String name;
  final String shortName;

  const CasualRoundPlayer({
    required this.id,
    required this.name,
    required this.shortName,
  });

  factory CasualRoundPlayer.fromJson(Map<String, dynamic> j) =>
      CasualRoundPlayer(
        id:        j['id'] as int,
        name:      j['name'] as String,
        shortName: (j['short_name'] as String?) ?? '',
      );
}

class Membership {
  final int id;
  final PlayerProfile player;
  final TeeInfo? tee;
  final int courseHandicap;
  final int playingHandicap;
  /// A playing handicap forced from an externally-managed card (Golf Genius,
  /// a club sheet). When set it IS the strokes for the round — the golfer's
  /// index is ignored and no game allowance is applied on top. Null = computed.
  final int? playingHandicapOverride;
  /// Cup TournamentTeam colour name (e.g. "Red", "Tilden Blue", "Green")
  /// when the player is assigned to a team in the round's tournament.
  /// Null on casual rounds or for unaffiliated players.  Mobile resolves
  /// to a Color via resolveTripleCupTeamColor().
  final String? cupTeamColour;
  /// Cup TournamentTeam display name — same null-rules as cupTeamColour.
  final String? cupTeamName;
  /// True when this member is the designated scorer for the foursome
  /// (delegated cross-account score entry, Friends Phase 2b).
  final bool isScorer;

  /// Hides this golfer's round from HIS followers (Follow a golfer).
  final bool privateFromFollowers;

  /// Mid-round withdrawal: the last hole this player completed before
  /// withdrawing ("can't continue").  Null = played the full round.  They're
  /// not expected on holes after this; their earlier scores stand.
  final int? withdrewAfterHole;

  /// True if the hole right after [withdrewAfterHole] was abandoned by the
  /// whole group when this player withdrew (voided for everyone).
  final bool withdrewKilledNextHole;
  /// `{hole: tee name}` when this golfer is on a COMBO set — which tee he
  /// plays on each hole, derived server-side from the yardages.
  ///
  /// Empty for an ordinary tee AND for a combo the course data cannot resolve;
  /// from the reader's side those are the same thing, so the chip is simply
  /// not drawn. The whole map arrives at once because the answer is fixed at
  /// setup — it is present on all eighteen holes or none, and never appears
  /// and disappears mid-round.
  final Map<int, String> comboTeeByHole;

  /// The tee for one hole, or null when this golfer is not on a combo.
  String? comboTeeOnHole(int hole) => comboTeeByHole[hole];

  const Membership({
    required this.id,
    required this.player,
    this.tee,
    required this.courseHandicap,
    required this.playingHandicap,
    this.playingHandicapOverride,
    this.cupTeamColour,
    this.cupTeamName,
    this.isScorer = false,
    this.privateFromFollowers = false,
    this.withdrewAfterHole,
    this.withdrewKilledNextHole = false,
    this.comboTeeByHole = const {},
  });

  /// True when this member has withdrawn and is out for [hole] (1-based).
  bool isWithdrawnOnHole(int hole) =>
      withdrewAfterHole != null && hole > withdrewAfterHole!;

  factory Membership.fromJson(Map<String, dynamic> j) => Membership(
        id: j['id'] as int,
        player: PlayerProfile.fromJson(j['player'] as Map<String, dynamic>),
        tee: j['tee'] != null ? TeeInfo.fromJson(j['tee'] as Map<String, dynamic>) : null,
        courseHandicap: j['course_handicap'] as int? ?? 0,
        playingHandicap: j['playing_handicap'] as int? ?? 0,
        playingHandicapOverride: j['playing_handicap_override'] as int?,
        cupTeamColour: j['cup_team_colour'] as String?,
        cupTeamName:   j['cup_team_name']   as String?,
        isScorer:      j['is_scorer'] as bool? ?? false,
        privateFromFollowers: j['private_from_followers'] as bool? ?? false,
        withdrewAfterHole:      j['withdrew_after_hole'] as int?,
        withdrewKilledNextHole: j['withdrew_killed_next_hole'] as bool? ?? false,
        comboTeeByHole: {
          for (final e in ((j['combo_tee_by_hole'] as Map?) ?? const {}).entries)
            if (int.tryParse(e.key.toString()) != null)
              int.parse(e.key.toString()): e.value.toString(),
        },
      );
}

class Foursome {
  final int id;
  final int groupNumber;
  /// Optional custom group name (e.g. a team name). Blank = use "Group N".
  final String name;
  final bool hasPhantom;
  final List<int> pinkBallOrder;
  final List<Membership> memberships;
  /// Per-foursome game override.  Empty = inherit from Round.active_games.
  final List<String> activeGames;
  /// Game keys for which a config/model row already exists (read-only,
  /// computed by FoursomeSerializer.get_configured_games).
  final List<String> configuredGames;
  /// Scheduled tee time, e.g. "08:00" or null if not set.
  final String? teeTime;
  /// True iff at least one hole has been scored for this foursome.
  /// Drives "Start Match" vs "Continue Match" on the hub.
  ///
  /// **No longer the gate for Tees & Handicaps** — see [setupEditable]. It was,
  /// which matched the old server rule exactly and so would have hidden the
  /// edit window the day that rule changed.
  final bool hasAnyScore;
  /// Whether setup — tees, forced handicaps, teams — can still be corrected.
  ///
  /// The server's answer, not the client's: it knows the ceiling is three
  /// scored holes and that a Banker round has no window at all. Counting to
  /// three here would be an eleventh copy of a rule that exists in one place
  /// on purpose.
  ///
  /// Defaults TRUE so an older server (which sends neither field) behaves as
  /// it always did rather than hiding the button everywhere.
  final bool setupEditable;
  /// `2 of 3 holes used` — how much of the window is gone, for the button's
  /// subtitle. Empty before the first score and once the window has closed.
  final String setupEditNote;
  /// True when the viewer is a designated (phone-matched) scorer of THIS
  /// foursome — so a cross-account scorer can score + edit tees for their group.
  final bool youScore;
  /// Shotgun start: this group's own starting hole (null = inherit the round's
  /// starting_hole), and a display-only tee-slot label ("A"/"B") shown as
  /// "7A"/"7B" when two groups share a hole.
  final int? startingHole;

  /// This group is scoring on PAPER — it will never enter its own scores, so
  /// the TD transcribes the card. Declared by him, not derived: a group with
  /// no scores yet might be on paper or might just be slow, and the first is
  /// his job while the second sorts itself out.
  final bool paperCard;

  /// **False only for a group a SPARSE 40 Balls has left out**, so the ball
  /// picker does not come up for a group that is not playing for it.
  ///
  /// Defaults TRUE, which is the answer on every round with no narrowing —
  /// including a round where the game is active but not yet configured, where
  /// the picker has always shown. A server that sends nothing therefore
  /// behaves exactly as it did.
  final bool playsFortyBalls;
  final String shotgunSlot;

  const Foursome({
    required this.id,
    required this.groupNumber,
    this.name = '',
    required this.hasPhantom,
    required this.pinkBallOrder,
    required this.memberships,
    this.activeGames     = const [],
    this.configuredGames = const [],
    this.teeTime,
    this.hasAnyScore     = false,
    this.setupEditable   = true,
    this.setupEditNote   = '',
    this.youScore        = false,
    this.startingHole,
    this.paperCard       = false,
    this.playsFortyBalls = true,
    this.shotgunSlot     = '',
  });

  factory Foursome.fromJson(Map<String, dynamic> j) => Foursome(
        id:              j['id'] as int,
        groupNumber:     j['group_number'] as int,
        name:            (j['name'] as String?)?.trim() ?? '',
        hasPhantom:      j['has_phantom'] as bool? ?? false,
        pinkBallOrder:   List<int>.from(j['pink_ball_order'] as List? ?? []),
        activeGames:     List<String>.from(j['active_games'] as List? ?? []),
        configuredGames: List<String>.from(j['configured_games'] as List? ?? []),
        teeTime:         j['tee_time'] as String?,
        hasAnyScore:     j['has_any_score'] as bool? ?? false,
        setupEditable:   j['setup_editable'] as bool? ?? true,
        setupEditNote:   (j['setup_edit_note'] as String?)?.trim() ?? '',
        youScore:        j['you_score'] as bool? ?? false,
        paperCard:       j['paper_card'] as bool? ?? false,
        playsFortyBalls: j['plays_forty_balls'] as bool? ?? true,
        startingHole:    j['starting_hole'] as int?,
        shotgunSlot:     (j['shotgun_slot'] as String?)?.trim() ?? '',
        memberships:     (j['memberships'] as List? ?? [])
            .map((m) => Membership.fromJson(m as Map<String, dynamic>))
            .toList(),
      );

  List<Membership> get realPlayers =>
      memberships.where((m) => !m.player.isPhantom).toList();

  /// This is my group: I am in it, or (in somebody else's event, where my
  /// golfer is a different row) I am the phone-matched scorer for it.
  bool isMine(int? myPlayerId) =>
      youScore || (myPlayerId != null && containsPlayer(myPlayerId));

  bool containsPlayer(int playerId) =>
      memberships.any((m) => m.player.id == playerId);

  /// Display label — the custom [name] if set, else "Group N".
  String get label => name.isNotEmpty ? name : 'Group $groupNumber';
}

class Round {
  final int id;
  final int roundNumber;
  final String date;
  final CourseInfo course;
  final String status;
  final List<String> activeGames;
  /// The casual round's PRIMARY game (owns score entry + config), as chosen in
  /// the picker. Null for tournament/legacy rounds → derive from activeGames.
  /// Resolve via `resolvePrimary(round.primaryGame, round.activeGames)`.
  final String? primaryGame;
  final double betUnit;
  /// 'gross' | 'net' | 'strokes_off' — set at round level for tournaments.
  final String handicapMode;
  /// Percentage of handicap applied when mode=net (0–200, default 100).
  final int netPercent;
  /// USGA-style max score: when true, every per-hole score is capped at
  /// net par + 2 for game scoring (Net and Strokes-Off only; Gross mode
  /// games ignore the cap).  Stored gross scores are unaffected.
  final bool netMaxDoubleBogey;
  /// True when this is the last round of a multi-round tournament —
  /// where the day bet lives, and only there.
  final bool isFinalRound;
  /// True when the day bet is actually SET UP on this round. [isFinalRound]
  /// says one could be; this says one is. The hub draws its configure button
  /// off this, so turning the switch off on the side games screen takes the
  /// button with it instead of leaving a route into a bet nobody is playing.
  final bool hasDayBet;

  /// This round's Nassau is Claremont (variant='claremont'), so it is named
  /// Claremont rather than Nassau.
  final bool isClaremont;

  /// Whether the round-level skins pool has a roster yet.
  /// `activeGames` contains `multi_skins` says the round is playing one;
  /// this says it is set up, so the hub's button can read *Set up* before
  /// it reads *Edit*. Round-level, so it cannot ride in a foursome's
  /// `configuredGames`.
  final bool hasSkinsPool;

  /// **The game this round is SCORED on and does not say it is playing** —
  /// `low_net_round` or `stableford` on an individual-play tournament round,
  /// null on every casual round.
  ///
  /// An individual-play tournament sets its scoring method once, on the
  /// tournament, so the ROUND's [activeGames] carries only its side games. A
  /// stroke-play round with a Multi-Group Skins pool therefore reads as a
  /// skins round to anything that asks the round what it is playing — which
  /// is how it got the pool's standings card, the pool as its primary game,
  /// and no stroke-play entry at all.
  ///
  /// Null from a server that predates it, so an older server is unchanged.
  final String? scoringGame;
  final List<Foursome> foursomes;
  /// True when this round has been configured via CupRoundSetupScreen
  /// (i.e. a RyderCupRoundConfig exists on the backend).
  /// When true, score entry skips all game setup screens.
  final bool isCupRound;
  /// True when this round belongs to a Team Play tournament with its config
  /// saved. The card is a different shape — one number a hole for a scramble,
  /// four with a live count for a shamble — so the hub dispatches on this
  /// rather than on the universal score-entry screen.
  final bool isTeamPlayRound;
  /// Team Play only: the format, the team size, and — for an own-ball format
  /// — how many scores count on each hole. The standard score-entry screen
  /// reads the counts to tint the ones that count.
  final String? teamPlayFormat;
  /// Four or two. Pairs are the same shape with the size set to two.
  final int?    teamPlaySize;
  final Map<int, int> teamPlayBallCounts;
  /// Parent tournament id, or null for a standalone casual round.  Used by the
  /// round hub to fetch the cup standings (live tally).
  final int? tournamentId;
  final String? tournamentName;
  /// Nobody has teed off, so the groups can still be redrawn.
  final bool canRegroup;
  /// Irish Rumble balls-per-segment config — list of
  /// {start_hole, end_hole, balls_to_count} maps.  Empty when IR is not active.
  final List<Map<String, dynamic>> irBallsConfig;
  /// Short token used by the public spectator URL (/watch/<token>/).
  /// Null on legacy rounds that haven't been re-saved post-migration.
  final String? watchToken;
  /// True only for this round's TD/organizer (round is in the viewer's account
  /// and they're an admin). A cross-account designated scorer gets false, so
  /// the app hides TD config and shows only score entry + tee editing.
  final bool canManage;
  /// True for a standalone casual round (no parent tournament).  Drives the
  /// game-name title + Exit action on the round hub.
  final bool isCasual;
  /// True when every foursome has scored every hole it's expected to play.
  final bool allHolesScored;
  /// Count of expected-but-unscored holes across all foursomes (0 = done).
  final int holesRemaining;
  /// Holes where SOME golfer still has no score, but not nobody.
  ///
  /// The server completes a round on hole COVERAGE — any score on a hole
  /// counts, because an alt-shot hole only ever has one partner posting. So
  /// this gates nothing; it is what lets the hub warn in the same cases
  /// score entry does, instead of the two screens disagreeing.
  final List<int> holesAwaiting;
  /// Holes with NO score at all — `holesRemaining` as a list, so a
  /// dialog can name them.
  final List<int> holesUnscored;
  /// How many holes this round plays (9 or 18). See docs/hole-flexibility.md.
  final int numHoles;
  /// The hole the round starts on (1 = normal). For a shotgun each foursome
  /// may override this per group (Foursome.startingHole).
  final int startingHole;

  const Round({
    required this.id,
    required this.roundNumber,
    required this.date,
    required this.course,
    required this.status,
    required this.activeGames,
    this.primaryGame,
    required this.betUnit,
    this.handicapMode = 'net',
    this.netPercent   = 100,
    this.netMaxDoubleBogey = true,
    required this.foursomes,
    this.isCupRound    = false,
    this.isFinalRound  = false,
    this.hasDayBet     = false,
    this.isClaremont   = false,
    this.hasSkinsPool  = false,
    this.scoringGame,
    this.isTeamPlayRound = false,
    this.teamPlayFormat,
    this.teamPlaySize,
    this.teamPlayBallCounts = const {},
    this.tournamentId,
    this.tournamentName,
    this.canRegroup = false,
    this.irBallsConfig = const [],
    this.watchToken,
    this.canManage     = false,
    this.isCasual       = false,
    this.allHolesScored = false,
    this.holesRemaining = 0,
    this.holesAwaiting = const [],
    this.holesUnscored = const [],
    this.numHoles     = 18,
    this.startingHole = 1,
  });

  factory Round.fromJson(Map<String, dynamic> j) => Round(
        id:           j['id'] as int,
        roundNumber:  j['round_number'] as int,
        date:         j['date'] as String,
        course:       CourseInfo.fromJson(j['course'] as Map<String, dynamic>),
        status:       j['status'] as String,
        activeGames:  List<String>.from(j['active_games'] as List? ?? []),
        primaryGame:  j['primary_game'] as String?,
        betUnit:      double.parse(j['bet_unit'].toString()),
        handicapMode: j['handicap_mode'] as String? ?? 'net',
        netPercent:   j['net_percent']   as int?    ?? 100,
        netMaxDoubleBogey: j['net_max_double_bogey'] as bool? ?? true,
        isCupRound:   j['is_cup_round']  as bool?   ?? false,
        isFinalRound: j['is_final_round'] as bool? ?? false,
        hasDayBet:    j['has_day_bet'] as bool? ?? false,
        isClaremont:  j['is_claremont'] as bool? ?? false,
        hasSkinsPool: j['has_skins_pool'] as bool? ?? false,
        scoringGame: j['scoring_game'] as String?,
        isTeamPlayRound: j['is_team_play_round'] as bool? ?? false,
        teamPlayFormat: (j['team_play'] as Map?)?['format'] as String?,
        teamPlaySize  : (j['team_play'] as Map?)?['team_size'] as int?,
        teamPlayBallCounts: {
          for (final e in Map<String, dynamic>.from(
                  ((j['team_play'] as Map?)?['ball_counts'] ?? {}) as Map)
              .entries)
            int.parse(e.key): e.value as int,
        },
        tournamentId: j['tournament_id'] as int?,
        tournamentName: j['tournament_name'] as String?,
        canRegroup: j['can_regroup'] as bool? ?? false,
        watchToken:   j['watch_token']   as String?,
        canManage:    j['can_manage']    as bool?   ?? false,
        isCasual:       j['is_casual']        as bool? ?? false,
        allHolesScored: j['all_holes_scored'] as bool? ?? false,
        holesRemaining: j['holes_remaining']  as int?  ?? 0,
        holesAwaiting: [
          for (final h in (j['holes_awaiting'] as List? ?? const []))
            if (h is int) h,
        ],
        holesUnscored: [
          for (final h in (j['holes_unscored'] as List? ?? const []))
            if (h is int) h,
        ],
        numHoles:     j['num_holes']     as int? ?? 18,
        startingHole: j['starting_hole'] as int? ?? 1,
        irBallsConfig: (j['ir_balls_config'] as List? ?? [])
            .map((s) => Map<String, dynamic>.from(s as Map))
            .toList(),
        foursomes:    (j['foursomes'] as List? ?? [])
            .map((f) => Foursome.fromJson(f as Map<String, dynamic>))
            .toList(),
      );

  /// Returns the balls-to-count for a given hole number, or null if not configured.
  int? irBallsForHole(int hole) {
    for (final seg in irBallsConfig) {
      final start = seg['start_hole'] as int? ?? 0;
      final end   = seg['end_hole']   as int? ?? 0;
      if (hole >= start && hole <= end) return seg['balls_to_count'] as int?;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Scorecard
// ---------------------------------------------------------------------------

class HoleScoreEntry {
  final int playerId;
  final String playerName;
  final int holeNumber;
  /// THIS PLAYER'S OWN stroke index on this hole (from their own tee).
  /// Distinct from [ScorecardHole.strokeIndex], which is the shared
  /// first-player SI.  Needed for per-match handicap calculations
  /// (e.g. Strokes-Off) in mixed men's/women's foursomes where a
  /// hole's SI on women's tees may differ from men's.  Falls back to
  /// 18 when missing on legacy payloads.
  final int strokeIndex;
  /// THIS PLAYER'S OWN par for this hole — can differ from
  /// [ScorecardHole.par] on courses where forward tees play a long
  /// par-4 as a par-5 (etc.).  Used by the entry screen's hole header
  /// to show slashed values when players are on different tees.
  final int par;
  /// THIS PLAYER'S OWN yardage for this hole (null if not set on the
  /// tee).  Used by the entry screen's hole header to show slashed
  /// values when players are on different tees.
  final int? yards;
  final int? grossScore;
  final int handicapStrokes;
  final int? netScore;
  final int? stablefordPoints;

  const HoleScoreEntry({
    required this.playerId,
    required this.playerName,
    required this.holeNumber,
    this.strokeIndex = 18,
    this.par = 4,
    this.yards,
    this.grossScore,
    required this.handicapStrokes,
    this.netScore,
    this.stablefordPoints,
  });

  factory HoleScoreEntry.fromJson(Map<String, dynamic> j) => HoleScoreEntry(
        playerId: j['player_id'] as int? ?? 0,
        playerName: j['player_name'] as String? ?? '',
        holeNumber: j['hole_number'] as int? ?? 0,
        strokeIndex: j['stroke_index'] as int? ?? 18,
        par: j['par'] as int? ?? 4,
        yards: j['yards'] as int?,
        grossScore: j['gross_score'] as int?,
        handicapStrokes: j['handicap_strokes'] as int? ?? 0,
        netScore: j['net_score'] as int?,
        stablefordPoints: j['stableford_points'] as int?,
      );
}

class ScorecardHole {
  final int holeNumber;
  final int par;
  final int strokeIndex;
  final int? yards;
  final List<HoleScoreEntry> scores;

  const ScorecardHole({
    required this.holeNumber,
    required this.par,
    required this.strokeIndex,
    this.yards,
    required this.scores,
  });

  factory ScorecardHole.fromJson(Map<String, dynamic> j) => ScorecardHole(
        holeNumber: j['hole_number'] as int,
        par: j['par'] as int? ?? 0,
        strokeIndex: j['stroke_index'] as int? ?? 0,
        yards: j['yards'] as int?,
        scores: (j['scores'] as List? ?? [])
            .map((s) => HoleScoreEntry.fromJson(s as Map<String, dynamic>))
            .toList(),
      );

  HoleScoreEntry? scoreFor(int playerId) =>
      scores.where((s) => s.playerId == playerId).firstOrNull;
}

class PlayerTotals {
  final int playerId;
  final String name;
  final int frontGross;
  final int backGross;
  final int totalGross;
  final int frontNet;
  final int backNet;
  final int totalNet;
  final int totalStableford;

  const PlayerTotals({
    required this.playerId,
    required this.name,
    required this.frontGross,
    required this.backGross,
    required this.totalGross,
    required this.frontNet,
    required this.backNet,
    required this.totalNet,
    required this.totalStableford,
  });

  factory PlayerTotals.fromJson(Map<String, dynamic> j) => PlayerTotals(
        playerId: j['player_id'] as int,
        name: j['name'] as String,
        frontGross: j['front_gross'] as int? ?? 0,
        backGross: j['back_gross'] as int? ?? 0,
        totalGross: j['total_gross'] as int? ?? 0,
        frontNet: j['front_net'] as int? ?? 0,
        backNet: j['back_net'] as int? ?? 0,
        totalNet: j['total_net'] as int? ?? 0,
        totalStableford: j['total_stableford'] as int? ?? 0,
      );
}

/// Where one golfer stands in a tournament FIELD.
///
/// Sent only on an individual-play stroke tournament, and only with the
/// scorecard — a place changes on every save, which is exactly when the card
/// is refetched. A casual round's field IS the foursome, so the row works
/// that out from the card it already holds and this is absent.
class FieldPlace {
  /// Null until the golfer has teed off. He is not on the board yet, rather
  /// than sharing the last place handed out.
  final int? rank;
  final bool tied;

  /// Every golfer ENTERED. Eight golfers are eight golfers from the first
  /// tee, and that is how many rows the board draws all day.
  final int field;

  /// Which figure this row carries — `stroke` or `points`.
  ///
  /// **One payload key must never mean two shapes.** A Stableford tournament
  /// sends [points] and no [netToPar], and a client reading one as the other
  /// would print a points total as a score against par, which on a Stableford
  /// round is roughly its opposite.
  final String metric;

  /// Net against par, on a stroke tournament. Null on a Stableford one.
  final int? netToPar;

  /// The championship points total, on a Stableford tournament. Null on a
  /// stroke one.
  final int? points;

  /// Holes played TODAY. On Stableford the total is cumulative across the
  /// event, but how far in you are is a fact about this round.
  final int thru;

  const FieldPlace({
    this.rank, this.tied = false, this.field = 0, this.metric = 'stroke',
    this.netToPar, this.points, this.thru = 0,
  });

  factory FieldPlace.fromJson(Map<String, dynamic> j) => FieldPlace(
        rank    : j['rank'] as int?,
        tied    : j['tied'] == true,
        field   : (j['field'] ?? 0) as int,
        metric  : (j['metric'] ?? 'stroke') as String,
        netToPar: j['net_to_par'] as int?,
        points  : j['points'] as int?,
        thru    : (j['thru'] ?? 0) as int,
      );

  /// True once this golfer has something to report.
  bool get hasFigure =>
      metric == 'points' ? points != null : netToPar != null;
}

class Scorecard {
  final int foursomeId;
  final int groupNumber;
  final List<ScorecardHole> holes;
  final List<PlayerTotals> totals;

  /// Every golfer's place in the field, by player id. Empty on a casual
  /// round and on any tournament shape that is not individual play.
  final Map<int, FieldPlace> fieldStanding;

  /// Which handicap this round is scored on, when a TOURNAMENT decides it.
  ///
  /// `Round.handicapMode` / `netPercent` are the round's own defaults and are
  /// not written from the tournament, so they read net/100 on an event the TD
  /// set to gross or to 90%. Empty on a casual round, where the round's own
  /// values are the answer.
  final String scoringMode;
  final int    scoringNetPercent;

  /// Public page for this group's scorecard — what Share sends. Built by the
  /// server (it owns share-URL shape); empty when the round has no watch
  /// token, in which case there is nothing shareable.
  final String shareUrl;

  const Scorecard({
    required this.foursomeId,
    required this.groupNumber,
    required this.holes,
    required this.totals,
    this.shareUrl = '',
    this.fieldStanding = const {},
    this.scoringMode = '',
    this.scoringNetPercent = 100,
  });

  factory Scorecard.fromJson(Map<String, dynamic> j) => Scorecard(
        foursomeId: j['foursome_id'] as int,
        groupNumber: j['group_number'] as int,
        shareUrl: (j['share_url'] as String?) ?? '',
        holes: (j['holes'] as List? ?? [])
            .map((h) => ScorecardHole.fromJson(h as Map<String, dynamic>))
            .toList(),
        totals: (j['totals'] as List? ?? [])
            .map((t) => PlayerTotals.fromJson(t as Map<String, dynamic>))
            .toList(),
        fieldStanding: {
          for (final e in Map<String, dynamic>.from(
                  (j['field_standing'] ?? const {}) as Map).entries)
            int.parse(e.key):
                FieldPlace.fromJson(Map<String, dynamic>.from(e.value as Map)),
        },
        scoringMode: ((j['scoring'] as Map?)?['handicap_mode'] ?? '') as String,
        scoringNetPercent:
            ((j['scoring'] as Map?)?['net_percent'] ?? 100) as int,
      );

  ScorecardHole? holeData(int holeNumber) =>
      holes.where((h) => h.holeNumber == holeNumber).firstOrNull;

  PlayerTotals? totalsFor(int playerId) =>
      totals.where((t) => t.playerId == playerId).firstOrNull;
}

// ---------------------------------------------------------------------------
// Sixes
// ---------------------------------------------------------------------------

class SixesHoleResult {
  final int hole;
  final int? t1Net;
  final int? t2Net;
  /// High-Low only: the higher of team 1's two nets on this hole.  Null
  /// for classic scoring, where only best-net matters.
  final int? t1Worst;
  /// High-Low only: the higher of team 2's two nets on this hole.
  final int? t2Worst;
  /// Points awarded this hole: 0 or 1 in classic, 0-2 in high_low.
  final int t1Points;
  final int t2Points;
  final String? winner; // 'T1', 'T2', or 'Halved'
  final int margin;     // positive = team1 leading after this hole
  /// High-Low only: false for holes played after the segment closed out.
  /// True for every hole in classic.
  final bool counts;

  const SixesHoleResult({
    required this.hole,
    this.t1Net,
    this.t2Net,
    this.t1Worst,
    this.t2Worst,
    this.t1Points = 0,
    this.t2Points = 0,
    this.winner,
    required this.margin,
    this.counts = true,
  });

  factory SixesHoleResult.fromJson(Map<String, dynamic> j) => SixesHoleResult(
        hole:     j['hole']    as int,
        t1Net:    j['t1_net']  as int?,
        t2Net:    j['t2_net']  as int?,
        t1Worst:  j['t1_worst'] as int?,
        t2Worst:  j['t2_worst'] as int?,
        t1Points: j['t1_pts']  as int? ?? 0,
        t2Points: j['t2_pts']  as int? ?? 0,
        winner:   j['winner']  as String?,
        margin:   j['margin']  as int? ?? 0,
        counts:   j['counts']  as bool? ?? true,
      );
}

class SixesTeamInfo {
  final List<String> players;   // player display names
  /// The app's own short-name field — what the golfer set, or his initials.
  /// The server has always sent it beside `players`; nothing parsed it until
  /// the standing row needed to NAME a pairing rather than colour it.
  final List<String> playersShort;
  final List<int>    playerIds; // matching player ids (for team coloring)
  final String method;

  const SixesTeamInfo(
      {required this.players, this.playersShort = const [],
       this.playerIds = const [], required this.method});

  factory SixesTeamInfo.fromJson(Map<String, dynamic> j) => SixesTeamInfo(
        players:      List<String>.from(j['players'] as List? ?? []),
        playersShort: List<String>.from(j['players_short'] as List? ?? []),
        playerIds:    List<int>.from(j['player_ids'] as List? ?? []),
        method:       j['method'] as String? ?? '',
      );

  bool get hasPlayers => players.isNotEmpty;
}

class SixesSegment {
  final String label;
  final int startHole;
  final int endHole;
  final bool isExtra;
  final String status;  // 'pending', 'in_progress', 'complete', 'halved'
  final String winner;  // 'Team 1', 'Team 2', 'Halved', '—'
  final SixesTeamInfo team1;
  final SixesTeamInfo team2;
  final List<SixesHoleResult> holes; // holes played so far in this segment
  /// Running point totals for this segment.  In classic these match the
  /// "holes won" count; in high_low they reflect the 2-pt-per-hole split
  /// and skip any holes played after the segment closed out.
  final int t1Points;
  final int t2Points;

  const SixesSegment({
    required this.label,
    required this.startHole,
    required this.endHole,
    required this.isExtra,
    required this.status,
    required this.winner,
    required this.team1,
    required this.team2,
    required this.holes,
    this.t1Points = 0,
    this.t2Points = 0,
  });

  factory SixesSegment.fromJson(Map<String, dynamic> j) => SixesSegment(
        label:     j['label'] as String? ?? '',
        startHole: j['start_hole'] as int? ?? 1,
        endHole:   j['end_hole'] as int? ?? 6,
        isExtra:   j['is_extra'] as bool? ?? false,
        status:    j['status'] as String? ?? 'pending',
        winner:    j['winner'] as String? ?? '—',
        team1:     SixesTeamInfo.fromJson(j['team1'] as Map<String, dynamic>? ?? {}),
        team2:     SixesTeamInfo.fromJson(j['team2'] as Map<String, dynamic>? ?? {}),
        holes: (j['holes'] as List? ?? [])
            .map((h) => SixesHoleResult.fromJson(h as Map<String, dynamic>))
            .toList(),
        t1Points: j['t1_points'] as int? ?? 0,
        t2Points: j['t2_points'] as int? ?? 0,
      );

  int get totalHoles => endHole - startHole + 1;

  /// Human-readable match status: "1 UP thru 3", "4 and 2", "All Square", etc.
  String get statusDisplay {
    if (!team1.hasPlayers || !team2.hasPlayers) return 'Select Players';
    if (holes.isEmpty) return '—';

    final holesPlayed  = holes.length;
    final lastMargin   = holes.last.margin;
    final absMargin    = lastMargin.abs();
    final holesLeft    = totalHoles - holesPlayed;

    if (status == 'complete' || status == 'halved') {
      if (winner == 'Halved') return 'Halved';
      // Early finish: "X and Y" (e.g. "4 and 2")
      if (holesLeft > 0) return '$absMargin and $holesLeft';
      // All holes played
      return absMargin > 0 ? '$absMargin UP' : 'Halved';
    }

    if (status == 'in_progress') {
      if (lastMargin == 0) return 'All Square thru $holesPlayed';
      return '$absMargin UP thru $holesPlayed';
    }

    return '—';
  }
}

/// One of the two pairings still on offer for the match the group is picking.
///
/// Named by the SERVER (`services.sixes.remaining_pairings`): which two are
/// legal is the format's rule — each golfer partners each other golfer exactly
/// once — and deriving it here would be a second copy of it.
class SixesPairingOption {
  final List<int> team1PlayerIds;
  final List<int> team2PlayerIds;
  final List<String> team1Names;
  final List<String> team2Names;

  const SixesPairingOption({
    required this.team1PlayerIds,
    required this.team2PlayerIds,
    required this.team1Names,
    required this.team2Names,
  });

  factory SixesPairingOption.fromJson(Map<String, dynamic> j) =>
      SixesPairingOption(
        team1PlayerIds: ((j['team1_player_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        team2PlayerIds: ((j['team2_player_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        team1Names: ((j['team1_names'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        team2Names: ((j['team2_names'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class SixesSummary {
  final List<SixesSegment> segments;
  final int team1Wins;
  final int team2Wins;
  final int halves;

  /// 'net', 'gross', or 'strokes_off'.  Comes from the new handicap block
  /// on the sixes summary response; defaults to 'net' for older backends.
  final String handicapMode;

  /// Percent of playing handicap to apply in net mode (100 = full).
  final int netPercent;

  /// 'per_segment' (legacy default — spread SO across 3 matches) or
  /// 'full_round' (allocate strokes by round-wide stroke index).  Only
  /// meaningful when handicapMode == 'strokes_off'.
  final String handicapAllocation;

  /// 'classic' (best-ball, 1 pt/hole, with extras) or 'high_low'
  /// (best+worst, 2 pts/hole, 3 segments only, strict closeout).
  final String scoringFormat;

  /// The per-hole grid exactly as the backend sends it — { hole, par,
  /// stroke_index, winner_id, scores: [...] }. Kept as raw maps because it
  /// is handed straight to HoleGridScorecard, the same widget the
  /// leaderboard renders, so both screens show one identical scorecard.
  final List<Map<String, dynamic>> holes;

  /// Row order for that grid: { player_id, name, short_name }.
  final List<Map<String, dynamic>> players;

  /// Holes in play order — shotgun-aware column order for the grid.
  final List<int> holesInPlay;

  /// `{player_id: settled amount}` — what each golfer is up or down on the
  /// segments DECIDED so far. The server has always sent it under
  /// `money.by_player`; nothing parsed it until the standing ribbon needed a
  /// money figure, and deriving one from the win tally here would have been a
  /// second implementation of a rule the engine already applies per segment.
  ///
  /// **Settled, not forecast.** A segment in progress contributes nothing,
  /// which is why the ribbon can say `so far` and mean it.
  final Map<int, double> moneyByPlayer;

  /// The stake per MATCH, each — `$10 a match` on the board's ledger. The
  /// server has sent it as `money.bet_unit` all along; nothing parsed it
  /// until the ledger needed to name the figure the marks add up to.
  final double betUnit;

  /// The two pairings the group may still choose from — empty once every
  /// match has its teams.
  final List<SixesPairingOption> remainingPairings;

  const SixesSummary({
    required this.segments,
    required this.team1Wins,
    required this.team2Wins,
    required this.halves,
    required this.handicapMode,
    required this.netPercent,
    this.moneyByPlayer = const {},
    this.betUnit = 0,
    this.handicapAllocation = 'per_segment',
    this.scoringFormat      = 'classic',
    this.holes       = const [],
    this.players     = const [],
    this.holesInPlay = const [],
    this.remainingPairings = const [],
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';
  bool get isHighLow    => scoringFormat == 'high_low';
  bool get isClassic    => scoringFormat == 'classic';

  factory SixesSummary.fromJson(Map<String, dynamic> j) {
    final overall = j['overall']  as Map<String, dynamic>? ?? {};
    final hcap    = j['handicap'] as Map<String, dynamic>? ?? {};
    return SixesSummary(
      segments: (j['segments'] as List? ?? [])
          .map((s) => SixesSegment.fromJson(s as Map<String, dynamic>))
          .toList(),
      team1Wins:          overall['team1_wins']  as int? ?? 0,
      team2Wins:          overall['team2_wins']  as int? ?? 0,
      halves:             overall['halves']      as int? ?? 0,
      handicapMode:       hcap['mode']           as String? ?? 'net',
      netPercent:         hcap['net_percent']    as int?    ?? 100,
      handicapAllocation: hcap['allocation']     as String? ?? 'per_segment',
      scoringFormat:      j['scoring_format']    as String? ?? 'classic',
      holes: (j['holes'] as List? ?? const [])
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList(),
      players: (j['players'] as List? ?? const [])
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList(),
      holesInPlay: (j['holes_in_play'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      moneyByPlayer: {
        for (final e in ((j['money'] as Map?)?['by_player'] as List? ?? const []))
          if ((e as Map)['player_id'] != null)
            (e['player_id'] as num).toInt():
                ((e['amount'] as num?) ?? 0).toDouble(),
      },
      betUnit: (((j['money'] as Map?)?['bet_unit'] as num?) ?? 0).toDouble(),
      remainingPairings: (j['remaining_pairings'] as List? ?? const [])
          .map((e) =>
              SixesPairingOption.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Fourball (2v2 best-ball match play, single 18-hole match)
// ---------------------------------------------------------------------------

class FourballHole {
  final int hole;
  final int? t1Net;        // team 1 best ball
  final int? t2Net;        // team 2 best ball
  final String winner;     // 'T1' | 'T2' | 'Halved'
  final int margin;        // running match margin (positive = team 1 up)

  const FourballHole({
    required this.hole,
    this.t1Net,
    this.t2Net,
    required this.winner,
    required this.margin,
  });

  factory FourballHole.fromJson(Map<String, dynamic> j) => FourballHole(
        hole:   j['hole']   as int,
        t1Net:  j['t1_net'] as int?,
        t2Net:  j['t2_net'] as int?,
        winner: j['winner'] as String? ?? 'Halved',
        margin: j['margin'] as int? ?? 0,
      );
}

class FourballTeamInfo {
  final List<String> players;     // display names
  final List<String> shortNames;
  final List<int>    playerIds;
  final bool         isWinner;

  const FourballTeamInfo({
    this.players    = const [],
    this.shortNames = const [],
    this.playerIds  = const [],
    this.isWinner   = false,
  });

  factory FourballTeamInfo.fromJson(Map<String, dynamic> j) => FourballTeamInfo(
        players:    List<String>.from(j['players']     as List? ?? []),
        shortNames: List<String>.from(j['short_names'] as List? ?? []),
        playerIds:  List<int>.from(j['player_ids']     as List? ?? []),
        isWinner:   j['is_winner'] as bool? ?? false,
      );

  bool get hasPlayers => players.isNotEmpty;
  String get label => players.join(' & ');
}

class FourballMoneyEntry {
  final String name;
  final double amount;
  const FourballMoneyEntry({required this.name, required this.amount});
  factory FourballMoneyEntry.fromJson(Map<String, dynamic> j) =>
      FourballMoneyEntry(
        name:   j['name']   as String? ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0.0,
      );
}

class FourballSummary {
  final String  status;           // pending | in_progress | complete | halved
  final String? result;           // 'team1' | 'team2' | 'halved' | null
  final String  resultLabel;      // '3&2', 'All Square', '—'
  final int?    finishedOnHole;
  /// Holes left when the match closed out — the `&M` in "3&2". The SERVER
  /// computes this from the group's play order; `18 - finishedOnHole` is right
  /// only on a round from the 1st and wrong on every shotgun. Null while live.
  final int?    holesToPlay;
  final String  handicapMode;     // 'net' | 'gross' | 'strokes_off'
  final int     netPercent;
  final int     holesUp;          // positive = team 1 up
  final String? leader;           // 'team1' | 'team2' | null
  /// Holes COMPLETED — the match-play "thru N" count (not a hole number), so it
  /// reads right on a mid-course / shotgun start. Falls back to holes.length.
  final int     holesPlayed;
  /// The group's CURRENT hole number (last hole played in play order) — drives
  /// the leaderboard grid's scroll/highlight so it follows play after wrapping.
  final int     currentHole;
  final FourballTeamInfo team1;
  final FourballTeamInfo team2;
  final List<FourballHole> holes;
  final double  betAmount;
  final List<FourballMoneyEntry> money;

  /// The standard card's payload, as `HoleGridScorecard` wants it — raw maps,
  /// straight from the server's own shape.
  ///
  /// Each hole carries `winner_team`, and each player his `team`, which is
  /// what tints the WINNING side's two scores on every hole. That tint is why
  /// this card needs no `Won by` row: the boxes say it where the scores are.
  final List<Map<String, dynamic>> scorecardHoles;
  final List<Map<String, dynamic>> scorecardPlayers;
  final List<int> scorecardHolesInPlay;

  /// `best_ball` (Fourball) | `scramble` | `alternate_shot` — the two-man
  /// formats score ONE ball a side as a match.
  final String ballFormat;
  final int?   allowancePct;
  /// `{hole: [side1 scorer id, side2 scorer id]}` — who holds each side's one
  /// score on each hole (the teeing golfer in alternate shot). Empty for
  /// best ball.
  final Map<int, List<int?>> scorersByHole;
  /// Alternate shot: who tees the first hole played, per side (1 / 2).
  final Map<int, int?> firstTee;
  /// Scramble match: `none` | `per_nine` | `per_eighteen`, and the drives
  /// each golfer owes per window.
  final String driveRule;
  final int    drivesRequired;

  const FourballSummary({
    required this.status,
    this.result,
    required this.resultLabel,
    this.finishedOnHole,
    this.holesToPlay,
    required this.handicapMode,
    required this.netPercent,
    required this.holesUp,
    this.leader,
    required this.holesPlayed,
    required this.currentHole,
    required this.team1,
    required this.team2,
    required this.holes,
    required this.betAmount,
    required this.money,
    this.scorecardHoles = const [],
    this.scorecardPlayers = const [],
    this.scorecardHolesInPlay = const [],
    this.ballFormat = 'best_ball',
    this.allowancePct,
    this.scorersByHole = const {},
    this.firstTee = const {},
    this.driveRule = 'none',
    this.drivesRequired = 1,
  });

  bool get isOneBall => ballFormat != 'best_ball';

  /// True when [playerId] holds NO score on [hole] because his partner holds
  /// the side's one number (the dimmed partner).
  bool isPartnerOnHole(int playerId, int hole) {
    if (!isOneBall) return false;
    final side = teamOf(playerId);
    if (side == null) return false;
    final who = scorersByHole[hole];
    if (who == null || who.length < 2) return false;
    final scorer = who[side - 1];
    return scorer != null && scorer != playerId;
  }

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  /// True once both teams have their two players assigned.
  bool get isStarted => team1.hasPlayers && team2.hasPlayers;

  /// 1 → team 1, 2 → team 2, null → not on either team.
  int? teamOf(int playerId) {
    if (team1.playerIds.contains(playerId)) return 1;
    if (team2.playerIds.contains(playerId)) return 2;
    return null;
  }

  factory FourballSummary.fromJson(Map<String, dynamic> j) {
    final hcap    = j['handicap'] as Map<String, dynamic>? ?? {};
    final overall = j['overall']  as Map<String, dynamic>? ?? {};
    final moneyJ  = j['money']    as Map<String, dynamic>? ?? {};
    return FourballSummary(
      status:         j['status'] as String? ?? 'pending',
      result:         j['result'] as String?,
      resultLabel:    j['result_label'] as String? ?? '—',
      finishedOnHole: j['finished_on_hole'] as int?,
      holesToPlay:    j['holes_to_play'] as int?,
      handicapMode:   hcap['mode'] as String? ?? 'net',
      netPercent:     hcap['net_percent'] as int? ?? 100,
      holesUp:        overall['holes_up'] as int? ?? 0,
      leader:         overall['leader'] as String?,
      holesPlayed:    j['holes_played'] as int? ??
                      (j['holes'] as List? ?? const []).length,
      currentHole:    j['current_hole'] as int? ??
                      ((j['holes'] as List?)?.isNotEmpty == true
                          ? ((j['holes'] as List).last
                              as Map<String, dynamic>)['hole'] as int? ?? 0
                          : 0),
      team1: FourballTeamInfo.fromJson(j['team1'] as Map<String, dynamic>? ?? {}),
      team2: FourballTeamInfo.fromJson(j['team2'] as Map<String, dynamic>? ?? {}),
      holes: (j['holes'] as List? ?? [])
          .map((h) => FourballHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      betAmount: (moneyJ['bet_amount'] as num?)?.toDouble() ?? 0.0,
      money: (moneyJ['by_player'] as List? ?? [])
          .map((m) => FourballMoneyEntry.fromJson(m as Map<String, dynamic>))
          .toList(),
      scorecardHoles: (j['scorecard'] as List? ?? const [])
          .map((h) => Map<String, dynamic>.from(h as Map))
          .toList(),
      scorecardPlayers: (j['players'] as List? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      scorecardHolesInPlay: (j['holes_in_play'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      ballFormat:   j['ball_format'] as String? ?? 'best_ball',
      allowancePct: (j['allowance_pct'] as num?)?.toInt(),
      scorersByHole: {
        for (final e in ((j['scorers_by_hole'] as Map?) ?? const {}).entries)
          int.parse('${e.key}'): [
            for (final v in (e.value as List)) (v as num?)?.toInt(),
          ],
      },
      firstTee: {
        for (final e in ((j['first_tee'] as Map?) ?? const {}).entries)
          int.parse('${e.key}'): (e.value as num?)?.toInt(),
      },
      driveRule:      j['drive_rule'] as String? ?? 'none',
      drivesRequired: (j['drives_required'] as num?)?.toInt() ?? 1,
    );
  }
}

// ---------------------------------------------------------------------------
// Triple Cup (One Round Ryder Cup)
// ---------------------------------------------------------------------------

/// Default team accent colours used by *casual* Triple Cup (the
/// admin / player never picks colours for casual games).  Cup rounds
/// carry the real TournamentTeam.colour string on the summary and
/// resolve to whatever the cup admin chose; see
/// [resolveTripleCupTeamColor].
// Calmer burgundy / slate (matches GolfTokens.teamRed / teamBlue in
// lib/theme/tokens.dart).  Defined as literals here to keep models.dart
// free of theme imports; keep the two files in sync.  Per the May 2026
// design audit (D-04), team identity colors stay distinct from the
// loud Material reds reserved for errors and destructive actions.
// Casual Triple Cup team colours — the color standard's blue (team 1) / orange
// (team 2). Matches GameColors.team1/team2 (blue.shade700 / orange.shade800).
// Cup mode overrides these with the TD's configured team colours.
const Color kTripleCupTeam1Color = Color(0xFF0F6E56); // blue  (team 1)
const Color kTripleCupTeam2Color = Color(0xFFB45309); // orange (team 2)

/// Map a cup colour name (case-insensitive — "Red", "blue", "Gold",
/// "Tilden Green", etc.) to a flat Material colour.  Falls back to
/// [fallback] when the string is null, empty, or unrecognised — use
/// the appropriate casual default so the casual UI keeps its
/// existing red/blue identity.
Color resolveTripleCupTeamColor(String? colourName, Color fallback) {
  if (colourName == null) return fallback;
  switch (colourName.toLowerCase().trim()) {
    case 'red':    return const Color(0xFFB71C1C);
    case 'blue':   return const Color(0xFF0D47A1);
    case 'green':  return const Color(0xFF1B5E20);
    case 'gold':
    case 'yellow': return const Color(0xFFF57F17);
    case 'orange': return const Color(0xFFE65100);
    case 'purple': return const Color(0xFF4A148C);
    case 'black':  return const Color(0xFF212121);
    case 'white':  return const Color(0xFF424242); // dark grey for readability
    default:       return fallback;
  }
}


class TripleCupPlayerHoleScore {
  final int  playerId;
  final int? gross;
  final int  strokes;
  final int? net;

  const TripleCupPlayerHoleScore({
    required this.playerId,
    this.gross,
    required this.strokes,
    this.net,
  });

  factory TripleCupPlayerHoleScore.fromJson(Map<String, dynamic> j) =>
      TripleCupPlayerHoleScore(
        playerId: j['player_id'] as int,
        gross:    j['gross']     as int?,
        strokes:  j['strokes']   as int? ?? 0,
        net:      j['net']       as int?,
      );
}

class TripleCupHole {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? t1Net;
  final int? t2Net;
  final int? t1TeamGross;   // foursomes only — recorded team gross
  final int? t2TeamGross;
  final int? t1TeamStrokes; // foursomes only — alt-shot team allocation
  final int? t2TeamStrokes;
  final String? winner;  // 'T1' | 'T2' | 'Halved'; null = not yet played
  final int margin;
  final List<TripleCupPlayerHoleScore> scores;

  const TripleCupHole({
    required this.hole,
    this.par,
    this.strokeIndex,
    this.t1Net,
    this.t2Net,
    this.t1TeamGross,
    this.t2TeamGross,
    this.t1TeamStrokes,
    this.t2TeamStrokes,
    required this.winner,
    required this.margin,
    this.scores = const [],
  });

  factory TripleCupHole.fromJson(Map<String, dynamic> j) => TripleCupHole(
        hole:          j['hole']            as int,
        par:           j['par']             as int?,
        strokeIndex:   j['stroke_index']    as int?,
        t1Net:         j['t1_net']          as int?,
        t2Net:         j['t2_net']          as int?,
        t1TeamGross:   j['t1_team_gross']   as int?,
        t2TeamGross:   j['t2_team_gross']   as int?,
        t1TeamStrokes: j['t1_team_strokes'] as int?,
        t2TeamStrokes: j['t2_team_strokes'] as int?,
        winner:        j['winner']          as String?,
        margin:        j['margin']          as int? ?? 0,
        scores: (j['scores'] as List? ?? [])
            .map((s) => TripleCupPlayerHoleScore.fromJson(
                s as Map<String, dynamic>))
            .toList(),
      );
}

class TripleCupMatchPlayer {
  final int    playerId;
  final String name;
  final String shortName;
  final int    teamNumber;  // 1 or 2
  final bool   isPhantom;
  /// Playing handicap (full-net allowance).  Null when unknown.
  final int?   playingHandicap;
  /// Strokes-off baseline differential for THIS match in SO mode.
  /// Null in non-SO modes.  For most matches this is hcp − foursome
  /// low; for the singles-without-foursome-low override it's hcp −
  /// pair low.  Mobile uses it for the "(SO N)" badge.
  final int?   strokesOff;
  /// {hole: strokes} — expected strokes this player gets on each
  /// hole of THIS match's range, per the segment's rule.  Foursomes
  /// shares the same team allocation between both partners; fourball
  /// and singles use the per-player path.  Read by both the
  /// score-entry top-card dots and the leaderboard detail grid.
  final Map<int, int> strokesByHole;
  /// {hole: SO} — per-hole strokes-off VALUE, non-empty only for the
  /// cross-foursome fourball (where the donor-inclusive low changes the SO
  /// hole-by-hole).  The "-N" badge prefers this over [strokesOff] so it
  /// tracks the rotating donor and matches the dots.
  final Map<int, int> soByHole;

  const TripleCupMatchPlayer({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.teamNumber,
    this.isPhantom = false,
    this.playingHandicap,
    this.strokesOff,
    this.strokesByHole = const {},
    this.soByHole = const {},
  });

  /// The SO to show for [hole] — per-hole when available, else the
  /// per-match [strokesOff].
  int? soForHole(int hole) => soByHole[hole] ?? strokesOff;

  factory TripleCupMatchPlayer.fromJson(Map<String, dynamic> j) {
    Map<int, int> parseHoleMap(dynamic raw) {
      final out = <int, int>{};
      if (raw is Map) {
        raw.forEach((k, v) {
          final hole = int.tryParse(k.toString());
          final n = v is int ? v : int.tryParse(v.toString()) ?? 0;
          if (hole != null) out[hole] = n;
        });
      }
      return out;
    }
    return TripleCupMatchPlayer(
      playerId:        j['player_id']        as int,
      name:            j['name']             as String? ?? '',
      shortName:       j['short_name']       as String? ?? '',
      teamNumber:      j['team_number']      as int? ?? 1,
      isPhantom:       j['is_phantom']       as bool? ?? false,
      playingHandicap: j['playing_handicap'] as int?,
      strokesOff:      j['strokes_off']      as int?,
      strokesByHole:   parseHoleMap(j['strokes_by_hole']),
      soByHole:        parseHoleMap(j['so_by_hole']),
    );
  }
}

class TripleCupTeamInfo {
  final List<String> players;  // display names
  final List<String> shorts;   // short labels for chips

  const TripleCupTeamInfo({required this.players, required this.shorts});

  factory TripleCupTeamInfo.fromJson(Map<String, dynamic> j) =>
      TripleCupTeamInfo(
        players: List<String>.from(j['players'] as List? ?? []),
        shorts:  List<String>.from(j['shorts']  as List? ?? []),
      );

  bool get hasPlayers => players.isNotEmpty;
}

class TripleCupMatch {
  final int matchNumber;
  final String segment;        // 'fourball' | 'foursomes' | 'singles'
  final String label;
  final int startHole;
  final int endHole;
  final int displayEndHole;
  final String status;         // 'pending' | 'in_progress' | 'complete' | 'halved'
  final String? result;        // 'team1' | 'team2' | 'halved' | null
  final int? finishedOnHole;
  /// Holes left IN THIS SEGMENT when the match closed out — the `&M` in "3&2".
  /// The server counts it along the group's play order; `endHole -
  /// finishedOnHole` is right on a round from the 1st and wrong on a shotgun
  /// segment, which can wrap the turn (holes 14..1). Null while live.
  final int? holesToPlay;
  final int holesUpFinal;      // signed, +ve = team1
  final String winnerLabel;    // 'Team 1' | 'Team 2' | 'Halved' | '—'
  final TripleCupTeamInfo team1;
  final TripleCupTeamInfo team2;
  /// Foursomes-only: which player on each team tees off the first
  /// segment hole.  The partner takes the next; they alternate by
  /// hole parity.  Null on non-foursomes matches and on the solo
  /// side of 2v1 (no alternation).
  final int? team1FirstTeeId;
  final int? team2FirstTeeId;
  final List<TripleCupMatchPlayer> players;
  final List<TripleCupHole> holes;

  const TripleCupMatch({
    required this.matchNumber,
    required this.segment,
    required this.label,
    required this.startHole,
    required this.endHole,
    required this.displayEndHole,
    required this.status,
    this.result,
    this.finishedOnHole,
    this.holesToPlay,
    required this.holesUpFinal,
    required this.winnerLabel,
    required this.team1,
    required this.team2,
    this.team1FirstTeeId,
    this.team2FirstTeeId,
    this.players = const [],
    required this.holes,
  });

  factory TripleCupMatch.fromJson(Map<String, dynamic> j) => TripleCupMatch(
        matchNumber:     j['match_number']      as int? ?? 0,
        segment:         j['segment']           as String? ?? 'singles',
        label:           j['label']             as String? ?? '',
        startHole:       j['start_hole']        as int? ?? 1,
        endHole:         j['end_hole']          as int? ?? 6,
        displayEndHole:  j['display_end_hole']  as int? ?? (j['end_hole'] as int? ?? 6),
        status:          j['status']            as String? ?? 'pending',
        result:          j['result']            as String?,
        finishedOnHole:  j['finished_on_hole']  as int?,
        holesToPlay:     j['holes_to_play']     as int?,
        holesUpFinal:    j['holes_up_final']    as int? ?? 0,
        winnerLabel:     j['winner_label']      as String? ?? '—',
        team1FirstTeeId: j['team1_first_tee_id'] as int?,
        team2FirstTeeId: j['team2_first_tee_id'] as int?,
        team1: TripleCupTeamInfo.fromJson(
            j['team1'] as Map<String, dynamic>? ?? {}),
        team2: TripleCupTeamInfo.fromJson(
            j['team2'] as Map<String, dynamic>? ?? {}),
        players: (j['players'] as List? ?? [])
            .map((p) => TripleCupMatchPlayer.fromJson(
                p as Map<String, dynamic>))
            .toList(),
        holes: (j['holes'] as List? ?? [])
            .map((h) => TripleCupHole.fromJson(h as Map<String, dynamic>))
            .toList(),
      );

  /// For the current hole inside this foursomes match, return the
  /// player ID whose turn it is to play on *team*.  Mirrors the
  /// backend's TripleCupMatch.active_player_id.  Returns null when
  /// not a foursomes match or the hole is outside the match's range.
  ///
  /// When the team hasn't explicitly picked who tees off first
  /// (team*FirstTeeId == null), we DEFAULT to the first listed player so
  /// alt-shot still shows exactly one active player per team (instead of
  /// leaving all 4 boxes active).  The tee-off picker still lets the user
  /// choose, which overrides this default.
  int? activePlayerId(int teamNumber, int holeNumber) {
    if (segment != 'foursomes') return null;
    if (holeNumber < startHole || holeNumber > endHole) return null;
    final teamPlayers = players
        .where((p) => p.teamNumber == teamNumber && !p.isPhantom)
        .map((p) => p.playerId)
        .toList();
    if (teamPlayers.length < 2) {
      // Solo side has no alternation — the lone real player is always active.
      return teamPlayers.isEmpty ? null : teamPlayers.first;
    }
    final raw = teamNumber == 1 ? team1FirstTeeId : team2FirstTeeId;
    final first = (raw != null && teamPlayers.contains(raw))
        ? raw
        : teamPlayers.first;
    final position = holeNumber - startHole;
    if (position % 2 == 0) return first;
    return teamPlayers.firstWhere((p) => p != first);
  }

  int get totalHoles => endHole - startHole + 1;

  /// Human-friendly match status: "1 UP thru 3", "4 and 2", "AS", etc.
  String get statusDisplay {
    if (!team1.hasPlayers || !team2.hasPlayers) return 'Pending';
    // Only holes actually played (winner != null). The backend emits every
    // segment hole up front, so `holes.last` can be an UNPLAYED hole whose
    // margin is 0 — which made a decided match read "Halved".
    final played = holes.where((h) => h.winner != null).toList();
    if (played.isEmpty) return '—';
    final playedCount = played.length;

    if (status == 'complete' || status == 'halved' || result != null) {
      if (result == 'halved') return 'Halved';
      // Authoritative signed final margin (NOT holes.last.margin).
      final margin = holesUpFinal.abs();
      if (margin == 0) return 'Halved';
      // Clinched early → "X and Y" (Y = holes left when it ended, counted by
      // the server along the play order — see holesToPlay).
      final leftAtClinch = holesToPlay ?? 0;
      if (leftAtClinch > 0) return '$margin and $leftAtClinch';
      return '$margin UP';
    }
    if (status == 'in_progress') {
      final lastMargin = played.last.margin;
      if (lastMargin == 0) return 'AS thru $playedCount';
      return '${lastMargin.abs()} UP thru $playedCount';
    }
    return '—';
  }
}

class TripleCupPlayerMoney {
  final String name;
  final double amount;

  const TripleCupPlayerMoney({required this.name, required this.amount});

  factory TripleCupPlayerMoney.fromJson(Map<String, dynamic> j) =>
      TripleCupPlayerMoney(
        name:   j['name']   as String? ?? '',
        amount: (j['amount'] as num? ?? 0).toDouble(),
      );
}

class TripleCupSummary {
  final String status;       // 'pending' | 'in_progress' | 'complete'
  final int groupSize;       // 2 | 3 | 4
  final String handicapMode; // 'net' | 'gross' | 'strokes_off'
  final int netPercent;
  /// **One allowance per segment.** Four-ball and singles are different games
  /// played by the same four people in one round, and WHS gives them
  /// different numbers (90% and 100%). They default to [netPercent] so an
  /// older payload, or a cup round that passes only the round's allowance,
  /// reads exactly as it used to.
  final int fourballPercent;
  final int singlesPercent;
  /// Alt-shot: a share of the PAIR's combined handicap, which is its whole
  /// allowance — 50 + 50 is half of combined, 40 + 40 is 40% of it.
  final int altShotLowPct;
  final int altShotHighPct;
  /// Foursomes (alt-shot) plays holes 1-6 and fourball 7-12 when true;
  /// false (default) = fourball first.  Singles is always 13-18.
  final bool foursomesFirst;
  /// Cup TournamentTeam colour names (e.g. "Red", "Blue", "Green").
  /// Null on casual rounds (no cup teams).  Use [team1Color] /
  /// [team2Color] to resolve to actual Color values with a sensible
  /// casual-mode fallback.
  final String? team1ColourName;
  final String? team2ColourName;
  /// Cup TournamentTeam names — handy for headers in cup mode.
  final String? team1Name;
  final String? team2Name;
  /// Ordered real-player ids on each side — used to restore the team picks
  /// when re-editing the configuration.
  final List<int> team1Ids;
  final List<int> team2Ids;
  final List<TripleCupMatch> matches;
  final int team1Wins;
  final int team2Wins;
  final int halves;
  final double team1Points;
  final double team2Points;
  final int pointsAvailable;

  /// The CUP this foursome is playing into — null on a casual Triple Cup,
  /// which is a cup of its own and has nothing above it.
  ///
  /// **A different headline from [team1Points].** Those are THIS foursome's
  /// four points; a golfer on a cup round is playing for the tournament's
  /// twenty-four, and his foursome's score is a step toward it rather than the
  /// thing being contested.
  final double? cupTeam1Points;
  final double? cupTeam2Points;
  final double? cupToWin;
  final double betUnit;
  final List<TripleCupPlayerMoney> money;
  /// Cross-foursome phantom info for 2v1 fourball — null when not 2v1.
  /// Same shape Nassau exposes; reused so the score-entry UI can label
  /// the phantom row with the current hole's donor and show a
  /// "Waiting for Glenn..." placeholder when the donor hasn't posted.
  final NassauPhantomInfo? phantom;

  const TripleCupSummary({
    required this.status,
    required this.groupSize,
    required this.handicapMode,
    required this.netPercent,
    required this.fourballPercent,
    required this.singlesPercent,
    required this.altShotLowPct,
    required this.altShotHighPct,
    this.foursomesFirst = false,
    this.team1ColourName,
    this.team2ColourName,
    this.team1Name,
    this.team2Name,
    this.team1Ids = const [],
    this.team2Ids = const [],
    required this.matches,
    required this.team1Wins,
    required this.team2Wins,
    required this.halves,
    required this.team1Points,
    required this.team2Points,
    required this.pointsAvailable,
    this.cupTeam1Points,
    this.cupTeam2Points,
    this.cupToWin,
    required this.betUnit,
    required this.money,
    this.phantom,
  });

  bool get isPending  => status == 'pending';
  // Started once ANY hole has a result. `holes` now lists every hole in each
  // match's range up front (so the leaderboard can show the stroke plan), so
  // "has a played hole" — not "holes is non-empty" — is what means "started".
  bool get isStarted  => matches.any((m) => m.holes.any((h) => h.winner != null));

  /// Team 1 accent colour for this summary.  In cup mode this resolves
  /// to the configured cup TournamentTeam.colour; in casual mode it
  /// falls back to the historical red.
  Color get team1Color =>
      resolveTripleCupTeamColor(team1ColourName, kTripleCupTeam1Color);
  /// Team 2 accent colour — cup colour in cup mode, blue in casual.
  Color get team2Color =>
      resolveTripleCupTeamColor(team2ColourName, kTripleCupTeam2Color);

  factory TripleCupSummary.fromJson(Map<String, dynamic> j) {
    final hcap    = j['handicap'] as Map<String, dynamic>? ?? {};
    final overall = j['overall']  as Map<String, dynamic>? ?? {};
    final money   = j['money']    as Map<String, dynamic>? ?? {};
    return TripleCupSummary(
      status:           j['status']     as String? ?? 'pending',
      groupSize:        j['group_size'] as int? ?? 4,
      handicapMode:     hcap['mode']                as String? ?? 'net',
      netPercent:       hcap['net_percent']         as int?    ?? 100,
      // Fall back to net% rather than to a literal: that is what the server
      // does when a caller does not name a segment, so the two agree.
      fourballPercent:  hcap['fourball_percent']    as int?
                            ?? hcap['net_percent']  as int?    ?? 100,
      singlesPercent:   hcap['singles_percent']     as int?
                            ?? hcap['net_percent']  as int?    ?? 100,
      altShotLowPct:    hcap['alt_shot_low_pct']    as int?    ?? 50,
      altShotHighPct:   hcap['alt_shot_high_pct']   as int?    ?? 50,
      foursomesFirst:   j['foursomes_first'] as bool? ?? false,
      team1ColourName: j['team1_colour'] as String?,
      team2ColourName: j['team2_colour'] as String?,
      team1Name:       j['team1_name']   as String?,
      team2Name:       j['team2_name']   as String?,
      team1Ids: (j['team1_ids'] as List? ?? []).map((e) => e as int).toList(),
      team2Ids: (j['team2_ids'] as List? ?? []).map((e) => e as int).toList(),
      matches: (j['matches'] as List? ?? [])
          .map((m) => TripleCupMatch.fromJson(m as Map<String, dynamic>))
          .toList(),
      team1Wins:       overall['team1_wins']       as int?    ?? 0,
      team2Wins:       overall['team2_wins']       as int?    ?? 0,
      halves:          overall['halves']           as int?    ?? 0,
      team1Points:    (overall['team1_points']    as num? ?? 0).toDouble(),
      team2Points:    (overall['team2_points']    as num? ?? 0).toDouble(),
      // `num?` then truncate — defensive in case future formats
      // introduce a fractional match value (e.g. tie-break play-in).
      // Today the backend always sums to a whole number, but a `as
      // int` cast on a double would crash the whole summary parse.
      pointsAvailable: ((overall['points_available'] as num?) ?? 0).toInt(),
      cupTeam1Points: ((j['cup'] as Map?)?['team1_points'] as num?)?.toDouble(),
      cupTeam2Points: ((j['cup'] as Map?)?['team2_points'] as num?)?.toDouble(),
      cupToWin:       ((j['cup'] as Map?)?['to_win']       as num?)?.toDouble(),
      betUnit:        (money['bet_unit']           as num? ?? 0).toDouble(),
      money: (money['by_player'] as List? ?? [])
          .map((m) => TripleCupPlayerMoney.fromJson(m as Map<String, dynamic>))
          .toList(),
      phantom: () {
        // Defensive parse: a malformed phantom block must never block
        // the rest of the TC summary from rendering.
        final raw = j['phantom'];
        if (raw is Map<String, dynamic>) {
          try { return NassauPhantomInfo.fromJson(raw); }
          catch (_) { return null; }
        }
        return null;
      }(),
    );
  }
}

// ---------------------------------------------------------------------------
// Points 5-3-1
// ---------------------------------------------------------------------------

/// Per-player running total for Points 5-3-1 (one row per real player
/// in the foursome).  money = (points − 3 × holesPlayed) × bet_unit.
class Points531PlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final double points;
  final int    holesPlayed;
  final double money;

  /// `16.2 · CH 14` — see `utils/handicap_label.dart`. The index is who a
  /// golfer is and the CH is what he plays off today; a net figure cannot be
  /// read against either one alone.
  final int?    courseHandicap;
  final String  handicapIndex;

  const Points531PlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.points,
    required this.holesPlayed,
    required this.money,
    this.courseHandicap,
    this.handicapIndex = '',
  });

  factory Points531PlayerTotal.fromJson(Map<String, dynamic> j) =>
      Points531PlayerTotal(
        playerId:    j['player_id']    as int,
        name:        j['name']         as String? ?? '',
        shortName:   j['short_name']   as String? ?? '',
        points:      (j['points']      as num?)?.toDouble() ?? 0.0,
        holesPlayed: j['holes_played'] as int? ?? 0,
        money:       (j['money']       as num?)?.toDouble() ?? 0.0,
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        handicapIndex: (j['handicap_index'] as String?) ?? '',
      );
}

/// Per-player entry for a single hole.
class Points531HoleEntry {
  final int    playerId;
  final String name;
  final String shortName;
  final int    netScore;
  final double points;

  const Points531HoleEntry({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.netScore,
    required this.points,
  });

  factory Points531HoleEntry.fromJson(Map<String, dynamic> j) =>
      Points531HoleEntry(
        playerId:  j['player_id']  as int,
        name:      j['name']       as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        netScore:  j['net_score']  as int? ?? 0,
        points:    (j['points']    as num?)?.toDouble() ?? 0.0,
      );
}

/// One hole in the points grid — [entries] are sorted winner-first.
class Points531Hole {
  final int hole;
  /// The hole's par. Null on a round with no tee assigned yet.
  final int? par;
  final List<Points531HoleEntry> entries;

  const Points531Hole({required this.hole, this.par, required this.entries});

  factory Points531Hole.fromJson(Map<String, dynamic> j) => Points531Hole(
        hole: j['hole'] as int? ?? 0,
        par: (j['par'] as num?)?.toInt(),
        entries: (j['entries'] as List? ?? [])
            .map((e) => Points531HoleEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Full summary for a Points 5-3-1 game — shape mirrors the Python
/// points_531_summary() output.
// ---------------------------------------------------------------------------
// Las Vegas (2v2)
// ---------------------------------------------------------------------------

class VegasPlayer {
  final int id;
  final String name;
  final String shortName;
  const VegasPlayer({required this.id, required this.name, required this.shortName});
  factory VegasPlayer.fromJson(Map<String, dynamic> j) => VegasPlayer(
        id: j['player_id'] as int,
        name: j['name'] as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
      );
}

class VegasTeamSummary {
  final int teamNumber;            // 1 or 2
  final List<VegasPlayer> players;
  final int points;                // total points won across the round
  final double money;              // per-player money (point diff × bet_unit, capped)
  const VegasTeamSummary({
    required this.teamNumber,
    required this.players,
    required this.points,
    required this.money,
  });
  factory VegasTeamSummary.fromJson(Map<String, dynamic> j) => VegasTeamSummary(
        teamNumber: j['team_number'] as int,
        players: (j['players'] as List? ?? [])
            .map((p) => VegasPlayer.fromJson(p as Map<String, dynamic>))
            .toList(),
        points: j['points'] as int? ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0.0,
      );
  List<int> get playerIds => players.map((p) => p.id).toList();
}

class VegasHole {
  final int hole;
  final int? team1Number;          // effective numbers used to decide (post-flip)
  final int? team2Number;
  final String? winner;            // 'team1' | 'team2' | 'halved'
  final int points;
  final int multiplier;            // birdie multiplier applied (multiplier mode)
  final int carry;                 // holes carried into this one
  const VegasHole({
    required this.hole,
    this.team1Number,
    this.team2Number,
    this.winner,
    required this.points,
    required this.multiplier,
    required this.carry,
  });
  factory VegasHole.fromJson(Map<String, dynamic> j) => VegasHole(
        hole: j['hole'] as int,
        team1Number: j['team1_number'] as int?,
        team2Number: j['team2_number'] as int?,
        winner: j['winner'] as String?,
        points: j['points'] as int? ?? 0,
        multiplier: j['multiplier'] as int? ?? 1,
        carry: j['carry'] as int? ?? 0,
      );
}

class VegasSummary {
  final String status;             // pending | in_progress | complete
  final String handicapMode;
  final int    netPercent;
  final bool   netMaxDoubleBogey;
  final String birdieMode;         // 'flip' | 'multiplier'
  final bool   carryover;
  final List<VegasTeamSummary> teams;
  final List<VegasHole> holes;
  final double betUnit;

  /// The per-hole gross card, exactly as `HoleGridScorecard` wants it — raw
  /// maps, because that widget reads the server's own shape and converting on
  /// the way in would only be a second place for the two to disagree.
  ///
  /// **Vegas is a digit game with no scorecard of its own**, so this block
  /// exists precisely to give a net or strokes-off player somewhere to see
  /// where their strokes fall. Each hole carries `winner_team`, which is what
  /// tints the winning side's two cells.
  final List<Map<String, dynamic>> scorecardHoles;
  final List<Map<String, dynamic>> scorecardPlayers;
  final List<int> scorecardHolesInPlay;

  const VegasSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.netMaxDoubleBogey,
    required this.birdieMode,
    required this.carryover,
    required this.teams,
    required this.holes,
    required this.betUnit,
    this.scorecardHoles = const [],
    this.scorecardPlayers = const [],
    this.scorecardHolesInPlay = const [],
  });

  factory VegasSummary.fromJson(Map<String, dynamic> j) => VegasSummary(
        status: j['status'] as String? ?? 'pending',
        handicapMode: (j['handicap'] as Map?)?['mode'] as String? ?? 'net',
        netPercent: (j['handicap'] as Map?)?['net_percent'] as int? ?? 100,
        netMaxDoubleBogey: j['net_max_double_bogey'] as bool? ?? true,
        birdieMode: j['birdie_mode'] as String? ?? 'flip',
        carryover: j['carryover'] as bool? ?? false,
        teams: (j['teams'] as List? ?? [])
            .map((t) => VegasTeamSummary.fromJson(t as Map<String, dynamic>))
            .toList(),
        holes: (j['holes'] as List? ?? [])
            .map((h) => VegasHole.fromJson(h as Map<String, dynamic>))
            .toList(),
        betUnit: ((j['money'] as Map?)?['bet_unit'] as num?)?.toDouble() ?? 0.0,
        scorecardHoles: (((j['scorecard'] as Map?)?['holes']) as List? ??
                const [])
            .map((h) => Map<String, dynamic>.from(h as Map))
            .toList(),
        scorecardPlayers: (((j['scorecard'] as Map?)?['players']) as List? ??
                const [])
            .map((p) => Map<String, dynamic>.from(p as Map))
            .toList(),
        scorecardHolesInPlay:
            (((j['scorecard'] as Map?)?['holes_in_play']) as List? ?? const [])
                .map((e) => (e as num).toInt())
                .toList(),
      );

  bool get isStarted => teams.length == 2 &&
      teams.every((t) => t.players.length == 2);

  /// team color helper: 1 → team1, 2 → team2 (caller maps to GameColors).
  int? teamOf(int playerId) {
    for (final t in teams) {
      if (t.playerIds.contains(playerId)) return t.teamNumber;
    }
    return null;
  }
}

class Points531Summary {
  /// 'pending' | 'in_progress' | 'complete'.  Matches the MatchStatus
  /// values used by other games.
  final String status;
  final String handicapMode;
  final int    netPercent;
  final List<Points531PlayerTotal> players;
  final List<Points531Hole>        holes;
  final double betUnit;
  final int    parPerHole;
  /// Per-player loss cap, or null when uncapped.  Null is equivalent to
  /// 36 × betUnit (the theoretical 5-3-1 max loss), so the setup screen
  /// pre-fills 36 × betUnit and only stores a value when the user lowers it.
  final double? lossCap;
  final String  payoutStyle;   // 'pool' | 'per_point'
  final String  perPointMode;  // 'average' | 'all' | 'first'

  /// The standard card, exactly as `HoleGridScorecard` wants it — raw maps,
  /// because that widget reads the server's own shape and converting on the
  /// way in would only be a second place for the two to disagree.
  ///
  /// Each score carries `points` as well as `gross` and `strokes`, which is
  /// what lets one widget draw the gross block and the per-hole points block
  /// beneath it, sharing the hole columns and the scroll.
  final List<Map<String, dynamic>> scorecardHoles;
  final List<Map<String, dynamic>> scorecardPlayers;
  final List<int> scorecardHolesInPlay;

  /// Every hole this round plays, in PLAY order. `[1..18]` for an ordinary
  /// round, `[7..18, 1..6]` off a shotgun, nine entries on a nine-holer.
  final List<int> holesInPlay;

  /// The last hole PLAYED, in play order — 0 before the round starts.
  final int currentHole;

  const Points531Summary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.players,
    required this.holes,
    required this.betUnit,
    required this.parPerHole,
    this.lossCap,
    this.payoutStyle  = 'per_point',
    this.perPointMode = 'average',
    this.scorecardHoles = const [],
    this.scorecardPlayers = const [],
    this.scorecardHolesInPlay = const [],
    this.holesInPlay = const [],
    this.currentHole = 0,
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  factory Points531Summary.fromJson(Map<String, dynamic> j) {
    final hcap  = j['handicap'] as Map<String, dynamic>? ?? {};
    final money = j['money']    as Map<String, dynamic>? ?? {};
    return Points531Summary(
      status:       j['status'] as String? ?? 'pending',
      handicapMode: hcap['mode']        as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?    ?? 100,
      players: (j['players'] as List? ?? [])
          .map((p) => Points531PlayerTotal
              .fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => Points531Hole.fromJson(h as Map<String, dynamic>))
          .toList(),
      betUnit:    (money['bet_unit']     as num?)?.toDouble() ?? 1.0,
      parPerHole: money['par_per_hole']  as int?    ?? 3,
      lossCap:    (money['loss_cap']     as num?)?.toDouble(),
      payoutStyle:  money['payout_style']   as String? ?? 'per_point',
      perPointMode: money['per_point_mode'] as String? ?? 'average',
      scorecardHoles: (((j['scorecard'] as Map?)?['holes']) as List? ??
              const [])
          .map((h) => Map<String, dynamic>.from(h as Map))
          .toList(),
      scorecardPlayers: (((j['scorecard'] as Map?)?['players']) as List? ??
              const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      scorecardHolesInPlay:
          (((j['scorecard'] as Map?)?['holes_in_play']) as List? ?? const [])
              .map((e) => (e as num).toInt())
              .toList(),
      holesInPlay: (j['holes_in_play'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      currentHole: (j['current_hole'] as num?)?.toInt() ?? 0,
    );
  }
}

// ---------------------------------------------------------------------------
// Honors (side-game-only carry-token points game)
// ---------------------------------------------------------------------------

/// Per-player total for an Honors game.  [points] == [holesHeld] (1 point per
/// hole the player held the honor).
class HonorsPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final int    points;
  final int    holesHeld;
  final double money;
  final int?   phcpInPlay;

  const HonorsPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.points,
    required this.holesHeld,
    required this.money,
    this.phcpInPlay,
  });

  factory HonorsPlayerTotal.fromJson(Map<String, dynamic> j) =>
      HonorsPlayerTotal(
        playerId:   j['player_id']    as int,
        name:       j['name']         as String? ?? '',
        shortName:  j['short_name']   as String? ?? '',
        points:     j['points']       as int? ?? 0,
        holesHeld:  j['holes_held']   as int? ?? 0,
        money:      (j['money']       as num?)?.toDouble() ?? 0.0,
        phcpInPlay: j['phcp_in_play'] as int?,
      );
}

/// One hole in the honor trail — who won it outright ([winnerShort], null on a
/// tie) and who held the honor after it ([holderShort]).  [average] is the
/// running field-average of points after this hole.
class HonorsHole {
  final int     hole;
  final int?    par;
  final int?    winnerId;
  final String? winnerShort;
  final int?    holderId;
  final String? holderShort;
  final double? average;

  const HonorsHole({
    required this.hole,
    this.par,
    this.winnerId,
    this.winnerShort,
    this.holderId,
    this.holderShort,
    this.average,
  });

  factory HonorsHole.fromJson(Map<String, dynamic> j) => HonorsHole(
        hole:        j['hole']         as int? ?? 0,
        par:         j['par']          as int?,
        winnerId:    j['winner_id']    as int?,
        winnerShort: j['winner_short'] as String?,
        holderId:    j['holder_id']    as int?,
        holderShort: j['holder_short'] as String?,
        average:     (j['average']     as num?)?.toDouble(),
      );
}

/// Full summary for an Honors game — shape mirrors honors_summary() in
/// services/honors.py.
class HonorsSummary {
  final String status;          // 'pending' | 'in_progress' | 'complete'
  final String handicapMode;
  final int    netPercent;
  final List<HonorsPlayerTotal> players;   // sorted money desc
  final List<HonorsHole>        holes;     // in play order
  final String? currentHolderShort;
  final double  betUnit;
  final double  average;        // final field average of points
  final String  payoutStyle;    // 'pool' | 'per_point'
  final String  perPointMode;   // 'average' | 'all' | 'first'
  final double? lossCap;
  /// Players IN the game (empty = all real players in the foursome).
  final List<int> participantPlayerIds;

  const HonorsSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.players,
    required this.holes,
    this.currentHolderShort,
    required this.betUnit,
    required this.average,
    this.payoutStyle  = 'per_point',
    this.perPointMode = 'average',
    this.lossCap,
    this.participantPlayerIds = const [],
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  factory HonorsSummary.fromJson(Map<String, dynamic> j) {
    final hcap    = j['handicap'] as Map<String, dynamic>? ?? {};
    final money   = j['money']    as Map<String, dynamic>? ?? {};
    final current = j['current']  as Map<String, dynamic>? ?? {};
    return HonorsSummary(
      status:       j['status'] as String? ?? 'pending',
      handicapMode: hcap['mode']        as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?    ?? 100,
      players: (j['players'] as List? ?? [])
          .map((p) => HonorsPlayerTotal.fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => HonorsHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      currentHolderShort: current['holder_short'] as String?,
      betUnit:      (money['bet_unit'] as num?)?.toDouble() ?? 1.0,
      average:      (money['average']  as num?)?.toDouble() ?? 0.0,
      payoutStyle:  money['payout_style']   as String? ?? 'per_point',
      perPointMode: money['per_point_mode'] as String? ?? 'average',
      lossCap:      (money['loss_cap'] as num?)?.toDouble(),
      participantPlayerIds:
          (j['participant_player_ids'] as List? ?? []).cast<int>(),
    );
  }
}

// ---------------------------------------------------------------------------
// Skins
// ---------------------------------------------------------------------------

/// Per-player running total for a Skins game.
class SkinsPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;

  /// Place on the CARD, which is what a golfer's colour follows — this
  /// list is sorted by SKINS, so its index moves the moment somebody wins
  /// one. Null from a server that does not send it; the board then falls
  /// back to the list position, exactly as it did before.
  final int?   rosterIndex;
  final int    skinsWon;    // regular per-hole skins
  final int    junkSkins;   // manually entered junk skins
  final int    totalSkins;  // skinsWon + junkSkins
  final double payout;      // share of the pool (pool mode) / signed net (per-skin)
  final double net;         // signed, zero-sum net (+received / −owed) for Settlement

  /// `16.2 · CH 14` — see `utils/handicap_label.dart`. The index is who a
  /// golfer is and the CH is what he plays off today; a net figure cannot be
  /// read against either one alone.
  final int?    courseHandicap;
  final String  handicapIndex;

  const SkinsPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    this.rosterIndex,
    required this.skinsWon,
    required this.junkSkins,
    required this.totalSkins,
    required this.payout,
    this.net = 0.0,
    this.courseHandicap,
    this.handicapIndex = '',
  });

  factory SkinsPlayerTotal.fromJson(Map<String, dynamic> j) =>
      SkinsPlayerTotal(
        playerId:   j['player_id']   as int,
        name:       j['name']        as String? ?? '',
        shortName:  j['short_name']  as String? ?? '',
        rosterIndex: (j['roster_index'] as num?)?.toInt(),
        skinsWon:   j['skins_won']   as int? ?? 0,
        junkSkins:  j['junk_skins']  as int? ?? 0,
        totalSkins: j['total_skins'] as int? ?? 0,
        payout:     (j['payout']     as num?)?.toDouble() ?? 0.0,
        net:        (j['net']        as num?)?.toDouble() ?? 0.0,
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        handicapIndex: (j['handicap_index'] as String?) ?? '',
      );
}

/// A single junk-skin entry on a hole (one player's count).
class SkinsJunkEntry {
  final int    playerId;
  final String shortName;
  final int    count;
  /// What made up the count, named. **Empty on a round played before junk
  /// had names** — sixteen such rows exist and are read, never rewritten, so
  /// the board shows the count without inventing a label for it.
  final List<SpotTypeInfo> types;

  const SkinsJunkEntry({
    required this.playerId,
    required this.shortName,
    required this.count,
    this.types = const [],
  });

  factory SkinsJunkEntry.fromJson(Map<String, dynamic> j) => SkinsJunkEntry(
        playerId:  j['player_id']  as int,
        shortName: j['short_name'] as String? ?? '',
        count:     j['count']      as int? ?? 0,
        types: (j['types'] as List? ?? const [])
            .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
            .toList(),
      );
}

/// Per-hole outcome for the skins grid.
class SkinsHole {
  final int         hole;
  /// The hole's par. The server has always sent it; nothing parsed it until
  /// the board's Up-next card needed it.
  final int?        par;
  final int?        winnerId;
  final String?     winnerShort;
  final int         skinsValue;  // skins at stake / awarded
  final bool        isCarry;     // true when skin carried (tied, carryover=on)
  /// isCarry=false && winnerId==null → skin was killed (no-carryover tie)
  final List<SkinsJunkEntry> junk;

  const SkinsHole({
    required this.hole,
    this.par,
    required this.winnerId,
    required this.winnerShort,
    required this.skinsValue,
    required this.isCarry,
    required this.junk,
  });

  bool get isDead => !isCarry && winnerId == null;

  factory SkinsHole.fromJson(Map<String, dynamic> j) => SkinsHole(
        hole:        j['hole']         as int? ?? 0,
        par:         j['par']          as int?,
        winnerId:    j['winner_id']    as int?,
        winnerShort: j['winner_short'] as String?,
        skinsValue:  j['skins_value']  as int? ?? 1,
        isCarry:     j['is_carry']     as bool? ?? false,
        junk: (j['junk'] as List? ?? [])
            .map((e) => SkinsJunkEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Full summary for a Skins game — mirrors the Python skins_summary() shape.
class SkinsSummary {
  /// 'pending' | 'in_progress' | 'complete'.
  final String status;
  final String handicapMode;
  final int    netPercent;
  final bool   carryover;
  final bool   allowJunk;
  /// 'none' | 'net_par' | 'gross_par' — the lowest score that can win a skin.
  final String skinMinimum;
  /// A gross birdie beats a net birdie — not a net eagle, which still
    /// wins on net. `services/skin_rules.py` owns the rule and its words.
  final bool   birdieSteal;
  /// The server's own phrase for the rules in force, '' when neither is on —
  /// test it rather than render "no minimum" at a group playing plain skins.
  final String skinRules;
  /// The CONSEQUENCE sentence and the option catalogue, both
  /// the server's words. See utils/skin_rules_display.dart for
  /// why the client no longer writes either.
  final String skinRulesNote;
  final List<dynamic> skinRuleCopy;
  /// Players IN the game (subset side game). Empty = all real players.
  final List<int> participantPlayerIds;
  final List<SkinsPlayerTotal> players;
  final List<SkinsHole>        holes;
  final double betUnit;

  /// What ONE skin is worth, the SERVER's figure
  /// (`services.skins.skin_worth`) — everybody's stake, the winner's
  /// included. Null from an older server, and the board then derives it as
  /// it always did. Zero under a pool, which has no per-skin price: one pot
  /// is divided among however many skins get won.
  final double? skinWorth;
  final double pool;      // num_players × bet_unit
  final int    totalSkins; // grand total skins won (denominator)
  // Payout mode (2-axis; maps to the shared wager engine).
  final String  payoutStyle;   // 'pool' | 'per_point'

  /// The same `holes` and `players` the leaderboard hands `HoleGridScorecard`,
  /// kept as RAW MAPS beside the typed lists.
  ///
  /// The payload is already the card's shape — hole, par, stroke index,
  /// `winner_id` and per-player gross with strokes — so nothing new is fetched
  /// and nothing is converted. Converting the typed objects back would be a
  /// second reading of the server's shape, which is the one thing that makes
  /// two cards drift.
  final List<Map<String, dynamic>> scorecardHoles;
  final List<Map<String, dynamic>> scorecardPlayers;
  final List<int> scorecardHolesInPlay;
  final String  perPointMode;  // 'average' | 'all' | 'first'
  final double  perPointRate;  // $/skin (per_point)
  final double? lossCap;       // per-player loss cap (per_point); null = uncapped

  // ── junk, set up like Spots ──────────────────────────────────────────────
  /// Which named junk the group agreed to. Empty when junk is off.
  final List<SpotTypeInfo> junkInPlay;
  /// The subset the hole's tick sheet offers — the greenie has its own pick
  /// and birdies come off the card.
  final List<SpotTypeInfo> junkSheetTypes;
  final SpotsGreenieState  junkGreenie;
  final String             junkBirdieBasis;   // 'gross' | 'net_so'
  /// Every type the server knows, for the setup checklist — which has to
  /// draw the UNTICKED rows too, and must not keep its own list of names.
  final List<SpotTypeInfo> junkCatalogue;

  /// The SHEET types a golfer has on a hole — what his + Junk button reads.
  List<SpotTypeInfo> junkSheetTypesFor(int playerId, int hole) {
    final allowed = {for (final t in junkSheetTypes) t.type};
    for (final h in holes) {
      if (h.hole != hole) continue;
      for (final e in h.junk) {
        if (e.playerId == playerId) {
          return [for (final t in e.types) if (allowed.contains(t.type)) t];
        }
      }
    }
    return const [];
  }

  /// Everything a golfer has on a hole, sheet or not — a greenie and a birdie
  /// belong in the hole's own line and never on the button.
  List<SpotTypeInfo> junkTypesFor(int playerId, int hole) {
    for (final h in holes) {
      if (h.hole != hole) continue;
      for (final e in h.junk) {
        if (e.playerId == playerId) return e.types;
      }
    }
    return const [];
  }

  bool get junkGreenieInPlay => junkInPlay.any((t) => t.type == 'greenie');

  const SkinsSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.carryover,
    required this.allowJunk,
    this.skinMinimum = 'none',
    this.birdieSteal = false,
    this.skinRules   = '',
    this.skinRulesNote = '',
    this.skinRuleCopy  = const [],
    this.participantPlayerIds = const [],
    required this.players,
    required this.holes,
    required this.betUnit,
    required this.pool,
    required this.totalSkins,
    this.payoutStyle  = 'pool',
    this.perPointMode = 'first',
    this.perPointRate = 0.0,
    this.skinWorth,
    this.lossCap,
    this.junkInPlay      = const [],
    this.junkSheetTypes  = const [],
    this.junkGreenie     = const SpotsGreenieState(),
    this.junkBirdieBasis = 'gross',
    this.junkCatalogue   = const [],
    this.scorecardHoles = const [],
    this.scorecardPlayers = const [],
    this.scorecardHolesInPlay = const [],
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  factory SkinsSummary.fromJson(Map<String, dynamic> j) {
    final hcap  = j['handicap'] as Map<String, dynamic>? ?? {};
    final money = j['money']    as Map<String, dynamic>? ?? {};
    return SkinsSummary(
      status:       j['status']     as String? ?? 'pending',
      handicapMode: hcap['mode']        as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?    ?? 100,
      carryover:    j['carryover']  as bool? ?? true,
      allowJunk:    j['allow_junk'] as bool? ?? false,
      // Defaults are the "the server did not tell us" case, which for an
      // older server is also the correct behaviour: plain skins.
      skinMinimum:  j['skin_minimum'] as String? ?? 'none',
      birdieSteal:  j['birdie_steal'] as bool?   ?? false,
      skinRules:    j['skin_rules']   as String? ?? '',
      skinRulesNote: j['skin_rules_note'] as String? ?? '',
      skinRuleCopy:  (j['skin_rule_copy'] as List?) ?? const [],
      participantPlayerIds: (j['participant_player_ids'] as List? ?? const [])
          .map((e) => e as int).toList(),
      players: (j['players'] as List? ?? [])
          .map((p) => SkinsPlayerTotal.fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => SkinsHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      betUnit:    (money['bet_unit']    as num?)?.toDouble() ?? 1.0,
      pool:       (money['pool']        as num?)?.toDouble() ?? 0.0,
      totalSkins: (money['total_skins'] as num?)?.toInt()   ?? 0,
      payoutStyle:  j['payout_style']?.toString()  ?? 'pool',
      perPointMode: j['per_point_mode']?.toString() ?? 'first',
      perPointRate: (j['per_point_rate'] as num?)?.toDouble() ?? 0.0,
      skinWorth: (j['skin_worth'] as num?)?.toDouble(),
      lossCap:      (j['loss_cap'] as num?)?.toDouble(),
      scorecardHoles: (j['holes'] as List? ?? const [])
          .map((h) => Map<String, dynamic>.from(h as Map))
          .toList(),
      scorecardPlayers: (j['players'] as List? ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      scorecardHolesInPlay: (j['holes_in_play'] as List? ?? const [])
          .map((e) => (e as num).toInt())
          .toList(),
      junkInPlay: (j['junk_in_play'] as List? ?? const [])
          .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
      junkSheetTypes: (j['junk_sheet_types'] as List? ?? const [])
          .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
      junkGreenie: SpotsGreenieState.fromJson(
          (j['junk_greenie'] as Map<String, dynamic>?) ?? const {}),
      junkBirdieBasis: j['junk_birdie_basis']?.toString() ?? 'gross',
      junkCatalogue: (j['junk_catalogue'] as List? ?? const [])
          .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Spots (capture add-on — per-hole achievement tallies, separate pot)
// ---------------------------------------------------------------------------

class SpotsPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final int    spots;
  final double payout;   // net (pay-around) or pool share − ante

  const SpotsPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.spots,
    required this.payout,
  });

  factory SpotsPlayerTotal.fromJson(Map<String, dynamic> j) => SpotsPlayerTotal(
        playerId:  j['player_id'] as int,
        name:      j['name']       as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        spots:     j['spots']      as int? ?? 0,
        payout:    (j['payout']    as num?)?.toDouble() ?? 0.0,
      );
}

/// One player's spot count on a hole.
/// One named spot, with the name the SERVER gave it.
///
/// The label is never built on the phone: a board that printed `eagle`
/// because a client missed a slug is the failure this avoids, which is the
/// same reason every game's name comes from `GameType`. The one-line
/// DESCRIPTIONS are the client's, in `spotTypeBlurb` — they are copy.
class SpotTypeInfo {
  final String type;
  final String label;
  final int    worth;

  const SpotTypeInfo({required this.type, required this.label,
                      this.worth = 1});

  factory SpotTypeInfo.fromJson(Map<String, dynamic> j) => SpotTypeInfo(
        type:  j['type']  as String? ?? '',
        label: j['label'] as String? ?? '',
        worth: (j['worth'] as num?)?.toInt() ?? 1,
      );
}

class SpotsEntry {
  final int    playerId;
  final String shortName;
  final int    count;
  /// What made up the count, in catalogue order — so the row can read
  /// "2 Sandy, Chippy" rather than "3 spots", which is option D's whole
  /// argument over a bare stepper.
  final List<SpotTypeInfo> types;

  const SpotsEntry({
    required this.playerId,
    required this.shortName,
    required this.count,
    this.types = const [],
  });

  factory SpotsEntry.fromJson(Map<String, dynamic> j) => SpotsEntry(
        playerId:  j['player_id']  as int,
        shortName: j['short_name'] as String? ?? '',
        count:     j['count']      as int? ?? 0,
        types: (j['types'] as List? ?? [])
            .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
            .toList(),
      );
}

/// One par 3's greenie: who took it, what it is worth, and where a carry
/// came from. **`worth` is derived server-side** by walking the par 3s in
/// play order, so an edit to an earlier one moves this.
class SpotsGreenieHole {
  final int     hole;
  final int     worth;
  final int?    carriedFrom;
  final int?    winnerId;
  final String? winnerShort;
  /// False means nobody has answered yet — which is NOT the same as Nobody
  /// having been picked. Only an answered Nobody carries.
  final bool    decided;
  /// He was closest and did NOT par it, so he keeps nothing and it carries.
  /// A greenie takes on the green in one AND a par; the app can only see the
  /// second, so the pick says who was closest and the score decides.
  final bool    missed;
  /// Picked, score not in yet — provisional, and the carry has not moved.
  final bool    pendingScore;
  /// Played out with nobody recorded as taking it, so it carries without
  /// anybody having tapped Nobody. On the course that is the commonest way a
  /// greenie goes unclaimed: miss the green, say nothing, walk on.
  final bool    unclaimed;

  const SpotsGreenieHole({
    required this.hole,
    required this.worth,
    this.carriedFrom,
    this.winnerId,
    this.winnerShort,
    this.decided = false,
    this.missed = false,
    this.pendingScore = false,
    this.unclaimed = false,
  });

  factory SpotsGreenieHole.fromJson(Map<String, dynamic> j) =>
      SpotsGreenieHole(
        hole:        j['hole']  as int? ?? 0,
        worth:       j['worth'] as int? ?? 1,
        carriedFrom: j['carried_from'] as int?,
        winnerId:    j['winner_id']    as int?,
        winnerShort: j['winner_short'] as String?,
        decided:     j['decided'] as bool? ?? false,
        missed:       j['missed'] as bool? ?? false,
        pendingScore: j['pending_score'] as bool? ?? false,
        unclaimed:    j['unclaimed'] as bool? ?? false,
      );
}

class SpotsGreenieState {
  final bool                   carry;
  /// A par is required as well as being on in one. Always true today; it is
  /// a field so the card states the rule from the server rather than from
  /// copy typed next to the chips.
  final bool                   needsPar;
  final List<SpotsGreenieHole> holes;
  /// The next par 3 with no answer — null once they are all in.
  final SpotsGreenieHole?      next;

  const SpotsGreenieState({
    this.carry = true,
    this.needsPar = true,
    this.holes = const [],
    this.next,
  });

  factory SpotsGreenieState.fromJson(Map<String, dynamic> j) =>
      SpotsGreenieState(
        carry: j['carry'] as bool? ?? true,
        needsPar: j['needs_par'] as bool? ?? true,
        holes: (j['holes'] as List? ?? [])
            .map((h) => SpotsGreenieHole.fromJson(h as Map<String, dynamic>))
            .toList(),
        next: j['next'] == null
            ? null
            : SpotsGreenieHole.fromJson(j['next'] as Map<String, dynamic>),
      );

  SpotsGreenieHole? forHole(int hole) {
    for (final h in holes) {
      if (h.hole == hole) return h;
    }
    return null;
  }
}

class SpotsHole {
  final int             hole;
  final List<SpotsEntry> spots;
  const SpotsHole({required this.hole, required this.spots});

  factory SpotsHole.fromJson(Map<String, dynamic> j) => SpotsHole(
        hole: j['hole'] as int? ?? 0,
        spots: (j['spots'] as List? ?? [])
            .map((e) => SpotsEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Full summary for a Spots game — mirrors the Python spots_summary() shape.
class SpotsSummary {
  final String status;        // 'pending' | 'in_progress' | 'complete'
  final String payoutStyle;   // 'pool' | 'per_point'
  final String perPointMode;  // 'average' | 'all' | 'first'
  final double? lossCap;
  final List<SpotsPlayerTotal> players;
  final List<SpotsHole>        holes;
  final double betUnit;
  final int    totalSpots;
  /// Every type the group agreed to play, for the leaderboard's In play card.
  final List<SpotTypeInfo> inPlay;
  /// The subset the hole's tick sheet offers — the greenie has its own pick
  /// and birdies come off the card, so neither belongs in a tick list.
  final List<SpotTypeInfo> sheetTypes;
  final SpotsGreenieState  greenie;
  final String             birdieBasis;   // 'gross' | 'net_so'
  /// **Every type the server knows**, in catalogue order — what the setup
  /// checklist is built from. It is sent on every read precisely so the
  /// client does not keep its own list of the names: a configured game's
  /// `inPlay` holds only the group's picks, and filling the gaps from a
  /// hardcoded map made this a second place every type is named.
  final List<SpotTypeInfo> catalogue;

  const SpotsSummary({
    required this.status,
    required this.payoutStyle,
    this.perPointMode = 'all',
    this.lossCap,
    required this.players,
    required this.holes,
    required this.betUnit,
    required this.totalSpots,
    this.inPlay     = const [],
    this.sheetTypes = const [],
    this.greenie    = const SpotsGreenieState(),
    this.birdieBasis = 'gross',
    this.catalogue  = const [],
  });

  /// Count for a given player on a given hole (0 if none).
  int countFor(int playerId, int hole) {
    for (final h in holes) {
      if (h.hole != hole) continue;
      for (final e in h.spots) {
        if (e.playerId == playerId) return e.count;
      }
    }
    return 0;
  }

  /// The types a golfer has on a hole. **Only the SHEET ones**, because this
  /// feeds the tick sheet and the button's label: a greenie or a birdie
  /// showing there would read as something the scorer had entered and could
  /// untick.
  List<SpotTypeInfo> sheetTypesFor(int playerId, int hole) {
    final allowed = {for (final t in sheetTypes) t.type};
    for (final h in holes) {
      if (h.hole != hole) continue;
      for (final e in h.spots) {
        if (e.playerId == playerId) {
          return [for (final t in e.types) if (allowed.contains(t.type)) t];
        }
      }
    }
    return const [];
  }

  /// Everything a golfer has on a hole, sheet or not — what the hole's
  /// status strip reports, where a greenie and a birdie DO belong.
  List<SpotTypeInfo> allTypesFor(int playerId, int hole) {
    for (final h in holes) {
      if (h.hole != hole) continue;
      for (final e in h.spots) {
        if (e.playerId == playerId) return e.types;
      }
    }
    return const [];
  }

  bool get greenieInPlay => inPlay.any((t) => t.type == 'greenie');

  factory SpotsSummary.fromJson(Map<String, dynamic> j) {
    final money = j['money'] as Map<String, dynamic>? ?? {};
    return SpotsSummary(
      status:      j['status']       as String? ?? 'pending',
      payoutStyle: j['payout_style'] as String? ?? 'per_point',
      perPointMode: j['per_point_mode'] as String? ?? 'all',
      lossCap:     (j['loss_cap'] as num?)?.toDouble(),
      players: (j['players'] as List? ?? [])
          .map((p) => SpotsPlayerTotal.fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => SpotsHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      betUnit:    (money['bet_unit']    as num?)?.toDouble() ?? 1.0,
      totalSpots: (money['total_spots'] as num?)?.toInt()    ?? 0,
      inPlay: (j['in_play'] as List? ?? [])
          .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
      sheetTypes: (j['sheet_types'] as List? ?? [])
          .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
      greenie: SpotsGreenieState.fromJson(
          (j['greenie'] as Map<String, dynamic>?) ?? const {}),
      birdieBasis: j['birdie_basis'] as String? ?? 'gross',
      catalogue: (j['catalogue'] as List? ?? [])
          .map((t) => SpotTypeInfo.fromJson(t as Map<String, dynamic>))
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Wolf
// ---------------------------------------------------------------------------

/// Per-player running total for a Wolf game.
class WolfPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final double points;
  final int    holesPlayed;
  final double money;
  final int    phcpInPlay;

  const WolfPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.points,
    required this.holesPlayed,
    required this.money,
    required this.phcpInPlay,
  });

  factory WolfPlayerTotal.fromJson(Map<String, dynamic> j) => WolfPlayerTotal(
        playerId:    j['player_id']    as int,
        name:        j['name']         as String? ?? '',
        shortName:   j['short_name']   as String? ?? '',
        points:      (j['points']      as num?)?.toDouble() ?? 0.0,
        holesPlayed: j['holes_played'] as int? ?? 0,
        money:       (j['money']       as num?)?.toDouble() ?? 0.0,
        phcpInPlay:  j['phcp_in_play'] as int? ?? 0,
      );
}

/// One player's slot in a hole's reverse-honors tee order.  [isWolf] marks
/// the player pinned last (the Wolf); [orderNum] is 1-based for non-Wolf
/// players and null for the Wolf.
class WolfTeeSlot {
  final int    playerId;
  final String shortName;
  final String name;
  final bool   isWolf;
  final int?   orderNum;
  /// Handicap strokes this player gets on this hole (in Wolf's handicap mode) —
  /// shown in the partner picker so the Wolf can see who's getting a shot.
  final int    strokes;

  const WolfTeeSlot({
    required this.playerId,
    required this.shortName,
    required this.name,
    required this.isWolf,
    required this.orderNum,
    this.strokes = 0,
  });

  factory WolfTeeSlot.fromJson(Map<String, dynamic> j) => WolfTeeSlot(
        playerId:  j['player_id']  as int,
        shortName: j['short_name'] as String? ?? '',
        name:      j['name']       as String? ?? '',
        isWolf:    j['is_wolf']    as bool? ?? false,
        orderNum:  j['order_num']  as int?,
        strokes:   j['strokes']    as int? ?? 0,
      );
}

/// One player's computed entry on a Wolf hole.
class WolfHoleEntry {
  final int    playerId;
  final String name;
  final String shortName;
  final String role;       // 'wolf' | 'partner' | 'opponent'
  final int    netScore;
  final int?   gross;
  final double points;

  const WolfHoleEntry({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.role,
    required this.netScore,
    required this.gross,
    required this.points,
  });

  factory WolfHoleEntry.fromJson(Map<String, dynamic> j) => WolfHoleEntry(
        playerId:  j['player_id']  as int,
        name:      j['name']       as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        role:      j['role']       as String? ?? 'opponent',
        netScore:  j['net_score']  as int? ?? 0,
        gross:     j['gross']      as int?,
        points:    (j['points']    as num?)?.toDouble() ?? 0.0,
      );
}

/// One hole of a Wolf game — the assigned Wolf, the decision, the tee
/// order, and (once scored) the per-player results.
class WolfHole {
  final int    hole;
  final int?   par;
  final int?   strokeIndex;
  final int    wolfId;
  final String wolfShort;
  final String decision;        // 'pending' | 'partner' | 'lone' | 'blind'
  final int?   partnerId;
  final String? partnerShort;
  final bool   partnerLocked;   // true → Wolf must go Lone/Blind (no partner)
  final String? winningSide;    // 'wolf' | 'opponents' | 'tie' | null
  final double pot;
  final List<WolfTeeSlot>  teeOrder;
  final List<WolfHoleEntry> entries;

  const WolfHole({
    required this.hole,
    required this.par,
    this.strokeIndex,
    required this.wolfId,
    required this.wolfShort,
    required this.decision,
    required this.partnerId,
    required this.partnerShort,
    required this.partnerLocked,
    required this.winningSide,
    required this.pot,
    required this.teeOrder,
    required this.entries,
  });

  bool get isDecided => decision == 'partner' || decision == 'lone' || decision == 'blind';
  bool get isScored  => entries.isNotEmpty;

  factory WolfHole.fromJson(Map<String, dynamic> j) => WolfHole(
        hole:         j['hole'] as int? ?? 0,
        par:          j['par']  as int?,
        strokeIndex:  j['stroke_index'] as int?,
        wolfId:       j['wolf_id'] as int? ?? 0,
        wolfShort:    j['wolf_short'] as String? ?? '',
        decision:     j['decision'] as String? ?? 'pending',
        partnerId:    j['partner_id'] as int?,
        partnerShort: j['partner_short'] as String?,
        partnerLocked: j['partner_locked'] as bool? ?? false,
        winningSide:  j['winning_side'] as String?,
        pot:          (j['pot'] as num?)?.toDouble() ?? 0.0,
        teeOrder: (j['tee_order'] as List? ?? [])
            .map((t) => WolfTeeSlot.fromJson(t as Map<String, dynamic>))
            .toList(),
        entries: (j['entries'] as List? ?? [])
            .map((e) => WolfHoleEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Full summary for a Wolf game — mirrors services.wolf.wolf_summary().
class WolfSummary {
  final String status;
  final String handicapMode;
  final int    netPercent;
  // Point config / options.
  final int    loneWolfPoints;
  final int    blindWolfPoints;
  final int    teamWinPoints;
  final bool   wolfLosesTies;
  final bool   nonWolfBonus;
  final bool   lastPlaceWolf1718;
  final bool   requireLoneOrBlind;
  final List<int>             wolfOrder;
  /// The group has chosen who is Wolf first (by hand or by draw), rather than
  /// the roster order setup falls back to. The play screen asks until true.
  final bool                  orderChosen;
  /// Rotation positions (0-based) frozen because their hole has been played —
  /// the reorder sheet locks these so a past Wolf can't be changed.
  final List<int>             lockedPositions;
  final List<WolfPlayerTotal> players;
  final List<WolfHole>        holes;
  final double betUnit;
  final double? lossCap;   // per-player loss cap, or null when uncapped

  const WolfSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.loneWolfPoints,
    required this.blindWolfPoints,
    required this.teamWinPoints,
    required this.wolfLosesTies,
    required this.nonWolfBonus,
    required this.lastPlaceWolf1718,
    required this.requireLoneOrBlind,
    required this.wolfOrder,
    this.orderChosen = true,
    this.lockedPositions = const [],
    required this.players,
    required this.holes,
    required this.betUnit,
    this.lossCap,
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  /// The hole record for [hole] (1-based), or null if absent.
  WolfHole? holeFor(int hole) {
    for (final h in holes) {
      if (h.hole == hole) return h;
    }
    return null;
  }

  factory WolfSummary.fromJson(Map<String, dynamic> j) {
    final hcap   = j['handicap'] as Map<String, dynamic>? ?? {};
    final pts    = j['points']   as Map<String, dynamic>? ?? {};
    final money  = j['money']    as Map<String, dynamic>? ?? {};
    return WolfSummary(
      status:            j['status'] as String? ?? 'pending',
      handicapMode:      hcap['mode']        as String? ?? 'net',
      netPercent:        hcap['net_percent'] as int?    ?? 100,
      loneWolfPoints:    pts['lone_wolf']  as int? ?? 3,
      blindWolfPoints:   pts['blind_wolf'] as int? ?? 6,
      teamWinPoints:     pts['team_win']   as int? ?? 1,
      wolfLosesTies:      pts['wolf_loses_ties']       as bool? ?? false,
      nonWolfBonus:       pts['non_wolf_bonus']        as bool? ?? false,
      lastPlaceWolf1718:  pts['last_place_wolf_1718']  as bool? ?? true,
      requireLoneOrBlind: pts['require_lone_or_blind'] as bool? ?? false,
      wolfOrder: (j['wolf_order'] as List? ?? [])
          .map((e) => e as int).toList(),
      orderChosen: j['order_chosen'] as bool? ?? true,
      lockedPositions: (j['locked_positions'] as List? ?? [])
          .map((e) => e as int).toList(),
      players: (j['players'] as List? ?? [])
          .map((p) => WolfPlayerTotal.fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => WolfHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      betUnit: (money['bet_unit'] as num?)?.toDouble() ?? 1.0,
      lossCap: (money['loss_cap'] as num?)?.toDouble(),
    );
  }
}

// ---------------------------------------------------------------------------
// Survivor
// ---------------------------------------------------------------------------

/// Per-player running total for a Survivor game.
class SurvivorPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final double money;
  final int    survivorsWon;
  /// Handicap actually in play after the game's mode + percentage.
  final int    phcpInPlay;

  const SurvivorPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.money,
    required this.survivorsWon,
    required this.phcpInPlay,
  });

  factory SurvivorPlayerTotal.fromJson(Map<String, dynamic> j) =>
      SurvivorPlayerTotal(
        playerId:     j['player_id']     as int,
        name:         j['name']          as String? ?? '',
        shortName:    j['short_name']    as String? ?? '',
        money:        (j['money']        as num?)?.toDouble() ?? 0.0,
        survivorsWon: j['survivors_won'] as int?    ?? 0,
        phcpInPlay:   j['phcp_in_play']  as int?    ?? 0,
      );
}

/// One Survivor — an elimination hole (or several) plus the decider that
/// settled it.  Length and boundaries come from the scores, not from config.
class SurvivorLeg {
  final int     index;
  final int?    startHole;
  final int?    endHole;
  final int     holes;
  final int?    eliminatedId;
  final String? eliminatedShort;
  final int?    winnerId;
  final String? winnerShort;
  /// 'won' | 'split' | 'no_blood' | 'killed' | 'live'.
  ///
  /// 'killed' is the Zombie taking hole 18 outright: the Survivor pays nothing,
  /// but the Zombie IS credited the trophy — killing one is a real achievement,
  /// so the trophy count means "Survivors you DECIDED", not "Survivors you won".
  final String  outcome;
  final bool    complete;
  final double  value;      // the stake each player antes
  final double  payout;     // to the winner (or each half of a split)
  /// Who killed it on 18. Set only when [outcome] is 'killed'.
  final int?    killedById;
  final String? killedByShort;

  const SurvivorLeg({
    required this.index,
    required this.startHole,
    required this.endHole,
    required this.holes,
    required this.eliminatedId,
    required this.eliminatedShort,
    required this.winnerId,
    required this.winnerShort,
    required this.outcome,
    required this.complete,
    required this.value,
    required this.payout,
    this.killedById,
    this.killedByShort,
  });

  bool get isLive    => outcome == 'live';
  bool get isSplit   => outcome == 'split';
  bool get isNoBlood => outcome == 'no_blood';
  /// The Zombie took hole 18 outright — the Survivor pays nothing.
  bool get isKilled  => outcome == 'killed';

  /// "Holes 7-9", or "Hole 18" for a Survivor that started on the last hole.
  String get rangeLabel {
    if (startHole == null) return '—';
    if (endHole == null || endHole == startHole) return 'Hole $startHole';
    return 'Holes $startHole\u2013$endHole';
  }

  factory SurvivorLeg.fromJson(Map<String, dynamic> j) => SurvivorLeg(
        index:           j['index']            as int?    ?? 0,
        startHole:       j['start_hole']       as int?,
        endHole:         j['end_hole']         as int?,
        holes:           j['holes']            as int?    ?? 0,
        eliminatedId:    j['eliminated_id']    as int?,
        eliminatedShort: j['eliminated_short'] as String?,
        winnerId:        j['winner_id']        as int?,
        winnerShort:     j['winner_short']     as String?,
        outcome:         j['outcome']          as String? ?? 'live',
        complete:        j['complete']         as bool?   ?? false,
        value:           (j['value']           as num?)?.toDouble() ?? 0.0,
        payout:          (j['payout']          as num?)?.toDouble() ?? 0.0,
        killedById:      j['killed_by_id']     as int?,
        killedByShort:   j['killed_by_short']  as String?,
      );
}

/// One player's state on a Survivor hole.
class SurvivorHoleEntry {
  final int     playerId;
  final String  shortName;
  final String  name;
  final int?    netScore;
  final int?    gross;
  /// Handicap strokes on this hole — defined for unscored holes too, so the
  /// dots show the whole plan up front.
  final int     strokes;
  /// Was this player still in the Survivor going into this hole?
  final bool    isAlive;
  /// Out of the Survivor but STILL PLAYING it — only ever true with the Zombie
  /// Option on. Drives the plum row and the live (editable) score box, in place
  /// of the dimmed OUT row.
  final bool    isZombie;
  /// This hole is where they came back in — the plum mark on the grid.
  final bool    isResurrected;
  /// Did this hole knock them out?
  final bool    isEliminated;
  /// Did this hole win them the Survivor?
  final bool    isWinner;

  const SurvivorHoleEntry({
    required this.playerId,
    required this.shortName,
    required this.name,
    required this.netScore,
    required this.gross,
    required this.strokes,
    required this.isAlive,
    this.isZombie      = false,
    this.isResurrected = false,
    required this.isEliminated,
    required this.isWinner,
  });

  factory SurvivorHoleEntry.fromJson(Map<String, dynamic> j) =>
      SurvivorHoleEntry(
        playerId:     j['player_id']     as int,
        shortName:    j['short_name']    as String? ?? '',
        name:         j['name']          as String? ?? '',
        netScore:     j['net_score']     as int?,
        gross:        j['gross']         as int?,
        strokes:      j['strokes']       as int?  ?? 0,
        isAlive:      j['is_alive']      as bool? ?? true,
        isZombie:     j['is_zombie']     as bool? ?? false,
        isResurrected: j['is_resurrected'] as bool? ?? false,
        isEliminated: j['is_eliminated'] as bool? ?? false,
        isWinner:     j['is_winner']     as bool? ?? false,
      );
}

/// One hole of a Survivor game.
class SurvivorHole {
  final int     hole;
  final int?    survivor;   // which Survivor this hole belonged to
  /// 'elimination' | 'decider' | 'final' — null until the hole is scored.
  final String? role;
  final int?    par;
  final int?    eliminatedId;
  final String? eliminatedShort;
  final int?    winnerId;
  final String? winnerShort;
  /// 'eliminated' | 'no_elimination' | 'won' | 'carried' | 'split' | 'no_blood'
  final String? event;
  /// The Zombie who came back in on this hole, when one did.
  final int?    resurrectedId;
  final String? resurrectedShort;
  final List<SurvivorHoleEntry> entries;

  const SurvivorHole({
    required this.hole,
    required this.survivor,
    required this.role,
    required this.par,
    required this.eliminatedId,
    required this.eliminatedShort,
    required this.winnerId,
    required this.winnerShort,
    required this.event,
    required this.entries,
    this.resurrectedId,
    this.resurrectedShort,
  });

  bool get isScored => event != null;

  factory SurvivorHole.fromJson(Map<String, dynamic> j) => SurvivorHole(
        hole:            j['hole']             as int,
        survivor:        j['survivor']         as int?,
        role:            j['role']             as String?,
        par:             j['par']              as int?,
        eliminatedId:    j['eliminated_id']    as int?,
        eliminatedShort: j['eliminated_short'] as String?,
        resurrectedId:   j['resurrected_id']    as int?,
        resurrectedShort: j['resurrected_short'] as String?,
        winnerId:        j['winner_id']        as int?,
        winnerShort:     j['winner_short']     as String?,
        event:           j['event']            as String?,
        entries: ((j['entries'] as List?) ?? const [])
            .map((e) => SurvivorHoleEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class SurvivorSummary {
  final String status;
  final String handicapMode;
  final int    netPercent;
  /// When on, the eliminated player keeps playing and can win their way back in.
  final bool   zombieOption;
  final List<SurvivorLeg>         survivors;
  final List<SurvivorPlayerTotal> players;
  final List<SurvivorHole>        holes;
  /// Shared scorecard-grid block (the same shape Sixes / Wolf / Rabbit emit).
  final Map<String, dynamic>      scorecard;
  // Current live state.
  final int       currentSurvivor;
  final List<int> currentAliveIds;
  /// Who is the Zombie RIGHT NOW — the player out of the live Survivor while
  /// the option is on. Null when there is none. The engine owns this; the
  /// client must not re-derive it (a resurrection makes that derivation wrong).
  final int?      currentZombieId;
  /// 'elimination' while three are alive, 'decider' once one is out.
  final String    currentRole;
  final double    betUnit;
  final double    pot;            // three entries
  final double    maxLiability;

  const SurvivorSummary({
    required this.status,
    this.zombieOption = false,
    required this.handicapMode,
    required this.netPercent,
    required this.survivors,
    required this.players,
    required this.holes,
    required this.scorecard,
    required this.currentSurvivor,
    required this.currentAliveIds,
    this.currentZombieId,
    required this.currentRole,
    required this.betUnit,
    required this.pot,
    required this.maxLiability,
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  /// True once one player is out and the surviving two are playing for it.
  bool get isDecider => currentRole == 'decider';

  SurvivorHole? holeFor(int hole) {
    for (final h in holes) {
      if (h.hole == hole) return h;
    }
    return null;
  }

  factory SurvivorSummary.fromJson(Map<String, dynamic> j) {
    final hcap    = j['handicap'] as Map<String, dynamic>? ?? const {};
    final money   = j['money']    as Map<String, dynamic>? ?? const {};
    final current = j['current']  as Map<String, dynamic>? ?? const {};
    return SurvivorSummary(
      status:       j['status'] as String? ?? 'pending',
      zombieOption: j['zombie_option'] as bool? ?? false,
      handicapMode: hcap['mode'] as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int? ?? 100,
      survivors: ((j['survivors'] as List?) ?? const [])
          .map((e) => SurvivorLeg.fromJson(e as Map<String, dynamic>))
          .toList(),
      players: ((j['players'] as List?) ?? const [])
          .map((e) => SurvivorPlayerTotal.fromJson(e as Map<String, dynamic>))
          .toList(),
      holes: ((j['holes'] as List?) ?? const [])
          .map((e) => SurvivorHole.fromJson(e as Map<String, dynamic>))
          .toList(),
      scorecard: (j['scorecard'] as Map<String, dynamic>?) ?? const {},
      currentSurvivor: current['survivor'] as int? ?? 1,
      currentZombieId: current['zombie_id'] as int?,
      currentAliveIds: ((current['alive_ids'] as List?) ?? const [])
          .map((e) => e as int)
          .toList(),
      currentRole:  current['role'] as String? ?? 'elimination',
      betUnit:      (money['bet_unit']      as num?)?.toDouble() ?? 0.0,
      pot:          (money['pot']           as num?)?.toDouble() ?? 0.0,
      maxLiability: (money['max_liability'] as num?)?.toDouble() ?? 0.0,
    );
  }
}


// ---------------------------------------------------------------------------
// Rabbit
// ---------------------------------------------------------------------------

/// Per-player running total for a Rabbit game.
class RabbitPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final double money;
  final int    segmentsWon;
  final int    phcpInPlay;

  /// `16.2 · CH 14` — see `utils/handicap_label.dart`. The index is who a
  /// golfer is and the CH is what he plays off today; a net figure cannot be
  /// read against either one alone.
  final int?    courseHandicap;
  final String  handicapIndex;

  const RabbitPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.money,
    required this.segmentsWon,
    required this.phcpInPlay,
    this.courseHandicap,
    this.handicapIndex = '',
  });

  factory RabbitPlayerTotal.fromJson(Map<String, dynamic> j) =>
      RabbitPlayerTotal(
        playerId:    j['player_id']    as int,
        name:        j['name']         as String? ?? '',
        shortName:   j['short_name']   as String? ?? '',
        money:       (j['money']       as num?)?.toDouble() ?? 0.0,
        segmentsWon: j['segments_won'] as int? ?? 0,
        phcpInPlay:  j['phcp_in_play'] as int? ?? 0,
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        handicapIndex: (j['handicap_index'] as String?) ?? '',
      );
}

/// One segment of a Rabbit match (1×18, 2×9, or 3×6).
class RabbitSegment {
  final int    index;
  final bool   isExtra;     // an "extra rabbit" spun off an early-decided leg
  final int    startHole;
  final int    endHole;
  final int    holes;       // leg length; a 1-hole extra pays half
  final int?   holderId;
  final String? holderShort;
  final int    lead;
  final bool   complete;
  /// The hole the leg became mathematically safe on, when that's before its
  /// last hole — the holder's lead can no longer be caught.  With extra
  /// rabbits ON the leg ENDS there so this equals [endHole]; with them OFF the
  /// leg plays out its full range and this is the only signal it's settled.
  /// Null while the leg is still live (or from a server predating the field).
  final int?   decidedOn;
  final double value;       // per-leg stake, INCLUDING anything carried in
  /// What rolled in from loose rabbits before it — 0 without carry.
  final double carriedIn;
  final double payout;

  const RabbitSegment({
    required this.index,
    this.isExtra = false,
    required this.startHole,
    required this.endHole,
    this.holes = 0,
    required this.holderId,
    required this.holderShort,
    required this.lead,
    required this.complete,
    this.decidedOn,
    this.value = 0.0,
    this.carriedIn = 0.0,
    required this.payout,
  });

  /// True when this leg is a single-hole extra (settles for half the stake).
  bool get isHalf => isExtra && holes == 1;

  /// True when the leg was settled before its last hole AND still ran holes
  /// after that — i.e. the range on screen overstates what was actually being
  /// played for.  (With extra rabbits on, the leg ends on [decidedOn], so this
  /// is false and the range already tells the truth.)
  bool get decidedEarly => decidedOn != null && decidedOn != endHole;

  factory RabbitSegment.fromJson(Map<String, dynamic> j) => RabbitSegment(
        index:       j['index']       as int? ?? 0,
        isExtra:     j['is_extra']    as bool? ?? false,
        startHole:   j['start_hole']  as int? ?? 0,
        endHole:     j['end_hole']    as int? ?? 0,
        holes:       j['holes']       as int? ?? 0,
        holderId:    j['holder_id']   as int?,
        holderShort: j['holder_short'] as String?,
        lead:        j['lead']        as int? ?? 0,
        complete:    j['complete']    as bool? ?? false,
        decidedOn:   j['decided_on']  as int?,
        value:       (j['value']      as num?)?.toDouble() ?? 0.0,
        carriedIn:   (j['carried_in'] as num?)?.toDouble() ?? 0.0,
        payout:      (j['payout']     as num?)?.toDouble() ?? 0.0,
      );
}

/// One player's score on a Rabbit hole.
class RabbitHoleEntry {
  final int    playerId;
  final String shortName;
  final String name;
  final int?   netScore;
  final int?   gross;
  /// Handicap strokes received on this hole, per the engine's ACTUAL allocation
  /// (per-segment for a segmented strokes-off game) — defined for unscored holes
  /// too, so the stroke dots stay stable across the round.  Null only from a
  /// legacy server that predates the field (caller falls back to gross − net /
  /// a client estimate).
  final int?   strokes;
  final bool   isWinner;
  final bool   isHolder;

  const RabbitHoleEntry({
    required this.playerId,
    required this.shortName,
    required this.name,
    required this.netScore,
    required this.gross,
    required this.strokes,
    required this.isWinner,
    required this.isHolder,
  });

  factory RabbitHoleEntry.fromJson(Map<String, dynamic> j) => RabbitHoleEntry(
        playerId:  j['player_id']  as int,
        shortName: j['short_name'] as String? ?? '',
        name:      j['name']       as String? ?? '',
        netScore:  j['net_score']  as int?,
        gross:     j['gross']      as int?,
        strokes:   j['strokes']    as int?,
        isWinner:  j['is_winner']  as bool? ?? false,
        isHolder:  j['is_holder']  as bool? ?? false,
      );
}

/// One hole of a Rabbit game — outright winner, rabbit holder + lead.
class RabbitHole {
  final int    hole;
  final int    segment;
  final int?   par;
  final int?   winnerId;
  final String? winnerShort;
  final int?   holderId;
  final String? holderShort;
  final int    lead;
  final String? event;
  final List<RabbitHoleEntry> entries;

  const RabbitHole({
    required this.hole,
    required this.segment,
    required this.par,
    required this.winnerId,
    required this.winnerShort,
    required this.holderId,
    required this.holderShort,
    required this.lead,
    required this.event,
    required this.entries,
  });

  bool get isScored => entries.any((e) => e.netScore != null);

  factory RabbitHole.fromJson(Map<String, dynamic> j) => RabbitHole(
        hole:        j['hole']        as int? ?? 0,
        segment:     j['segment']     as int? ?? 1,
        par:         j['par']         as int?,
        winnerId:    j['winner_id']   as int?,
        winnerShort: j['winner_short'] as String?,
        holderId:    j['holder_id']   as int?,
        holderShort: j['holder_short'] as String?,
        lead:        j['lead']        as int? ?? 0,
        event:       j['event']       as String?,
        entries: (j['entries'] as List? ?? [])
            .map((e) => RabbitHoleEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Full summary for a Rabbit game — mirrors services.rabbit.rabbit_summary().
class RabbitSummary {
  final String status;
  final String handicapMode;
  final int    netPercent;
  final bool   accumulate;
  final int    numSegments;
  /// 'per_segment' | 'full_round' — only meaningful for strokes_off + >1 segment.
  final String handicapAllocation;
  /// Extra-rabbit legs enabled (accumulate only).
  final bool   extraRabbits;
  /// A loose rabbit rolls its stake into the next one.
  final bool   carry;
  final List<RabbitSegment>     segments;
  final List<RabbitPlayerTotal> players;
  final List<RabbitHole>        holes;
  // Current live state.
  final int?   currentHolderId;
  final String? currentHolderShort;
  final int    currentLead;
  final int    currentSegment;
  final double betUnit;
  final double entry;     // per-player buy-in
  final double pot;       // n_players × entry
  final double segValue;

  /// The `scorecard` block, raw, for the shared [HoleGridScorecard] — gross
  /// per golfer per hole with the allocator's stroke dots. Kept as maps
  /// because that is the shape the grid takes; modelling it would be a second
  /// description of a payload four other games already hand over as-is.
  final List<Map<String, dynamic>> scorecardHoles;
  final List<Map<String, dynamic>> scorecardPlayers;
  final List<int>                  scorecardHolesInPlay;

  const RabbitSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.accumulate,
    required this.numSegments,
    this.handicapAllocation = 'per_segment',
    this.extraRabbits = false,
    this.carry = false,
    required this.segments,
    required this.players,
    required this.holes,
    required this.currentHolderId,
    required this.currentHolderShort,
    required this.currentLead,
    required this.currentSegment,
    required this.betUnit,
    required this.entry,
    required this.pot,
    required this.segValue,
    this.scorecardHoles = const [],
    this.scorecardPlayers = const [],
    this.scorecardHolesInPlay = const [],
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  RabbitHole? holeFor(int hole) {
    for (final h in holes) {
      if (h.hole == hole) return h;
    }
    return null;
  }

  factory RabbitSummary.fromJson(Map<String, dynamic> j) {
    final hcap    = j['handicap'] as Map<String, dynamic>? ?? {};
    final money   = j['money']    as Map<String, dynamic>? ?? {};
    final current = j['current']  as Map<String, dynamic>? ?? {};
    return RabbitSummary(
      status:       j['status'] as String? ?? 'pending',
      handicapMode: hcap['mode']        as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?    ?? 100,
      handicapAllocation: hcap['allocation'] as String? ?? 'per_segment',
      extraRabbits: j['extra_rabbits'] as bool? ?? false,
      carry:        j['carry']         as bool? ?? false,
      accumulate:   j['accumulate']   as bool? ?? true,
      numSegments:  j['num_segments'] as int?  ?? 1,
      segments: (j['segments'] as List? ?? [])
          .map((s) => RabbitSegment.fromJson(s as Map<String, dynamic>))
          .toList(),
      players: (j['players'] as List? ?? [])
          .map((p) => RabbitPlayerTotal.fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => RabbitHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      currentHolderId:    current['holder_id']    as int?,
      currentHolderShort: current['holder_short'] as String?,
      currentLead:        current['lead']         as int? ?? 0,
      currentSegment:     current['segment']      as int? ?? 1,
      betUnit:  (money['bet_unit']  as num?)?.toDouble() ?? 1.0,
      entry:    (money['entry']     as num?)?.toDouble()
                ?? (money['bet_unit'] as num?)?.toDouble() ?? 1.0,
      pot:      (money['pot']       as num?)?.toDouble() ?? 1.0,
      segValue: (money['seg_value'] as num?)?.toDouble() ?? 1.0,
      scorecardHoles: ((j['scorecard'] as Map<String, dynamic>?
                  ?? const {})['holes'] as List? ?? const [])
          .cast<Map<String, dynamic>>(),
      scorecardPlayers: ((j['scorecard'] as Map<String, dynamic>?
                  ?? const {})['players'] as List? ?? const [])
          .cast<Map<String, dynamic>>(),
      scorecardHolesInPlay: ((j['scorecard'] as Map<String, dynamic>?
                  ?? const {})['holes_in_play'] as List? ?? const [])
          .map((e) => e as int)
          .toList(),
    );
  }
}

// ---------------------------------------------------------------------------
// Multi-Foursome Skins (round-scoped)
// ---------------------------------------------------------------------------

class MultiSkinsPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;

  /// Place in the POOL's roster — what this golfer's colour follows. The
  /// list is sorted by SKINS, so its index moves when somebody wins one.
  final int?   rosterIndex;
  final int    foursomeId;
  final int    groupNumber;
  final int    skinsWon;
  final double payout;
  /// Highest hole number with a gross_score on file for this player.
  /// 0 means no scores yet.
  final int    thru;
  /// The source round this player enters their scores in — the pool's host
  /// round or a linked round (cross-round pool). Null for legacy payloads.
  final int?   roundId;

  const MultiSkinsPlayerTotal({
    required this.playerId,
    required this.name,
    required this.shortName,
    this.rosterIndex,
    required this.foursomeId,
    required this.groupNumber,
    required this.skinsWon,
    required this.payout,
    this.thru = 0,
    this.roundId,
  });

  factory MultiSkinsPlayerTotal.fromJson(Map<String, dynamic> j) =>
      MultiSkinsPlayerTotal(
        playerId:    j['player_id']    as int,
        name:        j['name']         as String? ?? '',
        shortName:   j['short_name']   as String? ?? '',
        rosterIndex: (j['roster_index'] as num?)?.toInt(),
        foursomeId:  j['foursome_id']  as int?    ?? 0,
        groupNumber: j['group_number'] as int?    ?? 0,
        skinsWon:    j['skins_won']    as int?    ?? 0,
        payout:      (j['payout']      as num?)?.toDouble() ?? 0.0,
        thru:        j['thru']         as int?    ?? 0,
        roundId:     j['round_id']     as int?,
      );
}

class MultiSkinsHoleScore {
  final int playerId;
  final int gross;
  final int strokes;

  const MultiSkinsHoleScore({
    required this.playerId,
    required this.gross,
    required this.strokes,
  });

  factory MultiSkinsHoleScore.fromJson(Map<String, dynamic> j) =>
      MultiSkinsHoleScore(
        playerId: j['player_id'] as int,
        gross:    j['gross']     as int? ?? 0,
        strokes:  j['strokes']   as int? ?? 0,
      );

  int get net => gross - strokes;
}

class MultiSkinsHole {
  final int     hole;
  final int?    par;
  final int?    strokeIndex;
  final int?    winnerId;
  final String? winnerShort;
  final bool    isDead;
  /// Per-player gross + handicap-strokes for this hole.  Populated for
  /// every participant that has a score on file (so the leaderboard can
  /// render a full scorecard grid).  Empty until any participant has
  /// scored the hole.
  final List<MultiSkinsHoleScore> scores;

  const MultiSkinsHole({
    required this.hole,
    this.par,
    this.strokeIndex,
    required this.winnerId,
    required this.winnerShort,
    required this.isDead,
    this.scores = const [],
  });

  factory MultiSkinsHole.fromJson(Map<String, dynamic> j) => MultiSkinsHole(
        hole:        j['hole']         as int? ?? 0,
        par:         j['par']          as int?,
        strokeIndex: j['stroke_index'] as int?,
        winnerId:    j['winner_id']    as int?,
        winnerShort: j['winner_short'] as String?,
        isDead:      j['is_dead']      as bool? ?? false,
        scores: (j['scores'] as List? ?? [])
            .map((s) => MultiSkinsHoleScore.fromJson(s as Map<String, dynamic>))
            .toList(),
      );
}

class MultiSkinsSummary {
  final String status;
  final String handicapMode;
  final int    netPercent;
  /// Same three keys round skins uses, same meanings — one vocabulary for
  /// one rule, so a board draws the pool's rules with the code it has.
  final String skinMinimum;
  final bool   birdieSteal;
  final String skinRules;
  /// The CONSEQUENCE sentence and the option catalogue, both
  /// the server's words. See utils/skin_rules_display.dart for
  /// why the client no longer writes either.
  final String skinRulesNote;
  final List<dynamic> skinRuleCopy;
  final List<MultiSkinsPlayerTotal> players;
  final List<MultiSkinsHole>        holes;
  final double betUnit;
  final double pool;
  final int    totalSkins;
  /// Round ids linked into this cross-round pool (empty for a single-round pool).
  final List<int> linkedRounds;
  /// Set when this summary is surfaced on a LINKED round's leaderboard — the
  /// pool's host round. Null when viewed on the host round itself.
  final int? hostRoundId;

  const MultiSkinsSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    this.skinMinimum = 'none',
    this.birdieSteal = false,
    this.skinRules   = '',
    this.skinRulesNote = '',
    this.skinRuleCopy  = const [],
    required this.players,
    required this.holes,
    required this.betUnit,
    required this.pool,
    required this.totalSkins,
    this.linkedRounds = const [],
    this.hostRoundId,
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';

  /// True when the pool draws on more than the host round (a linked pool).
  bool get isCrossRound => linkedRounds.isNotEmpty || hostRoundId != null;

  factory MultiSkinsSummary.fromJson(Map<String, dynamic> j) {
    final hcap  = j['handicap'] as Map<String, dynamic>? ?? {};
    final money = j['money']    as Map<String, dynamic>? ?? {};
    return MultiSkinsSummary(
      status:       j['status']        as String? ?? 'pending',
      handicapMode: hcap['mode']        as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?    ?? 100,
      skinMinimum:  j['skin_minimum'] as String? ?? 'none',
      birdieSteal:  j['birdie_steal'] as bool?   ?? false,
      skinRules:    j['skin_rules']   as String? ?? '',
      skinRulesNote: j['skin_rules_note'] as String? ?? '',
      skinRuleCopy:  (j['skin_rule_copy'] as List?) ?? const [],
      players: (j['players'] as List? ?? [])
          .map((p) => MultiSkinsPlayerTotal.fromJson(p as Map<String, dynamic>))
          .toList(),
      holes: (j['holes'] as List? ?? [])
          .map((h) => MultiSkinsHole.fromJson(h as Map<String, dynamic>))
          .toList(),
      betUnit:    (money['bet_unit']    as num?)?.toDouble() ?? 0.0,
      pool:       (money['pool']        as num?)?.toDouble() ?? 0.0,
      totalSkins: (money['total_skins'] as num?)?.toInt()    ?? 0,
      linkedRounds: (j['linked_rounds'] as List? ?? [])
          .map((e) => e as int).toList(),
      hostRoundId: j['host_round_id'] as int?,
    );
  }
}

/// A cross-round Multi-Group Skins pool resolved from a host round's watch
/// token (docs/multi-skins-cross-round.md). Returned by the paste-link flow.
class SkinsPoolResolve {
  final int    hostRoundId;
  final int    courseId;
  final String courseName;
  final double betUnit;
  final String handicapMode;
  final int    netPercent;
  final List<SkinsPoolRosterMember> roster;
  final List<int> linkedRoundIds;
  /// Canonical participant ids of MY round that overlap the pool roster — only
  /// present when the resolve was called with a round_id. Null otherwise.
  final List<int>? overlapIds;
  final MultiSkinsSummary summary;

  const SkinsPoolResolve({
    required this.hostRoundId,
    required this.courseId,
    required this.courseName,
    required this.betUnit,
    required this.handicapMode,
    required this.netPercent,
    required this.roster,
    required this.linkedRoundIds,
    required this.overlapIds,
    required this.summary,
  });

  factory SkinsPoolResolve.fromJson(Map<String, dynamic> j) {
    final course = j['course'] as Map<String, dynamic>? ?? {};
    final hcap   = j['handicap'] as Map<String, dynamic>? ?? {};
    return SkinsPoolResolve(
      hostRoundId:  j['host_round_id'] as int,
      courseId:     course['id']       as int?    ?? 0,
      courseName:   course['name']     as String? ?? '',
      betUnit:      (j['bet_unit']      as num?)?.toDouble() ?? 0.0,
      handicapMode: hcap['mode']        as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?    ?? 100,
      roster: (j['roster'] as List? ?? [])
          .map((r) => SkinsPoolRosterMember.fromJson(r as Map<String, dynamic>))
          .toList(),
      linkedRoundIds: (j['linked_round_ids'] as List? ?? [])
          .map((e) => e as int).toList(),
      overlapIds: (j['overlap_ids'] as List?)?.map((e) => e as int).toList(),
      summary: MultiSkinsSummary.fromJson(
          j['summary'] as Map<String, dynamic>? ?? {}),
    );
  }

  /// The roster members my round would contribute (overlap), for the confirm UI.
  List<SkinsPoolRosterMember> get overlapMembers {
    final ids = overlapIds;
    if (ids == null) return const [];
    final set = ids.toSet();
    return roster.where((m) => set.contains(m.playerId)).toList();
  }
}

class SkinsPoolRosterMember {
  final int    playerId;
  final String name;
  final String shortName;

  const SkinsPoolRosterMember({
    required this.playerId,
    required this.name,
    required this.shortName,
  });

  factory SkinsPoolRosterMember.fromJson(Map<String, dynamic> j) =>
      SkinsPoolRosterMember(
        playerId:  j['player_id']  as int,
        name:      j['name']       as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
      );
}

/// A pool my account hosts or is linked into (GET /api/skins-pool/mine/).
class MySkinsPool {
  final int    hostRoundId;
  final String watchToken;
  final String course;
  final String status;
  final MultiSkinsSummary summary;

  const MySkinsPool({
    required this.hostRoundId,
    required this.watchToken,
    required this.course,
    required this.status,
    required this.summary,
  });

  factory MySkinsPool.fromJson(Map<String, dynamic> j) => MySkinsPool(
        hostRoundId: j['host_round_id'] as int,
        watchToken:  j['watch_token']   as String? ?? '',
        course:      j['course']        as String? ?? '',
        status:      j['status']        as String? ?? 'pending',
        summary: MultiSkinsSummary.fromJson(
            j['summary'] as Map<String, dynamic>? ?? {}),
      );
}

// ---------------------------------------------------------------------------
// Nassau
// ---------------------------------------------------------------------------

/// One player entry inside a Nassau team (for display).
class NassauPlayerInfo {
  final int    playerId;
  final String name;
  final String shortName;

  /// `16.2 · CH 14` — see `utils/handicap_label.dart`.
  final int?   courseHandicap;
  final String handicapIndex;

  const NassauPlayerInfo({
    required this.playerId,
    required this.name,
    required this.shortName,
    this.courseHandicap,
    this.handicapIndex = '',
  });

  factory NassauPlayerInfo.fromJson(Map<String, dynamic> j) => NassauPlayerInfo(
        playerId:  j['player_id']  as int,
        name:      j['name']       as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        handicapIndex: (j['handicap_index'] as String?) ?? '',
      );
}

/// Result/margin for one of the three standard bets (front9, back9, overall).
class NassauBetResult {
  /// 'team1' | 'team2' | 'halved' | null (not yet resolved)
  final String? result;
  /// Positive = team1 leading; negative = team2 leading.
  final int     margin;
  final int     holesPlayed;
  /// Frozen margin at the moment the nine was decided (e.g. 5 for "5&4").
  /// Non-null only when the nine was decided before all holes were played.
  final int?    decidedMargin;
  /// Holes remaining when the nine was decided (e.g. 4 for "5&4").
  /// > 0 = early finish; 0 or null = ran to the natural end.
  final int?    decidedRemaining;

  const NassauBetResult({
    required this.result,
    required this.margin,
    required this.holesPlayed,
    this.decidedMargin,
    this.decidedRemaining,
  });

  factory NassauBetResult.fromJson(Map<String, dynamic> j) => NassauBetResult(
        result:           j['result']            as String?,
        margin:           j['margin']            as int? ?? 0,
        holesPlayed:      j['holes_played']      as int? ?? 0,
        decidedMargin:    j['decided_margin']    as int?,
        decidedRemaining: j['decided_remaining'] as int?,
      );

  /// True when the bet has been decided.
  bool get isComplete => result != null;

  /// Human-readable status: "T1 1UP", "All Square", "T2 2UP thru 6", etc.
  String statusLabel({required bool useTeamNames, String t1Label = 'T1', String t2Label = 'T2'}) {
    if (isComplete) {
      if (result == 'halved') return 'Halved';
      final winner = result == 'team1' ? t1Label : t2Label;
      return '$winner wins';
    }
    if (holesPlayed == 0) return 'Not started';
    final abs = margin.abs();
    if (margin == 0) return 'All Square thru $holesPlayed';
    final leader = margin > 0 ? t1Label : t2Label;
    return '$leader $abs UP thru $holesPlayed';
  }
}

/// One press bet result.
class NassauPressResult {
  final String  nine;       // 'front' | 'back'
  final String  pressType;  // 'manual' | 'auto'
  final int     startHole;
  final int     endHole;
  final String? result;     // 'team1' | 'team2' | 'halved' | null
  final int?    margin;
  /// Holes remaining in the press when it closed.  0 = ran to natural end.
  /// > 0 = closed early — used for match-play "4&3" notation.
  final int     holesRemaining;

  const NassauPressResult({
    required this.nine,
    required this.pressType,
    required this.startHole,
    required this.endHole,
    this.result,
    this.margin,
    this.holesRemaining = 0,
  });

  factory NassauPressResult.fromJson(Map<String, dynamic> j) => NassauPressResult(
        nine:           j['nine']            as String? ?? 'front',
        pressType:      j['press_type']      as String? ?? 'auto',
        startHole:      j['start_hole']      as int? ?? 1,
        endHole:        j['end_hole']        as int? ?? 9,
        result:         j['result']          as String?,
        margin:         j['margin']          as int?,
        holesRemaining: j['holes_remaining'] as int? ?? 0,
      );
}

/// Per-hole data for the Nassau grid.
class NassauHoleData {
  final int     hole;
  final String? winner;   // 'team1' | 'team2' | 'halved' | null
  final int?    t1Net;
  final int?    t2Net;
  // 2nd-ball scores (tiebreak_2nd + claremont variants only)
  final int?    t12ndNet;
  final int?    t22ndNet;
  // Top margins
  final int?    front9Margin;
  final int?    back9Margin;
  final int?    overallMargin;
  // Claremont bottom
  final int?    bottomDelta;          // net points for T1 this hole: -2..+2
  final int?    bottomFront9Margin;
  final int?    bottomBack9Margin;
  final int?    bottomOverallMargin;

  const NassauHoleData({
    required this.hole,
    this.winner,
    this.t1Net,
    this.t2Net,
    this.t12ndNet,
    this.t22ndNet,
    this.front9Margin,
    this.back9Margin,
    this.overallMargin,
    this.bottomDelta,
    this.bottomFront9Margin,
    this.bottomBack9Margin,
    this.bottomOverallMargin,
  });

  factory NassauHoleData.fromJson(Map<String, dynamic> j) => NassauHoleData(
        hole:                j['hole']                   as int,
        winner:              j['winner']                 as String?,
        t1Net:               j['t1_net']                 as int?,
        t2Net:               j['t2_net']                 as int?,
        t12ndNet:            j['t1_2nd_net']             as int?,
        t22ndNet:            j['t2_2nd_net']             as int?,
        front9Margin:        j['front9_margin']          as int?,
        back9Margin:         j['back9_margin']           as int?,
        overallMargin:       j['overall_margin']         as int?,
        bottomDelta:         j['bottom_delta']           as int?,
        bottomFront9Margin:  j['bottom_front9_margin']   as int?,
        bottomBack9Margin:   j['bottom_back9_margin']    as int?,
        bottomOverallMargin: j['bottom_overall_margin']  as int?,
      );
}

/// Minimal bet result for Claremont bottom (no decided_margin needed there).
class NassauBottomBetResult {
  final String? result;    // 'team1' | 'team2' | 'halved' | null
  final int     margin;    // running points margin (+ve = T1 leading)
  final int     holesPlayed;
  /// A bottom bet is a MATCH at 2 points a hole, so it closes out when the
  /// margin exceeds `2 x holes remaining` — not when the points run out.
  /// Frozen margin at that moment; null when it ran to the natural end.
  final int?    decidedMargin;
  /// Holes remaining when it was decided. > 0 = an early finish.
  final int?    decidedRemaining;

  const NassauBottomBetResult({
    this.decidedMargin,
    this.decidedRemaining,
    required this.result,
    required this.margin,
    required this.holesPlayed,
  });

  factory NassauBottomBetResult.fromJson(Map<String, dynamic> j) =>
      NassauBottomBetResult(
        result:      j['result']       as String?,
        margin:      j['margin']       as int? ?? 0,
        holesPlayed: j['holes_played'] as int? ?? 0,
        decidedMargin:    j['decided_margin']    as int?,
        decidedRemaining: j['decided_remaining'] as int?,
      );

  bool get isComplete => result != null;

  String statusLabel({String t1Label = 'T1', String t2Label = 'T2'}) {
    if (isComplete) {
      if (result == 'halved') return 'Halved';
      return '${result == 'team1' ? t1Label : t2Label} wins';
    }
    if (holesPlayed == 0) return 'Not started';
    final abs = margin.abs();
    if (margin == 0) return 'All Square thru $holesPlayed';
    final leader = margin > 0 ? t1Label : t2Label;
    return '$leader +$abs thru $holesPlayed';
  }
}

/// Full summary for a Nassau game — mirrors nassau_summary() output.
class NassauSummary {
  final String status;           // 'pending' | 'in_progress' | 'complete'
  /// Which Nassau-family match this is: 'nassau' | 'match_18' | 'nassau_nine'.
  /// Lets a foursome hold a team Nassau and a Singles Match at once.
  final String gameType;
  final String variant;          // 'none' | 'tiebreak_2nd' | 'claremont'
  final String handicapMode;
  final int    netPercent;
  final String pressMode;        // 'none' | 'manual' | 'auto' | 'both'
  final double betUnit;
  final double pressUnit;

  // Which of the three bets are live (Front+Back off = an 18-hole match).
  final bool playFront;
  final bool playBack;
  final bool playOverall;
  /// Nassau Nine: one match over the holes played (the match rides `front9`;
  /// back9/overall are unused). Drives the single-"Match" leaderboard rendering.
  final bool singleMatch;

  // Teams
  final List<NassauPlayerInfo> team1;
  final List<NassauPlayerInfo> team2;

  // Top bet results
  final NassauBetResult front9;
  final NassauBetResult back9;
  final NassauBetResult overall;

  // Top presses
  final List<NassauPressResult> presses;

  // Claremont bottom bet results (null when variant != 'claremont')
  final NassauBottomBetResult? bottomFront9;
  final NassauBottomBetResult? bottomBack9;
  final NassauBottomBetResult? bottomOverall;

  // Bottom presses (empty when variant != 'claremont')
  final List<NassauPressResult> bottomPresses;

  // Payouts (+ve = team1 wins that dollar amount)
  final double payoutFront9;
  final double payoutBack9;
  final double payoutOverall;
  final double payoutPresses;
  final double payoutTopTotal;
  final double payoutBottomFront9;
  final double payoutBottomBack9;
  final double payoutBottomOverall;
  final double payoutBottomPresses;
  final double payoutBottomTotal;
  final double payoutTotal;
  final double? lossCap;        // per-side loss cap, or null when uncapped
  final double  payoutTotalCapped;  // payoutTotal clamped to ±lossCap
  /// What changes hands **if the match ended now** — every bet with a live
  /// margin counted to whoever is ahead, already clamped to the cap.
  ///
  /// The settled figures read a stored result, which is only written when a
  /// bet closes, so a match 2 UP on the front and 2 UP overall reported `$0`
  /// for most of a round. A bet that has not started counts nothing.
  final double  payoutLiveTotal;

  // Hole-by-hole data
  final List<NassauHoleData> holes;

  // Press button availability
  final bool    canPress;
  final String? pressAvailableNine;  // 'front' | 'back' | null

  // Four Ball phantom info (null when no cross-foursome phantom)
  final NassauPhantomInfo? phantom;

  // Team colours from cup config (default Red / Blue)
  final String team1Colour;
  final String team2Colour;

  const NassauSummary({
    required this.status,
    this.gameType = 'nassau',
    required this.variant,
    required this.handicapMode,
    required this.netPercent,
    required this.pressMode,
    required this.betUnit,
    required this.pressUnit,
    this.playFront   = true,
    this.playBack    = true,
    this.playOverall = true,
    this.singleMatch = false,
    required this.team1,
    required this.team2,
    required this.front9,
    required this.back9,
    required this.overall,
    required this.presses,
    this.bottomFront9,
    this.bottomBack9,
    this.bottomOverall,
    required this.bottomPresses,
    required this.payoutFront9,
    required this.payoutBack9,
    required this.payoutOverall,
    required this.payoutPresses,
    required this.payoutTopTotal,
    required this.payoutBottomFront9,
    required this.payoutBottomBack9,
    required this.payoutBottomOverall,
    required this.payoutBottomPresses,
    required this.payoutBottomTotal,
    required this.payoutTotal,
    this.lossCap,
    this.payoutTotalCapped = 0.0,
    this.payoutLiveTotal = 0.0,
    required this.holes,
    required this.canPress,
    this.pressAvailableNine,
    this.phantom,
    this.team1Colour = 'Red',
    this.team2Colour = 'Blue',
  });

  bool get isNet        => handicapMode == 'net';
  bool get isGross      => handicapMode == 'gross';
  bool get isStrokesOff => handicapMode == 'strokes_off';
  bool get isClaremont    => variant == 'claremont';
  bool get isTiebreak2nd  => variant == 'tiebreak_2nd';
  /// A straight 18-Hole Match: Overall-only (Front + Back off) AND heads-up
  /// (one player per side). Overall-only distinguishes it from a Singles
  /// Nassau; the 1-v-1 roster distinguishes it from Fourball (the 2-v-2
  /// 18-hole match). A 2-v-2 Overall-only Nassau is NOT an 18-Hole Match.
  bool get isEighteenHoleMatch =>
      !playFront && !playBack && playOverall &&
      team1.length == 1 && team2.length == 1;
  bool get allowsManualPress => pressMode == 'manual' || pressMode == 'both';

  String get t1Label => team1.isNotEmpty ? team1.first.shortName : 'T1';
  String get t2Label => team2.isNotEmpty ? team2.first.shortName : 'T2';

  String betLabel(NassauBetResult bet) =>
      bet.statusLabel(useTeamNames: true, t1Label: t1Label, t2Label: t2Label);

  String bottomBetLabel(NassauBottomBetResult bet) =>
      bet.statusLabel(t1Label: t1Label, t2Label: t2Label);

  factory NassauSummary.fromJson(Map<String, dynamic> j) {
    final teams   = j['teams']   as Map<String, dynamic>? ?? {};
    final payouts = j['payouts'] as Map<String, dynamic>? ?? {};
    final bf9Raw  = j['bottom_front9']  as Map<String, dynamic>?;
    final bb9Raw  = j['bottom_back9']   as Map<String, dynamic>?;
    final bovRaw  = j['bottom_overall'] as Map<String, dynamic>?;
    return NassauSummary(
      status:       j['status']        as String? ?? 'pending',
      gameType:     j['game_type']     as String? ?? 'nassau',
      variant:      j['variant']       as String? ?? 'none',
      handicapMode: j['handicap_mode'] as String? ?? 'net',
      netPercent:   j['net_percent']   as int?    ?? 100,
      pressMode:    j['press_mode']    as String? ?? 'none',
      betUnit:      (j['bet_unit']     as num?)?.toDouble() ?? 1.0,
      pressUnit:    (j['press_unit']   as num?)?.toDouble() ?? 0.0,
      playFront:    j['play_front']    as bool?   ?? true,
      playBack:     j['play_back']     as bool?   ?? true,
      playOverall:  j['play_overall']  as bool?   ?? true,
      singleMatch:  j['single_match']  as bool?   ?? false,
      team1: ((teams['team1'] as List?) ?? [])
          .map((p) => NassauPlayerInfo.fromJson(p as Map<String, dynamic>))
          .toList(),
      team2: ((teams['team2'] as List?) ?? [])
          .map((p) => NassauPlayerInfo.fromJson(p as Map<String, dynamic>))
          .toList(),
      front9:  NassauBetResult.fromJson(j['front9']  as Map<String, dynamic>? ?? {}),
      back9:   NassauBetResult.fromJson(j['back9']   as Map<String, dynamic>? ?? {}),
      overall: NassauBetResult.fromJson(j['overall'] as Map<String, dynamic>? ?? {}),
      presses: ((j['presses'] as List?) ?? [])
          .map((p) => NassauPressResult.fromJson(p as Map<String, dynamic>))
          .toList(),
      bottomFront9:  bf9Raw != null ? NassauBottomBetResult.fromJson(bf9Raw) : null,
      bottomBack9:   bb9Raw != null ? NassauBottomBetResult.fromJson(bb9Raw) : null,
      bottomOverall: bovRaw != null ? NassauBottomBetResult.fromJson(bovRaw) : null,
      bottomPresses: ((j['bottom_presses'] as List?) ?? [])
          .map((p) => NassauPressResult.fromJson(p as Map<String, dynamic>))
          .toList(),
      payoutFront9:        (payouts['front9']          as num?)?.toDouble() ?? 0.0,
      payoutBack9:         (payouts['back9']           as num?)?.toDouble() ?? 0.0,
      payoutOverall:       (payouts['overall']         as num?)?.toDouble() ?? 0.0,
      payoutPresses:       (payouts['presses']         as num?)?.toDouble() ?? 0.0,
      payoutTopTotal:      (payouts['top_total']       as num?)?.toDouble() ?? 0.0,
      payoutBottomFront9:  (payouts['bottom_front9']   as num?)?.toDouble() ?? 0.0,
      payoutBottomBack9:   (payouts['bottom_back9']    as num?)?.toDouble() ?? 0.0,
      payoutBottomOverall: (payouts['bottom_overall']  as num?)?.toDouble() ?? 0.0,
      payoutBottomPresses: (payouts['bottom_presses']  as num?)?.toDouble() ?? 0.0,
      payoutBottomTotal:   (payouts['bottom_total']    as num?)?.toDouble() ?? 0.0,
      payoutTotal:         (payouts['total']           as num?)?.toDouble() ?? 0.0,
      lossCap:             (payouts['loss_cap']        as num?)?.toDouble(),
      payoutTotalCapped:   (payouts['total_capped']    as num?)?.toDouble()
                            ?? (payouts['total']       as num?)?.toDouble() ?? 0.0,
      // An older server sends no live figure; the settled one is what
      // the board drew before, so it degrades to exactly that.
      payoutLiveTotal:     (payouts['live_total'] as num?)?.toDouble()
          ?? (payouts['total_capped'] as num?)?.toDouble() ?? 0.0,
      holes: ((j['holes'] as List?) ?? [])
          .map((h) => NassauHoleData.fromJson(h as Map<String, dynamic>))
          .toList(),
      canPress:           j['can_press']            as bool?   ?? false,
      pressAvailableNine: j['press_available_nine'] as String?,
      phantom: () {
        // Defensive parse so a phantom type-cast error never breaks the summary.
        final raw = j['phantom'];
        if (raw == null) return null;
        try {
          return NassauPhantomInfo.fromJson(raw as Map<String, dynamic>);
        } catch (e, st) {
          debugPrint('NassauPhantomInfo.fromJson FAILED: $e\n$st');
          return null;
        }
      }(),
      team1Colour: j['team1_colour'] as String? ?? 'Red',
      team2Colour: j['team2_colour'] as String? ?? 'Blue',
    );
  }
}

// ---------------------------------------------------------------------------
// Triple Nassau — round-robin of three 1v1 Nassaus
// ---------------------------------------------------------------------------

/// One player's roster entry + netted position across their two matches.
class TripleNassauPlayer {
  final int     playerId;
  final String  name;
  final String  shortName;
  final int?    playingHandicap;
  final double  net;    // sum of this player's two matches

  const TripleNassauPlayer({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.playingHandicap,
    required this.net,
  });

  factory TripleNassauPlayer.fromJson(Map<String, dynamic> j) =>
      TripleNassauPlayer(
        playerId       : j['player_id'] as int,
        name           : j['name'] as String? ?? '',
        shortName      : j['short_name'] as String? ?? '',
        playingHandicap: j['playing_handicap'] as int?,
        net            : (j['net'] as num?)?.toDouble() ?? 0.0,
      );
}

/// One 1v1 match of the round-robin — the two player ids and the full Nassau
/// summary for that pair (reuses [NassauSummary] wholesale).
class TripleNassauMatch {
  final String       gameType;   // triple_1 | triple_2 | triple_3
  final int?         player1Id;
  final int?         player2Id;
  final NassauSummary match;

  const TripleNassauMatch({
    required this.gameType,
    required this.player1Id,
    required this.player2Id,
    required this.match,
  });

  factory TripleNassauMatch.fromJson(Map<String, dynamic> j) =>
      TripleNassauMatch(
        gameType : j['game_type'] as String? ?? '',
        player1Id: j['player1_id'] as int?,
        player2Id: j['player2_id'] as int?,
        match    : NassauSummary.fromJson(j['match'] as Map<String, dynamic>),
      );
}

/// One hole of the merged round-progress scorecard — par, SI, and every
/// player's gross (player_id → gross).
class TripleNassauScHole {
  final int  hole;
  final int? par;
  final int? strokeIndex;
  final Map<int, int> gross;

  const TripleNassauScHole({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.gross,
  });

  factory TripleNassauScHole.fromJson(Map<String, dynamic> j) {
    final g = <int, int>{};
    final raw = j['gross'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final pid = int.tryParse(k.toString());
        if (pid != null && v != null) g[pid] = (v as num).toInt();
      });
    }
    return TripleNassauScHole(
      hole:        j['hole'] as int? ?? 0,
      par:         j['par'] as int?,
      strokeIndex: j['stroke_index'] as int?,
      gross:       g,
    );
  }
}

/// The whole Triple Nassau: shared config, the three matches, and a per-player
/// net rollup.  Mirrors services.triple_nassau.triple_nassau_summary().
class TripleNassauSummary {
  final String  status;
  final String  handicapMode;
  final int     netPercent;
  final String  pressMode;
  final double  betUnit;
  final double  pressUnit;
  final List<TripleNassauPlayer> players;   // display order
  final List<TripleNassauMatch>  matches;
  final List<TripleNassauScHole> scorecard; // merged round progress (all 3)

  const TripleNassauSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.pressMode,
    required this.betUnit,
    required this.pressUnit,
    required this.players,
    required this.matches,
    this.scorecard = const [],
  });

  factory TripleNassauSummary.fromJson(Map<String, dynamic> j) =>
      TripleNassauSummary(
        status      : j['status'] as String? ?? 'pending',
        handicapMode: j['handicap_mode'] as String? ?? 'strokes_off',
        netPercent  : j['net_percent'] as int? ?? 100,
        pressMode   : j['press_mode'] as String? ?? 'none',
        betUnit     : (j['bet_unit'] as num?)?.toDouble() ?? 0.0,
        pressUnit   : (j['press_unit'] as num?)?.toDouble() ?? 0.0,
        players     : (j['players'] as List? ?? [])
            .map((e) => TripleNassauPlayer.fromJson(e as Map<String, dynamic>))
            .toList(),
        matches     : (j['matches'] as List? ?? [])
            .map((e) => TripleNassauMatch.fromJson(e as Map<String, dynamic>))
            .toList(),
        scorecard   : (((j['scorecard'] as Map<String, dynamic>?) ?? const {})
                ['holes'] as List? ?? [])
            .map((e) => TripleNassauScHole.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

// ---------------------------------------------------------------------------
// Annandale Friday — a group of 5 or 6, teams that make three Nassaus
// ---------------------------------------------------------------------------

/// One golfer's money in one match — what his total is made of.
class AnnandaleFridayMatchMoney {
  final int       match;
  final List<int> vsIds;
  final double    net;
  final double    liveNet;

  const AnnandaleFridayMatchMoney({
    required this.match,
    required this.vsIds,
    required this.net,
    required this.liveNet,
  });

  factory AnnandaleFridayMatchMoney.fromJson(Map<String, dynamic> j) =>
      AnnandaleFridayMatchMoney(
        match  : j['match'] as int? ?? 0,
        vsIds  : [for (final x in (j['vs_ids'] as List? ?? [])) x as int],
        net    : (j['net'] as num?)?.toDouble() ?? 0,
        liveNet: (j['live_net'] as num?)?.toDouble()
            ?? (j['net'] as num?)?.toDouble() ?? 0,
      );
}

/// One golfer: which team he is on, how many of the three matches he is in
/// (two, or all three for the pair in a five), and his net across them —
/// the server's figure, never re-summed here.
class AnnandaleFridayPlayer {
  final int     playerId;
  final String  name;
  final String  shortName;
  final int?    playingHandicap;
  final int?    team;      // index into [AnnandaleFridaySummary.teams]
  /// Strokes he takes in every match — the field's allocation, so one
  /// number. Null on an older server.
  final int?    strokesInPlay;
  final int     matches;
  /// Settled: bets decided, loss cap applied. The figure settlement pays.
  final double  net;
  /// What every bet would pay if the round stopped now — the board's "now".
  final double  liveNet;
  /// The total match by match, so the ledger can show what it is made of.
  final List<AnnandaleFridayMatchMoney> byMatch;

  const AnnandaleFridayPlayer({
    required this.playerId,
    required this.name,
    required this.shortName,
    this.playingHandicap,
    this.team,
    this.strokesInPlay,
    this.matches = 0,
    this.net = 0,
    this.liveNet = 0,
    this.byMatch = const [],
  });

  factory AnnandaleFridayPlayer.fromJson(Map<String, dynamic> j) =>
      AnnandaleFridayPlayer(
        playerId       : j['player_id'] as int,
        name           : j['name'] as String? ?? '',
        shortName      : j['short_name'] as String? ?? '',
        playingHandicap: j['playing_handicap'] as int?,
        team           : j['team'] as int?,
        strokesInPlay  : j['strokes_in_play'] as int?,
        matches        : j['matches'] as int? ?? 0,
        net            : (j['net'] as num?)?.toDouble() ?? 0,
        // An older server has no live figure; the settled one is the honest
        // fallback rather than a zero that reads as a result.
        liveNet        : (j['live_net'] as num?)?.toDouble()
            ?? (j['net'] as num?)?.toDouble() ?? 0,
        byMatch        : [
          for (final m in (j['by_match'] as List? ?? []))
            AnnandaleFridayMatchMoney.fromJson(m as Map<String, dynamic>)
        ],
      );

  String get label => shortName.isNotEmpty ? shortName : name;
}

/// One of the three Nassaus: the two sides, which TEAM each side is (so a
/// side is coloured by its team — in a five, all three of the pair's
/// opponents wear one colour), and the full [NassauSummary].
class AnnandaleFridayMatch {
  final int           number;      // 1, 2 or 3
  final String        gameType;    // af_1 | af_2 | af_3
  final List<int>     side1Ids;
  final List<int>     side2Ids;
  final int?          side1Team;
  final int?          side2Team;
  final bool          canPress;    // the engine's window; see NassauHoleCard
  final NassauSummary summary;

  const AnnandaleFridayMatch({
    required this.number,
    required this.gameType,
    required this.side1Ids,
    required this.side2Ids,
    this.side1Team,
    this.side2Team,
    this.canPress = false,
    required this.summary,
  });

  factory AnnandaleFridayMatch.fromJson(Map<String, dynamic> j) =>
      AnnandaleFridayMatch(
        number   : j['match'] as int? ?? 0,
        gameType : j['game_type'] as String? ?? '',
        side1Ids : [for (final x in (j['side1_ids'] as List? ?? [])) x as int],
        side2Ids : [for (final x in (j['side2_ids'] as List? ?? [])) x as int],
        side1Team: j['side1_team'] as int?,
        side2Team: j['side2_team'] as int?,
        canPress : j['can_press'] as bool? ?? false,
        summary  : NassauSummary.fromJson(
            j['summary'] as Map<String, dynamic>),
      );

  bool involves(int playerId) =>
      side1Ids.contains(playerId) || side2Ids.contains(playerId);
}

/// Mirrors `services.annandale_friday.annandale_friday_summary`.
class AnnandaleFridaySummary {
  final String status;
  final int    groupSize;
  final String handicapMode;
  final int    netPercent;
  final bool   secondBallTiebreak;
  final bool   claremont;
  final bool   autoPress;
  final bool   manualPress;
  final double betUnit;
  final double pressUnit;
  final double? lossCap;
  /// Teams in display order; team index = colour slot.
  final List<List<AnnandaleFridayPlayer>> teams;
  final List<AnnandaleFridayPlayer>       players;
  final List<AnnandaleFridayMatch>        matches;

  const AnnandaleFridaySummary({
    required this.status,
    required this.groupSize,
    required this.handicapMode,
    required this.netPercent,
    required this.secondBallTiebreak,
    required this.claremont,
    required this.autoPress,
    required this.manualPress,
    required this.betUnit,
    required this.pressUnit,
    this.lossCap,
    required this.teams,
    required this.players,
    required this.matches,
  });

  factory AnnandaleFridaySummary.fromJson(Map<String, dynamic> j) =>
      AnnandaleFridaySummary(
        status            : j['status'] as String? ?? 'pending',
        groupSize         : j['group_size'] as int? ?? 0,
        handicapMode      : j['handicap_mode'] as String? ?? 'strokes_off',
        netPercent        : j['net_percent'] as int? ?? 100,
        secondBallTiebreak: j['second_ball_tiebreak'] as bool? ?? true,
        claremont         : j['claremont'] as bool? ?? false,
        autoPress         : j['auto_press'] as bool? ?? true,
        manualPress       : j['manual_press'] as bool? ?? false,
        betUnit           : (j['bet_unit'] as num?)?.toDouble() ?? 0,
        pressUnit         : (j['press_unit'] as num?)?.toDouble() ?? 0,
        lossCap           : (j['loss_cap'] as num?)?.toDouble(),
        teams: [
          for (final t in (j['teams'] as List? ?? []))
            [
              for (final p in (t as List))
                AnnandaleFridayPlayer.fromJson(p as Map<String, dynamic>)
            ]
        ],
        players: [
          for (final p in (j['players'] as List? ?? []))
            AnnandaleFridayPlayer.fromJson(p as Map<String, dynamic>)
        ],
        matches: [
          for (final m in (j['matches'] as List? ?? []))
            AnnandaleFridayMatch.fromJson(m as Map<String, dynamic>)
        ],
      );

  /// Team index for a golfer, or null when he is on none.
  int? teamOf(int playerId) {
    for (var i = 0; i < teams.length; i++) {
      if (teams[i].any((p) => p.playerId == playerId)) return i;
    }
    return null;
  }

  /// Golfer ids in team order — the order the card lists them in.
  List<int> get orderedIds => [for (final t in teams) for (final p in t) p.playerId];
}

// ---------------------------------------------------------------------------
// Nassau phantom info (Four Ball cross-foursome phantom)
// ---------------------------------------------------------------------------

/// Per-hole donor info for the cross-foursome phantom.
class NassauPhantomDonorHole {
  final int    playerId;
  final String playerName;
  final String shortName;
  final int?   hcp;         // donor's playing handicap
  final bool   hasScore;
  final int?   gross;       // donor's gross this hole (null until they post)
  final int    strokes;     // donor's handicap strokes this hole (dot count)
  final int    so;          // phantom's strokes-off VALUE this hole (donor − real low)

  const NassauPhantomDonorHole({
    required this.playerId,
    required this.playerName,
    required this.shortName,
    this.hcp,
    required this.hasScore,
    this.gross,
    this.strokes = 0,
    required this.so,
  });

  factory NassauPhantomDonorHole.fromJson(Map<String, dynamic> j) =>
      NassauPhantomDonorHole(
        playerId:   j['player_id']   as int,
        playerName: j['player_name'] as String? ?? '',
        shortName:  j['short_name']  as String? ?? (j['player_name'] as String? ?? ''),
        hcp:        j['hcp']         as int?,
        hasScore:   j['has_score']   as bool?   ?? false,
        gross:      j['gross']       as int?,
        strokes:    j['strokes']     as int?    ?? 0,
        so:         j['so']          as int?    ?? 0,
      );
}

/// Phantom info attached to a NassauSummary when a cross-foursome phantom

/// A settled receipt — the §3 contract from the settle-up handoff.
///
/// **It is rendered, never computed.** The server freezes the payload at
/// Finish round and every surface draws the same object; a client that
/// re-derived a net or a transfer would be a second opinion about money, and
/// the two would eventually disagree in front of four golfers.
class ReceiptTicket {
  final String code;
  final String url;
  final String title;
  final String sub;
  final List<ReceiptChip> nets;
  final List<ReceiptTransfer> pays;
  final String paysLabel;
  final List<ReceiptSection> games;
  /// Nothing in this round was played for money. The document is RESULTS
  /// rather than a receipt, there is nothing to settle, and the chips carry
  /// each golfer's result.
  final bool forFun;
  /// Who has it in Halved, who gets a text, who gets nothing — the server's
  /// own sentence, so the screen cannot word it differently from the rule.
  final String note;
  /// Player ids. `text` is the ONLY list the composer uses.
  final List<int> pushIds;
  final List<int> textIds;
  final List<int> noneIds;

  const ReceiptTicket({
    required this.code,
    required this.url,
    required this.title,
    required this.sub,
    required this.nets,
    required this.pays,
    required this.paysLabel,
    required this.games,
    required this.note,
    this.forFun = false,
    required this.pushIds,
    required this.textIds,
    required this.noneIds,
  });

  static List<int> _ids(dynamic v) =>
      (v as List?)?.map((e) => (e as num).toInt()).toList() ?? const [];

  factory ReceiptTicket.fromJson(Map<String, dynamic> j) {
    final payload = Map<String, dynamic>.from(
        (j['payload'] as Map?) ?? const {});
    final recipients = Map<String, dynamic>.from(
        (payload['recipients'] as Map?) ?? const {});
    return ReceiptTicket(
      code: j['code'] as String? ?? payload['code'] as String? ?? '',
      url: j['url'] as String? ?? '',
      title: payload['title'] as String? ?? '',
      sub: payload['sub'] as String? ?? '',
      nets: ((payload['nets'] as List?) ?? const [])
          .map((e) => ReceiptChip.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      pays: ((payload['pays'] as List?) ?? const [])
          .map((e) =>
              ReceiptTransfer.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      // §3's default, applied here so no surface has to know it.
      paysLabel: (payload['paysLabel'] as String?)?.trim().isNotEmpty == true
          ? payload['paysLabel'] as String
          : 'Simplest way to settle',
      // §3: `webGames` is the long form and falls back to `games`.
      //
      // Round over gets it, which is what §1 means by "the full ticket" and
      // what the SERVER already does: `receipt_ticket.ticket_html` branches
      // on `image` alone, so its `roundover` mode renders `webGames` too.
      // This read was the only place the two surfaces disagreed — the app
      // showed "Settled 5 of 5" while the link it texts out listed every
      // match. Only the 1080x1350 preview is capped, and that cap is
      // enforced server-side where the image is drawn.
      games: ((payload['webGames'] as List?) ??
              (payload['games'] as List?) ?? const [])
          .map((e) =>
              ReceiptSection.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      note: payload['note'] as String? ?? '',
      forFun: payload['forFun'] == true,
      pushIds: _ids(recipients['push']),
      textIds: _ids(recipients['text']),
      noneIds: _ids(recipients['none']),
    );
  }
}

/// One golfer's (or one team's) net, as a chip.
///
/// On a round played for fun there is no money, so the same slot carries the
/// golfer's RESULT instead — "1 UP", "2nd", "4 skins" — and the game says
/// which way it goes in [tone]. §3 types the field `Cents | string`, the same
/// shape [ReceiptTransfer] already uses for a split prize.
class ReceiptChip {
  final int? golferId;
  final String name;
  /// Integer CENTS. The whole money model is cents end to end (§2.1).
  /// Zero on a for-fun chip, where [result] is what to draw.
  final int net;
  /// The result, when this is a for-fun chip; null on a money chip.
  final String? result;
  /// 'up', 'dn' or 'ev' — the GAME's answer, which no amount of reading
  /// [result] could give: "2nd" is neither a win nor a loss.
  final String? tone;
  final String caption;

  const ReceiptChip({
    this.golferId,
    required this.name,
    required this.net,
    required this.caption,
    this.result,
    this.tone,
  });

  /// True when the chip carries a result rather than a figure.
  bool get isResult => result != null;

  factory ReceiptChip.fromJson(Map<String, dynamic> j) {
    final raw = j['net'];
    return ReceiptChip(
      golferId: (j['golferId'] as num?)?.toInt(),
      name: j['name'] as String? ?? '',
      net: raw is num ? raw.toInt() : 0,
      result: raw is String ? raw : null,
      tone: j['tone'] as String?,
      caption: j['caption'] as String? ?? '',
    );
  }
}

/// One handover. [amount] is cents, or a pre-formatted string like "2 x $80"
/// when one prize is split several ways (§3 types it `Cents | string`).
class ReceiptTransfer {
  final String from;
  final String to;
  final int? amountCents;
  final String? amountText;

  const ReceiptTransfer({
    required this.from,
    required this.to,
    this.amountCents,
    this.amountText,
  });

  factory ReceiptTransfer.fromJson(Map<String, dynamic> j) {
    final raw = j['amount'];
    return ReceiptTransfer(
      from: j['from'] as String? ?? '',
      to: j['to'] as String? ?? '',
      amountCents: raw is num ? raw.toInt() : null,
      amountText: raw is String ? raw : null,
    );
  }
}

class ReceiptSection {
  final String label;
  final List<List<String>> rows;

  const ReceiptSection({required this.label, required this.rows});

  factory ReceiptSection.fromJson(Map<String, dynamic> j) => ReceiptSection(
        label: j['label'] as String? ?? '',
        rows: ((j['rows'] as List?) ?? const [])
            .map((r) => (r as List).map((c) => '$c').toList())
            .toList(),
      );
}

/// is active (Four Ball, one team has 3 players across all foursomes).
class NassauPhantomInfo {
  final int                              phantomPlayerId;
  final int                              phantomPlayingHcp;
  final Map<int, NassauPhantomDonorHole> byHole;  // hole 1-18

  const NassauPhantomInfo({
    required this.phantomPlayerId,
    required this.phantomPlayingHcp,
    required this.byHole,
  });

  factory NassauPhantomInfo.fromJson(Map<String, dynamic> j) {
    final rawByHole = j['by_hole'] as Map<String, dynamic>? ?? {};
    final byHole = rawByHole.map((k, v) => MapEntry(
      int.parse(k),
      NassauPhantomDonorHole.fromJson(v as Map<String, dynamic>),
    ));
    return NassauPhantomInfo(
      phantomPlayerId:  j['phantom_player_id']   as int? ?? 0,
      phantomPlayingHcp: j['phantom_playing_hcp'] as int? ?? 0,
      byHole: byHole,
    );
  }

  /// Returns donor info for [hole], or null if not configured.
  NassauPhantomDonorHole? donorForHole(int hole) => byHole[hole];

  /// True if the phantom's donor has scored [hole].
  bool donorHasScoredHole(int hole) => byHole[hole]?.hasScore ?? false;

  /// Name of the donor player for [hole].
  String donorNameForHole(int hole) => byHole[hole]?.playerName ?? 'Donor';

  /// Short name of the donor player for [hole].
  String donorShortForHole(int hole) => byHole[hole]?.shortName ?? 'Donor';

  /// The phantom's strokes-off value for [hole] (recomputed per donor).
  int soForHole(int hole) => byHole[hole]?.so ?? 0;
}

// ---------------------------------------------------------------------------
// Leaderboard (loosely typed — shape varies by game)
// ---------------------------------------------------------------------------

class LeaderboardGame {
  final String label;
  final dynamic data; // varies by game type — passed through to UI as-is

  const LeaderboardGame({required this.label, required this.data});
}

class Leaderboard {
  final int roundId;
  final String roundDate;
  final String course;
  final String status;
  final bool isCupRound;
  final List<String> activeGames;
  final Map<String, LeaderboardGame> games;
  final int? tournamentId;
  final String? tournamentName;
  /// The cup-competition display name (TeamTournament.cup_name) — e.g.
  /// "ETC Cup" or "Bandon Cup".  Distinct from [tournamentName], which
  /// is the underlying Tournament's name.  Null when the round isn't
  /// part of a cup competition.
  final String? cupName;
  final List<String> tournamentActiveGames;
  /// True when the owning tournament is INDIVIDUAL play — the only shape that
  /// settles through services/tournament_settlement. This board is shared by
  /// casual, cup and team-play rounds, so it is what gates the pointer up to
  /// tournament settlement. Server-derived; defaults false on older backends,
  /// which correctly shows nothing rather than linking somewhere broken.
  final bool isIndividualPlayTournament;
  /// The account that owns this round. Lets the app flag a cross-account
  /// (support / shared) read-only view. Null on older backends.
  final int? accountId;
  final String? accountName;
  /// Groups that have NOT finished, as `{group_number, name, holes_scored,
  /// holes_expected}`. Empty when the round is ready to close.
  ///
  /// The TD needs the NAMES: "some groups have not finished" is not
  /// something he can act on, and before this the only feedback a blocked
  /// Complete Round gave was a four-second snackbar.
  final List<Map<String, dynamic>> groupsOutstanding;
  /// Whether THIS caller may close the round anyway. The server decides —
  /// the client must not offer a button that would be ignored, and a scorer
  /// forcing it is the exact hazard the wait exists to prevent.
  final bool canForceComplete;
  /// The settled receipt, when Finish round produced one.
  /// Null when there was nothing to settle — a real answer,
  /// not a missing one.
  final ReceiptTicket? receipt;

  const Leaderboard({
    required this.roundId,
    required this.roundDate,
    required this.course,
    required this.status,
    this.isCupRound = false,
    required this.activeGames,
    required this.games,
    this.tournamentId,
    this.tournamentName,
    this.cupName,
    this.tournamentActiveGames = const [],
    this.isIndividualPlayTournament = false,
    this.accountId,
    this.accountName,
    this.groupsOutstanding = const [],
    this.canForceComplete = false,
    this.receipt,
  });

  factory Leaderboard.fromJson(Map<String, dynamic> j) {
    final gamesRaw = j['games'] as Map<String, dynamic>? ?? {};
    final games = <String, LeaderboardGame>{};
    for (final entry in gamesRaw.entries) {
      final g = entry.value as Map<String, dynamic>;
      games[entry.key] = LeaderboardGame(
        label: g['label'] as String? ?? entry.key,
        data: g,
      );
    }
    return Leaderboard(
      roundId:    j['round_id']  as int,
      roundDate:  j['round_date'] as String,
      course:     prettyCourseName(j['course'] as String),
      status:     j['status']     as String,
      isCupRound: j['is_cup_round'] as bool? ?? false,
      activeGames: List<String>.from(j['active_games'] as List? ?? []),
      games: games,
      tournamentId: j['tournament_id'] as int?,
      tournamentName: j['tournament_name'] as String?,
      cupName: j['cup_name'] as String?,
      tournamentActiveGames: List<String>.from(
          j['tournament_active_games'] as List? ?? []),
      isIndividualPlayTournament:
          j['tournament_individual_play'] as bool? ?? false,
      accountId:   j['account_id']   as int?,
      accountName: j['account_name'] as String?,
      groupsOutstanding: ((j['groups_outstanding'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      canForceComplete: j['can_force_complete'] as bool? ?? false,
      receipt: j['receipt'] == null
          ? null
          : ReceiptTicket.fromJson(
              Map<String, dynamic>.from(j['receipt'] as Map)),
    );
  }
}

// ---------------------------------------------------------------------------
// ---------------------------------------------------------------------------
// Three-Person Match
// ---------------------------------------------------------------------------

/// Per-player summary from the phase-1 (5-3-1) standings.
class TpmPlayerSummary {
  final int    playerId;
  final String name;
  final String shortName;
  final double phase1Points;
  final int    phase1Place;
  final double money;

  const TpmPlayerSummary({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.phase1Points,
    required this.phase1Place,
    required this.money,
  });

  factory TpmPlayerSummary.fromJson(Map<String, dynamic> j) => TpmPlayerSummary(
    playerId:     j['player_id']     as int,
    name:         j['name']          as String? ?? '',
    shortName:    j['short_name']    as String? ?? '',
    phase1Points: (j['phase1_points'] as num?)?.toDouble() ?? 0.0,
    phase1Place:  j['phase1_place']  as int?    ?? 0,
    money:        (j['money']        as num?)?.toDouble() ?? 0.0,
  );
}

/// A single hole entry in the phase-1 (5-3-1) grid.
class TpmP1HoleEntry {
  final int    playerId;
  final String shortName;
  final int    netScore;
  final double points;

  const TpmP1HoleEntry({
    required this.playerId,
    required this.shortName,
    required this.netScore,
    required this.points,
  });

  factory TpmP1HoleEntry.fromJson(Map<String, dynamic> j) => TpmP1HoleEntry(
    playerId:  j['player_id']  as int,
    shortName: j['short_name'] as String? ?? '',
    netScore:  j['net_score']  as int,
    points:    (j['points']    as num?)?.toDouble() ?? 0.0,
  );
}

/// Full summary for a Three-Person Match game.
class ThreePersonMatchSummary {
  /// One of: pending | in_progress | tiebreak | phase2 | complete
  final String              status;
  final String              handicapMode;
  final int                 netPercent;
  final List<TpmPlayerSummary> players;
  /// Number of holes scored so far (0–9).
  final int                 holesScored;
  /// Per-hole breakdown for the 5-3-1 phase (holes 1–9).
  final List<Map<String, dynamic>> holes;
  final Map<String, dynamic> money;
  /// Back-9 match play data; null if tiebreak not yet resolved or phase 1 not done.
  final Map<String, dynamic>? phase2;
  /// Tiebreak data; non-null when status == 'tiebreak'.
  final Map<String, dynamic>? tiebreak;

  const ThreePersonMatchSummary({
    required this.status,
    required this.handicapMode,
    required this.netPercent,
    required this.players,
    required this.holesScored,
    required this.holes,
    required this.money,
    this.phase2,
    this.tiebreak,
  });

  bool get isComplete   => status == 'complete';
  bool get isInProgress => status == 'in_progress' || status == 'tiebreak' || status == 'phase2';
  bool get isTiebreak   => status == 'tiebreak';
  bool get isPhase2     => status == 'phase2' || (status == 'complete' && phase2 != null);

  factory ThreePersonMatchSummary.fromJson(Map<String, dynamic> j) {
    final hcap = j['handicap'] as Map<String, dynamic>? ?? {};
    return ThreePersonMatchSummary(
      status:       j['status']       as String? ?? 'pending',
      handicapMode: hcap['mode']       as String? ?? 'net',
      netPercent:   hcap['net_percent'] as int?   ?? 100,
      players: (j['players'] as List? ?? [])
          .map((p) => TpmPlayerSummary.fromJson(p as Map<String, dynamic>))
          .toList(),
      holesScored: j['holes_scored'] as int? ?? 0,
      holes: (j['holes'] as List? ?? [])
          .map((h) => h as Map<String, dynamic>)
          .toList(),
      money:    j['money']    as Map<String, dynamic>? ?? {},
      phase2:   j['phase2']   as Map<String, dynamic>?,
      tiebreak: j['tiebreak'] as Map<String, dynamic>?,
    );
  }
}

// ---------------------------------------------------------------------------
// Team Tournament (Ryder Cup / named Cup)
// ---------------------------------------------------------------------------

/// A player on a team roster.
class CupPlayer {
  final int    id;
  final String name;
  final String shortName;
  /// 'M'/'W' tee designation. Older payloads omit it → defaults to 'M'.
  final String sex;
  /// Handicap index as a display string (e.g. "11.9"); '' when unknown.
  final String handicapIndex;

  const CupPlayer({
    required this.id,
    required this.name,
    required this.shortName,
    this.sex = 'M',
    this.handicapIndex = '',
  });

  factory CupPlayer.fromJson(Map<String, dynamic> j) => CupPlayer(
        id:        j['player_id'] as int,
        name:      j['name']      as String,
        shortName: j['short_name'] as String? ?? '',
        sex:       j['sex'] as String? ?? 'M',
        handicapIndex: j['handicap_index']?.toString() ?? '',
      );
}

/// A team inside a cup — includes roster and accumulated points.
class CupTeam {
  final int          teamId;
  final int          teamNumber;
  final String       name;
  final String       colour;
  final String       shortCode;
  final double       totalPoints;
  final List<CupPlayer> players;

  const CupTeam({
    required this.teamId,
    required this.teamNumber,
    required this.name,
    required this.colour,
    required this.shortCode,
    required this.totalPoints,
    required this.players,
  });

  factory CupTeam.fromJson(Map<String, dynamic> j) => CupTeam(
        teamId:      j['team_id']      as int? ?? 0,
        teamNumber:  j['team_number']  as int,
        name:        j['name']         as String,
        colour:      j['colour']       as String? ?? '',
        shortCode:   j['short_code']   as String? ?? '',
        totalPoints: (j['total_points'] as num? ?? 0).toDouble(),
        players: (j['players'] as List? ?? [])
            .map((p) => CupPlayer.fromJson(p as Map<String, dynamic>))
            .toList(),
      );
}

/// F9 / B9 / Overall segment result for one match.
class CupSegmentResult {
  final String  segment;   // 'front9', 'back9', 'overall'
  final String? result;    // 'team1', 'team2', 'halved', null
  final double  t1Points;
  final double  t2Points;

  const CupSegmentResult({
    required this.segment,
    this.result,
    required this.t1Points,
    required this.t2Points,
  });

  factory CupSegmentResult.fromJson(Map<String, dynamic> j) => CupSegmentResult(
        segment:  j['segment']  as String,
        result:   j['result']   as String?,
        t1Points: (j['t1_pts'] as num? ?? 0).toDouble(),
        t2Points: (j['t2_pts'] as num? ?? 0).toDouble(),
      );

  String get segmentLabel {
    switch (segment) {
      case 'front9':  return 'F9';
      case 'back9':   return 'B9';
      case 'overall': return '18';
      default:        return segment;
    }
  }
}

/// One logical match (foursome or singles) with its three Nassau segments.
class CupMatch {
  final String  gameType;
  final int?    group;     // foursome group_number, null for singles
  final String  team1;
  final String  team2;
  final String? player1;  // short_name for singles, null for foursome
  final String? player2;
  final List<CupSegmentResult> segments;

  const CupMatch({
    required this.gameType,
    this.group,
    required this.team1,
    required this.team2,
    this.player1,
    this.player2,
    required this.segments,
  });

  factory CupMatch.fromJson(Map<String, dynamic> j) => CupMatch(
        gameType: j['game_type'] as String,
        group:    j['group']    as int?,
        team1:    j['team1']    as String,
        team2:    j['team2']    as String,
        player1:  j['player1'] as String?,
        player2:  j['player2'] as String?,
        segments: (j['segments'] as List? ?? [])
            .map((s) => CupSegmentResult.fromJson(s as Map<String, dynamic>))
            .toList(),
      );

  String get displayLabel {
    if (player1 != null && player2 != null) return '$player1 vs $player2';
    if (group != null) return 'Group $group';
    return '$team1 vs $team2';
  }
}

/// Per-round breakdown — team points + match details.
class CupRound {
  final int    roundId;
  final int    roundNumber;
  final String date;
  final String course;
  final double nassauPointValue;
  final double pointMultiplier;
  final String notes;
  final List<Map<String, dynamic>> teamPoints;  // [{team_name, points}, ...]
  final List<CupMatch> matches;

  const CupRound({
    required this.roundId,
    required this.roundNumber,
    required this.date,
    required this.course,
    required this.nassauPointValue,
    required this.pointMultiplier,
    required this.notes,
    required this.teamPoints,
    required this.matches,
  });

  factory CupRound.fromJson(Map<String, dynamic> j) => CupRound(
        roundId:          j['round_id']           as int,
        roundNumber:      j['round_number']        as int,
        date:             j['date']                as String,
        course:           prettyCourseName(j['course'] as String),
        nassauPointValue: (j['nassau_point_value'] as num? ?? 1).toDouble(),
        pointMultiplier:  (j['point_multiplier']   as num? ?? 1).toDouble(),
        notes:            j['notes']               as String? ?? '',
        teamPoints: (j['team_points'] as List? ?? [])
            .map((t) => Map<String, dynamic>.from(t as Map))
            .toList(),
        matches: (j['matches'] as List? ?? [])
            .map((m) => CupMatch.fromJson(m as Map<String, dynamic>))
            .toList(),
      );
}

/// Full team-tournament summary (GET /api/tournaments/<id>/team-tournament/).
class TeamTournamentSummary {
  final String          tournamentName;
  final String          cupName;
  final bool            draftComplete;
  final List<CupTeam>   teams;
  final List<CupRound>  rounds;
  /// Target roster size per side (players per team).  The single input from
  /// which group count derives: roster = sides × playersPerTeam,
  /// groups = ceil(roster / 4).
  final int             playersPerTeam;

  const TeamTournamentSummary({
    required this.tournamentName,
    required this.cupName,
    required this.draftComplete,
    required this.teams,
    required this.rounds,
    this.playersPerTeam = 0,
  });

  factory TeamTournamentSummary.fromJson(Map<String, dynamic> j) =>
      TeamTournamentSummary(
        tournamentName: j['tournament_name'] as String,
        cupName:        j['cup_name']        as String? ?? 'Cup',
        draftComplete:  j['draft_complete']  as bool?   ?? false,
        playersPerTeam: (j['players_per_team'] as num?)?.toInt() ?? 0,
        teams: (j['teams'] as List? ?? [])
            .map((t) => CupTeam.fromJson(t as Map<String, dynamic>))
            .toList(),
        rounds: (j['rounds'] as List? ?? [])
            .map((r) => CupRound.fromJson(r as Map<String, dynamic>))
            .toList(),
      );
}

// ---------------------------------------------------------------------------
// Quota Nassau
// ---------------------------------------------------------------------------

class QuotaNassauPlayerInfo {
  final int    playerId;
  final String name;
  final String shortName;
  final int    quota;

  const QuotaNassauPlayerInfo({
    required this.playerId,
    required this.name,
    required this.shortName,
    required this.quota,
  });

  factory QuotaNassauPlayerInfo.fromJson(Map<String, dynamic> j) =>
      QuotaNassauPlayerInfo(
        playerId  : j['player_id']  as int,
        name      : j['name']       as String? ?? '',
        shortName : j['short_name'] as String? ?? '',
        quota     : j['quota']      as int? ?? 0,
      );
}

class QuotaNassauSegment {
  final String? result;   // 'player1' | 'player2' | 'halved' | null
  final double  margin;   // +ve = player1 ahead in quota pts

  const QuotaNassauSegment({required this.result, required this.margin});

  factory QuotaNassauSegment.fromJson(Map<String, dynamic> j) =>
      QuotaNassauSegment(
        result: j['result'] as String?,
        margin: (j['margin'] as num?)?.toDouble() ?? 0.0,
      );
}

class QuotaNassauHoleResult {
  final int    hole;
  final int    p1Stableford;
  final int    p2Stableford;
  final double? p1VsQuota;
  final double? p2VsQuota;
  final double? front9Margin;
  final double? back9Margin;
  final double? overallMargin;

  const QuotaNassauHoleResult({
    required this.hole,
    required this.p1Stableford,
    required this.p2Stableford,
    this.p1VsQuota,
    this.p2VsQuota,
    this.front9Margin,
    this.back9Margin,
    this.overallMargin,
  });

  factory QuotaNassauHoleResult.fromJson(Map<String, dynamic> j) =>
      QuotaNassauHoleResult(
        hole           : j['hole']           as int,
        p1Stableford   : j['p1_stableford']  as int? ?? 0,
        p2Stableford   : j['p2_stableford']  as int? ?? 0,
        p1VsQuota      : (j['p1_vs_quota']   as num?)?.toDouble(),
        p2VsQuota      : (j['p2_vs_quota']   as num?)?.toDouble(),
        front9Margin   : (j['front9_margin'] as num?)?.toDouble(),
        back9Margin    : (j['back9_margin']  as num?)?.toDouble(),
        overallMargin  : (j['overall_margin'] as num?)?.toDouble(),
      );
}

class QuotaNassauMatchSummary {
  final QuotaNassauPlayerInfo player1;
  final QuotaNassauPlayerInfo player2;
  final QuotaNassauSegment    front9;
  final QuotaNassauSegment    back9;
  final QuotaNassauSegment    overall;
  final List<QuotaNassauHoleResult> holes;

  const QuotaNassauMatchSummary({
    required this.player1,
    required this.player2,
    required this.front9,
    required this.back9,
    required this.overall,
    required this.holes,
  });

  factory QuotaNassauMatchSummary.fromJson(Map<String, dynamic> j) =>
      QuotaNassauMatchSummary(
        player1 : QuotaNassauPlayerInfo.fromJson(j['player1'] as Map<String, dynamic>),
        player2 : QuotaNassauPlayerInfo.fromJson(j['player2'] as Map<String, dynamic>),
        front9  : QuotaNassauSegment.fromJson(j['front9']  as Map<String, dynamic>),
        back9   : QuotaNassauSegment.fromJson(j['back9']   as Map<String, dynamic>),
        overall : QuotaNassauSegment.fromJson(j['overall'] as Map<String, dynamic>),
        holes   : (j['holes'] as List? ?? [])
            .map((h) => QuotaNassauHoleResult.fromJson(h as Map<String, dynamic>))
            .toList(),
      );

  int get holesPlayed => holes.length;
  String get status {
    if (holesPlayed == 0) return 'pending';
    if (holesPlayed >= 18) return 'complete';
    return 'in_progress';
  }
}

class QuotaNassauSummary {
  final String status;
  final List<QuotaNassauMatchSummary> matches;
  final NassauPhantomInfo? phantom;
  final String team1Colour;
  final String team2Colour;

  const QuotaNassauSummary({
    required this.status,
    required this.matches,
    this.phantom,
    this.team1Colour = 'Red',
    this.team2Colour = 'Blue',
  });

  factory QuotaNassauSummary.fromJson(Map<String, dynamic> j) {
    final rawPhantom = j['phantom_info'] as Map<String, dynamic>?;
    return QuotaNassauSummary(
      status      : j['status'] as String? ?? 'pending',
      matches     : (j['matches'] as List? ?? [])
          .map((m) => QuotaNassauMatchSummary.fromJson(m as Map<String, dynamic>))
          .toList(),
      phantom     : rawPhantom != null ? NassauPhantomInfo.fromJson(rawPhantom) : null,
      team1Colour : j['team1_colour'] as String? ?? 'Red',
      team2Colour : j['team2_colour'] as String? ?? 'Blue',
    );
  }
}

// ---------------------------------------------------------------------------
// Phantom player init
// ---------------------------------------------------------------------------

/// Response from POST /api/foursomes/<id>/phantom/init/
///
/// Contains the per-hole source player mapping so the UI can show which
/// real player the phantom is copying on each hole.
class PhantomInitResult {
  final int         phantomPlayerId;
  final int         playingHandicap;
  final String      algorithm;
  /// {hole_number → source_player_id} for holes 1–18.
  final Map<int, int> sourceByHole;

  const PhantomInitResult({
    required this.phantomPlayerId,
    required this.playingHandicap,
    required this.algorithm,
    required this.sourceByHole,
  });

  factory PhantomInitResult.fromJson(Map<String, dynamic> j) {
    final raw = j['source_by_hole'] as Map<String, dynamic>? ?? {};
    final sourceByHole = raw.map(
      (k, v) => MapEntry(int.parse(k), v as int),
    );
    return PhantomInitResult(
      phantomPlayerId: j['phantom_player_id'] as int,
      playingHandicap: j['playing_handicap']  as int,
      algorithm:       j['algorithm']         as String? ?? 'rotating_player_scores',
      sourceByHole:    sourceByHole,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// TEAM PLAY  (docs/design-review/handoff-team-play/SPEC.md)
// ═══════════════════════════════════════════════════════════════════════════
//
// The third tournament shape: many four-golfer teams, ONE round, one leaderboard.
// Cup is two big sides and the unit is a match; Individual is a field of
// singles and the unit is a card; this is small teams against each other, one
// score per team per hole.

/// `{"3": 4}` → `{3: 4}`, skipping nulls — the shape every per-hole map on a
/// Foursome Play payload arrives in.
Map<int, int> _intMap(dynamic raw) => {
      for (final e in Map<String, dynamic>.from((raw ?? const {}) as Map).entries)
        if (e.value != null) int.parse(e.key): e.value as int,
    };

/// One golfer's ball across the round, for a shamble's expanded board row.
class TeamPlayGolferCard {
  final int    playerId;
  final String name;
  /// Five characters, for the scorecard's label column — a full name wraps to
  /// two lines and turns the grid into a wall.
  final String shortName;
  final bool   isPhantom;
  final int    handicap;
  final Map<int, int> scores;
  final Map<int, int> strokes;
  /// The holes where this ball COUNTED toward the team's total.
  final Set<int> counted;

  const TeamPlayGolferCard({
    required this.playerId, required this.name, required this.shortName,
    required this.isPhantom, required this.handicap, required this.scores,
    required this.strokes, required this.counted,
  });

  factory TeamPlayGolferCard.fromJson(Map<String, dynamic> j) =>
      TeamPlayGolferCard(
        playerId  : (j['player_id'] ?? 0) as int,
        name      : (j['name'] ?? '') as String,
        shortName : (j['short_name'] ?? j['name'] ?? '') as String,
        isPhantom : j['is_phantom'] == true,
        handicap  : (j['handicap'] ?? 0) as int,
        scores    : _intMap(j['scores']),
        strokes   : _intMap(j['strokes']),
        counted   : {
          for (final e in Map<String, dynamic>.from(
                  (j['counted'] ?? const {}) as Map).entries)
            if (e.value == true) int.parse(e.key),
        },
      );
}

/// One member's line on the worked allowance card — `Maiolini 4 → 1.00`.
///
/// The percentage is POSITIONAL (25% attaches to the lowest handicap, not to
/// the captain), which is why every screen sorts members low to high and shows
/// the badge next to the name.
class TeamPlayMember {
  final int?    playerId;
  final String  name;
  final int     courseHandicap;
  final int     pct;
  /// Full precision, as a string — `1.00`, never `1`. The team figure is the
  /// rounded one; these stay fractional so the sum explains it.
  final String  strokes;
  final bool    isPhantom;
  /// Shamble only: this golfer's own whole-stroke playing handicap.
  /// This golfer's OWN whole-stroke figure, in the formats where the
  /// allowance stays per golfer — shamble and best ball. Null in a one-ball
  /// format, where the figure is the team's and nobody has one of their own.
  final int?    ownBallHandicap;
  /// The name this carried while a shamble was the only own-ball format.
  final int?    shambleHandicap;

  const TeamPlayMember({
    required this.playerId,
    required this.name,
    required this.courseHandicap,
    required this.pct,
    required this.strokes,
    required this.isPhantom,
    this.ownBallHandicap,
    this.shambleHandicap,
  });

  factory TeamPlayMember.fromJson(Map<String, dynamic> j) => TeamPlayMember(
        playerId       : j['player_id'] as int?,
        name           : (j['name'] ?? '') as String,
        courseHandicap : (j['course_handicap'] ?? 0) as int,
        pct            : (j['pct'] ?? 0) as int,
        strokes        : (j['strokes'] ?? '0').toString(),
        isPhantom      : j['is_phantom'] == true,
        ownBallHandicap: (j['own_ball_handicap'] ?? j['shamble_handicap'])
            as int?,
        shambleHandicap: j['shamble_handicap'] as int?,
      );
}

/// What the allowance screen STATES rather than asks. The allowance is a
/// table, not a preference — presenting it as an open question invites a guess.
class TeamPlayAllowance {
  final String    kind;      // scramble_table | shamble_pct | override
  final int?      pct;
  final String    label;
  final List<int> table;

  const TeamPlayAllowance({
    required this.kind, this.pct, required this.label, this.table = const [],
  });

  factory TeamPlayAllowance.fromJson(Map<String, dynamic> j) => TeamPlayAllowance(
        kind : (j['kind'] ?? '') as String,
        pct  : j['pct'] as int?,
        label: (j['label'] ?? '') as String,
        table: ((j['table'] as List?) ?? const []).map((e) => e as int).toList(),
      );
}

/// One golfer's drive pips inside one window.
class TeamPlayDriveGolfer {
  final int       playerId;
  /// The card names the golfer — *Maiolini owes 1* — never a player id.
  final String    name;
  final int       used;
  final List<int> holes;
  final int       owes;

  const TeamPlayDriveGolfer({
    required this.playerId, required this.name, required this.used,
    required this.holes, required this.owes,
  });

  factory TeamPlayDriveGolfer.fromJson(Map<String, dynamic> j) =>
      TeamPlayDriveGolfer(
        playerId: (j['player_id'] ?? 0) as int,
        name    : (j['name'] ?? '') as String,
        used    : (j['used'] ?? 0) as int,
        holes   : ((j['holes'] as List?) ?? const []).map((e) => e as int).toList(),
        owes    : (j['owes'] ?? 0) as int,
      );

  /// `✓ h2` once they have driven, `owes 1` until they have.
  String get pipLabel => holes.isEmpty
      ? 'owes $owes'
      : holes.map((h) => 'h$h').join(' · ');
}

/// One quota window. **Per nine is two of these, and the front does not carry
/// to the back** — a golfer short on the front is already short, and a tracker
/// that only totals eighteen says they are fine until the 18th green.
class TeamPlayDriveWindow {
  final int  start;
  final int  end;
  final bool started;
  final int  required;
  final int  perGolfer;
  final int  owed;
  final int  holesLeft;
  /// Holes left that are not already spoken for — what a captain uses to
  /// decide whether the long hitter can have the par 5.
  final int  freeLeft;
  /// Owed equals the holes remaining: it still works, but only if every one of
  /// them goes to a golfer who owes.
  final bool tight;
  /// Owed exceeds them: the window cannot be satisfied. It never blocks the
  /// tap — the team may knowingly take the shortfall.
  final bool impossible;
  final List<TeamPlayDriveGolfer> golfers;

  const TeamPlayDriveWindow({
    required this.start, required this.end, required this.started,
    required this.required, required this.perGolfer, required this.owed,
    required this.holesLeft, required this.freeLeft,
    required this.tight, required this.impossible, required this.golfers,
  });

  factory TeamPlayDriveWindow.fromJson(Map<String, dynamic> j) {
    final w = (j['window'] as List?) ?? const [1, 18];
    return TeamPlayDriveWindow(
      start     : w.first as int,
      end       : w.last as int,
      started   : j['started'] == true,
      required  : (j['required'] ?? 0) as int,
      perGolfer : (j['per_golfer'] ?? 0) as int,
      owed      : (j['owed'] ?? 0) as int,
      holesLeft : (j['holes_left'] ?? 0) as int,
      freeLeft  : (j['free_left'] ?? 0) as int,
      tight     : j['tight'] == true,
      impossible: j['impossible'] == true,
      golfers   : ((j['golfers'] as List?) ?? const [])
          .map((e) => TeamPlayDriveGolfer.fromJson(
              Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }

  String get label => end <= 9 ? 'Front nine'
      : (start >= 10 ? 'Back nine' : 'The round');

  /// "0 free drives left on the front nine" / "3 free drives left in the
  /// round" — named for the window it belongs to, because a per-nine
  /// requirement has two and they do not carry.
  String get freeLabel {
    final where = end <= 9
        ? 'on the front nine'
        : (start >= 10 ? 'on the back nine' : 'in the round');
    return '$freeLeft free drive${freeLeft == 1 ? '' : 's'} left $where';
  }
}

/// One hole of the rota — the schedule, not a quota. What it needs on the tee
/// is one line: *Gunst and Yau are up* for a foursome's driving pairs,
/// *Maiolini tees* for a pair's alternate-shot tee order.
class TeamPlayRotaHole {
  final int       hole;
  final List<int> pair;
  final List<String> pairNames;
  /// The line as the server writes it, in surnames — the form it is read in on
  /// the tee. Falls back to [upLabel] for a payload that predates it.
  final String    line;
  /// Three-golfer team only: the golfer not driving, who plays the phantom's ball —
  /// its 1st and 4th shots.
  final int?      phantomCover;
  final String    phantomCoverName;

  const TeamPlayRotaHole({
    required this.hole, required this.pair, required this.pairNames,
    this.line = '', this.phantomCover, this.phantomCoverName = '',
  });

  factory TeamPlayRotaHole.fromJson(Map<String, dynamic> j) => TeamPlayRotaHole(
        hole        : (j['hole'] ?? 0) as int,
        pair        : ((j['pair'] as List?) ?? const []).map((e) => e as int).toList(),
        pairNames   : ((j['pair_names'] as List?) ?? const [])
            .map((e) => '$e').toList(),
        line        : (j['line'] ?? '') as String,
        phantomCover: j['phantom_cover'] as int?,
        phantomCoverName: (j['phantom_cover_name'] ?? '') as String,
      );

  /// *Gunst and Yau are up* / *Maiolini tees* — the one line a schedule needs
  /// on the tee.
  String get upLabel {
    if (line.isNotEmpty) return line;
    final names = pairNames.where((n) => n.isNotEmpty).toList();
    if (names.isEmpty) return '';
    if (names.length == 1) return '${names.first} tees';
    return '${names.first} and ${names.last} are up';
  }
}

/// The drive requirement as one team sees it.
class TeamPlayDrive {
  final String rule;                    // none | per_nine | per_eighteen | alternating
  final int    required;
  final int    perGolfer;
  final int    holes;
  /// Twelve required of eighteen means six free — the figure that tells a
  /// captain whether they can let their long hitter drive the par 5.
  final int    free;
  final int    shortfall;
  /// Two strokes per missing drive, and ONLY when the TD opted in. Falling
  /// short costs nothing by default.
  final int    penaltyStrokes;
  final bool   pairsSet;
  final List<TeamPlayDriveWindow> windows;
  final List<TeamPlayRotaHole>    rota;

  const TeamPlayDrive({
    required this.rule, required this.required, required this.perGolfer,
    required this.holes, required this.free, required this.shortfall,
    required this.penaltyStrokes, required this.pairsSet,
    required this.windows, required this.rota,
  });

  factory TeamPlayDrive.fromJson(Map<String, dynamic> j) => TeamPlayDrive(
        rule          : (j['rule'] ?? 'none') as String,
        required      : (j['required'] ?? 0) as int,
        perGolfer     : (j['per_golfer'] ?? 0) as int,
        holes         : (j['holes'] ?? 18) as int,
        free          : (j['free'] ?? 0) as int,
        shortfall     : (j['shortfall'] ?? 0) as int,
        penaltyStrokes: (j['penalty_strokes'] ?? 0) as int,
        pairsSet      : j['pairs_set'] == true,
        windows       : ((j['windows'] as List?) ?? const [])
            .map((e) => TeamPlayDriveWindow.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        rota          : ((j['rota'] as List?) ?? const [])
            .map((e) => TeamPlayRotaHole.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  bool get isOff         => rule == 'none';
  bool get isQuota       => rule == 'per_nine' || rule == 'per_eighteen';
  bool get isAlternating => rule == 'alternating';

  /// The card's amber state, on every hole rather than on 18. The moment a
  /// quota becomes unsatisfiable is invisible to four golfers who have had a few.
  bool get warns => windows.any((w) => w.tight || w.impossible);

  TeamPlayRotaHole? rotaFor(int hole) {
    for (final r in rota) {
      if (r.hole == hole) return r;
    }
    return null;
  }
}

/// One team — which is one foursome, because in Team Play the team IS the
/// group.
class TeamPlayTeam {
  final int    foursomeId;
  /// Which team inside the playing group. A foursome event is always 1; a
  /// pairs group of four carries a team at 1 and another at 2, so the foursome
  /// id alone does not identify a row.
  final int    slot;
  final int    groupNumber;
  /// The PLAYING group's name — what the tee sheet and the hub call it. Two
  /// pairs share one.
  final String groupName;
  final String name;
  /// `B & P` — the pair's surname initials, for columns too narrow for a name.
  final String shortName;
  /// Assigned whether or not the TD renames the team: six unfamiliar
  /// one-syllable names, and the colour block is how a golfer finds their row
  /// without reading.
  final String colour;
  final int    realPlayerCount;
  /// Four or two. The size changes the format list and the allowance table,
  /// and nothing else in the flow.
  final int    teamSize;
  final bool   hasPhantom;
  final int    seatsOpen;
  final List<TeamPlayMember> members;
  /// Null until the team is full at ITS size — two for a pair. A team still
  /// being built has no figure, because moving one golfer changes it.
  final int?    teamHandicap;
  final String  teamHandicapRaw;
  final TeamPlayAllowance allowance;
  final TeamPlayDrive     drive;
  final int     thru;

  /// Board rows carry enough to draw the shared scorecard.
  final Map<int, int> pars;
  final Map<int, int> strokeIndexes;
  final Map<int, int> scoresByHole;
  final Map<int, int> strokesByHole;
  /// Shamble only: every ball, hole by hole, with the counting ones flagged.
  final List<TeamPlayGolferCard> golfersByHole;
  /// `{hole: team score against par}` and `{hole: net against par}` — the
  /// board shows the score the team made AND what it was worth, on separate
  /// lines, because one does not imply the other once strokes are involved.
  final Map<int, int> toParByHole;
  final Map<int, int> netToParByHole;

  // Present on the leaderboard; null on the setup board.
  final int?    gross;
  final int?    net;
  /// What the board prints: scores against par, the way every other
  /// leaderboard in the app reads. Measured over the holes PLAYED, so a team
  /// still out is not flattered by the holes it has not reached.
  final int?    grossToPar;
  final int?    netToPar;
  final int?    rank;
  final bool    tied;
  final bool    complete;

  const TeamPlayTeam({
    required this.foursomeId, required this.groupNumber, required this.name,
    this.slot = 1, this.groupName = '', this.shortName = 'Team',
    required this.colour, required this.realPlayerCount,
    this.teamSize = 4,
    required this.hasPhantom, required this.seatsOpen, required this.members,
    required this.teamHandicap, required this.teamHandicapRaw,
    required this.allowance, required this.drive, required this.thru,
    this.pars = const {}, this.strokeIndexes = const {},
    this.scoresByHole = const {}, this.strokesByHole = const {},
    this.golfersByHole = const [], this.toParByHole = const {},
    this.netToParByHole = const {},
    this.gross, this.net, this.grossToPar, this.netToPar,
    this.rank, this.tied = false, this.complete = false,
  });

  factory TeamPlayTeam.fromJson(Map<String, dynamic> j) => TeamPlayTeam(
        foursomeId     : (j['foursome_id'] ?? 0) as int,
        slot           : (j['slot'] ?? 1) as int,
        groupNumber    : (j['group_number'] ?? 0) as int,
        groupName      : (j['group_name'] ?? '') as String,
        shortName      : (j['short_name'] ?? 'Team') as String,
        name           : (j['name'] ?? '') as String,
        colour         : (j['colour'] ?? '') as String,
        realPlayerCount: (j['real_player_count'] ?? 0) as int,
        teamSize       : (j['team_size'] ?? 4) as int,
        hasPhantom     : j['has_phantom'] == true,
        seatsOpen      : (j['seats_open'] ?? 0) as int,
        members        : ((j['members'] as List?) ?? const [])
            .map((e) => TeamPlayMember.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        teamHandicap   : j['team_handicap'] as int?,
        teamHandicapRaw: (j['team_handicap_raw'] ?? '0').toString(),
        allowance      : TeamPlayAllowance.fromJson(
            Map<String, dynamic>.from((j['allowance'] ?? {}) as Map)),
        drive          : TeamPlayDrive.fromJson(
            Map<String, dynamic>.from((j['drive'] ?? {}) as Map)),
        thru           : (j['thru'] ?? 0) as int,
        pars          : _intMap(j['pars']),
        strokeIndexes : _intMap(j['stroke_indexes']),
        scoresByHole  : _intMap(j['scores_by_hole']),
        strokesByHole : _intMap(j['strokes_by_hole']),
        toParByHole   : _intMap(j['to_par_by_hole']),
        netToParByHole: _intMap(j['net_to_par_by_hole']),
        golfersByHole : ((j['golfers_by_hole'] as List?) ?? const [])
            .map((e) => TeamPlayGolferCard.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        gross          : j['gross'] as int?,
        net            : j['net'] as int?,
        grossToPar     : j['gross_to_par'] as int?,
        netToPar       : j['net_to_par'] as int?,
        rank           : j['rank'] as int?,
        tied           : j['tied'] == true,
        complete       : j['complete'] == true,
      );

  /// `T2` for a tie, `2` otherwise — ties are marked and drawn adjacent, never
  /// silently ordered.
  String get rankLabel =>
      rank == null ? '—' : (tied ? 'T$rank' : '$rank');

  /// `Bellini · Kwan · Ortega · phantom 4th`. Three names against four would
  /// look like a mistake; naming the phantom explains the figure in the space
  /// already there.
  String get memberLine => members
      .map((m) => m.isPhantom ? 'phantom 4th' : m.name)
      .join(' · ');

  /// A pair is short until it has two golfers, a foursome until it has four
  /// (phantom included).
  bool get isFull => seatsOpen == 0;

  /// What identifies this ROW. Two pairs share a playing group, so the
  /// foursome id alone collides — keying anything on it expands, selects or
  /// scrolls to both of them at once.
  String get rowKey => '$foursomeId:$slot';

  /// What the team gets, in the form the format actually uses.
  ///
  /// **The five pairs formats do not agree on this, and the difference is the
  /// whole point.** Scramble, alternate shot, Scotch and Chapman end in one
  /// ball off ONE team figure — `gets 38`. Best ball keeps the allowance per
  /// golfer and the better net counts, so its team total is a BALANCE number
  /// the strip uses to stack one pair against another and nothing anybody
  /// gets — printing it would invite subtracting 20 from a ball played
  /// off 3. That one reads `gets 3 / 16`.
  ///
  /// Empty while the team is still being built, because moving one golfer
  /// changes it.
  String get getsLabel {
    final own = [
      for (final m in members)
        if (!m.isPhantom && m.ownBallHandicap != null) m.ownBallHandicap!,
    ];
    if (own.isNotEmpty) return 'gets ${own.join(' / ')}';
    final figure = teamHandicap ?? 0;
    return figure > 0 ? 'gets $figure' : '';
  }
}

/// The whole Team Play read model — one call, because the build-teams screen
/// shows all six teams' figures against each other.
class TeamPlaySummary {
  final bool   configured;
  final String format;               // scramble | shamble | best_ball | …
  /// Four or two. Pairs are Foursome Play with the size set to two — the same
  /// wizard, board, pool and settlement; only the format list and the
  /// allowance table change.
  final int    teamSize;
  /// Server-owned: the formats this SIZE may play, and the drive rules this
  /// FORMAT may use. Held server-side so the wizard cannot offer a combination
  /// the scoring has no card for.
  final List<String> formats;
  final List<String> driveRules;
  /// What the tee-shot control on the card actually does — `record`,
  /// `instruction`, `rota` or `none`. The same control does three different
  /// jobs across the six formats.
  final String driveControl;
  /// True when a hole is incomplete until the drive is picked — every quota,
  /// and Scotch even with no quota, because there the tap IS the instruction.
  final bool   requiresDrivePick;
  /// What stands between the TD and a playable field. Empty for a foursome
  /// event; a pairs field that will not pair names the golfer who is standing
  /// there without a partner.
  final List<TeamPlayBlock> blocking;
  final bool   locked;
  final String handicapMode;
  final Map<int, int> ballCounts;
  final TeamPlayBallCount? ballCount;
  final String driveRule;
  final String drivePenalty;
  final double entryFee;
  final int    placesPaid;
  final List<int> splitPcts;
  final int    golfers;
  final int    teamCount;
  final double pool;
  final List<TeamPlayTeam> teams;

  const TeamPlaySummary({
    required this.configured, required this.format, required this.locked,
    this.teamSize = 4, this.formats = const [], this.driveRules = const [],
    this.driveControl = 'record', this.requiresDrivePick = false,
    this.blocking = const [],
    required this.handicapMode, required this.ballCounts, this.ballCount,
    required this.driveRule, required this.drivePenalty,
    required this.entryFee, required this.placesPaid, required this.splitPcts,
    required this.golfers, required this.teamCount, required this.pool,
    required this.teams,
  });

  factory TeamPlaySummary.fromJson(Map<String, dynamic> j) {
    final field = Map<String, dynamic>.from((j['field'] ?? {}) as Map);
    final raw   = Map<String, dynamic>.from((j['ball_counts'] ?? {}) as Map);
    return TeamPlaySummary(
      configured  : j['configured'] == true,
      format      : (j['format'] ?? 'scramble') as String,
      teamSize    : (j['team_size'] ?? 4) as int,
      formats     : ((j['formats'] as List?) ?? const [])
          .map((e) => e as String).toList(),
      driveRules  : ((j['drive_rules'] as List?) ?? const [])
          .map((e) => e as String).toList(),
      driveControl: (j['drive_control'] ?? 'record') as String,
      requiresDrivePick: j['requires_drive_pick'] == true,
      blocking    : ((j['blocking'] as List?) ?? const [])
          .map((e) => TeamPlayBlock.fromJson(
              Map<String, dynamic>.from(e as Map)))
          .toList(),
      locked      : j['locked'] == true,
      handicapMode: (j['handicap_mode'] ?? 'net') as String,
      ballCounts  : {
        for (final e in raw.entries) int.parse(e.key): e.value as int,
      },
      ballCount   : j['ball_count'] == null
          ? null
          : TeamPlayBallCount.fromJson(
              Map<String, dynamic>.from(j['ball_count'] as Map)),
      driveRule   : (j['drive_rule'] ?? 'none') as String,
      drivePenalty: (j['drive_penalty'] ?? 'warn') as String,
      entryFee    : ((j['entry_fee'] ?? 0) as num).toDouble(),
      placesPaid  : (j['places_paid'] ?? 0) as int,
      splitPcts   : ((j['split_pcts'] as List?) ?? const [])
          .map((e) => e as int).toList(),
      golfers     : (field['golfers'] ?? 0) as int,
      teamCount   : (field['teams'] ?? 0) as int,
      pool        : ((field['pool'] ?? 0) as num).toDouble(),
      teams       : ((j['teams'] as List?) ?? const [])
          .map((e) => TeamPlayTeam.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }

  bool get isScramble => format == 'scramble';
  bool get isShamble  => format == 'shamble';
  bool get isPairs    => teamSize == 2;
  /// Best ball is the only pairs format entering two scores — a shamble whose
  /// count is fixed at 1 of 2 by the format rather than set by the TD.
  bool get isBestBall => format == 'best_ball';
  /// Scramble, alternate shot, Scotch, Chapman — one number for the ball the
  /// team played in.
  bool get isOneBall  => playsOneBall(format);

  /// `Pairs · Scotch` / `Foursome Play · Shamble` — what the step subtitles
  /// and the review row read.
  String get formatName => kTeamFormatNames[format] ?? format;

  /// The build-teams strip: the spread of allowance figures across the field.
  /// A wide spread means the pot was decided at that screen.
  String get balanceLabel {
    final figures = teams
        .map((t) => t.teamHandicap)
        .whereType<int>()
        .toList()
      ..sort();
    if (figures.isEmpty) return '—';
    return figures.first == figures.last
        ? '${figures.first}'
        : '${figures.first} – ${figures.last}';
  }
}

/// One tappable drive chip on the card, and whether it is the one on.
///
/// The quota windows carry this for a quota rule, but **Scotch has the tap
/// with no quota** — the pick is an instruction, not a record — so the roster
/// comes down on the card either way.
class TeamPlayDriveOption {
  final int    playerId;
  final String name;
  final bool   picked;

  const TeamPlayDriveOption({
    required this.playerId, required this.name, required this.picked,
  });

  factory TeamPlayDriveOption.fromJson(Map<String, dynamic> j) =>
      TeamPlayDriveOption(
        playerId: (j['player_id'] ?? 0) as int,
        name    : (j['name'] ?? '') as String,
        picked  : j['picked'] == true,
      );

  /// Surname only — full names do not fit a phone, and the group knows who
  /// Maiolini is.
  String get short => name.split(' ').last;
}

/// What stands between the TD and a playable field
/// (docs/design-review/handoff-team-pairs/SPEC.md §3.1).
///
/// **Pairs need an even field**, and there is no phantom partner to paper over
/// an odd one — in fours the phantom is a handicap device for a team that
/// still hits four balls, and in pairs it would be an imaginary partner taking
/// half the shots in an alternate shot.
///
/// So the block is plain, and it NAMES the golfer rather than reporting a
/// count: the fix is about one golfer and the TD needs to know which one is
/// standing there.
class TeamPlayBlock {
  /// `unpaired` — a team of one. `three_ball` — a team of three outside best
  /// ball.
  final String kind;
  final int    foursomeId;
  /// *Dave Kwan has no partner.*
  final String detail;
  final String golferName;
  final int?   golferId;
  /// Whether "let one team play three" is one of the ways out. **Best ball
  /// only**: a third ball is another option to count, alternate shot and
  /// Chapman cannot honour it at all, and in a scramble it is a straight
  /// advantage. Offering a choice four of the five formats reject is worse
  /// than not offering it.
  final bool   threeBallAvailable;

  const TeamPlayBlock({
    required this.kind, required this.foursomeId, required this.detail,
    this.golferName = '', this.golferId, this.threeBallAvailable = false,
  });

  factory TeamPlayBlock.fromJson(Map<String, dynamic> j) {
    final golfer = j['golfer'] == null
        ? const <String, dynamic>{}
        : Map<String, dynamic>.from(j['golfer'] as Map);
    return TeamPlayBlock(
      kind      : (j['kind'] ?? '') as String,
      foursomeId: (j['foursome_id'] ?? 0) as int,
      detail    : (j['detail'] ?? '') as String,
      golferName: (golfer['name'] ?? '') as String,
      golferId  : golfer['player_id'] as int?,
      threeBallAvailable: j['three_ball_available'] == true,
    );
  }

  bool get isUnpaired => kind == 'unpaired';
}

/// `36 counted of 72 played` — the number that describes the round.
///
/// Fixed-at-2 and escalating both total 36, distributed differently, and
/// seeing that is what makes the choice read as character rather than
/// difficulty.
class TeamPlayBallCount {
  final int    counted;
  final int    played;
  final double avgPerHole;
  /// `(from, to, balls)` — the preview, collapsed into runs and read back in
  /// sentences: *Holes 1–6, best 1 net.*
  final List<(int, int, int)> runs;
  /// Holes counting all four: legal, and flagged. No drop score, so one
  /// blow-up is the team's.
  final List<int> fullCountHoles;

  const TeamPlayBallCount({
    required this.counted, required this.played, required this.avgPerHole,
    required this.runs, required this.fullCountHoles,
  });

  factory TeamPlayBallCount.fromJson(Map<String, dynamic> j) =>
      TeamPlayBallCount(
        counted   : (j['counted'] ?? 0) as int,
        played    : (j['played'] ?? 0) as int,
        avgPerHole: double.tryParse('${j['avg_per_hole'] ?? 0}') ?? 0,
        runs      : ((j['runs'] as List?) ?? const []).map((e) {
          final r = e as List;
          return (r[0] as int, r[1] as int, r[2] as int);
        }).toList(),
        fullCountHoles: ((j['full_count_holes'] as List?) ?? const [])
            .map((e) => e as int).toList(),
      );

  /// *Holes 1–6, best 1 net* / *Hole 9, best 3 nets*.
  static String runSentence((int, int, int) run) {
    final (from, to, balls) = run;
    final where = from == to ? 'Hole $from' : 'Holes $from–$to';
    final what  = balls == 1
        ? 'best 1 net — one ball carries the hole'
        : 'best $balls nets';
    return '$where, $what';
  }
}

/// One golfer's row on a shamble hole. The counting scores are tinted and the
/// rest greyed, live — a golfer who shot 5 must see instantly that their 5 was not
/// used, or the total looks wrong and someone re-enters it.
class TeamPlayShambleRow {
  final int    playerId;
  final String name;
  final bool   isPhantom;
  final int?   gross;
  /// His figure for the ROUND — course handicap at the format's allowance.
  /// This is what "gets N" means on every card in the app.
  final int    handicap;
  /// Strokes on THIS hole, allocated off [handicap] by stroke index. The dots
  /// say where they fall; the chip says how many there are all day.
  final int    strokes;
  final int?   net;
  final bool   counts;

  const TeamPlayShambleRow({
    required this.playerId, required this.name, required this.isPhantom,
    this.gross, this.handicap = 0, required this.strokes, this.net,
    required this.counts,
  });

  factory TeamPlayShambleRow.fromJson(Map<String, dynamic> j) =>
      TeamPlayShambleRow(
        playerId : (j['player_id'] ?? 0) as int,
        name     : (j['name'] ?? '') as String,
        isPhantom: j['is_phantom'] == true,
        gross    : j['gross'] as int?,
        handicap : (j['handicap'] ?? 0) as int,
        strokes  : (j['strokes'] ?? 0) as int,
        net      : j['net'] as int?,
        counts   : j['counts'] == true,
      );
}

/// One shamble hole as the card draws it.
class TeamPlayShambleHole {
  final int  holeNumber;
  final int? par;
  final int  strokeIndex;
  /// Stated in the header on EVERY hole even though it usually does not
  /// change — one line, and it settles the recurring question at the green.
  final int  count;
  final List<TeamPlayShambleRow> rows;
  final bool complete;
  final int? teamNet;

  const TeamPlayShambleHole({
    required this.holeNumber, this.par, required this.strokeIndex,
    required this.count, required this.rows, required this.complete,
    this.teamNet,
  });

  factory TeamPlayShambleHole.fromJson(Map<String, dynamic> j) =>
      TeamPlayShambleHole(
        holeNumber : (j['hole_number'] ?? 0) as int,
        par        : j['par'] as int?,
        strokeIndex: (j['stroke_index'] ?? 0) as int,
        count      : (j['count'] ?? 2) as int,
        rows       : ((j['rows'] as List?) ?? const [])
            .map((e) => TeamPlayShambleRow.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        complete   : j['complete'] == true,
        teamNet    : j['team_net'] as int?,
      );

  String get countLabel =>
      count == 1 ? '1 of 4 counts' : '$count of 4 count';
}

/// A team's round total, as the card's footer and the board's row read it.
class TeamPlayRound {
  final int? gross;
  final int? net;
  final int? allowance;
  final int  thru;
  final bool complete;
  final int  par;
  /// Two strokes per missing drive, added to the gross at the END of the round.
  final int  penalty;
  /// Against par, computed SERVER-SIDE — on a shamble par is multiplied by the
  /// ball count, which a client recomputing from `pars` alone gets wrong by a
  /// whole par a hole.
  final int? netToPar;
  /// `{hole: team gross}` — what the scorecard under the entry draws.
  final Map<int, int> byHole;

  const TeamPlayRound({
    this.gross, this.net, this.allowance, required this.thru,
    required this.complete, required this.par, required this.penalty,
    this.netToPar, this.byHole = const {},
  });

  factory TeamPlayRound.fromJson(Map<String, dynamic> j) => TeamPlayRound(
        gross    : j['gross'] as int?,
        net      : j['net'] as int?,
        allowance: j['allowance'] as int?,
        thru     : (j['thru'] ?? 0) as int,
        complete : j['complete'] == true,
        par      : (j['par'] ?? 72) as int,
        penalty  : (j['penalty'] ?? 0) as int,
        netToPar : j['net_to_par'] as int?,
        byHole   : {
          for (final e in Map<String, dynamic>.from(
                  (j['by_hole'] ?? const {}) as Map).entries)
            int.parse(e.key): ((e.value as Map)['gross'] ?? 0) as int,
        },
      );
}

/// One TEAM's half of the card.
///
/// **The card belongs to the playing group, not the team.** Four golfers go off
/// one tee time with one scorer, so one person enters everything on it — and in
/// a pairs event that is two teams' worth. Each block is self-contained so the
/// screen stacks them without knowing which is which.
/// Where a team stands in the FIELD — the one fact a card cannot work out for
/// itself, since it holds one playing group and a place is about all of them.
///
/// Ranked server-side through the same call the board uses, so the standing
/// row and the board its pill opens cannot disagree about a team's place.
class TeamPlayStanding {
  /// Null until the team has a score — it is not on the board yet, rather
  /// than tied for first at level par.
  final int? rank;
  final bool tied;

  /// How many teams have a SCORE, not how many are entered: you cannot be 2nd
  /// of six when four of them have not teed off.
  final int field;

  /// Net against the par of the holes PLAYED, so a team thru 4 and a team
  /// thru 18 are on the same scale. Computed server-side — a shamble's par is
  /// multiplied by the ball count, which a client recomputing from `pars`
  /// alone gets wrong by a whole par a hole.
  final int? netToPar;
  final int thru;

  const TeamPlayStanding({
    this.rank, this.tied = false, this.field = 0, this.netToPar, this.thru = 0,
  });

  factory TeamPlayStanding.fromJson(Map<String, dynamic> j) =>
      TeamPlayStanding(
        rank    : j['rank'] as int?,
        tied    : j['tied'] == true,
        field   : (j['field'] ?? 0) as int,
        netToPar: j['net_to_par'] as int?,
        thru    : (j['thru'] ?? 0) as int,
      );
}

class TeamPlayCardTeam {
  final int    slot;
  final String name;
  /// `B & P` — the pair's surname initials, for the scorecard's 58-pixel
  /// label column where the full name ellipsises to nothing and `Team` cannot
  /// tell two pairs on one card apart. `Team` for a foursome event.
  final String shortName;
  final String colour;
  /// Strokes this team receives on THIS hole, off its whole-number figure.
  final int    teamStrokes;
  final Map<int, int> strokesByHole;
  final Map<int, Map<int, int>> golferStrokes;
  final Map<int, int> netToParByHole;
  final List<TeamPlayGolferCard> golfersByHole;
  final TeamPlayRound round;
  final TeamPlayDrive drive;
  final String driveControl;
  final String teeNote;
  final bool   requiresDrivePick;
  final List<TeamPlayDriveOption> driveOptions;
  final int?   teamScore;                 // one-ball formats
  final TeamPlayShambleHole? shamble;     // own-ball formats
  /// Who plays for this team. A pairs group holds two blocks, and a one-ball
  /// format sends no per-golfer rows — so without this there is nothing on
  /// the block to match the reader against.
  final List<int> playerIds;
  /// Where this team stands in the field. Null on an older server.
  final TeamPlayStanding? standing;

  const TeamPlayCardTeam({
    required this.slot, required this.name, required this.colour,
    this.shortName = 'Team',
    required this.round, required this.drive,
    this.teamStrokes = 0, this.strokesByHole = const {},
    this.golferStrokes = const {}, this.netToParByHole = const {},
    this.golfersByHole = const [], this.driveControl = 'record',
    this.teeNote = '', this.requiresDrivePick = false,
    this.driveOptions = const [], this.teamScore, this.shamble,
    this.playerIds = const [], this.standing,
  });

  factory TeamPlayCardTeam.fromJson(Map<String, dynamic> j) => TeamPlayCardTeam(
        slot        : (j['slot'] ?? 1) as int,
        name        : (j['name'] ?? '') as String,
        shortName   : (j['short_name'] ?? 'Team') as String,
        colour      : (j['colour'] ?? '') as String,
        teamStrokes : (j['team_strokes'] ?? 0) as int,
        strokesByHole: {
          for (final e in Map<String, dynamic>.from(
                  (j['strokes_by_hole'] ?? const {}) as Map).entries)
            int.parse(e.key): e.value as int,
        },
        golferStrokes: {
          for (final e in Map<String, dynamic>.from(
                  (j['golfer_strokes'] ?? const {}) as Map).entries)
            int.parse(e.key): {
              for (final h in Map<String, dynamic>.from(e.value as Map).entries)
                int.parse(h.key): h.value as int,
            },
        },
        netToParByHole: _intMap(j['net_to_par_by_hole']),
        golfersByHole : ((j['golfers_by_hole'] as List?) ?? const [])
            .map((e) => TeamPlayGolferCard.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        round       : TeamPlayRound.fromJson(
            Map<String, dynamic>.from((j['round'] ?? {}) as Map)),
        drive       : TeamPlayDrive.fromJson(
            Map<String, dynamic>.from((j['drive'] ?? {}) as Map)),
        driveControl: (j['drive_control'] ?? 'record') as String,
        teeNote     : (j['tee_note'] ?? '') as String,
        requiresDrivePick: j['requires_drive_pick'] == true,
        driveOptions: ((j['drive_options'] as List?) ?? const [])
            .map((e) => TeamPlayDriveOption.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        teamScore   : j['team_score'] as int?,
        shamble     : j['shamble'] == null
            ? null
            : TeamPlayShambleHole.fromJson(
                Map<String, dynamic>.from(j['shamble'] as Map)),
        playerIds   : ((j['player_ids'] as List?) ?? const [])
            .map((e) => e as int).toList(),
        standing    : j['standing'] == null
            ? null
            : TeamPlayStanding.fromJson(
                Map<String, dynamic>.from(j['standing'] as Map)),
      );

  /// The control is drawn at all only when there is something to tap. A rota
  /// states who is up; best ball and Chapman have nothing to say.
  bool get showsDriveChips => (driveControl == 'record' ||
                               driveControl == 'instruction') &&
                              driveOptions.isNotEmpty;
  int? get pickedDriver => driveOptions
      .where((o) => o.picked).map((o) => o.playerId).firstOrNull;

  /// What this team gets — `gets 38`, or `gets 3 / 16` in best ball
  /// where the allowance stays per golfer and the team total is a balance
  /// number nobody uses. Empty when there is no allowance.
  String get getsLabel {
    final own = [
      for (final g in golfersByHole)
        if (!g.isPhantom && g.handicap > 0) g.handicap,
    ];
    if (own.isNotEmpty) return 'gets ${own.join(' / ')}';
    final figure = round.allowance ?? 0;
    return figure > 0 ? 'gets $figure' : '';
  }

  /// Where this team's strokes fall across the round.
  ///
  /// A format that ends in ONE ball has a single team figure, so the dots are
  /// the team's. An own-ball format keeps handicaps per golfer, so they are
  /// keyed by player and the card shows whichever golfer is selected.
  Map<int, int> strokesFor(int? playerId) => playerId == null
      ? strokesByHole
      : (golferStrokes[playerId] ?? const {});
}

/// One hole of the card — one number for the ball a team played in, or one
/// number per golfer with the best N counting.
class TeamPlayCard {
  final String format;
  final int    teamSize;
  final int    hole;
  /// What the tee-shot control here actually DOES — `record` (a scramble's
  /// compliance against a quota), `instruction` (Scotch: the pick says who
  /// hits next), `rota` (alternate shot: odd/even, set on the 1st tee) or
  /// `none` (best ball and Chapman, where both golfers drive every hole with no
  /// choice to record).
  final String driveControl;
  /// The sentence the card says on this hole. *Maiolini plays the second shot,
  /// then alternate.* / *Maiolini tees.* Computed on the server so the client
  /// never re-derives a rule, and never conditional on an alternate shot — a
  /// pair that loses track plays a hole out of order and the round is gone.
  final String teeNote;
  /// True when the hole is incomplete until the drive is picked.
  final bool   requiresDrivePick;
  /// The chips the drive control draws, and which one is on. Empty when the
  /// control is a rota or absent.
  final List<TeamPlayDriveOption> driveOptions;
  /// Every team on this card. A foursome event always sends exactly one; a
  /// pairs playing group sends one or two.
  final List<TeamPlayCardTeam> teams;
  /// The PLAYING group's own name — what the tee sheet and the hub call it.
  final String groupName;
  /// The holes this group plays, IN PLAY ORDER — a shotgun group starting on 9
  /// runs 9…18, 1…8. Computed server-side from services.hole_plan so the card
  /// never re-derives the wrap.
  final List<int> playOrder;
  /// This hole's par / stroke index / yards, sent for BOTH formats — the
  /// picker anchors on par, and a card that guesses 4 centres the strip wrong
  /// on every par 3 and par 5.
  final int? par;
  final int? strokeIndex;
  final int? yards;
  /// Scramble only: strokes the TEAM receives on this hole, off its
  /// whole-number figure by stroke index. Drives the "gets N" chip and the
  /// handicap dots, so the team can see on the tee that this is one of the
  /// holes it gets a stroke.
  final int  teamStrokes;
  /// Par and stroke index by hole, for the scorecard under the entry.
  final Map<int, int> pars;
  final Map<int, int> strokeIndexes;
  /// Where the strokes fall across the WHOLE round — half the reason the card
  /// sits under the entry, since a dot on the hole you are standing on says
  /// nothing about the two coming up.
  ///
  /// Scramble: the team's, one figure for the side.
  /// Shamble: [golferStrokes], keyed by player, because handicaps stay per
  /// golfer.
  final Map<int, int> strokesByHole;
  final Map<int, Map<int, int>> golferStrokes;
  /// `{hole: net against par}` — what each hole's score was worth.
  final Map<int, int> netToParByHole;
  /// Shamble: every ball, hole by hole, for the scorecard under the entry.
  final List<TeamPlayGolferCard> golfersByHole;
  final TeamPlayRound round;
  final TeamPlayDrive drive;
  final int?   teamScore;                 // scramble
  final TeamPlayShambleHole? shamble;     // shamble

  const TeamPlayCard({
    required this.format, required this.hole, required this.playOrder,
    required this.round, required this.drive,
    this.teamSize = 4, this.driveControl = 'record', this.teeNote = '',
    this.requiresDrivePick = false, this.driveOptions = const [],
    this.teams = const [], this.groupName = '',
    this.par, this.strokeIndex, this.yards, this.teamStrokes = 0,
    this.pars = const {}, this.strokeIndexes = const {},
    this.strokesByHole = const {},
    this.golferStrokes = const {}, this.netToParByHole = const {},
    this.golfersByHole = const [], this.teamScore, this.shamble,
  });

  factory TeamPlayCard.fromJson(Map<String, dynamic> j) => TeamPlayCard(
        format   : (j['format'] ?? 'scramble') as String,
        teamSize : (j['team_size'] ?? 4) as int,
        driveControl: (j['drive_control'] ?? 'record') as String,
        teeNote  : (j['tee_note'] ?? '') as String,
        requiresDrivePick: j['requires_drive_pick'] == true,
        driveOptions: ((j['drive_options'] as List?) ?? const [])
            .map((e) => TeamPlayDriveOption.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        teams    : ((j['teams'] as List?) ?? const [])
            .map((e) => TeamPlayCardTeam.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        groupName: (j['group_name'] ?? '') as String,
        hole     : (j['hole'] ?? 1) as int,
        playOrder: ((j['play_order'] as List?) ?? const [])
            .map((e) => e as int).toList(),
        par        : j['par'] as int?,
        strokeIndex: j['stroke_index'] as int?,
        yards      : j['yards'] as int?,
        teamStrokes: (j['team_strokes'] ?? 0) as int,
        pars       : {
          for (final e in Map<String, dynamic>.from(
                  (j['pars'] ?? const {}) as Map).entries)
            if (e.value != null) int.parse(e.key): e.value as int,
        },
        strokeIndexes: {
          for (final e in Map<String, dynamic>.from(
                  (j['stroke_indexes'] ?? const {}) as Map).entries)
            if (e.value != null) int.parse(e.key): e.value as int,
        },
        strokesByHole: {
          for (final e in Map<String, dynamic>.from(
                  (j['strokes_by_hole'] ?? const {}) as Map).entries)
            int.parse(e.key): e.value as int,
        },
        golferStrokes: {
          for (final e in Map<String, dynamic>.from(
                  (j['golfer_strokes'] ?? const {}) as Map).entries)
            int.parse(e.key): {
              for (final h in Map<String, dynamic>.from(e.value as Map).entries)
                int.parse(h.key): h.value as int,
            },
        },
        netToParByHole: _intMap(j['net_to_par_by_hole']),
        golfersByHole : ((j['golfers_by_hole'] as List?) ?? const [])
            .map((e) => TeamPlayGolferCard.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        round    : TeamPlayRound.fromJson(
            Map<String, dynamic>.from((j['round'] ?? {}) as Map)),
        drive    : TeamPlayDrive.fromJson(
            Map<String, dynamic>.from((j['drive'] ?? {}) as Map)),
        teamScore: j['team_score'] as int?,
        shamble  : j['shamble'] == null
            ? null
            : TeamPlayShambleHole.fromJson(
                Map<String, dynamic>.from(j['shamble'] as Map)),
      );

  bool get isScramble => format == 'scramble';
  /// Scramble, alternate shot, Scotch, Chapman — one number for the ball the
  /// team played in.
  bool get isOneBall  => playsOneBall(format);
  bool get isPairs    => teamSize == 2;
  String get formatName => kTeamFormatNames[format] ?? format;
  /// The control is drawn at all only when there is something to tap. A rota
  /// states who is up; best ball and Chapman have nothing to say.
  bool get showsDriveChips => (driveControl == 'record' ||
                               driveControl == 'instruction') &&
                              driveOptions.isNotEmpty;
  /// The golfer whose drive was taken on this hole, or null.
  int? get pickedDriver => driveOptions
      .where((o) => o.picked).map((o) => o.playerId).firstOrNull;

  int _indexOf(int h) => playOrder.indexOf(h);

  /// The hole after [h] in PLAY order, or null at the last one.
  int? nextAfter(int h) {
    final i = _indexOf(h);
    return (i < 0 || i + 1 >= playOrder.length) ? null : playOrder[i + 1];
  }

  /// The hole before [h] in play order, or null at the first.
  int? prevBefore(int h) {
    final i = _indexOf(h);
    return i <= 0 ? null : playOrder[i - 1];
  }

  /// `3 of 18` — where this hole sits in the group's round, which is not the
  /// hole number once a shotgun start is involved.
  int positionOf(int h) => _indexOf(h) + 1;

  /// Strokes on each hole for whoever the card is scoring: the team on a
  /// scramble, the selected golfer on a shamble.
  /// Where this card's strokes fall across the round.
  ///
  /// A format that ends in ONE ball has a single team figure, so the dots are
  /// the team's — every one of them, not just a scramble's. An own-ball format
  /// keeps handicaps per golfer, so they are keyed by player and the card
  /// shows whichever golfer is selected.
  Map<int, int> strokesFor(int? playerId) => isOneBall
      ? strokesByHole
      : (golferStrokes[playerId] ?? const {});
}

/// The board: six rows, one column, sorted on net ascending.
class TeamPlayLeaderboard {
  final String format;
  final List<TeamPlayTeam> teams;
  final bool   allIn;
  /// Money is a projection until every team has signed for 18 — muted italic
  /// until then, because a dollar figure next to a team with four holes left
  /// is not a result.
  final bool   projected;
  final double pool;
  final double entryFee;
  final int    golfers;
  final List<({int place, int pct, double amount})> places;

  const TeamPlayLeaderboard({
    required this.format, required this.teams, required this.allIn,
    required this.projected, required this.pool, required this.entryFee,
    required this.golfers, required this.places,
  });

  factory TeamPlayLeaderboard.fromJson(Map<String, dynamic> j) {
    final pool = Map<String, dynamic>.from((j['pool'] ?? {}) as Map);
    return TeamPlayLeaderboard(
      format   : (j['format'] ?? 'scramble') as String,
      teams    : ((j['teams'] as List?) ?? const [])
          .map((e) => TeamPlayTeam.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      allIn    : j['all_in'] == true,
      projected: j['projected'] == true,
      pool     : ((pool['pool'] ?? 0) as num).toDouble(),
      entryFee : ((pool['entry_fee'] ?? 0) as num).toDouble(),
      golfers  : (pool['golfers'] ?? 0) as int,
      places   : ((pool['places'] as List?) ?? const []).map((e) {
        final p = Map<String, dynamic>.from(e as Map);
        return (
          place : (p['place'] ?? 0) as int,
          pct   : (p['pct'] ?? 0) as int,
          amount: ((p['amount'] ?? 0) as num).toDouble(),
        );
      }).toList(),
    );
  }
}

/// One golfer's line in settlement.
class TeamPlayPayee {
  final int?   playerId;
  final String name;
  final double amount;
  /// The odd cents landed here — on the team's highest course handicap.
  /// Stated rather than left as an unexplained figure beside three equal ones.
  final bool   oddCents;

  const TeamPlayPayee({
    required this.playerId, required this.name, required this.amount,
    required this.oddCents,
  });

  factory TeamPlayPayee.fromJson(Map<String, dynamic> j) => TeamPlayPayee(
        playerId: j['player_id'] as int?,
        name    : (j['name'] ?? '') as String,
        amount  : ((j['amount'] ?? 0) as num).toDouble(),
        oddCents: j['odd_cents'] == true,
      );
}

/// A paid team inside a prize block.
class TeamPlayPaidTeam {
  final int    foursomeId;
  final String name;
  final String colour;
  final int?   net;
  final int?   gross;
  /// A team of three divides its share three ways and takes more each — the
  /// phantom 4th earned the strokes and cannot be paid. Said on the row so
  /// nobody has to work out why the figure is larger.
  final int    ways;
  final double amount;
  final bool   phantom;
  final List<TeamPlayPayee> golfers;

  const TeamPlayPaidTeam({
    required this.foursomeId, required this.name, required this.colour,
    this.net, this.gross, required this.ways, required this.amount,
    required this.phantom, required this.golfers,
  });

  factory TeamPlayPaidTeam.fromJson(Map<String, dynamic> j) => TeamPlayPaidTeam(
        foursomeId: (j['foursome_id'] ?? 0) as int,
        name      : (j['name'] ?? '') as String,
        colour    : (j['colour'] ?? '') as String,
        net       : j['net'] as int?,
        gross     : j['gross'] as int?,
        ways      : (j['ways'] ?? 0) as int,
        amount    : ((j['amount'] ?? 0) as num).toDouble(),
        phantom   : j['phantom'] == true,
        golfers   : ((j['golfers'] as List?) ?? const [])
            .map((e) => TeamPlayPayee.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// One prize. **A tie is ONE block with both teams inside it** — two rows each
/// reading $143.75 would hide that it was one prize.
class TeamPlayPrizeBlock {
  final int       rank;
  final bool      tied;
  final List<int> places;
  final List<int> paying;
  final double    total;
  final List<TeamPlayPaidTeam> teams;

  const TeamPlayPrizeBlock({
    required this.rank, required this.tied, required this.places,
    required this.paying, required this.total, required this.teams,
  });

  factory TeamPlayPrizeBlock.fromJson(Map<String, dynamic> j) =>
      TeamPlayPrizeBlock(
        rank  : (j['rank'] ?? 0) as int,
        tied  : j['tied'] == true,
        places: ((j['places'] as List?) ?? const []).map((e) => e as int).toList(),
        paying: ((j['paying'] as List?) ?? const []).map((e) => e as int).toList(),
        total : ((j['total'] ?? 0) as num).toDouble(),
        teams : ((j['teams'] as List?) ?? const [])
            .map((e) => TeamPlayPaidTeam.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  String get label => tied ? 'T$rank' : '$rank';

  /// *2nd and 3rd combined, split* — the sentence that explains why two teams
  /// share one figure.
  String get shareNote {
    if (!tied) return '';
    const ord = ['', '1st', '2nd', '3rd', '4th', '5th', '6th'];
    final names = places.where((p) => p < ord.length).map((p) => ord[p]).toList();
    if (names.length < 2) return 'split';
    return '${names.sublist(0, names.length - 1).join(', ')} and '
           '${names.last} combined, split';
  }
}

/// One pool, three places, and the penny that has to go somewhere.
class TeamPlaySettlement {
  final double pool;
  final double entryFee;
  final int    golfers;
  final int    placesPaid;
  final List<int> splitPcts;
  final List<TeamPlayPrizeBlock> blocks;
  final List<({int foursomeId, String name, int? net, String rank,
               double perMan, int driveShortfall})> outOfMoney;
  final double balance;
  /// Money does not move while a score can.
  final bool   canSettle;
  final List<String> waitingOn;

  const TeamPlaySettlement({
    required this.pool, required this.entryFee, required this.golfers,
    required this.placesPaid, required this.splitPcts, required this.blocks,
    required this.outOfMoney, required this.balance, required this.canSettle,
    required this.waitingOn,
  });

  factory TeamPlaySettlement.fromJson(Map<String, dynamic> j) =>
      TeamPlaySettlement(
        pool      : ((j['pool'] ?? 0) as num).toDouble(),
        entryFee  : ((j['entry_fee'] ?? 0) as num).toDouble(),
        golfers   : (j['golfers'] ?? 0) as int,
        placesPaid: (j['places_paid'] ?? 0) as int,
        splitPcts : ((j['split_pcts'] as List?) ?? const [])
            .map((e) => e as int).toList(),
        blocks    : ((j['blocks'] as List?) ?? const [])
            .map((e) => TeamPlayPrizeBlock.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        outOfMoney: ((j['out_of_money'] as List?) ?? const []).map((e) {
          final m = Map<String, dynamic>.from(e as Map);
          final rank = m['rank'];
          return (
            foursomeId    : (m['foursome_id'] ?? 0) as int,
            name          : (m['name'] ?? '') as String,
            net           : m['net'] as int?,
            rank          : rank == null
                ? '—'
                : (m['tied'] == true ? 'T$rank' : '$rank'),
            perMan        : ((m['per_man'] ?? 0) as num).toDouble(),
            driveShortfall: (m['drive_shortfall'] ?? 0) as int,
          );
        }).toList(),
        balance   : ((j['balance'] ?? 0) as num).toDouble(),
        canSettle : j['can_settle'] == true,
        waitingOn : ((j['waiting_on'] as List?) ?? const [])
            .map((e) => e as String).toList(),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Sequoya 3s — six three-hole 2v2 matches
// (docs/design-review/handoff-sequoya-threes/README.md)
// ─────────────────────────────────────────────────────────────────────────────

/// One bet. A match bet, an auto press, or a press called by hand.
///
/// Presses are separate BETS at the same amount, never a doubling, so each
/// carries its own holes, its own result and its own money. Never fold a press
/// result into a match total.
class SequoyaBet {
  final String    kind;        // match | auto_press | manual_press
  final String    label;
  final List<int> holes;
  final double    amount;
  /// 1 / 2 / 0 (halved) / null (still live).
  final int?      result;
  final int       margin;
  final int?      closedOn;
  final int       toPlay;
  final String?   calledBy;
  /// Which side called it — 1 or 2 — so a press can be shown in the colour of
  /// whoever it belongs to. Null on the match bet and the auto press.
  final int?      calledSide;

  const SequoyaBet({
    required this.kind, required this.label, required this.holes,
    required this.amount, this.result, this.margin = 0, this.closedOn,
    this.toPlay = 0, this.calledBy, this.calledSide,
  });

  bool get isPress => kind != 'match';
  bool get isLive  => result == null;

  /// `holes 4–6`, the way the banner names a bet's range.
  String get holeRange => holes.isEmpty
      ? ''
      : (holes.length == 1
          ? 'hole ${holes.first}'
          : 'holes ${holes.first}–${holes.last}');

  factory SequoyaBet.fromJson(Map<String, dynamic> j) => SequoyaBet(
        kind:     j['kind']?.toString() ?? 'match',
        label:    j['label']?.toString() ?? '',
        holes:    ((j['holes'] as List?) ?? const []).cast<int>(),
        amount:   (j['amount'] as num?)?.toDouble() ?? 0,
        result:   j['result'] as int?,
        margin:   (j['margin'] as num?)?.toInt() ?? 0,
        closedOn: j['closed_on'] as int?,
        toPlay:   (j['to_play'] as num?)?.toInt() ?? 0,
        calledBy:   j['called_by']?.toString(),
        calledSide: (j['called_side'] as num?)?.toInt(),
      );
}

class SequoyaSide {
  final int    playerId;
  final String name;
  final String shortName;
  const SequoyaSide({required this.playerId, required this.name,
                     required this.shortName});
  factory SequoyaSide.fromJson(Map<String, dynamic> j) => SequoyaSide(
        playerId:  j['player_id'] as int,
        name:      j['name']?.toString() ?? '',
        shortName: j['short_name']?.toString() ?? '',
      );
}

class SequoyaMatch {
  final int               index;
  final int               startHole;
  final int               endHole;
  final List<SequoyaSide> side1;
  final List<SequoyaSide> side2;
  final List<SequoyaBet>  bets;
  final double            atRisk;

  const SequoyaMatch({
    required this.index, required this.startHole, required this.endHole,
    required this.side1, required this.side2, required this.bets,
    required this.atRisk,
  });

  bool get coversHole => false;
  bool covers(int hole) => hole >= startHole && hole <= endHole;

  factory SequoyaMatch.fromJson(Map<String, dynamic> j) => SequoyaMatch(
        index:     j['index'] as int,
        startHole: j['start_hole'] as int,
        endHole:   j['end_hole'] as int,
        side1: ((j['side1'] as List?) ?? const [])
            .map((e) => SequoyaSide.fromJson(e as Map<String, dynamic>))
            .toList(),
        side2: ((j['side2'] as List?) ?? const [])
            .map((e) => SequoyaSide.fromJson(e as Map<String, dynamic>))
            .toList(),
        bets: ((j['bets'] as List?) ?? const [])
            .map((e) => SequoyaBet.fromJson(e as Map<String, dynamic>))
            .toList(),
        atRisk: (j['at_risk'] as num?)?.toDouble() ?? 0,
      );
}

class SequoyaPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  final double money;
  /// `3–2–1` — matches won, lost, halved.
  final String recordLabel;
  /// The same tally over EVERY bet, presses included. This is the one the
  /// board shows, because it is the one the money is made of: net equals
  /// (won − lost) × the stake. The match record alone left a golfer 2–1 up
  /// and $0 richer, which reads as an arithmetic error.
  final String betRecordLabel;

  const SequoyaPlayerTotal({
    required this.playerId, required this.name, required this.shortName,
    required this.money, required this.recordLabel,
    required this.betRecordLabel,
  });

  factory SequoyaPlayerTotal.fromJson(Map<String, dynamic> j) =>
      SequoyaPlayerTotal(
        playerId:    j['player_id'] as int,
        name:        j['name']?.toString() ?? '',
        shortName:   j['short_name']?.toString() ?? '',
        money:       (j['money'] as num?)?.toDouble() ?? 0,
        recordLabel: j['record_label']?.toString() ?? '',
        betRecordLabel: j['bet_record_label']?.toString()
            ?? j['record_label']?.toString() ?? '',
      );
}

class SequoyaTransfer {
  final String fromName;
  final String toName;
  final double amount;
  const SequoyaTransfer({required this.fromName, required this.toName,
                         required this.amount});
  factory SequoyaTransfer.fromJson(Map<String, dynamic> j) => SequoyaTransfer(
        fromName: j['from_name']?.toString() ?? '',
        toName:   j['to_name']?.toString() ?? '',
        amount:   (j['amount'] as num?)?.toDouble() ?? 0,
      );
}

class SequoyaThreesSummary {
  final String                   status;
  final String                   handicapMode;
  final int                      netPercent;
  final String                   pressMode;
  final double                   betAmount;
  final List<SequoyaMatch>       matches;
  final List<SequoyaPlayerTotal> players;
  final List<SequoyaTransfer>    transfers;
  /// The Sixes-style grid, passed through to `HoleGridScorecard` untouched.
  /// Raw maps rather than typed rows because that widget takes raw maps and
  /// a typed hop would only have to be unwrapped again.
  final List<Map<String, dynamic>> cardPlayers;
  final List<Map<String, dynamic>> cardHoles;
  final List<int>                  cardHolesInPlay;
  final double                   exposureNoPresses;
  final double                   exposureWithAuto;
  final double                   exposureCeiling;

  const SequoyaThreesSummary({
    required this.status, required this.handicapMode, required this.netPercent,
    required this.pressMode, required this.betAmount, required this.matches,
    required this.players, required this.transfers,
    required this.cardPlayers, required this.cardHoles,
    required this.cardHolesInPlay,
    required this.exposureNoPresses, required this.exposureWithAuto,
    required this.exposureCeiling,
  });

  bool get pressesOn      => pressMode != 'none';
  bool get manualPresses  => pressMode == 'manual_auto';

  /// The match covering a hole — the play screen shows this one only; the
  /// other five are a money list, not a grid.
  SequoyaMatch? matchForHole(int hole) {
    for (final m in matches) {
      if (m.covers(hole)) return m;
    }
    return null;
  }

  factory SequoyaThreesSummary.fromJson(Map<String, dynamic> j) {
    final hcap = (j['handicap'] as Map?) ?? const {};
    final exp  = (j['exposure'] as Map?) ?? const {};
    final card = (j['scorecard'] as Map?) ?? const {};
    return SequoyaThreesSummary(
      status:       j['status']?.toString() ?? 'in_progress',
      handicapMode: hcap['mode']?.toString() ?? 'net',
      netPercent:   (hcap['net_percent'] as num?)?.toInt() ?? 100,
      pressMode:    j['press_mode']?.toString() ?? 'auto',
      betAmount:    (j['bet_amount'] as num?)?.toDouble() ?? 0,
      matches: ((j['matches'] as List?) ?? const [])
          .map((e) => SequoyaMatch.fromJson(e as Map<String, dynamic>))
          .toList(),
      players: ((j['players'] as List?) ?? const [])
          .map((e) => SequoyaPlayerTotal.fromJson(e as Map<String, dynamic>))
          .toList(),
      transfers: ((j['transfers'] as List?) ?? const [])
          .map((e) => SequoyaTransfer.fromJson(e as Map<String, dynamic>))
          .toList(),
      cardPlayers: ((card['players'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      cardHoles: ((card['holes'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(),
      cardHolesInPlay: ((card['holes_in_play'] as List?) ?? const [])
          .cast<int>(),
      exposureNoPresses: (exp['no_presses'] as num?)?.toDouble() ?? 0,
      exposureWithAuto:  (exp['with_auto'] as num?)?.toDouble() ?? 0,
      exposureCeiling:   (exp['ceiling'] as num?)?.toDouble() ?? 0,
    );
  }
}

// ===========================================================================
// Sequoya 3s — the score-entry card
// ===========================================================================

/// Everything the score-entry screen draws for ONE hole
/// (`services.sequoya_threes.sequoya_hole_card`).
///
/// **Every sentence and every figure is the server's.** The bets are the
/// engine's, settled over a net table cut off at this hole, so the tray on a
/// reopened hole reports the round as of THAT hole — and nothing here knows
/// what an auto press is, when a match closes or who may call a press.
class SequoyaHoleCard {
  final int hole;
  final int? par;
  final int matchIndex;

  /// `Hole 8 · Match 3`.
  final String label;

  /// `$5 a bet`.
  final String stakeLabel;

  final List<SequoyaHolePlayer> players;

  /// The two sides of THIS hole's match, side 1 first.
  final List<SequoyaHoleSide> sides;

  final int scored;
  final bool holeComplete;

  /// Null until the hole is scored.
  final SequoyaHoleResult? result;

  /// One chip per bet in this match.
  final List<SequoyaBetChip> bets;

  final String standing;
  final int? standingLeader;
  final String standingTail;

  /// A hand-called press the ENGINE will accept, or null.
  final SequoyaPressOffer? press;

  /// The next match's sides, on the last hole of matches 1–5.
  final SequoyaNextMatch? nextMatch;

  /// Each golfer's money as of this hole, highest first.
  final List<SequoyaMoneyRow> money;
  final int thru;

  final bool roundOver;
  final int? nextHole;

  /// `Hole 9` or `Match 4 · hole 10`; null on the last hole.
  final String? nextLabel;

  const SequoyaHoleCard({
    required this.hole, required this.par, required this.matchIndex,
    required this.label, required this.stakeLabel, required this.players,
    required this.sides, required this.scored, required this.holeComplete,
    required this.result, required this.bets, required this.standing,
    required this.standingLeader, required this.standingTail,
    required this.press, required this.nextMatch, required this.money,
    required this.thru, required this.roundOver, required this.nextHole,
    required this.nextLabel,
  });

  SequoyaHolePlayer? playerById(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }

  static List<T> _list<T>(dynamic v, T Function(Map<String, dynamic>) f) =>
      ((v as List?) ?? const [])
          .map((e) => f((e as Map).cast<String, dynamic>()))
          .toList();

  factory SequoyaHoleCard.fromJson(Map<String, dynamic> j) {
    final match = ((j['match'] as Map?) ?? const {}).cast<String, dynamic>();
    final st = ((j['standing'] as Map?) ?? const {}).cast<String, dynamic>();
    Map<String, dynamic>? sub(String k) =>
        (j[k] as Map?)?.cast<String, dynamic>();
    return SequoyaHoleCard(
      hole: (j['hole'] as num?)?.toInt() ?? 0,
      par: (j['par'] as num?)?.toInt(),
      matchIndex: (match['index'] as num?)?.toInt() ?? 0,
      label: j['label'] as String? ?? '',
      stakeLabel: j['stake_label'] as String? ?? '',
      players: _list(j['players'], SequoyaHolePlayer.fromJson),
      sides: _list(j['sides'], SequoyaHoleSide.fromJson),
      scored: (j['scored'] as num?)?.toInt() ?? 0,
      holeComplete: j['hole_complete'] as bool? ?? false,
      result: sub('result') == null
          ? null : SequoyaHoleResult.fromJson(sub('result')!),
      bets: _list(j['bets'], SequoyaBetChip.fromJson),
      standing: st['text'] as String? ?? '',
      standingLeader: (st['leader'] as num?)?.toInt(),
      standingTail: st['tail'] as String? ?? '',
      press: sub('press') == null
          ? null : SequoyaPressOffer.fromJson(sub('press')!),
      nextMatch: sub('next_match') == null
          ? null : SequoyaNextMatch.fromJson(sub('next_match')!),
      money: _list(j['money'], SequoyaMoneyRow.fromJson),
      thru: (j['thru'] as num?)?.toInt() ?? 0,
      roundOver: j['round_over'] as bool? ?? false,
      nextHole: (j['next_hole'] as num?)?.toInt(),
      nextLabel: j['next_label'] as String?,
    );
  }
}

class SequoyaHolePlayer {
  final int playerId;
  final String name;
  final int? side;

  /// The strokes SEQUOYA gives him on this hole — off the low man, by the
  /// card's stroke index — which is not the round's stored allocation.
  final int strokes;

  const SequoyaHolePlayer({
    required this.playerId, required this.name, required this.side,
    required this.strokes,
  });

  factory SequoyaHolePlayer.fromJson(Map<String, dynamic> j) =>
      SequoyaHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        side: (j['side'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
      );
}

class SequoyaHoleSide {
  final int side;

  /// `Paul + Mike` — first names, because the tray talks in sentences.
  final String label;
  final int? best;

  const SequoyaHoleSide({
    required this.side, required this.label, required this.best});

  factory SequoyaHoleSide.fromJson(Map<String, dynamic> j) => SequoyaHoleSide(
        side: (j['side'] as num?)?.toInt() ?? 1,
        label: j['label'] as String? ?? '',
        best: (j['best'] as num?)?.toInt(),
      );
}

class SequoyaHoleResult {
  /// 1 or 2; null when the hole was halved.
  final int? winner;

  /// `Won hole 8` or `Halved`.
  final String text;

  /// `net 4 v 5`.
  final String nets;

  const SequoyaHoleResult({
    required this.winner, required this.text, required this.nets});

  factory SequoyaHoleResult.fromJson(Map<String, dynamic> j) =>
      SequoyaHoleResult(
        winner: (j['winner'] as num?)?.toInt(),
        text: j['text'] as String? ?? '',
        nets: j['nets'] as String? ?? '',
      );
}

class SequoyaBetChip {
  /// `Match`, `Auto press`, `Press · Paul + Mike`, or the whole of a promise:
  /// `Auto press starts 8`.
  final String text;

  /// `1 UP`, `AS`, `2&1`, `Halved`; empty on a promise.
  final String state;
  final int? leader;

  /// `live` · `pending` (called, not started) · `final`.
  final String status;

  const SequoyaBetChip({
    required this.text, required this.state, required this.leader,
    required this.status,
  });

  bool get isPending => status == 'pending';
  bool get isFinal => status == 'final';

  factory SequoyaBetChip.fromJson(Map<String, dynamic> j) => SequoyaBetChip(
        text: j['text'] as String? ?? '',
        state: j['state'] as String? ?? '',
        leader: (j['leader'] as num?)?.toInt(),
        status: j['status'] as String? ?? 'live',
      );
}

class SequoyaPressOffer {
  /// The side that is down — the only one that may call it.
  final int side;

  /// `Press opens a $5 bet for Paul + Mike on 9. Only Paul + Mike can call
  /// it, once a match.`
  final String note;

  const SequoyaPressOffer({required this.side, required this.note});

  factory SequoyaPressOffer.fromJson(Map<String, dynamic> j) =>
      SequoyaPressOffer(
        side: (j['side'] as num?)?.toInt() ?? 1,
        note: j['note'] as String? ?? '',
      );
}

class SequoyaNextMatch {
  final int index;
  final int startHole;
  final String side1;
  final String side2;

  /// `repeats match 1` from match 4 on, else empty.
  final String repeats;
  final String note;

  const SequoyaNextMatch({
    required this.index, required this.startHole, required this.side1,
    required this.side2, required this.repeats, required this.note,
  });

  factory SequoyaNextMatch.fromJson(Map<String, dynamic> j) =>
      SequoyaNextMatch(
        index: (j['index'] as num?)?.toInt() ?? 0,
        startHole: (j['start_hole'] as num?)?.toInt() ?? 0,
        side1: j['side1'] as String? ?? '',
        side2: j['side2'] as String? ?? '',
        repeats: j['repeats'] as String? ?? '',
        note: j['note'] as String? ?? '',
      );
}

class SequoyaMoneyRow {
  final int playerId;
  final String name;

  /// His side in THIS hole's match — partners change, so the swatch does.
  final int? side;
  final double amount;

  const SequoyaMoneyRow({
    required this.playerId, required this.name, required this.side,
    required this.amount,
  });

  factory SequoyaMoneyRow.fromJson(Map<String, dynamic> j) => SequoyaMoneyRow(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        side: (j['side'] as num?)?.toInt(),
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
      );
}

// ===========================================================================
// Sequoya 3s — settling up
// ===========================================================================

/// One golfer's line in the nets block.
class SequoyaNet {
  final int     playerId;
  final String  name;
  final String  shortName;
  final double  money;
  final String  recordLabel;
  final int?    gross;
  final String? bestPartner;

  const SequoyaNet({
    required this.playerId, required this.name, required this.shortName,
    required this.money, required this.recordLabel, this.gross,
    this.bestPartner,
  });

  factory SequoyaNet.fromJson(Map<String, dynamic> j) => SequoyaNet(
        playerId:    j['player_id'] as int,
        name:        j['name']?.toString() ?? '',
        shortName:   j['short_name']?.toString() ?? '',
        money:       (j['money'] as num?)?.toDouble() ?? 0,
        recordLabel: j['record_label']?.toString() ?? '',
        gross:       (j['gross'] as num?)?.toInt(),
        bestPartner: j['best_partner']?.toString(),
      );
}

/// One match on one golfer's receipt.
class SequoyaReceiptMatch {
  final int    index;
  final String holes;
  final String partner;
  final String opponents;
  final String line;
  final int    betCount;
  final double money;

  const SequoyaReceiptMatch({
    required this.index, required this.holes, required this.partner,
    required this.opponents, required this.line, required this.betCount,
    required this.money,
  });

  factory SequoyaReceiptMatch.fromJson(Map<String, dynamic> j) =>
      SequoyaReceiptMatch(
        index:     j['index'] as int,
        holes:     j['holes']?.toString() ?? '',
        partner:   j['partner']?.toString() ?? '',
        opponents: j['opponents']?.toString() ?? '',
        line:      j['line']?.toString() ?? '',
        betCount:  (j['bet_count'] as num?)?.toInt() ?? 1,
        money:     (j['money'] as num?)?.toDouble() ?? 0,
      );
}

/// A press somebody CALLED — the only object in the game with an author.
class SequoyaCalledPress {
  final int     matchIndex;
  final int?    hole;
  final String? calledBy;
  final String  line;

  const SequoyaCalledPress({
    required this.matchIndex, this.hole, this.calledBy, required this.line,
  });

  factory SequoyaCalledPress.fromJson(Map<String, dynamic> j) =>
      SequoyaCalledPress(
        matchIndex: (j['match_index'] as num?)?.toInt() ?? 0,
        hole:       (j['hole'] as num?)?.toInt(),
        calledBy:   j['called_by']?.toString(),
        line:       j['line']?.toString() ?? '',
      );
}

class SequoyaReceipt {
  final int    playerId;
  final String name;
  final String shortName;
  final double money;
  final String owedLine;
  final List<SequoyaReceiptMatch> matches;
  final List<SequoyaCalledPress>  calledPresses;
  final String text;

  const SequoyaReceipt({
    required this.playerId, required this.name, required this.shortName,
    required this.money, required this.owedLine, required this.matches,
    required this.calledPresses, required this.text,
  });

  factory SequoyaReceipt.fromJson(Map<String, dynamic> j) => SequoyaReceipt(
        playerId:  j['player_id'] as int,
        name:      j['name']?.toString() ?? '',
        shortName: j['short_name']?.toString() ?? '',
        money:     (j['money'] as num?)?.toDouble() ?? 0,
        owedLine:  j['owed_line']?.toString() ?? '',
        matches: ((j['matches'] as List?) ?? const [])
            .map((e) => SequoyaReceiptMatch.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        calledPresses: ((j['manual_presses'] as List?) ?? const [])
            .map((e) => SequoyaCalledPress.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        text: j['text']?.toString() ?? '',
      );
}

class SequoyaSettlement {
  final String  status;
  final double  betAmount;
  final String  headline;
  final List<SequoyaNet>      players;
  final List<SequoyaTransfer> transfers;
  /// Four numbers summing to zero is the whole assertion. If they ever did
  /// not, nothing below them is worth showing.
  final bool    balances;
  final List<SequoyaReceipt>  receipts;
  final String  groupText;

  const SequoyaSettlement({
    required this.status, required this.betAmount, required this.headline,
    required this.players, required this.transfers, required this.balances,
    required this.receipts, required this.groupText,
  });

  SequoyaReceipt? receiptFor(int playerId) =>
      receipts.where((r) => r.playerId == playerId).firstOrNull;

  factory SequoyaSettlement.fromJson(Map<String, dynamic> j) =>
      SequoyaSettlement(
        status:    j['status']?.toString() ?? 'in_progress',
        betAmount: (j['bet_amount'] as num?)?.toDouble() ?? 0,
        headline:  j['headline']?.toString() ?? '',
        players: ((j['players'] as List?) ?? const [])
            .map((e) => SequoyaNet.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        transfers: ((j['transfers'] as List?) ?? const [])
            .map((e) => SequoyaTransfer.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        balances: j['balances'] == true,
        receipts: ((j['receipts'] as List?) ?? const [])
            .map((e) => SequoyaReceipt.fromJson(
                Map<String, dynamic>.from(e as Map)))
            .toList(),
        groupText: j['group_text']?.toString() ?? '',
      );
}

// ---------------------------------------------------------------------------
// Banker — one golfer against three, every hole, each bet on its own
// ---------------------------------------------------------------------------

/// One opponent's wager on one hole, and what it did.
///
/// [strokes] is signed FROM THIS OPPONENT'S SIDE: positive he receives a shot
/// from the banker in this match, negative the banker receives one from him.
/// The direction is the half that matters — Banker settles strokes-off inside
/// each one-on-one, so the banker can be giving in one bet and taking in
/// another on the same hole.
class BankerBetLine {
  final int    playerId;
  final String name;
  final String shortName;
  final double bet;
  final int    ownMultiplier;
  final bool   countered;
  final bool   birdie;
  final double stake;
  /// `$10 bet · ×2 his double · ×2 counter = $40` — the only arithmetic the
  /// app shows, and it earns it: the argument is always about the chain.
  final String chain;
  /// open | tied | won | lost — from the OPPONENT's side.
  final String outcome;
  final double amount;
  final int    strokes;
  final String strokeNote;
  /// His loss cap took this bet out of the action — floor stake, no double,
  /// and the banker's counter went past him.
  final bool   capped;
  /// The WHS index, so a screen can order the opponents by it — in this game
  /// a handicap only ever matters as a difference from the banker's, which
  /// makes index order the order the strokes are in.
  final double handicapIndex;
  /// The playing handicap this golfer is off. His strokes in this match are
  /// the gap between it and the banker's, allocated by stroke index — with
  /// both on screen the differential can be checked without leaving it.
  final int?   playingHandicap;
  final int?   bankerNet;
  final int?   net;
  final int?   gross;

  const BankerBetLine({
    required this.playerId, required this.name, required this.shortName,
    required this.bet, required this.ownMultiplier, required this.countered,
    required this.birdie, required this.stake, required this.chain,
    this.capped = false,
    required this.outcome, required this.amount, required this.strokes,
    required this.strokeNote, this.handicapIndex = 0, this.playingHandicap,
    this.bankerNet, this.net, this.gross,
  });

  factory BankerBetLine.fromJson(Map<String, dynamic> j) => BankerBetLine(
        playerId     : j['player_id'] as int,
        name         : j['name'] as String? ?? '',
        shortName    : j['short_name'] as String? ?? '',
        bet          : _d(j['bet']),
        ownMultiplier: j['own_multiplier'] as int? ?? 1,
        countered    : j['countered'] as bool? ?? false,
        birdie       : j['birdie'] as bool? ?? false,
        capped       : j['capped'] as bool? ?? false,
        stake        : _d(j['stake']),
        chain        : j['chain'] as String? ?? '',
        outcome      : j['outcome'] as String? ?? 'open',
        amount       : _d(j['amount']),
        strokes      : j['strokes'] as int? ?? 0,
        strokeNote   : j['stroke_note'] as String? ?? '',
        handicapIndex: _d(j['handicap_index']),
        playingHandicap: j['playing_handicap'] as int?,
        bankerNet    : j['banker_net'] as int?,
        net          : j['net'] as int?,
        gross        : j['gross'] as int?,
      );

  bool get isTie  => outcome == 'tied';
  bool get isOpen => outcome == 'open';
  /// A doubled bet that paid nothing — shown, never omitted.
  bool get voided => isTie && stake > 0;
}

/// One hole of Banker.
///
/// There is deliberately no `bankerNet`: under strokes-off the banker holds a
/// different net in each of the three matches, so his single figure is his
/// GROSS and the three nets live on the three lines.
class BankerHoleState {
  final int     hole;
  final int?    par;
  /// The stroke index. Not decoration here — it is what decides who strokes
  /// in each of the three matches, so it belongs beside the par.
  final int?    strokeIndex;
  final bool    isPar3;
  final int?    bankerId;
  final int?    bankerGross;
  /// The playing handicap the banker is off. Shown on his row so a reader can
  /// check the differential himself — the strokes in each match are the gap
  /// between this and that opponent's, allocated by stroke index.
  final int?    bankerHandicap;
  final double? maxBet;
  final bool    locked;
  final bool    countered;
  final String  tieReason;
  /// The hole cap bit on this hole — every bet scaled so the whole hole fits
  /// under the group's ceiling.
  final bool    holeCapped;
  final List<BankerBetLine> lines;
  final double  bankerDelta;
  final bool    resolved;
  /// What this hole can still cost the banker at the multipliers standing —
  /// the only live worst case in the app, because it is the only place one
  /// exists. The birdie bonus is NOT in it: that is an outcome, not a
  /// multiplier standing on the hole.
  final double  exposure;
  /// The same figure with every outstanding bet taken at the banker's own
  /// maximum. Before all three numbers are in his exposure is a range, not a
  /// total.
  final double  exposureIfMax;
  /// Short names of the opponents who have not bet yet.
  final List<String> outstanding;
  /// Who was already cut off when this hole opened. He plays the floor with
  /// no multipliers and the counter goes past him — so the screen has to stop
  /// offering him a ladder and a double it will refuse.
  final List<int> cutOff;

  /// What this HOLE did to each golfer — the tray's left money column
  /// against the round's right one. The server's figure: the banker's is
  /// one number against three bets and an opponent's is signed from his own
  /// side, and a cut-off or a scaled hole changes which way they point.
  final Map<int, double> holeMoney;

  /// The low net on the hole, which is what decides the next bank. Null
  /// until it is resolved.
  final int? lowNet;

  const BankerHoleState({
    required this.hole, this.par, this.strokeIndex, required this.isPar3,
    this.bankerId,
    this.bankerGross, this.bankerHandicap, this.maxBet, required this.locked,
    required this.countered, required this.tieReason,
    this.holeCapped = false, required this.lines,
    required this.bankerDelta, required this.resolved, required this.exposure,
    required this.exposureIfMax, required this.outstanding,
    this.cutOff = const [],
    this.holeMoney = const {},
    this.lowNet,
  });

  factory BankerHoleState.fromJson(Map<String, dynamic> j) => BankerHoleState(
        hole       : j['hole'] as int,
        par        : j['par'] as int?,
        strokeIndex: j['stroke_index'] as int?,
        isPar3     : j['is_par_3'] as bool? ?? false,
        bankerId   : j['banker_id'] as int?,
        bankerGross: j['banker_gross'] as int?,
        bankerHandicap: j['banker_handicap'] as int?,
        maxBet     : j['max_bet'] == null ? null : _d(j['max_bet']),
        locked     : j['locked'] as bool? ?? false,
        countered  : j['countered'] as bool? ?? false,
        tieReason  : j['tie_reason'] as String? ?? '',
        holeCapped : j['hole_capped'] as bool? ?? false,
        lines      : ((j['lines'] as List?) ?? [])
            .map((e) => BankerBetLine.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        bankerDelta: _d(j['banker_delta']),
        resolved   : j['resolved'] as bool? ?? false,
        exposure   : _d(j['exposure']),
        exposureIfMax: _d(j['exposure_if_max']),
        outstanding: ((j['outstanding'] as List?) ?? [])
            .map((e) => '$e').toList(),
        cutOff: ((j['cut_off'] as List?) ?? []).map((e) => e as int).toList(),
        holeMoney: {
          for (final e in ((j['hole_money'] as Map?) ?? const {}).entries)
            int.parse('${e.key}'): _d(e.value),
        },
        lowNet: (j['low_net'] as num?)?.toInt(),
      );

  bool get betsIn => lines.isNotEmpty;
}

class BankerPlayerTotal {
  final int    playerId;
  final String name;
  final String shortName;
  /// Two numbers, not one — different games played by the same man, and a
  /// golfer can finish level having been wildly up in one and down in the
  /// other.
  final double banking;
  final double betting;
  final double total;
  final double handicapIndex;
  /// What he gets off the LOW golfer — the figure the screens show, so the
  /// strokes in a match are the difference between two of them.
  final int?   playingHandicap;
  /// Cut off by the house until next round — floor bets, no doubles, no bank.
  final bool   cutOff;
  final int?   cutOffHole;
  /// HIS OWN cap, because how much a man is willing to lose is his call and
  /// not a house rule. Null when he named no number.
  final double? lossCap;

  const BankerPlayerTotal({
    required this.playerId, required this.name, required this.shortName,
    required this.banking, required this.betting, required this.total,
    this.handicapIndex = 0, this.playingHandicap,
    this.cutOff = false, this.cutOffHole, this.lossCap,
  });

  factory BankerPlayerTotal.fromJson(Map<String, dynamic> j) =>
      BankerPlayerTotal(
        playerId : j['player_id'] as int,
        name     : j['name'] as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        handicapIndex: _d(j['handicap_index']),
        playingHandicap: j['playing_handicap'] as int?,
        cutOff   : j['cut_off'] as bool? ?? false,
        cutOffHole: j['cut_off_hole'] as int?,
        lossCap  : j['loss_cap'] == null ? null : _d(j['loss_cap']),
        banking  : _d(j['banking']),
        betting  : _d(j['betting']),
        total    : _d(j['total']),
      );
}

class BankerSwing {
  final int    hole;
  final double amount;
  final String banker;
  final double bankerDelta;
  /// The largest single move on the hole, and who made it. ONE named
  /// quantity — a column that silently alternates between the banker's net
  /// and one opponent's bet is unreadable, and ranking by the banker's own
  /// delta buries the hole where three tripled bets cancelled to nothing for
  /// him while the money moved around him.
  final String topName;
  final double topAmount;

  const BankerSwing({required this.hole, required this.amount,
                     required this.banker, required this.bankerDelta,
                     required this.topName, required this.topAmount});
  factory BankerSwing.fromJson(Map<String, dynamic> j) => BankerSwing(
        hole       : j['hole'] as int,
        amount     : _d(j['amount']),
        banker     : j['banker'] as String? ?? '',
        bankerDelta: _d(j['banker_delta']),
        topName    : j['top_name'] as String? ?? '',
        topAmount  : _d(j['top_amount']),
      );
}

class BankerRules {
  final bool playerDouble;
  final bool counter;
  final bool par3Triples;
  final bool birdieBonus;
  const BankerRules({required this.playerDouble, required this.counter,
                     required this.par3Triples, required this.birdieBonus});
  factory BankerRules.fromJson(Map<String, dynamic> j) => BankerRules(
        playerDouble: j['player_double'] as bool? ?? true,
        counter     : j['counter'] as bool? ?? true,
        par3Triples : j['par3_triples'] as bool? ?? true,
        birdieBonus : j['birdie_bonus'] as bool? ?? true,
      );
}

class BankerSummary {
  final String status;
  final String handicapMode;
  final int    netPercent;
  final double minBet;
  final double maxBet;
  final String rotationRule;
  final double? holeCap;

  final BankerRules rules;
  final List<Map<String, dynamic>> exposureLadder;
  final List<BankerPlayerTotal> players;
  final List<BankerHoleState>   holes;
  final int?   currentHole;
  final BankerHoleState? current;
  /// The hole whose tie for the bank the group still has to settle. While this
  /// is set the next hole does not open — a phone did not see who holed out
  /// first and must not pretend it did.
  final int?   awaitingTie;
  final List<Map<String, dynamic>> tieCandidates;
  /// Who takes the bank next when the low net was outright. Null while the
  /// hole is unfinished, and null on a tie — that case is asked about instead.
  final int?   nextBankerId;
  final String nextBankerName;
  final List<BankerSwing> biggestSwings;
  /// `{bankerId: {opponentId: {hole: signed strokes}}}` for EVERY golfer as
  /// banker, not only the one who currently is — a man choosing a bet needs
  /// the shots ahead of him, and in this game those depend on who is banking.
  /// Signed from the opponent's side: positive he receives, negative the
  /// banker does.
  final Map<String, dynamic> strokePlan;
  /// The shared `HoleGridScorecard` payload, so Banker draws the card every
  /// other game draws rather than a bespoke one that would drift from it.
  final List<Map<String, dynamic>> grid;
  final List<Map<String, dynamic>> gridPlayers;
  final List<Map<String, dynamic>> transfers;

  const BankerSummary({
    required this.status, required this.handicapMode, required this.netPercent,
    required this.minBet, required this.maxBet, required this.rotationRule,
    this.holeCap, required this.rules, required this.exposureLadder,
    required this.players, required this.holes, this.currentHole, this.current,
    this.awaitingTie, required this.tieCandidates, this.nextBankerId,
    this.nextBankerName = '', required this.biggestSwings,
    this.strokePlan = const {},
    this.grid = const [], this.gridPlayers = const [],
    required this.transfers,
  });

  factory BankerSummary.fromJson(Map<String, dynamic> j) => BankerSummary(
        status      : j['status'] as String? ?? 'in_progress',
        handicapMode: j['handicap_mode'] as String? ?? 'strokes_off',
        netPercent  : j['net_percent'] as int? ?? 100,
        minBet      : _d(j['min_bet']),
        maxBet      : _d(j['max_bet']),
        rotationRule: j['rotation_rule'] as String? ?? 'ask',
        holeCap     : j['hole_cap'] == null ? null : _d(j['hole_cap']),
        rules       : BankerRules.fromJson(
            ((j['rules'] as Map?) ?? {}).cast<String, dynamic>()),
        exposureLadder: ((j['exposure_ladder'] as List?) ?? [])
            .map((e) => (e as Map).cast<String, dynamic>()).toList(),
        players: ((j['players'] as List?) ?? [])
            .map((e) => BankerPlayerTotal.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        holes: ((j['holes'] as List?) ?? [])
            .map((e) => BankerHoleState.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        currentHole: j['current_hole'] as int?,
        current: j['current'] == null
            ? null
            : BankerHoleState.fromJson(
                (j['current'] as Map).cast<String, dynamic>()),
        awaitingTie: j['awaiting_tie'] as int?,
        tieCandidates: ((j['tie_candidates'] as List?) ?? [])
            .map((e) => (e as Map).cast<String, dynamic>()).toList(),
        nextBankerId  : j['next_banker_id'] as int?,
        nextBankerName: j['next_banker_name'] as String? ?? '',
        biggestSwings: ((j['biggest_swings'] as List?) ?? [])
            .map((e) => BankerSwing.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        strokePlan: ((j['stroke_plan'] as Map?) ?? {}).cast<String, dynamic>(),
        grid: ((j['grid'] as List?) ?? [])
            .map((e) => (e as Map).cast<String, dynamic>()).toList(),
        gridPlayers: ((j['grid_players'] as List?) ?? [])
            .map((e) => (e as Map).cast<String, dynamic>()).toList(),
        transfers: (((j['money'] as Map?) ?? {})['transfers'] as List? ?? [])
            .map((e) => (e as Map).cast<String, dynamic>()).toList(),
      );

  BankerPlayerTotal? totalFor(int playerId) {
    for (final p in players) {
      if (p.playerId == playerId) return p;
    }
    return null;
  }
}

// ---------------------------------------------------------------------------
// Banker settlement — the one game in the set whose debts really are pairwise
// ---------------------------------------------------------------------------

/// One golfer's number on the settle-up card.
class BankerNet {
  final int    playerId;
  final String name;
  final String shortName;
  final double banking;
  final double betting;
  final double total;
  final int    holesBanked;
  final bool   cutOff;

  const BankerNet({
    required this.playerId, required this.name, required this.shortName,
    required this.banking, required this.betting, required this.total,
    required this.holesBanked, this.cutOff = false,
  });

  factory BankerNet.fromJson(Map<String, dynamic> j) => BankerNet(
        playerId : j['player_id'] as int,
        name     : j['name'] as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        banking  : _d(j['banking']),
        betting  : _d(j['betting']),
        total    : _d(j['total']),
        holesBanked: j['holes_banked'] as int? ?? 0,
        cutOff   : j['cut_off'] as bool? ?? false,
      );
}

class BankerTransfer {
  final int    fromId;
  final int    toId;
  final String fromName;
  final String toName;
  final double amount;

  const BankerTransfer({
    required this.fromId, required this.toId, required this.fromName,
    required this.toName, required this.amount,
  });

  factory BankerTransfer.fromJson(Map<String, dynamic> j) => BankerTransfer(
        fromId  : j['from'] as int? ?? 0,
        toId    : j['to'] as int? ?? 0,
        fromName: j['from_name'] as String? ?? '',
        toName  : j['to_name'] as String? ?? '',
        amount  : _d(j['amount']),
      );
}

/// One bet on a hole the reader BANKED, signed from his side.
class BankerReceiptLine {
  final String name;
  final String chain;
  final String outcome;
  final double bet;
  final double stake;
  final double amount;
  final bool   birdie;

  const BankerReceiptLine({
    required this.name, required this.chain, required this.outcome,
    required this.bet, required this.stake, required this.amount,
    this.birdie = false,
  });

  factory BankerReceiptLine.fromJson(Map<String, dynamic> j) =>
      BankerReceiptLine(
        name   : j['name'] as String? ?? '',
        chain  : j['chain'] as String? ?? '',
        outcome: j['outcome'] as String? ?? 'open',
        bet    : _d(j['bet']),
        stake  : _d(j['stake']),
        amount : _d(j['amount']),
        birdie : j['birdie'] as bool? ?? false,
      );
}

/// A hole he banked — three bets at once, which is where the money and the
/// arguments live, so it gets a line of its own.
class BankerBankedHole {
  final int     hole;
  final int?    par;
  final bool    isPar3;
  final double? maxBet;
  final bool    countered;
  final double  delta;
  /// The three results in one sentence, already composed server-side so the
  /// screen and the text export cannot drift apart.
  final String  detail;
  final List<BankerReceiptLine> lines;

  const BankerBankedHole({
    required this.hole, this.par, required this.isPar3, this.maxBet,
    required this.countered, required this.delta, required this.detail,
    required this.lines,
  });

  factory BankerBankedHole.fromJson(Map<String, dynamic> j) => BankerBankedHole(
        hole     : j['hole'] as int? ?? 0,
        par      : j['par'] as int?,
        isPar3   : j['is_par_3'] as bool? ?? false,
        maxBet   : j['max_bet'] == null ? null : _d(j['max_bet']),
        countered: j['countered'] as bool? ?? false,
        delta    : _d(j['delta']),
        detail   : j['detail'] as String? ?? '',
        lines    : ((j['lines'] as List?) ?? [])
            .map((e) => BankerReceiptLine.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
      );
}

/// The holes he merely PLAYED, grouped by whose bank he was betting into.
class BankerByBank {
  final int    bankerId;
  final String banker;
  final String bankerName;
  final double subtotal;
  final String note;
  final List<Map<String, dynamic>> holes;

  const BankerByBank({
    required this.bankerId, required this.banker, required this.bankerName,
    required this.subtotal, required this.note, required this.holes,
  });

  factory BankerByBank.fromJson(Map<String, dynamic> j) => BankerByBank(
        bankerId  : j['banker_id'] as int? ?? 0,
        banker    : j['banker'] as String? ?? '',
        bankerName: j['banker_name'] as String? ?? '',
        subtotal  : _d(j['subtotal']),
        note      : j['note'] as String? ?? '',
        holes     : ((j['holes'] as List?) ?? [])
            .map((e) => (e as Map).cast<String, dynamic>()).toList(),
      );
}

class BankerReceipt {
  final int    playerId;
  final String name;
  final String shortName;
  final double banking;
  final double betting;
  final double total;
  final double? handicapIndex;
  final String owedLine;
  final int    holesBanked;
  final int    holesPlayed;
  final int    betsFaced;
  final double? lossCap;
  final bool   cutOff;
  final int?   cutOffHole;
  final List<BankerBankedHole> banked;
  final List<BankerByBank>     byBank;
  final String text;

  const BankerReceipt({
    required this.playerId, required this.name, required this.shortName,
    required this.banking, required this.betting, required this.total,
    this.handicapIndex,
    required this.owedLine, required this.holesBanked,
    required this.holesPlayed, required this.betsFaced, this.lossCap,
    this.cutOff = false, this.cutOffHole,
    required this.banked, required this.byBank, required this.text,
  });

  factory BankerReceipt.fromJson(Map<String, dynamic> j) => BankerReceipt(
        playerId : j['player_id'] as int,
        name     : j['name'] as String? ?? '',
        shortName: j['short_name'] as String? ?? '',
        banking  : _d(j['banking']),
        betting  : _d(j['betting']),
        total    : _d(j['total']),
        handicapIndex: j['handicap_index'] == null
            ? null : _d(j['handicap_index']),
        owedLine : j['owed_line'] as String? ?? '',
        holesBanked: j['holes_banked'] as int? ?? 0,
        holesPlayed: j['holes_played'] as int? ?? 0,
        betsFaced  : j['bets_faced'] as int? ?? 0,
        lossCap  : j['loss_cap'] == null ? null : _d(j['loss_cap']),
        cutOff   : j['cut_off'] as bool? ?? false,
        cutOffHole: j['cut_off_hole'] as int?,
        banked   : ((j['banked'] as List?) ?? [])
            .map((e) => BankerBankedHole.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        byBank   : ((j['by_bank'] as List?) ?? [])
            .map((e) => BankerByBank.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        text     : j['text'] as String? ?? '',
      );
}

class BankerSettlement {
  final String status;
  final double minBet;
  final double maxBet;
  final String handicapMode;
  final String headline;
  final List<BankerNet>      players;
  final List<BankerTransfer> transfers;
  final List<BankerReceipt>  receipts;
  /// Four numbers summing to zero is the whole assertion. If they ever did
  /// not, nothing below them is worth showing.
  final bool   balances;
  final int    betCount;
  final String groupText;

  const BankerSettlement({
    required this.status, required this.minBet, required this.maxBet,
    required this.handicapMode, required this.headline,
    required this.players, required this.transfers, required this.receipts,
    required this.balances, required this.betCount, required this.groupText,
  });

  factory BankerSettlement.fromJson(Map<String, dynamic> j) => BankerSettlement(
        status      : j['status'] as String? ?? 'in_progress',
        minBet      : _d(j['min_bet']),
        maxBet      : _d(j['max_bet']),
        handicapMode: j['handicap_mode'] as String? ?? 'strokes_off',
        headline    : j['headline'] as String? ?? '',
        players: ((j['players'] as List?) ?? [])
            .map((e) => BankerNet.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        transfers: ((j['transfers'] as List?) ?? [])
            .map((e) => BankerTransfer.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        receipts: ((j['receipts'] as List?) ?? [])
            .map((e) => BankerReceipt.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        balances : j['balances'] == true,
        betCount : j['bet_count'] as int? ?? 0,
        groupText: j['group_text'] as String? ?? '',
      );
}

double _d(dynamic v) =>
    v == null ? 0.0 : (v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0);

// ---------------------------------------------------------------------------
// Dream Round — the best score on every hole number, across every round
// ---------------------------------------------------------------------------

/// One round's place in the event, as the Dream Round card labels it.
class DreamRoundRound {
  final int    index;
  final String label;        // `R1`
  final String course;
  /// The one-letter suffix beside the label (`R1 N`). **Empty for every round
  /// when any two courses share an initial** — the server drops the scheme for
  /// the whole card rather than lettering one row and blanking four, which
  /// reads as a rendering fault. Five Bandon courses are all `B`.
  final String courseInitial;
  final String date;
  final int?   par;
  final bool   isComplete;

  const DreamRoundRound({
    required this.index, required this.label, required this.course,
    required this.courseInitial, required this.date,
    required this.par, required this.isComplete,
  });

  factory DreamRoundRound.fromJson(Map<String, dynamic> j) => DreamRoundRound(
        index        : j['index'] as int? ?? 0,
        label        : j['label'] as String? ?? '',
        course       : j['course'] as String? ?? '',
        courseInitial: j['course_initial'] as String? ?? '',
        date         : j['date'] as String? ?? '',
        par          : (j['par'] as num?)?.toInt(),
        isComplete   : j['is_complete'] as bool? ?? false,
      );
}

/// One golfer's row on the board.
class DreamRoundStanding {
  final int     playerId;
  final String  playerName;
  final int     rank;
  final bool    tied;
  /// The card against par. Null before the golfer has posted a single hole —
  /// which is NOT zero, and is why he ranks last rather than leading.
  final int?    total;
  final int     holesKept;
  final double? payout;
  final bool    excluded;

  /// Every hole number covered by at least one round.
  ///
  /// **A card with a gap ranks below every whole one and cannot be paid**
  /// (ruled 26 Sep 2026): missing holes add nothing to the total, so without
  /// it a golfer who played one round of three competes on ten holes against a
  /// full card's fifty-four. Defaults TRUE so an older server — which sends
  /// neither this nor [cardHoles] — behaves exactly as it did.
  final bool    cardComplete;

  /// How many holes a whole card has. 18, and sent rather than assumed so the
  /// row's `10 of 18` is the server's own arithmetic.
  final int     cardHoles;

  const DreamRoundStanding({
    required this.playerId, required this.playerName, required this.rank,
    required this.tied, required this.total, required this.holesKept,
    required this.payout, required this.excluded,
    this.cardComplete = true, this.cardHoles = 18,
  });

  factory DreamRoundStanding.fromJson(Map<String, dynamic> j) => DreamRoundStanding(
        playerId  : j['player_id'] as int,
        playerName: j['player_name'] as String? ?? '',
        rank      : (j['rank'] as num?)?.toInt() ?? 0,
        tied      : j['tied'] as bool? ?? false,
        total     : (j['total'] as num?)?.toInt(),
        holesKept : (j['holes_kept'] as num?)?.toInt() ?? 0,
        payout    : (j['payout'] as num?)?.toDouble(),
        excluded  : j['excluded'] as bool? ?? false,
        cardComplete: j['card_complete'] as bool? ?? true,
        cardHoles   : (j['card_holes'] as num?)?.toInt() ?? 18,
      );

  /// `1` / `T2` — the position as the board prints it.
  String get positionLabel => tied ? 'T$rank' : '$rank';
}

/// One hole of one round, inside a golfer's card.
class DreamRoundCell {
  final int  gross;
  final int  par;
  /// Strokes that round gave on this hole. Always 0 in the gross pool.
  final int  strokes;
  final int  toPar;
  /// This is the score the Dream Round kept for that hole number.
  final bool kept;

  const DreamRoundCell({
    required this.gross, required this.par, required this.strokes,
    required this.toPar, required this.kept,
  });

  factory DreamRoundCell.fromJson(Map<String, dynamic> j) => DreamRoundCell(
        gross  : (j['gross'] as num?)?.toInt() ?? 0,
        par    : (j['par'] as num?)?.toInt() ?? 0,
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        toPar  : (j['to_par'] as num?)?.toInt() ?? 0,
        kept   : j['kept'] as bool? ?? false,
      );
}

/// One round's row inside the card.
class DreamRoundCardRound {
  final String label;
  final String courseInitial;
  final Map<int, DreamRoundCell> holes;

  const DreamRoundCardRound({
    required this.label, required this.courseInitial, required this.holes,
  });

  factory DreamRoundCardRound.fromJson(Map<String, dynamic> j) =>
      DreamRoundCardRound(
        label        : j['label'] as String? ?? '',
        courseInitial: j['course_initial'] as String? ?? '',
        holes        : {
          for (final e in (j['holes'] as Map? ?? const {}).entries)
            int.parse(e.key.toString()):
                DreamRoundCell.fromJson(Map<String, dynamic>.from(e.value as Map)),
        },
      );
}

/// The grid a row opens into — every round, and the kept score per hole.
class DreamRoundCard {
  final List<DreamRoundCardRound> rounds;
  /// Kept to-par per hole number. A hole nobody has played is absent, not 0.
  final Map<int, int> best;

  const DreamRoundCard({required this.rounds, required this.best});

  factory DreamRoundCard.fromJson(Map<String, dynamic> j) => DreamRoundCard(
        rounds: (j['rounds'] as List? ?? const [])
            .map((r) =>
                DreamRoundCardRound.fromJson(Map<String, dynamic>.from(r as Map)))
            .toList(),
        best: {
          for (final e in (j['best'] as Map? ?? const {}).entries)
            int.parse(e.key.toString()): (e.value as num).toInt(),
        },
      );
}

/// One pool — gross or net. They are separate competitions with separate
/// money, not two columns of one game.
class DreamRoundPool {
  final double entryFee;
  final double pool;
  final List<Map<String, dynamic>> payouts;
  final List<DreamRoundStanding> standings;
  final Map<int, DreamRoundCard> cards;

  const DreamRoundPool({
    required this.entryFee, required this.pool, required this.payouts,
    required this.standings, required this.cards,
  });

  factory DreamRoundPool.fromJson(Map<String, dynamic> j) => DreamRoundPool(
        entryFee : (j['entry_fee'] as num?)?.toDouble() ?? 0,
        pool     : (j['pool'] as num?)?.toDouble() ?? 0,
        payouts  : (j['payouts'] as List? ?? const [])
            .map((p) => Map<String, dynamic>.from(p as Map))
            .toList(),
        standings: (j['standings'] as List? ?? const [])
            .map((r) =>
                DreamRoundStanding.fromJson(Map<String, dynamic>.from(r as Map)))
            .toList(),
        cards: {
          for (final e in (j['cards'] as Map? ?? const {}).entries)
            int.parse(e.key.toString()):
                DreamRoundCard.fromJson(Map<String, dynamic>.from(e.value as Map)),
        },
      );
}

/// `{'1': 4, …}` → `{1: 4}`, dropping anything the server left null.
Map<int, int> _holeMap(dynamic raw) => {
      for (final e in (raw as Map? ?? const {}).entries)
        if (e.value != null) int.parse(e.key.toString()): (e.value as num).toInt(),
    };

class DreamRoundSummary {
  /// Which pools are being played, in display order. **A pool that is off is
  /// absent from [gross]/[net] entirely**, so an empty board cannot be
  /// mistaken for a real one.
  final List<String> pools;
  final List<DreamRoundRound> rounds;
  final int nRounds;
  final int nCourses;
  /// `[{key, course}]` — what the card header spells out. Keyed on the initial
  /// when the scheme holds, on the round label when it does not.
  final List<Map<String, String>> courseLegend;
  /// `R3 live` while any round is open; empty once the event closes.
  final String liveLabel;
  final bool isFinal;

  /// Par and stroke index by hole — **sent only when the whole event is on ONE
  /// course**, and empty otherwise. That is what takes the card's `Par` and
  /// `Index` bands off on a mixed-course event: two courses mean two pars on
  /// the same hole number, so one row of either would be wrong for half the
  /// card, and the score notation carries par there instead.
  final Map<int, int> par;
  final Map<int, int> strokeIndex;

  final DreamRoundPool? gross;
  final DreamRoundPool? net;

  /// The TD has not set the pools yet. The board still draws — a game with no
  /// board is how he finds the setup.
  final bool available;
  final String unavailableReason;

  const DreamRoundSummary({
    required this.pools, required this.rounds, required this.nRounds,
    required this.nCourses, required this.courseLegend,
    required this.liveLabel, required this.isFinal,
    this.par = const {}, this.strokeIndex = const {},
    this.gross, this.net,
    this.available = true, this.unavailableReason = '',
  });

  bool get isConfigured => pools.isNotEmpty;

  DreamRoundPool? poolNamed(String name) => name == 'net' ? net : gross;

  factory DreamRoundSummary.fromJson(Map<String, dynamic> j) => DreamRoundSummary(
        pools : (j['pools'] as List? ?? const []).cast<String>(),
        rounds: (j['rounds'] as List? ?? const [])
            .map((r) =>
                DreamRoundRound.fromJson(Map<String, dynamic>.from(r as Map)))
            .toList(),
        nRounds : (j['n_rounds'] as num?)?.toInt() ?? 0,
        nCourses: (j['n_courses'] as num?)?.toInt() ?? 0,
        courseLegend: (j['course_legend'] as List? ?? const [])
            .map((e) => Map<String, String>.from(
                (e as Map).map((k, v) => MapEntry('$k', '$v'))))
            .toList(),
        liveLabel: j['live_label'] as String? ?? '',
        isFinal  : j['is_final'] as bool? ?? false,
        par: _holeMap(j['par']),
        strokeIndex: _holeMap(j['stroke_index']),
        available: j['available'] as bool? ?? true,
        unavailableReason: j['unavailable_reason'] as String? ?? '',
        gross: j['gross'] == null
            ? null
            : DreamRoundPool.fromJson(Map<String, dynamic>.from(j['gross'] as Map)),
        net: j['net'] == null
            ? null
            : DreamRoundPool.fromJson(Map<String, dynamic>.from(j['net'] as Map)),
      );
}

// ---------------------------------------------------------------------------
// 40 Balls — the group picks how many of its nets count, hole by hole
// ---------------------------------------------------------------------------

/// One hole of one group's card.
class FortyBallsHole {
  final int  hole;
  final int? par;
  /// What the group spent. Null until it has picked.
  final int? count;
  /// The app filled this in because the group had no choice left — drawn amber,
  /// so a run of 4s reads as arithmetic rather than as a decision.
  final bool appSet;
  /// Sum of the counted scores − count × par. Null until picked.
  final int? result;
  final List<int> countedIds;
  /// Net (or gross, per the round's setting) by player id, already capped.
  /// These are the numbers the group CHOSE between.
  final Map<int, int> scores;
  /// The gross the golfer actually made, and the strokes that came off it —
  /// what the standard scorecard DRAWS.
  final Map<int, int> gross;
  final Map<int, int> strokes;
  final int? strokeIndex;

  const FortyBallsHole({
    required this.hole, required this.par, required this.count,
    required this.appSet, required this.result, required this.countedIds,
    required this.scores,
    this.gross = const {}, this.strokes = const {}, this.strokeIndex,
  });

  static Map<int, int> _intMap(dynamic raw) => {
        for (final e in (raw as Map? ?? const {}).entries)
          int.parse(e.key.toString()): (e.value as num).toInt(),
      };

  factory FortyBallsHole.fromJson(Map<String, dynamic> j) => FortyBallsHole(
        hole   : (j['hole'] as num).toInt(),
        par    : (j['par'] as num?)?.toInt(),
        count  : (j['count'] as num?)?.toInt(),
        appSet : j['app_set'] as bool? ?? false,
        result : (j['result'] as num?)?.toInt(),
        countedIds: ((j['counted_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt()).toList(),
        scores : _intMap(j['scores']),
        gross  : _intMap(j['gross']),
        strokes: _intMap(j['strokes']),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
      );
}

/// One group on the board, and the card its row opens.
class FortyBallsGroup {
  final int foursomeId;
  final int groupNumber;
  final int groupSize;
  final int budget;
  final int spent;
  final int left;
  /// Balls the group can still leave out over the holes it has left.
  final int slack;
  final int total;
  /// `4/3` on a threesome, null on a foursome. Ranking only — the per-hole
  /// figures on the card stay raw.
  final String? factor;
  /// The figure the board sorts on. **Null when the group is out**: a total
  /// built from a budget that cannot come out is not a result.
  final double? rankingTotal;
  /// Out of 40 Balls — enough golfers dropped that the holes left cannot
  /// absorb the balls still owed. Its scores still count for the championship.
  final bool dq;
  final int? rank;
  final bool tied;
  final double payout;
  final double perPersonPayout;
  final int splitWays;
  /// Balls the holes it has left can absorb between them. Below [left] is the
  /// DQ — the server decides it, this is what says by how much.
  final int capacity;
  /// Holes with no count yet.
  final int holesLeft;
  /// Holes the group has PLAYED, counted along its own play order — which is
  /// NOT `18 - holesLeft`: a hole can be fully scored and still have no count
  /// committed, so the budget's "pending" and a golfer's "thru" are two
  /// different questions. Null before the group starts.
  final int? thru;
  final List<FortyBallsHole> holes;
  final List<int> holesInPlay;
  /// The group's golfers, in roster order — `{player_id, short_name, name}`.
  /// **The card names its own rows**: the board's one caller passed no roster
  /// and every label drew empty.
  final List<Map<String, dynamic>> players;

  const FortyBallsGroup({
    required this.foursomeId, required this.groupNumber,
    required this.groupSize, required this.budget, required this.spent,
    required this.left, required this.slack, required this.total,
    required this.factor, required this.rankingTotal, required this.dq,
    required this.rank, required this.tied, required this.payout,
    required this.perPersonPayout, required this.splitWays,
    required this.capacity, required this.holesLeft, this.thru,
    required this.holes, required this.holesInPlay,
    this.players = const [],
  });

  bool get isFinished => left == 0 && !dq;

  factory FortyBallsGroup.fromJson(Map<String, dynamic> j) => FortyBallsGroup(
        foursomeId : (j['foursome_id'] as num).toInt(),
        groupNumber: (j['group_number'] as num?)?.toInt() ?? 0,
        groupSize  : (j['group_size'] as num?)?.toInt() ?? 0,
        budget     : (j['budget'] as num?)?.toInt() ?? 0,
        spent      : (j['spent'] as num?)?.toInt() ?? 0,
        left       : (j['left'] as num?)?.toInt() ?? 0,
        slack      : (j['slack'] as num?)?.toInt() ?? 0,
        total      : (j['total'] as num?)?.toInt() ?? 0,
        factor     : j['factor'] as String?,
        rankingTotal: (j['ranking_total'] as num?)?.toDouble(),
        dq         : j['dq'] as bool? ?? false,
        rank       : (j['rank'] as num?)?.toInt(),
        tied       : j['tied'] as bool? ?? false,
        payout     : (j['payout'] as num?)?.toDouble() ?? 0,
        perPersonPayout: (j['per_person_payout'] as num?)?.toDouble() ?? 0,
        splitWays  : (j['split_ways'] as num?)?.toInt() ?? 1,
        capacity   : (j['capacity'] as num?)?.toInt() ?? 0,
        holesLeft  : (j['holes_left'] as num?)?.toInt() ?? 0,
        thru       : (j['thru'] as num?)?.toInt(),
        holes      : ((j['holes'] as List?) ?? const [])
            .map((h) => FortyBallsHole.fromJson(
                Map<String, dynamic>.from(h as Map)))
            .toList(),
        holesInPlay: ((j['holes_in_play'] as List?) ?? const [])
            .map((e) => (e as num).toInt()).toList(),
        players    : ((j['players'] as List?) ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList(),
      );
}

class FortyBallsSummary {
  final String handicapMode;
  final int    netPercent;
  final bool   netMaxDoubleBogey;
  final double entryFee;
  final double pool;
  final List<Map<String, dynamic>> payouts;
  final int    nGroups;
  /// Every group in the ROUND, which on a sparse pool is more than [nGroups].
  /// Zero from a server that predates it, which is what [sparse] falls back
  /// on rather than inferring a narrowing from a missing field.
  final int    nFieldGroups;
  /// 40 Balls is being played by a SUBSET of the round's groups — a side game
  /// between four of a sixty-player event's fifteen.
  final bool   sparse;
  final List<FortyBallsGroup> results;

  const FortyBallsSummary({
    required this.handicapMode, required this.netPercent,
    required this.netMaxDoubleBogey, required this.entryFee,
    required this.pool, required this.payouts, required this.nGroups,
    this.nFieldGroups = 0, this.sparse = false,
    required this.results,
  });

  factory FortyBallsSummary.fromJson(Map<String, dynamic> j) =>
      FortyBallsSummary(
        handicapMode: j['handicap_mode'] as String? ?? 'net',
        netPercent  : (j['net_percent'] as num?)?.toInt() ?? 100,
        netMaxDoubleBogey: j['net_max_double_bogey'] as bool? ?? true,
        entryFee    : (j['entry_fee'] as num?)?.toDouble() ?? 0,
        pool        : (j['pool'] as num?)?.toDouble() ?? 0,
        payouts     : ((j['payouts'] as List?) ?? const [])
            .map((p) => Map<String, dynamic>.from(p as Map)).toList(),
        nGroups     : (j['n_groups'] as num?)?.toInt() ?? 0,
        nFieldGroups: (j['n_field_groups'] as num?)?.toInt() ?? 0,
        sparse      : j['sparse'] as bool? ?? false,
        results     : ((j['results'] as List?) ?? const [])
            .map((r) => FortyBallsGroup.fromJson(
                Map<String, dynamic>.from(r as Map)))
            .toList(),
      );
}

/// The picker's state for one hole.
class FortyBallsPickerState {
  final int  hole;
  final int  groupSize;
  /// How many golfers can put a ball on THIS hole — the ceiling. Below
  /// [groupSize] once somebody has withdrawn.
  final int  activeHere;
  final int  budget;
  final int  spent;
  final int  left;
  final int  holesAfter;
  /// Balls the remaining holes can absorb between them.
  final int  capacity;
  final int  lo;
  final int  hi;
  /// The budget can no longer come out — the group is out of 40 Balls.
  final bool dq;
  final int? count;
  final bool appSet;
  /// Balls the group can still leave out over the holes it has left, THIS ONE
  /// INCLUDED — the position before the hole, like [left] and [capacity].
  final int  slack;
  /// The group's running net to par — the Status box's headline. Settled
  /// holes only, which is `group_card`'s rule and not a second reading of it.
  final int  net;
  final bool canPick;
  /// A later hole already has scores — the group has moved on and this one's
  /// count is settled.
  final bool locked;
  final bool scoresIn;
  /// What the client needs to work the nets out LOCALLY, before the hole is
  /// posted — the same three settings the server applies.
  final String handicapMode;
  final int    netPercent;
  final bool   cap;
  final int? par;
  final Map<int, int> nets;

  const FortyBallsPickerState({
    required this.hole, required this.groupSize, required this.activeHere,
    required this.budget, required this.spent, required this.left,
    required this.holesAfter, required this.capacity, required this.lo,
    required this.hi, required this.dq, required this.count,
    required this.appSet, required this.slack, this.net = 0,
    required this.canPick, required this.scoresIn, required this.par,
    required this.nets,
    this.locked = false, this.handicapMode = 'net', this.netPercent = 100,
    this.cap = true,
  });

  /// No choice left and every remaining ball must count.
  bool get noSlack => lo == hi && hi > 0;

  /// The budget is gone; scores still go in for the championship.
  bool get spentOut => lo == 0 && hi == 0 && left == 0;

  factory FortyBallsPickerState.fromJson(Map<String, dynamic> j) =>
      FortyBallsPickerState(
        hole      : (j['hole'] as num).toInt(),
        groupSize : (j['group_size'] as num?)?.toInt() ?? 0,
        activeHere: (j['active_here'] as num?)?.toInt() ?? 0,
        budget    : (j['budget'] as num?)?.toInt() ?? 0,
        spent     : (j['spent'] as num?)?.toInt() ?? 0,
        left      : (j['left'] as num?)?.toInt() ?? 0,
        holesAfter: (j['holes_after'] as num?)?.toInt() ?? 0,
        capacity  : (j['capacity'] as num?)?.toInt() ?? 0,
        lo        : (j['lo'] as num?)?.toInt() ?? 0,
        hi        : (j['hi'] as num?)?.toInt() ?? 0,
        dq        : j['dq'] as bool? ?? false,
        count     : (j['count'] as num?)?.toInt(),
        appSet    : j['app_set'] as bool? ?? false,
        slack     : (j['slack'] as num?)?.toInt() ?? 0,
        net       : (j['net']   as num?)?.toInt() ?? 0,
        canPick   : j['can_pick'] as bool? ?? false,
        locked    : j['locked'] as bool? ?? false,
        scoresIn  : j['scores_in'] as bool? ?? false,
        handicapMode: j['handicap_mode'] as String? ?? 'net',
        netPercent: (j['net_percent'] as num?)?.toInt() ?? 100,
        cap       : j['cap'] as bool? ?? true,
        par       : (j['par'] as num?)?.toInt(),
        nets      : {
          for (final e in (j['nets'] as Map? ?? const {}).entries)
            int.parse(e.key.toString()): (e.value as num).toInt(),
        },
      );
}

/// What the count endpoint returns: the picker's state and the group's card.
class FortyBallsHoleState {
  final FortyBallsPickerState? state;
  final FortyBallsGroup card;

  const FortyBallsHoleState({required this.state, required this.card});

  factory FortyBallsHoleState.fromJson(Map<String, dynamic> j) =>
      FortyBallsHoleState(
        state: j['state'] == null
            ? null
            : FortyBallsPickerState.fromJson(
                Map<String, dynamic>.from(j['state'] as Map)),
        card: FortyBallsGroup.fromJson(
            Map<String, dynamic>.from(j['card'] as Map? ?? const {})),
      );
}

/// When this account's roster last came from Golf Genius.
///
/// `synced` false is a real answer, not an error: a roster that has never
/// been imported draws nothing rather than an empty date.
class RosterLastImport {
  final bool     synced;
  final DateTime? when;
  final int?     runNumber;
  final String   filename;
  final int      created;
  final int      updated;
  final String   by;

  const RosterLastImport({
    required this.synced,
    this.when,
    this.runNumber,
    this.filename = '',
    this.created  = 0,
    this.updated  = 0,
    this.by       = '',
  });

  factory RosterLastImport.fromJson(Map<String, dynamic> j) => RosterLastImport(
        synced   : j['synced'] == true,
        when     : j['when'] == null
                     ? null
                     : DateTime.tryParse(j['when'] as String)?.toLocal(),
        runNumber: j['run_number'] as int?,
        filename : (j['filename'] as String?) ?? '',
        created  : (j['created'] as int?) ?? 0,
        updated  : (j['updated'] as int?) ?? 0,
        by       : (j['by'] as String?) ?? '',
      );

  /// `2 added, 72 updated`, or `nothing changed` -- a run that matched
  /// everybody and moved nothing is a real outcome and worth saying, since
  /// otherwise it reads as a failed import.
  String get changeSummary {
    final parts = <String>[
      if (created > 0) '$created added',
      if (updated > 0) '$updated updated',
    ];
    return parts.isEmpty ? 'nothing changed' : parts.join(', ');
  }
}

/// A tee that could be the handicap basis for a round.
class BasisTeeOption {
  final int    teeId;
  final String teeName;
  final String sex;
  final int    par;
  final double courseRating;
  final int    slope;

  const BasisTeeOption({
    required this.teeId, required this.teeName, required this.sex,
    required this.par, required this.courseRating, required this.slope,
  });

  factory BasisTeeOption.fromJson(Map<String, dynamic> j) => BasisTeeOption(
        teeId: (j['tee_id'] as num?)?.toInt() ?? 0,
        teeName: (j['tee_name'] as String?) ?? '',
        sex: (j['sex'] as String?) ?? '',
        par: (j['par'] as num?)?.toInt() ?? 0,
        courseRating: double.tryParse('${j['course_rating']}') ?? 0,
        slope: (j['slope'] as num?)?.toInt() ?? 0,
      );

  /// `White (M) · par 70 · 69.0` — the rating is the number the basis
  /// actually contributes, so it is shown rather than left implicit.
  String get label {
    final who = sex == 'M' ? 'M' : sex == 'W' ? 'W' : '';
    return '$teeName${who.isEmpty ? '' : ' ($who)'} · par $par · $courseRating';
  }
}

/// Which tee a round's handicaps are measured from, and where that came from.
class RoundHandicapBasis {
  final BasisTeeOption?      basis;

  /// `round`, `tournament`, `course`, or null when nothing is set. Shown
  /// because "why is this the basis" is what a TD asks when the number
  /// surprises him.
  final String?              source;
  final String               courseName;
  final List<BasisTeeOption> candidates;

  /// Somebody has teed off. The basis decides how every hole is netted, so
  /// moving it now would rewrite played holes.
  final bool                 locked;

  const RoundHandicapBasis({
    this.basis, this.source, this.courseName = '',
    this.candidates = const [], this.locked = false,
  });

  factory RoundHandicapBasis.fromJson(Map<String, dynamic> j) =>
      RoundHandicapBasis(
        basis: j['basis'] == null
            ? null
            : BasisTeeOption.fromJson(j['basis'] as Map<String, dynamic>),
        source: j['source'] as String?,
        courseName: (j['course_name'] as String?) ?? '',
        candidates: ((j['candidates'] as List?) ?? const [])
            .map((e) => BasisTeeOption.fromJson(e as Map<String, dynamic>))
            .toList(),
        locked: j['locked'] == true,
      );

  /// What to say under the picker. Null source means the shipped rule, and
  /// it is named rather than left blank so "no basis" reads as a choice.
  String get explanation {
    switch (source) {
      case 'round':      return 'Set for this round.';
      case 'tournament': return 'From the tournament.';
      case 'course':     return 'Remembered for $courseName.';
      default:
        return 'Handicaps are measured from the lowest par in each group, '
               'so the same golfer can play off a different number '
               'depending on the draw.';
    }
  }
}

/// The hits from a course search, and whether the course database answered.
class CourseSearchResult {
  final List<CourseHit> hits;

  /// The upstream search could not be reached, so `hits` are the account's
  /// own courses and the shared catalog only.
  final bool localOnly;

  const CourseSearchResult({this.hits = const [], this.localOnly = false});
}

// ---------------------------------------------------------------------------
// Sixes — one hole's score-entry card
// ---------------------------------------------------------------------------

/// A side of the match being played, as the hole card names it.
class SixesSide {
  final List<int> playerIds;
  final List<String> names;

  /// `Paul & Sam` — the server joins it, so the two surfaces that draw a side
  /// cannot punctuate it differently.
  final String short;

  const SixesSide({
    required this.playerIds,
    required this.names,
    required this.short,
  });

  bool get isSet => playerIds.isNotEmpty;

  factory SixesSide.fromJson(Map<String, dynamic> j) => SixesSide(
        playerIds: ((j['player_ids'] as List?) ?? const [])
            .map((e) => e as int)
            .toList(),
        names: ((j['names'] as List?) ?? const [])
            .map((e) => '$e')
            .toList(),
        short: (j['short'] as String?) ?? '',
      );
}

/// One golfer's row on the hole.
class SixesHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final int courseHandicap;

  /// 1, 2, or null while the match has no sides.
  final int? team;
  final int strokes;
  final int? gross;
  final int? net;

  /// His net is his side's counting ball. Set on BOTH when they tie, and only
  /// once every golfer is in — see the server.
  final bool isBest;

  const SixesHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.courseHandicap,
    required this.team,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.isBest,
  });

  factory SixesHolePlayer.fromJson(Map<String, dynamic> j) => SixesHolePlayer(
        playerId: j['player_id'] as int,
        name: (j['name'] as String?) ?? '',
        short: (j['short'] as String?) ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt() ?? 0,
        team: (j['team'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        isBest: j['is_best'] as bool? ?? false,
      );
}

/// What the hole did to the match.
class SixesHoleOutcome {
  /// `T1`, `T2` or `Halved`.
  final String winner;
  final int? t1Net;
  final int? t2Net;

  /// The match standing after this hole, from the side-1 point of view.
  final int upAfter;
  final int leftAfter;
  final bool closed;

  /// `3&2`, written by the server because a close-out notation is a rule.
  final String? marginText;

  const SixesHoleOutcome({
    required this.winner,
    required this.t1Net,
    required this.t2Net,
    required this.upAfter,
    required this.leftAfter,
    required this.closed,
    required this.marginText,
  });

  bool get halved => winner == 'Halved';
  /// The side that won the hole: 1, 2, or null when it was halved.
  int? get winningSide => winner == 'T1' ? 1 : winner == 'T2' ? 2 : null;
  /// The side that leads the match after it: 1, 2, or null at all square.
  int? get leadingSide => upAfter > 0 ? 1 : upAfter < 0 ? 2 : null;

  factory SixesHoleOutcome.fromJson(Map<String, dynamic> j) => SixesHoleOutcome(
        winner: (j['winner'] as String?) ?? 'Halved',
        t1Net: (j['t1_net'] as num?)?.toInt(),
        t2Net: (j['t2_net'] as num?)?.toInt(),
        upAfter: (j['up_after'] as num?)?.toInt() ?? 0,
        leftAfter: (j['left_after'] as num?)?.toInt() ?? 0,
        closed: j['closed'] as bool? ?? false,
        marginText: j['margin_text'] as String?,
      );
}

/// The pairing that takes over, offered only once this match is decided.
class SixesNextMatch {
  final int number;
  final int? startHole;
  final bool teamsSet;
  final bool isExtra;
  final SixesSide team1;
  final SixesSide team2;

  const SixesNextMatch({
    required this.number,
    required this.startHole,
    required this.teamsSet,
    required this.isExtra,
    required this.team1,
    required this.team2,
  });

  factory SixesNextMatch.fromJson(Map<String, dynamic> j) => SixesNextMatch(
        number: (j['number'] as num?)?.toInt() ?? 0,
        startHole: (j['start_hole'] as num?)?.toInt(),
        teamsSet: j['teams_set'] as bool? ?? false,
        isExtra: j['is_extra'] as bool? ?? false,
        team1: SixesSide.fromJson(
            (j['team1'] as Map?)?.cast<String, dynamic>() ?? const {}),
        team2: SixesSide.fromJson(
            (j['team2'] as Map?)?.cast<String, dynamic>() ?? const {}),
      );
}

/// The match this hole belongs to.
class SixesMatchInfo {
  final int number;
  final int startHole;
  final int endHole;
  final bool isExtra;
  final bool teamsSet;
  final SixesSide team1;
  final SixesSide team2;

  /// Standing BEFORE this hole, side 1's point of view.
  final int upBefore;

  /// Holes of this match still to play, including the one in front of you.
  final int toPlay;

  const SixesMatchInfo({
    required this.number,
    required this.startHole,
    required this.endHole,
    required this.isExtra,
    required this.teamsSet,
    required this.team1,
    required this.team2,
    required this.upBefore,
    required this.toPlay,
  });

  int? get leadingSide => upBefore > 0 ? 1 : upBefore < 0 ? 2 : null;

  factory SixesMatchInfo.fromJson(Map<String, dynamic> j) => SixesMatchInfo(
        number: (j['number'] as num?)?.toInt() ?? 0,
        startHole: (j['start_hole'] as num?)?.toInt() ?? 0,
        endHole: (j['end_hole'] as num?)?.toInt() ?? 0,
        isExtra: j['is_extra'] as bool? ?? false,
        teamsSet: j['teams_set'] as bool? ?? false,
        team1: SixesSide.fromJson(
            (j['team1'] as Map?)?.cast<String, dynamic>() ?? const {}),
        team2: SixesSide.fromJson(
            (j['team2'] as Map?)?.cast<String, dynamic>() ?? const {}),
        upBefore: (j['up_before'] as num?)?.toInt() ?? 0,
        toPlay: (j['to_play'] as num?)?.toInt() ?? 0,
      );
}

/// The match before this one, and how it finished — the sentence above the
/// lock when this match has no sides yet. Null at every other moment.
class SixesPreviousMatch {
  final int number;
  final int? startHole;
  final int? endHole;

  /// `Paul & Dave won 1 UP`, or `halved`. The server writes it, because the
  /// close-out notation in `won 4&2` is a rule.
  final String? result;

  const SixesPreviousMatch({
    required this.number,
    required this.startHole,
    required this.endHole,
    required this.result,
  });

  factory SixesPreviousMatch.fromJson(Map<String, dynamic> j) =>
      SixesPreviousMatch(
        number: (j['number'] as num?)?.toInt() ?? 0,
        startHole: (j['start_hole'] as num?)?.toInt(),
        endHole: (j['end_hole'] as num?)?.toInt(),
        result: j['result'] as String?,
      );
}

/// Everything the Sixes score-entry screen draws for one hole.
class SixesHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;
  final SixesMatchInfo match;
  final List<SixesHolePlayer> players;
  final bool holeComplete;
  final SixesHoleOutcome? result;
  final SixesNextMatch? nextMatch;
  final SixesPreviousMatch? previousMatch;
  final double? betUnit;

  const SixesHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.match,
    required this.players,
    required this.holeComplete,
    required this.result,
    required this.nextMatch,
    required this.previousMatch,
    required this.betUnit,
  });

  /// Golfers on a side, in roster order. Empty while the sides are unset,
  /// which is what the screen tests before it tries to group them.
  List<SixesHolePlayer> side(int n) =>
      players.where((p) => p.team == n).toList();

  factory SixesHoleCard.fromJson(Map<String, dynamic> j) => SixesHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        yards: (j['yards'] as num?)?.toInt(),
        nine: (j['nine'] as String?) ?? '',
        match: SixesMatchInfo.fromJson(
            (j['match'] as Map?)?.cast<String, dynamic>() ?? const {}),
        players: ((j['players'] as List?) ?? const [])
            .map((e) => SixesHolePlayer.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        holeComplete: j['hole_complete'] as bool? ?? false,
        result: j['result'] == null
            ? null
            : SixesHoleOutcome.fromJson(
                (j['result'] as Map).cast<String, dynamic>()),
        nextMatch: j['next_match'] == null
            ? null
            : SixesNextMatch.fromJson(
                (j['next_match'] as Map).cast<String, dynamic>()),
        previousMatch: j['previous_match'] == null
            ? null
            : SixesPreviousMatch.fromJson(
                (j['previous_match'] as Map).cast<String, dynamic>()),
        betUnit: (j['bet_unit'] as num?)?.toDouble(),
      );
}

// ---------------------------------------------------------------------------
// Rabbit — one hole's score-entry card
// ---------------------------------------------------------------------------

/// One golfer's row on the hole.
class RabbitHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final int courseHandicap;

  /// Identity, not a side — three golfers in three colours, and the slot
  /// follows the roster so it never moves.
  final int colourIndex;
  final int strokes;
  final int? gross;
  final int? net;

  /// He held the rabbit going INTO this hole.
  final bool isHolder;

  /// The outright low net. A tie lights none, which is the same rule that
  /// decides whether anything moves.
  final bool isBest;

  const RabbitHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.courseHandicap,
    required this.colourIndex,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.isHolder,
    required this.isBest,
  });

  factory RabbitHolePlayer.fromJson(Map<String, dynamic> j) => RabbitHolePlayer(
        playerId: j['player_id'] as int,
        name: (j['name'] as String?) ?? '',
        short: (j['short'] as String?) ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt() ?? 0,
        colourIndex: (j['colour_index'] as num?)?.toInt() ?? 0,
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        isHolder: j['is_holder'] as bool? ?? false,
        isBest: j['is_best'] as bool? ?? false,
      );
}

/// The rabbit this hole belongs to, as it stood BEFORE the hole.
class RabbitLegInfo {
  final int index;
  final int of;
  final bool isExtra;
  final int startHole;
  final int endHole;
  final int? holderId;
  final String? holderShort;
  final int lead;
  final bool loose;

  /// Holes of this rabbit still to play, including the one in front of you.
  final int toPlay;

  /// What is riding: the leg's stake, including anything carried in.
  final double stake;
  final double carriedIn;
  /// The leg's own hole COUNT, counted by the server.
  final int holes;

  const RabbitLegInfo({
    required this.index,
    required this.of,
    required this.isExtra,
    required this.startHole,
    required this.endHole,
    required this.holderId,
    required this.holderShort,
    required this.lead,
    required this.loose,
    required this.toPlay,
    required this.stake,
    required this.carriedIn,
    this.holes = 0,
  });

  factory RabbitLegInfo.fromJson(Map<String, dynamic> j) => RabbitLegInfo(
        index: (j['index'] as num?)?.toInt() ?? 1,
        of: (j['of'] as num?)?.toInt() ?? 1,
        isExtra: j['is_extra'] as bool? ?? false,
        startHole: (j['start_hole'] as num?)?.toInt() ?? 0,
        endHole: (j['end_hole'] as num?)?.toInt() ?? 0,
        holderId: (j['holder_id'] as num?)?.toInt(),
        holderShort: j['holder_short'] as String?,
        lead: (j['lead'] as num?)?.toInt() ?? 0,
        loose: j['loose'] as bool? ?? true,
        toPlay: (j['to_play'] as num?)?.toInt() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        carriedIn: (j['carried_in'] as num?)?.toDouble() ?? 0,
        holes: (j['holes'] as num?)?.toInt() ?? 0,
      );
}

/// What the hole did to the rabbit.
class RabbitHoleOutcome {
  final int? winnerId;
  final String? winnerShort;
  final int? bestNet;
  final int? runnerNet;
  final int? holderId;
  final String? holderShort;
  final int lead;

  /// `grab` · `extend` · `held` · `beaten` · `freed` · `tie`.
  final String event;

  /// Won with holes to spare — the rabbit can no longer be caught.
  final bool decided;

  /// This hole ended the rabbit, one way or another.
  final bool legEnded;

  /// `won` · `loose` · null.
  final String? legOutcome;

  /// Carried to the end of its range rather than won early. A different
  /// sentence, and `decided` alone cannot tell them apart.
  final bool heldToEnd;
  /// The leg's window was CUT, so the next rabbit starts earlier than the
  /// schedule said. A leg settled on its own last hole is decided and cut
  /// nothing, which is a different sentence.
  final bool endedEarly;

  /// The rule clause under the rabbit — the server writes it, because every
  /// part of it is a rule.
  final String line;

  /// The chip's label: what this hole did to the RABBIT. It used to report
  /// the HOLE, and Paul said so twice about one hole (30 Oct 2026) — neither
  /// `No outright winner` nor `Paul wins hole 11` is the fact that matters
  /// when the rabbit has just gone loose.
  final String verdict;

  /// `net 4 v 6` — the pair the ENGINE compared (the holder against the best
  /// of the others), lower first. Not the two lowest scores, which on that
  /// hole read `net 4 v 4` and said nothing about the rabbit.
  final String nets;

  const RabbitHoleOutcome({
    required this.winnerId,
    required this.winnerShort,
    required this.bestNet,
    required this.runnerNet,
    required this.holderId,
    required this.holderShort,
    required this.lead,
    required this.event,
    required this.decided,
    required this.legEnded,
    required this.legOutcome,
    required this.heldToEnd,
    this.endedEarly = false,
    required this.line,
    this.verdict = '',
    this.nets = '',
  });

  bool get noWinner => winnerId == null;
  bool get loose => holderId == null;

  factory RabbitHoleOutcome.fromJson(Map<String, dynamic> j) =>
      RabbitHoleOutcome(
        winnerId: (j['winner_id'] as num?)?.toInt(),
        winnerShort: j['winner_short'] as String?,
        bestNet: (j['best_net'] as num?)?.toInt(),
        runnerNet: (j['runner_net'] as num?)?.toInt(),
        holderId: (j['holder_id'] as num?)?.toInt(),
        holderShort: j['holder_short'] as String?,
        lead: (j['lead'] as num?)?.toInt() ?? 0,
        event: (j['event'] as String?) ?? '',
        decided: j['decided'] as bool? ?? false,
        legEnded: j['leg_ended'] as bool? ?? false,
        legOutcome: j['leg_outcome'] as String?,
        heldToEnd: j['held_to_end'] as bool? ?? false,
        endedEarly: j['ended_early'] as bool? ?? false,
        line: (j['line'] as String?) ?? '',
        verdict: (j['verdict'] as String?) ?? '',
        nets: (j['nets'] as String?) ?? '',
      );
}

/// The rabbit that takes over, offered only once this one has ended.
class RabbitNextLeg {
  final int index;
  final int of;
  final bool isExtra;
  final int? startHole;
  final int? endHole;
  final double stake;
  final bool halfStake;
  /// Counted by the server — a shotgun leg wraps the turn, so this is not
  /// `endHole - startHole + 1`.
  final int holes;

  const RabbitNextLeg({
    required this.index,
    required this.of,
    required this.isExtra,
    required this.startHole,
    required this.endHole,
    required this.stake,
    required this.halfStake,
    this.holes = 0,
  });

  factory RabbitNextLeg.fromJson(Map<String, dynamic> j) => RabbitNextLeg(
        index: (j['index'] as num?)?.toInt() ?? 0,
        of: (j['of'] as num?)?.toInt() ?? 0,
        isExtra: j['is_extra'] as bool? ?? false,
        startHole: (j['start_hole'] as num?)?.toInt(),
        endHole: (j['end_hole'] as num?)?.toInt(),
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        halfStake: j['half_stake'] as bool? ?? false,
        holes: (j['holes'] as num?)?.toInt() ?? 0,
      );
}

/// Everything the Rabbit score-entry screen draws for one hole.
class RabbitHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;
  final RabbitLegInfo rabbit;
  final List<RabbitHolePlayer> players;
  final bool holeComplete;
  final RabbitHoleOutcome? result;
  final RabbitNextLeg? next;

  /// What the holder collects from EACH other golfer when this rabbit ends.
  final double payout;

  const RabbitHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.rabbit,
    required this.players,
    required this.holeComplete,
    required this.result,
    required this.next,
    required this.payout,
  });

  factory RabbitHoleCard.fromJson(Map<String, dynamic> j) => RabbitHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        yards: (j['yards'] as num?)?.toInt(),
        nine: (j['nine'] as String?) ?? '',
        rabbit: RabbitLegInfo.fromJson(
            (j['rabbit'] as Map?)?.cast<String, dynamic>() ?? const {}),
        players: ((j['players'] as List?) ?? const [])
            .map((e) =>
                RabbitHolePlayer.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        holeComplete: j['hole_complete'] as bool? ?? false,
        result: j['result'] == null
            ? null
            : RabbitHoleOutcome.fromJson(
                (j['result'] as Map).cast<String, dynamic>()),
        next: j['next'] == null
            ? null
            : RabbitNextLeg.fromJson(
                (j['next'] as Map).cast<String, dynamic>()),
        payout: (j['payout'] as num?)?.toDouble() ?? 0,
      );
}

// ===========================================================================
// Survivor — one hole's score-entry card
// ===========================================================================
//
// `~/Downloads/handoff-survivor-score-entry`. Same shape as Rabbit's and
// Sixes': the server answers what the hole IS and what it DID, and every
// sentence on the tray is written there, because every one of them is a rule.

/// One golfer on the Survivor hole card.
class SurvivorCardPlayer {
  final int playerId;
  final String name;
  final String short;
  final int? courseHandicap;

  /// Identity, not standing — the slot follows the roster, so a golfer does
  /// not change colour when he is knocked out and the rows reorder.
  final int colourIndex;
  final int strokes;
  final int? gross;
  final int? net;
  final bool isAlive;
  final bool isZombie;

  const SurvivorCardPlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.courseHandicap,
    required this.colourIndex,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.isAlive,
    required this.isZombie,
  });

  factory SurvivorCardPlayer.fromJson(Map<String, dynamic> j) =>
      SurvivorCardPlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? '',
        short: (j['short'] as String?) ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        colourIndex: (j['colour_index'] as num?)?.toInt() ?? 0,
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        isAlive: j['is_alive'] as bool? ?? false,
        isZombie: j['is_zombie'] as bool? ?? false,
      );
}

/// A band in the players card: who is in, or Zombieville.
class SurvivorCardSection {
  final String key;
  final String title;
  final String note;
  final List<int> playerIds;

  const SurvivorCardSection({
    required this.key,
    required this.title,
    required this.note,
    required this.playerIds,
  });

  bool get isZombieville => key == 'zombieville';

  factory SurvivorCardSection.fromJson(Map<String, dynamic> j) =>
      SurvivorCardSection(
        key: (j['key'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        note: (j['note'] as String?) ?? '',
        playerIds: ((j['player_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
      );
}

/// Which Survivor this hole belongs to, and what it is worth.
class SurvivorLegInfo {
  final int? index;
  final int? fromHole;
  final double pot;
  final double stake;

  const SurvivorLegInfo({
    required this.index,
    required this.fromHole,
    required this.pot,
    required this.stake,
  });

  factory SurvivorLegInfo.fromJson(Map<String, dynamic> j) => SurvivorLegInfo(
        index: (j['index'] as num?)?.toInt(),
        fromHole: (j['from_hole'] as num?)?.toInt(),
        pot: (j['pot'] as num?)?.toDouble() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
      );
}

/// One span of the tray's standing line: a word, and whose colour it wears.
class SurvivorStandingSpan {
  final int? playerId;
  final String text;

  const SurvivorStandingSpan({required this.playerId, required this.text});

  factory SurvivorStandingSpan.fromJson(Map<String, dynamic> j) =>
      SurvivorStandingSpan(
        playerId: (j['player_id'] as num?)?.toInt(),
        text: (j['text'] as String?) ?? '',
      );
}

/// What the hole did to the Survivor.
class SurvivorHoleOutcome {
  /// `eliminated` · `no_elimination` · `won` · `carried` · `split` ·
  /// `no_blood` · `resurrected` · `killed`.
  final String event;

  /// The chip: what happened, and the comparison it happened on. A tie
  /// carries no nets — the numbers are the evidence for something moving.
  final String chip;
  final String chipNets;
  final int? chipPlayerId;

  /// The standing after the hole, in spans so each name wears its colour.
  final List<SurvivorStandingSpan> standing;

  /// The right of that line: the money, or what the next hole is played as.
  final String? standingRight;
  final bool rightIsMoney;

  /// What happened, with the lead bolded.
  final String lineLead;
  final String lineRest;

  final bool survivorEnded;

  const SurvivorHoleOutcome({
    required this.event,
    required this.chip,
    required this.chipNets,
    required this.chipPlayerId,
    required this.standing,
    required this.standingRight,
    required this.rightIsMoney,
    required this.lineLead,
    required this.lineRest,
    required this.survivorEnded,
  });

  factory SurvivorHoleOutcome.fromJson(Map<String, dynamic> j) =>
      SurvivorHoleOutcome(
        event: (j['event'] as String?) ?? '',
        chip: (j['chip'] as String?) ?? '',
        chipNets: (j['chip_nets'] as String?) ?? '',
        chipPlayerId: (j['chip_player_id'] as num?)?.toInt(),
        standing: ((j['standing'] as List?) ?? const [])
            .map((e) => SurvivorStandingSpan.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        standingRight: j['standing_right'] as String?,
        rightIsMoney: j['right_is_money'] as bool? ?? false,
        lineLead: (j['line_lead'] as String?) ?? '',
        lineRest: (j['line_rest'] as String?) ?? '',
        survivorEnded: j['survivor_ended'] as bool? ?? false,
      );
}

/// The Survivor that takes over, offered only once this one has ended.
class SurvivorNextLeg {
  final int index;
  final int startHole;
  final double pot;
  final String title;
  final String note;

  const SurvivorNextLeg({
    required this.index,
    required this.startHole,
    required this.pot,
    required this.title,
    required this.note,
  });

  factory SurvivorNextLeg.fromJson(Map<String, dynamic> j) => SurvivorNextLeg(
        index: (j['index'] as num?)?.toInt() ?? 0,
        startHole: (j['start_hole'] as num?)?.toInt() ?? 0,
        pot: (j['pot'] as num?)?.toDouble() ?? 0,
        title: (j['title'] as String?) ?? '',
        note: (j['note'] as String?) ?? '',
      );
}

class SurvivorHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;
  final SurvivorLegInfo survivor;

  /// `elimination` · `decider` · `final`.
  final String role;
  final String phaseChip;
  final String phaseNote;
  final List<SurvivorCardSection> sections;
  final List<SurvivorCardPlayer> players;
  final bool zombieOption;
  final SurvivorHoleOutcome? result;
  final SurvivorNextLeg? next;

  const SurvivorHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.survivor,
    required this.role,
    required this.phaseChip,
    required this.phaseNote,
    required this.sections,
    required this.players,
    required this.zombieOption,
    required this.result,
    required this.next,
  });

  SurvivorCardPlayer? playerOf(int? pid) {
    for (final p in players) {
      if (p.playerId == pid) return p;
    }
    return null;
  }

  factory SurvivorHoleCard.fromJson(Map<String, dynamic> j) => SurvivorHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        yards: (j['yards'] as num?)?.toInt(),
        nine: (j['nine'] as String?) ?? '',
        survivor: SurvivorLegInfo.fromJson(
            (j['survivor'] as Map?)?.cast<String, dynamic>() ?? const {}),
        role: (j['role'] as String?) ?? '',
        phaseChip: (j['phase_chip'] as String?) ?? '',
        phaseNote: (j['phase_note'] as String?) ?? '',
        sections: ((j['sections'] as List?) ?? const [])
            .map((e) => SurvivorCardSection.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        players: ((j['players'] as List?) ?? const [])
            .map((e) => SurvivorCardPlayer.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        zombieOption: j['zombie_option'] as bool? ?? false,
        result: j['result'] == null
            ? null
            : SurvivorHoleOutcome.fromJson(
                (j['result'] as Map).cast<String, dynamic>()),
        next: j['next'] == null
            ? null
            : SurvivorNextLeg.fromJson(
                (j['next'] as Map).cast<String, dynamic>()),
      );
}

// ── Stroke Play score entry (`~/Downloads/handoff-stroke-play`) ──────────────

/// One golfer on the hole being entered.
class StrokePlayHolePlayer {
  final int playerId;
  final String name;
  final String first;
  final String short;
  final int? courseHandicap;
  final int? par;
  final int strokes;
  final int? gross;

  /// The COUNTED net — post-cap, which is what the total is built from. On a
  /// capped hole it sits below gross minus strokes, and [capped] is what
  /// explains it.
  final int? net;
  final bool capped;

  /// The gross ceiling this golfer is typing against, for the keypad's
  /// `max N`. Null when the cap is not in force — a number there would be a
  /// maximum nothing enforces.
  final int? capMax;

  /// **Stableford only** — empty on a Stroke Play card. The hole's points as
  /// the server writes them (`3 pts`, `−1 pts`, `– pts` before a score),
  /// whether they wear the bogey tint (zero or worse), and where the table
  /// bottoms out for this golfer (`0 pts from 6`), for the keypad.
  final String pointsText;
  final bool pointsLow;
  final String floorText;

  /// **Tilt only** — null otherwise. The multiplier this golfer is ON for the
  /// hole, what it was once he scored, and what the NEXT hole is on.
  final TiltOnHole? tilt;

  const StrokePlayHolePlayer({
    required this.playerId,
    required this.name,
    required this.first,
    required this.short,
    required this.courseHandicap,
    required this.par,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.capped,
    required this.capMax,
    this.pointsText = '',
    this.pointsLow = false,
    this.floorText = '',
    this.tilt,
  });

  factory StrokePlayHolePlayer.fromJson(Map<String, dynamic> j) =>
      StrokePlayHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? '',
        first: (j['first'] as String?) ?? '',
        short: (j['short'] as String?) ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        par: (j['par'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        capped: j['capped'] as bool? ?? false,
        capMax: (j['cap_max'] as num?)?.toInt(),
        pointsText: (j['points_text'] as String?) ?? '',
        pointsLow: j['points_low'] as bool? ?? false,
        floorText: (j['floor_text'] as String?) ?? '',
        tilt: j['tilt'] is Map
            ? TiltOnHole.fromJson((j['tilt'] as Map).cast<String, dynamic>())
            : null,
      );
}

/// A golfer's Tilt state on one hole (`services/tilt.py`). Nothing here is
/// worked out on the phone: the multiplier is derived by walking his holes in
/// play order, which only the server does.
class TiltOnHole {
  /// The multiplier he stands on entering the hole (1 = not on Tilt).
  final int on;

  /// The multiplier the hole was played at — null until he has a score.
  final int? here;

  /// What the NEXT hole is played on — null until he has a score.
  final int? next;
  final int? base;

  /// One sentence when his multiplier changed (`Paul goes on ×2 for the 8th.`).
  final String change;

  const TiltOnHole({
    required this.on,
    required this.here,
    required this.next,
    required this.base,
    required this.change,
  });

  factory TiltOnHole.fromJson(Map<String, dynamic> j) => TiltOnHole(
        on: (j['on'] as num?)?.toInt() ?? 1,
        here: (j['here'] as num?)?.toInt(),
        next: (j['next'] as num?)?.toInt(),
        base: (j['base'] as num?)?.toInt(),
        change: (j['change'] as String?) ?? '',
      );
}

/// One row of the tray's mini leaderboard: where this hole left a golfer.
class StrokePlayStandingRow {
  final int playerId;
  final String name;
  final String short;

  /// Place in the FIELD, and the server's own `T2` for a shared one. Null
  /// before a golfer has teed off — he is not on the board yet.
  final int? place;
  final String placeText;

  /// Places GAINED on this hole. Null on the last hole, where the round is
  /// over and there is nowhere left to move, and null for a golfer who had
  /// no place to move from.
  final int? moved;

  final int? toPar;
  final int thru;
  final int? gross;
  final int? net;
  final bool capped;
  final int strokes;
  final int? par;

  /// **Stableford only** — empty on a Stroke Play card. This hole's points,
  /// the running total as the server writes it (`18`, `+4`), and how that
  /// total stands against par pace: `ahead`, `on` or `behind`.
  final String pointsText;
  final String totalText;
  final String? pace;

  /// **Tilt only.** What the next hole is on, in the server's words
  /// (`on Tilt ×2 for 8` / `up to ×3 for 8` / `off Tilt`), its tone (`on` or
  /// `off`) and the multiplier this hole was played at.
  final String tiltLine;
  final String tiltTone;
  final int? tiltHere;

  const StrokePlayStandingRow({
    required this.playerId,
    required this.name,
    required this.short,
    required this.place,
    required this.placeText,
    required this.moved,
    required this.toPar,
    required this.thru,
    required this.gross,
    required this.net,
    required this.capped,
    required this.strokes,
    required this.par,
    this.pointsText = '',
    this.totalText = '',
    this.pace,
    this.tiltLine = '',
    this.tiltTone = '',
    this.tiltHere,
  });

  factory StrokePlayStandingRow.fromJson(Map<String, dynamic> j) =>
      StrokePlayStandingRow(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? '',
        short: (j['short'] as String?) ?? '',
        place: (j['place'] as num?)?.toInt(),
        placeText: (j['place_text'] as String?) ?? '',
        moved: (j['moved'] as num?)?.toInt(),
        toPar: (j['to_par'] as num?)?.toInt(),
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        capped: j['capped'] as bool? ?? false,
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        pointsText: (j['points_text'] as String?) ?? '',
        totalText: (j['total_text'] as String?) ?? '',
        pace: j['pace'] as String?,
        tiltLine: ((j['tilt'] as Map?)?['line'] as String?) ?? '',
        tiltTone: ((j['tilt'] as Map?)?['tone'] as String?) ?? '',
        tiltHere: ((j['tilt'] as Map?)?['here'] as num?)?.toInt(),
      );
}

/// The leader of the field, when he is not on this card.
class StrokePlayLeader {
  final String name;
  final int? toPar;
  final int thru;

  /// Stableford's figure, written by the server (`40 pts`, `+9`). Empty on
  /// a Stroke Play card, which formats [toPar].
  final String text;

  const StrokePlayLeader(
      {required this.name, required this.toPar, required this.thru,
       this.text = ''});

  factory StrokePlayLeader.fromJson(Map<String, dynamic> j) =>
      StrokePlayLeader(
        name: (j['name'] as String?) ?? '',
        toPar: (j['to_par'] as num?)?.toInt(),
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        text: (j['text'] as String?) ?? '',
      );
}

/// The ball game on this hole: who carries it, and whether it is still a
/// thing. Null on a round that does not play it.
///
/// **[liveHere] is the one gate** for both the row's badge and the tray's
/// switch, because they answer one question: does this hole carry the ball.
/// It is true while the ball is alive AND on the hole it was lost on — the
/// loss is undoable until the group leaves that hole, so the switch has to
/// stay and the carrier's badge with it. Composing `alive || lostHere` on the
/// phone would be a second copy of a rule `services/red_ball.py` already
/// states.
class BallOnHole {
  /// The organiser's name for it — "Pink Ball", "Devil Ball", up to 16 chars.
  final String gameName;

  /// Nobody has lost it yet, anywhere in this group's round.
  final bool alive;

  /// This hole draws the ball: see the class comment.
  final bool liveHere;

  /// The hole it was lost on, in this group's own play order. Null while
  /// alive.
  final int? lostOnHole;

  /// It was lost on THIS hole — the switch reads on, and can be turned back.
  final bool lostHere;

  /// Who carries it on this hole. Null once the ball is gone.
  final int? carrierId;
  final String? carrierShort;

  const BallOnHole({
    required this.gameName,
    required this.alive,
    required this.liveHere,
    required this.lostOnHole,
    required this.lostHere,
    required this.carrierId,
    required this.carrierShort,
  });

  factory BallOnHole.fromJson(Map<String, dynamic> j) => BallOnHole(
        gameName: (j['game_name'] as String?) ?? '',
        alive: j['alive'] as bool? ?? false,
        // An older server sent no `live_here`; `alive` is what it meant.
        liveHere: j['live_here'] as bool? ?? (j['alive'] as bool? ?? false),
        lostOnHole: (j['lost_on_hole'] as num?)?.toInt(),
        lostHere: j['lost_here'] as bool? ?? false,
        carrierId: (j['carrier_id'] as num?)?.toInt(),
        carrierShort: j['carrier_short'] as String?,
      );
}

/// How many of the group's balls count on this hole — Irish Rumble's one
/// number, drawn on the group strip. Null when the round does not play it, or
/// when the hole falls in no segment: the strip says nothing rather than
/// guessing a count the calculator would not use.
class RumbleOnHole {
  final int count;

  /// The group's size as the CALCULATOR counts it — a three-ball borrowing a
  /// fourth reads 4, the same figure the cap uses.
  final int of;

  /// The count has reached that size, so no ball is idle. What the design
  /// draws as "[4] all count".
  final bool allCount;

  const RumbleOnHole(
      {required this.count, required this.of, required this.allCount});

  factory RumbleOnHole.fromJson(Map<String, dynamic> j) => RumbleOnHole(
        count: (j['count'] as num?)?.toInt() ?? 0,
        of: (j['of'] as num?)?.toInt() ?? 0,
        allCount: j['all_count'] as bool? ?? false,
      );
}

/// Everything the Stroke Play score-entry tray draws for ONE hole.
class StrokePlayHoleCard {
  final int hole;
  final int? par;
  final String handicapMode;
  final int netPercent;
  final bool showNet;

  /// The net double bogey maximum is in force.
  final bool cap;

  /// The last hole in the group's play order.
  final bool isFinal;

  /// Golfers on this card, and golfers on the whole board.
  final int group;
  final int field;

  /// Card order — the order the rows are entered in.
  final List<StrokePlayHolePlayer> players;

  /// Tray order — by total, best first.
  final List<StrokePlayStandingRow> standing;

  /// The cap, in words. The server writes them because the cap is a rule.
  final List<String> capNotes;
  final StrokePlayLeader? leader;

  /// The field-wide side games this group also carries, and nothing else
  /// about them: side game RESULTS are not on score entry, they have their
  /// own leaderboard tabs. Both null when the round does not play them.
  final BallOnHole? ball;
  final RumbleOnHole? rumble;

  const StrokePlayHoleCard({
    required this.hole,
    required this.par,
    required this.handicapMode,
    required this.netPercent,
    required this.showNet,
    required this.cap,
    required this.isFinal,
    required this.group,
    required this.field,
    required this.players,
    required this.standing,
    required this.capNotes,
    required this.leader,
    this.ball,
    this.rumble,
    this.points = false,
    this.label = 'Stroke Play',
    this.tableLabel = '',
    this.tiltChanges = const [],
  });

  /// **This is the Stableford card.** Stableford score entry is Stroke Play
  /// score entry with points, so it is this model and this tray: the rows
  /// rank on points, the total is a points total against par pace, and the
  /// cap note is the sentence about the bottom of the table.
  final bool points;

  /// The game the tray names in its label.
  final String label;

  /// `standard points` / `Modified points` — Stableford only.
  final String tableLabel;

  /// **Tilt only.** One sentence per golfer whose multiplier changed on this
  /// hole (`Paul goes on ×2 for the 8th.`), written by the server.
  final List<String> tiltChanges;

  StrokePlayHolePlayer? player(int pid) {
    for (final p in players) {
      if (p.playerId == pid) return p;
    }
    return null;
  }

  /// The same card with the ball game's state replaced.
  ///
  /// Losing the ball changes nothing else on this card — Stroke Play ranks on
  /// the scores either way — so the switch patches the one block from the
  /// server's own answer rather than refetching the hole. That is also what
  /// closes the window where the toggle would sit on its old value waiting
  /// for a request it does not need.
  StrokePlayHoleCard withBall(BallOnHole? b) => StrokePlayHoleCard(
        hole: hole,
        par: par,
        handicapMode: handicapMode,
        netPercent: netPercent,
        showNet: showNet,
        cap: cap,
        isFinal: isFinal,
        group: group,
        field: field,
        players: players,
        standing: standing,
        capNotes: capNotes,
        leader: leader,
        ball: b,
        rumble: rumble,
        points: points,
        label: label,
        tableLabel: tableLabel,
        tiltChanges: tiltChanges,
      );

  factory StrokePlayHoleCard.fromJson(Map<String, dynamic> j) =>
      StrokePlayHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        handicapMode: (j['handicap_mode'] as String?) ?? 'net',
        netPercent: (j['net_percent'] as num?)?.toInt() ?? 100,
        showNet: j['show_net'] as bool? ?? true,
        cap: j['cap'] as bool? ?? false,
        isFinal: j['final'] as bool? ?? false,
        group: (j['group'] as num?)?.toInt() ?? 0,
        field: (j['field'] as num?)?.toInt() ?? 0,
        players: ((j['players'] as List?) ?? const [])
            .map((e) => StrokePlayHolePlayer.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        standing: ((j['standing'] as List?) ?? const [])
            .map((e) => StrokePlayStandingRow.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        capNotes: [
          for (final n in (j['cap_notes'] as List?) ?? const [])
            if (n is String) n,
        ],
        leader: j['leader'] == null
            ? null
            : StrokePlayLeader.fromJson(
                (j['leader'] as Map).cast<String, dynamic>()),
        ball: j['ball'] == null
            ? null
            : BallOnHole.fromJson((j['ball'] as Map).cast<String, dynamic>()),
        rumble: j['rumble'] == null
            ? null
            : RumbleOnHole.fromJson(
                (j['rumble'] as Map).cast<String, dynamic>()),
        points: j['points'] as bool? ?? false,
        label: (j['label'] as String?) ?? 'Stroke Play',
        tableLabel: (j['table_label'] as String?) ?? '',
        tiltChanges: [
          for (final n in ((j['tilt'] as Map?)?['changes'] as List?) ?? const [])
            if (n is String) n,
        ],
      );
}

/// Everything the Points 5-3-1 score-entry screen draws for one hole
/// (`~/Downloads/handoff-points-score-entry`).
///
/// **Every figure arrives decided.**  The 5-3-1 split, the tie rule, the
/// target and the money are the engine's — the handoff carries an `alloc()`
/// for its browser reference and re-deriving it here would be a second
/// opinion about points, which on this game is the money.
class PointsHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;

  /// Holes played counting this one, and `3 × thru` — "target 21 pts thru 7".
  final int thru;
  final int target;
  final int parPerHole;
  final double stake;

  /// The group, in roster order — which is what fixes each golfer's colour.
  final List<PointsHolePlayer> players;

  /// The tray's "net to points", low net first.
  final List<PointsHoleAward> pointsRows;

  /// The standing AFTER this hole, best first.
  final List<PointsStandingRow> standing;

  final bool holeComplete;
  final bool roundOver;
  final PointsRoundWinner? winner;

  const PointsHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.thru,
    required this.target,
    required this.parPerHole,
    required this.stake,
    required this.players,
    required this.pointsRows,
    required this.standing,
    required this.holeComplete,
    required this.roundOver,
    required this.winner,
  });

  factory PointsHoleCard.fromJson(Map<String, dynamic> j) => PointsHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        yards: (j['yards'] as num?)?.toInt(),
        nine: j['nine'] as String? ?? '',
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        target: (j['target'] as num?)?.toInt() ?? 0,
        parPerHole: (j['par_per_hole'] as num?)?.toInt() ?? 3,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        players: ((j['players'] as List?) ?? const [])
            .map((e) =>
                PointsHolePlayer.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        pointsRows: ((j['points_rows'] as List?) ?? const [])
            .map((e) =>
                PointsHoleAward.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        standing: ((j['standing'] as List?) ?? const [])
            .map((e) => PointsStandingRow.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        holeComplete: j['hole_complete'] as bool? ?? false,
        roundOver: j['round_over'] as bool? ?? false,
        winner: j['winner'] == null
            ? null
            : PointsRoundWinner.fromJson(
                (j['winner'] as Map).cast<String, dynamic>()),
      );

  /// This golfer's row, or null when he is not in the group.
  PointsHolePlayer? playerById(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }
}

class PointsHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final int? courseHandicap;
  final int strokes;
  final int? gross;
  final int? net;
  final double? points;

  const PointsHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.courseHandicap,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.points,
  });

  factory PointsHolePlayer.fromJson(Map<String, dynamic> j) =>
      PointsHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        short: j['short'] as String? ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        points: (j['points'] as num?)?.toDouble(),
      );
}

class PointsHoleAward {
  final int playerId;
  final String short;
  final int net;
  final double points;

  /// Another golfer made the same net, which is the only reason the points
  /// are not 5, 3 or 1 — so the row has to say so.
  final bool tied;

  const PointsHoleAward({
    required this.playerId,
    required this.short,
    required this.net,
    required this.points,
    required this.tied,
  });

  factory PointsHoleAward.fromJson(Map<String, dynamic> j) => PointsHoleAward(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        short: j['short'] as String? ?? '',
        net: (j['net'] as num?)?.toInt() ?? 0,
        points: (j['points'] as num?)?.toDouble() ?? 0,
        tied: j['tied'] as bool? ?? false,
      );
}

class PointsStandingRow {
  final int playerId;
  final String short;
  final double points;
  final double vTarget;
  final double money;

  const PointsStandingRow({
    required this.playerId,
    required this.short,
    required this.points,
    required this.vTarget,
    required this.money,
  });

  factory PointsStandingRow.fromJson(Map<String, dynamic> j) =>
      PointsStandingRow(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        short: j['short'] as String? ?? '',
        points: (j['points'] as num?)?.toDouble() ?? 0,
        vTarget: (j['v_target'] as num?)?.toDouble() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
      );
}

class PointsRoundWinner {
  final String short;
  final double points;
  final double money;
  final int target;
  final String settles;

  const PointsRoundWinner({
    required this.short,
    required this.points,
    required this.money,
    required this.target,
    required this.settles,
  });

  factory PointsRoundWinner.fromJson(Map<String, dynamic> j) =>
      PointsRoundWinner(
        short: j['short'] as String? ?? '',
        points: (j['points'] as num?)?.toDouble() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
        target: (j['target'] as num?)?.toInt() ?? 0,
        settles: j['settles'] as String? ?? '',
      );
}

/// Everything the Wolf score-entry screen draws for one hole
/// (`~/Downloads/handoff-wolf-score-entry`).
///
/// **Every figure arrives decided.**  Who won the hole is the engine's — the
/// `wolf_loses_ties` option hands a tied hole to the field and `non_wolf_bonus`
/// doubles the field's clean win, and neither is visible in the nets this card
/// also carries, so comparing them here would be a second opinion about money.
class WolfHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;

  /// Holes played counting this one, for `Thru 6 · $1 a point`.
  final int thru;
  final double stake;

  final int? wolfId;
  final String wolfShort;

  /// The Wolf's FIRST name — the tray talks in sentences (`Sam's call`),
  /// where a five-character `short` is not one.
  final String wolfFirst;

  /// The 17/18 catch-up rule picked this Wolf, so the hole card reads
  /// `last place, 17 & 18` where it otherwise reads `tees last`.
  final bool lastPlaceWolf;

  /// `pending` · `partner` · `lone` · `blind`.
  final String decision;
  final int? partnerId;

  /// The `require_lone_or_blind` rule forces this Wolf solo on this hole.
  final bool partnerLocked;
  final bool canPartner;

  final int teamValue;
  final int loneValue;
  final int blindValue;

  /// `partner` / `Lone Wolf` / `Blind Wolf`, and what it was worth
  /// (`1 pt each`) — both empty until a call is made.
  final String callLabel;
  final String callValue;

  /// The group in rotation order.
  final List<WolfHolePlayer> players;

  /// The Wolf's side first. Empty until a call is made.
  final List<WolfHoleSide> sides;

  /// The standing AFTER this hole, best first.
  final List<WolfStandingRow> standing;

  final bool holeComplete;

  /// Four scores and no call — the state the dark tray exists for.
  final bool needsCall;

  final bool roundOver;
  final WolfRoundWinner? winner;

  final int? nextHole;
  final String nextWolfFirst;

  const WolfHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.thru,
    required this.stake,
    required this.wolfId,
    required this.wolfShort,
    required this.wolfFirst,
    required this.lastPlaceWolf,
    required this.decision,
    required this.partnerId,
    required this.partnerLocked,
    required this.canPartner,
    required this.teamValue,
    required this.loneValue,
    required this.blindValue,
    required this.callLabel,
    required this.callValue,
    required this.players,
    required this.sides,
    required this.standing,
    required this.holeComplete,
    required this.needsCall,
    required this.roundOver,
    required this.winner,
    required this.nextHole,
    required this.nextWolfFirst,
  });

  factory WolfHoleCard.fromJson(Map<String, dynamic> j) {
    final values = ((j['values'] as Map?) ?? const {}).cast<String, dynamic>();
    return WolfHoleCard(
      hole: (j['hole'] as num?)?.toInt() ?? 0,
      par: (j['par'] as num?)?.toInt(),
      strokeIndex: (j['stroke_index'] as num?)?.toInt(),
      yards: (j['yards'] as num?)?.toInt(),
      nine: j['nine'] as String? ?? '',
      thru: (j['thru'] as num?)?.toInt() ?? 0,
      stake: (j['stake'] as num?)?.toDouble() ?? 0,
      wolfId: (j['wolf_id'] as num?)?.toInt(),
      wolfShort: j['wolf_short'] as String? ?? '',
      wolfFirst: j['wolf_first'] as String? ?? '',
      lastPlaceWolf: j['last_place_wolf'] as bool? ?? false,
      decision: j['decision'] as String? ?? 'pending',
      partnerId: (j['partner_id'] as num?)?.toInt(),
      partnerLocked: j['partner_locked'] as bool? ?? false,
      canPartner: j['can_partner'] as bool? ?? false,
      teamValue: (values['team'] as num?)?.toInt() ?? 1,
      loneValue: (values['lone'] as num?)?.toInt() ?? 3,
      blindValue: (values['blind'] as num?)?.toInt() ?? 6,
      callLabel: j['call_label'] as String? ?? '',
      callValue: j['call_value'] as String? ?? '',
      players: ((j['players'] as List?) ?? const [])
          .map((e) => WolfHolePlayer.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      sides: ((j['sides'] as List?) ?? const [])
          .map((e) => WolfHoleSide.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      standing: ((j['standing'] as List?) ?? const [])
          .map((e) =>
              WolfStandingRow.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
      holeComplete: j['hole_complete'] as bool? ?? false,
      needsCall: j['needs_call'] as bool? ?? false,
      roundOver: j['round_over'] as bool? ?? false,
      winner: j['winner'] == null
          ? null
          : WolfRoundWinner.fromJson(
              (j['winner'] as Map).cast<String, dynamic>()),
      nextHole: (j['next_hole'] as num?)?.toInt(),
      nextWolfFirst: j['next_wolf_first'] as String? ?? '',
    );
  }

  bool get isDecided => decision != 'pending';

  /// This golfer's row, or null when he is not in the group.
  WolfHolePlayer? playerById(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }
}

class WolfHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final String first;
  final int? courseHandicap;
  final int strokes;
  final int? gross;
  final int? net;

  /// `wolf` · `field` · null before a call is made.
  final String? side;
  final bool isWolf;
  final bool isPartner;
  final double? holePoints;

  const WolfHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.first,
    required this.courseHandicap,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.side,
    required this.isWolf,
    required this.isPartner,
    required this.holePoints,
  });

  factory WolfHolePlayer.fromJson(Map<String, dynamic> j) => WolfHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        short: j['short'] as String? ?? '',
        first: j['first'] as String? ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        side: j['side'] as String?,
        isWolf: j['is_wolf'] as bool? ?? false,
        isPartner: j['is_partner'] as bool? ?? false,
        holePoints: (j['hole_points'] as num?)?.toDouble(),
      );
}

class WolfHoleSide {
  /// `wolf` or `field`.
  final String side;

  /// `Sam + Paul`, in rotation order.
  final String label;

  /// The side's best net — null until every golfer on it has one.
  final int? best;

  /// `won` · `lost` · `halved`, null until the hole settles.
  final String? result;

  const WolfHoleSide({
    required this.side,
    required this.label,
    required this.best,
    required this.result,
  });

  factory WolfHoleSide.fromJson(Map<String, dynamic> j) => WolfHoleSide(
        side: j['side'] as String? ?? '',
        label: j['label'] as String? ?? '',
        best: (j['best'] as num?)?.toInt(),
        result: j['result'] as String?,
      );
}

class WolfStandingRow {
  final int playerId;
  final String short;
  final String first;
  final String? side;
  final bool isWolf;
  final double holePoints;
  final double points;
  final double money;

  const WolfStandingRow({
    required this.playerId,
    required this.short,
    required this.first,
    required this.side,
    required this.isWolf,
    required this.holePoints,
    required this.points,
    required this.money,
  });

  factory WolfStandingRow.fromJson(Map<String, dynamic> j) => WolfStandingRow(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        short: j['short'] as String? ?? '',
        first: j['first'] as String? ?? '',
        side: j['side'] as String?,
        isWolf: j['is_wolf'] as bool? ?? false,
        holePoints: (j['hole_points'] as num?)?.toDouble() ?? 0,
        points: (j['points'] as num?)?.toDouble() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
      );
}

class WolfRoundWinner {
  final int playerId;
  final String short;
  final String first;
  final double points;
  final double money;
  final double stake;

  const WolfRoundWinner({
    required this.playerId,
    required this.short,
    required this.first,
    required this.points,
    required this.money,
    required this.stake,
  });

  factory WolfRoundWinner.fromJson(Map<String, dynamic> j) => WolfRoundWinner(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        short: j['short'] as String? ?? '',
        first: j['first'] as String? ?? '',
        points: (j['points'] as num?)?.toDouble() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
      );
}

/// Everything the Las Vegas score-entry screen draws for one hole
/// (`~/Downloads/handoff-vegas-score-entry`).
///
/// **Every figure arrives decided.**  The numbers, the flip, the 9 cap, the
/// carry and the money are the engine's — and the flip especially, because
/// only the server knows whose birdie caused it.
class VegasHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;

  /// Holes played counting this one, for `Thru 6 · 25¢ a point`.
  final int thru;
  final double stake;

  final bool carryover;

  /// `flip` or `multiplier` — the two ways a birdie can pay.
  final String birdieMode;

  /// The group in SIDE order: side 1's two golfers, then side 2's.
  final List<VegasHolePlayer> players;

  /// Side 1 then side 2 — the order the golfer card lists them, so the two
  /// read together. (The standing below sorts by points instead.)
  final List<VegasHoleSide> sides;

  /// `team1` · `team2` · `halved`, null until the hole is scored.
  final String? winner;
  final int points;

  /// `×2 carried` / `×3 birdie`, empty on an ordinary hole.
  final String note;

  /// `hole 8 doubles` / `no points`, empty unless the hole was tied.
  final String tieNote;

  final int marginBefore;
  final int marginAfter;

  /// Two rows, the leading side first.
  final List<VegasStandingRow> standing;

  final bool holeComplete;
  final bool roundOver;
  final VegasRoundWinner? winnerBox;
  final int? nextHole;

  const VegasHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.thru,
    required this.stake,
    required this.carryover,
    required this.birdieMode,
    required this.players,
    required this.sides,
    required this.winner,
    required this.points,
    required this.note,
    required this.tieNote,
    required this.marginBefore,
    required this.marginAfter,
    required this.standing,
    required this.holeComplete,
    required this.roundOver,
    required this.winnerBox,
    required this.nextHole,
  });

  factory VegasHoleCard.fromJson(Map<String, dynamic> j) => VegasHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        yards: (j['yards'] as num?)?.toInt(),
        nine: j['nine'] as String? ?? '',
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        carryover: j['carryover'] as bool? ?? false,
        birdieMode: j['birdie_mode'] as String? ?? 'flip',
        players: ((j['players'] as List?) ?? const [])
            .map((e) =>
                VegasHolePlayer.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        sides: ((j['sides'] as List?) ?? const [])
            .map((e) =>
                VegasHoleSide.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        winner: j['winner'] as String?,
        points: (j['points'] as num?)?.toInt() ?? 0,
        note: j['note'] as String? ?? '',
        tieNote: j['tie_note'] as String? ?? '',
        marginBefore: (j['margin_before'] as num?)?.toInt() ?? 0,
        marginAfter: (j['margin_after'] as num?)?.toInt() ?? 0,
        standing: ((j['standing'] as List?) ?? const [])
            .map((e) =>
                VegasStandingRow.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        holeComplete: j['hole_complete'] as bool? ?? false,
        roundOver: j['round_over'] as bool? ?? false,
        winnerBox: j['winner_box'] == null
            ? null
            : VegasRoundWinner.fromJson(
                (j['winner_box'] as Map).cast<String, dynamic>()),
        nextHole: (j['next_hole'] as num?)?.toInt(),
      );

  VegasHolePlayer? playerById(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }

  /// This golfer's side, for the header strip above his row.
  VegasHoleSide? sideOf(int playerId) {
    for (final s in sides) {
      if (s.playerIds.contains(playerId)) return s;
    }
    return null;
  }
}

class VegasHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final String first;
  final int? courseHandicap;
  final int strokes;
  final int? gross;
  final int? net;
  final int side;

  const VegasHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.first,
    required this.courseHandicap,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.side,
  });

  factory VegasHolePlayer.fromJson(Map<String, dynamic> j) => VegasHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        short: j['short'] as String? ?? '',
        first: j['first'] as String? ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        side: (j['side'] as num?)?.toInt() ?? 0,
      );
}

class VegasHoleSide {
  /// 1 or 2.
  final int side;

  /// `Paul + Dave`, in the order the card lists them.
  final String label;
  final List<int> playerIds;

  /// The two net scores, empty until both are in.
  final List<int> nets;

  /// The side's two nets as a number — what the header tag shows while the
  /// hole fills up. Null until both scores are in.
  final int? raw;

  /// The number AFTER any flip. The engine's, because only it knows whose
  /// birdie caused one.
  final int? number;

  final bool flipped;
  final bool capped;

  /// `won` · `lost` · `tied`, null until the hole settles.
  final String? result;

  const VegasHoleSide({
    required this.side,
    required this.label,
    required this.playerIds,
    required this.nets,
    required this.raw,
    required this.number,
    required this.flipped,
    required this.capped,
    required this.result,
  });

  factory VegasHoleSide.fromJson(Map<String, dynamic> j) => VegasHoleSide(
        side: (j['side'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? '',
        playerIds: ((j['player_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        nets: ((j['nets'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        raw: (j['raw'] as num?)?.toInt(),
        number: (j['number'] as num?)?.toInt(),
        flipped: j['flipped'] as bool? ?? false,
        capped: j['capped'] as bool? ?? false,
        result: j['result'] as String?,
      );
}

class VegasStandingRow {
  final int side;
  final String label;
  final int holePoints;
  final int points;
  final double money;

  const VegasStandingRow({
    required this.side,
    required this.label,
    required this.holePoints,
    required this.points,
    required this.money,
  });

  factory VegasStandingRow.fromJson(Map<String, dynamic> j) => VegasStandingRow(
        side: (j['side'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? '',
        holePoints: (j['hole_points'] as num?)?.toInt() ?? 0,
        points: (j['points'] as num?)?.toInt() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
      );
}

class VegasRoundWinner {
  final int side;
  final String label;
  final int points;
  final double money;
  final double stake;

  /// Nobody won — the two sides finished level.
  final bool level;

  const VegasRoundWinner({
    required this.side,
    required this.label,
    required this.points,
    required this.money,
    required this.stake,
    required this.level,
  });

  factory VegasRoundWinner.fromJson(Map<String, dynamic> j) => VegasRoundWinner(
        side: (j['side'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? '',
        points: (j['points'] as num?)?.toInt() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        level: j['level'] as bool? ?? false,
      );
}

/// Everything the Fourball score-entry screen draws for one hole
/// (`~/Downloads/handoff-fourball-score-entry`).
///
/// **Every figure arrives decided.** The best balls, the hole, the match
/// state and the close-out are the engine's — the `&M` in `3&2` especially,
/// because only the server knows the group's play order.
class FourballHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int? yards;
  final String nine;
  final int thru;

  /// Per golfer. 0 means no stakes.
  final double stake;

  /// What the tray's label calls the figures: `best ball`, or `net` for a
  /// Singles Match — **the same card with one golfer a side**, which is what
  /// its handoff asks for.
  final String kind;

  /// The group in SIDE order: side 1's golfers, then side 2's.
  final List<FourballHolePlayer> players;

  /// Side 1 then side 2 — the order the golfer card lists them.
  final List<FourballHoleSide> sides;

  /// How many of the four have a score.
  final int scored;
  final bool holeComplete;

  /// This hole is past the close-out: gross and net only, no team score.
  final bool countsForCard;

  /// The match was decided before the last hole.
  final bool closedOut;
  final int? finishedOnHole;

  final FourballMatchState match;

  /// Nine tiles for the nine being played.
  final List<FourballStripHole> strip;

  /// Two rows, the leading side first. Empty when there is no stake.
  final List<FourballMoneyRow> money;

  final bool roundOver;
  final int? nextHole;

  /// `best_ball` | `scramble` | `alternate_shot`.
  final String ballFormat;

  /// A two-man scramble's drive quota for this hole — empty without one.
  final FourballDriveCard? drive;

  const FourballHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.yards,
    required this.nine,
    required this.thru,
    required this.stake,
    required this.kind,
    required this.players,
    required this.sides,
    required this.scored,
    required this.holeComplete,
    required this.countsForCard,
    required this.closedOut,
    required this.finishedOnHole,
    required this.match,
    required this.strip,
    required this.money,
    required this.roundOver,
    required this.nextHole,
    this.ballFormat = 'best_ball',
    this.drive,
  });

  factory FourballHoleCard.fromJson(Map<String, dynamic> j) =>
      FourballHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        yards: (j['yards'] as num?)?.toInt(),
        nine: j['nine'] as String? ?? '',
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        kind: j['kind'] as String? ?? 'best ball',
        players: ((j['players'] as List?) ?? const [])
            .map((e) => FourballHolePlayer.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        sides: ((j['sides'] as List?) ?? const [])
            .map((e) =>
                FourballHoleSide.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        scored: (j['scored'] as num?)?.toInt() ?? 0,
        holeComplete: j['hole_complete'] as bool? ?? false,
        countsForCard: j['counts_for_card'] as bool? ?? false,
        closedOut: j['closed_out'] as bool? ?? false,
        finishedOnHole: (j['finished_on_hole'] as num?)?.toInt(),
        match: FourballMatchState.fromJson(
            ((j['match'] as Map?) ?? const {}).cast<String, dynamic>()),
        strip: ((j['strip'] as List?) ?? const [])
            .map((e) => FourballStripHole.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        money: ((j['money'] as List?) ?? const [])
            .map((e) =>
                FourballMoneyRow.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        roundOver: j['round_over'] as bool? ?? false,
        nextHole: (j['next_hole'] as num?)?.toInt(),
        ballFormat: j['ball_format'] as String? ?? 'best_ball',
        drive: (j['drive'] is Map && (j['drive'] as Map).isNotEmpty)
            ? FourballDriveCard.fromJson(
                (j['drive'] as Map).cast<String, dynamic>())
            : null,
      );

  bool get staked => stake > 0;

  /// One golfer a side — a Singles Match. The tray's wording follows it:
  /// `Both scores in`, and no side headers on the card above.
  bool get isSingles => sides.length == 2 &&
      sides.every((s) => s.playerIds.length == 1);

  FourballHolePlayer? playerById(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }

  /// This golfer's side, for the header strip above his row.
  FourballHoleSide? sideOf(int playerId) {
    for (final s in sides) {
      if (s.playerIds.contains(playerId)) return s;
    }
    return null;
  }
}

/// Whose tee shot each side used on a hole, and where its drive quota stands.
class FourballDriveCard {
  final String rule;                       // per_nine | per_eighteen
  final List<FourballDriveSide> sides;
  const FourballDriveCard({required this.rule, required this.sides});

  factory FourballDriveCard.fromJson(Map<String, dynamic> j) =>
      FourballDriveCard(
        rule: j['rule'] as String? ?? 'none',
        sides: ((j['sides'] as List?) ?? const [])
            .map((e) => FourballDriveSide.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
      );
}

class FourballDriveSide {
  final int side;
  final int? picked;
  /// `Paul 1 · Sam 0 — 1 owed, 8 free` — the server's own sentence.
  final String line;
  final bool warn;
  final List<int> playerIds;
  const FourballDriveSide({
    required this.side, this.picked, required this.line,
    required this.warn, required this.playerIds,
  });

  factory FourballDriveSide.fromJson(Map<String, dynamic> j) =>
      FourballDriveSide(
        side: (j['side'] as num?)?.toInt() ?? 0,
        picked: (j['picked'] as num?)?.toInt(),
        line: j['line'] as String? ?? '',
        warn: j['warn'] as bool? ?? false,
        playerIds: ((j['player_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
      );
}

class FourballHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final String first;
  final int? courseHandicap;
  final int strokes;
  final int? gross;
  final int? net;
  final int side;

  /// His ball was his side's best on a hole that counts. Always false after
  /// a close-out, where there is no team score to be the best of.
  final bool counted;

  /// One score a side (scramble / alternate shot): false for the partner who
  /// does not hold the side's number on this hole.
  final bool scorer;

  const FourballHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.first,
    required this.courseHandicap,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.side,
    required this.counted,
    this.scorer = true,
  });

  factory FourballHolePlayer.fromJson(Map<String, dynamic> j) =>
      FourballHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        short: j['short'] as String? ?? '',
        first: j['first'] as String? ?? '',
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        side: (j['side'] as num?)?.toInt() ?? 0,
        counted: j['counted'] as bool? ?? false,
        scorer: j['scorer'] as bool? ?? true,
      );
}

class FourballHoleSide {
  final int side;

  /// `Paul + Larry`, in the order the card lists them.
  final String label;
  final List<int> playerIds;

  /// The side's best net — null until one of its two has a score.
  final int? best;

  /// The line under the side's name, **composed by the server**: whose ball
  /// counted in Fourball (`counts: Paul · Larry`), and what that golfer
  /// gets on the hole in a Singles Match (`CH 12 · 1 stroke`).
  final String sub;

  /// `won` · `lost` · `halved`, null until the hole settles — and null for
  /// good on a hole past the close-out.
  final String? result;

  const FourballHoleSide({
    required this.side,
    required this.label,
    required this.playerIds,
    required this.best,
    required this.sub,
    required this.result,
  });

  factory FourballHoleSide.fromJson(Map<String, dynamic> j) =>
      FourballHoleSide(
        side: (j['side'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? '',
        playerIds: ((j['player_ids'] as List?) ?? const [])
            .map((e) => (e as num).toInt())
            .toList(),
        best: (j['best'] as num?)?.toInt(),
        sub: j['sub'] as String? ?? '',
        result: j['result'] as String?,
      );
}

class FourballMatchState {
  /// 1, 2 or null when level.
  final int? leader;
  final int margin;

  /// `Paul + Larry` · `All square` · `Paul + Larry win` · `Match halved`.
  final String headline;

  /// `1 UP` · `AS` · `3&2`.
  final String figure;

  /// `thru 5 · 13 to play` · `Closed out on 16. Holes 17–18 don't count.`
  final String line;

  /// The same thing in one phrase, for the hole card's pill.
  final String state;

  final bool isFinal;

  const FourballMatchState({
    required this.leader,
    required this.margin,
    required this.headline,
    required this.figure,
    required this.line,
    required this.state,
    required this.isFinal,
  });

  factory FourballMatchState.fromJson(Map<String, dynamic> j) =>
      FourballMatchState(
        leader: (j['leader'] as num?)?.toInt(),
        margin: (j['margin'] as num?)?.toInt() ?? 0,
        headline: j['headline'] as String? ?? '',
        figure: j['figure'] as String? ?? '',
        line: j['line'] as String? ?? '',
        state: j['state'] as String? ?? '',
        isFinal: j['is_final'] as bool? ?? false,
      );
}

class FourballStripHole {
  final int hole;

  /// `T1` · `T2` · `Halved`, null when the hole has not been played.
  final String? result;
  final bool played;

  /// After the close-out — it cannot be played for the match.
  final bool dead;

  const FourballStripHole({
    required this.hole,
    required this.result,
    required this.played,
    required this.dead,
  });

  factory FourballStripHole.fromJson(Map<String, dynamic> j) =>
      FourballStripHole(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        result: j['result'] as String?,
        played: j['played'] as bool? ?? false,
        dead: j['dead'] as bool? ?? false,
      );
}

class FourballMoneyRow {
  final int side;
  final String label;
  final double amount;

  const FourballMoneyRow({
    required this.side,
    required this.label,
    required this.amount,
  });

  factory FourballMoneyRow.fromJson(Map<String, dynamic> j) => FourballMoneyRow(
        side: (j['side'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
      );
}

/// Everything the Nassau score-entry screen draws for one hole
/// (`~/Downloads/handoff-nassau-score-entry`), Claremont included.
///
/// **Every bet, press, point and figure is the engine's.** The press rules
/// are the sharpest thing in the app — a press starts at 2 down on the
/// LATEST bet in a nine (4 down on a Claremont bottom bet, which is two
/// points a hole), runs to the end of that nine, and closes out against its
/// own holes left — so the chips arrive composed rather than derived here.
class NassauHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int thru;

  /// `Nassau` or `Nassau Nine` — the same card over three bets or one.
  final String title;

  /// The key of the line the Press button sits on: `overall` on a Nassau,
  /// `match` on a Nassau Nine, which has only the one.
  final String pressLine;

  /// Per bet. 0 means no stakes.
  final double stake;
  final double pressStake;

  /// One golfer a side.
  final bool singles;
  final bool claremont;

  final List<FourballHolePlayer> players;
  final List<FourballHoleSide> sides;

  /// `team1` · `team2` · `halved`, null until the hole is scored.
  final String? winner;

  /// Why it went that way: `net 4 v 5` or `2nd ball 4 v 5`.
  final String reason;

  /// The same fact unjoined — `net` / `2nd ball`, and each side's figure —
  /// so the tray can put each figure in its own side's colour. Null from an
  /// older server, where the tray draws [reason] flat. The SERVER splits it:
  /// which rule decided the hole, and so which two figures these are, is
  /// its answer, and a client parsing the sentence back apart would be a
  /// second one.
  final String? reasonLabel;
  final int? reasonTeam1;
  final int? reasonTeam2;

  bool get hasReasonParts =>
      reasonLabel != null && reasonTeam1 != null && reasonTeam2 != null;

  final int scored;
  final bool holeComplete;

  /// FRONT / BACK / OVERALL, each with its bet and any presses.
  final List<NassauBetLine> lines;

  /// The Claremont bottom game, or null.
  final NassauBottomGame? bottom;

  /// A manual press is available on the TOP game — **the engine's answer,
  /// never re-derived here.** It is offered at exactly 1 down: a manual
  /// press exists to let you press BEFORE the auto press fires, and the top
  /// game autos at 2 (Paul, 8 Nov 2026).
  final bool canPress;
  final String? pressNine;

  /// The same for Claremont's bottom game, which is 2 points a hole and
  /// autos at 4 — so its window is 1, 2 or 3 points down. A separate bet,
  /// pressed separately; false on a plain Nassau, which has no bottom bet.
  final bool canPressBottom;
  final String? pressNineBottom;

  final List<FourballMoneyRow> money;

  /// `top +$20 · bottom +$20, for Paul + Dave` — Claremont only.
  final String moneyNote;

  final bool roundOver;
  final int? nextHole;

  const NassauHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.thru,
    this.title = 'Nassau',
    this.pressLine = 'overall',
    required this.stake,
    required this.pressStake,
    required this.singles,
    required this.claremont,
    required this.players,
    required this.sides,
    required this.winner,
    required this.reason,
    this.reasonLabel,
    this.reasonTeam1,
    this.reasonTeam2,
    required this.scored,
    required this.holeComplete,
    required this.lines,
    required this.bottom,
    required this.canPress,
    required this.pressNine,
    required this.canPressBottom,
    required this.pressNineBottom,
    required this.money,
    required this.moneyNote,
    required this.roundOver,
    required this.nextHole,
  });

  factory NassauHoleCard.fromJson(Map<String, dynamic> j) => NassauHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        // An older server sends neither, and is always a full Nassau.
        title: j['title'] as String? ?? 'Nassau',
        pressLine: j['press_line'] as String? ?? 'overall',
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        pressStake: (j['press_stake'] as num?)?.toDouble() ?? 0,
        singles: j['singles'] as bool? ?? false,
        claremont: j['claremont'] as bool? ?? false,
        players: ((j['players'] as List?) ?? const [])
            .map((e) => FourballHolePlayer.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
        sides: ((j['sides'] as List?) ?? const [])
            .map((e) =>
                FourballHoleSide.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        winner: j['winner'] as String?,
        reason: j['reason'] as String? ?? '',
        reasonLabel: (j['reason_parts'] as Map?)?['label'] as String?,
        reasonTeam1: ((j['reason_parts'] as Map?)?['team1'] as num?)?.toInt(),
        reasonTeam2: ((j['reason_parts'] as Map?)?['team2'] as num?)?.toInt(),
        scored: (j['scored'] as num?)?.toInt() ?? 0,
        holeComplete: j['hole_complete'] as bool? ?? false,
        lines: ((j['lines'] as List?) ?? const [])
            .map((e) =>
                NassauBetLine.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        bottom: j['bottom'] == null
            ? null
            : NassauBottomGame.fromJson(
                (j['bottom'] as Map).cast<String, dynamic>()),
        canPress: j['can_press'] as bool? ?? false,
        pressNine: j['press_nine'] as String?,
        canPressBottom: j['can_press_bottom'] as bool? ?? false,
        pressNineBottom: j['press_nine_bottom'] as String?,
        money: ((j['money'] as List?) ?? const [])
            .map((e) =>
                FourballMoneyRow.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        moneyNote: j['money_note'] as String? ?? '',
        roundOver: j['round_over'] as bool? ?? false,
        nextHole: (j['next_hole'] as num?)?.toInt(),
      );

  bool get staked => stake > 0;

  FourballHoleSide? sideOf(int playerId) {
    for (final s in sides) {
      if (s.playerIds.contains(playerId)) return s;
    }
    return null;
  }
}

class NassauBetLine {
  /// `front` · `back` · `overall`.
  final String key;
  final String label;
  final List<NassauChip> chips;

  const NassauBetLine({
    required this.key,
    required this.label,
    required this.chips,
  });

  factory NassauBetLine.fromJson(Map<String, dynamic> j) => NassauBetLine(
        key: j['key'] as String? ?? '',
        label: j['label'] as String? ?? '',
        chips: ((j['chips'] as List?) ?? const [])
            .map((e) => NassauChip.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
      );
}

class NassauChip {
  /// Composed by the server: `Front 1 UP`, `P1 manual 1 UP`, `P1 starts 8`,
  /// `3&2`, `Push`.
  final String text;

  /// `live` · `pending` (called, not started) · `final`.
  final String state;

  /// Whose colour it wears, or null when level.
  final int? leader;
  final bool manual;

  const NassauChip({
    required this.text,
    required this.state,
    required this.leader,
    required this.manual,
  });

  factory NassauChip.fromJson(Map<String, dynamic> j) => NassauChip(
        text: j['text'] as String? ?? '',
        state: j['state'] as String? ?? 'live',
        leader: (j['leader'] as num?)?.toInt(),
        manual: j['manual'] as bool? ?? false,
      );

  bool get isPending => state == 'pending';
  bool get isFinal => state == 'final';
}

class NassauBottomGame {
  /// One row a side: the low ball and the high ball.
  final List<NassauBalls> balls;

  /// What the hole paid the bottom game, from side 1's point of view.
  final int? points;
  final List<NassauBetLine> lines;

  const NassauBottomGame({
    required this.balls,
    required this.points,
    required this.lines,
  });

  factory NassauBottomGame.fromJson(Map<String, dynamic> j) =>
      NassauBottomGame(
        balls: ((j['balls'] as List?) ?? const [])
            .map((e) => NassauBalls.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        points: (j['points'] as num?)?.toInt(),
        lines: ((j['lines'] as List?) ?? const [])
            .map((e) => NassauBetLine.fromJson(
                (e as Map).cast<String, dynamic>()))
            .toList(),
      );
}

class NassauBalls {
  final int side;
  final String label;
  final int? low;
  final int? high;
  final bool lowWon;
  final bool highWon;

  const NassauBalls({
    required this.side,
    required this.label,
    required this.low,
    required this.high,
    required this.lowWon,
    required this.highWon,
  });

  factory NassauBalls.fromJson(Map<String, dynamic> j) => NassauBalls(
        side: (j['side'] as num?)?.toInt() ?? 0,
        label: j['label'] as String? ?? '',
        low: (j['low'] as num?)?.toInt(),
        high: (j['high'] as num?)?.toInt(),
        lowWon: j['low_won'] as bool? ?? false,
        highWon: j['high_won'] as bool? ?? false,
      );
}


/// Everything the Skins score-entry screen draws for one hole
/// (`~/Downloads/handoff-skins-score-entry`).
///
/// **Every figure is the engine's.** The handoff's reference derives
/// `net = stake × (golfers × won − total)`, which is right for per-skin with
/// no junk, no withdrawal, no loss cap and no pool — and wrong with any of
/// them. `skins_summary` already accounts for all four, so this renders.
class SkinsHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final String nine;
  final int thru;

  /// The game's own per-skin rate (or the pool ante). **Never the round's
  /// `bet_unit`**, which belongs to the primary game.
  final double stake;

  /// What ONE skin is worth: everybody's stake, the winner's included.
  /// Zero under a pool, which has no per-skin price.
  final double skinWorth;
  final bool isPool;
  final bool carry;

  /// The server's phrase for the validation rules in force; empty when
  /// neither is on.
  final String skinRules;

  /// Nets low to high, a golfer with no score last. Roster order breaks
  /// every tie, so the rows never swap under a thumb.
  final List<SkinsHolePlayer> players;

  final int scored;
  final bool holeComplete;

  /// Skins on this hole: 1, plus anything carried in.
  final int riding;
  final int carriedIn;

  /// The hole the carry run started on, for `1 carried from 6`.
  final int? carriedFrom;

  /// What the winner takes — `riding × stake × the other golfers`. Zero
  /// under a pool.
  final double holeValue;

  final int? winnerId;
  final String? winnerShort;

  /// Who stole it with a natural birdie, when that is what decided it.
  final int? stealBy;

  /// `pending` · `outright` · `carry` · `steal` · `dead`.
  final String outcome;

  /// The result sentence, composed server-side.
  final String line;

  /// `3 ride to 8`, or `no skin` on the last hole, where there is nowhere
  /// for them to go. Empty when the hole was won.
  final String ridesTo;

  /// Sorted by skins won.
  final List<SkinsLedgerRow> ledger;

  final int skinsWon;
  final int holesPlayed;
  final int holesLeft;
  final bool roundOver;
  final int? nextHole;

  // ── A skins POOL (`multi_skins_hole_card`) ────────────────────────────
  // The same card over the whole field. Everything below is absent on a
  // round-skins card, and each default is what round skins means.

  /// This card is a pool across groups: a hole is decided by the FIELD.
  final bool acrossGroups;

  /// Every golfer in the pool has a score on this hole. Always true on a
  /// round-skins card once the hole is complete; on a pool the usual state
  /// is the opposite — this group in, the field not (`outcome: waiting`).
  final bool settled;

  /// The tray label's right-hand text, when the server writes it
  /// (`$10 ante · $60 pool`). Empty ⇒ the tray composes `N riding · …`.
  final String trayTrailing;

  /// The ledger's footer, when the server writes it. Empty ⇒ composed.
  final String footer;

  /// The line beside the hole's worth (`6 in the pool · a tie kills it`).
  /// Empty ⇒ the carry line.
  final String worthSub;

  const SkinsHoleCard({
    required this.hole,
    required this.par,
    required this.strokeIndex,
    required this.nine,
    required this.thru,
    required this.stake,
    required this.skinWorth,
    required this.isPool,
    required this.carry,
    required this.skinRules,
    required this.players,
    required this.scored,
    required this.holeComplete,
    required this.riding,
    required this.carriedIn,
    required this.carriedFrom,
    required this.holeValue,
    required this.winnerId,
    required this.winnerShort,
    required this.stealBy,
    required this.outcome,
    required this.line,
    required this.ridesTo,
    required this.ledger,
    required this.skinsWon,
    required this.holesPlayed,
    required this.holesLeft,
    required this.roundOver,
    required this.nextHole,
    this.acrossGroups = false,
    this.settled = true,
    this.trayTrailing = '',
    this.footer = '',
    this.worthSub = '',
  });

  factory SkinsHoleCard.fromJson(Map<String, dynamic> j) => SkinsHoleCard(
        hole: (j['hole'] as num?)?.toInt() ?? 0,
        par: (j['par'] as num?)?.toInt(),
        strokeIndex: (j['stroke_index'] as num?)?.toInt(),
        nine: j['nine'] as String? ?? '',
        thru: (j['thru'] as num?)?.toInt() ?? 0,
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        skinWorth: (j['skin_worth'] as num?)?.toDouble() ?? 0,
        isPool: j['is_pool'] as bool? ?? false,
        carry: j['carry'] as bool? ?? false,
        skinRules: j['skin_rules'] as String? ?? '',
        players: ((j['players'] as List?) ?? const [])
            .map((e) =>
                SkinsHolePlayer.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        scored: (j['scored'] as num?)?.toInt() ?? 0,
        holeComplete: j['hole_complete'] as bool? ?? false,
        riding: (j['riding'] as num?)?.toInt() ?? 1,
        carriedIn: (j['carried_in'] as num?)?.toInt() ?? 0,
        carriedFrom: (j['carried_from'] as num?)?.toInt(),
        holeValue: (j['hole_value'] as num?)?.toDouble() ?? 0,
        winnerId: (j['winner_id'] as num?)?.toInt(),
        winnerShort: j['winner_short'] as String?,
        stealBy: (j['steal_by'] as num?)?.toInt(),
        outcome: j['outcome'] as String? ?? 'pending',
        line: j['line'] as String? ?? '',
        ridesTo: j['rides_to'] as String? ?? '',
        ledger: ((j['ledger'] as List?) ?? const [])
            .map((e) =>
                SkinsLedgerRow.fromJson((e as Map).cast<String, dynamic>()))
            .toList(),
        skinsWon: (j['skins_won'] as num?)?.toInt() ?? 0,
        holesPlayed: (j['holes_played'] as num?)?.toInt() ?? 0,
        holesLeft: (j['holes_left'] as num?)?.toInt() ?? 0,
        roundOver: j['round_over'] as bool? ?? false,
        nextHole: (j['next_hole'] as num?)?.toInt(),
        acrossGroups: j['across_groups'] as bool? ?? false,
        settled: j['settled'] as bool? ?? true,
        trayTrailing: j['tray_trailing'] as String? ?? '',
        footer: j['footer'] as String? ?? '',
        worthSub: j['worth_sub'] as String? ?? '',
      );

  bool get staked => stake > 0;
}

class SkinsHolePlayer {
  final int playerId;
  final String name;
  final String short;
  final String first;

  /// Place on the CARD, which is what this golfer's colour follows.
  final int? rosterIndex;
  final int? courseHandicap;
  final int strokes;
  final int? gross;
  final int? net;

  /// A NATURAL birdie — the thing the steal rule turns on.
  final bool birdie;

  /// False for a golfer on the card who is not in the POOL: he has a score
  /// to enter and no net. Always true in round skins.
  final bool inPool;

  const SkinsHolePlayer({
    required this.playerId,
    required this.name,
    required this.short,
    required this.first,
    required this.rosterIndex,
    required this.courseHandicap,
    required this.strokes,
    required this.gross,
    required this.net,
    required this.birdie,
    this.inPool = true,
  });

  factory SkinsHolePlayer.fromJson(Map<String, dynamic> j) => SkinsHolePlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: j['name'] as String? ?? '',
        short: j['short'] as String? ?? '',
        first: j['first'] as String? ?? '',
        rosterIndex: (j['roster_index'] as num?)?.toInt(),
        courseHandicap: (j['course_handicap'] as num?)?.toInt(),
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
        birdie: j['birdie'] as bool? ?? false,
        inPool: j['in_pool'] as bool? ?? true,
      );
}

class SkinsLedgerRow {
  final int playerId;
  final String first;
  final int? rosterIndex;
  final int skinsWon;
  final int junkSkins;
  final int totalSkins;

  /// Won on THIS hole — the ticks the design draws white with a mint
  /// outline, against the filled ones for the rest.
  final int thisHole;
  final double money;

  const SkinsLedgerRow({
    required this.playerId,
    required this.first,
    required this.rosterIndex,
    required this.skinsWon,
    required this.junkSkins,
    required this.totalSkins,
    required this.thisHole,
    required this.money,
  });

  factory SkinsLedgerRow.fromJson(Map<String, dynamic> j) => SkinsLedgerRow(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        first: j['first'] as String? ?? '',
        rosterIndex: (j['roster_index'] as num?)?.toInt(),
        skinsWon: (j['skins_won'] as num?)?.toInt() ?? 0,
        junkSkins: (j['junk_skins'] as num?)?.toInt() ?? 0,
        totalSkins: (j['total_skins'] as num?)?.toInt() ?? 0,
        thisHole: (j['this_hole'] as num?)?.toInt() ?? 0,
        money: (j['money'] as num?)?.toDouble() ?? 0,
      );
}


// ---------------------------------------------------------------------------
// Triple Cup — the score-entry card for ONE hole
// ---------------------------------------------------------------------------

/// One tile in a match's strip: `t1` / `t2` won it, `halved`, `open` (not
/// played yet) or `dead` (after the close-out).
class TripleCupTile {
  final int hole;
  final String state;
  const TripleCupTile({required this.hole, required this.state});

  factory TripleCupTile.fromJson(Map<String, dynamic> j) => TripleCupTile(
        hole: j['hole'] as int? ?? 0,
        state: j['state'] as String? ?? 'open',
      );
}

/// One match on the hole: the hole's own result, and the match as of it.
///
/// One in the Fourball and the Foursomes, two in the Singles.
class TripleCupLine {
  final int matchNumber;
  final String segment;
  final List<String> names;

  /// This match has a result on this hole. False past its close-out, and
  /// before the hole is scored.
  final bool played;
  final bool dead;

  /// 1 or 2, or null for a halved hole.
  final int? winner;
  final String? reasonLabel;
  final int? figure1;
  final int? figure2;

  /// 1 or 2 — who is ahead (or won); null when level or halved.
  final int? leader;
  final String head;
  final String margin;
  final String sub;
  final bool decided;
  final List<TripleCupTile> tiles;

  const TripleCupLine({
    required this.matchNumber,
    required this.segment,
    required this.names,
    required this.played,
    required this.dead,
    required this.winner,
    required this.reasonLabel,
    required this.figure1,
    required this.figure2,
    required this.leader,
    required this.head,
    required this.margin,
    required this.sub,
    required this.decided,
    required this.tiles,
  });

  factory TripleCupLine.fromJson(Map<String, dynamic> j) {
    final r = j['reason'] as Map<String, dynamic>?;
    final names = (j['names'] as List? ?? const [])
        .map((e) => '$e').toList();
    return TripleCupLine(
      matchNumber: j['match_number'] as int? ?? 0,
      segment: j['segment'] as String? ?? '',
      names: [
        names.isNotEmpty ? names[0] : '',
        names.length > 1 ? names[1] : '',
      ],
      played: j['played'] as bool? ?? false,
      dead: j['dead'] as bool? ?? false,
      winner: j['winner'] as int?,
      reasonLabel: r?['label'] as String?,
      figure1: (r?['team1'] as num?)?.toInt(),
      figure2: (r?['team2'] as num?)?.toInt(),
      leader: j['leader'] as int?,
      head: j['head'] as String? ?? '',
      margin: j['margin'] as String? ?? '',
      sub: j['sub'] as String? ?? '',
      decided: j['decided'] as bool? ?? false,
      tiles: (j['tiles'] as List? ?? const [])
          .map((e) => TripleCupTile.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

/// A cup score: this group's four points, or the whole team cup.
///
/// The figures are the server's STRINGS (`1½`), and the points beside them
/// are only for the strip's geometry.
class TripleCupScore {
  final String label;
  final double team1Points;
  final double team2Points;
  final String team1;
  final String team2;
  final double total;
  final String line;

  /// `of 4` on the group's card; `12½ to win` on the whole cup's.
  final String aside;

  const TripleCupScore({
    required this.label,
    required this.team1Points,
    required this.team2Points,
    required this.team1,
    required this.team2,
    required this.total,
    required this.line,
    required this.aside,
  });

  factory TripleCupScore.fromJson(Map<String, dynamic> j) => TripleCupScore(
        label: (j['label'] ?? j['name'] ?? '') as String,
        team1Points: (j['team1_points'] as num?)?.toDouble() ?? 0,
        team2Points: (j['team2_points'] as num?)?.toDouble() ?? 0,
        team1: j['team1'] as String? ?? '0',
        team2: j['team2'] as String? ?? '0',
        total: (j['total'] as num?)?.toDouble() ?? 4,
        line: j['line'] as String? ?? '',
        aside: j['to_win'] as String? ??
            (j['of'] == null ? '' : 'of ${j['of']}'),
      );
}

class TripleCupNext {
  final String label;
  final String span;
  final String title;
  final String body;
  final String button;
  const TripleCupNext({
    required this.label,
    required this.span,
    required this.title,
    required this.body,
    required this.button,
  });

  factory TripleCupNext.fromJson(Map<String, dynamic> j) => TripleCupNext(
        label: j['label'] as String? ?? '',
        span: j['span'] as String? ?? '',
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        button: j['button'] as String? ?? '',
      );
}

class TripleCupMoney {
  final String label;
  final String stake;

  /// 1 or 2; null when the cup was halved and nothing changes hands.
  final int? winner;
  final String head;
  final String amount;
  final String line;
  const TripleCupMoney({
    required this.label,
    required this.stake,
    required this.winner,
    required this.head,
    required this.amount,
    required this.line,
  });

  factory TripleCupMoney.fromJson(Map<String, dynamic> j) => TripleCupMoney(
        label: j['label'] as String? ?? '',
        stake: j['stake'] as String? ?? '',
        winner: j['winner'] as int?,
        head: j['head'] as String? ?? '',
        amount: j['amount'] as String? ?? '',
        line: j['line'] as String? ?? '',
      );
}

class TripleCupCardPlayer {
  final int playerId;
  final String first;
  final int side;
  final int strokes;
  final int? gross;
  const TripleCupCardPlayer({
    required this.playerId,
    required this.first,
    required this.side,
    required this.strokes,
    required this.gross,
  });

  factory TripleCupCardPlayer.fromJson(Map<String, dynamic> j) =>
      TripleCupCardPlayer(
        playerId: j['player_id'] as int? ?? 0,
        first: j['first'] as String? ?? '',
        side: j['side'] as int? ?? 1,
        strokes: j['strokes'] as int? ?? 0,
        gross: j['gross'] as int?,
      );
}

/// Everything the Triple Cup tray draws for one hole.
///
/// **Every sentence arrives written** — what a halved match is worth, when a
/// cup can no longer be lost, who pays whom. Each is a rule, and a client
/// composing one would be a second opinion about it.
class TripleCupHoleCard {
  final int hole;
  final String segment;
  final String segmentLabel;
  final String span;
  final String kind;
  final bool tournament;
  final List<String> teamNames;

  /// The cup teams' colour NAMES, null on a casual cup.
  final List<String?> teamColours;
  final bool holeComplete;
  final bool showTiles;
  final List<TripleCupLine> lines;
  final TripleCupScore cup;
  final TripleCupScore? cupTotal;
  final TripleCupNext? next;
  final TripleCupMoney? money;
  final bool lastHole;
  final bool roundOver;
  final List<TripleCupCardPlayer> players;

  const TripleCupHoleCard({
    required this.hole,
    required this.segment,
    required this.segmentLabel,
    required this.span,
    required this.kind,
    required this.tournament,
    required this.teamNames,
    required this.teamColours,
    required this.holeComplete,
    required this.showTiles,
    required this.lines,
    required this.cup,
    required this.cupTotal,
    required this.next,
    required this.money,
    required this.lastHole,
    required this.roundOver,
    required this.players,
  });

  /// This golfer's strokes on the hole — the game's own allocation, and in
  /// the Foursomes the SIDE's.
  int? strokesFor(int playerId) {
    for (final p in players) {
      if (p.playerId == playerId) return p.strokes;
    }
    return null;
  }

  factory TripleCupHoleCard.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic>? m(String k) => j[k] as Map<String, dynamic>?;
    final names = (j['team_names'] as List? ?? const ['Team 1', 'Team 2'])
        .map((e) => '$e').toList();
    final cols = (j['team_colours'] as List? ?? const [null, null])
        .map((e) => e as String?).toList();
    return TripleCupHoleCard(
      hole: j['hole'] as int? ?? 0,
      segment: j['segment'] as String? ?? '',
      segmentLabel: j['segment_label'] as String? ?? '',
      span: j['span'] as String? ?? '',
      kind: j['kind'] as String? ?? '',
      tournament: j['tournament'] as bool? ?? false,
      teamNames: [
        names.isNotEmpty ? names[0] : 'Team 1',
        names.length > 1 ? names[1] : 'Team 2',
      ],
      teamColours: [
        cols.isNotEmpty ? cols[0] : null,
        cols.length > 1 ? cols[1] : null,
      ],
      holeComplete: j['hole_complete'] as bool? ?? false,
      showTiles: j['show_tiles'] as bool? ?? true,
      lines: (j['lines'] as List? ?? const [])
          .map((e) => TripleCupLine.fromJson(e as Map<String, dynamic>))
          .toList(),
      cup: TripleCupScore.fromJson(m('cup') ?? const {}),
      cupTotal: m('cup_total') == null
          ? null : TripleCupScore.fromJson(m('cup_total')!),
      next: m('next') == null ? null : TripleCupNext.fromJson(m('next')!),
      money: m('money') == null ? null : TripleCupMoney.fromJson(m('money')!),
      lastHole: j['last_hole'] as bool? ?? false,
      roundOver: j['round_over'] as bool? ?? false,
      players: (j['players'] as List? ?? const [])
          .map((e) => TripleCupCardPlayer.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}


// ---------------------------------------------------------------------------
// Mini Singles Bracket — the score-entry card for ONE hole
// ---------------------------------------------------------------------------

/// One hole tile in a match's strip: `p1` / `p2` won it, `halved`, `open`
/// or `dead` (after a close-out).
class MiniSinglesTile {
  final int hole;
  final String state;
  const MiniSinglesTile({required this.hole, required this.state});

  factory MiniSinglesTile.fromJson(Map<String, dynamic> j) => MiniSinglesTile(
        hole: j['hole'] as int? ?? 0,
        state: j['state'] as String? ?? 'open',
      );
}

/// One match live on the hole: the hole's own result and the match as of it.
class MiniSinglesBlock {
  final String key;

  /// `Semi 1`, `Semi 2`, `Finals`, `3rd place`.
  final String title;
  final List<String> names;

  /// A back-nine match against a semi that is still level: the opponent
  /// cannot be named yet, and the match is scored all the same.
  final bool tbd;
  final bool played;

  /// 1 or 2, or null for a halved hole.
  final int? winner;
  final String? reasonLabel;
  final int? figure1;
  final int? figure2;

  /// Non-empty when the match was over BEFORE this hole: the block is this
  /// one line, and the hole is stroke play only for these two.
  final String overLine;
  final int? leader;
  final String head;
  final String margin;
  final String sub;
  final bool decided;
  final List<MiniSinglesTile> tiles;

  const MiniSinglesBlock({
    required this.key,
    required this.title,
    required this.names,
    required this.tbd,
    required this.played,
    required this.winner,
    required this.reasonLabel,
    required this.figure1,
    required this.figure2,
    required this.overLine,
    required this.leader,
    required this.head,
    required this.margin,
    required this.sub,
    required this.decided,
    required this.tiles,
  });

  factory MiniSinglesBlock.fromJson(Map<String, dynamic> j) {
    final r = j['reason'] as Map<String, dynamic>?;
    final names =
        (j['names'] as List? ?? const []).map((e) => '$e').toList();
    return MiniSinglesBlock(
      key: j['key'] as String? ?? '',
      title: j['title'] as String? ?? '',
      names: [
        names.isNotEmpty ? names[0] : '',
        names.length > 1 ? names[1] : '',
      ],
      tbd: j['tbd'] as bool? ?? false,
      played: j['played'] as bool? ?? false,
      winner: j['winner'] as int?,
      reasonLabel: r?['label'] as String?,
      figure1: (r?['p1'] as num?)?.toInt(),
      figure2: (r?['p2'] as num?)?.toInt(),
      overLine: j['over_line'] as String? ?? '',
      leader: j['leader'] as int?,
      head: j['head'] as String? ?? '',
      margin: j['margin'] as String? ?? '',
      sub: j['sub'] as String? ?? '',
      decided: j['decided'] as bool? ?? false,
      tiles: (j['tiles'] as List? ?? const [])
          .map((e) => MiniSinglesTile.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class MiniSinglesResultRow {
  final String name;
  final String place;
  final String amount;

  /// `up`, `level` or `dn`.
  final String tone;
  const MiniSinglesResultRow({
    required this.name,
    required this.place,
    required this.amount,
    required this.tone,
  });

  factory MiniSinglesResultRow.fromJson(Map<String, dynamic> j) =>
      MiniSinglesResultRow(
        name: j['name'] as String? ?? '',
        place: j['place'] as String? ?? '',
        amount: j['amount'] as String? ?? '',
        tone: j['tone'] as String? ?? 'level',
      );
}

class MiniSinglesCardPlayer {
  final int playerId;
  final String first;
  final int strokes;
  const MiniSinglesCardPlayer({
    required this.playerId,
    required this.first,
    required this.strokes,
  });

  factory MiniSinglesCardPlayer.fromJson(Map<String, dynamic> j) =>
      MiniSinglesCardPlayer(
        playerId: j['player_id'] as int? ?? 0,
        first: j['first'] as String? ?? '',
        strokes: j['strokes'] as int? ?? 0,
      );
}

/// Everything the Mini Singles tray draws for one hole.
///
/// **Every sentence arrives written**, because each is a rule: when a semi
/// plays on, what a halved finals does to the money, who goes through.
class MiniSinglesHoleCard {
  final int hole;

  /// 1 or 2 in a tournament; null for a casual bracket.
  final int? day;
  final String label;
  final String trailing;
  final bool holeComplete;
  final List<MiniSinglesBlock> blocks;

  final String? nextLabel;
  final String? nextTitle;
  final String? nextBody;
  final String? nextButton;
  final String? winnerLabel;
  final String? winnerName;
  final String? winnerLine;
  final List<MiniSinglesResultRow> result;
  final String resultLine;
  final bool lastHole;
  final bool roundOver;
  final List<MiniSinglesCardPlayer> players;

  const MiniSinglesHoleCard({
    required this.hole,
    required this.day,
    required this.label,
    required this.trailing,
    required this.holeComplete,
    required this.blocks,
    required this.nextLabel,
    required this.nextTitle,
    required this.nextBody,
    required this.nextButton,
    required this.winnerLabel,
    required this.winnerName,
    required this.winnerLine,
    required this.result,
    required this.resultLine,
    required this.lastHole,
    required this.roundOver,
    required this.players,
  });

  /// This golfer's strokes on the hole, in the match he is IN on it — which
  /// changes at the turn because his opponent does.
  int? strokesFor(int playerId) {
    for (final p in players) {
      if (p.playerId == playerId) return p.strokes;
    }
    return null;
  }

  factory MiniSinglesHoleCard.fromJson(Map<String, dynamic> j) {
    final next = j['next'] as Map<String, dynamic>?;
    final winner = j['winner'] as Map<String, dynamic>?;
    final result = j['result'] as Map<String, dynamic>?;
    return MiniSinglesHoleCard(
      hole: j['hole'] as int? ?? 0,
      day: j['day'] as int?,
      label: j['label'] as String? ?? '',
      trailing: j['trailing'] as String? ?? '',
      holeComplete: j['hole_complete'] as bool? ?? false,
      blocks: (j['blocks'] as List? ?? const [])
          .map((e) => MiniSinglesBlock.fromJson(e as Map<String, dynamic>))
          .toList(),
      nextLabel: next?['label'] as String?,
      nextTitle: next?['title'] as String?,
      nextBody: next?['body'] as String?,
      nextButton: next?['button'] as String?,
      winnerLabel: winner?['label'] as String?,
      winnerName: winner?['name'] as String?,
      winnerLine: winner?['line'] as String?,
      result: (result?['rows'] as List? ?? const [])
          .map((e) =>
              MiniSinglesResultRow.fromJson(e as Map<String, dynamic>))
          .toList(),
      resultLine: result?['line'] as String? ?? '',
      lastHole: j['last_hole'] as bool? ?? false,
      roundOver: j['round_over'] as bool? ?? false,
      players: (j['players'] as List? ?? const [])
          .map((e) =>
              MiniSinglesCardPlayer.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

// ── Triple Nassau score-entry card ──────────────────────────────────────────
// `services.triple_nassau.triple_nassau_hole_card`. Three Nassau matches on
// one hole; every figure and sentence is the server's.

class TripleNassauPill {
  final String text;
  /// The opponent these strokes are against, or null for a pill that names
  /// nobody (`plays off scratch`, `gets 14`).
  final int? vsId;
  const TripleNassauPill({required this.text, this.vsId});
  factory TripleNassauPill.fromJson(Map<String, dynamic> j) =>
      TripleNassauPill(
          text: j['text'] as String? ?? '', vsId: j['vs_id'] as int?);
}

class TripleNassauCardPlayer {
  final int playerId;
  final int seat;
  final String name;
  final String first;
  final String short;
  final int? courseHandicap;
  final int? gross;
  final List<TripleNassauPill> pills;
  /// One entry per stroke on THIS hole: the opponent it is against, or null
  /// where the game gives one allowance for both matches.
  final List<int?> dots;
  final int strokes;
  final String strokeText;
  const TripleNassauCardPlayer({
    required this.playerId,
    required this.seat,
    required this.name,
    required this.first,
    required this.short,
    this.courseHandicap,
    this.gross,
    this.pills = const [],
    this.dots = const [],
    this.strokes = 0,
    this.strokeText = '',
  });
  factory TripleNassauCardPlayer.fromJson(Map<String, dynamic> j) =>
      TripleNassauCardPlayer(
        playerId: j['player_id'] as int? ?? 0,
        seat: j['seat'] as int? ?? 0,
        name: j['name'] as String? ?? '',
        first: j['first'] as String? ?? '',
        short: j['short'] as String? ?? '',
        courseHandicap: j['course_handicap'] as int?,
        gross: j['gross'] as int?,
        pills: (j['pills'] as List? ?? const [])
            .map((e) => TripleNassauPill.fromJson(e as Map<String, dynamic>))
            .toList(),
        dots: (j['dots'] as List? ?? const []).map((e) => e as int?).toList(),
        strokes: j['strokes'] as int? ?? 0,
        strokeText: j['stroke_text'] as String? ?? '',
      );
}

class TripleNassauChip {
  final String label;
  final String value;
  /// `live`, `pending` (a press that starts on a later hole) or `final`.
  final String state;
  final int? leaderId;
  final bool manual;
  const TripleNassauChip({
    required this.label,
    required this.value,
    required this.state,
    this.leaderId,
    this.manual = false,
  });
  factory TripleNassauChip.fromJson(Map<String, dynamic> j) =>
      TripleNassauChip(
        label: j['label'] as String? ?? '',
        value: j['value'] as String? ?? '',
        state: j['state'] as String? ?? 'live',
        leaderId: j['leader_id'] as int?,
        manual: j['manual'] as bool? ?? false,
      );
}

class TripleNassauCardMatch {
  final String gameType;
  final List<int> playerIds;
  final List<String> names;
  final List<int?> nets;
  final int? winnerId;
  final bool halved;
  final List<TripleNassauChip> chips;
  /// The hole a manual press would start on, or null when none is on offer.
  final int? pressStart;
  const TripleNassauCardMatch({
    required this.gameType,
    required this.playerIds,
    required this.names,
    required this.nets,
    this.winnerId,
    this.halved = false,
    this.chips = const [],
    this.pressStart,
  });
  bool get decided => winnerId != null || halved;
  factory TripleNassauCardMatch.fromJson(Map<String, dynamic> j) =>
      TripleNassauCardMatch(
        gameType: j['game_type'] as String? ?? '',
        playerIds:
            (j['player_ids'] as List? ?? const []).map((e) => e as int).toList(),
        names:
            (j['names'] as List? ?? const []).map((e) => '$e').toList(),
        nets: (j['nets'] as List? ?? const []).map((e) => e as int?).toList(),
        winnerId: j['winner_id'] as int?,
        halved: j['halved'] as bool? ?? false,
        chips: (j['chips'] as List? ?? const [])
            .map((e) => TripleNassauChip.fromJson(e as Map<String, dynamic>))
            .toList(),
        pressStart: j['press_start'] as int?,
      );
}

class TripleNassauMoney {
  final int playerId;
  final String name;
  final double amount;
  const TripleNassauMoney(
      {required this.playerId, required this.name, required this.amount});
  factory TripleNassauMoney.fromJson(Map<String, dynamic> j) =>
      TripleNassauMoney(
        playerId: j['player_id'] as int? ?? 0,
        name: j['name'] as String? ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
      );
}

class TripleNassauHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int thru;
  final String title;
  final double stake;
  final double pressStake;
  final List<TripleNassauCardPlayer> players;
  final List<TripleNassauCardMatch> matches;
  final int scored;
  final bool holeComplete;
  final List<TripleNassauMoney> money;
  final List<String> pays;
  final bool roundOver;
  final int? nextHole;
  const TripleNassauHoleCard({
    required this.hole,
    this.par,
    this.strokeIndex,
    this.thru = 0,
    this.title = 'Triple Nassau',
    this.stake = 0,
    this.pressStake = 0,
    this.players = const [],
    this.matches = const [],
    this.scored = 0,
    this.holeComplete = false,
    this.money = const [],
    this.pays = const [],
    this.roundOver = false,
    this.nextHole,
  });
  factory TripleNassauHoleCard.fromJson(Map<String, dynamic> j) =>
      TripleNassauHoleCard(
        hole: j['hole'] as int? ?? 0,
        par: j['par'] as int?,
        strokeIndex: j['stroke_index'] as int?,
        thru: j['thru'] as int? ?? 0,
        title: j['title'] as String? ?? 'Triple Nassau',
        stake: (j['stake'] as num?)?.toDouble() ?? 0,
        pressStake: (j['press_stake'] as num?)?.toDouble() ?? 0,
        players: (j['players'] as List? ?? const [])
            .map((e) =>
                TripleNassauCardPlayer.fromJson(e as Map<String, dynamic>))
            .toList(),
        matches: (j['matches'] as List? ?? const [])
            .map((e) =>
                TripleNassauCardMatch.fromJson(e as Map<String, dynamic>))
            .toList(),
        scored: j['scored'] as int? ?? 0,
        holeComplete: j['hole_complete'] as bool? ?? false,
        money: (j['money'] as List? ?? const [])
            .map((e) => TripleNassauMoney.fromJson(e as Map<String, dynamic>))
            .toList(),
        pays: (j['pays'] as List? ?? const []).map((e) => '$e').toList(),
        roundOver: j['round_over'] as bool? ?? false,
        nextHole: j['next_hole'] as int?,
      );
}

// ── Mini Singles, group of three — score-entry card ─────────────────────────
// `services.three_person_match.three_person_hole_card`. Points over the front
// (and while 2nd is level), then the finals; every figure and sentence is the
// server's.

class M3Player {
  final int playerId;
  final int seat;
  final String name;
  final String first;
  final String short;
  final int? courseHandicap;
  final int? gross;
  /// `points`, `finalist` or `third`.
  final String role;
  final String? pts;
  final int? net;
  final int strokes;
  const M3Player({
    required this.playerId,
    required this.seat,
    required this.name,
    required this.first,
    required this.short,
    this.courseHandicap,
    this.gross,
    this.role = 'points',
    this.pts,
    this.net,
    this.strokes = 0,
  });
  factory M3Player.fromJson(Map<String, dynamic> j) => M3Player(
        playerId: j['player_id'] as int? ?? 0,
        seat: j['seat'] as int? ?? 0,
        name: j['name'] as String? ?? '',
        first: j['first'] as String? ?? '',
        short: j['short'] as String? ?? '',
        courseHandicap: j['course_handicap'] as int?,
        gross: j['gross'] as int?,
        role: j['role'] as String? ?? 'points',
        pts: j['pts'] as String?,
        net: j['net'] as int?,
        strokes: j['strokes'] as int? ?? 0,
      );
}

class M3TableRow {
  final int playerId;
  final String place;
  final String name;
  final String first;
  final int? net;
  final String? pts;
  final String total;
  final bool mint;
  const M3TableRow({
    required this.playerId,
    required this.place,
    required this.name,
    required this.first,
    this.net,
    this.pts,
    required this.total,
    this.mint = false,
  });
  factory M3TableRow.fromJson(Map<String, dynamic> j) => M3TableRow(
        playerId: j['player_id'] as int? ?? 0,
        place: j['place'] as String? ?? '',
        name: j['name'] as String? ?? '',
        first: j['first'] as String? ?? '',
        net: j['net'] as int?,
        pts: j['pts'] as String?,
        total: j['total'] as String? ?? '0',
        mint: j['mint'] as bool? ?? false,
      );
}

class M3Tile {
  final int hole;
  /// `a` (the leader won it), `b`, `h` (halved) or `x` (not played).
  final String state;
  const M3Tile({required this.hole, required this.state});
  factory M3Tile.fromJson(Map<String, dynamic> j) => M3Tile(
      hole: j['hole'] as int? ?? 0, state: j['state'] as String? ?? 'x');
}

class M3Finals {
  final int aId;
  final int bId;
  final List<String> names;
  final List<int?> nets;
  final int? winnerId;
  final bool halved;
  final int? leaderId;
  final String leader;
  final String standing;
  final int thru;
  final int toPlay;
  final bool closed;
  final List<M3Tile> tiles;
  final String overLine;
  const M3Finals({
    required this.aId,
    required this.bId,
    required this.names,
    required this.nets,
    this.winnerId,
    this.halved = false,
    this.leaderId,
    this.leader = '',
    this.standing = '',
    this.thru = 0,
    this.toPlay = 9,
    this.closed = false,
    this.tiles = const [],
    this.overLine = '',
  });
  factory M3Finals.fromJson(Map<String, dynamic> j) => M3Finals(
        aId: j['a_id'] as int? ?? 0,
        bId: j['b_id'] as int? ?? 0,
        names: (j['names'] as List? ?? const []).map((e) => '$e').toList(),
        nets: (j['nets'] as List? ?? const []).map((e) => e as int?).toList(),
        winnerId: j['winner_id'] as int?,
        halved: j['halved'] as bool? ?? false,
        leaderId: j['leader_id'] as int?,
        leader: j['leader'] as String? ?? '',
        standing: j['standing'] as String? ?? '',
        thru: j['thru'] as int? ?? 0,
        toPlay: j['to_play'] as int? ?? 9,
        closed: j['closed'] as bool? ?? false,
        tiles: (j['tiles'] as List? ?? const [])
            .map((e) => M3Tile.fromJson(e as Map<String, dynamic>))
            .toList(),
        overLine: j['over_line'] as String? ?? '',
      );
}

class M3FinalsCard {
  final String names;
  final String text;
  const M3FinalsCard({required this.names, required this.text});
  factory M3FinalsCard.fromJson(Map<String, dynamic> j) => M3FinalsCard(
      names: j['names'] as String? ?? '', text: j['text'] as String? ?? '');
}

class M3ResultRow {
  final int playerId;
  final String name;
  final String place;
  final double? net;
  const M3ResultRow(
      {required this.playerId,
      required this.name,
      required this.place,
      this.net});
  factory M3ResultRow.fromJson(Map<String, dynamic> j) => M3ResultRow(
        playerId: j['player_id'] as int? ?? 0,
        name: j['name'] as String? ?? '',
        place: j['place'] as String? ?? '',
        net: (j['net'] as num?)?.toDouble(),
      );
}

class MiniSinglesThreeCard {
  final int hole;
  final int? par;
  /// `points` or `finals`.
  final String phase;
  final bool playOn;
  final int thru;
  final double pot;
  final double entry;
  final List<M3Player> players;
  final int scored;
  final bool holeComplete;
  final String pillText;
  final String pillSub;
  final int? pillLeaderId;
  final List<MapEntry<String, String>> totals;
  final List<M3TableRow> table;
  final String line;
  final List<M3FinalsCard> finalsCards;
  final M3Finals? finals;
  final String? nextTitle;
  final String? nextLine;
  final int? winnerId;
  final String? winnerName;
  final String? winnerText;
  final List<M3ResultRow> result;
  final bool hasResult;
  final bool roundOver;
  final int? nextHole;

  const MiniSinglesThreeCard({
    required this.hole,
    this.par,
    this.phase = 'points',
    this.playOn = false,
    this.thru = 0,
    this.pot = 0,
    this.entry = 0,
    this.players = const [],
    this.scored = 0,
    this.holeComplete = false,
    this.pillText = '',
    this.pillSub = '',
    this.pillLeaderId,
    this.totals = const [],
    this.table = const [],
    this.line = '',
    this.finalsCards = const [],
    this.finals,
    this.nextTitle,
    this.nextLine,
    this.winnerId,
    this.winnerName,
    this.winnerText,
    this.result = const [],
    this.hasResult = false,
    this.roundOver = false,
    this.nextHole,
  });

  bool get isFinals => phase == 'finals';

  /// The strokes THIS golfer gets on this hole, in the phase being played.
  int? strokesFor(int pid) {
    for (final p in players) {
      if (p.playerId == pid) return p.strokes;
    }
    return null;
  }

  factory MiniSinglesThreeCard.fromJson(Map<String, dynamic> j) {
    final pill = (j['pill'] as Map?)?.cast<String, dynamic>() ?? const {};
    final winner = (j['winner'] as Map?)?.cast<String, dynamic>();
    final result = (j['result'] as Map?)?.cast<String, dynamic>();
    final next = (j['next'] as Map?)?.cast<String, dynamic>();
    final finals = (j['finals'] as Map?)?.cast<String, dynamic>();
    return MiniSinglesThreeCard(
      hole: j['hole'] as int? ?? 0,
      par: j['par'] as int?,
      phase: j['phase'] as String? ?? 'points',
      playOn: j['play_on'] as bool? ?? false,
      thru: j['thru'] as int? ?? 0,
      pot: (j['pot'] as num?)?.toDouble() ?? 0,
      entry: (j['entry'] as num?)?.toDouble() ?? 0,
      players: (j['players'] as List? ?? const [])
          .map((e) => M3Player.fromJson(e as Map<String, dynamic>))
          .toList(),
      scored: j['scored'] as int? ?? 0,
      holeComplete: j['hole_complete'] as bool? ?? false,
      pillText: pill['text'] as String? ?? '',
      pillSub: pill['sub'] as String? ?? '',
      pillLeaderId: pill['leader_id'] as int?,
      totals: (j['totals'] as List? ?? const [])
          .map((e) => MapEntry('${(e as Map)['first']}', '${e['total']}'))
          .toList(),
      table: (j['table'] as List? ?? const [])
          .map((e) => M3TableRow.fromJson(e as Map<String, dynamic>))
          .toList(),
      line: j['line'] as String? ?? '',
      finalsCards: (j['finals_cards'] as List? ?? const [])
          .map((e) => M3FinalsCard.fromJson(e as Map<String, dynamic>))
          .toList(),
      finals: finals == null ? null : M3Finals.fromJson(finals),
      nextTitle: next?['title'] as String?,
      nextLine: next?['line'] as String?,
      winnerId: winner?['player_id'] as int?,
      winnerName: winner?['name'] as String?,
      winnerText: winner?['text'] as String?,
      result: (result?['rows'] as List? ?? const [])
          .map((e) => M3ResultRow.fromJson(e as Map<String, dynamic>))
          .toList(),
      hasResult: result != null,
      roundOver: j['round_over'] as bool? ?? false,
      nextHole: j['next_hole'] as int?,
    );
  }
}

// ── Solo games — score-entry card ───────────────────────────────────────────
// `services.solo.solo_hole_card`: one golfer against par, as of the hole.
// Every figure and sentence is the server's.

class SoloChip {
  final String label;
  final String text;
  /// `live`, `pending` or `final`.
  final String state;
  /// 1 = the golfer, 2 = par, null = level.
  final int? leader;
  const SoloChip(
      {required this.label,
      required this.text,
      required this.state,
      this.leader});
  factory SoloChip.fromJson(Map<String, dynamic> j) => SoloChip(
        label: j['label'] as String? ?? '',
        text: j['text'] as String? ?? '',
        state: j['state'] as String? ?? 'live',
        leader: j['leader'] as int?,
      );
}

class SoloTile {
  final int hole;
  /// `w` (the golfer won it), `l`, `h` or `x` (not played).
  final String state;
  final bool dimmed;
  const SoloTile({required this.hole, required this.state, this.dimmed = false});
  factory SoloTile.fromJson(Map<String, dynamic> j) => SoloTile(
        hole: j['hole'] as int? ?? 0,
        state: j['state'] as String? ?? 'x',
        dimmed: j['dimmed'] as bool? ?? false,
      );
}

class SoloHoleCard {
  final int hole;
  final int? par;
  final int? strokeIndex;
  final int thru;
  /// `stroke`, `nassau` or `match`.
  final String variant;
  final String title;
  final int netPercent;
  final int playerId;
  final String name;
  final String first;
  final int? courseHandicap;
  final int? gross;
  final int? net;
  final int strokes;
  final int strokesTotal;
  final String siRange;
  final bool holeComplete;
  final bool roundOver;
  final int? nextHole;
  /// `won`, `halved`, `lost`, or null before the hole is played.
  final String? result;

  // stroke play
  final String strokeWord;
  final String toParText;
  final int toPar;
  final int grossTotal;
  final int netTotal;
  final int strokeThru;
  // nassau
  final List<SoloChip> chips;
  // match
  final String matchStanding;
  final String matchShort;
  final int? matchLeader;
  final int matchThru;
  final int matchToPlay;
  final List<SoloTile> tiles;
  final String overLine;
  final String afterLine;
  // the final card, on the last hole
  final String finalLine;
  final String finalSub;
  final String finalCard;
  final String finalNote;

  const SoloHoleCard({
    required this.hole,
    this.par,
    this.strokeIndex,
    this.thru = 0,
    this.variant = 'stroke',
    this.title = 'Solo',
    this.netPercent = 100,
    this.playerId = 0,
    this.name = '',
    this.first = '',
    this.courseHandicap,
    this.gross,
    this.net,
    this.strokes = 0,
    this.strokesTotal = 0,
    this.siRange = '',
    this.holeComplete = false,
    this.roundOver = false,
    this.nextHole,
    this.result,
    this.strokeWord = '',
    this.toParText = '',
    this.toPar = 0,
    this.grossTotal = 0,
    this.netTotal = 0,
    this.strokeThru = 0,
    this.chips = const [],
    this.matchStanding = '',
    this.matchShort = '',
    this.matchLeader,
    this.matchThru = 0,
    this.matchToPlay = 0,
    this.tiles = const [],
    this.overLine = '',
    this.afterLine = '',
    this.finalLine = '',
    this.finalSub = '',
    this.finalCard = '',
    this.finalNote = '',
  });

  bool get hasFinal => finalLine.isNotEmpty;

  factory SoloHoleCard.fromJson(Map<String, dynamic> j) {
    final g = (j['golfer'] as Map?)?.cast<String, dynamic>() ?? const {};
    final st = (j['stroke'] as Map?)?.cast<String, dynamic>() ?? const {};
    final nas = (j['nassau'] as Map?)?.cast<String, dynamic>() ?? const {};
    final mt = (j['match'] as Map?)?.cast<String, dynamic>() ?? const {};
    final fin = (j['final'] as Map?)?.cast<String, dynamic>() ?? const {};
    return SoloHoleCard(
      hole: j['hole'] as int? ?? 0,
      par: j['par'] as int?,
      strokeIndex: j['stroke_index'] as int?,
      thru: j['thru'] as int? ?? 0,
      variant: j['variant'] as String? ?? 'stroke',
      title: j['title'] as String? ?? 'Solo',
      netPercent: j['net_percent'] as int? ?? 100,
      playerId: g['player_id'] as int? ?? 0,
      name: g['name'] as String? ?? '',
      first: g['first'] as String? ?? '',
      courseHandicap: g['course_handicap'] as int?,
      gross: g['gross'] as int?,
      net: g['net'] as int?,
      strokes: g['strokes'] as int? ?? 0,
      strokesTotal: g['strokes_total'] as int? ?? 0,
      siRange: g['si_range'] as String? ?? '',
      holeComplete: j['hole_complete'] as bool? ?? false,
      roundOver: j['round_over'] as bool? ?? false,
      nextHole: j['next_hole'] as int?,
      result: j['result'] as String?,
      strokeWord: st['word'] as String? ?? '',
      toParText: st['to_par_text'] as String? ?? '',
      toPar: st['to_par'] as int? ?? 0,
      grossTotal: st['gross_total'] as int? ?? 0,
      netTotal: st['net_total'] as int? ?? 0,
      strokeThru: st['thru'] as int? ?? 0,
      chips: (nas['chips'] as List? ?? const [])
          .map((e) => SoloChip.fromJson(e as Map<String, dynamic>))
          .toList(),
      matchStanding: mt['standing'] as String? ?? '',
      matchShort: mt['short'] as String? ?? '',
      matchLeader: mt['leader'] as int?,
      matchThru: mt['thru'] as int? ?? 0,
      matchToPlay: mt['to_play'] as int? ?? 0,
      tiles: (mt['tiles'] as List? ?? const [])
          .map((e) => SoloTile.fromJson(e as Map<String, dynamic>))
          .toList(),
      overLine: mt['over_line'] as String? ?? '',
      afterLine: mt['after_line'] as String? ?? '',
      finalLine: fin['line'] as String? ?? '',
      finalSub: fin['sub'] as String? ?? '',
      finalCard: fin['card'] as String? ?? '',
      finalNote: fin['note'] as String? ?? '',
    );
  }
}


/// One row of Settings > Following: somebody who follows me, I follow, or
/// who is asking.  `status` is `requested` or `approved`.
class FollowRow {
  final int id;
  final int userId;
  final String name;
  final String status;
  /// Normalized phone of a golfer I follow, so the golfer sheet can match it
  /// to a roster entry.  Empty on the requests and followers lists.
  final String phone;
  /// "Playing now · Claremont, thru 7" — only for a golfer I follow.
  final String? playingNow;

  const FollowRow({
    required this.id,
    required this.userId,
    required this.name,
    required this.status,
    this.phone = '',
    this.playingNow,
  });

  bool get isApproved => status == 'approved';

  factory FollowRow.fromJson(Map<String, dynamic> j) {
    final pn = j['playing_now'] as Map<String, dynamic>?;
    return FollowRow(
      id: j['id'] as int,
      userId: j['user_id'] as int,
      name: j['name'] as String? ?? '',
      status: j['status'] as String? ?? 'requested',
      phone: j['phone'] as String? ?? '',
      playingNow: pn == null
          ? null
          : 'Playing now · ${pn['course']}, thru ${pn['thru']}',
    );
  }
}

/// GET /api/following/.
class FollowingData {
  final List<FollowRow> requests;
  final List<FollowRow> following;
  final List<FollowRow> followers;
  final int followerCount;

  const FollowingData({
    this.requests = const [],
    this.following = const [],
    this.followers = const [],
    this.followerCount = 0,
  });

  static const empty = FollowingData();

  /// My follow of the golfer with this phone, or null.
  FollowRow? followOf(String? phone) {
    final n = normalizedPhone(phone);
    if (n.isEmpty) return null;
    for (final f in following) {
      if (f.phone == n) return f;
    }
    return null;
  }

  factory FollowingData.fromJson(Map<String, dynamic> j) {
    List<FollowRow> rows(String k) => [
          for (final r in (j[k] as List? ?? const []))
            FollowRow.fromJson(r as Map<String, dynamic>)
        ];
    return FollowingData(
      requests: rows('requests'),
      following: rows('following'),
      followers: rows('followers'),
      followerCount: j['follower_count'] as int? ?? 0,
    );
  }
}

/// A phone reduced to E.164 the way the server does (US default), so a roster
/// number and a followed golfer's number compare equal.
String normalizedPhone(String? raw) {
  final d = (raw ?? '').replaceAll(RegExp(r'[^0-9+]'), '');
  if (d.isEmpty) return '';
  if (d.startsWith('+')) return d;
  final digits = d.replaceAll('+', '');
  if (digits.length == 10) return '+1$digits';
  if (digits.length == 11 && digits.startsWith('1')) return '+$digits';
  return '+$digits';
}

// ---------------------------------------------------------------------------
// Six Point Scotch (`services/six_point_scotch.py`)
// ---------------------------------------------------------------------------

/// A side of the match: named by BOTH golfers' initials (`PL/LS`), never by
/// its colour.
class ScotchSide {
  final int side;
  final String label;
  final List<String> names;
  final List<int> playerIds;
  const ScotchSide({
    required this.side,
    required this.label,
    required this.names,
    required this.playerIds,
  });

  factory ScotchSide.fromJson(Map<String, dynamic> j) => ScotchSide(
        side: (j['side'] as num?)?.toInt() ?? 1,
        label: (j['label'] as String?) ?? '',
        names: [for (final n in (j['names'] as List?) ?? const []) '$n'],
        playerIds: [
          for (final n in (j['player_ids'] as List?) ?? const [])
            (n as num).toInt()
        ],
      );
}

/// One of the four categories on a hole, as the tray lists it.
class ScotchCategory {
  final String key;
  final String label;
  final int points;
  final int? winner;
  final bool cancelled;
  final bool pending;
  final String reason;
  final String tag;
  const ScotchCategory({
    required this.key,
    required this.label,
    required this.points,
    required this.winner,
    required this.cancelled,
    required this.pending,
    required this.reason,
    required this.tag,
  });

  factory ScotchCategory.fromJson(Map<String, dynamic> j) => ScotchCategory(
        key: (j['key'] as String?) ?? '',
        label: (j['label'] as String?) ?? '',
        points: (j['points'] as num?)?.toInt() ?? 0,
        winner: (j['winner'] as num?)?.toInt(),
        cancelled: j['cancelled'] as bool? ?? false,
        pending: j['pending'] as bool? ?? false,
        reason: (j['reason'] as String?) ?? '',
        tag: (j['tag'] as String?) ?? '',
      );
}

class ScotchPlayer {
  final int playerId;
  final String name;
  final String first;
  final String short;
  final int side;
  final int par;
  final int strokes;
  final int? gross;
  final int? net;
  const ScotchPlayer({
    required this.playerId,
    required this.name,
    required this.first,
    required this.short,
    required this.side,
    required this.par,
    required this.strokes,
    required this.gross,
    required this.net,
  });

  factory ScotchPlayer.fromJson(Map<String, dynamic> j) => ScotchPlayer(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? '',
        first: (j['first'] as String?) ?? '',
        short: (j['short'] as String?) ?? '',
        side: (j['side'] as num?)?.toInt() ?? 1,
        par: (j['par'] as num?)?.toInt() ?? 4,
        strokes: (j['strokes'] as num?)?.toInt() ?? 0,
        gross: (j['gross'] as num?)?.toInt(),
        net: (j['net'] as num?)?.toInt(),
      );
}

class ScotchClosestAnswer {
  final bool answered;
  final int? playerId;
  final bool nobody;
  const ScotchClosestAnswer(
      {required this.answered, required this.playerId, required this.nobody});

  factory ScotchClosestAnswer.fromJson(Map<String, dynamic> j) =>
      ScotchClosestAnswer(
        answered: j['answered'] as bool? ?? false,
        playerId: (j['player_id'] as num?)?.toInt(),
        nobody: j['nobody'] as bool? ?? false,
      );
}

/// The hole's result line: `PL/LS 1 – 4 JM/RH · JM/RH +3`, or the Umby bar.
class ScotchHoleLine {
  final int s1;
  final int s2;
  final int diff;
  final bool umby;
  final int? umbySide;
  final String text;
  final String umbyText;
  const ScotchHoleLine({
    required this.s1,
    required this.s2,
    required this.diff,
    required this.umby,
    required this.umbySide,
    required this.text,
    required this.umbyText,
  });

  factory ScotchHoleLine.fromJson(Map<String, dynamic> j) => ScotchHoleLine(
        s1: (j['s1'] as num?)?.toInt() ?? 0,
        s2: (j['s2'] as num?)?.toInt() ?? 0,
        diff: (j['diff'] as num?)?.toInt() ?? 0,
        umby: j['umby'] as bool? ?? false,
        umbySide: (j['umby_side'] as num?)?.toInt(),
        text: (j['text'] as String?) ?? '',
        umbyText: (j['umby_text'] as String?) ?? '',
      );
}

class ScotchPressOffer {
  final bool called;
  final int fromHole;
  final int down;
  final String text;
  const ScotchPressOffer({
    required this.called,
    required this.fromHole,
    required this.down,
    required this.text,
  });

  factory ScotchPressOffer.fromJson(Map<String, dynamic> j) =>
      ScotchPressOffer(
        called: j['called'] as bool? ?? false,
        fromHole: (j['from_hole'] as num?)?.toInt() ?? 0,
        down: (j['down'] as num?)?.toInt() ?? 0,
        text: (j['text'] as String?) ?? '',
      );
}

class ScotchMoney {
  final int playerId;
  final String name;
  final String first;
  final int side;
  final double net;
  final String text;
  const ScotchMoney({
    required this.playerId,
    required this.name,
    required this.first,
    required this.side,
    required this.net,
    required this.text,
  });

  factory ScotchMoney.fromJson(Map<String, dynamic> j) => ScotchMoney(
        playerId: (j['player_id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? '',
        first: (j['first'] as String?) ?? '',
        side: (j['side'] as num?)?.toInt() ?? 1,
        net: (j['net'] as num?)?.toDouble() ?? 0,
        text: (j['text'] as String?) ?? '',
      );
}

/// Everything the Six Point Scotch tray draws for one hole. Every figure and
/// sentence arrives decided — the categories, the Umby, the match, the money —
/// so nothing here works out a point.
/// Twist / re-twist on one hole (`twist` on the hole card). The server says
/// who tees off first, who may twist and what the hole is worth.
class ScotchTwist {
  final bool on;
  final int level; // 0 none, 1 twist ×2, 2 re-twist ×4
  final int mult;
  final bool canSet;
  final String? leaderLabel;
  final String? trailingLabel;
  final String text;
  const ScotchTwist({
    required this.on,
    required this.level,
    required this.mult,
    required this.canSet,
    required this.leaderLabel,
    required this.trailingLabel,
    required this.text,
  });

  static const off = ScotchTwist(
      on: false,
      level: 0,
      mult: 1,
      canSet: false,
      leaderLabel: null,
      trailingLabel: null,
      text: '');

  factory ScotchTwist.fromJson(Map<String, dynamic> j) => ScotchTwist(
        on: j['on'] as bool? ?? false,
        level: (j['level'] as num?)?.toInt() ?? 0,
        mult: (j['mult'] as num?)?.toInt() ?? 1,
        canSet: j['can_set'] as bool? ?? false,
        leaderLabel: j['leader_label'] as String?,
        trailingLabel: j['trailing_label'] as String?,
        text: (j['text'] as String?) ?? '',
      );
}

class ScotchHoleCard {
  final int hole;
  final int? par;
  final bool umbyOn;
  final double stake;
  final String pressMode;
  final String handicapMode;
  final int netPercent;
  final bool isFinal;
  final List<ScotchSide> sides;
  final List<ScotchPlayer> players;
  final List<ScotchCategory> categories;
  final ScotchClosestAnswer closest;
  final bool complete;
  final bool needsClosest;
  final bool settled;
  final ScotchHoleLine? holeLine;
  final ScotchTwist twist;

  /// Keyed by side number; only the side that may press (or has) is present.
  final Map<int, ScotchPressOffer> press;
  final String matchText;
  final int matchValue;
  final int? matchLeader;
  final int matchAfter;
  final List<ScotchMoney> money;

  const ScotchHoleCard({
    required this.hole,
    required this.par,
    required this.umbyOn,
    required this.stake,
    required this.pressMode,
    required this.handicapMode,
    required this.netPercent,
    required this.isFinal,
    required this.sides,
    required this.players,
    required this.categories,
    required this.closest,
    required this.complete,
    required this.needsClosest,
    required this.settled,
    required this.holeLine,
    this.twist = ScotchTwist.off,
    required this.press,
    required this.matchText,
    required this.matchValue,
    required this.matchLeader,
    required this.matchAfter,
    required this.money,
  });

  factory ScotchHoleCard.fromJson(Map<String, dynamic> j) {
    final m = (j['match'] as Map?)?.cast<String, dynamic>() ?? const {};
    final press = <int, ScotchPressOffer>{};
    ((j['press'] as Map?) ?? const {}).forEach((k, v) {
      press[int.tryParse('$k') ?? 0] =
          ScotchPressOffer.fromJson((v as Map).cast<String, dynamic>());
    });
    return ScotchHoleCard(
      hole: (j['hole'] as num?)?.toInt() ?? 0,
      par: (j['par'] as num?)?.toInt(),
      umbyOn: j['umby_on'] as bool? ?? true,
      stake: (j['stake'] as num?)?.toDouble() ?? 0,
      pressMode: (j['press_mode'] as String?) ?? 'off',
      handicapMode: (j['handicap_mode'] as String?) ?? 'strokes_off',
      netPercent: (j['net_percent'] as num?)?.toInt() ?? 100,
      isFinal: j['final'] as bool? ?? false,
      sides: [
        for (final e in (j['sides'] as List?) ?? const [])
          ScotchSide.fromJson((e as Map).cast<String, dynamic>())
      ],
      players: [
        for (final e in (j['players'] as List?) ?? const [])
          ScotchPlayer.fromJson((e as Map).cast<String, dynamic>())
      ],
      categories: [
        for (final e in (j['categories'] as List?) ?? const [])
          ScotchCategory.fromJson((e as Map).cast<String, dynamic>())
      ],
      closest: j['closest'] is Map
          ? ScotchClosestAnswer.fromJson(
              (j['closest'] as Map).cast<String, dynamic>())
          : const ScotchClosestAnswer(
              answered: false, playerId: null, nobody: false),
      complete: j['complete'] as bool? ?? false,
      needsClosest: j['needs_closest'] as bool? ?? false,
      settled: j['settled'] as bool? ?? false,
      holeLine: j['hole_line'] is Map
          ? ScotchHoleLine.fromJson(
              (j['hole_line'] as Map).cast<String, dynamic>())
          : null,
      twist: j['twist'] is Map
          ? ScotchTwist.fromJson((j['twist'] as Map).cast<String, dynamic>())
          : ScotchTwist.off,
      press: press,
      matchText: (m['text'] as String?) ?? '',
      matchValue: (m['value'] as num?)?.toInt() ?? 0,
      matchLeader: (m['leader'] as num?)?.toInt(),
      matchAfter: (m['after'] as num?)?.toInt() ?? 0,
      money: [
        for (final e in (j['money'] as List?) ?? const [])
          ScotchMoney.fromJson((e as Map).cast<String, dynamic>())
      ],
    );
  }

  ScotchSide? sideOf(int playerId) {
    for (final s in sides) {
      if (s.playerIds.contains(playerId)) return s;
    }
    return null;
  }

  ScotchPlayer? player(int id) {
    for (final p in players) {
      if (p.playerId == id) return p;
    }
    return null;
  }
}
