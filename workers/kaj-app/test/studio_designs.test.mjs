// Studio's converter and starting documents (app/web/cartes/studio/designs.js)
// keep a template's flow: its line breaks and hours, each part on the ground
// the template gives it (no band of Studio's), a classic card laid on its
// table. The owner: « the natural flow of the template disappears to become
// divided by section ». The scripts run here as in a page, with a stand-in
// for the browser.
//
//   node --test workers/kaj-app/test/*.test.mjs

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const window = {};
const page = vm.createContext({ window, console, location: { search: "", href: "https://marakaj.com/e/essai" } });
for (const f of ["render.js", "designs.js"]) {
  vm.runInContext(readFileSync(new URL(`../../../app/web/cartes/studio/${f}`, import.meta.url), "utf8"), page);
}
const S = window.Studio;

// A few nodes as a page has them: enough for the converter's reading of words.
const DOC = { createTextNode: (s) => new Node("#text", [], s) };
class Node {
  constructor(tag, kids = [], text = null) {
    this.tag = tag; this.kids = kids; this.text = text; this.parentNode = null; this.ownerDocument = DOC;
    kids.forEach((k) => { k.parentNode = this; });
  }
  cloneNode() { return new Node(this.tag, this.kids.map((k) => k.cloneNode()), this.text); }
  querySelectorAll(tag) { const out = []; const walk = (n) => n.kids.forEach((k) => { if (k.tag === tag) out.push(k); walk(k); }); walk(this); return out; }
  replaceChild(nu, old) { this.kids[this.kids.indexOf(old)] = nu; nu.parentNode = this; }
  get textContent() { return this.text != null ? this.text : this.kids.map((k) => k.textContent).join(""); }
}
const words = (s) => new Node("#text", [], s), br = () => new Node("br");

test("a template's line breaks stay lines, and an hour written in a step's details becomes its time (Cimbrone)", () => {
  // <p data-s>Vendredi 19 sept.<br>19 h<br>Terrasse de la villa</p>: read plainly, « Vendredi 19 sept.19 hTerrasse de la villa »
  const detail = new Node("p", [words("Vendredi 19 sept."), br(), words("19 h"), br(), words("Terrasse de la villa")]);
  const read = S.textOf(detail);
  assert.equal(read, "Vendredi 19 sept.\n19 h\nTerrasse de la villa");
  assert.deepEqual({ ...S.hourOut("", read) }, { time: "19 h", detail: "Vendredi 19 sept.\nTerrasse de la villa" });
  assert.deepEqual({ ...S.hourOut("", "Samedi 20 sept.\n16 h 30\nLe belvédère") }, { time: "16 h 30", detail: "Samedi 20 sept.\nLe belvédère" });
  assert.deepEqual({ ...S.hourOut("15 h", "Sous l’arche, 16 h") }, { time: "15 h", detail: "Sous l’arche, 16 h" }, "a step with its own time keeps it");
  assert.deepEqual({ ...S.hourOut("", "Sous la tonnelle") }, { time: "", detail: "Sous la tonnelle" }, "no hour, nothing moved");
});

// An element and what is behind it, as the browser computes it.
const el = (bg, parent = null) => ({ nodeType: 1, parentElement: parent, ownerDocument: { defaultView: { getComputedStyle: () => ({ backgroundColor: bg }) } } });
const NONE = "rgba(0, 0, 0, 0)";
const rivage = { colors: { back: "#5c6a4d", paper: "#fbf6ec", ink: "#3c4733", accent: "#4c5c3d" } };

test("each part on the template's own ground: its paper is nothing, a theme colour by its name, any other as itself", () => {
  const card = el("rgb(251, 246, 236)");
  // Rivage's word: on a green veil over a photo
  const veil = el("rgba(76, 92, 61, 0.82)", el(NONE, card));
  assert.deepEqual({ ...S.groundOf(el(NONE, veil), rivage, card) }, { bg: "accent" });
  // on the card's paper: no style (Studio's paper)
  assert.equal(S.groundOf(el(NONE, el(NONE, card)), rivage, card), null);
  assert.equal(S.groundOf(el("rgb(251, 246, 236)", card), rivage, card), null);
  // a colour of its own (Fête's yellow word)
  assert.deepEqual({ ...S.groundOf(el(NONE, el("rgb(255, 209, 102)", card)), rivage, card) }, { bg: "#ffd166" });
  // a faint veil is not a ground: what is under it is
  assert.deepEqual({ ...S.groundOf(el("rgba(0, 0, 0, 0.2)", el("rgb(92, 106, 77)", card)), rivage, card) }, { bg: "back" });
});

