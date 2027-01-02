"""The order of tickets, shortcuts, saved filters, faded cards, covers, following, reactions and start dates.
Needs playwright, like e2e.py. Run: python3 tests/browser/small.py"""
import base64, functools, http.server, json, os, re, sys, threading
from concurrent.futures import ThreadPoolExecutor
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
# Today is Tuesday 4 May 2027. Ann is logged in. A second board has none of the first one's labels or epics.
SEED = """__fake.n=100;__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
{const at="2027-04-01T09:00:00Z",b="%s";
__fake.boards=[[b,"Spring jobs"],[b.slice(0,-1)+"b","Shop refit"]].map(([id,name])=>({id,name,colour:"green",created_by:"u:a@x.com",ticket_counter:30,created_at:at,updated_at:at}));
__fake.labels=[{id:"l1",team_id:"t",board_id:b,name:"Shop",colour:"teal",created_at:at}];
__fake.tickets=[[1,"Old job","doing","High","a","2027-04-10T09:00:00Z"],[2,"Fresh job","todo","Urgent","b","2027-05-02T09:00:00Z"],[3,"Ancient job","review","Low","","2027-01-20T09:00:00Z"],[4,"Done job","done","Low","","2027-01-20T09:00:00Z"],[5,"Waiting","backlog","Urgent","a","2027-01-20T09:00:00Z"],[6,"Bob's own","todo","Urgent","a","2027-05-02T09:00:00Z"]]
.map(([num,title,status,priority,who,moved_at])=>({id:"t"+num,board_id:b,num,title,description:"",status,priority,assignee:"",assignee_id:who?"u:"+who+"@x.com":null,due_date:null,start_date:null,moved_at,label_ids:num===2?["l1"]:[],created_by:"u:b@x.com",created_at:at,updated_at:at}));
__fake.tickets.push({id:"t7",board_id:b,num:7,title:"Big plan",description:"",status:"todo",priority:"Low",epic:true,colour:"pink",assignee:"",assignee_id:null,label_ids:[],created_by:"u:b@x.com",moved_at:at,created_at:at,updated_at:at});
__fake.comments=[{id:"c1",ticket_id:"t2",author_id:"u:b@x.com",author_name:"Bob",body:"All ready",mentions:[],created_at:at}];}""" % B
results, errors = [], []
def check(name, ok): results.append(bool(ok)); print('PASS' if ok else 'FAIL', name)

def tools(browser):
    def start(to='', more='', **ctx):
        pg = browser.new_context(**{'viewport': {'width': 1280, 'height': 900}, **ctx}).new_page(); pg.set_default_timeout(8000); pg.clock.set_fixed_time('2027-05-04T10:00:00Z')
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and not re.search('inline style|apply a stylesheet|style-src|status of 400', m.text) else None)
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + more, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(U, page)
        pg.goto(U + '#/login'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])')
        if to is not None: pg.evaluate('location.hash="#/b/%s%s"' % (B, to)); pg.wait_for_selector('.cal' if 'cal' in to else '.card')
        return pg
    def until(pg, js):
        try: pg.wait_for_function('()=>!!(%s)' % js, polling=50); return True
        except Exception: return False
    row = lambda pg, n: pg.evaluate('__fake.tickets.find(t=>t.num==%d)' % n)
    card = lambda pg, title: pg.locator('.card', has=pg.locator('.title', has_text=title))
    titles = lambda pg: sorted(pg.locator('.card .title').all_inner_texts())
    focus = lambda pg: pg.evaluate('document.activeElement.id||document.activeElement.dataset.emoji||document.activeElement.className')
    wide = lambda pg: pg.evaluate('document.documentElement.scrollWidth<=innerWidth')
    def opened(pg, title): pg.locator('#board .title', has_text=title).first.click(); pg.wait_for_selector('#dlg[open]')
    def shut(pg): pg.click('#tclose'); pg.wait_for_selector('#dlg', state='hidden')
    return start, until, row, card, titles, focus, wide, opened, shut

