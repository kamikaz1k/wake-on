"""Frost ferns for the top of the storybook's glass drawer (needs numpy and Pillow):

    python3 frost.py ../../WakeOn/Assets.xcassets/Globes/Frost.imageset

Each fern is an arc with barbs lying close together, so they read as sheets of ice and not as lines.
Heights are made at twice the size, lit from the top left, then halved."""
import numpy as np, sys
from PIL import Image
W,H=1284,460; w,h=W*2,H*2
Y,X=np.mgrid[0:h,0:w].astype('f4')
def ss(a,b,x): t=np.clip((x-a)/(b-a),0,1); return t*t*(3-2*t)
def blur(a,r):
    r=int(r)
    for _ in range(3):
        for ax in(0,1):
            p=[(0,0),(0,0)]; p[ax]=(r+1,r)
            c=np.cumsum(np.pad(a,p,'edge'),ax,dtype='f8'); n=a.shape[ax]
            a=((np.take(c,range(2*r+1,2*r+1+n),ax)-np.take(c,range(0,n),ax))/(2*r+1)).astype('f4')
    return a
def noise(s,seed,oct=4,g=.5):
    R=np.random.default_rng(seed); o=np.zeros((h,w),'f4'); a=1;t=0
    for k in range(oct):
        q=max(2,s/2**k); G=R.random((int(h/q)+4,int(w/q)+4)).astype('f4')
        im=np.asarray(Image.fromarray(G).resize((int(G.shape[1]*q),int(G.shape[0]*q)),Image.BICUBIC))[:h,:w]
        o+=a*im; t+=a; a*=g
    return o/t
edge=np.minimum(np.minimum(X,w-X),Y); side=np.minimum(X,w-X)
corner=np.hypot(side,Y)
quiet=1-.62*np.exp(-(np.maximum(np.abs(X-470)-330,0)/110)**2-(np.maximum(np.abs(Y-190)-42,0)/60)**2)
def light(H_,k=1.0,amb=.62,L=(-.5,-.62,.6),spec=.5,pw=22):
    gy,gx=np.gradient(H_); nx,ny,nz=-gx*k,-gy*k,1.; l=np.sqrt(nx*nx+ny*ny+1); L=np.array(L)/np.linalg.norm(L)
    d=(nx*L[0]+ny*L[1]+L[2])/l; hx,hy,hz=L[0],L[1],L[2]+1; m=np.sqrt(hx*hx+hy*hy+hz*hz)
    s=np.clip((nx*hx+ny*hy+hz)/l/m,0,1)**pw
    return amb+(1-amb)*np.clip(d/L[2],0,1.6), s*spec
def save(name,a,shade,glint=0,cool=(.80,.88,.98)):
    a=np.clip(a,0,1)*(1-ss(430,890,Y)); s=np.clip(shade,0,1.1)[...,None]; c=np.array(cool,'f4')
    rgb=np.clip(c*s**1.1+(1-c)*np.clip(s-.55,0,1)*2.0,0,1)
    if np.ndim(glint): rgb=np.clip(rgb+glint[...,None],0,1); a=np.clip(a+glint*.6*(a>.02)*(1-ss(430,890,Y)),0,1)
    p=np.dstack([rgb*a[...,None],a]).reshape(H,2,W,2,4).mean((1,3))
    al=p[...,3:]; out=np.dstack([np.where(al>1e-4,p[...,:3]/np.maximum(al,1e-4),1),al])
    Image.fromarray((np.clip(out,0,1)*255+.5).astype('u1')).save(name+'.png',optimize=True)

