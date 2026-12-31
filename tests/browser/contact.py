"""Tests the contact page, with the site's security rules on and other websites blocked.
Supabase and Cloudflare are made up here: see tests/functions/contact.ts and tests/db/contact.sql.
    python3 tests/browser/contact.py
Set SHOTS to a folder to save pictures of it.
"""
import functools, http.server, json, os, re, sys, threading
from playwright.sync_api import sync_playwright

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'public')
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0])
SHOTS = os.environ.get('SHOTS')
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
cors = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*'}
CLOUDFLARE = """window.turnstile=(()=>{let n=0;return{remove(){},render(box,o){const id='w'+ ++n;setTimeout(()=>{
  if(window.HOW==='fail')return o['error-callback']('600010');
  if(window.HOW==='ask'){o['before-interactive-callback']();const b=document.createElement('button');b.type='button';b.id='tick';b.textContent='I am a person';b.onclick=()=>{b.remove();o.callback('token-'+n)};return box.append(b)}
  o.callback('token-'+n)});return id}}})();"""
TOPICS = ['A question', '<b>Bug</b>', 'Something else']

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch(); problems, asked, sent, S = [], [], [], {}
    def opened(**ctx):
        sent.clear(); asked.clear(); S.clear(); S.update(topics=(200, TOPICS), answer=(200, dict(ok=True)))
        for k in ('topics', 'answer'):
            if k in ctx: S[k] = ctx.pop(k)
        pg = browser.new_context(**{'viewport': dict(width=1280, height=900), **ctx}).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: problems.append(str(e))); pg.on('console', lambda m: problems.append(m.text) if 'Content Security Policy' in m.text else None)
        pg.on('request', lambda r: asked.append(r.url))
        pg.route(lambda u: not u.startswith(URL), lambda r: r.abort())
        pg.route('**/config.js', lambda r: r.fulfill(body='window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k",TURNSTILE_SITE_KEY:"site",SUPPORT_EMAIL:"help@example.com"};', content_type='application/javascript'))
        pg.route('https://challenges.cloudflare.com/**', lambda r: r.fulfill(body=CLOUDFLARE, content_type='application/javascript'))
        def api(r):
            q = r.request
            if q.method == 'OPTIONS': return r.fulfill(status=200, headers=cors)
            if q.url.endswith('/report_error'): return r.fulfill(status=204, headers=cors)
            if q.url.endswith('/functions/v1/contact'):
                sent.append(json.loads(q.post_data))
                if S['answer'] is None: return r.abort()
            status, body = S['answer' if '/contact' in q.url and 'topics' not in q.url else 'topics']
            r.fulfill(status=status, headers=cors, content_type='application/json', body=json.dumps(body))
        pg.route('https://abc.supabase.co/**', api); pg.goto(URL + 'contact.html'); return pg
    def said(pg, words, where='#msg'): pg.wait_for_function('([q,w])=>document.querySelector(q).textContent.includes(w)', arg=[where, words])
    def look(pg, name):
        check(f'{name}: no sideways scroll', pg.evaluate('document.documentElement.scrollWidth<=innerWidth'))
        if SHOTS: pg.screenshot(path=f'{SHOTS}/contact-{name}.png', full_page=True)
    def fill(pg):
        pg.fill('#name', 'Ann'); pg.fill('#email', 'ann@x.com'); pg.select_option('#topic', '<b>Bug</b>'); pg.fill('#message', 'It broke.\nTwice.')

    pg = opened(); pg.wait_for_selector('#topic-box:not([hidden])')
    check('the list has the choices, as plain words', pg.locator('#topic option').all_inner_texts() == ['Choose one'] + TOPICS)
    check('nothing comes from Cloudflare until someone starts writing', not any('cloudflare' in u for u in asked)); look(pg, 'wide')
    pg.click('#name'); pg.wait_for_function('()=>!!window.turnstile'); check('then it does', True)
    steps = [('name', 'Enter your name', 'Ann'), ('email', 'Enter your email', 'ann@x.com'), ('topic', 'Choose what', None), ('message', 'Write a message', 'Hi')]; ok = []
    for box, words, value in steps:
        pg.click('#send'); said(pg, words); ok.append(pg.evaluate('document.activeElement.id') == box and pg.get_attribute('#' + box, 'aria-invalid') == 'true')
        pg.select_option('#topic', 'A question') if value is None else pg.fill('#' + box, value)
    check('each missing part is explained, in turn, and nothing is sent', all(ok) and not sent)
    fill(pg); pg.click('#send'); said(pg, 'got your message', '#title')
    check('a message is sent once, with a token', sent == [dict(name='Ann', email='ann@x.com', topic='<b>Bug</b>', message='It broke.\nTwice.', token='token-1')])
    check('and the page says so', 'ann@x.com' in pg.inner_text('#intro') and not pg.is_visible('#contact') and pg.evaluate('document.activeElement.id') == 'title'); look(pg, 'sent')

    kept = lambda: pg.input_value('#message') == 'It broke.\nTwice.' and pg.input_value('#name') == 'Ann' and pg.is_enabled('#send')
    pg = opened(answer=(400, dict(error="You've sent several messages."))); pg.wait_for_selector('#topic-box:not([hidden])'); fill(pg); pg.click('#send'); said(pg, 'several messages'); check('a refusal is explained, and nothing typed is lost', kept()); look(pg, 'refused')
    S['answer'] = (503, dict(error="This form isn't set up yet.")); pg.click('#send'); said(pg, 'set up yet. You can email help@example.com'); check('a fault offers email instead', kept())
    S['answer'] = None; pg.click('#send'); said(pg, "Couldn't reach the server"); check('so does having no connection', kept())
    n = len(sent); pg.evaluate("window.HOW='fail'"); pg.click('#send'); said(pg, "couldn't check that you're a person"); check('a failed check sends nothing', len(sent) == n and kept())
    S['answer'] = (200, dict(ok=True)); pg.evaluate("window.HOW='ask'"); pg.click('#send'); said(pg, 'Tick the box'); pg.click('#tick'); said(pg, 'got your message', '#title'); check('ticking the box sends it, with a new token each time', len({m['token'] for m in sent}) == len(sent))

    for name, topics in (('fails', (500, {})), ('is empty', (200, []))):
        pg = opened(topics=topics); pg.wait_for_timeout(200); hidden = not pg.is_visible('#topic-box'); pg.fill('#name', 'Ann'); pg.fill('#email', 'ann@x.com'); pg.fill('#message', 'Hi'); pg.click('#send'); said(pg, 'got your message', '#title')
        check(f'it still works if the list {name}', hidden and sent[0]['topic'] == '')
    pg = opened(java_script_enabled=False); check('without JavaScript there is an address to write to', not pg.is_visible('#contact') and pg.locator('main a[href="mailto:support@kanbarn.com"]').is_visible() and 'needs JavaScript' in pg.inner_text('main'))
    for name, w, dark in (('tablet', 768, False), ('phone', 390, False), ('phonedark', 390, True), ('small', 320, False)):
        pg = opened(viewport=dict(width=w, height=844), color_scheme='dark' if dark else 'light'); pg.wait_for_selector('#topic-box:not([hidden])'); look(pg, name)
    check('no errors', not problems)
    if problems: print(problems)
    browser.close()
sys.exit(1 if failed else 0)
