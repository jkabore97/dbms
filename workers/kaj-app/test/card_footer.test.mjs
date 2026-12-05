// A classic card's footer says the event, not the design's sample (app/web/cartes/shared.js,
// footFor). Each design's footer is its own sample couple and day (« Inès & Thomas · 5 juin
// 2027 · Carte créée avec Marakaj »), and nothing replaced it: on the site, the guests of
// another wedding read another couple's names and day at the bottom of their card. Now a card
// of the site writes its own name and day there; the organiser's own words for the footer,
// once written, still go over them (they are put down later, as any text of the card); a
// design's sample page keeps its own. The function runs here as in the page.
//
//   node --test workers/kaj-app/test/*.test.mjs

import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const cartes = new URL("../../../app/web/cartes/", import.meta.url);
const src = readFileSync(new URL("shared.js", cartes), "utf8");
const start = src.indexOf("function footFor(server) {");
assert.ok(start > 0, "shared.js has footFor");
let depth = 0, end = -1;
for (let i = src.indexOf("{", start); i < src.length; i++) {
  if (src[i] === "{") depth++;
  else if (src[i] === "}" && --depth === 0) { end = i + 1; break; }
}
const page = vm.createContext({});
vm.runInContext(src.slice(start, end), page);
const footFor = page.footFor;

test("a card of the site: its own name and day, then Marakaj", () => {
  assert.equal(
    footFor({ title: "Mariage d'Aïcha & Karim", date: "2026-12-19", time: "15:00" }),
    "Mariage d'Aïcha & Karim · 19 décembre 2026 · Carte créée avec Marakaj",
  );
  assert.equal(footFor({ title: "Les 30 ans de Mariam", date: "2027-01-09" }), "Les 30 ans de Mariam · 9 janvier 2027 · Carte créée avec Marakaj");
  assert.equal(footFor({ title: "Baptême de Noé", date: "2027-05-01" }), "Baptême de Noé · 1er mai 2027 · Carte créée avec Marakaj", "« 1er » on the first");
});

test("without a day: the name alone; spaces as one", () => {
  assert.equal(footFor({ title: "Gala   des 10 ans ", date: null }), "Gala des 10 ans · Carte créée avec Marakaj");
  assert.equal(footFor({ title: "Gala", date: "bientôt" }), "Gala · Carte créée avec Marakaj");
});

test("a design's sample page, or no event: the design's own footer stays", () => {
  assert.equal(footFor({ title: "Inès & Thomas", date: "2027-06-05", demo: true }), null);
  assert.equal(footFor(null), null);
  assert.equal(footFor({ title: "", date: "2027-06-05" }), null);
});

test("written as text, before the card marks its texts and puts the organiser's own down", () => {
  const fill = src.indexOf("footEl.textContent = footWords");
  assert.ok(fill > 0, "the footer is written as text (a name is never read as HTML)");
  const marked = src.indexOf("markAll();\n  markItems();");
  const theirs = src.indexOf("if (k.indexOf('t:') === 0) {");
  assert.ok(marked > 0 && theirs > 0, "shared.js still marks its texts, then puts the draft's down");
  assert.ok(fill < marked, "filled before the texts are marked: the footer keeps its place among them (its t:x- key)");
  assert.ok(fill < theirs, "filled before the organiser's own words: theirs win");
});

test("every classic design has its footer, and the page script that fills it", () => {
  const designs = readdirSync(cartes).filter((f) => f.endsWith(".html") && f !== "index.html");
  assert.ok(designs.length >= 12, `the designs (${designs.length})`);
  for (const f of designs) {
    const html = readFileSync(new URL(f, cartes), "utf8");
    assert.equal((html.match(/<footer class="foot"/g) || []).length, 1, `${f}: one footer`);
    assert.ok(html.includes('<script src="shared.js"></script>'), `${f}: loads shared.js`);
  }
});
