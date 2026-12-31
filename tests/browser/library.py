"""Signs in with the real Supabase library in public/vendor, with the site's security
rules on and every other website blocked. Supabase's replies are made up here.
    python3 tests/browser/library.py
"""
import base64, functools, hashlib, http.server, json, os, re, sys, threading, time
from playwright.sync_api import sync_playwright

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'public')
# Version 2.45.4, the same file as on npm. Change this when you update the library.
SHA256 = '8596965fe918e656600a1b568d3a168f5c0d3d22a600886bb6f44a6555db01e7'
CSP = [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0]
LIVE = re.search(r'https://([a-z0-9]+)\.supabase\.co', open(ROOT + '/config.js').read())[1]
REAL_CSP, CSP = CSP, CSP.replace(LIVE + '.supabase.co', 'abc.supabase.co')   # these tests use a made-up project
BOARD = '00000000-0000-4000-9000-000000000001'
failed = []

def check(name, ok):
    print('PASS' if ok else 'FAIL', name)
    if not ok: failed.append(name)

class Site(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def end_headers(self): self.send_header('Content-Security-Policy', CSP); super().end_headers()

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Site, directory=ROOT))
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f'http://127.0.0.1:{server.server_port}/'

enc = lambda o: base64.urlsafe_b64encode(json.dumps(o).encode()).decode().rstrip('=')
user = dict(id='11111111-1111-1111-1111-111111111111', email='a@x.com', aud='authenticated', user_metadata={}, app_metadata={})
exp = int(time.time()) + 3600
login = dict(access_token=f"{enc(dict(alg='HS256', typ='JWT'))}.{enc(dict(sub=user['id'], exp=exp))}.x", refresh_token='r', token_type='bearer', expires_in=3600, expires_at=exp, user=user)
cors = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*'}

def api(route):
    path = route.request.url
    if route.request.method == 'OPTIONS': return route.fulfill(status=200, headers=cors)
    if '/auth/v1/token' in path or '/auth/v1/verify' in path: body = login
    elif '/auth/v1/user' in path: body = user
    elif 'my_access' in path: body = dict(billing_enabled=False, team_id='t', team_name='Acme', owner_id=user['id'], is_owner=True, plan='team20', seats=20, max_boards=50, can_add_board=True, status=None)
    elif 'my_boards' in path: body = [dict(id=BOARD, name='Work', created_at='2026-01-01', last_activity='2026-01-01', total=1, backlog=0, todo=1, doing=0, review=0, done=0, can_edit=True, can_delete=True, colour='blue', archived=0, columns=[dict(name='To do', colour='orange', tickets=1)])]
    elif '/boards' in path: body = [dict(column_order=['c1', 'c2'], board_columns=[dict(id='c1', name='To do', status='todo', colour='orange', created_at='2026-01-01'), dict(id='c2', name='Done', status='done', colour='purple', created_at='2026-01-01')])]
    elif '/tickets' in path and 'board_id=eq.' in path: body = [dict(id='t1', board_id=BOARD, num=1, title='First ticket', description='', status='todo', priority='Medium', assignee='', assignee_id=None, due_date=None, archived=False, column_id='c1', created_at='2026-01-01', updated_at='2026-01-01', ticket_attachments=[dict(count=0)])]
    else: body = []
    route.fulfill(status=200, headers=cors, content_type='application/json', body=json.dumps(body))

