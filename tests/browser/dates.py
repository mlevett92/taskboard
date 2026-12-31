"""The calendar on each board: tickets on the day they're due, dragging, Undo and phones.
Needs playwright, like e2e.py. Run: python3 tests/browser/dates.py
(It isn't called calendar.py because Python has its own file of that name.)"""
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
# Today is Tuesday 4 May 2027. That month starts on a Saturday, so its calendar runs from 26 April to 6 June.
SEED = '''__fake.n=100;__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
{const at="2027-04-20T09:00:00Z",b="%s";
__fake.boards=[[b,"Spring jobs"],[b.slice(0,-1)+"b","Shop refit"]].map(([id,name])=>({id,name,colour:"green",created_by:"u:a@x.com",ticket_counter:30,created_at:at,updated_at:at}));
__fake.tickets=[[1,"Late job","doing","High","2027-05-03","a"],[2,"Today job","todo","Medium","2027-05-04","b"],[3,"Finished job","done","Urgent","2027-05-04","a"],
[4,"Kept for later","backlog","Low","2027-05-20",""],[5,"April job","todo","Low","2027-04-28",""],[6,"June job","review","Low","2027-06-15",""],[7,"No date","todo","Low",null,""],
...[8,9,10,11,12,13].map(n=>[n,"Busy "+n,"todo","Low","2027-05-12",""])]
.map(([num,title,status,priority,due_date,who])=>({id:"t"+num,board_id:b,num,title,description:"",status,priority,assignee:"",assignee_id:who?"u:"+who+"@x.com":null,due_date,label_ids:[],created_by:"u:a@x.com",created_at:at,updated_at:at}));}''' % B
results, errors = [], []
def check(name, ok): results.append(bool(ok)); print('PASS' if ok else 'FAIL', name)
def until(pg, js, ms=5000):
    for _ in range(ms // 25):
        if pg.evaluate(js): return
        pg.wait_for_timeout(25)
    raise AssertionError('timed out waiting for ' + js)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(to='/calendar', more='', **ctx):
        pg = browser.new_context(**ctx).new_page(); pg.set_default_timeout(8000); pg.clock.set_fixed_time('2027-05-04T10:00:00Z')
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and not re.search('inline style|apply a stylesheet|style-src|status of 400', m.text) else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + more, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(U, page)
        pg.goto(U + '#/login'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])')
        pg.evaluate('location.hash="#/b/%s%s"' % (B, to)); pg.wait_for_selector('.dcard' if to else '.card')
        return pg
    day = lambda pg, d: pg.locator('#board [data-day="%s"]' % d)
    def drag(pg, name, to): pg.wait_for_timeout(300); pg.locator('.dcard', has_text=name).drag_to(to)   # once it has stopped sliding
    names = lambda pg, d: day(pg, d).locator('.name').all_inner_texts()
    due = lambda pg, n: pg.evaluate('__fake.tickets.find(t=>t.num==%d).due_date' % n)
    focus = lambda pg: pg.evaluate('document.activeElement.id||document.activeElement.dataset.act')

    pg = start('', viewport={'width': 1280, 'height': 900})
    pg.click('#in-calendar'); pg.wait_for_selector('.dcard')
    check('its tab opens it, at its own address', pg.url.endswith(B + '/calendar') and pg.get_attribute('#in-calendar', 'aria-current') == 'page' and pg.locator('#views [aria-current]').count() == 1 and pg.locator('.col').count() == 0)
    check('it starts on this month, in whole weeks from Monday', pg.inner_text('#cal-month') == 'May 2027' and pg.locator('#board th').first.inner_text() == 'Mon' and pg.locator('#board td').count() == 42 and pg.locator('#board td').first.get_attribute('data-day') == '2027-04-26')
    check('today is marked', pg.locator('#board [aria-current=date]').get_attribute('data-day') == '2027-05-04')
    check('tickets are on their due date, finished ones last', names(pg, '2027-05-04') == ['Today job', 'Finished job'] and 'finished' in day(pg, '2027-05-04').locator('.dcard').nth(1).get_attribute('class'))
    check('a late one says so in words, and which column it is in', day(pg, '2027-05-03').locator('.in').inner_text().split('\n') == ['Overdue', 'In progress'] and day(pg, '2027-05-04').locator('.late').count() == 0)
    check('the backlog is on it too', names(pg, '2027-05-20') == ['Kept for later'] and day(pg, '2027-05-20').locator('.in').inner_text() == 'Backlog')
    check('days either side of the month show their tickets', names(pg, '2027-04-28') == ['April job'])
    check('it says how many have no date', pg.inner_text('#cal-note') == '1 open ticket with no due date')
    pg.wait_for_timeout(350); pg.screenshot(path='shot-dates.png')
    busy = day(pg, '2027-05-12'); check('a busy day shows three, then a button', busy.locator('.dcard').count() == 3 and busy.locator('.more').inner_text().startswith('3 more'))
    busy.locator('.more').press('Enter'); check('which shows them all, and keeps the keyboard', busy.locator('.dcard').count() == 6 and focus(pg) == 'more'); busy.locator('.more').press('Enter'); check('and fewer again', busy.locator('.dcard').count() == 3)

    pg.click('#cal-next'); check('next month', pg.inner_text('#cal-month') == 'June 2027' and names(pg, '2027-06-15') == ['June job'] and focus(pg) == 'cal-next')
    pg.click('#cal-next'); check('a month with nothing in it says so', pg.inner_text('#cal-note').startswith('Nothing due this month · 12 tickets due in other months'))
    for _ in range(7): pg.click('#cal-back')
    check('back past the new year', pg.inner_text('#cal-month') == 'December 2026'); pg.click('#cal-today'); check('Today comes back', pg.inner_text('#cal-month') == 'May 2027')
    pg.fill('#search', 'june'); check('the search works, and says where the matches are', pg.locator('.dcard').count() == 0 and pg.inner_text('#cal-note') == 'No matches here · 1 ticket due in other months')
    pg.fill('#search', ''); pg.select_option('#filter', 'High'); check('so do the filters', pg.locator('.dcard .name').all_inner_texts() == ['Late job']); pg.select_option('#filter', '')

    pg.evaluate('__fake.calls=[]'); drag(pg, 'Late job', day(pg, '2027-05-18')); until(pg, '__fake.tickets[0].due_date=="2027-05-18"')
    check('dragging changes the date, and nothing else', names(pg, '2027-05-18') == ['Late job'] and pg.evaluate('JSON.stringify(__fake.calls.filter(c=>c[1]=="tickets"))') == '[["update","tickets",{"due_date":"2027-05-18"}]]' and 'TKT-001 is now due Tuesday 18 May' in pg.inner_text('#notice'))
    pg.locator('#notice').get_by_role('button', name='Undo').click(); until(pg, '__fake.tickets[0].due_date=="2027-05-03"'); check('Undo puts it back', names(pg, '2027-05-03') == ['Late job'])
    drag(pg, 'Late job', day(pg, '2027-05-18')); until(pg, '__fake.tickets[0].due_date=="2027-05-18"')
    pg.evaluate('Object.assign(__fake.tickets[0],{due_date:"2027-05-25",updated_at:"2027-05-04T11:00:00Z"});__fake.ping()'); until(pg, 'document.querySelector("[data-day=\\"2027-05-25\\"] .dcard")!==null'); check("a team-mate's change shows up live", names(pg, '2027-05-18') == [])
    pg.locator('#notice').get_by_role('button', name='Undo').click(); pg.wait_for_timeout(150); check("and Undo leaves it alone", due(pg, 1) == '2027-05-25' and 'changed again since' in pg.inner_text('#notice'))
    drag(pg, 'Today job', pg.locator('#in-backlog')); until(pg, '__fake.tickets[1].status=="backlog"'); check('dropping one on the Backlog tab puts it there, on the same day', names(pg, '2027-05-04') == ['Today job', 'Finished job'])
    pg.evaluate('__fake.fail={op:"update",code:"X",message:"no"}'); drag(pg, 'April job', day(pg, '2027-05-06')); until(pg, 'document.querySelector("#notice").textContent.includes("wasn\'t saved")'); pg.evaluate('__fake.fail=null')
    until(pg, 'document.querySelector("[data-day=\\"2027-04-28\\"] .dcard")!==null'); check('a date that is not saved goes back, with a message', names(pg, '2027-05-06') == [] and pg.url.endswith('/calendar'))
    pg.locator('#notice .shut').last.click()

    pg.locator('.dcard', has_text='April job').locator('a').press('Enter'); check('a ticket opens over the calendar', pg.is_visible('#dlg') and pg.input_value('#due') == '2027-04-28' and pg.url.endswith('/calendar'))
    pg.fill('#due', '2027-05-07'); pg.click('#save'); until(pg, '!document.querySelector("#dlg").open'); check('changing its date there moves it, and the keyboard follows', names(pg, '2027-05-07') == ['April job'] and pg.evaluate('document.activeElement.textContent').endswith('Unassigned') and 'April job' in pg.evaluate('document.activeElement.textContent'))
    day(pg, '2027-05-14').hover(); day(pg, '2027-05-14').locator('.add').click(); check('the plus on a day starts a ticket with that date', pg.input_value('#due') == '2027-05-14' and pg.eval_on_selector('#status', 's=>s.selectedOptions[0].text') == 'To do')
    pg.fill('#title', 'New on Friday'); pg.click('#save'); until(pg, '!document.querySelector("#dlg").open'); check('and it appears there', names(pg, '2027-05-14') == ['New on Friday'] and focus(pg) == 'add')
    pg.click('#new'); check('New ticket has no date', pg.input_value('#due') == ''); pg.click('#tclose')
    pg.click('#cal-next'); pg.click('#on-board'); pg.wait_for_selector('.card'); check('the bar is only on the calendar', not pg.is_visible('#cal-bar')); pg.click('#in-calendar'); pg.wait_for_selector('.dcard'); check('the month is kept while the board is open', pg.inner_text('#cal-month') == 'June 2027')
    pg.evaluate('location.hash="#/b/%sb/calendar"' % B[:-1]); until(pg, 'document.querySelector("#board-name").textContent=="Shop refit"'); check('but another board starts on this month', pg.inner_text('#cal-month') == 'May 2027')
    pg.close()

    for w in (601, 768, 1000):
        pg = start(viewport={'width': w, 'height': 800}, color_scheme='dark' if w == 768 else 'light'); pg.wait_for_timeout(350); pg.screenshot(path='shot-dates-%d.png' % w)
        check('%dpx: nothing is wider than the page' % w, pg.evaluate('document.documentElement.scrollWidth<=innerWidth&&[...document.querySelectorAll(".dcard")].every(c=>c.getBoundingClientRect().right<=c.closest("td").getBoundingClientRect().right)')); pg.close()

    for w in (390, 320):
        pg = start(viewport={'width': w, 'height': 800}, has_touch=True); pg.wait_for_timeout(350); pg.screenshot(path='shot-dates-phone-%d.png' % w, full_page=True)
        check('%dpx: a list of only the days with tickets' % w, pg.locator('#board table').count() == 0 and pg.locator('#board h3').all_inner_texts()[0] == 'Monday 3 May' and pg.locator('#board h3').count() == 4 and 'Today' in pg.locator('#board h3').nth(1).inner_text())
        check('%dpx: nothing is wider than the screen' % w, pg.evaluate('document.documentElement.scrollWidth<=innerWidth') and pg.evaluate('document.querySelector("#in-calendar").getBoundingClientRect().right<=innerWidth-16'))
        check('%dpx: priority and person are written out' % w, pg.locator('.dcard').first.locator('.flag').inner_text() == 'High' and pg.locator('.dcard').first.locator('.who').inner_text() == 'Ann')
        pg.locator('#board .add').nth(3).click(); check('%dpx: a day has its own plus' % w, pg.input_value('#due') == '2027-05-20'); pg.close()

    # The free plan only covers the oldest board, so this one can be read but not changed.
    pg = start(viewport={'width': 1280, 'height': 900}, more='__fake.billing=true;__fake.boards[0].created_at="2027-04-21T09:00:00Z";')
    check('read only: nothing to drag or add', pg.locator('#board [draggable=true]').count() == 0 and pg.locator('#board .add:enabled').count() == 0)
    pg.locator('.dcard a').first.click(); check('read only: tickets still open', pg.is_visible('#dlg')); pg.close()
    browser.close()

check('no errors on the page', not errors)
if errors: print(errors)
print('%d passed, %d failed' % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
