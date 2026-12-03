// A classic card keeps the organiser's own section titles (app/web/cartes/shared.js,
// applyPreset). At every opening the card puts down its type's words (the kicker,
// the section titles and leads), then writes the organiser's over them; it used to
// wipe the organiser's first — guests saw the type's titles, and the organiser's
// next save erased theirs (3 December). Only turning the card to another type
// still replaces them. The function runs here as in the page, with a stand-in
// for the few things it touches.
//
//   node --test workers/kaj-app/test/*.test.mjs

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const src = readFileSync(new URL("../../../app/web/cartes/shared.js", import.meta.url), "utf8");
const start = src.indexOf("function applyPreset(type, silent) {");
assert.ok(start > 0, "shared.js still has applyPreset");
let depth = 0, end = -1;
for (let i = src.indexOf("{", start); i < src.length; i++) {
  if (src[i] === "{") depth++;
  else if (src[i] === "}" && --depth === 0) { end = i + 1; break; }
}
const applyPreset = src.slice(start, end);

const PRESETS = {
  mariage: { label: "Mariage", kicker: "Nous nous marions", "word-title": "Notre jour", "rsvp-title": "RSVP", items: [] },
  gala: { label: "Soirée · gala", kicker: "Soirée", "word-title": "Le mot de la direction", "rsvp-title": "Inscription", items: [] },
};
// A card's page: three titles marked as the card marks them, and its draft (the organiser's words).
function card(draft) {
  const el = (edit) => ({ innerHTML: "(the model's words)", getAttribute: (a) => (a === "data-edit" ? edit : null) });
  const els = { kicker: el("kicker"), "word-title": el("word-title"), "rsvp-title": el("rsvp-title") };
  const noop = () => {};
  const page = vm.createContext({
    PRESETS, draft,
    document: {
      querySelector: (sel) => { const m = /^\[data-role="([^"]+)"\]$/.exec(sel); return m ? els[m[1]] || null : null; },
      querySelectorAll: () => [], body: { classList: { contains: () => false } },
    },
    setText: noop, hideList: () => [], setOff: noop, markAll: noop, markItems: noop, applyHides: noop, placePlus: noop, applySizes: noop,
    editables: () => [], save: noop, toast: noop,
  });
  vm.runInContext(applyPreset, page);
  // the opening: the type's words first, then every t: key written over its place (shared.js, « the organiser's own texts »)
  const open = () => {
    page.applyPreset(draft.type, true);
    for (const k of Object.keys(draft)) if (k.startsWith("t:") && els[k.slice(2)]) els[k.slice(2)].innerHTML = draft[k];
  };
  return { els, draft, open, turn: (type) => page.applyPreset(type) };
}
const titles = (c) => Object.fromEntries(Object.entries(c.els).map(([k, e]) => [k, e.innerHTML]));

test("at every opening the organiser's own titles stay theirs, for the guests and in the draft a save sends", () => {
  const c = card({ type: "mariage", "t:word-title": "Notre histoire à nous", "t:rsvp-title": "Répondez-nous" });
  c.open();
  assert.deepEqual(titles(c), { kicker: "Nous nous marions", "word-title": "Notre histoire à nous", "rsvp-title": "Répondez-nous" });
  assert.equal(c.draft["t:word-title"], "Notre histoire à nous", "still in the draft: the next save keeps it");
  assert.equal(c.draft["t:rsvp-title"], "Répondez-nous");
  c.open();
  assert.deepEqual(titles(c), { kicker: "Nous nous marions", "word-title": "Notre histoire à nous", "rsvp-title": "Répondez-nous" }, "and at the next opening");
});

test("a fresh card shows its type's words", () => {
  const c = card({ type: "gala", "t:names": "Faso Digital" });
  c.open();
  assert.deepEqual(titles(c), { kicker: "Soirée", "word-title": "Le mot de la direction", "rsvp-title": "Inscription" });
  assert.equal(c.draft["t:kicker"], undefined, "nothing written into the draft");
});

test("turning the card to another type still gives it that type's words, the old ones gone", () => {
  const c = card({ type: "mariage", "t:word-title": "Notre histoire à nous", "t:rsvp-title": "Répondez-nous" });
  c.open();
  c.turn("gala");
  assert.deepEqual(titles(c), { kicker: "Soirée", "word-title": "Le mot de la direction", "rsvp-title": "Inscription" });
  assert.equal(c.draft.type, "gala");
  assert.equal(c.draft["t:word-title"], undefined, "the old type's words leave the draft");
  assert.equal(c.draft["t:rsvp-title"], undefined);
});
