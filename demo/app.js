// Doors Open Baltimore: a frozen demo of a 2025 pilot app.
// No accounts, no outside code, and no server but the prompt box's (box.js).
// Everyone except you is made up, and what you enter stays in this browser:
// data-private marks it, and the prompt box and its record of a visit leave out what is marked so.
// So does whatever shows it again: the doors you were at, and the list once it is sorted from where you are.
"use strict";

const COLORS = {
  MAGENTA: "#FF00FF", CYAN: "#00FFFF", YELLOW: "#FFFF00", RED: "#FF0000", GREEN: "#00FF00",
  BLUE: "#0000FF", ORANGE: "#FF8000", PURPLE: "#8000FF", PINK: "#FF0080", LIME: "#80FF00",
};
const VOLUNTEERS = ["ROSA", "DEV", "JUNE", "MALIK", "INGRID", "TEO"];
const EXPLORERS = ["PRIYA", "WALT", "NADIA", "OTIS", "LENA", "HUGO", "FERN", "AMARA", "CLYDE", "YUKI"];
const REPLIES = ["GOOD TO KNOW, THANKS!", "ON MY WAY.", "SAVE ME A SPOT.", "WHICH DOOR SHOULD I OPEN NEXT?"];
const KEY = "doors-open-demo";
const FRESH = {
  name: "", role: "explorer", color: "PURPLE", clock: "11:30", tab: "doors",
  here: null,       // index of the site where you pressed I'M HERE
  party: 1,
  visits: [],       // { site, time } for each site where you were checked in
  stars: {},        // site index -> 1 to 5
  queue: [],        // made-up explorers waiting for you, when you volunteer
  served: [],       // { name, party, site, time } checked in by you
  delay: 5, chatOff: false,
  chat: [
    { from: "WALT", color: "ORANGE", site: 9, time: "10:42", text: "FIRST DOOR OF THE DAY. WHERE IS EVERYONE HEADED NEXT?" },
    { from: "NADIA", color: "CYAN", site: 28, time: "10:58", text: "STARTING IN MOUNT VERNON AND WALKING NORTH AFTER LUNCH." },
    { from: "JUNE", color: "LIME", site: 13, time: "11:15", text: "VOLUNTEER HERE. LOOK FOR THE LIME SCREEN AND I'LL CHECK YOU IN." },
  ],
};

const { sites, start, name: eventName } = window.EVENT;
let state = load();
let position = null;          // your real location, only if you share it; never saved
let query = "";
let openOnly = false;
let timers = [];

const $ = (id) => document.getElementById(id);

function load() {
  try { return { ...structuredClone(FRESH), ...JSON.parse(localStorage.getItem(KEY)) }; }
  catch { return structuredClone(FRESH); }
}
function save() {
  try { localStorage.setItem(KEY, JSON.stringify(state)); } catch { /* private window: keep going without saving */ }
}

// Builds an element. Text is always set as text, never as HTML.
function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else if (key in node && key !== "list") node[key] = value;
    else node.setAttribute(key, value);
  }
  node.append(...children.flat().filter((child) => child !== null && child !== undefined && child !== false));
  return node;
}
const button = (text, onclick, props = {}) => el("button", { type: "button", onclick, ...props }, text);
const pick = (list) => list[Math.floor(Math.random() * list.length)];
const isStaff = () => state.role !== "explorer";

// ---------- time and distance ----------

const minutes = (time) => { const [h, m] = time.split(":").map(Number); return h * 60 + m; };
const isOpen = (site) => minutes(state.clock) >= minutes(site.startTime) && minutes(state.clock) < minutes(site.endTime);
function clockText(time) {
  const [h, m] = time.split(":").map(Number);
  return `${h % 12 || 12}:${String(m).padStart(2, "0")}${h < 12 ? "A" : "P"}`;
}
function hoursText(site) {
  const [a, b] = [site.startTime, site.endTime].map((time) => Math.floor(minutes(time) / 60));
  const half = (h) => (h < 12 ? "A" : "P");
  return `${a % 12 || 12}${half(a) === half(b) ? "" : half(a)}-${b % 12 || 12}${half(b)}`;
}
function partOfDay() {
  const hour = minutes(state.clock) / 60;
  return hour < 12 ? "MORNING" : hour < 17 ? "AFTERNOON" : "EVENING";
}
function measure(site) {
  const from = position || start, rad = Math.PI / 180;
  const [lat1, lat2] = [from.latitude * rad, site.latitude * rad];
  const dLon = (site.longitude - from.longitude) * rad;
  const a = Math.sin((lat2 - lat1) / 2) ** 2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) ** 2;
  const bearing = Math.atan2(Math.sin(dLon) * Math.cos(lat2),
    Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLon)) / rad;
  return { miles: 3958.8 * 2 * Math.asin(Math.sqrt(a)), bearing: (bearing + 360) % 360 };
}
const COMPASS = ["NORTH", "NORTHEAST", "EAST", "SOUTHEAST", "SOUTH", "SOUTHWEST", "WEST", "NORTHWEST"];

