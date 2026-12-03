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

test("the table: only a card whose theme asks for it; every card before has none", () => {
  const cls = new Set();
  const root = { style: { setProperty() {} }, classList: { add: (...a) => a.forEach((x) => cls.add(x)), remove: (...a) => a.forEach((x) => cls.delete(x)) } };
  S.applyTheme(root, { decor: "table" });
  assert.ok(cls.has("st-decor-table"));
  S.applyTheme(root, { corners: "doux" });
  assert.ok(!cls.has("st-decor-table"), "taken off with the switch, and absent from a theme without it");
});
