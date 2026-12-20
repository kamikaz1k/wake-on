'use strict';
/* Snow. The liquid is a reduced-order model integrated on the CPU (a handful of numbers); the
   flakes are integrated on the GPU, one texel each, against that flow.

   Liquid, in the globe's own frame:
   - eight concentric shells, each with its own angular velocity. The glass drags the outer shell,
     shells drag each other, the cards inside act as baffles. So when the globe is turned the core
     lags behind, and when it stops the liquid carries on (spin-up / spin-down).
   - the secondary circulation that spin-down drives (in along the floor, up the axis: the
     tea-leaf effect), as a closed-form quadrupole that is tangent to the glass.
   - a Hill's-vortex dipole kicked by linear acceleration, also tangent to the glass.
   - up to eight Lamb-Oseen-like vortex blobs shed by each jerk; they weaken and their cores spread.
   - two octaves of curl noise for the turbulence; the small eddies die first.
   Flakes: Stokes settling of a thin disc (1.5x faster edge-on than broadside, so a tilted flake
   glides sideways), tumbling with the local vorticity, slow turn to broadside, centrifuging out
   of anything that spins, landing on the drift and on the tops of the cards, and re-entrainment
   when the flow over the bed is fast enough. */
(function () {
  const NS = 8, NB = 8, GR = 196; /* gravity in globe radii per second^2, for a 100 mm globe */
  G.SIMW = 256;

  G.glsl.flake = `
uniform vec2 uMix; /* fraction of fine dust, fraction of glitter */
void flakeTraits(float id, out float kind, out float size, out float vt, out float flut){
  float h1 = hash11(id*0.731+0.11), h2 = hash11(id*1.237+7.3);
  kind = h1 < uMix.x ? 1. : (h1 < uMix.x + uMix.y ? 2. : 0.);
  float s = pow(h2, 2.4);
  size = kind == 1. ? 0.0024+0.0018*h2 : kind == 2. ? 0.0036+0.0034*h2 : 0.0040 + 0.0095*s;
  vt = kind == 1. ? 0.035+0.05*h2 : (0.085 + 12.*size)*(0.8+0.4*hash11(id*3.3+1.7));
  flut = kind == 0. ? 0.9*smoothstep(0.008,0.015,size) : 0.12;
}
`;
  G.glsl.fluid = `
uniform vec3 uShell[${NS}]; uniform vec3 uHill; uniform vec4 uQuad;
uniform vec4 uBlobC[${NB}]; uniform vec3 uBlobG[${NB}];
uniform vec3 uTurb, uTurbOff1, uTurbOff2; uniform float uTime;
vec3 shellW(float r){ float x = clamp(r*${NS}.-0.5, 0., ${NS - 0.5}); int i = int(floor(x)); float f = x - float(i);
  if(i >= ${NS - 1}) return uShell[${NS - 1}]*(1.-2.*f);
  return mix(uShell[i], uShell[i+1], f); }
vec3 npot(vec3 p){ return vec3(vnoise3(p), vnoise3(p+vec3(31.4,17.2,5.7)), vnoise3(p+vec3(-11.3,47.1,23.9))) - 0.5; }
float wallRamp(vec3 x){ float d = min(1.-length(x), x.y - groundY(x.xz)); float t = clamp(d/0.16, 0., 1.); return t*t*(3.-2.*t); }
vec3 pot(vec3 x){ float rp = wallRamp(x); return rp*rp*(uTurb.x*0.55*npot(x/0.55 + uTurbOff1) + uTurb.y*0.26*npot(x/0.26 + uTurbOff2)); }
vec3 curlNoise(vec3 x){ const float e = 0.02; vec3 dx = vec3(e,0,0), dy = vec3(0,e,0), dz = vec3(0,0,e);
  vec3 px1 = pot(x+dx), px0 = pot(x-dx), py1 = pot(x+dy), py0 = pot(x-dy), pz1 = pot(x+dz), pz0 = pot(x-dz);
  return vec3((py1.z-py0.z)-(pz1.y-pz0.y), (pz1.x-pz0.x)-(px1.z-px0.z), (px1.y-px0.y)-(py1.x-py0.x))/(2.*e); }
vec3 fluid(vec3 x, out vec3 vort){
  float r = length(x), r2 = r*r;
  vec3 w = shellW(r); vec3 u = cross(w, x); vort = 2.*w;
  vec3 a = uQuad.xyz; float z = dot(x,a); vec3 pv = x - z*a; float p2 = dot(pv,pv);
  vec3 uh = 1.5*((1.-2.*r2)*uHill + dot(x,uHill)*x);
  uh += uQuad.w*((-(1.-r2) + 2.*z*z)*pv + (2.*z*(1.-r2) - 2.*z*p2)*a);
  for(int i=0;i<${NB};i++){ vec3 d = x - uBlobC[i].xyz; float e = exp(-dot(d,d)/(uBlobC[i].w*uBlobC[i].w)); uh += cross(uBlobG[i], d)*e; vort += 2.*uBlobG[i]*e; }
  u += uh*smoothstep(0., 0.07, 1.-r);
  u += curlNoise(x);
  vort += npot(x/0.4 + uTurbOff1.zxy)*6.*(uTurb.x/0.55 + uTurb.y/0.26);
  /* the bed: nothing flows down into it, and turbulence throws bursts up off it */
  float dg = x.y - groundY(x.xz);
  if(u.y < 0.) u.y *= smoothstep(0., 0.12, dg);
  u.y += uTurb.z*max(vnoise3(vec3(x.xz*5., uTime*1.5)) - 0.45, 0.)*4.*exp(-max(dg,0.)/0.08);
  return u;
}
`;

  G.initSim = function () {
    const gl = G.gl, H = G.glsl, W = G.SIMW;
    const mk = () => G.tex({ w: W, h: W, internal: gl.RGBA32F, format: gl.RGBA, type: gl.FLOAT, filter: gl.NEAREST });
    const S = G.sim = { W, cur: 0, frame: 0 };
    S.tex = [[mk(), mk(), mk()], [mk(), mk(), mk()]];
    /* Phones may refuse three float targets at once: then the same step runs once per texture,
       each pass keeping one output (the others go to NONE). */
    S.passes = S.tex.map(t => {
      try { return [G.fbo(t)]; } catch (e) {
        return t.map((x, i) => {
          const f = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, f);
          gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0 + i, gl.TEXTURE_2D, x.tex, 0);
          gl.drawBuffers(t.map((_, k) => k === i ? gl.COLOR_ATTACHMENT0 + k : gl.NONE));
          const st = gl.checkFramebufferStatus(gl.FRAMEBUFFER);
          if (st !== gl.FRAMEBUFFER_COMPLETE) throw new Error('snow texture ' + i + ' refused 0x' + st.toString(16));
          return { f, w: W, h: W };
        });
      }
    });
    G.caps.simPasses = S.passes[0].length;
    const acc = () => G.tex({ w: 256, h: 256, internal: gl.R16F, format: gl.RED, type: gl.HALF_FLOAT });
    S.accRaw = acc(); S.acc = acc(); S.accTmp = acc(); S.accRawF = G.fbo(S.accRaw); S.accF = G.fbo(S.acc); S.accTmpF = G.fbo(S.accTmp);
    S.stepP = G.program(G.FSQ, H.head + H.noise + H.ground + H.flake + H.fluid + `
      uniform sampler2D uP, uN, uV, uTerr, uAcc; uniform sampler2DArray uLayers;
      uniform vec3 uGrav, uOmG; uniform float uDt, uAccK, uFrame; uniform int uNLayer; uniform float uLz[5]; uniform vec4 uLr[5]; uniform float uLth[5];
      layout(location=0) out vec4 oP; layout(location=1) out vec4 oN; layout(location=2) out vec4 oV;
      float surfaceAt(vec2 xz, out float isFig){
        vec2 t = xz*0.5+0.5; vec4 terr = texture(uTerr, t); float acc = texture(uAcc, t).r; isFig = terr.g;
        float base = terr.g > 0.5 ? terr.r - 0.014 : groundY(xz);
        return base + min(acc*uAccK, mix(1., 0.014, terr.g));
      }
      float gOnly(vec2 xz){ vec2 t = xz*0.5+0.5; return groundY(xz) + texture(uAcc, t).r*uAccK*(1. - texture(uTerr, t).g); }
      void main(){
        ivec2 tc = ivec2(gl_FragCoord.xy);
        vec4 P = texelFetch(uP,tc,0), Nn = texelFetch(uN,tc,0), Vv = texelFetch(uV,tc,0);
        float id = float(tc.y*${W} + tc.x);
        float kind, size, vt, flut; flakeTraits(id, kind, size, vt, flut);
        float h2 = hash11(id*1.237+7.3), h3 = hash11(id*2.117+3.9), h4 = hash11(id*4.471+9.1);
        vec3 x = P.xyz; float state = P.w; vec3 n = normalize(Nn.xyz); float ph = Nn.w; vec3 v = Vv.xyz; float age = Vv.w + uDt;
        float gmag = length(uGrav); vec3 gh = uGrav/max(gmag,1e-4);
        float isFig; float hs = surfaceAt(x.xz, isFig);
        if(state > 0.5){
          /* too steep a pile slumps: resting flakes creep downhill until the slope is at its angle of repose */
          if(isFig < 0.5){ vec2 e = vec2(0.02, 0.);
            float gx = gOnly(x.xz+e.xy) - gOnly(x.xz-e.xy), gz = gOnly(x.xz+e.yx) - gOnly(x.xz-e.yx); vec2 gr = vec2(gx, gz)/(2.*e.x); float sl = length(gr);
            if(sl > 0.42){ x.xz -= gr/sl*min((sl-0.42)*1.6, 0.9)*uDt; float f2; hs = surfaceAt(x.xz, f2); }
            float rm = sqrt(max(0.93 - hs*hs, 0.01)), rx = length(x.xz); if(rx > rm) x.xz *= rm/rx; }
          x.y = hs; v = vec3(0.);
          vec3 vo; vec3 u = fluid(vec3(x.x, x.y+0.05, x.z), vo);
          float thr = 0.32 + 0.5*h3;
          float lift = max(length(u) - thr, 0.)*7. + max(uGrav.y + 0.4, 0.)*9.;
          float rnd = hash31(vec3(id*0.37, uFrame*0.73, 3.7));
          if(rnd < lift*uDt*3.){
            state = 0.; x.y += 0.014; age = 0.;
            v = u*0.7 + vec3(0., 0.25+0.5*h2, 0.)*min(length(u), 2.) - gh*0.3*max(uGrav.y+0.4, 0.);
          } else {
            vec3 fl = normalize(vec3((h2-0.5)*0.9, 1., (h4-0.5)*0.9));
            n = normalize(mix(n, fl*(dot(n,fl) < 0. ? -1. : 1.), min(uDt*6., 1.)));
          }
        } else {
          vec3 vort; vec3 u = fluid(x, vort);
          float gn = dot(n, gh);
          vec3 vs = vt*min(gmag, 4.)*(1.5*gh - 0.5*gn*n);
          vec3 om = shellW(length(x)) + uOmG; float o2 = dot(om,om); vec3 oa = om/max(sqrt(o2),1e-4); vec3 pv = x - dot(x,oa)*oa;
          vec3 target = u + vs + (vt/${GR}.)*o2*pv;
          vec3 xo = x;
          v = mix(target, v, exp(-uDt/0.05));
          x += v*uDt;
          /* orientation: carried round by the eddies, rocking if large, easing to broadside-on */
          vec3 wt = 0.5*vort;
          ph += uDt*(3.5+4.*h3);
          float aa = h4*6.2832 + uTime*0.2;
          wt += vec3(cos(aa), 0., sin(aa))*(flut*cos(ph)*(3.5+4.*h3));
          n += uDt*cross(wt, n);
          n += 1.4*uDt*min(length(vs)/max(vt,1e-3), 2.)*gn*(gh - gn*n);
          n = normalize(n);
          /* glass: a soft bounce, then it slides */
          float r = length(x); const float rw = 0.972;
          if(r > rw){ vec3 nr = x/r; x = nr*rw; float vn = dot(v,nr); if(vn > 0.) v -= 1.25*vn*nr; }
          /* cards */
          float hsN = surfaceAt(x.xz, isFig);
          for(int i=0;i<uNLayer;i++){
            float dz = x.z - uLz[i];
            if(abs(dz) < uLth[i]){
              vec2 uv = (x.xy - uLr[i].xy)/uLr[i].zw;
              if(uv.x > 0. && uv.x < 1. && uv.y > 0. && uv.y < 1.){
                float a = textureLod(uLayers, vec3(uv, float(i)), 1.).a;
                if(a > 0.5 && !(isFig > 0.5 && x.y > hsN - 0.03)){
                  float side = xo.z - uLz[i] < 0. ? -1. : 1.;
                  x.z = uLz[i] + side*(uLth[i] + 0.002); v.z *= -0.2;
                }
              }
            }
          }
          hsN = surfaceAt(x.xz, isFig);
          if(x.y < hsN + 0.003){
            if(length(u) < 0.28 + 0.3*h3 && uGrav.y < -0.5){ state = 1.; x.y = hsN; v = vec3(0.); age = 0.; }
            else { x.y = hsN + 0.003; if(v.y < 0.) v.y *= -0.15; }
          }
        }
        oP = vec4(x, state); oN = vec4(n, ph); oV = vec4(v, age);
      }`, 'simStep');
    S.initP = G.program(G.FSQ, H.head + H.noise + H.ground + `
      layout(location=0) out vec4 oP; layout(location=1) out vec4 oN; layout(location=2) out vec4 oV; uniform float uSeed, uAloft;
      void main(){ ivec2 tc = ivec2(gl_FragCoord.xy); float id = float(tc.y*${W} + tc.x);
        vec3 h = hash33(vec3(id*0.317+uSeed, id*0.113+2.3, 4.1)); vec3 k = hash33(vec3(id*0.71, uSeed*3.1+1.3, id*0.027+8.7));
        float r = 0.80*sqrt(h.x), a = h.y*6.2832; vec3 x = vec3(r*cos(a), 0., r*sin(a)); x.y = groundY(x.xz); float st = 1.;
        if(k.x < uAloft){ float rr = 0.9*pow(k.y, 0.333); float th = acos(2.*k.z-1.); x = rr*vec3(sin(th)*cos(a), cos(th), sin(th)*sin(a)); x.y = max(x.y, groundY(x.xz)+0.02); st = 0.; }
        oP = vec4(x, st); oN = vec4(normalize(vec3(h.z-0.5, 1., h.x-0.5)), h.y*6.28); oV = vec4(0.); }`, 'simInit');
    S.splatP = G.program(H.head + `
      uniform sampler2D uP; uniform int uCount;
      void main(){ ivec2 tc = ivec2(gl_VertexID % ${W}, gl_VertexID / ${W}); vec4 P = texelFetch(uP, tc, 0);
        gl_Position = P.w > 0.5 ? vec4(P.x, P.z, 0., 1.) : vec4(3., 3., 0., 1.); gl_PointSize = 5.; }`,
      H.head + `out vec4 o; void main(){ vec2 d = (gl_PointCoord-0.5)*5.; o = vec4(exp(-dot(d,d)/2.88)); }`, 'splat');
    S.blurP = G.program(G.FSQ, H.head + `in vec2 vUv; out vec4 o; uniform sampler2D uSrc; uniform float uStep;
      void main(){ vec2 e = vec2(uStep/256.); float s = 0.; for(int j=-2;j<=2;j++) for(int i=-2;i<=2;i++){ float w = exp(-float(i*i+j*j)/3.); s += w*texture(uSrc, vUv + vec2(i,j)*e).r; }
        o = vec4(s/8.76); }`, 'accBlur');
    S.pointVAO = gl.createVertexArray();
    G.fluidReset();
  };

  G.fluidReset = function () {
    const F = G.fluidS = { shell: [], hill: [0, 0, 0], quad: [0, 1, 0, 0], blobs: [], E1: 0, E2: 0, off1: [3, 7, 11], off2: [13, 5, 2], cool: 0, t: 0, rnd: G.rng(4242), prevOm: [0, 0, 0] };
    for (let i = 0; i < NS; i++) F.shell.push([0, 0, 0]);
    for (let i = 0; i < NB; i++) F.blobs.push({ c: [0, 0, 0], g: [0, 0, 0], s: 0.3, tau: 1 });
    F.u = { uShell: { v3: new Float32Array(NS * 3) }, uHill: [0, 0, 0], uQuad: [0, 1, 0, 0], uBlobC: { v4: new Float32Array(NB * 4) }, uBlobG: { v3: new Float32Array(NB * 3) },
      uTurb: [0, 0, 0], uTurbOff1: F.off1, uTurbOff2: F.off2, uTime: 0, uGrav: [0, -1, 0], uOmG: [0, 0, 0] };
  };
  G.simReset = function (seed, aloft) {
    const gl = G.gl, S = G.sim;
    gl.disable(gl.BLEND); gl.disable(gl.DEPTH_TEST);
    for (const k of [0, 1]) for (const f of S.passes[k]) { G.bind(f); G.use(S.initP, { uSeed: seed || 1, uAloft: aloft || 0 }); G.quad(); }
    S.cur = 0; S.frame = 0; G.fluidReset(); G.simSplat();
    if (G.kin && G.scene && G.design) for (let i = 0; i < 3; i++) G.simStep(1 / 240, G.kin);
  };
  G.simSplat = function () {
    const gl = G.gl, S = G.sim;
    G.bind(S.accRawF); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE);
    G.use(S.splatP, { uP: S.tex[S.cur][0] });
    gl.bindVertexArray(S.pointVAO); gl.drawArrays(gl.POINTS, 0, G.count);
    gl.disable(gl.BLEND);
    G.bind(S.accTmpF); G.use(S.blurP, { uSrc: S.accRaw, uStep: 1 }); G.quad();
    G.bind(S.accF); G.use(S.blurP, { uSrc: S.accTmp, uStep: 2 }); G.quad();
  };
  G.accK = () => 0.048 * 32800 / (9.05 * G.count);

  /* One step of the liquid. kin: q (globe orientation), om (its angular velocity, world), acc (its
     linear acceleration, world, radii/s^2). */
  G.fluidStep = function (dt, kin) {
    const F = G.fluidS, rnd = F.rnd, Og = kin.om, inv = Q.conj(kin.q);
    F.t += dt;
    let inj = 0;
    const up = [0, 1, 0], baro = V3.scale(V3.cross(up, kin.acc), 0.10);
    const old = F.shell.map(s => s.slice());
    for (let i = 0; i < NS; i++) {
      const ri = (i + 0.5) / NS, rel = V3.sub(old[i], Og), rm = V3.len(rel);
      const tau = G.mix(4.2, 0.9, Math.pow(ri, 3));
      const rate = 1 / tau + 0.05 * rm;
      const inner = old[Math.max(i - 1, 0)], outer = i === NS - 1 ? Og : old[i + 1];
      const lap = V3.sub(V3.add(inner, outer), V3.scale(old[i], 2));
      let d = V3.add(V3.scale(lap, 1.3), V3.scale(rel, -rate));
      d = V3.add(d, V3.scale(baro, 0.4 + 0.6 * ri));
      F.shell[i] = V3.add(old[i], V3.scale(d, dt));
      inj += rm * rm * rate * ri * ri * 0.05;
    }
    const am = V3.len(kin.acc);
    inj += am * 0.004;
    F.E1 += dt * (inj - F.E1 / 2.6); F.E2 += dt * (0.7 * inj + 0.45 * F.E1 / 2.6 - F.E2 / 0.95);
    const A1 = Math.min(Math.sqrt(F.E1), 2.2), A2 = Math.min(Math.sqrt(F.E2), 2.2);
    const still = 0.012; /* the liquid is never perfectly at rest */
    const adv = dt * (0.12 + 1.2 * (A1 + A2));
    F.off1 = [F.off1[0] + adv * 0.9, F.off1[1] + adv * 0.5, F.off1[2] - adv * 0.7];
    F.off2 = [F.off2[0] - adv * 1.3, F.off2[1] + adv * 1.1, F.off2[2] + adv * 0.8];
    /* dipole from linear acceleration, in the globe frame */
    const aL = Q.rot(inv, kin.acc);
    F.hill = V3.add(V3.scale(F.hill, Math.exp(-dt / 1.1)), V3.scale(aL, -0.004 * dt));
    const hl = V3.len(F.hill); if (hl > 1.2) F.hill = V3.scale(F.hill, 1.2 / hl);
    /* mean rotation of the liquid, and the circulation its mismatch with the glass drives */
    let mean = [0, 0, 0]; for (let i = 0; i < NS; i++) mean = V3.add(mean, V3.scale(F.shell[i], 1 / NS));
    const mf = V3.len(mean), mg = V3.len(Og), axW = mf > mg ? mean : Og, axL = V3.norm(Q.rot(inv, V3.len(axW) > 1e-5 ? axW : up));
    const C = G.clamp(-0.11 * (mf - mg) * Math.sqrt(0.5 * (mf + mg)), -0.7, 0.7);
    F.quad = [axL[0], axL[1], axL[2], C];
    /* vortex blobs shed by jerks */
    const jerk = V3.len(V3.sub(Og, F.prevOm)) / dt * 0.02 + am / GR; F.prevOm = Og.slice(); F.cool -= dt;
    if (jerk > 0.35 && F.cool <= 0) {
      F.cool = 0.11;
      let weakest = 0, wv = 1e9; F.blobs.forEach((b, i) => { const s = V3.len(b.g) * b.s; if (s < wv) { wv = s; weakest = i; } });
      const dir = V3.norm([rnd() * 2 - 1, rnd() * 2 - 1, rnd() * 2 - 1]), rr = 0.55 * Math.cbrt(rnd());
      const ax = V3.norm([rnd() * 2 - 1, rnd() * 2 - 1, rnd() * 2 - 1]), g = (1.4 + 2.6 * rnd()) * Math.min(jerk, 2.5) * (rnd() < 0.5 ? -1 : 1);
      F.blobs[weakest] = { c: V3.scale(dir, rr), g: V3.scale(ax, g), s: 0.2 + 0.2 * rnd(), tau: 2.2 + 3 * rnd() };
    }
    for (const b of F.blobs) {
      const s2 = b.s * b.s + 4 * 0.004 * dt, k = Math.exp(-dt / b.tau) * (b.s * b.s / s2);
      b.g = V3.scale(b.g, k); b.s = Math.sqrt(s2);
      const ri = G.clamp(Math.floor(V3.len(b.c) * NS), 0, NS - 1), wl = Q.rot(inv, V3.sub(F.shell[ri], Og));
      b.c = V3.add(b.c, V3.scale(V3.cross(wl, b.c), dt));
      const l = V3.len(b.c); if (l > 0.62) b.c = V3.scale(b.c, 0.62 / l);
    }
    /* pack */
    const U = F.u;
    for (let i = 0; i < NS; i++) U.uShell.v3.set(Q.rot(inv, V3.sub(F.shell[i], Og)), i * 3);
    F.blobs.forEach((b, i) => { U.uBlobC.v4.set([b.c[0], b.c[1], b.c[2], b.s], i * 4); U.uBlobG.v3.set(b.g, i * 3); });
    U.uHill = F.hill; U.uQuad = F.quad; U.uTurb = [A1 + still, A2 + still * 0.6, Math.min(A1 + A2, 1.5) * 0.5]; U.uTurbOff1 = F.off1; U.uTurbOff2 = F.off2; U.uTime = F.t;
    const g = V3.sub([0, -GR, 0], kin.acc);
    U.uGrav = V3.scale(Q.rot(inv, g), 1 / GR); U.uOmG = Q.rot(inv, Og);
    F.energy = A1 + A2; F.spin = mf;
  };

  G.simStep = function (dt, kin) {
    const gl = G.gl, S = G.sim;
    G.fluidStep(dt, kin);
    gl.disable(gl.BLEND); gl.disable(gl.DEPTH_TEST);
    const src = S.tex[S.cur], dst = S.passes[1 - S.cur];
    G.bind(dst[0]);
    G.use(S.stepP, Object.assign({ uP: src[0], uN: src[1], uV: src[2], uAcc: S.acc, uDt: dt, uAccK: G.accK(), uFrame: S.frame % 4096, uMix: G.design.snow.mix }, G.fluidS.u, G.scene.uniforms));
    for (const f of dst) { G.bind(f); G.quad(); }
    S.cur = 1 - S.cur; S.frame++;
    G.simSplat();
  };

  /* Read back how many flakes are resting (for the tools; slow). */
  G.simStats = function () {
    const gl = G.gl, S = G.sim, W = S.W, buf = new Float32Array(W * W * 4);
    gl.bindFramebuffer(gl.FRAMEBUFFER, S.passes[S.cur][0].f); gl.readBuffer(gl.COLOR_ATTACHMENT0);
    gl.readPixels(0, 0, W, W, gl.RGBA, gl.FLOAT, buf);
    let rest = 0, ysum = 0, n = G.count;
    for (let i = 0; i < n; i++) { if (buf[i * 4 + 3] > 0.5) rest++; ysum += buf[i * 4 + 1]; }
    return { resting: rest / n, meanY: ysum / n };
  };
})();
