"""Hugeicons into the app's icon SVGs: each icon's ESM module from the free set
(`@hugeicons/core-free-icons`, `dist/esm/NAMEIcon.js`) becomes a 24 by 24 SVG
of stroked paths using only absolute M, L, C and Z, which `svg_to_swift.py`
reads: arcs, quadratics and smooth curves become cubics, and circles, ellipses,
rectangles, lines and polylines become paths.

    python3 Tools/hugeicons_to_svg.py FOLDER_OF_JS Icons/Commands save=FloppyDiskIcon copy=Copy01Icon

reads FOLDER_OF_JS/FloppyDiskIcon.js and writes Icons/Commands/save.svg, and so on.
"""
import math, re, sys, json, pathlib

NUM = r'[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?'
TOK = re.compile(r'([MmLlHhVvCcSsQqTtAaZz])|(' + NUM + ')')

def tokens(d):
    for m in TOK.finditer(d):
        yield m.group(1) or float(m.group(2))

def arc_to_cubics(x1, y1, rx, ry, phi, fa, fs, x2, y2):
    if rx == 0 or ry == 0:
        return [(x1, y1, x2, y2, x2, y2)]
    phi = math.radians(phi); c, s = math.cos(phi), math.sin(phi)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = c * dx + s * dy, -s * dx + c * dy
    rx, ry = abs(rx), abs(ry)
    lam = x1p**2 / rx**2 + y1p**2 / ry**2
    if lam > 1: rx, ry = rx * math.sqrt(lam), ry * math.sqrt(lam)
    num = rx**2 * ry**2 - rx**2 * y1p**2 - ry**2 * x1p**2
    den = rx**2 * y1p**2 + ry**2 * x1p**2
    coef = math.sqrt(max(num / den, 0)) if den else 0
    if fa == fs: coef = -coef
    cxp, cyp = coef * rx * y1p / ry, -coef * ry * x1p / rx
    cx, cy = c * cxp - s * cyp + (x1 + x2) / 2, s * cxp + c * cyp + (y1 + y2) / 2
    def ang(ux, uy, vx, vy):
        a = math.atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        return a
    t1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
    dt = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
    if not fs and dt > 0: dt -= 2 * math.pi
    if fs and dt < 0: dt += 2 * math.pi
    n = max(1, math.ceil(abs(dt) / (math.pi / 2)))
    step = dt / n
    out = []
    for i in range(n):
        a1, a2 = t1 + i * step, t1 + (i + 1) * step
        k = 4 / 3 * math.tan((a2 - a1) / 4)
        def pt(a): return (cx + rx * math.cos(a) * c - ry * math.sin(a) * s, cy + rx * math.cos(a) * s + ry * math.sin(a) * c)
        def dpt(a): return (-rx * math.sin(a) * c - ry * math.cos(a) * s, -rx * math.sin(a) * s + ry * math.cos(a) * c)
        p1, p2 = pt(a1), pt(a2); d1, d2 = dpt(a1), dpt(a2)
        out.append((p1[0] + k * d1[0], p1[1] + k * d1[1], p2[0] - k * d2[0], p2[1] - k * d2[1], p2[0], p2[1]))
    return out

def f(v): 
    s = f"{v:.4f}".rstrip('0').rstrip('.')
    return '0' if s in ('-0', '') else s

def convert_path(d):
    out = []; t = list(tokens(d)); i = 0
    cmd = None; x = y = sx = sy = 0.0; lc = None; lq = None
    def take(n):
        nonlocal i
        vals = t[i:i + n]; i += n
        assert all(isinstance(v, float) for v in vals), (d, vals)
        return vals
    while i < len(t):
        if isinstance(t[i], str):
            cmd = t[i]; i += 1
        elif cmd is None:
            raise ValueError(d)
        rel = cmd.islower(); C = cmd.upper()
        if C == 'Z':
            out.append('Z'); x, y = sx, sy; lc = lq = None
            continue
        if C == 'M':
            a, b = take(2)
            x, y = (x + a, y + b) if rel else (a, b); sx, sy = x, y
            out.append(f'M{f(x)} {f(y)}'); cmd = 'l' if rel else 'L'; lc = lq = None
        elif C in 'LHV':
            if C == 'L': a, b = take(2); nx, ny = (x + a, y + b) if rel else (a, b)
            elif C == 'H': (a,) = take(1); nx, ny = (x + a if rel else a), y
            else: (b,) = take(1); nx, ny = x, (y + b if rel else b)
            x, y = nx, ny; out.append(f'L{f(x)} {f(y)}'); lc = lq = None
        elif C in 'CS':
            if C == 'C':
                v = take(6)
                if rel: v = [v[0] + x, v[1] + y, v[2] + x, v[3] + y, v[4] + x, v[5] + y]
            else:
                v = take(4)
                if rel: v = [v[0] + x, v[1] + y, v[2] + x, v[3] + y]
                c1 = (2 * x - lc[0], 2 * y - lc[1]) if lc else (x, y)
                v = [c1[0], c1[1]] + v
            out.append('C' + ' '.join(f(n) for n in v)); lc = (v[2], v[3]); lq = None; x, y = v[4], v[5]
        elif C in 'QT':
            if C == 'Q':
                v = take(4)
                if rel: v = [v[0] + x, v[1] + y, v[2] + x, v[3] + y]
                q = (v[0], v[1]); e = (v[2], v[3])
            else:
                v = take(2)
                if rel: v = [v[0] + x, v[1] + y]
                q = (2 * x - lq[0], 2 * y - lq[1]) if lq else (x, y); e = (v[0], v[1])
            c1 = (x + 2 / 3 * (q[0] - x), y + 2 / 3 * (q[1] - y)); c2 = (e[0] + 2 / 3 * (q[0] - e[0]), e[1] + 2 / 3 * (q[1] - e[1]))
            out.append('C' + ' '.join(f(n) for n in (*c1, *c2, *e))); lq = q; lc = None; x, y = e
        elif C == 'A':
            rx, ry, phi, fa, fs, ex, ey = take(7)
            if rel: ex, ey = ex + x, ey + y
            for seg in arc_to_cubics(x, y, rx, ry, phi, int(fa), int(fs), ex, ey):
                out.append('C' + ' '.join(f(n) for n in seg))
            x, y = ex, ey; lc = lq = None
    return ''.join(out)

