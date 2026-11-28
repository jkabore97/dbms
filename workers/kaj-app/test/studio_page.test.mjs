// Studio (171): /e/<slug>/studio is the organiser's editor, /e/<slug> the
// guests' page of a card made in Studio; an organiser whose card has a
// document is sent to Studio; nothing breaks before the migration is live.
//
//   node --test workers/kaj-app/test/*.test.mjs

import assert from "node:assert/strict";
import { test } from "node:test";

import site from "../src/index.js";

const PAGE = "<!DOCTYPE html><html><head><title>Marakaj</title></head><body></body></html>";
const CARD = '<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>Inès & Thomas</title>'
  + '</head><body><article class="card"><h1 data-edit="names">Inès</h1></article><script src="shared.js"></script></body></html>';
const EDITOR = '<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>Studio · Marakaj</title>'
  + '<link rel="stylesheet" href="studio.css"></head><body class="ed-body"><div id="app"></div><script src="editor.js"></script></body></html>';
const GUESTS = '<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>Invitation · Marakaj</title>'
  + '</head><body><div id="card" class="st-root"></div><script src="card.js"></script></body></html>';
const files = {
  "/index.html": [PAGE, "text/html; charset=utf-8"],
  "/cartes/come.html": [CARD, "text/html; charset=utf-8"],
  "/cartes/studio/editor.html": [EDITOR, "text/html; charset=utf-8"],
  "/cartes/studio/card.html": [GUESTS, "text/html; charset=utf-8"],
  "/cartes/studio/render.js": ["window.Studio={};", "text/javascript"],
};
const env = {
  SUPABASE_URL: "https://x.supabase.co",
  SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test",
  ASSETS: {
    async fetch(request) {
      const path = new URL(request.url).pathname;
      // As the real binding (html_handling auto-trailing-slash).
      if (path.endsWith(".html") && path !== "/index.html") {
        return new Response(null, { status: 301, headers: { Location: path.slice(0, -".html".length) } });
      }
      const [body, type] = files[path] || files[`${path}.html`] || files["/index.html"];
      return new Response(body, { headers: { "Content-Type": type } });
    },
  },
};

