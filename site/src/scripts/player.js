// The page works without this: previous, next and the tiles are links. With WebGL 2, the picture moves in a small,
// slow orbit and the next one takes over in place.
import { createRenderer } from './renderer.js';

const LOOP = 10000, DISSOLVE = 900, REST = 2500;
// A swipe is a quick, mostly sideways flick. Anything slower is a drag, which moves the view.
const FLICK_MS = 300, FLICK_PX = 50;
const $ = id => document.getElementById(id);
const { site, order, scenes } = JSON.parse($('scenes').textContent);
const main = document.querySelector('main'), canvas = $('view'), tiles = $('tiles'), panel = $('data');
const clamp = x => Math.max(-1, Math.min(1, x));
const beside = (id, by) => order[(order.indexOf(id) + by + order.length) % order.length];
const path = id => `/photo/${id}/`;
const busy = on => { $('loading').textContent = on ? 'Loading…' : ''; };

$('all').onclick = () => {
  tiles.showModal();
  const here = tiles.querySelector('[aria-current]');
  here?.focus({ preventScroll: true });
  here?.scrollIntoView({ block: 'nearest' });
};
$('shut').onclick = () => tiles.close();

let renderer = null, current = null, shown = Number(main.dataset.id), pointer = null;
const play = {
  on: !matchMedia('(prefers-reduced-motion:reduce)').matches,
  turn: 0, phase: 0, cam: [0, 0], from: null, fromCam: [0, 0], mix: 1,
  touched: -Infinity, last: 0, loading: false, fill: true, mode: 'photo',
};

const cache = new Map();
function get(id) {
  if (!cache.has(id)) {
    const loading = renderer.load(id, scenes[id]);
    loading.catch(() => cache.delete(id));
    cache.set(id, loading);
  }
  return cache.get(id);
}

// Keep the neighbours loaded, so that the next dissolve does not wait, and drop the rest to spare the GPU.
function near() {
  const around = [beside(current.id, -1), beside(current.id, 1)];
  const wanted = [current.id, play.from?.id, ...around];
  for (const [id, scene] of cache) {
    if (wanted.includes(id)) continue;
    cache.delete(id);
    scene.then(renderer.free, () => {});
  }
  around.forEach(id => get(id).catch(() => {}));
}

// Everything on the page that names the current photograph.
function describe(id) {
  const { title, date, credit, url, width, height, range, score, invented } = scenes[id];
  const el = (tag, props) => Object.assign(document.createElement(tag), props);
  const parts = [el('strong', { textContent: title, title }), el('span', { textContent: [date, credit].filter(Boolean).join(' · ') })];
  if (/^https?:/.test(url || '')) parts.push(el('a', { href: url, textContent: 'Library record' }));
  $('credit').replaceChildren(...parts);
  document.title = `${title} · ${site}`;
  canvas.setAttribute('aria-label', title);
  $('prev').href = path(beside(id, -1));
  $('next').href = path(beside(id, 1));
  for (const a of tiles.querySelectorAll('.grid a')) {
    if (a.getAttribute('href') === path(id)) a.setAttribute('aria-current', 'page');
    else a.removeAttribute('aria-current');
  }
  $('range').textContent = range.toFixed(3);
  $('score').textContent = score.toFixed(2);
  $('invented').textContent = `${(invented * 100).toFixed(1)}%`;
  $('size').textContent = `${width} × ${height}`;
}

// Dissolve from the current picture, held where it is, to another. The newest request wins.
// `how` is 'pushState', 'replaceState' or nothing, when the address has already changed.
async function go(id, how) {
  const turn = ++play.turn;
  shown = id;
  play.loading = true;
  busy(true);
  let scene;
  try {
    scene = await get(id);
  } catch (e) {
    console.error(e);
    if (turn === play.turn) location.assign(path(id));
    return;
  }
  if (turn !== play.turn) return;
  busy(false);
  Object.assign(play, { loading: false, from: current, fromCam: play.cam, mix: 0, phase: 0, cam: [0, 0] });
  current = scene;
  if (how) history[how](null, '', path(id));
  describe(id);
  near();
}

function advance(time) {
  const dt = Math.min(time - play.last, 100), range = current.info.range;
  play.last = time;
  if (play.from && (play.mix += dt / DISSOLVE) >= 1) play.from = null;
  let goal;
  if (time - play.touched < REST && pointer) {
    goal = [pointer[0] * range * .5, pointer[1] * range * .12];
  } else {
    if (play.on && !tiles.open) play.phase += dt / LOOP;
    if (play.phase >= 1 && !play.loading) {
      // Someone reading the numbers keeps the picture they are reading about.
      if (panel.hidden) go(beside(current.id, 1), 'replaceState');
      else play.phase = 0;
    }
    const a = 2 * Math.PI * Math.min(play.phase, 1);
    goal = [Math.sin(a) * range * .4, (1 - Math.cos(a)) * range * .06];
  }
  play.cam = play.cam.map((c, i) => c + (goal[i] - c) * .12);
}

