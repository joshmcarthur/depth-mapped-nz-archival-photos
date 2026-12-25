// Draws a scene as two displaced meshes: the filled background, then the photograph torn where depth jumps.
// The mesh and shaders come from parallax/viewer.html.
const PIVOT = .25;
// Grow the picture towards the screen's edges, but never so far that less than 80% of it shows either way.
const CROP = 1.25;
export const MODES = { photo: [0, 0], depth: [1, 0], filled: [0, 1] };

// Disparity d: 0 is infinitely far, 1 the nearest thing. A sideways camera move shifts a point in proportion to d.
const VS = `#version 300 es
in vec2 uv;uniform sampler2D dep;uniform vec2 cam;uniform float zoom;out vec2 t;out float d;
void main(){t=uv;float s=texture(dep,uv).r;d=s*s;vec2 p=(uv*2.-1.)*vec2(1,-1)*zoom;
gl_Position=vec4(p+cam*(d-${PIVOT}),1.-2.*sqrt(d)*.98,1);}`;

const FS = `#version 300 es
precision highp float;in vec2 t;in float d;uniform sampler2D img,dep,front;uniform float cut,fade,map,tint;out vec4 o;
vec3 heat(float x){return clamp(vec3(1.6*x+.08,1.7*x-.45,.35+.9*x-2.4*x*x+1.2*x*x*x),0.,1.);}
float depthAt(vec2 v){float s=texture(dep,v).r;return s*s;}
void main(){vec2 n=vec2(textureSize(dep,0)),e=2.5*max(1.,max(n.x,n.y)/1046.)/n;
if(cut>0.){float a=depthAt(t+vec2(e.x,0)),b=depthAt(t-vec2(e.x,0)),c=depthAt(t+vec2(0,e.y)),f=depthAt(t-vec2(0,e.y));
 float hi=max(max(a,b),max(c,f)),lo=min(min(a,b),min(c,f));if(hi-lo>.3*hi&&hi-lo>.03&&d<hi*.97)discard;}
vec3 col=mix(texture(img,t).rgb,heat(pow(depthAt(t),.45)),map);
if(tint>0.){float s=texture(front,t).r;col=mix(col,vec3(.94,.6,.1),.6*smoothstep(.004,.02,s*s-d));}
o=vec4(col*fade,fade);}`;

const loadImage = src => new Promise((ok, no) => {
  const image = new Image();
  image.onload = () => ok(image);
  image.onerror = () => no(Error(`${src} did not load`));
  image.src = src;
});

