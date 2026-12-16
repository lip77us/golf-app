"""
api/serializers.py
------------------
DRF serializers for the Golf App API.

Organised into sections:
  1. Core / reference data  (Player, Tee)
  2. Tournament / round     (Tournament, Round, Foursome, Membership)
  3. Score entry            (ScoreSubmit — input validation)
  4. Scorecard              (per-player hole-by-hole view)
  5. Game result shapes     (Skins, Stableford, RedBall, etc.)
  6. Leaderboard            (aggregated round-level view)
"""

from django.contrib.auth import get_user_model
from django.core.exceptions import ObjectDoesNotExist
from rest_framework import serializers

from core.models import Player, SpotType, Tee
from tournament.models import (
    Tournament, Round, Foursome, FoursomeMembership, Message,
)
from scoring.models import HoleScore, StablefordResult, SkinsResult

User = get_user_model()


# ===========================================================================
# 1. Core / reference data
# ===========================================================================

class PlayerSerializer(serializers.ModelSerializer):
    """
    Read + update view for a Player row.

    `user_id` is the FK to the linked Account member (or null when the
    Player has no app login).  PATCH accepts:
      * an int  → link this Player to that user (replacing any previous
        link the user had; the previous Player's `user` is cleared).
      * 0       → explicit unlink.  Plain `null` is also accepted.
      * omitted → no change.

    The picker on the mobile player form drives this — see
    PlayerFormScreen's "Linked App User" section.
    """
    user_id = serializers.IntegerField(
        required=False, allow_null=True,
        help_text='ID of the Account member to link to this Player. '
                  'Pass null or 0 to unlink.',
    )
    # True when a registered user exists whose verified phone matches this
    # golfer's (normalized) phone — i.e. this golfer is "on the app". Computed
    # only when the list view supplies `on_app_phones` in context; defaults
    # False for single-player uses (login/me).
    is_on_app = serializers.SerializerMethodField()
    is_guest  = serializers.SerializerMethodField()

    # True when the requesting USER has flagged this golfer as a favorite — the
    # shortlist behind the picker's Favorites filter.  Private to the owner, so
    # it is computed only when the view supplies `favorite_ids` in context and
    # defaults False everywhere else.
    is_favorite = serializers.SerializerMethodField()

    # This golfer's home course.  `home_course_id` is read+write (PATCH an
    # account course id, or null/0 to clear); `home_course_name` is a read-only
    # label so the client can render it without a second fetch.
    home_course_id   = serializers.IntegerField(
        required=False, allow_null=True,
        help_text='ID of an account course to set as this golfer\'s home '
                  'course. Pass null or 0 to clear.',
    )
    home_course_name = serializers.SerializerMethodField()

    class Meta:
        model  = Player
        fields = ['id', 'name', 'short_name', 'handicap_index',
                  'is_phantom', 'email', 'phone', 'sex', 'user_id', 'is_on_app', 'is_guest',
                  'is_favorite', 'home_course_id', 'home_course_name']
        read_only_fields = ['id']

    def to_representation(self, instance):
        """
        Hide a phone the owner was never shown.

        A golfer added from a NAME search carries the member's number so the
        "on the app" match and the authoritative handicap keep working, but the
        owner never saw it and must not learn it this way — name search exists
        precisely so you can find someone WITHOUT knowing their number.
        `is_on_app` is computed server-side, so the Halved badge is unaffected.
        """
        data = super().to_representation(instance)
        if getattr(instance, 'phone_from_directory', False):
            data['phone'] = ''
        return data

    def get_home_course_name(self, obj) -> str:
        # Guard on the id column so players WITHOUT a home course (the whole
        # roster, typically) never trigger a join.
        return obj.home_course.name if obj.home_course_id else ''

    def validate_home_course_id(self, value):
        """0/null clears; otherwise the course must live in this account."""
        if value in (None, 0):
            return None
        from core.models import Course
        target_account_id = (
            self.instance.account_id if self.instance is not None
            else self.context.get('account_id')
        )
        if not Course.objects.filter(
                pk=value, account_id=target_account_id).exists():
            raise serializers.ValidationError('No such course in this account.')
        return value

    def get_is_on_app(self, obj) -> bool:
        from accounts.phone import normalize
        phones = self.context.get('on_app_phones')
        if not phones:
            return False
        n = normalize(obj.phone)
        return bool(n and n in phones)

    def get_is_guest(self, obj) -> bool:
        """Not on Halved and no GHIN: plays this round or tournament only."""
        from services.guests import is_guest
        return is_guest(obj, self.context.get('on_app_phones') or set())

    def get_is_favorite(self, obj) -> bool:
        return obj.id in (self.context.get('favorite_ids') or ())

    def validate_user_id(self, value):
        """
        Treat 0 as null (mobile dropdowns often surface 0 as "none") and
        verify that the target user exists in the same account as the
        Player being edited.  Cross-account links would defeat the
        whole multi-tenant model.
        """
        if value in (None, 0):
            return None
        try:
            user = User.objects.select_related('account').get(pk=value)
        except User.DoesNotExist:
            raise serializers.ValidationError('No such account member.')
        # The instance is set on the serializer for partial updates.
        # When creating a new player via this serializer (which we
        # don't do today), instance is None — fall through to the
        # request context.
        target_account_id = (
            self.instance.account_id if self.instance is not None
            else self.context.get('account_id')
        )
        if target_account_id and user.account_id != target_account_id:
            raise serializers.ValidationError(
                'Member is not in this account.'
            )
        return value

    def update(self, instance, validated_data):
        # Handle the user_id rebind separately so we can clear any
        # other Player that was previously linked to the same user
        # (User.player is OneToOne, so the constraint would otherwise
        # raise IntegrityError on save).
        if 'user_id' in validated_data:
            new_user_id = validated_data.pop('user_id')
            if new_user_id is None:
                instance.user = None
            else:
                # Detach the user from whichever Player held it before
                # (if any) so the OneToOne move is atomic.
                Player.objects.filter(
                    account_id=instance.account_id,
                    user_id=new_user_id,
                ).exclude(pk=instance.pk).update(user=None)
                instance.user_id = new_user_id
        # home_course_id is a declared field (validated above); apply it
        # directly like user_id so ModelSerializer doesn't fight the FK.
        if 'home_course_id' in validated_data:
            instance.home_course_id = validated_data.pop('home_course_id')
        # A golfer added from a name search has a phone the owner has never
        # seen — to_representation renders it as ''.  A plain save from the
        # player form would therefore PATCH the real number away and quietly
        # break the member link (on-app badge, authoritative handicap, search
        # exclusion).  Ignore the empty write; accept a real number, which
        # means the owner now knows it and there is nothing left to hide.
        if instance.phone_from_directory and 'phone' in validated_data:
            if (validated_data['phone'] or '').strip():
                instance.phone_from_directory = False
            else:
                validated_data.pop('phone')
        return super().update(instance, validated_data)


class PlayerCreateSerializer(serializers.ModelSerializer):
    """
    Used only when creating a new player via POST /api/players/.

    Three ways to associate a login with the new Player:
      * `user_id`            — link to an existing account member.
                               Useful after Manage Members created the
                               member but no Player row exists yet.
      * `username`+`password` — create a brand-new account member +
                               link them in one step.
      * none of the above    — Player has no login (admin-only / not
                               yet onboarded).

    user_id and (username, password) are mutually exclusive — the
    form picks one path.
    """
    username = serializers.CharField(required=False, allow_blank=True, write_only=True)
    password = serializers.CharField(required=False, allow_blank=True, write_only=True,
                                     style={'input_type': 'password'})
    user_id  = serializers.IntegerField(required=False, allow_null=True,
                                        write_only=True)

    class Meta:
        model  = Player
        fields = ['id', 'name', 'short_name', 'handicap_index',
                  'email', 'phone', 'sex', 'username', 'password', 'user_id']
        read_only_fields = ['id']
        extra_kwargs = {
            'short_name': {'required': False, 'allow_blank': True},
        }

    def validate(self, attrs):
        username = (attrs.get('username') or '').strip()
        password = (attrs.get('password') or '').strip()
        user_id  = attrs.get('user_id') or 0

        # Either link OR create — never both.
        if user_id and (username or password):
            raise serializers.ValidationError(
                'Provide either an existing user_id OR username+password '
                'to create a new login, not both.'
            )
        if bool(username) != bool(password):
            raise serializers.ValidationError(
                'Provide both username and password, or leave both blank.'
            )

        # Normalise into validated_data
        attrs['user_id']  = user_id or None
        attrs['username'] = username
        attrs['password'] = password
        return attrs

    def create(self, validated_data):
        # `account` is injected by the view (PlayerListView.post) — it is
        # the requesting user's tenant.  Falling through to a manager
        # default would let a client create a player in another account
        # by omitting / spoofing the field.
        account  = validated_data.pop('account', None)
        if account is None:
            raise serializers.ValidationError(
                'Internal error: PlayerCreateSerializer requires '
                'account to be passed via save(account=...).'
            )
        username = validated_data.pop('username', '').strip()
        password = validated_data.pop('password', '').strip()
        user_id  = validated_data.pop('user_id', None)

        # Resolve / validate the existing-user link before we create
        # anything so we can fail cleanly without an orphan Player.
        existing_user = None
        if user_id is not None:
            try:
                existing_user = User.objects.get(pk=user_id, account=account)
            except User.DoesNotExist:
                raise serializers.ValidationError(
                    {'user_id': 'No such member in this account.'}
                )

        # New-login path: ensure the username is unique within this account.
        if username:
            if User.objects.filter(
                account=account, username__iexact=username,
            ).exists():
                raise serializers.ValidationError({
                    'username': 'A user with that username already '
                                'exists in this account.',
                })

        player = Player(account=account, **validated_data)
        player.save()

        if existing_user is not None:
            # Re-target whichever Player previously held this user.
            Player.objects.filter(
                account=account, user=existing_user,
            ).exclude(pk=player.pk).update(user=None)
            player.user = existing_user
            player.save(update_fields=['user'])
        elif username and password:
            name_parts = (validated_data.get('name') or '').split()
            user = User.objects.create_user(
                username=username,
                password=password,
                email=validated_data.get('email', ''),
                first_name=name_parts[0] if name_parts else '',
                account=account,
            )
            player.user = user
            player.save(update_fields=['user'])

        return player


from core.models import Course


class CourseTeeSummarySerializer(serializers.ModelSerializer):
    """
    Compact tee view nested inside CourseSerializer.  Skips the
    18-element `holes` JSON so the course list payload stays small
    while still giving the client enough to render the tee list.
    """
    # True for a TD-built re-index, so the list can mark it as one.
    is_custom_index = serializers.BooleanField(read_only=True)

    class Meta:
        model  = Tee
        fields = ['id', 'tee_name', 'slope', 'course_rating', 'par',
                  'sex', 'sort_priority', 'is_custom_index']
        read_only_fields = fields


class CourseSerializer(serializers.ModelSerializer):
    """
    Course list / detail.  `tees` is a nested compact-tee list so a
    single GET /courses/ gives the management screen everything it
    needs to render per-tee delete affordances without a follow-up
    fetch.  Holes are intentionally omitted from this shape — pull
    them via GET /tees/ when actually scoring a round.
    """
    tees = serializers.SerializerMethodField()

    class Meta:
        model  = Course
        fields = ['id', 'name', 'golf_api_id',
                  'city', 'state', 'country', 'latitude', 'longitude',
                  'created_at', 'tees', 'doubled_of']
        read_only_fields = ['id', 'golf_api_id', 'created_at', 'doubled_of']

    def get_tees(self, obj):
        # Current revisions only — retired (superseded) tees are historical and
        # not shown as manageable rows.
        qs = (obj.tees.filter(superseded_by__isnull=True)
              .order_by('sort_priority', 'tee_name'))
        return CourseTeeSummarySerializer(qs, many=True).data


class CatalogCourseSerializer(serializers.ModelSerializer):
    """
    A shared-catalog course (search results + add-from-catalog).  `tee_count`
    keeps the payload light; `already_in_account` is True when the requesting
    account already has a copy (set via serializer context `owned_api_ids`).
    """
    tee_count          = serializers.IntegerField(source='tees.count', read_only=True)
    already_in_account = serializers.SerializerMethodField()

    class Meta:
        from core.models import CatalogCourse
        model  = CatalogCourse
        fields = ['id', 'golf_api_id', 'name', 'city', 'state', 'country',
                  'latitude', 'longitude', 'tee_count', 'already_in_account']
        read_only_fields = fields

    def get_already_in_account(self, obj) -> bool:
        owned = self.context.get('owned_api_ids') or set()
        return obj.golf_api_id in owned


class TeeSerializer(serializers.ModelSerializer):
    course = CourseSerializer(read_only=True)
    # A TD-built re-index (console/custom_tees.py).  Exposed so the tee picker
    # can MARK it: a golfer who knows the course will notice their stroke landed
    # somewhere new, and "the TD set this" is the answer to that question before
    # it gets asked on the 4th tee.  `custom_index_of` names the tee it forked
    # from, which is what makes the pair read as a choice rather than a mystery
    # fifth tee box.
    is_custom_index = serializers.BooleanField(read_only=True)
    custom_index_of = serializers.PrimaryKeyRelatedField(read_only=True)

    # **Which golfers should be OFFERED this tee**, and whether it is the one
    # handicaps are measured from. Both derive from the basis (see
    # `services/tee_defaults.py`), and both are computed HERE so the two
    # endpoints that list tees cannot drift: round setup reads `/tees/`
    # before any foursome exists and answers off the COURSE default, while
    # `/foursomes/{id}/tees/` can also see a round or tournament override.
    #
    # Empty list / false whenever no basis applies, which is every account
    # that has never set one -- so a client reading these keys behaves
    # exactly as it does today until somebody names a tee.
    suggested_for_sex = serializers.SerializerMethodField()
    is_basis          = serializers.SerializerMethodField()

    class Meta:
        model  = Tee
        fields = ['id', 'course', 'tee_name', 'slope', 'course_rating',
                  'par', 'holes', 'sex', 'sort_priority',
                  'is_custom_index', 'custom_index_of',
                  'suggested_for_sex', 'is_basis']
        read_only_fields = ['id']

    def _basis(self, obj):
        """The basis tee that governs THIS tee's course.

        `basis_by_course` in the context wins when present (a round or
        tournament override); otherwise the course's own default, which is
        what makes the suggestion work before a round exists.
        """
        override = (self.context.get('basis_by_course') or {})
        if obj.course_id in override:
            return override[obj.course_id]
        return getattr(obj.course, 'default_basis_tee', None)

    def get_suggested_for_sex(self, obj) -> list:
        from services.tee_defaults import default_tee_for
        basis = self._basis(obj)
        if basis is None:
            return []
        tees = self.context.get('course_tees_by_id', {}).get(obj.course_id)
        if tees is None:
            tees = list(obj.course.tees.filter(superseded_by__isnull=True))
        out = []
        for sex in ('M', 'W'):
            pick = default_tee_for(sex, basis, tees)
            if pick is not None and pick.id == obj.id:
                out.append(sex)
        return out

    def get_is_basis(self, obj) -> bool:
        basis = self._basis(obj)
        return basis is not None and basis.id == obj.id


