"""Epics, their tickets and sub-tasks: on the board, the Epics tab, in the ticket window, and from Jira.
Needs playwright, like e2e.py. Run: python3 tests/browser/epics.py"""
import csv, functools, http.server, io, json, os, re, sys, threading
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
# Two epics, Launch (TKT-1) and Refit. Launch has three tickets, one with two sub-tasks.
SEED = '''__fake.n=100;__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
{const at="2027-01-20T09:00:00Z",b="%s";
__fake.boards=[{id:b,name:"Shop",colour:"green",created_by:"u:a@x.com",ticket_counter:20,created_at:at,updated_at:at}];
__fake.labels=[{id:"l1",board_id:b,team_id:"team",name:"Urgent call",colour:"red",created_at:at}];
__fake.tickets=[[1,"Launch the shop","todo",null,1,"teal","2099-05-20","b"],[2,"Refit <b>upstairs</b>","todo",null,1,"orange"],[3,"Order the till","doing",1],[4,"Paint signs","done",1],[5,"Ring the printer","todo",1],
[6,"Choose a till","done",3],[7,"Test the till","todo",3],[8,"Loose job","todo",null],[9,"Someday","backlog",null],[10,"Old epic","done",null,1]]
.map(([num,title,status,up,epic,colour,due_date,who])=>({id:"t"+num,board_id:b,num,title,description:"",status,priority:"Medium",epic:!!epic,colour:colour||"purple",parent_id:up?"t"+up:null,assignee:"",assignee_id:who?"u:"+who+"@x.com":null,due_date:due_date||null,label_ids:num===3?["l1"]:[],created_by:"u:a@x.com",created_at:at,updated_at:at}));}''' % B
results, errors = [], []
def check(name, ok): results.append(bool(ok)); print('PASS' if ok else 'FAIL', name)

HEAD = ['Summary', 'Issue key', 'Issue id', 'Issue Type', 'Status', 'Priority', 'Project name', 'Parent', 'Parent key', 'Parent summary']
ROWS = [['Ship it', 'WEB-1', '101', 'Epic', 'In Progress', 'High', 'Website', '', '', ''], ['Build page', 'WEB-2', '102', 'Story', 'To Do', 'High', 'Website', '101', 'WEB-1', 'Ship it'],
    ['Write words', 'WEB-3', '103', 'Sub-task', 'To Do', 'Low', 'Website', '102', 'WEB-2', 'Build page'], ['Draw logo', 'WEB-4', '104', 'Sub-task', 'Done', 'Low', 'Website', '102', 'WEB-2', 'Build page'],
    ['On its own', 'WEB-5', '105', 'Task', 'To Do', 'Low', 'Website', '', '', ''], ['Lost one', 'WEB-6', '106', 'Sub-task', 'To Do', 'Low', 'Website', '900', 'WEB-90', 'Not in the file'],
    ['Past epic', 'WEB-7', '107', 'Epic', 'Released', 'Low', 'Website', '', '', ''], ['Was done', 'WEB-8', '108', 'Task', 'Done', 'Low', 'Website', '107', 'WEB-7', 'Past epic']]