// ---------- shared pieces ----------

function toast(text) {
  $("toast").textContent = text;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => { $("toast").textContent = ""; }, 3500);
}
function ask(...content) {
  const dialog = $("dialog");
  dialog.replaceChildren(...content.flat());
  if (!dialog.open) dialog.showModal();
}
const closeDialog = () => $("dialog").close();

// data-part names a part of the page for the question marks (story.parts.json).
const header = (title, part) => el("div", { className: "row" }, el("h1", { "data-part": part }, title),
  button("⚙", () => settings(), { "data-part": "settings", className: "icon", ariaLabel: "Settings", title: "SETTINGS" }));

function siteMeta(site) {
  const { miles, bearing } = measure(site);
  const arrow = el("span", { className: "arrow", role: "img", ariaLabel: COMPASS[Math.round(bearing / 45) % 8] }, "↑");
  arrow.style.transform = `rotate(${bearing}deg)`;
  return el("div", { className: "row meta" }, el("span", { "data-part": "distance" }, `${miles.toFixed(1)} mi`, arrow), el("span", {}, hoursText(site)));
}
const siteLinks = (site) => [
  el("a", { className: "button", href: site.url, target: "_blank", rel: "noopener noreferrer" }, "ABOUT"),
  el("a", { className: "button", target: "_blank", rel: "noopener noreferrer",
    href: `https://www.openstreetmap.org/?mlat=${site.latitude}&mlon=${site.longitude}#map=18/${site.latitude}/${site.longitude}` },
  "NAVIGATE TO"),
];
function nameTag(text, color) {
  const tag = el("div", { className: "name" }, text);
  tag.style.background = COLORS[color];
  tag.style.color = inkOn(color);
  return tag;
}
const inkOn = (color) => (["BLUE", "PURPLE"].includes(color) ? "#fff" : "#000");
function starRow(index) {
  const given = state.stars[index] || 0;
  return el("div", { className: "stars", role: "group", ariaLabel: "Star rating" }, [1, 2, 3, 4, 5].map((n) =>
    button(n <= given ? "★" : "☆", () => {
      if (given === n) delete state.stars[index]; else state.stars[index] = n;
      render();
    }, { ariaLabel: `${n} star${n > 1 ? "s" : ""}`, ariaPressed: String(n === given) })));
}

// ---------- DOORS ----------

function doorsScreen() {
  const list = el("div", position ? { "data-private": "" } : {});
  const title = header("", "title");
  function fill() {
    const found = sites.map((site, index) => ({ site, index, miles: measure(site).miles }))
      .filter(({ site }) => (!openOnly || isOpen(site)) && `${site.name} ${site.address}`.toLowerCase().includes(query.trim().toLowerCase()))
      .sort((a, b) => a.miles - b.miles);
    title.firstChild.textContent = `DOORS (${found.length})`;
    list.replaceChildren(...found.map(({ site, index }) => doorCard(site, index)));
    if (!found.length) list.append(el("div", { className: "card clear" }, query.trim() ? "NO DOORS MATCH" : "NO DOORS ARE OPEN NOW"));
  }
  const hello = isStaff() ? `THANKS FOR SERVING AS A VOLUNTEER THIS ${partOfDay()}, ${state.name}` : `GOOD ${partOfDay()}, ${state.name}`;
  const invite = isStaff()
    ? "WHERE WILL YOU BE WELCOMING EXPLORERS? PRESS I'M HERE WHEN YOU'VE ARRIVED AND ARE READY TO CHECK PEOPLE IN."
    : "WHICH OPEN DOOR WILL YOU EXPLORE? PRESS I'M HERE WHEN YOU'VE ARRIVED AND A VOLUNTEER WILL CHECK YOU IN.";
  const search = el("input", { type: "search", placeholder: "FILTER DOORS", ariaLabel: "Filter doors", "data-private": "", value: query,
    oninput: (event) => { query = event.target.value; fill(); } });
  const only = el("input", { type: "checkbox", checked: openOnly, onchange: (event) => { openOnly = event.target.checked; fill(); } });
  fill();
  return [title, el("p", { className: "hello", "data-private": "" }, hello), el("p", { className: "ask" }, invite), search,
    el("div", { className: "row meta" }, el("label", { className: "check", "data-part": "doors" }, only, "OPEN NOW"),
      button(position ? "FROM: YOU" : `FROM: ${start.name}`, locate, { className: "small", title: "Change where distances start" })),
    list];
}

