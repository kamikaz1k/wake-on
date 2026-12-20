'use strict';
/* The room each globe sits in: a procedural HDR panorama (walls, a window, a soft lamp, glows and
   many small lights), prefiltered by roughness for reflections, plus the out-of-focus background
   the camera sees behind the globe (each small light becomes a bokeh disc). */
G.NLMAX = 80;
G.glsl.room = `
uniform vec3 uWallLo, uWallHi, uCeil, uFloor;
uniform vec4 uWin; uniform vec3 uWinLo, uWinHi;
uniform vec4 uSoft; uniform vec3 uSoftCol;
uniform vec4 uGlow[4]; uniform vec3 uGlowCol[4];
uniform int uNL; uniform vec4 uLp[${G.NLMAX}]; uniform vec4 uLc[${G.NLMAX}];
uniform float uSeed;
float wrapA(float a){ return a - 6.28318531*floor(a/6.28318531+0.5); }
vec3 dirAE(float az, float el){ float c = cos(el); return vec3(sin(az)*c, sin(el), -cos(az)*c); }
vec3 windowAt(vec4 w, vec3 lo, vec3 hi, float az, float el){
  float da = wrapA(az - w.x), de = el - w.y;
  vec2 q = vec2(da/w.z, de/w.w);
  float inside = smoothstep(1.0, 0.95, abs(q.x))*smoothstep(1.0, 0.96, abs(q.y));
  float m = smoothstep(0.05,0.025,abs(q.x)) + smoothstep(0.04,0.02,abs(abs(q.y)-0.34));
  float frost = fbm(q*2.5+uSeed);
  vec3 c = mix(lo, hi, sat(q.y*0.5+0.5)) * (0.7+0.6*frost);
  float halo = exp(-2.2*max(length(max(abs(q)-1., 0.)), 0.));
  return c*inside*(1.-sat(m)*0.93) + mix(lo,hi,0.5)*0.035*halo*(1.-inside);
}
vec3 room(vec3 d, bool points){
  float az = atan(d.x,-d.z), el = asin(clamp(d.y,-1.,1.));
  float n = fbm3(d*2.2+uSeed), n2 = fbm3(d*5.+uSeed*1.7);
  vec3 c = mix(uWallLo, uWallHi, smoothstep(-0.2,0.75,d.y)) * (0.5+1.0*n);
  float furn = smoothstep(0.5,0.62,vnoise(vec2(az*2.1+uSeed*3., 0.5))) * smoothstep(0.34,0.24,el) * smoothstep(-0.02,0.03,el);
  c *= 1.-0.65*furn;
  c = mix(c, uCeil*(0.7+0.6*n2), smoothstep(0.62,0.9,d.y));
  c = mix(c, uFloor*(0.7+0.5*n2), smoothstep(0.02,-0.1,d.y));
  c += windowAt(uWin, uWinLo, uWinHi, az, el);
  vec3 sd = dirAE(uSoft.x,uSoft.y); float ang = acos(clamp(dot(d,sd),-1.,1.));
  c += uSoftCol * smoothstep(uSoft.z, uSoft.z*uSoft.w, ang);
  for(int i=0;i<4;i++){ vec3 g = dirAE(uGlow[i].x,uGlow[i].y); c += uGlowCol[i]*exp(-uGlow[i].z*(1.-dot(d,g))); }
  if(points){
    for(int i=0;i<uNL;i++){
      float a2 = 2.*(1.-dot(d,uLp[i].xyz)), r = uLp[i].w;
      c += uLc[i].rgb * (smoothstep(r*r*1.7, r*r*0.5, a2) + 0.012*exp(-a2/(r*r*40.)));
    }
  }
  return c;
}
`;

