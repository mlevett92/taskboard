"""Draws the pictures in public/pictures from the real app, with made-up work in it: the board,
the Trello and Jira imports, and the one shown when someone shares a link (share.png).
Needs playwright, like e2e.py. Run it again when the app's look changes: python3 tests/browser/pictures.py"""
import functools, http.server, json, os, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public'); OUT = os.path.join(ROOT, 'pictures')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};'
B = '00000000-0000-4000-8000-0000000000aa'
SEED = '''__fake.n=100;__fake.users["priya@x.com"]="password123";__fake.addTeam("Mill Lane Shop","priya@x.com","Priya");__fake.addMember("tom@x.com","Tom");__fake.addMember("sam@x.com","Sam");
["purple","teal","orange"].forEach((c,i)=>__fake.members[i].colour=c);
{const at="2027-04-20T09:00:00Z",b="%s";
__fake.boards=[[b,"Spring jobs","green","SJ"],[b.slice(0,-1)+"b","Shop refit","teal","SR"],[b.slice(0,-1)+"c","Website","orange","WEB"]].map(([id,name,colour,code])=>({id,name,colour,code,created_by:"u:priya@x.com",ticket_counter:20,created_at:at,updated_at:at}));
__fake.labels=[["l2","Website","blue"],["l3","Print","green"]].map(([id,name,colour])=>({id,board_id:b,name,colour,created_at:at}));
__fake.tickets=[[14,"Order new signs","Two for the front, one for the car park","todo","Medium","priya","2027-05-14",[]],[15,"Book the photographer","","todo","Low","tom",null,[],0,0,"t6"],
[11,"Update the price list","Check every price with the shop","doing","High","sam","2027-05-09",["l2"],5,3],[12,"Plan the open day","","doing","Medium","priya",null,[],4,1,"t6"],
[9,"Check the new leaflet","Spelling, dates and phone number","review","Urgent","tom","2027-05-08",["l3"]],[7,"Reply to Mrs Patel","","done","High","tom",null,[]],[8,"Choose the venue","","done","Medium","sam",null,[],0,0,"t6"],[6,"Open day","","todo","Medium","priya","2027-06-12",[],0,0,null,true]]
.map(([num,title,description,status,priority,who,due_date,label_ids,steps=0,steps_done=0,parent_id=null,epic=false])=>({parent_id,epic,colour:"pink",id:"t"+num,board_id:b,num,title,description,status,priority,assignee:"",assignee_id:"u:"+who+"@x.com",due_date,label_ids,steps,steps_done,created_by:"u:priya@x.com",created_at:at,updated_at:at}));}''' % B
CSV = '''Summary,Issue key,Status,Project name,Priority,Assignee,Due date,Labels,Description,Sprint,Status Category
New homepage,WEB-1,Done,Website,High,Priya Shah,,design,,Sprint 1,Done
Fix the contact form,WEB-2,In Development,Website,Highest,Tom Reed,14/May/27 12:00 AM,bug,,Sprint 1,In Progress
Write the news page,WEB-3,To Do,Website,Medium,Sam Cole,,,,Sprint 1,To Do
Check the prices,WEB-4,Peer Review,Website,Medium,Priya Shah,,,,Sprint 1,In Progress
'''
TRELLO = {'name': 'Village hall', 'lists': [{'id': i, 'name': n, 'pos': p} for p, (i, n) in enumerate([('a', 'Ideas'), ('b', 'Doing'), ('c', 'Waiting'), ('d', 'Done')])],
    'members': [{'id': 'p', 'fullName': 'Priya Shah'}, {'id': 't', 'fullName': 'Tom Reed'}, {'id': 's', 'fullName': 'Sam Cole'}],
    'cards': [{'id': str(n), 'shortLink': 'abcd%d' % n, 'name': name, 'idList': to, 'pos': n, 'idMembers': who} for n, (name, to, who) in enumerate([('Paint the hall', 'a', ['p']), ('Summer fair', 'a', []), ('New chairs', 'b', ['t']), ('Fix the gate', 'b', ['p']), ('Fire check', 'c', ['s']), ('Book the band', 'd', ['t'])])],
    'actions': [{'id': 'x%d' % n, 'type': 'commentCard', 'date': '2027-04-0%dT09:00:00Z' % (n + 1), 'memberCreator': {'fullName': 'Priya Shah'}, 'data': {'text': 'Done', 'card': {'id': str(n % 6)}}} for n in range(8)]}
# The sharing picture, at the size sites ask for. Some, such as Slack, cut it to a square from the
# middle, so the logo and words stay inside the middle 630px, with the homepage's example board behind.
SHARE = '''body{overflow:hidden}#front-top,#site-foot,.front>section:not(.hero),.hero>:is(h1,p,.row){display:none!important}
.front>.hero{position:relative;height:630px;padding:0!important;overflow:hidden;background:#dff0e3}
.demo{position:absolute;inset:36px 40px auto;margin:0!important;opacity:.3}
.hero::after{content:"";position:absolute;inset:0;background:radial-gradient(closest-side,#dff0e3 62%,transparent)}
#words{position:absolute;z-index:1;inset:0;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center;color:#14472a}
#words img{width:168px;height:168px}
#words b{font-size:92px;line-height:1;letter-spacing:-.03em;margin:22px 0 18px}
#words span{font-size:42px;line-height:1.2;font-weight:600;width:480px}'''
WORDS = 'document.querySelector(".hero").insertAdjacentHTML("beforeend", `<div id="words"><img src="favicon.svg" alt=""><b>Kanbarn</b><span>Free kanban board for small teams</span></div>`)'

with sync_playwright() as p:
    browser = p.chromium.launch()
    def page(w, h, scale=1):
        pg = browser.new_context(viewport={'width': w, 'height': h}, device_scale_factor=scale, reduced_motion='reduce', color_scheme='light').new_page(); pg.set_default_timeout(8000)
        pg.clock.set_fixed_time('2027-05-04T10:00:00Z')
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        return pg
    def enter(pg):
        pg.goto(U + '#/login'); pg.fill('#email', 'priya@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])'); pg.wait_for_selector('.bcard')
    pg = page(1280, 720); enter(pg); pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card'); pg.mouse.move(5, 715); pg.wait_for_timeout(300); pg.screenshot(path=OUT + '/board.png')
    for name, data in (('jira', CSV), ('trello', json.dumps(TRELLO))):
        pg = page(1120, 1200); enter(pg); pg.click('#import-open'); pg.set_input_files('#jfile', [{'name': name, 'mimeType': 'text/plain', 'buffer': data.encode()}]); pg.wait_for_selector('#jgo'); pg.wait_for_timeout(300); pg.evaluate('document.activeElement.blur()')
        pg.add_style_tag(content='#jdlg{border-radius:0!important;box-shadow:none!important}#jdlg::backdrop{background:#fff!important}')   # the page rounds the corners
        pg.locator('#jdlg').screenshot(path=OUT + '/%s-import.png' % name); print(name, 'import window', pg.locator('#jdlg').bounding_box())
    pg = page(1200, 630); pg.goto(U); pg.wait_for_selector('#welcome:visible'); pg.add_style_tag(content=SHARE); pg.evaluate(WORDS); pg.wait_for_timeout(300); pg.screenshot(path=OUT + '/share.png')
    browser.close()
