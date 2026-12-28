// sigcc: a generated program (nested loops over small arrays) on which the
// pairing pass (sigil slp.c) read block depths that were out of date and
// crashed. main returns 42 when the results are those of clang -O0.
#pragma STDC FP_CONTRACT OFF
#include <stdio.h>
#include <string.h>
#include <math.h>
typedef unsigned long u64;
static u64 bits(double d){u64 u;memcpy(&u,&d,8);return u;}
__attribute__((noinline)) static u64 f0(double *p, long n, long k){
  double a0[9];
  double a1[2];
  double a2[3];
  double a3[5];
  double a4[9];
  for(int i=0;i<9;i++) a0[i]=(double)p[(i*3+0)%16];
  for(int i=0;i<2;i++) a1[i]=(double)p[(i*5+1)%16];
  for(int i=0;i<3;i++) a2[i]=(double)p[(i*5+2)%16];
  for(int i=0;i<5;i++) a3[i]=(double)p[(i*1+3)%16];
  for(int i=0;i<9;i++) a4[i]=(double)p[(i*2+4)%16];
  double s=p[1],t=p[2]; long c=0;
  for(long st=0;st<n;st++){
    {double x=a3[2]-a1[0],y=a1[1]-(a4[2]*(sqrt(fabs(a3[2])+1.0)*a0[0])); double d=x*x+y*y+0.5; a3[2]-=x*a3[3]/(d*8); a1[1]-=y*0.125/d; s=s*0.5+d*0.01;}
    for(int i0=2;i0<5;i0++){
      {double x=a0[i0]-(a3[i0]+a3[i0]),y=a0[i0]-0.5; double d=x*x+y*y+0.5; a0[i0]-=x*(a1[1]-a4[i0])/(d*8); a0[i0]-=y*0.125/d; s=s*0.5+d*0.01;}
      a2[0]=a2[0]*0.5+0.01*a3[i0];
      {double x=a0[i0]-a0[i0],y=a2[0]-s; double d=x*x+y*y+0.5; a0[i0]-=x*a1[1]/(d*8); a2[0]-=y*0.125/d; s=s*0.5+d*0.01;}
      for(unsigned i1=i0+0;i1<2;i1++){
        for(long i2=0;i2<7;i2++){
          a1[1]=a1[1]*0.5+0.01*a3[4];
        }
        for(long i2=i1+1;i2<4;i2++){
          a1[i1]=a1[i1]*0.5+0.01*((a2[i1]+sqrt(fabs(a0[i2])+1.0))*sqrt(fabs(sqrt(fabs(a4[i2])+1.0))+1.0));
        }
      }
    }
    {double x=a4[2]-a3[3],y=a4[1]-a0[5]; double d=x*x+y*y+0.5; a4[2]-=x*s/(d*8); a4[1]-=y*0.125/d; s=s*0.5+d*0.01;}
    for(unsigned i0=2;i0<6;i0++){
      a4[i0]=a4[i0]*0.5+0.01*a0[i0];
      for(unsigned i1=0;i1<9;i1++){
        {double x=a0[i0]-((a2[2]*(a2[0]+a4[i1]))*s),y=a3[1]-(sqrt(fabs((a2[2]/(a2[1]*0.25+9.0)))+1.0)*a4[i0]); double d=x*x+y*y+0.5; a0[i0]-=x*(a0[i1]/(a4[i0]*0.25+9.0))/(d*8); a3[1]-=y*0.125/d; s=s*0.5+d*0.01;}
        for(unsigned i2=i1+1;i2<5;i2++){
          {double x=a2[1]-a0[8],y=a0[i2]-a0[i2]; double d=x*x+y*y+0.5; a2[1]-=x*(a4[i0]-a0[i0])/(d*8); a0[i2]-=y*0.125/d; s=s*0.5+d*0.01;}
          a1[0]=a1[0]*0.5+0.01*2.0;
          a3[3]=a3[3]*0.5+0.01*(a3[3]*a4[i0]);
        }
        a4[i0]=a4[i0]*0.5+0.01*a2[2];
        a3[4]=a3[4]*0.5+0.01*a0[i1];
        a4[i0]=fmod(a1[0]*0.5+a4[i0]*0.25,1000.0);
      }
      a2[1]=a2[1]*0.5+0.01*a0[i0];
      a2[0]=a2[0]*0.5+0.01*t;
      a1[1]=a1[1]*0.5+0.01*a3[2];
    }
    for(int i=0;i<9;i++) if(!(fabs(a0[i])<1e6)) a0[i]=1.5+i;
    for(int i=0;i<2;i++) if(!(fabs(a1[i])<1e6)) a1[i]=1.5+i;
    for(int i=0;i<3;i++) if(!(fabs(a2[i])<1e6)) a2[i]=1.5+i;
    for(int i=0;i<5;i++) if(!(fabs(a3[i])<1e6)) a3[i]=1.5+i;
    for(int i=0;i<9;i++) if(!(fabs(a4[i])<1e6)) a4[i]=1.5+i;
    if(!(fabs(s)<1e6)) s=1;
  }
  u64 h=bits(s)+c;
  for(int i=0;i<9;i++) h=h*31+bits(a0[i]);
  for(int i=0;i<2;i++) h=h*31+bits(a1[i]);
  for(int i=0;i<3;i++) h=h*31+bits(a2[i]);
  for(int i=0;i<5;i++) h=h*31+bits(a3[i]);
  for(int i=0;i<9;i++) h=h*31+bits(a4[i]);
  return h; }
