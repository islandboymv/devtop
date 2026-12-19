// Without this file the page still shows everything in its finished state. With it, the windows work.
const $ = (s, e = document) => e.querySelector(s), $$ = (s, e = document) => [...e.querySelectorAll(s)];
const root = document.documentElement, still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const clamp = v => Math.max(0, Math.min(1, v)), mix = (a, b, t) => a + (b - a) * t, soft = t => t * t * (3 - 2 * t), calm = { behavior: still ? 'auto' : 'smooth' };
const seen = (els, at, f) => { const o = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { o.unobserve(e.target); f(e.target); } }), { threshold: at }); els.forEach(e => o.observe(e)); };

// ---------- The opening: p goes from 0, lying back in the dark, to 1, upright with the lights on ----------
const bar = $('.bar'), hero = $('.hero'), set = $('.set'), slab = $('.slab'), flood = $('.flood'), say = $('.say'), dark = $('.win.dk'), lit = $('.win.lt'), start = $('.win.dk .go');
if (!still) root.classList.add('cine');
let bx = 0, by = 0, at = -1, light = 0, riding = 0, powered = false, timers = [];
const cards = $$('.pj', lit), num = (k, v) => { $('.' + k, lit).textContent = v; };
// Projects come on one after another, and the figures climb with them.
function tally() {
  const on = cards.filter(c => c.classList.contains('on')), mem = on.reduce((s, c) => s + (m => parseFloat(m[1]) * (m[2] === 'GB' ? 1024 : 1))($('.chip span', c).textContent.match(/([\d.]+) (GB|MB)/)), 0), cpu = on.reduce((s, c) => s + parseFloat($('.chip span', c).textContent.split('· ')[1]), 0);
  num('k-run', on.length); num('k-cpu', cpu.toFixed(1) + '%'); num('k-mem', mem > 1000 ? (mem / 1024).toFixed(2) + ' GB' : mem.toFixed(0) + ' MB');
}
const power = (c, k) => { c.classList.remove('on', 'off', 'go1'); c.classList.add(k); tally(); };
function wake(on) {
  if (on === powered) return; powered = on; timers.forEach(clearTimeout); timers = [];
  cards.forEach((c, i) => { power(c, 'off'); if (on) timers.push(setTimeout(() => power(c, 'go1'), 120 + i * 170), setTimeout(() => power(c, 'on'), 620 + i * 230)); });
}
cards.forEach(c => $('.ply', c).addEventListener('click', () => { if (c.classList.contains('off')) { power(c, 'go1'); setTimeout(() => power(c, 'on'), 900); } else power(c, 'off'); }));
function measure() { const t = slab.style.transform; slab.style.transform = 'none'; const s = slab.getBoundingClientRect(), b = start.getBoundingClientRect(); bx = b.left + b.width / 2 - s.left; by = b.top + b.height / 2 - s.top; slab.style.transform = t; }
function open(p) {
  const W = innerWidth, H = set.clientHeight, w = slab.offsetWidth, h = slab.offsetHeight, t = soft(clamp(p / .6));
  const x = (W - w) / 2, low = say.offsetTop + say.offsetHeight + H * .07, y = mix(low, Math.max(64, (H - h + 56) / 2), t);
  slab.style.transform = `translate3d(${x}px, ${y}px, 0) rotateX(${mix(54, 0, t)}deg)`; slab.style.setProperty('--p', t);
  say.style.opacity = 1 - clamp(p / .3); say.style.transform = `translateY(${-t * H * .22}px)`; say.style.visibility = p > .3 ? 'hidden' : '';
  // The light leaves the Start button and fills the room.
  const l = clamp((p - .62) / .22), X = x + bx, Y = y + by, r = l ** 1.9 * Math.hypot(Math.max(X, W - X), Math.max(Y, H - Y)) * 1.02;
  flood.style.clipPath = `circle(${r}px at ${X}px ${Y}px)`; lit.style.clipPath = `circle(${r}px at ${bx}px ${by}px)`;
  slab.style.setProperty('--l', l); start.style.visibility = l > 0 ? 'hidden' : ''; lit.style.pointerEvents = l > .9 ? '' : 'none'; wake(l > .45);
  return l;
}
const goal = () => clamp(scrollY / Math.max(1, hero.offsetHeight - innerHeight));
function ride() { riding = 0; const g = goal(); at = at < 0 || Math.abs(g - at) < .0006 ? g : mix(at, g, .16); light = open(at); tint(); if (at !== g) riding = requestAnimationFrame(ride); }
// Pressing Start plays the whole opening.
start.addEventListener('click', () => {
  if (still) { root.classList.add('lit'); return; }
  const from = scrollY, to = (hero.offsetHeight - innerHeight) * .95, t0 = performance.now(); let stop = false;
  ['wheel', 'touchstart', 'keydown'].forEach(e => addEventListener(e, () => { stop = true; }, { once: true, passive: true }));
  const step = now => { const k = clamp((now - t0) / 2400); if (stop) return; scrollTo({ top: mix(from, to, soft(k)), behavior: 'instant' }); if (k < 1) requestAnimationFrame(step); };
  requestAnimationFrame(step);
});

