"""The format bar on descriptions and comments, and how formatted words are shown.
Needs playwright, like e2e.py. Run: python3 tests/browser/format.py"""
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
    browser = p.chromium.launch()
    def start(extra='', **ctx):
        pg = browser.new_context(**ctx).new_page(); pg.set_default_timeout(8000)
        pg.on('pageerror', lambda e: errors.append(str(e))); pg.on('console', lambda m: errors.append(m.text) if m.type == 'error' else None)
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
    # Sets a box to `text`, where ⟦ and ⟧ (or a single |) show what's selected, does something, and gives it back the same way.
    def edit(text, do, box='ctext'):
        a = text.index('⟦') if '⟦' in text else text.index('|'); clean = text.replace('⟦', '').replace('|', '')
        b = clean.index('⟧') if '⟧' in clean else a; clean = clean.replace('⟧', '')
        pg.fill('#' + box, clean); pg.evaluate('([i,a,b])=>document.getElementById(i).setSelectionRange(a,b)', [box, a, b])
        do()
        v, a, b = pg.evaluate('i=>{const n=document.getElementById(i);return [n.value,n.selectionStart,n.selectionEnd]}', box)
        return v[:a] + '|' + v[a:] if a == b else v[:a] + '⟦' + v[a:b] + '⟧' + v[b:]
    def eq(name, got, want):
        check(name, got == want)
        if got != want: print('   got  %r\n   want %r' % (got, want))
    bold, italic = (lambda: press('cbar', 'bold')), (lambda: press('cbar', 'italic'))
    bullets, numbers, link = (lambda: press('cbar', 'bullets')), (lambda: press('cbar', 'numbers')), (lambda: press('cbar', 'link'))

    ticket(pg, 1)
    check('a plain description stays in its box, with the bar and no Preview', pg.is_visible('#desc') and pg.is_visible('#dbar') and not pg.is_visible('#dview') and not pg.is_visible('#dswap'))
    check('the comment bar waits until the comment is started', not pg.is_visible('#cbar'))
    pg.focus('#ctext'); check('and then shows beside Add comment', pg.is_visible('#cbar') and pg.is_visible('#cadd'))
    pg.focus('#title'); pg.keyboard.press('Tab'); eq('Tab goes from the title to the description', pg.evaluate('document.activeElement.id'), 'desc')
    check('the buttons are big enough to press', all(b['width'] >= 34 and b['height'] >= 34 for b in (x.bounding_box() for x in pg.locator('#dbar button').all())))
    check('every button says what it does', pg.locator('#dbar button').evaluate_all('a=>a.map(b=>b.title)') == ['Bold', 'Italic', 'Bulleted list', 'Numbered list', 'Link'])

    eq('bold: what is selected', edit('a ⟦big job⟧ b', bold), 'a **⟦big job⟧** b')
    eq('bold: again takes it off', edit('a **⟦big job⟧** b', bold), 'a ⟦big job⟧ b')
    eq('bold: with its marks selected too', edit('a ⟦**big job**⟧ b', bold), 'a ⟦big job⟧ b')
    eq('bold: spaces at the ends are left out', edit('a⟦ big ⟧b', bold), 'a **⟦big⟧** b')
    eq('bold: part of a word means all of it', edit('un⟦believ⟧able', bold), '**⟦unbelievable⟧**')
    eq('bold: the word the cursor is in', edit('one tw|o three', bold), 'one **tw|o** three')
    eq('bold: nothing selected, ready to type', edit('a |', bold), 'a **|**')
    eq('bold: and off again', edit('a **|**', bold), 'a |')
    eq('bold: at the end of some, carries on without', edit('**two words|**', bold), '**two words**|')
    eq('bold: inside some, takes it off', edit('**two wo|rds**', bold), 'two wo|rds')
    eq('bold: joins up part that is bold already', edit('⟦a **b** c⟧', bold), '**⟦a b c⟧**')
    eq('bold: each line gets its own, after its bullet', edit('⟦one\n\n- two⟧', bold), '⟦**one**\n\n- **two**⟧')
    eq('bold: several lines at once come off', edit('⟦**one**\n- **two**⟧', bold), '⟦one\n- two⟧')
    eq('italic', edit('a ⟦b⟧ c', italic), 'a _⟦b⟧_ c')
    eq('italic inside bold', edit('**⟦b⟧**', italic), '**_⟦b⟧_**')
    eq('italic off, bold kept', edit('**_⟦b⟧_**', italic), '**⟦b⟧**')
    eq('bullets: every line picked', edit('⟦one\ntwo⟧\nthree', bullets), '⟦- one\n- two⟧\nthree')
    eq('bullets: off again', edit('⟦- one\n- two⟧', bullets), '⟦one\ntwo⟧')
    eq('bullets: an empty box', edit('|', bullets), '- |')
    eq('numbers: count up, and replace bullets', edit('⟦- one\n- two⟧', numbers), '⟦1. one\n2. two⟧')
    eq('numbers: carry on from the line above', edit('1. one\ntw|o', numbers), '1. one\n2. tw|o')
    eq('link: words selected, ready for the address', edit('see ⟦the page⟧', link), 'see [the page](⟦https://⟧)')
    eq('link: an address selected, ready for the words', edit('⟦https://x.com/a⟧', link), '[⟦link text⟧](https://x.com/a)')
    enter = lambda: pg.keyboard.press('Enter')
    eq('Enter carries on a list', edit('- one|', enter), '- one\n- |')
    eq('Enter carries on the numbers', edit('9. one|', enter), '9. one\n10. |')
    eq('Enter on an empty item ends the list', edit('- one\n- |', enter), '- one\n|')
    eq('Enter elsewhere is an ordinary new line', edit('one|', enter), 'one\n|')
    eq('Ctrl+B', edit('⟦a⟧', lambda: pg.keyboard.press('Control+b')), '**⟦a⟧**')
    eq('Ctrl+I', edit('⟦a⟧', lambda: pg.keyboard.press('Control+i')), '_⟦a⟧_')
    eq('Ctrl+K', edit('⟦a⟧', lambda: pg.keyboard.press('Control+k')), '[a](⟦https://⟧)')
    edit('⟦undo me⟧', bold); pg.keyboard.press('ControlOrMeta+z'); eq('undo takes formatting off', pg.input_value('#ctext'), 'undo me')
    pg.fill('#ctext', 'x' * 1998 + ' y'); pg.evaluate('document.querySelector("#ctext").select()'); bold()
    check('formatting never pushes words past the limit', pg.input_value('#ctext') == 'x' * 1998 + ' y' and "isn't room" in pg.inner_text('#cmsg'))

    pg.fill('#ctext', ''); pg.focus('#ctext'); pg.keyboard.type('**Hi @bob'); pg.keyboard.press('Enter'); pg.keyboard.type('look**'); pg.keyboard.press('Enter')
    pg.keyboard.type('- <img src=x>'); pg.keyboard.press('Enter'); pg.keyboard.type('_done_'); pg.click('#cadd'); pg.wait_for_selector('#clist li')
    check('comment: bold, a mention inside it, and a list', pg.locator('#clist b .at').all_inner_texts() == ['@Bob'] and pg.locator('#clist ul li').all_inner_texts() == ['<img src=x>', 'done'] and pg.locator('#clist ul em').count() == 1)
    check('comment: typed HTML stays as words, and the mention is saved', pg.locator('#clist img').count() == 0 and pg.evaluate('__fake.comments.at(-1).mentions.length') == 1)
    check('comment: list items are laid out as a list', pg.evaluate('getComputedStyle(document.querySelector("#clist ul li")).display') == 'list-item')

    pg.click('#tclose'); ticket(pg, 2)
    check('a formatted description opens formatted', pg.is_visible('#dview') and not pg.is_visible('#desc') and not pg.is_visible('#dbar') and pg.inner_text('#dswap') == 'Edit description')
    check('nothing counts as changed', not pg.is_visible('#save'))
    check('bold, italic and lists', pg.inner_text('#dview b') == 'this' and pg.inner_text('#dview li em') == 'two' and pg.locator('#dview ul li').count() == 2 and pg.evaluate('document.querySelector("#dview ol").start') == 3)
    a = pg.locator('#dview a')
    check('only web addresses are links, opening on their own', a.count() == 1 and a.get_attribute('href') == 'https://example.com/a_(b)' and a.get_attribute('rel') == 'noopener noreferrer' and a.get_attribute('target') == '_blank')
    check('other marks and HTML stay as typed', '<i>x</i> [bad](javascript:alert(1))' in pg.inner_text('#dview'))
    pg.wait_for_timeout(250); pg.screenshot(path='shot-format-view.png')
    pg.click('#dview b'); check('clicking the words edits them', pg.is_visible('#desc') and pg.is_visible('#dbar') and pg.evaluate('document.activeElement.id') == 'desc' and pg.inner_text('#dswap') == 'Preview')
    check('and the whole description shows', pg.evaluate('(d=>d.scrollHeight<=d.clientHeight+2)(document.querySelector("#desc"))'))
    pg.focus('#ctext'); pg.keyboard.type('hm'); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-edit.png'); pg.fill('#ctext', ''); pg.focus('#desc')
    pg.click('#dswap'); check('Preview shows it formatted again', pg.is_visible('#dview') and not pg.is_visible('#desc')); pg.click('#dswap')
    pg.fill('#desc', 'New **words**'); pg.click('#dswap'); check('unsaved changes can be previewed and saved', pg.inner_text('#dview') == 'New words' and pg.is_visible('#save'))
    pg.click('#save'); until(pg, '__fake.tickets[1].description=="New **words**" && !document.querySelector("#dlg").open')
    pg.fill('#search', 'new words'); check('search ignores the marks', pg.locator('.card').count() == 1); pg.fill('#search', '')
    ticket(pg, 1); pg.fill('#desc', 'big job'); pg.evaluate('document.querySelector("#desc").select()'); press('dbar', 'bold')
    check('the description bar works, and brings up Save and Preview', pg.input_value('#desc') == '**big job**' and pg.is_visible('#save') and pg.is_visible('#dswap')); pg.click('#tclose'); pg.click('#sure-go')
    pg.click('#new'); check('a new ticket has the bar too', pg.is_visible('#dbar')); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-new.png'); pg.click('#tclose')
    show = """s=>{const d=document.querySelector("#desc"),t=performance.now();d.value=s;d.dispatchEvent(new Event("input",{bubbles:true}));const b=document.querySelector("#dswap"),fancy=!b.hidden;if(fancy)b.click();return [fancy,performance.now()-t]}"""
    pg.click('#new')
    check('awkward words stay quick', all(pg.evaluate(show, (w * 4000)[:4000])[1] < 500 for w in ('**a ', '_a ', '[a](', '**_', '- a\n', '[')))
    check('words that only look like marks are untouched', not any(pg.evaluate(show, w)[0] for w in ('2**3 and 4**5', 'my_file_name __init__', 'https://x.com/_a_/b', '2026. A year', '-5 degrees', '[a](b)')))
    pg.click('#tclose'); pg.click('#sure-go')

    # Someone who can only look
    pg = start(viewport={'width': 1280, 'height': 900}, extra=LOOK)
    ticket(pg, 2)
    check('someone who can only look gets the words, with no Edit or bar', pg.is_visible('#dview') and not pg.is_visible('#dswap') and not pg.is_visible('#dbar'))
    check('nor can they add a comment', not pg.is_visible('#cbar')); pg.click('#dview'); check('and clicking them does nothing', pg.is_visible('#dview'))

    for name, scheme in (('phone', 'dark'), ('small', 'light')):
        pg = start(viewport={'width': 390 if name == 'phone' else 320, 'height': 844}, color_scheme=scheme, has_touch=True)
        pg.evaluate('location.hash="#/b/%s"' % B); pg.wait_for_selector('.card')
        if name == 'phone': check('phone: a card shows the description without its marks', pg.locator('.about', has_text='Do this first').count() == 1)
        ticket(pg, 2); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-%s-view.png' % name); pg.click('#dswap'); pg.focus('#ctext')
        check(name + ': nothing is wider than the screen', pg.evaluate('(d=>d.scrollWidth<=d.clientWidth)(document.querySelector("#dlg"))'))
        pg.wait_for_timeout(250); pg.screenshot(path='shot-format-%s-comment.png' % name); pg.evaluate('document.querySelector("#dlg").scrollTop=0'); pg.wait_for_timeout(250); pg.screenshot(path='shot-format-%s-edit.png' % name)
    browser.close()

check('no errors on the page', not errors)
if errors: print(errors)
print('%d passed, %d failed' % (sum(results), len(results) - sum(results)))
sys.exit(0 if all(results) else 1)
