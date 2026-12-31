"""Tests the site admin page, error reports, suspension and the second sign-in step, with
the real Supabase library, the site's security rules on and other websites blocked.
Supabase's replies are made up here, so this doesn't test the database: see tests/db.
    python3 tests/browser/admin.py
Set SHOTS to a folder to save pictures of each screen.
"""
import base64, functools, http.server, json, os, re, sys, threading, time
from playwright.sync_api import sync_playwright

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'public')
CSP = [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0]
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', CSP)   # these tests use a made-up project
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

BOARD = '00000000-0000-4000-9000-000000000001'
now = lambda days=0: time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(time.time() - days * 86400))
enc = lambda o: base64.urlsafe_b64encode(json.dumps(o).encode()).decode().rstrip('=')
cors = {'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*', 'access-control-expose-headers': '*'}
S = {}
def reset(**extra):
    S.clear(); S.update(admin=True, factors=[], fail={}, reports=[], log=[], lapsed=False, need_code=False, site_admin=False, suspended=False, password=None, sent=[], bob=False, banned=False, free=False, billing=True, messages=letters(), topics=['A question', 'An idea'])
    S['teams'] = [dict(id=f'00000000-0000-4000-8000-{i:012d}', name=n, owner_name=o, owner_email=e, people=p, boards=b, owner_id=f'owner{i}', owner_banned=False, owner_admin=False, free_for_life=False, ending=False, plan=plan, status=st, storage=sz, created_at=now(200), active_at=now(i), suspended_at=None)
        for i, (n, o, e, p, b, plan, st, sz) in enumerate([('Acme Design', 'Ann Price', 'ann@acme.example', 4, 6, 'team8', 'active', 73400320),
            ('<img src=x onerror=document.title="hacked">', 'Mallory', 'mallory@example.com', 1, 1, 'free', None, 0),
            ('A team with a long name that has to wrap on to another line somewhere', 'Bartholomew Featherstonehaugh', 'bartholomew.featherstonehaugh@long-company-name.example', 20, 48, 'team20', 'past_due', 8589934592)])]
    S['errors'] = [dict(id=f'e{i}', message=m, place=pl, page=pg, browser=br, times=t, people=p, first_seen=now(9), last_seen=now(i), fixed_at=None)
        for i, (m, pl, pg, br, t, p) in enumerate([("TypeError: Cannot read properties of undefined (reading 'title')", 'app.js:1204:18', 'board', 'Safari 18 on iPhone', 14, 5), ('500 XX000 Something broke', 'rest: POST tickets', 'board', 'Chrome 143 on Windows', 1, 0)])]
    S['numbers'] = dict(signups=1234, teams=310, used=205, active_week=88, active_month=140, weeks=[dict(week=time.strftime('%Y-%m-%d', time.gmtime(time.time() - i * 7 * 86400)), signups=30 - i, teams=12 - i, used=9 if i else 0, week_on=6 if i > 1 else None, month_on=0 if i > 5 else None) for i in range(12)])
    S.update(extra)
def letters(n=2): return [dict(id=f'm{i}', name='<b>Ann</b> Price' if not i else f'Person {i}', email='ann+x&y@acme.example' if not i else f'p{i}@example.com', topic='An idea' if not i else '', body='First line\nSecond line <img src=x>\n' + 'A much longer message that carries on for a while. ' * 12 if not i else 'Hi', emailed=not i, done_at=None, created_at=now(i)) for i in range(n)]
def user(): return dict(id='11111111-1111-1111-1111-111111111111', email='mike@example.com', aud='authenticated', user_metadata={}, app_metadata={}, factors=S['factors'])
def login(aal):
    exp = int(time.time()) + 3600
    return dict(access_token=f"{enc(dict(alg='HS256', typ='JWT'))}.{enc(dict(sub=user()['id'], exp=exp, aal=aal, amr=[]))}.x", refresh_token='r', token_type='bearer', expires_in=3600, expires_at=exp, user=user())
def level(route):
    part = route.request.headers.get('authorization', '').split('.')
    return json.loads(base64.urlsafe_b64decode(part[1] + '==')).get('aal') if len(part) == 3 else None

