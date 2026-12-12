// Marakaj Studio — the renderer (171). One script draws any card document:
// { v: 2, theme: {…}, blocks: [ {id, type, variant, hidden, props, style} ] }.
// The guests' page (/e/<slug>, a card with a document) and the editor
// (/e/<slug>/studio) both use it. Every text is written as text: esc()
// everywhere, never markup from the document. Pictures are the card's own
// (uploads Worker) or the bank's (/cartes/img/<name>.jpg).
(function () {
  'use strict';
  var S = window.Studio = window.Studio || {};

  // ------------------------------------------------------------------ utils
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function txt(s) { return esc(s).replace(/\r?\n/g, '<br>'); }
  function isHex(c) { return typeof c === 'string' && /^#[0-9a-f]{6}$/i.test(c); }
  function rgb(h) { return [parseInt(h.substr(1, 2), 16), parseInt(h.substr(3, 2), 16), parseInt(h.substr(5, 2), 16)]; }
  function hex(c) { return '#' + c.map(function (v) { return ('0' + Math.round(Math.max(0, Math.min(255, v))).toString(16)).slice(-2); }).join(''); }
  function mix(a, b, t) { var x = rgb(a), y = rgb(b); return hex([x[0] + (y[0] - x[0]) * t, x[1] + (y[1] - x[1]) * t, x[2] + (y[2] - x[2]) * t]); }
  function lum(h) { var c = rgb(h).map(function (v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }); return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]; }
  function contrast(a, b) { var x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }
  function uid() { return 'b' + Math.random().toString(36).slice(2, 9); }
  function get(o, path) { return path.split('.').reduce(function (v, k) { return v == null ? v : v[k]; }, o); }
  S.util = { esc: esc, txt: txt, isHex: isHex, mix: mix, lum: lum, contrast: contrast, uid: uid, get: get };

  // ------------------------------------------------------------------ fonts
  // id → [CSS family, Google Fonts query]
  var FONTS = {
    cormorant: ["'Cormorant Garamond', Georgia, serif", 'Cormorant+Garamond:ital,wght@0,400;0,500;0,600;1,400;1,500'],
    playfair: ["'Playfair Display', Georgia, serif", 'Playfair+Display:ital,wght@0,400;0,600;1,400'],
    bodoni: ["'Bodoni Moda', Georgia, serif", 'Bodoni+Moda:ital,wght@0,400;0,600;1,400'],
    cinzel: ["'Cinzel', Georgia, serif", 'Cinzel:wght@400;600'],
    italiana: ["'Italiana', Georgia, serif", 'Italiana'],
    fraunces: ["'Fraunces', Georgia, serif", 'Fraunces:ital,wght@0,400;0,600;1,400'],
    yeseva: ["'Yeseva One', Georgia, serif", 'Yeseva+One'],
    'dm-serif': ["'DM Serif Display', Georgia, serif", 'DM+Serif+Display:ital@0;1'],
    marcellus: ["'Marcellus', Georgia, serif", 'Marcellus'],
    prata: ["'Prata', Georgia, serif", 'Prata'],
    abril: ["'Abril Fatface', Georgia, serif", 'Abril+Fatface'],
    gilda: ["'Gilda Display', Georgia, serif", 'Gilda+Display'],
    tenor: ["'Tenor Sans', Helvetica, sans-serif", 'Tenor+Sans'],
    montserrat: ["'Montserrat', Helvetica, sans-serif", 'Montserrat:wght@300;400;500;600'],
    jost: ["'Jost', Helvetica, sans-serif", 'Jost:wght@300;400;500;600'],
    lora: ["'Lora', Georgia, serif", 'Lora:ital,wght@0,400;0,500;1,400'],
    'eb-garamond': ["'EB Garamond', Georgia, serif", 'EB+Garamond:ital,wght@0,400;0,500;1,400'],
    raleway: ["'Raleway', Helvetica, sans-serif", 'Raleway:wght@300;400;500;600'],
    mulish: ["'Mulish', Helvetica, sans-serif", 'Mulish:wght@300;400;600'],
    nunito: ["'Nunito', Helvetica, sans-serif", 'Nunito:wght@300;400;600'],
    karla: ["'Karla', Helvetica, sans-serif", 'Karla:wght@300;400;600'],
    'work-sans': ["'Work Sans', Helvetica, sans-serif", 'Work+Sans:wght@300;400;500;600'],
    crimson: ["'Crimson Pro', Georgia, serif", 'Crimson+Pro:ital,wght@0,400;0,500;1,400'],
    josefin: ["'Josefin Sans', Helvetica, sans-serif", 'Josefin+Sans:wght@300;400;600'],
    'great-vibes': ["'Great Vibes', cursive", 'Great+Vibes'],
    pinyon: ["'Pinyon Script', cursive", 'Pinyon+Script'],
    parisienne: ["'Parisienne', cursive", 'Parisienne'],
    allura: ["'Allura', cursive", 'Allura'],
    'alex-brush': ["'Alex Brush', cursive", 'Alex+Brush'],
    dancing: ["'Dancing Script', cursive", 'Dancing+Script:wght@400;600'],
    caveat: ["'Caveat', cursive", 'Caveat:wght@400;600'],
    sacramento: ["'Sacramento', cursive", 'Sacramento'],
    tangerine: ["'Tangerine', cursive", 'Tangerine:wght@400;700'],
    syne: ["'Syne', Helvetica, sans-serif", 'Syne:wght@500;700;800'],
    'dm-sans': ["'DM Sans', Helvetica, sans-serif", 'DM+Sans:wght@300;400;500'],
    'source-sans': ["'Source Sans 3', Helvetica, sans-serif", 'Source+Sans+3:wght@300;400;600'],
    archivo: ["'Archivo', Helvetica, sans-serif", 'Archivo:wght@400;600;800'],
    'nunito-sans': ["'Nunito Sans', Helvetica, sans-serif", 'Nunito+Sans:wght@300;400;600'],
    'mrs-saint': ["'Mrs Saint Delafield', cursive", 'Mrs+Saint+Delafield'],
    // the animated designs' own (172)
    anton: ["'Anton', Impact, sans-serif", 'Anton'],
    limelight: ["'Limelight', Georgia, serif", 'Limelight'],
    poiret: ["'Poiret One', Helvetica, sans-serif", 'Poiret+One'],
    homemade: ["'Homemade Apple', cursive", 'Homemade+Apple'],
    julius: ["'Julius Sans One', Helvetica, sans-serif", 'Julius+Sans+One'],
    shippori: ["'Shippori Mincho', Georgia, serif", 'Shippori+Mincho:wght@400;600'],
    'petit-formal': ["'Petit Formal Script', cursive", 'Petit+Formal+Script']
  };
  var FONT_NAMES = {
    cormorant: 'Cormorant', playfair: 'Playfair', bodoni: 'Bodoni', cinzel: 'Cinzel', italiana: 'Italiana', fraunces: 'Fraunces', yeseva: 'Yeseva',
    'dm-serif': 'DM Serif', marcellus: 'Marcellus', prata: 'Prata', abril: 'Abril', gilda: 'Gilda', tenor: 'Tenor', montserrat: 'Montserrat', jost: 'Jost',
    lora: 'Lora', 'eb-garamond': 'Garamond', raleway: 'Raleway', mulish: 'Mulish', nunito: 'Nunito', karla: 'Karla', 'work-sans': 'Work Sans', crimson: 'Crimson',
    josefin: 'Josefin', 'great-vibes': 'Great Vibes', pinyon: 'Pinyon', parisienne: 'Parisienne', allura: 'Allura', 'alex-brush': 'Alex Brush', dancing: 'Dancing',
    caveat: 'Caveat', sacramento: 'Sacramento', tangerine: 'Tangerine', syne: 'Syne', 'dm-sans': 'DM Sans', 'source-sans': 'Source Sans',
    archivo: 'Archivo', 'nunito-sans': 'Nunito Sans', 'mrs-saint': 'Mrs Saint Delafield',
    anton: 'Anton', limelight: 'Limelight', poiret: 'Poiret', homemade: 'Homemade Apple', julius: 'Julius', shippori: 'Shippori', 'petit-formal': 'Petit Formal'
  };
  var PAIRS = [
    { id: 'classique', name: 'Classique', display: 'cormorant', body: 'montserrat', script: 'pinyon' },
    { id: 'romantique', name: 'Romantique', display: 'playfair', body: 'lora', script: 'great-vibes' },
    { id: 'majestueuse', name: 'Majestueuse', display: 'cinzel', body: 'eb-garamond', script: 'parisienne' },
    { id: 'moderne', name: 'Moderne', display: 'bodoni', body: 'jost', script: 'allura' },
    { id: 'epuree', name: 'Épurée', display: 'italiana', body: 'raleway', script: 'sacramento' },
    { id: 'joyeuse', name: 'Joyeuse', display: 'fraunces', body: 'josefin', script: 'caveat' },
    { id: 'wax', name: 'Wax', display: 'yeseva', body: 'mulish', script: 'great-vibes' },
    { id: 'chic', name: 'Chic', display: 'dm-serif', body: 'karla', script: 'alex-brush' },
    { id: 'douce', name: 'Douce', display: 'prata', body: 'nunito', script: 'allura' },
    { id: 'eclat', name: 'Éclat', display: 'abril', body: 'work-sans', script: 'dancing' },
    { id: 'antique', name: 'Antique', display: 'marcellus', body: 'crimson', script: 'tangerine' },
    { id: 'graphique', name: 'Graphique', display: 'tenor', body: 'montserrat', script: 'alex-brush' }
  ];
  S.FONTS = FONTS; S.FONT_NAMES = FONT_NAMES; S.PAIRS = PAIRS;
  function fontOf(id, role) {
    var f = FONTS[id];
    if (f) return f[0];
    return { display: FONTS.cormorant[0], body: FONTS.montserrat[0], script: FONTS['great-vibes'][0] }[role] || FONTS.montserrat[0];
  }
  S.fontOf = fontOf;
  var loaded = {};
  function loadFonts(ids) {
    var q = ids.filter(function (id) { return FONTS[id] && !loaded[id]; });
    if (!q.length || typeof document === 'undefined') return;
    q.forEach(function (id) { loaded[id] = 1; });
    var l = document.createElement('link'); l.rel = 'stylesheet';
    l.href = 'https://fonts.googleapis.com/css2?' + q.map(function (id) { return 'family=' + FONTS[id][1]; }).join('&') + '&display=swap';
    document.head.appendChild(l);
  }
  S.loadFonts = loadFonts;

  // --------------------------------------------------------------- palettes
  // [id, name, back, paper, ink, accent]: 9 from the classic cards, 24 more.
  var PALETTES = [
    ['ivoire-noir', 'Ivoire et noir', '#141414', '#f6f3ec', '#151515', '#151515'], ['sauge', 'Sauge', '#4e5c47', '#f6f2e8', '#2f3a2c', '#5b6b52'],
    ['terre-cuite', 'Terre cuite', '#7a3b22', '#fbf3ea', '#3b2418', '#b9552f'], ['nuit-or', 'Nuit et or', '#06080f', '#0d1322', '#ece4cf', '#c9a45c'],
    ['rose-poudre', 'Rose poudré', '#b98a84', '#fbf4f1', '#3d2f2d', '#b06a63'], ['bleu-nuit', 'Bleu nuit', '#1d2b45', '#f4f6fa', '#1f2a3d', '#2f4a7a'],
    ['bordeaux', 'Bordeaux', '#4a1520', '#f7f2ea', '#2a1a1c', '#6b1f2a'], ['wax-vert-or', 'Wax vert et or', '#0f4d3a', '#fbf5e8', '#1f2a23', '#c79a2e'],
    ['ivoire-or', 'Ivoire et or', '#3b2f22', '#fbf6ec', '#2b2118', '#b8893b'], ['blanc-sauge', 'Blanc et sauge', '#4f5d4a', '#f7f6f1', '#2e3a2c', '#7a9a6e'],
    ['emeraude-or', 'Émeraude et or', '#0b3d2e', '#f6f1e3', '#13261d', '#c9a24a'], ['bordeaux-creme', 'Bordeaux et crème', '#4b1622', '#f8f1e7', '#2b1418', '#8e2a3b'],
    ['nuit-argent', 'Nuit et argent', '#0f1a2e', '#f2f4f8', '#1a2436', '#8fa3c0'], ['rose', 'Rose', '#c79a96', '#fcf5f3', '#4a3533', '#c0716c'],
    ['terracotta', 'Terracotta', '#8a3f24', '#fbf1e8', '#3a2016', '#c9643a'], ['lavande', 'Lavande', '#5e5277', '#f7f4fa', '#362e46', '#9a86c4'],
    ['moutarde', 'Moutarde et noir', '#1b1a17', '#fbf6e9', '#1b1a17', '#c9951c'], ['turquoise', 'Turquoise et corail', '#0f5257', '#f3faf9', '#163a3d', '#e0664c'],
    ['bogolan', 'Bogolan', '#3d2a1b', '#efe3cf', '#2f2014', '#9a6a3b'], ['faso', 'Faso Dan Fani', '#13315c', '#f8f3e6', '#13284d', '#d9a52c'],
    ['kente', 'Kente', '#1c4a2c', '#fbf3dc', '#1c2a1f', '#c8372a'], ['wax-fuchsia', 'Wax fuchsia', '#5a0f3c', '#fdf2f7', '#3d0b28', '#d2468e'],
    ['indigo', 'Indigo', '#1e2a5a', '#f2f3fb', '#1b2240', '#4f63c9'], ['olive', 'Olive et crème', '#4a4a26', '#f7f4e6', '#2f2f18', '#7d7d32'],
    ['peche', 'Pêche', '#d98f70', '#fff6f1', '#4a2c22', '#d46e4a'], ['menthe', 'Menthe', '#2f6f5a', '#f2faf6', '#1f3a30', '#2f8f68'],
    ['prune-or', 'Prune et or', '#3b1530', '#f8f0f4', '#2a1023', '#b58b45'], ['noir-blanc', 'Noir et blanc', '#111111', '#ffffff', '#111111', '#111111'],
    ['ciel', 'Ciel', '#2b6cb0', '#f3f8fd', '#1c3046', '#2f7fcf'], ['sable-cuivre', 'Sable et cuivre', '#6b4a2b', '#f8efe2', '#3a2a1a', '#a85f26'],
    ['sapin-rouge', 'Sapin et rouge', '#123524', '#f7f3ea', '#13261c', '#a82b25'], ['champagne', 'Champagne', '#8a7558', '#fbf7ef', '#3b3226', '#a88a4f'],
    ['minuit-rose', 'Minuit et rose', '#0e0b16', '#17121f', '#f1e6ee', '#e39ab8']
  ].map(function (p) { return { id: p[0], name: p[1], back: p[2], paper: p[3], ink: p[4], accent: p[5] }; });
  S.PALETTES = PALETTES;
  // The six roles a document's blocks draw with, the missing ones made from the others.
  function colorsOf(theme) {
    var c = (theme && theme.colors) || {}, p = PALETTES[0];
    var paper = isHex(c.paper) ? c.paper : p.paper, ink = isHex(c.ink) ? c.ink : p.ink, accent = isHex(c.accent) ? c.accent : p.accent;
    var back = isHex(c.back) ? c.back : p.back;
    var soft = isHex(c.soft) ? c.soft : mix(paper, accent, 0.1);
    var line = isHex(c.line) ? c.line : mix(paper, ink, 0.2);
    var onAccent = contrast('#ffffff', accent) >= contrast(ink, accent) ? '#ffffff' : ink;
    var onBack = contrast('#ffffff', back) >= contrast('#151515', back) ? '#ffffff' : '#151515';
    // the buttons (179): their own colour when the organiser chose one, else the accent
    var button = isHex(c.button) ? c.button : accent;
    var onButton = contrast('#ffffff', button) >= contrast(ink, button) ? '#ffffff' : ink;
    return { back: back, paper: paper, ink: ink, accent: accent, soft: soft, line: line, onAccent: onAccent, onBack: onBack, button: button, onButton: onButton };
  }
  S.colorsOf = colorsOf;

  // ----------------------------------------------------------------- motifs
  // Drawn in the accent, as tiles, behind a block or the whole card.
  function svgUrl(s) { return 'url("data:image/svg+xml,' + encodeURIComponent(s) + '")'; }
  var MOTIFS = {
    pois: { name: 'Pois', tile: 28, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="28" height="28"><circle cx="7" cy="7" r="2.2" fill="' + c + '"/><circle cx="21" cy="21" r="2.2" fill="' + c + '"/></svg>'; } },
    losanges: { name: 'Losanges', tile: 36, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36"><path d="M18 3 33 18 18 33 3 18Z" fill="none" stroke="' + c + '" stroke-width="1.4"/><path d="M18 12 24 18 18 24 12 18Z" fill="' + c + '"/></svg>'; } },
    wax: { name: 'Wax', tile: 64, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><g fill="none" stroke="' + c + '" stroke-width="2"><circle cx="32" cy="32" r="14"/><circle cx="32" cy="32" r="7"/><circle cx="0" cy="0" r="14"/><circle cx="64" cy="0" r="14"/><circle cx="0" cy="64" r="14"/><circle cx="64" cy="64" r="14"/></g><circle cx="32" cy="32" r="2.5" fill="' + c + '"/></svg>'; } },
    bogolan: { name: 'Bogolan', tile: 48, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48"><g fill="' + c + '"><rect x="4" y="4" width="4" height="16"/><rect x="12" y="4" width="4" height="16"/><rect x="28" y="28" width="16" height="4"/><rect x="28" y="36" width="16" height="4"/><circle cx="36" cy="12" r="3"/><circle cx="12" cy="36" r="3"/></g></svg>'; } },
    kente: { name: 'Kente', tile: 40, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="40"><g fill="' + c + '"><rect width="20" height="6"/><rect y="14" width="20" height="2"/><rect x="20" y="20" width="20" height="6"/><rect x="20" y="34" width="20" height="2"/><rect x="26" width="2" height="20"/><rect x="6" y="20" width="2" height="20"/></g></svg>'; } },
    vagues: { name: 'Vagues', tile: 40, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><path d="M0 10 Q10 2 20 10 T40 10" fill="none" stroke="' + c + '" stroke-width="1.5"/></svg>'; } },
    fleurs: { name: 'Fleurs', tile: 56, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="56" height="56"><g fill="' + c + '"><circle cx="14" cy="14" r="3"/><ellipse cx="14" cy="7" rx="2.6" ry="4.4"/><ellipse cx="14" cy="21" rx="2.6" ry="4.4"/><ellipse cx="7" cy="14" rx="4.4" ry="2.6"/><ellipse cx="21" cy="14" rx="4.4" ry="2.6"/><circle cx="42" cy="42" r="2.2"/><circle cx="42" cy="36" r="1.6"/><circle cx="42" cy="48" r="1.6"/><circle cx="36" cy="42" r="1.6"/><circle cx="48" cy="42" r="1.6"/></g></svg>'; } },
    etoiles: { name: 'Étoiles', tile: 60, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="60"><g fill="' + c + '"><path d="M15 6l2 6 6 2-6 2-2 6-2-6-6-2 6-2z"/><path d="M45 36l1.4 4 4 1.4-4 1.4-1.4 4-1.4-4-4-1.4 4-1.4z"/><circle cx="44" cy="12" r="1.2"/><circle cx="12" cy="44" r="1.2"/></g></svg>'; } },
    lignes: { name: 'Rayures', tile: 16, svg: function (c) { return '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><path d="M0 16 16 0" stroke="' + c + '" stroke-width="1.2"/></svg>'; } }
  };
  S.MOTIFS = MOTIFS;
  function motifCss(id, color) { var m = MOTIFS[id]; return m ? svgUrl(m.svg(color)) : 'none'; }
  S.motifCss = motifCss;

  // ------------------------------------------------------------------ icons
  var IC = {
    pin: '<path d="M12 21s-7-6.6-7-12a7 7 0 0 1 14 0c0 5.4-7 12-7 12z"/><circle cx="12" cy="9" r="2.6"/>',
    clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    dress: '<path d="M9 3l3 3 3-3M10 6l-2 6 3 1-5 8h12l-5-8 3-1-2-6"/>',
    gift: '<rect x="4" y="9" width="16" height="11"/><path d="M4 9h16v3H4zM12 9v11M12 9c-3 0-5-1.5-5-3.5 2 0 5 1.5 5 3.5zM12 9c3 0 5-1.5 5-3.5-2 0-5 1.5-5 3.5z"/>',
    car: '<path d="M4 15l2.5-6h11L20 15v4H4z"/><circle cx="7.5" cy="19" r="1.5"/><circle cx="16.5" cy="19" r="1.5"/>',
    bed: '<path d="M3 19V8M3 15h18v4M21 15v-4H10v4M5 10h3v3H5z"/>',
    phone: '<path d="M6 3h4l2 5-2.5 1.5a11 11 0 0 0 5 5L16 12l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 4 5a2 2 0 0 1 2-2z"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.5"/>',
    child: '<circle cx="12" cy="6" r="3"/><path d="M8 21v-6l-3-3 2-2 3 2h4l3-2 2 2-3 3v6"/>',
    camera: '<rect x="3" y="7" width="18" height="13" rx="2"/><circle cx="12" cy="13.5" r="3.5"/><path d="M8.5 7l1.5-3h4l1.5 3"/>',
    music: '<path d="M9 18V5l11-2v13"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="16" r="2.5"/>',
    food: '<path d="M7 3v8M5 3v5a2 2 0 0 0 4 0V3M7 11v10M17 3c-2 2-2 6 0 8v10"/>',
    heart: '<path d="M12 20s-8-4.6-8-10.2A4.3 4.3 0 0 1 12 7a4.3 4.3 0 0 1 8 2.8C20 15.4 12 20 12 20z"/>',
    rings: '<circle cx="9" cy="14" r="5.5"/><circle cx="15" cy="14" r="5.5"/><path d="M13 4l-1 2-1-2 1-1z"/>',
    glass: '<path d="M7 3h10l-1.5 7a3.5 3.5 0 0 1-7 0zM12 14v6M8.5 20h7"/>',
    cake: '<path d="M4 20v-7h16v7zM6 13V9h12v4M12 9V6"/><path d="M12 6c-1-1.5 1-2.5 0-4 1 1.5-1 2.5 0 4z"/>',
    party: '<path d="M5 20l4-11 7 7z"/><path d="M14 6l2-2M17 10l3-1M15 3l.5-2"/>',
    mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M6 11a6 6 0 0 0 12 0M12 17v4M9 21h6"/>',
    dove: '<path d="M4 13c3 1 6 0 8-3 1 3 4 4 7 3-1 4-4 6-8 6-1.5 0-3-.5-4-1.5L3 19l2-3.5c-1-1-1-2-1-2.5z"/>',
    calendar: '<rect x="4" y="5" width="16" height="15" rx="1"/><path d="M4 10h16M8 3v4M16 3v4"/>',
    star: '<path d="M12 3l2.6 5.6 6 .7-4.5 4 1.3 6-5.4-3.1-5.4 3.1 1.3-6-4.5-4 6-.7z"/>',
    money: '<rect x="3" y="6" width="18" height="12" rx="2"/><circle cx="12" cy="12" r="3"/><path d="M6 9v.01M18 15v.01"/>',
    leaf: '<path d="M5 19c0-8 5-14 14-14 0 9-6 14-14 14zM5 19c3-4 6-7 10-9"/>',
    copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"/>',
    play: '<path d="M8 5v14l11-7z"/>'
  };
  S.ICONS = IC;
  function icon(id) { return '<svg class="st-ic" viewBox="0 0 24 24" aria-hidden="true">' + (IC[id] || IC.info) + '</svg>'; }

  // ------------------------------------------------------------ the event
  var MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
  var DAYS = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];
  function hourText(t) { if (!t) return ''; var m = /^(\d{1,2}):(\d{2})/.exec(t); if (!m) return t; return (+m[1]) + '\u00a0h' + (m[2] === '00' ? '' : '\u00a0' + m[2]); }
  // « 10 h » never split by the end of a line (a narrow phone showed « H » alone)
  // A day and an hour on the event's own clock — its offset (« +00:00 », the phone's at creation),
  // its zone's name, or Ouagadougou's — as the one instant it is everywhere. The viewer's phone
  // has no say: a guest in New York counts down to 10 h in Ouagadougou, not 10 h in New York.
  function offsetMin(ms, tz) {
    var o = /^([+-])(\d{2}):(\d{2})$/.exec(tz || '');
    if (o) return (o[1] === '-' ? -1 : 1) * (+o[2] * 60 + +o[3]);
    var zones = [tz, 'Africa/Ouagadougou'];
    for (var i = 0; i < zones.length; i++) {
      if (!zones[i]) continue;
      try {
        var q = {}, parts = new Intl.DateTimeFormat('en-CA', { timeZone: zones[i], year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(ms));
        parts.forEach(function (x) { q[x.type] = +x.value; });
        return Math.round((Date.UTC(q.year, q.month - 1, q.day, q.hour, q.minute) - Math.floor(ms / 6e4) * 6e4) / 6e4);
      } catch (e) { /* an unknown zone: the next */ }
    }
    return 0;
  }
  function onEventClock(y, mo, d, h, mi, tz) {
    var wall = Date.UTC(y, mo, d, h, mi), ms = wall - offsetMin(wall, tz) * 6e4;
    return new Date(wall - offsetMin(ms, tz) * 6e4);   // twice: right across a change of hour
  }
  S.onEventClock = onEventClock;
  function facts(ctx) {
    var d = null, p = /^(\d{4})-(\d{2})-(\d{2})$/.exec(ctx.date || '');
    if (p) d = new Date(+p[1], +p[2] - 1, +p[3]);
    var f = { has: !!d, place: ctx.place || '', time: hourText(ctx.time), title: ctx.title || '' };
    if (d) {
      f.day = DAYS[d.getDay()]; f.n = d.getDate(); f.month = MONTHS[d.getMonth()]; f.year = d.getFullYear();
      f.long = f.day + ' ' + (f.n === 1 ? '1er' : f.n) + ' ' + f.month + ' ' + f.year;
      f.short = ('0' + f.n).slice(-2) + ' · ' + ('0' + (d.getMonth() + 1)).slice(-2) + ' · ' + f.year;
      var tm = /^(\d{1,2}):(\d{2})/.exec(ctx.time || '') || [0, 15, 0];
      f.start = onEventClock(+p[1], +p[2] - 1, +p[3], +tm[1], +tm[2], ctx.tz);
    }
    return f;
  }
  S.facts = facts;

  // ---------------------------------------------------------------- sharing
  // What a shared card says (the owner's screenshot of another invitation on
  // WhatsApp): « Vous êtes invités au mariage de … », the day, the place,
  // what to do. The same sentences as the link's preview (the site Worker's
  // shareWords) and the app's message (eventShareMessage).
  var INVITE_TO = { mariage: 'au mariage', dot: 'à la dot', anniversaire: 'à l’anniversaire', bapteme: 'au baptême', naissance: 'à célébrer la naissance', retraite: 'au départ à la retraite' };
  // a title that already says the occasion keeps its words: « Les 30 ans de Rokia » → « aux 30 ans de Rokia »
  var SAID = [
    [/^(?:le\s+)?mariage\b\s*/i, 'au mariage'], [/^(?:la\s+)?dot\b\s*/i, 'à la dot'], [/^(?:les\s+)?fian[cç]ailles\b\s*/i, 'aux fiançailles'],
    [/^(?:l[’']\s*)?anniversaire\b\s*/i, 'à l’anniversaire'], [/^(?:le\s+)?bapt[eê]me\b\s*/i, 'au baptême'],
    [/^(?:la\s+)?d[ée]nomination\b\s*/i, 'à la dénomination'], [/^(?:le\s+)?d[ée]part\s+[àa]\s+la\s+retraite\b\s*/i, 'au départ à la retraite']
  ];
  function ofName(n) { return /^[aeiouyàâäéèêëîïôöùûüœæ]/i.test(n) ? 'd’' + n : 'de ' + n; }
  function inviteHead(kind, name) {
    var y = /^les\s+(\d+)\s+ans\b\s*(.*)$/i.exec(name);
    if (y) return 'Vous êtes invités aux ' + y[1] + ' ans' + (y[2] ? ' ' + y[2] : '');
    for (var i = 0; i < SAID.length; i++) {
      if (!SAID[i][0].test(name)) continue;
      var rest = name.replace(SAID[i][0], '');
      return 'Vous êtes invités ' + SAID[i][1] + (rest ? ' ' + (/^(?:de|du|des)\s|^d[’']/i.test(rest) ? rest : ofName(rest)) : '');
    }
    return INVITE_TO[kind] ? 'Vous êtes invités ' + INVITE_TO[kind] + ' ' + ofName(name) : null;
  }
  // « Samedi 19 décembre 2026 à 14 h »
  function dayLine(date, time) {
    var p = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date || ''); if (!p) return '';
    var d = new Date(Date.UTC(+p[1], +p[2] - 1, +p[3])), s = DAYS[d.getUTCDay()] + ' ' + (+p[3] === 1 ? '1er' : +p[3]) + ' ' + MONTHS[+p[2] - 1] + ' ' + p[1];
    var t = /^(\d{1,2}):(\d{2})/.exec(time || ''); if (t) s += ' à ' + (+t[1]) + ' h' + (t[2] === '00' ? '' : ' ' + t[2]);
    return s.charAt(0).toUpperCase() + s.slice(1);
  }
  S.shareWords = function (o) {
    var name = String(o.title || '').replace(/\s+/g, ' ').trim(), head;
    if (o.kind === 'hommage') head = !name ? 'Hommage' : /^hommage\b/i.test(name) ? name : 'Hommage à ' + name;
    else if (o.kind === 'diplome') head = 'Vous êtes invités à la remise de diplômes' + (name ? ' · ' + name : '');
    else head = (name && inviteHead(o.kind, name)) || (name ? 'Vous êtes invités : ' + name : 'Vous êtes invités');
    var open = o.envelope ? 'Ouvrez l’enveloppe' : 'Ouvrez l’invitation';
    var act = o.cancelled ? '' : o.tickets ? open + ' et réservez vos billets' : o.kind === 'hommage' ? 'Le programme et les informations sur la carte' : open + (o.rsvp !== false ? ' et confirmez votre présence' : '');
    return { title: head, day: dayLine(o.date, o.time), place: String(o.place || '').trim(), act: act };
  };
  // The guests can still answer on this card: the answers on, its « Je viendrai » shown and not closed.
  function canAnswer(doc, ctx) {
    if (ctx.rsvp_on === false) return false;
    var b = (doc && doc.blocks || []).filter(function (x) { return x && x.type === 'rsvp'; })[0];
    return !!b && !b.hidden && !rsvpClosed(b.props, ctx.tz);
  }
  function shareOf(doc, ctx) {
    return S.shareWords({ kind: ctx.kind, title: ctx.title, date: ctx.date, time: ctx.time, place: ctx.place, cancelled: ctx.cancelled === true,
      rsvp: canAnswer(doc, ctx), tickets: ctx.tickets === true, envelope: !!(doc && doc.theme && doc.theme.intro === 'enveloppe') });
  }
  var KIND_MARK = { mariage: '💍', dot: '💐', anniversaire: '🎂', bapteme: '🕊️', naissance: '👶', diplome: '🎓', gala: '🥂', inauguration: '🎀', concert: '🎶', culture: '🎭', conference: '🎤', retraite: '🎉', hommage: '🕊️' };
  // The message itself, ready for WhatsApp: the sentence (in bold there, *…*), the day, the place, what to do, the link.
  S.shareMessage = function (doc, ctx, link, bold) {
    var w = shareOf(doc, ctx), nb = ' ';
    var lines = [(KIND_MARK[ctx.kind] || '✨') + ' ' + (bold ? '*' + w.title + '*' : w.title) + (ctx.kind === 'hommage' ? '' : nb + '!'), ''];
    if (ctx.cancelled === true) lines.push('Événement annulé', '');
    if (w.day) lines.push('📅 ' + w.day);
    if (w.place) lines.push('📍 ' + w.place);
    if (w.day || w.place) lines.push('');
    lines.push('💌 ' + (w.act || 'L’invitation') + nb + ':', link);
    return lines.join('\n');
  };

  // --------------------------------------------------------------- pictures
  // the street's event pictures (174), made for Marakaj, first in the bank (the owner: « add the
  // pictures you generated in this list »)
  var STOCK = ['fete-mariage', 'fete-dot', 'fete-gala', 'fete-anniversaire', 'fete-bapteme', 'fete-naissance', 'fete-diplome',
    'fete-concert', 'fete-conference', 'fete-culture', 'fete-inauguration', 'fete-hommage', 'fete-autre',
    'africa-sunset', 'baby-1', 'baby-2', 'baby-3', 'birthday-cake', 'dot-1', 'dot-2', 'family-1', 'gala-1', 'gala-2', 'gala-3', 'garden-1',
    'garden-2', 'garden-3', 'grad-1', 'grad-2', 'grad-3', 'guest-1', 'guest-2', 'guest-3', 'guest-4', 'memorial-1', 'memorial-2', 'party-1', 'party-2',
    'wed-africa-1', 'wed-africa-2', 'wed-bw-1', 'wed-bw-2', 'wed-bw-3', 'wed-couple-1', 'wed-couple-2', 'wed-lake', 'wed-night-1', 'wed-night-2', 'wed-table'];
  S.STOCK = STOCK;
  function picSrc(ph, ctx, w) {
    if (!ph || typeof ph !== 'object') return '';
    if (ph.local) return ph.local;   // the editor's, before the upload answers (never saved)
    if (ph.key && ctx.uploads) return ctx.uploads + '/v1/public/objects/' + encodeURIComponent(ph.key) + (w ? '?w=' + w : '');
    if (ph.stock && STOCK.indexOf(ph.stock) >= 0) return '/cartes/img/' + ph.stock + '.jpg';
    return '';
  }
  S.picSrc = picSrc;
  // An address inside CSS url('…'): the characters that could end it, percent-encoded
  // (the attribute's entities are undone before CSS reads it).
  function cssUrl(u) { return String(u || '').replace(/['"()\\\s]/g, function (c) { return '%' + ('0' + c.charCodeAt(0).toString(16)).slice(-2); }); }
  var FILTERS = { nb: 'grayscale(1)', sepia: 'sepia(.55)', chaud: 'sepia(.22) saturate(1.25) hue-rotate(-6deg)', doux: 'brightness(1.06) contrast(.9) saturate(.85)', vif: 'saturate(1.35) contrast(1.06)' };
  S.FILTERS = FILTERS;
  // A picture in its frame: <figure> with an <img> cropped by its point and zoom.
  function pic(ph, ctx, cls, path, w, ph0) {
    var src = picSrc(ph, ctx, w), pos = ph && Array.isArray(ph.pos) ? ph.pos : [50, 50], z = ph && +ph.zoom > 1 ? Math.min(3, +ph.zoom) : 1;
    var attrs = ' data-p="' + esc(path) + '"';
    if (!src) {
      if (!ctx.editing) return '';
      return '<figure class="st-ph is-empty ' + (cls || '') + '"' + attrs + '><span class="st-ph-add">' + icon('camera') + '<span>' + esc(ph0 || 'Ajouter une photo') + '</span></span></figure>';
    }
    var st = 'object-position:' + (+pos[0] || 0) + '% ' + (+pos[1] || 0) + '%;' + (z > 1 ? 'transform:scale(' + z + ');transform-origin:' + (+pos[0] || 0) + '% ' + (+pos[1] || 0) + '%;' : '') +
      (ph.filter && FILTERS[ph.filter] ? 'filter:' + FILTERS[ph.filter] + ';' : '');
    return '<figure class="st-ph ' + (cls || '') + '"' + attrs + '><img src="' + esc(src) + '" alt="' + esc(ph.alt || '') + '" loading="lazy" decoding="async" style="' + st + '"></figure>';
  }

  // ------------------------------------------------------------ text fields
  // A field of the block, marked for the editor (data-f), styled by the
  // block's style.f[<key>]: s (S M L XL), b, i, u (capitals), c (colour),
  // ff (font), ls (letter spacing), a (alignment: l c r). Empty: gone for the guests, a
  // placeholder in the editor.
  var SIZES = { XS: 0.72, S: 0.85, M: 1, L: 1.25, XL: 1.6, XXL: 2.1 };
  function fkey(path) { return path.replace(/\.\d+\./g, '_').replace(/\./g, '_'); }
  function fieldStyle(b, path) {
    var f = b.style && b.style.f && b.style.f[fkey(path)], s = '';
    if (!f) return '';
    // bigger or smaller than the text's own size (a title stays a title): zoom
    if (f.s && SIZES[f.s] && f.s !== 'M') s += 'zoom:' + SIZES[f.s] + ';';
    if (f.b) s += 'font-weight:700;';
    if (f.i) s += 'font-style:italic;';
    if (f.u) s += 'text-transform:uppercase;';
    if (f.ls) s += 'letter-spacing:' + (f.ls === 2 ? '.24em' : '.1em') + ';';
    if (f.c) s += 'color:' + colorRef(f.c) + ';';
    if (f.a && { l: 1, c: 1, r: 1 }[f.a]) s += 'text-align:' + { l: 'left', c: 'center', r: 'right' }[f.a] + ';';
    if (f.ff) s += 'font-family:' + (f.ff === 'display' || f.ff === 'body' || f.ff === 'script' ? 'var(--st-' + f.ff + ')' : fontOf(f.ff, 'body')) + ';';
    return s;
  }
  function colorRef(c) { return isHex(c) ? c : ({ paper: 'var(--st-paper)', ink: 'var(--st-ink)', accent: 'var(--st-accent)', back: 'var(--st-back)', soft: 'var(--st-soft)', line: 'var(--st-line)', white: '#ffffff', black: '#111111' }[c] || 'inherit'); }
  S.colorRef = colorRef;
  S.fieldStyle = fieldStyle; S.fkey = fkey;
  function F(b, ctx, path, tag, cls, ph, multi) {
    var v = get(b.props || {}, path);
    if ((v == null || v === '') && !ctx.editing) return '';
    var st = fieldStyle(b, path);
    return '<' + tag + ' class="' + cls + '" data-f="' + esc(path) + '"' + (multi ? ' data-multi="1"' : '') + (ph ? ' data-ph="' + esc(ph) + '"' : '') + (st ? ' style="' + st + '"' : '') + '>' + txt(v == null ? '' : v) + '</' + tag + '>';
  }

  // ------------------------------------------------------------------ blocks
  // type → { name, icon, group, desc, variants, make(ctx) → props, draw(b, ctx, f) → inner HTML }
  var B = {};
  S.BLOCKS = B;
  function items(b, key) { var l = b.props && b.props[key]; return Array.isArray(l) ? l : []; }
  // A design's sample (/modele): nothing of a real event. The organiser's
  // look at their own card (« Aperçu », ctx.look) is drawn as the guests'
  // page, and sends nothing either (ctx.demo).
  function sample(ctx) { return !!ctx.demo && !ctx.look; }
  function addBtn(ctx, b, key, label) { return ctx.editing ? '<button type="button" class="st-add-item" data-add="' + esc(key) + '">' + esc(label) + '</button>' : ''; }

  B.cover = {
    name: 'Couverture', icon: 'heart', group: 'Essentiels', desc: 'Les noms, la date, le lieu et une belle photo.',
    variants: [['plein', 'Photo plein écran'], ['cadre', 'Photo encadrée'], ['arche', 'Photo en arche'], ['typo', 'Sans photo']],
    make: function (ctx) { return { kicker: 'Vous êtes invités', names: ctx.title || 'Vos prénoms', sub: '', photo: { stock: 'wed-couple-1', pos: [50, 40] }, showDate: true, showPlace: true }; },
    draw: function (b, ctx, f) { return coverBase(b, ctx, f) + stickers(b, ctx); }
  };
  // the stickers on the cover (173): a few symbols the organiser places, in % of the cover
  var STICKERS = ['💍', '❤️', '💐', '🌸', '🌺', '🌿', '✨', '⭐', '🕊️', '🎉', '🎈', '🎂', '🥂', '🎶', '👑', '🎓', '🙏', '🕯️', '🦋', '☀️'];
  S.STICKERS = STICKERS;
  function stickers(b, ctx) {
    var l = ((b.props || {}).stickers || []).filter(function (x) { return x && STICKERS.indexOf(x.e) >= 0; }).slice(0, 12);
    if (!l.length) return '';
    return '<div class="st-stks" aria-hidden="true">' + l.map(function (x, i) {
      var cx = Math.max(0, Math.min(100, +x.x || 50)), cy = Math.max(0, Math.min(100, +x.y || 50)), sz = Math.max(0.6, Math.min(4, +x.s || 2.6));
      return '<span class="st-stk" data-stk="' + i + '" style="left:' + cx + '%;top:' + cy + '%;font-size:' + sz + 'em;animation-delay:-' + (i * 0.7) + 's">' + x.e + '</span>';
    }).join('') + '</div>';
  }
  function coverBase(b, ctx, f) {
      var p = b.props || {}, v = b.variant || 'plein', date = p.showDate === false ? '' : (p.dateText || (f.has ? f.long + (f.time ? '\u00a0· ' + f.time : '') : '')),
        place = p.showPlace === false ? '' : (p.placeText || f.place);
      var words = F(b, ctx, 'kicker', 'p', 'st-kicker', 'Une ligne au-dessus des noms') + F(b, ctx, 'names', 'h1', 'st-names', 'Vos prénoms') +
        F(b, ctx, 'sub', 'p', 'st-sub', 'Une phrase sous les noms') +
        (date ? '<p class="st-date">' + esc(date) + '</p>' : '') + (place ? '<p class="st-place">' + esc(place) + '</p>' : '');
      if (v === 'typo') return '<div class="st-cover-in">' + ornament('fleur') + words + ornament('fleur', true) + '</div>';
      if (v === 'plein') {
        var src = picSrc(p.photo, ctx, 1600);
        if (!src && (!ctx.editing || (b.style || {}).bg === 'film')) return '<div class="st-cover-in">' + words + '</div>' + (ctx.editing ? '' : '<span class="st-cue" aria-hidden="true"></span>');
        return pic(p.photo, ctx, 'st-cover-ph', 'photo', 1600, 'Ajouter la photo de couverture') + '<div class="st-cover-veil"></div><div class="st-cover-in">' + words + '</div>' + (ctx.editing ? '' : '<span class="st-cue" aria-hidden="true"></span>');
      }
      return pic(p.photo, ctx, v === 'arche' ? 'st-arch' : 'st-framed', 'photo', 1200, 'Ajouter la photo de couverture') + '<div class="st-cover-in">' + words + '</div>';
  }
  B.text = {
    name: 'Texte', icon: 'info', group: 'Essentiels', desc: 'Un titre, un texte, une signature.',
    variants: [['simple', 'Simple'], ['carte', 'Dans une carte'], ['encadre', 'Encadré'], ['lettre', 'Lettre']],
    make: function () { return { kicker: '', title: 'Un mot', body: 'Écrivez ici votre message à vos invités.', sign: '' }; },
    draw: function (b, ctx) {
      var inner = F(b, ctx, 'kicker', 'p', 'st-kicker', 'Petit titre') + F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'body', 'p', 'st-body', 'Votre texte', true) + F(b, ctx, 'sign', 'p', 'st-sign', 'Signature');
      return (b.variant === 'carte' || b.variant === 'encadre' || b.variant === 'lettre') ? '<div class="st-box">' + inner + '</div>' : inner;
    }
  };
  B.photo = {
    name: 'Photo', icon: 'camera', group: 'Photos', desc: 'Une photo, cadrée comme vous voulez.',
    variants: [['plein', 'Pleine largeur'], ['cadre', 'Encadrée'], ['cercle', 'Ronde'], ['arche', 'En arche'], ['polaroid', 'Polaroïd']],
    make: function () { return { photo: { stock: 'garden-1', pos: [50, 50] }, caption: '' }; },
    draw: function (b, ctx) {
      var p = b.props || {}, v = b.variant || 'cadre';
      return pic(p.photo, ctx, 'st-shape-' + v, 'photo', v === 'plein' ? 1600 : 1000) + F(b, ctx, 'caption', 'p', 'st-caption', 'Légende');
    }
  };
  B.gallery = {
    name: 'Galerie', icon: 'camera', group: 'Photos', desc: 'Deux à douze photos : grille, mosaïque, carrousel, polaroïds.',
    variants: [['grille', 'Grille'], ['mosaique', 'Mosaïque'], ['carrousel', 'Carrousel'], ['polaroids', 'Polaroïds'], ['arches', 'Arches']],
    make: function () { return { title: 'En images', photos: [{ stock: 'wed-couple-2' }, { stock: 'garden-2' }, { stock: 'wed-table' }, { stock: 'wed-lake' }] }; },
    draw: function (b, ctx) {
      var l = items(b, 'photos');
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + '<div class="st-gal">' + l.map(function (ph, i) {
        return '<div class="st-gal-it">' + pic(ph, ctx, '', 'photos.' + i, 800) + (ph && ph.caption ? '<span class="st-gal-cap">' + esc(ph.caption) + '</span>' : '') + '</div>';
      }).join('') + '</div>' + addBtn(ctx, b, 'photos', '+ Une photo');
    }
  };
  B.families = {
    name: 'Les familles', icon: 'heart', group: 'Essentiels', desc: 'Les deux familles qui vous invitent.',
    variants: [['cote', 'Côte à côte'], ['pile', 'L\'une sous l\'autre']],
    make: function () { return { title: 'Les familles', left: 'Famille Ouédraogo', leftNote: 'de Tanghin', right: 'Famille Sawadogo', rightNote: 'de Kaya', joiner: '&' }; },
    draw: function (b, ctx) {
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + '<div class="st-fam"><div>' + F(b, ctx, 'left', 'p', 'st-fam-n', 'Famille') + F(b, ctx, 'leftNote', 'p', 'st-fam-x', 'Précision') + '</div>' +
        F(b, ctx, 'joiner', 'p', 'st-fam-j', '&') + '<div>' + F(b, ctx, 'right', 'p', 'st-fam-n', 'Famille') + F(b, ctx, 'rightNote', 'p', 'st-fam-x', 'Précision') + '</div></div>';
    }
  };
  B.programme = {
    name: 'Programme', icon: 'clock', group: 'Essentiels', desc: 'Les étapes de la journée, avec ou sans horaires.',
    // the classic templates' own programmes (3 December): ruled rows (Sahel, Dot…), an icon
    // grid (Rivage, Côme), numbered columns (Cimbrone, Ravello), hours in pills (Fête),
    // each step on its photo (Bouquet's « moments »)
    variants: [['timeline', 'Frise'], ['cartes', 'Cartes'], ['liste', 'Liste'], ['menu', 'Menu'], ['lignes', 'Lignes'], ['icones', 'Icônes'], ['colonnes', 'Colonnes'], ['pastilles', 'Pastilles'], ['photos', 'Photos']],
    make: function () { return { title: 'Le programme', intro: '', showTimes: true, items: [{ time: '15 h', title: 'Cérémonie', detail: 'Sous la tonnelle', icon: 'rings' }, { time: '17 h', title: 'Cocktail', detail: 'Jus frais et bouchées', icon: 'glass' }, { time: '19 h 30', title: 'Dîner', detail: 'Et la première danse', icon: 'food' }] }; },
    draw: function (b, ctx) {
      var p = b.props || {}, l = items(b, 'items'), times = p.showTimes !== false;
      // the small line above the title (« Le programme », « Le week-end »): a converted
      // template's, kept; a programme without one draws as before
      return (p.kicker != null ? F(b, ctx, 'kicker', 'p', 'st-kicker', 'Petit titre') : '') + F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'intro', 'p', 'st-lead', 'Une phrase d\'introduction', true) +
        '<ol class="st-prog' + (times ? '' : ' no-times') + '">' + l.map(function (it, i) {
          // a step with no time among timed ones keeps its column (an
          // empty cell): the words were squeezed into the time's column
          // (the owner's « Accueil » and « La dot », 18 November)
          var t = times ? F(b, ctx, 'items.' + i + '.time', 'span', 'st-prog-t', 'Heure') : '';
          var dot = '<span class="st-prog-dot">' + icon(it && it.icon || 'star') + '</span>';
          var n = F(b, ctx, 'items.' + i + '.title', 'b', 'st-prog-n', 'Étape'), d = F(b, ctx, 'items.' + i + '.detail', 'span', 'st-prog-d', 'Détail');
          // « Photos »: the step on its picture, « 15 h · Cérémonie » on one line
          if (b.variant === 'photos') {
            var ph = it && it.photo;
            return '<li data-i="' + i + '"' + (picSrc(ph, ctx, 1000) ? ' class="has-ph"' : '') + '>' + pic(ph, ctx, 'st-prog-ph', 'items.' + i + '.photo', 1000, 'Une photo pour cette étape') +
              '<div class="st-prog-in">' + dot + '<p class="st-prog-l">' + t + (t && n ? '<span class="st-prog-sep" aria-hidden="true"> · </span>' : '') + n + '</p>' + d + '</div></li>';
          }
          if (times && !t) t = '<span class="st-prog-t" aria-hidden="true"></span>';
          return '<li data-i="' + i + '">' + t + dot + '<div class="st-prog-w">' + n + d + '</div></li>';
        }).join('') + '</ol>' + addBtn(ctx, b, 'items', '+ Une étape');
    }
  };
  B.infos = {
    name: 'Bon à savoir', icon: 'info', group: 'Essentiels', desc: 'Tenue, parking, hébergement, enfants…',
    variants: [['liste', 'Liste'], ['grille', 'Grille']],
    make: function () { return { title: 'Bon à savoir', items: [{ icon: 'dress', title: 'Tenue', text: 'Tenue traditionnelle bienvenue.' }, { icon: 'car', title: 'Parking', text: 'Un parking est prévu à l\'entrée.' }] }; },
    draw: function (b, ctx) {
      var l = items(b, 'items');
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + '<ul class="st-infos' + (b.variant === 'grille' && l.length === 3 ? ' n3' : '') + '">' + l.map(function (it, i) {
        it = it || {};
        return '<li data-i="' + i + '">' + icon(it.icon || 'info') + '<div>' + F(b, ctx, 'items.' + i + '.title', 'b', 'st-info-t', 'Titre') + F(b, ctx, 'items.' + i + '.text', 'span', 'st-info-x', 'Détail', true) +
          (it.href ? '<a class="st-link" href="' + esc(it.href) + '" target="_blank" rel="noopener">' + esc(it.hrefLabel || 'Ouvrir') + '</a>' : '') + '</div></li>';
      }).join('') + '</ul>' + addBtn(ctx, b, 'items', '+ Une info');
    }
  };
  B.countdown = {
    name: 'Compte à rebours', icon: 'clock', group: 'Le jour', desc: 'Les jours, heures et minutes qui restent.',
    variants: [['grand', 'Grands chiffres'], ['pastilles', 'Pastilles']],
    make: function () { return { title: 'Plus que', doneText: 'C\'est aujourd\'hui !' }; },
    draw: function (b, ctx) {
      return F(b, ctx, 'title', 'p', 'st-kicker', 'Titre') + '<div class="st-cd" data-cd>' + ['jours', 'heures', 'min', 'sec'].map(function (u, i) { return '<div><b data-u="' + i + '">0</b><span>' + u + '</span></div>'; }).join('') + '</div>';
    }
  };
  B.place = {
    name: 'Le lieu', icon: 'pin', group: 'Le jour', desc: 'L\'adresse et le bouton « Itinéraire ».',
    variants: [['simple', 'Simple'], ['carte', 'Avec un plan']],
    make: function (ctx) { return { title: 'Le lieu', name: ctx.place || 'Le lieu', address: '', note: '', href: '' }; },
    draw: function (b, ctx) {
      var p = b.props || {}, href = p.href || (p.name || ctx.place ? 'https://www.google.com/maps/search/?api=1&query=' + encodeURIComponent((p.address || p.name || ctx.place || '').trim()) : '');
      return (b.variant === 'carte' ? '<div class="st-map" aria-hidden="true">' + icon('pin') + '</div>' : '') + F(b, ctx, 'title', 'p', 'st-kicker', 'Titre') + F(b, ctx, 'name', 'h2', 'st-h2', 'Nom du lieu') + F(b, ctx, 'address', 'p', 'st-body', 'Adresse', true) +
        F(b, ctx, 'note', 'p', 'st-lead', 'Un mot (parking, repère…)', true) + (href ? '<a class="st-btn" href="' + esc(href) + '" target="_blank" rel="noopener">' + icon('pin') + 'Itinéraire</a>' : '') +
        (ctx.editing && !p.href ? '<p class="st-note">Pour un itinéraire exact : Réglages du bloc, collez le lien Google Maps du lieu.</p>' : '');
    }
  };
  B.calendar = {
    name: 'Ajouter au calendrier', icon: 'calendar', group: 'Le jour', desc: 'Un bouton pour noter la date dans le téléphone.',
    variants: [['bouton', 'Bouton']],
    // the date over the button unless switched off (showDate): a classic template's
    // « Ajouter à l'agenda » sits under its own date (3 December)
    make: function () { return { title: 'Notez la date', label: 'Ajouter à mon calendrier' }; },
    draw: function (b, ctx, f) {
      return F(b, ctx, 'title', 'p', 'st-kicker', 'Titre') + (f.has && (b.props || {}).showDate !== false ? '<p class="st-h2 st-cal-d">' + esc(f.long) + (f.time ? '\u00a0· ' + esc(f.time) : '') + '</p>' : '') +
        '<button type="button" class="st-btn" data-cal>' + icon('calendar') + '<span data-f="label">' + esc((b.props && b.props.label) || 'Ajouter à mon calendrier') + '</span></button>';
    }
  };
  B.contribution = {
    name: 'Contribution', icon: 'money', group: 'Les invités', desc: 'Orange Money, Wave, Moov, banque — avec « Copier ».',
    variants: [['cartes', 'Cartes'], ['liste', 'Liste']],
    make: function () { return { title: 'Contribution', text: 'Pour celles et ceux qui le souhaitent.', lines: [{ label: 'Orange Money', value: '70 00 00 00' }, { label: 'Wave', value: '70 00 00 00' }] }; },
    draw: function (b, ctx) {
      var l = items(b, 'lines');
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'text', 'p', 'st-lead', 'Un mot', true) + '<div class="st-contrib">' + l.map(function (it, i) {
        it = it || {};
        return '<div class="st-contrib-it" data-i="' + i + '">' + F(b, ctx, 'lines.' + i + '.label', 'b', 'st-contrib-l', 'Moyen') + F(b, ctx, 'lines.' + i + '.value', 'span', 'st-contrib-v', 'Numéro') +
          (it.value ? '<button type="button" class="st-copy" data-copy="' + esc(it.value) + '">' + icon('copy') + 'Copier</button>' : '') + '</div>';
      }).join('') + '</div>' + addBtn(ctx, b, 'lines', '+ Un moyen');
    }
  };
  B.quote = {
    name: 'Citation', icon: 'star', group: 'Textes', desc: 'Un verset, un proverbe, une citation.',
    variants: [['grande', 'Grande'], ['encadree', 'Encadrée']],
    make: function () { return { text: 'L\'amour est patient, l\'amour est bon.', author: '1 Corinthiens 13, 4' }; },
    draw: function (b, ctx) { return '<blockquote class="st-quote">' + F(b, ctx, 'text', 'p', 'st-quote-t', 'La citation', true) + F(b, ctx, 'author', 'cite', 'st-quote-a', 'Auteur') + '</blockquote>'; }
  };
  // the answers' closing day (173): « YYYY-MM-DD », closed the day after (on the guest's clock; the server holds it too)
  function frDay(d) { var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(d || ''); return m ? +m[3] + ' ' + ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'][+m[2] - 1] + ' ' + m[1] : ''; }
  function rsvpClosed(p, tz) { if (!p || !/^\d{4}-\d{2}-\d{2}$/.test(p.closes || '')) return false; var n = new Date(Date.now() + offsetMin(Date.now(), tz) * 6e4), t = n.getUTCFullYear() + '-' + ('0' + (n.getUTCMonth() + 1)).slice(-2) + '-' + ('0' + n.getUTCDate()).slice(-2); return t > p.closes; }
  S.frDay = frDay; S.rsvpClosed = rsvpClosed;
  // « Confirmer ma présence » (183): the answer form, the guest's QR card and the album's
  // upload gave way to one button — the guest signs in to Marakaj, confirms, and adds
  // their photos from the app (five each). An old card's form (rsvp) draws as the button.
  function presenceHref(ctx) { return ctx.presence || ('/presence/' + encodeURIComponent(ctx.slug || '') + (ctx.preview ? '?apercu=' + encodeURIComponent(ctx.preview) : '')); }
  function presenceBtn(ctx) { return '<a class="st-btn st-presence" data-presence href="' + esc(presenceHref(ctx)) + '"><span>Confirmer ma présence</span><small>pour ajouter vos photos</small></a>'; }
  S.presenceHref = presenceHref;
  B.rsvp = {
    name: 'Confirmer ma présence', icon: 'heart', group: 'Les invités', desc: 'Le bouton « Confirmer ma présence » : l\'invité se connecte à Marakaj, confirme, puis ajoute ses photos.',
    variants: [['carte', 'Dans une carte'], ['simple', 'Simple']],
    make: function () { return { title: 'Serez-vous des nôtres ?', lead: 'Confirmez votre présence : vous pourrez ensuite ajouter vos photos de la fête.' }; },
    draw: function (b, ctx) {
      var p = b.props || {}, body;
      if (ctx.rsvp_on === false && !ctx.tickets && !ctx.editing) body = '<p class="st-lead st-closed">Les réponses sont fermées pour cet événement.</p>';
      else if (rsvpClosed(p, ctx.tz) && !ctx.editing) body = '<p class="st-lead st-closed">Les réponses sont closes depuis le ' + esc(frDay(p.closes)) + '. Merci !</p>';
      else body = presenceBtn(ctx) + (p.closes && /^\d{4}-\d{2}-\d{2}$/.test(p.closes) ? '<p class="st-lead st-by">Merci de confirmer avant le ' + esc(frDay(p.closes)) + '.</p>' : '');
      // a card that sells tickets (161): « Réserver » as before, and the buyers confirm too (their photos)
      if (ctx.tickets && !sample(ctx)) body = '<p class="st-lead">Cet événement se fait sur billet. Réservez vos places, payez l\'organisateur, recevez vos billets avec leur QR code.</p><a class="st-btn" href="/e/' + encodeURIComponent(ctx.slug || '') + '/billets' + (ctx.preview ? '?apercu=' + encodeURIComponent(ctx.preview) : '') + '">Réserver mes billets</a>' +
        (rsvpClosed(p, ctx.tz) && !ctx.editing ? '' : '<p class="st-lead st-by">Vous avez votre billet ? Confirmez aussi votre présence pour ajouter vos photos.</p>' + presenceBtn(ctx));
      return '<div class="st-box st-presence-box">' + F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'lead', 'p', 'st-lead', 'Un mot', true) + body + '</div>';
    }
  };
  B.tickets = {
    name: 'Billets', icon: 'star', group: 'Les invités', desc: 'Le bouton « Réserver mes billets » (billetterie ouverte).',
    variants: [['bouton', 'Bouton']],
    make: function () { return { title: 'Billets', text: 'Réservez vos places en quelques secondes.', label: 'Réserver mes billets' }; },
    draw: function (b, ctx) {
      if (!ctx.tickets && !ctx.editing) return '';
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'text', 'p', 'st-lead', 'Un mot', true) +
        '<a class="st-btn" href="/e/' + encodeURIComponent(ctx.slug || '') + '/billets' + (ctx.preview ? '?apercu=' + encodeURIComponent(ctx.preview) : '') + '">' + esc((b.props && b.props.label) || 'Réserver mes billets') + '</a>' +
        (ctx.editing && !ctx.tickets ? '<p class="st-note">La billetterie n\'est pas ouverte pour cette carte : vos invités ne verront pas ce bloc.</p>' : '');
    }
  };
  // The guests' album (155), to look at (183): every guest sees the photos, opens one full
  // size and downloads it; confirmed guests add theirs from the app, five each.
  B.album = {
    name: 'Album des invités', icon: 'camera', group: 'Les invités', desc: 'Les photos des invités, à ouvrir en grand et télécharger. Les invités confirmés ajoutent les leurs dans Marakaj (5 chacun).',
    variants: [['grille', 'Grille']],
    make: function () { return { title: 'Vos photos', lead: 'Les photos de la fête, prises par les invités. Touchez une photo pour l\'ouvrir et la télécharger.' }; },
    draw: function (b, ctx) {
      var closed = ctx.album_on === false || !ctx.uploads || sample(ctx);
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'lead', 'p', 'st-lead', 'Un mot', true) +
        (closed ? (ctx.editing ? '<p class="st-note">L\'album est fermé : vos invités verront « L\'album est fermé pour cet événement ».</p>' : '<p class="st-lead st-closed">L\'album est fermé pour cet événement.</p>')
          : '<div class="st-album" data-album>' + (ctx.editing ? '<p class="st-note">Les photos de vos invités s\'affichent ici. Les invités confirmés ajoutent les leurs dans Marakaj, 5 chacun.</p>' : '') + '<p class="st-done" role="status"></p><div class="st-album-g"></div></div>');
    }
  };
  // The guest's QR card (158): gone with the form (183); an old card's block draws nothing.
  B.pass = {
    name: 'Carte d\'invité (QR)', icon: 'star', group: 'Les invités', desc: 'Retiré : les invités confirment leur présence avec Marakaj.', retired: true,
    variants: [['carte', 'Carte']],
    make: function () { return {}; },
    draw: function (b, ctx) { return ctx.editing ? '<p class="st-note">La carte d\'invité (QR) n\'existe plus : vos invités confirment leur présence avec Marakaj. Vous pouvez retirer ce bloc.</p>' : ''; }
  };
  B.video = {
    name: 'Vidéo', icon: 'play', group: 'Photos', desc: 'Une vidéo YouTube.',
    variants: [['large', 'Large']],
    make: function () { return { title: '', url: '' }; },
    draw: function (b, ctx) {
      var p = b.props || {}, id = ytId(p.url);
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + (id ? '<div class="st-video" data-yt="' + esc(id) + '"><img src="https://i.ytimg.com/vi/' + esc(id) + '/hqdefault.jpg" alt="" loading="lazy"><button type="button" aria-label="Lire la vidéo">' + icon('play') + '</button></div>'
        : (ctx.editing ? '<p class="st-note">Collez le lien YouTube dans les réglages du bloc.</p>' : ''));
    }
  };
  function ytId(u) { var m = /(?:youtube\.com\/(?:watch\?v=|embed\/|shorts\/)|youtu\.be\/)([A-Za-z0-9_-]{11})/.exec(String(u || '')); return m ? m[1] : ''; }
  S.ytId = ytId;
  // the music library (173): pieces free of rights (CC0 or public domain, cartes/musique/LICENCES.md),
  // served by the site — twelve for any occasion, then (the owner: « Please add Christmas musics to the
  // studio ») Christmas carols and other celebrations, each a group of its own
  var TRACKS = [['village-heureux', 'Village heureux', 'Joyeuse, rythmes d’Afrique de l’Ouest'], ['ouest-afrique', 'À l’ouest de l’Afrique', 'Douce, guitare et percussions'],
    ['soleil-rasta', 'Soleil rasta', 'Reggae ensoleillé'], ['kalimba', 'Kalimba', 'Calme, pour un baptême ou un hommage'], ['sagesse-soleil', 'Sagesse au soleil', 'Paisible'],
    ['ukulele', 'Ukulélé', 'Légère et souriante'], ['ukulele-siffle', 'Ukulélé sifflé', 'Joyeuse, pour un anniversaire'], ['tranche-de-vie', 'Tranche de vie', 'Tendre'],
    ['cafe-doux', 'Café doux', 'Feutrée, pour une soirée'], ['quelque-part', 'Quelque part', 'Rêveuse, pour un mariage'], ['cafe-matin', 'Café du matin', 'Détendue'],
    ['rue-soleil', 'Rue au soleil', 'Entraînante'],
    ['noel-fanfare', 'Nous vous souhaitons un joyeux Noël', 'Fanfare joyeuse, pour un Noël en fête', 'noel'], ['douce-nuit', 'Douce nuit', 'Douce, sur un rythme feutré', 'noel'],
    ['anges-campagnes', 'Les anges dans nos campagnes', 'Paisible, pour la veillée de Noël', 'noel'], ['vive-le-vent', 'Vive le vent', 'Pétillante, pour les enfants', 'noel'],
    ['au-revoir', 'Ce n’est qu’un au revoir', 'Fanfare, pour le Nouvel An ou un départ', 'fete'], ['bonheur-africain', 'Bonheur africain', 'Joyeuse, couleurs d’Afrique', 'fete'],
    ['tape-des-mains', 'Tape des mains', 'Entraînante, pour un anniversaire', 'fete']].map(function (x) { return { id: x[0], name: x[1], mood: x[2], group: x[3] || '' }; });
  S.TRACKS = TRACKS;
  // The block's settings list them by occasion, each group under its heading: Christmas and the
  // celebrations first from December to Epiphany (6 January), last the rest of the year.
  var TRACK_GROUPS = { '': 'Pour toutes les occasions', noel: 'Pour Noël', fete: 'Pour les fêtes' };
  S.trackGroups = function (now) {
    var d = now || new Date(), season = d.getMonth() === 11 || (d.getMonth() === 0 && d.getDate() <= 6);
    return (season ? ['noel', 'fete', ''] : ['', 'fete', 'noel']).map(function (g) {
      return { id: g, name: TRACK_GROUPS[g], tracks: TRACKS.filter(function (x) { return x.group === g; }) };
    });
  };
  function trackSrc(p) {
    if (p && /^https:\/\//.test(p.url || '')) return p.url;   // the organiser's own link first
    if (p && p.track && TRACKS.some(function (x) { return x.id === p.track; })) return '/cartes/musique/' + p.track + '.mp3';
    return '';
  }
  S.trackSrc = trackSrc;
  B.music = {
    name: 'Musique', icon: 'music', group: 'Photos', desc: 'Une musique que l\'invité lance d\'un toucher.',
    variants: [['bouton', 'Bouton']],
    make: function () { return { title: 'Notre chanson', track: 'quelque-part' }; },
    draw: function (b, ctx) {
      var u = trackSrc(b.props || {});
      return F(b, ctx, 'title', 'p', 'st-kicker', 'Titre') + (u ? '<button type="button" class="st-btn" data-music="' + esc(u) + '">' + icon('play') + '<span>Écouter</span></button>' : (ctx.editing ? '<p class="st-note">Choisissez une musique dans les réglages du bloc.</p>' : ''));
    }
  };
  function ornament(kind, flip) {
    var o = {
      fleur: '<svg viewBox="0 0 240 24" aria-hidden="true"><path d="M0 12h96M144 12h96" stroke="currentColor" stroke-width="1"/><path d="M120 4c4 4 4 12 0 16-4-4-4-12 0-16zM108 12c4-4 12-4 16 0-4 4-12 4-16 0zM132 12c-4-4-12-4-16 0 4 4 12 4 16 0z" fill="currentColor" opacity=".85"/></svg>',
      ligne: '<svg viewBox="0 0 240 12" aria-hidden="true"><path d="M20 6h200" stroke="currentColor" stroke-width="1"/><circle cx="120" cy="6" r="3" fill="currentColor"/></svg>',
      vague: '<svg viewBox="0 0 240 16" aria-hidden="true"><path d="M0 8q10-8 20 0t20 0 20 0 20 0 20 0 20 0 20 0 20 0 20 0 20 0 20 0 20 0" fill="none" stroke="currentColor" stroke-width="1.4"/></svg>',
      points: '<svg viewBox="0 0 240 12" aria-hidden="true"><g fill="currentColor"><circle cx="96" cy="6" r="2"/><circle cx="108" cy="6" r="2.5"/><circle cx="120" cy="6" r="3.5"/><circle cx="132" cy="6" r="2.5"/><circle cx="144" cy="6" r="2"/></g></svg>',
      coeur: '<svg viewBox="0 0 240 20" aria-hidden="true"><path d="M30 10h70M140 10h70" stroke="currentColor"/><path d="M120 17s-9-5-9-10a4.5 4.5 0 0 1 9-1.5 4.5 4.5 0 0 1 9 1.5c0 5-9 10-9 10z" fill="currentColor"/></svg>',
      wax: '<svg viewBox="0 0 240 24" aria-hidden="true"><g fill="none" stroke="currentColor" stroke-width="1.4"><circle cx="120" cy="12" r="9"/><circle cx="120" cy="12" r="4"/><circle cx="96" cy="12" r="5"/><circle cx="144" cy="12" r="5"/><path d="M10 12h76M154 12h76"/></g></svg>'
    };
    return '<div class="st-orn' + (flip ? ' flip' : '') + '">' + (o[kind] || o.ligne) + '</div>';
  }
  S.ornament = ornament;
  B.divider = {
    name: 'Ornement', icon: 'leaf', group: 'Mise en page', desc: 'Une séparation élégante entre deux blocs.',
    variants: [['fleur', 'Fleur'], ['ligne', 'Ligne'], ['vague', 'Vague'], ['points', 'Points'], ['coeur', 'Cœur'], ['wax', 'Wax']],
    make: function () { return {}; },
    draw: function (b) { return ornament(b.variant || 'fleur'); }
  };
  B.spacer = {
    name: 'Espace', icon: 'leaf', group: 'Mise en page', desc: 'De l\'air entre deux blocs.',
    variants: [['s', 'Petit'], ['m', 'Moyen'], ['l', 'Grand']],
    make: function () { return {}; },
    draw: function () { return ''; }
  };
  B.footer = {
    name: 'Pied de page', icon: 'heart', group: 'Mise en page', desc: 'Les noms, la date et un dernier mot.',
    variants: [['simple', 'Simple']],
    make: function (ctx) { return { text: ctx.title || '' }; },
    draw: function (b, ctx, f) {
      // « Partager la carte » (173): the guest passes it on, the organiser sees it counted
      return F(b, ctx, 'text', 'p', 'st-foot-t', 'Un dernier mot') + (f.has ? '<p class="st-foot-d">' + esc(f.short) + '</p>' : '') +
        (b.props && b.props.share === false ? '' : '<button type="button" class="st-btn st-btn-ghost" data-share>Partager la carte</button>') +
        '<p class="st-brand">Carte créée avec Marakaj</p>';
    }
  };
  B.free = {
    name: 'Bloc libre', icon: 'star', group: 'Textes', desc: 'Un texte, une photo et un bouton, comme vous voulez.',
    variants: [['photo-haut', 'Photo en haut'], ['photo-cote', 'Photo à côté'], ['texte', 'Sans photo']],
    make: function () { return { title: 'Un titre', body: 'Votre texte.', photo: { stock: 'party-1' }, button: '', href: '' }; },
    draw: function (b, ctx) {
      var p = b.props || {}, v = b.variant || 'photo-haut';
      var words = '<div class="st-free-w">' + F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'body', 'p', 'st-body', 'Texte', true) +
        (p.href && p.button ? '<a class="st-btn" href="' + esc(p.href) + '" target="_blank" rel="noopener">' + esc(p.button) + '</a>' : (ctx.editing && p.button ? '<span class="st-btn">' + esc(p.button) + '</span>' : '')) + '</div>';
      return v === 'texte' ? words : '<div class="st-free">' + pic(p.photo, ctx, 'st-free-ph', 'photo', 1000) + words + '</div>';
    }
  };
  B.button = {
    name: 'Bouton', icon: 'star', group: 'Textes', desc: 'Un lien : liste de cadeaux, page, numéro…',
    variants: [['plein', 'Plein'], ['contour', 'Contour']],
    make: function () { return { label: 'Voir la liste de cadeaux', href: '' }; },
    draw: function (b, ctx) {
      var p = b.props || {};
      if (!p.href && !ctx.editing) return '';
      return '<a class="st-btn' + (b.variant === 'contour' ? ' ghost' : '') + '"' + (p.href ? ' href="' + esc(p.href) + '" target="_blank" rel="noopener"' : '') + '><span data-f="label">' + esc(p.label || 'Bouton') + '</span></a>' + (ctx.editing && !p.href ? '<p class="st-note">Ajoutez le lien dans les réglages du bloc.</p>' : '');
    }
  };
  B.faq = {
    name: 'Questions', icon: 'info', group: 'Textes', desc: 'Les questions que vos invités se posent.',
    variants: [['liste', 'Liste']],
    make: function () { return { title: 'Vos questions', items: [{ q: 'Les enfants sont-ils invités ?', a: 'Oui, avec plaisir !' }, { q: 'Où se garer ?', a: 'Un parking est prévu à l\'entrée.' }] }; },
    draw: function (b, ctx) {
      var l = items(b, 'items');
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + '<div class="st-faq">' + l.map(function (it, i) {
        return '<details data-i="' + i + '"' + (ctx.editing ? ' open' : '') + '><summary>' + F(b, ctx, 'items.' + i + '.q', 'span', 'st-faq-q', 'La question') + '</summary>' + F(b, ctx, 'items.' + i + '.a', 'p', 'st-faq-a', 'La réponse', true) + '</details>';
      }).join('') + '</div>' + addBtn(ctx, b, 'items', '+ Une question');
    }
  };
  B.menu = {
    name: 'Menu du repas', icon: 'food', group: 'Le jour', desc: 'Entrées, plats, desserts, boissons.',
    variants: [['carte', 'Carte de menu']],
    make: function () { return { title: 'Le menu', items: [{ title: 'Entrées', text: 'Salade composée · Brochettes' }, { title: 'Plats', text: 'Riz gras · Poulet braisé · Tô' }, { title: 'Desserts', text: 'Gâteau des mariés' }] }; },
    draw: function (b, ctx) {
      var l = items(b, 'items');
      return '<div class="st-box st-menu">' + F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + ornament('ligne') + l.map(function (it, i) {
        return '<div class="st-menu-it" data-i="' + i + '">' + F(b, ctx, 'items.' + i + '.title', 'b', 'st-menu-t', 'Service') + F(b, ctx, 'items.' + i + '.text', 'p', 'st-menu-x', 'Les plats', true) + '</div>';
      }).join('') + addBtn(ctx, b, 'items', '+ Un service') + '</div>';
    }
  };
  B.story = {
    name: 'Notre histoire', icon: 'heart', group: 'Textes', desc: 'Les grandes dates de votre histoire.',
    variants: [['frise', 'Frise']],
    make: function () { return { title: 'Notre histoire', items: [{ date: '2019', title: 'La rencontre', text: 'Un soir de festival à Bobo.' }, { date: '2024', title: 'La demande', text: 'Sous le baobab de la cour familiale.' }] }; },
    draw: function (b, ctx) {
      var l = items(b, 'items');
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + '<ol class="st-story">' + l.map(function (it, i) {
        it = it || {};
        return '<li data-i="' + i + '">' + F(b, ctx, 'items.' + i + '.date', 'span', 'st-story-d', 'Date') + '<div>' + F(b, ctx, 'items.' + i + '.title', 'b', 'st-story-t', 'Titre') + F(b, ctx, 'items.' + i + '.text', 'p', 'st-story-x', 'Le récit', true) +
          (it.photo ? pic(it.photo, ctx, 'st-story-ph', 'items.' + i + '.photo', 700) : '') + '</div></li>';
      }).join('') + '</ol>' + addBtn(ctx, b, 'items', '+ Une date');
    }
  };
  B.dresscode = {
    name: 'Tenue', icon: 'dress', group: 'Le jour', desc: 'Le code vestimentaire et ses couleurs.',
    variants: [['pastilles', 'Pastilles']],
    make: function () { return { title: 'La tenue', text: 'Pagne de la famille : wax vert et or.', colors: ['#0f6b4f', '#c9a24a', '#fbf5e8'] }; },
    draw: function (b, ctx) {
      var c = items(b, 'colors').filter(isHex);
      return F(b, ctx, 'title', 'h2', 'st-h2', 'Titre') + F(b, ctx, 'text', 'p', 'st-body', 'Le code vestimentaire', true) + (c.length ? '<div class="st-swatches">' + c.map(function (x) { return '<span style="background:' + x + '"></span>'; }).join('') + '</div>' : '');
    }
  };

  // ------------------------------------------------------------ the scenes
  // The animated cards' living pictures (172), drawn behind a block by
  // /evenements/scenes.js, loaded only when a card has one. « tone » says
  // whether the picture is light or dark: the veil and the words follow it.
  // The « lx- » ones are painted by the phone's graphics chip: Marakaj Pro.
  var SCENES = [
    ['silk', 'Soie', 'light'], ['garden', 'Jardin fleuri', 'light'], ['orchard', 'Verger en fleurs', 'light'], ['sky', 'Ciel du soir', 'light'],
    ['savanna', 'Savane sous la lune', 'light'], ['loom', 'Métier à tisser', 'dark'], ['weave', 'Bandes tissées', 'dark'], ['blobs', 'Formes douces', 'light'],
    ['velvet', 'Velours', 'dark'], ['party', 'Confettis', 'light'], ['sahel', 'Sahel', 'dark'], ['ocean', 'Océan', 'dark'], ['lotus', 'Étang aux lotus', 'dark'],
    ['forest', 'Forêt', 'dark'], ['sakura', 'Cerisiers', 'light'], ['sunflowers', 'Tournesols', 'light'], ['lanterns', 'Lanternes', 'dark'],
    ['roses', 'Roseraie', 'light'], ['desert', 'Désert', 'dark'], ['champagne', 'Champagne', 'light'], ['butterflies', 'Papillons', 'light'],
    ['globe', 'Village sous la neige', 'light'], ['snowfall', 'Neige', 'light'], ['fireworks', 'Feux d’artifice', 'dark'], ['aurora', 'Aurore boréale', 'dark'],
    ['lx-savane', 'Savane d’or', 'dark'], ['lx-lotus', 'Étang de lotus', 'dark'], ['lx-foret', 'Forêt enchantée', 'dark'], ['lx-cerisiers', 'Paravent de cerisiers', 'light'],
    ['lx-tournesols', 'Champ d’or', 'dark'], ['lx-lanternes', 'Nuit des lanternes', 'dark'], ['lx-roseraie', 'Velours & roses', 'dark'], ['lx-dunes', 'Caravane des dunes', 'dark'],
    ['lx-rivage', 'Carte du rivage', 'dark'], ['lx-champagne', 'Champagne Gatsby', 'dark'], ['lx-herbier', 'Herbier aux papillons', 'light'], ['lx-givre', 'Fenêtre givrée', 'dark'],
    ['lx-feux', 'Grand soir', 'dark'], ['lx-aurore', 'Boréale', 'dark']
  ].map(function (x) { return { id: x[0], name: x[1], tone: x[2], premium: x[0].indexOf('lx-') === 0 }; });
  var SCENE = {}; SCENES.forEach(function (x) { SCENE[x.id] = x; });
  S.SCENES = SCENES; S.SCENE = SCENE;
  // ------------------------------------------------------------- the films
  // Filmed places behind a block (owner, for Phanuel & Esperance: « the
  // animated part of the card as great as it has been generated by Runway,
  // with nice wedding places, flowers »): a short silent loop, its first
  // picture shown until it plays, played only while on screen. « only »: a
  // card's own films (made for it), offered in Studio on that card alone;
  // drawn on any card whose document names them.
  var FILMS = [
    ['pe-jardin', 'Arche au jardin', 'dark', 'phanuel-esperance-e9b6'],
    ['pe-eglise', 'Allée de l’église', 'dark', 'phanuel-esperance-e9b6'],
    ['pe-soiree', 'Dîner aux lanternes', 'dark', 'phanuel-esperance-e9b6'],
    ['pe-fleurs', 'Bouquet aux bougies', 'light', 'phanuel-esperance-e9b6']
  ].map(function (x) { return { id: x[0], name: x[1], tone: x[2], only: x[3] || null, src: '/cartes/films/' + x[0] + '.mp4', poster: '/cartes/films/' + x[0] + '.jpg' }; });
  var FILM = {}; FILMS.forEach(function (x) { FILM[x.id] = x; });
  S.FILMS = FILMS; S.FILM = FILM;
  S.filmsFor = function (slug) { return FILMS.filter(function (x) { return !x.only || x.only === slug; }); };
  // the veil over a scene: its colour (the scene's tone unless chosen) and its strength
  function sceneVeil(s) {
    var sc = s.bg === 'film' ? FILM[s.film] : SCENE[s.scene], tone = s.veil === 'light' || s.veil === 'dark' ? s.veil : (sc ? sc.tone : 'dark');
    return { tone: tone, dim: s.dim != null ? Math.max(0, Math.min(0.85, +s.dim)) : (tone === 'light' ? 0.45 : 0.3) };
  }
  S.sceneVeil = sceneVeil;

  // ------------------------------------------------------------------ render
  var PAD = { S: 'st-pad-s', M: '', L: 'st-pad-l' };
  function blockStyle(b) {
    var s = b.style || {}, cls = [], css = '';
    var bg = s.bg || (b.type === 'cover' && (b.variant || 'plein') === 'plein' ? 'none' : 'paper');
    if (bg === 'scene' && s.scene && SCENE[s.scene]) cls.push('st-bg-scene', 'st-scene-' + sceneVeil(s).tone);
    else if (bg === 'film' && s.film && FILM[s.film]) cls.push('st-bg-scene', 'st-bg-film', 'st-scene-' + sceneVeil(s).tone);
    else if (bg === 'photo' && s.bgPhoto) cls.push('st-bg-photo');
    else if (isHex(bg)) { css += '--bg:' + bg + ';--ink-b:' + (contrast('#ffffff', bg) >= contrast('#151515', bg) ? '#ffffff' : '#151515') + ';'; cls.push('st-bg-hex'); }
    else cls.push('st-bg-' + ({ paper: 'paper', soft: 'soft', accent: 'accent', back: 'back', none: 'none', ink: 'ink' }[bg] || 'paper'));
    if (s.align) cls.push('st-al-' + ({ left: 'l', center: 'c', right: 'r' }[s.align] || 'c'));
    if (s.pad && PAD[s.pad] != null) cls.push(PAD[s.pad]);
    if (s.size && SIZES[s.size]) css += '--fs:' + SIZES[s.size] + 'em;';
    if (s.ink) css += 'color:' + colorRef(s.ink) + ';';
    if (s.motif) cls.push('st-motif');
    if (s.sep && s.sep !== 'none') cls.push('st-sep');
    // its buttons (179): a colour, a look, a shape, a size, the full width —
    // chosen by a long press on one of them; else the card's buttons
    var bt = s.btn && typeof s.btn === 'object' ? s.btn : null;
    if (bt) {
      var role = { accent: ['var(--st-accent)', 'var(--st-on-accent)'], ink: ['var(--st-ink)', 'var(--st-paper)'], paper: ['var(--st-paper)', 'var(--st-ink)'], white: ['#ffffff', '#151515'], black: ['#111111', '#ffffff'] }[bt.c];
      if (isHex(bt.c)) css += '--st-button:' + bt.c + ';--st-on-button:' + (contrast('#ffffff', bt.c) >= contrast('#151515', bt.c) ? '#ffffff' : '#151515') + ';';
      else if (role) css += '--st-button:' + role[0] + ';--st-on-button:' + role[1] + ';';
      if (isHex(bt.c) || role) cls.push('st-bc');
      if (bt.look === 'contour' || bt.look === 'texte') cls.push('st-bl-' + bt.look);
      if (bt.shape === 'pilule' || bt.shape === 'carre' || bt.shape === 'doux') cls.push('st-bs-' + bt.shape);
      if (bt.size === 'L' || bt.size === 'S') cls.push('st-bz-' + bt.size);
      if (bt.full) cls.push('st-bw-full');
    }
    return { cls: cls.join(' '), css: css };
  }
  S.renderBlock = function (b, ctx, f) {
    var def = B[b.type]; if (!def) return '';
    f = f || facts(ctx);
    var inner;
    try { inner = def.draw(b, ctx, f); } catch (e) { inner = ctx.editing ? '<p class="st-note">Ce bloc ne peut pas être affiché.</p>' : ''; }
    if (!inner && !ctx.editing && b.type !== 'spacer') return '';
    var st = blockStyle(b), s = b.style || {};
    var bgPh = s.bg === 'photo' && s.bgPhoto ? '<div class="st-bgph" style="background-image:url(\'' + esc(cssUrl(picSrc(s.bgPhoto, ctx, 1600))) + '\');' + (Array.isArray(s.bgPhoto.pos) ? 'background-position:' + s.bgPhoto.pos[0] + '% ' + s.bgPhoto.pos[1] + '%;' : '') + '"></div><div class="st-bgveil" style="opacity:' + (s.dim != null ? Math.max(0, Math.min(0.85, +s.dim)) : 0.45) + '"></div>' : '';
    if (s.bg === 'film' && s.film && FILM[s.film]) {
      var fv = sceneVeil(s), fm = FILM[s.film];
      bgPh = '<div class="st-film" aria-hidden="true"><video muted loop playsinline preload="none" poster="' + esc(fm.poster) + '" data-film="' + esc(fm.src) + '"></video></div>' +
        '<div class="st-bgveil st-veil-' + fv.tone + '" style="opacity:' + fv.dim + '"></div>';
    }
    if (s.bg === 'scene' && s.scene && SCENE[s.scene]) {
      var vl = sceneVeil(s);
      bgPh = '<div class="st-scene" data-scene="' + esc(s.scene) + '" aria-hidden="true"></div><div class="st-bgveil st-veil-' + vl.tone + '" style="opacity:' + vl.dim + '"></div>';
    }
    return '<section class="st-b st-t-' + esc(b.type) + ' v-' + esc(b.variant || (def.variants[0] && def.variants[0][0]) || 'base') + ' ' + st.cls + (b.hidden ? ' is-hidden' : '') + '" data-bid="' + esc(b.id) + '" data-type="' + esc(b.type) + '"' + (st.css ? ' style="' + st.css + '"' : '') + '>' +
      bgPh + (s.sep && s.sep !== 'none' ? ornament(s.sep) : '') + '<div class="st-in">' + inner + '</div></section>';
  };
  S.render = function (doc, ctx) {
    var f = facts(ctx), blocks = (doc && Array.isArray(doc.blocks)) ? doc.blocks : [];
    return blocks.filter(function (b) { return b && B[b.type] && (ctx.editing || !b.hidden); }).map(function (b) { return S.renderBlock(b, ctx, f); }).join('');
  };
  // The theme on the card's root: the six colours, the three fonts, the corners, the motif, the motion.
  S.applyTheme = function (root, theme) {
    theme = theme || {};
    var c = colorsOf(theme), fo = theme.fonts || {}, st = root.style;
    ['back', 'paper', 'ink', 'accent', 'soft', 'line', 'onAccent', 'onBack', 'button', 'onButton'].forEach(function (k) { st.setProperty('--st-' + k.replace(/[A-Z]/g, function (m) { return '-' + m.toLowerCase(); }), c[k]); });
    // the accent as text, where it reads (else the background's own text colour)
    var on = function (bg, alt) { return contrast(c.accent, bg) >= 2.6 ? c.accent : alt; };
    st.setProperty('--st-a-paper', on(c.paper, c.ink)); st.setProperty('--st-a-soft', on(c.soft, c.ink));
    st.setProperty('--st-a-back', on(c.back, c.onBack)); st.setProperty('--st-a-ink', on(c.ink, c.paper));
    st.setProperty('--st-display', fontOf(fo.display, 'display'));
    st.setProperty('--st-body', fontOf(fo.body, 'body'));
    st.setProperty('--st-script', fontOf(fo.script, 'script'));
    loadFonts([fo.display || 'cormorant', fo.body || 'montserrat', fo.script || 'great-vibes']);
    var m = theme.motif && MOTIFS[theme.motif.id] ? theme.motif : null;
    st.setProperty('--st-motif', m ? motifCss(m.id, c.accent) : 'none');
    st.setProperty('--st-motif-size', m ? (MOTIFS[m.id].tile * (m.scale ? Math.max(0.5, Math.min(2.5, +m.scale)) : 1)) + 'px' : '0px');
    st.setProperty('--st-motif-o', m ? String(m.opacity != null ? Math.max(0.03, Math.min(0.6, +m.opacity)) : 0.12) : '0');
    root.classList.remove('st-r-droit', 'st-r-doux', 'st-r-rond', 'st-m-aucune', 'st-m-douce', 'st-m-vivante', 'st-motif-all', 'st-decor-table');
    root.classList.add('st-r-' + ({ droit: 'droit', doux: 'doux', rond: 'rond' }[theme.corners] || 'doux'));
    root.classList.add('st-m-' + ({ aucune: 'aucune', douce: 'douce', vivante: 'vivante' }[theme.motion] || 'douce'));
    if (m && m.all) root.classList.add('st-motif-all');
    // the card laid on its table, on a phone too (a classic card's look, kept
    // when Studio reads it): only a card whose theme says so — none before
    if (theme.decor === 'table') root.classList.add('st-decor-table');
  };

  // ------------------------------------------------------------- behaviour
  function api(ctx, fn, body) {
    var a = ctx.api || {};
    if (!a.url || !a.key) return Promise.reject(new Error('Pas de serveur.'));
    return fetch(a.url.replace(/\/+$/, '') + '/rest/v1/rpc/' + fn, { method: 'POST', headers: { 'Content-Type': 'application/json', apikey: a.key, Authorization: 'Bearer ' + a.key }, body: JSON.stringify(body) })
      .then(function (r) { return r.json().then(function (j) { if (!r.ok) throw new Error((j && (j.message || j.hint)) || 'Refusé.'); return j; }, function () { if (!r.ok) throw new Error('Refusé.'); return null; }); });
  }
  S.api = api;
  function toast(root, msg) {
    var t = document.querySelector('.st-toast');
    if (!t) { t = document.createElement('div'); t.className = 'st-toast'; t.setAttribute('role', 'status'); document.body.appendChild(t); }
    t.textContent = msg; t.classList.add('on'); clearTimeout(toast.t);
    toast.t = setTimeout(function () { t.classList.remove('on'); }, Math.max(2600, String(msg).length * 60));   // time to read it
  }
  S.toast = toast;
  function shrink(file, max, done) {
    var url = URL.createObjectURL(file), im = new Image();
    im.onload = function () {
      var k = Math.min(1, max / Math.max(im.width, im.height)), c = document.createElement('canvas');
      c.width = Math.round(im.width * k); c.height = Math.round(im.height * k); c.getContext('2d').drawImage(im, 0, 0, c.width, c.height);
      URL.revokeObjectURL(url); c.toBlob(function (b) { done(b, c); }, 'image/jpeg', 0.84);
    };
    im.onerror = function () { URL.revokeObjectURL(url); done(null); }; im.src = url;
  }
  S.shrink = shrink;
  function ics(ctx, f) {
    if (!f.start) return null;
    var p = function (n) { return ('0' + n).slice(-2); }, d = f.start, e = new Date(d.getTime() + 4 * 3600e3);
    // in UTC (« Z »): the phone's calendar shows it at its own hour — 10 h in Ouagadougou is 5 h in New York
    var fmt = function (x) { return x.getUTCFullYear() + p(x.getUTCMonth() + 1) + p(x.getUTCDate()) + 'T' + p(x.getUTCHours()) + p(x.getUTCMinutes()) + '00Z'; };
    return ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Marakaj//Carte//FR', 'BEGIN:VEVENT', 'UID:' + (ctx.slug || 'carte') + '@marakaj.com', 'DTSTAMP:' + fmt(new Date()),
      'DTSTART:' + fmt(d), 'DTEND:' + fmt(e), 'SUMMARY:' + (ctx.title || 'Invitation').replace(/[,;]/g, ' '), 'LOCATION:' + (ctx.place || '').replace(/[,;]/g, ' '),
      'URL:' + location.origin + '/e/' + (ctx.slug || ''), 'END:VEVENT', 'END:VCALENDAR'].join('\r\n');
  }
  // Countdowns, copy buttons, the calendar, the answer form, the album, videos, music.
  S.wire = function (root, ctx, doc) {
    var f = facts(ctx);
    clearInterval(root._cd);
    var cds = root.querySelectorAll('[data-cd]');
    if (cds.length && f.start) {
      var tick = function () {
        var ms = f.start - Date.now(), v = [Math.floor(ms / 864e5), Math.floor(ms / 36e5) % 24, Math.floor(ms / 6e4) % 60, Math.floor(ms / 1e3) % 60];
        Array.prototype.forEach.call(cds, function (cd) {
          if (ms <= 0) { var blk = cd.closest('[data-bid]'), b = doc && doc.blocks.filter(function (x) { return x.id === (blk && blk.getAttribute('data-bid')); })[0]; cd.innerHTML = '<p class="st-h2">' + esc((b && b.props && b.props.doneText) || 'C\'est aujourd\'hui !') + '</p>'; return; }
          Array.prototype.forEach.call(cd.querySelectorAll('[data-u]'), function (x) { var i = +x.getAttribute('data-u'); x.textContent = i ? ('0' + v[i]).slice(-2) : v[i]; });
        });
      };
      tick(); root._cd = setInterval(tick, 1000);
    }
    if (ctx.editing) return;
    root.addEventListener('click', function (e) {
      var c = e.target.closest('[data-copy]');
      if (c) { var t = c.getAttribute('data-copy'), p = navigator.clipboard && navigator.clipboard.writeText ? navigator.clipboard.writeText(t) : Promise.reject(); p.then(function () { toast(root, 'Copié : ' + t); }, function () { toast(root, t); }); return; }
      var cal = e.target.closest('[data-cal]');
      if (cal) { var s = ics(ctx, f); if (!s) return; var a = document.createElement('a'); a.href = 'data:text/calendar;charset=utf-8,' + encodeURIComponent(s); a.download = (ctx.slug || 'invitation') + '.ics'; document.body.appendChild(a); a.click(); a.remove(); return; }
      var yt = e.target.closest('[data-yt]');
      if (yt && !yt.querySelector('iframe')) { yt.innerHTML = '<iframe src="https://www.youtube-nocookie.com/embed/' + encodeURIComponent(yt.getAttribute('data-yt')) + '?autoplay=1&rel=0" title="Vidéo" allow="autoplay; encrypted-media; picture-in-picture" allowfullscreen></iframe>'; return; }
      var sh = e.target.closest('[data-share]');
      if (sh && !ctx.editing) {
        // the guest passes it on with the card's own invitation (the link inside, the preview made from it)
        var link = location.origin + '/e/' + encodeURIComponent(ctx.slug || '');
        var beacon = function () { if (ctx.slug && !ctx.demo) try { navigator.sendBeacon('/e/' + encodeURIComponent(ctx.slug) + '/partage'); } catch (x) {} };
        if (navigator.share) navigator.share({ title: shareOf(doc, ctx).title, text: S.shareMessage(doc, ctx, link, false) }).then(beacon, function () {});
        else { beacon(); location.href = 'https://wa.me/?text=' + encodeURIComponent(S.shareMessage(doc, ctx, link, true)); }
      }
      var mu = e.target.closest('[data-music]');
      if (mu) { var au = mu._a || (mu._a = new Audio(mu.getAttribute('data-music'))); if (au.paused) { au.play(); mu.querySelector('span').textContent = 'Pause'; } else { au.pause(); mu.querySelector('span').textContent = 'Écouter'; } }
    });
    // « Confirmer ma présence » on a design's sample: the guests confirm on the real card
    root.addEventListener('click', function (e) {
      var a = e.target.closest('[data-presence]');
      if (a && (ctx.demo || !ctx.slug)) { e.preventDefault(); toast(root, 'Aperçu : vos invités confirment leur présence sur la vraie carte.'); }
    });
    // the guests' album (155/183): to look at, each photo opened full size and downloaded
    Array.prototype.forEach.call(root.querySelectorAll('[data-album]'), function (box) {
      var grid = box.querySelector('.st-album-g'), say = box.querySelector('.st-done');
      var full = function (key) { return ctx.uploads + '/v1/public/objects/' + encodeURIComponent(key); };
      api(ctx, 'event_album', { p_slug: ctx.slug, p_preview: ctx.preview || null }).then(function (l) {
        var list = (Array.isArray(l) ? l : []).filter(function (p) { return p && p.key; });
        if (!list.length) { say.textContent = 'Les photos des invités confirmés s’afficheront ici.'; return; }
        list.forEach(function (p, i) {
          var d = document.createElement('figure');
          d.innerHTML = '<button type="button" class="st-album-open" aria-label="Ouvrir la photo en grand"><img alt="" loading="lazy"></button><figcaption></figcaption>';
          d.querySelector('img').src = picSrc({ key: p.key }, ctx, 400);
          d.querySelector('figcaption').textContent = p.guest || 'Un invité';
          d.querySelector('button').addEventListener('click', function () { S.lightbox(list.map(function (x) { return { src: full(x.key), name: x.guest || 'Un invité', file: (ctx.slug || 'photo') + '-' + x.key.split('/').pop() }; }), i); });
          grid.appendChild(d);
        });
      }, function () {});
    });
  };
  // A photo full size (183), with « Télécharger »: the uploads Worker is another address, so
  // the file is fetched and saved under its name (an <a download> of another site is ignored);
  // when the fetch is refused, the photo opens in a new tab, to be saved from there.
  S.download = function (src, name) {
    var open = function () { window.open(src, '_blank', 'noopener'); };
    if (!window.fetch || !window.URL || !URL.createObjectURL) { open(); return Promise.resolve(false); }
    return fetch(src, { mode: 'cors' }).then(function (r) { if (!r.ok) throw new Error('refusé'); return r.blob(); }).then(function (blob) {
      var u = URL.createObjectURL(blob), a = document.createElement('a');
      a.href = u; a.download = name || 'photo.jpg'; document.body.appendChild(a); a.click(); a.remove();
      setTimeout(function () { URL.revokeObjectURL(u); }, 4000);
      return true;
    }).catch(function () { open(); return false; });
  };
  S.lightbox = function (items, at) {
    var lb = document.querySelector('.st-lb');
    if (!lb) {
      lb = document.createElement('div'); lb.className = 'st-lb'; lb.setAttribute('role', 'dialog'); lb.setAttribute('aria-modal', 'true'); lb.setAttribute('aria-label', 'Photo');
      lb.innerHTML = '<img alt=""><p class="st-lb-n"></p><div class="st-lb-bar"><button type="button" data-lb="prev" aria-label="Photo précédente">‹</button><a href="#" data-lb="dl" class="st-lb-dl">Télécharger</a><button type="button" data-lb="next" aria-label="Photo suivante">›</button><button type="button" data-lb="close">Fermer</button></div>';
      document.body.appendChild(lb);
      lb.addEventListener('click', function (e) {
        var k = e.target.closest('[data-lb]'), w = lb._w;
        if (!k) { if (e.target === lb) lb.classList.remove('on'); return; }
        e.preventDefault();
        var what = k.getAttribute('data-lb');
        if (what === 'close') lb.classList.remove('on');
        else if (what === 'prev' || what === 'next') { w.at = (w.at + (what === 'next' ? 1 : w.items.length - 1)) % w.items.length; show(); }
        else if (what === 'dl') { var it = w.items[w.at]; k.textContent = 'Téléchargement…'; S.download(it.src, it.file).then(function () { k.textContent = 'Télécharger'; }); }
      });
      document.addEventListener('keydown', function (e) { if (!lb.classList.contains('on')) return; if (e.key === 'Escape') lb.classList.remove('on'); if (e.key === 'ArrowRight') lb.querySelector('[data-lb=next]').click(); if (e.key === 'ArrowLeft') lb.querySelector('[data-lb=prev]').click(); });
    }
    var show = function () {
      var w = lb._w, it = w.items[w.at];
      lb.querySelector('img').src = it.src;
      lb.querySelector('.st-lb-n').textContent = it.name || '';
      var dl = lb.querySelector('[data-lb=dl]'); dl.setAttribute('href', it.src); dl.setAttribute('download', it.file || 'photo.jpg');
      Array.prototype.forEach.call(lb.querySelectorAll('[data-lb=prev], [data-lb=next]'), function (x) { x.hidden = w.items.length < 2; });
    };
    lb._w = { items: items, at: at || 0 };
    show(); lb.classList.add('on');
  };
  // Blocks appear as they come into view (motion « douce » and « vivante »).
  S.motion = function (root) {
    if (!('IntersectionObserver' in window) || root.classList.contains('st-m-aucune') || window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      Array.prototype.forEach.call(root.querySelectorAll('.st-b'), function (b) { b.classList.add('in'); }); return;
    }
    var io = new IntersectionObserver(function (es) { es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); } }); }, { rootMargin: '0px 0px -8% 0px' });
    Array.prototype.forEach.call(root.querySelectorAll('.st-b'), function (b) { io.observe(b); });
  };
  // The scenes behind the blocks (172): /evenements/scenes.js, loaded once,
  // the first time a card has one. A redraw (the editor redraws on every
  // change) keeps a scene that is still there — the same block, the same
  // picture, the same colours: its canvases move into the new block, and
  // the graphics chip is not asked to start again.
  var live = [], sceneJs = null;
  function loadScenes() {
    if (window.MaraScenes) return Promise.resolve(window.MaraScenes);
    if (!sceneJs) sceneJs = new Promise(function (ok, ko) {
      var t = document.createElement('script'); t.src = '/evenements/scenes.js'; t.async = true;
      t.onload = function () { if (window.MaraScenes) ok(window.MaraScenes); else ko(new Error('scenes')); };
      t.onerror = function () { sceneJs = null; ko(new Error('scenes')); };
      document.head.appendChild(t);
    });
    return sceneJs;
  }
  // Petals falling over the whole card (181): the owner, on a card whose
  // cherry trees were only on its cover: « at least the flowers falling down
  // to the bottom and not only 1 type of color ». theme.fall 'petales': one
  // canvas over the screen (the guests' touches go through it), petals and
  // small blossoms in several colours — the accent lightened, white, pink,
  // lilac, peach, a pale gold — drifting down the whole way as one scrolls.
  // None for « reduce motion »; asleep while the page is hidden.
  var fallers = [];
  S.fall = function (root, theme) {
    var on = !!(theme && theme.fall === 'petales') && !(window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches);
    var cur = fallers.filter(function (x) { return x.root === root; })[0];
    var acc = colorsOf(theme || {}).accent, key = on ? acc : '';
    if (cur && cur.key === key) return;
    if (cur) { cur.stop(); fallers.splice(fallers.indexOf(cur), 1); }
    if (!on) return;
    var cv = document.createElement('canvas'); cv.className = 'st-fall'; cv.setAttribute('aria-hidden', 'true');
    document.body.appendChild(cv);
    var g = cv.getContext('2d'), W = 0, H = 0, dpr = Math.min(2, window.devicePixelRatio || 1), run = true, raf = 0;
    var cols = [mix(acc, '#ffffff', 0.35), mix(acc, '#ffffff', 0.6), '#ffffff', '#ffc2d6', '#f7a8c4', '#d9c2f0', '#ffd3b6', '#f9e7a8'];
    var R = function () { return Math.random(); }, P = [];
    function size() { W = window.innerWidth; H = window.innerHeight; cv.width = W * dpr; cv.height = H * dpr; g.setTransform(dpr, 0, 0, dpr, 0, 0); }
    function one(top) { return { x: R() * W, y: top ? -20 - R() * H * 0.3 : R() * H, s: 4 + R() * 6, v: 18 + R() * 30, sw: 10 + R() * 26, ph: R() * 6.28, sp: 0.6 + R() * 1.6, c: cols[(R() * cols.length) | 0], fl: R() < 0.28 }; }
    size(); var n = Math.round(Math.min(46, 18 + W / 22)); for (var i = 0; i < n; i++) P.push(one(false));
    var last = performance.now(), sy = window.scrollY;
    function draw(now) {
      if (!run) return;
      var dt = Math.min(0.05, (now - last) / 1000); last = now;
      var dy = window.scrollY - sy; sy = window.scrollY;   // scrolling carries them a little, as air does
      g.clearRect(0, 0, W, H);
      P.forEach(function (q, k) {
        q.y += q.v * dt - dy * 0.15; q.ph += q.sp * dt;
        var x = q.x + Math.sin(q.ph) * q.sw;
        if (q.y > H + 20 || q.y < -60) { P[k] = one(true); return; }
        g.save(); g.translate(x, q.y); g.rotate(q.ph * 0.8); g.globalAlpha = 0.9; g.fillStyle = q.c;
        if (q.fl) {   // a small blossom: five petals and a heart
          for (var j = 0; j < 5; j++) { g.rotate(1.2566); g.beginPath(); g.ellipse(0, -q.s * 0.75, q.s * 0.45, q.s * 0.7, 0, 0, 6.2832); g.fill(); }
          g.fillStyle = '#f6d36b'; g.beginPath(); g.arc(0, 0, q.s * 0.28, 0, 6.2832); g.fill();
        } else {      // a petal turning in the air
          g.scale(1, 0.35 + 0.65 * Math.abs(Math.cos(q.ph * 1.3)));
          g.beginPath(); g.moveTo(0, -q.s); g.quadraticCurveTo(q.s, -q.s * 0.2, 0, q.s); g.quadraticCurveTo(-q.s, -q.s * 0.2, 0, -q.s); g.fill();
        }
        g.restore();
      });
      raf = requestAnimationFrame(draw);
    }
    function vis() { if (document.hidden) { cancelAnimationFrame(raf); } else if (run) { last = performance.now(); raf = requestAnimationFrame(draw); } }
    window.addEventListener('resize', size); document.addEventListener('visibilitychange', vis);
    raf = requestAnimationFrame(draw);
    fallers.push({ root: root, key: key, stop: function () { run = false; cancelAnimationFrame(raf); window.removeEventListener('resize', size); document.removeEventListener('visibilitychange', vis); cv.remove(); } });
  };
  // The films (above): each loop loaded and played only while its block is
  // on screen, paused off it; « reduce motion »: the first picture only.
  // Paused by the phone (a call, another app, the screen off, a battery
  // saver that refuses a film until the screen is touched — the owner:
  // « Motion stopped »): the films on screen start again when the page is
  // back, at the first touch, and when one stops without being asked to.
  var filmIo = null, onScreen = [];
  function filmPlay(v) {
    if (!v.isConnected || document.visibilityState === 'hidden') return;
    if (!v.getAttribute('src')) { v.setAttribute('src', v.getAttribute('data-film')); v.preload = 'auto'; }
    v.muted = true; v.defaultMuted = true; v.playsInline = true;
    var p = v.play();
    if (p && p.then) p.then(function () { v._why = 'joue'; diag(); }, function (e) { v._why = (e && e.name) || 'refusé'; diag(); });
  }
  // « ?diag=1 »: what the phone says about each film, on the card itself
  // (the owner: « Still no motion » — said by the phone, not guessed).
  var diagOn = /[?&]diag=1/.test(location.search), diagEl = null;
  function diag() {
    if (!diagOn) return;
    if (!diagEl) { diagEl = document.createElement('pre'); diagEl.style.cssText = 'position:fixed;left:6px;right:6px;bottom:6px;z-index:99;margin:0;padding:8px;max-height:45vh;overflow:auto;background:rgba(0,0,0,.82);color:#9f9;font:11px/1.35 monospace;white-space:pre-wrap;border-radius:8px;pointer-events:none'; document.body.appendChild(diagEl); }
    var mm = function (q) { return window.matchMedia && window.matchMedia(q).matches ? 'oui' : 'non'; };
    var c = navigator.connection || {};
    var lines = ['page: ' + document.visibilityState + ' · animations réduites: ' + mm('(prefers-reduced-motion: reduce)') + ' · économie de données: ' + (c.saveData ? 'oui' : 'non') + ' · activation: ' + (navigator.userActivation ? (navigator.userActivation.hasBeenActive ? 'oui' : 'non') : '?'),
      'navigateur: ' + navigator.userAgent.replace(/^Mozilla\/5\.0 /, '').slice(0, 140)];
    Array.prototype.forEach.call(document.querySelectorAll('video[data-film]'), function (v, i) {
      var e = v.error;
      lines.push('film ' + (i + 1) + ' ' + (v.getAttribute('data-film') || '').split('/').pop() + ': ' + (onScreen.indexOf(v) >= 0 ? 'à l’écran' : 'hors écran') +
        ' · src ' + (v.getAttribute('src') ? 'oui' : 'non') + ' · prêt ' + v.readyState + ' · réseau ' + v.networkState + ' · ' + (v.paused ? 'en pause' : 'joue') +
        ' · t=' + v.currentTime.toFixed(1) + (e ? ' · ERREUR ' + e.code + (e.message ? ' ' + e.message : '') : '') + (v._why ? ' · play(): ' + v._why : ''));
    });
    diagEl.textContent = lines.join('\n');
  }
  if (diagOn) setInterval(diag, 1000);
  function filmsAgain() { onScreen = onScreen.filter(function (v) { return v.isConnected; }); onScreen.forEach(function (v) { if (v.paused) filmPlay(v); }); }
  S.films = function (root) {
    var vids = root.querySelectorAll('video[data-film]');
    if (!vids.length) return;
    var still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (still || !('IntersectionObserver' in window)) return;
    if (!filmIo) {
      filmIo = new IntersectionObserver(function (es) {
        es.forEach(function (e) {
          var v = e.target, i = onScreen.indexOf(v);
          if (e.isIntersecting) { if (i < 0) onScreen.push(v); filmPlay(v); }
          else { if (i >= 0) onScreen.splice(i, 1); if (!v.paused) v.pause(); }
        });
      }, { rootMargin: '25% 0px' });
      document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'visible') setTimeout(filmsAgain, 300); });
      window.addEventListener('pageshow', filmsAgain);
      // a touch lets a phone play only when the finger lifts (« touchend », « click »), not when it lands
      ['pointerup', 'touchend', 'click', 'keydown'].forEach(function (t) { document.addEventListener(t, filmsAgain, { passive: true, capture: true }); });
    }
    Array.prototype.forEach.call(vids, function (v) {
      if (v._st) return; v._st = true;
      v.muted = true;
      // stopped while on screen and the page in view, not by us: again, a moment later
      v.addEventListener('pause', function () { if (onScreen.indexOf(v) >= 0) setTimeout(function () { if (v.paused && onScreen.indexOf(v) >= 0) filmPlay(v); }, 1500); });
      filmIo.observe(v);
    });
  };

  // The envelope (theme.intro 'enveloppe'): the card arrives sealed, as paper
  // does — the back of an envelope lying on linen: its side and bottom flaps
  // folded in, the top flap closed by a wax seal, the initials pressed into
  // the wax. A touch breaks the seal along the flap's edge, the flap turns
  // over on its lining, the letter slides out and comes forward into the
  // card, whose music that same touch starts when it has one. Once per
  // visit, never in the editor. Drawn in the theme's colours, at the phone's
  // own pixel size; the seal keeps its shape from one visit to the next.
  function initials(title) {
    var two = String(title || '').replace(/&amp;/g, '&').split(/\s*(?:&|\bet\b)\s*/i).filter(Boolean);
    return two.length > 1 ? (two[0].trim()[0] || '') + '&' + (two[1].trim()[0] || '') : (two[0] || '').trim().slice(0, 2);
  }
  S.initials = initials;
  // the envelope's frame: 300 × 194; its top flap closes down to 116
  var EW = 300, EH = 194, EF = 116;
  var FLAP = 'M0 0L300 0L158 112Q150 118 142 112Z';
  function seeded(str) {   // mulberry32, from a word
    var a = 7; for (var i = 0; i < str.length; i++) a = (Math.imul(a ^ str.charCodeAt(i), 2654435761) + i) | 0;
    return function () { a = (a + 0x6D2B79F5) | 0; var t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  }
  function canvasOf(w, h) { var cv = document.createElement('canvas'); cv.width = Math.max(1, Math.round(w)); cv.height = Math.max(1, Math.round(h)); return cv; }
  // the paper's grain, a tile in CSS pixels: soft clouds (the felt of
  // cotton paper), a fine tooth of light and dark specks, a few fibres
  function envGrain(rnd, n) {
    var cv = canvasOf(n, n), g = cv.getContext('2d');
    var m = 9, sm = canvasOf(m + 2, m + 2), sg = sm.getContext('2d'), sd = sg.createImageData(m + 2, m + 2), vals = [];
    for (var j = 0; j < m * m; j++) vals.push(rnd());
    for (var yy = 0; yy < m + 2; yy++) for (var xx = 0; xx < m + 2; xx++) {   // wrapped by one cell: the clouds tile
      var v0 = vals[((yy + m - 1) % m) * m + ((xx + m - 1) % m)], o = (yy * (m + 2) + xx) * 4;
      sd.data[o] = v0 > 0.5 ? 255 : 110; sd.data[o + 1] = v0 > 0.5 ? 255 : 88; sd.data[o + 2] = v0 > 0.5 ? 255 : 64;
      sd.data[o + 3] = Math.round(Math.abs(v0 - 0.5) * 2 * 9);
    }
    sg.putImageData(sd, 0, 0);
    g.imageSmoothingEnabled = true; g.drawImage(sm, 1, 1, m, m, 0, 0, n, n);
    var im = g.getImageData(0, 0, n, n), d = im.data;
    for (var i = 0; i < d.length; i += 4) {   // the tooth, over the clouds: warm specks, never grey
      var v = rnd(), B = Math.abs(v - 0.5) * 2 * 15 / 255, A = d[i + 3] / 255, out = A + B * (1 - A), lt = v > 0.5;
      if (out > 0) {
        d[i] = ((lt ? 255 : 96) * B + d[i] * A * (1 - B)) / out; d[i + 1] = ((lt ? 255 : 74) * B + d[i + 1] * A * (1 - B)) / out; d[i + 2] = ((lt ? 255 : 52) * B + d[i + 2] * A * (1 - B)) / out;
      }
      d[i + 3] = Math.round(out * 255);
    }
    g.putImageData(im, 0, 0);
    g.lineCap = 'round';
    for (var k = 0; k < n / 3; k++) {
      var x = rnd() * n, y = rnd() * n, a = rnd() * 6.283, l = n * (0.03 + rnd() * 0.08), dark = rnd() > 0.45;
      g.strokeStyle = (dark ? 'rgba(110,85,60,' : 'rgba(255,255,255,') + (0.04 + rnd() * 0.05).toFixed(3) + ')';
      g.lineWidth = 0.5 + rnd() * 0.7;
      // drawn again across the tile's edges when it reaches them
      var oxs = [0].concat(x < l ? [n] : [], x > n - l ? [-n] : []), oys = [0].concat(y < l ? [n] : [], y > n - l ? [-n] : []);
      for (var i1 = 0; i1 < oxs.length; i1++) for (var i2 = 0; i2 < oys.length; i2++) {
        var ox = oxs[i1], oy = oys[i2];
        g.beginPath(); g.moveTo(x + ox, y + oy);
        g.quadraticCurveTo(x + ox + Math.cos(a + 0.5) * l * 0.5, y + oy + Math.sin(a + 0.5) * l * 0.5, x + ox + Math.cos(a) * l, y + oy + Math.sin(a) * l); g.stroke();
      }
    }
    return cv;
  }
  // the table's linen: a fine weave, each thread a little uneven, a few
  // thicker ones — faint, a cloth and not a grid
  function envLinen(rnd, n) {
    var cv = canvasOf(n, n), g = cv.getContext('2d'), im = g.createImageData(n, n), d = im.data, row = [], col = [], x, y;
    for (y = 0; y < n; y++) row.push(0.012 + rnd() * 0.024);
    for (x = 0; x < n; x++) col.push(x % 2 ? 0 : 0.015 + rnd() * 0.03);
    for (var k = 0; k < n / 8; k++) {   // the thicker threads: a darker run along a row
      var p = Math.floor(rnd() * n), q = Math.floor(rnd() * n), l = 6 + Math.floor(rnd() * 26), a0 = 0.03 + rnd() * 0.03;
      for (var s = 0; s < l; s++) { var o0 = (p * n + (q + s) % n) * 4; d[o0] = 90; d[o0 + 1] = 70; d[o0 + 2] = 50; d[o0 + 3] = a0 * 255; }
    }
    for (y = 0; y < n; y++) for (x = 0; x < n; x++) {
      var o = (y * n + x) * 4; if (d[o + 3]) continue;
      var dk = row[y] * (0.6 + 0.8 * rnd()), lt = col[x];
      if (lt > dk) { d[o] = d[o + 1] = d[o + 2] = 255; d[o + 3] = lt * 255; } else { d[o] = 90; d[o + 1] = 70; d[o + 2] = 50; d[o + 3] = dk * 255; }
    }
    g.putImageData(im, 0, 0);
    return cv;
  }
  // a texture as a CSS background, encoded away from the page's own work
  // (a little after the envelope appears: the linen and the letter's grain are faint)
  function envCss(el, name, cv) {
    try {
      if (cv.toBlob && window.URL && URL.createObjectURL) {
        cv.toBlob(function (bl) {
          if (!bl || !el.isConnected) return;
          var u = URL.createObjectURL(bl); (el._urls = el._urls || []).push(u); el.style.setProperty(name, 'url(' + u + ')');
        });
      } else el.style.setProperty(name, 'url(' + cv.toDataURL('image/png') + ')');
    } catch (e) { /* no texture: the plain colour */ }
  }
  // the lining: small flowers printed in a lighter tone of the accent
  function envLiner(c, s) {
    var cv = canvasOf(s, s), g = cv.getContext('2d'), u = s / 40;
    g.fillStyle = c.accent; g.fillRect(0, 0, s, s);
    var petal = mix(c.accent, c.paper, 0.3), heart = mix(c.accent, c.paper, 0.62), leaf = mix(c.accent, c.paper, 0.18);
    function flower(x, y, r, rot) {
      g.save(); g.translate(x * u, y * u); g.rotate(rot); g.fillStyle = petal;
      for (var i = 0; i < 5; i++) { g.rotate(1.2566); g.beginPath(); g.ellipse(0, -r * u * 0.6, r * u * 0.34, r * u * 0.56, 0, 0, 6.2832); g.fill(); }
      g.fillStyle = heart; g.beginPath(); g.arc(0, 0, r * u * 0.22, 0, 6.2832); g.fill(); g.restore();
    }
    function sprig(x, y, rot) {
      g.save(); g.translate(x * u, y * u); g.rotate(rot); g.fillStyle = leaf;
      g.beginPath(); g.ellipse(-2.2 * u, 0, 2.4 * u, 1 * u, 0.5, 0, 6.2832); g.fill();
      g.beginPath(); g.ellipse(2.2 * u, 0, 2.4 * u, 1 * u, -0.5, 0, 6.2832); g.fill(); g.restore();
    }
    [[0, 0], [40, 0], [0, 40], [40, 40], [20, 20]].forEach(function (p, i) { flower(p[0], p[1], 6.2, i === 4 ? -0.25 : 0.3); });
    [[20, 0], [20, 40], [0, 20], [40, 20]].forEach(function (p, i) { sprig(p[0], p[1], i < 2 ? 0 : 1.5708); });
    return cv;
  }
  // the wax seal: an uneven round of wax, lit from the top left, its field
  // pressed by the stamp, the initials standing in it; drawn twice — whole
  // until the touch, then cut along a jagged crack that follows the flap's
  // edge: the top piece rides on the flap, the other stays on the envelope
  function sealCrack(rnd) {   // the flap's edge across the seal (seal units: the seal's centre at 32 32, the flap's tip at 32 39)
    var pts = [];
    for (var x = 64; x >= -0.1; x -= 2.6) {
      var y = x >= 40 ? 36 - (x - 40) * 0.7887 : x <= 24 ? 36 - (24 - x) * 0.7887 : 36 + 3 * (1 - Math.pow((x - 32) / 8, 2));
      pts.push(x.toFixed(2) + ' ' + (y + (rnd() - 0.5) * 1.7).toFixed(2));
    }
    return 'M-118 -76L182 -76L' + pts.join('L') + 'Z';
  }
  function sealSvg(blob, crack, text, c, part) {
    var id = 'st-env-' + part, lt = mix(c.accent, '#ffffff', 0.3), dk = mix(c.accent, '#000000', 0.42);
    var cut = part === 'top' ? crack : 'M-200 -200H264V264H-200Z' + crack;
    var size = text.length <= 3 ? 18.5 : text.length <= 5 ? 13 : 9.5;
    var edge = function (fid, dx, a, b) {   // a pressed (or raised) edge: shadow on one side, light on the other
      return '<filter id="' + id + fid + '" x="-20%" y="-20%" width="140%" height="140%">' +
        '<feOffset in="SourceAlpha" dx="' + dx + '" dy="' + dx + '" result="o1"/><feComposite in="SourceAlpha" in2="o1" operator="out" result="e1"/>' +
        '<feGaussianBlur in="e1" stdDeviation=".35" result="b1"/><feFlood flood-color="' + a + '" flood-opacity=".72"/><feComposite in2="b1" operator="in" result="s1"/>' +
        '<feOffset in="SourceAlpha" dx="' + (-dx) + '" dy="' + (-dx) + '" result="o2"/><feComposite in="SourceAlpha" in2="o2" operator="out" result="e2"/>' +
        '<feGaussianBlur in="e2" stdDeviation=".35" result="b2"/><feFlood flood-color="' + b + '" flood-opacity=".6"/><feComposite in2="b2" operator="in" result="s2"/>' +
        '<feMerge><feMergeNode in="SourceGraphic"/><feMergeNode in="s1"/><feMergeNode in="s2"/></feMerge></filter>';
    };
    return '<svg class="st-env-seal st-env-seal-' + part + '" viewBox="0 0 64 64" aria-hidden="true">' +
      '<defs><radialGradient id="' + id + 'g" cx="38%" cy="30%" r="78%"><stop offset="0" stop-color="' + lt + '"/><stop offset=".5" stop-color="' + c.accent + '"/><stop offset="1" stop-color="' + dk + '"/></radialGradient>' +
      '<filter id="' + id + 'r" x="-25%" y="-25%" width="150%" height="150%"><feGaussianBlur in="SourceAlpha" stdDeviation="2.4" result="h"/>' +
        '<feSpecularLighting in="h" surfaceScale="3.4" specularConstant=".8" specularExponent="16" lighting-color="#ffffff" result="sp"><feDistantLight azimuth="235" elevation="40"/></feSpecularLighting>' +
        '<feComposite in="sp" in2="SourceAlpha" operator="in" result="spc"/><feComposite in="SourceGraphic" in2="spc" operator="arithmetic" k1="0" k2="1" k3=".55" k4="0"/></filter>' +
      '<filter id="' + id + 's" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="1.3"/></filter>' +
      edge('p', 0.9, '#000000', '#ffffff') + edge('u', -0.7, '#000000', '#ffffff') +
      '<clipPath id="' + id + 'c"><path clip-rule="evenodd" d="' + cut + '"/></clipPath></defs>' +
      // the top piece is always cut; the other is the whole seal until the touch (no seam before the crack)
      '<g class="st-env-wax"' + (part === 'top' ? ' clip-path="url(#' + id + 'c)"' : '') + '>' +
      '<path d="' + blob + '" fill="#000" opacity=".32" transform="translate(1 2)" filter="url(#' + id + 's)"/>' +
      '<path d="' + blob + '" fill="url(#' + id + 'g)" filter="url(#' + id + 'r)"/>' +
      '<circle cx="32" cy="32" r="16.6" fill="' + mix(c.accent, '#000000', 0.2) + '" filter="url(#' + id + 'p)"/>' +
      '<circle cx="32" cy="32" r="14.4" fill="none" stroke="' + mix(c.accent, '#ffffff', 0.1) + '" stroke-width=".8" filter="url(#' + id + 'u)"/>' +
      '<text x="32" y="33" text-anchor="middle" dominant-baseline="central" font-size="' + size + '" fill="' + mix(c.accent, '#ffffff', 0.1) + '" filter="url(#' + id + 'u)" style="font-family:var(--st-script)">' + esc(text) + '</text>' +
      '</g></svg>';
  }
  function sealBlob(rnd) {
    var R = 24.5, ph = [rnd() * 6.28, rnd() * 6.28, rnd() * 6.28], drips = [rnd() * 6.28, rnd() * 6.28, rnd() * 6.28], pts = [];
    for (var i = 0; i < 90; i++) {
      var t = i / 90 * 6.2832, r = R * (1 + 0.028 * Math.sin(3 * t + ph[0]) + 0.02 * Math.sin(5 * t + ph[1]) + 0.012 * Math.sin(11 * t + ph[2]));
      for (var k = 0; k < drips.length; k++) { var dd = Math.atan2(Math.sin(t - drips[k]), Math.cos(t - drips[k])); r += R * (0.05 + 0.025 * k) * Math.exp(-dd * dd / 0.018); }
      pts.push((32 + r * Math.cos(t)).toFixed(2) + ' ' + (32 + r * Math.sin(t)).toFixed(2));
    }
    return 'M' + pts.join('L') + 'Z';
  }
  // the paper: the envelope's flaps, its inside and the flap's lining, drawn
  // on canvases at the box's size (again if the phone turns)
  function envDraw(el, c, tex) {
    var box = el.querySelector('.st-env-box'), w = box.clientWidth;
    if (!w) return;
    el.style.setProperty('--env-w', w + 'px');   // the letter's words sized by the envelope, whatever the screen
    var dpr = Math.min(3, window.devicePixelRatio || 1), k = w * dpr / EW;
    var pap = c.envPaper, light = mix(pap, '#ffffff', 0.35), dark = mix(pap, '#000000', 0.07);
    function ctxOf(sel, fh) {
      var cv = el.querySelector(sel); cv.width = Math.round(w * dpr); cv.height = Math.round(w * fh / EW * dpr);
      var g = cv.getContext('2d'); g.setTransform(k, 0, 0, k, 0, 0); return g;
    }
    function grainOver(g, p) {   // the grain, a CSS pixel to its speck whatever the envelope's size
      g.save(); g.clip(p); g.setTransform(1, 0, 0, 1, 0, 0);
      var pat = g.createPattern(tex.grain, 'repeat');
      if (pat.setTransform && window.DOMMatrix) pat.setTransform(new DOMMatrix().scale(dpr));
      g.fillStyle = pat; g.fillRect(0, 0, g.canvas.width, g.canvas.height); g.restore();
    }
    function fill(g, p, x0, y0, x1, y1, a, b) { var gr = g.createLinearGradient(x0, y0, x1, y1); gr.addColorStop(0, a); gr.addColorStop(1, b); g.fillStyle = gr; g.fill(p); }
    function edge(g, d, o) { g.save(); g.lineWidth = 0.7; g.strokeStyle = 'rgba(255,255,255,' + o + ')'; g.stroke(new Path2D(d)); g.restore(); }
    // the inside, seen once the flap is open: the lining down to the letter, then shade
    var gi = ctxOf('.st-env-c-in', EH), inside = new Path2D('M0 0H300V194H0Z');
    fill(gi, inside, 0, 0, 0, EH, mix(pap, '#000000', 0.1), mix(pap, '#000000', 0.2));
    var lin = new Path2D('M7 0H293V150H7Z');
    gi.save(); gi.clip(lin); gi.setTransform(1, 0, 0, 1, 0, 0); gi.fillStyle = gi.createPattern(tex.liner, 'repeat'); gi.fillRect(0, 0, gi.canvas.width, gi.canvas.height); gi.restore();
    fill(gi, inside, 0, 0, 0, EH, 'rgba(0,0,0,0)', 'rgba(0,0,0,.35)');
    // the pocket: the two side flaps, the bottom flap over them, each with its light
    var gp = ctxOf('.st-env-c-pocket', EH);
    var L = new Path2D('M0 0L143 101Q150 106 143 111L0 194Z'), R = new Path2D('M300 0L157 101Q150 106 157 111L300 194Z');
    var B = new Path2D('M0 194L137 98Q150 89 163 98L300 194Z');
    gp.save(); gp.shadowColor = 'rgba(0,0,0,.22)'; gp.shadowBlur = 5 * k; gp.shadowOffsetX = 0.8 * k; gp.shadowOffsetY = 1.6 * k;
    fill(gp, L, 0, 0, 150, 106, light, pap); fill(gp, R, 300, 0, 150, 106, pap, dark); gp.restore();
    grainOver(gp, L); grainOver(gp, R);
    gp.save(); gp.shadowColor = 'rgba(0,0,0,.2)'; gp.shadowBlur = 6 * k; gp.shadowOffsetX = 1.2 * k; gp.shadowOffsetY = -0.6 * k;
    fill(gp, B, 0, 90, 0, 194, mix(pap, '#ffffff', 0.2), mix(pap, '#000000', 0.04)); gp.restore();
    grainOver(gp, B);
    edge(gp, 'M0.5 0.5L143 101.5', 0.55); edge(gp, 'M157 101.5L299.5 0.5', 0.35); edge(gp, 'M0.5 193.5L137 98.5Q150 89.5 163 98.5L299.5 193.5', 0.6);
    gp.save(); gp.lineWidth = 1; gp.strokeStyle = 'rgba(0,0,0,.09)'; gp.strokeRect(0.5, 0.5, EW - 1, EH - 1); gp.restore();
    // the top flap's shadow on the pocket (gone as it opens)
    var gs = ctxOf('.st-env-c-shade', EH), F = new Path2D(FLAP);
    gs.save(); gs.translate(-1000, 0); gs.shadowColor = 'rgba(0,0,0,.26)'; gs.shadowBlur = 6 * k; gs.shadowOffsetX = 1000 * k + 1 * k; gs.shadowOffsetY = 2.4 * k; gs.fillStyle = '#000'; gs.fill(F); gs.restore();
    // the top flap: paper outside, its fold catching the light; inside, the lining with a paper margin
    var go = ctxOf('.st-env-c-out', EF);
    fill(go, F, 0, 0, 220, 116, mix(pap, '#ffffff', 0.28), mix(pap, '#000000', 0.03)); grainOver(go, F);
    edge(go, 'M0 0.6H300', 0.7); edge(go, 'M0.6 0.4L142 112Q150 118 158 112L299.4 0.4', 0.5);
    var gl = ctxOf('.st-env-c-lin', EF), Fi = new Path2D('M0 116L300 116L158 4Q150 -2 142 4Z'), Li = new Path2D('M13 116L287 116L156.5 14Q150 9.5 143.5 14Z');
    fill(gl, Fi, 0, 116, 0, 0, mix(pap, '#000000', 0.06), mix(pap, '#ffffff', 0.1)); grainOver(gl, Fi);
    gl.save(); gl.clip(Li); gl.setTransform(1, 0, 0, 1, 0, 0); gl.fillStyle = gl.createPattern(tex.liner, 'repeat'); gl.fillRect(0, 0, gl.canvas.width, gl.canvas.height); gl.restore();
    fill(gl, Li, 0, 116, 0, 10, 'rgba(0,0,0,.18)', 'rgba(255,255,255,.08)');
  }
  S.intro = function (root, doc, ctx) {
    var th = doc.theme || {};
    if (th.intro !== 'enveloppe' || ctx.editing) return;
    // the card's picture for the street and the app (« vitrine=1 »): the card itself, not its envelope
    if (/[?&]vitrine=1/.test(location.search)) return;
    var seen = 'st-open:' + (ctx.slug || '');
    try { if (sessionStorage.getItem(seen)) return; } catch (e) { /* no memory: the envelope each time */ }
    var f = facts(ctx), names = String(ctx.title || '').replace(/&amp;/g, '&'), mark = th.seal || initials(names);
    var c = colorsOf(th), dark = lum(c.paper) < 0.2;
    // the envelope a shade of the paper (toward a light back, barely toward a
    // dark one: cream on emerald stays cream), the table a shade deeper than the back
    c.envPaper = dark ? mix(c.paper, '#ffffff', 0.08) : mix(c.paper, c.back, lum(c.back) > 0.45 ? 0.6 : 0.05);
    var table = dark ? mix(c.back, '#000000', 0.15) : mix(c.back, c.ink, 0.07);
    var rnd = seeded(mark + '|' + (ctx.slug || '')), dpr = Math.min(3, window.devicePixelRatio || 1);
    var tex = { grain: envGrain(rnd, 128), liner: envLiner(c, Math.round(34 * dpr)), linen: envLinen(rnd, 180) };
    // the seal from its own draw: the same shape on the envelope and on the link's picture
    var sr = seeded(mark + '|' + (ctx.slug || '') + '|sceau'), blob = sealBlob(sr), crack = sealCrack(sr);
    var el = document.createElement('div');
    el.className = 'st-env';
    el.setAttribute('role', 'button'); el.setAttribute('tabindex', '0'); el.setAttribute('aria-label', 'Ouvrir l’invitation');
    el.style.setProperty('--env-table', table);
    el.style.setProperty('--env-linen-size', tex.linen.width + 'px');
    el.style.setProperty('--env-grain-size', tex.grain.width + 'px');
    envCss(el, '--env-linen', tex.linen); envCss(el, '--env-grain', tex.grain);
    el.innerHTML = '<div class="st-env-bg"></div><p class="st-env-k">' + esc(th.introKicker || 'Invitation au mariage') + '</p>' +
      '<div class="st-env-stage"><div class="st-env-box">' +
      '<div class="st-env-table"></div>' +
      '<canvas class="st-env-c-in"></canvas>' +
      '<div class="st-env-letter"><div class="st-env-letter-in"><b>' + esc(names) + '</b>' + (f.has ? '<span>' + esc(f.long) + '</span>' : '') + '</div></div>' +
      '<canvas class="st-env-c-pocket"></canvas><canvas class="st-env-c-shade"></canvas>' +
      '<div class="st-env-flap"><div class="st-env-face st-env-out"><canvas class="st-env-c-out"></canvas>' + sealSvg(blob, crack, mark, c, 'top') + '</div>' +
      '<div class="st-env-face st-env-in"><canvas class="st-env-c-lin"></canvas></div></div>' +
      sealSvg(blob, crack, mark, c, 'bot') + '<i class="st-env-glint"></i>' +
      '</div></div>' +
      '<p class="st-env-names">' + esc(names) + '</p><p class="st-env-tap">Touchez pour ouvrir</p>';
    root.appendChild(el);
    document.documentElement.classList.add('st-env-on');
    envDraw(el, c, tex);
    var redraw = function () { if (el.isConnected) envDraw(el, c, tex); };
    window.addEventListener('resize', redraw);
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(redraw);
    var done = false;
    function open() {
      if (done) return; done = true;
      try { sessionStorage.setItem(seen, '1'); } catch (e) { /* fine */ }
      el.classList.add('is-open');
      try { if (navigator.vibrate) navigator.vibrate(12); } catch (e) { /* no matter */ }   // the wax giving way, under the finger
      // the card's music, started by this touch (a phone plays sound only after one)
      var mu = root.querySelector('[data-music]');
      if (mu && th.introMusic !== false) mu.click();
      // « reduce motion »: the same steps, at once
      var still = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
      setTimeout(function () { el.classList.add('is-gone'); document.documentElement.classList.remove('st-env-on'); }, still ? 700 : 1900);
      setTimeout(function () {
        window.removeEventListener('resize', redraw);
        if (el.parentNode) el.parentNode.removeChild(el);
        (el._urls || []).forEach(function (u) { try { URL.revokeObjectURL(u); } catch (e) { /* gone already */ } });
      }, still ? 1000 : 2900);
    }
    el.addEventListener('click', open);
    el.addEventListener('keydown', function (e) { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(); } });
  };

  S.scenes = function (root, theme) {
    S.fall(root, theme);
    S.films(root);
    var els = Array.prototype.slice.call(root.querySelectorAll('.st-scene[data-scene]'));
    var c = colorsOf(theme || {}), pal = { bg: c.paper, ink: c.ink, accent: c.accent, soft: c.soft, deep: c.back };
    var pk = [pal.bg, pal.ink, pal.accent, pal.soft, pal.deep].join(''), keep = [];
    var want = els.map(function (el) {
      var bl = el.closest('[data-bid]');
      return { el: el, key: (bl ? bl.getAttribute('data-bid') : '') + '|' + el.getAttribute('data-scene') + '|' + pk };
    });
    want.forEach(function (w) {
      var old = live.filter(function (x) { return x.key === w.key && keep.indexOf(x) < 0; })[0];
      if (old && old.ctl) { old.ctl.canvases.forEach(function (cv) { w.el.appendChild(cv); }); if (old.ctl.move) old.ctl.move(w.el); w.el.setAttribute('data-scene-on', w.el.getAttribute('data-scene')); old.el = w.el; keep.push(old); w.done = true; }
    });
    live.filter(function (x) { return keep.indexOf(x) < 0; }).forEach(function (x) { if (x.ctl) x.ctl.stop(); });
    live = keep;
    var todo = want.filter(function (w) { return !w.done; });
    if (!todo.length) return Promise.resolve();
    return loadScenes().then(function (M) {
      todo.forEach(function (w) {
        if (!w.el.isConnected) return;
        var ctl = M.mount(w.el, w.el.getAttribute('data-scene'), pal);
        if (ctl) live.push({ key: w.key, el: w.el, ctl: ctl });
      });
    }, function () { /* no scene: the block keeps its colours */ });
  };
  // The picture of a shared link (180), drawn for it (the owner's screenshot
  // of another invitation on WhatsApp): 1200 × 630, the card's own picture on
  // the left — its cover's photo, else its film's first picture, else its
  // first photo, else its kind's — the invitation on its paper on the right,
  // the wax seal between them when the card opens on its envelope. Studio
  // photographs it (preview.js, « ?lien=1 ») and sends it as the link's picture.
  var LINK_KICKER = { mariage: 'Invitation au mariage', dot: 'Invitation à la dot', anniversaire: 'Invitation à l’anniversaire', bapteme: 'Invitation au baptême',
    naissance: 'Naissance', diplome: 'Remise de diplômes', inauguration: 'Inauguration', concert: 'Concert', conference: 'Conférence', retraite: 'Départ à la retraite', hommage: 'En hommage' };
  function linkPicture(doc, ctx) {
    var blocks = (doc && doc.blocks) || [], cover = blocks.filter(function (b) { return b && b.type === 'cover' && !b.hidden; })[0], found = '';
    if (cover) {
      var st = cover.style || {};
      found = picSrc((cover.props || {}).photo, ctx, 1200);
      if (!found && st.bg === 'film' && FILM[st.film]) found = FILM[st.film].poster;
    }
    var walk = function (v, d) {
      if (found || !v || typeof v !== 'object' || d > 5) return;
      if (!Array.isArray(v) && (v.key || v.stock)) { found = picSrc(v, ctx, 1200); if (found) return; }
      (Array.isArray(v) ? v : Object.keys(v).map(function (k) { return v[k]; })).forEach(function (x) { walk(x, d + 1); });
    };
    blocks.forEach(function (b) { if (b && !b.hidden) walk(b.props, 0); });
    return found || '/cartes/img/' + (STOCK.indexOf('fete-' + ctx.kind) >= 0 ? 'fete-' + ctx.kind : 'fete-autre') + '.jpg';
  }
  S.linkCard = function (root, doc, ctx) {
    var th = doc.theme || {}, c = colorsOf(th);
    root.classList.add('st-root', 'st-lk-root');
    document.documentElement.classList.add('st-lk-on');
    S.applyTheme(root, th);
    var cover = (doc.blocks || []).filter(function (b) { return b && b.type === 'cover' && !b.hidden; })[0];
    var names = String((cover && cover.props && cover.props.names) || ctx.title || '').replace(/&amp;/g, '&').trim();
    var day = dayLine(ctx.date, null), hour = hourText(ctx.time).replace(/ /g, ' ');
    var seal = '';
    if (th.intro === 'enveloppe') {
      var mark = th.seal || initials(names), r = seeded(mark + '|' + (ctx.slug || '') + '|sceau');
      seal = '<div class="st-lk-seal">' + sealSvg(sealBlob(r), sealCrack(r), mark, c, 'link') + '</div>';
    }
    root.innerHTML = '<div class="st-lk"><div class="st-lk-pic" style="background-image:url(\'' + esc(cssUrl(linkPicture(doc, ctx))) + '\')"></div>' +
      '<div class="st-lk-paper"><p class="st-lk-k">' + esc(th.introKicker || LINK_KICKER[ctx.kind] || 'Invitation') + '</p>' +
      '<p class="st-lk-names">' + esc(names) + '</p><i class="st-lk-orn"></i>' +
      (day ? '<p class="st-lk-day">' + esc(day + (hour ? ' · ' + hour : '')) + '</p>' : '') +
      (ctx.place ? '<p class="st-lk-place">' + esc(ctx.place) + '</p>' : '') + '</div>' + seal + '</div>';
    // the names as large as the paper allows, two lines at most
    var fit = function () {
      var n = root.querySelector('.st-lk-names'), s = 104;
      if (!n) return;
      n.style.fontSize = s + 'px';
      while (s > 44 && (n.scrollHeight > 236 || n.scrollWidth > n.clientWidth + 1)) { s -= 4; n.style.fontSize = s + 'px'; }
      root.setAttribute('data-ready', '1');
    };
    fit();
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(fit);
  };
  // Everything at once: the guests' page.
  S.mount = function (root, doc, ctx) {
    root.classList.add('st-root');
    S.applyTheme(root, doc.theme);
    root.innerHTML = '<main class="st-card">' + S.render(doc, ctx) + '</main>';
    S.wire(root, ctx, doc);
    S.scenes(root, doc.theme);
    if (!ctx.editing) S.motion(root);
    S.intro(root, doc, ctx);
  };
})();