def order(start, until, row, card, titles, focus, wide, opened, shut):
    # Five more in To do, so it starts as: Fresh job, Bob's own (both Urgent), then A to E
    more = '[["A","High"],["B","Medium"],["C","Medium"],["D","Low"],["E","Low"]].forEach(([title,priority],i)=>__fake.tickets.push({...__fake.tickets[1],id:"o"+title,num:10+i,title,priority,label_ids:[],assignee_id:null}));'
    tall = {'viewport': {'width': 1280, 'height': 1700}}   # scrolling part way through a drag would pick up another card
    pg = start(more=more, **tall); todo = lambda: pg.locator('.col.col-todo .card .title').all_inner_texts()
    def drop(name, on, low, page=None):
        p = page or pg; p.wait_for_timeout(350); box = p.locator(on).bounding_box() if isinstance(on, str) else on.bounding_box()
        (p.locator('.card', has=p.get_by_role('button', name=name, exact=True))).drag_to(p.locator(on) if isinstance(on, str) else on, target_position={'x': box['width'] / 2, 'y': box['height'] * (.9 if low else .1)}); p.wait_for_timeout(100)
    the = lambda name: pg.locator('.card', has=pg.get_by_role('button', name=name, exact=True))
    calls = lambda: pg.evaluate('__fake.calls.filter(c=>c[0]=="arrange").map(c=>c[1])'); undo = lambda: (pg.locator('#notice').get_by_role('button', name='Undo').last.click(), pg.wait_for_timeout(100))
    said = lambda words: words in pg.inner_text('#notice')
    first = ['Fresh job', "Bob's own", 'A', 'B', 'C', 'D', 'E']
    check('order: by priority until someone arranges it', todo() == first and calls() == [])
    drop('D', the('A'), False); check('order: a card stays where it is dropped', todo() == ['Fresh job', "Bob's own", 'D', 'A', 'B', 'C', 'E'] and said('moved up in To do'))
    check('order: and nothing else about it changes', row(pg, 13)['status'] == 'todo' and row(pg, 13)['moved_at'] == '2027-05-02T09:00:00Z')
    drop('A', the('C'), True); check('order: after that only the one moved is saved', todo() == ['Fresh job', "Bob's own", 'D', 'B', 'C', 'A', 'E'] and len(calls()) == 2 and calls()[1] == ['oA'])
    undo(); check('order: Undo puts it back', todo() == ['Fresh job', "Bob's own", 'D', 'A', 'B', 'C', 'E'])
    n = len(calls()); drop('B', the('A'), True); check('order: dropping one where it is does nothing', len(calls()) == n)
    drop('B', '.col.col-todo .ctop', False); drop('D', the('E'), True); check('order: on the heading is the top, and under the last card is the bottom', todo() == ['B', 'Fresh job', "Bob's own", 'A', 'C', 'E', 'D'])
    pg = start(more=more + '__fake.tickets.forEach((t,i)=>{if(t.status=="todo"&&!t.epic)t.rank=({oB:1,t2:2,t6:3,oA:4,oC:5,oE:6,oD:7})[t.id]??null});', **tall); check('order: it is kept', todo() == ['B', 'Fresh job', "Bob's own", 'A', 'C', 'E', 'D'])
    drop('Old job', the('C'), False); check('order: one from another column goes where it is dropped', todo() == ['B', 'Fresh job', "Bob's own", 'A', 'Old job', 'C', 'E', 'D'] and row(pg, 1)['status'] == 'todo' and calls() == [['t1']] and said('moved to To do'))
    undo(); check('order: and Undo takes it back', until(pg, '__fake.tickets[0].status=="doing"') and len(todo()) == 7)
    drop('A', '.col.col-review', True); undo(); until(pg, '__fake.tickets.find(t=>t.id=="oA").status=="todo"'); pg.wait_for_timeout(150); check('order: Undo also remembers where it was in its old column', todo() == ['B', 'Fresh job', "Bob's own", 'A', 'C', 'E', 'D'])
    pg.evaluate('__fake.tickets.push({...__fake.tickets[1],id:"n1",num:30,title:"New urgent",rank:null,updated_at:"2027-05-04T12:00:00Z"});__fake.ping()'); until(pg, 'document.querySelectorAll(".col-todo .card").length==8')
    check('order: a new one goes in by priority', todo() == ['B', 'Fresh job', "Bob's own", 'New urgent', 'A', 'C', 'E', 'D'])
    the('C').hover(); the('C').get_by_role('button', name='Move up').click(); pg.wait_for_timeout(100); check('order: the arrows move one step, and keep the keyboard there', todo()[4:6] == ['C', 'A'] and pg.evaluate('document.activeElement.dataset.act') == 'up')
    pg.keyboard.press('Enter'); pg.wait_for_timeout(100); check('order: so it can be pressed again', todo()[3:6] == ['C', 'New urgent', 'A']); the('D').hover(); check('order: no further than the end', the('D').locator('[data-act=down]').is_disabled())
    pg.select_option('#filter', 'Low'); check('order: filters keep it', todo() == ['E', 'D']); drop('D', the('E'), False); pg.select_option('#filter', ''); check('order: hidden ones stay beside the same cards', todo()[-3:] == ['A', 'D', 'E'])
    for name in ('B', 'E'): the(name).hover(); the(name).locator('.tick input').check()
    drop('B', the('A'), True); check('order: ticked ones go together', todo() == ['Fresh job', "Bob's own", 'C', 'New urgent', 'A', 'B', 'E', 'D'] and said('2 tickets moved in To do') and pg.locator('.tick input:checked').count() == 0)
    undo(); check('order: and come back together', todo() == ['B', 'Fresh job', "Bob's own", 'C', 'New urgent', 'A', 'D', 'E'])
    the('E').locator('.title').click(); pg.wait_for_selector('#dlg[open]'); pg.click('#ticket-dots'); check('order: the menu leaves out the end it is at', not pg.is_visible('#to-end')); pg.click('#to-top'); shut(pg); check('order: a ticket can go to the top from its menu', todo()[0] == 'E')
    pg.evaluate('__fake.fail={op:"arrange",code:"X",message:"no"}'); the('A').hover(); the('A').locator('[data-act=up]').click(); pg.wait_for_timeout(150); pg.evaluate('__fake.fail=null')
    check('order: says so if it is not saved, and goes back', said("wasn't saved") and until(pg, 'document.querySelectorAll(".col.col-todo .card .title")[4].textContent=="C"') and todo().index('A') > todo().index('C'))
    pg = start(more=more); the('D').scroll_into_view_if_needed(); pg.wait_for_timeout(300); a, c = the('D').bounding_box(), the('A').bounding_box(); pg.mouse.move(a['x'] + 100, a['y'] + 50); pg.mouse.down(); pg.mouse.move(c['x'] + 90, c['y'] + 20, steps=5); pg.mouse.move(c['x'] + 100, c['y'] + 12, steps=3)
    check('order: a line shows where it will go', 'above' in the('A').get_attribute('class') and pg.locator('.above,.below').count() == 1); pg.screenshot(path='shot-small-order.png'); pg.mouse.up(); check('order: and goes afterwards', pg.locator('.above,.below').count() == 0)
    the('B').hover(); pg.wait_for_timeout(300); pg.screenshot(path='shot-small-order-arrows.png')
    pg = start(more=more, viewport={'width': 390, 'height': 844}, has_touch=True, is_mobile=True); the('E').locator('.title').click(); pg.wait_for_selector('#dlg[open]'); pg.click('#ticket-dots'); pg.wait_for_timeout(250); pg.screenshot(path='shot-small-order-phone.png'); pg.click('#to-top'); shut(pg)
    check('order: works on a phone', todo()[0] == 'E' and wide(pg))