// ---------- Bar ----------
const agents = $('.agents'), links = $$('.lks a[href^="#"]'), lks = $('.lks'), menu = $('.mn-b'), theme = $('.thm'), parts = links.map(a => $(a.hash));
function tint() {
  const a = agents.getBoundingClientRect(), h = hero.getBoundingClientRect(), inHero = h.bottom > 40;
  // It steps aside while the light crosses it.
  bar.classList.toggle('away', !still && inHero && light > .02 && light < .92); bar.classList.toggle('bare', h.bottom > innerHeight);
  bar.classList.toggle('dark', (a.top < 40 && a.bottom > 40) || (inHero && root.dataset.theme === 'dark' && (still || light < .8)));
  let cur = -1; parts.forEach((s, i) => { if (s.getBoundingClientRect().top < innerHeight * .4) cur = i; });
  const g = $('#get').getBoundingClientRect(); if (g.top < innerHeight * .4 && g.bottom > innerHeight * .3) cur = -1;
  links.forEach((l, i) => i === cur ? l.setAttribute('aria-current', 'true') : l.removeAttribute('aria-current'));
}
menu.hidden = false;
const fold = o => { lks.classList.toggle('open', o); menu.setAttribute('aria-expanded', o); };
menu.addEventListener('click', e => { e.stopPropagation(); fold(!lks.classList.contains('open')); }); addEventListener('click', () => fold(false)); addEventListener('keydown', e => { if (e.key === 'Escape') fold(false); });
// Light and dark: every Devtop window here, and the page with them.
const isDark = () => root.dataset.theme === 'dark';
theme.hidden = false; theme.setAttribute('aria-checked', isDark());
theme.addEventListener('click', () => {
  const flip = () => { const d = !isDark(); if (d) root.dataset.theme = 'dark'; else delete root.dataset.theme; theme.setAttribute('aria-checked', d); try { localStorage.theme = d ? 'dark' : 'light'; } catch {} tint(); };
  if (still || !document.startViewTransition) return flip();
  const b = theme.getBoundingClientRect(), x = b.left + b.width / 2, y = b.top + b.height / 2, r = Math.hypot(Math.max(x, innerWidth - x), innerHeight - y);
  document.startViewTransition(flip).ready.then(() => root.animate({ clipPath: [`circle(0 at ${x}px ${y}px)`, `circle(${r}px at ${x}px ${y}px)`] }, { duration: 700, easing: 'cubic-bezier(.4,0,.2,1)', pseudoElement: '::view-transition-new(root)' })).catch(() => {});
});

// ---------- The mess piles up as you scroll, then folds into one button ----------
const mess = $('.mess'), mws = $$('.mw'), caps = $$('.caps p'), one = $('.one'), fixd = $('.fixd');
const small = () => innerWidth < 700;
// Where each window ends up, from the middle of the screen: [across, down, turn], and for phones.
const PLACE = [[-.35, -.31, -4], [.34, -.33, 3], [-.02, -.36, -1.5], [-.37, .3, 3], [.37, .27, -3], [.02, .35, 2], [-.13, .24, -5], [.2, .2, 4]], TALL = [[-.2, -.33, -4], [.2, -.25, 3], [-.12, -.18, -2], [-.14, .18, 4], [.18, .22, -3], [-.2, .29, 3], [0, 0, 0], [.06, .37, -2]];
// Which line each window belongs to: terminals, the port, the database, the email.
const STEP = [0, .03, .06, .095, .23, .37, .41, .53];
let mp = -1;
function pile() {
  if (still) return;
  const b = mess.getBoundingClientRect(), p = clamp(-b.top / (b.height - innerHeight)); if (b.bottom < -50 || b.top > innerHeight + 50 || p === mp) return; mp = p;
  const W = innerWidth, H = innerHeight, at = small() ? TALL : PLACE;
  mws.forEach((w, i) => {
    const a = soft(clamp((p - STEP[i]) / .07 + (i === 0 ? .45 : 0))), c = soft(clamp((p - .66 - i * .005) / .11)), [x, y, r] = at[i];
    w.style.opacity = a * (1 - clamp((c - .75) / .25)); w.style.transform = `translate(-50%, -50%) translate(${x * W * (1 - c)}px, ${(y * H + (1 - a) * 90) * (1 - c)}px) rotate(${r * (1 - c) + c * r * 4}deg) scale(${mix(mix(.86, 1, a), .04, c)})`;
  });
  const n = p < .18 ? 0 : p < .35 ? 1 : p < .51 ? 2 : p < .66 ? 3 : p < .79 ? -1 : 4;
  caps.forEach((c, i) => { c.classList.toggle('on', i === n); c.classList.toggle('was', i < n || (n === -1 && i < 4)); });
  one.style.transform = `translateY(${innerHeight * .045}px) scale(${p < .75 ? 0 : 1 - (1 - clamp((p - .75) / .08)) ** 3})`; one.classList.toggle('on', p > .9); fixd.classList.toggle('on', p > .92);
}
let due = false;
function scroll() { due = false; pile(); if (still) tint(); else if (!riding) ride(); }
addEventListener('scroll', () => { if (!due) { due = true; requestAnimationFrame(scroll); } }, { passive: true }); addEventListener('resize', () => { measure(); at = -1; mp = -1; scroll(); }); measure(); scroll();