check('the library is the file we checked', hashlib.sha256(open(ROOT + '/vendor/supabase.js', 'rb').read()).hexdigest() == SHA256)
with sync_playwright() as p:
    browser = p.chromium.launch(args=['--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
    page = browser.new_page()
    asked, problems, named = [], [], []
    page.on('request', lambda r: (asked.append(r.url), named.append((r.url, r.headers.get('x-team'))) if r.method != 'OPTIONS' else None))
    page.on('pageerror', lambda e: problems.append(str(e)))
    page.on('console', lambda m: problems.append(m.text) if 'Content Security Policy' in m.text else None)
    page.route('**/config.js', lambda r: r.fulfill(body='window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};', content_type='application/javascript'))
    page.route('https://abc.supabase.co/**', api)
    page.goto(URL + '#/login'); page.wait_for_selector('#auth:not([hidden])')
    page.fill('#email', 'a@x.com'); page.fill('#password', 'password123'); page.click('#auth-submit')
    page.wait_for_selector('.bcard'); check('signing in shows the boards', 'Work' in page.inner_text('#boards'))
    page.click('.bcard h2 a'); page.wait_for_selector('#board .card'); check('a board opens with its tickets', 'First ticket' in page.inner_text('#board'))
    check('requests for data say which team is open', any('/tickets' in u for u, _ in named) and all(t == 't' for u, t in named if '/rest/v1/' in u and 'my_access' not in u))
    check('nothing else does', all(t is None for u, t in named if '/rest/v1/' not in u))
    page.reload(); page.wait_for_selector('#board .card'); check('still signed in after reloading', True)
    other = [u for u in asked if not u.startswith((URL, 'https://abc.supabase.co/', 'data:', 'blob:'))]
    check('nothing is loaded from any other website', not other)
    page.evaluate("new Promise(r=>{const s=document.createElement('script');s.src='https://cdn.jsdelivr.net/x.js';s.onload=s.onerror=r;document.body.append(s)})")
    blocked = [x for x in problems if 'jsdelivr' in x]
    check('scripts from other websites are refused', bool(blocked))
    rest = [x for x in problems if x not in blocked]
    check('no errors', not rest)
    if other or rest: print(other, rest)

    # The check that someone is a person. Cloudflare's script is made up here too.
    sent, mode = [], dict(how='pass')
    FAKE = """window.turnstile=(()=>{let n=0;return{remove(){},render(box,o){const id='w'+ ++n;setTimeout(()=>{
      if(window.HOW==='fail')return o['error-callback']('600010');
      if(window.HOW==='ask'){o['before-interactive-callback']();const b=document.createElement('button');b.type='button';b.id='tick';b.textContent='I am a person';b.onclick=()=>{b.remove();o.callback('token-'+n)};return box.append(b)}
      o.callback('token-'+n)});return id}}})();"""
    def checked(path=''):
        pg = browser.new_context().new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: problems.append(str(e))); pg.on('console', lambda m: problems.append(m.text) if 'Content Security Policy' in m.text else None)
        pg.route('**/config.js', lambda r: r.fulfill(body='window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k",TURNSTILE_SITE_KEY:"site",PRIVACY_URL:"privacy.html",TERMS_URL:"terms.html",DONATE_URL:"https://donate.test/kanbarn"};', content_type='application/javascript'))
        pg.route('https://challenges.cloudflare.com/**', lambda r: r.abort() if mode['how'] == 'blocked' else r.fulfill(body=FAKE, content_type='application/javascript'))
        def replies(r):
            q = r.request
            if q.method == 'POST' and any(x in q.url for x in ('/token?grant_type=password', '/signup', '/recover')):
                sent.append((q.url.split('/v1/')[1].split('?')[0], (json.loads(q.post_data).get('gotrue_meta_security') or {}).get('captcha_token')))
                if mode.get('refuse'): return r.fulfill(status=400, headers=cors, content_type='application/json', body=json.dumps(dict(code=400, error_code='captcha_failed', msg='captcha protection: request disallowed (timeout-or-duplicate)')))
                if '/signup' in q.url: return r.fulfill(status=200, headers=cors, content_type='application/json', body=json.dumps(user))
                if '/recover' in q.url: return r.fulfill(status=200, headers=cors, content_type='application/json', body='{}')
            api(r)
        pg.route('https://abc.supabase.co/**', replies); pg.goto(URL + path); return pg
    del problems[:]
    def said(pg, words, where='#auth-msg'):
        for _ in range(200):
            if words in (pg.text_content(where) or ''): return True
            pg.wait_for_timeout(25)
        return False
    pg = checked(); pg.wait_for_selector('#welcome:not([hidden])'); check('the homepage loads nothing from Cloudflare', not pg.evaluate('document.querySelector("script[src*=cloudflare]")'))
    pg = checked('#/login'); pg.wait_for_selector('#auth:not([hidden])'); pg.fill('#email', 'a@x.com'); pg.click('#forgot'); pg.click('#auth-submit')
    check('a password reset sends a token', said(pg, 'reset link') and sent == [('recover', 'token-1')])
    check('the footer links to both pages and donations, at the bottom', [a.get_attribute('href') for a in pg.query_selector_all('#site-links a')] == ['privacy.html', 'terms.html', 'https://donate.test/kanbarn'] and pg.evaluate('document.querySelector("#site-foot").getBoundingClientRect().bottom>=innerHeight-1'))
    pg.click('#forgot-back'); before = pg.is_visible('#agree'); pg.click('#tab-up'); check('signing up links to the terms and privacy policy', not before and pg.get_attribute('#agree-terms', 'href') == 'terms.html' and pg.get_attribute('#agree-privacy', 'href') == 'privacy.html' and pg.is_visible('#agree')); pg.fill('#up-name', 'Ann'); pg.fill('#up-team', 'Acme'); pg.fill('#password', 'password123'); pg.click('#auth-submit')
    check('signing up sends a new one', said(pg, 'emailed you a link') and sent[-1] == ('signup', 'token-2'))
    pg.click('#tab-in'); mode['refuse'] = True; pg.click('#auth-submit'); check('a refused token is explained', said(pg, 'Reload the page') and pg.is_enabled('#auth-submit')); mode['refuse'] = False
    pg.evaluate("window.HOW='fail'"); n = len(sent); pg.click('#auth-submit'); check('a failed check sends nothing, and can be tried again', said(pg, "couldn't check that you're a person. Please") and len(sent) == n and pg.is_enabled('#auth-submit') and pg.is_enabled('#forgot'))
    pg.evaluate("window.HOW='ask'"); pg.click('#auth-submit'); asked_ok = said(pg, 'Tick the box'); pg.click('#tick'); pg.wait_for_selector('.bcard'); check('someone asked to tick a box is told, then signed in', asked_ok and sent[-1][1].startswith('token-'))
    mode['how'] = 'blocked'; pg = checked('#/login'); pg.wait_for_selector('#auth:not([hidden])'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); blocked_ok = said(pg, 'ad blocker')
    mode['how'] = 'pass'; pg.click('#auth-submit'); pg.wait_for_selector('.bcard'); check('a blocked script is explained, and trying again works', blocked_ok)
    pg = checked('admin.html'); pg.wait_for_selector('#signin'); n = len(sent); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#signin .primary'); pg.wait_for_selector('#signin', state='hidden'); check('the admin page sends one too', sent[n:] == [('token', 'token-1')])
    for name in ('privacy', 'terms'):
        pg = checked(name + '.html'); pg.set_viewport_size(dict(width=390, height=844))
        check(f'the {name} page opens and fits a phone', 'support@kanbarn.com' in pg.inner_text('main') and pg.locator('.site-foot a').count() == 4 and not pg.evaluate('document.documentElement.scrollWidth>innerWidth'))
    # Links in emails, with the real library. A login put in the address by someone else is never used.
    forged = f"#access_token={login['access_token']}&refresh_token=r&expires_in=3600&expires_at={exp}&token_type=bearer"
    for path in ('', 'admin.html'):
        for kind in ('', '&type=recovery', '&type=invite'):
            pg = checked(path + forged + kind); pg.wait_for_selector('#signin' if path else '#auth-form:not([hidden])'); pg.wait_for_timeout(200)
            check(f'a login in the address is ignored ({path or "app"}{kind})', not pg.evaluate("Object.keys(localStorage).some(k => /auth-token/.test(k))") and (path or 'access_token' not in pg.url))
    codes = []
    pg = checked('#/link/reset/abcdef0123456789abcdef'); pg.on('request', lambda r: codes.append(json.loads(r.post_data)) if '/verify' in r.url and r.method == 'POST' else None); pg.wait_for_selector('#link-form:not([hidden])'); pg.wait_for_timeout(200)
    before = not codes and 'abcdef' not in pg.url and not pg.evaluate("document.querySelector('script[src*=cloudflare]')"); pg.click('#link-go'); pg.wait_for_selector('#newpw-form:not([hidden])')
    check('an emailed code is used once, only when the button is pressed', before and [(c['token_hash'], c['type']) for c in codes] == [('abcdef0123456789abcdef', 'recovery')])
    pg = checked('#/link/login/abcdef0123456789abcdef'); pg.click('#link-go'); pg.wait_for_selector('.bcard'); pg.reload(); pg.wait_for_selector('.bcard'); check('and logs them in, which lasts', True)
    for name, kind in (('confirm', 'confirm'), ('invite', 'invite'), ('login', 'login'), ('reset', 'reset')):
        mail = open(ROOT + f'/../supabase/emails/{name}.html').read()
        check(f'the {name} email uses a one-time code', f'/#/link/{kind}/{{{{ .TokenHash }}}}"' in mail and 'ConfirmationURL' not in mail and mail.count('href=') == 1)
    check('no errors with the check on', not problems)
    check('the site may only connect to its own Supabase project', re.findall(r'connect-src ([^;]*)', REAL_CSP) == [f"'self' https://{LIVE}.supabase.co wss://{LIVE}.supabase.co"])
    check('browsers are told to always use https', any(re.match(r'\s+Strict-Transport-Security: max-age=\d{8}', l) for l in open(ROOT + '/_headers')))
    if problems: print(problems)
    browser.close()
sys.exit(1 if failed else 0)