def titled(start, until, row, card, titles, focus, wide, opened, shut):
    more = 'for(let i=0;i<14;i++)__fake.tickets.push({...__fake.tickets[1],id:"o"+i,num:10+i,title:"Job "+i,label_ids:[],assignee_id:null});'
    top = lambda pg, n='todo': pg.locator('.col.col-%s > .ctop' % n).first.bounding_box()['y']
    over = lambda pg, n='todo': pg.evaluate('(n=>{const r=document.querySelector(".col.col-"+n+">.ctop").getBoundingClientRect();return !!document.elementFromPoint(r.left+r.width/2,r.top+r.height/2).closest(".ctop")&&!!document.elementFromPoint(r.left+24,r.bottom-8).closest(".ctop")})("%s")' % n)
    pg = start(more=more); was = top(pg); pg.evaluate('scrollTo(0,900)'); pg.wait_for_timeout(100)
    check('titles: stay at the top as the page scrolls', was > 100 and 0 <= top(pg) < 20 and 0 <= top(pg, 'done') < 20 and over(pg) and not pg.locator('.board.wide').count()); pg.screenshot(path='shot-small-titles.png')
    for scheme in ('dark',): pg.emulate_media(color_scheme=scheme); pg.wait_for_timeout(400); pg.screenshot(path='shot-small-titles-dark.png')
    pg = start(more='__fake.boards[0].column_order=[];' + more + '__fake.fill&&__fake.fill();["Five","Six","Seven"].forEach((name,i)=>__fake.columns.push({id:"00000000-0000-4000-7000-00000000099"+i,team_id:"team",board_id:__fake.boards[0].id,name,status:"doing",colour:"pink",created_at:"2027-04-02T09:00:00Z"}));')
    check('titles: a board that is too wide scrolls in its own box', pg.locator('.board.wide').count() == 1 and wide(pg)); pg.evaluate('document.querySelector("#board").scrollTo(200,700)'); pg.wait_for_timeout(100); b = pg.locator('#board').bounding_box()['y']
    check('titles: and they stay at the top of it', b <= top(pg) < b + 20 and over(pg, 'doing')); pg.screenshot(path='shot-small-titles-wide.png')
    pg.evaluate('__fake.tickets[1].title="Renamed";__fake.tickets[1].updated_at="2027-05-04T12:00:00Z";__fake.ping()'); until(pg, 'document.querySelector("#board").textContent.includes("Renamed")'); check('titles: a change leaves the board where it was scrolled to', pg.evaluate('[document.querySelector("#board").scrollLeft,document.querySelector("#board").scrollTop].join()') == '200,700')
    pg.set_viewport_size({'width': 2200, 'height': 900}); check('titles: and back to the page once it fits', until(pg, '!document.querySelector(".board.wide")'))
    pg = start(more=more, viewport={'width': 390, 'height': 844}, has_touch=True, is_mobile=True); y = top(pg); pg.evaluate('scrollTo(0,%d)' % (y + 700)); pg.wait_for_timeout(100); check('titles: on a phone, the column being read keeps its title', 0 <= top(pg) < 20 and over(pg) and wide(pg)); pg.screenshot(path='shot-small-titles-phone.png')

