"""Sample each site's projected elevation grid in Blender's local frame."""
import numpy as np


class Ground:
    def __init__(self, name):
        with np.load('.work/'+name+'-terrain.npz') as data:
            self.a = data['heights']
            self.x, self.y, self.step = map(int, data['frame'])

    def __call__(self, x, y):
        u,v = (x-self.x)/self.step,(y-self.y)/self.step
        i,j = int(u),int(v)
        assert 0<=u<self.a.shape[1]-1 and 0<=v<self.a.shape[0]-1, (x,y)
        a,b = u-i,v-j
        return float((1-b)*((1-a)*self.a[j,i]+a*self.a[j,i+1]) +
                     b*((1-a)*self.a[j+1,i]+a*self.a[j+1,i+1]))
