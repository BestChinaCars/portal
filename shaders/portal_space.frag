#version 460 core
#include <flutter/runtime_effect.glsl>

precision highp float;

// Portal v3. Flutter supplies top-left local coordinates in logical pixels.
uniform vec2 size;
uniform float time;
uniform float power;
out vec4 frag;
float sat(float x){return clamp(x,0.,1.);}
float box(vec2 p,vec2 b){
 vec2 q=abs(p)-b;
 return length(max(q,0.))+min(max(q.x,q.y),0.);
}
float mask(float d){return 1.-smoothstep(-.65,.65,d);}
float hash(vec2 p){
 vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
 q+=dot(q,q.yzx+33.33);
 return fract((q.x+q.y)*q.z);
}
float wire(vec2 p,float r){
 if(p.x<0. && p.y>0.) return abs(length(p)-r);
 return min(length(vec2(p.x+r,max(p.y,0.))),length(vec2(min(p.x,0.),p.y-r)));
}
vec3 lamp(vec2 p,vec3 color,float a){
 float d=box(vec2(p.x,abs(p.y)-7.),vec2(4.,4.));
 return color*(.035*mask(d)+a*(mask(d)+.44*exp(-max(d,0.)*.095)));
}
float orbit(vec2 p,float r,float n){
 float a=atan(p.y,p.x+.0001)/6.2831853;
 return mask(abs(length(p)-r)-2.8)*smoothstep(.42,.55,abs(fract(a*n+.25)-.5)*2.);
}

