import os; HERE=os.path.dirname(os.path.abspath(__file__))
import ctypes, math, functools, numpy as np, skia, uharfbuzz as hb
NOW=[0.]; W,H=1920,1080; HW,HH=W//2,H//2
lib=ctypes.CDLL(os.path.join(HERE,'liquid.so')); f_=ctypes.c_float; i_=ctypes.c_int; v_=ctypes.c_void_p
lib.field.argtypes=[v_,i_,i_,i_,i_,i_,i_,v_,i_,f_,f_,f_]
lib.blend.argtypes=[v_,i_,i_,v_,i_,i_,i_,i_,i_,i_,f_,f_,f_,f_,i_,i_,i_,f_]
lib.reveal.argtypes=[v_,v_,i_,i_,v_,i_,i_]; lib.grain.argtypes=[v_,v_,i_,i_,i_,i_,i_]
rgb=lambda s:(int(s[0:2],16),int(s[2:4],16),int(s[4:6],16))
INK,IVORY,PAPER,CLAY,SAGE,HEATHER,OAT,NIGHT,QUIET,LINE,WHITE,BLUSH=map(rgb,"141413 FAF9F5 F0EEE6 D97757 BCD1CA CBCADB E3DACC 1F1E1D 6B6860 87857C FFFFFF F3DFD5".split())
clamp=lambda x,a=0.,b=1.:a if x<a else b if x>b else x
ramp=lambda t,a,b:clamp((t-a)/(b-a))
mix=lambda a,b,k:a+(b-a)*k
cmix=lambda a,b,k:tuple(int(mix(x,y,k)) for x,y in zip(a,b))
def io(x): x=clamp(x); return 16*x**5 if x<.5 else 1-(-2*x+2)**5/2          # in-out quint: slow, fast, slow
def out(x): x=clamp(x); return 1-(1-x)**4
def inn(x): return clamp(x)**3
def spring(t,f=11,d=7): return 0. if t<=0 else 1-math.exp(-d*t)*(math.cos(f*t)+d/f*math.sin(f*t))
def bump(t,at,w=.09): return math.exp(-((t-at)/w)**2)
C=lambda c,a=1.: skia.Color(c[0],c[1],c[2],int(255*clamp(a)))

class Frame:
    def __init__(s,ground):
        s.a=np.empty((H,W,4),np.uint8); s.a[:]=(ground[2],ground[1],ground[0],255)
        s.c=skia.Canvas(s.a,colorType=skia.kBGRA_8888_ColorType); s.z,s.ox,s.oy=1.,0.,0.
    def cam(s,x=960,y=540,z=1.,rot=0):
        s.z,s.ox,s.oy=z,960-x*z,540-y*z; s.c.resetMatrix(); s.c.translate(s.ox,s.oy); s.c.scale(z,z)
    def flat(s): s.cam()
    def pt(s,x,y): return x*s.z+s.ox,y*s.z+s.oy

# ---- liquid prims, world units ----
def P_(ty,x,y,a=0,b=0,r=0,m=0,rot=0,sang=0,sf=1): return [ty,x,y,a,b,r,m,rot,sang,sf,0,0,0,0]
drop=lambda x,y,r,sang=0,sf=1:P_(0,x,y,r=r,sang=sang,sf=sf)
box=lambda cx,cy,w,h,r,rot=0:P_(1,cx,cy,w/2,h/2,min(r,w/2,h/2),rot=rot)
cap=lambda x1,y1,x2,y2,r1,r2:P_(2,x1,y1,x2,y2,r1,r2)
arrow=lambda x,y,s,m=0,cr=0,rot=0,sang=0,sf=1:P_(3,x+.34*s,y+.34*s,s,0,cr,m,rot,sang,sf)     # x,y = tip
tailp=lambda x,y,s,m=1,away=0,rot=0:P_(4,x+.34*s,y+.34*s,s,away,0,m,rot)
def hard(p,a=1.): p[10]=a; return p     # joins without swelling
class Pool:
    def __init__(s,F,prims,k=30,wob=0,t=0,grow=0):
        z=F.z; A=np.array(prims,np.float32).reshape(-1,14).copy(); s.ok=len(A)>0
        if not s.ok: return
        ty=A[:,0]; lo=np.array([1e9,1e9]); hi=-lo
        for p in A:
            if p[0]==2:
                p[1],p[2]=F.pt(p[1],p[2]); p[3],p[4]=F.pt(p[3],p[4]); p[5]*=z; p[6]*=z
                e=max(p[5],p[6]); xs=(p[1],p[3]); ys=(p[2],p[4])
            else:
                p[1],p[2]=F.pt(p[1],p[2]); xs=(p[1],); ys=(p[2],)
                if p[0]==4: p[3]*=z; e=p[3]*(1+p[4]/60)
                elif p[0]==3: p[3]*=z; p[5]*=z; e=max(p[3]*.85,p[5])*max(p[9],1)
                elif p[0]==1: p[3]*=z; p[4]*=z; p[5]*=z; e=None; 
                else: p[5]*=z; e=p[5]*max(p[9],1/p[9])
            if p[0]==1:
                ex=(p[3],p[4]) if p[7]==0 else (math.hypot(p[3],p[4]),)*2
            else: ex=(e,e)
            lo=np.minimum(lo,(min(xs)-ex[0],min(ys)-ex[1])); hi=np.maximum(hi,(max(xs)+ex[0],max(ys)+ex[1]))
        pad=max(0,k*z*.3)+wob*2+grow*z+44
        s.b=(max(0,int((lo[0]-pad)/2)),max(0,int((lo[1]-pad)/2)),min(HW,int((hi[0]+pad)/2)+1),min(HH,int((hi[1]+pad)/2)+1))
        if s.b[2]-s.b[0]<2 or s.b[3]-s.b[1]<2: s.ok=False; return
        s.f=np.full((HH,HW),1e5,np.float32); s.z=z
        lib.field(s.f.ctypes.data,HW,HH,*s.b,A.ctypes.data,len(A),k*z,wob*z,t)
    def fill(s,F,col,grow=0,op=1,soft=.5,ox=0,oy=0):
        if s.ok and op>0: lib.blend(F.a.ctypes.data,W,H,s.f.ctypes.data,HW,HH,*s.b,grow*s.z,soft,ox,oy,col[2],col[1],col[0],op)
        return s
    def shadow(s,F,op=.16,soft=26,oy=14): return s.fill(F,(20,14,8),-soft*.35,op,soft,0,oy).fill(F,(20,14,8),0,op*.6,3,0,2)