// Cloudflare's HTMLRewriter, played by a small one (title, head).
globalThis.HTMLRewriter = class {
  constructor() { this.handlers = []; }
  on(selector, handler) { this.handlers.push([selector, handler]); return this; }
  transform(response) {
    const handlers = this.handlers;
    const out = response.text().then((html) => {
      for (const [tag, h] of handlers) {
        html = html.replace(new RegExp(`<${tag}(\\s[^>]*)?>([\\s\\S]*?)</${tag}>`, "i"), (m, attrs, inner) => {
          let content = inner, before = "", after = "";
          h.element?.({
            setInnerContent(t) { content = String(t).replace(/[&<>]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;" })[c]); },
            prepend(t) { before += t; },
            append(t) { after += t; },
          });
          return `<${tag}${attrs || ""}>${before}${content}${after}</${tag}>`;
        });
      }
      return html;
    });
    const stream = new ReadableStream({ async start(c) { c.enqueue(new TextEncoder().encode(await out)); c.close(); } });
    return new Response(stream, { status: response.status, headers: response.headers });
  }
};

// The project, played by a stub: each function its own answer.
const asked = [];
const answers = {};
globalThis.fetch = async (url) => {
  asked.push(String(url));
  const fn = new URL(String(url)).pathname.split("/").pop();
  return new Response(JSON.stringify(answers[fn] ?? null), { headers: { "Content-Type": "application/json" } });
};
const get = (path) => site.fetch(new Request(`https://marakaj.com${path}`), env);
const TOKEN = "ed17ed17ed17ed17ed17ed17";
const DOC = {
  v: 2,
  theme: { preset: "dot", colors: { back: "#0f6b4f", paper: "#fbf5e8", ink: "#1f2a23", accent: "#c2185b" } },
  blocks: [{ id: "b1", type: "cover", variant: "cadre", props: { names: "Salimata & Boukary", kicker: "</script><script>alert(1)</script>" } }],
};
const card = (extra) => ({
  slug: "salimata-boukary-ab12", kind: "dot", card: "come", family: "classique", title: "Salimata & Boukary",
  starts_at: "2027-04-17T10:00:00+00:00", tz: "Africa/Ouagadougou", place: "Tanghin", content: {},
  rsvp_on: true, album_on: true, published: true, org_name: "Awa Événements", preview: false, editor: false,
  doc: null, doc_saved_at: null, ...extra,
});

test("Studio for the organiser: the editor page, the card written in, the token kept, never cached", async () => {
  answers.event_public = card({ editor: true });
  answers.event_ticket_offer = { on: false };
  asked.length = 0;
  const r = await get(`/e/salimata-boukary-ab12/studio?modifier=${TOKEN}&apercu=f00d`);
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Cache-Control"), "no-store");
  const html = await r.text();
  assert.ok(html.includes('<base href="/cartes/studio/">'), "its files under /cartes/studio/");
  assert.ok(html.includes('<div id="app">'), "the editor's own page");
  assert.ok(html.includes("<title>Studio · Salimata &amp; Boukary</title>"));
  assert.ok(html.includes(`"edit":"${TOKEN}"`) && html.includes('"editor":true'), "the token it saves with");
  assert.ok(html.includes('"doc":null'), "no document yet: the editor converts the card");
  assert.ok(html.includes('"date":"2027-04-17"') && html.includes('"time":"10:00"'), "the day on the organiser's clock");
  assert.ok(html.includes('"preview":"f00d"'));
  const u = new URL(asked[0]);
  assert.equal(u.pathname, "/rest/v1/rpc/event_public");
  assert.equal(u.searchParams.get("p_edit"), TOKEN, "the server asked whether this is the editor");
});

test("Studio with a document: the document in the boot, its texts unable to close the script", async () => {
  answers.event_public = card({ editor: true, doc: DOC, doc_saved_at: "2026-11-09T17:00:00Z" });
  const html = await (await get(`/e/salimata-boukary-ab12/studio?modifier=${TOKEN}`)).text();
  assert.ok(html.includes('"doc":{"v":2'), "the document");
  assert.ok(html.includes('"doc_saved_at":"2026-11-09T17:00:00Z"'));
  assert.ok(!html.includes("</script><script>alert"), "no « </script> » from a text");
  assert.ok(html.includes("\\u003c/script>"), "written as \\u003c");
});

test("Studio refused: no token, a token the server does not take, no project", async () => {
  asked.length = 0;
  let r = await get("/e/salimata-boukary-ab12/studio");
  assert.equal(r.status, 404);
  assert.equal(asked.length, 0, "nothing asked without a token");
  answers.event_public = card({ editor: false });
  r = await get(`/e/salimata-boukary-ab12/studio?modifier=${TOKEN}`);
  assert.equal(r.status, 404);
  const html = await r.text();
  assert.ok(!html.includes(TOKEN) && !html.includes('id="app"'), "neither the token nor the editor");
  answers.event_public = null;
  r = await get(`/e/salimata-boukary-ab12/studio?modifier=${TOKEN}`);
  assert.equal(r.status, 404);
  r = await site.fetch(new Request(`https://marakaj.com/e/x/studio?modifier=${TOKEN}`), { ...env, SUPABASE_URL: "" });
  assert.equal(r.status, 404);
});

test("before migration 171 is live (no « doc » in the answer): a page that leads back to the card's editor", async () => {
  const old = card({ editor: true });
  delete old.doc; delete old.doc_saved_at;
  answers.event_public = old;
  const r = await get(`/e/salimata-boukary-ab12/studio?modifier=${TOKEN}`);
  assert.equal(r.status, 200);
  const html = await r.text();
  assert.ok(html.includes("Studio arrive bientôt"));
  assert.ok(html.includes(`href="/e/salimata-boukary-ab12?modifier=${TOKEN}"`), "back to the editor they know");
  assert.ok(!html.includes('id="app"'), "not the editor");
  // and the classic editor offers no Studio
  answers.event_ticket_offer = { on: false };
  const ed = await (await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}`)).text();
  assert.ok(ed.includes('"studio":false'), "the old editors hide the Studio entry");
});

test("the guests of a card made in Studio: Studio's page draws the document", async () => {
  answers.event_public = card({ doc: DOC });
  const r = await get("/e/salimata-boukary-ab12");
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Cache-Control"), "no-store");
  const html = await r.text();
  assert.ok(html.includes('<base href="/cartes/studio/">'));
  assert.ok(html.includes('<div id="card" class="st-root">'), "Studio's guests' page");
  assert.ok(html.includes('"doc":{"v":2'), "the document written in");
  assert.ok(html.includes('"editor":false') && html.includes('"edit":null'), "no editing for the guests");
  assert.ok(html.includes('<meta property="og:title" content="Vous êtes invités à la dot de Salimata &amp; Boukary">'), "a shared link: an invitation");
});

test("the organiser of a card made in Studio is sent to Studio; « studio=lire » reads the card it was made from", async () => {
  answers.event_public = card({ editor: true, doc: DOC });
  let r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}&apercu=f00d`);
  assert.equal(r.status, 302);
  assert.equal(r.headers.get("Location"), `/e/salimata-boukary-ab12/studio?modifier=${TOKEN}&apercu=f00d`);
  assert.equal(r.headers.get("Cache-Control"), "no-store");
  r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}&studio=lire`);
  assert.equal(r.status, 200);
  const html = await r.text();
  assert.ok(html.includes('<base href="/cartes/">') && html.includes('data-edit="names"'), "the model's page");
  assert.ok(html.includes('"doc":null') && html.includes('"studio":true'));
  // A token the server does not take: the guests' page, no redirect.
  answers.event_public = card({ editor: false, doc: DOC });
  r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}`);
  assert.equal(r.status, 200);
  assert.ok((await r.text()).includes('<div id="card" class="st-root">'));
});

