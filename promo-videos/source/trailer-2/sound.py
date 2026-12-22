import numpy as np, wave
from scipy.signal import fftconvolve, butter, sosfilt
SR=48000; LEN=33.0; N=int(SR*LEN); rng=np.random.default_rng(5)
music=np.zeros((N,2)); fx=np.zeros((N,2)); send=np.zeros((N,2)); duck=np.ones(N)
tt=lambda d:np.arange(int(d*SR))/SR; hz=lambda m:440*2**((m-69)/12)
def put(bus,t,s,g=1,pan=0,rev=.25):
    i=int(t*SR); n=min(len(s),N-i)
    if n<=0: return
    st=np.stack([s[:n]*np.cos((pan+1)*np.pi/4),s[:n]*np.sin((pan+1)*np.pi/4)],1)*g*1.4; bus[i:i+n]+=st; send[i:i+n]+=st*rev
bp=lambda x,a,b:sosfilt(butter(2,[a,b],'band',fs=SR,output='sos'),x); lp=lambda x,c:sosfilt(butter(2,c,fs=SR,output='sos'),x)
def felt(m,d=2.4,v=1.):
    t=tt(d); f=hz(m); s=sum(a*np.sin(2*np.pi*f*k*(1+.0004*k*k)*t)*np.exp(-t*(1.6+1.5*k)) for k,a in ((1,1),(2,.42*v),(3,.2*v),(4,.09*v),(5,.04)))
    hammer=lp(rng.standard_normal(len(t)),1400)*np.exp(-t*90)*.25; return (s+hammer)*np.minimum(1,t/.004)*np.minimum(1,(d-t)/.05)
def marimba(m,d=.9):
    t=tt(d); f=hz(m); return (np.sin(2*np.pi*f*t)*np.exp(-t*7)+.3*np.sin(2*np.pi*f*3.98*t)*np.exp(-t*24))*np.minimum(1,t/.002)
def pad(ms,d):
    t=tt(d); s=np.zeros((len(t),2))
    for m in ms:
        for j,dt in enumerate((-.09,.0,.08)):
            w=sum(np.sin(2*np.pi*hz(m+dt)*k*t+rng.random()*6)/k**1.9 for k in (1,2,3,4)); s[:,0]+=w*(1-.35*j); s[:,1]+=w*(.3+.35*j)
    return s*(np.minimum(1,t/.35)*np.minimum(1,(d-t)/.45))[:,None]/len(ms)
def bass(m,d=.42):
    t=tt(d); f=hz(m); return np.tanh(1.5*(np.sin(2*np.pi*f*t)+.25*np.sin(4*np.pi*f*t)))*np.minimum(1,t/.008)*np.exp(-t*3)*np.minimum(1,(d-t)/.06)
def kick(): t=tt(.36); return np.sin(2*np.pi*(46*t+9*(1-np.exp(-t*34))/2.2))*np.exp(-t*11)
def shaker(): t=tt(.07); return bp(rng.standard_normal(len(t)),6000,13000)*np.sin(np.pi*t/.07)**2
def snap(): t=tt(.16); return bp(rng.standard_normal(len(t)),1100,4200)*(np.exp(-t*40)+.6*np.exp(-np.maximum(0,t-.012)*50)*(t>.012))
def drip(f=420,d=.2,up=2.4): t=tt(d); return np.sin(2*np.pi*np.cumsum(f*(1+up*(t/d)**2))/SR)*np.exp(-t*17)*np.minimum(1,t/.003)
def click(): t=tt(.05); return np.sin(2*np.pi*1900*t)*np.exp(-t*190)+.7*bp(rng.standard_normal(len(t)),1500,6000)*np.exp(-t*230)
def thock(f=190): t=tt(.14); return np.sin(2*np.pi*f*t)*np.exp(-t*42)+.4*lp(rng.standard_normal(len(t)),2600)*np.exp(-t*85)
def swoosh(d=.6,lo=260,hi=2600,peak=.6):
    t=tt(d); n=rng.standard_normal(len(t)); k=np.clip(t/d,0,1); e=np.where(k<peak,(k/peak)**2.2,((1-k)/(1-peak))**1.6); m=np.exp(-((k-peak)/.3)**2)
    return (bp(n,lo,lo*3)*(1-m*.6)+bp(n,lo*2.4,hi)*m)*e