// The progress mark traces the orbit itself: a small ellipse, and a dot going round it.
function mark() {
  const trace = $('trace'), done = Math.min(play.phase, 1), at = trace.getPointAtLength(done * trace.getTotalLength());
  trace.style.strokeDasharray = `${done} 1`;
  $('dot').setAttribute('cx', at.x);
  $('dot').setAttribute('cy', at.y);
}

function tick(time) {
  requestAnimationFrame(tick);
  advance(time);
  renderer.render({ ...play, current });
  // The canvas takes over once it has something to show.
  main.classList.add('live');
  mark();
  if (!panel.hidden) $('camera').textContent = play.cam.map(c => (c >= 0 ? '+' : '') + c.toFixed(3)).join(', ');
}

let idle;
function stir() {
  document.body.classList.remove('idle');
  clearTimeout(idle);
  idle = setTimeout(() => document.body.classList.add('idle'), REST);
}

function controls() {
  canvas.onpointerleave = () => { pointer = null; };
  canvas.onpointermove = e => {
    if (e.pointerType !== 'mouse' && !e.buttons) return;
    play.touched = performance.now();
    pointer = [clamp(e.clientX / canvas.clientWidth * 2 - 1), clamp(1 - e.clientY / canvas.clientHeight * 2)];
  };
  let start = null;
  canvas.onpointerdown = e => { start = e.pointerType === 'touch' && e.isPrimary ? e : null; };
  canvas.onpointercancel = () => { start = null; };
  canvas.onpointerup = e => {
    if (!start || e.pointerId !== start.pointerId) return;
    const dx = e.clientX - start.clientX, dy = e.clientY - start.clientY, quick = e.timeStamp - start.timeStamp < FLICK_MS;
    start = null;
    if (!quick || Math.abs(dx) < FLICK_PX || Math.abs(dx) < 2 * Math.abs(dy)) return;
    // The next picture starts its own orbit, not where the finger left off.
    play.touched = -Infinity;
    pointer = null;
    go(beside(shown, dx < 0 ? 1 : -1), 'pushState');
  };
  // Plain clicks change the picture in place; anything else is left to the browser.
  addEventListener('click', e => {
    const a = e.target.closest('#prev, #next, .grid a');
    if (!a || e.button || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    e.preventDefault();
    tiles.close();
    go(Number(a.pathname.split('/')[2]), 'pushState');
  });
  addEventListener('popstate', () => go(Number(location.pathname.split('/')[2]) || order[0]));
  addEventListener('keydown', e => {
    if (tiles.open || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key === 'ArrowLeft') go(beside(shown, -1), 'pushState');
    if (e.key === 'ArrowRight') go(beside(shown, 1), 'pushState');
    if (e.key === 'Escape') showData(false);
  });

  const pause = () => {
    $('pause').querySelector('path').setAttribute('d', play.on ? 'M3 2h3v12H3zM10 2h3v12h-3z' : 'M4 2l10 6-10 6z');
    $('pause').setAttribute('aria-label', play.on ? 'Pause' : 'Play');
  };
  $('pause').onclick = () => { play.on = !play.on; pause(); };
  pause();
  $('fit').onclick = () => {
    play.fill = !play.fill;
    $('fit').setAttribute('aria-label', play.fill ? 'Show the whole picture' : 'Fill the screen');
  };

  $('nerds').onclick = () => showData(panel.hidden);
  $('data-shut').onclick = () => { showData(false); $('nerds').focus(); };
  for (const b of panel.querySelectorAll('[data-mode]')) {
    b.onclick = () => setMode(b.dataset.mode);
  }
  for (const type of ['pointermove', 'pointerdown', 'keydown']) addEventListener(type, stir);
}

function setMode(mode) {
  play.mode = mode;
  for (const b of panel.querySelectorAll('[data-mode]')) b.setAttribute('aria-pressed', b.dataset.mode === mode);
}

// Closing the panel also puts the photograph back.
function showData(open) {
  panel.hidden = !open;
  $('nerds').setAttribute('aria-expanded', open);
  if (!open) setMode('photo');
}

async function start() {
  renderer = createRenderer(canvas);
  if (!renderer) return main.classList.add('still');
  busy(true);
  current = await get(shown);
  controls();
  describe(shown);
  near();
  busy(false);
  for (const node of document.querySelectorAll('#player [hidden]')) node.removeAttribute('hidden');
  stir();
  requestAnimationFrame(tick);
}

// Without the player the still photograph, shown whole, and the links remain.
start().catch(e => {
  main.classList.add('still');
  busy(false);
  console.error(e);
});
