import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
// Hide google_fonts' own `Config` — it collides with our app's Config.
import 'package:google_fonts/google_fonts.dart' hide Config;
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api/client.dart';
import 'config.dart';
import 'theme/halved_brand.dart';

import 'local/local_database.dart';
import 'sync/sync_service.dart';
import 'providers/auth_provider.dart';
import 'providers/round_provider.dart';
import 'providers/message_provider.dart';
import 'providers/settings_provider.dart';
import 'services/push_service.dart';
import 'screens/forty_balls_setup_screen.dart';
import 'screens/swat_teams_screen.dart';
import 'screens/stableford_setup_screen.dart';
import 'screens/tilt_setup_screen.dart';
import 'screens/scotch_setup_screen.dart';
import 'screens/wolf_hammer_setup_screen.dart';
import 'screens/login_screen.dart';
import 'screens/otp_verify_screen.dart';
import 'screens/profile_setup_screen.dart';
import 'screens/onboarding_wizard.dart';
import 'screens/tournament_list_screen.dart';
import 'screens/round_screen.dart';
import 'screens/round_feed_screen.dart';
import 'widgets/keyboard_done_bar.dart';
import 'widgets/round_landscape_scorecard.dart';
import 'screens/sixes_setup_screen.dart';
import 'screens/points_531_setup_screen.dart';
import 'screens/vegas_setup_screen.dart';
import 'screens/fourball_setup_screen.dart';
import 'screens/points_531_screen.dart';
import 'screens/skins_setup_screen.dart';
import 'screens/spots_setup_screen.dart';
import 'screens/poker_golf_setup_screen.dart';
import 'screens/honors_setup_screen.dart';
import 'screens/skins_screen.dart';
import 'screens/wolf_setup_screen.dart';
import 'screens/wolf_screen.dart';
import 'screens/rabbit_setup_screen.dart';
import 'screens/rabbit_screen.dart';
import 'screens/banker_settlement_screen.dart';
import 'screens/banker_setup_screen.dart';
import 'screens/banker_screen.dart';
import 'screens/sequoya_threes_setup_screen.dart';
import 'screens/sequoya_threes_screen.dart';
import 'screens/sequoya_threes_settlement_screen.dart';
import 'screens/survivor_setup_screen.dart';
import 'screens/survivor_screen.dart';
import 'screens/triple_cup_setup_screen.dart';
import 'screens/triple_cup_screen.dart';
import 'screens/enter_card_screen.dart';
import 'screens/round_groups_screen.dart';
import 'screens/multi_skins_setup_screen.dart';
import 'screens/multi_skins_screen.dart';
import 'screens/nassau_setup_screen.dart';
import 'screens/triple_nassau_setup_screen.dart';
import 'screens/annandale_friday_setup_screen.dart';
import 'screens/triple_nassau_screen.dart';
import 'screens/nassau_screen.dart';
import 'screens/leaderboard_screen.dart';
import 'utils/stop_watching.dart';
import 'screens/casual_rounds_list_screen.dart';
import 'screens/support_lookup_screen.dart';
import 'screens/game_suggestion_screen.dart';
import 'utils/deep_links.dart';
import 'utils/route_observer.dart';
import 'screens/better_ball_setup_screen.dart';
import 'screens/hot_spot_setup_screen.dart';
import 'screens/day_bet_setup_screen.dart';
import 'screens/round_side_games_screen.dart';
import 'screens/irish_rumble_setup_screen.dart';
import 'screens/pink_ball_setup_screen.dart';
import 'screens/pink_ball_screen.dart';
import 'screens/tournament_low_net_setup_screen.dart';
import 'screens/solo_setup_screen.dart';
import 'screens/setup_round_players_screen.dart';
import 'screens/tournament_leaderboard_screen.dart';
import 'screens/team_play_leaderboard_screen.dart';
import 'screens/team_play_score_entry_screen.dart';
import 'screens/team_play_settlement_screen.dart';
import 'screens/match_play_setup_screen.dart';
import 'screens/match_play_screen.dart';
import 'screens/course_search_screen.dart';
import 'screens/score_entry_screen.dart';
import 'screens/three_person_match_setup_screen.dart';
import 'screens/home_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/quota_nassau_screen.dart';
import 'screens/confirm_tees_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/following_screen.dart';
import 'screens/manage_courses_screen.dart';

