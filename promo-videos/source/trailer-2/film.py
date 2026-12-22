import sys,subprocess
from kit import *
LEN=33.0; FPS=60
sin,cos,pi=math.sin,math.cos,math.pi

# ============ A  0-6  one cursor becomes two ============
A_INK=[(-.45,-260,1240,150),(.75,1034,566,150),(1.95,1034,566,150),(2.7,600,270,400),(4.05,600,270,400),(4.75,640,250,300),(5.05,640,250,300),(5.75,-420,-300,300)]
A_CLAY=[(3.55,1130,350,290),(4.05,1130,350,290),(4.75,1080,300,300),(5.05,1080,300,300),(5.6,860,440,340)]
def act_a(T):
    F=Frame(PAPER); atmos(F,PAPER,T,1)
    F.cam(960,540,1+.03*ramp(T,0,2.2)); 
    rise(F,"You’ve always had",300,470,164,INK,T-.12,end=1.85)
    rise(F,"one cursor",300,670,164,INK,T-.42,end=1.8)
    F.flat()
    if T<3.0: pointer(F,A_INK,T,INK,press=bump(T,.8,.07)*.7)
    else:
        x,y,s=way(A_INK,T); sq=.12*bump(T,3.0,.12); wv=7*sin(T*3)*ramp(T,4.7,5)*(1-ramp(T,5,5.2))
        # the second one is pulled out of the first, on a neck that thins and snaps
        pull=out((T-3.02)/.75); X,Y,S=way(A_CLAY,T); hx,hy=x+.44*s,y+.44*s; bx,by=mix(hx,X+.34*S,pull),mix(hy,Y+.34*S,pull)
        form=spring(T-3.62,13,7); R=mix(20,82,pull)
        if T<4.75:
            pr=[drop(hx,hy,70*(1-ramp(T,3.3,3.62)))] if T<3.62 else []
            nk=ramp(T,3.2,3.56)
            if nk<1: pr.append(cap(hx,hy,mix(hx,bx,.5),mix(hy,by,.5),60*(1-nk),mix(30,5,nk))); pr.append(cap(mix(hx,bx,.5),mix(hy,by,.5),bx,by,mix(30,5,nk),mix(50,24,nk)))
            ang=math.atan2(by-hy,bx-hx)
            pr.append(arrow(bx-.34*S,by-.34*S,S,m=1-form,cr=R,sang=ang,sf=1+.3*(1-pull)*(T>3)) if form<1.2 else arrow(X,Y,S))
            pr+=splash((hx+bx)/2,(hy+by)/2,T-3.56,120,6,11,2)
            p=Pool(F,pr,k=46,wob=5*(1-ramp(T,3.6,4.1)),t=T*4); p.fill(F,CLAY)
            Pool(F,[arrow(x-10*sq*20*.2,y,s*(1+sq),sang=ang,sf=1+sq)],1).fill(F,INK)
        else:
            pointer(F,[(a,b,c+wv,d) for a,b,c,d in A_CLAY],T,CLAY); pointer(F,[(a,b,c-wv,d) for a,b,c,d in A_INK],T,INK)
        rise(F,"Now you have two.",960,900,190,INK,T-3.9,align=.5,end=5.15,st=.018)
    return F

