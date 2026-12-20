'use strict';
/* Shared GLSL chunks. */
G.glsl = {};

G.glsl.head = `#version 300 es
precision highp float; precision highp int; precision highp sampler2D; precision highp sampler2DArray;
#define PI 3.14159265359
#define sat(x) clamp(x,0.,1.)
`;

G.glsl.noise = `
float hash11(float p){ p = fract(p*0.1031); p *= p+33.33; p *= p+p; return fract(p); }
float hash21(vec2 p){ vec3 q = fract(vec3(p.xyx)*0.1031); q += dot(q, q.yzx+33.33); return fract((q.x+q.y)*q.z); }
float hash31(vec3 p){ p = fract(p*0.1031); p += dot(p, p.zyx+31.32); return fract((p.x+p.y)*p.z); }
vec3 hash33(vec3 p){ p = fract(p*vec3(0.1031,0.1030,0.0973)); p += dot(p, p.yxz+33.33); return fract((p.xxy+p.yxx)*p.zyx); }
vec2 hash22(vec2 p){ vec3 q = fract(vec3(p.xyx)*vec3(0.1031,0.1030,0.0973)); q += dot(q, q.yzx+33.33); return fract((q.xx+q.yz)*q.zy); }
float vnoise(vec2 p){ vec2 i=floor(p), f=fract(p); f=f*f*(3.-2.*f);
  return mix(mix(hash21(i),hash21(i+vec2(1,0)),f.x), mix(hash21(i+vec2(0,1)),hash21(i+vec2(1,1)),f.x), f.y); }
float vnoise3(vec3 p){ vec3 i=floor(p), f=fract(p); f=f*f*f*(f*(f*6.-15.)+10.);
  return mix(mix(mix(hash31(i),hash31(i+vec3(1,0,0)),f.x), mix(hash31(i+vec3(0,1,0)),hash31(i+vec3(1,1,0)),f.x), f.y),
             mix(mix(hash31(i+vec3(0,0,1)),hash31(i+vec3(1,0,1)),f.x), mix(hash31(i+vec3(0,1,1)),hash31(i+vec3(1,1,1)),f.x), f.y), f.z); }
float fbm(vec2 p){ float a=0.5, s=0.; for(int i=0;i<4;i++){ s+=a*vnoise(p); p=p*2.03+17.1; a*=0.5; } return s; }
float fbm3(vec3 p){ float a=0.5, s=0.; for(int i=0;i<4;i++){ s+=a*vnoise3(p); p=p*2.03+7.1; a*=0.5; } return s; }
`;

/* Equirectangular maps: u = 0.5 looks along -z (straight behind the globe as the camera sees it). */
G.glsl.env = `
vec2 dirToEq(vec3 d){ return vec2(atan(d.x, -d.z)*0.15915494+0.5, acos(clamp(d.y,-1.,1.))*0.31830989); }
vec3 eqToDir(vec2 uv){ float ph=(uv.x-0.5)*6.28318531, th=uv.y*PI; float s=sin(th); return vec3(s*sin(ph), cos(th), -s*cos(ph)); }
uniform sampler2D uEnv;   /* level 0 sharp, levels 1..6 = roughness l/6 */
vec3 envLod(vec3 d, float lod){ return textureLod(uEnv, dirToEq(d), lod).rgb; }
vec3 envRough(vec3 d, float rough){ return textureLod(uEnv, dirToEq(d), rough*6.).rgb; }
float fresnelDi(float c, float n){ /* unpolarised Fresnel reflectance, air -> n */
  float g2 = n*n - 1. + c*c; if(g2 < 0.) return 1.; float g = sqrt(g2);
  float a = (g-c)/(g+c), b = (c*(g+c)-1.)/(c*(g-c)+1.); return 0.5*a*a*(1.+b*b); }
`;