test("a colour-mix (« color(srgb …) », 0 to 1) is read as such: Les Papillons' cream card is not black", () => {
  const papillons = { colors: { paper: "#fdf8f2", ink: "#3e3026", accent: "#e8892f", back: "#2a1e14" } };
  const site = el("rgb(253, 248, 242)");
  const card = el("color(srgb 0.992157 0.972549 0.94902 / 0.7)", el(NONE, site));
  assert.equal(S.groundOf(el(NONE, card), papillons, site), null, "its page's paper, not « #010101 »");
  // a space the converter cannot read (oklch…) is passed over, not misread
  assert.equal(S.groundOf(el("oklch(0.7 0.1 50)", el(NONE, site)), papillons, site), null);
});

test("« Repartir du modèle »: a classic template's design on its table and its grounds, Studio's own designs as before", () => {
  const ctx = { title: "Inès & Thomas", kind: "mariage", place: "Ouagadougou" };
  const styleOf = (doc, type) => (doc.blocks.find((b) => b.type === type) || {}).style || null;
  const r = S.starter("rivage", ctx);
  assert.equal(r.theme.decor, "table");
  assert.deepEqual({ ...styleOf(r, "text") }, { bg: "accent" }, "Rivage's word on its green");
  assert.deepEqual({ ...styleOf(r, "rsvp") }, { bg: "accent" });
  assert.equal(styleOf(r, "countdown"), null, "no solid band for the countdown");
  assert.equal(styleOf(r, "programme"), null);
  assert.deepEqual({ ...styleOf(S.starter("cimbrone", ctx), "programme") }, { bg: "accent" }, "Cimbrone's programme on its black");
  const fete = S.starter("anniv", { ...ctx, kind: "anniversaire" });
  assert.deepEqual({ ...styleOf(fete, "rsvp") }, { bg: "back" }, "Fête's answer on its dark (its accent is pink in Studio)");
  // Studio's own designs, the animated ones: unchanged
  const wax = S.starter("wax", ctx);
  assert.equal(wax.theme.decor, undefined);
  assert.deepEqual({ ...styleOf(wax, "text") }, { sep: "fleur" });
  assert.deepEqual({ ...styleOf(wax, "countdown") }, { bg: "accent" });
  assert.deepEqual({ ...styleOf(wax, "rsvp") }, { bg: "back" });
  const jardin = S.starter("anime_jardin", ctx);
  assert.equal(jardin.theme.decor, undefined);
  assert.deepEqual({ ...styleOf(jardin, "rsvp") }, { bg: "scene", scene: "garden" });
});

// Part 2 (3 December): each template's own layout — its programme as drawn,
// its photos where they stand, its words read whole.

test("a step written « 15 H · Sous la tonnelle » (a kind's programme on Cimbrone, Ravello): its hour is its time", () => {
  assert.deepEqual({ ...S.hourOut("", "15 H · Sous la tonnelle") }, { time: "15 H", detail: "Sous la tonnelle" });
  assert.deepEqual({ ...S.hourOut("", "16 H 30 · Jus frais et bouchées") }, { time: "16 H 30", detail: "Jus frais et bouchées" });
  assert.deepEqual({ ...S.hourOut("", "Sous l’arche · 16 h") }, { time: "", detail: "Sous l’arche · 16 h" }, "an hour at the end stays words");
  assert.deepEqual({ ...S.hourOut("", "Les familles · les amis") }, { time: "", detail: "Les familles · les amis" }, "no hour, nothing moved");
});

test("the model's own photos come through: the card writes « img/wed-lake.jpg », the page resolves it", () => {
  // <img src="img/wed-lake.jpg"> under <base href="/cartes/">: the attribute stays relative, img.src is the address
  const img = { src: "https://marakaj.com/cartes/img/wed-lake.jpg", getAttribute: () => "img/wed-lake.jpg" };
  const plain = (x) => JSON.parse(JSON.stringify(x));   // the page's objects, compared as data
  assert.deepEqual(plain(S.picFrom({}, "hero", img)), { stock: "wed-lake", pos: [50, 50] });
  // the organiser's own photo first
  assert.deepEqual(plain(S.picFrom({ "p:hero": { key: "abc/1.jpg", pos: "30% 60%" } }, "hero", img)), { key: "abc/1.jpg", pos: [30, 60] });
  // a picture that is not one of the bank's: none
  assert.equal(S.picFrom({}, "p2", { src: "https://marakaj.com/cartes/img/inconnue.jpg", getAttribute: () => "img/inconnue.jpg" }), null);
});