G.initEnv = function () {
  const gl = G.gl, H = G.glsl;
  const big = G.quality.envW;
  G.envP = {
    sharp: G.program(G.FSQ, H.head + H.noise + `
      vec2 dirToEq(vec3 d){ return vec2(atan(d.x, -d.z)*0.15915494+0.5, acos(clamp(d.y,-1.,1.))*0.31830989); }
      vec3 eqToDir(vec2 uv){ float ph=(uv.x-0.5)*6.28318531, th=uv.y*PI; float s=sin(th); return vec3(s*sin(ph), cos(th), -s*cos(ph)); }
      ` + H.room + `
      in vec2 vUv; out vec4 o; uniform float uPoints;
      void main(){ o = vec4(room(eqToDir(vUv), uPoints > 0.5), 1.); }`, 'envSharp'),
    pre: G.program(G.FSQ, H.head + `
      vec2 dirToEq(vec3 d){ return vec2(atan(d.x, -d.z)*0.15915494+0.5, acos(clamp(d.y,-1.,1.))*0.31830989); }
      vec3 eqToDir(vec2 uv){ float ph=(uv.x-0.5)*6.28318531, th=uv.y*PI; float s=sin(th); return vec3(s*sin(ph), cos(th), -s*cos(ph)); }
      in vec2 vUv; out vec4 o; uniform sampler2D uSrc; uniform float uRough, uSrcW, uClamp;
      float rad(uint b){ b=(b<<16u)|(b>>16u); b=((b&0x55555555u)<<1u)|((b&0xAAAAAAAAu)>>1u); b=((b&0x33333333u)<<2u)|((b&0xCCCCCCCCu)>>2u);
        b=((b&0x0F0F0F0Fu)<<4u)|((b&0xF0F0F0F0u)>>4u); b=((b&0x00FF00FFu)<<8u)|((b&0xFF00FF00u)>>8u); return float(b)*2.3283064365386963e-10; }
      void main(){
        vec3 N = eqToDir(vUv); vec3 V = N; float a = max(uRough*uRough, 0.002);
        vec3 up = abs(N.y) < 0.99 ? vec3(0,1,0) : vec3(1,0,0); vec3 T = normalize(cross(up,N)), B = cross(N,T);
        vec3 acc = vec3(0); float ws = 0.; const uint NS = 128u;
        for(uint i=0u;i<NS;i++){
          vec2 xi = vec2((float(i)+0.5)/float(NS), rad(i));
          float phi = 6.28318531*xi.x, ct = sqrt((1.-xi.y)/(1.+(a*a-1.)*xi.y)), st = sqrt(max(1.-ct*ct,0.));
          vec3 Hh = T*(st*cos(phi)) + B*(st*sin(phi)) + N*ct; vec3 L = 2.*dot(V,Hh)*Hh - V; float nl = dot(N,L);
          if(nl > 0.){
            float D = a*a/(PI*pow(ct*ct*(a*a-1.)+1., 2.)); float pdf = D*0.25;
            float lod = 0.5*log2((1./(float(NS)*pdf+1e-5)) / (4.*PI/(uSrcW*uSrcW*0.5))) + 1.2;
            acc += min(textureLod(uSrc, dirToEq(L), max(lod,0.)).rgb, vec3(uClamp))*nl; ws += nl;
          }
        }
        o = vec4(acc/max(ws,1e-4), 1.);
      }`, 'envPre'),
    disc: G.program(G.FSQ, H.head + `
      vec2 dirToEq(vec3 d){ return vec2(atan(d.x, -d.z)*0.15915494+0.5, acos(clamp(d.y,-1.,1.))*0.31830989); }
      vec3 eqToDir(vec2 uv){ float ph=(uv.x-0.5)*6.28318531, th=uv.y*PI; float s=sin(th); return vec3(s*sin(ph), cos(th), -s*cos(ph)); }
      in vec2 vUv; out vec4 o; uniform sampler2D uSrc; uniform float uR;
      void main(){
        vec3 N = eqToDir(vUv); vec3 up = abs(N.y) < 0.99 ? vec3(0,1,0) : vec3(1,0,0);
        vec3 T = normalize(cross(up,N)), B = cross(N,T); vec3 acc = vec3(0);
        for(int i=0;i<96;i++){ float r = sqrt((float(i)+0.5)/96.)*uR, th = float(i)*2.39996323;
          acc += textureLod(uSrc, dirToEq(normalize(N + T*(r*cos(th)) + B*(r*sin(th)))), 1.5).rgb; }
        o = vec4(acc/96., 1.);
      }`, 'envDisc'),
    plate: G.program(G.FSQ, H.head + `
      vec2 dirToEq(vec3 d){ return vec2(atan(d.x, -d.z)*0.15915494+0.5, acos(clamp(d.y,-1.,1.))*0.31830989); }
      in vec2 vUv; out vec4 o; uniform sampler2D uRoomBlur; uniform mat4 uInvVP; uniform vec3 uCamW; uniform float uBokehR;
      uniform int uNL; uniform vec4 uLp[${G.NLMAX}]; uniform vec4 uLc[${G.NLMAX}];
      void main(){
        vec4 h = uInvVP*vec4(vUv*2.-1., 1., 1.); vec3 d = normalize(h.xyz/h.w - uCamW);
        vec3 c = textureLod(uRoomBlur, dirToEq(d), 0.).rgb;
        float fw = length(fwidth(d));
        for(int i=0;i<uNL;i++){
          float rho = uBokehR*uLc[i].a; float ang = sqrt(max(2.*(1.-dot(d,uLp[i].xyz)), 0.));
          if(ang > rho*1.1) continue;
          float r = uLp[i].w, q = ang/rho;
          float disc = smoothstep(rho, rho - 2.*fw - 0.05*rho, ang);
          float prof = 0.78 + 0.22*smoothstep(0.5, 1., q) + 0.10*smoothstep(0.86, 0.97, q);
          c += uLc[i].rgb*(r*r)/(rho*rho)*disc*prof;
        }
        o = vec4(c, 1.);
      }`, 'plate'),
  };
  const lv = Math.round(Math.log2(big)) + 1;
  const mk = (w, h, mips) => G.tex({ w, h, internal: gl.RGBA16F, format: gl.RGBA, type: gl.HALF_FLOAT,
    min: mips ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR, wrapS: gl.REPEAT, levels: mips ? Math.floor(Math.log2(w)) + 1 : 1 });
  G.envT = { src: mk(big, big / 2, true), spec: mk(big, big / 2, true), room: mk(512, 256, true), blur: mk(512, 256, false) };
  G.envF = {
    src: G.fbo(G.envT.src), room: G.fbo(G.envT.room), blur: G.fbo(G.envT.blur),
    spec: [0, 1, 2, 3, 4, 5, 6].map(l => G.fbo(G.envT.spec, { level: l })),
  };
};

