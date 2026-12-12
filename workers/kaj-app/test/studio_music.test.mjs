// Studio's music library (173; Christmas and the celebrations added at the
// owner's request: « Please add Christmas musics to the studio. At least 3
// and 3 other celebration musics »): each piece the block offers has its
// file and its rights written down, each file is offered or set aside on
// purpose, and the block's settings list the pieces by occasion.
//
//   node --test workers/kaj-app/test/*.test.mjs

import assert from "node:assert/strict";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { test } from "node:test";
import vm from "node:vm";

const window = {};
const page = vm.createContext({ window, console, location: { search: "", href: "https://marakaj.com/e/essai" } });
vm.runInContext(readFileSync(new URL("../../../app/web/cartes/studio/render.js", import.meta.url), "utf8"), page);
const S = window.Studio;
const DIR = new URL("../../../app/web/cartes/musique/", import.meta.url);
const files = readdirSync(DIR).filter((f) => f.endsWith(".mp3"));
const licences = readFileSync(new URL("LICENCES.md", DIR), "utf8");
const rowOf = (file) => licences.split("\n").find((l) => l.startsWith(`| ${file} |`));
// the site serves a song only by such a name (workers/kaj-app MEDIA)
const MEDIA = /^\/cartes\/(films|musique)\/[a-z0-9-]+\.(mp4|mp3)$/;

test("every piece offered has its file, a name the site serves, and its rights written down", () => {
  assert.ok(S.TRACKS.length >= 19);
  for (const t of S.TRACKS) {
    const file = `${t.id}.mp3`;
    assert.ok(files.includes(file), `no file for ${t.id}`);
    assert.match(S.trackSrc({ track: t.id }), MEDIA);
    assert.equal(S.trackSrc({ track: t.id }), `/cartes/musique/${file}`);
    const row = rowOf(file);
    assert.ok(row, `no row in LICENCES.md for ${file}`);
    assert.match(row, /\(CC0\)|\(domaine public\)/, `${file}: free of rights`);
    assert.ok(t.name && t.mood, `${t.id}: a name and a mood to choose by`);
  }
  assert.equal(new Set(S.TRACKS.map((t) => t.id)).size, S.TRACKS.length, "each piece once");
});

test("every file is offered, or written down as one card's own (« Hors bibliothèque »)", () => {
  const own = licences.slice(licences.indexOf("## Hors bibliothèque"));
  for (const f of files) {
    const offered = S.TRACKS.some((t) => `${t.id}.mp3` === f);
    assert.ok(offered || own.includes(`| ${f} |`), `${f}: neither offered nor set aside`);
    assert.ok(!(offered && own.includes(`| ${f} |`)), `${f}: offered and set aside`);
  }
});

test("Christmas and the celebrations: three pieces at least each, short and light like the others", () => {
  const noel = S.TRACKS.filter((t) => t.group === "noel"), fete = S.TRACKS.filter((t) => t.group === "fete");
  assert.ok(noel.length >= 3, "three Christmas pieces at least");
  assert.ok(fete.length >= 3, "three other celebrations at least");
  for (const t of [...noel, ...fete]) {
    // two minutes at most in mono 56 kb/s: 840 kB and a little
    assert.ok(statSync(new URL(`${t.id}.mp3`, DIR)).size <= 860_000, `${t.id}: two minutes at most`);
  }
  assert.ok(noel.some((t) => t.name === "Douce nuit") && noel.some((t) => t.name === "Vive le vent"), "the carols by their French names");
});

test("the block's settings list them by occasion: Christmas first from December to Epiphany, last the rest of the year", () => {
  // the sandbox's lists are of its own realm: copied here before comparing
  const names = (d) => [...S.trackGroups(d).map((g) => g.name)];
  assert.deepEqual(names(new Date(2026, 11, 1)), ["Pour Noël", "Pour les fêtes", "Pour toutes les occasions"]);
  assert.deepEqual(names(new Date(2027, 0, 6)), ["Pour Noël", "Pour les fêtes", "Pour toutes les occasions"], "until Epiphany");
  assert.deepEqual(names(new Date(2027, 0, 7)), ["Pour toutes les occasions", "Pour les fêtes", "Pour Noël"]);
  assert.deepEqual(names(new Date(2027, 5, 20)), ["Pour toutes les occasions", "Pour les fêtes", "Pour Noël"]);
  // every piece in one group, none twice
  const listed = S.trackGroups(new Date(2026, 11, 12)).flatMap((g) => g.tracks.map((t) => t.id));
  assert.deepEqual([...listed].sort(), [...S.TRACKS.map((t) => t.id)].sort());
  assert.equal(S.trackGroups(new Date(2027, 5, 20))[0].tracks.length, 12, "the twelve of 173, as they were");
});
