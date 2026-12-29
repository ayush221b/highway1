import json, os, urllib.request, sys
from concurrent.futures import ThreadPoolExecutor
UA={'User-Agent':'Mozilla/5.0'}
J=lambda u: json.load(urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=20))
def save(u,p):
    os.makedirs(os.path.dirname(p),exist_ok=True)
    if not os.path.exists(p): open(p,'wb').write(urllib.request.urlopen(urllib.request.Request(u,headers=UA),timeout=45).read())
    return p,os.path.getsize(p)
jobs=[]
for t in ['cliff_side','aerial_grass_rock','rocky_terrain_02','coast_sand_01','asphalt_02','concrete_wall_008','brown_mud_leaves_01','grass_path_2']:
    try: f=J('https://api.polyhaven.com/files/'+t)
    except Exception as e: print('no',t,e); continue
    for k,s in (('Diffuse','col'),('nor_gl','nor'),('Rough','rgh')):
        if k in f and '1k' in f[k] and 'jpg' in f[k]['1k']: jobs.append((f[k]['1k']['jpg']['url'],f'tex/{t}_{s}.jpg'))
models=J('https://api.polyhaven.com/assets?t=models')
print('shrub-like:',[(k,v['polycount']) for k,v in sorted(models.items()) if any(w in k for w in ('shrub','bush','sedge','weed','searsia','grass','sage','wild'))])
for m in sys.argv[1:]:
    if m not in models: print('missing model',m); continue
    f=J('https://api.polyhaven.com/files/'+m)['gltf']['1k']['gltf']; jobs.append((f['url'],f'veg/{m}/{m}.gltf'))
    for rel,i in f['include'].items(): jobs.append((i['url'],f'veg/{m}/{rel}'))
with ThreadPoolExecutor(8) as p: r=list(p.map(lambda j:save(*j),jobs))
print(len(r),'files',sum(s for _,s in r)//2**20,'MB')