test("171d: a classic card without a document goes to Studio too; an animated one keeps its editor until Studio draws its scenes", async () => {
  answers.event_public = card({ editor: true });
  let r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}&apercu=f00d`);
  assert.equal(r.status, 302, "« Modifier la carte » opens Studio for every classic card");
  assert.equal(r.headers.get("Location"), `/e/salimata-boukary-ab12/studio?modifier=${TOKEN}&apercu=f00d`);
  // the converter's frame still reads the classic card as it is
  r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}&studio=lire`);
  assert.equal(r.status, 200);
  let html = await r.text();
  assert.ok(html.includes('<base href="/cartes/">') && html.includes('"studio":true') && html.includes('"doc":null'));
  // an animated card (its layout, or its family): its own editor, offering Studio
  for (const extra of [{ card: "anime_lettre", family: "anime" }, { card: "anime_lotus_p", family: "classique" }, { card: "come", family: "anime" }]) {
    answers.event_public = card({ editor: true, ...extra });
    r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}`);
    assert.equal(r.status, 200, JSON.stringify(extra));
    html = await r.text();
    assert.ok(html.includes('"studio":true') && html.includes('"doc":null'), JSON.stringify(extra));
  }
  // an animated card already made in Studio: Studio, as before
  answers.event_public = card({ editor: true, card: "anime_lettre", family: "anime", doc: DOC });
  r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}`);
  assert.equal(r.status, 302);
  // 173 live (event_public says « pro »): every animated card goes to Studio,
  // which draws its living picture; « pro » reaches Studio's boot
  for (const pro of [true, false]) {
    answers.event_public = card({ editor: true, card: "anime_lotus_p", family: "anime", pro });
    r = await get(`/e/salimata-boukary-ab12?modifier=${TOKEN}`);
    assert.equal(r.status, 302, `animated, pro ${pro}`);
    assert.equal(r.headers.get("Location"), `/e/salimata-boukary-ab12/studio?modifier=${TOKEN}`);
    r = await get(`/e/salimata-boukary-ab12/studio?modifier=${TOKEN}`);
    html = await r.text();
    assert.ok(html.includes(`"pro":${pro}`), `Studio told pro ${pro}`);
  }
  // the guests of a classic card without a document: its page, never Studio
  answers.event_public = card({ editor: false });
  r = await get("/e/salimata-boukary-ab12");
  assert.equal(r.status, 200);
  assert.ok((await r.text()).includes('<base href="/cartes/">'));
});