def api(route):
    q = route.request; path = q.url.split('supabase.co')[1]; name = path.split('?')[0].split('/')[-1]; m = q.method
    if m == 'OPTIONS': return route.fulfill(status=200, headers=cors)
    sent = json.loads(q.post_data) if q.post_data and q.post_data[0] == '{' else {}
    def done(body, status=200): route.fulfill(status=status, headers=cors, content_type='application/json', body=json.dumps(body))
    if name in S['fail']: return done(*S['fail'][name])
    if '/auth/v1/' in path:
        if name == 'token': return done(login('aal1'))
        if name == 'factors' and m == 'POST':
            f = dict(id='f1', friendly_name=sent['friendly_name'], factor_type='totp', status='unverified', created_at=now(), updated_at=now()); S['factors'].append(f)
            return done(dict(id='f1', type='totp', friendly_name=sent['friendly_name'], totp=dict(qr_code='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><rect width="9" height="9" fill="#fff"/><path fill="#000" d="M1 1h3v3H1zM5 1h3v3H5zM1 5h3v3H1zM6 6h1v1H6z"/></svg>', secret='JBSWY3DPEHPK3PXP', uri='otpauth://x')))
        if name == 'challenge': return done(dict(id='c1', type='totp', expires_at=int(time.time()) + 300))
        if name == 'verify' and 'token_hash' in sent: return done(login('aal1'))
        if name == 'verify':
            if sent['code'] != '123456': return done(dict(code='mfa_verification_failed', error_code='mfa_verification_failed', msg='Invalid TOTP code entered'), 422)
            S['factors'][0]['status'] = 'verified'; S['lapsed'] = False; return done(login('aal2'))
        if name == 'f1' and m == 'DELETE': S['factors'].clear(); return done(dict(id='f1'))
        if name == 'logout': return route.fulfill(status=204, headers=cors)
        if name == 'user' and m == 'PUT':
            if S['need_code'] and level(route) != 'aal2': return done(dict(code='insufficient_aal', error_code='insufficient_aal', msg='AAL2 session is required to update email or password when MFA is enabled.'), 401)
            S['password'] = sent['password']
        return done(user())
    ok = S['admin'] and level(route) == 'aal2' and not S['lapsed']
    if name == 'report_error': S['reports'].append(sent); return route.fulfill(status=204, headers=cors)
    if name == 'my_admin': return done(dict(admin=S['admin'], verified=ok, **({} if S['billing'] is None else dict(billing=S['billing']))))
    if name.startswith('admin_') and not ok: return done(dict(code='42501', message='Only site admins can do that.'), 403)
    if name == 'admin_teams':
        hits = [t for t in S['teams'] if sent['search'].lower() in (t['name'] + t['owner_email']).lower()]
        return done([dict(t, total=len(hits)) for t in hits])
    if name == 'admin_team': return done(dict(people=[dict(id='owner0', name='Ann Price', email='ann@acme.example', joined_at=now(200), owner=True, banned=S['teams'][0]['owner_banned'], admin=False), dict(id='bob', name='Bob', email='bob@acme.example', joined_at=now(90), owner=False, banned=S['bob'], admin=False), dict(id='boss', name='Mike', email='mike@example.com', joined_at=now(80), owner=False, banned=False, admin=True)], tickets=214, files=31, invites=1, emails_today=12, current_period_end=now(-160), cancel_at_period_end=False))
    if name == 'admin_suspend':
        t = next(t for t in S['teams'] if t['id'] == sent['team']); t['suspended_at'] = now() if sent['suspend'] else None
        S['log'].insert(0, dict(admin_email='mike@example.com', action='Suspended a team' if sent['suspend'] else 'Lifted a suspension', about=t['name'], reason=sent['why'], created_at=now())); return route.fulfill(status=204, headers=cors)
    if name in ('admin_ban', 'admin_set_plan', 'admin-account'):
        S['sent'].append((name, sent))
        if name == 'admin_ban':
            if sent['person'] == 'bob': S['bob'] = sent['ban']
            else: next(t for t in S['teams'] if t['owner_id'] == sent['person'])['owner_banned'] = sent['ban']
        elif name == 'admin_set_plan': next(t for t in S['teams'] if t['id'] == sent['team']).update(plan=sent['new_plan'] or 'free', free_for_life=bool(sent['new_plan']))
        elif sent['action'] == 'delete': S['teams'] = [t for t in S['teams'] if t['owner_id'] != sent['person']]
        elif sent['action'] == 'free': next(t for t in S['teams'] if t['id'] == sent['team']).update(plan=sent['plan'], free_for_life=True, status='canceled')
        else: next(t for t in S['teams'] if t['id'] == sent['team']).update(ending=sent['plan'] == 'free')
        return done(dict(ok=True)) if name == 'admin-account' else route.fulfill(status=204, headers=cors)
    if name == 'admin_errors': return done(sorted(S['errors'], key=lambda e: e['fixed_at'] is not None))
    if name == 'admin_fix_error': next(e for e in S['errors'] if e['id'] == sent['report'])['fixed_at'] = now() if sent['fixed'] else None; return route.fulfill(status=204, headers=cors)
    if name == 'admin_messages':
        hits = [m for m in S['messages'] if sent['show_done'] or not m['done_at']]
        return done([dict(m, total=len(hits), waiting=sum(not x['done_at'] for x in S['messages'])) for m in hits[50 * sent['page']:][:50]])
    if name == 'admin_message_done': next(m for m in S['messages'] if m['id'] == sent['message'])['done_at'] = now() if sent['done'] else None; return route.fulfill(status=204, headers=cors)
    if name == 'admin_delete_message': S['messages'] = [m for m in S['messages'] if m['id'] != sent['message']]; return route.fulfill(status=204, headers=cors)
    if name == 'contact_topics': return done(S['topics'])
    if name == 'admin_set_topics':
        if not sent['topics']: return done(dict(code='P0001', message='Keep at least one choice.'), 400)
        S['topics'] = sent['topics']; return done(S['topics'])
    if name == 'admin_activity': return done(S['log'])
    if name == 'admin_numbers': return done(S['numbers'])
    if name == 'my_access': return done(dict(billing_enabled=False, team_id='t', team_name='Acme', owner_id=user()['id'], is_owner=True, plan='team20', seats=20, max_boards=50, can_add_board=not S['suspended'], status=None, suspended=S['suspended'], site_admin=S['site_admin'], banned=S['banned'], free_for_life=S['free']))
    if name == 'my_boards': return done([dict(id=BOARD, name='Work', created_at=now(9), last_activity=now(1), total=0, backlog=0, todo=0, doing=0, review=0, done=0, can_edit=not S['suspended'], can_delete=True, colour='blue', archived=0, columns=[])])
    done([])

