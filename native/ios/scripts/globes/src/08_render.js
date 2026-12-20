'use strict';
/* Frame: shadow map -> mirrored pass for the table's reflection -> background plate, table, base,
   glass (analytic ray trace of a liquid-filled sphere with the paper theatre and the drift inside),
   flakes (each vertex placed where refraction makes it appear), the glass's outer reflection,
   then bloom and tone mapping. */
(function () {
  G.initRender = function () {
    const gl = G.gl, H = G.glsl;
    G.white = G.tex({ w: 1, h: 1, data: new Uint8Array([255, 255, 255, 255]) });

    /* ---------- shared by both glass passes ---------- */
    const glassHead = H.head + H.noise + H.env + H.table + H.ground + `
      in vec2 vUv; out vec4 o;
      uniform mat4 uInvVP, uVP; uniform vec3 uCamW, uGlobeC; uniform mat3 uRotG; uniform float uPix, uIOR, uMirror;
      uniform vec3 uTableLight, uBaseCol; uniform float uBaseR, uCollarY;
      bool setup(out vec3 ro, out vec3 rd, out vec3 S, out float cov){
        vec4 h = uInvVP*vec4(vUv*2.-1., 1., 1.); vec3 rw = normalize(h.xyz/h.w - uCamW); vec3 cw = uCamW;
        if(uMirror > 0.5){ rw.y = -rw.y; cw.y = -cw.y; }
        ro = (cw - uGlobeC)*uRotG; rd = rw*uRotG;
        float b = dot(ro,rd), c = dot(ro,ro) - 1., disc = b*b - c;
        float imp = sqrt(max(dot(ro,ro) - b*b, 0.)); float px = uPix*max(-b, 0.1);
        cov = clamp((1. - imp)/px + 0.5, 0., 1.);
        if(cov <= 0. || b > 0.) return false;
        S = normalize(ro + rd*(-b - sqrt(max(disc, 0.))));
        vec3 sw = uGlobeC + uRotG*S; if(uMirror > 0.5) sw.y = -sw.y;
        vec4 clip = uVP*vec4(sw, 1.); gl_FragDepth = clamp(clip.z/clip.w*0.5+0.5, 0., 1.);
        return true;
      }
      /* What a ray leaving the ball sees: the room, or the table and the base below. */
      vec3 outside(vec3 ow, vec3 dw, float lod){
        vec3 c = envLod(dw, lod);
        if(dw.y < -0.01){
          float t = -ow.y/dw.y; vec2 hp = ow.xz + dw.xz*t; float rr, bb; vec3 ta = tableAlbedo(hp, 0.4, rr, bb);
          float sh = 1. - 0.6*smoothstep(uBaseR+0.9, uBaseR, length(hp));
          vec3 tc = ta*uTableLight*sh + c*0.05;
          if(length(hp) < uBaseR) tc = uBaseCol;
          c = mix(c, tc, smoothstep(-0.01, -0.07, dw.y));
        }
        return c;
      }`;

    /* ---------- glass: what is inside ---------- */
    G.glassInP = G.program(G.FSQ, glassHead + `
      uniform sampler2DArray uLayers, uEmis; uniform int uNLayer; uniform float uLz[5]; uniform vec4 uLr[5];
      uniform sampler2D uAcc, uTerr; uniform float uAccK, uLod0, uEmisGain, uTime;
      uniform vec3 uKeyL, uKeyCol, uAmbIn, uSnowTint, uIntRefl, uLiquid;
      uniform vec4 uPL[4]; uniform vec3 uPLc[4];
      float gH(vec2 xz){ vec2 t = xz*0.5+0.5; return groundY(xz) + textureLod(uAcc, t, 0.).r*uAccK*(1. - texture(uTerr, t).g); }
      float layerA(int j, vec3 q, float lod){ vec2 u = (q.xy - uLr[j].xy)/uLr[j].zw;
        if(u.x < 0. || u.x > 1. || u.y < 0. || u.y > 1.) return 0.; return textureLod(uLayers, vec3(u, float(j)), lod).a; }
      vec3 pointLights(vec3 p, vec3 n, float wrap){ vec3 L = vec3(0.);
        for(int k=0;k<4;k++){ vec3 d = uPL[k].xyz - p; float dd = dot(d,d); L += uPLc[k]*max(dot(n,d)*inversesqrt(dd+1e-4)*(1.-wrap)+wrap, 0.)/(1.+dd/(uPL[k].w*uPL[k].w)); }
        return L; }
      vec3 keyDir(){ vec3 k = uKeyL; k.z = max(k.z, 0.25); return normalize(k); }
      float groundHit(vec3 S, vec3 d, float tExit){
        const float YTOP = -0.33; float t0 = 0., t1 = tExit;
        if(S.y > YTOP){ if(d.y >= 0.) return 1e9; t0 = (YTOP - S.y)/d.y; if(t0 > tExit) return 1e9; }
        else if(d.y > 0.) t1 = min(tExit, (YTOP - S.y)/d.y);
        vec3 p = S + d*t0; if(p.y - gH(p.xz) < 0.) return t0;
        float tp = t0;
        for(int i=1;i<=28;i++){ float f = float(i)/28.; float t = mix(t0, t1, f*(0.35+0.65*f)); p = S + d*t;
          if(p.y - gH(p.xz) < 0.){ float a = tp, b = t; for(int k=0;k<6;k++){ float m = 0.5*(a+b); vec3 q = S + d*m; if(q.y - gH(q.xz) < 0.) b = m; else a = m; } return b; }
          tp = t; }
        return 1e9;
      }
      vec3 shadeGround(vec3 p, vec3 dIn){
        vec2 e = vec2(0.02, 0.);
        float hx = gH(p.xz+e.xy) - gH(p.xz-e.xy), hz = gH(p.xz+e.yx) - gH(p.xz-e.yx);
        vec3 n = normalize(vec3(-hx, 2.*e.x, -hz)); vec3 KL = keyDir();
        float nl = dot(n, KL), sh = 1., ao = 1.;
        for(int j=0;j<uNLayer;j++){
          float t = (uLz[j] - p.z)/KL.z;
          if(t > 0.) sh *= 1. - 0.6*layerA(j, p + KL*t, 2. + 7.*t);
          float dz = abs(p.z - uLz[j]); ao *= 1. - 0.45*layerA(j, vec3(p.xy + vec2(0., 0.03), 0.), 2.5)*exp(-dz*16.);
        }
        vec3 L = uAmbIn*(0.72+0.28*n.y)*ao + uKeyCol*sh*(0.3+0.7*sat(nl*0.65+0.35)) + pointLights(p, n, 0.35)*ao;
        vec3 c = uSnowTint*L*0.6;
        c *= mix(vec3(0.60,0.74,1.0), vec3(1.), sat(sh*ao*(0.5+0.5*nl)));
        vec2 cell = floor(p.xz*300.); float hs = hash21(cell);
        vec3 rn = normalize(n + (hash33(vec3(cell, 1.7)) - 0.5)*1.5);
        c += (uKeyCol + uAmbIn)*9.*pow(sat(dot(rn, normalize(KL - dIn))), 220.)*step(0.55, hs)*sh;
        return c;
      }
      void main(){
        vec3 ro, rd, S; float cov; if(!setup(ro, rd, S, cov)) discard;
        float cosI = sat(-dot(rd, S));
        float F = fresnelDi(cosI, 1.5);
        vec3 d = refract(rd, S, 1./uIOR);
        float tExit = -2.*dot(S, d); vec3 E = S + d*tExit;
        float tG = groundHit(S, d, tExit);
        float tEnd = min(tExit, tG);
        float lod = max(uLod0 + 0.5*log2(1./max(cosI, 0.15)), 0.);
        vec3 acc = vec3(0.); float tr = 1.; vec3 KL = keyDir();
        for(int k=0;k<uNLayer;k++){
          int i = d.z < 0. ? uNLayer-1-k : k;
          float t = (uLz[i] - S.z)/d.z; if(t <= 0. || t >= tEnd) continue;
          vec3 p = S + d*t; vec2 uv = (p.xy - uLr[i].xy)/uLr[i].zw;
          if(uv.x < 0. || uv.x > 1. || uv.y < 0. || uv.y > 1.) continue;
          vec4 tx = textureLod(uLayers, vec3(uv, float(i)), lod); if(tx.a < 0.004) continue;
          vec3 alb = pow(tx.rgb/tx.a, vec3(2.2));
          if(d.z > 0.) alb = vec3(0.50, 0.46, 0.40);
          float sh = 1.;
          for(int j=i+1;j<uNLayer;j++){ float tt = (uLz[j] - p.z)/KL.z; sh *= 1. - 0.5*layerA(j, p + KL*tt, 2.2 + 7.*tt); }
          vec3 L = uAmbIn + uKeyCol*sh*(0.55+0.45*KL.z) + pointLights(p, vec3(0.,0.,1.), 0.5);
          vec3 c = alb*L + pow(textureLod(uEmis, vec3(uv, float(i)), lod).rgb, vec3(2.2))*uEmisGain;
          acc += tr*tx.a*c; tr *= 1. - tx.a; if(tr < 0.01) break;
        }
        if(tr > 0.01){
          if(tG < tExit) acc += tr*shadeGround(S + d*tG, d);
          else {
            vec3 t2 = refract(d, -E, uIOR); if(dot(t2,t2) < 0.5) t2 = reflect(d, -E);
            vec3 ow = uGlobeC + uRotG*E, dw = uRotG*t2;
            vec3 bg = outside(ow, dw, uMirror > 0.5 ? 2.5 : 1.4);
            if(E.y < uCollarY) bg = uBaseCol*0.6;
            float Fe = fresnelDi(cosI, uIOR);
            acc += tr*(bg*(1.-Fe) + uIntRefl*Fe);
          }
        }
        acc *= mix(vec3(1.), uLiquid, sat(tEnd*0.5));
        float imp = sqrt(max(1. - cosI*cosI, 0.));
        acc *= 1. - 0.38*smoothstep(0.90, 0.965, imp)*(1. - smoothstep(0.965, 0.995, imp)) - 0.12*smoothstep(0.6, 0.97, imp);
        o = vec4(acc*(1.-F), cov);
      }`, 'glassIn');

    /* ---------- glass: what its outside reflects ---------- */
    G.glassOutP = G.program(G.FSQ, glassHead + `
      uniform vec3 uRimCol; uniform float uGlassRefl;
      void main(){
        vec3 ro, rd, S; float cov; if(!setup(ro, rd, S, cov)) discard;
        float cosI = sat(-dot(rd, S)); float F = fresnelDi(cosI, 1.5);
        vec3 R = reflect(rd, S); vec3 ow = uGlobeC + uRotG*S, dw = uRotG*R;
        vec3 c = outside(ow, dw, uMirror > 0.5 ? 2. : 0.) + envLod(dw, 3.5)*0.05;
        /* a faint second image of bright lights from the inside face of the glass shell */
        vec3 R2 = reflect(rd, normalize(S - rd*0.06));
        vec3 ghost = envLod(uRotG*R2, 0.6)*0.006;
        /* light carried round inside the glass shell comes out at the limb */
        float imp = sqrt(max(1. - cosI*cosI, 0.));
        vec3 rim = uRimCol*(0.22*pow(1.-cosI, 6.) + 0.75*smoothstep(0.972, 0.992, imp))*(0.55 + 0.45*envLod(dw, 4.5)/(envLod(dw, 4.5)+0.25))*(0.6 + 0.4*S.y);
        o = vec4((c*F*mix(uGlassRefl, 1., smoothstep(0.75, 0.3, cosI)) + ghost + rim)*cov, 0.);
      }`, 'glassOut');

    /* ---------- flakes ---------- */
    G.flakeP = G.program(H.head + H.noise + H.env + H.ground + H.flake + `
      layout(location=0) in vec2 aCorner;
      uniform sampler2D uP, uN, uV, uAcc, uTerr; uniform sampler2DArray uLayers;
      uniform mat4 uVP; uniform vec3 uCamL, uGlobeC, uKeyL, uKeyCol, uAmbIn, uFlakeCol, uGlitCol; uniform mat3 uRotG;
      uniform float uIOR, uAccK, uShutter, uMirror, uSizeK; uniform int uNLayer; uniform float uLz[5]; uniform vec4 uLr[5];
      uniform vec4 uPL[4]; uniform vec3 uPLc[4];
      out vec2 vC; out vec4 vCol; out vec2 vShape;
      const float ETA = 1./1.34;
      float ff(float phi, vec2 p, vec2 cam, float eta){ vec2 s = vec2(cos(phi), sin(phi)); vec2 dI = normalize(s - cam); float ci = -dot(dI, s);
        float k = 1. - eta*eta*(1.-ci*ci); vec2 tr = eta*dI + (eta*ci - sqrt(max(k,0.)))*s; vec2 w = p - s; return tr.x*w.y - tr.y*w.x; }
      /* Where on the sphere must the eye look to see the point P inside the liquid? */
      bool solveS(vec3 P, vec3 C, out vec3 S){
        float c = length(C); vec3 ex = C/c; vec3 py = P - dot(P,ex)*ex; float pyl = length(py);
        if(pyl < 1e-5){ S = ex; return true; }
        vec3 ey = py/pyl; vec2 p = vec2(dot(P,ex), pyl), cam = vec2(c, 0.); float eta = 1./uIOR;
        float pm = acos(1./c) - 0.003;
        float a = clamp(asin(clamp(p.y, 0., 1.)), 0., pm), b = min(a*1.3 + 0.02, pm);
        float fa = ff(a, p, cam, eta), fb = ff(b, p, cam, eta);
        for(int i=0;i<7;i++){ float dn = fb - fa; if(abs(dn) < 1e-9) break; float cn = clamp(b - fb*(b-a)/dn, 0., pm); a = b; fa = fb; b = cn; fb = ff(b, p, cam, eta); }
        S = cos(b)*ex + sin(b)*ey;
        return abs(fb) < 4e-3;
      }
      void main(){
        int id = gl_InstanceID; ivec2 tc = ivec2(id % ${G.SIMW}, id / ${G.SIMW});
        vec4 P = texelFetch(uP, tc, 0), Nn = texelFetch(uN, tc, 0), Vv = texelFetch(uV, tc, 0);
        float fid = float(id), kind, size, vt, flut; flakeTraits(fid, kind, size, vt, flut);
        size *= uSizeK; float onFig = P.w > 0.5 ? texture(uTerr, P.xz*0.5+0.5).g : 0.; if(onFig > 0.5) size = max(size, 0.010)*1.1;
        float h5 = hash11(fid*5.71+2.2), h6 = hash11(fid*0.913+4.4);
        vec3 n = normalize(Nn.xyz); vec3 x = P.xyz;
        vec3 camL = uCamL;
        vec3 dir0 = normalize(x - camL);
        float f = dot(n, dir0); float mn = kind == 1. ? 0.6 : 0.22; if(abs(f) < mn) n = normalize(n + dir0*((f < 0. ? -mn : mn) - f));
        float rot = h5*6.2832; vec3 t0 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0,1,0) : vec3(1,0,0))); vec3 b0 = cross(n, t0);
        vec3 t = cos(rot)*t0 + sin(rot)*b0, b = cross(n, t);
        vec3 pc = x + size*(aCorner.x*t + aCorner.y*b*(0.7+0.3*h6));
        /* a short streak while it is moving fast */
        vec3 vel = Vv.xyz; float along = dot(vel, aCorner.x*t + aCorner.y*b); pc += vel*uShutter*0.5*(along > 0. ? 1. : -1.)*step(0.5, 1.-P.w);
        float r = length(pc); if(r > 0.992) pc *= 0.992/r;
        vec3 S; bool ok = solveS(pc, camL, S);
        /* hidden behind a card or the drift? */
        float vis = 1.; vec3 seg = pc - S;
        for(int i=0;i<uNLayer;i++){
          float tt = (uLz[i] - S.z)/(abs(seg.z) < 1e-5 ? 1e-5 : seg.z);
          if(tt > 0. && tt < 1.){ vec3 q = S + seg*tt; vec2 u = (q.xy - uLr[i].xy)/uLr[i].zw; if(u.x > 0. && u.x < 1. && u.y > 0. && u.y < 1.) vis *= 1. - textureLod(uLayers, vec3(u, float(i)), 0.5).a; }
        }
        for(int i=1;i<=3;i++){ vec3 q = pc - seg*(0.06*float(i)); vec2 tq = q.xz*0.5+0.5; float gh = groundY(q.xz) + textureLod(uAcc, tq, 0.).r*uAccK*(1. - texture(uTerr, tq).g); if(q.y < gh - 0.004) vis = 0.; }
        vec3 sw = uGlobeC + uRotG*S; if(uMirror > 0.5) sw.y = -sw.y;
        gl_Position = uVP*vec4(sw, 1.); gl_Position.z -= 2e-4*gl_Position.w;
        if(!ok) vis = 0.;
        /* light: white plastic lit from everywhere, plus a mirror glint of the room as it turns */
        vec3 vin = normalize(seg); vec3 KL = normalize(vec3(uKeyL.xy, max(uKeyL.z, 0.25)));
        float facing = abs(dot(n, KL)); vec3 L = uAmbIn*0.85 + uKeyCol*(0.2+0.8*facing*facing);
        for(int k=0;k<4;k++){ vec3 d = uPL[k].xyz - x; float dd = dot(d,d); L += uPLc[k]*0.8/(1.+dd/(uPL[k].w*uPL[k].w)); }
        vec3 R = reflect(vin, n); vec3 env = envLod(uRotG*R, kind == 2. ? 1.2 : 2.6);
        float nv = abs(dot(n, vin));
        vec3 base = kind == 2. ? uGlitCol*0.25 : uFlakeCol*(0.82+0.18*h6);
        float Fs = kind == 2. ? 0.9 : 0.06 + 0.5*pow(1.-nv, 4.);
        vec3 col = base*L + env*Fs*(kind == 2. ? uGlitCol*3. : vec3(1.2));
        float alpha = (kind == 1. ? 0.75 : 0.95)*vis;
        /* resting flakes blend into the drift: mostly the surface shows, a few stand proud and sparkle */
        if(P.w > 0.5 && onFig < 0.5) alpha *= 0.32;
        vCol = vec4(col, alpha); vC = aCorner; vShape = vec2(h5, kind);
      }`, H.head + `
      in vec2 vC; in vec4 vCol; in vec2 vShape; out vec4 o;
      void main(){
        float a = atan(vC.y, vC.x); float sides = vShape.y == 2. ? 6. : 5. + floor(vShape.x*3.);
        float seg = 6.2832/sides; float ca = cos(mod(a + vShape.x*6.28, seg) - seg*0.5);
        float rad = length(vC)*ca/cos(seg*0.5);
        float e = vShape.y == 1. ? smoothstep(1., 0.2, length(vC)) : smoothstep(1., 0.78, rad);
        float al = e*vCol.a; if(al < 0.004) discard;
        o = vec4(vCol.rgb*al, al);
      }`, 'flakes');
    G.flakeVAO = gl.createVertexArray(); gl.bindVertexArray(G.flakeVAO);
    const qb = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, qb); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0); gl.bindVertexArray(null);

    /* ---------- table ---------- */
    G.tableP = G.program(H.head + `layout(location=0) in vec2 aP; uniform mat4 uVP; uniform vec4 uExt; out vec3 vPos;
      void main(){ vec2 p = mix(uExt.xy, uExt.zw, aP*0.5+0.5); vPos = vec3(p.x, 0., p.y); gl_Position = uVP*vec4(vPos, 1.); }`,
      H.head + H.noise + H.env + H.table + `
      in vec3 vPos; out vec4 o;
      uniform sampler2D uShadow, uRefl, uCaus; uniform mat4 uLightVP; uniform vec2 uRes; uniform vec4 uExt;
      uniform vec3 uCamW, uKeyW, uKeyCol, uGlobeC, uGlowCol; uniform float uBaseR, uFocusD, uDofK, uTableSpec, uLift, uCausK, uPixW;
      void main(){
        vec3 P = vPos; vec3 Vv = uCamW - P; float dist = length(Vv); vec3 V = Vv/dist;
        float blur = sat(abs(dist - uFocusD)/uFocusD*uDofK);
        float rough, bump; vec3 alb = tableAlbedo(P.xz, blur*2.5, rough, bump);
        float dBase = max(length(P.xz) - uBaseR, 0.);
        /* key light: soft shadow of the base, wider the further it falls */
        vec4 lp = uLightVP*vec4(P, 1.); vec3 sc = lp.xyz/lp.w*0.5+0.5;
        float lit = 0.; float rad = 0.006 + 0.03*dBase + 0.05*uLift; float jit = hash21(gl_FragCoord.xy)*6.2832;
        for(int i=0;i<20;i++){ float rr = sqrt((float(i)+0.5)/20.)*rad, th = float(i)*2.39996 + jit; lit += step(sc.z - 0.004, texture(uShadow, sc.xy + rr*vec2(cos(th), sin(th))).r); }
        lit /= 20.;
        /* the ball: dark ring of shadow with the light it gathered thrown into the middle */
        vec3 rel = P - uGlobeC; float dAx = -dot(rel, uKeyW); float rho = length(rel + uKeyW*dAx);
        float caus = dAx > 0. ? texture(uCaus, vec2(rho/1.8, dAx/6.)).r : 1.;
        caus = mix(1., caus, uCausK);
        vec3 key = uKeyCol*max(uKeyW.y, 0.)*lit*caus;
        /* ambient: occluded under the base and the ball */
        float ao = 1. - 0.72*exp(-dBase*dBase/(0.10 + 0.5*uLift))*exp(-uLift*3.);
        vec3 toC = uGlobeC - P; float dC = length(toC); ao *= 1. - 0.45*(toC.y/dC)/(dC*dC)*1.6;
        ao = sat(ao);
        vec3 irr = envRough(vec3(0.,1.,0.), 1.)*1.1;
        vec3 col = alb*(irr*ao + key);
        /* warm spill from the lit globe */
        col += alb*uGlowCol*0.10/(1. + dot(P.xz,P.xz)*0.5)*ao;
        vec3 N = normalize(vec3(0., 1., 0.) + vec3(bump, 0., bump*0.6)*0.05);
        float nv = sat(dot(N, V)); float F = 0.04 + 0.96*pow(1.-nv, 5.);
        vec3 R = reflect(-V, N);
        /* blurred mips are coarse: spread the samples or a light shows as a square */
        float lo = rough*6.; vec2 tx = 0.8*exp2(ceil(lo))/vec2(textureSize(uEnv, 0)), eq = dirToEq(R); vec3 envR = vec3(0.); float wS = 0.;
        for(int y=-2;y<=2;y++) for(int x=-2;x<=2;x++){ float w = exp(-0.5*float(x*x+y*y)); envR += w*textureLod(uEnv, eq + tx*vec2(x,y), lo).rgb; wS += w; }
        envR /= wS;
        vec4 rf = textureLod(uRefl, gl_FragCoord.xy/uRes, rough*7. + 0.6 + blur*3.);
        vec3 refl = envR*(1.-sat(rf.a)) + rf.rgb;
        col += refl*F*uTableSpec*mix(1., ao, 0.5);
        if(uTableKind == 2) col += uTableB*irr*pow(1.-nv, 3.)*1.5*ao;
        /* far edge and sides melt into the blur */
        float ed = min(min(P.x - uExt.x, uExt.z - P.x), P.z - uExt.y);
        float a = smoothstep(0., 0.35 + 3.*blur, ed);
        o = vec4(col*a, a);
      }`, 'table');

    /* ---------- post ---------- */
    G.copyP = G.program(G.FSQ, H.head + `in vec2 vUv; out vec4 o; uniform sampler2D uSrc; void main(){ o = texture(uSrc, vUv); }`, 'copy');
    G.downP = G.program(G.FSQ, H.head + `in vec2 vUv; out vec4 o; uniform sampler2D uSrc; uniform vec2 uTexel; uniform float uFirst;
      void main(){ vec2 t = uTexel; vec3 c = texture(uSrc, vUv).rgb*4.;
        c += texture(uSrc, vUv+t*vec2(-1,-1)).rgb + texture(uSrc, vUv+t*vec2(1,-1)).rgb + texture(uSrc, vUv+t*vec2(-1,1)).rgb + texture(uSrc, vUv+t*vec2(1,1)).rgb;
        c /= 8.; if(uFirst > 0.5){ float l = max(c.r, max(c.g, c.b)); c *= 1./(1. + l*0.02); c = min(c, vec3(40.)); }
        o = vec4(c, 1.); }`, 'down');
    G.upP = G.program(G.FSQ, H.head + `in vec2 vUv; out vec4 o; uniform sampler2D uSrc; uniform vec2 uTexel;
      void main(){ vec2 t = uTexel*0.5; vec3 c = texture(uSrc, vUv+t*vec2(-1,-1)).rgb + texture(uSrc, vUv+t*vec2(1,-1)).rgb + texture(uSrc, vUv+t*vec2(-1,1)).rgb + texture(uSrc, vUv+t*vec2(1,1)).rgb;
        o = vec4(c*0.25, 1.); }`, 'up');
    G.finalP = G.program(G.FSQ, H.head + H.noise + H.tonemap + `
      in vec2 vUv; out vec4 o; uniform sampler2D uSrc, uBloom; uniform float uExposure, uBloomK, uVig, uTime, uGrainK; uniform vec3 uGrade;
      void main(){
        vec2 q = vUv - 0.5; float r2 = dot(q, q);
        vec3 c = texture(uSrc, vUv).rgb;
        vec3 b = texture(uBloom, vUv).rgb;
        c = mix(c, b, uBloomK);
        c *= uExposure*(1. - uVig*smoothstep(0.08, 0.75, r2));
        c = tonemap(c*uGrade);
        c = toSRGB(c);
        c += (hash21(gl_FragCoord.xy + fract(uTime)*91.7) - 0.5)*uGrainK;
        o = vec4(c, 1.);
      }`, 'final');

    G.shadowT = G.tex({ w: 1024, h: 1024, internal: gl.R16F, format: gl.RED, type: gl.HALF_FLOAT });
    G.shadowF = G.fbo(G.shadowT, { depth: true });
    G.causCache = {}; G.setCaustic(0.11);
  };
  /* the caustic table for a light of a given angular size */
  G.setCaustic = function (ang) {
    const gl = G.gl, k = String(ang);
    if (!G.causCache[k]) G.causCache[k] = G.tex({ w: 128, h: 96, internal: gl.R16F, format: gl.RED, type: gl.FLOAT, data: G.causticLUT(1.34, 128, 96, 1.8, 6, ang) });
    G.causT = G.causCache[k];
  };

  /* Irradiance behind a liquid ball lit by a distant source, as a table of (distance off the axis,
     distance behind the centre). 1 = unshadowed. The source's angular size softens it. */
  G.causticLUT = function (n, NR, ND, RMAX, DMAX, ang) {
    const out = new Float32Array(NR * ND), NB = 6000, dr = RMAX / NR;
    for (let j = 0; j < ND; j++) {
      const d = (j + 0.5) / ND * DMAX, row = new Float32Array(NR);
      for (let k = 0; k < NB; k++) {
        const b = (k + 0.5) / NB, db = 1 / NB;
        /* 2D: light travels +x, enters at (-sqrt(1-b^2), b) */
        const sx = -Math.sqrt(1 - b * b), sy = b, ci = -sx, eta = 1 / n;
        const kk = 1 - eta * eta * (1 - ci * ci), f = eta * ci - Math.sqrt(kk);
        let tx = eta + f * sx, ty = f * sy;
        const te = -2 * (sx * tx + sy * ty), ex = sx + tx * te, ey = sy + ty * te;
        /* leave: normal -E, eta = n */
        const c2 = tx * ex + ty * ey, k2 = 1 - n * n * (1 - c2 * c2); if (k2 < 0) continue;
        const g = n * c2 - Math.sqrt(k2), ox = n * tx - g * ex, oy = n * ty - g * ey;
        if (ox <= 1e-4 || d < ex) continue;
        const y = Math.abs(ey + oy * (d - ex) / ox);
        const r0 = ((1 - ci) / (1 + ci)); const Fr = 0.02 + 0.98 * Math.pow(r0, 2.5); /* rough two-surface loss */
        const bin = y / dr; if (bin >= NR) continue;
        const i0 = Math.floor(bin); row[i0] += b * db * (1 - Fr) * (1 - Fr);
      }
      for (let i = 0; i < NR; i++) { const rc = (i + 0.5) * dr; row[i] = row[i] / (rc * dr) + (rc > 1 ? 1 : 0); }
      /* soften by the size of the light */
      const sig = Math.max(ang * d / dr, 0.8), res = new Float32Array(NR);
      for (let i = 0; i < NR; i++) {
        let s = 0, w = 0; const R = Math.ceil(sig * 2.5);
        for (let q = -R; q <= R; q++) { let ii = i + q; if (ii < 0) ii = -ii - 1; const v = ii >= NR ? 1 : row[ii]; const ww = Math.exp(-q * q / (2 * sig * sig)); s += v * ww; w += ww; }
        res[i] = Math.min(s / w, 12);
      }
      out.set(res, j * NR);
    }
    return out;
  };

  G.resize = function (w, h) {
    const gl = G.gl;
    if (G.rt && G.rt.w === w && G.rt.h === h) return;
    const old = G.rt; if (old) { old.del.forEach(f => f()); }
    const del = [], rt = G.rt = { w, h, del };
    const hdr = (ww, hh, mips) => { const t = G.tex({ w: ww, h: hh, internal: gl.RGBA16F, format: gl.RGBA, type: gl.HALF_FLOAT, min: mips ? gl.LINEAR_MIPMAP_LINEAR : gl.LINEAR }); del.push(() => gl.deleteTexture(t.tex)); return t; };
    const F = t => { const f = G.fbo(t); del.push(() => gl.deleteFramebuffer(f.f)); return f; };
    /* multisampled scene target */
    let ms = G.noMsaa ? 0 : Math.min(G.quality.msaa, G.caps.maxSamples);
    const fb = gl.createFramebuffer(), crb = gl.createRenderbuffer(), drb = gl.createRenderbuffer();
    for (;;) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
      gl.bindRenderbuffer(gl.RENDERBUFFER, crb); gl.renderbufferStorageMultisample(gl.RENDERBUFFER, ms, gl.RGBA16F, w, h);
      gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, crb);
      gl.bindRenderbuffer(gl.RENDERBUFFER, drb); gl.renderbufferStorageMultisample(gl.RENDERBUFFER, ms, gl.DEPTH_COMPONENT24, w, h);
      gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_ATTACHMENT, gl.RENDERBUFFER, drb);
      if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE) break;
      if (ms === 0) throw new Error('scene framebuffer incomplete');
      ms = 0; G.noMsaa = true; /* some phones refuse multisampled float targets */
    }
    rt.ms = ms;
    rt.scene = { f: fb, w, h }; del.push(() => { gl.deleteFramebuffer(fb); gl.deleteRenderbuffer(crb); gl.deleteRenderbuffer(drb); });
    rt.colorT = hdr(w, h); rt.color = F(rt.colorT);
    rt.plateT = hdr(w, h); rt.plate = F(rt.plateT);
    /* reflection target, half size, with depth */
    const rw = Math.max(2, w >> 1), rh = Math.max(2, h >> 1);
    rt.reflT = hdr(rw, rh, true);
    const rf = G.fbo(rt.reflT, { depth: true }); rt.refl = rf; del.push(() => { gl.deleteFramebuffer(rf.f); gl.deleteRenderbuffer(rf.depth); });
    rt.bloom = []; let bw = w >> 1, bh = h >> 1;
    for (let i = 0; i < 6 && bw > 8 && bh > 8; i++) { const t = hdr(bw, bh); rt.bloom.push({ t, f: F(t) }); bw >>= 1; bh >>= 1; }
    G.plateDirty = true;
  };

  /* Everything the passes share. */
  function sharedUniforms() {
    const D = G.design, K = G.kin, Vw = G.view;
    const rot = Q.mat3(K.q), keyW = D.keyDir, keyL = Q.rot(Q.conj(K.q), keyW);
    return {
      uVP: Vw.VP, uInvVP: Vw.invVP, uCamW: Vw.cam, uGlobeC: K.center, uRotG: rot, uPix: Vw.pix / Vw.focus, uIOR: 1.34,
      uEnv: G.envT.spec, uTableKind: { int: D.table.kind }, uTableA: D.table.a, uTableB: D.table.b, uTableRough: D.table.rough,
      uTableLight: G.tableLight, uBaseCol: D.baseCol, uBaseR: G.built.footR, uCollarY: G.built.collarY,
      uKeyL: keyL, uKeyCol: D.inside.key, uAmbIn: D.inside.amb, uSnowTint: D.inside.snow || [0.95, 0.97, 1.0], uIntRefl: D.inside.refl || [0.5, 0.55, 0.62], uLiquid: D.inside.liquid || [0.97, 0.985, 1.0],
      uGlowCol: D.glow, uTime: G.time, uMirror: 0, uRimCol: D.rim || [0.5, 0.5, 0.55], uGlassRefl: D.glassRefl === undefined ? 1 : D.glassRefl,
    };
  }

  G.render = function (target) {
    const gl = G.gl, rt = G.rt, D = G.design, K = G.kin, Vw = G.view, S = G.sim, B = G.built;
    const U = sharedUniforms(), SU = G.scene.uniforms;
    const M = M4.rt(K.q, K.pos);
    gl.disable(gl.BLEND); gl.disable(gl.CULL_FACE);

    /* --- shadow map from the key light --- */
    const kd = D.keyDir, lc = [0, B.height * 0.5, 0], le = V3.add(lc, V3.scale(kd, 8));
    const lv = M4.lookAt(le, lc, Math.abs(kd[1]) > 0.95 ? [1, 0, 0] : [0, 1, 0]), lp = M4.ortho(-3.2, 3.2, -3.2, 3.2, 1, 16), LVP = M4.mul(lp, lv);
    G.bind(G.shadowF); gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LESS); gl.depthMask(true); gl.clearColor(1, 1, 1, 1); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    G.drawBase(G.depthP, { uVP: LVP, uM: M }, true);

    /* --- mirrored scene for the table's reflection --- */
    G.bind(rt.refl); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    if (D.table.spec > 0.01 && G.quality.reflect) {
      G.drawBase(G.baseP, Object.assign({}, U, { uM: M, uMirror: 1 }));
      const scis = sphereRect(true, rt.refl.w, rt.refl.h);
      gl.enable(gl.SCISSOR_TEST); gl.scissor(scis[0], scis[1], scis[2], scis[3]);
      gl.enable(gl.BLEND); gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
      G.use(G.glassInP, Object.assign({}, U, SU, { uMirror: 1, uAcc: S.acc, uAccK: G.accK(), uLod0: Vw.lod0 + 1, uEmisGain: D.inside.emis || 5 })); G.quad();
      gl.blendFunc(gl.ONE, gl.ONE); gl.depthMask(false);
      G.use(G.glassOutP, Object.assign({}, U, { uMirror: 1 })); G.quad();
      gl.depthMask(true); gl.disable(gl.BLEND); gl.disable(gl.SCISSOR_TEST);
    }
    gl.bindTexture(gl.TEXTURE_2D, rt.reflT.tex); gl.generateMipmap(gl.TEXTURE_2D);

    /* --- background plate (only when the view changes) --- */
    gl.disable(gl.DEPTH_TEST);
    if (G.plateDirty) { G.bind(rt.plate); G.use(G.envP.plate, Object.assign({ uRoomBlur: G.envT.blur, uInvVP: Vw.invVP, uCamW: Vw.cam }, G.envU)); G.quad(); G.plateDirty = false; }

    /* --- main pass --- */
    G.bind(rt.scene); gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    G.use(G.copyP, { uSrc: rt.plateT }); G.quad();
    gl.enable(gl.DEPTH_TEST); gl.depthFunc(gl.LEQUAL);
    /* table */
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    G.use(G.tableP, Object.assign({}, U, { uExt: D.table.ext || [-9, -7.5, 9, 14], uShadow: G.shadowT, uRefl: rt.reflT, uCaus: G.causT, uLightVP: LVP, uRes: [rt.w, rt.h],
      uKeyW: D.keyDir, uKeyCol: D.keyCol, uFocusD: Vw.focus, uDofK: D.table.dof === undefined ? 0.9 : D.table.dof, uTableSpec: D.table.spec, uLift: K.pos[1], uCausK: D.caustic === undefined ? 1 : D.caustic }));
    gl.bindVertexArray(G.flakeVAO); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    gl.disable(gl.BLEND);
    /* base */
    G.drawBase(G.baseP, Object.assign({}, U, { uM: M }));
    /* glass, flakes, reflection */
    const sc = sphereRect(false, rt.w, rt.h);
    gl.enable(gl.SCISSOR_TEST); gl.scissor(sc[0], sc[1], sc[2], sc[3]);
    gl.enable(gl.BLEND); gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    G.use(G.glassInP, Object.assign({}, U, SU, { uAcc: S.acc, uAccK: G.accK(), uLod0: Vw.lod0, uEmisGain: D.inside.emis || 5 })); G.quad();
    gl.depthMask(false); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    const cur = S.tex[S.cur];
    G.use(G.flakeP, Object.assign({}, U, SU, { uP: cur[0], uN: cur[1], uV: cur[2], uAcc: S.acc, uAccK: G.accK(), uCamL: Q.rot(Q.conj(K.q), V3.sub(Vw.cam, K.center)),
      uMix: D.snow.mix, uFlakeCol: D.snow.col || [1, 1, 1], uGlitCol: D.snow.glitter || [1, 1, 1], uShutter: G.shutter, uSizeK: D.snow.size || 1 }));
    gl.bindVertexArray(G.flakeVAO); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, G.count);
    gl.blendFunc(gl.ONE, gl.ONE);
    G.use(G.glassOutP, U); G.quad();
    gl.depthMask(true); gl.disable(gl.BLEND); gl.disable(gl.SCISSOR_TEST); gl.disable(gl.DEPTH_TEST);

    /* --- resolve, bloom, tone map --- */
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, rt.scene.f); gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, rt.color.f);
    gl.blitFramebuffer(0, 0, rt.w, rt.h, 0, 0, rt.w, rt.h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    let src = rt.colorT;
    rt.bloom.forEach((b, i) => { G.bind(b.f); G.use(G.downP, { uSrc: src, uTexel: [1 / src.w, 1 / src.h], uFirst: i === 0 ? 1 : 0 }); G.quad(); src = b.t; });
    gl.enable(gl.BLEND); gl.blendFunc(gl.ONE, gl.ONE);
    for (let i = rt.bloom.length - 1; i > 0; i--) { const lo = rt.bloom[i], hi = rt.bloom[i - 1]; G.bind(hi.f); G.use(G.upP, { uSrc: lo.t, uTexel: [1 / lo.t.w, 1 / lo.t.h] }); G.quad(); }
    gl.disable(gl.BLEND);
    G.bind(target || null, rt.w, rt.h);
    G.use(G.finalP, { uSrc: rt.colorT, uBloom: rt.bloom[0].t, uExposure: D.exposure, uBloomK: (D.bloom === undefined ? 0.07 : D.bloom) / rt.bloom.length, uVig: 0.42, uTime: G.time, uGrainK: 0.012, uGrade: D.grade || [1, 1, 1] });
    G.quad();
  };

  /* Screen rectangle of the glass ball (with a margin), in pixels. */
  function sphereRect(mirror, w, h) {
    const K = G.kin, Vw = G.view, c = K.center.slice(); if (mirror) c[1] = -c[1];
    const p = M4.point(Vw.VP, c);
    const ry = 1.06 / (Vw.frameH * 0.5) * (Vw.focus / V3.len(V3.sub(Vw.cam, c))), rx = ry / Vw.aspect;
    const x0 = Math.floor(G.clamp((p[0] - rx) * 0.5 + 0.5, 0, 1) * w), x1 = Math.ceil(G.clamp((p[0] + rx) * 0.5 + 0.5, 0, 1) * w);
    const y0 = Math.floor(G.clamp((p[1] - ry) * 0.5 + 0.5, 0, 1) * h), y1 = Math.ceil(G.clamp((p[1] + ry) * 0.5 + 0.5, 0, 1) * h);
    return [x0, y0, Math.max(x1 - x0, 1), Math.max(y1 - y0, 1)];
  }
})();
