"""Tickets by email: the board's switches, its address, and who an emailed ticket is from.
Needs playwright, like e2e.py. Run: python3 tests/browser/email_in.py"""
import functools, http.server, os, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k",TICKETS_EMAIL:"board@x.test"};'
ID = '00000000-0000-4000-8000-0000000000'
SEED = '''__fake.n=100;__fake.users["a@x.com"]=__fake.users["b@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
{const at=new Date(Date.now()-864e5).toISOString(),b=(id,name,to)=>({id:"%s"+id,name,code:name.slice(0,2).toUpperCase(),colour:"teal",created_by:"u:b@x.com",private_to:to||null,ticket_counter:1,created_at:at,updated_at:at});
__fake.boards=[b("aa","Maintenance"),b("bb","Plans","u:b@x.com")];
__fake.tickets=[["t1","Broken sink","It drips","Sam <b>Jones</b> (sam@shop.com, not verified)"],["t2","Old one","No maker"]].map(([id,title,description,emailed_by=null],i)=>({emailed_by,id,board_id:"%saa",num:i+1,title,description,status:"todo",priority:"Medium",assignee:"",assignee_id:null,due_date:null,label_ids:[],created_by:null,created_at:at,updated_at:at}));}''' % (ID, ID)

results, errors = [], []
def check(name, ok): results.append(bool(ok)); print(('PASS ' if ok else 'FAIL ') + name)
def until(pg, js):
    for _ in range(200):
        if pg.evaluate(js): return
        pg.wait_for_timeout(25)
    raise AssertionError('timed out waiting for ' + js)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(who, board='aa', cfg=CFG, **ctx):
        pg = browser.new_context(**{'viewport': {'width': 1280, 'height': 860}, **ctx}).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=cfg, content_type='application/javascript'))
        pg.goto(U + '#/b/' + ID + board); pg.fill('#email', who); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#board-view:visible')
        return pg
    def settings(pg): pg.click('#board-settings'); pg.click('#bemail'); until(pg, '!document.querySelector("#mail-on").disabled')
    mail = lambda pg: pg.evaluate('(__fake.mail||{})["%saa"]||null' % ID)
    said = lambda pg, words: until(pg, 'document.querySelector("#mail-msg").textContent.includes(%r)' % words)

    pg = start('b@x.com'); settings(pg)
    check('off to begin with, and opening it changes nothing', not pg.is_checked('#mail-on') and not pg.is_visible('#mail-more') and mail(pg) is None)
    pg.screenshot(path='shot-mail-off.png'); pg.check('#mail-on'); said(pg, 'now become tickets'); addr = pg.input_value('#mail-addr')
    check('on: the board has its own address', addr == 'board+ma-%s@x.test' % mail(pg)['key'] and mail(pg)['on'])
    check('on: for the team only until someone says so', not pg.is_checked('#mail-any') and mail(pg)['anyone'] is False and 'Only people in Acme can send to it' in pg.inner_text('#mail-hint'))
    pg.check('#mail-any'); said(pg, 'Anyone can now'); check('anyone: saved, and says what it means', mail(pg)['anyone'] is True and 'spam' in pg.inner_text('#mail-hint') and pg.input_value('#mail-addr') == addr)
    pg.screenshot(path='shot-mail-any.png')
    pg.evaluate('Object.defineProperty(navigator,"clipboard",{configurable:true,value:{writeText:async t=>{window.copied=t}}})'); pg.click('#mail-copy'); said(pg, 'Copied'); check('copy: the whole address', pg.evaluate('copied') == addr)
    pg.evaluate('navigator.clipboard.writeText=async()=>{throw new Error("no")};0'); pg.click('#mail-copy'); said(pg, 'copy it yourself'); check('copy: if the browser says no, it\'s selected instead', pg.evaluate('getSelection().toString()||document.activeElement.value.slice(document.activeElement.selectionStart,document.activeElement.selectionEnd)') == addr)
    pg.click('#mail-new'); check('a new address: asks first', 'Confirm' in pg.inner_text('#mail-new') and pg.input_value('#mail-addr') == addr)
    pg.click('#mail-close'); settings(pg); check('a new address: closing the window forgets the first click', pg.inner_text('#mail-new') == 'Get a new address')
    pg.click('#mail-new'); pg.click('#mail-new'); said(pg, 'stopped working'); fresh = pg.input_value('#mail-addr'); check('a new address: changed, and the switches stay', fresh != addr and mail(pg)['anyone'] and mail(pg)['on'])
    pg.uncheck('#mail-on'); said(pg, 'turned away'); check('off again: the address goes from the page', not pg.is_visible('#mail-more')); pg.check('#mail-on'); said(pg, 'now become'); check('and comes back the same', pg.input_value('#mail-addr') == fresh and pg.is_checked('#mail-any'))
    pg.evaluate('Object.assign(__fake.mail["%saa"],{refused_at:new Date().toISOString(),refused_why:"We couldn\'t be sure who sent it."})' % ID); pg.click('#mail-close'); settings(pg); check('says why the last one was turned away', "turned away was" in pg.inner_text('#mail-no') and "sure who sent it" in pg.inner_text('#mail-no'))
    pg.evaluate('__fake.fail={message:"no"}'); pg.click('#mail-any'); until(pg, 'document.querySelector("#mail-msg").classList.contains("bad")||/saved/.test(document.querySelector("#mail-msg").textContent)'); pg.evaluate('__fake.fail=null')
    check('a change that isn\'t saved goes back', pg.is_checked('#mail-any') and mail(pg)['anyone'] is True); errors.clear(); pg.click('#mail-close')
    check('card: says who emailed it, as plain text, with the address on pointing', pg.locator('.card .mailed').all_inner_texts() == ['Emailed by Sam <b>Jones</b>'] and pg.get_attribute('.card .mailed', 'title') == 'Emailed by Sam <b>Jones</b> (sam@shop.com, not verified)'); pg.screenshot(path='shot-mail-card.png')
    pg.fill('#search', 'sam@shop'); until(pg, 'document.querySelectorAll(".card").length==1'); check('search: finds it by who sent it', 'Broken sink' in pg.inner_text('.card')); pg.fill('#search', ''); until(pg, 'document.querySelectorAll(".card").length==2')
    pg.locator('.card', has_text='Broken sink').locator('.title').click(); pg.wait_for_selector('#dlg[open]'); pg.click('#history summary'); until(pg, 'document.querySelector("#hlist").children.length'); check('ticket: a note says who sent it, apart from the description', pg.inner_text('#tmailed') == 'Emailed by Sam <b>Jones</b> (sam@shop.com, not verified)' and pg.evaluate('document.querySelector("#desc").value') == 'It drips'); pg.evaluate('document.querySelector("#dlg").scrollTop=0'); pg.wait_for_timeout(250); pg.screenshot(path='shot-mail-ticket.png')
    check('history: an emailed ticket says who it came from, as plain text', 'Sam <b>Jones</b> emailed it' in pg.inner_text('#hlist'))
    pg.click('#tclose'); pg.locator('.card', has_text='Old one').locator('.title').click(); pg.wait_for_selector('#dlg[open]')
    if not pg.evaluate('document.querySelector("#history").open'): pg.click('#history summary')
    until(pg, 'document.querySelector("#hlist").children.length'); check('history: any other with no maker still says someone', 'Someone added it' in pg.inner_text('#hlist')); check('ticket: no note on one that wasn\'t emailed', not pg.is_visible('#tmailed'))

    pg = start('b@x.com', 'bb'); settings(pg); pg.check('#mail-on'); said(pg, 'now become'); check('a private board: only you', 'Only you can send to it' in pg.inner_text('#mail-hint'))
    pg = start('b@x.com', cfg=CFG.replace('board@x.test', '')); pg.click('#board-settings'); check('hidden until the site has an address for it', pg.is_visible('#blabels') and not pg.is_visible('#bemail')); pg.click('#bcancel')
    pg.click('#boards-link'); pg.wait_for_selector('#new-board:visible'); pg.click('#new-board'); check('not offered for a board that isn\'t made yet', not pg.is_visible('#bemail'))
    for w, dark in ((320, False), (390, True), (768, False), (1500, True)):
        pg = start('b@x.com', viewport={'width': w, 'height': 800}, color_scheme='dark' if dark else 'light'); settings(pg); pg.check('#mail-on'); said(pg, 'now become'); pg.check('#mail-any'); said(pg, 'Anyone')
        pg.click('#mail-close'); pg.evaluate('__fake.tickets[0].emailed_by="Someone With A Really Very Long Name Indeed ".repeat(3)+"(averylongaddressindeed.withoutspaces@averylongcompanyname.example.com)";__fake.ping()'); until(pg, 'document.querySelector(".mailed").textContent.includes("Indeed")'); tidy = pg.evaluate('document.documentElement.scrollWidth<=innerWidth'); pg.locator('.card', has_text='Broken sink').locator('.title').click(); pg.wait_for_selector('#tmailed:visible'); check('a long sender fits at %d wide' % w, tidy and pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))')); pg.screenshot(path='shot-mail-ticket-%d.png' % w); pg.click('#tclose'); settings(pg)
        check('fits at %d wide' % w, pg.evaluate('document.documentElement.scrollWidth<=innerWidth') and pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#maildlg"))')); pg.wait_for_timeout(200); pg.screenshot(path='shot-mail-%d.png' % w)
    browser.close()

check('no errors on the page', not errors)
if errors: print(errors)
print('%d passed, %d failed' % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
