// Reads a board exported from Trello as JSON. Like jira.js, nothing here touches the page or
// the network: Trello.read(text) returns the tickets it found, in the same shape as Jira's.
window.Trello = (() => {
"use strict";

const words = v => typeof v === "string" ? v.replace(/\0/g, "") : "";
const squash = v => words(v).replace(/\s+/g, " ").trim();
const list = v => Array.isArray(v) ? v.filter(x => x && typeof x === "object") : [];
const inOrder = (a, b) => (Number(a.pos) || 0) - (Number(b.pos) || 0);
const cut = (s, n) => s.length > n ? s.slice(0, n - 1) + "…" : s;
const MOST_STEPS = 50;

// Trello's label colours, as the nearest of ours. They can end in _dark or _light.
const NEAREST = { green: "green", lime: "green", sky: "teal", blue: "blue", purple: "purple", pink: "pink", red: "red", orange: "orange", yellow: "orange", black: "grey" };
const shade = c => NEAREST[words(c).split("_")[0]] || "grey";
// Many Trello labels are only a colour, so that becomes the name: "green_dark" is "Dark green".
function labelName(l) {
  const [colour, tone] = words(l.color).split("_"), name = squash(l.name) || (colour ? (tone ? tone + " " : "") + colour : "");
  return name.slice(0, 30).trim().replace(/^./, c => squash(l.name) ? c : c.toUpperCase());
}

// Trello says when something is due to the minute. The day is the one it is here.
function day(iso) {
  const d = new Date(words(iso));
  return isNaN(d) || d.getFullYear() < 1900 || d.getFullYear() > 2199 ? null
    : [d.getFullYear(), d.getMonth() + 1, d.getDate()].map(n => String(n).padStart(2, "0")).join("-");
}

// Trello's descriptions are Markdown. Bold, italic, links and lists are kept, in the marks
// Kanbarn uses, and the rest becomes ordinary words.
const ADDRESS = "([^\\s()]+(?:\\([^\\s()]*\\)[^\\s()]*)*)(?:\\s+\"[^\"\\n]*\")?";
const PICTURE = new RegExp(`!\\[([^[\\]\\n]*)\\]\\(${ADDRESS}\\)`, "g"), LINK = new RegExp(`\\[([^[\\]\\n]*)\\]\\(${ADDRESS}\\)`, "g");
const marks = text => words(text).replace(/\r\n?/g, "\n")
  .replace(/^ *(?:```|~~~).*$/gm, "").replace(/`+([^`\n]+)`+/g, "$1")
  .replace(/^ *(?:-{3,}|\*{3,}|_{3,}) *$/gm, "")
  .replace(PICTURE, (_, name, url) => `[${name || "picture"}](${url})`)
  .replace(LINK, (_, name, url) => !name || name === url ? url : `[${name}](${url})`)
  .replace(/<(https?:\/\/[^\s<>]+)>/g, "$1")
  .replace(/^ {0,3}#{1,6} +(.+)$/gm, (_, s) => { const t = s.replace(/\*\*|__/g, "").replace(/ +#+ *$/, "").trim(); return t ? `**${t}**` : ""; })
  .replace(/^ {0,3}(?:> ?)+/gm, "").replace(/^( *)[*+] +/gm, "$1- ")
  .replace(/\*\*\*([^*\n]+)\*\*\*/g, "**_$1_**")
  .replace(/(?<![\w\\])__(?![\s_])([^_\n]+)__(?!\w)/g, "**$1**")
  .replace(/(?<![*\w\\])\*(?![\s*])([^*\n]*[^*\s\\])\*(?![*\w])/g, "_$1_")
  .replace(/~~([^~\n]+)~~/g, "$1")
  .replace(/\\([\\`*_{}[\]()#+\-.!~>|])/g, "$1")
  .replace(/\n{3,}/g, "\n\n").trim();
// A checklist step is only words.
const step = text => squash(marks(text).replace(/\[([^[\]\n]+)\]\(([^\s]+)\)/g, "$1 ($2)").replace(/\*\*/g, "").replace(/(?<!\w)_([^_\n]+)_(?!\w)/g, "$1"));

// Trello's steps can have a person and a date, which ours can't, so they go after the words.
function stepWith(words, who, due) {
  const date = due && new Date(due + "T12:00").toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
  const extra = [who, date].filter(Boolean).join(", "), end = extra ? ` (${cut(extra, 80)})` : "";
  return cut(words, 200 - end.length) + end;
}

const WRONG = "That doesn't look like a Trello board. In Trello, open the board's menu and choose Print, export and share, then Export as JSON.";

// Returns the same as Jira.read(), with what Trello has that Jira's file doesn't: each
// ticket's steps, whether its card is marked complete, and the colours of the labels.
function read(text) {
  let file;
  try { file = JSON.parse(text.replace(/^\uFEFF/, "")); } catch { return { problem: WRONG }; }
  if (!file || !Array.isArray(file.cards) || !Array.isArray(file.lists)) return { problem: WRONG };
  const lists = new Map(list(file.lists).filter(l => !l.closed).sort(inOrder).map((l, at) => [l.id, { name: squash(l.name) || "No name", at }]));
  const people = new Map(list(file.members).map(m => [m.id, (squash(m.fullName) || squash(m.username)).slice(0, 60)]));
  const checks = new Map();
  list(file.checklists).sort(inOrder).forEach(c => checks.set(c.idCard, [...checks.get(c.idCard) || [], c]));

  // What people have said, oldest first. The file only has a board's latest 1,000 changes, but
  // each card knows how many comments it has, so any that are missing can be counted.
  const called = new Map(list(file.members).map(m => [words(m.username).toLowerCase(), squash(m.fullName)]));
  const said = new Map();
  list(file.actions).filter(a => /^(?:comment|copyComment)Card$/.test(a.type) && a.data && a.data.card).forEach(a => {
    const at = new Date(words(a.date)), body = marks(a.data.text).replace(/(?<![\w@/.])@(\w{3,})/g, (all, name) => called.get(name.toLowerCase()) ? "@" + called.get(name.toLowerCase()) : all);
    if (isNaN(at) || !body || !words(a.id)) return;
    const who = a.memberCreator || {}, c = { id: a.id, by: (squash(who.fullName) || squash(who.username)).slice(0, 60), at: at.toISOString(), body };
    said.set(a.data.card.id, [...said.get(a.data.card.id) || [], c]);
  });

  let missed = 0, skipped = 0, archived = 0, templates = 0, badDates = 0, shared = 0, spareSteps = 0;
  const tickets = [], colours = new Map();
  list(file.cards).sort(inOrder).forEach(c => {
    const from = lists.get(c.idList), title = squash(c.name);
    if (c.closed || !from) { archived++; return; }
    if (c.isTemplate) { templates++; return; }
    if (!title) { skipped++; return; }
    const due = c.due ? day(c.due) : null, labels = new Map();
    if (c.due && !due) badDates++;
    list(c.labels).forEach(l => {
      const name = labelName(l), k = name.toLowerCase();
      if (name && !labels.has(k)) labels.set(k, name);
      if (name && !colours.has(k)) colours.set(k, shade(l.color));
    });
    const [person = "", ...others] = (Array.isArray(c.idMembers) ? c.idMembers : []).map(id => people.get(id)).filter(Boolean);
    if (others.length) shared++;
    // A ticket has one checklist, so with several each step says which it was in.
    const own = (checks.get(c.id) || []).filter(k => list(k.checkItems).length);
    const steps = own.flatMap(k => list(k.checkItems).sort(inOrder).map(i => [squash(k.name), step(i.name), i.state === "complete", people.get(i.idMember), i.due && day(i.due)]))
      .filter(([, body]) => body).map(([name, body, done, who, by]) => ({ body: stepWith(own.length > 1 && name ? `${cut(name, 60)}: ${body}` : body, who, by), done }));
    spareSteps += Math.max(0, steps.length - MOST_STEPS);
    const comments = (said.get(c.id) || []).sort((a, b) => a.at < b.at ? -1 : a.at > b.at ? 1 : 0);
    missed += Math.max(0, (Number((c.badges || {}).comments) || 0) - comments.length);
    // Attached files and links. Trello's file only says where they are, and people need to log in there to open them.
    const files = list(c.attachments).sort(inOrder).map(a => ({ name: squash(a.name), url: words(a.url).trim() })).filter(a => a.name || a.url);
    tickets.push({
      comments, key: /^[a-z0-9]{4,20}$/i.test(words(c.shortLink)) ? "https://trello.com/c/" + c.shortLink : "",
      title, description: marks(c.desc), parent: "", under: "", epic: false, others, files,
      status: from.name, at: from.at, column: Jira.column(from.name.replace(/^[^\p{L}\p{N}]+/u, ""), ""), priority: "Medium",
      person, due, sprint: null, finished: !!c.dueComplete, steps: steps.slice(0, MOST_STEPS), labels: [...labels.values()],
    });
  });
  if (!tickets.length) return { problem: archived ? "Every card on that board is archived, so there's nothing to import." : "There are no cards on that board." };
  tickets.sort((a, b) => a.at - b.at);
  return { tickets, projects: [squash(file.name)].filter(Boolean), skipped, badDates, missed, archived, templates, shared, spareSteps, colours };
}
return { read, WRONG };
})();