# ===========================================================================
# 2. Tournament / round hierarchy
# ===========================================================================

class MembershipSerializer(serializers.ModelSerializer):
    player       = PlayerSerializer(read_only=True)
    player_id    = serializers.PrimaryKeyRelatedField(
        source='player', queryset=Player.objects.all(), write_only=True
    )
    tee          = TeeSerializer(read_only=True)
    # The player's TournamentTeam.colour within the round's tournament,
    # if any.  Null on casual rounds (no tournament) or for players who
    # haven't been assigned to a cup team yet.  Mobile resolves the
    # colour name (e.g. "Red", "Tilden Blue") to a Color via the
    # existing palette helper; the round dashboard uses this to color
    # each player row so the TD can see team distribution at a glance.
    cup_team_colour = serializers.SerializerMethodField()
    cup_team_name   = serializers.SerializerMethodField()
    # {hole: parent tee name} when this golfer is on a COMBO set — see
    # services/combo_tees. Empty for an ordinary tee AND for a combo the data
    # cannot resolve, which are the same thing from the reader's side: nothing
    # is drawn. Sent as a whole map rather than per hole because the answer is
    # fixed at setup — the indicator is on all eighteen holes or none, which is
    # what stops it appearing and disappearing mid-round.
    combo_tee_by_hole = serializers.SerializerMethodField()

    def get_combo_tee_by_hole(self, obj) -> dict:
        if obj.tee_id is None:
            return {}
        from services.combo_tees import is_combo, tee_map
        if not is_combo(obj.tee):
            return {}          # the common case, and it costs one string test
        return {str(k): v for k, v in tee_map(obj.tee).items()}

    class Meta:
        model  = FoursomeMembership
        fields = [
            'id', 'player', 'player_id', 'tee',
            'course_handicap', 'playing_handicap',
            'playing_handicap_override',
            'cup_team_colour', 'cup_team_name', 'is_scorer', 'private_from_followers',
            'withdrew_after_hole', 'withdrew_killed_next_hole',
            'combo_tee_by_hole',
        ]
        read_only_fields = [
            'id', 'tee', 'course_handicap', 'playing_handicap',
            # Written through the tees endpoint, which is the one place that
            # also keeps course/playing handicap consistent with it.
            'playing_handicap_override',
            'cup_team_colour', 'cup_team_name', 'is_scorer', 'private_from_followers',
            'withdrew_after_hole', 'withdrew_killed_next_hole',
        ]

    def _team_for(self, obj):
        # Skip phantoms entirely.
        if obj.player.is_phantom:
            return None
        tourney = getattr(obj.foursome.round, 'tournament', None)
        if tourney is None:
            return None
        # TournamentTeam hangs off TeamTournament, not the plain
        # Tournament — so we have to traverse the reverse-OneToOne.
        # Casual tournaments / non-Ryder-Cup tournaments won't have
        # one, in which case the player has no cup team and we return
        # None.
        try:
            team_tourney = tourney.team_tournament
        except Exception:
            return None
        from tournament.models import TournamentTeam
        return (
            TournamentTeam.objects
            .filter(tournament=team_tourney, players=obj.player)
            .first()
        )

    def get_cup_team_colour(self, obj):
        team = self._team_for(obj)
        return team.colour if team else None

    def get_cup_team_name(self, obj):
        team = self._team_for(obj)
        return team.name if team else None


class FoursomeSerializer(serializers.ModelSerializer):
    memberships      = MembershipSerializer(many=True, read_only=True)
    pink_ball_order  = serializers.JSONField(read_only=True)
    active_games     = serializers.SerializerMethodField()
    configured_games = serializers.SerializerMethodField()
    has_any_score    = serializers.SerializerMethodField()
    # Whether setup may still be corrected — the 3-hole edit ceiling, and the
    # games that narrow it. Sent rather than derived on the client: a phone
    # that counted to three itself would be an eleventh copy of the rule, and
    # would not know that a Banker round has no window at all.
    setup_editable   = serializers.SerializerMethodField()
    setup_edit_note  = serializers.SerializerMethodField()
    # True when the viewer is a designated (phone-matched) scorer of THIS
    # foursome — lets the app show Enter Scores + Edit Tees for a cross-account
    # scorer's own group while hiding TD config elsewhere.
    you_score        = serializers.SerializerMethodField()
    # False only for a group a SPARSE 40 Balls has left out, so the ball
    # picker does not come up for a group that is not playing for it.
    plays_forty_balls = serializers.SerializerMethodField()

    def get_plays_forty_balls(self, obj) -> bool:
        """Is this group in the round's 40 Balls pool?

        **True whenever there is no narrowing**, which is every round before
        sparse participation — so the shipped client is unchanged and a round
        with the game active but not yet configured still offers the picker,
        exactly as it did. The client must not derive this: the answer is a
        row in a join table it does not hold.
        """
        from services.group_field import plays_pool_game
        cfg = getattr(obj.round, 'forty_balls_config', None)
        return plays_pool_game(obj, cfg)

    def get_you_score(self, obj) -> bool:
        request = self.context.get('request')
        if request is None:
            return False
        from accounts.scoring_access import user_scores_foursome
        return user_scores_foursome(request.user, obj)

    def get_setup_editable(self, obj) -> bool:
        """True while tees, forced handicaps and teams can still be corrected.

        Replaces `has_any_score` as the gate for the Tees & Handicaps and Edit
        Configuration buttons. Those used to vanish the moment a real score
        landed, which matched the old server rule exactly — and would have made
        the whole edit window unreachable from the app the day the rule changed.
        """
        from services.edit_window import edits_open
        return edits_open(obj)

    def get_setup_edit_note(self, obj) -> str:
        """`2 of 3 holes used` — what the window has left, for the button's
        subtitle. Empty once it has closed, because the button is gone."""
        from services.edit_window import ceiling_for, edits_open, scored_holes
        if not edits_open(obj):
            return ''
        played  = scored_holes(obj)
        ceiling = ceiling_for(obj)
        if not played or not ceiling:
            return ''
        return f'{played} of {ceiling} holes used'

    def get_has_any_score(self, obj):
        """True iff at least one REAL player has a HoleScore with a
        gross_score on this foursome.  Used by the mobile client to
        gate the 'Confirm Tee Boxes' button — once real scoring begins
        the tees are locked in (server-side validation refuses the
        change too).  Excludes phantom-player scores so setup flows
        that pre-populate phantom rows (Sixes phantoms, Pink Ball
        rotation, etc.) don't lock out tee editing for 3-somes before
        any real round has begun."""
        from games.models import TeamHoleScore
        from scoring.models import HoleScore
        if HoleScore.objects.filter(
                foursome=obj,
                gross_score__isnull=False,
                player__is_phantom=False).exists():
            return True
        # A one-ball game — a scramble, alternate shot, Chapman — records ONE
        # team score a hole and no per-golfer HoleScore at all.  Counting only
        # HoleScore left those foursomes reading as unstarted however far in
        # they were, so the hub said "Start Match" on the back nine.
        return TeamHoleScore.objects.filter(
            foursome=obj, gross_score__isnull=False).exists()

    # Map RyderCupFoursomeConfig.game_type → active_games key.
    # GameType enum values (strings) as stored in the DB.
    # 'singles' is pure 1-v-1 match play — it shares the match_play
    # bracket model and the same score-entry / summary endpoints.
    _CUP_GAME_TYPE_MAP = {
        'nassau'       : 'nassau',
        'irish_rumble' : 'irish_rumble',
        'match_play'   : 'match_play',
        'singles'      : 'match_play',
        'skins'        : 'skins',
    }

    def get_active_games(self, obj):
        """
        Return the effective active-games list for this foursome.

        Priority:
          1. Explicit per-foursome override (foursome.active_games non-empty),
             BUT if the stored list is ['match_play'] and this is a cup singles
             foursome (singles_nassau / singles_18), correct it to the proper key
             so Flutter can detect cup singles handicap mode correctly.
          2. Cup match assignment (RyderCupFoursomeConfig.game_type) — so the
             score-entry screen title shows only the game this group is playing,
             not the full round-level union of all cup game types.
          3. Empty list (caller falls back to round.active_games)
        """
        if obj.active_games:
            games = list(obj.active_games)
            # Fix legacy foursomes that were saved with 'match_play' instead of
            # the correct 'singles_nassau' or 'singles_18' key.
            if games == ['match_play']:
                try:
                    cup_cfg = obj.ryder_cup_foursome_config
                    from core.models import GameType as GT
                    if cup_cfg.game_type in (GT.SINGLES_NASSAU, GT.SINGLES_18):
                        return [cup_cfg.game_type]
                except ObjectDoesNotExist:
                    pass
            return games
        try:
            cup_cfg   = obj.ryder_cup_foursome_config
            game_key  = self._CUP_GAME_TYPE_MAP.get(cup_cfg.game_type, cup_cfg.game_type)
            return [game_key]
        except ObjectDoesNotExist:
            pass
        return []

    def get_configured_games(self, obj):
        """
        Return a list of game keys that have been explicitly set up for this
        foursome (game model row exists), independent of active_games.
        """
        games = []
        # A foursome can hold more than one Nassau-family match (team Nassau +
        # Singles Match + Nassau Nine), each a NassauGame row keyed by
        # game_type.  Report every one so the hub's "needs setup vs play"
        # routing and the leaderboard tabs resolve each game.
        try:
            # Exclude the internal Triple Nassau child rows (triple_1/2/3) — the
            # container reports as 'triple_nassau' below, not per pair.
            games.extend(
                obj.nassau_games
                .exclude(game_type__in=('triple_1', 'triple_2', 'triple_3',
                                        'af_1', 'af_2', 'af_3'))
                .values_list('game_type', flat=True)
            )
        except Exception:
            pass
        if obj.triple_nassau_games.exists():
            games.append('triple_nassau')
        # Annandale Friday's three matches report as the one container, the
        # same way Triple Nassau's do — never as three bare Nassaus.
        if hasattr(obj, 'annandale_friday_game'):
            games.append('annandale_friday')
        # OneToOne relationships — a missing row raises RelatedObjectDoesNotExist.
        # Catch ONLY that: a bare `except Exception` here silently swallows real
        # DB errors (e.g. an unapplied migration leaving a column missing), which
        # aborts the surrounding transaction and makes the *next* query blow up
        # with a misleading "current transaction is aborted".
        for attr, key in [
            ('skins_game',         'skins'),
            ('spots_game',         'spots'),
            ('poker_golf_game',    'poker_golf'),
            ('scotch_game',        'six_point_scotch'),
            ('wolf_hammer_game',   'wolf_hammer'),
            ('points_531_game',    'points_531'),
            ('vegas_game',         'vegas'),
            ('fourball_game',      'fourball'),   # re-keyed by ball_format below
            ('three_person_match', 'three_person_match'),
            ('wolf_game',          'wolf'),
            ('rabbit_game',        'rabbit'),
            ('honors_game',        'honors'),
            ('survivor_game',      'survivor'),
            ('sequoya_threes_game','sequoya_threes'),
            ('banker_game',        'banker'),
            ('triple_cup_game',    'triple_cup'),
        ]:
            try:
                getattr(obj, attr)
                games.append(key)
            except ObjectDoesNotExist:
                pass
        # A two-man scramble / alternate-shot match lives on the Fourball
        # tables — report it under ITS game slug, not 'fourball'.
        if 'fourball' in games:
            try:
                fmt = obj.fourball_game.ball_format
            except ObjectDoesNotExist:        # pragma: no cover
                fmt = 'best_ball'
            if fmt == 'scramble':
                games[games.index('fourball')] = 'scramble_match'
            elif fmt == 'alternate_shot':
                games[games.index('fourball')] = 'alternate_shot_match'
        # FK relationships — check if any rows exist
        if obj.sixes_segments.exists():
            games.append('sixes')
        # match_play: configured as soon as any bracket row exists.
        # Previously this required payout_config != {}, but that caused the
        # score-entry screen to skip loading match play data when only an
        # entry fee (no payout split) was configured.  The "Set Up Bracket"
        # buttons on the round screen are gated on round.active_games, not
        # configured_games, so this change does not affect that display.
        if obj.match_play_brackets.exists():
            games.append('match_play')
        if obj.pink_ball_order:
            games.append('pink_ball')
        if obj.irish_rumble_results.exists():
            games.append('irish_rumble')
        # Cup match assignment counts as "configured" for its game type.
        try:
            cup_cfg  = obj.ryder_cup_foursome_config
            game_key = self._CUP_GAME_TYPE_MAP.get(cup_cfg.game_type, cup_cfg.game_type)
            if game_key not in games:
                games.append(game_key)
        except ObjectDoesNotExist:
            pass
        # Round-level casual games (Stroke Play / Stableford) have their config
        # on the Round, not the foursome — report them here too so the hub can
        # show "Set up" vs "Edit" consistently across all side games.
        rnd = obj.round
        try:
            rnd.low_net_config
            games.append('low_net_round')
        except ObjectDoesNotExist:
            pass
        # **Configured is the CONFIG here, not a result row.** Irish Rumble
        # above reports off `irish_rumble_results` because it has some; Better
        # Ball persists nothing (one segment, board computed live), so the row
        # that says the TD has set it up is the config itself.
        # Hot Spot, same reasoning: HotSpotResult rows exist only once a
        # score lands, so the config is what says the TD has set it up.
        try:
            rnd.hot_spot_config
            games.append('hot_spot')
        except ObjectDoesNotExist:
            pass
        try:
            rnd.better_ball_config
            games.append('better_ball')
        except ObjectDoesNotExist:
            pass
        try:
            rnd.stableford_config
            games.append('stableford')
        except ObjectDoesNotExist:
            pass
        try:
            rnd.tilt_config
            games.append('tilt')
        except ObjectDoesNotExist:
            pass
        # Solo reports its own VARIANT's slug, because that is what the hub
        # and the entry screen hold — `solo_nassau`, not `solo`. One row, one
        # of three names.
        try:
            games.append(f'solo_{rnd.solo_game.variant}')
        except ObjectDoesNotExist:
            pass
        return games

    # Custom group name + the resolved label ("<name>" or "Group N").
    display_name = serializers.ReadOnlyField()

    class Meta:
        model  = Foursome
        fields = [
            'id', 'group_number', 'name', 'display_name', 'has_phantom',
            'pink_ball_order', 'active_games', 'configured_games',
            'tee_time', 'memberships', 'has_any_score', 'you_score',
            'setup_editable', 'setup_edit_note',
            # Sparse 40 Balls: false only for a group left out of the pool.
            'plays_forty_balls',
            # Scoring on paper: this group enters nothing of its own and the
            # TD transcribes the card. Declared by him, not derived — see
            # `Foursome.paper_card`.
            'paper_card',
            # Shotgun start (see docs/hole-flexibility.md): this group's per-group
            # starting hole (null = inherit the round's) + a display-only tee-slot
            # label (e.g. "A"/"B") rendered as "7A"/"7B" on a shared hole.
            'starting_hole', 'shotgun_slot',
        ]
        read_only_fields = ['id']