def ellipse_path(cx, cy, rx, ry):
    k = 0.5522847498
    return (f'M{f(cx + rx)} {f(cy)}C{f(cx + rx)} {f(cy + k * ry)} {f(cx + k * rx)} {f(cy + ry)} {f(cx)} {f(cy + ry)}'
            f'C{f(cx - k * rx)} {f(cy + ry)} {f(cx - rx)} {f(cy + k * ry)} {f(cx - rx)} {f(cy)}'
            f'C{f(cx - rx)} {f(cy - k * ry)} {f(cx - k * rx)} {f(cy - ry)} {f(cx)} {f(cy - ry)}'
            f'C{f(cx + k * rx)} {f(cy - ry)} {f(cx + rx)} {f(cy - k * ry)} {f(cx + rx)} {f(cy)}Z')

def rect_path(x, y, w, h, rx):
    if not rx: return f'M{f(x)} {f(y)}L{f(x + w)} {f(y)}L{f(x + w)} {f(y + h)}L{f(x)} {f(y + h)}Z'
    r = min(rx, w / 2, h / 2); k = 0.5522847498 * r
    return (f'M{f(x + r)} {f(y)}L{f(x + w - r)} {f(y)}C{f(x + w - r + k)} {f(y)} {f(x + w)} {f(y + r - k)} {f(x + w)} {f(y + r)}'
            f'L{f(x + w)} {f(y + h - r)}C{f(x + w)} {f(y + h - r + k)} {f(x + w - r + k)} {f(y + h)} {f(x + w - r)} {f(y + h)}'
            f'L{f(x + r)} {f(y + h)}C{f(x + r - k)} {f(y + h)} {f(x)} {f(y + h - r + k)} {f(x)} {f(y + h - r)}'
            f'L{f(x)} {f(y + r)}C{f(x)} {f(y + r - k)} {f(x + r - k)} {f(y)} {f(x + r)} {f(y)}Z')

def elements(js):
    # The module is a JS array of [tag, {attrs}] pairs; its attribute objects are plain JSON once keys are quoted.
    body = js[js.index('['):js.rindex('];') + 1]
    body = re.sub(r'(\{|,)\s*([A-Za-z][A-Za-z0-9]*)\s*:', r'\1"\2":', body)
    return json.loads(body)

def to_svg(js):
    paths = []
    for tag, a in elements(js):
        fa = lambda k: float(a.get(k, 0))
        if tag == 'path': d = convert_path(a['d'])
        elif tag == 'circle': d = ellipse_path(fa('cx'), fa('cy'), fa('r'), fa('r'))
        elif tag == 'ellipse': d = ellipse_path(fa('cx'), fa('cy'), fa('rx'), fa('ry'))
        elif tag == 'rect': d = rect_path(fa('x'), fa('y'), fa('width'), fa('height'), float(a.get('rx', a.get('ry', 0))))
        elif tag == 'line': d = f"M{f(fa('x1'))} {f(fa('y1'))}L{f(fa('x2'))} {f(fa('y2'))}"
        elif tag in ('polyline', 'polygon'):
            pts = [float(v) for v in re.findall(NUM, a['points'])]
            d = 'M' + 'L'.join(f'{f(pts[j])} {f(pts[j + 1])}' for j in range(0, len(pts), 2)) + ('Z' if tag == 'polygon' else '')
        else: raise ValueError(tag)
        op = f' opacity="{a["opacity"]}"' if 'opacity' in a else ''
        paths.append(f'<path d="{d}" stroke="white" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"{op}/>')
    return '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">\n' + '\n'.join(paths) + '\n</svg>\n'

if __name__ == '__main__':
    src, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    dst.mkdir(parents=True, exist_ok=True)
    for pair in sys.argv[3:]:
        name, icon = pair.split('=')
        (dst / f'{name}.svg').write_text(to_svg((src / f'{icon}.js').read_text()))
        print('wrote', name, 'from', icon)