with sync_playwright() as p:
    browser = p.chromium.launch(args=['--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1'])
    problems = []
    def opened(path='admin.html', **ctx):
        page = browser.new_context(**{'viewport': dict(width=1280, height=800), **ctx}).new_page(); page.set_default_timeout(8000)
        page.on('pageerror', lambda e: problems.append(str(e)))
        page.on('console', lambda m: problems.append(m.text) if 'Content Security Policy' in m.text else None)
        page.route('**/config.js', lambda r: r.fulfill(body='window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k",SUPPORT_EMAIL:"help@example.com"};', content_type='application/javascript'))
        page.route('https://abc.supabase.co/**', api); page.goto(URL + path); return page
    def until(test):
        for _ in range(320):
            if test(): return
            page.wait_for_timeout(25)
        raise AssertionError('timed out')
    def said(where, words): until(lambda: words in (page.text_content(where) or '') and page.is_visible(where))
    def sign_in(): page.fill('#email', 'mike@example.com'); page.fill('#password', 'password123'); page.click('#signin button')
    def code(c): page.fill('#code', c); page.click('#code-go')
    def look(name):
        if page.evaluate('document.documentElement.scrollWidth>innerWidth'): check(f'{name}: no sideways scroll', False)
        if SHOTS: page.screenshot(path=f'{SHOTS}/admin-{name}.png')

    reset(admin=False); page = opened(); page.wait_for_selector('#signin'); look('signin'); sign_in(); page.wait_for_selector('#denied')
    check('someone who is not an admin is turned away', 'mike@example.com' in page.inner_text('#denied') and not page.is_visible('#app') and not S['factors'])
    page.click('#gate-out'); page.wait_for_selector('#signin')

    reset(factors=[dict(id='f1', friendly_name='Kanbarn admin', factor_type='totp', status='unverified', created_at=now(), updated_at=now())]); sign_in(); page.wait_for_selector('#enrol')
    until(lambda: page.evaluate('document.querySelector("#qr").naturalWidth') > 0); look('setup')
    check('the first time, they set up an authenticator app', 'JBSWY3DPEHPK3PXP' in page.inner_text('#enrol') and len(S['factors']) == 1)
    code('12'); said('#gate-msg', '6 digits'); code('000000'); said('#gate-msg', "isn't right"); check('a wrong code is refused', not page.is_visible('#app'))
    code('123 456'); page.wait_for_selector('#teams tbody tr'); check('the right code opens the page', page.locator('#teams tbody tr').count() == 3 and page.evaluate('document.querySelector("#secret").textContent') == '')
    check('names are shown as plain text', '<img src=x' in page.inner_text('#teams') and page.locator('#teams img').count() == 0 and 'hacked' not in page.title())
    look('teams'); page.reload(); page.wait_for_selector('#teams tbody tr'); check('a reload stays signed in', True)
    page.fill('#search', 'acme'); page.keyboard.press('Enter'); said('#count', '1 team'); check('search', page.locator('#teams tbody tr').count() == 1)
    page.click('#teams .link'); page.wait_for_selector('#tdlg[open]'); look('team'); text = page.inner_text('#tdlg')
    check('a team shows its people and size', 'Ann Price (owner)' in text and 'bob@acme.example' in text and '214' in text and 'Up to 8 people, paid' in text and 'cancel it in Stripe' in text)
    page.click('#t-go'); said('#t-msg', 'Give a reason'); check('suspending needs a reason', S['teams'][0]['suspended_at'] is None)
    page.fill('#t-why', 'Sending spam'); page.click('#t-go'); said('#notice', 'Acme Design is suspended'); check('suspended teams are marked', 'Suspended' in page.inner_text('#teams'))
    page.click('#teams .link'); page.wait_for_selector('#tdlg[open]'); page.click('#t-go'); said('#notice', 'can make changes again'); check('a suspension can be lifted', S['teams'][0]['suspended_at'] is None)
    page.click('[data-tab=numbers]'); page.wait_for_selector('#weeks tbody tr'); look('numbers'); row = lambda n: page.locator('#weeks tbody tr').nth(n).locator('td').all_inner_texts()[1:]
    check('numbers: totals, and a row for each week', '1,234' in page.inner_text('#totals') and page.locator('#totals dt').count() == 5 and page.locator('#weeks tbody tr').count() == 12)
    check('numbers: nought and too early to tell look different', row(0) == ['30', '12', '0', 'Too soon', 'Too soon'] and row(6) == ['24', '6', '9', '6', '0'])
    S['numbers'] = dict(signups=0, teams=0, used=0, active_week=0, active_month=0, weeks=[]); page.reload(); said('#weeks', 'Nobody has signed up yet'); check('numbers: an empty site says so', True)
    S['fail']['admin_numbers'] = (dict(code='PGRST202', message='missing'), 404); page.reload(); said('#notice', '029_numbers.sql'); check('numbers: says which script is missing', '012_admin' not in page.inner_text('#notice')); S['fail'].clear()
    page.click('[data-tab=errors]'); page.wait_for_selector('#errors tbody tr'); said('[data-tab=errors]', 'Errors (2)'); look('errors')
    page.click('#errors tbody button >> nth=0'); said('#notice', 'Marked as fixed'); check('a fixed error leaves the list', page.locator('#errors tbody tr').count() == 1 and page.inner_text('[data-tab=errors]') == 'Errors (1)')
    page.check('#show-fixed'); check('and can be shown again', page.locator('#errors tbody tr').count() == 2 and 'Reopen' in page.inner_text('#errors')); page.uncheck('#show-fixed')
    page.click('#errors tbody button'); said('#errors', 'Nothing to fix')
    page.click('[data-tab=activity]'); page.wait_for_selector('#activity tbody tr'); check('activity says what, why and who', all(w in page.inner_text('#activity') for w in ['Suspended a team', 'Sending spam', 'mike@example.com'])); look('activity')
    S['fail']['admin_teams'] = (dict(code='PGRST202', message='missing'), 404); page.click('[data-tab=teams]'); said('#notice', '012_admin.sql'); check('says if the database script is missing', True); S['fail'].clear()
    S['lapsed'] = True; page.click('[data-tab=errors]'); page.wait_for_selector('#code-form'); check('a lapsed second step asks for a code, not a new app', not page.is_visible('#enrol') and not page.is_visible('#app'))
    look('code'); code('123456'); page.wait_for_selector('#app:not([hidden])')
    page.click('#signout'); page.wait_for_selector('#signin'); check('signing out clears the page', page.evaluate('document.querySelector("#teams").childElementCount+document.querySelector("#activity").childElementCount+document.querySelector("#weeks").childElementCount+document.querySelector("#totals").childElementCount') == 0)

    # messages from the contact page, and its choices
    reset(messages=letters(), topics=['A question', 'An idea']); page = opened('admin.html#/messages'); page.wait_for_selector('#signin'); sign_in(); page.wait_for_selector('#enrol'); code('123456'); page.wait_for_selector('#messages tbody tr'); look('messages'); rows = page.locator('#messages tbody tr')
    check('messages: who, what about and when, as plain text', rows.count() == 2 and '<b>Ann</b> Price' in rows.nth(0).inner_text() and 'An idea' in rows.nth(0).inner_text() and page.locator('#messages img, #messages b').count() == 0 and page.inner_text('[data-tab=messages]') == 'Messages (2)')
    check('messages: one that was not emailed says so', 'Not emailed' in rows.nth(1).inner_text() and 'Not emailed' not in rows.nth(0).inner_text() and 'No choice made' in rows.nth(1).inner_text())
    page.click('#messages .link >> nth=0'); page.wait_for_selector('#mdlg[open]'); look('message')
    check('messages: opens in full, with a reply to the right address', 'First line\nSecond line <img src=x>' in page.inner_text('#m-body') and page.get_attribute('#m-reply', 'href') == 'mailto:ann%2Bx%26y@acme.example?subject=Your%20message%20to%20Kanbarn%3A%20An%20idea')
    page.click('#m-done'); said('#notice', 'dealt with'); check('messages: one dealt with leaves the list', rows.count() == 1 and page.inner_text('[data-tab=messages]') == 'Messages (1)')
    page.check('#show-done'); until(lambda: rows.count() == 2); page.click('#messages .link >> nth=0'); page.wait_for_selector('#mdlg[open]'); page.click('#m-done'); said('#notice', 'reopened'); check('messages: and can be reopened', S['messages'][0]['done_at'] is None)
    page.click('#messages .link >> nth=0'); page.wait_for_selector('#mdlg[open]'); page.click('#m-delete'); said('#m-msg', "can't be undone"); before = len(S['messages']); page.click('#m-delete'); said('#notice', 'Message deleted'); check('messages: deleting asks first', before == 2 and len(S['messages']) == 1 and rows.count() == 1)
    S['messages'] = letters(51); page.reload(); until(lambda: rows.count() == 50); page.click('#m-next'); until(lambda: rows.count() == 1); page.click('#messages .link'); page.click('#m-done'); until(lambda: rows.count() == 50); check('messages: 50 at a time, and back a page when the last one goes', not page.is_visible('#m-prev') and not page.is_visible('#m-next'))
    S['messages'] = []; page.reload(); said('#messages', 'No messages waiting'); check('messages: none says so', page.inner_text('[data-tab=messages]') == 'Messages')
    page.click('[data-tab=settings]'); until(lambda: page.input_value('#topics') == 'A question\nAn idea'); page.fill('#topics', ' A bug \n\nAn idea'); look('settings')
    page.click('[data-tab=teams]'); page.wait_for_selector('#teams tbody tr'); page.click('[data-tab=settings]'); page.wait_for_timeout(200); check('settings: changes not saved yet are kept when looking elsewhere', page.input_value('#topics') == ' A bug \n\nAn idea' and S['topics'][0] == 'A question')
    page.click('#topics-save'); said('#topics-msg', 'Saved'); check('settings: the choices can be changed', S['topics'] == ['A bug', 'An idea'] and page.input_value('#topics') == 'A bug\nAn idea')
    page.fill('#topics', ''); page.click('#topics-save'); said('#topics-msg', 'at least one'); check('settings: a problem is explained', S['topics'] == ['A bug', 'An idea'])
    for name, tab in (('admin_messages', 'messages'), ('contact_topics', 'settings')): S['fail'][name] = (dict(code='PGRST202', message='missing'), 404); page.goto(URL + 'admin.html#/' + tab); page.reload(); said('#notice', '031_contact.sql'); check(f'{tab}: says which script is missing', '012_admin' not in page.inner_text('#notice'))
    check('settings: nothing can be saved over choices that did not load', page.is_disabled('#topics-save'))
    S['fail'].clear(); S['messages'] = letters(); page.goto(URL + 'admin.html#/messages'); page.reload(); page.wait_for_selector('#messages tbody tr'); page.click('#messages .link >> nth=0'); page.wait_for_selector('#mdlg[open]'); S['lapsed'] = True; page.click('#m-done'); page.wait_for_selector('#code-form:not([hidden])'); check('messages: a lapsed second step asks for a code', not page.is_visible('#mdlg'))
    page.click('#gate-out'); page.wait_for_selector('#signin'); check('messages: signing out clears them', page.evaluate('document.querySelector("#messages").childElementCount') == 0 and page.text_content('#m-body') == '' and page.input_value('#topics') == '')

    # the three dots next to a person
    reset(); page = opened(); page.wait_for_selector('#signin'); sign_in(); page.wait_for_selector('#enrol'); code('123456'); page.wait_for_selector('#teams tbody tr')
    def menu(where, n=0): page.locator(where + ' .dots').nth(n).click(); page.wait_for_selector('#p-menu:popover-open'); return page.locator('#p-menu button').all_inner_texts()
    def pick(what): page.click(f'#p-menu [data-do={what}]'); page.wait_for_selector('#pdlg[open]'); return page.inner_text('#p-form')
    def go(why='Because', email=None):
        if email: page.fill('#p-email', email)
        page.fill('#p-why', why); page.click('#p-go')
    items = menu('#teams'); look('menu'); check('an owner has all four choices', items == ['Make free for life', 'Downgrade plan', 'Ban account', 'Delete account'])
    page.locator('#teams .dots').nth(1).dispatch_event('click'); page.wait_for_selector('#p-menu:popover-open'); check('other dots move the menu, and a team on the free plan has nothing to downgrade', page.is_disabled('#p-menu [data-do=downgrade]') and page.is_enabled('#p-menu [data-do=free]'))
    page.locator('#teams .dots').nth(1).click(); page.wait_for_timeout(150); check('the same dots close it', not page.is_visible('#p-menu'))
    menu('#teams', 1); text = pick('free'); check('free for life offers every size that fits', page.locator('#p-size option').count() == 4 and 'Stripe' not in text); go(''); said('#p-msg', 'Give a reason'); page.select_option('#p-size', 'team8'); go(); said('#notice', 'is free for life')
    check('a team that is not paying is changed in the database alone', S['sent'] == [('admin_set_plan', dict(team=S['teams'][1]['id'], new_plan='team8', why='Because'))] and 'Free for life' in page.inner_text('#teams')); S['sent'].clear()
    menu('#teams', 1); pick('downgrade'); go(); said('#notice', 'downgraded'); check('and can be put back', S['sent'][0][1]['new_plan'] is None and not S['teams'][1]['free_for_life']); S['sent'].clear()
    menu('#teams'); text = pick('downgrade'); check('a paying team can drop to a size that still fits, or free later', page.locator('#p-size option').all_inner_texts() == ["Free plan, when the year they've paid for ends"] and 'Nothing is refunded' in text); go(); said('#notice', 'downgraded')
    check('through Stripe', S['sent'][0] == ('admin-account', dict(action='downgrade', team=S['teams'][0]['id'], plan='free', why='Because')) and 'Paid, not renewing' in page.inner_text('#teams')); S['sent'].clear()
    menu('#teams'); text = pick('free'); look('free'); check('free for life warns that the Stripe plan ends', 'cancelled straight away' in text and page.locator('#p-size').input_value() == 'team8'); page.click('#p-close')
    page.click('#teams .link >> nth=0'); page.wait_for_selector('#tdlg[open]'); items = menu('#t-people', 1); look('member-menu'); check('a member can only be banned or deleted', items == ['Ban account', 'Delete account'] and "owner's menu" in page.inner_text('#p-menu'))
    pick('ban'); look('ban'); go('Abuse'); said('#notice', 'Bob is banned'); check('banning', S['sent'] == [('admin_ban', dict(person='bob', ban=True, why='Abuse'))]); S['sent'].clear()
    page.click('#teams .link >> nth=0'); page.wait_for_selector('#tdlg[open]'); check('a banned person is marked', 'Banned' in page.inner_text('#t-people')); items = menu('#t-people', 1); pick('unban'); page.click('#p-go'); said('#notice', 'Bob can log in again'); check('and the ban can be lifted', items[0] == 'Lift ban' and S['bob'] is False); S['sent'].clear()
    page.click('#teams .link >> nth=0'); page.wait_for_selector('#tdlg[open]'); menu('#t-people', 2); check('a site admin cannot be banned or deleted', page.is_disabled('#p-menu [data-do=ban]') and page.is_disabled('#p-menu [data-do=delete]')); page.keyboard.press('Escape'); page.wait_for_timeout(100)
    check('Escape closes the menu before the team', page.is_visible('#tdlg')); page.click('#t-close')
    menu('#teams'); text = pick('delete'); look('delete'); check('deleting an owner says what goes', all(w in text for w in ['Acme Design, with 6 boards', '3 other people lose', 'Stripe plan is cancelled', "can't be undone"]))
    go('Asked to', 'bob@acme.example'); said('#p-msg', "isn't the account's email"); check('and needs their email address typed', not S['sent'])
    S['fail']['admin-account'] = (dict(error='Try later.'), 500); go('Asked to', 'ann@acme.example'); said('#p-msg', 'Try later.'); S['fail'].clear(); check('a problem is shown and nothing is lost', page.input_value('#p-why') == 'Asked to')
    page.route('**/functions/v1/admin-account', lambda r: r.abort()); page.click('#p-go'); said('#p-msg', "Check it's deployed"); page.unroute('**/functions/v1/admin-account')
    page.click('#p-go'); said('#notice', "Ann Price's account is deleted"); check('deleting', S['sent'] == [('admin-account', dict(action='delete', person='owner0', email='ann@acme.example', why='Asked to'))] and page.locator('#teams tbody tr').count() == 2)
    S['lapsed'] = True; menu('#teams'); pick('ban'); go(); page.wait_for_selector('#code-form:not([hidden])'); check('a lapsed second step asks for a code here too', not page.is_visible('#pdlg'))
    reset(billing=None); S['teams'] = [{k: v for k, v in t.items() if not k.startswith('owner_') or k in ('owner_name', 'owner_email')} for t in S['teams']]; page = opened(); page.wait_for_selector('#signin'); sign_in(); page.wait_for_selector('#enrol'); code('123456'); said('#notice', '013_manage_accounts.sql'); check('says if the newer script is missing', page.locator('.dots').count() == 0)

    for name, ctx in (('phone', dict(viewport=dict(width=390, height=844))), ('phonedark', dict(viewport=dict(width=390, height=844), color_scheme='dark')), ('dark', dict(color_scheme='dark'))):
        reset(); page = opened(**ctx); page.wait_for_selector('#signin'); sign_in(); page.wait_for_selector('#enrol'); look(name + '-setup'); code('123456'); page.wait_for_selector('#teams tbody tr'); look(name + '-teams')
        page.click('#teams .link'); page.wait_for_selector('#tdlg[open]'); look(name + '-team'); menu('#t-people', 1); look(name + '-menu'); pick('delete'); look(name + '-delete'); page.click('#p-close'); page.click('#t-close'); menu('#teams', 1); look(name + '-ownermenu'); page.keyboard.press('Escape'); page.click('[data-tab=errors]'); page.wait_for_selector('#errors tbody tr'); look(name + '-errors'); page.click('[data-tab=numbers]'); page.wait_for_selector('#weeks tbody tr'); look(name + '-numbers'); page.click('[data-tab=messages]'); page.wait_for_selector('#messages tbody tr'); look(name + '-messages'); page.click('#messages .link >> nth=0'); page.wait_for_selector('#mdlg[open]'); look(name + '-message'); page.click('#m-close'); page.click('[data-tab=settings]'); page.wait_for_selector('#topics:enabled'); look(name + '-settings')

    # the main website
    def main(path='#/login'):
        pg = opened(path); pg.wait_for_selector('#auth:not([hidden])'); pg.fill('#email', 'mike@example.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('.bcard'); return pg
    reset(site_admin=True); page = main(); page.goto(URL + '#/account/profile'); page.wait_for_selector('#to-admin'); check('admins get a link from their account', True); look('link')
    reset(); page = main(); page.goto(URL + '#/account/profile'); page.wait_for_selector('#tabs'); check('nobody else does', not page.is_visible('#to-admin') and not S['reports'])
    S['fail']['tickets'] = (dict(code='XX000', message='Something broke'), 500); page.goto(URL + '#/b/' + BOARD); said('#notice', 'problem on our side'); until(lambda: S['reports'])
    r = S['reports'][0]; check('a server error is reported, without IDs', r['what'] == '500 XX000 Something broke' and r['place'] == 'rest: GET tickets' and 'Chrome' in r['browser'] and BOARD not in json.dumps(S['reports']))
    S['fail'].clear(); n = len(S['reports'])
    page.route('**/broken.js*', lambda r: r.fulfill(body='null.title', content_type='application/javascript'))
    page.evaluate("""for (let i = 0; i < 3; i++) { const s = document.createElement('script'); s.src = 'broken.js?' + i; document.body.append(s); }"""); until(lambda: len(S['reports']) > n); page.wait_for_timeout(300)
    check('a fault in our own code is reported once', len(S['reports']) == n + 1 and "reading 'title'" in S['reports'][-1]['what'] and S['reports'][-1]['place'].startswith('broken.js:1') and S['reports'][-1]['page'] == 'board'); problems[:] = [x for x in problems if "reading 'title'" not in x]
    page.evaluate("dispatchEvent(new ErrorEvent('error', { message: 'from an extension', filename: 'chrome-extension://x/y.js', lineno: 1, colno: 1 }))"); page.wait_for_timeout(200); check('faults in browser extensions are not', len(S['reports']) == n + 1)
    reset(fail=dict(token=(dict(code='invalid_credentials', error_code='invalid_credentials', msg='Invalid login credentials'), 400))); page = opened('#/login'); page.wait_for_selector('#auth:not([hidden])'); page.fill('#email', 'a@x.com'); page.fill('#password', 'wrongpass1'); page.click('#auth-submit'); said('#auth-msg', "don't match"); check('a wrong password is not an error report', not S['reports'])
    reset(suspended=True); page = main(); check('a suspended team is told, and who to ask', 'has been suspended' in page.inner_text('#banner') and 'help@example.com' in page.inner_text('#banner') and not page.is_visible('#subscribe')); look('suspended')
    reset(free=True); page = main(); page.goto(URL + '#/account/plan'); said('#plan', 'Free for life'); check('a free-for-life team sees so, with nothing to pay', not page.is_visible('#subscribe'))
    reset(banned=True); page = opened('#/login'); page.wait_for_selector('#auth:not([hidden])'); page.fill('#email', 'mike@example.com'); page.fill('#password', 'password123'); page.click('#auth-submit'); said('#auth-msg', 'has been banned'); check('a banned person is signed out and told', not page.is_visible('.bcard') and 'help@example.com' in page.inner_text('#auth-msg'))
    reset(fail=dict(token=(dict(code='user_banned', error_code='user_banned', msg='User is banned'), 400))); page = opened('#/login'); page.wait_for_selector('#auth:not([hidden])'); page.fill('#email', 'a@x.com'); page.fill('#password', 'password123'); page.click('#auth-submit'); said('#auth-msg', 'has been banned'); check('and told why when they try to sign in', True)
    reset(need_code=True, factors=[dict(id='f1', friendly_name='x', factor_type='totp', status='verified', created_at=now(), updated_at=now())])
    page = opened('#/link/reset/abcdef0123456789abcdef'); page.click('#link-go'); page.wait_for_selector('#newpw-form:not([hidden])')
    page.fill('#newpw', 'newpassword1'); page.click('#newpw-form button'); page.wait_for_selector('#newpw-code'); said('#newpw-msg', '6-digit code'); page.fill('#newpw-code', '123456'); page.click('#newpw-form button'); page.wait_for_selector('.bcard')
    check('an admin resetting their password is asked for their code', S['password'] == 'newpassword1')
    check('no errors on any page', not problems)
    if problems: print(problems)
    browser.close()
sys.exit(1 if failed else 0)