test("171d: the site's own pages choose no word on a long press; the payment number and the reference are copied with a button", async () => {
  // the guest's pass
  answers.event_pass = { name: "Awa", answer: "oui", people: 2, title: "Salimata & Boukary", date_fr: "samedi 17 avril", place: "Tanghin" };
  let r = await get("/e/salimata-boukary-ab12/invite/0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f");
  let html = await r.text();
  assert.ok(html.includes("user-select:none") && html.includes("-webkit-touch-callout:none"), "the pass: " + r.status);
  // a ticket request waiting for its payment
  answers.event_ticket_status = {
    id: "0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f", slug: "salimata-boukary-ab12", status: "pending", title: "Gala", name: "Awa",
    lines: [{ qty: 2, name: "Standard" }], total: 10000, currency: "XOF", ref: "MK-7Q2P", hold_until: "2027-04-10T10:00:00Z",
    pay_methods: [{ kind: "orange", number: "+226 70 00 00 00", name: "Awa" }],
  };
  r = await get("/e/salimata-boukary-ab12/billets/0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f");
  html = await r.text();
  assert.equal(r.status, 200);
  assert.ok(html.includes("user-select:none"), "the ticket page");
  // 178: read with its code, copied without it — as a transfer is typed
  assert.ok(html.includes("+226 70 00 00 00"), "the number read in pairs with its code");
  assert.ok(html.includes('data-cp="70000000">Copier le numéro</button>'), "the number has its button, the local digits");
  assert.ok(html.includes('data-cp="MK-7Q2P">Copier la référence</button>'), "the reference has its button");
  assert.ok(html.includes("navigator.clipboard"), "and the button copies");
  // inputs and the words being written stay choosable
  assert.ok(html.includes('input,textarea,select,[contenteditable]:not([contenteditable="false"]){-webkit-user-select:text;user-select:text'));
});

test("Studio's pages are not addresses of their own; its scripts are", async () => {
  for (const p of ["/cartes/studio/editor.html", "/cartes/studio/editor", "/cartes/studio/card.html", "/cartes/studio/card", "/cartes/studio/"]) {
    const r = await get(p);
    assert.equal(r.status, 404, p);
  }
  const js = await get("/cartes/studio/render.js");
  assert.equal(js.status, 200);
  assert.equal(await js.text(), "window.Studio={};");
});

test("173: a guest's opening is counted once a day, never a robot, the organiser or an unpublished card; a share is counted", async () => {
  const PHONE = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36";
  const open = (path, headers = {}) => site.fetch(new Request(`https://marakaj.com${path}`, { headers }), env);
  const counts = () => asked.filter((u) => u.endsWith("/rpc/event_count")).length;
  answers.event_public = card({ doc: DOC });
  asked.length = 0;
  let r = await open("/e/salimata-boukary-ab12", { "User-Agent": PHONE });
  assert.equal(r.status, 200);
  assert.equal(counts(), 1, "a person's first opening: counted");
  const cookie = r.headers.get("Set-Cookie") || "";
  assert.ok(/^mkv_salimata_boukary_ab12=1; Max-Age=\d+; Path=\/e\/salimata-boukary-ab12; Secure; HttpOnly; SameSite=Lax$/.test(cookie), cookie);
  assert.ok((await r.text()).includes('<div id="card" class="st-root">'), "the page itself, untouched");
  await open("/e/salimata-boukary-ab12", { "User-Agent": PHONE, Cookie: "a=b; mkv_salimata_boukary_ab12=1" });
  assert.equal(counts(), 1, "the same day again: not counted");
  for (const ua of ["WhatsApp/2.23.20.0 A", "facebookexternalhit/1.1", "Mozilla/5.0 (compatible; Googlebot/2.1)", ""]) {
    await open("/e/salimata-boukary-ab12", ua ? { "User-Agent": ua } : {});
  }
  assert.equal(counts(), 1, "link previews and crawlers: not counted");
  answers.event_public = card({ doc: DOC, published: false, preview: true });
  await open("/e/salimata-boukary-ab12?apercu=f00d", { "User-Agent": PHONE });
  assert.equal(counts(), 1, "a card not yet published: not counted");
  answers.event_public = card({ doc: DOC, editor: true });
  await open(`/e/salimata-boukary-ab12?modifier=${TOKEN}`, { "User-Agent": PHONE });
  assert.equal(counts(), 1, "the organiser: not counted");
  r = await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/partage", { method: "POST", headers: { "User-Agent": PHONE } }), env);
  assert.equal(r.status, 204);
  assert.equal(counts(), 2, "a share: counted");
});