def accordion(start, until, row, card, titles, focus, wide, opened, shut):
    more = '[["Sub one","doing"],["Sub two","done"],["Sub three","backlog"]].forEach(([title,status],i)=>__fake.tickets.push({...__fake.tickets[1],id:"s"+i,num:20+i,title,status,parent_id:"t2",label_ids:[],assignee_id:i?null:"u:b@x.com"}));'
    for w in (1280, 390):
        pg = start(more=more, viewport={'width': w, 'height': 1000}, **({'has_touch': True, 'is_mobile': True} if w < 600 else {})); c = pg.locator('.card[data-id=t2]'); more_ = c.locator('.subopen'); on = ' at %dpx' % w
        check('sub-tasks: closed to start with, saying how many are done' + on, '1 of 3 sub-tasks done' in more_.inner_text() and c.locator('.plist').count() == 0 and pg.locator('.subopen').count() == 1)
        more_.click(); rows = c.locator('.plist li'); check('sub-tasks: open on their card, unfinished first, with their column' + on, [r.inner_text().split('\n')[-1] for r in rows.all()] == ['TKT-20, In progress, Bob', 'TKT-22, Backlog', 'TKT-21, Done'] and more_.get_attribute('aria-expanded') == 'true')
        check('sub-tasks: the keyboard stays there, and it fits' + on, pg.evaluate('document.activeElement.dataset.act') == 'subs' and wide(pg)); c.scroll_into_view_if_needed(); pg.wait_for_timeout(300); pg.screenshot(path='shot-small-subs-%d.png' % w)
        check('sub-tasks: nothing on them moves them, and their own cards are still there' + on, rows.locator('.move,.step,input').count() == 0 and pg.locator('.card[data-id=s0]').count() == 1)
        if w > 600:
            was = pg.evaluate('JSON.stringify(__fake.tickets.map(t=>[t.id,t.column_id,t.rank]))'); rows.first.drag_to(pg.locator('.col.col-review')); pg.wait_for_timeout(150)
            check('sub-tasks: dragging one moves nothing', pg.evaluate('JSON.stringify(__fake.tickets.map(t=>[t.id,t.column_id,t.rank]))') == was and not pg.locator('.col.over').count())
            pg.check('#subs-box') if pg.locator('#subs-box').count() else pg.locator('.subs input').check(); check('sub-tasks: still listed when their own cards are hidden', rows.count() == 3 and pg.locator('.card[data-id=s0]').count() == 0)
            c.locator('.key').first.drag_to(pg.locator('.col.col-review')); until(pg, '__fake.tickets[1].status=="review"'); check('sub-tasks: moving the card takes the list with it, and not them', pg.locator('.col.col-review .card[data-id=t2] .plist li').count() == 3 and row(pg, 20)['status'] == 'doing')
        rows.first.locator('.title').click(); check('sub-tasks: one opens from the list' + on, pg.input_value('#title') == 'Sub one'); shut(pg)
        more_.click(); check('sub-tasks: and they close again' + on, c.locator('.plist').count() == 0)

def keys(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); pg.evaluate('document.activeElement.blur()'); pg.keyboard.press('n')
    check('keys: N starts a ticket, and the N is not typed', pg.is_visible('#dlg') and pg.inner_text('#dhead') == 'New ticket' and pg.input_value('#title') == ''); pg.fill('#title', ''); pg.locator('#title').press('n'); pg.locator('#title').press('?')
    check('keys: typing in a box is left alone', pg.input_value('#title') == 'n?' and not pg.is_visible('#kdlg')); pg.fill('#title', ''); shut(pg); pg.evaluate('document.activeElement.blur()')
    pg.keyboard.press('/'); check('keys: / goes to the search', focus(pg) == 'search' and pg.input_value('#search') == ''); pg.keyboard.type('2 n'); check('keys: where keys type as usual', pg.input_value('#search') == '2 n' and not pg.is_visible('#dlg')); pg.fill('#search', ''); pg.evaluate('document.activeElement.blur()')
    for n, tab in [(2, '/backlog'), (3, '/calendar'), (4, '/epics'), (1, '')]: pg.keyboard.press(str(n)); check('keys: %d opens its tab' % n, until(pg, 'location.hash==="#/b/%s%s"' % (B, tab)))
    pg.keyboard.press('Control+n') if sys.platform != 'darwin' else pg.keyboard.press('Meta+1'); pg.keyboard.press('Alt+n'); check('keys: with Ctrl, Cmd or Alt they do nothing', not pg.is_visible('#dlg'))
    pg.keyboard.press('4'); pg.wait_for_selector('.epic'); pg.keyboard.press('n'); check('keys: N on the Epics tab is an epic', pg.inner_text('#dhead') == 'New epic'); shut(pg)
    pg.evaluate('document.activeElement.blur()'); pg.keyboard.press('?'); check('keys: ? lists them', pg.is_visible('#kdlg') and pg.is_checked('#keys-on')); pg.wait_for_timeout(250); pg.screenshot(path='shot-small-keys.png')
    pg.uncheck('#keys-on'); pg.click('#kclose'); pg.evaluate('document.activeElement.blur()'); pg.keyboard.press('n'); check('keys: they can be turned off', not pg.is_visible('#dlg') and pg.evaluate('localStorage.shortcuts') == 'off' and pg.get_attribute('#new', 'title') == '')
    pg.evaluate('location.hash="#/account/profile"'); pg.click('#keys-open'); check('keys: and on again from the profile', not pg.is_checked('#keys-on')); pg.check('#keys-on'); pg.click('#kclose'); check('keys: which is remembered', pg.evaluate('localStorage.shortcuts') is None)
    pg.evaluate('location.hash="#/"'); pg.wait_for_selector('#home:not([hidden])'); pg.evaluate('document.activeElement.blur()'); pg.keyboard.press('/'); check('keys: / elsewhere searches every board', until(pg, 'location.hash==="#/search"') and until(pg, 'document.activeElement.id==="find-words"'))

