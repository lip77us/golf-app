"""Turn successful API calls into funnel events.

Most steps of the new-golfer funnel are a single endpoint, so they are read
here from the URL name rather than threaded through a fifteen-thousand-line
views module.  The few that need to know what CHANGED (a handicap, a name, a
new account) are recorded in their views instead -- see ``funnel.events``.

Runs after the view: DRF has authenticated the token by then and copied the
user onto the Django request.  Only 2xx responses count.
"""
from django.core.cache import cache

from funnel.events import pacific_day, track


def _pk(request):
    m = getattr(request, 'resolver_match', None)
    return (m.kwargs or {}).get('pk') if m else None


def _data(response):
    data = getattr(response, 'data', None)
    return data if isinstance(data, dict) else {}


def _searched(request, response):
    q = (request.GET.get('q') or '').strip()
    near = request.GET.get('near')
    if not q and not near:
        return None  # an empty-box listing is not a search
    return {'near': near} if near else {'q_len': len(q)}


def _round_created(request, response):
    d = _data(response)
    return {'round_id': d.get('id'), 'game': d.get('primary_game')}


# (method, url name) -> (event, once, props(request, response) or None)
# ``once``: None, 'day', or 'pk' (once per URL object, e.g. per foursome).
ROUTES = {
    ('GET',  'api-course-find'):         ('course_searched', 'day', _searched),
    ('GET',  'api-catalog-courses'):     ('course_searched', 'day', _searched),
    ('POST', 'api-catalog-course-add'):  ('course_added', None, None),
    ('POST', 'api-course-import'):       ('course_added', None, None),
    ('POST', 'api-course-paste'):        ('course_added', None, None),
    ('POST', 'api-players'):             ('golfer_added', None, None),
    ('GET',  'api-invite'):              ('invite_link_opened', 'day', None),
    ('POST', 'api-following-request'):   ('follow_requested', None, None),
    ('POST', 'api-game-suggestions'):    ('game_suggested', None, None),
    ('POST', 'api-round-create'):        ('round_created', None, _round_created),
    ('POST', 'api-round-join'):          ('round_joined', 'pk', None),
    ('POST', 'api-score-submit'):        ('score_entered', 'pk', None),
    ('POST', 'api-team-play-score'):     ('score_entered', 'pk', None),
}


class FunnelMiddleware:
    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        try:
            self._record(request, response)
        except Exception:  # noqa: BLE001 -- never let analytics fail a request
            pass
        return response

    def _record(self, request, response):
        if not (200 <= response.status_code < 300):
            return
        if not request.path.startswith('/api/'):
            return
        user = getattr(request, 'user', None)
        if user is None or not user.is_authenticated:
            return
        match = getattr(request, 'resolver_match', None)
        if match and match.url_name in ('api-delete-account', 'api-logout'):
            return  # the user (or their session) is gone

        # Once a day per golfer.  The cache check spares Postgres an INSERT on
        # every call; the unique constraint is what actually guarantees once.
        day = pacific_day()
        seen = f'funnel:open:{user.pk}:{day}'
        if not cache.get(seen):
            track(user, 'app_opened', once='day')
            cache.set(seen, 1, 60 * 60 * 26)

        route = ROUTES.get((request.method, match.url_name if match else None))
        if not route:
            return
        name, once, props_fn = route
        props = props_fn(request, response) if props_fn else {}
        if props is None:
            return
        pk = _pk(request)
        if pk is not None:
            props.setdefault('id', pk)
        if once == 'pk':
            once = f'{match.url_name}:{pk}'
        track(user, name, props=props, once=once)