test("173: a shared card's link shows its own photo (og:image)", async () => {
  const KEY = "events/0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f/0123456789abcdef0123456789abcdef.jpg";
  const env2 = { ...env, UPLOADS_URL: "https://up.marakaj.com/" };
  const og = async (answer) => {
    answers.event_public = answer;
    const html = await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12"), env2)).text();
    const m = /<meta property="og:image" content="([^"]*)">/.exec(html);
    return m ? m[1] : null;
  };
  const withCover = { ...DOC, blocks: [{ id: "b0", type: "text", props: { photo: { stock: "wed-lake" } } }, { id: "b1", type: "cover", props: { photo: { key: KEY, pos: [50, 40] } } }] };
  assert.equal(await og(card({ doc: withCover })), `https://up.marakaj.com/v1/public/objects/${encodeURIComponent(KEY)}?w=1200`, "the cover's photo first");
  assert.equal(await og(card({ doc: { ...DOC, blocks: [{ id: "b1", type: "gallery", props: { photos: [{ stock: "wed-lake" }] } }] } })), "https://marakaj.com/cartes/img/wed-lake.jpg", "a bank photo");
  assert.equal(await og(card({ doc: null, content: { "p:p1": { key: KEY } } })), `https://up.marakaj.com/v1/public/objects/${encodeURIComponent(KEY)}?w=1200`, "a classic card's photo");
  assert.equal(await og(card({ doc: DOC })), null, "no photo: no og:image");
  assert.equal(await og(card({ doc: { ...DOC, blocks: [{ id: "b1", type: "photo", props: { photo: { key: "../../etc" } } }] } })), null, "a key that is not one: nothing");
});

test("173c: the iPhone app's links — Apple's file, JSON, the buying, ticket and presence (183) paths only", async () => {
  for (const path of ["/.well-known/apple-app-site-association", "/apple-app-site-association"]) {
    const r = await get(path);
    assert.equal(r.status, 200, path);
    assert.equal(r.headers.get("Content-Type"), "application/json");
    const j = await r.json();
    const d = j.applinks.details[0];
    assert.deepEqual(d.appIDs, ["9K236BL7SX.bf.kaj.app"]);
    const paths = d.components.map((c) => c["/"]);
    assert.deepEqual(paths, ["/achat-billets/*", "/billets", "/billets/*", "/presence/*"]);
    assert.ok(!paths.some((p) => p.startsWith("/e/")), "the cards stay web pages");
  }
});

test("173c: the Android app's links — the Play signing key, the package, JSON", async () => {
  const r = await get("/.well-known/assetlinks.json");
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Content-Type"), "application/json");
  const [j] = await r.json();
  assert.deepEqual(j.relation, ["delegate_permission/common.handle_all_urls"]);
  assert.equal(j.target.package_name, "bf.kaj.app");
  assert.deepEqual(j.target.sha256_cert_fingerprints, ["5C:29:33:1F:CE:64:5C:D0:BA:3F:B7:EA:72:30:6C:A4:63:1B:FE:93:FD:43:22:32:39:8F:46:3D:04:77:D1:AA"]);
});

test("178: a payment number stored with its country is read in pairs and copied without its code", async () => {
  const { phoneText, phoneLocal } = await import("../src/index.js");
  assert.equal(phoneText("+22670000001"), "+226 70 00 00 01");
  assert.equal(phoneLocal("+22670000001"), "70000001");
  assert.equal(phoneText("+2250712345678"), "+225 07 12 34 56 78", "Côte d'Ivoire keeps its zero");
  assert.equal(phoneLocal("+2250712345678"), "0712345678");
  assert.equal(phoneText("70 00 00 01"), "70 00 00 01", "a number typed before, as it was");
});