/* Build the light list and uniform block for a design's room. */
G.envUniforms = function (e) {
  const dir = (az, el) => [Math.sin(az) * Math.cos(el), Math.sin(el), -Math.cos(az) * Math.cos(el)];
  const lp = new Float32Array(G.NLMAX * 4), lc = new Float32Array(G.NLMAX * 4);
  const n = Math.min(e.lights.length, G.NLMAX), rho = e.bokehR;
  for (let i = 0; i < n; i++) {
    const L = e.lights[i], d = dir(L.az, L.el), bs = L.bokeh || 1;
    lp.set([d[0], d[1], d[2], L.r], i * 4);
    const gain = (rho * bs) * (rho * bs) / (L.r * L.r);   /* col is the brightness of the bokeh disc */
    lc.set([L.col[0] * gain, L.col[1] * gain, L.col[2] * gain, bs], i * 4);
  }
  const glow = new Float32Array(16), glowC = new Float32Array(12);
  (e.glows || []).slice(0, 4).forEach((g, i) => { glow.set([g.az, g.el, g.k, 0], i * 4); glowC.set(g.col, i * 3); });
  return {
    uWallLo: e.wallLo, uWallHi: e.wallHi, uCeil: e.ceil, uFloor: e.floor,
    uWin: [e.win.az, e.win.el, e.win.w, e.win.h], uWinLo: e.win.lo, uWinHi: e.win.hi,
    uSoft: [e.soft.az, e.soft.el, e.soft.r, e.soft.inner || 0.6], uSoftCol: e.soft.col,
    uGlow: { v4: glow }, uGlowCol: { v3: glowC },
    uNL: { int: n }, uLp: { v4: lp }, uLc: { v4: lc }, uSeed: e.seed || 1, uBokehR: rho,
  };
};

G.buildEnv = function (design) {
  const gl = G.gl, P = G.envP, T = G.envT, F = G.envF;
  const U = G.envU = G.envUniforms(design.env);
  gl.disable(gl.BLEND); gl.disable(gl.DEPTH_TEST);
  /* sharp panorama with lights, and its mips */
  G.bind(F.src); G.use(P.sharp, Object.assign({ uPoints: 1 }, U)); G.quad();
  gl.bindTexture(gl.TEXTURE_2D, T.src.tex); gl.generateMipmap(gl.TEXTURE_2D);
  /* roughness levels */
  for (let l = 0; l <= 6; l++) {
    G.bind(F.spec[l]);
    G.use(P.pre, { uSrc: T.src, uRough: Math.max(l / 6, 0.0), uSrcW: T.src.w, uClamp: l === 0 ? 1e4 : 60 });
    if (l === 0) { G.use(P.sharp, Object.assign({ uPoints: 1 }, U)); }
    G.quad();
  }
  /* room without the small lights, disc-blurred: what the lens does to a far background */
  G.bind(F.room); G.use(P.sharp, Object.assign({ uPoints: 0 }, U)); G.quad();
  gl.bindTexture(gl.TEXTURE_2D, T.room.tex); gl.generateMipmap(gl.TEXTURE_2D);
  G.bind(F.blur); G.use(P.disc, { uSrc: T.room, uR: design.env.bokehR * 1.0 }); G.quad();
  /* how bright the room makes a surface that faces up: the table as the base and the glass see it */
  const px = new Float32Array(4 * (T.spec.w >> 6));
  gl.bindFramebuffer(gl.FRAMEBUFFER, F.spec[6].f); gl.readPixels(0, 0, T.spec.w >> 6, 1, gl.RGBA, gl.FLOAT, px);
  const up = [0, 0, 0], nn = px.length / 4; for (let i = 0; i < nn; i++) for (let k = 0; k < 3; k++) up[k] += px[i * 4 + k] / nn;
  if (up[0] + up[1] + up[2] < 1e-4) { up[0] = up[1] = up[2] = 0.25; } /* read-back refused: a neutral guess */
  const kd = design.keyDir, kc = design.keyCol;
  G.tableLight = design.tableLight || [up[0] * 1.1 + kc[0] * kd[1] * 0.75, up[1] * 1.1 + kc[1] * kd[1] * 0.75, up[2] * 1.1 + kc[2] * kd[1] * 0.75];
  G.plateDirty = true;
};