// ---------- The working windows. Each plays while it is on screen and waits while it isn't. ----------
const GONE = Symbol();
function live(el, play, rest = 3200) {
  let turn = 0, hands = false;
  const run = async (once = play, loop = true) => { const me = ++turn, wait = ms => new Promise((ok, no) => setTimeout(() => me === turn ? ok() : no(GONE), ms)); try { do { await once(wait); await wait(rest); } while (loop); } catch (e) { if (e !== GONE) throw e; } };
  if (!still) new IntersectionObserver(([e]) => { if (hands) return; if (e.isIntersecting) run(); else turn++; }, { threshold: .3 }).observe(el);
  // Once someone uses it, it is theirs.
  return { take(f) { hands = true; run(f || (async () => {}), false); } };
}
const type = async (el, text, wait, ms = 70) => { for (let i = 1; i <= text.length; i++) { el.textContent = text.slice(0, i); await wait(still ? 0 : ms); } };
const wipe = async (el, wait, ms = 32) => { while (el.textContent) { el.textContent = el.textContent.slice(0, -1); await wait(still ? 0 : ms); } };
const count = async (el, a, b, ms, wait, f = v => Math.round(v)) => { const n = Math.max(1, Math.round(ms / 40)); for (let i = 1; i <= n; i++) { el.textContent = f(mix(a, b, i / n)); await wait(40); } };
const demo = (n, f) => { const el = $(`[data-demo=${n}]`); if (el) f(el); };