test("180: a shared card's link shows the card itself — its wide picture, else its own tall one, else its photo", async () => {
  const WIDE = "events/0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.jpg";
  const TALL = "events/0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.jpg";
  const env2 = { ...env, UPLOADS_URL: "https://up.marakaj.com/" };
  const head = async () => (await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12"), env2)).text());
  answers.event_public = card({ doc: DOC });
  answers.event_share_image = { key: WIDE, wide: true };
  let html = await head();
  assert.ok(html.includes(`<meta property="og:image" content="https://up.marakaj.com/v1/public/objects/${encodeURIComponent(WIDE)}?w=1200">`), "the wide picture");
  assert.ok(html.includes('<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">'), "said wide, so it is shown large");
  answers.event_share_image = { key: TALL, wide: false };
  html = await head();
  assert.ok(html.includes(encodeURIComponent(TALL)) && !html.includes("og:image:width"), "the tall one, no size said");
  answers.event_share_image = { key: "../../etc", wide: true };
  html = await head();
  assert.ok(!/og:image" content="[^"]*etc/.test(html), "a key that is not one: never");
  answers.event_share_image = null;
  html = await head();
  assert.ok(!html.includes('property="og:image"'), "nothing: as 173 (no photo, no picture)");
  delete answers.event_share_image;
});

test("181: a draft shared by its preview link names that link as its address (og:url), a published card its plain one", async () => {
  const page = async (url) => (await (await site.fetch(new Request(url), env)).text());
  answers.event_public = { ...card({ doc: DOC }), published: false };
  let html = await page("https://marakaj.com/e/salimata-boukary-ab12?apercu=cccccccccccccccccccc1811");
  assert.ok(html.includes('<meta property="og:url" content="https://marakaj.com/e/salimata-boukary-ab12?apercu=cccccccccccccccccccc1811">'), "the draft: its preview link");
  answers.event_public = { ...card({ doc: DOC }), published: true };
  html = await page("https://marakaj.com/e/salimata-boukary-ab12?apercu=cccccccccccccccccccc1811");
  assert.ok(html.includes('<meta property="og:url" content="https://marakaj.com/e/salimata-boukary-ab12">'), "published: the plain link, no code");
});

test("181: the link's picture from marakaj.com — named by the page, served from the bucket once the card may be shown", async () => {
  const WIDE = "events/0b9f3c2e-1d2a-4c5b-9e8f-7a6b5c4d3e2f/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.jpg";
  const bytes = new Uint8Array([255, 216, 255, 224, 1, 2, 3]);
  const bucket = { get: async (k) => (k === WIDE ? { body: bytes, httpEtag: '"e1"', writeHttpMetadata: (h) => h.set("Content-Type", "image/jpeg") } : null) };
  const env2 = { ...env, UPLOADS_URL: "https://up.example.workers.dev", UPLOADS: bucket };
  answers.event_public = { ...card({ doc: DOC }), published: false };
  answers.event_share_image = { key: WIDE, wide: true };
  const html = await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12?apercu=cccccccccccccccccccc1811"), env2)).text();
  assert.ok(html.includes('<meta property="og:image" content="https://marakaj.com/e/salimata-boukary-ab12/image.jpg?v=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa&amp;apercu=cccccccccccccccccccc1811">'), "the page names marakaj.com's address");
  assert.ok(!/og:image" content="[^"]*workers\.dev/.test(html), "never the workers.dev one");
  assert.ok(html.includes('<meta property="og:image:type" content="image/jpeg">'));
  const r = await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/image.jpg?v=x&apercu=cccccccccccccccccccc1811"), env2);
  assert.equal(r.status, 200);
  assert.equal(r.headers.get("Content-Type"), "image/jpeg");
  assert.deepEqual(new Uint8Array(await r.arrayBuffer()), bytes, "the picture's own bytes");
  answers.event_share_image = null;
  assert.equal((await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/image.jpg"), env2)).status, 404, "a card that may not be shown: nothing");
  answers.event_share_image = { key: "../../secret", wide: true };
  assert.equal((await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/image.jpg"), env2)).status, 404, "a key that is not one: nothing");
  delete answers.event_share_image;
});

test("a shared link says what the event is, when and where — not the business's name", async () => {
  const { dayInFrench, EVENT_KINDS } = await import("../src/index.js");
  assert.equal(dayInFrench("2026-11-21", "10:00"), "samedi 21 novembre 2026 à 10 h");
  assert.equal(dayInFrench("2027-03-01", "15:30"), "lundi 1er mars 2027 à 15 h 30");
  assert.equal(EVENT_KINDS.dot, "Fiançailles, dot");
  answers.event_public = { ...card({ doc: DOC }), kind: "dot", place: "Bazoulé", starts_at: "2026-11-21T10:00:00+00:00", tz: "Africa/Ouagadougou", org_name: "Mariage Phanuel & Esperance" };
  const html = await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12"), env)).text();
  const d = /<meta property="og:description" content="([^"]*)"/.exec(html)[1];
  const t = /<meta property="og:title" content="([^"]*)"/.exec(html)[1];
  // the kind said by the title now (« à la dot de »); this document has no « Je viendrai »: nothing to confirm
  assert.equal(t, "Vous êtes invités à la dot de Salimata &amp; Boukary");
  assert.equal(d, "Samedi 21 novembre 2026 à 10 h · Bazoulé. Ouvrez l’invitation.");
  assert.ok(!d.includes("Mariage Phanuel") && !t.includes("Mariage Phanuel"), "not the business's name");
});

test("a shared link is an invitation, as the owner's screenshot of another one on WhatsApp: who invites to what, when and where, what to do", async () => {
  const { shareWords, shareMessage } = await import("../src/index.js");
  const day = { date: "2026-12-19", time: "14:00", place: "Ouagadougou" };
  const her = shareWords({ kind: "mariage", title: "Phanuel & Esperance", ...day, envelope: true });
  assert.equal(her.title, "Vous êtes invités au mariage de Phanuel & Esperance");
  assert.equal(her.description, "Samedi 19 décembre 2026 à 14 h · Ouagadougou. Ouvrez l’enveloppe et confirmez votre présence.");
  // the message sent with the link: the sentence in WhatsApp's bold, the day, the place, what to do, the link
  assert.equal(shareMessage({ kind: "mariage", title: "Phanuel & Esperance", ...day, envelope: true }, "https://marakaj.com/e/x"),
    "💍 *Vous êtes invités au mariage de Phanuel & Esperance* !\n\n📅 Samedi 19 décembre 2026 à 14 h\n📍 Ouagadougou\n\n💌 Ouvrez l’enveloppe et confirmez votre présence :\nhttps://marakaj.com/e/x");
  assert.equal(shareMessage({ kind: "hommage", title: "Papa Jo" }, "L"), "🕊️ *Hommage à Papa Jo*\n\n💌 Le programme et les informations sur la carte :\nL", "no day, no place: none said");
  assert.equal(shareWords({ kind: "mariage", title: "Aïcha & Karim" }).title, "Vous êtes invités au mariage d’Aïcha & Karim", "« d’ » before a vowel");
  assert.equal(shareWords({ kind: "anniversaire", title: "Élodie" }).title, "Vous êtes invités à l’anniversaire d’Élodie");
  assert.equal(shareWords({ kind: "bapteme", title: "Salif" }).title, "Vous êtes invités au baptême de Salif");
  assert.equal(shareWords({ kind: "naissance", title: "Bébé Awa" }).title, "Vous êtes invités à célébrer la naissance de Bébé Awa");
  assert.equal(shareWords({ kind: "retraite", title: "M. Ouédraogo" }).title, "Vous êtes invités au départ à la retraite de M. Ouédraogo");
  assert.equal(shareWords({ kind: "diplome", title: "Promotion 2027" }).title, "Vous êtes invités à la remise de diplômes · Promotion 2027");
  // a title that already says the occasion keeps its words
  assert.equal(shareWords({ kind: "anniversaire", title: "Les 30 ans de Rokia" }).title, "Vous êtes invités aux 30 ans de Rokia");
  assert.equal(shareWords({ kind: "mariage", title: "Mariage de Fatim & Ali" }).title, "Vous êtes invités au mariage de Fatim & Ali");
  assert.equal(shareWords({ kind: "mariage", title: "Le mariage d’Inès & Thomas" }).title, "Vous êtes invités au mariage d’Inès & Thomas");
  assert.equal(shareWords({ kind: "mariage", title: "Mariage Awa & Moussa" }).title, "Vous êtes invités au mariage d’Awa & Moussa");
  assert.equal(shareWords({ kind: "bapteme", title: "Baptême de Salif" }).title, "Vous êtes invités au baptême de Salif");
  assert.equal(shareWords({ kind: "dot", title: "Dot de Mariam" }).title, "Vous êtes invités à la dot de Mariam");
  assert.equal(shareWords({ kind: "hommage", title: "Hommage à Papa Jo" }).title, "Hommage à Papa Jo");
  assert.equal(shareWords({ kind: "gala", title: "Gala des Anciens" }).title, "Vous êtes invités : Gala des Anciens");
  const gala = shareWords({ kind: "gala", title: "Nuit des Talents", ...day, tickets: true });
  assert.equal(gala.title, "Vous êtes invités : Nuit des Talents", "an event's own name");
  assert.equal(gala.description, "Samedi 19 décembre 2026 à 14 h · Ouagadougou. Ouvrez l’invitation et réservez vos billets.");
  const hom = shareWords({ kind: "hommage", title: "Papa Jo", ...day });
  assert.equal(hom.title, "Hommage à Papa Jo", "a remembrance: no « invités »");
  assert.equal(hom.description, "Samedi 19 décembre 2026 à 14 h · Ouagadougou. Le programme et les informations sur la carte.");
  assert.equal(shareWords({ kind: "mariage", title: "A & B", rsvp: false }).description, "Ouvrez l’invitation.", "no answers: nothing to confirm; no day: no day");
  assert.equal(shareWords({ kind: "mariage", title: "A & B", ...day, cancelled: true }).description, "Événement annulé · Samedi 19 décembre 2026 à 14 h · Ouagadougou");

  // through the page: Studio's envelope and its « Je viendrai », open then closed
  const rsvp = (props) => ({ id: "r1", type: "rsvp", props });
  answers.event_public = card({ kind: "mariage", doc: { ...DOC, theme: { ...DOC.theme, intro: "enveloppe" }, blocks: [...DOC.blocks, rsvp({})] } });
  let html = await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12"), env)).text();
  assert.ok(html.includes('<meta property="og:title" content="Vous êtes invités au mariage de Salimata &amp; Boukary">'));
  assert.ok(html.includes('<meta property="og:description" content="Samedi 17 avril 2027 à 10 h · Tanghin. Ouvrez l’enveloppe et confirmez votre présence.">'));
  assert.ok(html.includes("<title>Salimata &amp; Boukary · Marakaj</title>"), "the tab's title as before");
  answers.event_public = card({ kind: "mariage", doc: { ...DOC, theme: { ...DOC.theme, intro: "enveloppe" }, blocks: [...DOC.blocks, rsvp({ closes: "2020-01-01" })] } });
  html = await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12"), env)).text();
  assert.ok(html.includes('content="Samedi 17 avril 2027 à 10 h · Tanghin. Ouvrez l’enveloppe.">'), "the answers closed: only the envelope");
  answers.event_public = card({ kind: "mariage", doc: { ...DOC, blocks: [...DOC.blocks, { ...rsvp({}), hidden: true }] } });
  html = await (await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12"), env)).text();
  assert.ok(html.includes('content="Samedi 17 avril 2027 à 10 h · Tanghin. Ouvrez l’invitation.">'), "no envelope, its « Je viendrai » hidden");

  // /e/<slug>/message: the app's « Envoyer sur WhatsApp » — the same words, the card's link, plain text, never cached
  answers.event_public = card({ kind: "mariage", doc: { ...DOC, theme: { ...DOC.theme, intro: "enveloppe" }, blocks: [...DOC.blocks, rsvp({})] } });
  let r = await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/message"), env);
  assert.equal(r.status, 200);
  assert.match(r.headers.get("Content-Type"), /^text\/plain/);
  assert.equal(r.headers.get("Cache-Control"), "no-store");
  assert.equal(await r.text(), "💍 *Vous êtes invités au mariage de Salimata & Boukary* !\n\n📅 Samedi 17 avril 2027 à 10 h\n📍 Tanghin\n\n" +
    "💌 Ouvrez l’enveloppe et confirmez votre présence :\nhttps://marakaj.com/e/salimata-boukary-ab12");
  answers.event_public = card({ kind: "mariage", published: false, doc: DOC });
  r = await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/message?apercu=f00d"), env);
  assert.ok((await r.text()).endsWith("\nhttps://marakaj.com/e/salimata-boukary-ab12?apercu=f00d"), "a draft: its preview link, as « Copier le lien » gives it");
  answers.event_public = null;
  r = await site.fetch(new Request("https://marakaj.com/e/salimata-boukary-ab12/message"), env);
  assert.equal(r.status, 404, "a card that is not open: nothing said");
});
