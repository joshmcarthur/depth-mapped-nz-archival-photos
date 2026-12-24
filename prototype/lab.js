// Throwaway lab for trying depth ideas on existing scenes. The mesh and shaders come from parallax/viewer.html.
const PIVOT = .25;
const $ = id => document.getElementById(id);
const cv = $('view');
const gl = cv.getContext('webgl2', { antialias: true, preserveDrawingBuffer: true });
const still = matchMedia('(prefers-reduced-motion:reduce)').matches;
const clamp = (x, lo, hi) => Math.max(lo, Math.min(hi, x));

function program(vs, fs) {
  const p = gl.createProgram();
  for (const [kind, src] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
    const h = gl.createShader(kind);
    gl.shaderSource(h, src);
    gl.compileShader(h);
    if (!gl.getShaderParameter(h, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(h));
    gl.attachShader(p, h);
  }
  gl.bindAttribLocation(p, 0, 'uv');
  gl.linkProgram(p);
  const found = {};
  return { use: () => gl.useProgram(p), u: n => found[n] ??= gl.getUniformLocation(p, n) };
}

const MESH_VS = `#version 300 es
in vec2 uv;uniform sampler2D dep;uniform vec2 cam;uniform float zoom;out vec2 t;out float d;
void main(){t=uv;float s=texture(dep,uv).r;d=s*s;vec2 p=(uv*2.-1.)*vec2(1,-1)*zoom;
gl_Position=vec4(p+cam*(d-${PIVOT}),1.-2.*sqrt(d)*.98,1);}`;

// cut tears the front layer where depth jumps.
const MESH_FS = `#version 300 es
precision highp float;in vec2 t;in float d;uniform sampler2D img,dep;uniform float cut,fade;out vec4 o;
float depthAt(vec2 v){float s=texture(dep,v).r;return s*s;}
void main(){vec2 e=2.5/vec2(textureSize(dep,0));
if(cut>0.){float a=depthAt(t+vec2(e.x,0)),b=depthAt(t-vec2(e.x,0)),c=depthAt(t+vec2(0,e.y)),f=depthAt(t-vec2(0,e.y));
 float hi=max(max(a,b),max(c,f)),lo=min(min(a,b),min(c,f));if(hi-lo>.3*hi&&hi-lo>.03&&d<hi*.97)discard;}
o=vec4(texture(img,t).rgb*fade,fade);}`;

function texture(source, mip) {
  const t = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, t);
  gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
  for (const k of ['WRAP_S', 'WRAP_T']) gl.texParameteri(gl.TEXTURE_2D, gl['TEXTURE_' + k], gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, mip ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR);
  if (mip) gl.generateMipmap(gl.TEXTURE_2D);
  return t;
}

const bind = (unit, t) => { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, t); };

const grids = new Map();
const grid = (nx, ny) => grids.get(`${nx},${ny}`) ?? grids.set(`${nx},${ny}`, makeGrid(nx, ny)).get(`${nx},${ny}`);

function makeGrid(nx, ny) {
  const v = new Float32Array((nx + 1) * (ny + 1) * 2), ix = new Uint32Array(nx * ny * 6);
  let i = 0;
  for (let y = 0; y <= ny; y++) for (let x = 0; x <= nx; x++) { v[i++] = x / nx; v[i++] = y / ny; }
  i = 0;
  for (let y = 0; y < ny; y++) for (let x = 0; x < nx; x++) {
    const a = y * (nx + 1) + x, b = a + nx + 1;
    ix.set([a, b, a + 1, a + 1, b, b + 1], i);
    i += 6;
  }
  const vao = gl.createVertexArray();
  gl.bindVertexArray(vao);
  for (const [target, data] of [[gl.ARRAY_BUFFER, v], [gl.ELEMENT_ARRAY_BUFFER, ix]]) {
    gl.bindBuffer(target, gl.createBuffer());
    gl.bufferData(target, data, gl.STATIC_DRAW);
  }
  gl.enableVertexAttribArray(0);
  gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
  return { draw() { gl.bindVertexArray(vao); gl.drawElements(gl.TRIANGLES, ix.length, gl.UNSIGNED_INT, 0); } };
}

const loadImage = src => new Promise((ok, no) => {
  const i = new Image();
  i.onload = () => ok(i);
  i.onerror = () => no(Error(`${src} did not load`));
  i.src = src;
});

async function loadScene(id) {
  const base = `../data/scenes/${id}/`;
  const info = await (await fetch(base + 'scene.json')).json();
  const [photo, depth, back, backDepth] = await Promise.all(['photo.jpg', 'depth.png', 'back.jpg', 'backdepth.png'].map(n => loadImage(base + n)));
  return {
    info,
    tex: { photo: texture(photo, true), depth: texture(depth), back: texture(back, true), backDepth: texture(backDepth) },
    mesh: grid(Math.min(640, depth.width >> 1), Math.min(640, depth.height >> 1)),
  };
}

