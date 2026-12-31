// Reads a CSV file exported from Jira. Nothing here touches the page or the network:
// Jira.read(text) returns the tickets it found, and app.js shows and saves them.
window.Jira = (() => {
"use strict";

const squash = s => s.replace(/\s+/g, " ").trim();

// Splits a CSV into rows of cells. Cells in quotes can hold commas and line breaks.
function split(text) {
  text = text.replace(/^\uFEFF/, "");
  // Jira lets people choose what goes between cells, so see what the first line uses.
  const first = text.slice(0, (text.indexOf("\n") + 1 || text.length + 1) - 1).replace(/"[^"]*"/g, "");
  const gap = [",", ";", "\t", "|"].map(c => [first.split(c).length, c]).sort((a, b) => b[0] - a[0])[0][1];
  const rows = [], stop = new RegExp(`[${gap}\\r\\n]`, "g");
  let row = [], at = 0;
  while (at < text.length) {
    let cell = "";
    if (text[at] === '"') {
      for (at++;;) {
        const end = text.indexOf('"', at);
        if (end < 0) { cell += text.slice(at); at = text.length; break; }
        cell += text.slice(at, end); at = end + 1;
        if (text[at] !== '"') break;
        cell += '"'; at++;                                 // two quotes mean one
      }
    }
    stop.lastIndex = at;
    const hit = stop.exec(text), end = hit ? hit.index : text.length;
    row.push(cell + text.slice(at, end)); at = end;
    if (text[at] === gap) { at++; if (at === text.length) row.push(""); continue; }
    if (text[at] === "\r" && text[at + 1] === "\n") at++;
    at++; rows.push(row); row = [];
  }
  if (row.length) rows.push(row);
  return rows.filter(r => r.some(c => c.trim()));
}

// Dates come in whatever style the Jira site uses, such as 30/Jan/27 12:00 AM.
const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
const NUMBERS = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4}|\d{2})(?!\d)/;
function day(y, m, d) {
  y = Number(y); if (y < 100) y += 2000;
  const at = new Date(Date.UTC(y, m - 1, d));
  return y >= 1900 && y < 2200 && at.getUTCMonth() === m - 1 && at.getUTCDate() === Number(d) ? at.toISOString().slice(0, 10) : null;
}
function date(text, monthFirst) {
  const s = text.trim(), month = name => MONTHS.indexOf(name.slice(0, 3).toLowerCase()) + 1;
  let m;
  if ((m = /^(\d{4})[/-](\d{1,2})[/-](\d{1,2})/.exec(s))) return day(m[1], m[2], m[3]);
  if ((m = /^(\d{1,2})[ /.-]+([a-z]{3,})[ /.,-]+(\d{4}|\d{2})(?!\d)/i.exec(s))) return month(m[2]) ? day(m[3], month(m[2]), m[1]) : null;
  if ((m = /^([a-z]{3,})[ /.-]+(\d{1,2})[ /.,-]+(\d{4}|\d{2})(?!\d)/i.exec(s))) return month(m[1]) ? day(m[3], month(m[1]), m[2]) : null;
  if ((m = NUMBERS.exec(s))) return monthFirst ? day(m[3], m[1], m[2]) : day(m[3], m[2], m[1]);
  return null;
}

// Which column a Jira status belongs in. People can change it before importing.
function column(status, category) {
  const s = status.toLowerCase(), c = category.toLowerCase();
  if (/backlog|icebox|someday/.test(s)) return "backlog";
  if (/^(to ?do|open|new|reopened|selected|ready for dev)/.test(s)) return "todo";
  if (c !== "done" && /ready (to|for) (deploy|release|live)/.test(s)) return "review";
  if (/^(done|closed|resolved|complete|finished|released|deployed|shipped|live\b|cancel|won.?t|rejected|declined|duplicate)/.test(s) || c === "done") return "done";
  if (/review|test|qa\b|approv|verif|staging/.test(s)) return "review";
  if (/progress|doing|develop|started|building|blocked|hold/.test(s) || c === "in progress") return "doing";
  return "todo";
}
function priority(name) {
  const s = name.toLowerCase();
  if (/highest|blocker|critical|urgent/.test(s)) return "Urgent";
  if (/lowest|low|minor|trivial/.test(s)) return "Low";
  if (/high|major/.test(s)) return "High";
  return "Medium";
}