/// The app-wide Halved brand theme (docs/Halved-Brand-Guidelines.md): light
/// sage surface, pine structure, bright-mint reserved for CTAs / the FAB, and
/// Schibsted Grotesk (headings) + Spline Sans (body). Selected state stays ONE
/// thing app-wide — pine fill, white text — per the earlier design reviews.
///
/// The palette + reusable widgets live in theme/halved_brand.dart; this wires
/// the same tokens into the global ThemeData so every screen inherits them.
ThemeData _halvedTheme(Brightness brightness) {
  // Dark mode is currently unused (themeMode is forced light); keep a basic
  // seeded dark theme so the app still compiles if it's ever enabled.
  if (brightness == Brightness.dark) {
    return ThemeData(
      colorScheme:
          ColorScheme.fromSeed(seedColor: Halved.pine, brightness: brightness),
      useMaterial3: true,
    );
  }

  final scheme = ColorScheme.fromSeed(
    seedColor: Halved.pine,
    brightness: Brightness.light,
  ).copyWith(
    primary:        Halved.pine,
    onPrimary:      Colors.white,
    secondary:      Halved.mint,
    onSecondary:    Colors.white,
    tertiary:       Halved.brightMint,
    onTertiary:     Halved.deepPine,
    surface:        Halved.card,      // white cards / sheets / dialogs
    onSurface:      Halved.deepPine,
    onSurfaceVariant: Halved.muted,
    outline:        const Color(0xFFB7C3BB),
    outlineVariant: Halved.cardBorder,
    surfaceContainerLowest:  Colors.white,
    surfaceContainerLow:     const Color(0xFFF4F7F4),
    surfaceContainer:        const Color(0xFFEDF2ED),
    surfaceContainerHigh:    const Color(0xFFE7EEE8),
    surfaceContainerHighest: const Color(0xFFE1EAE2),
    error:          Halved.warning,
  );

  // Body/labels in Spline Sans; headings (display/headline/title) in Schibsted
  // Grotesk. Sizes come from the M3 defaults; only the family + weight change.
  final spline = GoogleFonts.splineSansTextTheme();
  TextStyle grotesk(TextStyle? s) =>
      GoogleFonts.schibstedGrotesk(textStyle: s, fontWeight: FontWeight.w600);
  final textTheme = spline.copyWith(
    displayLarge:   grotesk(spline.displayLarge),
    displayMedium:  grotesk(spline.displayMedium),
    displaySmall:   grotesk(spline.displaySmall),
    headlineLarge:  grotesk(spline.headlineLarge),
    headlineMedium: grotesk(spline.headlineMedium),
    headlineSmall:  grotesk(spline.headlineSmall),
    titleLarge:     grotesk(spline.titleLarge),
    titleMedium:    grotesk(spline.titleMedium),
    titleSmall:     grotesk(spline.titleSmall),
  ).apply(bodyColor: Halved.deepPine, displayColor: Halved.deepPine);

  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: Halved.surface,
    textTheme: textTheme,
    dividerTheme: const DividerThemeData(color: Halved.cardBorder),
    appBarTheme: AppBarTheme(
      backgroundColor: Halved.surface,
      foregroundColor: Halved.deepPine,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      iconTheme: const IconThemeData(color: Halved.deepPine),
      titleTextStyle: GoogleFonts.schibstedGrotesk(
          fontSize: 20, fontWeight: FontWeight.w600, color: Halved.deepPine),
    ),
    cardTheme: CardThemeData(
      color: Halved.card,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Halved.rCard),
        side: const BorderSide(color: Halved.cardBorder, width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Halved.card,
      selectedColor: Halved.pine,
      side: const BorderSide(color: Halved.cardBorder),
      showCheckmark: false,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Halved.rChip),
      ),
      // Normal / bare chips: deep-pine label on the white fill. A plain
      // TextStyle (not WidgetStateTextStyle) is required — non-interactive
      // Chips don't resolve a stateful style, so its colour fell back to null
      // and the label rendered white-on-white.
      labelStyle: const TextStyle(
          color: Halved.deepPine, fontWeight: FontWeight.w500),
      // Selected ChoiceChip/FilterChip fill pine (dark) → white label so it
      // stays readable. (GameSelectableChip sets its own colours regardless.)
      secondaryLabelStyle: const TextStyle(
          color: Colors.white, fontWeight: FontWeight.w600),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Halved.pine,
        side: const BorderSide(color: Halved.pine, width: 1.5),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.surface),
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? scheme.onPrimary
                : scheme.onSurface),
      ),
    ),
    // FAB is a primary "create" action → bright-mint CTA, deep-pine icon/label.
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Halved.brightMint,
      foregroundColor: Halved.deepPine,
    ),
  );
}

/// Global navigator key — lets AuthProvider redirect to /login on 401
/// from outside the widget tree.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// True once the splash has handed off to a real screen (home or login), so
/// deep-link navigation can safely push on top without the splash's
/// pushReplacement clobbering it. Watched deep-links wait for this.
bool gDeepLinkReady = false;

