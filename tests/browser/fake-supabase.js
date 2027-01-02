(() => {
  const S = window.__fake = { users: {}, session: null, boards: [], tickets: [], n: 0, calls: [],
    // One team. Tests switch payments on with __fake.billing and set the plan with __fake.sub.
    team: null, members: [], invites: [], billing: false, sub: null, meta: {},
    plans: [["free", 1, 1, 0], ["team2", 2, 50, 199, 500], ["team8", 8, 50, 499, 2048], ["team15", 15, 50, 999, 5120], ["team20", 20, 50, 1499, 10240]]
      .map(([id, seats, boards, price_pence, storage_mb = 50]) => ({ id, seats, boards, price_pence, storage_mb })),
    addTeam(name, email, person) { S.team = { name, owner: "u:" + email }; S.members = [{ user_id: "u:" + email, name: person, email, joined_at: new Date(0).toISOString(), colour: "green", picture: null }]; },
    addMember(email, person) { S.members.push({ user_id: "u:" + email, name: person, email, joined_at: new Date().toISOString(), colour: "blue", picture: null }); },
    listeners: [] };
  // More teams: tests put { id, team, members, boards... } in __fake.more. Only one is in
  // place at a time, as chosen by the page. Opening another reloads the page, so with
  // __fake.persist everything is carried over.
  const PER_TEAM = ["team", "members", "invites", "sub", "boards", "tickets", "bin", "files", "comments", "steps", "history", "labels", "columns", "expected", "slack", "reactions", "follows", "covers", "filters"];
  S.id = "team"; S.more = []; S.none = false; S.slack = null;
  const store = t => { S.more.push(Object.fromEntries([["id", S.id], ...PER_TEAM.map(k => [k, S[k]])])); S.id = t.id; PER_TEAM.forEach(k => { S[k] = t[k] ?? (k === "sub" || k === "slack" ? null : []); }); };
  const everyTeam = () => [S, ...S.more], mineOf = t => (t.members || []).some(m => m.user_id === me());
  const use = () => {
    if (!S.more.length) return;
    let want = ""; try { want = sessionStorage.getItem("team") || ""; } catch (_) {}
    const t = want ? everyTeam().find(x => x.id === want && mineOf(x)) : everyTeam().filter(mineOf).sort((a, b) => a.id.localeCompare(b.id))[0];
    S.none = !t; if (t && t !== S) { S.more = S.more.filter(x => x !== t); store(t); }
  };
  addEventListener("pagehide", () => { if (S.persist) sessionStorage.setItem("fake", JSON.stringify({ ...S, listeners: [], channels: [], stored: {} })); });
  const restore = () => { const was = sessionStorage.getItem("fake"); if (!was) return; sessionStorage.removeItem("fake"); const { listeners, channels, ...rest } = JSON.parse(was); Object.assign(S, rest); };
  const now = () => new Date().toISOString();
  const emit = (ev) => S.listeners.forEach(cb => cb(ev, S.session));
  const err = (message, code) => ({ message, code });
  const auth = {
    async getSession() { return { data: { session: S.session } }; },
    onAuthStateChange(cb) { S.listeners.push(cb); setTimeout(() => { if (S.session) cb("SIGNED_IN", S.session); cb("INITIAL_SESSION", S.session); }, 0); return { data: { subscription: { unsubscribe() {} } } }; },
    async signInWithPassword({ email, password }) {
      if (S.users[email] !== password) return { error: err("Invalid login credentials") };
      S.session = { user: { id: "u:" + email, email, user_metadata: { ...S.meta[email] } } }; emit("SIGNED_IN"); return { data: {}, error: null };
    },
    async signUp({ email, password, options }) { S.users[email] = password; S.meta[email] = options.data; S.calls.push(["signUp", email]); return { data: { session: null }, error: null }; },
    async signOut() { S.session = null; emit("SIGNED_OUT"); return { error: null }; },
    async resetPasswordForEmail(email) { S.calls.push(["reset", email]); return { error: null }; },
    // Tests put the emailed codes that work in __fake.codes, as { code: [type, email] }.
    async verifyOtp({ token_hash, type }) {
      S.calls.push(["verifyOtp", type]); if (S.down) return { data: { session: null }, error: { name: "AuthRetryableFetchError", message: "Failed to fetch", status: 0 } };
      const [kind, email] = (S.codes || {})[token_hash] || []; if (kind !== type) return { data: { session: null }, error: { ...err("Email link is invalid or has expired", "otp_expired"), status: 403 } };
      delete S.codes[token_hash]; S.session = { user: { id: "u:" + email, email, user_metadata: { ...S.meta[email] } } }; emit(type === "recovery" ? "PASSWORD_RECOVERY" : "SIGNED_IN"); return { data: { session: S.session }, error: null };
    },
    async updateUser(v) { S.calls.push(["updateUser", v.data]); if (S.noUpdate) return { data: {}, error: err("no", "X") }; if (v.data) Object.assign(S.meta[S.session.user.email] ||= {}, v.data); return { error: null }; },
  };
  // The rules below copy schema.sql closely enough for the website; the real ones
  // are tested in tests/db.
  const me = () => S.session && S.session.user.id, inTeam = () => !S.none && S.members.some(m => m.user_id === me());
  const owner = () => inTeam() && S.team.owner === me();
  const live = () => S.sub && ["active", "trialing", "past_due"].includes(S.sub.status);
  const plan = () => S.plans.find(p => p.id === (!S.billing ? "team20" : live() ? S.sub.plan : "free"));
  const oldest = () => [...S.boards].sort((a, b) => a.created_at.localeCompare(b.created_at))[0];
  // A board with private_to set is only there for that person.
  const seen = b => !b.private_to || b.private_to === me(), seenId = id => S.boards.some(b => b.id === id && seen(b));
  const canEdit = id => inTeam() && seenId(id) && (plan().id !== "free" || (owner() && oldest().id === id));
  const canAdd = () => inTeam() && (plan().id !== "free" || owner()) && S.boards.length < plan().boards;
  const no = message => ({ data: null, error: err(message, "P0001") }), ok = data => ({ data, error: null });
  // Live updates: every change tells the open page, as Supabase would. Tests that
  // change data directly call __fake.ping().
  S.asked = {}; S.bin = []; S.invited = []; S.files = []; S.stored = {}; S.comments = []; S.steps = []; S.history = []; S.labels = []; S.columns = []; S.expected = []; S.reactions = []; S.follows = []; S.covers = []; S.filters = []; S.channels = []; S.peopleAt = 0; S.sent = [];
  // The database stamps every change. Tests change rows directly, so work out which
  // ones changed since last time and stamp those.
  let last = null, people = "";
  const shape = t => JSON.stringify([{ ...t, updated_at: 0, archived: !!t.archived }, S.files.filter(f => f.ticket_id === t.id && f.ready).length]);
  // Columns, as the database keeps them: every board starts with four, a new one goes beside
  // those like it, and each ticket is in the backlog or the column that suits its status.
  // Tests can add to __fake.columns, or set a ticket's status, without doing any of that.
  const USUAL = [["To do", "todo", "orange"], ["In progress", "doing", "blue"], ["Review", "review", "teal"], ["Done", "done", "purple"]], wasIn = new WeakMap();
  const inOrder = b => { const at = c => (i => i < 0 ? 99 : i)(b.column_order.indexOf(c.id)); return S.columns.filter(c => c.board_id === b.id).sort((x, y) => at(x) - at(y)); };
  const bestFor = (b, status) => { const all = inOrder(b); return all.find(c => c.status === status) || all.find(c => (c.status === "done") === (status === "done")); };
  // Boards made here get a code from their name, as in the database. Ones a test puts straight in are TKT unless it says.
  function codeFrom(name) {
    const words = (name.normalize("NFKD").replace(/[\u0300-\u036f'’]/g, "").match(/[A-Za-z0-9]+/g) || []).map(w => w.toUpperCase());
    const firsts = words.map(w => w[0]).join("").replace(/^[0-9]+/, "").slice(0, 4);
    return firsts.length > 1 ? firsts : (words.find(w => /^[A-Z]/.test(w)) || "TKT").slice(0, 3);
  }
  function freeCode(code, taken) {
    const [, stem, end] = /^(.*?)(\d*)$/.exec(code);
    let n = Number(end || 1), next = code;
    if (n > 900) n = 1;
    while (taken.includes(next)) next = stem.slice(0, 6 - String(++n).length) + n;
    return next;
  }
  const codeFor = (wanted, b) => { const all = [...S.boards, ...S.bin].filter(x => x.id !== b.id).map(x => x.code); return freeCode((wanted || "").trim().toUpperCase() || codeFrom(b.name), all); };
  S.fill = () => {
    S.boards.forEach(b => {
      b.code ||= "TKT";
      if (b.filled !== b.id) { b.filled = b.id; b.column_order = []; USUAL.forEach(([name, status, colour], i) => S.columns.push({ id: "00000000-0000-400" + (i + 1) + "-7000-" + b.id.replace(/-/g, "").slice(-12).padStart(12, "0"), board_id: b.id, team_id: "team", name, status, colour, created_at: b.created_at })); }
      S.columns.filter(c => c.board_id === b.id && !b.column_order.includes(c.id)).sort((x, y) => USUAL.some(u => u[0] === y.name) - USUAL.some(u => u[0] === x.name)).forEach(c => {
        c.colour ||= USUAL.find(u => u[1] === c.status)[2];
        const list = inOrder(b).filter(x => x !== c && b.column_order.includes(x.id)), kinds = list.map(x => x.status);
        const at = c.status === "done" ? kinds.lastIndexOf("done") : kinds.includes(c.status) ? kinds.lastIndexOf(c.status) + 1 : kinds.indexOf("done");
        b.column_order = list.map(x => x.id); b.column_order.splice(at < 0 ? list.length : at, 0, c.id);
      });
    });
    S.tickets.forEach(settle);
  };
  const settle = t => {
    const b = S.boards.find(x => x.id === t.board_id), c = b && S.columns.find(x => x.id === t.column_id && x.board_id === b.id);
    if (!b) return;
    // An epic is in no column, and is open or done.
    if (t.epic) { t.column_id = null; t.status = t.status === "done" ? "done" : "todo"; return; }
    if (c && (!t.status || (wasIn.has(t) && wasIn.get(t) !== c.id))) t.status = c.status;
    else if (t.status === "backlog") t.column_id = null;
    else if (!c || c.status !== t.status) { const to = bestFor(b, t.status); t.column_id = to ? to.id : null; if (to) t.status = to.status; }
    wasIn.set(t, t.column_id);
  };
  // Three levels, as tickets_before_write keeps them. Returns what's wrong, if anything.
  const misfit = (t, id) => {
    const up = S.tickets.find(x => x.id === id && x.board_id === t.board_id && x !== t), over = up && S.tickets.find(x => x.id === up.parent_id);
    return !up ? "That ticket isn't on this board any more." : t.epic ? "An epic can't be part of another ticket."
      : !up.epic && ((over && !over.epic) || S.tickets.some(x => x.parent_id === t.id)) ? "A sub-task can't have sub-tasks of its own." : "";
  };
  S.stamp = () => {
    S.fill();
    S.covers = S.covers.filter(c => S.files.some(f => f.id === c.attachment_id)); S.tickets.forEach(t => { const c = S.covers.find(x => x.ticket_id === t.id); t.cover = c ? c.attachment_id : null; t.start_date ??= null; });
    S.tickets.forEach(t => { t.epic = !!t.epic; t.parent_id ??= null; const mine = S.tickets.filter(x => x.parent_id === t.id); t.parts = mine.length; t.parts_done = mine.filter(x => x.status === "done").length; });
    S.tickets.forEach(t => { const mine = S.steps.filter(s => s.ticket_id === t.id); t.steps = mine.length; t.steps_done = mine.filter(s => s.done).length; });
    const next = new Map(S.tickets.map(t => [t.id, shape(t)]));
    if (last) S.tickets.forEach(t => { if (last.get(t.id) !== next.get(t.id)) t.updated_at = new Date().toISOString(); });
    last = next;
    const now = JSON.stringify(S.members); if (now !== people) { people = now; S.peopleAt++; }
  };
  S.ping = () => setTimeout(() => S.channels.forEach(cb => cb({ new: {} })), 5);
  const rpcs = {
    my_access: () => !inTeam() ? ok({ billing_enabled: S.billing, team_id: null, is_owner: false, can_add_board: false }) : ok({ billing_enabled: S.billing, team_id: S.id, team_name: S.team.name, teams: everyTeam().filter(mineOf).map(t => ({ id: t.id, name: t.team.name, is_owner: t.team.owner === me() })).sort((a, b) => a.name.localeCompare(b.name)), owner_id: S.team.owner, people_at: "p" + S.peopleAt,
      is_owner: owner(), slack: !!(S.slack && S.slack.connected), plan: plan().id, seats: plan().seats, max_boards: plan().boards, can_add_board: canAdd(), others_private: owner() ? S.boards.filter(b => !seen(b)).length : 0, cancel_at_period_end: false, status: null, current_period_end: null, ...S.sub, ...(S.sub ? { plan: plan().id } : {}) }),
    my_boards: () => ok(inTeam() ? myBoards() : []),
    // Every word, in any order, or a ticket's number. The bin isn't in S.boards.
    search_tickets: a => {
      S.calls.push(["search", a.words]); if (S.noSearch) return { data: null, error: err("no", "X") };
      const asked = a.words.slice(0, 100).toLowerCase().replace(/\btkt[\s-]*(?=\d)/g, "tkt-").split(/\s+/).filter(Boolean).map(w => [w, +(w.match(/^(?:tkt-|#)?0*(\d{1,9})$/) || [])[1]]);
      // Or with its board's code: BP-14, BP14 or BP 14
      const coded = (t, [w], i) => { const c = (S.boards.find(b => b.id === t.board_id).code || "").toLowerCase(); return w.startsWith(c) && (w.slice(c.length).replace(/^[-0]+/, "") === String(t.num) || (w === c && (asked[i + 1] || [])[1] === t.num)); };
      S.fill();
      const hit = !asked.length || !inTeam() ? [] : S.tickets.filter(t => seenId(t.board_id)).filter(t => {
        const said = [t.title, t.description, t.emailed_by, (S.members.find(m => m.user_id === t.assignee_id) || { name: t.assignee }).name, ...S.labels.filter(l => (t.label_ids || []).includes(l.id)).map(l => l.name)].join("\n").toLowerCase();
        return asked.every((a, i) => a[1] === t.num || coded(t, a, i) || said.includes(a[0]));
      });
      const rank = t => [asked.some((x, i) => x[1] === t.num || coded(t, x, i)), asked.every(x => t.title.toLowerCase().includes(x[0])), t.status !== "done", !t.archived].map(x => x ? 0 : 1).join("");
      return ok(hit.sort((x, y) => rank(x).localeCompare(rank(y)) || String(y.updated_at).localeCompare(String(x.updated_at)) || x.id.localeCompare(y.id)).slice(0, 100)
        .map(t => ({ id: t.id, board_id: t.board_id, num: t.num, title: t.title, status: t.status, column_name: (S.columns.find(c => c.id === t.column_id) || {}).name || null, priority: t.priority, due_date: t.due_date || null, archived: !!t.archived, total: hit.length, epic: !!t.epic })));
    },
    my_invites: () => ok(everyTeam().flatMap(t => (t.invites || []).filter(i => S.session && i.email === S.session.user.email).map(i => ({ id: i.id, team_name: t.team.name, invited_by: t.members.find(m => m.user_id === t.team.owner).name })))),
    decline_invite: a => { everyTeam().forEach(t => { t.invites = (t.invites || []).filter(i => i.id !== a.invite); }); return ok(null); },
    board_team: a => ok((everyTeam().filter(mineOf).find(t => (t.boards || []).some(b => b.id === a.board && seen(b))) || { id: null }).id),
    create_team: a => {
      if (inTeam()) {
        const own = everyTeam().filter(t => t.team.owner === me());
        if (own.length >= 3) return no("You already own 3 teams, which is the most allowed.");
        if (own.some(t => t.team.name.toLowerCase() === a.team_name.toLowerCase())) return no("You already have a team with that name.");
        const id = "z" + (++S.n); S.more.push({ id, team: { name: a.team_name, owner: me() }, members: [{ ...S.members.find(m => m.user_id === me()), name: a.person_name }], boards: [], tickets: [] }); return ok(id);
      }
      S.addTeam(a.team_name, S.session.user.email, a.person_name); return ok("team"); },
    rename_team: a => { S.team.name = a.new_name; return ok(null); },
    add_invite: a => {
      if (!owner()) return no("Only the team owner can do that.");
      if (S.members.some(m => m.email === a.invite_email)) return no("That person is already in your team.");
      const others = S.invites.filter(i => i.email !== a.invite_email);
      if (S.members.length + others.length >= plan().seats) return no("Your team is full. Choose a bigger plan to add more people.");
      if (S.invited.filter(e => e === a.invite_email).length >= 3) return no("That address has been sent enough invitations for today. Try again tomorrow.");
      S.invited.push(a.invite_email);
      S.invites = [...others, { id: "i" + (++S.n), email: a.invite_email, expires_at: new Date(Date.now() + 14 * 864e5).toISOString() }]; return ok("i");
    },
    cancel_invite: a => { S.invites = S.invites.filter(i => i.id !== a.invite); return ok(null); },
    expect_people: a => { a.names.forEach(n => { if (![...S.members, ...S.expected].some(p => p.name.toLowerCase() === n.toLowerCase())) S.expected.push({ id: "e" + (++S.n), name: n, email: null }); }); return ok(null); },
    expect_at: a => { if (!owner()) return no("Only the team owner can do that."); const p = S.expected.find(x => x.id === a.person); if (!p) return no("That person isn't on the list any more."); p.email = a.addr; return ok(null); },
    forget_person: a => { S.expected = S.expected.filter(p => p.id !== a.person); return ok(null); },
    accept_invite: a => {
      const other = S.more.find(t => (t.invites || []).some(i => i.id === a.invite));
      if (other) { other.invites = other.invites.filter(i => i.id !== a.invite); other.members.push({ ...S.members.find(m => m.user_id === me()), name: a.person_name }); return ok(other.id); }
      const i = S.invites.find(x => x.id === a.invite); S.addMember(i.email, a.person_name);
      S.expected.filter(p => p.email === i.email).forEach(p => S.tickets.forEach(t => { if (!t.assignee_id && (t.assignee || "").toLowerCase() === p.name.toLowerCase()) { t.assignee_id = me(); nameIt(t); } })); S.expected = S.expected.filter(p => p.email !== i.email); S.invites = S.invites.filter(x => x !== i); return ok("team"); },
    remove_member: a => { S.members = S.members.filter(m => m.user_id !== a.member); return ok(null); },
    save_profile: a => { Object.assign(S.members.find(m => m.user_id === me()), { name: a.new_name, colour: a.new_colour, picture: a.new_picture, email_me: a.new_email_me }); return ok(null); },
    make_owner: a => { if (!owner()) return no("Only the team owner can do that."); S.team.owner = a.member; return ok(null); },
    finish_attachment: a => { const f = S.files.find(x => x.id === a.attachment); if (!f || !S.stored["team/" + f.id]) return no("That file didn't arrive. Please add it again."); f.ready = true; S.ping(); return ok(null); },
    stray_files: () => { const have = new Set([...S.tickets, ...S.bin.flatMap(b => b.tickets)].map(t => t.id)); S.files = S.files.filter(f => have.has(f.ticket_id)); return ok(Object.keys(S.stored).filter(p => !S.files.some(f => "team/" + f.id === p))); },
    my_storage: () => ok({ used: used(), max: plan().storage_mb * 1048576 }),
    // A board in the bin takes its tickets with it, so nothing else can see them.
    // As in the database: all or none, and nobody is emailed.
    import_tickets: a => {
      if (S.failAfter != null && S.failAfter-- <= 0) return { data: null, error: err("broken", "XX000") };
      if (a.items.length > 100) return no("Up to 100 tickets can be added at a time.");
      if (!canEdit(a.to_board)) return { data: null, error: err("new row violates row-level security policy", "42501") };
      const b = S.boards.find(x => x.id === a.to_board);
      a.items.forEach(i => { const row = { id: "t" + (++S.n), num: ++b.ticket_counter, board_id: b.id, created_at: now(), updated_at: now(), ...i }; delete row.steps; nameIt(row); tidy(row); settle(row); S.tickets.push(row); (i.steps || []).forEach(s => S.steps.push({ id: "s" + (++S.n), team_id: "team", ticket_id: row.id, body: s.body, done: !!s.done, created_at: now() })); }); S.stamp();
      return ok(a.items.length);
    },
    // Links tickets to the one above, once they're all in. Any that don't fit are left alone.
    link_tickets: a => {
      if (a.items.length > 200) return no("Up to 200 tickets can be linked at a time.");
      S.calls.push(["link_tickets", a.items]); let n = 0;
      [...a.items].sort((x, y) => !!y.epic - !!x.epic).forEach(i => {
        const t = S.tickets.find(x => x.id === i.ticket && x.board_id === a.to_board); if (!t || t.epic || t.parent_id) return;
        if (i.epic) { t.epic = true; t.colour = i.colour || "purple"; settle(t); n++; } else if (!misfit(t, i.parent)) { t.parent_id = i.parent; n++; }
      });
      S.stamp(); return ok(n);
    },
    // As in the database: marked with where they're from, nobody's here, and never twice.
    import_comments: a => {
      if (S.failSaid) return { data: null, error: err("broken", "XX000") };
      if (a.items.length > 200) return no("Up to 200 comments can be added at a time.");
      if (!canEdit(a.to_board)) return no("You can't add to that board.");
      const fresh = a.items.filter(i => S.tickets.some(t => t.id === i.ticket && t.board_id === a.to_board) && !S.comments.some(c => c.ticket_id === i.ticket && c.source === a.come_from && c.source_id === i.id));
      fresh.forEach(i => S.comments.push({ id: "c" + (++S.n), ticket_id: i.ticket, author_id: null, author_name: i.by || "Someone in " + a.come_from, body: i.body, created_at: i.at, mentions: [], source: a.come_from, source_id: i.id }));
      return ok(fresh.length);
    },
    set_cover: a => {
      S.calls.push(["set_cover", a.attachment, a.new_picture.length]); const f = S.files.find(x => x.id === a.attachment && x.ready), t = f && S.tickets.find(x => x.id === f.ticket_id);
      if (!t || !canEdit(t.board_id)) return no("That picture has been deleted, or you can't change this ticket.");
      if (!/^data:image\/jpeg;base64,/.test(a.new_picture) || a.new_picture.length > 30000) return { data: null, error: err("violates check constraint", "23514") };
      S.covers = [...S.covers.filter(c => c.ticket_id !== t.id), { ticket_id: t.id, attachment_id: f.id, picture: a.new_picture }]; S.stamp(); return ok(null);
    },
    clear_cover: a => { S.covers = S.covers.filter(c => c.ticket_id !== a.ticket); S.stamp(); return ok(null); },
    arrange_tickets: a => { S.calls.push(["arrange", a.ids, a.ranks]); a.ids.forEach((id, i) => { const t = S.tickets.find(x => x.id === id && x.column_id === a.col); if (t) { t.rank = a.ranks[i]; t.updated_at = now(); } }); S.stamp(); return ok(null); },
    duplicate_ticket: a => {
      const t = S.tickets.find(x => x.id === a.ticket); if (!t) return no("That ticket has been deleted.");
      if (!canEdit(t.board_id)) return { data: null, error: err("new row violates row-level security policy", "42501") };
      const b = S.boards.find(x => x.id === t.board_id), done = t.status === "done", row = { id: "t" + (++S.n), num: ++b.ticket_counter, board_id: b.id, title: t.title.slice(0, 133) + " (copy)", description: t.description, status: done ? "todo" : t.status, column_id: done ? null : t.column_id || null, priority: t.priority, label_ids: [...(t.label_ids || [])], epic: !!t.epic, colour: t.colour, parent_id: t.parent_id || null, assignee: "", assignee_id: null, due_date: null, archived: false, created_by: me(), created_at: now(), updated_at: now() };
      S.tickets.push(row); S.steps.filter(s => s.ticket_id === t.id).forEach(s => S.steps.push({ id: "s" + (++S.n), team_id: "team", ticket_id: row.id, body: s.body, done: false, created_at: now() })); S.stamp(); S.ping(); return ok(row.id);
    },
    delete_board: a => {
      const b = S.boards.find(x => x.id === a.board); if (!b || !(b.private_to ? seen(b) : owner() || b.created_by === me())) return no("That board has already been deleted, or it isn't yours to delete.");
      S.boards = S.boards.filter(x => x !== b); S.bin.unshift({ ...b, tickets: S.tickets.filter(t => t.board_id === b.id), at: now(), by: S.members.find(m => m.user_id === me()).name }); S.tickets = S.tickets.filter(t => t.board_id !== b.id); return ok(null);
    },
    share_board: a => { const b = S.boards.find(x => x.id === a.board && x.private_to === me()); if (!b) return no("That board can't be shared."); b.private_to = null; S.ping(); return ok(null); },
    my_bin: () => ok(inTeam() ? S.bin.filter(b => b.private_to ? seen(b) : owner() || b.created_by === me()).map(b => ({ id: b.id, name: b.name, colour: b.colour, tickets: b.tickets.length, deleted_at: b.at, deleted_by: b.by, ends_at: new Date(Date.parse(b.at) + 30 * 864e5).toISOString(), private: !!b.private_to })) : []),
    restore_board: a => {
      if (!canAdd()) return no("Your team's plan doesn't have room for another board.");
      const { tickets, at, by, ...b } = S.bin.find(x => x.id === a.board); S.bin = S.bin.filter(x => x.id !== a.board); S.boards.push(b); S.tickets.push(...tickets); return ok(null);
    },
    purge_board: a => { if (!owner() && !S.bin.some(b => b.id === a.board && b.private_to === me())) return no("Only the team owner can do that."); S.bin = S.bin.filter(x => x.id !== a.board); return ok(null); },
    // Slack: tests put { connected, channel, workspace, problem, settings_url, assigned... } in __fake.slack.
    // Tickets by email: __fake.mail holds each board's settings, by its ID.
    board_email: a => canEdit(a.board) ? ok({ on: false, anyone: false, key: null, refused_at: null, refused_why: null, ...(S.mail || {})[a.board] }) : no("You can't change this board."),
    set_board_email: a => {
      if (!canEdit(a.board)) return no("You can't change this board.");
      const m = (S.mail ||= {})[a.board] ||= {}; if (!m.key || a.fresh) m.key = String(++S.n).padStart(12, "0");
      Object.assign(m, { on: a.turn_on, anyone: a.let_anyone }, a.fresh && { refused_at: null, refused_why: null }); S.calls.push(["set_board_email", a]); return rpcs.board_email(a);
    },
    my_slack: () => ok(!S.slack || !inTeam() ? { connected: false } : owner() ? { ...S.slack } : { connected: S.slack.connected, channel: S.slack.channel, workspace: S.slack.workspace }),
    set_slack: a => { if (!owner()) return no("Only the team owner can do that."); if (S.noSlack) return no("Slack isn't connected any more."); Object.assign(S.slack, a); S.calls.push(["set_slack", a]); return ok(null); },
    disconnect_slack: () => { if (!owner()) return no("Only the team owner can do that."); S.slack = null; return ok(null); },
    leave_team: () => { S.members = S.members.filter(m => m.user_id !== me()); return ok(null); },
  };
  const used = () => Object.values(S.stored).reduce((n, b) => n + b.size, 0);
  // Labels: a ticket keeps only its board's, each once, five at most, as tickets_before_write does.
  const tidy = t => { if (t.label_ids) t.label_ids = S.labels.filter(l => l.board_id === t.board_id && t.label_ids.includes(l.id)).map(l => l.id); return !t.label_ids || t.label_ids.length <= 5; };
  const clean = n => n.replace(/\s+/g, " ").trim();
  const nameIt = t => { const m = t.assignee_id && S.members.find(x => x.user_id === t.assignee_id); if (m) t.assignee = m.name; };
  function from(table) {
    let op = "select", payload, filt = null, tests = [], cut = null, single = false, counts = false;
    const rows = () => table === "plans" ? S.plans : !inTeam() ? [] : table === "team_members" ? S.members : table === "team_invites" ? (owner() ? S.invites : []) : table === "tickets" ? S.tickets : table === "ticket_comments" ? S.comments : table === "ticket_attachments" ? S.files : table === "labels" ? S.labels : table === "ticket_steps" ? S.steps : table === "ticket_history" ? S.history : table === "board_columns" ? S.columns.filter(c => S.boards.some(b => b.id === c.board_id)) : table === "expected_people" ? (owner() ? S.expected : []) : S.boards;
    if (table === "tickets") S.tickets.forEach(t => { t.archived = !!t.archived; });
    const q = {
      select(c) { counts = /ticket_attachments\(count\)/.test(c || ""); return q; }, order() { return q; }, single() { single = true; return q; },
      insert(r) { op = "insert"; payload = r; return q; }, update(r) { op = "update"; payload = r; return q; },
      delete() { op = "delete"; return q; }, eq(c, v) { if (c.includes(".")) return q; filt = [c, v]; tests.push(r => r[c] === v); return q; },
      in(c, v) { tests.push(r => v.includes(r[c])); return q; },
      gte(c, v) { tests.push(r => r[c] >= v); return q; },
      neq(c, v) { tests.push(r => r[c] !== v); return q; }, range(a, b) { cut = [a, b + 1]; return q; },
      then(res, rej) { return run().then(res, rej); },
    };
    async function run() {
      await new Promise(r => setTimeout(r, 15));
      S.stamp();
      // Tests set __fake.fail = { code, message, op? } to make requests fail (all, or one kind).
      if (S.fail && (!S.fail.op || S.fail.op === op)) return { data: null, error: err(S.fail.message, S.fail.code) };
      if (op === "update") S.calls.push(["update", table, payload]);
      // What only its owner can change: reactions, follows and saved filters. Covers are only read.
      const OWN = { comment_reactions: "reactions", ticket_followers: "follows", saved_filters: "filters", ticket_covers: "covers" }[table];
      if (OWN) {
        const hit = S[OWN].filter(r => tests.every(f => f(r)) && (OWN === "follows" || OWN === "filters" ? r.user_id === me() : true));
        if (op === "select") { S.sent.push([table, hit.length]); return { data: hit.slice(...(cut || [])).map(r => ({ ...r })), error: null }; }
        if (op === "delete") { S[OWN] = S[OWN].filter(r => !(hit.includes(r) && r.user_id === me())); if (OWN === "reactions") S.ping(); return { data: null, error: null }; }
        const row = { id: "o" + (++S.n), user_id: me(), created_at: now(), ...payload };
        if (OWN === "filters") {
          if (S.filters.some(f => f.user_id === me() && f.name.toLowerCase() === row.name.toLowerCase())) return no("You already have a filter with that name.");
          row.board_id = (S.labels.find(l => l.id === row.label_id) || S.tickets.find(t => t.id === row.epic_id) || {}).board_id || null;
        } else if (S[OWN].some(r => r.user_id === me() && r.comment_id === row.comment_id && r.ticket_id === row.ticket_id && r.emoji === row.emoji)) return { data: null, error: err("duplicate key", "23505") };
        S[OWN].push(row); if (OWN === "reactions") S.ping(); return { data: { ...row }, error: null };
      }
      if (op === "insert" && table === "boards" && !canAdd()) return { data: null, error: err("Board limit reached", "P0001") };
      if (op === "insert" && table === "tickets" && !canEdit(payload.board_id)) return { data: null, error: err("new row violates row-level security policy", "42501") };
      if (table === "labels") {
        tests.push(r => S.boards.some(b => b.id === r.board_id));   // hidden with their board in the bin
        const board = op === "insert" ? payload.board_id : (S.labels.find(l => l.id === (filt || [])[1]) || {}).board_id;
        if (op !== "select" && !canEdit(board)) return { data: null, error: err("new row violates row-level security policy", "42501") };
        if (op === "insert" && S.labels.filter(l => l.board_id === board).length >= 20) return no("A board can have up to 20 labels.");
        const name = payload && payload.name && clean(payload.name);
        if (name && S.labels.some(l => l.board_id === board && l.id !== filt?.[1] && l.name.toLowerCase() === name.toLowerCase())) return no("This board already has a label with that name.");
        if (name) payload.name = name;
      }
      if (table === "board_columns" && op !== "select") {
        const old = S.columns.find(c => c.id === (filt || [])[1]), board = op === "insert" ? payload.board_id : old && old.board_id;
        if (!canEdit(board)) return { data: null, error: err("new row violates row-level security policy", "42501") };
        if (op === "insert" && S.columns.filter(c => c.board_id === board).length >= 14) return no("A board can have up to 14 columns.");
        const only = old && !S.columns.some(c => c !== old && c.board_id === board && (c.status === "done") === (old.status === "done"));
        if (only && (op === "delete" || (payload.status && (payload.status === "done") !== (old.status === "done")))) return no(old.status === "done" ? "A board needs at least one finished column." : "A board needs at least one column that isn't finished.");
        const name = payload && payload.name && clean(payload.name);
        if (name && (name.toLowerCase() === "backlog" || S.columns.some(c => c.board_id === board && c !== old && c.name.toLowerCase() === name.toLowerCase()))) return no("This board already has a column with that name.");
        S.ping();
        if (op === "insert") { const row = { id: "00000000-0000-4000-7000-" + String(++S.n).padStart(12, "0"), team_id: "team", created_at: now(), ...payload, name }; S.columns.push(row); S.fill(); return { data: { ...row }, error: null }; }
        const inside = S.tickets.filter(t => t.column_id === old.id);
        if (op === "delete") { S.columns = S.columns.filter(c => c !== old); inside.forEach(t => { t.column_id = null; settle(t); t.updated_at = now(); }); }
        else { Object.assign(old, payload, name ? { name } : {}); inside.forEach(t => { t.status = old.status; t.updated_at = now(); }); }
        return { data: null, error: null };
      }
      if (table === "tickets" && payload && payload.column_id && !S.columns.some(c => c.id === payload.column_id)) return no("That column isn't on this board.");
      if (table === "tickets" && payload && payload.parent_id) { const t = op === "insert" ? { ...payload, id: "new" } : S.tickets.find(x => x.id === filt[1]), bad = t && misfit(t, payload.parent_id); if (bad) return no(bad); }
      if (table === "tickets" && payload && payload.label_ids && payload.label_ids.length > 5) return no("A ticket can have up to 5 labels.");
      if (op === "select" && table === "boards") tests.push(seen);
      if (op === "select" && table === "tickets") tests.push(r => seenId(r.board_id));
      if (table === "tickets" && payload && payload.assignee_id) { const t = op === "insert" ? payload : S.tickets.find(x => x.id === filt[1]), b = t && S.boards.find(x => x.id === t.board_id); if (b && b.private_to && b.private_to !== payload.assignee_id) return no("Nobody else can see this board, so its tickets can only be given to you."); }
      if (op === "select") { const data = rows().filter(r => tests.every(f => f(r))).slice(...(cut || [])).slice(0, 1000).map(r => ({ ...r, ...(table === "boards" && { column_order: r.column_order || [], board_columns: S.columns.filter(c => c.board_id === r.id).map(c => ({ ...c })) }), ...(table === "ticket_comments" && { comment_reactions: S.reactions.filter(x => x.comment_id === r.id).map(({ user_id, emoji, created_at }) => ({ user_id, emoji, created_at })) }), ...(counts && { ticket_attachments: [{ count: S.files.filter(f => f.ticket_id === r.id && f.ready).length }] }) })); S.sent.push([table, data.length, JSON.stringify(data).length]); return { data, error: null }; }
      if (table === "ticket_steps" && op === "insert" && S.steps.filter(s => s.ticket_id === payload.ticket_id).length >= 50) return no("A checklist can have up to 50 steps.");
      S.ping();
      if (op === "insert") {
        let row;
        if (table === "ticket_attachments") {
          if (used() + payload.size > plan().storage_mb * 1048576) return no("There isn't enough room left in your team's file storage.");
          row = { id: "f" + (++S.n), team_id: "team", uploaded_by: me(), uploader_name: S.members.find(m => m.user_id === me()).name, ready: false, created_at: now(), ...payload };
        } else if (table === "labels") row = { id: "l" + (++S.n), team_id: "team", colour: "grey", created_at: now(), ...payload };
        else if (table === "ticket_steps") row = { id: "s" + (++S.n), team_id: "team", done: false, created_at: now(), ...payload };
        else if (table === "ticket_comments") row = { id: "c" + (++S.n), author_id: me(), author_name: S.members.find(m => m.user_id === me()).name, created_at: now(), mentions: [], ...payload };
        else         if (table === "boards") row = { id: "00000000-0000-4000-8000-" + String(++S.n).padStart(12, "0"), name: payload.name, colour: payload.colour || "grey", created_by: me(), private_to: payload.private_to || null, ticket_counter: 0, created_at: now(), updated_at: now() }, row.code = codeFor(payload.code, row);
        else if (table === "tickets") {
          const b = S.boards.find(b => b.id === payload.board_id);
          if (!b) return { data: null, error: err("Board not found") };
          row = { id: "t" + (++S.n), num: ++b.ticket_counter, description: "", assignee: "", assignee_id: null, start_date: null, due_date: null, moved_at: now(), epic: false, colour: "purple", parent_id: null, parts: 0, parts_done: 0, created_at: now(), updated_at: now(), ...payload };
          nameIt(row); tidy(row); settle(row);
        }
        rows().push(row); if (table === "boards") S.fill(); return { data: { ...row }, error: null };
      }
      const i = rows().findIndex(t => t.id === filt[1]);
      if (op === "update") {
        const hit = rows().filter(r => tests.every(f => f(r)));
        if (table === "ticket_comments") { const mine = hit.filter(r => r.author_id === me()); mine.forEach(r => { if (payload.body !== r.body) r.edited_at = now(); Object.assign(r, payload); }); return { data: mine.map(r => ({ id: r.id })), error: null }; }
        // As tickets_history does, closely enough to show
        const placed = t => t.epic ? (t.status === "done" ? "Finished" : "Open") : t.column_id ? (S.columns.find(c => c.id === t.column_id) || { name: "a deleted column" }).name : "Backlog";
        if (table === "tickets") hit.forEach(r => { const was = [placed(r), r.assignee_id, r.assignee, r.due_date || "", r.start_date || ""]; setTimeout(() => { const add = (kind, was, became) => S.history.push({ id: "h" + (S.history.length + 1), ticket_id: r.id, actor_id: me(), actor_name: S.members.find(m => m.user_id === me())?.name || "", kind, was, became, created_at: now() });
          if (placed(r) !== was[0]) add("moved", was[0], placed(r)); if (r.assignee_id !== was[1]) add("assigned", was[2] || "", r.assignee || ""); if ((r.due_date || "") !== was[3]) add("due", was[3], r.due_date || ""); if ((r.start_date || "") !== was[4]) add("start", was[4], r.start_date || ""); }, 0); });
        if (table === "tickets" && hit.some(r => { const t = { ...r, ...payload }; return t.start_date && t.due_date && t.start_date > t.due_date; })) return no("A ticket can't start after it's due.");
        const when = now(); if (table === "boards" && payload.code) payload = { ...payload, code: codeFor(payload.code, { ...hit[0], ...payload }) };
        hit.forEach(r => { const was = r.column_id; if (table === "tickets") setTimeout(() => { if (r.column_id !== was) r.moved_at = when; }); if (table === "tickets" && (("column_id" in payload && payload.column_id !== was) || (payload.status && payload.status !== r.status))) r.rank = null; Object.assign(r, payload, table === "labels" ? {} : { updated_at: when }); nameIt(r); if (table === "tickets") { tidy(r); settle(r); } if (r.status && r.status !== "done") r.archived = false; if (table === "tickets" && last) last.set(r.id, shape(r)); });
        return { data: hit.slice(0, 1000).map(r => ({ id: r.id, updated_at: r.updated_at, ...(table === "boards" && { code: r.code }) })), count: hit.length, error: null };
      }
      if (op === "delete") {
        const [gone] = rows().splice(i, 1);
        if (table === "tickets") S.tickets.forEach(t => { if (t.parent_id === gone.id) { t.parent_id = null; t.updated_at = now(); } });
        if (table === "boards") S.tickets = S.tickets.filter(t => t.board_id !== gone.id);
        if (table === "labels") S.tickets.forEach(t => { if ((t.label_ids || []).includes(gone.id)) { t.label_ids = t.label_ids.filter(x => x !== gone.id); t.updated_at = now(); } });
        return { data: null, error: null };
      }
    }
    return q;
  }
  function myBoards() {
    return S.boards.filter(seen).map(b => {
      const all = S.tickets.filter(t => t.board_id === b.id && !t.archived), ts = all.filter(t => !t.epic), c = s => ts.filter(t => t.status === s).length;
      const last = [b.updated_at, ...all.map(t => t.updated_at)].sort().pop();
      return { id: b.id, name: b.name, code: b.code, created_at: b.created_at, last_activity: last, total: ts.length, epics: all.length - ts.length,
        backlog: c("backlog"), todo: c("todo"), doing: c("doing"), review: c("review"), done: c("done"), can_edit: canEdit(b.id), can_delete: owner() || !!b.private_to || b.created_by === me(), private: !!b.private_to, colour: b.colour, archived: S.tickets.filter(t => t.board_id === b.id && t.archived).length,
        columns: inOrder(b).map(c => ({ name: c.name, colour: c.colour, tickets: ts.filter(t => t.column_id === c.id).length })).filter(c => c.tickets) };
    }).sort((a, b) => b.last_activity.localeCompare(a.last_activity));
  }
  window.supabase = { createClient() { restore(); return {
    auth, from: table => { use(); return from(table); },
    storage: { from: () => ({
      async upload(path, body, o) { await new Promise(r => setTimeout(r, S.slow || 5)); S.calls.push(["upload", path, o.contentType, body.type]); if (S.noUpload) return { data: null, error: { message: "Refused", statusCode: "400" } }; S.stored[path] = body; return ok({ path }); },
      async download(path) { return S.stored[path] ? ok(S.stored[path]) : { data: null, error: { message: "Object not found" } }; },
      async remove(paths) { paths.forEach(p => { delete S.stored[p]; }); S.calls.push(["removed", paths]); return ok(paths); },
    }) },
    async rpc(name, args) { use(); S.stamp(); S.asked[name] = (S.asked[name] || 0) + 1; if (S.fail && (!S.fail.op || (S.fail.op === "arrange" && name === "arrange_tickets"))) return { data: null, error: err(S.fail.message, S.fail.code) }; if (!/^(my_|stray_|finish_|search_)/.test(name)) { S.peopleAt++; S.ping(); } return rpcs[name](args); },
    realtime: { setAuth() {} }, removeChannel(c) { S.channels = S.channels.filter(x => x !== c.cb); },
    channel() { const c = { on(_, __, cb) { c.cb = cb; return c; }, subscribe() { S.channels.push(c.cb); return c; } }; return c; },
    functions: { async invoke(name, { body } = {}) { S.calls.push(["fn", name, body]);
      if (name === "invite-member") {
        const { error } = rpcs.add_invite({ invite_email: body.email });
        return error ? { data: null, error: { context: { json: async () => ({ error: error.message }) } } } : ok({ ok: true, emailed: !S.noEmail });
      }
      if (name === "notify") return ok({ sent: 1 });
      if (name === "slack-connect") {
        use(); const bad = m => ({ data: null, error: { context: { json: async () => ({ error: m }) } } });
        if (S.slackError) return bad(S.slackError);
        if (body.action === "start") return ok({ url: "/__slack" });
        if (body.action === "test") { if (!S.slackGone) return ok({ ok: true }); Object.assign(S.slack, { connected: false, problem: S.slackGone }); return ok({ stopped: true }); }
        if (body.state !== "slack-good") return bad("That took too long, or was started by someone else. Please try connecting Slack again.");
        const t = everyTeam().find(x => x.id === (S.slackTeam || S.id)); t.slack = { connected: true, channel: "#general", workspace: "Acme HQ", problem: null, settings_url: "https://acme.slack.com/services/B1", assigned: true, comment: true, done: true, new: false };
        return ok({ team: t.id, channel: "#general" });
      }
      if (name === "list-invoices") return S.invoiceError ? { data: null, error: { context: { json: async () => ({ error: S.invoiceError }) } } } : ok({ invoices: S.invoices || [] });
      if (name === "create-checkout" && live()) { S.sub.plan = body.plan; return ok({ changed: true }); }
      if (name === "create-checkout" || name === "billing-portal") return { data: { url: "/__stripe" }, error: null };
      if (name === "delete-team") { use(); if (S.members.length > 1) return { data: null, error: { context: { json: async () => ({ error: "Remove the other people from the team first." }) } } }; S.members = []; S.boards = []; S.tickets = []; return ok({ ok: true }); }
      if (name === "delete-account") { S.tickets = []; S.boards = []; S.members = []; return { data: { ok: true }, error: null }; }
    } },
  }; } };
})();