__attribute__((noinline)) static u64 f1(double *p, long n, long k){
  double a0[6];
  double a1[4];
  for(int i=0;i<6;i++) a0[i]=(double)p[(i*5+0)%16];
  for(int i=0;i<4;i++) a1[i]=(double)p[(i*3+1)%16];
  double s=p[1],t=p[2]; long c=0;
  for(long st=0;st<n;st++){
    a1[3]=a1[3]*0.5+0.01*a1[2];
    for(int i0=2;i0<7;i0++){
      a1[2]=a1[2]*0.5+0.01*a0[0];
      if(sqrt(fabs((s-a0[4]))+1.0)>0.5) c+=st+1; else c^=3;
      a0[4]=a0[4]*0.5+0.01*t;
    }
    for(int i=0;i<6;i++) if(!(fabs(a0[i])<1e6)) a0[i]=1.5+i;
    for(int i=0;i<4;i++) if(!(fabs(a1[i])<1e6)) a1[i]=1.5+i;
    if(!(fabs(s)<1e6)) s=1;
  }
  u64 h=bits(s)+c;
  for(int i=0;i<6;i++) h=h*31+bits(a0[i]);
  for(int i=0;i<4;i++) h=h*31+bits(a1[i]);
  return h; }
__attribute__((noinline)) static u64 f2(double *p, long n, long k){
  short a0[2];
  short a1[5];
  short a2[7];
  for(int i=0;i<2;i++) a0[i]=(short)(long)p[(i*5+0)%16];
  for(int i=0;i<5;i++) a1[i]=(short)(long)p[(i*2+1)%16];
  for(int i=0;i<7;i++) a2[i]=(short)(long)p[(i*3+2)%16];
  double s=p[1],t=p[2]; long c=0;
  for(long st=0;st<n;st++){
    for(unsigned i0=1;i0<4;i0++){
      if((short)((u64)(a2[i0])-(u64)((short)((u64)((short)((u64)(a0[0])*(u64)(a1[i0])))|(u64)((short)((u64)(a1[i0])&(u64)(a2[i0]))))))>(short)((u64)(c)-(u64)((short)((u64)((short)((u64)(a2[i0])|(u64)(a1[i0])))+(u64)(a1[i0]))))) c+=st+1; else c^=3;
      a0[1]=a0[0];
      a0[1]=a0[0];
    }
    a2[2]=(short)((u64)((long)st)&(u64)((short)((u64)((short)((u64)(a2[0])|(u64)(a0[1])))*(u64)((short)((u64)(a1[0])|(u64)(a2[0]))))));
    a1[2]=a2[0];
    a1[1]=7;
    a2[6]=(short)((u64)(a0[0])-(u64)(a2[4]));
  }
  u64 h=bits(s)+c;
  for(int i=0;i<2;i++) h=h*31+(u64)a0[i];
  for(int i=0;i<5;i++) h=h*31+(u64)a1[i];
  for(int i=0;i<7;i++) h=h*31+(u64)a2[i];
  return h; }
int main(void){u64 h=0;double p[16];for(int i=0;i<16;i++)p[i]=(i*37%19)*0.75-3.5;
  for(int n=0;n<6;n++) h=h*1000003ul+(f0(p,n,3));
  for(int n=0;n<6;n++) h=h*1000003ul+(f1(p,n,3));
  for(int n=0;n<6;n++) h=h*1000003ul+(f2(p,n,3));
  if(h!=0x23185fde707bf391ul) {printf("%lx\n",h); return 1;}
  return 42;
}
