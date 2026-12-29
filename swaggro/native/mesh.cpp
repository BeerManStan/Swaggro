// Pure mesh mathematics. No game pointers, graphics APIs, hooks or threads.
#include "mesh.h"
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>
#include <stdexcept>
namespace {
constexpr double pi=3.14159265358979323846;
struct Point { double x=0,y=0,z=0; bool valid=false,inside=false; };
struct Sample { double y=0,stamp=0; uint32_t state=1; };
struct Context {
    std::vector<SGVertex> fills,lines;
    std::vector<uint32_t> requests;
    std::vector<unsigned char> requested;
    const SGShape* s=nullptr;
    const SGField* f=nullptr;
    double radius2=0;
    SGNode node(const SGGrid& g,int x,int z,bool detail) {
        const int ix=x-g.x0,iz=z-g.z0;
        if(ix<0||iz<0||ix>=int(g.width)||iz>=int(g.height)) return {0,0,1,0};
        const uint32_t index=uint32_t(iz)*g.width+uint32_t(ix);
        auto n=g.nodes[index];
        if(detail && n.state==0 && !requested[index]) {
            requested[index]=1; requests.push_back(index);
        }
        return n;
    }
    Sample cell(const SGGrid& g,double x,double z,bool detail) {
        const int ix=int(std::floor(x/g.step)),iz=int(std::floor(z/g.step));
        const double u=x/g.step-ix,v=z/g.step-iz;
        const double w[4]={(1-u)*(1-v),u*(1-v),(1-u)*v,u*v};
        const SGNode n[4]={node(g,ix,iz,detail),node(g,ix+1,iz,detail),node(g,ix,iz+1,detail),node(g,ix+1,iz+1,detail)};
        for(int i=0;i<4;++i) if(w[i]>1e-8 && n[i].state==3) return {0,0,3};
        for(int i=0;i<4;++i) if(w[i]>1e-8 && n[i].state!=2) return {0,0,1};
        const double limit=1+g.step*1.5;
        auto gap=[&](int a,int b) { return n[a].state==2 && n[b].state==2 && std::abs(n[a].y-n[b].y)>limit; };
        if(gap(0,1)||gap(0,2)||gap(1,3)||gap(2,3)) return {0,0,3};
        double y=0,stamp=0;
        for(int i=0;i<4;++i) { y+=(n[i].state==2?n[i].y:0)*w[i]; stamp=std::max(stamp,n[i].stamp); }
        return {y,stamp,2};
    }
    bool floor(double x,double z,double& y) {
        const auto detail=cell(f->fine,x,z,true);
        if(detail.state==3) return false;
        if(detail.state==2 && f->now-detail.stamp>=.15) { y=detail.y; return true; }
        auto rough=cell(f->coarse,x,z,false);
        const double predicted=f->py+(x-f->px)*f->gx+(z-f->pz)*f->gz;
        if(rough.state==1) { rough.y=predicted; rough.state=2; }
        if(detail.state==2) {
            if(rough.state==2) {
                const double alpha=std::clamp((f->now-detail.stamp)/.15,0.,1.);
                y=rough.y+(detail.y-rough.y)*alpha;
            } else y=detail.y;
        } else y=rough.state==3?predicted:rough.y;
        return std::isfinite(y);
    }
    Point point(double x,double y,double z) {
        const double dx=x-s->x,dy=y-s->z,dz=z-s->y;
        return {x,y,z,true,dx*dx+dy*dy+dz*dz<=radius2+1e-8};
    }
    static bool connected(const Point& a,const Point& b) {
        if(!a.valid||!b.valid) return false;
        const double h=std::abs(a.y-b.y)-1,dx=a.x-b.x,dz=a.z-b.z;
        return h<=0||h*h<=2.25*(dx*dx+dz*dz);
    }
    Point intersection(const Point& a,const Point& b) {
        const double dx=b.x-a.x,dy=b.y-a.y,dz=b.z-a.z;
        const double ax=a.x-s->x,ay=a.y-s->z,az=a.z-s->y;
        const double aa=dx*dx+dy*dy+dz*dz;
        if(aa==0) return a;
        const double bb=ax*dx+ay*dy+az*dz,cc=ax*ax+ay*ay+az*az-radius2;
        const double t=std::clamp((-bb+std::sqrt(std::max(0.,bb*bb-aa*cc)))/aa,0.,1.);
        return {a.x+dx*t,a.y+dy*t,a.z+dz*t,true,true};
    }
    void vertex(std::vector<SGVertex>& out,const Point& p,uint32_t color) {
        if(out.size()>=262144) throw std::length_error("mesh limit");
        out.push_back({float(p.x),float(p.y-s->lift),float(p.z),color});
    }
    void edge(const Point& a,const Point& b) {
        if((s->flags&2) && connected(a,b)) { vertex(lines,a,s->line_color); vertex(lines,b,s->line_color); }
    }
    void triangle(const Point& a,const Point& b,const Point& c) {
        if(s->flags&1) { vertex(fills,a,s->fill_color); vertex(fills,b,s->fill_color); vertex(fills,c,s->fill_color); }
    }
    void face(const Point& a,const Point& b,const Point& c) {
        if(!connected(a,b)||!connected(b,c)||!connected(c,a)) return;
        if(a.inside && b.inside && c.inside) { triangle(a,b,c); return; }
        if(!a.inside && !b.inside && !c.inside) return;
        const Point input[3]={a,b,c}; Point poly[4],cuts[2]; int np=0,nc=0;
        for(int i=0;i<3;++i) {
            const auto& p=input[i]; const auto& q=input[(i+1)%3];
            if(p.inside) poly[np++]=p;
            if(p.inside!=q.inside) {
                const auto v=p.inside?intersection(p,q):intersection(q,p);
                poly[np++]=v; cuts[nc++]=v;
            }
        }
        if(nc==2) edge(cuts[0],cuts[1]);
        for(int i=1;i<np-1;++i) triangle(poly[0],poly[i],poly[i+1]);
    }
    void border(const Point& a,const Point& b) {
        if(!connected(a,b)) return;
        if(a.inside && b.inside) edge(a,b);
        else if(a.inside) edge(a,intersection(a,b));
        else if(b.inside) edge(intersection(b,a),b);
    }
    void build() {
        radius2=s->radius*s->radius;
        const double arc=s->angle*pi/180;
        const int n=std::min(192,2*int(std::ceil(std::max(s->circle?16.:8.,arc*s->radius/s->spacing/2))));
        const int rings=std::min(80,std::max(1,int(std::ceil(s->radius/s->spacing))));
        const double start=s->circle?0:-s->yaw-arc/2;
        double height;
        if(!floor(s->x,s->y,height)) return;
        const auto center=point(s->x,height,s->y);
        double cosines[193],sines[193]; Point previous[193],current[193];
        for(int i=0;i<=n;++i) {
            const double theta=start+arc*i/n;
            cosines[i]=std::cos(theta); sines[i]=std::sin(theta); previous[i]=center;
        }
        for(int ring=1;ring<=rings;++ring) {
            const double radius=s->radius*ring/rings;
            for(int i=0;i<=n;++i) {
                current[i]=Point{};
                if(s->circle && i==n) current[i]=current[0];
                else if(previous[i].valid) {
                    const double x=s->x+cosines[i]*radius,z=s->y+sines[i]*radius;
                    if(floor(x,z,height)) current[i]=point(x,height,z);
                }
            }
            for(int i=1;i<=n;++i) {
                face(previous[i-1],current[i-1],current[i]);
                if(ring>1) face(previous[i-1],current[i],previous[i]);
                if(ring==rings) border(current[i-1],current[i]);
            }
            if(!s->circle) { border(previous[0],current[0]); border(previous[n],current[n]); }
            std::copy(current,current+n+1,previous);
        }
    }
};
bool valid_grid(const SGGrid& g) {
    return g.nodes && g.width>0 && g.height>0 && g.width<=128 && g.height<=128 &&
        std::abs(double(g.x0))<1e7 && std::abs(double(g.z0))<1e7 &&
        std::isfinite(g.step) && g.step>=.01 && g.step<=200;
}
}
uint32_t __cdecl sg_layout(uint32_t id) {
    switch(id) {
        case 0:return 1; case 1:return sizeof(SGVertex); case 2:return sizeof(SGNode);
        case 3:return sizeof(SGGrid); case 4:return sizeof(SGField); case 5:return sizeof(SGShape);
        case 6:return sizeof(SGResult); case 7:return offsetof(SGGrid,step);
        case 8:return offsetof(SGField,now); case 9:return offsetof(SGResult,nf);
        default:return 0;
    }
}
void* __cdecl sg_create() { try { return new Context; } catch(...) { return nullptr; } }
void __cdecl sg_destroy(void* context) { delete static_cast<Context*>(context); }
int __cdecl sg_build(void* context,const SGShape* s,const SGField* f,SGResult* out) {
    if(!out) return -1;
    *out={};
    if(!context||!s||!f||!valid_grid(f->coarse)||!valid_grid(f->fine)) return -1;
    const double values[]={s->x,s->y,s->z,s->yaw,s->radius,s->angle,s->lift,s->spacing,
        f->px,f->pz,f->py,f->gx,f->gz,f->now};
    for(double v:values) if(!std::isfinite(v)||std::abs(v)>1e9) return -1;
    if(std::abs(s->x)>1e6||std::abs(s->y)>1e6||std::abs(s->z)>1e6) return -1;
    if(s->radius<1||s->radius>100||s->angle<1||s->angle>360||s->spacing<.1||s->spacing>10) return -1;
    auto& c=*static_cast<Context*>(context);
    try {
        c.fills.clear(); c.lines.clear(); c.requests.clear();
        c.requested.assign(f->fine.width*f->fine.height,0); c.s=s; c.f=f;
        c.build();
        *out={c.fills.data(),c.lines.data(),c.requests.data(),uint32_t(c.fills.size()),uint32_t(c.lines.size()),uint32_t(c.requests.size())};
        return 0;
    } catch(...) { return -2; }
}
