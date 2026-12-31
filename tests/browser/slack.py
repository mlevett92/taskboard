"""Tests the Slack box on the Team tab, coming back from Slack, and when updates are sent,
with a stand-in for Supabase (fake-supabase.js) and the site's security rules on.
    python3 tests/browser/slack.py
Set SHOTS to a folder to save pictures of each screen.
"""
import functools, http.server, os, re, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
CSP = [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0]
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', CSP)   # these tests use a made-up project
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k",SUPPORT_EMAIL:"hi@example.com"};'
SHOTS = os.environ.get('SHOTS')
failed, errors = [], []
def check(name, ok):
    print('PASS' if ok else 'FAIL', name)
    if not ok: failed.append(name)
class Site(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def end_headers(self): self.send_header('Content-Security-Policy', CSP); super().end_headers()
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(Site, directory=ROOT))
threading.Thread(target=server.serve_forever, daemon=True).start()
URL = f'http://127.0.0.1:{server.server_port}/'

SEED = '''__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.persist=true;
const as=e=>{__fake.session={user:{id:"u:"+e,email:e,user_metadata:{}}}};as("a@x.com");
__fake.boards=[{id:"00000000-0000-4000-8000-000000000001",name:"Work",colour:"grey",created_by:"u:a@x.com",ticket_counter:3,created_at:"2026-01-01T00:00:00Z",updated_at:"2026-01-01T00:00:00Z"}];
__fake.tickets=[1,2,3].map(n=>({id:"t"+n,num:n,board_id:__fake.boards[0].id,title:"Job "+n,description:"",status:"todo",priority:"Low",assignee:"",assignee_id:null,due_date:null,created_at:"2026-01-01T00:00:00Z",updated_at:"2026-01-01T00:00:00Z"}));
'''
ON = '__fake.slack={connected:true,channel:"#general",workspace:"Acme HQ",problem:null,settings_url:"https://acme.slack.com/services/B1",assigned:true,comment:true,done:true,new:false};'
BOARD = '#/b/00000000-0000-4000-8000-000000000001'
def until(pg, js):   # wait_for_function needs eval, which the site's CSP blocks
    for _ in range(240):
        try:
            if pg.evaluate(js): return
        except Exception as e:
            if 'context was destroyed' not in str(e): raise
        pg.wait_for_timeout(25)
    raise AssertionError('timed out waiting for ' + js)