# ============ B  5.5-11  say it ============
SAID=["“Close","Calculator.”"]
KEYS="AC,±,%,÷,7,8,9,×,4,5,6,−,1,2,3,+,0,.,,=".split(",")
def act_b(T):
    F=Frame(CLAY); atmos(F,CLAY,T,2,amt=.06)
    say=ramp(T,6.75,7.0)*(1-ramp(T,8.0,8.2)); lev=say*(.55+.45*abs(sin(T*9)))
    # the words ride your voice
    c=F.c
    for li,(s,at) in enumerate(zip(SAID,(6.75,7.25))):
        g,w=shape(s,'italic',208,-.012)
        for i,(path,gx,adv,ch) in enumerate(g):
            k=out((T-at-i*.035)/.45); e=inn((T-8.12-i*.008-li*.03)/.28)
            if k<=0 or e>=1: continue
            amp=30*lev*sin(gx*.011-T*13+li)*k; c.save(); c.translate(150+gx,470+li*215+amp+(1-k)*110-e*260); c.scale(1,k*(1+.1*lev*cos(gx*.02-T*11))); c.drawPath(path,paint(INK,clamp(k*3)*(1-e))); c.restore()
    # talk key
    kd=ramp(T,6.5,6.6)*(1-ramp(T,8.0,8.1)); ko=out((T-6.15)/.5)*(1-inn((T-8.12)/.3))
    if ko>0:
        yk=905+(1-ko)*260; Pool(F,[box(204,yk+15,112,112,26)],1).fill(F,(156,78,52)); Pool(F,[box(204,yk+12*kd,112,112,26)],1).fill(F,IVORY)
        p=svg("M-9,-9H9V9H-9ZM-9,-9V-15A6.500,6.500 0 1 0 -15.500,-9H-9M9,-9H15.500A6.500,6.500 0 1 0 9,-15V-9M9,9V15A6.500,6.500 0 1 0 15.500,9H9M-9,9H-15.500A6.500,6.500 0 1 0 -9,15V9")
        c.save(); c.translate(204,yk+12*kd); c.scale(1.25,1.25); c.drawPath(p,paint(INK,1,3.2)); c.restore()
        text(F,"Hold a key and talk",292,yk+13,38,INK,'sans')
    # calculator: it is a card, then a drop, then nothing
    X,Y=1440,560; inn_=spring(T-6.0,9,6); shut=io(ramp(T,8.05,8.32)); w,h=mix(490,92,shut),mix(760,92,shut); y=Y+(1-inn_)*900
    if T<8.42:
        w*=1+.05*bump(T,8.0,.06); p=Pool(F,[box(X,y,w,h,mix(48,46,shut))],1,wob=16*shut,t=T*5); p.shadow(F,.2*(1-shut),34,20); p.fill(F,IVORY)
        o=1-ramp(T,8.03,8.14)
        if o>0:
            text(F,"128",X+205,y-215,120,INK,'sans',1,o)
            for i,q in enumerate(KEYS[:16]):
                kx,ky=X-171+i%4*114,y-120+i//4*114; F.c.drawCircle(kx,ky,48,paint(CLAY if i%4==3 else (236,233,224),o)); text(F,q,kx,ky+14,40,INK,'sans',.5,o)
    sp=splash(X,Y,T-8.4,430,16,34,1)
    if sp: Pool(F,sp,50).fill(F,IVORY)
    # the number, and the point that swallows it
    if T>8.5:
        n=.15*out((T-8.5)/.42); s=f"{n:.2f}"; g,w=shape(s,'display',640,-.03); x0=960-w/2-70; zoom=io(ramp(T,10.35,11.05)); k=spring(T-8.5,10,7)
        dot=None
        for i,(path,gx,adv,ch) in enumerate(g):
            if ch=='.': dot=(x0+gx+adv/2,700-38); 
            if ch=='.' and T>10.56: continue
            c.save(); c.translate(x0+gx,700+(1-min(1,k))*420); c.drawPath(path,paint(INK,ramp(T,8.5,8.6))); c.restore()
        text(F,"s",x0+w+24,700,250,INK,'italic',0,ramp(T,8.8,9.0))
        rise(F,"Gone.",150,225,120,IVORY,T-9.0,end=10.3)
        rise(F,"Simple commands skip the model. “Close Calculator” timed on an M1 Pro.",960,935,34,INK,T-9.2,'sans',.5,st=.004,track=0,end=10.35)
        act_b.dot=dot
    return F
act_b.dot=(790,662)

