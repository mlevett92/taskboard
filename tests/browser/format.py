"""The format bar on descriptions and comments, and how formatted words are shown.
Needs playwright, like e2e.py. Run: python3 tests/browser/format.py. Browsers edit text differently, so run it
with BROWSER=webkit (Safari) and BROWSER=firefox too, after `playwright install webkit firefox`."""
import functools, http.server, os, re, sys, threading
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__)); ROOT = os.path.join(HERE, '..', '..', 'public')
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=ROOT)
http.server.SimpleHTTPRequestHandler.log_message = lambda *a, **k: None
server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler); threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:%d/' % server.server_port
CSP = [l.split(':', 1)[1].strip() for l in open(ROOT + '/_headers') if 'Content-Security-Policy' in l][0]
CSP = re.sub(r'[a-z0-9]+\.supabase\.co', 'abc.supabase.co', CSP)
FAKE = open(os.path.join(HERE, 'fake-supabase.js')).read()
CFG = 'window.APP_CONFIG={SUPABASE_URL:"https://abc.supabase.co",SUPABASE_ANON_KEY:"k"};'
B = '00000000-0000-4000-8000-0000000000aa'
SEED = '''__fake.users["a@x.com"]="password123";__fake.addTeam("Acme","a@x.com","Ann");__fake.addMember("b@x.com","Bob");
__fake.boards=[{id:"%s",name:"M",colour:"grey",created_by:"u:a@x.com",ticket_counter:3,created_at:new Date().toISOString()}];
__fake.tickets=[["Plain","Just words\\n2**3 and 4**5, my_file_name"],["Fancy","Do **this** first\\n\\n- one\\n- _two_\\n\\n3. three\\n4. four\\n\\n[Docs](https://example.com/a_(b)) <i>x</i> [bad](javascript:alert(1))"],["Empty",""]]
.map(([title,description],i)=>({id:"t"+(i+1),board_id:"%s",num:i+1,title,description,status:"doing",priority:"Medium",assignee:"",assignee_id:null,label_ids:[],created_at:new Date().toISOString(),updated_at:new Date().toISOString()}));''' % (B, B)

# Makes every board one that can only be looked at
LOOK = '''{const make=supabase.createClient;supabase.createClient=(...a)=>{const c=make(...a),rpc=c.rpc;c.rpc=async(n,x)=>{const r=await rpc(n,x);if(n==="my_boards")r.data.forEach(b=>{b.can_edit=false});return r};return c}}'''

results, errors = [], []
def check(name, ok): results.append(bool(ok)); print(('PASS ' if ok else 'FAIL ') + name)
def until(pg, js):
    for _ in range(200):
        if pg.evaluate(js): return
        pg.wait_for_timeout(25)
    raise AssertionError('timed out waiting for ' + js)

