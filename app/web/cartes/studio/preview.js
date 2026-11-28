// Marakaj Studio — the card's own picture for the street (177).
// The first screen of the card exactly as a guest sees it — its design,
// its words, its photo, its living picture — drawn in the organiser's
// browser and sent as the card's preview: the street shows it until the
// organiser chooses another picture. Drawn after each save, and once when
// Studio opens a card that has none. Silent: a failure leaves the street
// as it was (the card's photo, else its kind's picture).
//
// The guests' page is opened in a frame the size of a phone (« vitrine=1 »:
// not counted as an opening), then drawn by html-to-image (MIT, vendored:
// vendor/html-to-image.LICENSE).
(function () {
  'use strict';
  var S = window.Studio = window.Studio || {};
  var busy = false, again = null;
  // the card's first screen (177), the size of a phone; the picture of a shared link (« lien=1 »), drawn for it
  var PHONE = { w: 412, h: 732, ratio: 2, wait: 5000, q: '' }, LINK = { w: 1200, h: 630, ratio: 1, wait: 600, q: '&lien=1' };

  function shoot(ctx, o) {
    o = o || PHONE;
    var W = o.w, H = o.h;
    return new Promise(function (ok, fail) {
      var f = document.createElement('iframe');
      f.setAttribute('aria-hidden', 'true'); f.tabIndex = -1; f.title = 'Aperçu';
      f.style.cssText = 'position:fixed;left:0;top:0;width:' + W + 'px;height:' + H + 'px;border:0;opacity:0;z-index:-1;pointer-events:none';
      var done = false, end = function (err, blob) {
        if (done) return; done = true;
        setTimeout(function () { if (f.parentNode) f.parentNode.removeChild(f); }, 0);
        if (err) fail(err); else ok(blob);
      };
      var timer = setTimeout(function () { end(new Error('trop long')); }, 60000);
      f.onload = function () {
        var w = f.contentWindow, d = w && w.document;
        if (!d || !d.body) { clearTimeout(timer); end(new Error('pas de page')); return; }
        // the blocks' entrance and the scene grown (five seconds; the link's picture has neither)
        setTimeout(function () {
          try { Array.prototype.forEach.call(d.querySelectorAll('.st-b'), function (b) { b.classList.add('in'); }); } catch (e) {}
          ready(d, H).then(function () {
          if (document.visibilityState === 'hidden') throw new Error('caché');
          try {
            var hide = d.createElement('style');
            hide.textContent = 'html,body{scrollbar-width:none;overflow:hidden}::-webkit-scrollbar{display:none}';
            d.head.appendChild(hide);
          } catch (e) {}
          var s = d.createElement('script');
          s.src = '/cartes/studio/vendor/html-to-image.js';
          s.onerror = function () { clearTimeout(timer); end(new Error('outil absent')); };
          s.onload = function () {
            var fonts = d.fonts && d.fonts.ready ? d.fonts.ready : Promise.resolve();
            fonts.then(function () { return fontCss(d); }).then(function (css) {
              var bg = w.getComputedStyle(d.body).backgroundColor || '#ffffff';
              return w.htmlToImage.toBlob(d.body, { width: W, height: H, pixelRatio: o.ratio, backgroundColor: bg, type: 'image/jpeg', quality: 0.86, fontEmbedCSS: css || '' });
            }).then(function (blob) {
              clearTimeout(timer);
              // put away while drawing (the organiser went to WhatsApp): the page may have stopped half-way
              if (document.visibilityState === 'hidden') { end(new Error('caché')); return; }
              end(blob ? null : new Error('vide'), blob);
            }, function (e) { clearTimeout(timer); end(e || new Error('dessin')); });
          };
          d.head.appendChild(s);
          }).catch(function (e) { clearTimeout(timer); end(e || new Error('pas prête')); });
        }, o.wait);
      };
      f.src = '/e/' + encodeURIComponent(ctx.slug) + '?vitrine=1' + o.q + (ctx.preview ? '&apercu=' + encodeURIComponent(ctx.preview) : '') + '&t=' + Date.now();
      document.body.appendChild(f);
    });
  }

  // The first screen really drawn before it is taken (the owner: a shared
  // link showed a dark card with an empty frame — the picture had been
  // taken while the phone had put Studio away, the photo never loaded and
  // the living picture never painted). Its photos asked for at once and
  // waited for; its scenes' canvases painted (a pixel that is not empty).
  // Not ready in fifteen seconds: no picture rather than an unfinished one.
  function ready(d, H) {
    var top = Array.prototype.filter.call(d.images, function (im) { var r = im.getBoundingClientRect(); return r.top < H && r.bottom > 0; });
    // the link's picture: its photo is a background — asked for and waited for the same
    var bgs = Array.prototype.map.call(d.querySelectorAll('.st-lk-pic'), function (el) {
      var m = /url\(["']?([^"')]+)["']?\)/.exec(el.style.backgroundImage || ''); return m ? m[1] : null;
    }).filter(Boolean).map(function (u) { return new Promise(function (ok, no) { var im = new Image(); im.onload = ok; im.onerror = function () { no(new Error('photo')); }; im.src = u; }); });
    top.forEach(function (im) { im.loading = 'eager'; });
    var pics = Promise.all(top.map(function (im) {
      if (im.complete && im.naturalWidth) return Promise.resolve();
      return new Promise(function (ok, no) { im.addEventListener('load', ok, { once: true }); im.addEventListener('error', function () { no(new Error('photo')); }, { once: true }); });
    }).concat(bgs));
    var painted = function () {
      return Array.prototype.every.call(d.querySelectorAll('.st-scene canvas'), function (c) {
        var r = c.getBoundingClientRect(); if (r.top >= H || r.bottom <= 0 || !c.width || !c.height) return true;
        var g; try { g = c.getContext('2d'); } catch (e) { return true; }
        if (!g) return true;   // drawn by the graphics chip: not readable, trusted
        try { var px = g.getImageData(0, 0, c.width, c.height).data, step = Math.max(4, Math.floor(px.length / 4 / 400) * 4);
          for (var i = 3; i < px.length; i += step) if (px[i] > 0) return true; } catch (e) { return true; }
        return false;
      });
    };
    var scenes = new Promise(function (ok, no) {
      var n = 0; (function look() { if (painted()) ok(); else if (++n > 40) no(new Error('décor')); else setTimeout(look, 250); })();
    });
    return Promise.race([Promise.all([pics, scenes]), new Promise(function (ok, no) { setTimeout(function () { no(new Error('pas prête')); }, 15000); })]);
  }

  // The card's fonts, only the Latin ones (accents included): Google's
  // stylesheets list every alphabet, dozens of files the card never uses.
  var LATIN = /U\+0000-00FF|U\+0100-02BA|U\+0100-024F/i;
  function dataUrl(url) {
    return fetch(url).then(function (r) { if (!r.ok) throw new Error('police'); return r.blob(); }).then(function (b) {
      return new Promise(function (ok, no) { var fr = new FileReader(); fr.onload = function () { ok(fr.result); }; fr.onerror = no; fr.readAsDataURL(b); });
    });
  }
  function fontCss(d) {
    var links = Array.prototype.map.call(d.querySelectorAll('link[rel="stylesheet"][href*="fonts.googleapis.com"]'), function (l) { return l.href; });
    return Promise.all(links.map(function (href) {
      return fetch(href).then(function (r) { return r.ok ? r.text() : ''; }, function () { return ''; });
    })).then(function (sheets) {
      var faces = [];
      sheets.join('\n').replace(/@font-face\s*{[^}]*}/g, function (f) { if (LATIN.test(f) || !/unicode-range/i.test(f)) faces.push(f); return f; });
      return Promise.all(faces.map(function (f) {
        var m = /url\(([^)]+)\)/.exec(f);
        if (!m) return Promise.resolve('');
        var url = m[1].replace(/^['"]|['"]$/g, '');
        return dataUrl(url).then(function (u) { return f.replace(m[0], 'url(' + u + ')'); }, function () { return ''; });
      }));
    }).then(function (list) { return list.join('\n'); });
  }

  function send(ctx, blob) {
    return fetch(ctx.uploads + '/v1/events/' + encodeURIComponent(ctx.slug) + '/preview?modifier=' + encodeURIComponent(ctx.edit), {
      method: 'POST', headers: { 'Content-Type': 'image/jpeg' }, body: blob
    }).then(function (r) { if (!r.ok) throw new Error('refusé ' + r.status); return r.json(); });
  }

  // The wide picture for a shared link (180): the card in the middle, over a
  // blurred, darkened copy of itself (drawn small then large: a blur every
  // browser does), 1200 × 630 — what WhatsApp and the others show large.
  function banner(blob) {
    return new Promise(function (ok, no) {
      var url = URL.createObjectURL(blob), im = new Image();
      im.onload = function () {
        var W = 1200, H = 630, c = document.createElement('canvas'); c.width = W; c.height = H;
        var g = c.getContext('2d');
        var s = Math.max(W / im.width, H / im.height), w = im.width * s, h = im.height * s;
        var t = document.createElement('canvas'); t.width = 48; t.height = Math.max(1, Math.round(48 * H / W));
        var tg = t.getContext('2d'), ts = Math.max(t.width / im.width, t.height / im.height);
        tg.drawImage(im, (t.width - im.width * ts) / 2, (t.height - im.height * ts) / 2, im.width * ts, im.height * ts);
        g.imageSmoothingEnabled = true; g.imageSmoothingQuality = 'high';
        g.drawImage(t, 0, 0, W, H);
        g.fillStyle = 'rgba(0,0,0,.22)'; g.fillRect(0, 0, W, H);
        var ch = H - 48, cw = im.width * ch / im.height, x = (W - cw) / 2, y = 24, r = 18;
        var path = function () { g.beginPath(); g.moveTo(x + r, y); g.arcTo(x + cw, y, x + cw, y + ch, r); g.arcTo(x + cw, y + ch, x, y + ch, r); g.arcTo(x, y + ch, x, y, r); g.arcTo(x, y, x + cw, y, r); g.closePath(); };
        g.save(); g.shadowColor = 'rgba(0,0,0,.45)'; g.shadowBlur = 34; g.shadowOffsetY = 8; path(); g.fillStyle = '#ffffff'; g.fill(); g.restore();
        g.save(); path(); g.clip(); g.drawImage(im, x, y, cw, ch); g.restore();
        URL.revokeObjectURL(url);
        c.toBlob(function (b) { if (b) ok(b); else no(new Error('vide')); }, 'image/jpeg', 0.86);
      };
      im.onerror = function () { URL.revokeObjectURL(url); no(new Error('image')); };
      im.src = url;
    });
  }
  // The link's picture as a JPEG small enough for WhatsApp, which leaves out a link's picture much
  // over 300 KB: the capture tool gives a PNG whatever it is asked (a megabyte with a photo in it) —
  // redrawn on a canvas and compressed, less the larger it comes out.
  function asJpeg(blob, W, H) {
    return new Promise(function (ok, no) {
      var url = URL.createObjectURL(blob), im = new Image();
      im.onload = function () {
        var c = document.createElement('canvas'); c.width = W; c.height = H;
        c.getContext('2d').drawImage(im, 0, 0, W, H);
        URL.revokeObjectURL(url);
        var q = [0.86, 0.78, 0.68, 0.58], i = 0;
        (function next() {
          c.toBlob(function (b) {
            if (!b) { no(new Error('vide')); return; }
            if (b.size > 280000 && ++i < q.length) { next(); return; }
            ok(b);
          }, 'image/jpeg', q[i]);
        })();
      };
      im.onerror = function () { URL.revokeObjectURL(url); no(new Error('image')); };
      im.src = url;
    });
  }
  S._asJpeg = asJpeg;
  function sendOg(ctx, blob) {
    return fetch(ctx.uploads + '/v1/events/' + encodeURIComponent(ctx.slug) + '/og?modifier=' + encodeURIComponent(ctx.edit), {
      method: 'POST', headers: { 'Content-Type': 'image/jpeg' }, body: blob
    }).then(function (r) { if (!r.ok) throw new Error('refusé ' + r.status); return r.json(); });
  }

  // The card's picture, drawn and sent; one at a time, the last asked wins.
  var waiting = null;
  function later(ctx) {
    waiting = ctx;
    if (later.on) return; later.on = true;
    document.addEventListener('visibilitychange', function back() {
      if (document.visibilityState !== 'visible' || !waiting) return;
      document.removeEventListener('visibilitychange', back); later.on = false;
      var c = waiting; waiting = null; setTimeout(function () { S.cardPicture(c); }, 800);
    });
  }
  S.cardPicture = function (ctx) {
    if (!ctx || !ctx.slug || !ctx.edit || !ctx.uploads || !window.Promise || !window.fetch) return Promise.resolve(null);
    if (busy) { again = ctx; return Promise.resolve(null); }
    // Studio put away (another app, the screen off): drawn when it is back
    if (document.visibilityState === 'hidden') { later(ctx); return Promise.resolve(null); }
    busy = true;
    return shoot(ctx, PHONE).then(function (blob) {
      return send(ctx, blob).then(function (r) {
        // the wide one for a shared link (180): drawn for it (« lien=1 »); failing that, the card over its own blur
        return shoot(ctx, LINK).then(function (b) { return asJpeg(b, LINK.w, LINK.h); }).catch(function () { return banner(blob); })
          .then(function (b) { return sendOg(ctx, b); }).then(function () { return r; }, function () { return r; });
      });
    }).then(function (r) { return r && r.key || null; }, function (e) { if (e && e.message === 'caché') later(ctx); return null; })
      .then(function (key) {
        busy = false;
        if (again) { var next = again; again = null; return S.cardPicture(next); }
        return key;
      });
  };
})();