/// Nothing before `runApp` may hang the app.
///
/// **Apple rejected 2.11.0 (48) for "a white screen" on an iPad Air.** That is
/// the exact shape of a `main()` that awaits work before its first frame: no
/// widget is drawn until every await returns, so one call that never returns
/// is a frozen white screen with no error, no crash report and nothing on
/// screen to explain it. `try/catch` does not help — it catches a throw, and a
/// hang is not a throw.
///
/// So every startup await is timeboxed, and the app draws either way. A failed
/// or slow step degrades to the state it would have had anyway: no cached
/// session is a login screen, no settings are the defaults.
///
/// Three seconds because this runs before anything is visible: long enough for
/// a slow cold start on an old device, short enough that a hang reads as a
/// slow launch rather than a broken app.
Future<void> _boot(String what, Future<void> Function() step) async {
  try {
    await step().timeout(const Duration(seconds: 3));
  } catch (e) {
    // Deliberately swallowed. Every caller is optional for the first frame,
    // and there is nowhere to report to yet — the alternative is the white
    // screen this exists to prevent.
    debugPrint('startup: $what skipped — $e');
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load the real build version from the bundle so Config.appVersion matches
  // pubspec (drives the About dialog + the force-upgrade compatibility check).
  await _boot('config', Config.init);

  // sqflite's method channel only works on iOS/Android.
  // On macOS / Windows / Linux we need the FFI implementation instead.
  if (!Platform.isAndroid && !Platform.isIOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // Open the local SQLite database before anything else runs.
  final localDb = LocalDatabase();
  await _boot('local database', localDb.init);

  final auth = AuthProvider();
  await _boot('session', auth.restoreSession);

  final settings = SettingsProvider();
  await _boot('settings', settings.load);

  // **Draw first.** Everything below is optional for the first frame, and
  // Firebase in particular is the likeliest thing to sit there: this app has
  // never successfully registered an iOS FCM token in production, so its
  // behaviour on a fresh review device is exactly the unknown that must not
  // be able to hold the UI hostage.
  runApp(GolfApp(auth: auth, localDb: localDb, settings: settings));

  // Push notifications (FCM). Guarded — a build without the native Firebase
  // setup simply has no push; the app runs normally.
  await _boot('firebase', PushService.initFirebase);
  PushService.attach(auth, navigatorKey);

  // Universal links (halved.golf/watch/<token>/ → open the round's leaderboard).
  // Guarded — no-op on platforms/builds without the association set up.
  unawaited(DeepLinkService(auth).start());
}

/// Setup-screen route args may be a plain int (the foursome/round id) or a Map
/// `{'id': int, 'returnToHub': bool}` (round creation / "Edit Configuration",
/// which lands back on the /round launch page).  These read either shape.
int _routeId(Object? a) =>
    a is Map ? (a['id'] ?? a['foursomeId'] ?? a['roundId']) as int : a as int;
bool _routeReturnToHub(Object? a) => a is Map && a['returnToHub'] == true;

class GolfApp extends StatefulWidget {
  final AuthProvider     auth;
  final LocalDatabase    localDb;
  final SettingsProvider settings;

  const GolfApp({
    super.key,
    required this.auth,
    required this.localDb,
    required this.settings,
  });

  @override
  State<GolfApp> createState() => _GolfAppState();
}

class _GolfAppState extends State<GolfApp> {
  /// Tracks the previous logged-in state so `_onAuthChanged` can fire the
  /// logout redirect only on an actual logged-in → logged-out transition.
  /// Without this flag, `AuthProvider.login()`'s first `notifyListeners()`
  /// (which fires while `_token` is still null, just to show the spinner)
  /// would be treated as a logout and would `pushNamedAndRemoveUntil('/login')`,
  /// disposing the LoginScreen mid-submit.  The in-flight submit would then
  /// complete on a `mounted == false` widget and silently skip the
  /// navigation to `/tournaments`, forcing the user to sign in twice.
  bool _wasLoggedIn = false;

  @override
  void initState() {
    super.initState();
    _wasLoggedIn = widget.auth.isLoggedIn;
    widget.auth.addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    widget.auth.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    final isLoggedIn = widget.auth.isLoggedIn;
    if (_wasLoggedIn && !isLoggedIn) {
      // Clear cached data on sign-out so another user doesn't see it.
      widget.localDb.clearAll();
      navigatorKey.currentState?.pushNamedAndRemoveUntil(
        '/login',
        (_) => false,
      );
    }
    _wasLoggedIn = isLoggedIn;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: widget.auth),
        ChangeNotifierProvider.value(value: widget.settings),

        // SyncService: monitors connectivity + drains the pending queue.
        // Created once; updated when the auth token changes.
        ChangeNotifierProxyProvider<AuthProvider, SyncService>(
          create: (ctx) => SyncService(
            db:     widget.localDb,
            client: widget.auth.client,
          ),
          update: (_, auth, prev) => prev!..updateClient(auth.client),
        ),

        // RoundProvider now receives both the local DB and the SyncService.
        ChangeNotifierProxyProvider2<AuthProvider, SyncService, RoundProvider>(
          create: (ctx) => RoundProvider(
            widget.auth.client,
            widget.localDb,
            ctx.read<SyncService>(),
          ),
          update: (_, auth, __, prev) {
            prev!.updateClient(auth.client);
            // On sign-out, drop the previous user's cached round/scorecard so a
            // different login on this device doesn't see stale data.
            if (!auth.isLoggedIn) prev.clearForLogout();
            return prev;
          },
        ),

        // MessageProvider: per-round chat/event feed (one round at a time).
        ChangeNotifierProxyProvider2<AuthProvider, SyncService, MessageProvider>(
          create: (ctx) => MessageProvider(
            widget.auth.client,
            widget.localDb,
            ctx.read<SyncService>(),
          ),
          update: (_, auth, __, prev) => prev!..updateClient(auth.client),
        ),
      ],
      child: MaterialApp(
        navigatorKey:         navigatorKey,
        scaffoldMessengerKey: scaffoldMessengerKey,
        // Lets screens (e.g. the casual rounds list) refresh when the user
        // navigates back to them.
        navigatorObservers:   [appRouteObserver],
        title: 'Halved',
        debugShowCheckedModeBanner: false,
        // Cap the OS "Larger Text" accessibility setting so an extreme system
        // font size can't blow up the score-grid / leaderboard layouts. We still
        // HONOR smaller/moderate bumps (up to 1.3x) — this only clamps the top
        // end; it does not force text small. Applied app-wide via the builder so
        // every screen inherits the clamped MediaQuery.
        builder: (context, child) {
          final mq = MediaQuery.of(context);
          // The 10-key numeric pad has NO return key, and Flutter has no input
          // accessory — so a screen that raises one and keeps its buttons near
          // the bottom traps the user with no way to dismiss it. Wrapped here
          // rather than on the 34 screens that raise a numeric keyboard, so no
          // screen can have the bug, including ones not written yet.
          //
          // **Order matters here.** KeyboardDismissal reports a bottom inset
          // 44 larger so every Scaffold leaves a row free for the Done bar
          // instead of being painted over. It has to be the INNER wrapper: the
          // text-scale MediaQuery below rebuilds its data from `mq`, so with
          // the two the other way round it threw the inflated inset away and
          // the bar covered the round-chat composer again — the exact bug the
          // inset was added to fix, reintroduced by nesting.
          final Widget scaled = MediaQuery(
            data: mq.copyWith(
              textScaler: mq.textScaler.clamp(
                minScaleFactor: 1.0,
                maxScaleFactor: 1.3,
              ),
            ),
            child: KeyboardDismissal(child: child!),
          );
          // Which backend this build is talking to, named on screen.
          //
          // RELEASE BUILDS NEVER SHOW IT — the App Store app is untouched.
          // The case worth shouting about is a debug build wired to PROD (red),
          // because USE_LOCAL defaults to false: a plain `flutter run` hits
          // Railway, and test data lands in the real account looking exactly
          // like local data.
          //
          // bottomStart on purpose. The conventional top-right corner is where
          // the app bar actions live — including "Settle up" — so a ribbon
          // there would cover the buttons it exists to help you test.
          // A RELEASE build pointed at PRODUCTION is the App Store app —
          // untouched, no ribbon. A release build pointed anywhere ELSE is a
          // test build on a real phone, and it has to say so: forgetting
          // `--dart-define=API_BASE=...` silently sends the whole session to
          // Railway, and nothing on screen distinguished that from local. It
          // cost an evening of debugging a feature that was never once being
          // exercised, and a real Twilio SMS, before the missing flag surfaced.
          if (kReleaseMode && Config.isProd) return scaled;
          // **App Store screenshots.** Release mode is not available for a
          // simulator, so a 6.9" store shot has to come off a profile build —
          // and a profile build at production wears the RED ribbon, which is
          // worse in a listing than the green one. This is the opt-out, and it
          // is explicit on purpose: nobody loses the warning by forgetting a
          // flag, only by typing one.
          //
          //   flutter build ios --simulator --profile \
          //     --dart-define=SCREENSHOTS=true
          if (const bool.fromEnvironment('SCREENSHOTS') && Config.isProd) {
            return scaled;
          }
          return Banner(
            message : Config.backendLabel,
            location: BannerLocation.bottomStart,
            color   : Config.isProd
                ? const Color(0xFFC62828)   // red: real data
                : const Color(0xFF2E7D32),  // green: safe to break
            child: scaled,
          );
        },
        theme:     _halvedTheme(Brightness.light),
        darkTheme: _halvedTheme(Brightness.dark),
        // The app's visuals are built around a light "paper scorecard" look
        // (white score-grid fills, hardcoded inks). Pin to light mode so Halved
        // always renders correctly even when the phone is set to dark mode.
        // (Revisit if/when the full theme-aware color refactor lands.)
        themeMode: ThemeMode.light,
        initialRoute: '/splash',
        // Always boot through '/splash', regardless of the route the platform
        // hands us here. Two reasons:
        //  1. When the app is COLD-LAUNCHED from a universal link (tapping a
        //     watch link with the app closed), Flutter's WidgetsApp uses the
        //     platform's defaultRouteName — e.g. '/watch/<token>/' — as the
        //     initial route, OVERRIDING our `initialRoute: '/splash'`. That
        //     path has no case in `_router`, so it returned null and this
        //     callback produced an EMPTY initial stack: splash never ran, the
        //     auth gate never routed to '/tournaments', and the stack bottomed
        //     out on a LoginScreen (via onUnknownRoute) with nothing sane for
        //     Back to pop to. Forcing '/splash' restores the normal boot; the
        //     app_links DeepLinkService handles the watch link separately once
        //     we're past the splash, pushing the leaderboard on top of the hub.
        //  2. It also stops Flutter from splitting '/splash' into
        //     ['/', '/splash'] and silently pushing a LoginScreen at the bottom
        //     of the stack (via the onGenerateRoute default case).
        onGenerateInitialRoutes: (initialRoute) {
          final route = _router(const RouteSettings(name: '/splash'));
          return route == null ? const [] : [route];
        },
        onGenerateRoute: _router,
        onUnknownRoute: (settings) {
          // Last-resort fallback — log loudly so we catch any future
          // navigation to an unregistered route.  Don't return null
          // (that crashes the navigator); show LoginScreen but with a
          // real name so popUntil can still find it deliberately.
          debugPrint('[NAV-UNKNOWN] route=${settings.name} args=${settings.arguments}');
          developer.log(
            '[NAV-UNKNOWN] route=${settings.name} args=${settings.arguments}',
            name: 'NAV',
          );
          return MaterialPageRoute(
            settings: const RouteSettings(name: '/unknown'),
            builder: (_) => const LoginScreen(),
          );
        },
      ),
    );
  }

  // ---- Version check helpers ----

  /// Called when the splash animation finishes.  Checks client/server version
  /// compatibility and shows a blocking dialog when the app needs updating,
  /// then routes to login or tournaments.  Any network error is silently
  /// swallowed so an offline first launch still works.
  Future<void> _navigateAfterSplash() async {
    final destination = widget.auth.isLoggedIn ? '/home' : '/login';

    try {
      // Use a short timeout so a slow server doesn't delay the startup.
      const shortTimeout = Duration(seconds: 8);
      final client = const ApiClient();          // no auth needed
      final data = await client.getVersion().timeout(shortTimeout);
      final minVersion = (data['min_client_version'] as String?) ?? '1.0.0';

      if (_isVersionOutdated(Config.appVersion, minVersion)) {
        final ctx = navigatorKey.currentContext;
        if (ctx != null) {
          // HARD block: non-dismissible, no way past it, and we never navigate
          // into the app. The only action opens the App Store to update.
          await showDialog<void>(
            context: ctx,
            barrierDismissible: false,
            builder: (dialogCtx) => PopScope(
              canPop: false,
              child: AlertDialog(
                title: const Text('Update Required'),
                content: Text(
                  'This version of the app (${Config.appVersion}) is no longer '
                  'supported.\n\nPlease update to version $minVersion or later '
                  'to continue.',
                ),
                actions: [
                  FilledButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse(Config.appStoreUrl),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.system_update),
                    label: const Text('Update'),
                  ),
                ],
              ),
            ),
          );
        }
        // Outdated builds never proceed into the app (the dialog above blocks
        // when a context exists; this guards the no-context edge too).
        return;
      }
    } catch (_) {
      // Network unavailable or server error — proceed without blocking.
    }

    navigatorKey.currentState?.pushReplacementNamed(destination);
    // The app is now on a real screen — safe for a stashed watch deep-link to
    // push the round leaderboard on top.
    gDeepLinkReady = true;
  }

  /// Returns true if [current] is strictly older than [minimum].
  /// Compares dot-separated integer segments, e.g. "1.0.0" vs "1.1.0".
  bool _isVersionOutdated(String current, String minimum) {
    int _seg(String v, int i) {
      final parts = v.split('.');
      return i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0;
    }
    for (int i = 0; i < 3; i++) {
      final c = _seg(current, i);
      final m = _seg(minimum, i);
      if (c < m) return true;
      if (c > m) return false;
    }
    return false; // equal
  }

  Route<dynamic>? _router(RouteSettings settings) {
    // Helper: always propagate `settings` to the MaterialPageRoute so the
    // navigator preserves route names.  Without this, `r.settings.name`
    // comes back null on every route and popUntil predicates like
    // `r.settings.name == '/tournaments'` are dead — the navigator pops
    // all the way down to whatever happens to be at the bottom of the
    // stack, which is how users were ending up on a hidden LoginScreen.
    MaterialPageRoute<dynamic> page(WidgetBuilder builder) =>
        MaterialPageRoute(settings: settings, builder: builder);

    switch (settings.name) {
      case '/splash':
        return page((_) => SplashScreen(
              onComplete: () => _navigateAfterSplash(),
            ));
      case '/login':
        return page((_) => const LoginScreen());
      case '/verify-otp':
        final args = settings.arguments as Map? ?? const {};
        return page((_) => OtpVerifyScreen(
              phone:     args['phone'] as String? ?? '',
              name:      args['name'] as String?,
              debugCode: args['debugCode'] as String?,
            ));
      case '/profile-setup':
        return page((_) => const ProfileSetupScreen());
      case '/onboarding':
        return page((_) => const OnboardingWizard());
      case '/home':
        return page((_) => const HomeScreen());
      case '/tournaments':
        return page((_) => const TournamentListScreen());
      case '/casual-rounds':
        return page((_) => const CasualRoundsListScreen());
      case '/support-lookup':
        return page((_) => const SupportLookupScreen());
      case '/suggest-game':
        return page((_) => const GameSuggestionScreen());
      case '/settings':
        return page((_) => const SettingsScreen());
      case '/following':
        return page((_) => const FollowingScreen());
      case '/manage-courses':
        return page((_) => const ManageCoursesScreen());
      case '/round':
        final a = settings.arguments;
        final roundId = a is Map ? a['roundId'] as int : a as int;
        final enter = a is Map && a['enter'] == true;
        return page((_) => RoundScreen(roundId: roundId, enterScores: enter));
      case '/round-feed':
        // Arguments may be a plain int (roundId) or a Map with {roundId, title}.
        final args = settings.arguments;
        final roundId = args is Map ? args['roundId'] as int : args as int;
        final title   = args is Map ? args['title'] as String? : null;
        return page((_) => RoundFeedScreen(roundId: roundId, title: title));
      case '/sixes-setup':
        return page((_) => SixesSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/points-531-setup':
        return page((_) => Points531SetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/triple-nassau-setup':
        return page((_) => TripleNassauSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/triple-nassau':
        return page((_) => TripleNassauScreen(
              foursomeId: settings.arguments as int));
      case '/annandale-friday-setup':
        return page((_) => AnnandaleFridaySetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/vegas-setup':
        return page((_) => VegasSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/fourball-setup':
        return page((_) => FourballSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/points-531':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: Points531Screen(foursomeId: foursomeId)));
      case '/skins-setup':
        // Args may be a plain int (foursomeId) or a Map with
        // {'id': int, 'returnToHub': bool} (round creation / Edit Config).
        final a = settings.arguments;
        final foursomeId  = a is Map ? a['id'] as int : a as int;
        final returnToHub = a is Map && a['returnToHub'] == true;
        return page((_) => SkinsSetupScreen(
              foursomeId: foursomeId, returnToHub: returnToHub));
      case '/skins':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: SkinsScreen(foursomeId: foursomeId)));
      case '/spots-setup':
        final a = settings.arguments;
        final foursomeId  = a is Map ? a['id'] as int : a as int;
        final returnToHub = a is Map && a['returnToHub'] == true;
        return page((_) => SpotsSetupScreen(
              foursomeId: foursomeId, returnToHub: returnToHub));
      case '/poker-golf-setup':
        final a = settings.arguments;
        final foursomeId  = a is Map ? a['id'] as int : a as int;
        final returnToHub = a is Map && a['returnToHub'] == true;
        return page((_) => PokerGolfSetupScreen(
              foursomeId: foursomeId, returnToHub: returnToHub));
      case '/honors-setup':
        // Side game: args are {'id': int, 'returnToHub': bool} (or a plain int).
        final a = settings.arguments;
        final foursomeId  = a is Map ? a['id'] as int : a as int;
        final returnToHub = a is! Map || a['returnToHub'] == true;
        return page((_) => HonorsSetupScreen(
              foursomeId: foursomeId, returnToHub: returnToHub));
      case '/wolf-setup':
        return page((_) => WolfSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/wolf':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: WolfScreen(foursomeId: foursomeId)));
      case '/rabbit-setup':
        return page((_) => RabbitSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/rabbit':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: RabbitScreen(foursomeId: foursomeId)));
      case '/banker-setup':
        return page((_) => BankerSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/banker':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: BankerScreen(foursomeId: foursomeId)));
      case '/banker-settlement':
        return page((_) => BankerSettlementScreen(
              foursomeId: _routeId(settings.arguments)));
      case '/sequoya-threes-setup':
        return page((_) => SequoyaThreesSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/sequoya-threes':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: SequoyaThreesScreen(foursomeId: foursomeId)));
      case '/sequoya-threes-settlement':
        return page((_) => SequoyaThreesSettlementScreen(
              foursomeId: _routeId(settings.arguments)));
      case '/survivor-setup':
        return page((_) => SurvivorSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/survivor':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: SurvivorScreen(foursomeId: foursomeId)));
      case '/triple-cup-setup':
        return page((_) => TripleCupSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/triple-cup':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: TripleCupScreen(foursomeId: foursomeId)));
      case '/round-groups':
        return page((_) =>
            RoundGroupsScreen(roundId: _routeId(settings.arguments)));
      // Typing in a paper card. A whole card on one screen, because that is
      // the shape of the piece of paper the TD is reading.
      case '/enter-card':
        return page((_) =>
            EnterCardScreen(foursomeId: _routeId(settings.arguments)));
      case '/multi-skins-setup':
        return page((_) => MultiSkinsSetupScreen(
              roundId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/multi-skins':
        final roundId = settings.arguments as int;
        return page((_) => MultiSkinsScreen(roundId: roundId));
      case '/nassau-setup':
        return page((_) => NassauSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/nassau-setup-18':
        return page((_) => NassauSetupScreen(
              foursomeId: _routeId(settings.arguments),
              overallOnly: true,
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/claremont-setup':
        return page((_) => NassauSetupScreen(
              foursomeId: _routeId(settings.arguments),
              claremont: true,
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/nassau-nine-setup':
        return page((_) => NassauSetupScreen(
              foursomeId: _routeId(settings.arguments),
              singleMatch: true,
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/nassau':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: NassauScreen(foursomeId: foursomeId)));
      case '/leaderboard':
        // Arguments may be a plain int (legacy) or a Map with
        // {'roundId': int, 'initialTabKey': String?}.
        final args = settings.arguments;
        final roundId = args is Map ? args['roundId'] as int : args as int;
        final initialTabKey =
            args is Map ? args['initialTabKey'] as String? : null;
        // Present only when the viewer is just WATCHING the round.
        final watchingName = args is Map ? args['watchingName'] as String? : null;
        return page((_) => LeaderboardScreen(
              roundId: roundId,
              initialTabKey: initialTabKey,
              watching: watchingName == null
                  ? null
                  : WatchingInfo(
                      name: watchingName,
                      viaFollow: (args as Map)['watchingViaFollow'] == true,
                      followedName: args['watchingFollowed'] as String?),
            ));
      case '/irish-rumble-setup':
        final roundId = settings.arguments as int;
        return page((_) => IrishRumbleSetupScreen(roundId: roundId));
      case '/better-ball-setup':
        return page((_) =>
            BetterBallSetupScreen(roundId: settings.arguments as int));
      case '/hot-spot-setup':
        return page((_) =>
            HotSpotSetupScreen(roundId: settings.arguments as int));
      case '/round-side-games':
        return page((_) =>
            RoundSideGamesScreen(roundId: settings.arguments as int));
      case '/day-bet-setup':
        return page((_) =>
            DayBetSetupScreen(roundId: settings.arguments as int));
      case '/low-net-setup':
        return page((_) => LowNetSetupScreen(
              roundId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/stableford-setup':
        return page((_) => StablefordSetupScreen(
              roundId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/six-point-scotch-setup':
        return page((_) => ScotchSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/wolf-hammer-setup':
        return page((_) => WolfHammerSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/tilt-setup':
        return page((_) => TiltSetupScreen(
              roundId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/swat-teams':
        final roundId = settings.arguments as int;
        return page((_) => SwatTeamsScreen(roundId: roundId));
      case '/forty-balls-setup':
        final roundId = settings.arguments as int;
        return page((_) => FortyBallsSetupScreen(roundId: roundId));
      case '/pink-ball-setup':
        final roundId = settings.arguments as int;
        return page((_) => PinkBallSetupScreen(roundId: roundId));
      case '/pink-ball':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: PinkBallScreen(foursomeId: foursomeId)));
      case '/tournament-leaderboard':
        final args           = settings.arguments as Map<String, dynamic>;
        final tournamentId   = args['tournamentId'] as int;
        final tournamentName = args['tournamentName'] as String? ?? '';
        return page((_) => TournamentLeaderboardScreen(
              tournamentId: tournamentId, tournamentName: tournamentName));
      // ---- Team Play (docs/design-review/handoff-team-play) ----
      case '/team-play-leaderboard':
        final args           = settings.arguments as Map<String, dynamic>;
        final tournamentId   = args['tournamentId'] as int;
        final tournamentName = args['tournamentName'] as String? ?? '';
        return page((_) => TeamPlayLeaderboardScreen(
              tournamentId: tournamentId, tournamentName: tournamentName));
      case '/team-play-settlement':
        final args           = settings.arguments as Map<String, dynamic>;
        final tournamentId   = args['tournamentId'] as int;
        final tournamentName = args['tournamentName'] as String? ?? '';
        return page((_) => TeamPlaySettlementScreen(
              tournamentId: tournamentId, tournamentName: tournamentName));
      case '/team-play-score':
        final args = settings.arguments as Map<String, dynamic>;
        return page((_) => TeamPlayScoreEntryScreen(
              foursomeId    : args['foursomeId'] as int,
              teamName      : args['teamName'] as String? ?? 'Team',
              colour        : args['colour'] as String? ?? '',
              roundId       : args['roundId'] as int?,
              tournamentId  : args['tournamentId'] as int?,
              tournamentName: args['tournamentName'] as String? ?? ''));
      case '/tournament-low-net-setup':
        final tournamentId = settings.arguments as int;
        return page((_) =>
            TournamentLowNetSetupScreen(tournamentId: tournamentId));
      case '/solo-setup':
        final a = settings.arguments as Map<String, dynamic>;
        return page((_) => SoloSetupScreen(
            roundId: a['id'] as int,
            // Absent when the hub re-opens it — the screen reads the stored
            // variant rather than defaulting, which would change the game.
            variant: (a['variant'] as String?) ?? 'stroke',
            returnToHub: a['returnToHub'] == true));
      case '/setup-round-players':
        final roundId = settings.arguments as int;
        return page((_) => SetupRoundPlayersScreen(roundId: roundId));
      case '/match-play-setup':
        // Arguments may be a plain int (legacy) or a Map with extra context.
        final args = settings.arguments;
        final int       foursomeId;
        final List<int> allMatchPlayIds;
        final List<int> peerIds;
        if (args is Map) {
          foursomeId      = _routeId(args);
          allMatchPlayIds = List<int>.from(args['allMatchPlayIds'] as List? ?? []);
          peerIds         = List<int>.from(args['peerIds']         as List? ?? []);
        } else {
          foursomeId      = args as int;
          allMatchPlayIds = [];
          peerIds         = [];
        }
        return page((_) => MatchPlaySetupScreen(
              foursomeId:      foursomeId,
              allMatchPlayIds: allMatchPlayIds,
              peerIds:         peerIds,
              returnToHub:     _routeReturnToHub(args),
            ));
      case '/match-play':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: MatchPlayScreen(foursomeId: foursomeId)));
      case '/three-person-match-setup':
        return page((_) => ThreePersonMatchSetupScreen(
              foursomeId: _routeId(settings.arguments),
              returnToHub: _routeReturnToHub(settings.arguments)));
      case '/course-search':
        return page((_) => const CourseSearchScreen());
      case '/score-entry':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: ScoreEntryScreen(foursomeId: foursomeId)));
      case '/confirm-tees':
        final foursomeId = settings.arguments as int;
        return page((_) => ConfirmTeesScreen(foursomeId: foursomeId));
      case '/quota-nassau':
        final foursomeId = settings.arguments as int;
        return page((_) => RoundLandscapeScorecard(
              foursomeId: foursomeId,
              child: QuotaNassauScreen(foursomeId: foursomeId)));
      default:
        // Unknown route — let MaterialApp.onUnknownRoute handle it (with
        // logging) so we never silently drop the user on a stray
        // LoginScreen the way the old default branch did.
        return null;
    }
  }
}
