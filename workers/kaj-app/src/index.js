// The site in front of the Flutter web build (assets in ../../app/build/web).
//
// Three jobs, then the static files as before:
//
//  1. One address. Every request that reaches the old
//     dbms.kabore-boss.workers.dev name is sent, for good, to the same path
//     on marakaj.com — a link shared from the old name keeps working and
//     every new share carries the real one.
//
//  2. A vitrine shared on WhatsApp shows the shop, not Mara. WhatsApp,
//     Facebook and the rest read the page's <meta property="og:…"> tags and
//     never run the app, so /s/<slug> gets the shop's own name, its line and
//     its photo written into index.html before it leaves: « Tony Pizza — La
//     pizza du quartier », with the pizza. Anything that goes wrong (no such
//     shop, Supabase down) serves the page untouched, with Mara's tags.
//
//  3. /confidentialite and /conditions are plain pages (legal.js), readable
//     with no JavaScript — what Google's verification of the sign-in screen
//     reads. ?lang=en gives their English translation (147); the terms name
//     the support e-mail support_contacts says.
//
//  3b. /aide is « Aide Mara » (help.js), the App Store's Support URL: the
//     support e-mail, WhatsApp number and hours read live (126's
//     support_contacts), the defaults when Supabase does not answer.
//     /support and /aide/ are sent there for good.
//
//  3c. /sb/rest/v1/… is PostgREST, passed on to the project as it is
//     (supabase_proxy.js): the web app's reads from its own origin, with no
//     preflight before each one. Nothing else under /sb/.
//
//  4. How long a phone may keep each file (cacheFor, below). Set here, not
//     only in _headers: with run_worker_first, Cloudflare applies _headers
//     to nothing this Worker returns. The deploy moves every file that
//     changes between builds into a folder named after its content
//     (scripts/web-fingerprint.mjs): those are kept a year and never asked
//     about again. The page itself, the service workers and version.json
//     say which build is current, so they are asked about every time.
//
// SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY and UPLOADS_URL come from the deploy
// (deploy-cloudflare.yml, from the repository's secrets and variables),
// never from this file. The publishable key is the one the web app already
// ships to every browser.

import { assistant } from "./assistant.js";
import { mapsLink } from "./maps.js";
import { isLegalPath, legalPage, NO_SELECT_CSS } from "./legal.js";
import { helpPage, supportContacts } from "./help.js";
import { isProxyPath, proxySupabase } from "./supabase_proxy.js";
import { downloadPage, isDownloadPath } from "./download.js";

const SITE = "https://marakaj.com";

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    // The project's answer goes back exactly as it came: none of the
    // site's own headers are added to it.
    if (isProxyPath(url.pathname) && !url.hostname.endsWith(".workers.dev")) {
      return proxySupabase(request, env);
    }
    return secure(await serve(request, env, ctx));
  },
};

// The headers web filters (company VPNs such as Zscaler, browsers' own
// checks) look for on a trustworthy site: HTTPS only from now on, no type
// guessing, no framing by another site, the referrer kept to the origin,
// and the phone features the app uses (camera, position) for this site
// only. No Content-Security-Policy: the Flutter engine compiles
// WebAssembly and a wrong policy is a blank page.
const SECURITY_HEADERS = {
  "Strict-Transport-Security": "max-age=31536000",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "SAMEORIGIN",
  "Referrer-Policy": "strict-origin-when-cross-origin",
  "Permissions-Policy": "camera=(self), geolocation=(self), microphone=(), payment=(self)",
  // Everything this Worker serves is public (the app's files, the
  // vitrines' previews, the legal pages): any origin may read it. That is
  // what lets the app start behind a company proxy such as Zscaler, which
  // sends each file through its own address and back (« ?_sm_nck=1 »): the
  // browser then counts the answer as cross-origin, and without this
  // header refuses the engine (canvaskit.wasm) and the manifest.
  "Access-Control-Allow-Origin": "*",
};

export function secure(response) {
  if (response.status >= 300 && response.status < 400) return response;
  const out = new Response(response.body, response);
  for (const [name, value] of Object.entries(SECURITY_HEADERS)) {
    if (!out.headers.has(name)) out.headers.set(name, value);
  }
  return out;
}

async function serve(request, env, ctx) {
  {
    const url = new URL(request.url);

    if (url.hostname.endsWith(".workers.dev")) {
      return Response.redirect(`${SITE}${url.pathname}${url.search}`, 301);
    }

    // The privacy policy and the terms, as plain pages (legal.js).
    // The terms name the platform's support e-mail (147): read as /aide
    // reads it, the installed one when Supabase does not answer.
    if (request.method === "GET" && isLegalPath(url.pathname)) {
      const email = url.pathname.startsWith("/conditions")
        ? (await supportContacts(env)).email
        : undefined;
      const legal = legalPage(url.pathname, { email, lang: url.searchParams.get("lang") });
      if (legal) return legal;
    }

    // « Aide Mara » (help.js), and the addresses that lead to it.
    if (request.method === "GET" || request.method === "HEAD") {
      if (url.pathname === "/support" || url.pathname === "/support/" || url.pathname === "/aide/") {
        return Response.redirect(`${url.origin}/aide${url.search}`, 301);
      }
      if (url.pathname === "/aide") return helpPage(await supportContacts(env));
    }

    // One link for the app (download.js): the phone's own store.
    if ((request.method === "GET" || request.method === "HEAD") && isDownloadPath(url.pathname)) {
      return downloadPage(request, env);
    }

    // The iPhone app opens these addresses itself (173c, Universal Links):
    // buying tickets and « Mes billets ». Apple reads this file once when
    // the app is installed; the app declares applinks:marakaj.com.
    // The Android app the same (Android App Links): Google Play's signing
    // key, checked by the phone when the app is installed (autoVerify).
    if (url.pathname === "/.well-known/assetlinks.json") {
      return new Response(JSON.stringify(ANDROID_APP_LINKS), {
        headers: { "Content-Type": "application/json", "Cache-Control": "public, max-age=3600" },
      });
    }
    if (url.pathname === "/.well-known/apple-app-site-association" || url.pathname === "/apple-app-site-association") {
      return new Response(JSON.stringify(APPLE_APP_LINKS), {
        headers: { "Content-Type": "application/json", "Cache-Control": "public, max-age=3600" },
      });
    }

    // Studio's writing assistant (173, Marakaj Pro; assistant.js).
    if (url.pathname === "/api/assistant") {
      return assistant(request, env);
    }

    // A short Google Maps link's position (maps.js).
    if (url.pathname === "/api/maps-link" && request.method === "GET") {
      return mapsLink(request);
    }

    // An event's card (152): the card's page under /cartes with the
    // event's words written into it. The preview link's token (« apercu »)
    // opens it before it is published, and before the platform opens the
    // module to everyone; the server (event_public) decides either way.
    const event = url.pathname.match(/^\/e\/([a-z0-9-]+)\/?$/);
    if (event && request.method === "GET") {
      return eventPage(request, env, event[1], url.searchParams.get("apercu"), url.searchParams.get("modifier"), ctx);
    }
    // A guest shared the card (173): counted for the organiser's « Tableau
    // de bord » (event_count, published cards only; robots left out).
    const shared = url.pathname.match(/^\/e\/([a-z0-9-]+)\/partage\/?$/);
    if (shared && request.method === "POST") {
      if (!isRobot(request)) await countEvent(env, shared[1], "share");
      return new Response(null, { status: 204, headers: { "Cache-Control": "no-store" } });
    }
    // /e/<slug>/image.jpg — the picture a shared link shows (180), from this
    // site's own address: WhatsApp and Facebook showed none from the
    // uploads Worker's workers.dev one. The same gate (event_share_image).
    const shareImg = url.pathname.match(/^\/e\/([a-z0-9-]+)\/image\.jpg$/);
    if (shareImg && (request.method === "GET" || request.method === "HEAD")) {
      return shareImagePage(request, env, shareImg[1], url.searchParams.get("apercu"));
    }
    // /e/<slug>/message — the message the organiser sends with the card's
    // link, written here for the app (« Envoyer sur WhatsApp »).
    const message = url.pathname.match(/^\/e\/([a-z0-9-]+)\/message\/?$/);
    if (message && request.method === "GET") {
      return messagePage(env, message[1], url.searchParams.get("apercu"));
    }
    // /e/<slug>/studio?modifier=<edit token> — the card in Studio (171),
    // the organiser's editor that works like Canva.
    const studio = url.pathname.match(/^\/e\/([a-z0-9-]+)\/studio\/?$/);
    if (studio && request.method === "GET") {
      return studioPage(request, env, studio[1], url.searchParams.get("apercu"), url.searchParams.get("modifier"));
    }
    // /e/<slug>/invite/<id> — a guest's pass (158): what the QR on their
    // answer opens. The id is the key; the server (event_pass) decides.
    // /e/<slug>/billets — a ticket request (161); /e/<slug>/billets/<id> —
    // the buyer's request, where to pay, then the tickets; /e/<slug>/billet/
    // <id> — one ticket, as its QR opens it.
    const tickets = url.pathname.match(/^\/e\/([a-z0-9-]+)\/billets\/?$/);
    if (tickets && request.method === "GET") {
      return ticketsPage(env, tickets[1], url.searchParams.get("apercu"));
    }
    const mine = url.pathname.match(/^\/e\/([a-z0-9-]+)\/billets\/([^/]+)\/?$/);
    if (mine && request.method === "GET") {
      return ticketStatusPage(env, mine[1], mine[2]);
    }
    const one = url.pathname.match(/^\/e\/([a-z0-9-]+)\/billet\/([^/]+)\/?$/);
    if (one && request.method === "GET") {
      return ticketPage(env, one[1], one[2]);
    }
    const pass = url.pathname.match(/^\/e\/([a-z0-9-]+)\/invite\/([^/]*)\/?$/);
    if (pass && request.method === "GET") {
      return passPage(env, pass[1], pass[2]);
    }
    // /modele/<key> — a design shown as a card, with sample words (155c):
    // what the app's gallery opens on « Voir le modèle en vrai ».
    const demo = url.pathname.match(/^\/modele\/([a-z0-9_]+)\/?$/);
    if (demo && request.method === "GET") {
      return demoPage(request, env, demo[1]);
    }
    // The cards' pages — the twelve under /cartes, the animated one under
    // /evenements, Studio's two under /cartes/studio — are not addresses of
    // their own: only /e/<slug> (and /e/<slug>/studio) is.
    if (/^\/(cartes\/[a-z]+(\.html)?|cartes\/studio\/(editor|card)?(\.html)?|evenements\/(index\.html)?)$/.test(url.pathname)) {
      return new Response("Introuvable.", {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
      });
    }

    const shop = url.pathname.match(/^\/s\/([a-z0-9-]+)\/?$/);
    if (shop && request.method === "GET") {
      try {
        return cacheFor(url.pathname, await vitrinePage(request, env, shop[1]));
      } catch (_) {
        // Mara's own preview rather than no page.
      }
    }
    // A card's films and songs (Studio): a phone asks for them in parts —
    // an iPhone plays no video whose server ignores « Range » — and the
    // assets binding answers the whole file; the part is cut here.
    if (MEDIA.test(url.pathname) && (request.method === "GET" || request.method === "HEAD")) {
      return ranged(request, env);
    }
    const shell = cacheFor(url.pathname, await env.ASSETS.fetch(request));
    // An address the app has no page for (the owner: failed pages show
    // 404): the app's own page still answers — it draws « Erreur 404 —
    // Cette page n'existe pas » — but with the status 404, so a browser, a
    // link preview and a search engine know it too.
    if (request.method === "GET" && !appPathKnown(url.pathname)
        && (shell.headers.get("Content-Type") || "").startsWith("text/html")) {
      return withStatus(shell, 404);
    }
    return shell;
  }
}

