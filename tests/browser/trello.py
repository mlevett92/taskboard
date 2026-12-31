"""Importing a board from Trello: the window, what comes across, and importing again.
Needs playwright, like e2e.py. Run: python3 tests/browser/trello.py"""
import functools, http.server, json, os, re, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0])
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};'
SEED = '__fake.n=100;__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("p@x.com","Priya");'
L, C, K, M = lambda i, name, pos, **k: {'id': i, 'name': name, 'pos': pos, 'closed': False, **k}, [], [], [{'id': 'm1', 'fullName': 'Priya', 'username': 'pri'}, {'id': 'm2', 'fullName': 'Tom Reed', 'username': 'tom'}]
LISTS = [L('l2', 'Doing now', 200), L('l1', '📥 Ideas', 100), L('l4', 'Finished', 400), L('l3', 'Waiting', 300), L('l9', 'Old list', 50, closed=True), L('l5', 'Empty', 500)]
def card(n, name, to, **k): return {'id': 'c%d' % n, 'shortLink': 'Abcd%04d' % n, 'name': name, 'desc': '', 'idList': to, 'pos': n, 'closed': False, 'due': None, 'dueComplete': False, 'idMembers': [], 'labels': [], **k}
MD = """# Plan ##
Some *slanted*, __strong__ and **bold** words, 2 * 3 * 4, `code` and ~~gone~~.

---
* one
* two
1. first
> said
[https://example.com/a_b](https://example.com/a_b "smartCard-inline") and [the page](https://example.com/x_(y)) ![shot](https://trello.com/s.png)
Escaped \\*star\\* and 1\\. <https://kanbarn.com>"""
CARDS = [card(1, 'Second idea', 'l1', pos=20), card(2, 'First idea', 'l1', pos=10, labels=[{'name': '', 'color': 'green_dark'}, {'name': 'Shop', 'color': 'sky'}]),
    card(3, 'Whole card', 'l2', desc=MD, due='2027-05-14T10:00:00.000Z', idMembers=['m1', 'm2', 'gone'], labels=[{'name': 'shop', 'color': 'sky'}]),
    card(4, 'Ticked already', 'l3', dueComplete=True, due='2027-01-02T10:00:00.000Z'), card(5, 'All done', 'l4', idMembers=['m2']),
    card(6, '<img src=x onerror=alert(1)>', 'l3'), card(7, 'Archived', 'l1', closed=True), card(8, 'On an old list', 'l9'), card(9, 'Template', 'l1', isTemplate=True), card(10, ' ', 'l1')]
item = lambda name, pos, done=False: {'name': name, 'pos': pos, 'state': 'complete' if done else 'incomplete'}
CHECKS = [{'id': 'k2', 'idCard': 'c3', 'name': 'After', 'pos': 2, 'checkItems': [item('Tidy up', 1)]}, {'id': 'k1', 'idCard': 'c3', 'name': 'Before', 'pos': 1, 'checkItems': [item('Ring **Sam**', 2), item('Measure', 1, True)]},
    {'id': 'k3', 'idCard': 'c6', 'name': 'Checklist', 'pos': 1, 'checkItems': [item('Step %d' % i, i) for i in range(1, 54)]}]
BOARD = {'id': 'b', 'name': 'Village hall', 'lists': LISTS, 'cards': CARDS, 'checklists': CHECKS, 'members': M, 'labels': [], 'actions': []}

