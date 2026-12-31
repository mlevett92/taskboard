"""Searching every board: words, numbers, what stays hidden, going back, problems and phones.
Needs playwright, like e2e.py. Run: python3 tests/browser/search.py"""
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
    titles = lambda pg: pg.locator('#find-list .ntext').all_inner_texts()
    says = lambda pg: pg.inner_text('#find-summary')
    def ask(pg, words, want): pg.fill('#find-words', words); until(pg, 'document.querySelector("#find-summary").textContent.includes(%r)' % want)
    wide = lambda pg: pg.evaluate('document.documentElement.scrollWidth<=innerWidth')

    pg = start('a@x.com')
    pg.click('#find-link'); pg.wait_for_selector('#find:visible')
    check('opens ready to type, saying what it looks at', pg.evaluate('document.activeElement.id') == 'find-words' and 'archived' in says(pg) and pg.title().startswith('Search') and pg.locator('.top [aria-current=page]').all_inner_texts() == ['Search'])
    pg.keyboard.type('paint'); until(pg, 'document.querySelectorAll("#find-list .ntext").length==3')
    check('finds words on every board, titles first', titles(pg) == ['Paint hall', 'Paint shed', 'Order signs'] and says(pg) == '3 tickets found')
    check('typing asks once, not for each letter', pg.evaluate('__fake.calls.filter(c=>c[0]=="search").length') < 3)
    check('says which board and column, or archived', pg.locator('#find-list .where').all_inner_texts() == ['Shop', 'Shop', 'Website'] and pg.locator('#find-list .at').all_inner_texts() == ['To do', 'Archived', 'Backlog'])
    check("nothing about someone else's private board", 'room' not in pg.inner_text('body') and 'Plans' not in pg.inner_text('body'))
    check('the words stay out of the address', 'paint' not in pg.url)
    pg.screenshot(path='shot-search.png')
    ask(pg, 'TKT-001', '2 tickets'); check('a number finds it on each board', sorted(titles(pg)) == ['New page', 'Paint hall'])
    ask(pg, 'tkt 2', '1 ticket found'); check('a number can be written loosely', titles(pg) == ['Order signs'])
    ask(pg, 'zebra', 'No tickets match'); check('says when there are none', 'zebra' in says(pg) and not titles(pg))
    ask(pg, '<b>x</b>', '<b>x</b>'); check('what was typed is only ever words', pg.locator('#find-summary b').count() == 0)
    ask(pg, '', 'Looks on'); check('emptying the box clears the results', not titles(pg))

    # Opening one and coming back
    ask(pg, 'signs', '1 ticket'); pg.click('#find-list a.open'); pg.wait_for_selector('#dlg[open]')
    check('opens the ticket', pg.input_value('#title') == 'Order signs'); pg.click('#tclose'); pg.go_back(); pg.wait_for_selector('#find-list .ntext')
    check('going back shows the same results', pg.input_value('#find-words') == 'signs' and titles(pg) == ['Order signs'])
    ask(pg, 'shed', '1 ticket'); until(pg, 'document.querySelector("#find-list").textContent.includes("shed")'); pg.click('#find-list a.open'); until(pg, 'document.querySelector("#amsg").textContent.includes("archived")'); check('an archived one opens the archived list', True)
    pg.keyboard.press('Escape'); pg.evaluate('location.hash="#/search"'); pg.wait_for_selector('#find-list .ntext')

    # Live updates and problems
    pg.focus('#find-list a.open'); pg.evaluate('__fake.ping()'); pg.wait_for_timeout(500); check('an update that changes nothing leaves the keyboard alone', pg.evaluate('document.activeElement.className') == 'open')
    pg.evaluate('__fake.tickets.find(t=>t.id=="t5").title="Paint shed twice";__fake.ping()'); until(pg, 'document.querySelector("#find-list").textContent.includes("twice")'); check('results keep up with changes', True)
    before = len(errors); pg.evaluate('__fake.noSearch=true'); ask(pg, 'hall', "didn't work"); check('says when it fails, without old results', not titles(pg)); del errors[before:]
    pg.evaluate('__fake.noSearch=false'); pg.press('#find-words', 'Enter'); until(pg, 'document.querySelectorAll("#find-list .ntext").length==1'); check('Enter tries again', titles(pg) == ['Paint hall'])
    pg.evaluate('for(let i=0;i<120;i++)__fake.tickets.push({...__fake.tickets[0],id:"m"+i,num:100+i,title:"Many "+i})'); ask(pg, 'many', '120 tickets'); check('shows the first 100 and says so', len(titles(pg)) == 100 and 'first 100' in says(pg))
    pg.evaluate('location.hash="#/account"'); pg.wait_for_selector('#signout:visible'); pg.click('#signout'); pg.wait_for_selector('#welcome:visible, #auth:visible')
    check('logging out forgets the search', pg.evaluate('document.querySelector("#find-words").value+document.querySelector("#find-list").textContent') == '')

    pg = start('b@x.com', '#/search'); pg.wait_for_selector('#find:visible'); check('a link to it works after logging in', True)
    ask(pg, 'room', '1 ticket'); check('someone finds what is on their own private board', titles(pg) == ['Paint my room'])

    for w in (390, 320):
        pg = start('a@x.com', viewport={'width': w, 'height': 800}, color_scheme='dark' if w == 320 else 'light'); check('%d wide: the bar along the top fits' % w, wide(pg))
        box = pg.locator('#find-link').bounding_box(); check('%d wide: Search can be tapped' % w, box['height'] >= 44 and box['width'] >= 32 and pg.get_by_role('link', name='Search', exact=True).count() == 1)
        pg.click('#find-link'); pg.wait_for_selector('#find:visible'); ask(pg, 'paint', '3 tickets'); check('%d wide: the results fit' % w, wide(pg)); pg.screenshot(path='shot-search-%d.png' % w)
    check('no errors on the page', not errors)
    browser.close()
if errors: print('\n'.join(errors))
sys.exit(0 if all(results) and not errors else 1)