demo('stack', el => {
  const li = $$('.stk li', el), state = (i, k) => { li[i].className = k; };
  const off = () => { el.classList.remove('go'); el.classList.add('off'); li.forEach((_, i) => state(i, '')); };
  const up = async wait => { el.classList.remove('off'); el.classList.add('go'); $('.shp', el).parentElement.classList.add('off'); for (let i = 0; i < li.length; i++) { state(i, 'go1'); await wait(still ? 0 : 620); state(i, 'on'); await wait(still ? 0 : 140); } el.classList.remove('go'); $('.pg', el).classList.remove('off'); };
  const l = live(el, async wait => { off(); await wait(1500); await up(wait); await wait(2600); });
  $('.stopb', el).addEventListener('click', () => l.take(el.classList.contains('off') ? up : async () => off()));
});
demo('addr', el => {
  const box = $('.url', el), t = $('.ty', el), rows = $$('.rows li', el);
  live(el, async wait => {
    for (let i = 0; i < rows.length; i++) {
      const name = $('b', rows[i]).textContent, port = $('.nm span', rows[i]).textContent.match(/\d+/)[0];
      rows.forEach(r => r.classList.remove('cur')); box.classList.add('old'); await type(t, 'localhost:' + port, wait, 55); await wait(700); await wipe(t, wait); box.classList.remove('old'); await type(t, name, wait, 90); rows[i].classList.add('cur'); await wait(1900); if (i < 2) await wipe(t, wait);
    }
  }, 900);
});
demo('pal', el => {
  const keys = $$('kbd', el), pal = $('.pal', el), t = $('.ty', el), items = $$('.li', el), first = $('.li.sel span', el), was = first.textContent;
  live(el, async wait => {
    pal.classList.add('hid'); pal.classList.remove('ran'); first.textContent = was; t.textContent = ''; items.forEach(i => { i.style.opacity = 0; }); await wait(700);
    for (const k of keys) { k.classList.add('dn1'); await wait(150); } await wait(160); pal.classList.remove('hid'); keys.forEach(k => k.classList.remove('dn1'));
    await wait(500); await type(t, 'shop', wait, 150); for (const i of items) { i.style.opacity = 1; await wait(70); } await wait(1300); first.textContent = 'Starting…'; await wait(900); first.textContent = 'Running at api.test'; pal.classList.add('ran');
  });
});
demo('mail', el => {
  const li = $$('.ls li', el), ml = $$('.ml', el), pv = $('.pv', el), sg = $$('.sg button', el), n = $('.mh .n', el);
  const pick = i => { li.forEach((x, j) => x.classList.toggle('sel', i === j)); ml.forEach((x, j) => x.classList.toggle('on', i === j)); };
  const size = p => { pv.classList.toggle('phn', p); sg.forEach((b, i) => b.setAttribute('aria-pressed', p === (i === 1))); };
  const l = live(el, async wait => {
    size(false); li[0].hidden = true; n.textContent = 2; pick(1); await wait(1700); li[0].hidden = false; li[0].classList.add('in'); n.textContent = 3; await wait(900); pick(0); await wait(2400); size(true); await wait(2600); size(false); await wait(900); li[0].classList.remove('in');
  }, 1400);
  const mine = f => l.take(async () => { li[0].hidden = false; n.textContent = 3; f(); });
  li.forEach((x, i) => $('button', x).addEventListener('click', () => mine(() => pick(i)))); sg.forEach((b, i) => b.addEventListener('click', () => mine(() => size(i === 1))));
});
demo('test', el => {
  const barp = $('.barp', el), b = $('i', barp), res = $('.res', el), lbl = $('.lbl', el), ok = $('.ok', el), no = $('.no', el), tm = $('.tm', el), fl = $('.fl', el);
  const go = async wait => {
    fl.classList.add('hid'); res.className = 'res st wait'; lbl.textContent = 'Running'; barp.classList.add('run'); no.textContent = 0; ok.textContent = 0;
    for (let i = 1; i <= 48; i++) { b.style.width = i / 48 * 100 + '%'; if (i === 21 || i === 33) no.textContent = i === 21 ? 1 : 2; ok.textContent = i - no.textContent; tm.textContent = (i * .175).toFixed(1) + 's'; await wait(still ? 0 : 55); }
    barp.classList.remove('run'); res.className = 'res st bad'; lbl.textContent = '2 failed'; await wait(250); fl.classList.remove('hid');
  };
  const l = live(el, go, 5200); $('.bt', el).addEventListener('click', () => l.take(go));
});
demo('flow', el => {
  const log = $('.log', el), R = [['GET', '/checkout', 200, 42], ['POST', '/api/orders', 201, 88], ['GET', '/products', 200, 19], ['GET', '/cart', 200, 24], ['PATCH', '/cart/2', 200, 31], ['GET', '/account', 200, 27]]; let i = 0;
  live(el, async wait => { const [m, p, s, t] = R[i++ % R.length], li = document.createElement('li'); li.className = 'in'; li.innerHTML = `<b>${m}</b><span>${p}</span><em>${s}</em><i>${t} ms</i>`; log.prepend(li); while (log.children.length > 4) log.lastChild.remove(); await wait(300); }, 1100);
});
demo('ci', el => {
  const msg = $('.cm .ty', el), text = msg.textContent, push = $('.pb', el), say = $('span', push), li = $$('.run li', el), res = $('.res', el), lbl = $('.res .lbl', el), ck = $$('.gt li .ck', el);
  const build = async wait => { say.textContent = 'Pushed'; res.className = 'res st wait'; lbl.textContent = 'Running'; li.forEach(x => { x.className = ''; }); for (const x of li) { x.className = 'go1'; await wait(still ? 0 : 1000); x.className = 'ok'; } res.className = 'res st on'; lbl.textContent = 'Passed'; };
  const l = live(el, async wait => { li.forEach(x => { x.className = ''; }); res.className = 'res st'; lbl.textContent = 'Waiting'; say.textContent = 'Push 2'; msg.textContent = ''; ck.forEach(c => { c.style.opacity = .15; }); await wait(700); for (const c of ck) { c.style.opacity = 1; await wait(260); } await type(msg, text, wait, 42); await wait(700); push.style.transform = 'scale(.94)'; await wait(170); push.style.transform = ''; await build(wait); });
  push.addEventListener('click', () => l.take(async wait => { msg.textContent = text; ck.forEach(c => { c.style.opacity = 1; }); await build(wait); }));
});
demo('share', el => {
  const box = $('.shr', el), sw = $('.tg', el), lbl = $('.lbl', el), n = $('.n', el); let v = 128;
  const turn = on => { box.classList.toggle('on', on); sw.setAttribute('aria-checked', on); lbl.textContent = on ? 'Public' : 'Off'; };
  const traffic = async (wait, k) => { for (let i = 0; i < k; i++) { await wait(260 + Math.random() * 700); n.textContent = ++v; } };
  const l = live(el, async wait => { turn(false); await wait(1300); turn(true); await traffic(wait, 12); }, 800);
  sw.addEventListener('click', () => { const on = !box.classList.contains('on'); l.take(async wait => { turn(on); if (on) await traffic(wait, 60); }); });
});
demo('disk', el => {
  const box = $('.dsk', el), li = $$('li', el), bars = $$('.br i', el), n = $('.n', el), w = bars.map(b => b.style.width), left = ['13 GB', '12 GB', '3 GB', '0 GB'];
  const reset = () => { box.classList.remove('done'); li.forEach(x => x.classList.remove('gone')); bars.forEach((b, i) => { b.style.width = w[i]; }); n.textContent = left[0]; };
  const clean = async wait => { for (let i = 0; i < li.length; i++) { li[i].classList.add('gone'); bars[i].style.width = 0; n.textContent = left[i + 1]; await wait(still ? 0 : 420); } box.classList.add('done'); };
  const l = live(el, async wait => { reset(); await wait(2200); await clean(wait); });
  $('.bt', el).addEventListener('click', () => l.take(async wait => { if (box.classList.contains('done')) { reset(); await wait(300); } await clean(wait); }));
});