// Jira's descriptions have their own markup. This keeps the words and drops the codes.
const plain = text => text.replace(/\r\n?/g, "\n")
  .replace(/^h[1-6]\.\s*/gm, "").replace(/^bq\.\s*/gm, "")
  .replace(/\{(?:color|code|noformat|panel|quote)(?::[^}\n]*)?\}/g, "")
  .replace(/\[~[^\]\n]*\]/g, "@someone")
  .replace(/\[([^|\]\n]+)\|([^|\]\n]+)(?:\|[^\]\n]*)?\]/g, (_, words, link) => words === link ? link : `${words} (${link})`)
  .replace(/!([^!|\s][^!|\n]*\.(?:png|jpe?g|gif|webp|svg))(?:\|[^!\n]*)?!/gi, "(picture: $1)")
  .replace(/\n{3,}/g, "\n\n").trim();

// Returns { tickets, projects, skipped, badDates }, or { problem } in words for people.
function read(text) {
  const [head, ...rows] = split(text);
  if (!head) return { problem: "That file is empty." };
  const heads = head.map(h => squash(h).toLowerCase());
  // Jira repeats a heading when there's more than one value, such as several labels.
  const all = (row, ...names) => heads.flatMap((h, i) => names.includes(h) && (row[i] || "").trim() ? [row[i].trim()] : []);
  const one = (row, ...names) => all(row, ...names)[0] || "";
  if (!heads.includes("summary"))
    return { problem: "That doesn't look like a Jira export, as it has no Summary column. Choose the CSV file from Jira's Export menu. Jira needs to be in English when you export it." };

  // 03/04/2027 could be either way round. Any date in the file with a day over 12 settles it.
  const seen = rows.flatMap(r => all(r, "due date", "created", "updated", "resolved")).map(s => NUMBERS.exec(s)).filter(Boolean);
  const monthFirst = seen.some(m => m[2] > 12) && !seen.some(m => m[1] > 12);

  let skipped = 0, badDates = 0;
  const tickets = [];
  rows.forEach(r => {
    const title = squash(one(r, "summary"));
    if (!title) { skipped++; return; }
    const id = one(r, "issue key", "work item key", "key"), due = one(r, "due date"), when = due ? date(due, monthFirst) : null;
    if (due && !when) badDates++;
    const status = one(r, "status") || "No status";
    tickets.push({
      key: /^[A-Z][A-Z0-9_]*-\d+$/i.test(id) ? id.toUpperCase() : "",
      title, description: plain(one(r, "description")), parent: squash(one(r, "parent summary")),
      status, column: column(status, one(r, "status category")), priority: priority(one(r, "priority")),
      person: squash(one(r, "assignee")).replace(/^unassigned$/i, "").slice(0, 60), due: when,
      sprint: heads.includes("sprint") ? !!one(r, "sprint") : null,
      labels: [...new Map(all(r, "labels").flatMap(l => l.split(/\s+/)).filter(Boolean).map(l => l.slice(0, 30)).map(l => [l.toLowerCase(), l])).values()],
    });
  });
  if (!tickets.length) return { problem: "There are no tickets in that file." };
  // Oldest first, so they're numbered here in the order they were made.
  const part = t => { const m = /^(.+)-(\d+)$/.exec(t.key); return m ? [m[1], Number(m[2])] : ["", 0]; };
  tickets.sort((a, b) => { const [p, n] = part(a), [q, k] = part(b); return p < q ? -1 : p > q ? 1 : n - k; });
  const projects = [...new Set(rows.map(r => squash(one(r, "project name"))).filter(Boolean))];
  return { tickets, projects: projects.length ? projects : [...new Set(tickets.map(t => part(t)[0]).filter(Boolean))], skipped, badDates };
}
return { read, column };
})();