// The groups shown over the picture, in the order it runs. Chosen by hand: flat views and pictures from the front line
// are left out.
const GROUPS = {
  'Harbours': [22821794, 23100498, 22469417, 22842975, 23210390, 22457517, 22763394],
  'Gatherings': [23160849, 22750536, 29939839, 23109443, 22817681],
  'At work': [23084907, 22790691, 22721879, 22899511, 23133406, 22756066, 22781470, 22707019],
  'Streets and towns': [22739669, 22763750, 23143318, 22757624, 22761454, 30660827, 22309245, 22755840],
  'Bush': [23254942, 23526469, 23149708, 22760559, 30628747],
};
const ORDER = Object.values(GROUPS).flat();

let meshes, current = null, fill = true;

function drawScene(s, view, fade = 1) {
  meshes.use();
  gl.uniform1i(meshes.u('img'), 0);
  gl.uniform1i(meshes.u('dep'), 1);
  gl.uniform2f(meshes.u('cam'), view[0], view[1]);
  gl.uniform1f(meshes.u('zoom'), 1.02 + .76 * Math.abs(view[0]) + .76 * Math.abs(view[1]));
  gl.uniform1f(meshes.u('fade'), fade);
  for (const [photo, depth, front] of [[s.tex.back, s.tex.backDepth, 0], [s.tex.photo, s.tex.depth, 1]]) {
    bind(0, photo);
    bind(1, depth);
    gl.uniform1f(meshes.u('cut'), front);
    s.mesh.draw();
  }
}

const cache = new Map();
const get = id => cache.get(id) ?? cache.set(id, loadScene(id)).get(id);
const beside = (id, by) => ORDER[(ORDER.indexOf(id) + by + ORDER.length) % ORDER.length];

// Keep the neighbours loaded, so that the next dissolve does not wait, and drop the rest to spare the GPU.
function near() {
  const id = current.info.id, around = [beside(id, -1), beside(id, 1)];
  const wanted = [id, play.from?.info.id, ...around];
  for (const [other, scene] of cache) {
    if (wanted.includes(other)) continue;
    cache.delete(other);
    scene.then(s => Object.values(s.tex).forEach(t => gl.deleteTexture(t)));
  }
  around.forEach(get);
}

// The picture moves in a small, slow orbit, wider than it is tall, that starts and ends straight on. There the next
// one takes over. It holds while the visitor moves the pointer or drags, then carries on.
const LOOP = 10000, DISSOLVE = 900, REST = 2500;
const play = { on: !still, turn: 0, phase: 0, cam: [0, 0], from: null, fromCam: [0, 0], mix: 1, touched: -Infinity, last: 0, loading: false };
let pointer = null;

function orbit(s, phase) {
  const a = 2 * Math.PI * phase, r = s.info.range;
  return [Math.sin(a) * r * .4, (1 - Math.cos(a)) * r * .06];
}

function setCredit(s) {
  const { title, date, credit, url } = s.info;
  const parts = [Object.assign(document.createElement('strong'), { textContent: title, title }),
    Object.assign(document.createElement('span'), { textContent: [date, credit].filter(Boolean).join(' · ') })];
  if (/^https?:/.test(url || '')) parts.push(Object.assign(document.createElement('a'), { href: url, textContent: 'Record' }));
  $('credit').replaceChildren(...parts);
  cv.setAttribute('aria-label', title);
}

// Dissolve from the current picture, held where it is, to another. The newest request wins.
async function go(id) {
  const turn = ++play.turn;
  play.loading = true;
  const s = await get(id);
  if (turn !== play.turn) return;
  play.loading = false;
  Object.assign(play, { from: current, fromCam: play.cam, mix: 0, phase: 0, cam: [0, 0] });
  current = s;
  setCredit(s);
  near();
}

const turnTo = by => go(beside(current.info.id, by));

function advance(time) {
  const dt = Math.min(time - play.last, 100);
  play.last = time;
  if (play.from && (play.mix += dt / DISSOLVE) >= 1) play.from = null;
  let goal;
  if (time - play.touched < REST && pointer) {
    goal = [pointer[0] * current.info.range * .5, pointer[1] * current.info.range * .12];
  } else {
    if (play.on && !$('tiles').open) play.phase += dt / LOOP;
    if (play.phase >= 1 && !play.loading) turnTo(1);
    goal = orbit(current, Math.min(play.phase, 1));
  }
  play.cam = play.cam.map((c, i) => c + (goal[i] - c) * .12);
}

function canvasSize() {
  const r = Math.min(devicePixelRatio || 1, 2), w = Math.round(cv.clientWidth * r), h = Math.round(cv.clientHeight * r);
  if (cv.width !== w || cv.height !== h) { cv.width = w; cv.height = h; }
  return [w, h];
}