# ============ C  10.5-17  it works, you decide ============
C_CLAY=[(11.0,790,640,120),(11.95,1640,352,96),(12.3,1640,352,96),(12.85,1560,560,96),(14.9,1560,560,96),(15.45,1604,778,96),(15.8,1604,778,96),(16.3,1500,880,96)]
C_INK=[(14.15,2060,1180,96),(14.85,1178,240,96),(15.1,1178,240,96),(15.8,2050,60,96)]
REPLY="Hi Sam, Thursday works for me. See you then."
def act_c(T):
    F=Frame(NIGHT); atmos(F,NIGHT,T,3,amt=.035); F.cam(960+14*sin(T*.7),540+8*cos(T*.6),1.0+.035*io(ramp(T,11.8,15.5)))
    c=F.c; up=spring(T-11.1,7,6); wy=(1-up)*1000; X,Y,WW,HH_=820,236+wy,1000,650
    p=Pool(F,[box(X+WW/2,Y+HH_/2,WW,HH_,30)],1); p.shadow(F,.5,40,26); p.fill(F,WHITE)
    for i in range(3): c.drawCircle(X+36+i*28,Y+36,8.5,paint((222,219,209)))
    text(F,"Mail",X+130,Y+46,27,INK,'sansb')
    c.drawCircle(X+78,Y+128,36,paint(SAGE)); text(F,"S",X+78,Y+140,34,INK,'sansb',.5)
    text(F,"Sam",X+134,Y+118,29,INK,'sansb'); text(F,"Are you free to look at the oven on Thursday?",X+134,Y+158,28,(85,83,77),'sans')
    pr=bump(T,12.05); Pool(F,[box(X+WW-90,Y+116,124*(1-.05*pr),54*(1-.05*pr),16)],1).fill(F,cmix((240,238,230),(214,208,192),pr)); text(F,"Reply",X+WW-90,Y+126,27,INK,'sansm',.5)
    op=spring(T-12.1,10,7); send=io(ramp(T,15.55,15.85)); bx,by=X+WW/2,Y+420
    if T>12.1:
        fly=inn((T-15.8)/.32); w,h=mix(912*mix(.6,1,min(op,1.05)),90,send),mix(390*min(op,1.05),90,send)
        if fly<1:
            q=[box(bx+fly*500,by+(0 if not send else 0)-fly*900,w,h,mix(26,45,send))]
            if fly>0: q=[P_(0,bx+fly*620,by-fly*1000,r=45,sang=-1.0,sf=1+.5*fly),cap(bx+fly*620,by-fly*1000,bx+fly*400,by-fly*640,30,3)]
            p=Pool(F,q,26,wob=12*send*(1-fly),t=T*5); p.fill(F,cmix((218,214,203),CLAY,send),0); 
            if send<.4: p.fill(F,(252,251,248),-2.4,1-send*2.5)
            o=1-ramp(T,15.5,15.6)
            if o>0 and op>.6:
                s=typed(REPLY,T-12.4,30); words=s; text(F,s,X+80,Y+292,36,INK,'sans',0,o)
                if T<14.1 and int(T*3)%2==0 or T<13.8 and T>12.3: c.drawRect(skia.Rect.MakeXYWH(X+84+width(s,'sans',36),Y+262,3,40),paint(CLAY,o))
                ps=bump(T,15.5); Pool(F,[box(X+WW-140,Y+562,150*(1-.06*ps),66*(1-.06*ps),18)],1).fill(F,INK,0,o); text(F,"Send",X+WW-140,Y+573,29,IVORY,'sansm',.5,o)
    # the bar: what you asked, then the question dripping out of it
    bt=spring(T-11.35,9,7); ask=spring(T-14.0,10,7)*(1-io(ramp(T,15.15,15.4))); PX,PY=1320,112-(1-bt)*260
    pw=700; prs=[box(PX,PY,pw,84,42)]
    if ask>.01: prs+=[box(PX,PY+20+66*ask,pw-60*(1-ask),84+118*ask,42),]
    p=Pool(F,prs,30,wob=5*bump(T,14.12,.12),t=T*5); p.shadow(F,.5,26,14); p.fill(F,IVORY)
    busy=T>11.8 and T<15.9; mark(F,PX-pw/2+28,PY-19,38,away=7*(1-cos(T*8))*busy)
    st="Tell Sam Thursday works" if T<11.95 else "Click “Reply”" if T<12.35 else "Type “Hi Sam, Thursday works…”" if T<13.95 else "Waiting for you" if T<15.1 else "Click “Send”" if T<15.7 else "Done"
    if T<11.95: st=typed(st,T-11.4,44)
    text(F,st,PX-pw/2+88,PY+11,31,INK if T<11.95 else QUIET,'text')
    c.drawCircle(PX+pw/2-42,PY,25,paint(CLAY if busy else (236,233,224))); 
    if busy: c.drawRoundRect(skia.Rect.MakeXYWH(PX+pw/2-50,PY-8,16,16),4,4,paint(IVORY))
    ao=ramp(ask,.75,1)
    if ao>0:
        text(F,"Click “Send” in Mail?",PX-pw/2+88,PY+76,31,INK,'text',0,ao); pg=bump(T,14.98)
        Pool(F,[box(PX-pw/2+178,PY+128,180*(1-.06*pg),58*(1-.06*pg),29)],1).fill(F,INK,0,ao); text(F,"Go ahead",PX-pw/2+178,PY+138,27,IVORY,'sansm',.5,ao)
        Pool(F,[box(PX-pw/2+376,PY+128,182,58,29)],1).fill(F,(236,233,224),0,ao); text(F,"Keep draft",PX-pw/2+376,PY+138,27,INK,'sansm',.5,ao)
    if T>11.0: pointer(F,C_CLAY,T,CLAY,WHITE,press=bump(T,12.05)+bump(T,15.5),op=1-ramp(T,16.2,16.4))
    if 14.1<T<15.9: pointer(F,C_INK,T,INK,WHITE,press=bump(T,14.98))
    # the list on the left, one line to a beat
    F.flat(); E=16.2
    dim=lambda a:mix(1,.38,ramp(T,a,a+.3))
    rise(F,"It clicks.",110,420,138,IVORY,T-12.0,end=E,op=dim(12.5)); rise(F,"It types.",110,570,138,IVORY,T-12.5,end=E+.05,op=dim(14.0)); rise(F,"It asks first.",110,720,138,CLAY,T-14.0,end=E+.1,op=1)
    # reply
    t=T-16.05
    if t>0: bubble(F,"Sent to Sam.",1320,600,t,INK,IVORY,(1320,700),44)
    return F
