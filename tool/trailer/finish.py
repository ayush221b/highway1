"""One frame or clip through the finish: the look, light that glows past its edges, a little grain. Gives an ffmpeg filter chain."""
def finish(cube, w=2560, glow=.30, red=.16, streak=0., grain=True):
    k = w/2560; q = f"split=3[a][b][c];[a]lut3d='{cube}':interp=tetrahedral[main];"
    # only the brightest parts: a wide soft glow, and a tighter red fringe as on film
    pick = "scale=iw/4:ih/4:flags=area,format=gbrp10le,curves=master='0/0 0.62/0 0.86/0.55 1/1'"
    q += f"[b]{pick},lut3d='{cube}',gblur=sigma={26*k:.2f}:steps=2,colorchannelmixer=rr={glow}:gg={glow*.86}:bb={glow*.74},scale={w}:-1:flags=bilinear,format=gbrp10le[wide];"
    q += f"[c]{pick},gblur=sigma={5*k:.2f}:steps=2,colorchannelmixer=rr={red}:gg={red*.22}:bb={red*.10},scale={w}:-1:flags=bilinear,format=gbrp10le[fringe];"
    q += "[main]format=gbrp10le[m];[m][wide]blend=all_mode=screen[n];[n][fringe]blend=all_mode=screen"
    return q + (",noise=c0s=3:c0f=t+u:c1s=3:c1f=t+u:c2s=3:c2f=t+u" if grain else "")
