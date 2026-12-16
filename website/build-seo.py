#!/usr/bin/env python3
"""SEO build step and audit for halved.golf.

Run it after build-guides.py (or after hand-editing any page) and before
build-zip.sh — build-zip.sh now runs it for you and refuses to zip on errors.

    ./build-seo.py            # update pages + sitemap, then audit
    ./build-seo.py --check    # write nothing; fail if anything is stale or wrong (CI)

What it does, per page:

  * Adds a generated block to <head>, between the `seo:begin` / `seo:end`
    comments. Everything in it is derived from the page itself, so the block is
    rebuilt from scratch on every run and hand-edits inside it are overwritten.
    The page's own tags always win: the block only fills in what the page
    doesn't already declare (canonical, description, Open Graph, Twitter), plus:
      - the iOS Smart App Banner (`apple-itunes-app`)
      - JSON-LD: Organization + WebSite + MobileApplication on the homepage,
        CollectionPage + ItemList on /games/, Article + BreadcrumbList on every
        guide. FAQPage schema stays with build-guides.py, which owns it.
  * Regenerates sitemap.xml from the pages on disk. A page's <lastmod> moves
    only when its content changes (tracked by hash in seo-manifest.json), so
    re-running this script — or regenerating the SEO block — never makes every
    page look freshly edited.

Then it audits the finished site and exits non-zero on errors: missing or
duplicate titles, missing descriptions, canonicals that don't match the URL the
page is served at, anything other than one <h1>, images without alt, invalid
JSON-LD, and internal links that 404. Warnings cover things that work but cost
something: long titles, links that take a redirect, pages nothing links to.

URLs follow how Cloudflare Pages serves the zip: `games/nassau/index.html` is
`/games/nassau/`, and `privacy.html` is `/privacy` (Pages 308s the .html form).

Standard library only, like build-guides.py.
"""
import datetime
import hashlib
import html
import json
import os
import re
import subprocess
import sys
from html.parser import HTMLParser
from urllib.parse import urljoin, urlsplit

ROOT = os.path.dirname(os.path.abspath(__file__))

# --- Site facts -------------------------------------------------------------
SITE = 'https://halved.golf'
BRAND = 'Halved'
APP_NAME = 'Halved Golf'            # the App Store listing name
APP_STORE_ID = '6768284628'
APP_STORE_URL = 'https://apps.apple.com/app/id' + APP_STORE_ID
# Live on Google Play 1 Dec 2026: adds Android to the app schema and the Play
# listing to the Organization's sameAs.
PLAY_PACKAGE = 'golf.halved.app'
PLAY_URL = 'https://play.google.com/store/apps/details?id=' + (PLAY_PACKAGE or '')
# Where a download button sends somebody: one page that forwards to whichever
# store their phone belongs to.  An env var (APP_DOWNLOAD_URL) and a printed
# link cannot branch on the device; this can.
GET_URL = SITE + '/get/'
CONTACT_EMAIL = 'info@halved.golf'
OG_IMAGE = SITE + '/og.png'
OG_IMAGE_ALT = 'Halved — every game on your round, scored live and settled to the dollar.'

# Descriptions for pages that don't carry their own. A page's own
# <meta name="description"> always wins over these.
DESCRIPTIONS = {
    'support.html': 'Get help with Halved, the golf scoring app for your group: '
                    'how to reach us, delete your account, and answers to common questions.',
    'privacy.html': 'What information the Halved golf scoring app collects, how it is used, '
                    'and the choices you have — including deleting your account.',
    'delete-account.html': 'How to delete your Halved account and personal data, '
                           'in the app or by email, with or without the app installed.',
    'sms-consent.html': 'How Halved users consent to SMS: one text type only, a one-time '
                        'sign-in passcode. No marketing messages, ever.',
}

# Pages to keep out of search and out of the sitemap, by file path.
#
# **Empty, and the one entry it held is worth recording.** Annandale Friday's
# guide lived at `preview/annandale-friday/index.html` while the game was not
# in the app yet — out of search, out of the sitemap, linked from nowhere, and
# sent to one golfer as a link. It shipped in 2.13.0, so on 3 Nov 2026 it moved
# to `/games/annandale-friday/` and came out of here.
#
# The rule that governed WHERE it sat still holds for the next unlisted guide:
# it has to live under `/preview/` rather than `/games/`, because anything
# under `/games/` is a 'guide' and gets fed into the hub's CollectionPage
# ItemList — which this set does NOT gate. Listing a `/games/` page here would
# keep it out of search while still advertising it from the hub's structured
# data, which is the opposite of unlisted.
NOINDEX: set = {'get/index.html'}

# **Search-tool ownership codes**, emitted on the homepage only (every service
# checks the homepage). Paste the `content` value each tool gives you — the
# code, not the whole <meta> tag. Empty = nothing emitted.
#
# These are only needed for the META-TAG method. Google Search Console is
# better verified as a *Domain* property through a DNS TXT record in Cloudflare
# (covers every subdomain, survives any site rebuild), and Ahrefs Webmaster
# Tools and Bing can both import a verified Search Console property — in which
# case all three stay empty. Keep a code here for as long as the property is
# verified by it: removing the tag un-verifies the site.
#
# The codes are not secrets; they appear in the page source by design.
SITE_VERIFICATION = {
    'google-site-verification': '',   # Google Search Console (URL-prefix property)
    'ahrefs-site-verification': '',   # Ahrefs Webmaster Tools
    'msvalidate.01': '',              # Bing Webmaster Tools
}