def faded(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); check('faded: after two weeks, in words too', 'still' in card(pg, 'Old job').get_attribute('class') and 'Not moved for 3 weeks' in card(pg, 'Old job').inner_text() and 'Not moved for 3 months' in card(pg, 'Ancient job').inner_text())
    check('faded: not new ones or finished ones', pg.locator('.still').count() == 2); pg.screenshot(path='shot-small-board.png')
    ratio = """()=>{const c=document.createElement('canvas').getContext('2d',{willReadFrequently:true}),px=v=>{c.clearRect(0,0,1,1);c.fillStyle=v;c.fillRect(0,0,1,1);return [...c.getImageData(0,0,1,1).data].slice(0,3).map(v=>(v/=255)<=.03928?v/12.92:((v+.055)/1.055)**2.4).reduce((s,v,i)=>s+v*[.2126,.7152,.0722][i],0)};
      return Math.min(...[...document.querySelectorAll('.still')].flatMap(k=>{const b=px(getComputedStyle(k).backgroundColor);return [...k.querySelectorAll('.title,.unmoved,.num')].map(t=>{const f=px(getComputedStyle(t).color);return (Math.max(f,b)+.05)/(Math.min(f,b)+.05)})}))}"""
    pg.mouse.move(5, 890); pg.wait_for_timeout(300); light = pg.evaluate(ratio); pg.emulate_media(color_scheme='dark'); pg.wait_for_timeout(300); dark = pg.evaluate(ratio); pg.screenshot(path='shot-small-dark.png'); pg.emulate_media(color_scheme='light')
    print('   contrast', round(light, 2), round(dark, 2)); check('faded: still easy to read, light and dark', light >= 4.5 and dark >= 4.5)
    card(pg, 'Old job').hover(); card(pg, 'Old job').locator('[data-act=next]').click(); check('faded: moving it brings it back', until(pg, '__fake.tickets[0].status==="review"') and 'still' not in card(pg, 'Old job').get_attribute('class'))
    pg.locator('#notice').get_by_role('button', name='Undo').click(); check('faded: so does moving it back', until(pg, '__fake.tickets[0].status==="doing"') and pg.locator('.still').count() == 1)

def filters(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); check('filters: nothing extra until one is used', not pg.is_visible('#saved') and not pg.is_visible('#save-filter') and not pg.is_visible('#drop-filter'))
    pg.select_option('#filter', 'Urgent'); pg.select_option('#pfilter', label='Assigned to me'); pg.click('#save-filter'); check('filters: saving suggests a name, and says who sees it', pg.input_value('#fname') == 'Urgent, Assigned to me' and 'every board' in pg.inner_text('#fwhere')); pg.wait_for_timeout(250); pg.screenshot(path='shot-small-save.png')
    pg.fill('#fname', ''); pg.click('#fsave'); check('filters: it needs a name', 'Type a name' in pg.inner_text('#fsaid')); pg.fill('#fname', 'My <b>urgent'); pg.keyboard.press('Enter'); pg.wait_for_selector('#fdlg', state='hidden')
    check('filters: it is saved, shown as text and picked', pg.locator('#saved option:checked').inner_text() == 'My <b>urgent' and not pg.is_visible('#save-filter') and pg.is_visible('#drop-filter') and pg.evaluate('__fake.filters.length') == 1); pg.screenshot(path='shot-small-filter.png')
    pg.select_option('#filter', 'Low'); check('filters: changing one makes it a new filter', pg.input_value('#saved') == '' and pg.is_visible('#save-filter')); pg.select_option('#saved', label='My <b>urgent')
    check('filters: picking it puts everything back', pg.input_value('#filter') == 'Urgent' and titles(pg) == ["Bob's own"]); pg.click('#in-backlog'); check('filters: on the other tabs too', until(pg, '/Waiting/.test(document.querySelector("#board").textContent)'))
    pg.select_option('#saved', ''); check('filters: picking none clears them', pg.input_value('#filter') == '' and pg.input_value('#pfilter') == ''); pg.click('#on-board')
    pg.select_option('#lfilter', label='Shop'); pg.click('#save-filter'); check('filters: one with a label is only for this board', 'only on this board' in pg.inner_text('#fwhere')); pg.fill('#fname', 'my <B>URGENT'); pg.click('#fsave'); check('filters: two can not have the same name', until(pg, '/already have a filter/.test(document.querySelector("#fsaid").textContent)'))
    pg.fill('#fname', 'Shop jobs'); pg.click('#fsave'); pg.wait_for_selector('#fdlg', state='hidden')
    pg.evaluate('location.hash="#/b/%sb"' % B[:-1]); until(pg, 'document.querySelector("#board-name").textContent==="Shop refit"'); check('filters: so another board has the other one only', pg.locator('#saved option').all_inner_texts() == ['Saved filters', 'My <b>urgent'])
    pg.evaluate('location.hash="#/b/%s"' % B); until(pg, 'document.querySelector("#board-name").textContent==="Spring jobs"&&document.querySelector(".card")'); pg.select_option('#saved', label='Shop jobs'); pg.click('#drop-filter'); check('filters: deleting asks first', pg.inner_text('#drop-filter').startswith('Confirm') and pg.evaluate('__fake.filters.length') == 2)
    pg.click('#drop-filter'); check('filters: then it goes, and what is showing stays', until(pg, '__fake.filters.length===1') and until(pg, 'document.querySelector("#drop-filter").hidden') and pg.input_value('#lfilter') == 'l1' and focus(pg) == 'save-filter')
    pg.evaluate('__fake.filters[0].person="u:gone@x.com"'); pg.evaluate('location.hash="#/"'); pg.wait_for_selector('#home:not([hidden])'); pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card'); until(pg, 'document.querySelector("#saved").options.length===2')
    pg.select_option('#saved', index=1); check("filters: one for someone who has left says so", "can't be used on this board" in pg.inner_text('#notice') and pg.input_value('#filter') == '' and len(titles(pg)) == 5)