function doorCard(site, index) {
  const visit = state.visits.findIndex((v) => v.site === index);
  const here = state.here === index;
  const label = here ? (isStaff() ? "YOU ARE WELCOMING HERE" : "WAITING FOR A VOLUNTEER")
    : visit >= 0 && !isStaff() ? `CHECKED IN @ ${clockText(state.visits[visit].time)}` : "I'M HERE!";
  return el("section", here || visit >= 0 ? { "data-private": "" } : {}, siteMeta(site), el("div", { className: "card" },
    el("div", { className: "row" }, el("h2", {}, site.name.toUpperCase()),
      visit >= 0 && el("span", { className: "medal", title: `DOOR NUMBER ${visit + 1}` }, `★ ${visit + 1}`)),
    button(label, () => arrive(index), { "data-part": "here", disabled: here || (visit >= 0 && !isStaff()) }), siteLinks(site)));
}

function locate() {
  if (position) { position = null; render(); return; }
  if (!navigator.geolocation) { toast("THIS BROWSER CAN'T SHARE A LOCATION"); return; }
  toast("ASKING YOUR BROWSER FOR YOUR LOCATION...");
  navigator.geolocation.getCurrentPosition(
    ({ coords }) => { position = { latitude: coords.latitude, longitude: coords.longitude }; toast("SORTED FROM WHERE YOU ARE"); render(); },
    () => toast(`NO LOCATION. DISTANCES STAY FROM ${start.name}`), { timeout: 10000 });
}

function arrive(index) {
  if (isStaff()) {
    state.here = index;
    state.queue = [];
    state.tab = "opened";
    render();
    return;
  }
  const size = el("input", { type: "number", min: 1, max: 20, value: state.party, required: true });
  ask(el("form", { onsubmit: (event) => {
    event.preventDefault();
    state.party = Number(size.value);
    state.here = index;
    state.tab = "opened";
    closeDialog();
    render();
  } }, el("h2", {}, sites[index].name.toUpperCase()),
  el("label", { className: "field" }, el("span", {}, "HOW MANY EXPLORERS ARE YOU CHECKING IN?"), size),
  el("button", { className: "main" }, "KNOCK, KNOCK"), button("NOT YET", closeDialog)));
}

// ---------- OPENED ----------

const greeterAt = (index) => ({
  name: VOLUNTEERS[index % VOLUNTEERS.length],
  color: Object.keys(COLORS)[(index * 3 + 1) % 10],
});

function openedScreen() {
  return isStaff() ? volunteerScreen() : explorerScreen();
}