// The app's pages, by their first segment (core/nav/router.dart; the
// app's test app_paths_test keeps the two lists the same): anything else
// is answered 404.
export const APP_PATHS = new Set([
  "", "achat-billets", "aide", "bienvenue", "billets", "chargement-impossible", "code",
  "conditions", "confidentialite", "connexion", "console", "creer-mon-activite",
  "demander-une-entreprise", "demandes", "demarrage", "deux-etapes", "devenir-livreur",
  "entreprises", "formateur", "invitations", "langue", "livreur", "mes-commandes",
  "mon-compte", "mon-profil", "nouvelle-entreprise", "o", "paiement", "presence",
  "rejoindre", "s", "securite", "vitrines",
  // the page itself, by its own name
  "index.html",
]);

export function appPathKnown(pathname) {
  return APP_PATHS.has(pathname.split("/")[1] || "");
}

function withStatus(response, status) {
  return new Response(response.body, { status, headers: response.headers });
}

// A page the guest reaches by a link that leads nowhere (a card, a pass, a
// design): Marakaj's own « 404 » page, not a line of bare text.
function notFoundPage(title, text) {
  const html = `<!doctype html><html lang="fr"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">` +
    `<title>${escapeHtml(title)} · Marakaj</title><style>` +
    `body{margin:0;min-height:100vh;display:grid;place-items:center;background:#f4f1ea;color:#1c1917;` +
    `font:16px/1.5 system-ui,-apple-system,Segoe UI,Roboto,sans-serif;padding:24px;box-sizing:border-box}` +
    `main{max-width:420px;text-align:center}.code{font-weight:800;letter-spacing:.18em;color:#b08a5a;font-size:13px}` +
    `h1{font-size:24px;margin:10px 0 8px}p{color:#57534e;margin:0 0 22px}` +
    `a{display:inline-block;background:#1c1917;color:#fff;text-decoration:none;padding:12px 22px;border-radius:999px;font-weight:700}` +
    `</style></head><body><main><div class="code">ERREUR 404</div><h1>${escapeHtml(title)}</h1>` +
    `<p>${escapeHtml(text)}</p><a href="/vitrines">Aller sur Marakaj</a></main></body></html>`;
  return new Response(html, {
    status: 404,
    headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
  });
}

// /app/<hash>/, /ck/<hash>/, /a/<hash>/ — written by the deploy.
const FINGERPRINTED = /^\/(app|ck|a)\/[0-9a-f]{12}\//;
// The files that say which build is current.
const ALWAYS_ASK = new Set([
  "/mara_sw.js",
  "/push_sw.js",
  "/push_handlers.js",
  "/flutter_service_worker.js",
  "/version.json",
]);

