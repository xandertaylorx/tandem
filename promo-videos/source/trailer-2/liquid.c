#include <math.h>
#include <string.h>
#include <stdlib.h>
#define NP 14
static inline float mn(float a,float b){return a<b?a:b;} static inline float mx(float a,float b){return a>b?a:b;}
static inline float cl(float x){return mn(1,mx(0,x));}
static const float A[4][2]={{7.5225f,7.5225f},{74.39f,22.72f},{37.92f,37.92f},{22.72f,74.39f}};
static inline float seg(float x,float y,float ax,float ay,float bx,float by){
  float px=x-ax,py=y-ay,ex=bx-ax,ey=by-ay,h=cl((px*ex+py*ey)/(ex*ex+ey*ey+1e-6f));px-=ex*h;py-=ey*h;return sqrtf(px*px+py*py);}
static inline float arrow(float x,float y){ /* two triangles sharing the spine 0-2 */
  float a=mn(x,y),b=mx(x,y); /* mirror over the diagonal: upper wing */
  float X=b,Y=a; float d=mn(seg(X,Y,A[0][0],A[0][1],A[1][0],A[1][1]),seg(X,Y,A[1][0],A[1][1],A[2][0],A[2][1]));
  float c1=(A[1][0]-A[0][0])*(Y-A[0][1])-(A[1][1]-A[0][1])*(X-A[0][0]);
  float c2=(A[2][0]-A[1][0])*(Y-A[1][1])-(A[2][1]-A[1][1])*(X-A[1][0]);
  float in=(c1>0&&c2>0)?-1.f:1.f; return d*in-7.5225f;}
static inline float chev(float x,float y,float aw){float o=aw*.7071f*1.07463f;x-=o;y-=o;
  return mn(seg(x,y,92.48f,40.81f,56.01f,56.01f),seg(x,y,56.01f,56.01f,40.81f,92.48f))-7.5225f;}
/* prim: type,x,y,a,b,r,m,rot,sang,sfac,... */
void field(float*out,int w,int h,int x0,int y0,int x1,int y1,const float*P,int n,float k,float wob,float t){
  float *dxr=malloc(sizeof(float)*(h+w)*2),*dyr=dxr+h+w;
  for(int j=0;j<h;j++){float y=j*2;dxr[j]=wob*(sinf(y*.0113f+t*1.9f)+.55f*sinf(y*.027f-t*2.6f));}
  for(int i=0;i<w;i++){float x=i*2;dyr[i]=wob*(sinf(x*.0121f-t*1.7f)+.55f*sinf(x*.0253f+t*2.3f));}
  for(int j=y0;j<y1;j++){float*o=out+j*w;for(int i=x0;i<x1;i++)o[i]=1e5f;
   for(int q=0;q<n;q++){const float*p=P+q*NP;int ty=(int)p[0];float X=p[1],Y=p[2],a=p[3],b=p[4],r=p[5],m=p[6],c=cosf(p[7]),s=sinf(p[7]),sa=cosf(p[8]),sb=sinf(p[8]),sf=p[9];
    float is=1.f/sf, kk=mx(0.01f,k*(1.f-p[10])), ik=1.f/kk, inv=100.f/(a>.01f?a:.01f), sc=a*.01f;
    #define LOOP(...) for(int i=x0;i<x1;i++){float x=i*2+dxr[j]-X,y=j*2+dyr[i]-Y; \
      float u=(x*sa+y*sb)*is,v=(-x*sb+y*sa)*sf; x=u*sa-v*sb; y=u*sb+v*sa; float d; __VA_ARGS__; \
      float hh=mx(kk-fabsf(o[i]-d),0)*ik; o[i]=mn(o[i],d)-hh*hh*kk*.25f;}
    if(ty==0) LOOP(d=sqrtf(x*x+y*y)-r)
    else if(ty==1) LOOP(float xx=x*c+y*s,yy=-x*s+y*c;float qx=fabsf(xx)-a+r,qy=fabsf(yy)-b+r;float mxq=mx(qx,qy);float ux=mx(qx,0),uy=mx(qy,0);d=sqrtf(ux*ux+uy*uy)+mn(mxq,0)-r)
    else if(ty==2) LOOP(float ex=a-X,ey=b-Y;float hq=cl((x*ex+y*ey)/(ex*ex+ey*ey+1e-3f));float qx=x-ex*hq,qy=y-ey*hq;d=sqrtf(qx*qx+qy*qy)-(r+(m-r)*hq))
    else if(ty==3) LOOP(float xx=(x*c+y*s)*inv+34,yy=(-x*s+y*c)*inv+34;float d1=arrow(xx,yy)*sc;float d2=sqrtf(x*x+y*y)-r;d=d1+(d2-d1)*m)
    else LOOP(float xx=(x*c+y*s)*inv+34,yy=(-x*s+y*c)*inv+34;float d1=arrow(xx,yy)*sc;float d2=chev(xx,yy,b)*sc;d=d1+(d2-d1)*m)
   }}
  free(dxr);}
/* blend colour where field<grow. soft: half width of edge in px */
void blend(unsigned char*img,int W,int H,const float*f,int w,int h,int x0,int y0,int x1,int y1,float grow,float soft,float ox,float oy,int B,int G,int R,float op){
  int X0=mx(0,x0*2+ox),Y0=mx(0,y0*2+oy),X1=mn(W,(x1-1)*2+ox),Y1=mn(H,(y1-1)*2+oy);float is=.5f/soft;
  for(int Y=Y0;Y<Y1;Y++){float fy=(Y-oy)*.5f;int j=(int)fy;if(j<0||j>=h-1)continue;fy-=j;const float*a=f+j*w,*b=a+w;unsigned char*p=img+(size_t)Y*W*4;
   for(int X=X0;X<X1;X++){float fx=(X-ox)*.5f;int i=(int)fx;if(i<0||i>=w-1)continue;fx-=i;
    float d=(a[i]*(1-fx)+a[i+1]*fx)*(1-fy)+(b[i]*(1-fx)+b[i+1]*fx)*fy-grow;
    float al=.5f-d*is;if(al<=0)continue;if(al>1)al=1;if(soft>2)al=al*al*(3-2*al);al*=op;
    unsigned char*q=p+X*4;q[0]+=(B-q[0])*al;q[1]+=(G-q[1])*al;q[2]+=(R-q[2])*al;}}}
/* lay img b over a where field<0 */
void reveal(unsigned char*a,const unsigned char*b,int W,int H,const float*f,int w,int h){
  for(int Y=0;Y<H;Y++){float fy=Y*.5f;int j=(int)fy;if(j>h-2)j=h-2;fy-=j;const float*p=f+j*w,*q=p+w;
   for(int X=0;X<W;X++){float fx=X*.5f;int i=(int)fx;if(i>w-2)i=w-2;fx-=i;
    float d=(p[i]*(1-fx)+p[i+1]*fx)*(1-fy)+(q[i]*(1-fx)+q[i+1]*fx)*fy;float al=cl(.5f-d);if(al<=0)continue;
    size_t o=((size_t)Y*W+X)*4;for(int c=0;c<3;c++)a[o+c]+=(b[o+c]-a[o+c])*al;}}}
void grain(unsigned char*a,const signed char*g,int W,int H,int ox,int oy,int S){
  for(int Y=0;Y<H;Y++){const signed char*r=g+((Y+oy)%S)*S;for(int X=0;X<W;X++){int n=r[(X+ox)%S];unsigned char*p=a+((size_t)Y*W+X)*4;
   for(int c=0;c<3;c++){int v=p[c]+n;p[c]=v<0?0:v>255?255:v;}}}}