test("« Repartir du modèle »: each classic template's programme in its own look, the others as before", () => {
  const ctx = { title: "Inès & Thomas", kind: "mariage", place: "Ouagadougou" };
  const prog = (id, kind) => S.starter(id, { ...ctx, kind: kind || "mariage" }).blocks.find((b) => b.type === "programme");
  assert.equal(prog("rivage").variant, "icones");
  assert.equal(prog("come").variant, "icones");
  assert.equal(prog("cimbrone").variant, "colonnes");
  assert.equal(prog("anniv", "anniversaire").variant, "pastilles");
  assert.equal(prog("dot", "dot").variant, "lignes");
  assert.equal(prog("naissance", "naissance").variant, "cartes");
  const b = prog("bouquet");
  assert.equal(b.variant, "photos");
  assert.ok(b.props.items.length && b.props.items.every((x) => x.photo && x.photo.stock), "Bouquet's moments, each on a photo");
  assert.equal(prog("wax").variant, "timeline");
  assert.equal(prog("anime_jardin").variant, "timeline");
});

const EVENT = { slug: "essai", title: "Inès & Thomas", kind: "mariage", date: "2027-01-17", time: "15:00", tz: "Africa/Ouagadougou", place: "Villa Serena", editing: false, demo: false };
const draw = (b, extra) => S.renderBlock({ id: "b1", ...b }, { ...EVENT, ...(extra || {}) });

test("the programme « Photos » (Bouquet's moments): each step on its photo, « 15 h · Cérémonie » on one line", () => {
  const html = draw({ type: "programme", variant: "photos", props: { title: "", showTimes: true, items: [
    { time: "15 h", title: "Cérémonie", detail: "Sous l’arche", icon: "rings", photo: { stock: "wed-table" } },
    { time: "17 h", title: "Cocktail", detail: "", icon: "glass" }] } });
  assert.match(html, /<li data-i="0" class="has-ph"><figure class="st-ph st-prog-ph"[^>]*><img src="\/cartes\/img\/wed-table\.jpg"/);
  assert.match(html, /15 h<\/span><span class="st-prog-sep" aria-hidden="true"> · <\/span><b class="st-prog-n" data-f="items\.0\.title"[^>]*>Cérémonie<\/b>/);
  assert.match(html, /<li data-i="1"><div class="st-prog-in">/, "a step without its photo: its words alone, no empty frame for the guests");
});

test("the programme's small line: a converted template's is drawn; a programme without one draws as before", () => {
  const items = [{ time: "15 h", title: "Cérémonie", detail: "", icon: "rings" }];
  assert.match(draw({ type: "programme", variant: "lignes", props: { kicker: "Le week-end", title: "La célébration", items } }), /<p class="st-kicker" data-f="kicker"[^>]*>Le week-end<\/p><h2/);
  for (const editing of [false, true]) {
    assert.doesNotMatch(draw({ type: "programme", variant: "timeline", props: { title: "Le jour J", items } }, { editing }), /data-f="kicker"/, "no placeholder added to a card made before");
  }
});

test("« Ajouter à l'agenda » under the card's own date: the date over the button only when asked", () => {
  assert.match(draw({ type: "calendar", variant: "bouton", props: { title: "Notez la date", label: "Ajouter" } }), /st-cal-d/, "as before");
  assert.doesNotMatch(draw({ type: "calendar", variant: "bouton", props: { title: "", label: "Ajouter à l’agenda", showDate: false } }), /st-cal-d/);
});

test("a strip of three (« Née le · Poids · Taille ») side by side; every other list as before", () => {
  const three = [{ icon: "calendar", title: "Née le", text: "3 mars" }, { icon: "child", title: "Poids", text: "3,2 kg" }, { icon: "child", title: "Taille", text: "49 cm" }];
  assert.match(draw({ type: "infos", variant: "grille", props: { title: "", items: three } }), /<ul class="st-infos n3">/);
  assert.match(draw({ type: "infos", variant: "liste", props: { title: "Bon à savoir", items: three } }), /<ul class="st-infos">/);
  assert.match(draw({ type: "infos", variant: "grille", props: { title: "", items: three.slice(0, 2) } }), /<ul class="st-infos">/);
});