with sync_playwright() as p:
    browser = p.chromium.launch()
    def page(extra='', at='#/account/team', **options):
        ctx = browser.new_context(viewport=options.pop('size', {'width': 1280, 'height': 900}), **options); pg = ctx.new_page()
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + extra, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        pg.route('**/__slack', lambda r: r.fulfill(body='<h1>slack</h1>', content_type='text/html'))
        pg.goto(URL + at); return pg
    box = lambda pg: pg.inner_text('#slack')
    msg = lambda pg, words: until(pg, f'document.querySelector("#slack-msg").textContent.includes({words!r})')
    sent = lambda pg: pg.evaluate('__fake.calls.filter(c=>c[0]=="fn"&&c[1]=="notify").length')
    def shot(pg, name):
        if SHOTS: pg.screenshot(path=f'{SHOTS}/slack-{name}.png', full_page=True)

    # connecting
    pg = page(); pg.wait_for_selector('#slack-add:visible')
    check('owner is offered Slack, and told who can see updates', 'Anyone in the channel can see them' in box(pg) and 'not what comments say' in box(pg) and not pg.is_visible('#slack-events') and not pg.is_visible('#slack-stop')); shot(pg, 'off')
    pg.click('#slack-add'); pg.wait_for_url('**/__slack'); check('the button goes to Slack', pg.inner_text('h1') == 'slack')
    pg.goto(URL + '?code=abc&state=slack-good'); msg(pg, 'Slack is connected. Updates will go to #general')
    check('coming back connects it, on the Team tab', pg.is_visible('#slack-events') and pg.evaluate('__fake.calls.some(c=>c[1]=="slack-connect"&&c[2].action=="finish"&&c[2].code=="abc")'))
    check('and the code is taken out of the address', pg.url == URL + '#/account/team'); shot(pg, 'connected')
    pg.context.close()
    pg = page(at='?error=access_denied&state=slack-good'); msg(pg, "Slack wasn't connected"); check('changing your mind in Slack is fine', pg.is_visible('#slack-add') and pg.url.endswith('/#/account/team')); pg.context.close()
    pg = page(at='?code=abc&state=slack-stale'); msg(pg, 'took too long'); check('an old or borrowed code is refused', pg.is_visible('#slack-add')); pg.context.close()
    pg = page(at='?code=abc&state=other'); pg.wait_for_selector('#home:visible'); check("a code that isn't from Slack is ignored", not pg.evaluate('__fake.calls.some(c=>c[1]=="slack-connect")')); pg.context.close()
    pg = page('__fake.session=null;', at='?code=abc&state=slack-good'); pg.wait_for_selector('#auth:visible'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); msg(pg, 'Slack is connected'); check('logged out meanwhile: it finishes after logging in', pg.is_visible('#slack-events'))
    pg.click('#account-link'); pg.click('#signout'); pg.wait_for_selector('#welcome:visible'); check('logging out leaves nothing about Slack behind', '#general' not in pg.evaluate('document.body.textContent')); pg.context.close()
    pg = page('if(!sessionStorage.getItem("fake")){__fake.slackTeam="z";__fake.more=[{id:"z",team:{name:"Zebra",owner:"u:a@x.com"},members:[{user_id:"u:a@x.com",name:"Ann",email:"a@x.com",colour:"green"}]}];}', at='?code=abc&state=slack-good')
    until(pg, 'document.querySelector("#notice").textContent.includes("Slack is connected")'); check('another team was open: goes to the one that was connected', pg.inner_text('#team-name') == 'Zebra'); pg.wait_for_selector('#slack-events:visible'); pg.context.close()
    pg = page('__fake.slackError="Slack isn\\u0027t set up on this site yet.";'); pg.click('#slack-add'); msg(pg, "isn't set up"); check('a problem starting is shown, and can be tried again', pg.is_enabled('#slack-add')); pg.context.close()

    # settings
    pg = page(ON); pg.wait_for_selector('#slack-events:visible'); ticks = lambda: pg.evaluate('[...document.querySelectorAll("#slack-events input")].map(x=>x.checked)')
    check('shows the channel and choices', '#general in Acme HQ' in box(pg) and ticks() == [True, True, True, False] and not pg.is_visible('#slack-add'))
    pg.click('#slack-events label:has([data-event=new])'); msg(pg, 'Saved'); check('a choice saves straight away', pg.evaluate('__fake.slack.new') is True and ticks() == [True] * 4)
    pg.evaluate('__fake.noSlack=true'); pg.click('#slack-events label:has([data-event=done])'); msg(pg, "isn't connected any more"); until(pg, 'document.querySelector("[data-event=done]").checked'); check("one that can't be saved is put back", ticks() == [True] * 4); pg.evaluate('__fake.noSlack=false')
    pg.click('#slack-test'); msg(pg, 'Check #general in Slack'); check('test message', pg.is_enabled('#slack-test'))
    pg.evaluate('__fake.slack.channel="#moved";__fake.ping()'); until(pg, 'document.querySelector("#slack-text").textContent.includes("#moved")'); check('changes show up live', True)
    pg.click('#slack-stop'); n = pg.evaluate('__fake.asked.my_slack'); pg.evaluate('__fake.ping()'); until(pg, f'__fake.asked.my_slack>{n}'); pg.wait_for_timeout(100); check("disconnecting asks first, and a live update doesn't undo that", 'Confirm' in pg.inner_text('#slack-stop') and pg.evaluate('!!__fake.slack')); pg.click('#slack-stop'); msg(pg, 'Slack is disconnected')
    check('disconnects, and links to where to remove the app', pg.is_visible('#slack-add') and pg.get_attribute('#slack-msg a', 'href') == 'https://acme.slack.com/services/B1' and pg.evaluate('document.activeElement.id') == 'slack-title'); shot(pg, 'disconnected'); pg.context.close()
    pg = page(ON + '__fake.slackGone="removed";'); pg.click('#slack-test'); msg(pg, "couldn't be sent"); check('a removed app: says why, and offers to reconnect', 'Kanbarn was removed from Slack' in box(pg) and pg.inner_text('#slack-add') == 'Reconnect Slack' and pg.is_visible('#slack-stop')); shot(pg, 'stopped'); pg.context.close()
    pg = page(ON + '__fake.addMember("b@x.com","Bo");as("b@x.com");'); until(pg, '!document.querySelector("#slack").hidden'); check('members see where updates go, and no buttons', '#general in Acme HQ' in box(pg) and pg.locator('#slack button:visible, #slack input:visible').count() == 0); pg.context.close()
    pg = page('__fake.addMember("b@x.com","Bo");as("b@x.com");'); pg.wait_for_selector('#member-of:visible'); pg.wait_for_timeout(300); check("members don't see it when it's off", not pg.is_visible('#slack')); pg.context.close()
    for name, size, scheme in [('phone', {'width': 390, 'height': 844}, 'light'), ('dark', {'width': 1280, 'height': 900}, 'dark'), ('small', {'width': 320, 'height': 700}, 'dark')]:
        pg = page(ON, size=size, color_scheme=scheme); pg.wait_for_selector('#slack-events:visible'); check(f'fits on {name}', pg.evaluate('document.documentElement.scrollWidth<=innerWidth') and pg.evaluate('Math.min(...[...document.querySelectorAll("#slack .check")].map(l=>l.offsetHeight))') >= 44); shot(pg, name); pg.context.close()

    # when updates are sent, by someone on their own
    def board(extra): pg = page(extra, at=BOARD); pg.wait_for_selector('.card'); return pg
    def later(pg, n): until(pg, f'__fake.calls.filter(c=>c[1]=="notify").length>={n}'); return sent(pg)
    pg = board(ON); pg.click('.card .title >> nth=0'); pg.select_option('#status', label='Done'); pg.click('#save'); check('moving to Done sends an update', later(pg, 1) == 1)
    pg.click('#new'); pg.fill('#title', 'Fresh'); pg.click('#save'); check('so does adding a ticket', later(pg, 2) == 2)
    pg.click('.card:has-text("Fresh") .title'); pg.select_option('#assignee', 'u:a@x.com'); pg.click('#save'); check('and taking one', later(pg, 3) == 3)
    for title in ('Job 2', 'Job 3'): pg.locator(f'.card:has-text("{title}") input[type=checkbox]').check()
    pg.select_option('#pick-to',label='Done'); pg.click('#picked button.primary') if pg.locator('#picked button.primary').count() else None
    until(pg, '__fake.tickets.filter(t=>t.status=="done").length==3'); check('moving several to Done sends one', later(pg, 4) == 4)
    pg.click('.card:has-text("Fresh") .title'); pg.fill('#title', 'Fresher'); pg.click('#save'); pg.wait_for_timeout(2300); check('other changes send nothing', sent(pg) == 4); pg.context.close()
    pg = board(''); pg.click('.card .title >> nth=0'); pg.select_option('#status', label='Done'); pg.click('#save'); pg.wait_for_timeout(2300); check('without Slack nothing is sent', sent(pg) == 0); pg.context.close()
    pg = board('__fake.addMember("b@x.com","Bo");'); pg.click('.card .title >> nth=0'); pg.select_option('#status', label='Done'); pg.click('#save'); check('without Slack, finishing a ticket in a team asks for its email', later(pg, 1) == 1)
    pg.locator('.card:has-text("Job 2") input[type=checkbox]').check(); pg.select_option('#pick-to', label='Done'); pg.click('#picked button.primary') if pg.locator('#picked button.primary').count() else None
    check('so does moving ticked ones', later(pg, 2) == 2); pg.click('#new'); pg.fill('#title', 'Fresh'); pg.click('#save'); pg.wait_for_timeout(2300); check('but adding one sends nothing', sent(pg) == 2); pg.context.close()
    browser.close()
check('no errors on any page', not errors)
if errors: print(errors)
sys.exit(1 if failed else 0)