class RoundSerializer(serializers.ModelSerializer):
    course         = CourseSerializer(read_only=True)
    foursomes      = FoursomeSerializer(many=True, read_only=True)
    is_cup_round   = serializers.SerializerMethodField()
    is_final_round = serializers.SerializerMethodField()
    has_day_bet    = serializers.SerializerMethodField()
    has_skins_pool = serializers.SerializerMethodField()
    is_claremont   = serializers.SerializerMethodField()
    # The game this round is SCORED on and does not say it is playing — an
    # individual-play tournament sets its method once, on the tournament, so
    # the round's own `active_games` carries only its side games.
    scoring_game   = serializers.SerializerMethodField()
    tournament_name = serializers.SerializerMethodField()
    can_regroup    = serializers.SerializerMethodField()
    # True when this round belongs to a Team Play tournament. The card and the
    # board are different enough — one number a hole, or four with a count —
    # that the app dispatches on it rather than inferring from active_games.
    is_team_play_round = serializers.SerializerMethodField()
    # Which Foursome Play card to draw, and — for a shamble — how many of the
    # four scores count on each hole, so the standard score-entry screen can
    # tint the counting ones without a second round-trip.
    team_play = serializers.SerializerMethodField()
    ir_balls_config = serializers.SerializerMethodField()
    # True for a standalone casual round (no parent tournament).  The mobile
    # app uses this to label the round hub by its game (not "Round N", a
    # tournament-only concept) and to offer an Exit-to-home action.
    is_casual      = serializers.SerializerMethodField()
    # Scoring-completeness signals for the "Complete Round" guard — so the app
    # can warn before finishing a round that still has unscored holes.
    all_holes_scored = serializers.SerializerMethodField()
    holes_remaining  = serializers.SerializerMethodField()
    holes_awaiting   = serializers.SerializerMethodField()
    holes_unscored   = serializers.SerializerMethodField()
    # True only for the round's TD/organizer (round is in the viewer's account
    # AND they're an admin). A cross-account designated scorer gets False, so the
    # app hides TD config (set scorer, configure games, move players, the
    # multi-skins pool button) and shows only score entry + tee editing.
    can_manage     = serializers.SerializerMethodField()

    def get_can_manage(self, obj) -> bool:
        request = self.context.get('request')
        if request is None:
            return False
        user = request.user
        return bool(
            obj.account_id == getattr(user, 'account_id', None)
            and getattr(user, 'is_account_admin', False)
        )

    def get_tournament_name(self, obj):
        return obj.tournament.name if obj.tournament_id else None

    def get_is_cup_round(self, obj):
        """True when this round has a Ryder Cup config (was set up via CupRoundSetupScreen)."""
        return hasattr(obj, 'ryder_cup_config')

    def get_can_regroup(self, obj) -> bool:
        """Whether this round's groups can still be redrawn.

        The answer is "nobody has teed off yet", not "the round is pending" —
        setting a round up flips it to in_progress, so the pending test (which
        is what gated the only entry point) shut the door the instant the draw
        was saved, hours before anybody played. Re-pairing between rounds is
        the normal thing a TD wants: leaders out last, or just mixing the
        groups up.

        The client is told rather than deriving it, because the rule is
        `HoleScore.foursome` being CASCADE and that is not a fact a phone can
        see.
        """
        from services.round_setup import round_has_real_scores
        return not round_has_real_scores(obj)

    def get_has_day_bet(self, obj) -> bool:
        """Whether this round's day bet is actually SET UP.

        `is_final_round` says one could exist here; this says one does. The
        hub needs both: it draws the configure button only for a day bet that
        is on, so turning the switch off on the side games screen takes the
        button away with it rather than leaving a live entry point to a bet
        nobody is playing.
        """
        return getattr(obj, 'day_bet_config', None) is not None

    def get_scoring_game(self, obj):
        """`low_net_round` / `stableford` on a tournament round, else null.

        Sent rather than derived, because the answer is the TOURNAMENT's
        `scoring_method` and a round payload does not carry it. Null on every
        casual round, where a round that plays stroke play says so in
        `active_games` — see `low_net_round.unstated_scoring_game` for why
        this is not the leaderboard's question.
        """
        from services.low_net_round import unstated_scoring_game
        return unstated_scoring_game(obj)

    def get_has_skins_pool(self, obj) -> bool:
        """Whether this round's skins pool has a roster yet.

        `multi_skins` in `active_games` says the round is playing one; this
        says it has been set up. Same split as `has_day_bet`, and the hub
        needs both for the same reason: a side game is switched on and
        configured in two separate moves, so the button has to read *Set up*
        before it reads *Edit*. The pool is ROUND-level, which is why it
        cannot ride in a foursome's `configured_games`.
        """
        # The row's existence is the answer, like `has_day_bet` — turning
        # the switch on only adds the slug to `active_games`, so a game row
        # means somebody has been through the setup screen. Asking
        # `participants.exists()` as well would be a SECOND query per round
        # on a list that serialises many.
        return getattr(obj, 'multi_skins_game', None) is not None

    def get_is_claremont(self, obj) -> bool:
        from api.views import _round_is_claremont
        return _round_is_claremont(obj)

    def get_is_final_round(self, obj) -> bool:
        """True when this is the last round of a multi-round tournament.

        The day bet lives here and only here, and the round hub has to know
        BEFORE it draws a button — an entry point that leads to "not this
        round" is worse than no entry point. The client is told rather than
        deriving it, because deriving needs the tournament's total and the hub
        only loads the round.
        """
        t = obj.tournament
        if t is None or (t.total_rounds or 0) < 2:
            return False
        return obj.round_number == t.total_rounds

    def get_is_team_play_round(self, obj) -> bool:
        """True when the parent tournament is a Team Play event with its
        config saved. Both halves matter: the shape marker says which flow, and
        the config is what the card reads."""
        tournament = obj.tournament
        return bool(
            tournament
            and tournament.is_team_play
            and hasattr(tournament, 'team_play_config')
        )

    def get_team_play(self, obj):
        """Null for every other shape. A scramble enters one number on the
        driver's row; a shamble enters four and the card says which counted."""
        if not self.get_is_team_play_round(obj):
            return None
        from services.team_play_state import hole_data, resolved_counts
        cfg = obj.tournament.team_play_config
        first = obj.foursomes.order_by('group_number').first()
        counts = resolved_counts(first, cfg) if first else {}
        return {
            'format'     : cfg.team_format,
            'team_size'  : cfg.team_size,
            'ball_counts': {str(k): v for k, v in counts.items()},
            'holes'      : hole_data(first) if first else [],
        }

    def get_is_casual(self, obj) -> bool:
        """True for a standalone casual round (no parent tournament)."""
        return obj.tournament_id is None

    def get_all_holes_scored(self, obj) -> bool:
        """True when every foursome has a score on every hole it's expected to
        play (same rule the Complete Round endpoint uses to unblock)."""
        from .views import RoundCompleteView
        return RoundCompleteView._all_foursomes_done(obj)

    def get_holes_unscored(self, obj) -> list:
        """The holes with NO score at all — `holes_remaining` as a LIST.

        The count alone cannot be named in a dialog, and a warning a golfer
        can check beats one he has to take on trust. Same arithmetic as
        `get_holes_remaining`, which is kept because the shipped client
        reads it.
        """
        from .views import RoundCompleteView
        from games.models import TeamHoleScore
        from scoring.models import HoleScore
        config = getattr(
            getattr(obj, 'tournament', None), 'team_play_config', None)
        one_ball = config is not None and config.plays_one_ball
        out = set()
        for fs in obj.foursomes.all():
            expected = RoundCompleteView._expected_holes(fs)
            if one_ball:
                scored = set(
                    TeamHoleScore.objects
                    .filter(foursome=fs, team=None, gross_score__isnull=False)
                    .values_list('hole_number', flat=True))
            else:
                scored = set(
                    HoleScore.objects
                    .filter(foursome=fs, gross_score__isnull=False)
                    .values_list('hole_number', flat=True))
            out |= (expected - scored)
        return sorted(out)

    def get_holes_awaiting(self, obj) -> list:
        """Holes where SOME golfer still has no score, but not nobody.

        Reported from the course (round 489, 26 Oct 2026): a Sixes round that
        was fully scored showed `Finish early? — 1 hole still has no score`.
        Two rules were answering one question and they disagreed:

        * `all_holes_scored` counts hole COVERAGE — a hole is done when
          ANYBODY has a score on it. That leniency is deliberate and has to
          stay: an alt-shot hole only ever has one partner posting, so a
          per-golfer rule would make every Triple Cup foursomes round
          permanently unfinishable.
        * Score entry counts per GOLFER, so three of four reads as a hole
          with no score at all — which is what the copy then said, about a
          hole that plainly had three.

        So this is the third answer, and the only one that is about the gap:
        the holes a group is still waiting on somebody for. It gates NOTHING
        — the round completes on coverage exactly as before — and it exists
        so the hub can warn in the same cases score entry does, and so the
        message can name the holes rather than be disbelieved.

        Empty for a one-ball format, where one score IS the hole.
        """
        from .views import RoundCompleteView
        from scoring.models import HoleScore
        config = getattr(
            getattr(obj, 'tournament', None), 'team_play_config', None)
        if config is not None and config.plays_one_ball:
            return []
        out = set()
        for fs in obj.foursomes.all():
            expected = RoundCompleteView._expected_holes(fs)
            active = [
                m for m in fs.memberships.all()
                if not m.player.is_phantom
            ]
            if not active:
                continue
            scored = {}
            for h, pid in (HoleScore.objects
                           .filter(foursome=fs, gross_score__isnull=False)
                           .values_list('hole_number', 'player_id')):
                scored.setdefault(h, set()).add(pid)
            for h in expected:
                got = scored.get(h, set())
                if not got:
                    continue          # nobody has played it — not a gap
                for m in active:
                    # A golfer who withdrew before this hole is not awaited.
                    if (m.withdrew_after_hole is not None
                            and h > m.withdrew_after_hole):
                        continue
                    if m.player_id not in got:
                        out.add(h)
                        break
        return sorted(out)

    def get_holes_remaining(self, obj) -> int:
        """Total count of expected-but-unscored holes across all foursomes
        (0 when the round is fully scored).  Drives the Complete Round warning."""
        from .views import RoundCompleteView
        from games.models import TeamHoleScore
        from scoring.models import HoleScore
        # A one-ball team format posts a TeamHoleScore rather than four
        # HoleScores, so counting the wrong table reports every hole
        # outstanding on a round that is finished.
        config = getattr(
            getattr(obj, 'tournament', None), 'team_play_config', None)
        one_ball = config is not None and config.plays_one_ball
        total = 0
        for fs in obj.foursomes.all():
            expected = RoundCompleteView._expected_holes(fs)
            if one_ball:
                scored = set(
                    TeamHoleScore.objects
                    .filter(foursome=fs, team=None, gross_score__isnull=False)
                    .values_list('hole_number', flat=True)
                )
            else:
                scored = set(
                    HoleScore.objects
                    .filter(foursome=fs, gross_score__isnull=False)
                    .values_list('hole_number', flat=True)
                )
            total += len(expected - scored)
        return total

    def get_ir_balls_config(self, obj):
        """
        The round's balls-to-count plan — list of
        {start_hole, end_hole, balls_to_count} dicts, or [] if not configured.
        Consumed by the score-entry screen to show "Best N of M" per hole.

        **It answers for Better Ball too**, which asks the same question with
        one flat segment. The two games are mutually exclusive on a round, so
        there is exactly one answer and no ordering to arbitrate.

        The key keeps its Irish Rumble name on purpose: the shipped client
        reads `ir_balls_config`, and renaming it would take the banner down on
        every installed phone to buy nothing a comment cannot say.
        """
        try:
            return obj.irish_rumble_config.segments or []
        except Exception:
            pass
        try:
            return obj.better_ball_config.segments()
        except Exception:
            return []

    class Meta:
        model  = Round
        fields = [
            'id', 'round_number', 'date', 'course', 'status', 'tournament_id',
            'active_games', 'primary_game', 'game_point_values', 'bet_unit',
            # Mixed-cup per-game plan (foursome-equivalent units) so the group
            # builder can show a worklist of what's left to build.
            'cup_group_counts',
            'handicap_mode', 'net_percent', 'net_max_double_bogey',
            'num_holes', 'starting_hole',
            'scramble_config', 'notes', 'foursomes',
            'is_cup_round', 'is_final_round', 'has_day_bet', 'is_claremont',
            'has_skins_pool',
            # What this round is scored on when its games do not say.
            'scoring_game', 'tournament_name',
            'can_regroup',
            'is_team_play_round', 'team_play',
            'ir_balls_config', 'can_manage',
            'is_casual', 'all_holes_scored', 'holes_remaining',
            'holes_awaiting', 'holes_unscored',
            # Public spectator URL token — used by mobile's "Share Watch
            # Link" button to construct /watch/<token>/.
            'watch_token',
        ]
        read_only_fields = ['id', 'watch_token', 'can_manage']


class RoundListSerializer(serializers.ModelSerializer):
    """Lightweight round serializer — no foursomes (used inside TournamentSerializer)."""
    course_name = serializers.CharField(source='course.name', read_only=True)
    course_id   = serializers.IntegerField(source='course.id',   read_only=True)
    can_regroup = serializers.SerializerMethodField()

    def get_can_regroup(self, obj) -> bool:
        """Whether this round's groups can still be redrawn — see
        `RoundSerializer.get_can_regroup`. It is on the LIGHTWEIGHT serializer
        too because the tournament card is where a TD redraws from, and that
        card is built from this.

        One query per round on a list that is already one query per round for
        its course; a tournament has a handful of rounds, not a field of them.
        """
        from services.round_setup import round_has_real_scores
        return not round_has_real_scores(obj)

    class Meta:
        model  = Round
        fields = [
            'id', 'round_number', 'date', 'course_id', 'course_name',
            'status', 'active_games', 'game_point_values', 'bet_unit',
            'cup_group_counts', 'can_regroup',
        ]
        read_only_fields = ['id']


class GameSuggestionSerializer(serializers.ModelSerializer):
    """A user's "suggest a new game" note. Submitter/account are set server-side
    from the request, never trusted from the client."""
    class Meta:
        from core.models import GameSuggestion
        model  = GameSuggestion
        fields = ['id', 'game_name', 'num_players', 'num_rounds',
                  'hole_scoring', 'betting', 'notes', 'contact_email',
                  'created_at']
        read_only_fields = ['id', 'created_at']