/* The table: one procedural surface per design, shared by the table pass and by rays that leave the glass. */
G.glsl.table = `
uniform int uTableKind;          /* 0 marble, 1 oak, 2 velvet, 3 linen */
uniform vec3 uTableA, uTableB;   /* two colours of the material */
uniform float uTableRough;
vec3 tableAlbedo(vec2 p, float blur, out float rough, out float bump){
  float keep = 1. - sat(blur);
  rough = uTableRough; bump = 0.;
  if(uTableKind == 0){ /* veined marble */
    vec2 q = p*0.55 + vec2(3.1, 1.7);
    float w = fbm(q*1.3 + 2.*vec2(fbm(q*0.9), fbm(q*0.9+5.2)));
    float vein = smoothstep(0.016, 0., abs(w-0.5)-0.002) * 0.8 * smoothstep(0.35, 0.6, fbm(q*0.5+4.)) + smoothstep(0.03, 0., abs(fbm(q*3.1+9.)-0.5))*0.12;
    vec3 c = mix(uTableA, uTableB, sat(vein*keep*0.9 + (fbm(q*0.6)-0.5)*0.10 + 0.03));
    rough += 0.08*vein*keep; return c;
  } else if(uTableKind == 1){ /* oiled oak / walnut boards running across */
    vec2 q = vec2(p.x*0.22 + 1.3, p.y*0.42 + 0.27);
    float board = floor(q.y); float bo = hash11(board*7.31);
    q.x += bo*13.;
    float ring = fbm(vec2(q.x*1.6 + 0.6*fbm(q*vec2(1.2,7.0)), q.y*16. + fbm(q*vec2(2.,12.))*2.2));
    float grain = vnoise(vec2(q.x*8., q.y*230.))*0.5 + vnoise(vec2(q.x*26., q.y*640.))*0.5;
    float t = sat(ring*0.75 + 0.1 + (grain-0.5)*0.32*keep + (bo-0.5)*0.25);
    vec3 c = mix(uTableA, uTableB, t);
    float gap = smoothstep(0.006, 0.0, abs(fract(q.y)-0.5)-0.494);
    c *= 1. - 0.6*gap*keep; bump = (grain-0.5)*keep;
    rough += 0.18*(grain-0.5)*keep + 0.1*ring; return c;
  } else if(uTableKind == 2){ /* velvet */
    float n = fbm(p*1.7+3.)*0.6 + vnoise(p*90.)*0.4*keep;
    rough = 1.; return mix(uTableA, uTableB, n);
  }
  /* linen */
  vec2 q = p*42.;
  float weave = (sin(q.x*6.2832)*0.5+0.5)*(0.6+0.4*vnoise(vec2(q.x*0.07, q.y*3.))) * (sin(q.y*6.2832)*0.5+0.5)*(0.6+0.4*vnoise(vec2(q.x*3., q.y*0.07)));
  float fold = fbm(p*0.45+1.3);
  bump = weave*keep;
  rough = 0.95; return mix(uTableA, uTableB, sat(0.35 + 0.5*weave*keep + (fold-0.5)*0.5));
}
`;

G.glsl.tonemap = `
/* Filmic curve: Narkowicz's fit to the ACES reference transform (CC0), blended with a luminance-only
   version so bright warm lights roll off to cream instead of clipping to orange. */
vec3 acesFit(vec3 x){ return sat((x*(2.51*x+0.03))/(x*(2.43*x+0.59)+0.14)); }
vec3 tonemap(vec3 c){
  c = max(c, 0.);
  float l = dot(c, vec3(0.2126,0.7152,0.0722));
  vec3 a = acesFit(c);
  float la = acesFit(vec3(l)).x;
  vec3 b = c * (la / max(l, 1e-5));
  b = mix(b, vec3(la), sat((la-0.55)*1.6)); /* desaturate towards white as it gets bright */
  return mix(a, sat(b), 0.45);
}
vec3 toSRGB(vec3 c){ return mix(12.92*c, 1.055*pow(max(c,1e-6), vec3(1./2.4))-0.055, step(0.0031308, c)); }
`;