def bubble(F,s,x,y,t,bg,fg,src,size=40,align=.5):
    """an answer that forms like a drop, then types itself out"""
    w=width(s,'text',size); g=spring(t,13,8); ty=clamp(t/.5); cw=max(60,w*ty)+size*1.7; h=size*2.25; cx=x if align==.5 else x+cw/2
    gone=ramp(t,.05,.4); q=[box(cx,y,cw*mix(.3,1,min(g,1.06)),h*min(g,1.06),h/2)]
    if gone<1: q+=[cap(src[0],src[1],cx,y,size*.45*(1-gone),size*.8*(1-gone)),drop(mix(src[0],cx,gone),mix(src[1],y,gone),size*.5*(1-gone))]
    p=Pool(F,q,34,wob=9*math.exp(-5*t),t=t*14); p.shadow(F,.22,24,12); p.fill(F,bg)
    F.c.save(); F.c.clipRect(skia.Rect.MakeXYWH(cx-cw/2,y-h,cw-size*.4,h*2)); text(F,s,cx-cw/2+size*.85,y+size*.33,size,fg,'text',0,ramp(t,.08,.2)); F.c.restore()

# ============ D  16.5-22  one line ============
LX=1920
RING=svg("M640,700 C500,672 240,676 186,728 C130,788 270,812 500,808 C760,804 900,782 868,732 C830,680 560,672 400,692")
LEAD="M868,732 C1000,900 1260,985 1560,960 C1900,930 2110,860 2110,560"
RUN=svg(LEAD+" C2110,330 2470,150 2880,150 C3290,150 3640,330 3640,560 C3640,800 3290,970 2880,970 C2470,970 2110,800 2110,560")
LF=skia.PathMeasure(svg(LEAD),False).getLength()/skia.PathMeasure(RUN,False).getLength()
passes=lambda q:19.3+1.95*math.acos(1-2*min(.999,LF+(1-LF)*q))/pi
NOTES=["Start the dough the night before","Weigh the flour, not the cups","Warm water, not hot","Leave it alone while it rises"]
NODES=[("Feed",2880,150),("Rise",3640,560),("Fall",2880,970),("Discard",2110,560)]
D_CUR=[(16.7,1500,-160,120),(17.35,640,700,104),(17.4,640,700,104)]
def trimpt(path,k):
    m=skia.PathMeasure(path,False); q=m.getPosTan(k*m.getLength())[0]; return q.x(),q.y()