class CasualRoundSummarySerializer(serializers.Serializer):
    """
    Lightweight summary of an in-progress casual round for the Casual Rounds list screen.
    Returned by GET /api/rounds/casual/.
    """
    id                  = serializers.IntegerField()
    date                = serializers.DateField()
    course_name         = serializers.CharField()
    status              = serializers.CharField()
    active_games        = serializers.ListField(child=serializers.CharField())
    # True when the round's Nassau is Overall-only — i.e. the "18-Hole Match"
    # shortcut — so the list can label it accordingly rather than "Nassau".
    is_eighteen_hole_match = serializers.BooleanField(default=False)
    is_claremont = serializers.BooleanField(default=False)
    bet_unit            = serializers.DecimalField(max_digits=6, decimal_places=2)
    current_hole        = serializers.IntegerField()   # 0 = not started
    created_by_player_id = serializers.IntegerField(allow_null=True)
    foursome_id         = serializers.IntegerField(allow_null=True)
    players             = serializers.ListField(child=serializers.DictField())
    # Stored primary game (null on legacy rounds — client falls back to deriving
    # it from active_games) so the card can bold the primary vs muted side games.
    primary_game        = serializers.CharField(allow_null=True, required=False)
    # The requesting player + their result on COMPLETED rounds (null in-progress):
    # gross total and net settlement across every nettable game.
    my_player_id        = serializers.IntegerField(allow_null=True, required=False)
    my_gross            = serializers.IntegerField(allow_null=True, required=False)
    my_net              = serializers.FloatField(allow_null=True, required=False)


class TournamentSerializer(serializers.ModelSerializer):
    rounds = RoundListSerializer(many=True, read_only=True)

    class Meta:
        model  = Tournament
        fields = ['id', 'name', 'start_date', 'end_date', 'total_rounds',
                  'rounds_to_count', 'active_games', 'rounds',
                  'scoring_method', 'handicap_mode', 'net_percent',
                  'mini_singles_carve_pct', 'counting_rule',
                  'is_own', 'host_name', 'dream_round_offer']
        read_only_fields = ['id']

    # **Whether this event can play a Dream Round, and whether it already is.**
    #
    # The card draws a named button from it, beside Configure Stroke Play
    # Championship, because that is where a TD looks for tournament-level
    # config — the gear two screens deep is where `Settle up` used to hide
    # before somebody complained about exactly this.
    #
    # Sent by the server rather than worked out from `rounds` on the phone:
    # the rule lives in `services.dream_round.dream_round_available`, and a client
    # that re-derived it would be a second copy of it.
    dream_round_offer = serializers.SerializerMethodField()

    def get_dream_round_offer(self, obj):
        from services.dream_round import dream_round_available
        ok, reason = dream_round_available(obj)
        return {
            'available' : ok,
            'reason'    : reason,
            'configured': 'dream_round' in (obj.active_games or []),
            # Under two rounds it is not a condition to explain, it is the
            # wrong shape of event — the wizard hides its entry for the same
            # reason rather than disabling it.
            'offer'     : obj.rounds.count() >= 2,
        }

    # The chip-strip string the boards render — "All 2 rounds" / "Best 3 of 4".
    counting_rule = serializers.CharField(read_only=True)

    # Whether the reader's own account runs this event.  The Tournaments tab
    # also lists events the reader is PLAYING in for another account, and the
    # card must not offer a guest the TD's controls — he is often an admin of
    # his own account, so "is admin" alone would put Edit tee times and Delete
    # on somebody else's tournament.  Absent a request (a serializer used
    # outside a view) it reads as own, which is the old behaviour.
    is_own    = serializers.SerializerMethodField()
    host_name = serializers.SerializerMethodField()

    def _reader_account_id(self):
        req = self.context.get('request')
        user = getattr(req, 'user', None)
        return getattr(user, 'account_id', None)

    def get_is_own(self, obj):
        acct = self._reader_account_id()
        return acct is None or obj.account_id == acct

    def get_host_name(self, obj):
        """Whose event it is, for a guest — null on your own."""
        if self.get_is_own(obj):
            return None
        return obj.account.name if obj.account_id else None


# ===========================================================================
# 3. Score entry — input validation
# ===========================================================================

class SingleScoreSerializer(serializers.Serializer):
    """One player's gross score for a hole.

    ``gross_score`` may be null to CLEAR a previously-entered score (the client
    sends this only for the trailing/current hole, so it never leaves a gap) —
    the view deletes that HoleScore.
    """
    player_id   = serializers.IntegerField()
    gross_score = serializers.IntegerField(
        min_value=1, max_value=20, allow_null=True)


class ScoreSubmitSerializer(serializers.Serializer):
    """
    Submit scores for all players on one hole in a foursome.

    hole_number:    1–18
    scores:         list of {player_id, gross_score}
    pink_ball_lost: optional — set True if the designated player lost
                    the physical pink/red ball on this hole.
    """
    hole_number    = serializers.IntegerField(min_value=1, max_value=18)
    scores         = SingleScoreSerializer(many=True, min_length=1)
    pink_ball_lost = serializers.BooleanField(required=False, default=False)

    def validate_scores(self, value):
        player_ids = [s['player_id'] for s in value]
        if len(player_ids) != len(set(player_ids)):
            raise serializers.ValidationError("Duplicate player_id in scores list.")
        return value


class CardScoreSerializer(serializers.Serializer):
    """One golfer's gross on one hole, for the whole-card endpoint."""
    player_id   = serializers.IntegerField()
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    gross_score = serializers.IntegerField(
        min_value=1, max_value=20, allow_null=True)


class FoursomeCardSerializer(serializers.Serializer):
    """A whole paper scorecard, transcribed in one request.

    Deliberately FLAT — (player, hole, gross) triples rather than a card per
    golfer — because a partial card is the normal case here, not an error: a
    TD transcribing for a skins pool enters the pool's golfers and leaves the
    rest of the group alone.
    """
    scores = CardScoreSerializer(many=True, min_length=1, max_length=18 * 8)

    def validate_scores(self, value):
        seen = set()
        for row in value:
            key = (row['player_id'], row['hole_number'])
            if key in seen:
                raise serializers.ValidationError(
                    f"Hole {row['hole_number']} appears twice for player "
                    f"{row['player_id']}.")
            seen.add(key)
        return value


class TournamentCreateSerializer(serializers.Serializer):
    """Create a new tournament."""
    name         = serializers.CharField(max_length=150)
    start_date   = serializers.DateField()
    active_games = serializers.ListField(child=serializers.CharField(), default=list)
    total_rounds = serializers.IntegerField(default=1, min_value=1)
    # --- Individual-play scoring, set once for the whole tournament ----------
    scoring_method  = serializers.ChoiceField(
        choices=['stroke', 'stableford', 'tilt'], default='stroke')
    # Net or Gross only — strokes-off-low is a match mechanism and is not
    # offered field-wide (it survives on the Mini Singles Bracket alone).
    handicap_mode   = serializers.ChoiceField(choices=['gross', 'net'], default='net')
    net_percent     = serializers.IntegerField(default=100, min_value=0, max_value=200)
    # Best-N-of-M. Null = every round counts. The Scoring step only asks above
    # two rounds, so anything else is clamped away in validate().
    rounds_to_count = serializers.IntegerField(
        required=False, allow_null=True, default=None, min_value=1)
    mini_singles_carve_pct = serializers.IntegerField(
        default=0, min_value=0, max_value=100)

    def validate(self, attrs):
        n = attrs.get('total_rounds') or 1
        rtc = attrs.get('rounds_to_count')
        # "Rounds that count" is only a question above two rounds — below that
        # there is no answer worth asking for, so normalise rather than reject.
        if rtc is not None and (n <= 2 or rtc >= n):
            attrs['rounds_to_count'] = None
        return attrs


class RoundCreateSerializer(serializers.Serializer):
    """Create a new round, optionally inside a tournament."""
    tournament_id     = serializers.IntegerField(required=False, allow_null=True)
    course_id         = serializers.IntegerField()
    date              = serializers.DateField()
    bet_unit          = serializers.DecimalField(max_digits=6, decimal_places=2, default='0.00')
    active_games      = serializers.ListField(child=serializers.CharField(), default=list)
    primary_game      = serializers.CharField(required=False, allow_null=True,
                                               allow_blank=True, default=None)
    game_point_values = serializers.JSONField(required=False, default=dict)
    cup_group_counts  = serializers.JSONField(required=False, default=dict)
    round_number      = serializers.IntegerField(default=1, min_value=1)
    notes             = serializers.CharField(default='', allow_blank=True)
    handicap_mode     = serializers.ChoiceField(
        choices=['gross', 'net', 'strokes_off'], default='net'
    )
    net_percent       = serializers.IntegerField(default=100, min_value=0, max_value=200)
    net_max_double_bogey = serializers.BooleanField(default=True)
    # Holes played (see docs/hole-flexibility.md). Defaults reproduce a normal
    # 18-hole round from hole 1. num_holes is validated against the course size
    # in the view (a 9-hole course caps at 9).
    num_holes         = serializers.IntegerField(default=18, min_value=1, max_value=18)
    starting_hole     = serializers.IntegerField(default=1, min_value=1, max_value=18)


class PlayerTeeSelectionSerializer(serializers.Serializer):
    player_id    = serializers.IntegerField()
    tee_id       = serializers.IntegerField()
    # Optional explicit group assignment.  When supplied for ANY player,
    # all players must also supply one — and setup_round will build
    # foursomes from these numbers instead of auto-partitioning.  Groups
    # can have 1–4 players in this mode (no phantom padding).
    group_number = serializers.IntegerField(required=False, min_value=1)

class RoundSetupSerializer(serializers.Serializer):
    """
    Kick off a round: assign players to foursomes.
    players:            list of Player PKs and Tee PKs (max 16 for 4 foursomes)
    handicap_allowance: fraction of course handicap to apply (default 1.0)
    randomise:          shuffle players before grouping (default True)
    auto_setup_games:   if True, auto-configure Nassau/Sixes/MatchPlay teams
                        by handicap rank after the draw (default False)
    active_games:       list of game keys to activate for this round — if
                        provided, overwrites Round.active_games before setup
    """
    # Tournament rounds can host 60+ players (15+ foursomes).  The old
    # 20-player cap was a leftover from a 4-foursome-max assumption;
    # the rest of the pipeline (setup_round + _group_players) handles
    # arbitrary sizes already.  Keep a generous upper bound to catch
    # obvious typos / abuse without surprising real tournaments.
    # **One is a real round.** A solo game is played against par, so its
    # draw is one golfer in one group — and a casual round never pads with a
    # phantom, so nothing downstream needs a second card. The floor was 2
    # because until solo shipped there was no such round; it refused the
    # create with `non_field_errors: Ensure this field has at least 2
    # elements`, on a screen titled Tees, which names neither the field nor
    # the rule.
    players            = PlayerTeeSelectionSerializer(many=True, min_length=1, max_length=200)
    handicap_allowance = serializers.FloatField(default=1.0, min_value=0.0, max_value=1.0)
    randomise          = serializers.BooleanField(default=True)
    auto_setup_games   = serializers.BooleanField(default=False)
    active_games       = serializers.ListField(
                             child=serializers.CharField(max_length=50),
                             required=False, default=list)


class NassauSetupSerializer(serializers.Serializer):
    """
    Configure a Nassau 9-9-18 game for a foursome.

    team1/team2_player_ids: 1 or 2 player PKs each (1v1 or 2v2 best-ball).
    handicap_mode:          'net' | 'gross' | 'strokes_off'
    net_percent:            0–200, only meaningful when handicap_mode='net'
    press_mode:             'none' | 'manual' | 'auto' | 'both'
    press_unit:             dollar amount per press bet (separate from Round.bet_unit)
    variant:                'none' | 'tiebreak_2nd' | 'claremont'
                            tiebreak_2nd — 2nd best ball breaks tied holes (foursomes only)
                            claremont    — adds simultaneous 2-point bottom bet
    """
    team1_player_ids = serializers.ListField(
        child=serializers.IntegerField(), min_length=1, max_length=2,
    )
    team2_player_ids = serializers.ListField(
        child=serializers.IntegerField(), min_length=1, max_length=2,
    )
    handicap_mode = serializers.ChoiceField(
        choices=['net', 'gross', 'strokes_off'],
        default='net',
    )
    net_percent = serializers.IntegerField(
        min_value=0, max_value=200, default=100,
    )
    press_mode = serializers.ChoiceField(
        choices=['none', 'manual', 'auto', 'both'],
        default='none',
    )
    press_unit = serializers.DecimalField(
        max_digits=8, decimal_places=2, default='0.00',
    )
    # Per-side loss cap — only meaningful with presses/Claremont (the match can
    # then escalate). Null = uncapped. The unbounded base (no press, not
    # Claremont) is a fixed bet_unit × 3, so the client shows a read-only max
    # there instead of asking for a cap.
    loss_cap = serializers.DecimalField(
        max_digits=8, decimal_places=2, required=False, allow_null=True,
        default=None, min_value=0,
    )
    variant = serializers.ChoiceField(
        choices=['none', 'tiebreak_2nd', 'claremont'],
        default='none',
    )
    # Which of the three bets are live. Front+Back off = an Overall-only
    # 18-hole match.
    play_front   = serializers.BooleanField(default=True)
    play_back    = serializers.BooleanField(default=True)
    play_overall = serializers.BooleanField(default=True)
    # Nassau Nine: one match over all played holes (the setup forces the bet
    # layout, so the play_* flags above are ignored when this is set).
    single_match = serializers.BooleanField(default=False)
    # Which Nassau-family match this configures — lets a foursome hold a team
    # Nassau AND a Singles Match at once.  Optional: legacy clients omit it and
    # the view derives 'nassau' (or 'nassau_nine' when single_match is set).
    game_type = serializers.ChoiceField(
        choices=['nassau', 'nassau_nine', 'match_18'],
        required=False, allow_null=True, default=None,
    )

    def validate(self, data):
        if data.get('single_match'):
            return data  # bet layout is forced in setup_nassau
        if not (data.get('play_front') or data.get('play_back')
                or data.get('play_overall')):
            raise serializers.ValidationError(
                'At least one bet (Front, Back, or Overall) must be on.')
        return data


class NassauPressSerializer(serializers.Serializer):
    """
    POST /api/foursomes/{id}/nassau/press/
    Called by the losing team to declare a manual press.

    start_hole: hole number (1–18) at which the press begins.
    game_type:  which Nassau-family match to press (default 'nassau').
    side:       'top' (the ordinary Nassau) or 'bottom' (Claremont's
                2-points-a-hole game, which presses on its own band).
                Defaults to 'top', so a client that does not send it keeps
                pressing exactly what it always pressed.
    """
    start_hole = serializers.IntegerField(min_value=1, max_value=18)
    game_type  = serializers.ChoiceField(
        choices=['nassau', 'nassau_nine', 'match_18'],
        required=False, allow_null=True, default=None,
    )
    side       = serializers.ChoiceField(
        choices=['top', 'bottom'], required=False, default='top',
    )