function explorerScreen() {
  const parts = [header(`OPENED (${state.visits.length})`, "opened")];
  if (state.here !== null) {
    const site = sites[state.here], greeter = greeterAt(state.here);
    parts.push(el("p", { className: "hello", "data-private": "" }, `WELCOME TO ${site.name.toUpperCase()}, ${state.name}`),
      el("p", { className: "ask" }, "KNOCK, KNOCK, WHO'S HERE TO GREET YOU AND CHECK YOU IN?"),
      el("div", { className: "row meta" }, el("span", { "data-part": "colors" }, `FIND: ${greeter.color}`), el("span", {}, "ANY MOMENT NOW")),
      el("div", { className: "card" }, nameTag(greeter.name, greeter.color),
        button("LEAVE BEFORE CHECK-IN", () => { state.here = null; render(); toast("YOU LEFT THE CHECK-IN QUEUE"); })));
    later(6000, () => {
      state.visits.push({ site: state.here, time: state.clock });
      state.here = null;
      render();
      toast(`${greeter.name} CHECKED YOU IN AT ${site.name.toUpperCase()}!`);
    });
  } else {
    parts.push(el("p", { className: "hello", "data-private": "" }, `GOOD ${partOfDay()}, ${state.name}`));
    if (!state.visits.length) parts.push(el("p", { className: "ask" }, "NO DOORS OPENED YET."), button("FIND A DOOR", () => go("doors"), { className: "main" }));
  }
  if (state.visits.length) parts.push(el("p", { className: "ask" }, "DID YOU LIKE THESE DOORS? PLEASE GIVE EACH ONE A STAR RATING AFTER VISITING."));
  state.visits.map((visit, i) => ({ visit, number: i + 1 })).reverse().forEach(({ visit, number }) => {
    const site = sites[visit.site];
    parts.push(el("section", { "data-private": "" }, el("div", { className: "row meta" }, el("span", {}, `DOOR ${number}`), el("span", {}, clockText(visit.time))),
      el("div", { className: "card" }, el("h2", {}, site.name.toUpperCase()), starRow(visit.site), siteLinks(site))));
  });
  return parts;
}

function volunteerScreen() {
  const parts = [header(`OPENED (${state.served.length})`, "volunteer")];
  if (state.here === null) {
    parts.push(el("p", { className: "ask" }, "CHOOSE THE DOOR WHERE YOU'LL WELCOME EXPLORERS."), button("CHOOSE A DOOR", () => go("doors"), { className: "main" }));
    return parts;
  }
  const waiting = el("div");
  function fill() {
    waiting.replaceChildren(...(state.queue.length ? state.queue.map(waitingCard) : [el("div", { className: "card clear" }, "ALL CLEAR")]));
  }
  fill();
  every(5000, () => {
    if (state.queue.length >= 4) return;
    const free = EXPLORERS.filter((name) => !state.queue.some((person) => person.name === name));
    state.queue.push({ name: pick(free), color: pick(Object.keys(COLORS)), party: pick([1, 1, 2, 2, 3, 4]) });
    save();
    fill();
  });
  parts.push(el("p", { className: "hello", "data-private": "" }, `THANKS FOR SERVING AS A VOLUNTEER AT ${sites[state.here].name.toUpperCase()}, ${state.name}`),
    el("p", { className: "ask" }, "KNOCK, KNOCK, WHO'S WAITING TO BE CHECKED IN?"), waiting,
    el("p", { className: "ask" }, "SOMEONE WITHOUT THE APP?"), button("NO-APP CHECK-IN", noAppCheckIn),
    button("MOVE TO ANOTHER DOOR", () => { state.here = null; state.queue = []; go("doors"); }));
  if (state.served.length) parts.push(el("p", { className: "ask" }, `YOU HAVE WELCOMED ${census(state.served)}`));
  state.served.slice(-5).reverse().forEach((person) => parts.push(el("div", { className: "card", "data-private": "" }, el("div", { className: "row" },
    el("span", {}, person.name + (person.party > 1 ? ` (${person.party})` : "")), el("span", {}, clockText(person.time))))));
  return parts;
}
const census = (list) => list.reduce((sum, person) => sum + person.party, 0);

function waitingCard(person) {
  const drop = () => { state.queue = state.queue.filter((other) => other !== person); };
  return el("section", {}, el("div", { className: "row meta" }, el("span", { "data-part": "colors" }, `FIND: ${person.color}`),
    button("REMOVE", () => { drop(); render(); }, { className: "small", ariaLabel: `Remove ${person.name}` })),
  el("div", { className: "card" }, nameTag(person.name + (person.party > 1 ? ` (${person.party})` : ""), person.color),
    button(`CHECK IN ${person.name}`, () => { drop(); welcome(person.name, person.party); })));
}
function welcome(name, party) {
  state.served.push({ name, party, site: state.here, time: state.clock });
  render();
  toast(`${name} IS CHECKED IN`);
}
function noAppCheckIn() {
  const name = el("input", { type: "text", maxLength: 24, required: true, placeholder: "ANY NAME" });
  const size = el("input", { type: "number", min: 1, max: 20, value: 1, required: true });
  ask(el("form", { onsubmit: (event) => {
    event.preventDefault();
    if (!name.value.trim()) return;
    closeDialog();
    welcome(name.value.trim().toUpperCase(), Number(size.value));
  } }, el("h2", {}, "NO-APP CHECK-IN"), el("label", { className: "field" }, el("span", {}, "NAME"), name),
  el("label", { className: "field" }, el("span", {}, "PARTY SIZE"), size),
  el("button", { className: "main" }, "CHECK IN"), button("CANCEL", closeDialog)));
}