def act_d(T):
    F=Frame(PAPER); atmos(F,PAPER,T,4); pan=io(ramp(T,19.35,20.35)); F.cam(960+LX*pan,540+10*sin(T),1+.03*sin(pi*pan)*-1.5); c=F.c
    if pan<1:
        up=lambda i:(1-out((T-16.75-i*.05)/.6))*120
        text(F,"Kitchen notes",200,250+up(0),84,INK,'sansb',0,1,-.02)
        for i,s in enumerate(NOTES): text(F,s,200,366+i*92+up(i+1),50,(120,117,108),'sans')
        text(F,"Ask Sam about the oven",200,752+up(5),50,INK,'sansm'); text(F,"Save some for Thursday",200,872+up(6),50,(120,117,108),'sans')
        rise(F,"Ask, and",1120,400,170,INK,T-17.0,end=19.3); rise(F,"it points.",1120,580,170,INK,T-17.25,end=19.35)
    p=io(ramp(T,17.4,18.1)); head=None
    if p>0: 
        un=io(ramp(T,19.2,19.7)); head=trim(F,RING,un,p,CLAY,11) if un<1 else None
    r=ramp(T,19.3,21.25); r=.5*(1-cos(pi*r)); 
    if r>0:
        tl=mix(0,LF,io(ramp(T,19.7,20.6))); head=trim(F,RUN,tl,r,CLAY,11) or head
    if T>18.15 and T<20.2: bubble(F,"It’s here. Sam is free after four.",930,850,T-18.15,INK,IVORY,(880,700),42,0)
    for (s,x,y),at in zip(NODES,(passes(.25)-.05,passes(.5)-.05,passes(.75)-.05,passes(0)-.05)):
        k=spring(T-at,12,7)
        if k>0:
            q=Pool(F,[box(x,y,(270 if s!="Discard" else 300)*k,116*k,34)],1,wob=6*math.exp(-6*(T-at)),t=T*8); q.fill(F,CLAY,3.5); q.fill(F,BLUSH); text(F,s,x,y+17,52,INK,'textb',.5,ramp(k,.5,.9))
    if T<17.45: pointer(F,D_CUR,T,CLAY,WHITE)
    elif head:
        s=104+30*pan; hx,hy=head
        if T<19.5:
            k=io(ramp(T,18.1,18.5)); j=io(ramp(T,19.3,19.5)); rh=trimpt(RING,p); ru=trimpt(RUN,r) if r>0 else (868,732)
            hx,hy=mix(mix(rh[0],905,k),ru[0],j),mix(mix(rh[1],742,k),ru[1],j)
        k=io(ramp(T,21.2,21.55)); hx,hy=mix(hx,2330,k),mix(hy,800,k)
        pointer(F,[(T-.1,hx,hy,s),(T+.1,hx,hy,s)],T,CLAY,WHITE,trail=False)
    rise(F,"It draws",LX+960,530,176,INK,T-20.45,align=.5); rise(F,"to explain.",LX+960,700,176,INK,T-20.75,'italic',align=.5)
    return F