class TripleNassauSetupSerializer(serializers.Serializer):
    """
    Configure a Triple Nassau for a foursome — three players, three 1v1 Nassaus.

    player_ids:    exactly 3 distinct Player PKs, in display order.
    handicap/press config is shared across all three matches.  bet_unit (the
    stake per bet) is optional; when given it's written to Round.bet_unit.
    """
    player_ids = serializers.ListField(
        child=serializers.IntegerField(), min_length=3, max_length=3,
    )
    handicap_mode = serializers.ChoiceField(
        choices=['net', 'gross', 'strokes_off'], default='strokes_off',
    )
    net_percent = serializers.IntegerField(min_value=0, max_value=200, default=100)
    press_mode  = serializers.ChoiceField(
        choices=['none', 'manual', 'auto', 'both'], default='none',
    )
    press_unit  = serializers.DecimalField(
        max_digits=8, decimal_places=2, default='0.00',
    )
    loss_cap    = serializers.DecimalField(
        max_digits=8, decimal_places=2, required=False, allow_null=True,
        default=None, min_value=0,
    )
    bet_unit    = serializers.DecimalField(
        max_digits=8, decimal_places=2, required=False, allow_null=True,
        default=None, min_value=0,
    )

    def validate_player_ids(self, value):
        if len(set(value)) != 3:
            raise serializers.ValidationError('Three distinct players are required.')
        return value


class AnnandaleFridaySetupSerializer(serializers.Serializer):
    """
    Configure an Annandale Friday for a group of 5 or 6.

    teams: the split, a list of player-id lists in display order — three pairs
    for six, a pair and a three for five. The shape itself is checked by
    `services.annandale_friday.shape_problem`, which knows the roster; this
    only checks it is a list of lists.

    One set of options for every Nassau. bet_unit (stake per bet) is optional;
    when given it's written to Round.bet_unit, as for Triple Nassau.
    """
    teams = serializers.ListField(
        child=serializers.ListField(child=serializers.IntegerField(),
                                    min_length=1),
        min_length=2, max_length=3,
    )
    handicap_mode = serializers.ChoiceField(
        choices=['net', 'gross', 'strokes_off'], default='strokes_off',
    )
    net_percent          = serializers.IntegerField(min_value=0, max_value=200,
                                                    default=100)
    second_ball_tiebreak = serializers.BooleanField(default=False)
    claremont            = serializers.BooleanField(default=False)
    auto_press           = serializers.BooleanField(default=True)
    manual_press         = serializers.BooleanField(default=False)
    press_unit  = serializers.DecimalField(
        max_digits=8, decimal_places=2, default='0.00', min_value=0,
    )
    bet_unit    = serializers.DecimalField(
        max_digits=8, decimal_places=2, required=False, allow_null=True,
        default=None, min_value=0,
    )


class AnnandaleFridayPressSerializer(serializers.Serializer):
    """Call a manual press in ONE of the three matches (1, 2 or 3)."""
    match      = serializers.IntegerField(min_value=1, max_value=3)
    start_hole = serializers.IntegerField(min_value=1, max_value=18)


class TripleNassauPressSerializer(serializers.Serializer):
    """Declare a manual press in ONE match of a Triple Nassau.

    game_type: which child match to press (triple_1 | triple_2 | triple_3).
    """
    start_hole = serializers.IntegerField(min_value=1, max_value=18)
    game_type  = serializers.ChoiceField(choices=['triple_1', 'triple_2', 'triple_3'])


class SixesSetupSerializer(serializers.Serializer):
    """
    Set up (or update) the Sixes segments and teams for a foursome.
    segments is a list matching the services/sixes.py team_data format.

    handicap_mode and net_percent are optional and default to full net
    (mode='net', net_percent=100) to preserve existing behavior for
    clients that haven't been updated yet.  'gross' ignores handicaps;
    'net' applies playing_handicap × (net_percent / 100) allocated by SI.

    scoring_format selects between 'classic' (1 pt/hole, with extras) and
    'high_low' (low+high best balls, 2 pts/hole, no extras).

    handicap_allocation picks how STROKES_OFF strokes get spread across
    the round — 'per_segment' (legacy default, splits SO across the 3
    matches) or 'full_round' (allocates by round-wide stroke index, same
    as a normal NET round).  Has no effect on NET / GROSS modes.
    """
    segments      = serializers.ListField(
                        child=serializers.DictField(),
                        min_length=1, max_length=5,
                    )
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    scoring_format      = serializers.ChoiceField(
                              choices=['classic', 'high_low'],
                              default='classic',
                          )
    handicap_allocation = serializers.ChoiceField(
                              choices=['per_segment', 'full_round'],
                              default='per_segment',
                          )


class Points531SetupSerializer(serializers.Serializer):
    """
    Set up (or update) the Points 5-3-1 game for a foursome.

    No team data to validate — Points 5-3-1 is per-player, so the only
    knobs are the handicap policy the match is played under.  Mirrors
    SixesSetupSerializer for the handicap knobs so the mobile layer can
    reuse a single handicap-picker widget across both games.
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    loss_cap      = serializers.DecimalField(
                        max_digits=8, decimal_places=2,
                        required=False, allow_null=True, default=None,
                        min_value=0,
                        help_text=(
                            "Optional per-player loss cap. Null = uncapped "
                            "(equivalently 36 × bet_unit, the 5-3-1 max). "
                            "Lower it to clip losses; winners reduce pro-rata."
                        ),
                    )
    payout_style   = serializers.ChoiceField(
                        choices=['pool', 'per_point'], default='per_point',
                    )
    per_point_mode = serializers.ChoiceField(
                        choices=['average', 'all', 'first'], default='average',
                    )


class HonorsSetupSerializer(serializers.Serializer):
    """
    Set up (or update) the Honors side game for a foursome.

    Per-player, derived from the entered scores — the only knobs are the
    handicap policy and the settlement style, mirroring Points 5-3-1 so the
    mobile layer can reuse the same handicap + payout widgets.
    """
    stake         = serializers.DecimalField(
                        max_digits=8, decimal_places=2, required=False,
                        allow_null=True, min_value=0)
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    loss_cap      = serializers.DecimalField(
                        max_digits=8, decimal_places=2,
                        required=False, allow_null=True, default=None,
                        min_value=0,
                        help_text=(
                            "Optional per-player loss cap. Null = uncapped. "
                            "Lower it to clip losses; winners reduce pro-rata."
                        ),
                    )
    payout_style   = serializers.ChoiceField(
                        choices=['pool', 'per_point'], default='per_point',
                    )
    per_point_mode = serializers.ChoiceField(
                        choices=['average', 'all', 'first'], default='average',
                    )
    # Subset side game: which players are IN the game (empty = all real players).
    participant_player_ids = serializers.ListField(
                        child=serializers.IntegerField(), default=list)

    def validate(self, data):
        return _validate_subset_participants(data)


class FourballSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the Fourball game for a foursome (2v2 best-ball
    match play).  The two teams are fixed at setup; both player-id lists
    must hold exactly two entries.

    handicap_mode is 'net' | 'gross' | 'strokes_off'; net_percent scales the
    handicap for 'net' and 'strokes_off' (ignored for 'gross').  bet_amount
    is the single match stake per player; omit it to inherit the round's
    bet_unit.
    """
    handicap_mode    = serializers.ChoiceField(
                          choices=['net', 'gross', 'strokes_off'], default='net')
    net_percent      = serializers.IntegerField(
                          min_value=0, max_value=200, default=100)
    bet_amount       = serializers.DecimalField(
                          max_digits=8, decimal_places=2,
                          required=False, allow_null=True, default=None,
                          min_value=0)
    team1_player_ids = serializers.ListField(
                          child=serializers.IntegerField(), min_length=2, max_length=2)
    team2_player_ids = serializers.ListField(
                          child=serializers.IntegerField(), min_length=2, max_length=2)
    # best_ball (Fourball) | scramble | alternate_shot — the two-man formats
    # score ONE ball a side as a match (see services/fourball.py).
    ball_format      = serializers.ChoiceField(
                          choices=['best_ball', 'scramble', 'alternate_shot'],
                          default='best_ball')
    # One flat allowance for every golfer in place of the pairs table.
    allowance_pct    = serializers.IntegerField(
                          min_value=1, max_value=100,
                          required=False, allow_null=True, default=None)
    # Alternate shot: who tees off the first hole played, per side.
    team1_first_tee  = serializers.IntegerField(
                          required=False, allow_null=True, default=None)
    team2_first_tee  = serializers.IntegerField(
                          required=False, allow_null=True, default=None)
    # Scramble match: a per-nine / per-eighteen quota of each golfer's drives.
    drive_rule       = serializers.ChoiceField(
                          choices=['none', 'per_nine', 'per_eighteen'],
                          default='none')
    drives_required  = serializers.IntegerField(
                          min_value=1, max_value=9, default=1)

    def validate(self, data):
        overlap = set(data['team1_player_ids']) & set(data['team2_player_ids'])
        if overlap:
            raise serializers.ValidationError(
                "A player cannot be on both Fourball teams.")
        return data


class VegasSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the Las Vegas game for a foursome (2v2). The two teams
    are fixed at setup; both player-id lists must have exactly two entries.
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='strokes_off')
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100)
    net_max_double_bogey = serializers.BooleanField(default=True)
    birdie_mode   = serializers.ChoiceField(
                        choices=['flip', 'multiplier'], default='flip')
    carryover     = serializers.BooleanField(default=False)
    loss_cap      = serializers.DecimalField(
                        max_digits=8, decimal_places=2,
                        required=False, allow_null=True, default=None,
                        min_value=0,
                        help_text="Optional per-player loss cap; null = uncapped.")
    team1_player_ids = serializers.ListField(
                        child=serializers.IntegerField(), min_length=2, max_length=2)
    team2_player_ids = serializers.ListField(
                        child=serializers.IntegerField(), min_length=2, max_length=2)

    def validate(self, data):
        overlap = set(data['team1_player_ids']) & set(data['team2_player_ids'])
        if overlap:
            raise serializers.ValidationError(
                'A player cannot be on both Vegas teams.')
        return data


class ThreePersonMatchSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the Three-Person Match for a foursome.

    handicap_mode / net_percent control the score comparison in both phases.
    entry_fee     — per-player buy-in.
    payout_config — dict mapping place ('1st', '2nd', '3rd') → dollar amount.
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    entry_fee     = serializers.DecimalField(
                        max_digits=7, decimal_places=2, default='0.00',
                    )
    payout_config = serializers.DictField(
                        child=serializers.FloatField(),
                        default=dict,
                        help_text="{'1st': 48.00, '2nd': 24.00, '3rd': 0.00}",
                    )


class TripleCupSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the One-Round Ryder Cup game for a foursome.

    team1_player_ids / team2_player_ids: 1 or 2 real player PKs each.
    Total players (across both sides) must be 2, 3, or 4 — the scorer
    auto-derives the match plan from the resulting group shape:
      4 (2v2): 1 fourball + 1 foursomes + 2 singles = 4 matches
      3 (2v1): same 4-match shape; solo carries every segment, phantom
               fills in for the fourball best-ball.
      2 (1v1): 3 singles matches (one per 6-hole segment) = 3 matches

    alt_shot_low_pct / alt_shot_high_pct: combined-team handicap formula
        for foursomes (alt-shot).  USGA default is 50/50.
    phantom_score_mode: 'net_par' (default) or 'net_bogey' — only used
        in 2v1 fourball.
    """
    team1_player_ids   = serializers.ListField(
                            child=serializers.IntegerField(),
                            min_length=1, max_length=2,
                        )
    team2_player_ids   = serializers.ListField(
                            child=serializers.IntegerField(),
                            min_length=1, max_length=2,
                        )
    handicap_mode      = serializers.ChoiceField(
                            choices=['net', 'gross', 'strokes_off'],
                            default='net',
                        )
    net_percent        = serializers.IntegerField(
                            min_value=0, max_value=200, default=100,
                        )
    # **Optional, not defaulted.** Absent means "fall back to net_percent",
    # which is what an older client sends and what a cup round passes; a
    # default here would overwrite that with 90/100 for callers that never
    # heard of segments.
    fourball_percent   = serializers.IntegerField(
                            min_value=0, max_value=200, required=False,
                            allow_null=True,
                        )
    singles_percent    = serializers.IntegerField(
                            min_value=0, max_value=200, required=False,
                            allow_null=True,
                        )
    alt_shot_low_pct   = serializers.IntegerField(
                            min_value=0, max_value=100, default=50,
                        )
    alt_shot_high_pct  = serializers.IntegerField(
                            min_value=0, max_value=100, default=50,
                        )
    foursomes_first    = serializers.BooleanField(default=False)
    foursomes_team1_first_tee = serializers.IntegerField(required=False, allow_null=True)
    foursomes_team2_first_tee = serializers.IntegerField(required=False, allow_null=True)


class SkinsSetupSerializer(serializers.Serializer):
    """
    Set up (or update) the Skins game for a foursome.

    All knobs are optional and default to the most common configuration
    so the mobile client only needs to send the fields it cares about.
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    carryover     = serializers.BooleanField(default=True)
    # Skin validation (services/skin_rules.py).  Both default OFF so a client
    # that does not send them keeps playing plain skins -- which is also what
    # the shipped app does, so no build is stranded.
    skin_minimum  = serializers.ChoiceField(
                        choices=['none', 'net_par', 'gross_par'],
                        default='none', required=False,
                    )
    birdie_steal  = serializers.BooleanField(default=False, required=False)

    allow_junk    = serializers.BooleanField(default=False)
    #: Which named junk counts — the SAME vocabulary Spots uses. Omitted
    #: means "a client that has never heard of types", which is the shipped
    #: app, and the view gives it the defaults WITHOUT birdie and eagle: see
    #: `SpotsSetupSerializer` and `api/test_spots_old_client.py` for the rule
    #: that nothing pays for a spot the client cannot show.
    junk_types    = serializers.ListField(
                        child=serializers.ChoiceField(choices=SpotType.choices),
                        required=False)
    junk_greenie_carry = serializers.BooleanField(default=True)
    #: **Junk's own**, deliberately not `handicap_mode`/`net_percent` above —
    #: those decide who wins the SKIN. Net skins with gross birdies is valid.
    junk_birdie_basis  = serializers.ChoiceField(
                        choices=['gross', 'net_so'], default='gross')
    junk_net_percent   = serializers.IntegerField(
                        min_value=50, max_value=130, default=100)
    # Payout mode (2-axis, maps to services.wager). Defaults preserve the
    # classic ante-pool behavior for clients that don't send them.
    payout_style   = serializers.ChoiceField(
                        choices=['pool', 'per_point'], default='pool')
    per_point_mode = serializers.ChoiceField(
                        choices=['average', 'all', 'first'], default='first')
    per_point_rate = serializers.DecimalField(
                        max_digits=6, decimal_places=2, default=0,
                        min_value=0)
    pool_ante      = serializers.DecimalField(
                        max_digits=8, decimal_places=2, required=False,
                        allow_null=True, min_value=0)
    loss_cap       = serializers.DecimalField(
                        max_digits=8, decimal_places=2, required=False,
                        allow_null=True, min_value=0)
    # Subset side game: which players are IN the game (empty = all real players).
    participant_player_ids = serializers.ListField(
                        child=serializers.IntegerField(), default=list)

    def validate(self, data):
        return _validate_subset_participants(data)