// ---------- BALT (group chat) ----------

function chatScreen() {
  const admin = state.role === "admin";
  const log = el("div", { ariaLive: "polite" });
  function fill() {
    const shown = state.chat.filter((message) => admin || message.own || (!message.hidden && !message.wait));
    log.replaceChildren(...(state.chatOff && !admin ? [el("div", { className: "card clear" }, "GROUP CHAT IS OFF")] : shown.map(bubble)));
  }
  function bubble(message) {
    const text = el("p", {}, message.text);
    text.style.background = COLORS[message.color];
    text.style.color = inkOn(message.color);
    return el("div", { className: `msg${message.own ? " own" : ""}${message.hidden ? " hidden" : ""}`, ...(message.own && { "data-private": "" }) },
      el("small", {}, `${message.from}${message.site === null ? "" : ` FROM ${sites[message.site].name.toUpperCase()}`}`), text,
      el("small", {}, message.wait ? `OTHERS SEE THIS IN ${message.wait}S` : clockText(message.time)),
      admin && button(message.hidden ? "SHOW" : "HIDE", () => { message.hidden = !message.hidden; save(); fill(); }, { className: "small" }));
  }
  every(1000, () => {
    const held = state.chat.filter((message) => message.wait);
    if (!held.length) return;
    held.forEach((message) => {
      message.wait -= 1;
      if (!message.wait && !message.hidden) {
        const i = state.chat.length;
        state.chat.push({ from: EXPLORERS[i % 10], color: Object.keys(COLORS)[i % 10], site: (i * 7) % sites.length,
          time: state.clock, text: REPLIES[i % REPLIES.length] });
      }
    });
    save();
    fill();
    tabs();
  });
  const text = el("input", { type: "text", maxLength: 200, placeholder: "OPEN SPEECH OPENS DOORS...", ariaLabel: "Message", disabled: state.chatOff });
  fill();
  return [header("GROUP CHAT", "chat"),
    el("p", { className: "hello" }, `EVERYONE HERE IS MADE UP. NEW MESSAGES WAIT ${state.delay} SECONDS SO AN ADMIN CAN HIDE THEM.`),
    admin && button(state.chatOff ? "TURN THE CHAT BACK ON" : "SOS: TURN THE WHOLE CHAT OFF", () => { state.chatOff = !state.chatOff; render(); }),
    el("div", { className: "meta" }, log),
    el("form", { className: "say", "data-private": "", onsubmit: (event) => {
      event.preventDefault();
      if (!text.value.trim()) return;
      const last = state.visits.at(-1);
      state.chat.push({ from: state.name, own: true, color: state.color, time: state.clock, wait: state.delay,
        site: state.here ?? (last ? last.site : null), text: text.value.trim() });
      text.value = "";
      save();
      fill();
      tabs();
    } }, text, el("button", { className: "main", disabled: state.chatOff }, "SEND"))];
}

// ---------- LOGS (admin) ----------

function logsScreen() {
  // Made-up visitors, always the same for each door, plus whatever you did.
  const rows = sites.map((site, index) => {
    const yours = census(state.served.filter((person) => person.site === index)) + (state.visits.some((visit) => visit.site === index) ? 1 : 0);
    return { site, yours, count: 12 + (index * 37) % 83 + yours };
  }).sort((a, b) => b.count - a.count);
  return [header("LOGS", "logs"), el("p", { className: "hello" }, `WHICH DOORS ARE OPEN TODAY? CENSUS ${rows.reduce((sum, row) => sum + row.count, 0)}`),
    el("p", { className: "note" }, "These counts are made up, plus your own check-ins."),
    rows.map(({ site, count, yours }) => el("div", { className: "card", ...(yours && { "data-private": "" }) }, el("div", { className: "row" }, el("span", {}, site.name.toUpperCase()), el("span", {}, String(count)))))];
}