# ============ E  22-25  on the beat ============
def word(F,s,t,col): rise(F,s,150,640,250,col,t,st=.012,dur=.4)
def act_e(T):
    c_=lambda F:F.cam(960,540,1.05-.05*out((T%1)/.9))
    if T<23:
        t=T-22; F=Frame(HEATHER); atmos(F,HEATHER,T,5,amt=.12); c_(F); word(F,"Charts.",t+.12,INK); q=[]; tops=[]
        for i,v in enumerate((300,130,470,610)):
            g=spring(t-i*.07+.05,11,6); x=1130+i*178; h=max(60,v*g); q.append(box(x,860-h/2,128,h,34)); tops.append((x,860-h,("£300","£130","£470","£610")[i]))
        q.append(box(1397,880,700,40,20)); Pool(F,q,40,wob=5*math.exp(-3*t),t=T*7).fill(F,CLAY)
        for x,y,s in tops: text(F,s,x,y-24,44,INK,'textb',.5,ramp(t,.2,.35))
    elif T<24:
        t=T-23; F=Frame(CLAY); atmos(F,CLAY,T,6,amt=.07); c_(F); word(F,"Games.",t+.1,INK); x0,y0,s=1090,220,214
        for i in(1,2):
            g=io(ramp(t,-.1,.22)); trim(F,svg(f"M{x0+s*i},{y0}v{3*s}"),0,g,INK,8); trim(F,svg(f"M{x0},{y0+s*i}h{3*s}"),0,g,INK,8)
        for j,(m,r,c) in enumerate((("X",2,0),("O",0,1),("X",2,2),("O",1,1),("X",2,1))):
            x,y=x0+s*(c+.5),y0+s*(r+.5); a=t-.1-j*.085; k=54
            if m=="X": trim(F,svg(f"M{x-k},{y-k}L{x+k},{y+k}"),0,out(a/.12),INK,20); trim(F,svg(f"M{x+k},{y-k}L{x-k},{y+k}"),0,out((a-.05)/.12),INK,20)
            else: trim(F,svg(f"M{x},{y-k-4}a{k+4},{k+4} 0 1 1 -.1,0"),0,out(a/.18),IVORY,20)
        trim(F,svg(f"M{x0-10},{y0+2.5*s}h{3*s+20}"),0,io(ramp(t,.55,.78)),IVORY,18)
    else:
        t=T-24; F=Frame(SAGE); atmos(F,SAGE,T,7,amt=.14); c_(F); word(F,"Doodles.",t+.1,INK); c=F.c; c.save(); c.translate(1130,250); c.scale(1.42,1.42)
        def sh(d,fill,at,w=7):
            p=svg(d) if isinstance(d,str) else curve(d); g=out((t-at)/.3)
            if t>at: c.drawPath(p,paint(fill,ramp(t,at+.03,at+.16))); trim(F,p,0,g,INK,w)
        sh([(20,440),(90,408),(210,398),(330,408),(400,440),(330,472),(210,482),(90,472)],WHITE,-.05)
        sh("M346,200C450,170 470,340 322,352L330,312C404,306 398,222 340,244Z",CLAY,.05)
        sh("M56,150C66,260 82,350 110,410C130,450 290,450 310,410C338,350 354,260 364,150Z",CLAY,.12)
        sh([(56,150),(100,118),(210,106),(320,118),(364,150),(320,182),(210,194),(100,182)],(251,241,220),.2)
        sh([(86,152),(120,132),(210,124),(300,132),(334,152),(300,172),(210,180),(120,172)],(138,98,66),.26,5)
        for i,x in enumerate((140,210,280)):
            s=sin(T*6+i)*8; trim(F,curve([(x,84),(x+16+s,54),(x-12-s,20),(x+14+s,-12),(x,-44)],False),0,out((t-.3-i*.05)/.35),IVORY,9)
        c.restore()
    return F