# **Search-facing copy the SEO step owns**, for pages whose own tags fail the
# audit. The guides are regenerated from Claude Design's files by
# build-guides.py, so a title fixed in a generated page is undone by the next
# rebuild; fixed here it survives. Each value REPLACES the page's own tag (the
# old one is removed and the new one lives in the generated block).
#
# Titles ≤ 60 characters with the suffix, descriptions 120–160: Google trims
# past that, mid-phrase. og:title / og:description are left alone unless listed
# — social cards have more room, and they are Design's voice.
#
# When Design adopts these in its own files, delete the entry — the page's own
# tags then carry the same copy, and this table stays a list of open gaps.
OVERRIDES = {
    'index.html': {
        'description': "Halved is the scorecard for your group's golf games. Track Nassau, "
                       "Skins, presses and whole tournaments, with handicaps applied "
                       "automatically.",
    },
    'games/index.html': {
        'description': 'How to play the games your group bets on: Nassau, Skins, Wolf, '
                       'Banker, Las Vegas, Survivor and more. Full rules and the money '
                       'worked out.',
    },
    'games/40-balls/index.html': {
        'title': '40 Balls Golf Game: Rules and How to Play | Halved',
        'description': '40 Balls is a foursome team game: after each hole the group picks '
                       'which net scores count, and over the round it must count exactly 40.',
    },
    'games/banker/index.html': {
        'title': 'Banker Golf Game Rules: Doubles and the Counter | Halved',
        'description': 'Banker is a golf game where one golfer plays the whole group, one '
                       'bet at a time. Setting the bet, doubles, the counter and par 3 triples.',
    },
    'games/find-a-game/index.html': {
        # The page's own title runs to 72 characters and its description to 170,
        # both past what Google shows. Same promise, shorter.
        'title': 'Find Your Golf Game: Which Game Should Your Group Play? | Halved',
        'description': 'Answer a few questions about your group: how many are playing, your '
                       'handicaps and how far apart they are. Get the golf game that fits.',
    },
    'games/dream-round/index.html': {
        # Shorter than the page's own pair, which is what this override is for:
        # the design title runs to 80 characters and trips the length warning.
        # "also known as an eclectic" stays in the page body, where the search
        # term still does its work.
        'title': 'Dream Round Golf Game Rules: Best Score Per Hole | Halved',
        'description': 'Dream Round keeps your best score on each hole across every round '
                       'of an event, and the lowest eighteen wins. Full rules, gross and net.',
    },
    'games/honors/index.html': {
        'description': 'Honors is a group game with one token: low score on a hole takes '
                       'the honor, and you score a point for every hole you hold it.',
    },
    'games/irish-rumble/index.html': {
        'title': 'Irish Rumble Golf Game: Rules and Variants | Halved',
        'description': 'Irish Rumble is a tournament team game: each foursome counts its '
                       'best net scores, and the number that counts climbs through the round.',
    },
    'games/las-vegas/index.html': {
        'title': 'Las Vegas Golf Game Rules: The Flip and Scoring | Halved',
        'description': "Las Vegas is a 2v2 golf game: each team's scores form a two-digit "
                       'number and the low number wins the difference. Rules and the flip.',
    },
    'games/mini-singles-bracket/index.html': {
        'title': 'Mini Singles Bracket: Match Play Side Game | Halved',
        'description': 'A two-day match play side game: each group plays a four-man '
                       'knockout on day 1, and the group winners play for the title on day 2.',
    },
    'games/nassau/index.html': {
        # **The override IS the source for this page.** Design delivers
        # finished HTML built from the published page, so its <title> and
        # description sit INSIDE the seo:begin/seo:end block, which this
        # script regenerates from scratch — the page's own <head> carries
        # neither. Deleting this entry therefore does not hand the copy back
        # to the page, it leaves the page with no copy at all, and the audit
        # fails with "no <title>". Tried on 9 Oct 2026; that is how we know.
        #
        # Shortened by Design in that delivery, from 61 characters to 52:
        # the old one measured exactly 600px, which is Google's desktop cut
        # with no margin.
        'title': 'Nassau Golf Bet Rules: How to Play, Presses | Halved',
        'description': 'A Nassau is three bets in one round: front nine, back '
                       'nine and all eighteen. Full rules, when a press fires, '
                       'and the money worked out.',
    },
    'games/pink-ball/index.html': {
        'title': 'Pink Ball Golf Game Rules: One Ball Per Group | Halved',
        'description': 'Pink Ball is a tournament side game: one ball per group, played by '
                       'each golfer in turn. The last group still holding it wins.',
    },
    'games/points-5-3-1/index.html': {
        'title': 'Points 5-3-1 Golf Game: Rules for Threesomes | Halved',
        'description': 'Points 5-3-1 is a three-player golf game: 5 points for low score on '
                       'a hole, 3 for second, 1 for third. Full rules and how ties split.',
    },
    'games/rabbit/index.html': {
        'title': 'Rabbit Golf Game Rules: Catching the Rabbit | Halved',
        'description': 'Rabbit is a three-golfer chase: win a hole outright to catch the '
                       'rabbit, and hold it to the end of the match to win the pot.',
    },
    'games/road-trip/index.html': {
        # Design's pair is the longest in the set: an 80-character title and a
        # 219-character description.  "Across a Golf Trip" goes because "Road
        # Trip" and "Golf Tournament" already carry the query; the trip itself
        # is the first thing the description says.
        'title': 'Road Trip Golf Tournament Rules: Best Rounds Count | Halved',
        'description': 'Road Trip is a championship for a golf trip: several rounds on '
                       'different courses, and your best rounds to par count. Net and '
                       'gross titles, ties and eligibility.',
    },
    'games/sequoya-threes/index.html': {
        'title': 'Sequoya 3s Golf Game: Rules, Presses, Scoring | Halved',
        'description': 'Sequoya 3s splits a foursome into six three-hole 2v2 matches, '
                       'rotating partners every third hole. Full rules, presses and money.',
    },
    'games/skins/index.html': {
        'title': 'Skins Golf Game Rules: How to Play, Carryovers | Halved',
        'description': 'Skins makes every hole its own bet: low score wins the skin, and a '
                       'tie carries it to the next hole. Full rules and carryovers worked out.',
    },
    'games/spots/index.html': {
        'title': 'Spots Golf Game Rules: Greenies, Sandies, Barkies | Halved',
        'description': 'Spots is a side bet on whatever your group agrees to count: '
                       'greenies, sandies, barkies. Tick them on the hole and settle up at the end.',
    },
    'games/survivor/index.html': {
        'title': 'Survivor Golf Game Rules: Elimination, Zombies | Halved',
        'description': 'Survivor is a three-player golf game: the worst score on each hole '
                       'is knocked out and the last two play for the pot. The Zombie rule too.',
    },
    # "Ryder Cup" is a PGA mark the app scrubbed from every user-visible string.
    'games/triple-cup/index.html': {
        'title': 'Triple Cup Golf Format: Fourball, Foursomes, Singles | Halved',
        'description': 'The Triple Cup is a one-round team match for four golfers: six holes '
                       'each of fourball, foursomes and singles, four points at stake.',
        'og:title': 'Triple Cup: How to Play a One-Round Team Match',
    },
    'games/triple-nassau/index.html': {
        'title': 'Triple Nassau Golf Rules: A Nassau for Three | Halved',
        'description': 'Triple Nassau is three one-on-one Nassaus in a threesome: front, '
                       'back and overall in every match. Full rules, strokes and presses.',
    },
    'games/wolf/index.html': {
        'title': 'Wolf Golf Game Rules: How to Play, Lone Wolf | Halved',
        'description': 'Wolf is a four-player golf game where a different golfer picks a '
                       'partner off the tee each hole, or goes Lone Wolf for triple.',
    },
}