// ---------- settings and first visit ----------

function settings() {
  const first = !state.name;
  const name = el("input", { type: "text", maxLength: 24, required: true, value: state.name, placeholder: "TYPE ANY NAME" });
  const choice = (value, options) => {
    const select = el("select", {}, options.map(([key, label]) => el("option", { value: key }, label)));
    select.value = value;
    return select;
  };
  const role = choice(state.role, [["explorer", "EXPLORER: VISIT DOORS"], ["volunteer", "VOLUNTEER: CHECK PEOPLE IN"], ["admin", "ADMIN: SEE COUNTS, RUN THE CHAT"]]);
  const color = choice(state.color, Object.keys(COLORS).map((key) => [key, key]));
  const delay = choice(String(state.delay), [2, 5, 10, 30].map((n) => [String(n), `${n} SECONDS`]));
  const field = (label, control) => el("label", { className: "field" }, el("span", {}, label), control);
  const form = el("form", { onsubmit: (event) => {
    event.preventDefault();
    if (!name.value.trim()) return;
    if (role.value !== state.role) { state.here = null; state.queue = []; state.tab = "doors"; }
    Object.assign(state, { name: name.value.trim().toUpperCase(), role: role.value, color: color.value, delay: Number(delay.value) });
    if (!first) closeDialog();
    render();
  } },
  el("h2", {}, first ? "ARE YOU READY TO NAVIGATE DOORS OPEN BALTIMORE?" : "SETTINGS"),
  el("p", { className: "note" }, `A frozen, unofficial demo of a pilot app for ${eventName}. The event is over and the doors, hours and links may have changed. `
    + "Everyone else here is made up. Your name, visits and messages stay in this browser."
    + (document.querySelector('script[src="box.js"]') ? " This site records how its pages are used, without any of those." : "")),
  field("WHAT NAME SHOULD WE USE TO GREET YOU?", name), field("YOUR ROLE", role), !first && field("YOUR COLOR", color),
  !first && state.role === "admin" && field("CHAT DELAY", delay),
  el("button", { className: "main" }, first ? "OPEN DOORS" : "SAVE"),
  !first && button("START OVER AND ERASE EVERYTHING", () => { state = structuredClone(FRESH); position = null; query = ""; openOnly = false; closeDialog(); render(); }),
  !first && button("CLOSE", closeDialog));
  if (first) return el("div", { className: "card", "data-private": "" }, form);
  ask(form);
}

// ---------- drawing ----------

const later = (ms, job) => timers.push(setTimeout(job, ms));
const every = (ms, job) => timers.push(setInterval(job, ms));
const go = (tab) => { state.tab = tab; render(); scrollTo(0, 0); };

function tabs() {
  const items = [["doors", "🏢", sites.length, "DOORS"], ["opened", "★", isStaff() ? state.served.length : state.visits.length, "OPENED"],
    ["balt", "💬", state.chat.filter((message) => !message.hidden).length, "BALT"]];
  if (state.role === "admin") items.push(["logs", "📋", "", "LOGS"]);
  $("tabs").replaceChildren(...items.map(([key, icon, count, label]) => {
    const tab = button("", () => go(key));
    tab.append(el("b", {}, `${icon} ${count}`), label);
    if (state.tab === key) tab.setAttribute("aria-current", "page");
    return tab;
  }));
}

function render() {
  timers.forEach((id) => { clearTimeout(id); clearInterval(id); });
  timers = [];
  save();
  document.documentElement.style.setProperty("--mine", COLORS[state.color]);
  $("clock").value = state.clock;
  const screen = { doors: doorsScreen, opened: openedScreen, balt: chatScreen, logs: logsScreen }[state.tab] || doorsScreen;
  $("main").replaceChildren(...(state.name ? screen() : [el("h1", { "data-part": "title" }, "DOORS OPEN BALTIMORE"), settings()]).flat().filter(Boolean));
  tabs();
  $("tabs").hidden = !state.name;
}

$("clock").addEventListener("change", (event) => { state.clock = event.target.value || FRESH.clock; render(); });
render();