// ---------- Your stack: Devtop's own rules for telling what a folder runs ----------
const STACKS = JSON.parse($('#stacks').textContent), chs = $$('.chs button'), fls = $('.fls'), prs = $('.prs'), run1 = $('.run1'), yours = $('.yours'), told = $('.pick .vh');
const esc = t => t.replace(/[&<>"]/g, c => `&#${c.charCodeAt(0)};`), pill = '<span class="st"><i></i><b></b></span>';
let reading = 0;
const paused = ms => new Promise(r => setTimeout(r, still ? 0 : ms));
async function show(s, name = 'shop', lg) {
  const me = ++reading; run1.disabled = true; run1.className = 'bt big grn run1'; $('span', run1).textContent = 'Start';
  $('.fn1').textContent = $('.pn1').textContent = name; $('.ad1').textContent = (name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 63) || 'app') + '.test';
  if (lg) $('.lg').innerHTML = lg;
  fls.innerHTML = s.f.map(([f, l]) => `<li><b>${esc(f) || '&nbsp;'}</b><code>${esc(l)}</code></li>`).join('');
  prs.innerHTML = s.p.map(([n, c, o]) => `<li class="no"><div class="nm"><b>${esc(n)}</b><span>${esc(c)}</span></div><code>${o}</code>${pill}</li>`).join('');
  const f = $$('li', fls), p = $$('li', prs), useful = s.f.filter(x => x[2]).length; let shown = 0, hit = 0;
  await paused(350);
  for (let i = 0; i < f.length; i++) {
    if (me !== reading) return; f.forEach(x => x.classList.remove('now')); f[i].classList.add('now'); await paused(300); if (me !== reading) return;
    if (!s.f[i][2]) continue;
    f[i].classList.add('hit'); hit++;
    // Several files can lead to one part, and one file to several: the last useful file brings in the rest.
    for (const to = hit === useful ? p.length : Math.min(hit, p.length); shown < to; shown++) { p[shown].classList.remove('no'); await paused(170); if (me !== reading) return; }
  }
  f.forEach(x => x.classList.remove('now')); run1.disabled = !p.length;
  told.textContent = p.length ? `Devtop would run ${s.p.map(x => x[0]).join(', ')}.` : '';
}
const MINE = { Monorepo: 'your monorepo', 'Your project': 'yours' };
const choose = i => { const s = STACKS[i]; chs.forEach((b, j) => b.setAttribute('aria-pressed', i === j)); $('.mine').textContent = MINE[s.n] || `your ${s.n} app`; return show(s, 'shop', $('.tile', chs[i]).outerHTML); };
chs.forEach((b, i) => b.addEventListener('click', () => { choose(i); if (small()) b.scrollIntoView({ inline: 'center', block: 'nearest', ...calm }); }));
run1.hidden = false;
run1.addEventListener('click', async () => {
  const me = reading, on = run1.classList.contains('red'), li = $$('li', prs);
  run1.className = 'bt big run1 ' + (on ? 'grn' : 'red'); $('span', run1).textContent = on ? 'Start' : 'Stop';
  for (const x of li) { if (on) { x.className = ''; continue; } x.className = 'go1'; await paused(480); if (me !== reading || !run1.classList.contains('red')) return; x.className = 'on'; }
});
if (!still) { $$('li', prs).forEach(x => x.classList.add('no')); seen([$('.rd')], .25, () => { if (!reading) choose(0); }); } else $$('li', prs).forEach(x => { x.className = ''; });

// A folder dropped here is read by this page alone, with the same rules. It never opens .env: the example file says enough.
const ROOT = ['node_modules', 'vendor', 'Pods', 'build', 'dist', 'target', 'storage', 'public', 'tmp', 'docs', 'scripts', 'e2e', 'tests', 'test', 'src', 'resources', 'config', 'database', 'bootstrap', 'routes'];
const open1 = (d, path) => new Promise(ok => d.getFile(path, {}, ok, () => ok(null))), text1 = async (d, path) => { const f = await open1(d, path); return f ? new Promise(ok => f.file(async x => ok(await x.text()), () => ok(''))) : null; };
const subs = async d => { const r = d.createReader(), out = []; for (;;) { const b = await new Promise(ok => r.readEntries(ok, () => ok([]))); if (!b.length) break; out.push(...b); } return out.filter(e => e.isDirectory && !e.name.startsWith('.') && !ROOT.includes(e.name)).sort((a, b) => a.name < b.name ? -1 : 1); };
async function readFolder(root) {
  const f = [], p = [], ports = { web: 4100, api: 8100 }, take = api => ports[api ? 'api' : 'web']++; let logo = '';
  const proc = await text1(root, 'Procfile.dev') ?? await text1(root, 'Procfile');
  if (proc) { proc.split('\n').forEach(l => { const i = l.indexOf(':'); if (i > 0 && !l.startsWith('#')) { f.push([f.length ? '' : 'Procfile', l.trim(), 1]); p.push([l.slice(0, i).trim(), l.slice(i + 1).trim(), '']); } }); if (p.length) return { f, p, logo: proc.includes('rails') ? 'rubyonrails' : '' }; }
  const many = s => /concurrently|turbo |nx |npm-run-all|run-p |lerna |pnpm -r|pnpm --recursive|--workspaces|yarn workspaces|foreman |overmind |honcho /.test(s.toLowerCase());
  const runner = async d => await open1(d, 'pnpm-lock.yaml') ? 'pnpm' : await open1(d, 'yarn.lock') ? 'yarn' : await open1(d, 'bun.lockb') || await open1(d, 'bun.lock') ? 'bun' : 'npm';
  const scripts = async d => { try { return JSON.parse(await text1(d, 'package.json') || '{}').scripts || {}; } catch { return {}; } };
  const app = async (d, at) => {
    const base = at ? at + '/' : '', name = at.split('/').pop(), s = await scripts(d), r = await runner(d);
    if (await open1(d, 'artisan')) {
      logo ||= 'laravel'; const c = await text1(d, 'composer.json') || '', o = take(true); f.push([base + 'artisan', '', 1]);
      p.push([name || 'app', c.includes('laravel/octane') ? `php artisan octane:start --watch --port=${o}` : `php artisan serve --port=${o}`, o]);
      if (c.includes('laravel/reverb')) { const v = take(true); f.push([base + 'composer.json', 'laravel/reverb', 1]); p.push([name ? name + '-reverb' : 'reverb', `php artisan reverb:start --port=${v}`, v]); }
      const q = (await text1(d, '.env.example') || '').match(/^QUEUE_CONNECTION=["' ]*(\w+)/m); if (q && !['sync', 'null'].includes(q[1])) { f.push([base + '.env.example', q[0], 1]); p.push([name ? name + '-queue' : 'queue', 'php artisan queue:listen --tries=1', '']); }
      if (/^(?!\s*(\/\/|\*|#)).*Schedule::/m.test(await text1(d, 'routes/console.php') || '')) { f.push([base + 'routes/console.php', 'Schedule::', 1]); p.push([name ? name + '-scheduler' : 'scheduler', 'php artisan schedule:work', '']); }
      if (s.dev && !many(s.dev)) { f.push([base + 'package.json', `"dev": "${s.dev}"`, 1]); p.push([name ? name + '-vite' : 'vite', `${r} run dev`, '']); }
    } else if (s.dev || s.start) {
      const x = s.dev || s.start, key = s.dev ? 'dev' : 'start', l = x.toLowerCase(), pin = x.match(/(?:(?:^|\s)(?:-p|--port)[ =]|PORT=)(\d{2,5})\b/), api = /backend|api|server/.test(name.toLowerCase()), o = pin ? pin[1] : take(api);
      const npm = r === 'npm', go = s.dev ? `${r} run dev` : `${r} start`, dash = npm ? ' --' : '', flag = /(^|\s)next( |$)/.test(l) ? `${dash} -p ${o}` : /vite|astro/.test(l) ? `${dash} --port ${o} --strictPort` : /nuxt|expo|remix/.test(l) ? `${dash} --port ${o}` : '';
      logo ||= [['next', 'nextdotjs'], ['nuxt', 'nuxt'], ['astro', 'astro'], ['expo', 'expo'], ['vite', 'vite'], ['nest', 'nestjs']].find(([w]) => l.includes(w))?.[1] || '';
      f.push([base + 'package.json', `"${key}": "${x}"`, 1]); p.push([name || 'web', pin ? go : flag ? go + flag : `PORT=${o} ${go}`, o]);
    } else if (await open1(d, 'manage.py')) { const o = take(true); logo ||= 'django'; f.push([base + 'manage.py', '', 1]); p.push([name || 'app', `python manage.py runserver ${o}`, o]); }
  };
  const s = await scripts(root), x = s.dev || s.start || '', dirs = [], top = await subs(root), groups = ['apps', 'packages', 'services'];
  for (const d of top.filter(d => !groups.includes(d.name))) dirs.push([d, d.name]);
  for (const g of top.filter(d => groups.includes(d.name))) for (const d of await subs(g)) dirs.push([d, `${g.name}/${d.name}`]);
  const under = async () => { for (const [d, at] of dirs.slice(0, 60)) if (p.length < 6) await app(d, at); };
  if (many(x)) { await under(); if (!p.length) await app(root, ''); } else { await app(root, ''); await under(); }
  if (!p.length) for (const [file, cmd, api, l] of [['go.mod', o => `PORT=${o} go run .`, 1, 'go'], ['bin/rails', o => `bin/rails server -p ${o}`, 1, 'rubyonrails']]) if (!p.length && await open1(root, file)) { const o = take(api); logo = l; f.push([file, '', 1]); p.push([l === 'go' ? 'app' : 'web', cmd(o), o]); }
  if (!p.length) for (const c of ['compose.yaml', 'compose.yml', 'docker-compose.yml', 'docker-compose.yaml']) if (!p.length && await open1(root, c)) { f.push([c, '', 1]); p.push(['containers', 'docker compose up', '']); }
  return { f, p, logo };
}
if (matchMedia('(hover: hover)').matches && 'webkitGetAsEntry' in (self.DataTransferItem?.prototype || {})) {
  $('.drop').hidden = false; let left;
  // Anywhere on the page will do, so a near miss doesn't open the folder in the browser.
  addEventListener('dragover', e => { if (![...e.dataTransfer.types].includes('Files')) return; e.preventDefault(); e.dataTransfer.dropEffect = 'copy'; yours.classList.add('over'); clearTimeout(left); left = setTimeout(() => yours.classList.remove('over'), 250); });
  addEventListener('drop', async e => {
    const it = [...e.dataTransfer.items].find(i => i.kind === 'file'); if (!it) return; e.preventDefault(); yours.classList.remove('over');
    const d = it.webkitGetAsEntry(); chs.forEach(b => b.setAttribute('aria-pressed', false)); $('.rd').scrollIntoView({ block: 'center', ...calm });
    const r = d?.isDirectory ? await readFolder(d) : { f: [], p: [] };
    if (!r.p.length) { reading++; run1.disabled = true; $('.fn1').textContent = $('.pn1').textContent = d?.name || 'That'; prs.innerHTML = ''; fls.innerHTML = `<li><b>${d?.isDirectory ? 'Nothing here says how it runs.' : 'That is a file. Drop the folder it is in.'}</b><code>${d?.isDirectory ? 'In Devtop you would type its command once.' : ''}</code></li>`; return; }
    $('.mine').textContent = d.name; show(r, d.name, r.logo ? `<i class="tile" style="--c:#2f7bf6"><svg viewBox="0 0 24 24"><use href="#l-${r.logo}"/></svg></i>` : '<i class="tile"></i>');
  });
}

// ---------- The command bar works here as it does in the app ----------
const cmdk = $('.cmdk'), ask1 = $('input', cmdk), cmds = $('ul', cmdk); let list = [], sel = 0;
const to = h => { const e = $(h); e.scrollIntoView({ block: 'start', ...calm }); }, GH = 'https://github.com/islandboymv/devtop';
const ACTS = [
  ['Start everything', 'Play the opening', 'start run play projects', () => { scrollTo({ top: 0, behavior: 'instant' }); setTimeout(() => start.click(), 250); }],
  ['Download for Mac', 'Free and open source', 'download get install dmg', () => $('.hero .dl').click()],
  ['Switch light and dark', 'Every window on this page', 'dark light mode theme night', () => theme.click()],
  ...STACKS.map((s, i) => [`Try it with ${s.n}`, 'What Devtop would run', 'stack project framework ' + s.n, () => { to('#product'); choose(i); }]),
  ['Catch an email', 'See the inbox', 'mail email inbox smtp', () => to('[data-demo=mail]')], ['Run the tests', 'Two of them fail', 'tests failing', () => { to('[data-demo=test]'); $('[data-demo=test] .bt').click(); }],
  ['Push and watch the build', 'GitHub Actions', 'git ci commit push deploy', () => { to('[data-demo=ci]'); $('.pb').click(); }], ['Free up disk space', '13 GB in the sample', 'disk storage clean cache', () => to('[data-demo=disk]')],
  ['Ask an agent', 'The built-in MCP server', 'agents mcp ai claude codex cursor', () => to('#agents')], ['Who it’s for', '', 'who people', () => to('#who')], ['Questions', '', 'faq help why', () => to('#questions')], ['Copy the Homebrew commands', '', 'brew homebrew terminal install', () => { to('#get'); copy.click(); }], ['Read the code', 'On GitHub', 'github source open', () => { location.href = GH; }],
];
function match() {
  const q = ask1.value.trim().toLowerCase().split(/\s+/).filter(Boolean); list = ACTS.filter(a => q.every(w => a.slice(0, 3).join(' ').toLowerCase().includes(w))).slice(0, 7); sel = 0;
  cmds.innerHTML = list.map(([n, h], i) => `<li class="li" role="option" id="c${i}" aria-selected="${i === 0}"><b>${n}</b><span>${h}</span></li>`).join('') || '<li class="li none">Nothing by that name. Try “tests” or “next”.</li>'; mark();
}
const mark = () => { $$('[role=option]', cmds).forEach((l, i) => { l.setAttribute('aria-selected', i === sel); if (i === sel) l.scrollIntoView({ block: 'nearest' }); }); list.length ? ask1.setAttribute('aria-activedescendant', 'c' + sel) : ask1.removeAttribute('aria-activedescendant'); };
const call = () => { if (cmdk.open) return cmdk.close(); fold(false); ask1.value = ''; match(); cmdk.showModal(); ask1.focus(); }, go = i => { const a = list[i]; if (!a) return; cmdk.close(); a[3](); };
ask1.addEventListener('input', match); cmdk.addEventListener('click', e => { if (e.target === cmdk) return cmdk.close(); const l = e.target.closest('[role=option]'); if (l) go([...cmds.children].indexOf(l)); });
cmdk.addEventListener('keydown', e => { if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); sel = (sel + (e.key === 'ArrowDown' ? 1 : -1) + list.length) % (list.length || 1); mark(); } else if (e.key === 'Enter') { e.preventDefault(); go(sel); } });
addEventListener('keydown', e => { if ((e.metaKey || e.ctrlKey) && !e.altKey && e.key.toLowerCase() === 'k' || e.ctrlKey && e.altKey && e.code === 'Space') { e.preventDefault(); call(); } });
[$('.k-b'), $('.try')].forEach(b => { b.hidden = false; b.addEventListener('click', call); });

// ---------- Agents: the answer arrives a line at a time, and Devtop's window follows ----------
const prompts = $$('.prompts button'), talks = $$('.talk'), panes = $$('.pn');
const view = k => panes.forEach(p => p.classList.toggle('on', p.dataset.pane === k));
let lines = [], asked = false;
function ask(n) {
  asked = true; prompts.forEach((b, i) => b.setAttribute('aria-pressed', i === n)); talks.forEach((t, i) => t.classList.toggle('on', i === n));
  lines.forEach(clearTimeout); $$('.talk .wait').forEach(e => e.classList.remove('wait'));
  const said = $$('li, .it', talks[n]), shown = said.map(e => e.dataset.pane).filter(Boolean);
  if (still) return view(shown.at(-1));
  view(shown[0]); said.forEach(e => e.classList.add('wait')); lines = said.map((e, i) => setTimeout(() => { e.classList.remove('wait'); if (e.dataset.pane) view(e.dataset.pane); }, 500 + i * 1100));
}
prompts.forEach((b, i) => b.addEventListener('click', () => ask(i))); seen([$('.term')], .3, () => { if (!asked) ask(0); });

// ---------- Who it's for ----------
const gal = $('.gal'), arr = $('.arr'), [back, next] = $$('button', arr); arr.hidden = false;
const ends = () => { back.disabled = gal.scrollLeft < 8; next.disabled = gal.scrollLeft > gal.scrollWidth - gal.clientWidth - 8; };
[back, next].forEach((b, i) => b.addEventListener('click', () => gal.scrollBy({ left: (i ? 1 : -1) * ($('.per').offsetWidth + 20) * 2, ...calm }))); gal.addEventListener('scroll', ends, { passive: true }); ends();

// ---------- Activity Monitor's list turns into Devtop's; figures count up ----------
const procs = $('.procs'), seg = $$('.seg button'), name = on => { procs.classList.toggle('on', on); seg.forEach((b, i) => b.setAttribute('aria-pressed', on === (i === 1))); };
$('.seg').hidden = false; seg.forEach((b, i) => b.addEventListener('click', () => name(i === 1)));
if (!still) {
  name(false); seen([procs], .6, () => setTimeout(() => name(true), 900));
  seen($$('.nums [data-n]'), .4, el => { const to = +el.dataset.n, t0 = performance.now(), f = now => { const k = clamp((now - t0) / 1400); el.textContent = Math.round(to * (1 - (1 - k) ** 4)); if (k < 1) requestAnimationFrame(f); }; requestAnimationFrame(f); });
}

// The download starts on this page; what comes next takes the place of the line beside the button.
$$('.dl').forEach(a => a.addEventListener('click', () => { if (a.href.endsWith('.dmg')) $('.got').innerHTML = 'Downloading. <a href="#get">Opening it the first time</a>'; }));

const copy = $('.copy');
if (navigator.clipboard) {
  copy.hidden = false;
  copy.addEventListener('click', () => navigator.clipboard.writeText(copy.previousElementSibling.textContent).then(() => { copy.textContent = 'Copied'; setTimeout(() => { copy.textContent = 'Copy'; }, 1600); }, () => getSelection().selectAllChildren(copy.previousElementSibling)));
}

// ---------- Questions open and close smoothly, one at a time ----------
for (const d of $$('.faq details')) {
  const s = $('summary', d), a = $('p', d);
  s.addEventListener('click', e => {
    if (still) { if (!d.open) $$('.faq details[open]').forEach(o => { o.open = false; }); return; }
    e.preventDefault();
    if (d.dataset.busy) return;
    const shut = (x, done) => { x.dataset.busy = 1; const h = x.offsetHeight, top = $('summary', x).offsetHeight; x.animate([{ height: h + 'px' }, { height: top + 'px' }], { duration: 320, easing: 'cubic-bezier(.2, .7, .1, 1)' }).onfinish = () => { x.open = false; delete x.dataset.busy; done?.(); }; x.style.height = ''; };
    if (d.open) return shut(d);
    $$('.faq details[open]').forEach(o => shut(o));
    d.dataset.busy = 1; const from = d.offsetHeight; d.open = true; const to = d.offsetHeight;
    d.animate([{ height: from + 'px' }, { height: to + 'px' }], { duration: 420, easing: 'cubic-bezier(.2, .7, .1, 1)' }).onfinish = () => delete d.dataset.busy;
    a.animate([{ opacity: 0, transform: 'translateY(-6px)' }, { opacity: 1, transform: 'none' }], { duration: 380, delay: 60, easing: 'ease-out', fill: 'backwards' });
  });
}

// ---------- "See all tools" opens and closes smoothly ----------
for (const d of $$('details.all')) {
  const s = $('summary', d), ease = 'cubic-bezier(.2, .7, .1, 1)';
  s.addEventListener('click', e => {
    if (still) return; e.preventDefault(); if (d.dataset.busy) return; d.dataset.busy = 1; d.style.overflow = 'hidden';
    const done = () => { d.style.overflow = ''; delete d.dataset.busy; };
    const from = d.offsetHeight;
    if (d.open) { d.open = false; const to = d.offsetHeight; d.open = true; d.animate([{ height: from + 'px' }, { height: to + 'px' }], { duration: 380, easing: ease }).onfinish = () => { d.open = false; done(); }; return; }
    d.open = true; const to = d.offsetHeight;
    d.animate([{ height: from + 'px' }, { height: to + 'px' }], { duration: 520, easing: ease }).onfinish = done;
    $$('dl > div', d).forEach((c, i) => c.animate([{ opacity: 0, transform: 'translateY(12px)' }, { opacity: 1, transform: 'none' }], { duration: 420, delay: 40 + i * 45, easing: 'ease-out', fill: 'backwards' }));
  });
}