def follow(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); opened(pg, 'Fresh job'); until(pg, '!document.querySelector("#follow").hidden'); check('follow: offered on a ticket that is not yours', pg.inner_text('#follow') == 'Follow' and pg.get_attribute('#follow', 'aria-pressed') == 'false')
    pg.click('#follow'); check('follow: and it says what will happen', until(pg, '__fake.follows.length===1') and until(pg, 'document.querySelector("#follow").textContent==="Following"') and "You'll get an email when someone comments on TKT-2" in pg.inner_text('#notice') and focus(pg) == 'follow'); pg.screenshot(path='shot-small-ticket.png')
    shut(pg); opened(pg, 'Old job'); pg.wait_for_timeout(200); check('follow: not on one you have', not pg.is_visible('#follow')); shut(pg); opened(pg, 'Fresh job'); check('follow: it is remembered', until(pg, 'document.querySelector("#follow").textContent==="Following"')); shut(pg)
    pg.click('#mine-link'); pg.wait_for_selector('.also'); check('follow: My tickets lists them on their own', pg.locator('#mine-list table').count() == 2 and 'Fresh job' in pg.locator('#mine-list table').nth(1).inner_text() and 'Fresh job' not in pg.locator('#mine-list table').nth(0).inner_text()); pg.screenshot(path='shot-small-mine.png')
    pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card'); opened(pg, 'Fresh job'); until(pg, 'document.querySelector("#follow").textContent==="Following"'); pg.click('#follow'); check('follow: and stopped', until(pg, '__fake.follows.length===0') and until(pg, 'document.querySelector("#follow").textContent==="Follow"'))
    pg.evaluate('__fake.fail={op:"insert",code:"X",message:"no"}'); pg.click('#follow'); check('follow: a failure says so', until(pg, '/wasn.t saved|went wrong|try again/i.test(document.querySelector("#notice").textContent)') and pg.inner_text('#follow') == 'Follow'); pg.evaluate('__fake.fail=null')
    pg = start(more='__fake.members.splice(1);'); opened(pg, 'Fresh job'); pg.wait_for_timeout(200); check('follow: not in a team of one', not pg.is_visible('#follow'))

def reactions(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); opened(pg, 'Fresh job'); pg.wait_for_selector('#clist li'); check('reactions: none, just a quiet button', pg.locator('.react').count() == 1 and pg.locator('.choose').get_attribute('aria-expanded') == 'false')
    pg.locator('.choose').press('Enter'); check('reactions: it offers six, and keeps the keyboard', pg.locator('.react').count() == 7 and focus(pg) == '👍'); pg.screenshot(path='shot-small-react.png')
    pg.evaluate('__fake.ping()'); pg.locator('[data-emoji="🎉"]').click(); check('reactions: picking one adds it', until(pg, '__fake.reactions.length===1') and until(pg, 'document.querySelectorAll(".react").length===2') and pg.locator('[data-emoji="🎉"]').get_attribute('aria-pressed') == 'true' and focus(pg) == '🎉')
    pg.evaluate('__fake.reactions.push({comment_id:"c1",user_id:"u:b@x.com",emoji:"🎉",created_at:"2027-05-04T11:00:00Z"});__fake.ping()'); check("reactions: a team-mate's shows up, with names", until(pg, '/2/.test(document.querySelector("[data-emoji=\\"🎉\\"]").textContent)') and pg.locator('[data-emoji="🎉"]').get_attribute('title') == 'Party: Ann, Bob'); pg.screenshot(path='shot-small-reacted.png')
    pg.locator('[data-emoji="🎉"]').click(); check('reactions: again takes yours away only', until(pg, '__fake.reactions.length===1') and until(pg, 'document.querySelector("[data-emoji=\\"🎉\\"]").getAttribute("aria-pressed")==="false"') and pg.evaluate('__fake.reactions[0].user_id') == 'u:b@x.com')
    pg.evaluate('__fake.fail={op:"insert",code:"X",message:"no"}'); pg.locator('[data-emoji="🎉"]').click(); check('reactions: a failure says so', until(pg, '/reaction wasn.t saved/.test(document.querySelector("#cmsg").textContent)')); pg.evaluate('__fake.fail=null')