// Grow the picture towards the screen's edges, but never so far that less than 80% of it shows either way. On a
// narrow screen that leaves dark bands rather than losing the picture. The whole picture is one press away.
const CROP = 1.25;
function frame(s, w, h) {
  const a = s.info.width / s.info.height, ca = w / h;
  const grow = fill ? Math.min(CROP, a / ca > 1 ? a / ca : ca / a) : 1;
  const vw = Math.min(w, h * a) * grow, vh = vw / a;
  gl.viewport(Math.round((w - vw) / 2), Math.round((h - vh) / 2), Math.round(vw), Math.round(vh));
}

// The progress mark traces the orbit itself: a small ellipse, and a dot going round it.
function mark() {
  const path = $('trace'), done = Math.min(play.phase, 1), at = path.getPointAtLength(done * path.getTotalLength());
  path.style.strokeDasharray = `${done} 1`;
  $('dot').setAttribute('cx', at.x);
  $('dot').setAttribute('cy', at.y);
}

function tick(time) {
  requestAnimationFrame(tick);
  advance(time);
  const [w, h] = canvasSize();
  gl.viewport(0, 0, w, h);
  gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
  frame(current, w, h);
  drawScene(current, play.cam);
  if (play.from) {
    // The last picture dissolves away from where it was.
    gl.clear(gl.DEPTH_BUFFER_BIT);
    frame(play.from, w, h);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    drawScene(play.from, play.fromCam, 1 - play.mix);
    gl.disable(gl.BLEND);
  }
  mark();
}

let idle;
function stir() {
  document.body.classList.remove('idle');
  clearTimeout(idle);
  idle = setTimeout(() => document.body.classList.add('idle'), REST);
}

async function tile(id) {
  const info = await (await fetch(`../data/scenes/${id}/scene.json`)).json();
  const b = document.createElement('button');
  b.style.setProperty('--a', info.width / info.height);
  b.dataset.id = id;
  b.append(Object.assign(document.createElement('img'), { src: `../data/scenes/${id}/thumb.jpg`, alt: info.title, loading: 'lazy' }));
  b.title = info.title;
  b.onclick = () => { $('tiles').close(); go(id); };
  return b;
}

async function buildTiles() {
  const groups = await Promise.all(Object.entries(GROUPS).map(async ([name, ids]) => {
    const grid = Object.assign(document.createElement('div'), { className: 'grid' });
    grid.append(...await Promise.all(ids.map(tile)));
    return [Object.assign(document.createElement('h2'), { textContent: name }), grid];
  }));
  $('groups').append(...groups.flat());
}

function openTiles() {
  for (const b of $('groups').querySelectorAll('button')) b.toggleAttribute('aria-current', +b.dataset.id === current.info.id);
  $('tiles').showModal();
  const here = $('groups').querySelector('[aria-current]');
  here?.focus({ preventScroll: true });
  here?.scrollIntoView({ block: 'center' });
}

async function start() {
  meshes = program(MESH_VS, MESH_FS);
  gl.enable(gl.DEPTH_TEST);
  gl.depthFunc(gl.LEQUAL);

  current = await get(ORDER[0]);
  setCredit(current);
  near();
  await buildTiles();

  cv.onpointerleave = () => { pointer = null; };
  cv.onpointermove = e => {
    if (e.pointerType !== 'mouse' && !e.buttons) return;
    play.touched = performance.now();
    pointer = [clamp(e.clientX / cv.clientWidth * 2 - 1, -1, 1), clamp(1 - e.clientY / cv.clientHeight * 2, -1, 1)];
  };
  $('all').onclick = openTiles;
  $('shut').onclick = () => $('tiles').close();
  $('prev').onclick = () => turnTo(-1);
  $('next').onclick = () => turnTo(1);
  $('fit').onclick = () => { fill = !fill; $('fit').setAttribute('aria-label', fill ? 'Show the whole picture' : 'Fill the screen'); };
  const label = () => { $('pause').querySelector('path').setAttribute('d', play.on ? 'M3 2h3v12H3zM10 2h3v12h-3z' : 'M4 2l10 6-10 6z'); $('pause').setAttribute('aria-label', play.on ? 'Pause' : 'Play'); };
  $('pause').onclick = () => { play.on = !play.on; label(); };
  label();
  addEventListener('keydown', e => {
    if ($('tiles').open) return;
    if (e.key === 'ArrowLeft') turnTo(-1);
    if (e.key === 'ArrowRight') turnTo(1);
  });
  for (const type of ['pointermove', 'pointerdown', 'keydown']) addEventListener(type, stir);
  stir();
  requestAnimationFrame(tick);
}

const fail = message => { $('credit').textContent = message; };
if (!gl) fail('This lab needs WebGL 2, which this browser does not offer.');
else start().catch(e => { fail('The lab could not load: ' + e.message); console.error(e); });
