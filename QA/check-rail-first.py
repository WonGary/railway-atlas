"""Check the complete display snapshot without relying on the Swift reader."""
import hashlib,json,struct,sys,math
from pathlib import Path
from collections import Counter
blob=Path(sys.argv[1] if len(sys.argv)>1 else 'Sources/RailwayAtlas/Resources/rail-first.bin').read_bytes()
assert blob[:8]==b'RAILV002'
# starts, side length, extent. Last group is fine mainline geometry.
grids=[(0,4,1024),(16,16,1024),(272,64,1024),(4368,128,0),(20752,128,16384)]
count=37136
base=8+(count+1)*4
offsets=struct.unpack_from('<%dI'%(count+1),blob,8)
assert offsets[0]==0 and offsets[-1]==len(blob)-base
assert all(a<=b for a,b in zip(offsets,offsets[1:]))
ids=set()
for first,side,extent in grids:
    cells=rows=vertices=0
    byBand=Counter()
    for k in range(first,first+side**2):
        col,row=divmod(k-first,side)
        pos=base+offsets[k];end=base+offsets[k+1]
        if pos==end:continue
        cells+=1
        while pos<end:
            if not extent:
                uid,x,y,n=struct.unpack_from('<QiiH',blob,pos);pos+=18
                assert uid>0 and uid not in ids
                ids.add(uid)
                assert blob[pos:pos+n].decode().strip()
                pos+=n
                lon=x/1e7;lat=y/1e7
                assert 0<=col<side and 0<=row<side and -180<=lon<180 and abs(lat)<=85
                assert int((lon+180)*side/360)==col
                assert int((1-math.asinh(math.tan(math.radians(lat)))/math.pi)*side/2)==row
            else:
                category,n=struct.unpack_from('<BH',blob,pos);pos+=3
                byBand[category]+=1
                assert n>=2 and 0<=category<7
                if extent==16384:
                    box=struct.unpack_from('<HHHH',blob,pos);pos+=8
                points=struct.unpack_from('<%dh'%(n*2),blob,pos);pos+=4*n
                assert min(points)>=0 and max(points)<=extent
                if extent==16384:
                    xs=points[::2];ys=points[1::2]
                    assert (min(xs),min(ys),max(xs),max(ys))==box
                vertices+=n
            rows+=1
        assert pos==end
    print(side,extent,'cells',cells,'rows',rows,'vertices',vertices,'bands',sorted(byBand.items()))
    if extent:assert len(byBand)==7
assert len(ids)==76250
print("PASS",len(blob),"bytes",hashlib.sha256(blob).hexdigest())