def covers(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); png = pg.evaluate("""()=>{const c=document.createElement('canvas');c.width=900;c.height=700;const g=c.getContext('2d');for(let i=0;i<60;i++){g.fillStyle='hsl('+i*6+' 70% 55%)';g.fillRect(i*15,0,15,700)}return c.toDataURL('image/png').split(',')[1]}""")
    pic = base64.b64decode(png)
    pg = start(); opened(pg, 'Fresh job'); pg.set_input_files('#fpick', [{'name': 'plan.png', 'mimeType': 'image/png', 'buffer': pic}, {'name': 'notes.txt', 'mimeType': 'text/plain', 'buffer': b'hi'}]); until(pg, 'document.querySelectorAll("#flist li").length===2&&__fake.files.every(f=>f.ready)')
    cover = pg.locator('#flist').get_by_role('button', name='cover'); check('cover: offered for pictures only', until(pg, 'document.querySelectorAll("[data-cover-of]").length===1') and cover.inner_text().startswith('Make cover'))
    cover.click(); ok = until(pg, '__fake.covers.length===1'); check('cover: a small JPEG is sent', ok and pg.evaluate('__fake.covers[0].picture.startsWith("data:image/jpeg;base64,")&&__fake.covers[0].picture.length<=30000')); check('cover: and the button then takes it off', until(pg, '/Remove cover/.test(document.querySelector("[data-cover-of]").textContent)')); pg.screenshot(path='shot-small-files.png')
    check('cover: the files box still fits', pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))&&(b=>[...document.querySelectorAll("#flist button")].every(x=>x.getBoundingClientRect().right<=b))(document.querySelector("#flist").getBoundingClientRect().right+1)'))
    shut(pg); check('cover: it is along the top of the card', until(pg, '(i=>i&&i.naturalWidth===480&&i.naturalHeight===240)(document.querySelector(".card .cover img"))') and card(pg, 'Fresh job').locator('.cover').count() == 1 and pg.locator('.cover').count() == 1); pg.wait_for_timeout(300); pg.screenshot(path='shot-small-cover.png')
    pg.evaluate('location.hash="#/"'); pg.wait_for_selector('#home:not([hidden])'); pg.evaluate('__fake.sent=[]'); pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.cover img'); check('cover: and is not fetched twice', pg.evaluate('__fake.sent.filter(s=>s[0]==="ticket_covers").length') == 0)
    pg.evaluate('__fake.covers[0].attachment_id="f2";__fake.files.push({...__fake.files[0],id:"f2"});__fake.covers[0].picture=__fake.covers[0].picture;Object.assign(__fake.tickets[1],{updated_at:"2027-05-04T12:00:00Z"});__fake.ping()'); check("cover: a team-mate's shows up live", until(pg, '(c=>c&&c.dataset.cover==="f2"&&c.querySelector("img"))(document.querySelector(".cover"))'))
    opened(pg, 'Fresh job'); until(pg, 'document.querySelectorAll("[data-cover-of]").length===2'); pg.locator('#flist').get_by_role('button', name='Remove cover').click(); check('cover: can be taken off', until(pg, '__fake.covers.length===0')); shut(pg); check('cover: and goes from the card', until(pg, '!document.querySelector(".cover")'))