// Returns null where there is no WebGL 2.
export function createRenderer(canvas) {
  const gl = canvas.getContext('webgl2', { antialias: true });
  if (!gl) return null;

  const program = gl.createProgram();
  for (const [kind, source] of [[gl.VERTEX_SHADER, VS], [gl.FRAGMENT_SHADER, FS]]) {
    const shader = gl.createShader(kind);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
    gl.attachShader(program, shader);
  }
  gl.bindAttribLocation(program, 0, 'uv');
  gl.linkProgram(program);
  gl.useProgram(program);
  const u = Object.fromEntries(['img', 'dep', 'front', 'cam', 'zoom', 'cut', 'fade', 'map', 'tint']
    .map(name => [name, gl.getUniformLocation(program, name)]));
  gl.uniform1i(u.img, 0);
  gl.uniform1i(u.dep, 1);
  gl.uniform1i(u.front, 2);
  gl.enable(gl.DEPTH_TEST);
  gl.depthFunc(gl.LEQUAL);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);

  const texture = (source, mip) => {
    const t = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, t);
    gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
    for (const k of ['WRAP_S', 'WRAP_T']) gl.texParameteri(gl.TEXTURE_2D, gl['TEXTURE_' + k], gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, mip ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR);
    if (mip) gl.generateMipmap(gl.TEXTURE_2D);
    return t;
  };
  const bind = (unit, t) => { gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, t); };

  const grids = new Map();
  const grid = (nx, ny) => {
    const key = `${nx},${ny}`;
    if (grids.has(key)) return grids.get(key);
    const points = new Float32Array((nx + 1) * (ny + 1) * 2), index = new Uint32Array(nx * ny * 6);
    let i = 0;
    for (let y = 0; y <= ny; y++) for (let x = 0; x <= nx; x++) { points[i++] = x / nx; points[i++] = y / ny; }
    i = 0;
    for (let y = 0; y < ny; y++) for (let x = 0; x < nx; x++) {
      const a = y * (nx + 1) + x, b = a + nx + 1;
      index.set([a, b, a + 1, a + 1, b, b + 1], i);
      i += 6;
    }
    const vao = gl.createVertexArray();
    gl.bindVertexArray(vao);
    for (const [target, data] of [[gl.ARRAY_BUFFER, points], [gl.ELEMENT_ARRAY_BUFFER, index]]) {
      gl.bindBuffer(target, gl.createBuffer());
      gl.bufferData(target, data, gl.STATIC_DRAW);
    }
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    grids.set(key, { vao, count: index.length });
    return grids.get(key);
  };

  const viewport = (info, w, h, fill) => {
    const a = info.width / info.height, ca = w / h;
    const grow = fill ? Math.min(CROP, a / ca > 1 ? a / ca : ca / a) : 1;
    const vw = Math.min(w, h * a) * grow, vh = vw / a;
    gl.viewport(Math.round((w - vw) / 2), Math.round((h - vh) / 2), Math.round(vw), Math.round(vh));
  };

  const draw = (scene, cam, fade, [map, tint]) => {
    gl.bindVertexArray(scene.mesh.vao);
    gl.uniform2f(u.cam, cam[0], cam[1]);
    gl.uniform1f(u.zoom, 1.02 + .76 * Math.abs(cam[0]) + .76 * Math.abs(cam[1]));
    gl.uniform1f(u.fade, fade);
    gl.uniform1f(u.map, map);
    bind(2, scene.tex.depth);
    for (const [photo, depth, front] of [[scene.tex.back, scene.tex.backDepth, 0], [scene.tex.photo, scene.tex.depth, 1]]) {
      bind(0, photo);
      bind(1, depth);
      gl.uniform1f(u.cut, front);
      gl.uniform1f(u.tint, front ? 0 : tint);
      gl.drawElements(gl.TRIANGLES, scene.mesh.count, gl.UNSIGNED_INT, 0);
    }
  };

  return {
    async load(id, info) {
      const [photo, depth, back, backDepth] = await Promise.all(
        ['photo.jpg', 'depth.png', 'back.jpg', 'backdepth.png'].map(file => loadImage(`/scenes/${id}/${file}`)));
      return {
        id,
        info,
        tex: { photo: texture(photo, true), depth: texture(depth), back: texture(back, true), backDepth: texture(backDepth) },
        mesh: grid(Math.min(640, depth.width >> 1), Math.min(640, depth.height >> 1)),
      };
    },
    free(scene) {
      Object.values(scene.tex).forEach(t => gl.deleteTexture(t));
    },
    // `from`, when given, is the last picture dissolving away from where it was held.
    render({ current, cam, from, fromCam, mix, fill, mode }) {
      const ratio = Math.min(devicePixelRatio || 1, 2);
      const w = Math.round(canvas.clientWidth * ratio), h = Math.round(canvas.clientHeight * ratio);
      if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
      gl.viewport(0, 0, w, h);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      viewport(current.info, w, h, fill);
      draw(current, cam, 1, MODES[mode]);
      if (!from) return;
      gl.clear(gl.DEPTH_BUFFER_BIT);
      viewport(from.info, w, h, fill);
      gl.enable(gl.BLEND);
      draw(from, fromCam, 1 - mix, MODES[mode]);
      gl.disable(gl.BLEND);
    },
  };
}
