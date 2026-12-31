"""Editing comments, ticket history, duplicating a ticket and clickable addresses.
Needs playwright, like e2e.py. Run: python3 tests/browser/extras.py"""
import functools, http.server, os, re, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0])
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};'
B = '00000000-0000-4000-8000-0000000000aa'
SEED = '''__fake.n=100;__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");__fake.addMember("c@x.com","Cat");
{const at=new Date(Date.now()-864e5).toISOString();
__fake.boards=[{id:"%s",name:"M",colour:"grey",created_by:"u:a@x.com",ticket_counter:1,created_at:at,updated_at:at}];
__fake.labels=[{id:"l1",board_id:"%s",name:"Bug",colour:"red",created_at:at}];
__fake.tickets=[{id:"t1",board_id:"%s",num:1,title:"Paint hall",description:"**Two** coats",status:"doing",priority:"High",assignee:"",assignee_id:null,due_date:null,label_ids:["l1"],created_by:"u:a@x.com",created_at:at,updated_at:at}];
__fake.steps=[["s1","Sand",true],["s2","Paint",false]].map(([id,body,done])=>({id,ticket_id:"t1",body,done,created_at:at}));
__fake.comments=[["c1","a@x.com","Ann","Mine, @Bob",["u:b@x.com"]],["c2","b@x.com","Bob","See https://x.com/colours.",[]]].map(([id,who,author_name,body,mentions])=>({id,ticket_id:"t1",author_id:"u:"+who,author_name,body,mentions,created_at:at}));}''' % (B, B, B)

