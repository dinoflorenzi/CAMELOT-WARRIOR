import pickle
g=open('gen_music.py').read()
a=g.index('def pack'); b=g.index("txt=['")
funcs=g[a:b]
s=[e for e in pickle.load(open('tel.pkl','rb')) if e[0]<2440]
reg=[0]*25;gate=[0,0,0];notes={0:[],1:[],2:[]}
for t,r,v in s:
    reg[r]=v
    for vc in range(3):
        if r==vc*7+4:
            g_=v&1
            if g_ and not gate[vc]: notes[vc].append([t,None,reg[vc*7]|reg[vc*7+1]<<8])
            if not g_ and gate[vc]: notes[vc][-1][1]=t
            gate[vc]=g_
def div(f):
    d=3579545/(32*f*985248/2**24)
    while d>1023: d/=2
    return round(d)
DUR=[6,12,18,24,36,48,72,96]
tr={}
for vc in range(3):
    ent=[];pos=0
    for st,off,f in notes[vc]:
        if off is None: off=2447
        s_=round(st/6); e_=round((off+1)/6)
        s_=max(s_,pos); e_=max(e_,s_+1)
        if s_>pos: ent.append((0,(s_-pos)*6))
        ent.append((div(f),(e_-s_)*6)); pos=e_
    if pos<408: ent.append((0,(408-pos)*6))
    tr[vc]=ent; assert sum(d for _,d in ent)==2448,(vc,pos)
TD=sorted({d for v in tr.values() for d,_ in v if d}); assert len(TD)<=30
idx={d:i+1 for i,d in enumerate(TD)}
exec(funcs.split('def decode')[0],globals()); exec('def decode'+funcs.split('def decode')[1],globals())
def decomp(fr):
    out=[]
    while fr>0:
        c=max(i for i,d in enumerate(DUR) if d<=fr); out.append(c); fr-=DUR[c]
    return out
def eb(t):
    E=[]
    for d,fr in t:
        for k,c in enumerate(decomp(fr)): E.append((((idx[d] if d else 0) if k==0 else 31)<<3)|c)
    return E
txt=['; generato da gen_tel.py: melodia del telefono (SID originale $A72C/$A7B1 -> SN76489), ciclo di 2448 quadri','tab_divT:','        FDB '+','.join(map(str,TD))]
for v in range(3):
    E=eb(tr[v]); it=pack(E); assert decode(it,len(E))==E
    st,n=emit_stream(f'tel_v{v}',it); txt.append(st); print('byte',v,n)
open('../out/camelot_v11/telefono.inc','w').write('\n'.join(txt)+'\n')
