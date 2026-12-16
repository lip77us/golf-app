"""
api/urls.py
-----------
URL patterns for the Golf App REST API.
All routes are mounted under /api/ in the project urls.py.
"""

from django.urls import include, path
from . import views

urlpatterns = [
    # ---- Auth ----
    path('auth/login/',          views.LoginView.as_view(),         name='api-login'),
    path('auth/otp/request/',    views.OtpRequestView.as_view(),    name='api-otp-request'),
    path('auth/otp/verify/',     views.OtpVerifyView.as_view(),     name='api-otp-verify'),
    path('auth/logout/',         views.LogoutView.as_view(),        name='api-logout'),
    path('live-activity/following-state/', views.FollowingActivityStateView.as_view(), name='api-following-activity-state'),
    path('live-activity/following-token/', views.FollowingActivityTokenView.as_view(), name='api-following-activity-token'),
    path('following/',                   views.FollowingView.as_view(),       name='api-following'),
    path('following/request/',           views.FollowRequestView.as_view(),   name='api-following-request'),
    path('following/<int:pk>/',          views.FollowDetailView.as_view(),    name='api-following-detail'),
    path('foursomes/<int:pk>/private-from-followers/', views.FoursomePrivateView.as_view(), name='api-foursome-private'),
    path('invite/',              views.InviteView.as_view(),        name='api-invite'),
    path('game-suggestions/',    views.GameSuggestionView.as_view(), name='api-game-suggestions'),
    path('auth/me/',             views.MeView.as_view(),            name='api-me'),
    path('auth/delete-account/', views.DeleteAccountView.as_view(), name='api-delete-account'),

    # ---- Account-member management ----
    path('account/', include('accounts.urls')),

    # ---- Reference data ----
    path('players/',           views.PlayerListView.as_view(),   name='api-players'),
    path('halved-users/lookup/', views.HalvedUserLookupView.as_view(), name='api-halved-user-lookup'),
    path('halved-users/add-to-roster/', views.AddHalvedGolferToRosterView.as_view(),
         name='api-halved-user-add-to-roster'),
    path('devices/register/',    views.DeviceRegisterView.as_view(),   name='api-device-register'),
    path('devices/unregister/',  views.DeviceUnregisterView.as_view(), name='api-device-unregister'),
    path('notification-prefs/',  views.NotificationPrefsView.as_view(), name='api-notification-prefs'),
    path('players/regulars/', views.PlayerRegularsView.as_view(), name='api-player-regulars'),
    path('players/<int:pk>/',  views.PlayerDetailView.as_view(), name='api-player-detail'),
    path('players/<int:pk>/favorite/', views.PlayerFavoriteView.as_view(), name='api-player-favorite'),
    path('courses/',           views.CourseListView.as_view(),   name='api-courses'),
    path('courses/recent/',    views.RecentCoursesView.as_view(), name='api-recent-courses'),
    path('rounds/game-history/', views.GameHistoryView.as_view(), name='api-game-history'),
    path('courses/recent-plays/', views.RecentPlaysView.as_view(), name='api-recent-plays'),
    path('courses/<int:pk>/',  views.CourseDetailView.as_view(), name='api-course-detail'),
    path('courses/<int:pk>/doubled/', views.CourseDoubledView.as_view(), name='api-course-doubled'),
    path('tees/',              views.TeeListView.as_view(),      name='api-tees'),
    path('tees/<int:pk>/',     views.TeeDetailView.as_view(),    name='api-tee-detail'),

    # ---- Tournaments ----
    path('tournaments/',                              views.TournamentListView.as_view(),        name='api-tournament-list'),
    path('tournaments/<int:pk>/',                     views.TournamentDetailView.as_view(),      name='api-tournament-detail'),
    path('rounds/<int:pk>/handicap-basis/',             views.RoundHandicapBasisView.as_view(), name='api-round-handicap-basis'),
    path('roster/last-import/',                         views.RosterLastImportView.as_view(), name='api-roster-last-import'),
    path('tournaments/<int:pk>/handicap-basis/',        views.TournamentHandicapBasisView.as_view(), name='api-tournament-handicap-basis'),
    path('tournaments/<int:pk>/flights/',              views.TournamentFlightsView.as_view(), name='api-tournament-flights'),
    path('tournaments/<int:pk>/leaderboard/',         views.TournamentLeaderboardView.as_view(),   name='api-tournament-leaderboard'),
    path('tournaments/<int:pk>/watchers/',            views.TournamentWatcherView.as_view(),       name='api-tournament-watchers'),
    path('tournaments/<int:pk>/watcher-candidates/',  views.TournamentWatcherCandidatesView.as_view(), name='api-tournament-watcher-candidates'),
    path('tournaments/<int:pk>/cup-standings/',       views.TournamentCupStandingsView.as_view(), name='api-tournament-cup-standings'),
    path('tournaments/<int:pk>/settlement/',          views.TournamentSettlementView.as_view(),   name='api-tournament-settlement'),
    path('tournaments/<int:pk>/settlement/receipt/',  views.TournamentReceiptView.as_view(),      name='api-tournament-receipt'),
    path('rounds/<int:pk>/settlement/receipt/',       views.RoundReceiptView.as_view(),           name='api-round-receipt'),
    # ---- Team Play (four-man teams, one round, one leaderboard) ----
    path('tournaments/<int:pk>/team-play/',       views.TeamPlayView.as_view(),      name='api-team-play'),
    path('tournaments/<int:pk>/team-play/setup/', views.TeamPlaySetupView.as_view(), name='api-team-play-setup'),
    path('foursomes/<int:pk>/team-play/team/',    views.TeamPlayTeamView.as_view(),  name='api-team-play-team'),
    path('foursomes/<int:pk>/team-play/drive/',   views.TeamPlayDriveView.as_view(), name='api-team-play-drive'),
    path('foursomes/<int:pk>/team-play/split/',   views.TeamPlaySplitView.as_view(), name='api-team-play-split'),
    path('foursomes/<int:pk>/team-play/pairs/',   views.TeamPlayPairsView.as_view(), name='api-team-play-pairs'),
    path('foursomes/<int:pk>/team-play/score/',   views.TeamPlayScoreView.as_view(), name='api-team-play-score'),
    path('foursomes/<int:pk>/team-play/card/',    views.TeamPlayCardView.as_view(),  name='api-team-play-card'),
    path('tournaments/<int:pk>/team-play/leaderboard/', views.TeamPlayLeaderboardView.as_view(), name='api-team-play-leaderboard'),
    path('tournaments/<int:pk>/team-play/settlement/',  views.TeamPlaySettlementView.as_view(),  name='api-team-play-settlement'),
    path('tournaments/<int:pk>/mini-singles/',            views.MiniSinglesView.as_view(),      name='api-mini-singles'),
    path('tournaments/<int:pk>/mini-singles/setup/',      views.MiniSinglesSetupView.as_view(), name='api-mini-singles-setup'),
    path('tournaments/<int:pk>/mini-singles/sync-day2/',  views.MiniSinglesSyncView.as_view(),  name='api-mini-singles-sync'),
    path('tournaments/<int:pk>/low-net/',             views.TournamentLowNetView.as_view(),       name='api-tournament-low-net'),
    path('tournaments/<int:pk>/low-net/setup/',       views.TournamentLowNetSetupView.as_view(), name='api-tournament-low-net-setup'),
    path('tournaments/<int:pk>/stableford/',          views.TournamentStablefordView.as_view(),      name='api-tournament-stableford'),
    path('tournaments/<int:pk>/stableford/setup/',    views.TournamentStablefordSetupView.as_view(), name='api-tournament-stableford-setup'),
    path('tournaments/<int:pk>/tilt/',                views.TournamentTiltView.as_view(),            name='api-tournament-tilt'),
    path('tournaments/<int:pk>/tilt/setup/',          views.TournamentTiltSetupView.as_view(),       name='api-tournament-tilt-setup'),

    # ---- Rounds ----
    path('rounds/',                      views.RoundCreateView.as_view(),     name='api-round-create'),
    path('stats/', views.PlayerStatsView.as_view()),
    path('profile/summary/', views.ProfileSummaryView.as_view()),
    path('home/stats/',                  views.HomeStatsView.as_view(), name='api-home-stats'),
    path('rounds/casual/',               views.CasualRoundListView.as_view(), name='api-casual-rounds'),
    path('rounds/shared-with-me/',       views.SharedRoundsView.as_view(),    name='api-shared-rounds'),
    path('rounds/scoring-for-me/',       views.ScoringForMeView.as_view(),    name='api-scoring-for-me'),
    path('rounds/playing-for-me/',       views.PlayingRoundsView.as_view(),   name='api-playing-for-me'),
    path('support/round/',               views.SupportRoundLookupView.as_view(), name='api-support-round'),
    path('rounds/<int:pk>/',             views.RoundDetailView.as_view(),     name='api-round-detail'),
    path('rounds/<int:pk>/join/',        views.RoundJoinView.as_view(),       name='api-round-join'),
    path('rounds/<int:pk>/hide/',        views.RoundHideView.as_view(),       name='api-round-hide'),
    path('tournaments/<int:pk>/join/',   views.TournamentJoinView.as_view(),  name='api-tournament-join'),
    path('rounds/<int:pk>/setup/',       views.RoundSetupView.as_view(),    name='api-round-setup'),
    path('rounds/<int:pk>/stop-watching/', views.RoundStopWatchingView.as_view(), name='api-round-stop-watching'),
    path('tournaments/<int:pk>/stop-watching/', views.TournamentStopWatchingView.as_view(), name='api-tournament-stop-watching'),
    path('rounds/<int:pk>/side-games/',  views.RoundAddSideGameView.as_view(), name='api-round-add-side-game'),
    path('rounds/<int:pk>/complete/',    views.RoundCompleteView.as_view(), name='api-round-complete'),
    path('rounds/<int:pk>/reopen/',      views.RoundReopenView.as_view(),   name='api-round-reopen'),
    path('rounds/<int:pk>/add-player/', views.RoundAddPlayerView.as_view(),
         name='api-round-add-player'),
    path('rounds/<int:pk>/move-player/', views.RoundMovePlayerView.as_view(),
         name='api-round-move-player'),
    path('rounds/<int:pk>/leaderboard/', views.LeaderboardView.as_view(),   name='api-leaderboard'),
    path('rounds/<int:pk>/day-bet/',       views.DayBetView.as_view(),      name='api-day-bet'),
    path('rounds/<int:pk>/day-bet/setup/', views.DayBetSetupView.as_view(), name='api-day-bet-setup'),
    path('rounds/<int:pk>/messages/',      views.RoundMessagesView.as_view(),     name='api-round-messages'),
    path('rounds/<int:pk>/messages/read/', views.RoundMessagesReadView.as_view(), name='api-round-messages-read'),
    path('rounds/<int:pk>/live-activity/state/', views.RoundLiveActivityStateView.as_view(), name='api-round-live-activity-state'),
    path('rounds/<int:pk>/live-activity/token/', views.RoundLiveActivityTokenView.as_view(), name='api-round-live-activity-token'),
    # Not round-scoped: one push-to-start token per app install.
    path('live-activity/start-token/', views.LiveActivityStartTokenView.as_view(), name='api-live-activity-start-token'),
    path('rounds/<int:pk>/watchers/',    views.RoundWatcherView.as_view(),  name='api-round-watchers'),
    path('rounds/<int:pk>/watcher-candidates/', views.RoundWatcherCandidatesView.as_view(), name='api-round-watcher-candidates'),

    # Resolve a universal watch link (halved.golf/watch/<token>/) → round to open.
    path('watch/<str:token>/resolve/', views.WatchTokenResolveView.as_view(), name='api-watch-resolve'),
    # The link + the sentence to text, for sharing with a GROUP rather than
    # inviting one person. Two paths, one view — it reads which from the URL.
    path('rounds/<int:pk>/watch-link/',      views.WatchLinkView.as_view(), name='api-round-watch-link'),
    path('tournaments/<int:pk>/watch-link/', views.WatchLinkView.as_view(), name='api-tournament-watch-link'),

    # ---- Foursomes ----
    path('foursomes/<int:pk>/',              views.FoursomeDetailView.as_view(),      name='api-foursome-detail'),
    path('foursomes/<int:pk>/active-games/', views.FoursomeActiveGamesView.as_view(), name='api-foursome-active-games'),
    path('foursomes/<int:pk>/tees/',         views.FoursomeTeesView.as_view(),        name='api-foursome-tees'),
    path('foursomes/<int:pk>/tees/undo/',    views.FoursomeSetupUndoView.as_view(),   name='api-foursome-tees-undo'),
    path('foursomes/<int:pk>/remove-player/', views.FoursomeRemovePlayerView.as_view(),
         name='api-foursome-remove-player'),
    path('foursomes/<int:pk>/withdraw-player/', views.WithdrawPlayerView.as_view(),
         name='api-foursome-withdraw-player'),
    path('foursomes/<int:pk>/reinstate-player/', views.ReinstatePlayerView.as_view(),
         name='api-foursome-reinstate-player'),
    path('foursomes/<int:pk>/swap-position/', views.FoursomeSwapPositionView.as_view(),
         name='api-foursome-swap-position'),
    path('foursomes/<int:pk>/phantom/init/', views.PhantomInitView.as_view(),         name='phantom-init'),
    path('foursomes/<int:pk>/scorecard/',    views.ScorecardView.as_view(),           name='api-scorecard'),
    path('foursomes/<int:pk>/scorer/',       views.ScorerDesignateView.as_view(),     name='api-foursome-scorer'),
    path('foursomes/<int:pk>/paper-card/',   views.PaperCardView.as_view(),           name='api-foursome-paper-card'),
    path('foursomes/<int:pk>/scores/',       views.ScoreSubmitView.as_view(),         name='api-score-submit'),
    path('foursomes/<int:pk>/card/',         views.FoursomeCardView.as_view(),        name='api-foursome-card'),

    # ---- Nassau ----
    path('foursomes/<int:pk>/nassau/',        views.NassauResultView.as_view(), name='api-nassau-result'),
    path('foursomes/<int:pk>/nassau/setup/',  views.NassauSetupView.as_view(),  name='api-nassau-setup'),
    path('foursomes/<int:pk>/nassau/press/',  views.NassauPressView.as_view(),  name='api-nassau-press'),
    path('foursomes/<int:pk>/triple-nassau/',       views.TripleNassauResultView.as_view(), name='api-triple-nassau-result'),
    path('foursomes/<int:pk>/triple-nassau/setup/', views.TripleNassauSetupView.as_view(),  name='api-triple-nassau-setup'),
    path('foursomes/<int:pk>/triple-nassau/press/', views.TripleNassauPressView.as_view(),  name='api-triple-nassau-press'),
    path('foursomes/<int:pk>/solo/hole/<int:hole>/', views.SoloHoleCardView.as_view(), name='api-solo-hole'),
    path('foursomes/<int:pk>/three-person-match/hole/<int:hole>/', views.ThreePersonHoleCardView.as_view(), name='api-three-person-hole'),
    path('foursomes/<int:pk>/triple-nassau/hole/<int:hole>/', views.TripleNassauHoleCardView.as_view(), name='api-triple-nassau-hole'),
    path('foursomes/<int:pk>/annandale-friday/',       views.AnnandaleFridayResultView.as_view(), name='api-annandale-friday-result'),
    path('foursomes/<int:pk>/annandale-friday/setup/', views.AnnandaleFridaySetupView.as_view(),  name='api-annandale-friday-setup'),
    path('foursomes/<int:pk>/annandale-friday/press/', views.AnnandaleFridayPressView.as_view(),  name='api-annandale-friday-press'),

    # ---- Sixes ----
    path('foursomes/<int:pk>/sixes/',              views.SixesResultView.as_view(),     name='api-sixes-result'),
    path('foursomes/<int:pk>/sixes/hole/<int:hole>/', views.SixesHoleCardView.as_view(), name='api-sixes-hole'),
    path('foursomes/<int:pk>/stroke-play/hole/<int:hole>/', views.StrokePlayHoleCardView.as_view(), name='api-stroke-play-hole'),
    path('foursomes/<int:pk>/points-531/hole/<int:hole>/', views.Points531HoleCardView.as_view(), name='api-points-531-hole'),
    path('foursomes/<int:pk>/wolf/hole/<int:hole>/', views.WolfHoleCardView.as_view(), name='api-wolf-hole'),
    path('foursomes/<int:pk>/vegas/hole/<int:hole>/', views.VegasHoleCardView.as_view(), name='api-vegas-hole'),
    path('foursomes/<int:pk>/fourball/hole/<int:hole>/', views.FourballHoleCardView.as_view(), name='api-fourball-hole'),
    path('foursomes/<int:pk>/singles/hole/<int:hole>/', views.SinglesHoleCardView.as_view(), name='api-singles-hole'),
    path('foursomes/<int:pk>/nassau/hole/<int:hole>/', views.NassauHoleCardView.as_view(), name='api-nassau-hole'),
    path('foursomes/<int:pk>/skins/hole/<int:hole>/', views.SkinsHoleCardView.as_view(), name='api-skins-hole'),
    path('foursomes/<int:pk>/multi-skins/hole/<int:hole>/', views.MultiSkinsHoleCardView.as_view(), name='api-multi-skins-hole'),
    path('foursomes/<int:pk>/sixes/setup/',        views.SixesSetupView.as_view(),      name='api-sixes-setup'),
    path('foursomes/<int:pk>/sixes/extra-teams/',  views.SixesExtraTeamsView.as_view(), name='api-sixes-extra-teams'),
    path('foursomes/<int:pk>/sixes/segment-teams/', views.SixesSegmentTeamsView.as_view(), name='api-sixes-segment-teams'),

    # ---- Points 5-3-1 ----
    path('foursomes/<int:pk>/points_531/',       views.Points531ResultView.as_view(), name='api-points-531-result'),
    path('foursomes/<int:pk>/points_531/setup/', views.Points531SetupView.as_view(),  name='api-points-531-setup'),

    # ---- Honors ----
    path('foursomes/<int:pk>/honors/',           views.HonorsResultView.as_view(),    name='api-honors-result'),
    path('foursomes/<int:pk>/honors/setup/',     views.HonorsSetupView.as_view(),     name='api-honors-setup'),

    # ---- Las Vegas ----
    path('foursomes/<int:pk>/vegas/',            views.VegasResultView.as_view(),     name='api-vegas-result'),
    path('foursomes/<int:pk>/vegas/setup/',      views.VegasSetupView.as_view(),      name='api-vegas-setup'),

    # ---- Fourball (2v2 best-ball match play) ----
    path('foursomes/<int:pk>/fourball/',         views.FourballResultView.as_view(),  name='api-fourball-result'),
    path('foursomes/<int:pk>/fourball/setup/',   views.FourballSetupView.as_view(),   name='api-fourball-setup'),
    path('foursomes/<int:pk>/fourball/drive/',   views.FourballDriveView.as_view(),   name='api-fourball-drive'),

    # ---- Skins ----
    path('foursomes/<int:pk>/skins/',        views.SkinsResultView.as_view(), name='api-skins-result'),
    path('foursomes/<int:pk>/skins/setup/',  views.SkinsSetupView.as_view(),  name='api-skins-setup'),
    path('foursomes/<int:pk>/skins/junk/',   views.SkinsJunkView.as_view(),   name='api-skins-junk'),
    path('foursomes/<int:pk>/skins/greenie/', views.SkinsGreenieView.as_view(), name='api-skins-greenie'),
    path('foursomes/<int:pk>/spots/',        views.SpotsResultView.as_view(), name='api-spots-result'),
    path('foursomes/<int:pk>/spots/setup/',  views.SpotsSetupView.as_view(),  name='api-spots-setup'),
    path('foursomes/<int:pk>/spots/tally/',  views.SpotsTallyView.as_view(),  name='api-spots-tally'),
    path('foursomes/<int:pk>/spots/greenie/', views.SpotsGreenieView.as_view(), name='api-spots-greenie'),
    path('foursomes/<int:pk>/six-point-scotch/',            views.ScotchResultView.as_view(),   name='api-scotch'),
    path('foursomes/<int:pk>/six-point-scotch/setup/',      views.ScotchSetupView.as_view(),    name='api-scotch-setup'),
    path('foursomes/<int:pk>/six-point-scotch/closest/',    views.ScotchClosestView.as_view(),  name='api-scotch-closest'),
    path('foursomes/<int:pk>/six-point-scotch/press/',      views.ScotchPressView.as_view(),    name='api-scotch-press'),
    path('foursomes/<int:pk>/six-point-scotch/twist/',      views.ScotchTwistView.as_view(),    name='api-scotch-twist'),
    path('foursomes/<int:pk>/wolf-hammer/',                 views.WolfHammerResultView.as_view(), name='api-wolf-hammer'),
    path('foursomes/<int:pk>/wolf-hammer/setup/',           views.WolfHammerSetupView.as_view(),  name='api-wolf-hammer-setup'),
    path('foursomes/<int:pk>/wolf-hammer/call/',            views.WolfHammerCallView.as_view(),   name='api-wolf-hammer-call'),
    path('foursomes/<int:pk>/wolf-hammer/dot/',             views.WolfHammerDotView.as_view(),    name='api-wolf-hammer-dot'),
    path('foursomes/<int:pk>/wolf-hammer/hammer/',          views.WolfHammerHammerView.as_view(), name='api-wolf-hammer-hammer'),
    path('foursomes/<int:pk>/wolf-hammer/junk/',            views.WolfHammerJunkView.as_view(),   name='api-wolf-hammer-junk'),
    path('foursomes/<int:pk>/wolf-hammer/hole/<int:hole>/', views.WolfHammerHoleCardView.as_view(), name='api-wolf-hammer-hole'),
    path('foursomes/<int:pk>/six-point-scotch/hole/<int:hole>/', views.ScotchHoleCardView.as_view(), name='api-scotch-hole'),
    path('foursomes/<int:pk>/poker-golf/',         views.PokerGolfResultView.as_view(),  name='api-poker-golf'),
    path('foursomes/<int:pk>/poker-golf/setup/',   views.PokerGolfSetupView.as_view(),   name='api-poker-golf-setup'),
    path('foursomes/<int:pk>/poker-golf/tick/',    views.PokerGolfTickView.as_view(),    name='api-poker-golf-tick'),
    path('foursomes/<int:pk>/poker-golf/greenie/', views.PokerGolfGreenieView.as_view(), name='api-poker-golf-greenie'),

    # ---- Wolf ----
    path('foursomes/<int:pk>/wolf/',          views.WolfResultView.as_view(),   name='api-wolf-result'),
    path('foursomes/<int:pk>/wolf/setup/',    views.WolfSetupView.as_view(),    name='api-wolf-setup'),
    path('foursomes/<int:pk>/wolf/order/',    views.WolfOrderView.as_view(),    name='api-wolf-order'),
    path('foursomes/<int:pk>/wolf/decision/', views.WolfDecisionView.as_view(), name='api-wolf-decision'),

    # ---- Rabbit ----
    path('foursomes/<int:pk>/rabbit/',       views.RabbitResultView.as_view(), name='api-rabbit-result'),
    path('foursomes/<int:pk>/rabbit/hole/<int:hole>/', views.RabbitHoleCardView.as_view(), name='api-rabbit-hole'),
    path('foursomes/<int:pk>/survivor/hole/<int:hole>/', views.SurvivorHoleCardView.as_view(), name='api-survivor-hole'),
    path('foursomes/<int:pk>/rabbit/setup/', views.RabbitSetupView.as_view(),  name='api-rabbit-setup'),

    # ---- Survivor ----
    path('foursomes/<int:pk>/survivor/',       views.SurvivorResultView.as_view(), name='api-survivor-result'),
    path('foursomes/<int:pk>/survivor/setup/', views.SurvivorSetupView.as_view(),  name='api-survivor-setup'),

    # Sequoya 3s — six three-hole 2v2 matches, presses as separate bets.
    path('foursomes/<int:pk>/banker/',            views.BankerResultView.as_view(),     name='api-banker'),
    path('foursomes/<int:pk>/banker/setup/',      views.BankerSetupView.as_view(),      name='api-banker-setup'),
    path('foursomes/<int:pk>/banker/hole/',       views.BankerHoleView.as_view(),       name='api-banker-hole'),
    path('foursomes/<int:pk>/banker/advance/',    views.BankerAdvanceView.as_view(),    name='api-banker-advance'),
    path('foursomes/<int:pk>/banker/settlement/', views.BankerSettlementView.as_view(), name='api-banker-settlement'),
    path('foursomes/<int:pk>/sequoya-threes/',       views.SequoyaThreesResultView.as_view(), name='api-sequoya-threes'),
    path('foursomes/<int:pk>/sequoya-threes/setup/', views.SequoyaThreesSetupView.as_view(),  name='api-sequoya-threes-setup'),
    path('foursomes/<int:pk>/sequoya-threes/press/', views.SequoyaThreesPressView.as_view(),  name='api-sequoya-threes-press'),
    path('foursomes/<int:pk>/sequoya-threes/hole/<int:hole>/', views.SequoyaThreesHoleCardView.as_view(), name='api-sequoya-threes-hole'),
    path('foursomes/<int:pk>/sequoya-threes/press/remove/', views.SequoyaThreesPressRemoveView.as_view(), name='api-sequoya-threes-press-remove'),
    path('foursomes/<int:pk>/sequoya-threes/settlement/', views.SequoyaThreesSettlementView.as_view(), name='api-sequoya-threes-settlement'),

    # ---- Triple Cup (One-Round Ryder Cup) ----
    path('foursomes/<int:pk>/triple-cup/',                  views.TripleCupResultView.as_view(),         name='api-triple-cup-result'),
    path('foursomes/<int:pk>/tilt/hole/<int:hole>/',        views.TiltHoleCardView.as_view(),            name='api-tilt-hole'),
    path('foursomes/<int:pk>/stableford/hole/<int:hole>/',  views.StablefordHoleCardView.as_view(),      name='api-stableford-hole'),
    path('foursomes/<int:pk>/match-play/hole/<int:hole>/',  views.MiniSinglesHoleCardView.as_view(),     name='api-mini-singles-hole'),
    path('foursomes/<int:pk>/triple-cup/hole/<int:hole>/',  views.TripleCupHoleCardView.as_view(),       name='api-triple-cup-hole'),
    path('foursomes/<int:pk>/triple-cup/setup/',            views.TripleCupSetupView.as_view(),          name='api-triple-cup-setup'),
    path('foursomes/<int:pk>/triple-cup/foursomes-tee-off/', views.TripleCupFoursomesTeeOffView.as_view(), name='api-triple-cup-foursomes-tee-off'),

    # ---- Multi-Foursome Skins (round-level) ----
    path('rounds/<int:pk>/multi-skins/',       views.MultiSkinsResultView.as_view(), name='api-multi-skins-result'),
    path('rounds/<int:pk>/multi-skins/setup/', views.MultiSkinsSetupView.as_view(),  name='api-multi-skins-setup'),

    # ---- Cross-round Multi-Group Skins pool (linked via watch token) ----
    path('skins-pool/mine/',              views.SkinsPoolMineView.as_view(),    name='api-skins-pool-mine'),
    path('skins-pool/<str:token>/',       views.SkinsPoolResolveView.as_view(), name='api-skins-pool-resolve'),
    path('skins-pool/<str:token>/join/',  views.SkinsPoolJoinView.as_view(),    name='api-skins-pool-join'),
    path('skins-pool/<str:token>/unlink/',views.SkinsPoolUnlinkView.as_view(),  name='api-skins-pool-unlink'),

    # ---- Match Play ----
    path('foursomes/<int:pk>/match-play/',        views.MatchPlayResultView.as_view(), name='api-match-play-result'),
    path('foursomes/<int:pk>/match-play/setup/',  views.MatchPlaySetupView.as_view(),  name='api-match-play-setup'),

    # ---- Three-Person Match ----
    path('foursomes/<int:pk>/three-person-match/',        views.ThreePersonMatchResultView.as_view(), name='api-three-person-match-result'),
    path('foursomes/<int:pk>/three-person-match/setup/',  views.ThreePersonMatchSetupView.as_view(),  name='api-three-person-match-setup'),

    # ---- Irish Rumble setup (round-level) ----
    path('swat/teams/preview/',                views.SwatSnakeView.as_view(),   name='api-swat-preview'),
    path('foursomes/<int:pk>/swat/hole/<int:hole>/', views.SwatHoleCardView.as_view(), name='api-swat-hole'),
    path('rounds/<int:pk>/swat/setup/',         views.SwatSetupView.as_view(),   name='api-swat-setup'),
    path('rounds/<int:pk>/swat/teams/',         views.SwatTeamsView.as_view(),   name='api-swat-teams'),
    path('rounds/<int:pk>/swat/',               views.SwatResultView.as_view(),  name='api-swat-result'),
    path('rounds/<int:pk>/forty-balls/setup/', views.FortyBallsSetupView.as_view(), name='api-forty-balls-setup'),
    path('rounds/<int:pk>/forty-balls/',       views.FortyBallsResultView.as_view(), name='api-forty-balls-result'),
    path('foursomes/<int:pk>/forty-balls/count/', views.FortyBallsCountView.as_view(), name='api-forty-balls-count'),
    path('rounds/<int:pk>/better-ball/setup/', views.BetterBallSetupView.as_view(), name='api-better-ball-setup'),
    path('rounds/<int:pk>/better-ball/', views.BetterBallResultView.as_view(), name='api-better-ball-result'),
    path('rounds/<int:pk>/irish-rumble/setup/', views.IrishRumbleSetupView.as_view(), name='api-irish-rumble-setup'),
    path('rounds/<int:pk>/irish-rumble/', views.IrishRumbleResultView.as_view(), name='api-irish-rumble-result'),
    path('rounds/<int:pk>/solo/setup/', views.SoloSetupView.as_view(),  name='api-solo-setup'),
    path('rounds/<int:pk>/solo/',       views.SoloResultView.as_view(), name='api-solo-result'),
    path('rounds/<int:pk>/hot-spot/setup/', views.HotSpotSetupView.as_view(), name='api-hot-spot-setup'),
    path('rounds/<int:pk>/hot-spot/', views.HotSpotResultView.as_view(), name='api-hot-spot-result'),
    # Per-FOURSOME: the anchor order is the group's, set on its own first tee.
    path('foursomes/<int:pk>/hot-spot/order/', views.HotSpotOrderView.as_view(), name='api-hot-spot-order'),

    # ---- Low Net setup (round-level) ----
    path('rounds/<int:pk>/low-net/setup/', views.LowNetSetupView.as_view(), name='api-low-net-setup'),
    path('rounds/<int:pk>/tilt/setup/',       views.TiltSetupView.as_view(),     name='api-tilt-setup'),
    path('rounds/<int:pk>/tilt/',             views.TiltResultView.as_view(),    name='api-tilt-result'),
    path('rounds/<int:pk>/stableford/setup/', views.StablefordSetupView.as_view(), name='api-stableford-setup'),
    path('rounds/<int:pk>/stableford/',       views.StablefordResultView.as_view(), name='api-stableford-result'),

    # ---- Pink Ball setup (round-level) + per-foursome order ----
    path('rounds/<int:pk>/field-games/', views.RoundFieldGamesView.as_view(), name='api-round-field-games'),
    path('tournaments/<int:pk>/road-trip/setup/', views.RoadTripSetupView.as_view(), name='api-road-trip-setup'),
    path('tournaments/<int:pk>/road-trip/handicaps/', views.RoadTripHandicapsView.as_view(), name='api-road-trip-handicaps'),
    path('tournaments/<int:pk>/road-trip/',       views.RoadTripResultView.as_view(), name='api-road-trip'),
    path('tournaments/<int:pk>/dream-round/setup/', views.TournamentDreamRoundSetupView.as_view(), name='api-dream-round-setup'),
    path('tournaments/<int:pk>/dream-round/',       views.TournamentDreamRoundView.as_view(),      name='api-dream-round'),
    path('rounds/<int:pk>/pink-ball/setup/',      views.PinkBallSetupView.as_view(),          name='api-pink-ball-setup'),
    path('foursomes/<int:pk>/pink-ball/order/',   views.PinkBallFoursomeOrderView.as_view(),  name='api-pink-ball-order'),
    path('foursomes/<int:pk>/pink-ball/lost/',    views.PinkBallLostView.as_view(),           name='api-pink-ball-lost'),

    # ---- Team Tournament (Ryder Cup) ----
    path('tournaments/<int:pk>/team-tournament/setup/',                                          views.TeamTournamentSetupView.as_view(),        name='api-team-tournament-setup'),
    path('tournaments/<int:pk>/team-tournament/',                                                views.TeamTournamentDetailView.as_view(),       name='api-team-tournament-detail'),
    path('tournaments/<int:pk>/team-tournament/draft-complete/',                                 views.TeamTournamentDraftCompleteView.as_view(),name='api-team-tournament-draft-complete'),
    path('tournaments/<int:pk>/team-tournament/teams/<int:team_pk>/',                             views.TeamRenameView.as_view(),                name='api-team-rename'),
    path('tournaments/<int:pk>/team-tournament/teams/<int:team_pk>/players/',                    views.TeamPlayerView.as_view(),                name='api-team-player-add'),
    path('tournaments/<int:pk>/team-tournament/teams/<int:team_pk>/players/<int:player_pk>/',    views.TeamPlayerView.as_view(),                name='api-team-player-remove'),

    # ---- Ryder Cup round config ----
    path('rounds/<int:pk>/ryder-cup/setup/',      views.RyderCupRoundSetupView.as_view(),      name='api-ryder-cup-round-setup'),
    path('rounds/<int:pk>/ryder-cup/',            views.RyderCupRoundResultView.as_view(),     name='api-ryder-cup-round-result'),
    path('rounds/<int:pk>/ryder-cup/calculate/',    views.RyderCupRoundCalculateView.as_view(),  name='api-ryder-cup-round-calculate'),
    path('rounds/<int:pk>/ryder-cup/change-game/',  views.RyderCupChangeGameView.as_view(),      name='api-ryder-cup-change-game'),
    path('rounds/<int:pk>/cup-live/',             views.CupRoundLiveView.as_view(),             name='api-cup-round-live'),
    path('rounds/<int:pk>/tee-times/',            views.TeeTimeBulkView.as_view(),             name='api-tee-times-bulk'),

    # ---- Quota Nassau (per-foursome) ----
    path('foursomes/<int:pk>/quota-nassau/',        views.QuotaNassauResultView.as_view(), name='api-quota-nassau-result'),
    path('foursomes/<int:pk>/quota-nassau/setup/',  views.QuotaNassauSetupView.as_view(),  name='api-quota-nassau-setup'),

    # ---- Version check ----
    path('version/', views.VersionCheckView.as_view(), name='api-version'),

    # ---- Health check ----
    path('health/', views.health_check, name='api-health'),

    # ---- Debug / admin helpers ----
    path('debug/singles-matches/', views.debug_singles_matches, name='api-debug-singles'),
    path('debug/singles-matches/<int:foursome_id>/fix/', views.debug_fix_singles_match, name='api-debug-singles-fix'),

    # ---- Shared course catalog ----
    path('catalog/courses/',              views.CatalogCourseListView.as_view(), name='api-catalog-courses'),
    path('catalog/courses/<int:pk>/add/', views.CatalogCourseAddView.as_view(),  name='api-catalog-course-add'),

    # ---- Unified one-box course search (own courses + catalog + GolfCourseAPI) ----
    path('courses/find/',                 views.CourseFindView.as_view(),        name='api-course-find'),

    # ---- Course import from GolfCourseAPI ----
    path('courses/golf-api/search/',                   views.GolfApiSearchView.as_view(),        name='api-golf-api-search'),
    path('courses/golf-api/courses/<str:course_id>/',  views.GolfApiCourseDetailView.as_view(),  name='api-golf-api-course-detail'),  # str: GolfCourseAPI ids can be alphanumeric slugs
    path('courses/import/',                            views.CourseImportView.as_view(),          name='api-course-import'),
    path('courses/paste/',                             views.CoursePasteView.as_view(),           name='api-course-paste'),
    path('courses/<int:pk>/tees/paste/',               views.TeePasteView.as_view(),              name='api-tee-paste'),
]