def sheet(head, rows):
    out = io.StringIO(); csv.writer(out).writerows([head, *rows]); return out.getvalue().encode()

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(to='', more='', **ctx):
        pg = browser.new_context(**{'reduced_motion': 'reduce', 'viewport': {'width': 1280, 'height': 900}, **ctx}).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and not re.search('inline style|apply a stylesheet|style-src|status of 400', m.text) else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + more, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(U, page)
        pg.goto(U + '#/login'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])')
        if to is not None: pg.evaluate('location.hash="#/b/%s%s"' % (B, to)); pg.wait_for_selector('#board .title')
        return pg
    def until(pg, js):
        try: pg.wait_for_function('()=>!!(%s)' % js); return True
        except Exception: return False
    row = lambda pg, n: pg.evaluate('__fake.tickets.find(t=>t.num==%d)' % n)
    named = lambda pg, title: pg.evaluate('t=>__fake.tickets.find(x=>x.title===t)', title)
    card = lambda pg, title: pg.locator('.card', has=pg.locator('.title', has_text=title))
    epic = lambda pg, title: pg.locator('.epic', has_text=title)
    def opened(pg, title): pg.locator('#board .title', has_text=title).first.click(); pg.wait_for_selector('#dlg[open]')
    def shut(pg): pg.click('#tclose'); pg.wait_for_selector('#dlg', state='hidden')
    def menu(pg, item): pg.click('#ticket-dots'); pg.click(item)

    # The board
    pg = start(); titles = pg.locator('#board .title').all_inner_texts()
    check('board: epics are not cards, and are not counted', not any('Launch' in t or 'Refit' in t or 'Old epic' in t for t in titles) and len(titles) == 6 and pg.inner_text('#on-count') == '6')
    check('board: a card names its epic, beside its labels', card(pg, 'Order the till').locator('.in-epic').inner_text().replace('\n', '') == 'Epic:Launch the shop' and card(pg, 'Order the till').locator('.label').count() == 2 and card(pg, 'Loose job').locator('.in-epic').count() == 0)
    check('board: and how many of its sub-tasks are done', card(pg, 'Order the till').locator('.parts').get_attribute('title') == '1 of 2 sub-tasks done')
    check('board: a sub-task says what it is part of, and has the same epic', card(pg, 'Test the till').locator('.partof').inner_text() == 'Sub-task of TKT-3 Order the till' and card(pg, 'Order the till').locator('.partof').count() == 0 and card(pg, 'Test the till').locator('.in-epic').count() == 1)
    pg.screenshot(path='shot-epics-board.png')
    pg.select_option('#efilter', label='Launch the shop'); check('filter: an epic shows its tickets and their sub-tasks', sorted(pg.locator('#board .title').all_inner_texts()) == ['Choose a till', 'Order the till', 'Paint signs', 'Ring the printer', 'Test the till'])
    pg.select_option('#efilter', label='No epic'); check('filter: or those without one', pg.locator('#board .title').all_inner_texts() == ['Loose job']); pg.select_option('#efilter', '')
    card(pg, 'Order the till').locator('[data-act=next]').click(); card(pg, 'Order the till').hover(); card(pg, 'Order the till').locator('[data-act=next]').click()
    check('finishing one with work left says so', until(pg, 'document.querySelector("#notice").textContent.includes("TKT-3 moved to Done, but 1 sub-task is still open")'))
    until(pg, '__fake.tickets.find(t=>t.num===3).status==="done"')
    pg.click('#done-dots'); pg.click('#archive-all'); check('archive all: leaves finished epics out of the count', pg.inner_text('#archive-all') == 'Confirm: archive 3 tickets'); pg.click('#archive-all')
    check('archive all: and where they are', until(pg, '__fake.tickets.filter(t=>t.archived).length===3') and not row(pg, 10)['archived'])
    pg.click('#in-epics'); check('archived tickets still count', until(pg, '(document.querySelector(".epic .hint")||{}).textContent==="2 of 3 tickets done"'))

    # The Epics tab
    pg = start('/epics'); check('tab: has its own address', pg.url.endswith('/epics') and pg.get_attribute('#in-epics', 'aria-current') == 'page' and pg.inner_text('#epic-count') == '3' and pg.locator('#views [aria-current]').count() == 1)
    check('tab: finished ones are last, and names are shown as text', pg.locator('.epic .title').all_inner_texts() == ['Launch the shop', 'Refit <b>upstairs</b>', 'Old epic'] and 'Finished' in epic(pg, 'Old epic').inner_text())
    e = epic(pg, 'Launch the shop'); check('tab: says how far it has got, when it is due and who has it', e.locator('.hint').inner_text() == '1 of 3 tickets done' and 'Due 20 May 2099' in e.inner_text() and 'Bob' in e.inner_text() and e.locator('.bar span').evaluate('n=>n.style.width').startswith('33.3'))
    e.locator('[data-act=more]').press('Enter'); rows = e.locator('.plist li')
    check('tab: shows its tickets, finished last, and keeps the keyboard', [rows.nth(i).locator('.title').inner_text() for i in range(rows.count())] == ['Ring the printer', 'Order the till', 'Paint signs'] and 'In progress' in rows.nth(1).inner_text() and rows.nth(1).locator('.parts').count() == 1 and pg.evaluate('document.activeElement.dataset.act') == 'more')
    pg.screenshot(path='shot-epics-tab.png')
    pg.fill('#search', 'printer'); check('tab: a search finds the epic a ticket is in', pg.locator('.epic').count() == 1 and rows.count() == 1); pg.fill('#search', 'zzz'); check('tab: or says there are none', pg.inner_text('#board') == 'No matches'); pg.fill('#search', '')
    check('tab: nothing is left ticked or ready to move', not pg.is_visible('#picked'))
    pg.click('#new'); check('new: the button makes an epic here', pg.inner_text('#dhead') == 'New epic' and pg.is_visible('#tcolour') and not pg.is_visible('#tepic-row') and pg.locator('#status option').all_inner_texts() == ['Open', 'Finished'])
    pg.fill('#title', 'Autumn sale'); pg.select_option('#tcolour', 'pink'); pg.click('#save'); pg.wait_for_selector('#dlg', state='hidden')
    n = named(pg, 'Autumn sale'); check('new: it is saved as one', n['epic'] and n['colour'] == 'pink' and n['column_id'] is None and epic(pg, 'Autumn sale').locator('.hint').inner_text() == 'No tickets yet')
    epic(pg, 'Autumn sale').locator('[data-act=add]').click(); check('new: a ticket added to an epic starts in it', pg.inner_text('#dhead') == 'New ticket' and pg.locator('#tepic option:checked').inner_text() == 'Autumn sale')
    pg.fill('#title', 'Print leaflets'); pg.click('#save'); pg.wait_for_selector('#dlg', state='hidden'); n = named(pg, 'Print leaflets')
    check('new: and is counted', n['parent_id'] == named(pg, 'Autumn sale')['id'] and n['status'] == 'todo' and until(pg, '[...document.querySelectorAll(".epic")].some(e=>/Autumn[^]*0 of 1 ticket done/.test(e.textContent))'))

    # An epic's window
    opened(pg, 'Launch the shop'); check('epic: its window lists its tickets', pg.inner_text('#dhead') == 'Epic TKT-1' and pg.inner_text('#parts-title') == 'Tickets' and pg.inner_text('#pcount') == '1 of 3 done' and pg.locator('#plist li').count() == 3); pg.screenshot(path='shot-epics-epic.png')
    pg.click('#popen'); pg.fill('#ptext', 'tkt-8'); pg.keyboard.press('Enter'); check('epic: a ticket that is here already can be put in it', until(pg, 'document.querySelector("#pcount").textContent==="1 of 4 done"') and row(pg, 8)['parent_id'] == 't1')
    for words, why in [('TKT-8 Loose job', 'already here'), ('TKT-2', 'is an epic'), ('TKT-6', 'already a sub-task of TKT-3'), ('TKT-99', "isn't on this board"), ('TKT-1', 'part of itself')]:
        pg.fill('#ptext', words); pg.click('#padd'); check('epic: %s is refused, and why' % words, why in pg.inner_text('#partmsg') and pg.input_value('#ptext') == words)
    pg.fill('#ptext', ''); pg.locator('#plist .title', has_text='Order the till').click(); check('epic: a ticket in the list opens', pg.inner_text('#dhead') == 'TKT-3' and pg.locator('#tepic option:checked').inner_text() == 'Launch the shop')
    shut(pg); opened(pg, 'Launch the shop'); pg.select_option('#status', label='Finished'); pg.click('#save'); pg.wait_for_selector('#dlg', state='hidden')
    check('epic: finishing it with work left says so', row(pg, 1)['status'] == 'done' and 'TKT-1 is finished, but 3 tickets are still open' in pg.inner_text('#notice')); opened(pg, 'Launch the shop')
    pg.click('#history summary'); check('epic: its history says so', until(pg, 'document.querySelector("#hlist").textContent.includes("finished it")'))
    menu(pg, '#del'); check('epic: deleting it says what is kept', pg.inner_text('#del') == 'Confirm: delete epic and keep its 4 tickets'); pg.click('#del'); pg.wait_for_selector('#dlg', state='hidden')
    check('epic: and its tickets are kept', until(pg, '!__fake.tickets.some(t=>t.num===1)') and row(pg, 3)['parent_id'] is None and row(pg, 7)['parent_id'] == 't3')

    # Sub-tasks
    pg = start(); opened(pg, 'Loose job'); check('sub-tasks: a ticket with none has no box', not pg.is_visible('#parts') and pg.is_visible('#tepic'))
    menu(pg, '#part-add'); check('sub-tasks: the menu adds one', pg.evaluate('document.activeElement.id') == 'ptext'); pg.keyboard.type('Ask Bob'); pg.keyboard.press('Enter'); until(pg, 'document.querySelector("#plist li")'); pg.keyboard.type('Ask Sue'); pg.keyboard.press('Enter')
    check('sub-tasks: several can be typed in a row', until(pg, 'document.querySelector("#pcount").textContent==="0 of 2 done"') and named(pg, 'Ask Sue')['parent_id'] == 't8' and named(pg, 'Ask Bob')['status'] == 'todo')
    pg.keyboard.type('Not added'); pg.click('#tclose'); check('sub-tasks: closing with one half typed asks first', pg.is_visible('#sure')); pg.click('#sure-stay'); menu_ok = pg.input_value('#ptext') == 'Not added'
    pg.fill('#title', 'Loose job 2'); pg.click('#save'); pg.wait_for_selector('#dlg', state='hidden'); check('sub-tasks: saving the ticket adds it', menu_ok and named(pg, 'Not added')['parent_id'] == 't8' and card(pg, 'Loose job 2').locator('.parts').get_attribute('title') == '0 of 3 sub-tasks done')
    opened(pg, 'Ask Bob'); check('sub-task: says what it is part of, and has no epic of its own to pick', pg.inner_text('#tpart') == 'TKT-8 Loose job 2' and not pg.is_visible('#tepic-row')); pg.screenshot(path='shot-epics-sub.png')
    pg.click('#ticket-dots'); check('sub-task: can not have its own', not pg.is_visible('#part-add') and pg.is_visible('#part-off')); pg.keyboard.press('Escape')
    pg.fill('#title', 'Ask Bob today'); pg.click('#tpart'); check('sub-task: changes are not lost by opening another', pg.inner_text('#dhead') != 'TKT-8' and 'Save or cancel' in pg.inner_text('#tmsg'))
    menu(pg, '#part-off'); check('sub-task: can become an ordinary ticket, keeping what was typed', until(pg, 'document.querySelector("#tpart-row").hidden') and pg.is_visible('#tepic-row') and pg.input_value('#title') == 'Ask Bob today' and named(pg, 'Ask Bob')['parent_id'] is None)
    pg.select_option('#tepic', label='Launch the shop'); pg.click('#save'); pg.wait_for_selector('#dlg', state='hidden'); check('ticket: can be put in an epic', named(pg, 'Ask Bob today')['parent_id'] == 't1' and card(pg, 'Ask Bob today').locator('.in-epic').count() == 1)
    opened(pg, 'Test the till'); menu(pg, '#part-off'); check('sub-task: taken out, it stays in the same epic', until(pg, 'document.querySelector("#tpart-row").hidden') and pg.locator('#tepic option:checked').inner_text() == 'Launch the shop' and row(pg, 7)['parent_id'] == 't1' and not pg.is_visible('#save')); shut(pg)
    opened(pg, 'Order the till'); pg.click('#popen'); pg.evaluate('__fake.fail={code:"XX000",message:"broken",op:"insert"}'); pg.fill('#ptext', 'Will fail'); pg.click('#padd')
    check('sub-tasks: a failure keeps the words and says so', until(pg, '!document.querySelector("#partmsg").hidden') and pg.input_value('#ptext') == 'Will fail'); pg.evaluate('__fake.fail=null'); pg.fill('#ptext', ''); shut(pg)
    pg.evaluate('__fake.tickets.push({...__fake.tickets.find(t=>t.num===5),id:"t50",num:50,title:"From Bob",parent_id:"t2",updated_at:new Date().toISOString()});__fake.ping()')
    check('live: a team-mate adding one shows up', until(pg, '[...document.querySelectorAll(".card")].some(c=>/From Bob/.test(c.textContent)&&/Refit/.test(c.textContent))'))
    pg.evaluate('__fake.tickets=__fake.tickets.filter(t=>t.num!==2);__fake.tickets.find(t=>t.num===50).parent_id=null;__fake.ping()'); check('live: and so does deleting an epic', until(pg, '![...document.querySelectorAll("#efilter option")].some(o=>/Refit/.test(o.text))'))

    # Hiding sub-tasks
    subs = "document.querySelector('#subs-box').innerText.trim()"
    pg = start(); seen = lambda: sorted(pg.locator('#board .title').all_inner_texts())
    check('hide: sub-tasks are shown at first', not pg.is_checked('#subs') and 'Test the till' in seen() and pg.evaluate(subs) == 'Hide sub-tasks')
    card(pg, 'Test the till').locator('[data-act=pick]').check(force=True); card(pg, 'Loose job').locator('[data-act=pick]').check(force=True); pg.focus('#subs'); pg.keyboard.press('Space')
    check('hide: takes them off the board and out of its count, and says how many', seen() == ['Loose job', 'Order the till', 'Paint signs', 'Ring the printer'] and pg.inner_text('#on-count') == '4' and pg.evaluate(subs) == 'Hide sub-tasks (2)' and pg.evaluate('document.activeElement.id') == 'subs')
    check('hide: their ticket still shows how far they have got', card(pg, 'Order the till').locator('.parts').count() == 1)
    check('hide: a ticked one that is hidden is not moved', pg.inner_text('#pick-count') == '1 ticket selected'); pg.select_option('#pick-to', label='Review'); pg.click('#pick-go')
    check('hide: only the one showing moves', until(pg, '__fake.tickets.find(t=>t.num===8).status==="review"') and row(pg, 7)['status'] == 'todo'); pg.click('#pick-clear') if pg.is_visible('#pick-clear') else None
    pg.fill('#search', 'test the'); check('hide: a search says when it only found hidden ones', pg.locator('.card').count() == 0 and pg.evaluate(subs) == 'Hide sub-tasks (1)'); pg.fill('#search', '')
    pg.click('#in-calendar'); pg.wait_for_selector('.cal'); check('hide: is not on the calendar', not pg.is_visible('#subs-box')); pg.click('#in-epics'); pg.wait_for_selector('.epic'); check('hide: or the Epics tab', not pg.is_visible('#subs-box'))
    pg.evaluate('location.reload()'); pg.wait_for_timeout(600); check('hide: it is remembered', pg.evaluate('localStorage.getItem("hide-subs")') == 'yes')
    pg = start(more='localStorage.setItem("hide-subs","yes");'); check('hide: when the page opens again too', pg.is_checked('#subs') and pg.locator('.card').count() == 4); pg.screenshot(path='shot-epics-hide.png')
    pg.evaluate('__fake.tickets.find(t=>t.num===3).archived=true;__fake.ping()'); check('hide: one whose ticket is archived is shown, so it is not lost', until(pg, '/Test the till/.test(document.querySelector("#board").textContent)'))
    pg = start(more='__fake.tickets=__fake.tickets.filter(t=>t.parent_id!=="t3");'); check('hide: is not offered on a board with no sub-tasks', not pg.is_visible('#subs-box'))

    # Everywhere else
    pg.click('#in-calendar'); check('calendar: an epic without a date is not counted as a ticket', until(pg, '/open tickets with no due date/.test(document.querySelector("#cal-note").textContent)') and int(re.search(r'(\d+) open tickets with no due', pg.inner_text('#cal-note')).group(1)) == pg.evaluate('__fake.tickets.filter(t=>!t.epic&&!t.due_date&&!t.archived&&t.status!=="done").length'))
    pg = start('/1'.replace('/1', '/epics')); pg.evaluate('location.hash="#/b/%s/1"' % B); pg.wait_for_selector('#dlg[open]'); check('address: an epic opens on its tab', pg.inner_text('#dhead') == 'Epic TKT-1'); shut(pg); check('address: and that is where it is left', pg.url.endswith('/epics'))
    pg.click('#find-link'); pg.fill('#find-words', 'launch'); check('search: an epic says it is one', until(pg, '/Epic/.test(document.querySelector("#find-list").textContent)'))
    pg = start(None, '__fake.tickets=__fake.tickets.filter(t=>!t.epic);__fake.tickets.forEach(t=>{if(t.parent_id!=="t3")t.parent_id=null});'); pg.evaluate('location.hash="#/b/%s/epics"' % B); check('tab: explains itself when there are none', until(pg, '/No epics yet/.test(document.querySelector("#board").textContent)') and not pg.is_visible('#efilter'))
    pg = start('/epics', '__fake.billing=true;__fake.boards[0].created_by="x";__fake.team.owner="u:b@x.com";'); check('read only: nothing can be added', pg.is_disabled('#new') and pg.locator('.epic [data-act=add]:enabled').count() == 0); opened(pg, 'Launch'); check('read only: or changed', not pg.is_visible('#popen') and pg.is_disabled('#tcolour'))

    # From Jira
    def jira(pg, head, rows, board=''):
        if not pg.is_visible('#import-open'): pg.click(':is(#boards-link,.back):visible')
        pg.click('#import-open'); pg.set_input_files('#jfile', [{'name': 'jira.csv', 'mimeType': 'text/csv', 'buffer': sheet(head, rows)}]); pg.wait_for_selector('#jgo')
        if board: pg.select_option('#jboard', label=board); pg.wait_for_timeout(200)
    def go(pg): pg.click('#jgo'); pg.wait_for_selector('#jdlg', state='hidden'); pg.wait_for_selector('#board .title')
    up = lambda pg, title: pg.evaluate('t=>{const x=__fake.tickets.find(x=>x.title===t),u=x&&__fake.tickets.find(y=>y.id===x.parent_id);return u?u.title:null}', title)
    pg = start(None); jira(pg, HEAD, ROWS); notes = pg.inner_text('#jnotes')
    check('jira: says what was found, and what will not be linked', pg.inner_text('#jfound') == 'Found 8 tickets in Website, including 2 epics and 2 sub-tasks.' and '1 ticket is part of something' in notes and 'cards of their own' in notes and 'Epics tab' in notes)
    check("jira: an epic's status is not offered as a column", sorted(pg.locator('#jstatus select').evaluate_all('l=>l.map(s=>s.dataset.value)')) == ['Done', 'To Do']); pg.screenshot(path='shot-epics-jira.png'); go(pg)
    check('jira: epics, tickets and sub-tasks are linked', named(pg, 'Ship it')['epic'] and named(pg, 'Ship it')['status'] == 'todo' and up(pg, 'Build page') == 'Ship it' and up(pg, 'Write words') == up(pg, 'Draw logo') == 'Build page' and up(pg, 'On its own') is None)
    check('jira: a finished epic is finished', named(pg, 'Past epic')['status'] == 'done' and named(pg, 'Past epic')['epic'] and up(pg, 'Was done') == 'Past epic')
    check('jira: one whose parent is not there says so instead', up(pg, 'Lost one') is None and named(pg, 'Lost one')['description'].startswith('Part of: Not in the file') and 'Part of' not in named(pg, 'Write words')['description'])
    check('jira: epics make no columns', pg.locator('.col h2 .name').all_inner_texts() == ['To do', 'Done'])
    pg.screenshot(path='shot-epics-jira-board.png')
    jira(pg, HEAD, ROWS, 'Website'); go(pg); check('jira: again changes nothing', until(pg, '/Nothing new to import/.test(document.querySelector("#notice").textContent)') and pg.evaluate('__fake.tickets.filter(t=>/From Jira/.test(t.description)).length') == 8)
    # Brought in before epics and sub-tasks were here
    pg.evaluate('__fake.tickets.forEach(t=>{if(/From Jira/.test(t.description)){t.parent_id=null;if(t.epic){t.epic=false;t.status="todo"}}});__fake.ping()'); jira(pg, HEAD, ROWS, 'Website'); go(pg)
    check('jira: again joins up tickets imported before', until(pg, '/tickets already here were linked up/.test(document.querySelector("#notice").textContent)') and named(pg, 'Ship it')['epic'] and up(pg, 'Write words') == 'Build page' and up(pg, 'Build page') == 'Ship it'); print('   it said:', pg.inner_text('#notice').strip())
    pg.evaluate('__fake.tickets.find(t=>t.title==="Write words").parent_id=null;__fake.tickets.find(t=>t.title==="On its own").parent_id=__fake.tickets.find(t=>t.title==="Past epic").id')
    # Only the epic's key, in the older column, and the parent's ID with no key
    pg = start(None); jira(pg, ['Summary', 'Issue key', 'Issue id', 'Issue Type', 'Status', 'Parent id', 'Custom field (Epic Link)'], [['Big', 'OLD-1', '1', 'Epic', 'To Do', '', ''], ['Mid', 'OLD-2', '2', 'Story', 'To Do', '', 'OLD-1'], ['Small', 'OLD-3', '3', 'Sub-task', 'To Do', '2', '']]); go(pg)
    check('jira: older exports are linked too', up(pg, 'Mid') == 'Big' and up(pg, 'Small') == 'Mid')
    # Jira's "my defaults" export has the type but nothing about parents
    pg = start(None); jira(pg, ['Work type', 'Issue key', 'Issue id', 'Summary', 'Status'], [['Task', 'D-1', '1', 'Main', 'To Do'], ['Subtask', 'D-2', '2', 'Bit', 'To Do'], ['Sub-task', 'D-3', '3', 'Bob', 'To Do']])
    check('jira: says so when the file leaves out what sub-tasks belong to', any(x.startswith("2 sub-tasks will be ordinary tickets, because this file doesn't say") for x in pg.locator('#jnotes li').all_inner_texts()) and 'all fields' in pg.inner_text('#jnotes'))
    # A level above epics, and an epic with another name
    pg = start(None); jira(pg, HEAD, [['Goal', 'T-1', '1', 'Initiative', 'To Do', '', 'T', '', '', ''], ['Ep', 'T-2', '2', 'Epic', 'To Do', '', 'T', '1', 'T-1', 'Goal'], ['Feat', 'T-3', '3', 'Feature', 'To Do', '', 'T', '', '', ''], ['St', 'T-4', '4', 'Story', 'To Do', '', 'T', '3', 'T-3', 'Feat'], ['Su', 'T-5', '5', 'Subtask', 'To Do', '', 'T', '4', 'T-4', 'St'], ['Loop', 'T-6', '6', 'Task', 'To Do', '', 'T', '6', 'T-6', 'Loop']]); go(pg)
    check('jira: a level above epics stays as words', up(pg, 'Ep') is None and named(pg, 'Ep')['description'].startswith('Part of: Goal') and not named(pg, 'Goal')['epic'])
    check('jira: three levels are kept whatever the top one is called', named(pg, 'Feat')['epic'] and up(pg, 'St') == 'Feat' and up(pg, 'Su') == 'St' and up(pg, 'Loop') is None)
    pg = start(None); jira(pg, HEAD, ROWS); pg.locator('#jstatus select[data-value="To Do"]').select_option(''); go(pg)
    check('jira: a parent that was left out is named in words', named(pg, 'Build page') is None and up(pg, 'Draw logo') is None and named(pg, 'Draw logo')['description'].startswith('Part of: Build page'))

    # Small screens and dark
    for w, dark in [(320, False), (390, True), (768, False)]:
        ctx = dict(viewport={'width': w, 'height': 800}, color_scheme='dark' if dark else 'light', has_touch=w < 700)
        wide = lambda pg: pg.evaluate('document.documentElement.scrollWidth<=innerWidth')
        pg = start('/epics', **ctx); pg.locator('.epic [data-act=more]').first.click(); ok = wide(pg); pg.screenshot(path='shot-epics-tab-%d.png' % w); opened(pg, 'Launch'); pg.wait_for_timeout(200); ok = ok and wide(pg) and pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))'); pg.screenshot(path='shot-epics-epic-%d.png' % w)
        shut(pg); pg.click('#on-board'); pg.wait_for_selector('.card'); ok = ok and wide(pg); pg.screenshot(path='shot-epics-board-%d.png' % w)
        check('fits at %dpx, and all four tabs can be seen' % w, ok and pg.evaluate('[...document.querySelectorAll("#views a")].every(a=>{const r=a.getBoundingClientRect();return r.left>=0&&r.right<=innerWidth})'))
    browser.close()
check('no errors on any page', not errors); print('\n'.join(errors[:5]))
print('%d of %d passed' % (sum(results), len(results))); sys.exit(0 if all(results) else 1)