// Local coordinates: distance from emitter, position along emitter.
// Each lane gets its own phase and velocity. New seeds only at zero opacity.
float motes(vec2 uv,float seed,float reach,float scale){
 float light=0.;
 for(int i=0;i<4;i++){
  float k=seed+float(i)*17.;
  float pitch=scale*(1.55+float(i)*.24);
  float lane=floor(uv.y/pitch+k*.37);
  float h=hash(vec2(lane,k));
  if(seed==94. && h<.79) continue;
  float cycle=time*(.43+.64*h)+h*21.;
  float age=fract(cycle);
  float rnd=hash(vec2(lane+k,floor(cycle)));
  float r=reach*(.15+.85*rnd*rnd);
  float travel=r*age*(1.45-.45*age);
  float side=(fract(uv.y/pitch+k*.37)-.5)*pitch;
  float halfSize=scale*(.33+.36*h)*(1.-.55*age);
  float d=box(vec2(uv.x-travel,side),vec2(halfSize));
  float envelope=smoothstep(0.,.065,age)*(1.-smoothstep(.41,1.,age));
  light+=envelope*(.52+.48*rnd)*(mask(d)+.21*exp(-max(0.,d)*.29));
 }
 return light;
}
void main(){
 vec2 p=FlutterFragCoord().xy*600./size;
 float x=abs(p.x-300.), y=p.y;
 float on=smoothstep(.03,.24,power), gate=smoothstep(.54,.96,power);
 float red=1.-smoothstep(.24,.62,power);
 float pulse=.93+.07*sin(time*2.7);
 vec3 c=vec3(.070,.015,.199);
 float w=min(max(p.x-160.,wire(p-vec2(91,156),41.)),max(440.-p.x,wire(vec2(497.-p.x,y-397.),34.)));
 if(p.x>420. && y<380.) w=wire(vec2(p.x-565.,363.-y),34.);
 vec2 q=p-vec2(42,245);
 w=min(w,max(p.x-160.,min(length(vec2(min(q.x,0.),q.y)),length(q-vec2(1)*min(0.,(q.x+q.y)*.5)))));
 c=mix(c,vec3(.160,.066,.352),mask(w-10.5));
 c+=lamp(p-vec2(55,131),vec3(1.,.01,.26),on);
 c+=lamp(p.yx-vec2(240,62),vec3(1.,.73,.11),smoothstep(.07,.22,power));
 c+=lamp(p-vec2(531,369),vec3(.43,1.,.08),smoothstep(.11,.26,power));
 // Distance along both rails from floor to centre of lintel
 float path=clamp(495.-y,0.,333.)+max(134.-x,0.)* (1.-smoothstep(198.,220.,y));
 float front=605.*smoothstep(.16,.76,power)-65.;
 float lit=smoothstep(-48.,48.,front-path);
 float spark=exp(-abs(front-path)*.046)*on*(1.-gate);
 float outer=box(vec2(x,y-311.),vec2(166.,184.));
 float inner=max(x-99.,198.-y);
 float rail=max(outer,-inner);
 float halo=exp(-max(rail,0.)*.041)*lit*pulse;
 if(y<495.){
  c+=vec3(.39,.012,.84)*halo;
  float idle=(1.-lit)*(.90+.10*sin(time*1.52));
  // Backlighting is confined to the wall behind the chassis.
  c+=vec3(.105,.108,.225)*idle*exp(-max(outer,0.)*.057);
  if(lit>0. && outer>-.8 && outer<135.){
   float dots=0.;
   if(y<140.) dots+=motes(vec2(127.-y,p.x),7.,126.,12.)*(1.-smoothstep(165.,195.,x));
   if(x>154.) dots+=motes(vec2(x-166.,y),p.x<300.?14.:47.,114.,12.)*smoothstep(89.,130.,y);
   c+=vec3(.40,.035,.87)*lit*dots;
  }
  if(inner<1.){
   float edge=exp(inner*.077);
   float breath=.86+.14*sin(time*1.65);
   float clearance=min(495.-y,-inner);
   float rim=exp(-max(clearance,0.)*.087);
   float stripe=.5+.5*cos(y*1.17-time*1.5);
   float wave=exp(-abs(y-350.-132.*sin(time*.61))*.033);
   vec3 standby=vec3(.086,.015,.135);
   standby+=red*breath*vec3(.86,.053,.085)*(.16+.51*rim+.055*wave+.026*stripe);
   standby+=red*vec3(.36,.062,.047)*mask(abs(clearance-2.)-.78);
   float v=sat((y-198.)/297.);
   vec3 field=mix(vec3(.016,.14,.56),vec3(0.,.52,.83),v*v);
   field+=vec3(0.,.52,.41)*(edge+exp((y-495.)*.055))*pulse;
   if(gate>0.){
    float flecks=motes(vec2(99.-x,y),p.x<300.?54.:72.,113.,9.);
    flecks+=motes(vec2(495.-y,p.x),23.,185.,11.);
    field+=vec3(.025,.55,.49)*flecks;
   }
   vec2 a=p-vec2(374,326);
   vec2 b=vec2(.937*a.x-.35*a.y,.35*a.x+.937*a.y);
   float ring=orbit(a,55.,27.);
   float t=atan(b.y/15.,b.x/110.+.00001);
   float d=abs(length(b/vec2(110.,15.))-1.)*15./max(.22,length(vec2(.136*cos(t),sin(t))));
   ring=max(ring,mask(d-2.8)*step(.39,fract((b.x+b.y*.32)/12.))*max(step(0.,b.y),step(55.,length(a))));
   field+=vec3(0.,.61,.53)*max(ring,orbit(p-vec2(260,246),16.,9.));
   float sweep=495.-345.*gate;
   float fill=smoothstep(-24.,24.,y-sweep)*smoothstep(0.,.12,gate);
   c=mix(c,mix(standby,field,fill)+vec3(.38,.93,1.)*exp(-abs(y-sweep)*.083)*sin(3.14159*gate),mask(inner));
  }
  // Neutral housing, inset diffuser, lips and recessed panel joints.
  float depth=max(0.,-rail);
  float seam=min(abs(y-448.),abs(y-240.));
  if(y<199.) seam=abs(x-91.);
  float bevel=smoothstep(0.,4.,depth);
  float face=smoothstep(8.,10.,depth);
  float luminance=.36+.115*bevel+.083*face+.043*(1.-y/495.);
  luminance+=.14*mask(abs(depth-3.)-.86)-.19*mask(abs(depth-8.)-.85);
  luminance-=.09*exp(-abs(depth-10.)*.24);
  vec3 metal=vec3(.985,.995,1.)*luminance;
  float recess=mask(seam-1.05);
  metal*=1.-.48*recess;
  float lip=exp(-abs(inner)*.075);
  metal*=1.-.26*red*lip*(1.-smoothstep(1.,4.+.19*depth,seam));
  float shadow=smoothstep(1.,8.,seam)*(1.-.68*mask(abs(depth-9.)-1.6));
  metal+=red*vec3(.43,-.117,-.101)*lip*shadow*(.91+.09*sin(time*1.65));
  // Small amber standby strips in the plinths.
  float slot=box(vec2(x-132.5,y-471.),vec2(15.,3.));
  metal*=1.-.71*mask(slot-1.9);
  metal+=idle*vec3(1.,.51,.115)*(.96*mask(slot)+.38*exp(-max(slot,0.)*.14));
  c=mix(c,mix(metal,vec3(1.),lit)+spark*vec3(.54,.81,1.),mask(rail));
 }else{
  float z=(y-495.)/105.;
  float u=x/(1.+1.06*z);
  c+=vec3(.06,.002,.12)*mask(x*.18-(y-480.));
  c+=vec3(.11,.065,.37)*mask(abs(u-132.5)-33.5)*lit*(1.-.65*z);
  c+=vec3(.0,.62,.91)*gate*exp(-3.9*z)*(1.-smoothstep(48.,175.,u));
  c+=vec3(.41,.013,.028)*red*exp(-4.5*z)*(1.-smoothstep(83.,105.,u));
  c+=vec3(.06,.52,.65)*lit*exp(-7.*z)*mask(abs(u-132.5)-33.5);
  c+=vec3(.20,.086,.026)*(1.-lit)*exp(-6.*z-abs(u-132.)*.058);
  if(gate>0.) c+=vec3(.09,.38,.65)*gate*motes(vec2(y-495.,p.x),94.,111.,9.)*(1.-z)*(1.-smoothstep(130.,180.,u));
 }
 // Merge the outer wall and floor into the dashboard behind the controls.
 // The housing and field are fully opaque. Flutter expects premultiplied RGBA.
 float alpha=smoothstep(0.,38.,min(p.x,600.-p.x))
            *smoothstep(74.,127.,y)*(1.-smoothstep(557.,600.,y));
 frag=vec4(clamp(c,0.,1.)*alpha,alpha);
}