with sync_playwright() as p:
    browser = getattr(p, os.environ.get('BROWSER', 'chromium')).launch()
    def start(extra='', **ctx):
        pg = browser.new_context(**ctx).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' and not re.search('inline style|apply a stylesheet|style-src', m.text) else None)   # browsers try to style what they edit, and the CSP rightly stops it
        pg.route('**/supabase.js', lambda r: r.fulfill(body=FAKE + SEED + extra, content_type='application/javascript'))
        pg.route('**/config.js', lambda r: r.fulfill(body=CFG, content_type='application/javascript'))
        def page(r):
            got = r.fetch(); r.fulfill(response=got, headers={**got.headers, 'content-security-policy': CSP})
        pg.route(U, page)
        pg.goto(U + '#/login'); pg.fill('#email', 'a@x.com'); pg.fill('#password', 'password123'); pg.click('#auth-submit'); pg.wait_for_selector('#home:not([hidden])')
        return pg
    def ticket(pg, n):
        pg.evaluate('document.querySelector("#dlg").close()'); pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card')
        pg.locator('.card', has_text='TKT-00%d' % n).locator('.title').click(); pg.wait_for_selector('#comments:not([hidden])')
    pg = start(viewport={'width': 1280, 'height': 900})
    press = lambda bar, kind: pg.click('#%s [data-mark=%s]' % (bar, kind))
    keys = lambda *ks: [pg.keyboard.press(k) for k in ks]
    typing = lambda words: pg.keyboard.type(words)
    value = lambda box='ctext': pg.evaluate('i=>document.getElementById(i).value', box)
    shows = lambda q: pg.locator('#ctext ' + q).all_inner_texts()
    def empty(): pg.focus('#ctext'); keys('ControlOrMeta+a', 'Backspace', 'Backspace'); pg.fill('#ctext', ''); pg.focus('#ctext')
    def put(text, box='ctext'): pg.evaluate('([i,t])=>{const n=document.getElementById(i);n.value=t;n.focus();getSelection().selectAllChildren(n)}', [box, text])
    def again(text): put(text); pg.evaluate('document.querySelector("#ctext").dispatchEvent(new Event("input",{bubbles:true}))'); return value()
    def eq(name, got, want):
        check(name, got == want)
        if got != want: print('   got  %r\n   want %r' % (got, want))

    ticket(pg, 1)
    check('a description can be typed in straight away, with the bar', pg.is_visible('#desc') and pg.is_visible('#dbar') and not pg.is_visible('#save'))
    check('the comment bar waits until the comment is started', not pg.is_visible('#cbar'))
    pg.focus('#ctext'); check('and then shows beside Add comment', pg.is_visible('#cbar') and pg.is_visible('#cadd'))
    pg.focus('#title'); keys('Tab'); eq('Tab goes from the title to the description', pg.evaluate('document.activeElement.id'), 'desc')
    check('the buttons are big enough to press', all(b['width'] >= 34 and b['height'] >= 34 for b in (x.bounding_box() for x in pg.locator('#dbar button').all())))
    check('every button says what it does', pg.locator('#dbar button').evaluate_all('a=>a.map(b=>b.title)') == ['Bold', 'Italic', 'Bulleted list', 'Numbered list', 'Link'])

    empty(); typing('1. '); check('typing 1. starts a real numbered list at once', pg.locator('#ctext ol li').count() == 1 and '1.' not in pg.inner_text('#ctext'))
    typing('one'); keys('Enter'); typing('two'); eq('Enter adds the next number', value(), '1. one\n2. two'); eq('both are items', shows('ol li'), ['one', 'two'])
    check('items are set in from the edge', pg.evaluate('(()=>{const b=document.querySelector("#ctext"),r=document.createRange();r.selectNodeContents(b.querySelector("li"));return r.getBoundingClientRect().left-b.getBoundingClientRect().left})()') >= 30)
    keys('Enter', 'Enter'); typing('after'); eq('Enter twice ends the list', value(), '1. one\n2. two\nafter')
    empty(); typing('Shopping'); keys('Enter'); typing('- milk'); keys('Enter'); typing('eggs'); eq('typing - starts bullets, after other lines too', value(), 'Shopping\n- milk\n- eggs'); eq('real bullets', shows('ul li'), ['milk', 'eggs'])
    empty(); typing('* a'); eq('* works as well', value(), '- a')
    empty(); typing('3. c'); eq('a list can start at another number', (value(), pg.evaluate('document.querySelector("#ctext ol").start')), ('3. c', 3))
    empty(); typing('2026. A year, -5 and a - b'); eq('years, minus signs and dashes are left alone', (value(), pg.locator('#ctext li').count()), ('2026. A year, -5 and a - b', 0))
    empty(); typing('- '); eq('an empty bullet is not a comment', value().strip(), '')
    empty(); typing('- a'); keys('Enter'); keys('Backspace'); typing('b'); eq('Backspace at the start of an item takes off its bullet', value(), '- a\nb')

    empty(); typing('a '); press('cbar', 'bold'); typing('big'); check('the Bold button looks pressed', pg.get_attribute('#cbar [data-mark=bold]', 'aria-pressed') == 'true')
    press('cbar', 'bold'); typing(' job'); eq('bold on, then off', value(), 'a **big** job'); check('bold shows as bold, with no marks', shows('b') == ['big'] and pg.inner_text('#ctext') == 'a big job')
    keys('ControlOrMeta+z', 'ControlOrMeta+z', 'ControlOrMeta+z', 'ControlOrMeta+z', 'ControlOrMeta+z'); check('undo works', value() != 'a **big** job')
    empty(); keys('ControlOrMeta+i'); typing('it'); keys('ControlOrMeta+i'); typing(' x'); eq('shortcut for italic', value(), '_it_ x')
    put('big job'); press('cbar', 'bold'); eq('bold on what is selected', value(), '**big job**'); press('cbar', 'italic'); eq('with italic', value(), '**_big job_**'); press('cbar', 'bold'); press('cbar', 'italic'); eq('and both off', value(), 'big job')
    put('one\ntwo'); press('cbar', 'bold'); eq('bold over two lines', value(), '**one**\n**two**')
    put('one\ntwo'); press('cbar', 'numbers'); eq('lines to numbers', value(), '1. one\n2. two'); press('cbar', 'bullets'); eq('numbers to bullets', value(), '- one\n- two'); press('cbar', 'bullets'); eq('and back to lines', value(), 'one\ntwo')
    empty(); typing('unbelievable'); keys(*['Shift+ArrowLeft'] * 4); press('cbar', 'bold'); eq('part of a word is kept as all of it', value(), '**unbelievable**')

    fancy = 'Do **this _now_** first\n\n- one\n- _two_\n  - deeper\n\n3. three\n4. four\n\n[Docs](https://example.com/a) and **[b](https://b.com/)**, <i>x</i>\nmy_file_name 2**3'
    eq('formatting is the same after an edit', again(fancy).replace('[**b**](https://b.com/)', '**[b](https://b.com/)**'), fancy)
    for w in ('2**3 and 4**5', 'my_file_name __init__', '-5 degrees', '[a](b)', '[bad](javascript:alert(1))', '  two  spaces', 'a\n\n\nb'): eq('left as typed: %r' % w, (again(w), pg.locator('#ctext :is(b,em,a,li)').count()), (w, 0))

    for w in ('See https://x.com/_a_/b.', '(www.example.com/a_(b))', '**https://x.com/a** b', '_https://x.com_'): eq('an address is a link, and stays as typed: ' + w, (again(w), pg.locator('#ctext a').count()), (w, 1))
    again('See https://x.com/_a_/b. a@www.x.com www. https://'); eq('without the full stop after it, and nothing else is one', pg.locator('#ctext a').evaluate_all('a=>a.map(x=>[x.textContent,x.href])'), [['https://x.com/_a_/b', 'https://x.com/_a_/b']])
    pg.evaluate('document.querySelector("#ctext a").href="https://bad.test/"'); check('a link whose words are an address goes there, not somewhere else', 'bad.test' not in value())
    put('see it'); press('cbar', 'link'); check('link: asks only for the address when words are selected', pg.is_visible('#wlink-url') and not pg.is_visible('#wlink-words'))
    pg.wait_for_timeout(250); pg.screenshot(path='shot-format-link.png')
    pg.fill('#wlink-url', 'javascript:alert(1)'); pg.click('#wlink-ok'); check('link: only web addresses', pg.is_visible('#wlink-msg') and pg.is_visible('#linkdlg'))
    pg.fill('#wlink-url', 'example.com/a_(b)'); keys('Enter'); eq('link: added, with https and safe brackets', value(), '[see it](https://example.com/a_%28b%29)')
    pg.evaluate('getSelection().collapse(document.querySelector("#ctext a").firstChild,2)'); press('cbar', 'link'); check('link: the button changes one the cursor is in', pg.input_value('#wlink-url') == 'https://example.com/a_%28b%29'); pg.click('#wlink-off'); eq('link: or takes it off', value(), 'see it')
    empty(); typing('go '); keys('ControlOrMeta+k'); pg.fill('#wlink-words', 'here'); pg.fill('#wlink-url', 'https://x.com'); pg.click('#wlink-ok'); eq('link: with nothing selected, asks for the words', value(), 'go [here](https://x.com/)')
    empty(); keys('ControlOrMeta+k', 'Escape'); check('link: Escape closes only that window', not pg.is_visible('#linkdlg') and pg.is_visible('#dlg') and pg.evaluate('document.activeElement.id') == 'ctext')

    # Firefox leaves made-up clipboards empty, so the event carries a stand-in
    paste = """([text,html])=>{const e=new Event("paste",{bubbles:true,cancelable:true});Object.defineProperty(e,"clipboardData",{value:{getData:t=>t==="text/plain"?text:html}});document.querySelector("#ctext").dispatchEvent(e)}"""
    empty(); pg.evaluate(paste, ['x\ny', '<img src=x onerror=alert(1)><h1>x</h1>']); check('pasting brings only the words', value() == 'x\ny' and pg.locator('#ctext :is(img,h1)').count() == 0)
    empty(); pg.evaluate(paste, ['z' * 2500, '']); check('pasting stops at the limit and says so', len(value()) == 2000 and 'too long' in pg.inner_text('#cmsg')); typing('more'); check('as does typing', len(value()) == 2000)
    put('z' * 2000); press('cbar', 'bold'); pg.click('#cadd'); check('formatting past the limit is explained, and nothing lost', 'too long' in pg.inner_text('#cmsg') and len(value()) == 2004)

    empty(); pg.keyboard.press('ControlOrMeta+b'); typing('Hi @bob'); pg.wait_for_selector('#names li'); keys('Enter'); typing('look'); keys('ControlOrMeta+b', 'Enter'); typing('- <img src=x>'); keys('Enter'); typing('ask @bo'); keys('Tab'); pg.click('#cadd'); pg.wait_for_selector('#clist li')
    check('comment: bold, mentions and a list', pg.locator('#clist b .at').all_inner_texts() == ['@Bob'] and [x.strip() for x in pg.locator('#clist ul li').all_inner_texts()] == ['<img src=x>', 'ask @Bob'] and pg.locator('#clist li .at').count() == 2)
    check('comment: typed HTML stays as words, and the mention is saved', pg.locator('#clist img').count() == 0 and pg.evaluate('__fake.comments.at(-1).mentions.length') == 1)
    check('comment: list items are laid out as a list', pg.evaluate('getComputedStyle(document.querySelector("#clist ul li")).display') == 'list-item')
    check('comment: the box is empty again, with its hint', value() == '' and 'blank' in pg.get_attribute('#ctext', 'class'))

    leave = lambda: (pg.click('#tclose'), pg.is_visible('#sure') and pg.click('#sure-go'))
    leave(); ticket(pg, 2)
    check('a formatted description opens formatted, and nothing counts as changed', pg.inner_text('#desc b') == 'this' and pg.inner_text('#desc li em') == 'two' and pg.locator('#desc ul li').count() == 2 and pg.evaluate('document.querySelector("#desc ol").start') == 3 and not pg.is_visible('#save'))
    a = pg.locator('#desc a'); check('only web addresses are links', a.count() == 1 and a.get_attribute('href') == 'https://example.com/a_(b)' and a.get_attribute('rel') == 'noopener noreferrer')
    pg.evaluate('window.open=(...a)=>{window.opened_=a}'); a.click(); check('clicking a link opens it on its own', pg.evaluate('window.opened_') == ['https://example.com/a_%28b%29', '_blank', 'noopener,noreferrer'])
    check('other marks and HTML stay as typed', '<i>x</i> [bad](javascript:alert(1))' in pg.inner_text('#desc'))
    pg.focus('#ctext'); typing('- hm'); keys('Enter'); typing('and a much longer item that goes on until it has to wrap on to a second line of the box, lined up under the first')
    pg.wait_for_timeout(250); pg.screenshot(path='shot-format-edit.png'); pg.fill('#ctext', '')
    put('New **words**', 'desc'); keys('ArrowRight'); typing('!'); pg.click('#save'); until(pg, '["New **words!**","New **words**!"].includes(__fake.tickets[1].description) && !document.querySelector("#dlg").open')
    check('saving keeps the formatting', True)
    pg.fill('#search', 'new words'); check('search ignores the marks', pg.locator('.card').count() == 1); pg.fill('#search', '')
    pg.click('#new'); check('a new ticket has the bar too', pg.is_visible('#dbar')); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-new.png'); pg.click('#tclose')
    ticket(pg, 1); quick = lambda w: pg.evaluate('s=>{const n=document.querySelector("#desc"),t=performance.now();n.value=s;n.dispatchEvent(new Event("input",{bubbles:true}));n.value;return performance.now()-t}', (w * 4000)[:4000])
    check('awkward words stay quick', all(quick(w) < 500 for w in ('**a ', '_a ', '[a](', '**_', '- a\n', '['))); leave()

    ticket(pg, 2); pg.focus('#title'); keys('Tab'); typing('Hey '); eq('tabbing in and typing stays on the first line', (len(value('desc').split(chr(10))), 'Hey ' in value('desc')), (1, True)); leave()

    # Someone who can only look
    pg = start(viewport={'width': 1280, 'height': 900}, extra=LOOK)
    ticket(pg, 2)
    check('someone who can only look gets the words, with no Edit or bar', pg.inner_text('#desc b') == 'this' and pg.get_attribute('#desc', 'contenteditable') == 'false' and not pg.is_visible('#dbar'))
    check('nor can they add a comment', not pg.is_visible('#cbar'));

    for name, scheme in (('phone', 'dark'), ('small', 'light')):
        pg = start(viewport={'width': 390 if name == 'phone' else 320, 'height': 844}, color_scheme=scheme, has_touch=True)
        pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card')
        if name == 'phone': check('phone: a card shows the description without its marks', pg.locator('.about', has_text='Do this first').count() == 1)
        ticket(pg, 2); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-%s-view.png' % name); pg.focus('#ctext')
        check(name + ': nothing is wider than the screen', pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))'))
        pg.wait_for_timeout(250); pg.screenshot(path='shot-format-%s-comment.png' % name); pg.evaluate('document.querySelector("#dlg").scrollTop=0'); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-%s-edit.png' % name)
    browser.close()

check('no errors on the page', not errors)
if errors: print(errors)
print('%d passed, %d failed' % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