def reveal(A,B,pool): lib.reveal(A.a.ctypes.data,B.a.ctypes.data,W,H,pool.f.ctypes.data,HW,HH)

# ---- type ----
@functools.lru_cache(None)
def face(n):
    p=os.path.join(HERE,f'{n}.ttf'); return skia.Typeface.MakeFromFile(p),hb.Font(hb.Face(hb.Blob.from_file_path(p)))
@functools.lru_cache(None)
def shape(s,n,size,track=0.):
    tf,hf=face(n); b=hb.Buffer(); b.add_str(s); b.guess_segment_properties(); hb.shape(hf,b,{'kern':True,'liga':False})
    k=size/hf.face.upem; x=0; o=[]
    sf=skia.Font(tf,size); sf.setHinting(skia.FontHinting.kNone); sf.setSubpixel(True)
    for g,p in zip(b.glyph_infos,b.glyph_positions or []):
        o.append((sf.getPath(g.codepoint),x+p.x_offset*k,p.x_advance*k,s[g.cluster])); x+=p.x_advance*k+track*size
    return o,x-track*size
width=lambda s,n,size,track=0.:shape(s,n,size,track)[1]
def paint(col,a=1.,stroke=0,cap_=True):
    p=skia.Paint(Color=C(col,a),AntiAlias=True)
    if stroke: p.setStyle(skia.Paint.kStroke_Style); p.setStrokeWidth(stroke); p.setStrokeCap(skia.Paint.kRound_Cap); p.setStrokeJoin(skia.Paint.kRound_Join)
    return p
def text(F,s,x,y,size,col,n='display',align=0,op=1.,track=0.):
    """plain, already set"""
    g,w=shape(s,n,size,track); x-=w*align; p=paint(col,op)
    for path,gx,_,_ in g: F.c.save(); F.c.translate(x+gx,y); F.c.drawPath(path,p); F.c.restore()
    return w
def rise(F,s,x,y,size,col,t,n='display',align=0,end=None,st=.022,dur=.62,track=-.012,down=False,op=1.):
    """letters come up from behind their own baseline, and leave the same way"""
    if t<=0: return
    if end is not None: end-=NOW[0]-t      # exits are given in film time
    g,w=shape(s,n,size,track); x-=w*align
    if end is not None and t>end+.45+st*len(g): return
    c=F.c; c.save(); c.clipRect(skia.Rect.MakeLTRB(x-size*.3,y-size*1.02,x+w+size*.3,y+size*.3),True)
    for i,(path,gx,adv,ch) in enumerate(g):
        k=out((t-i*st)/dur); e=inn((t-end-i*st*.5)/.36) if end is not None else 0
        if k<=0 or e>=1: continue
        dy=(1-k)*size*1.25-e*size*1.4; r=(1-k)*9
        c.save(); c.translate(x+gx,y+dy); c.rotate(r); c.drawPath(path,paint(col,op)); c.restore()
    c.restore()
def _(): pass
def typed(s,t,cps): return s[:max(0,int(t*cps))]

# ---- lines ----
def curve(pts,closed=True):
    n=len(pts); p=skia.Path(); g=lambda i:pts[i%n] if closed else pts[max(0,min(n-1,i))]
    p.moveTo(*g(0))
    for i in range(n if closed else n-1):
        a,b,c,d=g(i-1),g(i),g(i+1),g(i+2)
        p.cubicTo(b[0]+(c[0]-a[0])/6,b[1]+(c[1]-a[1])/6,c[0]-(d[0]-b[0])/6,c[1]-(d[1]-b[1])/6,*c)
    if closed: p.close()
    return p