test("the table: only a card whose theme asks for it; every card before has none", () => {
  const cls = new Set();
  const root = { style: { setProperty() {} }, classList: { add: (...a) => a.forEach((x) => cls.add(x)), remove: (...a) => a.forEach((x) => cls.delete(x)) } };
  S.applyTheme(root, { decor: "table" });
  assert.ok(cls.has("st-decor-table"));
  S.applyTheme(root, { corners: "doux" });
  assert.ok(!cls.has("st-decor-table"), "taken off with the switch, and absent from a theme without it");
});

// Corrected after review (3 December): the organiser's added texts (their
// order, their places, read without running them), a photo the organiser
// moved, the date as the server writes it. Reading a card from top to bottom
// needs a real page: it was checked in a browser, not here.

// An inert document, as the browser's DOMParser gives one: the words only, nothing loaded or run.
const untagged = (s) => String(s).replace(/<[^>]*>/g, "");
const parsed = [];
page.DOMParser = class { parseFromString(s) { parsed.push(s); return { body: { textContent: untagged(s) } }; } };
// The editor's own page: an element made in it takes the markup it is given
// (an <img onerror> in it would run on the site).
const live = [];
const editorPage = { createElement: () => { let h = ""; return { set innerHTML(v) { live.push(v); h = v; }, get innerHTML() { return h; }, get textContent() { return untagged(h); } }; } };
const inEditorPage = (fn) => { page.document = editorPage; try { return fn(); } finally { delete page.document; } };
// An animated card's page as the converter reads it: its words by [data-t] (an intro, one step), every colour none.
const said = (s) => Object.assign(new Node("p", [words(s)]), { classList: { contains: () => false } });
const animated = (w) => ({ documentElement: {}, defaultView: { getComputedStyle: () => ({ getPropertyValue: () => "" }) }, getElementById: () => null,
  querySelector: (sel) => { const m = /^\[data-t="([^"]+)"\]$/.exec(sel); return m && w[m[1]] != null ? said(w[m[1]]) : null; } });
const PAGE = { intro: "Bienvenue à tous", "prog-0-0": "15 h", "prog-0-1": "Cérémonie", "prog-0-2": "Sous l’arche" };
const shape = (doc) => Array.from(doc.blocks, (b) => (b.type === "text" ? b.props.body : b.type));   // the page's array, as data

test("an animated card's added texts: several at one place keep their order (they came the last first)", () => {
  const content = { "t:plus-1": "un", "t:plus-2": "<b>deux</b>", "t:plus-3": "trois", "t:plus-4": "quatre", "t:plus-5": "cinq", "t:plus-at": "1@intro,2@intro,3@prog,4@rsvp,5@rsvp" };
  const doc = inEditorPage(() => S.harvestAnimated(animated(PAGE), { kind: "mariage", card: "anime_lettre", title: "Inès & Thomas", content }));
  assert.deepEqual(shape(doc), ["cover", "Bienvenue à tous", "un", "deux", "programme", "trois", "countdown", "place", "quatre", "cinq", "rsvp", "album", "footer"]);
});

test("an added text is read in an inert document, never in an element of the editor's page", () => {
  parsed.length = 0; live.length = 0;
  const html = '<img src="x:y" onerror="window.ran = 1">Bonjour';
  const doc = inEditorPage(() => S.harvestAnimated(animated(PAGE), { kind: "mariage", card: "anime_lettre", title: "A", content: { "t:plus-1": html, "t:plus-at": "1@intro" } }));
  assert.deepEqual(live, [], "nothing written into the editor's page");
  assert.ok(parsed.some((s) => s.includes(html)), "read by the inert parser");
  assert.equal(doc.blocks.find((b) => b.type === "text" && b.props.body !== "Bienvenue à tous").props.body, "Bonjour");
});

test("a classic card's added texts, in their places as the card has them: a place it has not hands them on (shared.js)", () => {
  // a converted card: its cover, its word, a strip (a text block too), its programme, the place, its answer, its footer
  const b = (type, body) => ({ id: type + (body || ""), type, variant: "simple", props: body ? { body } : {} });
  const placed = (has) => {
    const all = { cover: b("cover"), word: b("text", "LE MOT"), strip: b("text", "LA BANDE"), programme: b("programme"), place: b("place"), rsvp: b("rsvp"), footer: b("footer") };
    const blocks = ["cover", "word", "strip", "programme", "place", "rsvp", "footer"].filter((k) => has.includes(k) || ["cover", "strip", "place", "footer"].includes(k)).map((k) => all[k]);
    const spot = (k) => (has.includes(k) ? all[k] : null);
    S.addPlus(blocks, content, "t:", { intro: spot("word"), prog: spot("programme"), rsvp: spot("rsvp") });
    return blocks.map((x) => x.props.body || x.type);
  };
  // as the card lists them, in reading order; 5, written before the list, under the word
  const content = { "t:plus-1": "un", "t:plus-4": "quatre", "t:plus-2": "deux", "t:plus-3": "trois", "t:plus-5": "cinq", "t:plus-at": "1@intro,4@intro,2@prog,3@rsvp" };
  assert.deepEqual(placed(["word", "programme", "rsvp"]), ["cover", "LE MOT", "un", "quatre", "cinq", "LA BANDE", "programme", "deux", "place", "trois", "rsvp", "footer"],
    "under the word (not the strip), under the programme, before the answer");
  assert.deepEqual(placed(["programme", "rsvp"]), ["cover", "LA BANDE", "programme", "un", "quatre", "deux", "cinq", "place", "trois", "rsvp", "footer"], "the word hidden: under the programme");
  assert.deepEqual(placed(["rsvp"]), ["cover", "LA BANDE", "place", "un", "quatre", "deux", "trois", "cinq", "rsvp", "footer"], "nor a programme: before the answer");
  assert.deepEqual(placed(["word"]), ["cover", "LE MOT", "un", "quatre", "deux", "trois", "cinq", "LA BANDE", "place", "footer"], "no programme, no answer: under the word");
  assert.deepEqual(placed([]), ["cover", "LA BANDE", "place", "un", "quatre", "deux", "trois", "cinq", "footer"], "none of the three: before the footer");
});

test("a model's photo the organiser moved in its frame (p:<key> { pos } without a key of its own) keeps where it was moved", () => {
  const img = { src: "https://marakaj.com/cartes/img/wed-lake.jpg", getAttribute: () => "img/wed-lake.jpg" };
  const plain = (x) => JSON.parse(JSON.stringify(x));
  assert.deepEqual(plain(S.picFrom({ "p:p1": { pos: "10% 90%" } }, "p1", img)), { stock: "wed-lake", pos: [10, 90] });
  assert.deepEqual(plain(S.picFrom({ "p:p1": { pos: "37.5% 62.5%" } }, "p1", img)), { stock: "wed-lake", pos: [37.5, 62.5] });
  assert.deepEqual(plain(S.picFrom({}, "p1", img)), { stock: "wed-lake", pos: [50, 50] }, "not moved: in the middle, as before");
});

test("the date the server writes at a card's creation is the event's own (Studio draws it live); the organiser's words are theirs", () => {
  // event_date_fr, as the server writes it: « Samedi 12 décembre 2026 · 18 h », « … · 18 h 30 »
  const DAYS = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"], MONTHS = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"];
  const server = (d) => { const s = `${DAYS[d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()} · ${d.getUTCHours()} h${d.getUTCMinutes() ? " " + String(d.getUTCMinutes()).padStart(2, "0") : ""}`; return s[0].toUpperCase() + s.slice(1); };
  for (let i = 0; i < 400; i++) {
    const d = new Date(Date.UTC(2026, 0, 1 + i, (i * 7) % 24, [0, 5, 30, 45][i % 4]));
    assert.ok(S.liveDate(server(d)), server(d));
  }
  assert.ok(S.liveDate("Samedi 12 décembre 2026 · 18 h"));
  assert.ok(S.liveDate("samedi 12 décembre 2026 · 18 h 30"), "no-break spaces, small letters");
  for (const own of ["Le premier samedi de mai", "Samedi 12 décembre", "Samedi 12 décembre 2026", "Samedi 12 décembre 2026, à partir de 16 h", "Le 1er septembre\nà", "12·12·26", "Samedi\n24 avril", ""]) {
    assert.equal(S.liveDate(own), false, JSON.stringify(own));
  }
});
