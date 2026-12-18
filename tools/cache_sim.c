// Replays a 68000 ROM trace from tools/mame/rom_trace.lua against a set-associative LRU cache.
// usage: cache_sim trace.txt size_bytes line_bytes ways skip_frames
// Prints misses per 64 us line (262 lines per frame): average, and the average of the worst frame.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(int c, char**v){
  FILE*f=fopen(v[1],"r"); long size=atol(v[2]); int lb=atoi(v[3]); int ways=atoi(v[4]);
  int shift=0; while((16<<shift)<lb) shift++;
  long nsets=size/lb/ways; unsigned *tag=calloc(nsets*ways,4); unsigned *age=calloc(nsets*ways,4);
  for(long i=0;i<nsets*ways;i++) tag[i]=0xffffffff;
  char s[64]; long frame=0, fm=0, tot=0, worst=0, acc=0; unsigned last=0xffffffff, t=0;
  long skip=atol(v[5]); // frames to skip (boot)
  while(fgets(s,64,f)){
    if(s[0]=='F'){ frame++; if(frame>skip){ tot+=fm; if(fm>worst) worst=fm;} fm=0; continue; }
    unsigned l=strtoul(s,0,10)>>shift; if(l==last) continue; last=l; t++;
    long set=l%nsets; unsigned tg=l/nsets; int hit=-1, lru=0;
    for(int w=0;w<ways;w++){ long k=set*ways+w; if(tag[k]==tg){hit=w;break;} if(age[k]<age[set*ways+lru]) lru=w; }
    if(hit<0){ fm++; tag[set*ways+lru]=tg; age[set*ways+lru]=t; } else age[set*ways+hit]=t;
  }
  long fr=frame-skip; printf("%6ld B line %2d B %d-way: %.2f misses/line avg, %.2f worst frame (frames %ld)\n", size, lb, ways, (double)tot/fr/262, (double)worst/262, fr);
}