# ============ F  25-28.2  any model ============
MODELS=[("Claude",25.5),("ChatGPT",26.0),("Gemini",26.5),("Ollama",27.0),("yours.",27.5)]
def act_f(T):
    F=Frame(NIGHT); atmos(F,NIGHT,T,8,amt=.04); F.cam(960,540,1+.03*ramp(T,25.2,28)); 
    # everything stops for a moment: a single drop
    fall=ramp(T,25.0,25.42); size=200; end=io(ramp(T,28.0,28.35))
    wd=[width(s,'display',size,-.012)+(190 if s!='yours.' else 200) for s,_ in MODELS]; j=max([i for i,(s,a) in enumerate(MODELS) if T>=a] or [-1]); lx=width("Runs on ",'display',size,-.012)
    if j<0: y=mix(-120,540,fall**2.2); Pool(F,[drop(960,y,58,pi/2,1+.35*fall),drop(960,y-150*fall,26*fall)],50,wob=4,t=T*5).fill(F,CLAY); return F
    t=T-MODELS[j][1]; k=spring(t,14,8); w=mix(wd[j-1] if j else 116,wd[j],k); g0=spring(T-25.5,10,7) if T<27 else 1
    tot=lx+wd[j]; tp=lx+(wd[j-1] if j else 0); left=960-mix(tp,tot,min(k,1.03) if j else 1)/2; px=left+lx+w/2
    if j==0: px=mix(960,px,clamp(g0)); 
    h=mix(116,290,clamp(g0,0,1.08)); px=mix(px,960,end); w=mix(w,150,end); h=mix(h,150,end); r_=h/2
    q=[box(px,540,w,h,h/2)]+splash(px+w*.42,540,t,200+w*.12,8,30,j*3,1.2)+splash(px-w*.42,540,t,150,5,18,j*5+1,1.2)
    Pool(F,q,70,wob=13*math.exp(-6*t)+2,t=T*5).fill(F,CLAY)
    c=F.c
    if end<.9: rise(F,"Runs on",left,604,size,IVORY,T-25.5,end=27.95)
    s=MODELS[j][0]; 
    if end==0: rise(F,s,px-(wd[j]-190)/2+(12 if j==4 else 0),604,size,INK if j<4 else IVORY,t,'display' if j<4 else 'italic',st=.008,dur=.32,track=-.012)
    rise(F,"Your subscription, your API key, or a model on your own Mac.",960,850,44,IVORY,T-26.0,'sans',.5,end=27.6,st=.004,track=0,op=.75)
    return F