class MultiSkinsSetupSerializer(serializers.Serializer):
    """
    POST /api/rounds/{id}/multi-skins/setup/

    Round-level skins pool across every participating foursome.  The
    roster is explicit — only the player IDs in participant_ids buy in.
    """
    handicap_mode   = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent     = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    # Skin validation (services/skin_rules.py).  Both default OFF so a client
    # that does not send them keeps playing plain skins -- which is also what
    # the shipped app does, so no build is stranded.
    skin_minimum  = serializers.ChoiceField(
                        choices=['none', 'net_par', 'gross_par'],
                        default='none', required=False,
                    )
    birdie_steal  = serializers.BooleanField(default=False, required=False)
    bet_unit        = serializers.DecimalField(
                        max_digits=6, decimal_places=2, required=False,
                        help_text="Entry fee per player.  Defaults to "
                                  "Round.bet_unit if omitted.",
                    )
    participant_ids = serializers.ListField(
                        child=serializers.IntegerField(),
                        min_length=2,
                        help_text="Player IDs paying into the pool. Must "
                                  "be at least 2 and all must be in this "
                                  "round.",
                    )


class IrishRumbleSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/irish-rumble/setup/"""
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net',
                    )
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100,
                    )
    entry_fee     = serializers.DecimalField(
                        max_digits=8, decimal_places=2, default='0.00',
                    )
    payouts       = serializers.ListField(
                        child=serializers.DictField(),
                        default=list,
                        help_text=(
                            "[{'place': 1, 'amount': '60.00'}, "
                            "{'place': 2, 'amount': '30.00'}]"
                        ),
                    )
    variant       = serializers.ChoiceField(
                        choices=['classic', 'arizona_shuffle',
                                 'shuffle', 'custom'],
                        default='classic',
                    )
    custom_balls  = serializers.ListField(
                        child=serializers.IntegerField(min_value=1, max_value=4),
                        required=False, allow_null=True,
                        help_text=(
                            "Required when variant='custom': 18 ints "
                            "(1-4 each) giving the balls-to-count per hole."
                        ),
                    )

    def validate(self, attrs):
        if attrs.get('variant') == 'custom':
            cb = attrs.get('custom_balls') or []
            if len(cb) != 18:
                raise serializers.ValidationError({
                    'custom_balls': 'Must be 18 integers for the custom variant.',
                })
        return attrs


class SoloSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/solo/setup/

    Two fields, and that is the whole game. There is no handicap_mode: a solo
    round against par is ALWAYS net, because gross against par is stroke play
    with extra words and the allowance is what makes par a fair opponent.
    There is no entry fee or payout table either — solo games are for fun.

    `net_percent` may exceed 100, which no other game in the app allows. A
    golfer who wants par beatable gives himself more, and nobody is paying.
    """
    variant     = serializers.ChoiceField(
                      choices=['stroke', 'nassau', 'match'], default='stroke')
    net_percent = serializers.IntegerField(min_value=50, max_value=130,
                                           default=100)
    # Nassau only; the other two variants store it and ignore it. A press
    # here opens another MATCH against par, not another bet.
    auto_press  = serializers.BooleanField(default=False)


class HotSpotSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/hot-spot/setup/

    No anchor order here, deliberately: each GROUP sets its own on the first
    tee, so it is a per-foursome write (HotSpotOrderSerializer) and not an
    organiser setting.
    """
    scoring       = serializers.ChoiceField(
                        choices=['to_par', 'stableford'], default='to_par')
    # Net or gross only. Strokes off the low golfer needs ONE low golfer and
    # a field of groups does not have one — the same reason individual play
    # does not offer it. The service refuses it too, so a hand-rolled POST
    # cannot get past this.
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross'], default='net')
    net_percent   = serializers.IntegerField(
                        min_value=50, max_value=130, default=85,
                        help_text="85% by default; the setup slider is 50-130.")
    finish_rule   = serializers.ChoiceField(
                        choices=['keep_rotating', 'best_2', 'three_then_four'],
                        default='keep_rotating')
    entry_fee     = serializers.DecimalField(
                        max_digits=8, decimal_places=2, default='0.00')
    payouts       = serializers.ListField(
                        child=serializers.DictField(), default=list)


class HotSpotOrderSerializer(serializers.Serializer):
    """POST /api/foursomes/{id}/hot-spot/order/ — the group's anchor order."""
    player_ids = serializers.ListField(
                     child=serializers.IntegerField(), allow_empty=False,
                     help_text="Every REAL golfer in the group, exactly once, "
                               "in anchor order. The borrowed 4th never "
                               "anchors and is not named here.")


class BetterBallSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/better-ball/setup/

    One control — the ball count — and everything else is money or the two
    fields that follow it until the TD takes them over.
    """
    balls_to_count = serializers.IntegerField(min_value=1, max_value=4,
                                              default=2)
    # **Blank means "follow the count", and that is a value, not a missing
    # one.** `allow_blank` is what lets a TD clear a name he typed and get the
    # app's naming back; without it, a cleared field would read as "no change".
    name           = serializers.CharField(max_length=40, allow_blank=True,
                                           required=False, default='')
    handicap_mode  = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'], default='net')
    # **Null means "follow the count"** and resolves off the published table;
    # a number pins it. Distinguishable from a TD who genuinely typed a
    # figure, which an omitted-means-default field could not be.
    net_percent    = serializers.IntegerField(min_value=0, max_value=200,
                                              required=False, allow_null=True,
                                              default=None)
    entry_fee      = serializers.DecimalField(max_digits=8, decimal_places=2,
                                              default='0.00')
    payouts        = serializers.ListField(
                        child=serializers.DictField(), default=list,
                        help_text="[{'place': 1, 'amount': '70.00'}]")


def _validate_subset_participants(data):
    """Shared check for a subset side game: a non-empty participant list needs
    ≥2 players, and everyone excluded from prizes must be a participant.
    Empty participant list = all real players (backward compatible)."""
    participants = set(data.get('participant_player_ids') or [])
    if participants and len(participants) < 2:
        raise serializers.ValidationError(
            {'participant_player_ids': 'A subset game needs at least 2 players.'})
    excluded = set(data.get('excluded_player_ids') or [])
    if participants and not excluded.issubset(participants):
        raise serializers.ValidationError(
            {'excluded_player_ids': 'Excluded players must be participants.'})
    return data


class LowNetSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/low-net/setup/"""
    handicap_mode       = serializers.ChoiceField(
                              choices=['net', 'gross', 'strokes_off'],
                              default='net',
                          )
    net_percent         = serializers.IntegerField(
                              min_value=0, max_value=200, default=100,
                          )
    entry_fee           = serializers.DecimalField(
                              max_digits=8, decimal_places=2, default='0.00',
                          )
    payouts             = serializers.ListField(
                              child=serializers.DictField(),
                              default=list,
                              help_text=(
                                  "[{'place': 1, 'amount': '60.00'}, "
                                  "{'place': 2, 'amount': '30.00'}]"
                              ),
                          )
    excluded_player_ids = serializers.ListField(
                              child=serializers.IntegerField(),
                              default=list,
                              help_text=(
                                  "Player IDs ineligible for prizes "
                                  "(e.g. championship Low Net placers)."
                              ),
                          )
    # Subset side game: which players are IN the game (empty = all real players).
    participant_player_ids = serializers.ListField(
                              child=serializers.IntegerField(), default=list)

    def validate(self, data):
        return _validate_subset_participants(data)


class StablefordSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/stableford/setup/ — Net% or Gross only (no
    Strokes-Off), an editable 6-bucket points table, and Low-Net-style money."""
    handicap_mode = serializers.ChoiceField(choices=['net', 'gross'],
                                            default='net')
    net_percent   = serializers.IntegerField(min_value=0, max_value=200,
                                             default=100)
    payout_style  = serializers.ChoiceField(choices=['pool', 'per_point'],
                                            default='pool')
    per_point_rate = serializers.DecimalField(max_digits=6, decimal_places=2,
                                              default='0.00')
    per_point_mode = serializers.ChoiceField(choices=['average', 'all', 'first'],
                                             default='average')
    loss_cap      = serializers.DecimalField(max_digits=8, decimal_places=2,
                                             required=False, allow_null=True,
                                             default=None, min_value=0)
    entry_fee     = serializers.DecimalField(max_digits=8, decimal_places=2,
                                             default='0.00')
    payouts       = serializers.ListField(child=serializers.DictField(),
                                          default=list)
    excluded_player_ids = serializers.ListField(
                              child=serializers.IntegerField(), default=list)
    # Subset side game: which players are IN the game (empty = all real players).
    participant_player_ids = serializers.ListField(
                              child=serializers.IntegerField(), default=list)
    # Points table (defaults = standard Stableford; negatives allowed).
    pts_albatross = serializers.IntegerField(default=5)
    pts_eagle     = serializers.IntegerField(default=4)
    pts_birdie    = serializers.IntegerField(default=3)
    pts_par       = serializers.IntegerField(default=2)
    pts_bogey     = serializers.IntegerField(default=1)
    pts_double    = serializers.IntegerField(default=0)

    def validate(self, data):
        return _validate_subset_participants(data)


class TiltSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/tilt/setup/ — Net%, Gross or Strokes-Off-Low and
    the standard pool. The points table is fixed, so it is not a field."""
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'],
                        default='net')
    net_percent   = serializers.IntegerField(min_value=0, max_value=200,
                                             default=100)
    entry_fee     = serializers.DecimalField(max_digits=8, decimal_places=2,
                                             default='0.00')
    payouts       = serializers.ListField(child=serializers.DictField(),
                                          default=list)
    excluded_player_ids = serializers.ListField(
                              child=serializers.IntegerField(), default=list)


class ScotchSetupSerializer(serializers.Serializer):
    """POST /api/foursomes/{id}/six-point-scotch/setup/"""
    side1_ids     = serializers.ListField(child=serializers.IntegerField(),
                                          min_length=2, max_length=2)
    side2_ids     = serializers.ListField(child=serializers.IntegerField(),
                                          min_length=2, max_length=2)
    handicap_mode = serializers.ChoiceField(
        choices=['net', 'gross', 'strokes_off'], default='strokes_off')
    net_percent   = serializers.IntegerField(min_value=0, max_value=200,
                                             default=100)
    umby          = serializers.BooleanField(default=True)
    stake         = serializers.DecimalField(max_digits=8, decimal_places=2,
                                             default='0.00', min_value=0)
    press_mode    = serializers.ChoiceField(choices=['off', 'hand', 'auto'],
                                            default='off')
    auto_press_at = serializers.IntegerField(min_value=1, max_value=36,
                                             default=6)
    twist         = serializers.BooleanField(default=False)


class WolfHammerSetupSerializer(serializers.Serializer):
    """POST /api/foursomes/{id}/wolf-hammer/setup/"""
    order         = serializers.ListField(child=serializers.IntegerField(),
                                          min_length=4, max_length=4)
    dot_value     = serializers.DecimalField(max_digits=8, decimal_places=2,
                                             default='1.00', min_value=0)
    # No straight net: the Hole dot is played off the low man, or gross.
    handicap_mode = serializers.ChoiceField(choices=['strokes_off', 'gross'],
                                            default='strokes_off')
    net_percent   = serializers.IntegerField(min_value=0, max_value=200,
                                             default=100)
    junk          = serializers.ListField(child=serializers.CharField(),
                                          required=False)


class ScotchClosestSerializer(serializers.Serializer):
    """POST …/six-point-scotch/closest/ — a golfer or Nobody for a hole."""
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    player_id   = serializers.IntegerField(required=False, allow_null=True)
    nobody      = serializers.BooleanField(default=False)

    def validate(self, d):
        if not d.get('nobody') and d.get('player_id') is None:
            raise serializers.ValidationError(
                'Name a golfer, or send nobody.')
        return d


class StablefordChampionshipSetupSerializer(serializers.Serializer):
    """POST /api/tournaments/{id}/stableford/setup/ — pool-paid championship
    (cross-round points total). Net%/Gross + editable 6-bucket table."""
    handicap_mode = serializers.ChoiceField(choices=['net', 'gross'],
                                            default='net')
    net_percent   = serializers.IntegerField(min_value=0, max_value=200,
                                             default=100)
    entry_fee     = serializers.DecimalField(max_digits=8, decimal_places=2,
                                             default='0.00')
    payouts       = serializers.ListField(child=serializers.DictField(),
                                          default=list)
    excluded_player_ids = serializers.ListField(
                              child=serializers.IntegerField(), default=list)
    pts_albatross = serializers.IntegerField(default=5)
    pts_eagle     = serializers.IntegerField(default=4)
    pts_birdie    = serializers.IntegerField(default=3)
    pts_par       = serializers.IntegerField(default=2)
    pts_bogey     = serializers.IntegerField(default=1)
    pts_double    = serializers.IntegerField(default=0)


class FortyBallsSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/forty-balls/setup/

    The TD sets how a score is MEASURED and what the round is worth. He sets no
    budget and no ball plan: the budget follows the group size and the counts
    are the group's, hole by hole.
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross'], default='net')
    #: **50–130 in steps of 5**, Net only.
    #:
    #: The packet writes 50–100, but the app's shared `HandicapModeSelector` —
    #: the control Irish Rumble and nineteen other setup screens use — runs to
    #: 130, because some formats give MORE than full allowance. A narrower
    #: range here would reject what the control offers and leave a TD wondering
    #: why this one screen stops early.
    net_percent   = serializers.IntegerField(min_value=50, max_value=130,
                                             default=100)
    net_max_double_bogey = serializers.BooleanField(default=True)
    entry_fee     = serializers.DecimalField(
                        max_digits=8, decimal_places=2, default='0.00')
    payouts       = serializers.ListField(
                        child=serializers.DictField(), default=list)
    #: **Which groups are playing. Absent means leave it alone; `[]` means the
    #: whole field.**
    #:
    #: The distinction is load-bearing rather than tidy: every shipped build
    #: sends no `group_ids` at all, so absent HAS to mean "unchanged" or a TD
    #: editing the entry fee from an older phone would silently widen a
    #: four-group pool back to all fifteen and charge eleven groups that are
    #: not playing.
    group_ids     = serializers.ListField(
                        child=serializers.IntegerField(), required=False,
                        allow_null=True, default=None)

    def validate_net_percent(self, v):
        if v % 5:
            raise serializers.ValidationError(
                'The allowance moves in steps of 5.')
        return v


class FortyBallsCountSerializer(serializers.Serializer):
    """POST /api/foursomes/{id}/forty-balls/count/ — the group's pick."""
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    count       = serializers.IntegerField(min_value=0, max_value=4)