def dates(start, until, row, card, titles, focus, wide, opened, shut):
    pg = start(); opened(pg, 'Fresh job'); pg.fill('#starts', '2027-05-12'); pg.fill('#due', '2027-05-10'); pg.click('#save'); check('start: after the due date is refused, in words', 'start date is after the due date' in pg.inner_text('#tmsg') and pg.is_visible('#dlg'))
    pg.fill('#due', '2027-05-19'); pg.click('#save'); pg.wait_for_selector('#dlg', state='hidden'); check('start: saved, and the card says when', row(pg, 2)['start_date'] == '2027-05-12' and 'Starts 12 May, due 19 May' in card(pg, 'Fresh job').inner_text())
    opened(pg, 'Fresh job'); check('start: is there next time', pg.input_value('#starts') == '2027-05-12'); pg.click('#history summary'); check('start: and in the history', until(pg, '/set the start date to/.test(document.querySelector("#hlist").textContent)')); shut(pg)
    pg.evaluate('Object.assign(__fake.tickets[0],{start_date:"2027-04-28",due_date:"2027-05-07",updated_at:"2027-05-04T12:00:00Z"});Object.assign(__fake.tickets[2],{start_date:"2027-05-13",updated_at:"2027-05-04T12:00:00Z"});__fake.tickets.push(...[20,21,22,23].map(n=>({...__fake.tickets[2],id:"t"+n,num:n,title:"Long "+n,start_date:"2027-05-24",due_date:"2027-05-28"})));__fake.ping()')
    pg.click('#in-calendar'); until(pg, 'document.querySelectorAll("[data-id=t1]").length===1'); pg.wait_for_timeout(350)
    span = lambda t: pg.locator('.dspan', has_text=t); cell = lambda d: pg.locator('#board [data-day="%s"]' % d).bounding_box(); box = lambda l: l.bounding_box()
    a, z = box(span('Old job').nth(0)), box(span('Old job').nth(1)); check('calendar: a bar for each week from the start to the day before', span('Old job').count() == 2 and abs(a['x'] - cell('2027-04-28')['x']) < 12 and abs(a['x'] + a['width'] - cell('2027-05-02')['x'] - cell('2027-05-02')['width']) < 12 and abs(z['x'] - cell('2027-05-03')['x']) < 12 and abs(z['x'] + z['width'] - cell('2027-05-06')['x'] - cell('2027-05-06')['width']) < 12)
    check('calendar: and its card on the day it is due', pg.locator('[data-day="2027-05-07"] .dcard').count() == 1 and 'Old job' in pg.inner_text('[data-day="2027-05-07"]')); check('calendar: with no due date, a bar on its first day', span('Ancient job').count() == 1 and pg.locator('[data-day="2027-05-13"]', has=span('Ancient job')).count() == 1)
    check('calendar: bars do not cover each other', pg.evaluate('(l=>l.every((a,i)=>l.every((b,j)=>i===j||a.right<=b.left+1||b.right<=a.left+1||a.bottom<=b.top+1||b.bottom<=a.top+1)))([...document.querySelectorAll(".dspan,.dcard,.cal .add")].map(e=>e.getBoundingClientRect()).filter(r=>r.width))'))
    check('calendar: a fourth bar is counted instead', pg.locator('.dspan', has_text='Long').count() == 3 and pg.locator('[data-day="2027-05-24"] .more').inner_text().startswith('1 more')); pg.screenshot(path='shot-small-calendar.png', full_page=True)
    pg.locator('[data-day="2027-05-24"] .more').click(); check('calendar: until it is asked for', pg.locator('.dspan', has_text='Long').count() == 4 and pg.locator('[data-day="2027-05-24"] .more').inner_text().startswith('Show fewer')); pg.locator('[data-day="2027-05-24"] .more').click(); check('calendar: and put away', pg.locator('.dspan', has_text='Long').count() == 3)
    pg.locator('.dcard', has_text='Old job').drag_to(pg.locator('[data-day="2027-05-05"]')); ok = until(pg, '__fake.tickets[0].due_date==="2027-05-05"'); check('calendar: dragging over a bar works, and moves both dates', ok and row(pg, 1)['start_date'] == '2027-04-26' and 'now starts Monday 26 April and is due Wednesday 5 May' in pg.inner_text('#notice'))
    pg.locator('#notice').get_by_role('button', name='Undo').click(); check('calendar: Undo puts both back', until(pg, '__fake.tickets[0].due_date==="2027-05-07"&&__fake.tickets[0].start_date==="2027-04-28"'))
    span('Fresh job').first.locator('a').press('Enter'); check('calendar: a bar opens its ticket', pg.is_visible('#dlg') and pg.inner_text('#dhead') == 'TKT-2'); shut(pg); check('calendar: and the keyboard goes back to it', pg.evaluate('document.activeElement.dataset.act') == 'span')

    with pg.expect_download() as d: pg.evaluate('location.hash="#/account/data"'); pg.click('#export')
    out = json.dumps(json.load(open(d.value.path()))); check('export: has the new details', all(w in out for w in ['"start_date": "2027-04-28"', '"reactions"']))

def small(start, until, row, card, titles, focus, wide, opened, shut):
    more = '__fake.filters=[{id:"o1",user_id:"u:a@x.com",name:"Mine",words:"",priority:"Urgent",person:"",label_id:null,epic_id:null,no_epic:false,board_id:null,created_at:"2027-05-01T00:00:00Z"}];Object.assign(__fake.tickets[1],{start_date:"2027-05-12",due_date:"2027-05-19"});'
    for w, dark in [(320, False), (390, True), (768, False)]:
        pg = start('', more, viewport={'width': w, 'height': 844}, color_scheme='dark' if dark else 'light', has_touch=w < 700); until(pg, '!document.querySelector("#saved").hidden'); pg.select_option('#saved', label='Mine'); ok = wide(pg); pg.screenshot(path='shot-small-board-%d.png' % w)
        opened(pg, 'Fresh job'); pg.wait_for_selector('.choose'); pg.click('.choose'); pg.wait_for_timeout(200); ok = ok and wide(pg) and pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))'); pg.locator('.reacts').scroll_into_view_if_needed(); pg.screenshot(path='shot-small-react-%d.png' % w); pg.locator('#follow').scroll_into_view_if_needed(); pg.screenshot(path='shot-small-ticket-%d.png' % w); shut(pg)
        pg.click('#in-calendar'); pg.wait_for_selector('#board [data-act=span]'); ok = ok and wide(pg); pg.screenshot(path='shot-small-calendar-%d.png' % w); check('fits at %dpx' % w, ok)
        if w < 700: check('phone: the calendar lists it on the day it starts as well', 'Starts, due 19 May' in pg.inner_text('#board [data-day="2027-05-12"]') and pg.locator('.dspan').count() == 0)

# Each part has its own browser, and they run four at a time. Names after the command run only those.
def run(part):
    try:
        with sync_playwright() as p:
            browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch(); part(*tools(browser)); browser.close()
    except Exception as e: check('%s ran to the end: %s' % (part.__name__, str(e)[:600]), False)
parts = [order, titled, accordion, keys, faded, filters, follow, reactions, covers, dates, small]
with ThreadPoolExecutor(4) as pool: list(pool.map(run, [f for f in parts if f.__name__ in sys.argv[1:]] or parts))
check('no errors on any page', not errors); print('\n'.join(errors[:5]))
print('%d of %d passed' % (sum(results), len(results))); sys.exit(0 if all(results) else 1)