// The cards' films and songs, answered in parts (« Range ») when asked so.
// The file is asked of the assets binding plainly, without the phone's own
// conditions, and those are answered here. A phone that kept a film (a day)
// asks « changed? » (If-None-Match); the binding answered « not modified »,
// which read here as « not found »: the phone got « Introuvable. » for its
// film and said « Format error » — on a second visit, every film and song it
// had kept stood still or silent (the owner's diagnostics, 28 November:
// three films of four, the fourth not yet kept). Now: the same file →
// « not modified », the phone plays its own copy; a part asked « if still
// this file » (If-Range) of another → the whole file.
const MEDIA = /^\/cartes\/(films|musique)\/[a-z0-9-]+\.(mp4|mp3)$/;
function sameTag(a, b) {
  const n = (t) => String(t || "").trim().replace(/^W\//, "");
  return !!a && !!b && n(a) === n(b);
}
async function ranged(request, env) {
  const res = await env.ASSETS.fetch(new Request(request.url, { method: "GET" }));
  const type = res.headers.get("Content-Type") || "";
  if (res.status !== 200 || type.startsWith("text/html")) {
    return new Response("Introuvable.", { status: 404, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" } });
  }
  const headers = new Headers(res.headers);
  headers.set("Accept-Ranges", "bytes");
  headers.set("Cache-Control", "public, max-age=86400");
  const etag = res.headers.get("ETag");
  const kept = request.headers.get("If-None-Match");
  if (etag && kept && (kept.trim() === "*" || kept.split(",").some((t) => sameTag(t, etag)))) {
    return new Response(null, { status: 304, headers: { ETag: etag, "Cache-Control": "public, max-age=86400", "Accept-Ranges": "bytes" } });
  }
  let range = (request.headers.get("Range") || "").trim();
  const ifRange = request.headers.get("If-Range");
  if (ifRange && !sameTag(ifRange, etag)) range = "";
  const m = /^bytes=(\d*)-(\d*)$/.exec(range);
  if (!m || (m[1] === "" && m[2] === "")) {
    return new Response(request.method === "HEAD" ? null : res.body, { status: 200, headers });
  }
  const all = await res.arrayBuffer(), size = all.byteLength;
  let start, end;
  if (m[1] === "") { start = Math.max(0, size - Number(m[2])); end = size - 1; }
  else { start = Number(m[1]); end = m[2] === "" ? size - 1 : Math.min(Number(m[2]), size - 1); }
  if (start >= size || start > end) {
    headers.set("Content-Range", `bytes */${size}`);
    headers.delete("Content-Length");
    return new Response(null, { status: 416, headers });
  }
  headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
  headers.set("Content-Length", String(end - start + 1));
  return new Response(request.method === "HEAD" ? null : all.slice(start, end + 1), { status: 206, headers });
}

function cacheFor(path, response) {
  const type = response.headers.get("Content-Type") || "";
  if (FINGERPRINTED.test(path)) {
    // A folder of a build that is no longer deployed: the assets binding
    // would answer the app's page (single-page-application), and a tab of
    // the previous build would run HTML as its business half. Say « not
    // found » instead; the tab's update banner already offers the new one.
    if (type.startsWith("text/html")) {
      return new Response("Introuvable.", {
        status: 404,
        headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
      });
    }
    if (response.status === 200 || response.status === 304) {
      return withCacheControl(response, "public, max-age=31536000, immutable");
    }
    return response;
  }
  if (ALWAYS_ASK.has(path) || type.startsWith("text/html")) {
    return withCacheControl(response, "no-cache");
  }
  return response;
}

function withCacheControl(response, value) {
  const out = new Response(response.body, response);
  out.headers.set("Cache-Control", value);
  return out;
}

async function vitrinePage(request, env, slug) {
  const page = await env.ASSETS.fetch(new Request(new URL("/", request.url), request));
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return page;

  const [rows, items] = await Promise.all([
    rpc(env, "storefront", { p_slug: slug }),
    rpc(env, "storefront_products", { p_slug: slug }),
  ]);
  const s = Array.isArray(rows) ? rows[0] : null;
  // No such vitrine (or not open): the app says so; the status says 404.
  // Only on the server's clear answer — an error keeps the page as it is.
  if (Array.isArray(rows) && rows.length === 0) return withStatus(page, 404);
  if (!s || !s.name) return page;

  const style = s.style || {};
  const line = clip(style.tagline || s.blurb || "", 120);
  const count = Array.isArray(items) ? items.length : 0;
  const title = line ? `${s.name} — ${line}` : `${s.name} — sur Marakaj`;
  const description = [
    s.blurb && s.blurb !== line ? clip(s.blurb, 160) : null,
    count > 0 ? `${count} article${count > 1 ? "s" : ""} en vitrine` : null,
    "Commandez sur Marakaj.",
  ].filter(Boolean).join(" · ");

  // The cover the shop chose, else its first photographed article.
  const photo = style.cover_key
    || (Array.isArray(items) ? (items.find((i) => i.photo_key) || {}).photo_key : null);
  const image = photoUrl(env, photo);
  const pageUrl = `${SITE}/s/${slug}`;

  const meta = {
    "og:title": title,
    "og:description": description,
    "og:url": pageUrl,
    "og:type": "website",
    "twitter:title": title,
    "twitter:description": description,
  };
  if (image) {
    meta["og:image"] = image;
    meta["twitter:image"] = image;
  }

  const seen = new Set();
  const rewritten = new HTMLRewriter()
    .on("title", { element(e) { e.setInnerContent(`${s.name} · Marakaj`); } })
    .on('meta[name="description"]', {
      element(e) { e.setAttribute("content", description); },
    })
    .on("meta[property], meta[name]", {
      element(e) {
        const key = e.getAttribute("property") || e.getAttribute("name");
        if (key in meta) {
          e.setAttribute("content", meta[key]);
          seen.add(key);
        }
        // The kit's 1024×500 sizes would be wrong for a shop's own photo.
        if (image && (key === "og:image:width" || key === "og:image:height")) e.remove();
      },
    })
    // The tags index.html does not carry (og:url, the twitter title…).
    .on("head", {
      element(e) {
        e.onEndTag((end) => {
          const missing = Object.keys(meta).filter((k) => !seen.has(k));
          end.before(missing.map((k) => {
            const attr = k.startsWith("og:") ? "property" : "name";
            return `<meta ${attr}="${k}" content="${escapeHtml(meta[k])}">`;
          }).join(""), { html: true });
        });
      },
    })
    .transform(page);

  const headers = new Headers(rewritten.headers);
  // Asked about every time, like every page of the app: it names the
  // build's folders, and a copy kept past a deploy would point at folders
  // that are gone. A shop's new name or photo shows at once, too.
  headers.set("Cache-Control", "no-cache");
  return new Response(rewritten.body, { status: 200, headers });
}

function photoUrl(env, key) {
  if (!key) return null;
  if (key.startsWith("showcase/")) return `${SITE}/${key}`;
  if (!env.UPLOADS_URL) return null;
  return `${env.UPLOADS_URL.replace(/\/$/, "")}/v1/public/objects/${encodeURIComponent(key)}`;
}

// Asked with GET (both functions are STABLE, which PostgREST lets a GET
// call): Cloudflare keeps a GET's answer for cacheTtl, never a POST's. As a
// POST every vitrine page waited on two fresh calls to Supabase before its
// first byte left; now a shop opened in the last five minutes is answered
// from the edge. The data is the public vitrine, the same for everyone.
export function rpcUrl(env, fn, params) {
  const url = new URL(`${String(env.SUPABASE_URL).replace(/\/+$/, "")}/rest/v1/rpc/${fn}`);
  for (const [k, v] of Object.entries(params)) url.searchParams.set(k, v);
  return url.toString();
}

async function rpc(env, fn, params) {
  const response = await fetch(rpcUrl(env, fn, params), {
    method: "GET",
    headers: {
      apikey: env.SUPABASE_PUBLISHABLE_KEY,
      Authorization: `Bearer ${env.SUPABASE_PUBLISHABLE_KEY}`,
    },
    cf: { cacheTtl: 300, cacheEverything: true },
  });
  if (!response.ok) return null;
  return response.json();
}

// The twelve cards (app/web/cartes): the event names one, else the first.
const EVENT_CARDS = new Set([
  "come", "ravello", "sahel", "jardin", "minuit", "anniv",
  "bapteme", "naissance", "diplome", "gala", "dot", "hommage",
  "cimbrone", "bouquet", "rivage",
]);
// An animated design's key (event_templates, 153): anime_<layout>, the
// Premium ones anime_<layout>_p.
const ANIMATED = /^anime_[a-z]+(_p)?$/;

// The day and hour of an instant on the organiser's clock: the zone's name
// (Africa/Ouagadougou, America/New_York) or the phone's offset for that
// day (« -05:00 »); an unknown zone reads on Ouagadougou's clock.
// The kinds of event, in the app's words (events_repository.dart).
export const EVENT_KINDS = {
  mariage: "Mariage", dot: "Fiançailles, dot", anniversaire: "Anniversaire", bapteme: "Baptême",
  naissance: "Naissance, dénomination", diplome: "Remise de diplômes", gala: "Soirée, gala",
  inauguration: "Inauguration", concert: "Concert, spectacle", culture: "Festival, événement culturel",
  conference: "Conférence, séminaire", retraite: "Départ à la retraite", hommage: "Hommage",
};

// « samedi 21 novembre 2026 à 10 h » from the card's own clock (localParts).
export function dayInFrench(date, time) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date || "");
  if (!m) return null;
  const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  const days = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"];
  const months = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"];
  let s = `${days[d.getUTCDay()]} ${+m[3] === 1 ? "1er" : +m[3]} ${months[+m[2] - 1]} ${m[1]}`;
  const t = /^(\d{2}):(\d{2})$/.exec(time || "");
  if (t) s += ` à ${+t[1]} h${t[2] === "00" ? "" : " " + t[2]}`;
  return s;
}

// What a shared link says (the owner's screenshot of another invitation on
// WhatsApp: « Vous êtes invités au mariage de … », the day and the place,
// then what to do): an invitation, not a label. The card's own wording for
// the kinds that name people; « Hommage à … » for a remembrance; the event's
// name for the others. The same sentences as the message Studio and the app
// prepare (render.js S.shareWords, events_screens.dart eventShareMessage).
const INVITE_TO = {
  mariage: "au mariage", dot: "à la dot", anniversaire: "à l’anniversaire", bapteme: "au baptême",
  naissance: "à célébrer la naissance", retraite: "au départ à la retraite",
};
// « de » before a name, « d’ » before a vowel: « au mariage d’Aïcha & Karim »
function ofName(name) { return /^[aeiouyàâäéèêëîïôöùûüœæ]/i.test(name) ? `d’${name}` : `de ${name}`; }
// A title that already says the occasion (« Mariage de Fatim & Ali », « Les
// 30 ans de Rokia »): its own words, in the sentence — never « au mariage de
// Mariage de … ».
const SAID = [
  [/^(?:le\s+)?mariage\b\s*/i, "au mariage"], [/^(?:la\s+)?dot\b\s*/i, "à la dot"], [/^(?:les\s+)?fian[cç]ailles\b\s*/i, "aux fiançailles"],
  [/^(?:l[’']\s*)?anniversaire\b\s*/i, "à l’anniversaire"], [/^(?:le\s+)?bapt[eê]me\b\s*/i, "au baptême"],
  [/^(?:la\s+)?d[ée]nomination\b\s*/i, "à la dénomination"], [/^(?:le\s+)?d[ée]part\s+[àa]\s+la\s+retraite\b\s*/i, "au départ à la retraite"],
];
function inviteHead(kind, name) {
  const years = /^les\s+(\d+)\s+ans\b\s*(.*)$/i.exec(name);
  if (years) return `Vous êtes invités aux ${years[1]} ans${years[2] ? ` ${years[2]}` : ""}`;
  for (const [re, to] of SAID) {
    if (!re.test(name)) continue;
    const rest = name.replace(re, "");
    return `Vous êtes invités ${to}${rest ? ` ${/^(?:de|du|des)\s|^d[’']/i.test(rest) ? rest : ofName(rest)}` : ""}`;
  }
  return INVITE_TO[kind] ? `Vous êtes invités ${INVITE_TO[kind]} ${ofName(name)}` : null;
}
export function shareWords({ kind, title, date, time, place, cancelled = false, rsvp = true, tickets = false, envelope = false }) {
  const name = String(title || "").replace(/\s+/g, " ").trim();
  let head;
  if (kind === "hommage") head = !name ? "Hommage" : /^hommage\b/i.test(name) ? name : `Hommage à ${name}`;
  else if (kind === "diplome") head = `Vous êtes invités à la remise de diplômes${name ? ` · ${name}` : ""}`;
  else head = (name && inviteHead(kind, name)) || (name ? `Vous êtes invités : ${name}` : "Vous êtes invités");
  const d = dayInFrench(date, time), day = d ? d[0].toUpperCase() + d.slice(1) : "", where = place ? String(place).trim() : "";
  const when = [day, where].filter(Boolean).join(" · ");
  const open = envelope ? "Ouvrez l’enveloppe" : "Ouvrez l’invitation";
  const act = cancelled ? "" : tickets ? `${open} et réservez vos billets`
    : kind === "hommage" ? "Le programme et les informations sur la carte"
    : `${open}${rsvp ? " et confirmez votre présence" : ""}`;
  const description = cancelled ? ["Événement annulé", when].filter(Boolean).join(" · ")
    : [when ? `${when}.` : null, `${act}.`].filter(Boolean).join(" ");
  return { title: head, description, day, place: where, act };
}
// The message itself, for WhatsApp (the owner: « a better WhatsApp sharing
// text »): the sentence in bold (*…*), the day, the place, what to do, the
// link — the preview is made from it. As Studio writes it (S.shareMessage).
const KIND_MARK = {
  mariage: "💍", dot: "💐", anniversaire: "🎂", bapteme: "🕊️", naissance: "👶", diplome: "🎓", gala: "🥂",
  inauguration: "🎀", concert: "🎶", culture: "🎭", conference: "🎤", retraite: "🎉", hommage: "🕊️",
};
export function shareMessage(o, link) {
  const w = shareWords(o), nb = " ";
  const lines = [`${KIND_MARK[o.kind] || "✨"} *${w.title}*${o.kind === "hommage" ? "" : `${nb}!`}`, ""];
  if (o.cancelled) lines.push("Événement annulé", "");
  if (w.day) lines.push(`📅 ${w.day}`);
  if (w.place) lines.push(`📍 ${w.place}`);
  if (w.day || w.place) lines.push("");
  lines.push(`💌 ${w.act || "L’invitation"}${nb}:`, link);
  return lines.join("\n");
}
// The guests can still answer on this card: the answers on, and in Studio
// (171) its « Je viendrai » block shown and not closed (its « closes » day
// passed on the event's own clock).
function canAnswer(data, studio) {
  if (data.rsvp_on === false) return false;
  if (!studio) return true;
  const b = data.doc.blocks.find((x) => x && x.type === "rsvp");
  if (!b || b.hidden) return false;
  const closes = b.props && typeof b.props.closes === "string" && /^\d{4}-\d{2}-\d{2}$/.test(b.props.closes) ? b.props.closes : null;
  const today = localParts(new Date().toISOString(), data.tz).date;
  return !(closes && today && today > closes);
}

function localParts(iso, tz) {
  const none = { date: null, time: null };
  if (!iso) return none;
  const t = new Date(iso);
  if (Number.isNaN(t.getTime())) return none;
  const pad = (n) => String(n).padStart(2, "0");
  const offset = /^([+-])(\d\d):(\d\d)$/.exec(String(tz || ""));
  if (offset) {
    const minutes = (offset[1] === "-" ? -1 : 1) * (Number(offset[2]) * 60 + Number(offset[3]));
    const l = new Date(t.getTime() + minutes * 60000);
    return {
      date: `${l.getUTCFullYear()}-${pad(l.getUTCMonth() + 1)}-${pad(l.getUTCDate())}`,
      time: `${pad(l.getUTCHours())}:${pad(l.getUTCMinutes())}`,
    };
  }
  for (const zone of [tz, "Africa/Ouagadougou"]) {
    if (!zone) continue;
    try {
      const parts = new Intl.DateTimeFormat("en-CA", {
        timeZone: zone, year: "numeric", month: "2-digit", day: "2-digit",
        hour: "2-digit", minute: "2-digit", hourCycle: "h23",
      }).formatToParts(t);
      const p = Object.fromEntries(parts.filter((x) => x.type !== "literal").map((x) => [x.type, x.value]));
      return { date: `${p.year}-${p.month}-${p.day}`, time: `${p.hour}:${p.minute}` };
    } catch (_) {
      // An unknown zone: the next.
    }
  }
  return none;
}

// /e/<slug> — the card page with the event in it (152). Never cached:
// a preview link is private, and the organiser's change shows at once.
// With « modifier » (the edit token, 154) the page is the organiser's
// editor: the server says « editor », the page shows its bar, saves to
// the server and uploads its pictures through the uploads Worker.
// /e/<slug>/message — the message an organiser sends with the card's link
// (the owner: « a better WhatsApp sharing text »), asked by the app: the same
// sentences as the link's preview, in the card's own French whatever the
// phone's language (it is for the guests), the link at the end. Plain text,
// never cached; the same gate as the card (event_public).
export async function messagePage(env, slug, preview) {
  const none = () => new Response("Introuvable.", { status: 404, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" } });
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return none();
  let data = null;
  try {
    data = await rpcFresh(env, "event_public", { p_slug: slug, p_preview: preview || "", p_edit: "" });
  } catch (_) {
    data = null;
  }
  if (!data || typeof data !== "object" || !data.title) return none();
  try {
    const offer = await rpcFresh(env, "event_ticket_offer", { p_slug: slug, p_preview: preview || "" });
    data.tickets = !!(offer && offer.on === true);
  } catch (_) {
    data.tickets = false;
  }
  const studio = hasDoc(data), when = localParts(data.starts_at, data.tz);
  const link = `${SITE}/e/${encodeURIComponent(slug)}` + (data.published !== true && preview ? `?apercu=${encodeURIComponent(preview)}` : "");
  const text = shareMessage({
    kind: data.kind, title: data.title, date: when.date, time: when.time, place: data.place,
    cancelled: data.cancelled === true, rsvp: canAnswer(data, studio), tickets: data.tickets === true,
    envelope: studio && !!data.doc.theme && data.doc.theme.intro === "enveloppe",
  }, link);
  return new Response(text, { status: 200, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" } });
}

export async function eventPage(request, env, slug, preview, edit, ctx) {
  const gone = () => notFoundPage("Cette carte n’est pas ouverte",
    "Elle n’existe pas, n’est pas encore publiée, ou son lien est incomplet. Demandez le lien à l’organisateur.");
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return gone();
  let data = null;
  try {
    data = await rpcFresh(env, "event_public", { p_slug: slug, p_preview: preview || "", p_edit: edit || "" });
  } catch (_) {
    data = null;
  }
  if (!data || typeof data !== "object" || !data.title) return gone();
  // A card that sells tickets (161) shows « Réserver mes billets » instead
  // of its answer form.
  try {
    const offer = await rpcFresh(env, "event_ticket_offer", { p_slug: slug, p_preview: preview || "" });
    data.tickets = !!(offer && offer.on === true);
  } catch (_) {
    data.tickets = false;
  }
  const editor = data.editor === true && !!edit;
  // A card made in Studio (171): its organiser edits it there — the old
  // editor would change words the guests no longer see. Since 171d (the
  // owner's go) a classic card's organiser is sent to Studio too, before
  // its first save: Studio reads the card as it is, and the guests see
  // nothing new until « Enregistrer ». An animated card goes there too once
  // Studio draws its living pictures (173: event_public answers « pro »,
  // so the scenes and their Premium rule are live); before, it keeps its own
  // editor — saved in Studio it would have lost its motion. « studio=lire »
  // is Studio reading the card it is made from (the converter's frame).
  const reading = new URL(request.url).searchParams.get("studio") === "lire";
  // The card shown inside Marakaj (177): the street's event page and
  // Studio's own picture of the card — not a guest opening it.
  const framed = new URL(request.url).searchParams.get("vitrine") === "1";
  if (editor && !reading && (hasDoc(data) || ("doc" in data && (!isAnimatedCard(data) || "pro" in data)))) {
    return new Response(null, {
      status: 302,
      headers: { Location: studioHref(slug, edit, preview), "Cache-Control": "no-store" },
    });
  }
  const page = await cardPage(request, env, { slug, data, preview, edit: editor ? edit : null, editor, demo: false, classic: reading });
  // A guest's opening, counted (173): once a day per browser (a cookie for
  // this card until midnight), never the organiser, Studio's frame or a
  // robot (WhatsApp's or Facebook's link preview, a crawler).
  const seen = `mkv_${slug.replace(/-/g, "_").slice(0, 60)}`;
  if (!editor && !reading && !framed && page.status === 200 && data.published === true && !isRobot(request) &&
      !(request.headers.get("Cookie") || "").split(/;\s*/).some((c) => c.startsWith(`${seen}=`))) {
    const counted = countEvent(env, slug, "view");
    if (ctx && typeof ctx.waitUntil === "function") ctx.waitUntil(counted); else await counted;
    const headers = new Headers(page.headers);
    const left = 86400 - (Math.floor(Date.now() / 1000) % 86400);
    headers.append("Set-Cookie", `${seen}=1; Max-Age=${left}; Path=/e/${slug}; Secure; HttpOnly; SameSite=Lax`);
    return new Response(page.body, { status: page.status, headers });
  }
  return page;
}

// Android's list (173c): the Play app's signing key (Play Console › App
// integrity › App signing key certificate, SHA-256).
export const ANDROID_APP_LINKS = [{
  relation: ["delegate_permission/common.handle_all_urls"],
  target: {
    namespace: "android_app",
    package_name: "bf.kaj.app",
    sha256_cert_fingerprints: ["5C:29:33:1F:CE:64:5C:D0:BA:3F:B7:EA:72:30:6C:A4:63:1B:FE:93:FD:43:22:32:39:8F:46:3D:04:77:D1:AA"],
  },
}];

// Apple’s list (173c): the app (team 9K236BL7SX, bf.kaj.app) and the
// paths it opens — the cards (/e/…) stay web pages, for every guest.
export const APPLE_APP_LINKS = {
  applinks: {
    details: [{
      appIDs: ["9K236BL7SX.bf.kaj.app"],
      components: [
        { "/": "/achat-billets/*", comment: "buying tickets (172)" },
        { "/": "/billets", comment: "my tickets" },
        { "/": "/billets/*", comment: "one request of my tickets" },
        { "/": "/presence/*", comment: "confirming one's presence (183)" },
      ],
    }],
  },
};

// Link previews and crawlers: not people opening the card.
const ROBOT = /bot|crawl|spider|slurp|facebookexternalhit|facebookcatalog|whatsapp|telegram|discord|skype|preview|headless|lighthouse|curl|wget|python|okhttp/i;
function isRobot(request) {
  const ua = request.headers.get("User-Agent") || "";
  return !ua || ROBOT.test(ua);
}

// event_count (173): a POST (it writes); a database without it, nothing.
async function countEvent(env, slug, what) {
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return;
  try {
    await fetch(`${env.SUPABASE_URL.replace(/\/$/, "")}/rest/v1/rpc/event_count`, {
      method: "POST",
      headers: {
        apikey: env.SUPABASE_PUBLISHABLE_KEY,
        Authorization: `Bearer ${env.SUPABASE_PUBLISHABLE_KEY}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ p_slug: slug, p_what: what }),
    });
  } catch (_) {
    // a count lost is no page lost
  }
}

// An animated card (anime_<layout>, or the animated family).
function isAnimatedCard(data) {
  return data.family === "anime" || ANIMATED.test(String(data.card || ""));
}

// A card with a Studio document (171) — events.doc, as event_public gives it.
function hasDoc(data) {
  return !!(data && data.doc && typeof data.doc === "object" && Array.isArray(data.doc.blocks));
}

function studioHref(slug, edit, preview) {
  return `/e/${encodeURIComponent(slug)}/studio?modifier=${encodeURIComponent(edit)}` +
    (preview ? `&apercu=${encodeURIComponent(preview)}` : "");
}

// /e/<slug>/studio?modifier=<edit token> — Studio (171): the card as a
// document the organiser writes, adds to, moves and styles, saved with the
// edit token (event_doc_save). The first time, the editor reads the card as
// it is (the converter) and nothing changes for the guests until « Enregistrer ».
// Before migration 171 is live (event_public without « doc »), a page that
// says so and leads back to the card's editor: nothing breaks.
export async function studioPage(request, env, slug, preview, edit) {
  const plain = (status, title, text, href, label) => new Response(
    `<!doctype html><html lang="fr"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">` +
    `<title>${escapeHtml(title)} · Marakaj</title><link rel="stylesheet" href="/cartes/studio/editor.css"></head>` +
    `<body class="ed-body"><main class="ed-plain"><h1>${escapeHtml(title)}</h1><p>${escapeHtml(text)}</p>` +
    (href ? `<a href="${escapeHtml(href)}">${escapeHtml(label)}</a>` : "") + `</main></body></html>`,
    { status, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } },
  );
  const refused = () => plain(404, "Ce lien ne s’ouvre pas", "Ouvrez Studio depuis Marakaj : Événements, la carte, « Modifier la carte ».");
  if (!edit || !env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return refused();
  let data = null;
  try {
    data = await rpcFresh(env, "event_public", { p_slug: slug, p_preview: preview || "", p_edit: edit });
  } catch (_) {
    data = null;
  }
  if (!data || typeof data !== "object" || !data.title || data.editor !== true) return refused();
  const back = `/e/${encodeURIComponent(slug)}?modifier=${encodeURIComponent(edit)}` + (preview ? `&apercu=${encodeURIComponent(preview)}` : "");
  if (!("doc" in data)) {
    return plain(200, "Studio arrive bientôt", "Votre carte se modifie encore avec l’éditeur que vous connaissez : rien n’est perdu.", back, "Modifier ma carte");
  }
  try {
    const offer = await rpcFresh(env, "event_ticket_offer", { p_slug: slug, p_preview: preview || "" });
    data.tickets = !!(offer && offer.on === true);
  } catch (_) {
    data.tickets = false;
  }
  // the card's own picture (177): Studio draws one when it has none
  let hasPreview = null;
  try {
    const r = await fetch(rpcUrl(env, "event_preview_of", { p_slug: slug, p_edit: edit }), {
      method: "GET",
      headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${env.SUPABASE_PUBLISHABLE_KEY}` },
      cache: "no-store",
    });
    if (r.ok) {
      const key = await r.json();
      hasPreview = typeof key === "string" && key.length > 0;
    }
  } catch (_) {
    hasPreview = null;
  }
  let hasOg = null;
  try {
    const r = await fetch(rpcUrl(env, "event_og_of", { p_slug: slug, p_edit: edit }), {
      method: "GET",
      headers: { apikey: env.SUPABASE_PUBLISHABLE_KEY, Authorization: `Bearer ${env.SUPABASE_PUBLISHABLE_KEY}` },
      cache: "no-store",
    });
    if (r.ok) {
      const key = await r.json();
      hasOg = typeof key === "string" && key.length > 0;
    }
  } catch (_) {
    hasOg = null;
  }
  const page = await assetPage(env, request, "/cartes/studio/editor.html");
  if (!page.ok) return refused();
  const when = localParts(data.starts_at, data.tz);
  const boot = {
    slug: data.slug,
    kind: data.kind,
    card: data.card,
    family: data.family === "anime" || ANIMATED.test(String(data.card || "")) ? "anime" : "classique",
    title: data.title,
    starts_at: data.starts_at || null,
    tz: data.tz || null,
    date: when.date,
    time: when.time,
    place: data.place || null,
    content: data.content && typeof data.content === "object" ? data.content : {},
    doc: hasDoc(data) ? data.doc : null,
    doc_saved_at: data.doc_saved_at || null,
    rsvp_on: data.rsvp_on !== false,
    album_on: data.album_on !== false,
    tickets: data.tickets === true,
    // « Confirmer ma présence » (183): where the card's button goes
    presence: presenceHref(data.slug || slug, preview),
    published: data.published === true,
    org_name: data.org_name || "",
    preview: preview || null,
    editor: true,
    edit,
    // Premium open to this business (173): true, false, or null before 173
    pro: data.pro === true ? true : data.pro === false ? false : null,
    // the card's own picture for the street (177): true, false, or null before 177
    has_preview: hasPreview,
    // its wide picture for a shared link (180): true, false, or null before 180
    has_og: hasOg,
    uploads: env.UPLOADS_URL ? env.UPLOADS_URL.replace(/\/$/, "") : null,
    api: { url: env.SUPABASE_URL || null, key: env.SUPABASE_PUBLISHABLE_KEY || null },
  };
  const rewritten = new HTMLRewriter()
    .on("title", { element(e) { e.setInnerContent(`Studio · ${data.title}`); } })
    .on("head", {
      element(e) {
        e.prepend(`<base href="/cartes/studio/">`, { html: true });
        e.append(`<script>window.CARTE=${jsonForScript(boot)}</script>`, { html: true });
      },
    })
    .transform(page);
  const headers = new Headers(rewritten.headers);
  headers.set("Cache-Control", "no-store");
  headers.set("Content-Type", "text/html; charset=utf-8");
  return new Response(rewritten.body, { status: 200, headers });
}

// /e/<slug>/invite/<id> — a guest's pass (158): their name, how many they
// come with, the event, the day, the place, and whether they have
// arrived — read by event_pass with the answer's id as the key. Shown to
// whoever holds the QR: the guest at the door, the organiser who scans
// it. Never cached.
export async function passPage(env, slug, id) {
  const gone = (text) => notFoundPage(text, "Demandez le lien à l’organisateur.");
  // The id is an answer's uuid; anything else is no pass, asked of nobody.
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id)) return gone("Cette carte d'invité n'existe pas.");
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return gone("Cette carte d'invité n'est pas disponible.");
  let p = null;
  try {
    p = await rpcFresh(env, "event_pass", { p_slug: slug, p_id: id });
  } catch (_) {
    p = null;
  }
  if (!p || typeof p !== "object" || !p.name) return gone("Cette carte d'invité n'existe pas.");
  const tz = typeof p.tz === "string" && p.tz.includes("/") ? p.tz : "Africa/Ouagadougou";
  let arrived = "";
  if (p.arrived_at) {
    try {
      arrived = `Arrivé·e à ${new Date(p.arrived_at).toLocaleTimeString("fr-FR", { hour: "2-digit", minute: "2-digit", timeZone: tz })}`;
    } catch (_) {
      arrived = "Arrivé·e";
    }
  }
  const people = Number(p.people) || 1;
  const status = p.answer === "non" ? "Ne vient pas" : p.answer === "mot" ? "A laissé un mot" : people > 1 ? `Vient · ${people} personnes` : "Vient";
  const line = (s) => (s ? `<p>${escapeHtml(String(s))}</p>` : "");
  const html = `<!doctype html><html lang="fr"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">` +
    `<title>Carte d'invité · ${escapeHtml(String(p.title || ""))}</title>` +
    `<style>${NO_SELECT_CSS}body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#f4efe6;color:#1a140c;font-family:Georgia,"Times New Roman",serif}` +
    `main{max-width:420px;margin:24px;padding:28px 24px;background:#fff;border-radius:20px;box-shadow:0 20px 60px -30px rgba(0,0,0,.4);text-align:center}` +
    `.eye{font:600 11px system-ui,sans-serif;letter-spacing:.2em;text-transform:uppercase;color:#8a6d3b}h1{font-size:30px;margin:10px 0 4px;font-weight:500}` +
    `.st{display:inline-block;margin:8px 0 18px;padding:6px 14px;border-radius:999px;background:${p.answer === "non" ? "#efe4e4" : "#e6f1e8"};font:600 13px system-ui,sans-serif}` +
    `p{margin:4px 0;font-size:16px}.ev{margin-top:16px;padding-top:16px;border-top:1px solid #eee}.ev b{display:block;font-size:20px;font-weight:500}` +
    `.ar{margin-top:16px;padding:10px;border-radius:12px;background:#e6f1e8;font:600 14px system-ui,sans-serif}` +
    `footer{margin-top:18px;font:12px system-ui,sans-serif;color:#8a7d6b}</style></head><body><main>` +
    `<div class="eye">Carte d'invité</div><h1>${escapeHtml(String(p.name))}</h1><div class="st">${escapeHtml(status)}</div>` +
    `<div class="ev"><b>${escapeHtml(String(p.title || ""))}</b>${line(p.date_fr)}${line(p.place)}${p.org_name ? line(`Une invitation de ${p.org_name}`) : ""}</div>` +
    (arrived ? `<div class="ar">${escapeHtml(arrived)}</div>` : "") +
    `<footer>Marakaj</footer></main></body></html>`;
  return new Response(html, { headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } });
}

// ------------------------------------------------------------------ 161
// The ticket pages: plain pages, the same on every phone, never cached.
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PAY_KIND = { orange: "Orange Money", moov: "Moov Money", wave: "Wave", autre: "Autre" };

function ticketShell(title, body, script) {
  return `<!doctype html><html lang="fr"><head><meta charset="utf-8">` +
    `<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">` +
    `<title>${escapeHtml(title)}</title><style>${NO_SELECT_CSS}` +
    `*{box-sizing:border-box}body{margin:0;background:#f4efe6;color:#1a140c;font:16px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}` +
    `main{max-width:560px;margin:0 auto;padding:24px 16px 48px}` +
    `.card{background:#fff;border-radius:20px;padding:22px 20px;box-shadow:0 20px 60px -30px rgba(0,0,0,.35);margin-bottom:16px}` +
    `.eye{font-size:11px;font-weight:600;letter-spacing:.2em;text-transform:uppercase;color:#8a6d3b}` +
    `h1{font:500 28px/1.15 Georgia,"Times New Roman",serif;margin:8px 0 6px}h2{font:600 17px/1.3 system-ui,sans-serif;margin:0 0 10px}` +
    `.muted{color:#6f6556;font-size:14px}.row{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:12px 0;border-top:1px solid #eee}` +
    `.row:first-of-type{border-top:0}.price{font-weight:700;white-space:nowrap}` +
    `.qty{display:flex;align-items:center;gap:8px}.qty button{width:36px;height:36px;border-radius:50%;border:1px solid #d9d1c3;background:#fff;font-size:18px;cursor:pointer}` +
    `.qty b{min-width:22px;text-align:center}label{display:block;font-size:13px;font-weight:600;margin:14px 0 6px}` +
    `input{width:100%;font:inherit;padding:12px 14px;border:1px solid #d9d1c3;border-radius:12px;background:#fff}` +
    `.btn{display:block;width:100%;text-align:center;padding:15px 18px;border:0;border-radius:999px;background:#1a140c;color:#fff;font:600 15px system-ui,sans-serif;text-decoration:none;cursor:pointer;margin-top:14px}` +
    `.btn.ghost{background:#fff;color:#1a140c;border:1px solid #1a140c}.btn.wa{background:#1f8f4e}.btn:disabled{opacity:.5}` +
    `.pay{padding:12px 14px;border-radius:14px;background:#f7f2ea;margin:8px 0}.pay b{display:block}` +
    `.big{font:700 22px/1.2 system-ui,sans-serif}.ref{font:700 20px ui-monospace,Menlo,monospace;letter-spacing:.08em}` +
    `.tag{display:inline-block;padding:5px 12px;border-radius:999px;font-size:13px;font-weight:600;background:#efe7d6}` +
    `.ok{background:#e6f1e8;color:#1d5b33}.no{background:#f4e1e1;color:#7a2424}` +
    `.qr{width:220px;height:220px;margin:12px auto}.qr svg{width:100%;height:100%}.ticket{text-align:center;padding:18px 0;border-top:1px dashed #d9d1c3}` +
    `.err{color:#8a1f1f;font-size:14px;margin-top:10px;min-height:1em}.note{font-size:12px;color:#8a7d6b;margin-top:18px;text-align:center}` +
    `.cp{display:inline-flex;align-items:center;min-height:36px;margin-top:8px;padding:0 14px;border:1px solid #d9d1c3;border-radius:999px;background:#fff;color:#1a140c;font:600 13px system-ui,sans-serif;cursor:pointer}` +
    `.pay .cp{display:flex}` +
    `</style></head><body><main>${body}<p class="note">Le paiement se fait directement à l’organisateur. Marakaj n’encaisse rien.</p></main>` +
    (script ? `<script>${script}</script>` : "") + `</body></html>`;
}

function ticketResponse(html, status = 200) {
  return new Response(html, { status, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } });
}

function moneyText(n, currency) {
  const v = Math.round(Number(n) || 0).toString().replace(/\B(?=(\d{3})+(?!\d))/g, "\u202f");
  return `${v} ${currency === "XOF" || currency === "XAF" || !currency ? "FCFA" : currency}`;
}

// A number where to pay (178: stored with its country, « +22670000001 »):
// read in pairs after its code, « +226 70 00 00 01 »; copied without the
// code, as a mobile-money transfer is typed. A number typed before, as it was.
function dialOf(digits) {
  if (/^(1|7)/.test(digits)) return digits.slice(0, 1);
  if (/^(2[0-7]|3[0-469]|4[0-9]|5[1-8]|6[0-6]|8[1-46]|9[0-58])/.test(digits) && !/^2[1-9]/.test(digits)) return digits.slice(0, 2);
  return digits.slice(0, 3);
}
export function phoneText(raw) {
  const s = String(raw || "").trim();
  if (!s.startsWith("+")) return s;
  const digits = s.replace(/\D/g, "");
  const dial = dialOf(digits), rest = digits.slice(dial.length);
  return [`+${dial}`, ...(rest.match(/.{1,2}/g) || [])].join(" ");
}
export function phoneLocal(raw) {
  const s = String(raw || "").trim();
  if (!s.startsWith("+")) return s;
  const digits = s.replace(/\D/g, "");
  return digits.slice(dialOf(digits).length);
}

function waDigits(raw) {
  let d = String(raw || "").replace(/\D/g, "");
  if (d.startsWith("00")) d = d.slice(2);
  if (d.length === 8) d = `226${d}`;
  return /^\d{10,15}$/.test(d) ? d : null;
}

function jsonForScript(value) {
  return JSON.stringify(value).replace(/</g, "\\u003c").replace(/[\u2028\u2029]/g, "");
}

// /e/<slug>/billets — the event's tickets and prices, and the way to buy
// them: since 172 a buyer signs in to Marakaj (the owner: « every person
// buying a ticket should create an account »), so the tickets wait on their
// home, their QR codes open with no signal, and each ticket bears its own
// person's name. The purchase itself is the app's /achat-billets/<slug>.
export function buyHref(slug, preview) {
  return `/achat-billets/${encodeURIComponent(slug)}` + (preview ? `?apercu=${encodeURIComponent(preview)}` : "");
}
// « Confirmer ma présence » (183): the card's one button for its guests —
// the app's /presence/<slug> (signed in, then straight to the
// confirmation), served as the app's page like /achat-billets.
export function presenceHref(slug, preview) {
  return `/presence/${encodeURIComponent(slug)}` + (preview ? `?apercu=${encodeURIComponent(preview)}` : "");
}
export async function ticketsPage(env, slug, preview) {
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return ticketResponse(ticketShell("Billets", `<div class="card"><h2>La billetterie n’est pas disponible.</h2></div>`), 404);
  let o = null;
  try { o = await rpcFresh(env, "event_ticket_offer", { p_slug: slug, p_preview: preview || "" }); } catch (_) { o = null; }
  if (!o || o.on !== true) return ticketResponse(ticketShell("Billets", `<div class="card"><h2>Cet événement ne vend pas de billets.</h2></div>`), 404);
  const types = Array.isArray(o.types) ? o.types : [];
  const rows = types.map((t) => {
    const out = t.left === 0;
    return `<div class="row"><div><b>${escapeHtml(t.name)}</b>` +
      `${t.left == null || out ? "" : t.left <= 20 ? `<div class="muted">Plus que ${t.left} place${t.left > 1 ? "s" : ""}</div>` : ""}</div>` +
      (out ? `<span class="tag no">Complet</span>` : `<span class="price">${escapeHtml(moneyText(t.price, o.currency))}</span>`) + `</div>`;
  }).join("");
  const body =
    `<div class="card"><div class="eye">Billetterie</div><h1>${escapeHtml(o.title || "")}</h1>` +
    `<div class="muted">${escapeHtml([o.date_fr, o.place].filter(Boolean).join(" · "))}</div>` +
    (o.org_name ? `<div class="muted">Organisé par ${escapeHtml(o.org_name)}</div>` : "") + `</div>` +
    (o.open === false
      ? `<div class="card"><h2>La vente des billets est terminée.</h2></div>`
      : `<div class="card"><h2>Les billets</h2>${rows || `<p class="muted">Aucun billet en vente pour le moment.</p>`}` +
        (rows ? `<a class="btn" id="go" href="${escapeHtml(buyHref(slug, preview))}">Acheter mes billets avec Marakaj</a>` +
          `<p class="muted">Un compte Marakaj gratuit suffit : vos billets s’affichent en haut de votre accueil et leurs QR codes s’ouvrent même sans connexion. ` +
          `Un nom par billet : chaque personne a le sien.</p>` +
          `<p class="muted">Vos places sont gardées ${o.hold_hours} heures, le temps de payer l’organisateur.</p>` : "") + `</div>`);
  return ticketResponse(ticketShell(`Billets · ${o.title || ""}`, body, ""));
}

// /e/<slug>/billets/<id> — the buyer's request: where to pay and the
// reference while it waits, the tickets once the organiser has validated.
export async function ticketStatusPage(env, slug, id) {
  const missing = () => ticketResponse(ticketShell("Billets", `<div class="card"><h2>Cette demande de billets n’existe pas.</h2></div>`), 404);
  if (!UUID.test(id)) return missing();
  if (!env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return missing();
  let r = null;
  try { r = await rpcFresh(env, "event_ticket_status", { p_id: id }); } catch (_) { r = null; }
  if (!r || !r.id || r.slug !== slug) return missing();
  const lines = (r.lines || []).map((l) => `${l.qty} × ${escapeHtml(l.name)}`).join(" · ");
  const head = `<div class="card"><div class="eye">Vos billets</div><h1>${escapeHtml(r.title || "")}</h1>` +
    `<div class="muted">${escapeHtml([r.date_fr, r.place].filter(Boolean).join(" · "))}</div>` +
    `<div style="margin-top:12px">${escapeHtml(r.name)} · ${lines} · <b>${escapeHtml(moneyText(r.total, r.currency))}</b></div></div>`;
  const orgWa = waDigits(r.pay_whatsapp);
  let body = head;
  if (r.status === "pending") {
    // A number and the reference are copied with a button: since 171d no
    // word of the page is chosen by a long press.
    const copy = (v, label) => (v ? `<button type="button" class="cp" data-cp="${escapeHtml(String(v))}">${label}</button>` : "");
    const pays = (r.pay_methods || []).map((p) => `<div class="pay"><b>${escapeHtml(PAY_KIND[p.kind] || p.kind || "")}</b>` +
      `${escapeHtml(phoneText(p.number))}${p.name ? ` · ${escapeHtml(p.name)}` : ""}${copy(phoneLocal(p.number), "Copier le numéro")}</div>`).join("");
    const waText = `Bonjour, j’ai demandé des billets pour « ${r.title} » : référence ${r.ref}, ${moneyText(r.total, r.currency)}.${r.txn_ref ? ` Transaction : ${r.txn_ref}.` : ""}`;
    const until = new Date(r.hold_until);
    body += `<div class="card"><span class="tag">En attente du paiement</span>` +
      `<h2 style="margin-top:14px">Payez ${escapeHtml(moneyText(r.total, r.currency))} à l’organisateur</h2>${pays || `<p class="muted">L’organisateur vous indiquera où payer.</p>`}` +
      `<p>En indiquant la référence :</p><div class="ref">${escapeHtml(r.ref)}</div>${copy(r.ref, "Copier la référence")}` +
      `<p class="muted">Vos places sont gardées jusqu’au ${escapeHtml(until.toLocaleString("fr-FR", { day: "numeric", month: "long", hour: "2-digit", minute: "2-digit", timeZone: "Africa/Ouagadougou" }))}. Une fois le paiement vu par l’organisateur, vos billets apparaissent ici.</p>` +
      (orgWa ? `<a class="btn wa" href="https://wa.me/${orgWa}?text=${encodeURIComponent(waText)}" target="_blank" rel="noopener">Écrire à l’organisateur sur WhatsApp</a>` : "") +
      `<form id="tx" novalidate><label for="t">Votre numéro de transaction</label><input id="t" maxlength="40" value="${escapeHtml(r.txn_ref || "")}" placeholder="Celui du SMS de paiement">` +
      `<button class="btn ghost" type="submit">Envoyer le numéro</button><div class="err" id="err" role="status"></div></form>` +
      `<a class="btn ghost" href="">Actualiser</a></div>`;
  } else if (r.status === "paid") {
    body += `<div class="card"><span class="tag ok">Payé · ${(r.tickets || []).length} billet${(r.tickets || []).length > 1 ? "s" : ""}</span>` +
      (r.tickets || []).map((k, i) => `<div class="ticket"><div class="eye">Billet ${i + 1} · ${escapeHtml(k.type)}</div>` +
        `<div class="qr" data-qr="${SITE}/e/${encodeURIComponent(slug)}/billet/${escapeHtml(k.id)}"></div>` +
        `<b>${escapeHtml(k.holder)}</b><div class="muted">${k.status === "used" ? "Déjà utilisé" : k.status === "void" ? "Annulé" : "Valable une fois, à présenter à l’entrée"}</div></div>`).join("") +
      `<a class="btn" href="/billets/${escapeHtml(r.id)}">Garder mes billets dans Marakaj</a>` +
      `<p class="muted" style="text-align:center">Gardés sur votre téléphone, ils s’ouvrent même sans connexion — sans compte. Une capture d’écran suffit aussi.</p></div>`;
  } else {
    const word = r.status === "refused" ? "Demande refusée par l’organisateur." : r.status === "refunded" ? "Billets remboursés." : "Demande expirée : le paiement n’a pas été vu à temps.";
    body += `<div class="card"><span class="tag no">${escapeHtml(word)}</span>` +
      (orgWa ? `<a class="btn wa" href="https://wa.me/${orgWa}?text=${encodeURIComponent(`Bonjour, au sujet de ma demande ${r.ref} pour « ${r.title} ».`)}" target="_blank" rel="noopener">Écrire à l’organisateur</a>` : "") +
      `<a class="btn ghost" href="/e/${encodeURIComponent(slug)}/billets">Faire une nouvelle demande</a></div>`;
  }
  const boot = { id: r.id, slug, api: { url: env.SUPABASE_URL, key: env.SUPABASE_PUBLISHABLE_KEY } };
  const script = `var B=${jsonForScript(boot)};` + `
try{var s=JSON.parse(localStorage.getItem('mk-billets')||'[]');if(!s.some(function(x){return x.id===B.id;})){s.push({slug:B.slug,id:B.id});localStorage.setItem('mk-billets',JSON.stringify(s.slice(-20)));}}catch(e){}
document.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('[data-cp]');if(!b)return;var v=b.getAttribute('data-cp'),was=b.textContent;
function done(ok){b.textContent=ok?'Copié':'Copiez-le à la main';setTimeout(function(){b.textContent=was;},1600);}
function old(){try{var t=document.createElement('textarea');t.value=v;t.setAttribute('readonly','');t.style.position='fixed';t.style.opacity='0';document.body.appendChild(t);t.select();var ok=document.execCommand('copy');t.remove();done(ok);}catch(x){done(false);}}
if(navigator.clipboard&&navigator.clipboard.writeText)navigator.clipboard.writeText(v).then(function(){done(true);},old);else old();});
(function(){var boxes=document.querySelectorAll('[data-qr]');if(boxes.length){var s=document.createElement('script');s.src='https://cdnjs.cloudflare.com/ajax/libs/qrcode-generator/1.4.4/qrcode.min.js';
s.onload=function(){Array.prototype.forEach.call(boxes,function(b){try{var q=qrcode(0,'M');q.addData(b.dataset.qr);q.make();b.innerHTML=q.createSvgTag({cellSize:4,margin:0,scalable:true});}catch(e){b.textContent='QR';}});};document.head.appendChild(s);}
var f=document.getElementById('tx');if(!f)return;f.onsubmit=function(e){e.preventDefault();var err=document.getElementById('err'),t=document.getElementById('t').value.trim();if(!t){err.textContent='Le numéro du SMS de paiement.';return;}
fetch(B.api.url.replace(/\\/+$/,'')+'/rest/v1/rpc/event_ticket_txn',{method:'POST',headers:{'Content-Type':'application/json',apikey:B.api.key,Authorization:'Bearer '+B.api.key},body:JSON.stringify({p_id:B.id,p_txn:t})})
.then(function(r){err.textContent=r.ok?'Numéro envoyé à l’organisateur.':'Le numéro n’est pas passé.';},function(){err.textContent='Pas de réseau : réessayez.';});};})();`;
  return ticketResponse(ticketShell(`Billets · ${r.title || ""}`, body, script));
}

// /e/<slug>/billet/<id> — one ticket, as its QR opens it for whoever holds
// it: whose, which, still valid or used. The door's app checks it for real.
export async function ticketPage(env, slug, id) {
  const missing = () => ticketResponse(ticketShell("Billet", `<div class="card"><h2>Ce billet n’existe pas.</h2></div>`), 404);
  if (!UUID.test(id) || !env.SUPABASE_URL || !env.SUPABASE_PUBLISHABLE_KEY) return missing();
  let k = null;
  try { k = await rpcFresh(env, "event_ticket_view", { p_slug: slug, p_id: id }); } catch (_) { k = null; }
  if (!k || !k.id) return missing();
  const state = k.status === "used" ? `<span class="tag no">Déjà utilisé</span>` : k.status === "void" ? `<span class="tag no">Annulé</span>` : `<span class="tag ok">Valable</span>`;
  const body = `<div class="card" style="text-align:center"><div class="eye">Billet · ${escapeHtml(k.type)}</div><h1>${escapeHtml(k.holder)}</h1>${state}` +
    `<p><b>${escapeHtml(k.title || "")}</b><br><span class="muted">${escapeHtml([k.date_fr, k.place].filter(Boolean).join(" · "))}</span></p>` +
    `<p class="muted">Référence ${escapeHtml(k.ref)}</p></div>`;
  return ticketResponse(ticketShell(`Billet · ${k.title || ""}`, body));
}

// The sample words of a design shown as a card (155c), by the kind of
// event it was drawn for.
const DEMO_KIND = {
  anniv: "anniversaire", bapteme: "bapteme", naissance: "naissance", diplome: "diplome",
  gala: "gala", dot: "dot", hommage: "hommage",
};
const DEMO_TITLE = {
  mariage: "Inès & Thomas", anniversaire: "Les 30 ans de Rokia", bapteme: "Noé", naissance: "Imani",
  diplome: "Promotion 2027", gala: "Gala des Anciens", dot: "Awa & Moussa", hommage: "Papa Jo",
};

// /modele/<key> — a design as the guests would see it, with sample words:
// the answers stay on the phone (demo), the album is away, nothing is
// saved. Cached: the same for everyone.
export async function demoPage(request, env, key) {
  const animated = ANIMATED.test(key);
  if (!animated && !EVENT_CARDS.has(key)) {
    return notFoundPage("Ce modèle n’existe pas", "Choisissez un modèle dans l’app, onglet Cartes.");
  }
  const kind = DEMO_KIND[key] || "mariage";
  const starts = new Date(Date.now() + 45 * 864e5);
  starts.setUTCHours(15, 0, 0, 0);
  const data = {
    slug: `modele-${key}`,
    kind,
    card: key,
    family: animated ? "anime" : "classique",
    premium: /_p$/.test(key),
    title: DEMO_TITLE[kind] || DEMO_TITLE.mariage,
    starts_at: starts.toISOString(),
    tz: "Africa/Ouagadougou",
    place: "Villa Serena, Ouagadougou",
    content: {},
    rsvp_on: true,
    album_on: false,
    published: false,
    org_name: "",
  };
  return cardPage(request, env, { slug: data.slug, data, preview: null, edit: null, editor: false, demo: true });
}

// The card's page, the event written in: /e/<slug> (152) and the designs'
// samples (/modele/<key>, 155c) share it.
async function cardPage(request, env, { slug, data, preview, edit, editor, demo, classic = false }) {
  const gone = () => notFoundPage("Cette carte n’est pas ouverte",
    "Elle n’existe pas, n’est pas encore publiée, ou son lien est incomplet. Demandez le lien à l’organisateur.");
  // Two families of design (153): the twelve cards under /cartes, each its
  // own page; the animated layouts, one page under /evenements that draws
  // the layout the event names (window.CARTE.lay). A card made in Studio
  // (171) is its own page: /cartes/studio/card.html draws its document.
  const animated = data.family === "anime" || ANIMATED.test(String(data.card || ""));
  const card = animated
    ? (ANIMATED.test(String(data.card || "")) ? String(data.card) : "anime_lettre")
    : (EVENT_CARDS.has(data.card) ? data.card : "come");
  const studio = !demo && !classic && hasDoc(data);
  const base = studio ? "/cartes/studio/" : animated ? "/evenements/" : "/cartes/";
  const page = await assetPage(env, request, studio ? "/cartes/studio/card.html" : animated ? "/evenements/index.html" : `/cartes/${card}.html`);
  if (!page.ok) return gone();

  // The day and hour on the organiser's clock (events.tz, 153): the
  // animated page composes its own date from them.
  const when = localParts(data.starts_at, data.tz);
  const boot = {
    slug: data.slug,
    kind: data.kind,
    card,
    family: animated ? "anime" : "classique",
    premium: data.premium === true,
    lay: animated ? card.slice("anime_".length) : null,
    title: data.title,
    starts_at: data.starts_at || null,
    tz: data.tz || null,
    date: when.date,
    time: when.time,
    place: data.place || null,
    content: data.content && typeof data.content === "object" ? data.content : {},
    rsvp_on: data.rsvp_on !== false,
    album_on: data.album_on !== false,
    tickets: data.tickets === true,
    // « Confirmer ma présence » (183): where the card's button goes
    presence: presenceHref(data.slug || slug, preview),
    // 185: the organiser cancelled the event — the page says so
    cancelled: data.cancelled === true,
    cancel_reason: data.cancelled === true && typeof data.cancel_reason === "string" ? data.cancel_reason : null,
    published: data.published === true,
    org_name: data.org_name || "",
    preview: preview || null,
    // The organiser's editor (154): the token it saves with, and where its
    // pictures go and come from.
    editor,
    edit: editor ? edit : null,
    uploads: env.UPLOADS_URL ? env.UPLOADS_URL.replace(/\/$/, "") : null,
    // A design's sample (155c): the page keeps the answers on the phone.
    demo,
    api: { url: env.SUPABASE_URL || null, key: env.SUPABASE_PUBLISHABLE_KEY || null },
    // Studio (171): the card's document, and whether the server keeps
    // documents at all (the old editors then offer « Studio »).
    doc: studio ? data.doc : null,
    studio: "doc" in data,
  };
  // Safe inside <script>: no « < » (so no « </script> »), no line separators.
  const json = JSON.stringify(boot).replace(/</g, "\\u003c").replace(/[\u2028\u2029]/g, "");
  const title = `${data.title} · Marakaj`;
  // A card's link: an invitation (« Vous êtes invités au mariage de … »,
  // « Samedi 19 décembre 2026 à 14 h · Ouagadougou. Ouvrez l’enveloppe et
  // confirmez votre présence. ») — never the business's name, which read as
  // the kind. 185: a cancelled event says it first. A design's sample keeps
  // its plain words: what the event is, when, where.
  const words = demo ? null : shareWords({
    kind: data.kind, title: data.title, date: when.date, time: when.time, place: data.place,
    cancelled: data.cancelled === true, rsvp: canAnswer(data, studio), tickets: data.tickets === true,
    envelope: studio && !!data.doc.theme && data.doc.theme.intro === "enveloppe",
  });
  const ogTitle = words ? clip(words.title, 120) : data.title;
  const description = words ? clip(words.description, 200) : clip([
    EVENT_KINDS[data.kind] || null,
    when.date ? dayInFrench(when.date, when.time) : null,
    data.place,
  ].filter(Boolean).join(" · ") || "Une invitation sur Marakaj", 160);

  // The picture a shared link shows: the card itself (180) — its wide
  // picture, else its own tall one (177) — else its first photo (173).
  let image = cardImage(env, studio ? data.doc : null, boot.content), wide = false;
  if (!demo && env.UPLOADS_URL) {
    try {
      const share = await rpcFresh(env, "event_share_image", { p_slug: slug, p_preview: preview || "" });
      if (share && typeof share.key === "string" && SHARE_KEY.test(share.key)) {
        // from this site's address (see shareImagePage), the key's name in
        // it so that a new picture is a new address for the apps' caches
        image = env.UPLOADS
          ? `${SITE}/e/${encodeURIComponent(slug)}/image.jpg?v=${share.key.slice(-36, -4)}` +
            (data.published !== true && preview ? `&apercu=${encodeURIComponent(preview)}` : "")
          : `${env.UPLOADS_URL.replace(/\/$/, "")}/v1/public/objects/${encodeURIComponent(share.key)}?w=1200`;
        wide = share.wide === true;
      }
    } catch (_) { /* a database before 180: the photo */ }
  }
  const rewritten = new HTMLRewriter()
    .on("title", { element(e) { e.setInnerContent(title); } })
    .on("head", {
      element(e) {
        // The page's stylesheet, script and pictures are relative to its
        // folder (/cartes/ or /evenements/).
        e.prepend(`<base href="${base}">`, { html: true });
        e.append(
          `<meta property="og:title" content="${escapeHtml(ogTitle)}">` +
          `<meta property="og:description" content="${escapeHtml(description)}">` +
          // a draft shared by its preview link: the link's own address, with
          // its code — the plain one answers 404, and an app that follows
          // og:url (Facebook, iMessage…) then found no card and no picture (181)
          `<meta property="og:url" content="${SITE}/${demo ? `modele/${escapeHtml(data.card)}` : `e/${escapeHtml(slug)}` + (data.published !== true && preview ? `?apercu=${escapeHtml(encodeURIComponent(preview))}` : "")}">` +
          `<meta property="og:type" content="website">` +
          (image ? `<meta property="og:image" content="${escapeHtml(image)}"><meta name="twitter:card" content="summary_large_image">` +
            (wide ? `<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">` : "") +
            (image.startsWith(SITE) ? `<meta property="og:image:type" content="image/jpeg">` : "") : "") +
          `<meta name="robots" content="noindex">` +
          `<script>window.CARTE=${json}</script>` +
          (boot.cancelled ? CANCELLED_STYLE : ""),
          { html: true },
        );
      },
    })
    // 185: a cancelled event — the banner over every kind of card (Studio,
    // classic, animated), and no button to confirm or to book
    .on("body", {
      element(e) {
        if (boot.cancelled) e.prepend(cancelledBanner(boot.cancel_reason), { html: true });
      },
    })
    .transform(page);
  const headers = new Headers(rewritten.headers);
  headers.set("Cache-Control", demo ? "public, max-age=3600" : "no-store");
  headers.set("Content-Type", "text/html; charset=utf-8");
  return new Response(rewritten.body, { status: 200, headers });
}

// 185: what a cancelled event's card shows — on top of the card, whatever
// its kind, and its buttons to confirm or to book hidden (the server refuses
// both anyway).
const CANCELLED_STYLE =
  "<style>" +
  ".kaj-cancelled{position:sticky;top:0;z-index:2147483000;margin:0;padding:14px 18px;background:#7f1d1d;color:#fff;" +
  "font:600 16px/1.35 system-ui,-apple-system,Segoe UI,Roboto,sans-serif;text-align:center;box-shadow:0 2px 10px rgba(0,0,0,.25)}" +
  ".kaj-cancelled small{display:block;font-weight:400;font-size:14px;opacity:.92;margin-top:3px}" +
  "[data-presence],.presence,.album-presence,a[href*='/billets']{display:none!important}" +
  "</style>";

function cancelledBanner(reason) {
  return `<div class="kaj-cancelled" role="status" data-cancelled>Événement annulé` +
    (reason ? `<small>${escapeHtml(reason)}</small>` : "") + `</div>`;
}

// The picture WhatsApp and the rest show under a shared card's link (173):
// the cover's photo, else the card's first photo (a document's, 171, or the
// classic card's p:<key>, 154) — an uploaded picture at 1200 pixels wide, or
// a photo of the bank. None: the platform's own picture stays.
const SHARE_KEY = /^events\/[0-9a-f-]{36}\/[0-9a-f]{32}\.(jpg|png|webp)$/;

// The picture a card's shared link shows, read from the pictures' own
// storage (the uploads Worker's bucket, bound here read-only in use) once
// event_share_image says this card may be shown — the same gate as the
// page: a draft only with its preview link. Anything else: 404.
async function shareImagePage(request, env, slug, preview) {
  const none = () => new Response("Introuvable.", { status: 404, headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" } });
  if (!env.UPLOADS) return none();
  let share = null;
  try { share = await rpcFresh(env, "event_share_image", { p_slug: slug, p_preview: preview || "" }); } catch (_) { return none(); }
  if (!share || typeof share.key !== "string" || !SHARE_KEY.test(share.key)) return none();
  const object = await env.UPLOADS.get(share.key);
  if (!object) return none();
  const headers = new Headers();
  object.writeHttpMetadata(headers);
  if (!headers.get("Content-Type")) headers.set("Content-Type", share.key.endsWith(".png") ? "image/png" : share.key.endsWith(".webp") ? "image/webp" : "image/jpeg");
  headers.set("etag", object.httpEtag);
  headers.set("Cache-Control", "public, max-age=600");
  headers.set("X-Content-Type-Options", "nosniff");
  return new Response(request.method === "HEAD" ? null : object.body, { status: 200, headers });
}

export function cardImage(env, doc, content) {
  const uploads = env.UPLOADS_URL ? env.UPLOADS_URL.replace(/\/$/, "") : null;
  const of = (ph) => {
    if (!ph || typeof ph !== "object") return null;
    if (typeof ph.key === "string" && /^events\/[0-9a-f-]{36}\/[0-9a-f]{32}\.(jpg|png|webp)$/.test(ph.key) && uploads) {
      return `${uploads}/v1/public/objects/${encodeURIComponent(ph.key)}?w=1200`;
    }
    if (typeof ph.stock === "string" && /^[a-z0-9-]{1,40}$/.test(ph.stock)) return `${SITE}/cartes/img/${ph.stock}.jpg`;
    return null;
  };
  if (doc && Array.isArray(doc.blocks)) {
    const seen = [];
    const walk = (v, depth) => {
      if (!v || typeof v !== "object" || depth > 6) return;
      if (!Array.isArray(v) && (v.key || v.stock)) seen.push(v);
      for (const x of Array.isArray(v) ? v : Object.values(v)) walk(x, depth + 1);
    };
    const cover = doc.blocks.find((b) => b && b.type === "cover" && !b.hidden);
    if (cover) walk(cover, 0);
    for (const b of doc.blocks) if (b && !b.hidden && b !== cover) walk(b, 0);
    for (const ph of seen) { const u = of(ph); if (u) return u; }
    return null;
  }
  if (content && typeof content === "object") {
    for (const k of ["p:p1", ...Object.keys(content).filter((x) => /^p:/.test(x) && x !== "p:p1")]) {
      const u = of(content[k]); if (u) return u;
    }
  }
  return null;
}

// A page of the build, by its file's address. The assets binding answers
// a page's address the way the site is set (html_handling, Cloudflare's
// default auto-trailing-slash): /cartes/come.html sends to /cartes/come,
// /evenements/index.html to /evenements/ — a redirect, which is not the
// page. Followed here, a hop or two; every card and every sample read
// « Cette carte n'est pas ouverte » on the live site before this.
async function assetPage(env, request, path) {
  let url = new URL(path, request.url);
  for (let hop = 0; hop < 3; hop++) {
    const res = await env.ASSETS.fetch(new Request(url.toString(), { method: "GET", headers: { Accept: "text/html" } }));
    const to = res.headers.get("Location");
    if (res.status >= 300 && res.status < 400 && to) {
      url = new URL(to, url);
      continue;
    }
    return res;
  }
  return new Response(null, { status: 404 });
}

// Asked fresh every time (a card is private until published, and the
// organiser expects a change to show at once), unlike the vitrines' rpc.
async function rpcFresh(env, fn, params) {
  const response = await fetch(rpcUrl(env, fn, params), {
    method: "GET",
    headers: {
      apikey: env.SUPABASE_PUBLISHABLE_KEY,
      Authorization: `Bearer ${env.SUPABASE_PUBLISHABLE_KEY}`,
    },
    cache: "no-store",
  });
  if (!response.ok) return null;
  return response.json();
}

function escapeHtml(text) {
  return String(text).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
}

function clip(text, max) {
  const t = String(text).replace(/\s+/g, " ").trim();
  return t.length > max ? `${t.slice(0, max - 1)}…` : t;
}