class RoadTripSetupSerializer(serializers.Serializer):
    """POST /api/tournaments/{id}/road-trip/setup/

    The trip's own settings. `total_rounds` and `rounds_to_count` are the
    TOURNAMENT's and are set with the rest of the event, so they are not here:
    n and m belong to the tournament whether or not it is a trip, and writing
    them from two places is how they come to disagree.

    **At least one title must be on** — a trip with neither is not a
    championship, and the client's last-toggle guard is a convenience rather
    than the rule.
    """
    net_on                 = serializers.BooleanField(default=True)
    gross_on               = serializers.BooleanField(default=True)
    handicap_mode          = serializers.ChoiceField(
                                 choices=['locked', 'updated'],
                                 default='updated')
    net_max_double_bogey   = serializers.BooleanField(default=True)
    gross_max_double_bogey = serializers.BooleanField(default=False)

    def validate(self, attrs):
        if not (attrs.get('net_on') or attrs.get('gross_on')):
            raise serializers.ValidationError(
                'A road trip needs at least one title — net or gross.')
        return attrs


class DreamRoundSetupSerializer(serializers.Serializer):
    """POST /api/tournaments/{id}/dream-round/setup/

    Two pools with a fee and a table each. **At least one pool must be on** —
    a Dream Round with neither is not a game, and the client's last-toggle guard
    is a convenience, not the rule.
    """
    gross_on        = serializers.BooleanField(default=True)
    net_on          = serializers.BooleanField(default=True)
    gross_entry_fee = serializers.DecimalField(
                          max_digits=8, decimal_places=2, default='0.00')
    gross_payouts   = serializers.ListField(
                          child=serializers.DictField(), default=list)
    net_entry_fee   = serializers.DecimalField(
                          max_digits=8, decimal_places=2, default='0.00')
    net_payouts     = serializers.ListField(
                          child=serializers.DictField(), default=list)
    excluded_player_ids = serializers.ListField(
                          child=serializers.IntegerField(), default=list)

    def validate(self, attrs):
        if not attrs.get('gross_on') and not attrs.get('net_on'):
            raise serializers.ValidationError(
                'Dream Round needs at least one pool — gross, net or both.')
        return attrs


class PinkBallSetupSerializer(serializers.Serializer):
    """POST /api/rounds/{id}/pink-ball/setup/"""
    # The app never asks the colour — it asks what the group CALLS the
    # game. 16 characters (the iPhone 13 mini cap), no default, and
    # required (enforced in validate below, since the legacy alias means
    # neither field can be required on its own).
    game_name  = serializers.CharField(max_length=16, allow_blank=False,
                                       trim_whitespace=True, required=False)
    # Back-compat: builds shipped before migration games/0067 post the old
    # 'ball_color' key. Without this they hit a required-field 400 and cannot
    # save a Pink Ball setup at all until their owner installs a new build.
    ball_color = serializers.CharField(max_length=16, allow_blank=False,
                                       trim_whitespace=True, required=False,
                                       write_only=True)
    entry_fee  = serializers.DecimalField(
                     max_digits=8, decimal_places=2, default='0.00',
                 )
    payouts    = serializers.ListField(
                     child=serializers.DictField(),
                     default=list,
                     help_text=(
                         "[{'place': 1, 'amount': '60.00'}, "
                         "{'place': 2, 'amount': '30.00'}]"
                     ),
                 )

    def validate(self, attrs):
        # The name is required — Save does not fire until the ball has one.
        # Neither field can carry required=True on its own, though, because
        # either one alone is a valid request: new builds send game_name, old
        # ones send ball_color. So the rule lives here, and the legacy key is
        # folded into the real one so nothing downstream knows the difference.
        legacy = attrs.pop('ball_color', None)
        name   = attrs.get('game_name') or legacy
        if not name:
            raise serializers.ValidationError(
                {'game_name': 'This field is required.'})
        attrs['game_name'] = name
        return attrs


class PinkBallOrderSerializer(serializers.Serializer):
    """POST /api/foursomes/{id}/pink-ball/order/"""
    order = serializers.ListField(
                child=serializers.IntegerField(),
                min_length=1,
                max_length=18,
                help_text='List of player PKs, one per hole (up to 18 entries).',
            )


class SkinsJunkEntrySerializer(serializers.Serializer):
    """Which junk types one golfer made on a single hole.

    **The list is the whole truth for that golfer on that hole** — what is
    absent is unticked, which makes the sheet's Done button a plain save
    rather than a diff. An empty list clears him, and clearing is the
    commonest correction there is.
    """
    player_id = serializers.IntegerField()
    types     = serializers.ListField(
                    child=serializers.ChoiceField(choices=SpotType.choices),
                    allow_empty=True)


class SkinsJunkSerializer(serializers.Serializer):
    """
    POST /api/foursomes/{id}/skins/junk/

    **The shape changed on 15 Oct 2026** — it was
    `{"player_id": N, "junk_count": N}`. Unlike Spots, junk HAD been played:
    sixteen rows in four completed rounds. Those are read and never
    rewritten (see `SkinsPlayerHoleResult.junk_count`); what changed is only
    what new entries look like.
    """
    hole_number  = serializers.IntegerField(min_value=1, max_value=18)
    junk_entries = SkinsJunkEntrySerializer(many=True, min_length=1)


class SkinsGreenieSerializer(serializers.Serializer):
    """Who took the greenie on a par 3 — `player_id: null` is **Nobody**,
    which is what rolls the carry. DELETE on the same route is undecided."""
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    player_id   = serializers.IntegerField(required=False, allow_null=True,
                                           default=None)


class SpotsSetupSerializer(serializers.Serializer):
    """Configure the Spots add-on for a foursome.

    `types` is which spots the group is playing — the agreement the feature
    exists for. OMITTED means "leave it to the defaults", which is what a
    game switched on in the picker and never configured gets; an EMPTY list is
    a different thing and the service refuses it, because a Spots game with
    nothing in play can only pay nobody.
    """
    bet_unit     = serializers.DecimalField(
                    max_digits=6, decimal_places=2, required=False, min_value=0)
    # 'pay_around' still accepted (legacy) → mapped to per_point/'all' in setup.
    payout_style   = serializers.ChoiceField(
                    choices=['pool', 'per_point', 'pay_around'],
                    default='per_point')
    per_point_mode = serializers.ChoiceField(
                    choices=['average', 'all', 'first'], default='all')
    loss_cap       = serializers.DecimalField(
                    max_digits=8, decimal_places=2, required=False,
                    allow_null=True, min_value=0)
    types          = serializers.ListField(
                    child=serializers.ChoiceField(choices=SpotType.choices),
                    required=False,
                    help_text="Which spots are in play. Omit for the defaults.")
    greenie_carry  = serializers.BooleanField(default=True)
    birdie_basis   = serializers.ChoiceField(
                    choices=['gross', 'net_so'], default='gross')
    net_percent    = serializers.IntegerField(
                    min_value=50, max_value=130, default=100,
                    help_text="Allowance the strokes-off birdie basis is "
                              "taken at. No slider shows it: 100 is the "
                              "default and Spots owns its own handicap.")


class SpotsTallyEntrySerializer(serializers.Serializer):
    """Which types one golfer ticked on a single hole.

    **The list is the whole truth for that golfer on that hole** — what is
    absent is unticked, which is what makes the sheet's Done button a plain
    save rather than a diff. An empty list clears the hole.

    `allow_empty` matters: clearing is the commonest correction there is.
    """
    player_id = serializers.IntegerField()
    types     = serializers.ListField(
                    child=serializers.ChoiceField(choices=SpotType.choices),
                    allow_empty=True)


class SpotsTallySerializer(serializers.Serializer):
    """Set the ticks for one hole. Golfers not named are left untouched."""
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    entries     = SpotsTallyEntrySerializer(many=True, min_length=1)


class PinkBallLostSerializer(serializers.Serializer):
    """Mark the ball lost on one hole, or put it back.

    `lost` is REQUIRED rather than defaulting to True, because this route is
    the only one that can clear the flag and a default would make the undo the
    easiest thing to send by accident. The score POST's own `pink_ball_lost`
    stays set-only for the opposite reason: every shipped build sends a false
    on every hole.
    """
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    lost        = serializers.BooleanField()


class SpotsGreenieSerializer(serializers.Serializer):
    """Who took the greenie on a par 3 — or that nobody did.

    `player_id: null` is **Nobody**, a real answer rather than a missing one:
    it is what rolls the carry. Clearing the hole back to undecided is the
    DELETE on the same route, and the two are different states.
    """
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    player_id   = serializers.IntegerField(required=False, allow_null=True,
                                           default=None)


class WolfSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the Wolf game for a foursome.

    handicap_mode / net_percent — score-comparison policy (same three
    choices as every other casual game).
    wolf_order — ordered list of real player ids that the Wolf rotates
    through; optional (defaults to membership order).
    The point values and the two option toggles default to the classic
    configuration so the client only sends what it wants to change.
    """
    handicap_mode        = serializers.ChoiceField(
                              choices=['net', 'gross', 'strokes_off'],
                              default='net',
                          )
    net_percent          = serializers.IntegerField(
                              min_value=0, max_value=200, default=100,
                          )
    wolf_order           = serializers.ListField(
                              child=serializers.IntegerField(),
                              required=False, default=list,
                          )
    lone_wolf_points     = serializers.IntegerField(min_value=0, max_value=50, default=3)
    blind_wolf_points    = serializers.IntegerField(min_value=0, max_value=50, default=6)
    team_win_points      = serializers.IntegerField(min_value=0, max_value=50, default=1)
    wolf_loses_ties       = serializers.BooleanField(default=False)
    non_wolf_bonus        = serializers.BooleanField(default=False)
    last_place_wolf_1718  = serializers.BooleanField(default=True)
    require_lone_or_blind = serializers.BooleanField(default=False)
    loss_cap             = serializers.DecimalField(
                              max_digits=8, decimal_places=2,
                              required=False, allow_null=True,
                              default=None, min_value=0,
                          )


class RabbitSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the Rabbit game for a foursome (3 real players).

    accumulate   — True: rabbit builds a lead (+1 win / −1 loss), lost when
                   the lead hits 0.  False: lost on the first hole beaten.
    num_segments — 1 (one 18-hole match), 2 (two 9-hole) or 3 (three 6-hole).
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'], default='net')
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100)
    accumulate    = serializers.BooleanField(default=True)
    num_segments  = serializers.ChoiceField(choices=[1, 2, 3], default=1)
    handicap_allocation = serializers.ChoiceField(
                        choices=['per_segment', 'full_round'],
                        default='full_round')
    extra_rabbits = serializers.BooleanField(default=False)
    #: A loose rabbit rolls its stake into the next. Off by default —
    #: it changes what every later rabbit is worth, so an older client
    #: that does not send it keeps playing the game it was playing.
    carry         = serializers.BooleanField(default=False)


class SequoyaThreesSetupSerializer(serializers.Serializer):
    """Set up Sequoya 3s for a foursome (4 real players).

    `side1_player_ids` is MATCH 1's pairing and the only pairing there is to
    choose — matches 2 and 3 are the other two splits and 4-6 repeat them, so
    accepting six would let them contradict each other.

    There are no format options beyond the handicap: no Classic vs High-Low, no
    handicap-allocation choice. Strokes fall by full course stroke index.
    """
    side1_player_ids = serializers.ListField(
        child=serializers.IntegerField(), min_length=2, max_length=2)
    handicap_mode    = serializers.ChoiceField(
        choices=['net', 'gross', 'strokes_off'], required=False)
    net_percent      = serializers.IntegerField(min_value=0, max_value=200,
                                                required=False)
    bet_amount       = serializers.DecimalField(max_digits=8, decimal_places=2,
                                                required=False)
    press_mode       = serializers.ChoiceField(
        choices=['none', 'auto', 'manual_auto'], required=False)


class SequoyaThreesPressSerializer(serializers.Serializer):
    """Call a press by hand. It opens on the hole AFTER the call."""
    match_index  = serializers.IntegerField(min_value=1, max_value=6)
    side         = serializers.IntegerField(min_value=1, max_value=2)
    current_hole = serializers.IntegerField(min_value=1, max_value=18)
    called_by_id = serializers.IntegerField(required=False, allow_null=True)


class BankerSetupSerializer(serializers.Serializer):
    """Set up Banker for a foursome.

    The wager BAND is the decision — a floor every opponent must have on the
    hole and a ceiling the banker cannot raise past — which is why the
    prototype draws it as one two-handle track rather than two boxes.

    Strokes-off is the DEFAULT, not a refusal: a Banker hole is three
    one-on-ones and a match is played off the difference between two
    handicaps. Net (each golfer off his own full allocation) and gross are
    offered for groups that play it those ways.

    `hole_cap_amount` is a ceiling on what one hole can cost the banker, all
    bets and multipliers included. Off unless asked for: a safety rail switched
    on by the app reads as the app setting the stakes.
    """
    first_banker_id  = serializers.IntegerField()
    min_bet          = serializers.DecimalField(max_digits=8, decimal_places=2,
                                                required=False)
    max_bet          = serializers.DecimalField(max_digits=8, decimal_places=2,
                                                required=False)
    handicap_mode    = serializers.ChoiceField(
                           choices=['strokes_off', 'net', 'gross'],
                           required=False)
    net_percent      = serializers.IntegerField(min_value=0, max_value=200,
                                                required=False)
    rotation_rule    = serializers.ChoiceField(choices=['ask', 'draw', 'keep'],
                                               required=False)
    allow_player_double = serializers.BooleanField(required=False)
    allow_counter       = serializers.BooleanField(required=False)
    par3_triples        = serializers.BooleanField(required=False)
    birdie_bonus        = serializers.BooleanField(required=False)
    # PER GOLFER — `{player_id: amount}` — because how much a man is willing
    # to lose is his own call, not a house rule. A THRESHOLD, not a ceiling:
    # reaching his own holds him to floor bets with no doubles for the rest of
    # the round and takes him out of the rotation. Nothing he already owes is
    # forgiven, so the itemised receipt stays true.
    loss_caps        = serializers.DictField(required=False)
    hole_cap_enabled = serializers.BooleanField(required=False)
    hole_cap_amount  = serializers.DecimalField(max_digits=9, decimal_places=2,
                                                required=False, allow_null=True)


class BankerHoleSerializer(serializers.Serializer):
    """One declaration on the hole in play.

    Every field is optional because the hole is declared in steps and the
    screen posts whichever step just happened: the maximum, then the three
    bets, then the lock, then whatever was shouted at a ball in the air.
    """
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    max_bet     = serializers.DecimalField(max_digits=8, decimal_places=2,
                                           required=False)
    bets        = serializers.ListField(required=False, child=serializers.DictField())
    lock        = serializers.BooleanField(required=False)
    double      = serializers.IntegerField(required=False, allow_null=True)
    undouble    = serializers.IntegerField(required=False, allow_null=True)
    counter     = serializers.BooleanField(required=False, allow_null=True)


class BankerAdvanceSerializer(serializers.Serializer):
    """Open the next hole once the bank is settled.

    `banker_id` answers the tie a phone cannot see — low score, holed out
    first — and `tie_reason` records WHY, because a role that changed hands
    unexplained means two golfers both think they are banking the 8th.
    """
    after_hole = serializers.IntegerField(min_value=1, max_value=18)
    banker_id  = serializers.IntegerField(required=False, allow_null=True)
    tie_reason = serializers.ChoiceField(
        choices=['holed_first', 'drawn', 'kept'], required=False,
        allow_blank=True)


class SurvivorSetupSerializer(serializers.Serializer):
    """
    Set up (or replace) the Survivor game for a foursome (3 real players).

    Beyond the handicap there is only the Zombie Option: the number of
    Survivors, their lengths, and their boundaries all fall out of the scores.
    Handicaps are full-round in every mode — see docs/survivor.md for why a
    per-segment allocation can't work when a leg's length isn't known until it
    ends.

    zombie_option — when on, the eliminated player keeps playing and can go
    strictly low outright on a decider to come back in, sending a decider out
    in their place.  Off by default; see
    docs/design-review/handoff-survivor-zombie/SPEC.md.
    """
    handicap_mode = serializers.ChoiceField(
                        choices=['net', 'gross', 'strokes_off'], default='net')
    net_percent   = serializers.IntegerField(
                        min_value=0, max_value=200, default=100)
    zombie_option = serializers.BooleanField(default=True)


class WolfOrderSerializer(serializers.Serializer):
    """Update just the Wolf rotation order (no wipe of decisions/results)."""
    wolf_order = serializers.ListField(
                    child=serializers.IntegerField(), min_length=1,
                )


class WolfDecisionSerializer(serializers.Serializer):
    """
    Record the Wolf's choice on a single hole.

    decision   — 'partner' | 'lone' | 'blind' | 'pending'.
    partner_id — required when decision='partner' (4-player only); the
                 chosen teammate, who must be a real player other than the
                 Wolf.  Ignored for lone/blind/pending.
    """
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    decision    = serializers.ChoiceField(
                    choices=['partner', 'lone', 'blind', 'pending'],
                )
    partner_id  = serializers.IntegerField(required=False, allow_null=True)

    def validate(self, data):
        if data['decision'] == 'partner' and not data.get('partner_id'):
            raise serializers.ValidationError(
                {'partner_id': 'A partner is required for a partner decision.'})
        return data


# ===========================================================================
# 4. Scorecard output
# ===========================================================================

class HoleScoreSerializer(serializers.ModelSerializer):
    player_id   = serializers.IntegerField(source='player.id', read_only=True)
    player_name = serializers.CharField(source='player.name', read_only=True)

    class Meta:
        model  = HoleScore
        fields = [
            'player_id', 'player_name', 'hole_number',
            'gross_score', 'handicap_strokes', 'net_score', 'stableford_points',
        ]


class ScorecardHoleSerializer(serializers.Serializer):
    """One column (hole) of the scorecard — par, SI, and one row per player."""
    hole_number    = serializers.IntegerField()
    par            = serializers.IntegerField()
    stroke_index   = serializers.IntegerField()
    yards          = serializers.IntegerField(required=False)
    scores         = HoleScoreSerializer(many=True)


class ScorecardSerializer(serializers.Serializer):
    """
    Full 18-hole scorecard for a foursome.
    holes: list of ScorecardHole (one per hole, in order)
    totals: per-player summary {player_id, name, front_gross, back_gross,
            total_gross, front_net, back_net, total_net, total_stableford}
    """
    foursome_id  = serializers.IntegerField()
    group_number = serializers.IntegerField()
    holes        = ScorecardHoleSerializer(many=True)
    totals       = serializers.ListField(child=serializers.DictField())


# ===========================================================================
# 5. Per-game result shapes
# ===========================================================================

class SkinsHoleSerializer(serializers.Serializer):
    hole_number  = serializers.IntegerField()
    winner       = serializers.CharField(allow_null=True)
    skins_value  = serializers.IntegerField()
    is_carryover = serializers.BooleanField()


class SkinsSummarySerializer(serializers.Serializer):
    foursome_id  = serializers.IntegerField()
    group_number = serializers.IntegerField()
    holes        = SkinsHoleSerializer(many=True)
    totals       = serializers.ListField(child=serializers.DictField())
    # totals items: {player_id, name, skins_won, dollar_value}


class StablefordEntrySerializer(serializers.Serializer):
    player_id    = serializers.IntegerField()
    player_name  = serializers.CharField()
    total_points = serializers.IntegerField()
    rank         = serializers.IntegerField(allow_null=True)


class RedBallEntrySerializer(serializers.Serializer):
    rank              = serializers.IntegerField(allow_null=True)
    foursome_id       = serializers.IntegerField()
    group_number      = serializers.IntegerField()
    status            = serializers.CharField()   # "Survived 🏆" or "Lost on hole N"
    eliminated_on_hole = serializers.IntegerField(allow_null=True)
    total_net_score   = serializers.IntegerField(allow_null=True)


# ===========================================================================
# 6. Leaderboard — aggregated view for a round
# ===========================================================================

class LeaderboardSerializer(serializers.Serializer):
    """
    Top-level response for GET /api/rounds/{id}/leaderboard/
    Contains one entry per active game type.
    """
    round_id     = serializers.IntegerField()
    round_date   = serializers.DateField()
    course       = serializers.CharField()
    status       = serializers.CharField()
    active_games = serializers.ListField(child=serializers.CharField())
    games        = serializers.DictField()
    # games keyed by game_type value, each value is the summary dict
    # from the corresponding service's *_summary() function.


# ===========================================================================
# 7. Team Tournament (Ryder Cup style)
# ===========================================================================

# ── 7a. Setup inputs ─────────────────────────────────────────────────────────

class TeamSetupSerializer(serializers.Serializer):
    """
    One team definition inside TeamTournamentSetupSerializer.
    team_number is 1-based and must be unique within the tournament.
    """
    team_number = serializers.IntegerField(min_value=1)
    name        = serializers.CharField(max_length=100)
    colour      = serializers.CharField(max_length=50,  required=False, allow_blank=True, default='')
    short_code  = serializers.CharField(max_length=5,   required=False, allow_blank=True, default='')


class TeamTournamentSetupSerializer(serializers.Serializer):
    """
    POST /api/tournaments/<pk>/team-tournament/setup/

    Creates the TeamTournament and its initial empty team rosters.
    Players are added separately via the /teams/<team_pk>/players/ endpoint.

    Body:
        {
          "cup_name"       : "Bandon Cup 2026",  // editable display name
          "players_per_team": 6,
          "teams": [
            {"team_number": 1, "name": "Team USA",    "colour": "Blue", "short_code": "USA"},
            {"team_number": 2, "name": "Team Europe",  "colour": "Red",  "short_code": "EUR"}
          ]
        }
    """
    cup_name         = serializers.CharField(max_length=100, required=False, default='Ryder Cup')
    # Triple Cup allowances — one answer for the whole cup, which is why they
    # are here and not on the round. Nullable: absent means "as before".
    tc_fourball_percent  = serializers.IntegerField(
                               min_value=0, max_value=200,
                               required=False, allow_null=True)
    tc_singles_percent   = serializers.IntegerField(
                               min_value=0, max_value=200,
                               required=False, allow_null=True)
    tc_alt_shot_low_pct  = serializers.IntegerField(
                               min_value=0, max_value=100,
                               required=False, allow_null=True)
    tc_alt_shot_high_pct = serializers.IntegerField(
                               min_value=0, max_value=100,
                               required=False, allow_null=True)
    players_per_team = serializers.IntegerField(min_value=1, default=6)
    teams            = TeamSetupSerializer(many=True)

    def validate_teams(self, value):
        numbers = [t['team_number'] for t in value]
        if len(numbers) != len(set(numbers)):
            raise serializers.ValidationError('team_number values must be unique.')
        if len(value) < 2:
            raise serializers.ValidationError('At least 2 teams are required.')
        return value


class TeamPlayerSerializer(serializers.Serializer):
    """
    POST /api/tournaments/<pk>/team-tournament/teams/<team_pk>/players/
    Body: {"player_id": 5}
    """
    player_id = serializers.IntegerField()


class FoursomeRyderConfigSerializer(serializers.Serializer):
    """
    One foursome's Ryder Cup game config inside RyderCupRoundSetupSerializer.

    game_type is optional when the round's `round_format` preset
    (e.g. 'triple_cup') already determines the game — the wizard
    auto-fills it before persisting.
    """
    foursome_id      = serializers.IntegerField()
    game_type        = serializers.CharField(max_length=30,
                                              required=False, allow_blank=True)
    team1_id         = serializers.IntegerField(required=False, allow_null=True)
    team2_id         = serializers.IntegerField(required=False, allow_null=True)
    point_value      = serializers.DecimalField(
                           max_digits=5, decimal_places=2,
                           required=False, default='1.00'
                       )
    singles_matchups = serializers.ListField(
                           child=serializers.DictField(),
                           required=False, default=list
                       )


class IrishRumblePairingSerializer(serializers.Serializer):
    """
    Cross-foursome head-to-head Irish Rumble pairing.
    Each foursome is a homogeneous team (all players on the same Ryder Cup team).
    """
    foursome_a_id = serializers.IntegerField()
    foursome_b_id = serializers.IntegerField()
    team_a_id     = serializers.IntegerField()
    team_b_id     = serializers.IntegerField()


class RyderCupRoundSetupSerializer(serializers.Serializer):
    """
    POST /api/rounds/<pk>/ryder-cup/setup/

    Configures Ryder Cup scoring for a round.  Creates:
      - RyderCupRoundConfig (point values + multiplier)
      - RyderCupFoursomeConfig per foursome listed in `foursomes`
      - RyderCupIrishRumblePairing per entry in `irish_rumble_pairings`

    Body:
        {
          "nassau_point_value"  : 1.0,
          "point_multiplier"    : 1.0,
          "notes"               : "Four-ball Nassau — Round 1",
          "foursomes": [
            {"foursome_id": 1, "game_type": "nassau",  "team1_id": 1, "team2_id": 2},
            {"foursome_id": 2, "game_type": "nassau",  "team1_id": 1, "team2_id": 2},
            {"foursome_id": 3, "game_type": "nassau",  "team1_id": 1, "team2_id": 2}
          ],
          "irish_rumble_pairings": []
        }

    For an Irish Rumble round, leave `foursomes` empty (or populate with the
    singles group only) and fill `irish_rumble_pairings`:
        {
          "foursomes": [
            {"foursome_id": 3, "game_type": "nassau", "team1_id": 1, "team2_id": 2}
          ],
          "irish_rumble_pairings": [
            {"foursome_a_id": 1, "foursome_b_id": 2, "team_a_id": 1, "team_b_id": 2}
          ]
        }
    """
    nassau_point_value   = serializers.DecimalField(
                               max_digits=5, decimal_places=2,
                               required=False, default='1.00'
                           )
    point_multiplier     = serializers.DecimalField(
                               max_digits=5, decimal_places=2,
                               required=False, default='1.00'
                           )
    notes                = serializers.CharField(required=False, allow_blank=True, default='')
    # 'custom' (historic — per-foursome game_type) or 'triple_cup'
    # ("One Day Ryder Cup" preset; backend auto-fills every foursome
    # to game_type='triple_cup' so the wizard payload can omit it).
    round_format         = serializers.ChoiceField(
                               choices=['custom', 'triple_cup'],
                               required=False, default='custom',
                           )

    foursomes            = FoursomeRyderConfigSerializer(many=True, required=False, default=list)
    irish_rumble_pairings = IrishRumblePairingSerializer(many=True, required=False, default=list)


class QuotaPairingSerializer(serializers.Serializer):
    """
    One 1v1 pairing inside QuotaNassauSetupSerializer.
    player1_quota / player2_quota = 36 − course_handicap_index.
    If omitted, the setup view calculates them from the stored FoursomeMembership.
    """
    player1_id    = serializers.IntegerField()
    player2_id    = serializers.IntegerField()
    player1_quota = serializers.IntegerField(required=False, allow_null=True)
    player2_quota = serializers.IntegerField(required=False, allow_null=True)


class QuotaNassauSetupSerializer(serializers.Serializer):
    """
    POST /api/foursomes/<pk>/quota-nassau/setup/

    Creates the QuotaNassauGame and its 1v1 QuotaNassauMatch rows.
    If player_quota values are omitted the view auto-calculates them
    from the stored course_handicap_index on FoursomeMembership.

    Body (explicit quotas):
        {
          "pairings": [
            {"player1_id": 1, "player2_id": 4, "player1_quota": 18, "player2_quota": 22},
            {"player1_id": 2, "player2_id": 5, "player1_quota": 24, "player2_quota": 16}
          ]
        }

    Body (auto-calculate quotas from handicaps):
        {
          "pairings": [
            {"player1_id": 1, "player2_id": 4},
            {"player1_id": 2, "player2_id": 5}
          ]
        }
    """
    pairings = QuotaPairingSerializer(many=True)

    def validate_pairings(self, value):
        if not value:
            raise serializers.ValidationError('At least one pairing is required.')
        for p in value:
            if p['player1_id'] == p['player2_id']:
                raise serializers.ValidationError('player1 and player2 must be different players.')
        return value


# ---------------------------------------------------------------------------
# Tee-time bulk update
# ---------------------------------------------------------------------------

class TeeTimeEntrySerializer(serializers.Serializer):
    """One entry in a bulk tee-time update: {group_number, tee_time}."""
    group_number = serializers.IntegerField(min_value=1)
    tee_time     = serializers.TimeField(
        allow_null=True,
        help_text='HH:MM or HH:MM:SS.  Null clears the tee time.',
    )


class TeeTimeBulkSerializer(serializers.Serializer):
    """
    Body for PATCH /api/rounds/<id>/tee-times/

    [{"group_number": 1, "tee_time": "08:00"},
     {"group_number": 2, "tee_time": "08:10"}, ...]
    """
    tee_times = TeeTimeEntrySerializer(many=True)


class MessageSerializer(serializers.ModelSerializer):
    """A round-thread message — human chat or a server event card."""
    author_id    = serializers.IntegerField(read_only=True, allow_null=True)
    author_name  = serializers.SerializerMethodField()
    author_short = serializers.SerializerMethodField()

    class Meta:
        model  = Message
        fields = ('id', 'kind', 'author_id', 'author_name', 'author_short',
                  'body', 'data', 'created_at')

    def get_author_name(self, obj):
        return obj.author.name if obj.author_id else None

    def get_author_short(self, obj):
        return obj.author.short_name if obj.author_id else None


class PokerGolfSetupSerializer(serializers.Serializer):
    ante         = serializers.DecimalField(
                    max_digits=6, decimal_places=2, default=10, min_value=0)
    penalty      = serializers.DecimalField(
                    max_digits=6, decimal_places=2, default=2, min_value=0)
    types        = serializers.ListField(
                    child=serializers.CharField(), required=False)
    birdie_basis = serializers.ChoiceField(
                    choices=['gross', 'net_so'], default='gross')
    net_percent  = serializers.IntegerField(
                    min_value=50, max_value=130, default=100)


class PokerGolfTickSerializer(serializers.Serializer):
    """`{hole_number, entries: [{player_id, kinds: [...]}]}`."""
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    entries     = serializers.ListField(child=serializers.DictField())


class PokerGolfGreenieSerializer(serializers.Serializer):
    hole_number = serializers.IntegerField(min_value=1, max_value=18)
    player_id   = serializers.IntegerField(required=False, allow_null=True)
