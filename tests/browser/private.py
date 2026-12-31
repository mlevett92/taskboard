"""Private boards: making one, the two groups, what's hidden from the team, and sharing it.
Needs playwright, like e2e.py. Run: python3 tests/browser/private.py"""
import functools, http.server, os, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};'
ID = '00000000-0000-4000-8000-0000000000'
# Ann owns the team. "Plans" is private to Bob, and "M" is shared.
SEED = '''__fake.n=100;__fake.users["a@x.com"]=__fake.users["b@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
{const at=new Date(Date.now()-864e5).toISOString(),b=(id,name,by,to)=>({id:"%s"+id,name,colour:"teal",created_by:"u:"+by,private_to:to||null,ticket_counter:1,created_at:at,updated_at:at});
__fake.boards=[b("aa","M","a@x.com"),b("bb","Plans","b@x.com","u:b@x.com")];
__fake.tickets=[["t1","aa","Paint hall"],["t2","bb","Ask for a rise"]].map(([id,on,title])=>({id,board_id:"%s"+on,num:1,title,description:"",status:"doing",priority:"High",assignee:"",assignee_id:null,due_date:null,label_ids:[],created_by:"u:b@x.com",created_at:at,updated_at:at}));}''' % (ID, ID)

results, errors = [], []
def check(name, ok): results.append(bool(ok)); print(('PASS ' if ok else 'FAIL ') + name)
def until(pg, js):
    for _ in range(200):
        if pg.evaluate(js): return
        pg.wait_for_timeout(25)
    raise AssertionError('timed out waiting for ' + js)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(who, hash='', **ctx):
        pg = browser.new_context(**{'viewport': {'width': 1280, 'height': 860}, **ctx}).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        pg.goto(U + (hash or '#/login'))
        pg.fill('#email', who); pg.fill('#password', 'password123'); pg.click('#auth-submit')
        if not hash: pg.wait_for_selector('.bcard:visible')
        return pg
    names = lambda pg, box: pg.locator(box + ' .bcard h3').all_inner_texts()
    wide = lambda pg: pg.evaluate('document.documentElement.scrollWidth<=innerWidth')

    # The owner, with someone else's private board in the team
    pg = start('a@x.com')
    check('the page and its link are called Boards', pg.inner_text('#home-title') == 'Boards' and pg.inner_text('#boards-link') == 'Boards')
    check('owner: no private boards, so only the team lane', names(pg, '#boards') == ['M'] and pg.inner_text('#shared-count') == '1' and not pg.is_visible('#own-title') and not pg.is_visible('#side-own-title'))
    check('owner: told there is one, not what it is', "have 1 private board. You can't open it, but it counts towards your team's 50 boards" in pg.inner_text('#others-private') and 'Plans' not in pg.inner_text('body') and 'rise' not in pg.inner_text('body'))
    pg.evaluate('location.hash="#/b/%sbb"' % ID); until(pg, 'document.querySelector("#notice").textContent.includes("private to someone else")')
    check('owner: a link to it goes nowhere', pg.is_visible('#home'))

    # Making one
    pg.click('#new-board'); check('new board: everyone in the team by default', pg.is_checked('input[name=bwho][value=team]') and pg.inner_text('#bwho-team') == 'Everyone in Acme' and "can't make it private later" in pg.inner_text('#bwho-hint') and not pg.is_visible('#bshare'))
    pg.check('input[name=bwho][value=me]'); check('new board: the owner isn\'t told about leaving, as they can\'t', 'Nobody else can open it' in pg.inner_text('#bwho-hint') and 'leave the team' not in pg.inner_text('#bwho-hint'))
    pg.screenshot(path='shot-private-new.png'); pg.fill('#bname', 'My ideas'); pg.click('#bsave'); pg.wait_for_selector('#board-view:visible'); pg.wait_for_selector('#board-private:visible')
    check('new board: saved as private, and says so', pg.evaluate('__fake.boards.find(b=>b.name=="My ideas").private_to') == 'u:a@x.com' and pg.inner_text('#board-private') == 'Private')
    pg.click('#new'); check('its tickets can only be yours', pg.locator('#assignee option').all_inner_texts() == ['Unassigned', 'Ann'])
    pg.fill('#title', 'Think'); pg.select_option('#assignee', label='Ann'); pg.click('#save'); pg.wait_for_selector('.card'); check('no person filter when it could only be you', not pg.is_visible('#pfilter'))
    pg.click('.card'); pg.wait_for_selector('#ctext:visible'); pg.click('#ctext'); pg.keyboard.type('Hi @B'); pg.wait_for_timeout(100); check('nobody to mention', not pg.is_visible('#names'))
    pg.keyboard.press('Control+A'); pg.keyboard.press('Backspace'); pg.click('#tclose')
    if pg.is_visible('#sure'): pg.click('#sure-go')
    pg.click('#boards-link'); pg.wait_for_selector('#own-boards .bcard:visible')
    check('two groups on the page', names(pg, '#boards') == ['M'] and names(pg, '#own-boards') == ['My ideas'] and pg.inner_text('#shared-title .name') == 'Team boards' and pg.inner_text('#own-title .name') == 'Private to you' and pg.inner_text('#own-count') == '1')
    check('two groups down the side', pg.locator('#side-list a').all_inner_texts() == ['M'] and pg.locator('#side-own a').all_inner_texts() == ['My ideas'] and pg.inner_text('#side-own-title') == 'Private to you')
    pg.click('#add-own'); check('the plus on the private lane starts a private one', pg.is_checked('input[name=bwho][value=me]')); pg.click('#bcancel'); pg.click('#add-shared'); check('and on the team lane, a shared one', pg.is_checked('input[name=bwho][value=team]')); pg.click('#bcancel')
    pg.wait_for_timeout(300); pg.screenshot(path='shot-private-home.png')

    # Sharing it
    pg.click('#side-own a'); pg.wait_for_selector('.card'); pg.click('#board-settings'); check('settings: offers to share it, not to choose again', pg.is_visible('#bshare') and not pg.is_visible('#bwho') and "can't be undone" in pg.inner_text('#bshare-hint'))
    pg.click('#bshare'); check('sharing asks first', pg.inner_text('#bshare') == 'Confirm: show it to everyone in Acme' and pg.evaluate('!!__fake.boards.find(b=>b.name=="My ideas").private_to')); pg.screenshot(path='shot-private-share.png')
    pg.click('#bcancel'); pg.click('#board-settings'); check('closing the window forgets the first click', pg.inner_text('#bshare') == 'Share with Acme')
    pg.click('#bshare'); pg.click('#bshare'); until(pg, 'document.querySelector("#notice").textContent.includes("Everyone in Acme can now see My ideas")')
    check('shared: no longer marked private', pg.evaluate('__fake.boards.find(b=>b.name=="My ideas").private_to') is None and not pg.is_visible('#board-private') and pg.locator('#side-list a').count() == 2 and not pg.is_visible('#side-own-title'))
    pg.click('#new'); check('shared: tickets can be for anyone', pg.locator('#assignee option').count() == 3); pg.click('#tclose')
    pg.click('#board-settings'); check('shared: no way to share it again', not pg.is_visible('#bshare')); pg.click('#bcancel')
    pg.evaluate('__fake.boards.forEach(b=>{b.private_to="u:a@x.com"});__fake.ping()'); pg.click('#boards-link'); until(pg, '!document.querySelector("#shared-none").hidden'); check('only private boards: the team group says it\'s empty', pg.is_visible('#shared-none') and len(names(pg, '#own-boards')) == 3)

    # The person whose board it is
    pg = start('b@x.com'); check('its maker sees it under Private to you', names(pg, '#own-boards') == ['Plans'] and not pg.is_visible('#others-private'))
    pg.click('#new-board'); pg.check('input[name=bwho][value=me]'); check('a member is told what happens if they leave', 'If you leave the team, the board passes to its owner' in pg.inner_text('#bwho-hint')); pg.click('#bcancel')
    pg.click('#import-open'); pg.set_input_files('#jfile', files=[{'name': 'j.csv', 'mimeType': 'text/csv', 'buffer': b'Summary,Issue key,Status,Assignee\nOne,W-1,To Do,Ann\nTwo,W-2,To Do,Zed\n'}]); pg.wait_for_selector('#jpeople select')
    check('import: a shared board offers everyone', 'Ann' in pg.locator('#jpeople select').first.locator('option').all_inner_texts())
    pg.select_option('#jboard', label='Plans (private)'); pg.wait_for_timeout(150); check('import: a private one, only you and nobody to invite', pg.locator('#jpeople select').first.locator('option').all_inner_texts() == ['Just keep the name', 'Bob', 'Leave unassigned'])
    pg.click('#jgo'); until(pg, '__fake.tickets.length==4'); check('import: the names are kept', pg.evaluate('__fake.tickets.filter(t=>t.title=="One"||t.title=="Two").map(t=>t.assignee+t.assignee_id).sort().join()') == 'Annnull,Zednull' and pg.evaluate('__fake.expected.length') == 0)
    pg.wait_for_selector('.card'); pg.click('#board-settings'); pg.click('#bdel'); pg.click('#bdel'); pg.wait_for_selector('#home:visible'); until(pg, '!document.querySelector("#side-bin").hidden')
    check('deleting it puts it in their bin', not pg.is_visible('#own-title')); pg.click('#side-bin'); pg.click('#rlist button >> text=Put back'); until(pg, 'document.querySelectorAll("#own-boards .bcard").length==1'); check('and it comes back private', names(pg, '#own-boards') == ['Plans'])
    pg.click('#rclose'); pg.click('#own-boards h3 a'); pg.wait_for_selector('.card'); pg.click('#board-settings'); pg.click('#bdel'); pg.click('#bdel'); until(pg, '!document.querySelector("#side-bin").hidden'); pg.click('#side-bin')
    pg.click('#rlist .danger'); pg.click('#rlist .danger'); until(pg, '__fake.bin.length==0'); check('its maker can delete it for good', len(names(pg, '#own-boards')) == 0)

    # Every size, light and dark
    for w, dark in ((320, False), (390, True), (768, False), (1500, True)):
        pg = start('b@x.com', viewport={'width': w, 'height': 800}, color_scheme='dark' if dark else 'light'); ok = wide(pg); pg.wait_for_timeout(300); pg.screenshot(path='shot-private-home-%d.png' % w)
        pg.evaluate('__fake.team.name="The Extraordinarily Long Team Name Company of Greater Manchester";__fake.ping()'); pg.wait_for_timeout(500)
        pg.click('#new-board'); pg.check('input[name=bwho][value=me]'); ok = ok and wide(pg) and pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#bdlg"))'); pg.screenshot(path='shot-private-new-%d.png' % w); pg.click('#bcancel')
        pg.click('#own-boards h3 a'); pg.wait_for_selector('.card'); ok = ok and wide(pg) and pg.is_visible('#board-private') and pg.evaluate('document.querySelector("#board-name").offsetHeight<45'); pg.wait_for_timeout(250); pg.screenshot(path='shot-private-board-%d.png' % w); check('fits at %d wide' % w, ok)
    browser.close()

check('no errors on the page', not errors)
if errors: print(errors)
print('%d passed, %d failed' % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
