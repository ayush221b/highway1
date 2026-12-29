"""Print the road around a distance, or list what looks wrong along it. usage: road_look.py [km] [half width m]"""
import json, sys, numpy as np
a = json.load(open('route_data/road.json')); t = {'float64': '<f8', 'float32': '<f4', 'uint8': 'u1'}
r = np.fromfile('route_data/road.bin', np.dtype({'names': [f['name'] for f in a['fields']], 'formats': [t[f['type']] for f in a['fields']], 'offsets': [f['offset'] for f in a['fields']], 'itemsize': a['stride']}))
def lane(q): w = q['laneWidth']; return np.where(q['divided'] > 0, q['lanesSouth']*w/2-w/2, (q['lanesSouth']-.5)*w)
if len(sys.argv) > 1:
    i = int(float(sys.argv[1])*250); h = int(sys.argv[2])//4 if len(sys.argv) > 2 else 12
    for k in range(max(0, i-h), i+h): q = r[k]; print(k*4, 'y %.2f grade %.3f R %.0f bank %.3f lanes %d/%d div %d kind %d w %.2f sh %.2f lim %.0f' % (q['y'], q['grade'], 1/max(abs(q['curvature']), 1e-6), q['bank'], q['lanesSouth'], q['lanesNorth'], q['divided'], q['kind'], q['laneWidth'], q['shoulder'], q['speedLimit']*2.237))
else:
    d = np.hypot(np.diff(r['x']), np.diff(r['z'])); g = np.diff(r['y'])/d; hd = np.unwrap(r['heading']); jumps = np.flatnonzero(abs(np.diff(lane(r))) > .4)
    print('step %.2f..%.2f' % (d.min(), d.max()), '| steepest %.3f at km %.2f' % (abs(g).max(), abs(g).argmax()/250), '| sharpest grade change %.3f at km %.2f' % (abs(np.diff(g)).max(), abs(np.diff(g)).argmax()/250), '| tightest R %.0f at km %.2f' % (1/abs(r['curvature']).max(), abs(r['curvature']).argmax()/250), '| turn/sample %.1f deg' % np.degrees(abs(np.diff(hd)).max()))
    print('lane centre steps', len(jumps), [(round(j/250, 1), round(float(lane(r)[j+1]-lane(r)[j]), 1)) for j in jumps[:14]]); u, c = np.unique(np.round(r['speedLimit']*2.237), return_counts=True); print('limits mph', dict(zip(u.tolist(), (c*.004).round(1).tolist()))); print('divided km %.0f' % (r['divided'].sum()*.004), 'height %.1f..%.1f' % (r['y'].min(), r['y'].max()))