results, errors = [], []
def check(name, ok): results.append(bool(ok)); print('PASS' if ok else 'FAIL', name)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(more='', **ctx):
        pg = browser.new_context(**{'reduced_motion': 'reduce', 'timezone_id': 'Europe/London', **ctx}).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and not re.search('inline style|apply a stylesheet|style-src|status of 400', m.text) else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + more, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(U, page)
        pg.goto(U + '#/login'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])')
        return pg
    def give(pg, data, name='board.json'): pg.set_input_files('#jfile', [{'name': name, 'mimeType': 'application/json', 'buffer': data if isinstance(data, bytes) else json.dumps(data).encode()}])
    def says(pg, sel, words):
        try: pg.wait_for_function('([s,w])=>document.querySelector(s).textContent.includes(w)', arg=[sel, words]); return True
        except Exception: print('   it said:', pg.text_content(sel)); return False
    fields = lambda pg, q: pg.evaluate('q=>Object.fromEntries([...document.querySelectorAll(q+" select")].map(s=>[s.dataset.value,s.selectedOptions[0].text]))', q)
    pick = lambda pg, name: pg.locator('#jstatus select[data-value="%s"]' % name)
    heads = lambda pg: [re.sub(r'\d+$', '', x.split('\n')[0]).strip() for x in pg.locator('#board .col h2').all_inner_texts()]
    ticket = lambda pg, title: pg.evaluate('t=>{const x=__fake.tickets.find(x=>x.title===t);return x&&{...x,col:(__fake.columns.find(c=>c.id===x.column_id)||{}).name,tags:x.label_ids.map(i=>{const l=__fake.labels.find(l=>l.id===i);return l.name+":"+l.colour}),list:__fake.steps.filter(s=>s.ticket_id===x.id).map(s=>[s.body,s.done])}}', title)
    boards = lambda pg: pg.evaluate('__fake.boards.length')
    def go(pg): pg.click('#jgo'); pg.wait_for_selector('#board-view:not([hidden]) .card')
    def home(pg): pg.click(':is(#boards-link,.back):visible'); pg.wait_for_selector('.bcard >> visible=true'); pg.click('#import-open')

    # Choosing a file
    pg = start(viewport={'width': 1280, 'height': 900}); pg.click('#import-open')
    check('start: Trello first, with what to do there', pg.is_visible('#how-trello') and not pg.is_visible('#how-jira') and pg.is_visible('#jpick') and not pg.is_visible('#jgo')); pg.screenshot(path='shot-trello-start.png')
    pg.focus('#jfrom input:checked'); pg.keyboard.press('ArrowRight'); check('start: the keyboard changes it to Jira', pg.is_visible('#how-jira') and not pg.is_visible('#how-trello')); pg.check('#jfrom [value=Trello]')
    for name, data in [('not JSON', b'Card Name,List\nx,y\n'), ('cut short', b'{"cards":['), ('something else', {'name': 'x'}), ('a list', []), ('null', b'null')]:
        give(pg, data); check('wrong file: %s is explained' % name, says(pg, '#jmsg', "doesn't look like a Trello board") and pg.is_visible('#jpick')); pg.evaluate('document.querySelector("#jmsg").textContent=""')
    give(pg, {**BOARD, 'cards': []}); check('wrong file: no cards', says(pg, '#jmsg', 'no cards on that board'))
    give(pg, {**BOARD, 'cards': [CARDS[6]]}); check('wrong file: only archived cards', says(pg, '#jmsg', 'Every card on that board is archived'))
    give(pg, {**BOARD, 'cards': [card(i, 'x', 'l1') for i in range(2001)]}); check('wrong file: too many cards', says(pg, '#jmsg', '2,001 tickets') and says(pg, '#jmsg', 'Archive the cards'))

    # Checking it
    pg.check('#jfrom [value=Jira]'); give(pg, BOARD); pg.wait_for_selector('#jgo')
    check('check: a Trello file works whichever was picked', pg.inner_text('#jtitle') == 'Import from Trello' and pg.inner_text('#jfound') == 'Found 6 tickets in Village hall.' and pg.input_value('#jname') == 'Village hall')
    check('check: lists are in their own order', list(fields(pg, '#jstatus').items()) == [(n, 'New column') for n in ['📥 Ideas', 'Doing now', 'Waiting', 'Finished']])
    check('check: people are matched by name', fields(pg, '#jpeople') == {'Priya': 'Priya', 'Tom Reed': 'New person to invite'})
    notes = pg.inner_text('#jnotes'); check('check: says what is left out', all(w in notes for w in ['Comments and attached files stay in Trello', '2 archived cards', '1 template card ', '1 card has more than one person', "3 checklist steps won't fit", '1 card without a title']) and 'Jira' not in pg.inner_text('#jdlg'))
    check('check: asks about cards marked complete', '1 card marked complete' in pg.inner_text('#jended-row') and pg.is_checked('#jended') and not pg.is_visible('#jsprint-row')); pg.screenshot(path='shot-trello-check.png')
    pick(pg, 'Waiting').select_option('done'); check('check: and not if their list is going to a finished column', not pg.is_visible('#jended-row')); pick(pg, 'Waiting').select_option('new')

    # What comes across
    n = boards(pg); go(pg)
    check('import: says so', says(pg, '#notice', '6 tickets imported from Trello') and says(pg, '#notice', 'Invite the people from Trello'))
    check('import: a new board with the lists as columns, in order', boards(pg) == n + 1 and pg.inner_text('#board-name') == 'Village hall' and heads(pg) == ['📥 Ideas', 'Doing now', 'Waiting', 'Finished'])
    check('import: cards are numbered in the order they were in', pg.evaluate('__fake.tickets.map(t=>t.title)') == ['First idea', 'Second idea', 'Whole card', 'Ticked already', '<img src=x onerror=alert(1)>', 'All done'])
    w = ticket(pg, 'Whole card')
    check('import: a card comes across whole', w['col'] == 'Doing now' and w['status'] == 'doing' and w['assignee_id'] == 'u:p@x.com' and w['due_date'] == '2027-05-14' and w['priority'] == 'Medium')
    check('import: the description keeps its formatting', w['description'] == 'Also for: Tom Reed\n\n**Plan**\nSome _slanted_, **strong** and **bold** words, 2 * 3 * 4, code and gone.\n\n- one\n- two\n1. first\nsaid\nhttps://example.com/a_b and [the page](https://example.com/x_(y)) [shot](https://trello.com/s.png)\nEscaped *star* and 1. https://kanbarn.com\n\nFrom Trello: https://trello.com/c/Abcd0003')
    check('import: checklists are joined, in order, with their ticks', w['list'] == [['Before: Measure', True], ['Before: Ring Sam', False], ['After: Tidy up', False]] and (w['steps'], w['steps_done']) == (3, 1))
    check('import: one checklist needs no name, and stops at 50', [s[0] for s in ticket(pg, '<img src=x onerror=alert(1)>')['list']] == ['Step %d' % i for i in range(1, 51)])
    check('import: labels keep their colours, and those without a name get one', sorted(ticket(pg, 'First idea')['tags']) == ['Dark green:green', 'Shop:teal'] and w['tags'] == ['Shop:teal'] and pg.evaluate('__fake.labels.length') == 2)
    check('import: a card marked complete goes to the finished list', ticket(pg, 'Ticked already')['col'] == 'Finished' and ticket(pg, 'Ticked already')['status'] == 'done')
    check('import: someone new keeps their name', ticket(pg, 'All done')['assignee'] == 'Tom Reed' and pg.evaluate('__fake.expected.map(p=>p.name)') == ['Tom Reed'])
    check('import: titles are shown as text', pg.locator('.card img').count() == 0 and pg.locator('.card .title', has_text='<img').count() == 1); pg.screenshot(path='shot-trello-board.png')
    check('import: cards on the board leave out the link back', 'From Trello' not in pg.inner_text('#board') and pg.locator('.card .about').count() == 1)
    pg.locator('.card .title', has_text='Whole card').click(); pg.wait_for_selector('#dlg[open]'); pg.wait_for_timeout(200)
    check('import: the ticket links back to the card', pg.locator('#desc a[href="https://trello.com/c/Abcd0003"]').count() == 1); pg.screenshot(path='shot-trello-ticket.png'); pg.keyboard.press('Escape')

    # Again, onto the same board
    home(pg); check('again: starts afresh', pg.is_visible('#jpick') and pg.inner_text('#jtitle') == 'Import'); give(pg, {**BOARD, 'cards': CARDS + [card(11, 'New since', 'l5')]}); pg.wait_for_selector('#jgo')
    pg.select_option('#jboard', label='Village hall'); pg.wait_for_function('()=>document.querySelector("#jstatus select").selectedOptions[0].text.includes("Ideas")')
    check('again: lists match the columns already there', fields(pg, '#jstatus') == {'📥 Ideas': '📥 Ideas', 'Doing now': 'Doing now', 'Waiting': 'Waiting', 'Finished': 'Finished', 'Empty': 'New column'}); go(pg)
    check('again: only what is new is added', says(pg, '#notice', '1 ticket imported from Trello. 6 tickets were already on this board') and pg.evaluate('__fake.tickets.length') == 7 and ticket(pg, 'New since')['col'] == 'Empty')

    # Cards marked complete, left where they are, or with nowhere finished to go
    home(pg); give(pg, {**BOARD, 'name': 'Kept'}); pg.wait_for_selector('#jgo'); pg.uncheck('#jended'); go(pg)
    check('complete: can be left in their list', pg.evaluate('__fake.tickets.filter(t=>t.title=="Ticked already").pop().status') != 'done')
    home(pg); give(pg, {**BOARD, 'name': 'Two', 'cards': CARDS[:4]}); pg.wait_for_selector('#jgo'); go(pg)
    check('complete: with no finished list, they go to Done', pg.inner_text('#board-name') == 'Two' and heads(pg) == ['📥 Ideas', 'Doing now', 'Done'] and pg.locator('.col', has_text='Done').locator('.card', has_text='Ticked already').count() == 1)

    # Part way through, then again. Long checklists go in smaller lots
    big = {**BOARD, 'name': 'Big', 'lists': [L('z', 'Zed', 1), L('y', 'Done', 2), L('x', 'Ay', 3)], 'cards': [card(i, 'Job %d' % i, 'zyx'[(i - 100) // 50]) for i in range(100, 250)],
        'checklists': [{'id': 'k%d' % i, 'idCard': 'c%d' % i, 'name': 'c', 'pos': 1, 'checkItems': [item('s%d' % j, j) for j in range(40)]} for i in range(100, 130)]}
    home(pg); give(pg, big); pg.wait_for_selector('#jgo'); n = boards(pg); pg.evaluate('__fake.failAfter=2'); pg.click('#jgo')
    check('part way: says how many got there, with no warning about repeats', says(pg, '#jmsg', '12 tickets were added. Importing again adds the rest.'))
    pg.evaluate('__fake.failAfter=null'); go(pg); jobs = pg.evaluate('__fake.tickets.filter(t=>/^Job/.test(t.title)).map(t=>t.title)')
    check('part way: trying again adds the rest once each, to the same board', says(pg, '#notice', '138 tickets imported from Trello. 12 tickets were already') and len(jobs) == len(set(jobs)) == 150 and boards(pg) == n + 1)
    check('part way: columns still follow the lists, even with Done in the middle', heads(pg) == ['Zed', 'Done', 'Ay'])
    ms = pg.evaluate('''() => { const cards = [...Array(2000)].map((_, i) => ({ id: "c" + i, shortLink: "Abcd" + i, name: "x", idList: "l", pos: i, desc: "*[(_`#".repeat(2600) })), s = performance.now(); Trello.read(JSON.stringify({ name: "b", lists: [{ id: "l", name: "L", pos: 1 }], cards })); return performance.now() - s; }''')
    check('speed: 2,000 awkward descriptions are read quickly (%d ms)' % ms, ms < 5000)
    odd = pg.evaluate('''() => Trello.read(JSON.stringify({ name: 5, lists: [null, { id: "l" }], cards: [null, { idList: "l", name: "a", desc: 7, labels: "x", idMembers: null, due: "nope", shortLink: "../evil" }], members: {}, checklists: [{ idCard: null, checkItems: 3 }] }))''')
    check('odd: missing and strange parts do no harm', len(odd['tickets']) == 1 and odd['tickets'][0]['key'] == '' and odd['tickets'][0]['status'] == 'No name' and odd['badDates'] == 1)
    late = start(timezone_id='Australia/Sydney').evaluate('b => Trello.read(b).tickets.find(t => t.due && t.title == "x").due', json.dumps({**BOARD, 'cards': [card(1, 'x', 'l1', due='2027-05-14T20:00:00.000Z')]}))
    check('dates: the day is the one it is here', late == '2027-05-15')

    for name, w, h, dark in [('phone', 390, 844, 0), ('small', 320, 700, 1)]:
        pg = start(viewport={'width': w, 'height': h}, color_scheme='dark' if dark else 'light'); fits = lambda: pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#jdlg"))')
        pg.click('#import-open'); one = fits(); pg.screenshot(path='shot-trello-start-%s.png' % name); give(pg, BOARD); pg.wait_for_selector('#jgo'); check('fits on %s' % name, one and fits()); pg.screenshot(path='shot-trello-check-%s.png' % name)
    browser.close()

for e in errors: print('ERROR', e)
print('%d of %d passed' % (sum(results), len(results))); sys.exit(0 if all(results) and not errors else 1)