results, errors = [], []
def check(name, ok): results.append(bool(ok)); print(('PASS ' if ok else 'FAIL ') + name)
def until(pg, js):
    for _ in range(200):
        if pg.evaluate(js): return
        pg.wait_for_timeout(25)
    raise AssertionError('timed out waiting for ' + js)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(who='a@x.com', **ctx):
        pg = browser.new_context(**ctx).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and not re.search('inline style|apply a stylesheet|style-src', m.text) else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + '__fake.users["b@x.com"]="password123";', content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(U, page)
        pg.goto(U + '#/login'); pg.fill('#email', who); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])')
        pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card')
        return pg
    def ticket(pg, n=1):
        pg.locator('.card', has_text='TKT-00%d' % n).locator('.title').click(); until(pg, 'document.querySelector("#dlg").open'); pg.wait_for_timeout(120)
    value = lambda pg: pg.evaluate('document.querySelector("#ctext").value')
    pg = start(viewport={'width': 1280, 'height': 900}); ticket(pg)
    row = lambda i: pg.locator('#clist > li').nth(i)
    def fix(): row(0).hover(); row(0).get_by_role('button', name='Edit').click()

    a = row(1).locator('a'); check('an address in a comment is a link, without the full stop', a.count() == 1 and a.inner_text() == 'https://x.com/colours' and a.get_attribute('rel') == 'noopener noreferrer' and row(1).locator('p').inner_text() == 'See https://x.com/colours.')
    check('edit: only on your own comments', row(0).get_by_role('button', name='Edit').count() == 1 and row(1).get_by_role('button', name='Edit').count() == 0 and row(1).get_by_role('button', name='Delete').count() == 1)
    pg.fill('#ctext', 'Half a thought'); fix(); check('edit: never replaces something being written', value(pg) == 'Half a thought' and 'first' in pg.inner_text('#cmsg')); pg.fill('#ctext', '')
    fix(); check('edit: the words go in the box', value(pg) == 'Mine, @Bob' and pg.inner_text('#cadd') == 'Save comment' and pg.is_visible('#cstop') and 'fixing' in row(0).get_attribute('class'))
    pg.wait_for_timeout(250); pg.screenshot(path='shot-extras-edit.png')
    pg.click('#cstop'); check('edit: Cancel puts everything back', value(pg) == '' and pg.evaluate('document.querySelector("#cadd").textContent') == 'Add comment' and pg.locator('.fixing').count() == 0)
    fix(); pg.click('#tclose'); check('edit: opening one isn\'t a change', not pg.is_visible('#sure') and not pg.is_visible('#dlg')); ticket(pg)
    check('edit: and it is forgotten when the ticket closes', value(pg) == '' and pg.evaluate('document.querySelector("#cstop").hidden'))
    fix(); pg.keyboard.type(' and @ca'); pg.wait_for_selector('#names li'); pg.keyboard.press('Enter'); pg.click('#tclose'); check('edit: closing with changes asks first', pg.is_visible('#sure')); pg.click('#sure-stay')
    pg.evaluate('__fake.fail={op:"update",code:"X",message:"no"}'); pg.click('#cadd'); until(pg, 'document.querySelector("#cmsg").textContent.includes("wasn\'t saved")'); check('edit: a failed save keeps the words', '@Cat' in value(pg)); pg.evaluate('__fake.fail=null')
    pg.click('#cadd'); until(pg, 'document.querySelector("#clist li .hint").textContent.includes("edited")')
    check('edit: saved, with its mentions, and marked as edited', pg.evaluate('__fake.comments.length==2&&__fake.comments[0].body.trim()=="Mine, @Bob and @Cat"&&__fake.comments[0].mentions.length==2') and 'edited' not in row(1).inner_text() and value(pg) == '')
    fix(); pg.fill('#ctext', ''); pg.focus('#ctext'); pg.click('#cadd'); check('edit: not to nothing', 'choose Delete' in pg.inner_text('#cmsg')); pg.click('#cstop')
    fix(); pg.keyboard.type(' x'); pg.evaluate('__fake.gone=__fake.comments.shift()'); pg.click('#cadd'); until(pg, 'document.querySelector("#cmsg").textContent.includes("deleted")'); check('edit: one deleted meanwhile says so and keeps the words', value(pg).endswith(' x')); pg.evaluate('__fake.comments.unshift(__fake.gone)')
    pg.click('#cstop'); fix(); pg.keyboard.type(' again'); pg.fill('#title', 'Paint the hall'); pg.click('#save'); until(pg, '!document.querySelector("#dlg").open'); check('edit: saving the ticket saves it too', pg.evaluate('__fake.comments[0].body.endsWith(" again") && __fake.comments.length==2'))

    ticket(pg); pg.click('#history summary'); until(pg, 'document.querySelectorAll("#hlist li").length==1'); check('history: starts with who added it', 'Ann added it' in pg.inner_text('#hlist'))
    pg.select_option('#status', label='Review'); pg.select_option('#assignee', 'u:b@x.com'); pg.fill('#due', '2030-01-02'); pg.click('#save'); until(pg, '!document.querySelector("#dlg").open && __fake.history.length==3')
    ticket(pg); check('history: closed until asked for', not pg.is_visible('#hlist')); pg.click('#history summary'); until(pg, 'document.querySelectorAll("#hlist li").length==4')
    lines = pg.locator('#hlist li').all_inner_texts(); check('history: says who did what, newest first', 'set the due date to 2 January 2030' in lines[0] and 'gave it to Bob' in lines[1] and 'moved it from In progress to Review' in lines[2] and 'added it' in lines[3])
    pg.wait_for_timeout(250); pg.screenshot(path='shot-extras-history.png')
    pg.evaluate('__fake.history.push({id:"h9",ticket_id:"t1",actor_id:null,actor_name:"Zed",kind:"assigned",was:"Bob",became:"",created_at:new Date().toISOString()},{id:"h10",ticket_id:"t1",actor_id:"u:b@x.com",actor_name:"Bob",kind:"assigned",was:"",became:"Bob",created_at:new Date().toISOString()});__fake.tickets[0].priority="Low";__fake.ping()')
    until(pg, 'document.querySelectorAll("#hlist li").length==6'); lines = pg.locator('#hlist li').all_inner_texts(); check('history: updates while open, and knows people who left', 'Bob took it' in lines[0] and 'Zed took Bob off it' in lines[1])

    pg.fill('#title', 'Changed'); pg.click('#ticket-dots'); check('duplicate: waits for changes to be saved', pg.is_disabled('#copy-one') and pg.is_visible('#copy-why')); pg.keyboard.press('Escape'); pg.click('#tclose'); pg.click('#sure-go'); ticket(pg)
    pg.click('#ticket-dots'); check('duplicate: offered', pg.is_enabled('#copy-one') and not pg.is_visible('#copy-why')); pg.wait_for_timeout(200); pg.screenshot(path='shot-extras-menu.png')
    pg.evaluate('__fake.fail={code:"X",message:"no"}'); pg.click('#copy-one'); until(pg, 'document.querySelector("#tmsg").textContent.includes("wasn\'t duplicated")'); check('duplicate: a failure is explained', pg.is_visible('#dlg')); pg.evaluate('__fake.fail=null')
    pg.click('#ticket-dots'); pg.click('#copy-one'); until(pg, 'document.querySelector("#dhead").textContent=="TKT-002"'); until(pg, 'document.querySelectorAll("#slist li").length==2')
    check('duplicate: the copy opens, with its words, labels and checklist', pg.input_value('#title') == 'Paint the hall (copy)' and pg.inner_text('#desc b') == 'Two' and pg.evaluate('document.querySelector("#status").selectedOptions[0].text') == 'Review' and 'Bug' in pg.inner_text('#tlabel-now') and pg.locator('#slist :checked').count() == 0)
    check('duplicate: but not who, when or what was said', pg.input_value('#assignee') == '' and pg.input_value('#due') == '' and pg.locator('#clist li').count() == 0 and not pg.is_visible('#save'))
    pg.click('#tclose'); check('duplicate: both are on the board', pg.locator('.card').count() == 2)

    pg = start(viewport={'width': 1280, 'height': 700}); pg.evaluate('for(let i=0;i<30;i++)__fake.boards.push({...__fake.boards[0],id:"00000000-0000-4000-8000-0000000001"+(10+i),name:"Extra "+i});__fake.ping()'); until(pg, 'document.querySelectorAll("#side-list a").length==31')
    check('side: every board is listed, with the open one marked', pg.locator('#side [aria-current=page]').all_inner_texts() == ['M'] and pg.locator('#boards-link[aria-current]').count() == 0)
    check('side: Account stays in view with many boards, and nothing is too wide', pg.evaluate('document.querySelector("#account-link").getBoundingClientRect().bottom<=innerHeight && document.documentElement.scrollWidth<=innerWidth')); pg.screenshot(path='shot-extras-side.png')
    pg.click('#side-list a >> nth=5'); until(pg, 'document.querySelector("#board-name").textContent=="Extra 4"'); check('side: opens a board', pg.locator('#side [aria-current=page]').inner_text() == 'Extra 4')
    pg.click('#mine-link'); pg.wait_for_selector('#mine:visible'); check('side: marks the page that is open', pg.locator('.top [aria-current=page]').all_inner_texts() == ['My tickets']); pg.click('#boards-link'); pg.wait_for_selector('#home:visible'); check('side: and goes back to the boards', pg.get_attribute('#boards-link', 'aria-current') == 'page')
    pg.click('#side-list a >> nth=0'); pg.wait_for_selector('.card'); pg.click('.col-review .add'); check('the plus on a column adds a ticket there', pg.evaluate('document.querySelector("#status").selectedOptions[0].text') == 'Review' and pg.inner_text('#dhead') == 'New ticket'); pg.click('#tclose')
    for w in (390, 999, 1000): pg.set_viewport_size({'width': w, 'height': 800}); pg.wait_for_timeout(80); check(f'side: right at {w}px', pg.is_visible('#side') == (w == 1000) and pg.evaluate('document.documentElement.scrollWidth<=innerWidth'))

    pg = start(viewport={'width': 1280, 'height': 700}); check('side: no deleted boards link when there are none', not pg.is_visible('#side-bin'))
    pg.evaluate('__fake.boards.push({...__fake.boards[0],id:"00000000-0000-4000-8000-0000000000bb",name:"Old shop"});__fake.ping()'); until(pg, 'document.querySelectorAll("#side-list a").length==2')
    pg.evaluate('__fake.bin.push({...__fake.boards.pop(),tickets:[],at:new Date().toISOString(),by:"Bob"});__fake.ping()'); pg.wait_for_selector('#side-bin:visible'); check('side: deleted boards appears while a board is open', pg.inner_text('#side-bin') == 'Deleted boards (1)' and pg.is_visible('#board'))
    pg.wait_for_timeout(200); pg.screenshot(path='shot-extras-bin.png'); pg.click('#mine-link'); pg.wait_for_selector('#mine:visible'); check('side: and stays on every page', pg.is_visible('#side-bin'))
    pg.click('#side-bin'); pg.locator('#rlist li', has_text='Old shop').get_by_role('button', name='Put back').click(); until(pg, 'document.querySelectorAll("#side-list a").length==2'); check('side: putting one back lists it again and hides the link', not pg.is_visible('#side-bin') and 'Old shop' in pg.inner_text('#side-list')); pg.click('#rclose')
    pg.evaluate('__fake.bin.push({...__fake.boards.pop(),tickets:[],at:new Date().toISOString(),by:"Bob"})'); pg.click('#boards-link'); pg.wait_for_selector('#side-bin:visible'); check('side: only one link at a time', not pg.is_visible('#bin-open')); pg.set_viewport_size({'width': 390, 'height': 800}); check('phone: the link is under the boards', pg.is_visible('#bin-open') and not pg.is_visible('#side-bin'))

    pg = start(viewport={'width': 1280, 'height': 700}); pg.evaluate('for(const [i,name,status] of [[1,"IN DEVELOPMENT","doing"],[2,"Ready to deploy","done"],[3,"Waiting for customer","review"],[4,"W".repeat(30),"todo"]])__fake.columns.push({id:"c"+i,board_id:__fake.boards[0].id,name,status,created_at:new Date().toISOString()});__fake.ping()'); until(pg, 'document.querySelectorAll(".col").length==8')
    names = pg.locator('.col h2 .name').all_inner_texts(); check('columns: capitals are shown in sentence case, and other names as typed', 'In development' in names and 'Ready to deploy' in names)
    pg.evaluate('const c=id=>__fake.columns.find(x=>x.id==id);c("c3").name="READY FOR QA";c("c4").name="UAT";__fake.ping()'); until(pg, '[...document.querySelectorAll(".col .name")].some(x=>x.textContent=="UAT")'); names = pg.locator('.col h2 .name').all_inner_texts(); check('columns: initials keep their capitals', 'Ready for QA' in names and 'UAT' in names)
    check('columns: In development fits on one line', pg.locator('.col .name', has_text='In development').evaluate('e=>e.offsetHeight') < 26)
    pg.click('.card .title'); check('columns: the status list matches', 'In development' in pg.locator('#status option').all_inner_texts()); pg.click('#tclose')
    pg.evaluate('const d=id=>__fake.columns.find(x=>x.id==id);d("c3").name="Waiting for customer";d("c4").name="W".repeat(30);__fake.ping()'); until(pg, '[...document.querySelectorAll(".col .name")].some(x=>x.textContent.length==30)')
    check('columns: nothing in a heading overlaps, however long the name', pg.evaluate('[...document.querySelectorAll(".col>.ctop")].every(t=>{const r=[...t.querySelectorAll(".name,.count,button")].map(x=>x.getBoundingClientRect());return r.every((a,i)=>!i||a.left>=r[i-1].right-.5)&&r[r.length-1].right<=t.getBoundingClientRect().right})')); pg.wait_for_timeout(300); pg.screenshot(path='shot-extras-columns.png')
    # messages in the corner
    pg = start(viewport={'width': 1280, 'height': 700}); at = lambda n='t1': pg.evaluate('n=>(t=>(__fake.columns.find(c=>c.id==t.column_id)||{name:"Backlog"}).name)(__fake.tickets.find(t=>t.id==n))', n); notes = lambda: pg.locator('#notice .note').count()
    said = lambda t: until(pg, 'document.querySelector("#notice").textContent.includes(%s)' % repr(t)); top = pg.locator('#board').bounding_box()['y']
    pg.click('.card [data-act=next]'); said('TKT-001 moved to Review'); until(pg, '__fake.tickets[0].status=="review"'); check('messages: moving a ticket says so, without pushing the page down', pg.locator('#board').bounding_box()['y'] == top and 'moved to Review' in pg.inner_text('#moved')); pg.wait_for_timeout(250); pg.screenshot(path='shot-extras-note.png')
    pg.click('#notice .undo'); until(pg, '__fake.tickets[0].status=="doing"'); check('undo: puts it back, and the message goes', at() == 'In progress' and notes() == 0 and pg.locator('.col-doing .card').count() == 1 and 'back in In progress' in pg.inner_text('#moved'))
    pg.click('.card [data-act=next]'); said('moved to Review'); until(pg, '__fake.tickets[0].status=="review"'); pg.evaluate('__fake.tickets[0].status="done";__fake.ping()'); until(pg, 'document.querySelectorAll(".col-done .card").length==1'); pg.click('#notice .undo'); said('moved again since'); check("undo: leaves a ticket a team-mate has moved since", at() == 'Done')
    pg.click('#notice .shut'); check('messages: can be closed', notes() == 0 and not pg.is_visible('#notice'))
    pg.evaluate('__fake.tickets.push(...[2,3,4].map(n=>({...__fake.tickets[0],id:"t"+n,num:n,title:"Job "+n,column_id:null,status:n==4?"backlog":"done"})));__fake.ping()'); until(pg, 'document.querySelectorAll(".col-done .card").length==3')
    pg.click('#done-dots'); pg.click('#archive-all'); pg.click('#archive-all'); said('3 tickets archived'); check('archiving: they leave the board', pg.locator('.card').count() == 0); pg.click('#notice .undo'); said('3 tickets put back'); until(pg, 'document.querySelectorAll(".col-done .card").length==3'); check('undo: archived tickets come back', pg.evaluate('__fake.tickets.every(t=>!t.archived)'))
    pg.click('#done-dots'); pg.click('#archive-all'); pg.click('#archive-all'); said('3 tickets archived'); pg.evaluate('__fake.tickets[0].title="Changed"'); pg.wait_for_timeout(60); pg.click('#notice .undo'); said('2 tickets put back. 1 ticket changed since'); check('undo: one changed since stays archived', pg.evaluate('__fake.tickets.filter(t=>t.archived).length') == 1)
    pg.click('.col-done .card .title >> nth=0'); pg.click('#ticket-dots'); pg.click('#archive-one'); said('archived.'); pg.click('#notice .undo'); said('1 ticket put back'); check('undo: so does one archived from its own menu', pg.evaluate('__fake.tickets.filter(t=>t.archived).length') == 1)
    for i in (0, 1): pg.locator('.col-done .card .tick input, .col-done .card input[type=checkbox]').nth(i).check()
    pg.select_option('#pick-to', label='Backlog'); a = pg.locator('#picked').bounding_box(); pg.wait_for_timeout(250); check('messages: clear of the bar for ticked tickets', pg.locator('#notice .note').last.bounding_box()['y'] + pg.locator('#notice .note').last.bounding_box()['height'] <= a['y']); pg.click('#pick-go'); said('2 tickets moved to Backlog'); until(pg, '__fake.tickets.filter(t=>t.status=="backlog").length==3'); pg.click('#notice .undo'); until(pg, '__fake.tickets.filter(t=>t.status=="backlog").length==1'); check('undo: several come back from the backlog together, and only those', at('t2') == 'Done' and at('t3') == 'Done' and at('t4') == 'Backlog')
    pg.evaluate('__fake.fail={op:"update",code:"XX000",message:"no"}'); pg.click('.col-done .card [data-act=back] >> nth=0'); said("wasn't saved"); check('messages: a problem takes the place of the good news, and is read out', notes() == 1 and pg.locator('#notice .note.bad[role=alert]').count() == 1); pg.evaluate('__fake.fail=null')
    until(pg, 'document.querySelectorAll(".col-done .card").length==2'); pg.click('.col-done .card [data-act=back] >> nth=0'); said('moved to Review'); check("messages: and stays when there's another", notes() == 2); pg.wait_for_timeout(250); pg.screenshot(path='shot-extras-notes.png')
    pg.click('#side-home') if pg.locator('#side-home').count() else pg.evaluate('location.hash="#/"'); pg.wait_for_selector('#home:visible'); check('messages: changing page leaves only the problem', notes() == 1 and pg.locator('#notice .bad').count() == 1)
    pg = start(viewport={'width': 1280, 'height': 700}); pg.clock.install(); pg.click('.card [data-act=next]'); said('moved to Review'); pg.mouse.move(5, 5); pg.clock.run_for(9000); before = notes(); pg.hover('#notice .note p'); pg.clock.run_for(9000); held = notes(); pg.mouse.move(5, 5); pg.clock.run_for(11000); check('messages: go by themselves, but not while pointed at', before == 1 and held == 1 and notes() == 0)
    pg = start(viewport={'width': 390, 'height': 844}); pg.click('.card [data-act=next]'); said('moved to Review'); pg.wait_for_timeout(250); n = pg.locator('#notice .note').bounding_box(); check('messages: on a phone they fit, above New ticket', n['x'] >= 16 and n['x'] + n['width'] <= 374 and n['y'] + n['height'] <= pg.locator('#new').bounding_box()['y'] and pg.evaluate('document.documentElement.scrollWidth') == 390); pg.screenshot(path='shot-extras-note-phone.png')

    main = lambda: pg.evaluate('getComputedStyle(document.documentElement).getPropertyValue("--primary").trim()')
    pg = start(viewport={'width': 1280, 'height': 700}); check('main colour: green to start with', main() == '#1e6b34' and pg.evaluate('!__fake.calls.some(c=>c[0]=="updateUser")'))
    pg.click('#account-link'); pg.wait_for_selector('#mains:visible'); check('main colour: each choice is named, with green chosen', pg.locator('#mains input').evaluate_all('l=>l.map(x=>x.getAttribute("aria-label")).join()') == 'Green,Teal,Blue,Purple,Pink,Orange,Grey' and pg.locator('#mains input:checked').get_attribute('value') == 'green')
    check('main colour: the choices are in one row', pg.evaluate('new Set([...document.querySelectorAll("#mains label")].map(x=>x.offsetTop)).size') == 1)
    pg.locator('#mains input[value=purple]').check(); until(pg, 'document.querySelector("#mains-msg").textContent=="Saved."'); check('main colour: changes at once and is saved', main() == '#6b46e5' and pg.evaluate('__fake.meta["a@x.com"].main_colour') == 'purple'); pg.wait_for_timeout(200); pg.screenshot(path='shot-extras-main.png')
    pg.evaluate('__fake.noUpdate=true'); pg.locator('#mains input[value=blue]').click(); until(pg, 'document.querySelector("#mains-msg").textContent.includes("wasn\'t saved")'); check('main colour: one that can\'t be saved is put back', main() == '#6b46e5' and pg.is_checked('#mains input[value=purple]')); pg.evaluate('__fake.noUpdate=false')
    pg.evaluate('document.querySelector("#mains input[value=pink]").click();document.querySelector("#mains input[value=teal]").click()'); until(pg, 'document.querySelector("#mains-msg").textContent=="Saved."'); check('main colour: the last of several quick choices wins', main() == '#0b6868' and pg.evaluate('__fake.meta["a@x.com"].main_colour') == 'teal')
    pg.click('#signout'); pg.wait_for_selector('#welcome:visible'); check('main colour: logged out is green', main() == '#1e6b34')
    def back(): pg.click('#front-in'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:visible')
    back(); check('main colour: and it comes back on logging in', main() == '#0b6868')
    pg.evaluate('__fake.meta["a@x.com"].main_colour="red;x"'); pg.click('#account-link'); pg.click('#signout'); pg.wait_for_selector('#welcome:visible'); back(); check('main colour: anything not on the list is ignored', main() == '#1e6b34')

    pg = start(viewport={'width': 390, 'height': 844}, color_scheme='dark', has_touch=True); ticket(pg); pg.locator('#clist > li').nth(0).get_by_role('button', name='Edit').click(); pg.wait_for_timeout(250)
    check('phone: the box being edited is in view', pg.evaluate('(r=>r.top>=0&&r.bottom<=innerHeight)(document.querySelector("#ctext").getBoundingClientRect())')); pg.screenshot(path='shot-extras-phone.png')
    pg.click('#cstop'); pg.click('#history summary'); pg.wait_for_timeout(150); check('phone: nothing is wider than the screen', pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))'))
    browser.close()

check('no errors on the page', not errors)
if errors: print(errors)
print('%d passed, %d failed' % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