def trim(F,path,a,b,col,w,op=1.):
    if b<=a: return None
    m=skia.PathMeasure(path,False); L=m.getLength(); d=skia.Path(); m.getSegment(a*L,b*L,d,True); F.c.drawPath(d,paint(col,op,w))
    p=m.getPosTan(b*L); return (p[0].x(),p[0].y()) if p else None
from fontTools.svgLib.path import parse_path
class _Pen:
    def __init__(s): s.p=skia.Path()
    def moveTo(s,a): s.p.moveTo(*map(float,a))
    def lineTo(s,a): s.p.lineTo(*map(float,a))
    def curveTo(s,*a): s.p.cubicTo(*[float(v) for q in a for v in q])
    def qCurveTo(s,*a): s.p.quadTo(*[float(v) for q in a for v in q])
    def closePath(s): s.p.close()
    def endPath(s): pass
@functools.lru_cache(None)
def svg(d): q=_Pen(); parse_path(d,q); return q.p
def atmos(F,col,t,seed,n=3,amt=.045):
    """slow paper shapes behind everything, so no ground is ever flat or still"""
    lum=sum(col)/765; tgt=(255,255,255) if lum<.9 else (120,96,70)
    for i in range(n):
        a=seed*1.7+i*2.4; cx=960+math.cos(a+t*.06)*760; cy=540+math.sin(a*1.3-t*.05)*430; R=330+90*math.sin(a*3)
        pts=[(cx+math.cos(j/7*6.283)*R*(1+.22*math.sin(j*2.1+a+t*.5)),cy+math.sin(j/7*6.283)*R*.8*(1+.22*math.cos(j*1.7+a-t*.4))) for j in range(7)]
        F.c.drawPath(curve(pts),paint(tgt,amt))

# ---- the two characters ----
def way(keys,t,bulge=.16):
    """keys: (t,x,y,size). in-out quint along a slight arc"""
    if t<=keys[0][0]: return keys[0][1:4]
    for (a,x,y,s),(b,X,Y,S) in zip(keys,keys[1:]):
        if t<=b:
            k=io((t-a)/(b-a)); q=math.sin(math.pi*k)*bulge; return x+(X-x)*k+(Y-y)*q,y+(Y-y)*k-(X-x)*q,s+(S-s)*k
    return keys[-1][1:4]
def pointer(F,keys,t,col,halo=None,press=0,op=1,trail=True,bulge=.16,rot=0,shadow=True):
    x,y,s=way(keys,t,bulge); x0,y0,_=way(keys,t-.012,bulge); x1,y1,_=way(keys,t+.012,bulge)
    vx,vy=(x1-x0)/.024,(y1-y0)/.024; v=math.hypot(vx,vy); ang=math.atan2(vy,vx); sf=1+min(.4,v/9000); s*=1-.16*press
    pr=[]
    if trail and v>500:
        q=min(1,(v-500)/2600); o=.34*s; last=None
        for i in range(9):
            px,py,_=way(keys,t-i*.014,bulge); r=s*.17*q*(1-i/8.2)
            if last and r>.4: pr.append(hard(cap(last[0]+o,last[1]+o,px+o,py+o,last[2],r)))
            last=(px,py,r)
    pr.append(arrow(x,y,s,rot=rot,sang=ang,sf=sf)); p=Pool(F,pr,k=s*.1,grow=s*.1)
    if halo: p.fill(F,(20,14,8),s*.03,.2*op,s*.09,s*.02,s*.07)
    if halo: p.fill(F,halo,s*.055,op)
    p.fill(F,col,0,op); return x,y,s
def mark(F,x,y,s,front=INK,tail=CLAY,away=0,op=1):
    Pool(F,[arrow(x,y,s)],1).fill(F,front,0,op); Pool(F,[tailp(x,y,s,1,away)],1).fill(F,tail,0,op)
def splash(x,y,t,R=260,n=11,r=26,seed=0,flat=.8):
    o=[]
    if 0<t<.75:
        for i in range(n):
            h1,h2=(math.sin(i*12.9898+seed*7.1)*43758.5)%1,(math.sin(i*78.233+seed*3.7)*12543.1)%1
            a=(i+h1*.6)/n*6.283+seed; d=R*(.5+.5*h2)*out(t/.6)+r; q=r*(.4+.6*h1)*(1-ramp(t,.18,.7))
            o.append(drop(x+math.cos(a)*d,y+math.sin(a)*d*flat+300*t*t,q,a,1+.6*(1-out(t/.5)))); hard(o[-1],.8)
    return o
def flood(x,y,p,t):
    far=max(math.hypot(x-a,y-b) for a in(0,W) for b in(0,H))+260; r=far*(.02+.98*p**2.1); o=[drop(x,y,r)]
    for i in range(12):
        a=i*2.39996+x*.01; d=r*(1.02+.12*math.sin(i*2.3))+60*p; o.append(drop(x+math.cos(a)*d,y+math.sin(a)*d,(26+20*(i%4))*min(1,p*4)))
    return o