def sub(d=.7,f=58): t=tt(d); return np.sin(2*np.pi*(f*t+5*(1-np.exp(-t*20))/2))*np.exp(-t*5.5)
CH=[([50,57,64,66],38),([47,54,62,66],35),([43,55,62,66],31),([45,57,62,64],33)]   # D  Bm  G  Asus, a bar each
ch=lambda t:CH[int(t//2)%4]
for b in range(15):
    t=b*2.; g=.10 if t<6 else .085
    if t<25: put_=pad(ch(t)[0],2.45 if t<24 else 1.1); i=int(t*SR); n=min(len(put_),N-i); music[i:i+n]+=put_[:n]*g; send[i:i+n]+=put_[:n]*g*.4
def padat(t,ms,d,g):
    p=pad(ms,d); i=int(t*SR); n=min(len(p),N-i); music[i:i+n]+=p[:n]*g; send[i:i+n]+=p[:n]*g*.4
padat(25.5,CH[2][0],1.6,.1); padat(27,CH[3][0],1.7,.1); padat(29.3,[38,50,57,64,66,69],3.7,.15)
# motif, felt piano
for t,m in [(0.25,74),(.75,69),(1.5,66),(2.25,69),(3.0,62),(3.56,78),(4.0,74),(4.25,78),(4.5,81),(5.0,76)]: put(music,t,felt(m),.17,.15,.45)
for t in np.arange(6,24.99,.5):
    if 8<=t<8.5: continue
    c=ch(t)[0]; k=int(round(t*2)); q=22<=t
    put(music,t,marimba(c[[1,3,2,3][k%4]]+12),.105,-.35); put(music,t+.25,marimba(c[[2,1,3,0][k%4]]+24),.05,.4)
    if t>=12 and t<17 or q: put(music,t+.125,marimba(c[k%4]+12),.045,.1); put(music,t+.375,marimba(c[(k+2)%4]+12),.045,-.1)
def groove(a,b,full):
    for t in np.arange(a,b-.01,.5):
        put(music,t,kick(),.40 if full or int(t*2)%2==0 else 0,0,.03); i=int(t*SR); n=int(.2*SR); duck[i:i+n]*=np.linspace(.62,1,n)
        if int(round(t*2))%2: put(music,t,snap(),.13,.05,.3)
        for o in (.25,) if not full else (.125,.25,.375): put(music,t+o,shaker(),.07 if o==.25 else .035,.3,.1)
        put(music,t,bass(ch(t)[1] if ch(t)[1]>32 else ch(t)[1]+12),.2,0,.02); put(music,t+.375,bass(ch(t)[1]+12,.12),.07,0,.02)
groove(6,8,False); groove(9,10.5,False); groove(12,16.5,True); groove(17,22,False); groove(22,25,True); groove(25.5,28,True)
for t,m in [(17.5,81),(18.25,78),(18.5,76),(19.5,74),(20.25,78),(20.75,81),(21.25,86),(12,78),(12.5,81),(14,86),(15,81),(15.5,78),(16,74)]: put(music,t,felt(m,1.8),.10,.2,.5)
for i,t in enumerate((25.5,26,26.5,27,27.5)): put(music,t,felt([74,76,78,81,86][i]),.17,0,.5); put(music,t,felt([62,64,66,69,74][i]),.1,0,.4)
for i,m in enumerate((50,57,62,66,69,74,78,81)): put(music,29.3+i*.045,felt(m,3.4),.15,(i-4)*.12,.6)
for t,m in [(30.35,86),(30.6,90),(31.0,93)]: put(music,t,felt(m,2.),.07,.2,.7)
# picture sounds
S=lambda t,s,g=1,p=0,r=.3:put(fx,t,s,g,p,r)
S(.1,swoosh(.65),.22,-.4); S(.78,thock(230),.3); S(2.05,swoosh(.6,200,1600),.13)
S(3.0,drip(170,.5,1.1),.3,.1); S(3.55,drip(560,.16),.42,.2); 
for i in range(4): S(3.6+i*.045,drip(900+170*i,.09),.10,.3)
S(3.68,drip(330,.26),.2,.3); S(4.35,swoosh(.4),.09); S(5.1,swoosh(1.0,180,2400,.62),.34); S(5.6,sub(),.34)
S(5.98,swoosh(.35),.1,.4); S(6.5,thock(150),.42,-.5)
for i in range(12): S(6.8+i*.1,drip(230+60*((i*5)%4),.07,.3),.05,-.3)
S(8.0,thock(210),.3,-.5); S(8.05,swoosh(.34,300,3200,.85),.26,.4); S(8.38,drip(520,.14),.55,.4)
for i in range(6): S(8.42+i*.035,drip(760+130*((i*3)%5),.1),.11,.2+.1*i)
S(8.5,sub(.9,50),.5); 
for i in range(9): S(8.52+i*.045,click(),.045)
S(10.3,swoosh(.9,170,2200,.5),.34); S(10.55,sub(.7,46),.4); S(11.1,swoosh(.4),.1,.3)
for i in range(18): S(11.4+i*.03,click(),.022,.3)
S(11.5,swoosh(.45),.12,.4); S(12.05,click(),.42,.4); S(12.12,drip(380,.14),.12,.4)
for i in range(44): S(12.42+i/30+rng.uniform(-.006,.006),thock(260+rng.uniform(-50,70)),.035+.02*rng.random(),.35,.08)
S(14.02,drip(260,.34,1.3),.42,.3); S(14.3,swoosh(.45),.12,.6); S(14.98,click(),.5,.3); S(15.0,felt(86,1.),.08,.3)
S(15.5,click(),.5,.6); S(15.6,drip(420,.2),.25,.4); S(15.85,swoosh(.45,400,4200,.5),.28,.6); S(15.97,drip(480,.16),.3,.3)
S(16.45,swoosh(.8,180,2400,.5),.32); S(16.65,sub(.6,50),.35)
S(17.4,swoosh(.75,900,5200,.5),.1,-.4); S(18.16,drip(440,.18),.34); S(19.3,swoosh(1.1,220,3000,.5),.24,.2)
import math
P=[20.0,20.35,20.68,21.0]
sys_p=__import__('film')
for i,q in enumerate((0,.25,.5,.75)): S(sys_p.passes(q)-.05,drip([392,494,587,784][i],.18),.32,[-.6,0,.6,0][i])
for t in (22,23,24): S(t-.16,swoosh(.24,300,3600,.75),.2); S(t,sub(.4,60),.34)
for i in range(4): S(22.03+i*.07,drip(330+110*i,.14),.17,.3+.1*i)
for i in range(5): S(23.1+i*.085,thock(240+25*i),.24,.4)
S(23.6,swoosh(.24,900,6000,.6),.2,.4)
for i in range(5): S(24.02+i*.07,swoosh(.12,1200,6000,.5),.1,.4)
S(25.42,drip(300,.22),.5); S(25.5,sub(.8,52),.5)
for i,t in enumerate((25.5,26,26.5,27,27.5)): 
    S(t,drip(360+50*i,.17),.3,.2)
    for j in range(3): S(t+.05+j*.04,drip(800+120*j+60*i,.09),.07,.5-.4*j)
S(28.0,swoosh(.8,170,2400,.45),.34); S(28.25,sub(.7,46),.4); S(28.75,swoosh(.6,260,3600,.85),.24); S(29.3,thock(170),.5); S(29.3,sub(1.1,49),.5); S(29.36,drip(620,.18),.26)
for i in range(5): S(29.4+i*.04,drip(880+140*i,.1),.07,-.4+.2*i)
S(30.36,drip(500,.15),.2)
# room
t=tt(1.9); ir=np.stack([bp(rng.standard_normal(len(t)),220,6500)*np.exp(-t*3.6)*np.minimum(1,t/.012) for _ in (0,1)],1); ir/=np.sqrt((ir**2).sum(0))
wet=np.stack([fftconvolve(send[:,c],ir[:,c])[:N] for c in (0,1)],1)
# the breath before the finish
T=np.arange(N)/SR; hush=np.where((T>25.0)&(T<25.42),np.clip(1-(T-25)/.05,0.03,1),1.); hush=np.where((T>8.1)&(T<8.46),.45,hush); hush=np.convolve(np.pad(hush,(480,480),'edge'),np.ones(961)/961,'valid')
mix=(music*duck[:,None]+wet*.55)*hush[:,None]+fx*.82
mix=sosfilt(butter(2,28,'high',fs=SR,output='sos'),mix,axis=0); mix*=np.clip((LEN-T)/1.1,0,1)[:,None]**.7
mix/=np.percentile(np.abs(mix),99.93); mix=np.tanh(mix*.95)*.86
w=wave.open('sound.wav','wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((mix*32767).astype('<i2').tobytes()); w.close()