# ============ G  28.2-end  tandem ============
def act_g(T):
    F=Frame(PAPER); atmos(F,PAPER,T,9); c=F.c
    S=300; MX,MY=960-150,150; k=[(28.15,2300,1330,220),(29.3,MX,MY,S)]; q=[(28.2,960-70,540-70,150),(28.45,960-70,540-70,150),(29.3,MX,MY,S)]
    dock=ramp(T,29.3,29.62); m=out(dock)
    if T<29.3: 
        pointer(F,q,T,CLAY,op=1,rot=0) if T>28.62 else Pool(F,[arrow(q[0][1],q[0][2],150,m=1-spring(T-28.4,12,8),cr=75)],1,wob=3,t=T*5).fill(F,CLAY)
        pointer(F,k,T,INK,bulge=-.16)
    else:
        hit=math.exp(-7*(T-29.3))*sin(24*(T-29.3)); breathe=3*(1-cos((T-29.9)*3))*ramp(T,29.9,30.3)
        Pool(F,[tailp(MX,MY,S,1,away=-24*(1-spring(T-29.3,12,6))+breathe)],1).fill(F,CLAY)
        sp=splash(MX+.5*S,MY+.5*S,T-29.3,330,12,17,4,1)
        if sp: Pool(F,sp,20).fill(F,CLAY)
        Pool(F,[arrow(MX-10*hit,MY-10*hit,S,sang=pi/4,sf=1+.05*hit)],1).fill(F,INK)
    rise(F,"Tandem",960,690,270,INK,T-29.4,align=.5,st=.035,dur=.7,track=-.025)
    rise(F,"A second cursor for your Mac.",960,790,66,QUIET,T-29.85,'italic',.5,st=.008,track=0)
    g=spring(T-30.35,11,7)
    if g>0:
        Pool(F,[box(960,900,560*g,100*min(1.05,g),50)],1,wob=7*math.exp(-6*(T-30.35)),t=T*8).fill(F,INK); text(F,"tandem.crooli.com",960,915,46,IVORY,'text',.5,ramp(T,30.5,30.7))
    o=ramp(T,30.7,31.1); text(F,"Free and open source",960,995,30,QUIET,'sans',.5,o)
    text(F,"Interface recreated, sequences shortened. Independent project, not affiliated with OpenAI, Anthropic, Google or Apple.",960,1048,22,QUIET,'sans',.5,o)
    return F

# ============ joins ============
ACTS=[(0,act_a),(5.5,act_b),(10.5,act_c),(16.6,act_d),(22,act_e),(25,act_f),(28.2,act_g)]
FLOOD={1:(.62,lambda T:(way(A_CLAY,T)[0]+110,way(A_CLAY,T)[1]+110)),2:(.6,lambda T:act_b.dot),3:(.55,lambda T:(1320,600)),6:(.7,lambda T:(2150,1260))}
rg=np.random.default_rng(3); GS=509; G=np.clip(rg.normal(0,2.1,(GS,GS)),-6,6).round().astype(np.int8)
def frame(T):
    NOW[0]=T
    i=max(j for j,(a,_) in enumerate(ACTS) if a<=T+1e-6); a,fn=ACTS[i]; F=fn(T)
    if i in FLOOD and T-a<FLOOD[i][0]:
        d,o=FLOOD[i]; old=ACTS[i-1][1](T); old.flat(); x,y=o(T); p=Pool(old,flood(x,y,(T-a)/d,T),k=90,wob=26,t=T*3); 
        if i==2: p.fill(old,INK,3)
        if p.ok: reveal(old,F,p)
        F=old
    b=int(T*12); lib.grain(F.a.ctypes.data,G.ctypes.data,W,H,(b*197)%GS,(b*311)%GS,GS); return F.a
if __name__=="__main__":
    import cv2
    if sys.argv[1]=="s":
        n=int(sys.argv[2]); t=[cv2.resize(frame(float(x))[:,:,:3],(1920//n,1080//n),interpolation=cv2.INTER_AREA) for x in sys.argv[4:]]
        while len(t)%n: t.append(np.zeros_like(t[0]))
        cv2.imwrite(sys.argv[3],np.vstack([np.hstack(t[i:i+n]) for i in range(0,len(t),n)]),[cv2.IMWRITE_JPEG_QUALITY,90])
    else:
        a,b,o=int(sys.argv[2]),int(sys.argv[3]),sys.argv[4]
        ff=subprocess.Popen(f"ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s {W}x{H} -r {FPS} -i - -c:v libx264 -preset fast -crf 21 -threads 1 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 -vf scale=out_color_matrix=bt709:out_range=tv tmp_{o}".split(),stdin=subprocess.PIPE)
        for n in range(a,b): ff.stdin.write(frame(n/FPS).tobytes())
        ff.stdin.close(); r=ff.wait()
        if r==0: import os; os.replace(f"tmp_{o}",o)
        sys.exit(r)