def ferns():
    R=np.random.default_rng(4); Ht=np.zeros((h,w),'f4'); C=np.zeros((h,w),'f4')
    P=[]
    def plume(x,y,way,L,wd,bend,z): P.append((z,x,y,way,L,wd,bend))
    for right in(0,1):
        def add(x,y,way,L,wd,bend,z):
            plume(w-x if right else x,y,np.pi-way if right else way,L,wd,-bend if right else bend,z)
        for i in range(34):   # along the top, leaning away from the corner
            x=1150*(i/33)**1.35+R.uniform(-20,20); k=1-x/1300
            add(x,-14,R.uniform(.35,1.05),(120+330*k)*R.uniform(.7,1.2),(30+50*k)*R.uniform(.8,1.2),R.uniform(-1.5,1.1),R.random()+k*.3)
        for i in range(20):   # down the side
            y=560*(i/19)**1.2+R.uniform(-12,12); k=1-y/680
            add(-14,y,R.uniform(.45,1.2),(90+280*k)*R.uniform(.7,1.15),(26+46*k)*R.uniform(.8,1.2),R.uniform(-.5,.9),R.random()+k*.3)
        add(-10,-10,.42,760,120,.35,2); add(-10,-10,.95,560,112,-.3,1.9)
    P.sort()
    for z,x,y,way,L,wd,bend in P:
        # the stem is an arc: s along it, d to its side
        if abs(bend)<.05: bend=.05
        r=L/abs(bend); sg=np.sign(bend); cx,cy=x-np.sin(way)*r*sg,y+np.cos(way)*r*sg
        x0,x1=int(max(0,x-L-wd)),int(min(w,x+L+wd)); y0,y1=int(max(0,y-L*.6-wd)),int(min(h,y+L+wd))
        if x0>=x1 or y0>=y1: continue
        u,v=X[y0:y1,x0:x1]-cx,Y[y0:y1,x0:x1]-cy; rr=np.hypot(u,v); a0=np.arctan2(y-cy,x-cx)
        an=(np.arctan2(v,u)-a0)*sg; an=(an+np.pi)%(2*np.pi)-np.pi; s=an*r; d=(rr-r); ad=np.abs(d)
        t=s/L; lean=1.25; gap=max(8,wd*.13)
        q=(s-ad*lean+ad*ad*.0025*(120/wd))/gap+(d>0)*.5; n=np.floor(q); f=q-n
        rnd=np.modf(np.abs(np.sin(n*12.9898+(d>0)*78.2+z*37.)*43758.5453))[0]
        env=wd*np.clip(t*3.2,0,1)**.6*np.clip(1-t,0,1)**.62*(.55+.6*rnd)
        inside=ss(0,1,(env-ad)/6)*(t>0)*(t<1)
        reach=np.clip(ad/np.maximum(env,1),0,1)
        ridge=1-np.abs(2*f-1); thin=ss(-.10,.40,ridge-(.0+.46*reach**2.6))        # barbs part toward their tips
        q2=(ad*1.0+(f-.5)*gap*1.6*np.sign(f-.5))/(gap*.55); f2=q2-np.floor(q2); r2=1-np.abs(2*f2-1)
        hh=4.2*ridge**.8*(1-.3*reach)+.9*r2*(1-reach*.6)+4.5*np.exp(-(ad/3.2)**2)*(1-t)
        c=inside*thin; A=Ht[y0:y1,x0:x1]; B=C[y0:y1,x0:x1]
        A[:]=A*(1-c)+(hh+3+z)*c; B[:]=np.maximum(B*(1-.25*c),c*(.55+.45*ridge)*(1-.35*t))
    g=noise(5,1,2); big=noise(120,14,3); Ht=blur(Ht,1)+g*1.6; C=blur(C,1)
    sh,sp=light(Ht,.42,.42,spec=.55,pw=16)
    film=np.exp(-edge/60)*.50+np.exp(-corner/260)*.40
    fade=(1-ss(300,1150,side+Y*.4)*.8)*(.55+.9*big).clip(0,1)
    a=(C*(.34+.46*np.clip(sh,0,1.1)))*fade; a=1-(1-a)*(1-film*(.75+.5*g)*fade); a*=quiet
    save(sys.argv[1]+'/frost',a,sh*.8+.2,sp*C*.45*fade*quiet)

ferns()
