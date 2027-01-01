"""Ticket codes: suggested from a board's name, chosen, changed, clashing, searched for and on phones.
Needs playwright, like e2e.py. Run: python3 tests/browser/codes.py"""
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
# Ann owns the team. "Plans" is private to Bob.
SEED = '''__fake.n=100;__fake.users["a@x.com"]=__fake.users["b@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
{const at=new Date(Date.now()-864e5).toISOString(),b=(id,name,by,to)=>({id:"%s"+id,name,colour:"teal",created_by:"u:"+by,private_to:to||null,ticket_counter:9,created_at:at,updated_at:at});
__fake.boards=[b("aa","Shop","a@x.com"),b("cc","Website","a@x.com"),b("bb","Plans","b@x.com","u:b@x.com")];
__fake.tickets=[["t1","aa",1,"Paint hall","","todo"],["t2","bb",1,"Paint my room","","doing"],["t3","cc",1,"New page","","doing"],["t4","cc",2,"Order signs","Ask about paint","backlog"],["t5","aa",3,"Paint shed","","done"]]
.map(([id,on,num,title,description,status])=>({id,board_id:"%s"+on,num,title,description,status,archived:id==="t5",priority:"High",assignee:"",assignee_id:null,due_date:null,label_ids:[],created_by:"u:b@x.com",created_at:at,updated_at:at}));}''' % (ID, ID)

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
    code = lambda pg: pg.input_value('#bcode')
    hint = lambda pg: pg.inner_text('#bcode-hint')
    keys = lambda pg: pg.locator('#board .card .key').all_inner_texts()
    made = lambda pg, name: pg.evaluate('n=>__fake.boards.find(b=>b.name==n).code', name)
    wide = lambda pg: pg.evaluate('document.documentElement.scrollWidth<=innerWidth&&(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#bdlg"))')
    def new(pg): pg.evaluate('location.hash="#/"'); pg.wait_for_selector('.bcard:visible'); pg.click('#new-board')
    def save(pg, name): pg.click('#bsave'); until(pg, 'document.querySelector("#board-name").textContent==%r&&!document.querySelector("#board-view").hidden' % name)

    pg = start('a@x.com'); pg.evaluate('__fake.boards.forEach((b,i)=>b.code=["SHO","WEB","QQ"][i])'); pg.evaluate('__fake.ping()'); pg.wait_for_timeout(500)
    new(pg); check('new: starts empty and says what it is for', code(pg) == '' and "initials" in hint(pg))
    for name, want in [('Board Portal', 'BP'), ('Marketing', 'MAR'), ("Tom's big shed and garden", 'TBSA'), ('Ünder Étage', 'UE'), ('2027 plan', 'PLA'), ('🎉', 'TKT'), ('Shop', 'SHO2')]:
        pg.fill('#bname', name); check('new: %s suggests %s' % (name, want), code(pg) == want and want + '-1' in hint(pg))
    pg.fill('#bname', 'Board Portal'); pg.wait_for_timeout(350); pg.screenshot(path='shot-codes-new.png'); save(pg, 'Board Portal')
    pg.click('#new'); pg.fill('#title', 'First'); pg.click('#save'); until(pg, 'document.querySelectorAll("#board .card").length==1'); check('its tickets use it', keys(pg) == ['BP-1'])
    new(pg); pg.fill('#bcode', 'a-1 b'); check('typing one tidies it', code(pg) == 'A1B')
    pg.fill('#bname', 'Blog Posts'); check("one that's typed isn't replaced by the name's", code(pg) == 'A1B')
    pg.fill('#bcode', ''); pg.fill('#bname', 'Blog Post'); check('emptying it goes back to the name', code(pg) == 'BP2')
    pg.fill('#bcode', 'web'); check('a clash with a board they can see is explained', hint(pg).startswith('Website already uses WEB.') and 'WEB2-1' in hint(pg)); save(pg, 'Blog Post')
    check('and the next one is used', made(pg, 'Blog Post') == 'WEB2')
    new(pg); pg.fill('#bname', 'Quiet'); pg.fill('#bcode', 'QQ'); check("a clash with a private board isn't given away", 'already' not in hint(pg)); save(pg, 'Quiet')
    until(pg, 'document.querySelector("#notice").textContent.includes("QQ wasn\'t free, so this board\'s ticket code is QQ2")'); check('but they are told what they got', 'Plans' not in pg.inner_text('body') and made(pg, 'Quiet') == 'QQ2')

    # Changing it
    pg.evaluate('location.hash="#/b/%saa"' % ID); until(pg, 'document.querySelector("#board-name").textContent=="Shop"&&document.querySelectorAll("#board .card").length>0'); pg.click('#board-settings')
    pg.fill('#bname', 'Stall'); check('settings: renaming leaves the code alone', code(pg) == 'SHO')
    pg.fill('#bcode', 'stl'); check('settings: says what will change', 'SHO-1 becomes STL-1' in hint(pg)); pg.wait_for_timeout(350); pg.screenshot(path='shot-codes-edit.png')
    pg.click('#bsave'); until(pg, '__fake.boards[0].code=="STL"'); check('settings: the cards change at once', all(k.startswith('STL-') for k in keys(pg)) and keys(pg) and pg.inner_text('#board-name') == 'Stall')
    pg.evaluate('__fake.calls=[]'); pg.click('#board-settings'); pg.fill('#bname', 'Stalls'); pg.click('#bsave'); until(pg, '__fake.boards[0].name=="Stalls"'); check('settings: only what changed is sent', pg.evaluate('JSON.stringify(__fake.calls.filter(c=>c[1]=="boards"))') == '[["update","boards",{"name":"Stalls"}]]')
    pg.click('#board-settings'); pg.fill('#bcode', 'QQ'); pg.click('#bsave'); until(pg, 'document.querySelector("#notice").textContent.includes("QQ wasn\'t free")'); until(pg, 'document.querySelector("#board .key").textContent.startsWith("QQ3-")'); check('settings: a hidden clash gives the next one', True)
    pg.evaluate('__fake.boards[0].code="NEW";__fake.ping()'); until(pg, 'document.querySelector("#board .key").textContent.startsWith("NEW-")'); check("a team-mate's change shows by itself", True)
    pg.fill('#search', 'new-1'); check('the search on a board finds it', keys(pg) == ['NEW-1']); pg.fill('#search', 'TKT-001'); check('and the way numbers used to be written', keys(pg) == ['NEW-1']); pg.fill('#search', '')
    pg.locator('#board .card .title').first.click(); pg.wait_for_selector('#dlg[open]'); check('the ticket says it too', pg.inner_text('#dhead') == 'NEW-1')
    pg.click('#ticket-dots'); pg.click('#part-add'); check('adding a sub-task gives an example with it', 'NEW-12' in pg.get_attribute('#ptext', 'placeholder'))
    for words in ('new-1', 'NEW 1', 'new1', 'TKT-001'): pg.fill('#ptext', words); pg.keyboard.press('Enter'); until(pg, 'document.querySelector("#partmsg").textContent.includes("part of itself")'); pg.fill('#ptext', '')
    check('adding a sub-task understands a code', True); pg.click('#tclose')

    pg.evaluate('location.hash="#/search"'); pg.wait_for_selector('#find:visible')
    for words in ('WEB-1', 'web1', 'web 1'): pg.fill('#find-words', words); until(pg, 'document.querySelectorAll("#find-list .ntext").length==1'); check('search: %s finds one ticket' % words, pg.inner_text('#find-list .ntext') == 'New page' and pg.inner_text('#find-list .key') == 'WEB-1'); pg.fill('#find-words', '')
    pg.evaluate('location.hash="#/account/data"'); pg.wait_for_selector('#export:visible')
    with pg.expect_download() as d: pg.click('#export')
    import json; out = json.load(open(d.value.path())); check('the download has them', {b['name']: b['code'] for b in out['boards']}['Website'] == 'WEB' and any(t['number'] == 'WEB-1' for b in out['boards'] for t in b['tickets']))

    for w in (390, 320):
        pg = start('a@x.com', viewport={'width': w, 'height': 800}, color_scheme='dark' if w == 320 else 'light'); pg.click('#new-board'); pg.fill('#bname', 'Board Portal'); pg.fill('#bcode', 'TKT'); check('%d wide: the window fits' % w, wide(pg) and 'already uses TKT' in hint(pg)); pg.wait_for_timeout(350); pg.screenshot(path='shot-codes-%d.png' % w)
    check('no errors on the page', not errors)
    browser.close()
if errors: print('\n'.join(errors))
sys.exit(0 if all(results) and not errors else 1)