# Files that are not pages on the site.
SKIP_DIRS = {'.git', 'node_modules'}

MANIFEST = os.path.join(ROOT, 'seo-manifest.json')
SITEMAP = os.path.join(ROOT, 'sitemap.xml')
REDIRECTS = os.path.join(ROOT, '_redirects')
BEGIN_REDIRECTS = '# redirects:begin — generated by build-seo.py'
END_REDIRECTS   = '# redirects:end'

BEGIN = '<!-- seo:begin — generated by build-seo.py; edit the script, not this block -->'
END = '<!-- seo:end -->'
BLOCK_RE = re.compile(r'\n?<!-- seo:begin.*?<!-- seo:end -->', re.S)

TITLE_WARN = 65      # Google trims around 600px, roughly 60–65 characters
DESC_MIN, DESC_MAX = 50, 165

ORG_ID = SITE + '/#organization'
WEBSITE_ID = SITE + '/#website'
APP_ID = SITE + '/#app'


# --- Reading pages ----------------------------------------------------------

class PageParser(HTMLParser):
    """Collects the handful of things SEO cares about from one page."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.title = None
        self.meta = {}           # name/property -> [content, ...]
        self.links = {}          # rel -> [href, ...]
        self.h1 = []
        self.imgs = []           # (src, has_alt)
        self.hrefs = []
        self.ld = []             # raw JSON-LD strings
        self.noindex = False
        self._in_title = False
        self._title_buf = []
        self._h1_depth = 0
        self._h1_buf = []
        self._ld_buf = None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == 'title':
            self._in_title = True
        elif tag == 'meta':
            key = a.get('name') or a.get('property')
            if key:
                self.meta.setdefault(key.lower(), []).append(a.get('content') or '')
                if key.lower() == 'robots' and 'noindex' in (a.get('content') or '').lower():
                    self.noindex = True
        elif tag == 'link':
            for rel in (a.get('rel') or '').lower().split():
                self.links.setdefault(rel, []).append(a.get('href') or '')
        elif tag == 'h1':
            self._h1_depth += 1
            self._h1_buf = []
        elif tag == 'img':
            self.imgs.append((a.get('src') or '', 'alt' in a))
        elif tag == 'a' and a.get('href') is not None:
            self.hrefs.append(a['href'])
        elif tag == 'script' and (a.get('type') or '').lower() == 'application/ld+json':
            self._ld_buf = []

    def handle_endtag(self, tag):
        if tag == 'title' and self._in_title:
            self._in_title = False
            self.title = ''.join(self._title_buf).strip()
        elif tag == 'h1' and self._h1_depth:
            self._h1_depth -= 1
            self.h1.append(re.sub(r'\s+', ' ', ''.join(self._h1_buf)).strip())
        elif tag == 'script' and self._ld_buf is not None:
            self.ld.append(''.join(self._ld_buf))
            self._ld_buf = None

    def handle_data(self, data):
        if self._in_title:
            self._title_buf.append(data)
        if self._h1_depth:
            self._h1_buf.append(data)
        if self._ld_buf is not None:
            self._ld_buf.append(data)

    def first(self, key):
        v = self.meta.get(key)
        return v[0] if v else None


def parse(text):
    p = PageParser()
    p.feed(text)
    p.close()
    return p


def find_pages():
    """Every .html file under the site root, as paths relative to it."""
    out = []
    for d, dirs, files in os.walk(ROOT):
        dirs[:] = sorted(x for x in dirs if x not in SKIP_DIRS)
        for f in sorted(files):
            if f.endswith('.html'):
                out.append(os.path.relpath(os.path.join(d, f), ROOT).replace(os.sep, '/'))
    return out


def url_path(rel):
    """How Cloudflare Pages serves a file: index.html -> its folder with a
    trailing slash, anything else .html -> the extensionless path."""
    if rel == 'index.html':
        return '/'
    if rel.endswith('/index.html'):
        return '/' + rel[:-len('index.html')]
    return '/' + rel[:-len('.html')]


def kind_of(path):
    if path == '/':
        return 'home'
    if path == '/games/':
        return 'hub'
    if path.startswith('/games/'):
        return 'guide'
    return 'page'


def strip_block(text):
    return BLOCK_RE.sub('', text)


_META_KEYS = {'description': 'name', 'og:title': 'property', 'og:description': 'property'}


def apply_overrides(rel, text):
    """Take out the page's own tags for every field OVERRIDES owns; the
    replacements are written into the generated block by build_block. Returns
    (text, the fields removed that the page actually had)."""
    fields = OVERRIDES.get(rel, {})
    for key in fields:
        if key == 'title':
            text = re.sub(r'<title>.*?</title>\n?', '', text, count=1, flags=re.S)
        elif key in _META_KEYS:
            text = re.sub(r'<meta\s+%s="%s"\s+content="[^"]*"\s*/?>\n?'
                          % (_META_KEYS[key], re.escape(key)), '', text, count=1)
        else:
            raise KeyError('OVERRIDES[%r] has unknown field %r' % (rel, key))
    return text


def rewrite_links(rel, text, files):
    """Point internal links at the URL Cloudflare actually serves, so a click
    doesn't take a redirect: `privacy.html` → `/privacy`, `/games/wolf` →
    `/games/wolf/`. Anchors and query strings are kept."""
    path = url_path(rel)

    def fix(m):
        href = m.group(2)
        status, _, target = resolve(path, href, files)
        if status != 'redirect' or not target:
            return m.group(0)
        tail = re.search(r'[?#].*$', href)
        return '%s"%s%s"' % (m.group(1), url_path(target), tail.group(0) if tail else '')
    return re.sub(r'(<a\b[^>]*?\bhref=)"([^"]*)"', fix, text)


def prepare(rel, original, files):
    """The page as this script publishes it, minus the generated block. Dates
    are hashed from THIS, not from the file on disk, so a guide rebuild that
    restores Design's original title doesn't count as a content change."""
    return rewrite_links(rel, apply_overrides(rel, strip_block(original)), files)


def game_name(h1, path):
    """'How to play a Nassau' -> 'Nassau'. Falls back to the slug."""
    name = re.sub(r'^how to play\s+(?:a |an |the )?', '', h1 or '', flags=re.I).strip()
    if not name:
        name = path.strip('/').split('/')[-1].replace('-', ' ').title()
    return name


def short_title(title):
    return re.sub(r'\s*[|—–-]\s*Halved\s*$', '', title or '').strip()


# --- Dates ------------------------------------------------------------------

def git_dates(rel):
    """(first-added, last-changed) for a file, or (None, None) without history."""
    def run(*args):
        try:
            out = subprocess.run(['git', '-C', ROOT, 'log', '--format=%ad',
                                  '--date=short', *args, '--', rel],
                                 capture_output=True, text=True, timeout=20).stdout.split()
            return out
        except (OSError, subprocess.SubprocessError):
            return []
    changed = run('-1')
    added = run('--diff-filter=A', '--follow')
    return (added[-1] if added else None), (changed[0] if changed else None)


def old_sitemap_dates():
    """The hand-kept lastmods from the sitemap this script replaces, so the
    first run keeps them instead of stamping every page with today."""
    try:
        xml = open(SITEMAP, encoding='utf-8').read()
    except OSError:
        return {}
    return dict(re.findall(r'<loc>([^<]+)</loc>\s*<lastmod>([^<]+)</lastmod>', xml))


def load_manifest():
    try:
        return json.load(open(MANIFEST, encoding='utf-8'))
    except (OSError, ValueError):
        return {}


def dates_for(rel, content, manifest, seeds, today):
    """Return (published, modified), updating the manifest entry in place.
    `modified` only moves when the page content (minus the SEO block) does."""
    digest = hashlib.sha256(strip_block(content).encode('utf-8')).hexdigest()[:16]
    entry = manifest.get(rel)
    if entry is None:
        # First sight of this page: the later of the old sitemap's hand-kept
        # date (under either URL form) and git's last change. The hand dates
        # ran stale — the homepage said 09-11 after a 09-27 edit.
        added, changed = git_dates(rel)
        seed = seeds.get(SITE + url_path(rel)) or seeds.get(SITE + '/' + rel)
        modified = max(filter(None, [seed, changed])) if (seed or changed) else today
        published = min(filter(None, [added, modified]))
        entry = {'hash': digest, 'published': published, 'modified': modified}
    elif entry.get('hash') != digest:
        entry = dict(entry, hash=digest, modified=today)
    manifest[rel] = entry
    return entry['published'], entry['modified']


# --- Building the head block ------------------------------------------------

def meta_tag(attr, key, value):
    return '<meta %s="%s" content="%s">' % (attr, key, html.escape(value, quote=True))


def ld_script(graph):
    doc = {'@context': 'https://schema.org', '@graph': graph}
    body = json.dumps(doc, indent=1, ensure_ascii=False).replace('</', '<\\/')
    return '<script type="application/ld+json">\n%s\n</script>' % body


def org_node():
    same = [APP_STORE_URL]
    if PLAY_PACKAGE:
        same.append(PLAY_URL)
    return {'@type': 'Organization', '@id': ORG_ID, 'name': BRAND,
            'url': SITE + '/', 'email': CONTACT_EMAIL, 'sameAs': same}


def app_node(description):
    node = {'@type': 'MobileApplication', '@id': APP_ID, 'name': APP_NAME,
            'alternateName': BRAND,
            'operatingSystem': 'iOS, Android' if PLAY_PACKAGE else 'iOS',
            'applicationCategory': 'SportsApplication',
            'url': SITE + '/',
            'downloadUrl': GET_URL if PLAY_PACKAGE else APP_STORE_URL,
            'image': OG_IMAGE, 'publisher': {'@id': ORG_ID},
            'offers': {'@type': 'Offer', 'price': '0', 'priceCurrency': 'USD'}}
    if description:
        node['description'] = description
    return node


def breadcrumbs(url, trail):
    return {'@type': 'BreadcrumbList', '@id': url + '#breadcrumb',
            'itemListElement': [
                {'@type': 'ListItem', 'position': i + 1, 'name': n, 'item': u}
                for i, (n, u) in enumerate(trail)]}


def build_block(rel, page, guides, published, modified):
    """The generated <head> block for one page. `page` is the parse of the
    page WITHOUT its old block, so it reflects only what the page declares."""
    path = url_path(rel)
    url = SITE + path
    kind = kind_of(path)
    ov = OVERRIDES.get(rel, {})
    title = ov.get('title') or page.title or BRAND
    desc = ov.get('description') or page.first('description') or DESCRIPTIONS.get(rel)
    lines = []

    if 'title' in ov:
        lines.append('<title>%s</title>' % html.escape(ov['title'], quote=False))
    if not page.links.get('canonical'):
        lines.append('<link rel="canonical" href="%s">' % url)
    if not page.first('description') and desc:
        lines.append(meta_tag('name', 'description', desc))
    if rel in NOINDEX and not page.noindex:
        lines.append(meta_tag('name', 'robots', 'noindex'))

    og = {'og:title': ov.get('og:title', title),
          'og:description': ov.get('og:description', desc),
          'og:url': url,
          'og:type': 'article' if kind == 'guide' else 'website',
          'og:site_name': BRAND,
          'og:image': OG_IMAGE}
    for key, value in og.items():
        if value and not page.first(key):
            lines.append(meta_tag('property', key, value))
    if not page.first('og:image'):
        lines += [meta_tag('property', 'og:image:width', '1200'),
                  meta_tag('property', 'og:image:height', '630'),
                  meta_tag('property', 'og:image:alt', OG_IMAGE_ALT)]
    if not page.first('twitter:card'):
        lines.append(meta_tag('name', 'twitter:card', 'summary_large_image'))
    if not page.first('twitter:image'):
        lines.append(meta_tag('name', 'twitter:image', OG_IMAGE))

    # The favicon (Ryan, 15 Dec 2026): the Bold H + flag, on every page. Added
    # here, in the one generated block, rather than to each template.
    if not page.links.get('icon'):
        lines += ['<link rel="icon" href="/favicon.ico" sizes="32x32">',
                  '<link rel="icon" href="/favicon.svg" type="image/svg+xml">']
    if not page.links.get('apple-touch-icon'):
        lines.append('<link rel="apple-touch-icon" href="/apple-touch-icon.png">')

    # iOS Safari's Smart App Banner: a native "Open / Get" bar for the listing.
    if not page.first('apple-itunes-app'):
        lines.append(meta_tag('name', 'apple-itunes-app', 'app-id=' + APP_STORE_ID))

    if kind == 'home':
        for key, code in SITE_VERIFICATION.items():
            if code and not page.first(key):
                lines.append(meta_tag('name', key, code.strip()))

    home_crumb = (BRAND, SITE + '/')
    hub_crumb = ('Game guides', SITE + '/games/')
    graph = None
    if kind == 'home':
        graph = [org_node(),
                 {'@type': 'WebSite', '@id': WEBSITE_ID, 'url': SITE + '/', 'name': BRAND,
                  'alternateName': APP_NAME, 'inLanguage': 'en-US',
                  'publisher': {'@id': ORG_ID}},
                 app_node(desc)]
    elif kind == 'hub':
        graph = [org_node(),
                 {'@type': 'CollectionPage', '@id': url, 'url': url,
                  'name': short_title(title), 'description': desc, 'inLanguage': 'en-US',
                  'isPartOf': {'@id': WEBSITE_ID}, 'publisher': {'@id': ORG_ID},
                  'breadcrumb': {'@id': url + '#breadcrumb'},
                  'mainEntity': {'@type': 'ItemList', 'itemListElement': [
                      {'@type': 'ListItem', 'position': i + 1, 'name': n, 'url': u}
                      for i, (n, u) in enumerate(guides)]}},
                 breadcrumbs(url, [home_crumb, hub_crumb])]
    elif kind == 'guide':
        name = game_name(page.h1[0] if page.h1 else '', path)
        graph = [org_node(),
                 {'@type': 'Article', '@id': url + '#article', 'url': url,
                  'mainEntityOfPage': url,
                  'headline': short_title(title)[:110],
                  'description': desc, 'image': page.first('og:image') or OG_IMAGE,
                  'inLanguage': 'en-US',
                  'datePublished': published, 'dateModified': modified,
                  'author': {'@id': ORG_ID}, 'publisher': {'@id': ORG_ID},
                  'about': {'@type': 'Thing', 'name': name + ' (golf game)'},
                  'breadcrumb': {'@id': url + '#breadcrumb'}},
                 breadcrumbs(url, [home_crumb, hub_crumb, (name, url)])]
    if graph:
        lines.append(ld_script(graph))

    return '\n'.join([BEGIN] + lines + [END])


def insert_block(text, block):
    text = strip_block(text)
    i = text.lower().find('</head>')
    if i == -1:
        raise ValueError('no </head>')
    return text[:i].rstrip('\n') + '\n' + block + '\n' + text[i:]


def build_sitemap(entries):
    rows = ''.join('  <url><loc>%s</loc><lastmod>%s</lastmod></url>\n' % (u, d)
                   for u, d in entries)
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!-- Generated by build-seo.py from the pages on disk. Do not edit. -->\n'
            '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
            + rows + '</urlset>\n')


def build_redirects(rels, existing):
    """Rewrite the generated half of `_redirects`.

    Cloudflare Pages canonicalises URLs on its own, but with a **307 —
    temporary**, so search engines are told the other form may come back and
    the two are never consolidated. Measured against the live site on
    9 Oct 2026, FOUR forms per page answer 307:

        /games/skins             -> /games/skins/
        /games/skins/index.html  -> /games/skins/
        /privacy.html            -> /privacy
        /privacy/                -> /privacy

    Cloudflare's own documentation gives `/trailing /trailing/ 301` as the way
    to say otherwise, so each one gets an explicit permanent rule. The first
    form was already covered; the other three were not, and the note that bare
    pages "need no rule" was wrong — being served 200 at `/privacy` does not
    stop `/privacy.html` and `/privacy/` answering 307 as well.

    Generated from the pages on disk, between markers, because a hand-kept
    list drifts the first time a guide is added. Hand-written rules above the
    block are preserved — the exact-path rename rules live there and must stay
    FIRST, since Cloudflare applies the top-most matching rule. So are rules
    AFTER it, which is where the wildcard rules go (see the comment there).
    """
    dirs = sorted(url_path(r) for r in rels
                  if r.endswith('/index.html') and r != 'index.html')
    # 'index.html' at the root is NOT a bare page: its url_path is '/', which
    # would build the nonsense rules '/.html' and '//'.  It gets its own rule
    # below.
    bare = sorted(url_path(r) for r in rels
                  if not r.endswith('index.html'))

    rule = lambda frm, to: '%-34s %-34s 301\n' % (frm, to)
    rows = ''
    # /games/skins -> /games/skins/ and /games/skins/index.html -> /games/skins/
    for d in dirs:
        rows += rule(d.rstrip('/'), d)
        rows += rule(d + 'index.html', d)
    # /privacy.html -> /privacy and /privacy/ -> /privacy
    for b in bare:
        rows += rule(b + '.html', b)
        rows += rule(b + '/', b)
    # the home page, whose url_path is '/'
    rows += rule('/index.html', '/')

    block = (BEGIN_REDIRECTS + '\n'
             '# Permanent canonicalisation, generated per page.  Cloudflare Pages\n'
             '# does all four of these itself with a 307 (temporary), which never\n'
             '# consolidates the duplicate pair.  See build_redirects().\n'
             + rows + END_REDIRECTS + '\n')
    head = existing.split(BEGIN_REDIRECTS)[0].rstrip('\n')
    # Hand-written rules AFTER the block are kept too. The wildcard rules
    # live there: Cloudflare counts every rule after the first wildcard as
    # "dynamic" and allows only 100, so a wildcard at the top makes nearly
    # the whole file dynamic (a deploy was refused for it, 12 Dec 2026).
    tail = (existing.split(END_REDIRECTS, 1)[1].strip('\n')
            if END_REDIRECTS in existing else '')
    out = (head + '\n\n' + block) if head else block
    return out + ('\n' + tail + '\n' if tail else '')


def sort_key(rel):
    path = url_path(rel)
    return ({'home': 0, 'hub': 1, 'guide': 2}.get(kind_of(path), 3), path)


# --- Audit ------------------------------------------------------------------

def resolve(page_path, href, files):
    """Classify an internal link. Returns (status, detail, target page or None)
    where status is 'ok', 'redirect', 'broken', or None for links that aren't
    internal (mail, anchors, other sites)."""
    if href.startswith(('mailto:', 'tel:', 'sms:', 'javascript:', '#', 'data:')):
        return None, None, None
    parts = urlsplit(urljoin(SITE + page_path, href))
    if parts.netloc not in ('halved.golf', 'www.halved.golf'):
        return None, None, None
    p = parts.path or '/'
    rel = p.lstrip('/')
    if p.endswith('/'):
        target = rel + 'index.html'
        return ('ok', p, target) if target in files else ('broken', p, None)
    if rel.endswith('.html'):
        if rel in files:
            return 'redirect', '%s → %s' % (p, url_path(rel)), rel
        return 'broken', p, None
    if rel in files:
        return 'ok', p, rel
    if rel + '.html' in files:
        return 'ok', p, rel + '.html'
    if rel + '/index.html' in files:
        return 'redirect', '%s → %s/' % (p, p), rel + '/index.html'
    if os.path.isfile(os.path.join(ROOT, rel)):
        return 'ok', p, None          # an asset: image, pdf, png…
    return 'broken', p, None


def hidden_attr_conflicts(text):
    """Elements whose `hidden` attribute their own CSS overrides.

    The `hidden` attribute hides an element through a UA rule of
    `display:none`, which **any** author `display` declaration beats. So

        .menu-sheet{position:fixed;inset:0;z-index:150;opacity:0;display:flex}
        <div class="menu-sheet" hidden>

    leaves a full-screen, invisible, CLICK-CATCHING overlay over the page, and
    clicks land on whatever that element contains. The homepage shipped exactly
    that from 13 Sep to 6 Nov 2026: the closed mobile menu swallowed every
    footer click and sent some of them to its own `mailto:`, which is how it
    was finally reported — *"the bottom of the web site should be links, but
    they just bring up an email"*.

    Nothing else here could see it. The links were valid, the markup was right,
    the audit passed, and the JS was correct (it toggles `hidden` properly).
    Only the cascade was wrong, and only a click revealed it.

    The fix is a rule that lets `hidden` win — `.menu-sheet[hidden]{display:none}`,
    or a site-wide `[hidden]{display:none}`, either of which satisfies this.

    An ERROR: it breaks the page for every visitor and is invisible to a reader
    who does not click.
    """
    styles = ' '.join(re.findall(r'<style[^>]*>(.*?)</style>', text, re.S))
    if not styles:
        return []

    # Inner rules only. An `@media(...){ ... }` prelude cannot match because
    # its body contains braces, so the scan simply finds the rules inside it —
    # which is what we want, since a display set anywhere is a display set.
    rules = re.findall(r'([^{}]+)\{([^{}]*)\}', styles)

    # Any rule that lets `hidden` win, for any selector, clears the page: a
    # site-wide `[hidden]{display:none}` is a legitimate single fix.
    def hides(body):
        return re.search(r'display\s*:\s*none', body) is not None
    overrides = {sel.strip() for sel, body in rules
                 if '[hidden]' in sel and hides(body)}
    if any(sel.replace(' ', '') == '[hidden]' for sel in overrides):
        return []

    out = []
    for cls in sorted(set(re.findall(
            r'<[^>]*\bclass="([^"]*)"[^>]*\bhidden(?=[\s/>])', text)
            + re.findall(
            r'<[^>]*\bhidden(?=[\s/>])[^>]*\bclass="([^"]*)"', text))):
        for name in cls.split():
            if any(re.search(r'\.%s\b' % re.escape(name), sel)
                   for sel in overrides):
                continue
            for sel, body in rules:
                if '[hidden]' in sel:
                    continue
                if not re.search(r'\.%s\b' % re.escape(name), sel):
                    continue
                m = re.search(r'display\s*:\s*([a-z-]+)', body)
                if m and m.group(1) != 'none':
                    out.append(
                        '.%s sets display:%s but carries the `hidden` '
                        'attribute — `hidden` loses, so the element stays laid '
                        'out and keeps catching clicks. Add '
                        '.%s[hidden]{display:none}'
                        % (name, m.group(1), name))
                    break
    return out


def audit(pages, sitemap_xml):
    """pages: {rel: final html}. Returns [(level, rel, message)]."""
    files = set(pages)
    found = []
    titles, descs, inbound = {}, {}, {rel: 0 for rel in pages}

    for rel, text in pages.items():
        path = url_path(rel)
        p = parse(text)
        err = lambda m: found.append(('error', rel, m))
        warn = lambda m: found.append(('warn', rel, m))

        # **Design-tool templating that reached the published page.**
        # `build-guides.py` converts the .dc.html prototypes to static HTML,
        # and it only strips the constructs it has been taught. The 40 Balls
        # and Dream Round guides shipped an interactive stepper it had never
        # seen, so `<sc-for>` elements, `{{ bindings }}` and a runtime
        # `<script src="<uuid>">` went out verbatim — every reader saw
        # `{{ x.net }}` on a live page, and the script 404s.
        #
        # An ERROR, not a warning: it is never correct, it is invisible to
        # anyone not reading the rendered page, and the zip aborts on errors,
        # which is the only thing that would have caught it.
        for needle, what in (('{{', 'unrendered {{ }} template binding'),
                             ('<sc-', 'unresolved <sc-*> design-tool element')):
            if needle in text:
                err('%s — build-guides.py did not resolve it' % what)
        if re.search(r'<script src="[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}'
                     r'-[0-9a-f]{4}-[0-9a-f]{12}"', text):
            err('design-tool runtime <script src="<uuid>"> — it 404s')

        for m in hidden_attr_conflicts(text):
            err(m)

        if not p.title:
            err('no <title>')
        else:
            titles.setdefault(p.title, []).append(rel)
            if len(p.title) > TITLE_WARN:
                warn('title is %d chars; Google shows about %d: "%s"'
                     % (len(p.title), TITLE_WARN, p.title))
        desc = p.first('description')
        if not desc:
            err('no meta description')
        else:
            descs.setdefault(desc, []).append(rel)
            if not DESC_MIN <= len(desc) <= DESC_MAX:
                warn('description is %d chars (aim for %d–%d)' % (len(desc), DESC_MIN, DESC_MAX))

        canon = p.links.get('canonical', [])
        if len(canon) != 1:
            err('%d canonical links (want 1)' % len(canon))
        elif canon[0] != SITE + path:
            err('canonical %s but the page is served at %s' % (canon[0], SITE + path))
        for key in ('og:title', 'og:description', 'og:url', 'og:image'):
            if len(p.meta.get(key, [])) > 1:
                err('%s declared %d times' % (key, len(p.meta[key])))
        if p.first('og:url') and p.first('og:url') != SITE + path:
            err('og:url %s does not match %s' % (p.first('og:url'), SITE + path))

        if len(p.h1) != 1:
            err('%d <h1> elements (want 1)' % len(p.h1))
        for src, has_alt in p.imgs:
            if not has_alt:
                err('image without alt: %s' % src)

        for raw in p.ld:
            try:
                json.loads(raw)
            except ValueError as e:
                err('invalid JSON-LD: %s' % e)

        seen = set()
        for href in p.hrefs:
            status, detail, target = resolve(path, href, files)
            if status == 'broken':
                err('broken link: %s' % href)
            elif status == 'redirect' and detail not in seen:
                seen.add(detail)
                warn('link takes a redirect: %s' % detail)
            if target and target != rel:
                inbound[target] += 1

    for t, rels in titles.items():
        if len(rels) > 1:
            found.append(('error', ', '.join(rels), 'duplicate title "%s"' % t))
    for d, rels in descs.items():
        if len(rels) > 1:
            found.append(('warn', ', '.join(rels), 'duplicate description'))
    for rel, n in inbound.items():
        if n == 0 and rel != 'index.html' and rel not in NOINDEX:
            found.append(('warn', rel, 'no other page links here'))

    listed = set(re.findall(r'<loc>([^<]+)</loc>', sitemap_xml))
    for rel in pages:
        u = SITE + url_path(rel)
        if rel not in NOINDEX and u not in listed:
            found.append(('error', rel, 'missing from sitemap.xml'))
    return found


# --- Main -------------------------------------------------------------------

def main():
    check = '--check' in sys.argv[1:]
    today = datetime.date.today().isoformat()
    manifest = load_manifest()
    seeds = old_sitemap_dates() if not manifest else {}

    rels = sorted(find_pages(), key=sort_key)
    originals = {r: open(os.path.join(ROOT, r), encoding='utf-8').read() for r in rels}
    files = set(rels)
    prepared = {r: prepare(r, t, files) for r, t in originals.items()}
    bare = {r: parse(t) for r, t in prepared.items()}

    # The hub's guide list, in the order the hub itself presents them.
    guides, seen = [], set()
    hub = next((r for r in rels if kind_of(url_path(r)) == 'hub'), None)
    guide_rels = {url_path(r): r for r in rels if kind_of(url_path(r)) == 'guide'}
    order = [urlsplit(urljoin(SITE + '/games/', h)).path for h in (bare[hub].hrefs if hub else [])]
    for path in order + sorted(guide_rels):
        r = guide_rels.get(path)
        if r and path not in seen:
            seen.add(path)
            guides.append((game_name(bare[r].h1[0] if bare[r].h1 else '', path), SITE + path))

    built, sitemap_rows = {}, []
    for r in rels:
        published, modified = dates_for(r, prepared[r], manifest, seeds, today)
        block = build_block(r, bare[r], guides, published, modified)
        built[r] = insert_block(prepared[r], block)
        if r not in NOINDEX:
            sitemap_rows.append((SITE + url_path(r), modified))
    for gone in set(manifest) - set(rels):
        del manifest[gone]
    sitemap_xml = build_sitemap(sitemap_rows)
    manifest_json = json.dumps(dict(sorted(manifest.items())), indent=1) + '\n'

    outputs = {os.path.join(ROOT, r): t for r, t in built.items()}
    outputs[SITEMAP] = sitemap_xml
    try:
        current_redirects = open(REDIRECTS, encoding='utf-8').read()
    except OSError:
        current_redirects = ''
    outputs[REDIRECTS] = build_redirects(rels, current_redirects)
    outputs[MANIFEST] = manifest_json

    stale = []
    for f, text in outputs.items():
        try:
            current = open(f, encoding='utf-8').read()
        except OSError:
            current = None
        if current != text:
            stale.append(os.path.relpath(f, ROOT))
            if not check:
                open(f, 'w', encoding='utf-8').write(text)

    findings = audit(built, sitemap_xml)
    if check:
        # The manifest's only job is dates; a stale one is not a site problem
        # unless the pages themselves also changed.
        page_stale = [s for s in stale if s != 'seo-manifest.json']
        for s in page_stale:
            findings.insert(0, ('error', s, 'out of date — run ./build-seo.py'))
    else:
        print('updated %d file(s)%s' % (len(stale), (': ' + ', '.join(stale)) if stale else ''))

    errors = [f for f in findings if f[0] == 'error']
    warns = [f for f in findings if f[0] == 'warn']
    for level, rel, msg in errors + warns:
        print('%-5s  %-38s %s' % (level.upper(), rel, msg))
    print('\n%d page(s) · %d error(s) · %d warning(s)' % (len(rels), len(errors), len(warns)))
    return 1 if errors else 0


if __name__ == '__main__':
    sys.exit(main())
