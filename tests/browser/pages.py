"""What search engines and visitors see: the homepage before any code runs, the pages about
Trello and Jira, their tags, the sitemap and the pictures.
Needs playwright, like e2e.py. Run: python3 tests/browser/pages.py"""
import functools, http.server, json, os, re, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port; SITE = 'https://kanbarn.com/'
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0])
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};'
PAGES = ('', 'trello-alternative', 'move-from-trello', 'move-from-jira', 'contact', 'privacy', 'terms')
GUIDES = PAGES[1:4]
SHOWN = '["boot","front-top","welcome","auth","site-foot"].filter(id=>document.getElementById(id).getClientRects().length).join()'
results, errors = [], []
def check(name, ok): results.append(bool(ok)); print(('PASS ' if ok else 'FAIL ') + name)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(path='', code=True, before='', **ctx):
        pg = browser.new_context(**{'viewport': {'width': 1280, 'height': 900}, **ctx}).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and 'ERR_FAILED' not in m.text else None)
        pg.route(lambda u: not u.startswith(U), lambda r: r.abort())
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        if not code: pg.route('**/app.js', lambda r: r.fulfill(body='', content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(lambda u: u.split('#')[0] == U or u.split('#')[0].endswith('.html'), page)
        if before: pg.add_init_script(before)
        pg.goto(U + path); return pg

    # The homepage, before app.js has done anything
    token = 'localStorage.setItem("sb-abc-auth-token","{}")'
    home = 'front-top,welcome,site-foot'
    check('the homepage can be read before any code runs', start(code=False, java_script_enabled=False).is_visible('#welcome h1'))
    check('and shows straight away', start(code=False).evaluate(SHOWN) == home and start('#/', code=False).evaluate(SHOWN) == home)
    check('and for someone sent by a link with a tag on it', start('?utm_source=chatgpt.com', code=False).evaluate(SHOWN) == home)
    check('people who are logged in never see it flash', start(code=False, before=token).evaluate(SHOWN) == 'boot')
    check('nor do links into the app', all(start(h, code=False).evaluate(SHOWN) == 'boot' for h in ('#/login', '#/mine', '#/b/00000000-0000-4000-8000-0000000000aa', '#/link/reset/abcdef0123456789')))
    pg = start(); pg.wait_for_function('document.querySelector("#boot").hidden'); check('it stays once the app has started', pg.evaluate(SHOWN) == home)
    pg.click('#front-up'); pg.wait_for_selector('#auth:visible'); check('and its buttons work', pg.evaluate(SHOWN) == 'front-top,auth,site-foot')
    pg = start('#/login'); pg.wait_for_selector('#auth:visible'); check('a link to log in opens the form', pg.evaluate(SHOWN) == 'front-top,auth,site-foot')

    # Tags
    seen = {}
    for name in PAGES:
        pg = start(name and name + '.html'); shown = name or 'homepage'
        get = lambda q, a='content': pg.evaluate('([q,a])=>[...document.querySelectorAll(q)].map(e=>e.getAttribute(a))', [q, a])
        title, desc = pg.title(), get('meta[name=description]')
        check(f'{shown}: one description, of a good length', len(desc) == 1 and 50 <= len(desc[0]) <= 165 or name in ('privacy', 'terms') and len(desc) == 1)
        check(f'{shown}: its address is the right one', get('link[rel=canonical]', 'href') == [SITE + name] == get('meta[property="og:url"]'))
        check(f'{shown}: a shared link shows the same words', get('meta[property="og:title"]') == [title] and get('meta[property="og:description"]') == desc and len(title) <= 65)
        picture = get('meta[property="og:image"]')[0]; data = open(os.path.join(ROOT, picture.replace(SITE, '')), 'rb').read(24)
        check(f'{shown}: and a picture of the size it says', [int.from_bytes(data[16:20], 'big'), int.from_bytes(data[20:24], 'big')] == [int(get('meta[property="og:image:width"]')[0]), int(get('meta[property="og:image:height"]')[0])] == [1200, 630])
        seen[title] = desc[0]
        local = [h.split('#')[0] for h in get('a[href]', 'href') if not re.match(r'(https?|mailto):|#', h)]
        check(f'{shown}: every link and picture is there', all(os.path.exists(os.path.join(ROOT, h if h != './' else 'index.html')) for h in local) and pg.evaluate('[...document.images].every(i=>i.naturalWidth===Number(i.getAttribute("width"))&&i.naturalHeight===Number(i.getAttribute("height"))&&i.alt)'))
        if name in GUIDES:
            check(f'{shown}: one main heading', pg.locator('h1').count() == 1)
            about = json.loads(pg.evaluate('document.querySelector("script[type=\'application/ld+json\']").textContent'))['@graph']
            check(f'{shown}: its hidden summary matches the page', about[0]['headline'] == pg.inner_text('h1') and about[0]['description'] == desc[0] and about[0]['mainEntityOfPage'] == SITE + name == about[1]['itemListElement'][-1]['item'])
            pg.click('.free a'); pg.wait_for_selector('#up-name:visible'); check(f'{shown}: its button opens the sign up form', True)
    check('no two pages share a title or description', len(seen) == len(set(seen.values())) == len(PAGES))
    app = json.loads(start().evaluate('document.querySelector("script[type=\'application/ld+json\']").textContent'))
    check('the hidden summary can be read, and says it is free', any(x['@type'] == 'WebApplication' and x['offers']['price'] == '0' for x in app['@graph']))
    found = re.findall(r'<loc>(.*?)</loc>', open(ROOT + '/sitemap.xml').read())
    check('the sitemap lists every public page, and robots.txt says where it is', found == [SITE + n for n in PAGES] and f'Sitemap: {SITE}sitemap.xml' in open(ROOT + '/robots.txt').read())

    # llms.txt says the same things in plain text, for AI assistants
    told = open(ROOT + '/llms.txt').read(); pg = start(); words = re.sub(r'\s+', ' ', pg.inner_text('#welcome'))
    check('llms.txt links to every public page', re.findall(r'\]\((.*?)\)', told) and set(re.findall(r'\]\((.*?)\)', told)) == {SITE + n for n in PAGES})
    check('and gives the same limits as the homepage', all(w in told and w in words for w in ('20 people', '50 boards', '5,000 tickets', '100 MB')))
    check('the homepage links to every guide', all(pg.locator(f'.guides a[href="{g}.html"]').count() == 1 for g in GUIDES))

    # Looks
    for name in PAGES[:4]:
        for w, dark in ((1280, False), (768, False), (390, True), (320, False)):
            pg = start(name and name + '.html', viewport={'width': w, 'height': 844}, color_scheme='dark' if dark else 'light', reduced_motion='reduce'); pg.wait_for_timeout(100)
            check(f'{name or "homepage"} fits {w}px', pg.evaluate('document.documentElement.scrollWidth<=innerWidth')); pg.screenshot(path=f'shot-pages-{name or "home"}-{w}.png', full_page=True)
    browser.close()
check('nothing went wrong on any page', not errors)
if errors: print('\n'.join(errors[:10]))
sys.exit(0 if all(results) else 1)
