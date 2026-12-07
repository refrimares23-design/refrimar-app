# Montaje del video de capacitación: toma la grabación limpia de la caja (cuadros + registro de tiempos) y agrega,
# en edición, el enfoque guiado: capa oscura con el elemento iluminado, zoom suave, cursor animado con clic,
# etiquetas "Paso N", presentación de cada paso, subtítulos sincronizados con la voz, portada y cierre.
import bisect, json, math, os, subprocess, sys
import numpy as np, cv2
from PIL import Image, ImageDraw, ImageFont, ImageFilter

AQUI = os.path.dirname(os.path.abspath(__file__))
SAL = os.path.join(AQUI, 'salida')
REPO = os.path.abspath(os.path.join(AQUI, '..', '..', '..'))
W, H, FPS = 1920, 1080, 30
SW, SH = 1366.0, 768.0                     # pantalla de la caja (px CSS)
NAVY, AZUL, NAR = (10, 37, 64), (0, 170, 255), (255, 90, 31)
PRUEBA = '--prueba' in sys.argv            # render corto y rápido para revisar

reg = json.load(open(os.path.join(SAL, 'registro.json')))
voz = json.load(open(os.path.join(SAL, 'voz.json')))
esc = {e['id']: e for e in json.load(open(os.path.join(AQUI, 'escenas.json'), encoding='utf-8'))['escenas']}
cuadros = [json.loads(l) for l in open(os.path.join(SAL, 'cuadros.jsonl')) if l.strip()]
cuadros.sort(key=lambda c: c['t'])
TS = [c['t'] for c in cuadros]
T0 = reg['escenas'][0]['t0']
FIN = reg['escenas'][-1]['t1'] - T0 + 0.4
if PRUEBA: FIN = min(FIN, float(os.environ.get('SEGUNDOS', '70')))
NFR = int(FIN * FPS)

# ---------------- Fuentes (las de la app, convertidas a TTF) ----------------
FD = os.path.join(SAL, 'fuentes'); os.makedirs(FD, exist_ok=True)
def fuente(nombre, tam):
    ttf = os.path.join(FD, nombre + '.ttf')
    if not os.path.exists(ttf):
        from fontTools.ttLib import TTFont
        f = TTFont(os.path.join(REPO, nombre + '.woff2')); f.flavor = None; f.save(ttf)
    return ImageFont.truetype(ttf, tam)
P8 = lambda t: fuente('poppins-latin-800-normal', t)
P7 = lambda t: fuente('poppins-latin-700-normal', t)
P6 = lambda t: fuente('poppins-latin-600-normal', t)
I5 = lambda t: fuente('inter-latin-500-normal', t)
I6 = lambda t: fuente('inter-latin-600-normal', t)

def suave(x):  # easing suave (cúbico de entrada y salida)
    x = min(1.0, max(0.0, x)); return x * x * (3 - 2 * x) if x < 1 else 1.0
def ease(x):
    x = min(1.0, max(0.0, x)); return 4 * x ** 3 if x < .5 else 1 - (-2 * x + 2) ** 3 / 2

def rgba_a_cv(im):  # PIL RGBA -> (bgr float, alpha float)
    a = np.asarray(im).astype(np.float32) / 255.0
    return a[..., 2::-1].copy() * 255.0, a[..., 3:4].copy()

def pegar(base, capa, x, y, alfa=1.0):
    """Mezcla una capa (bgr, a) en base (uint8) en (x, y) con opacidad extra."""
    if alfa <= 0.003: return
    bgr, a = capa; h, w = a.shape[:2]
    x, y = int(round(x)), int(round(y))
    x0, y0, x1, y1 = max(0, x), max(0, y), min(W, x + w), min(H, y + h)
    if x1 <= x0 or y1 <= y0: return
    sb = bgr[y0 - y:y1 - y, x0 - x:x1 - x]; sa = a[y0 - y:y1 - y, x0 - x:x1 - x] * alfa
    roi = base[y0:y1, x0:x1].astype(np.float32)
    base[y0:y1, x0:x1] = (roi * (1 - sa) + sb * sa).astype(np.uint8)

def escalar(capa, f):
    bgr, a = capa; h, w = a.shape[:2]
    nw, nh = max(1, int(w * f)), max(1, int(h * f))
    return cv2.resize(bgr, (nw, nh), interpolation=cv2.INTER_AREA), cv2.resize(a, (nw, nh), interpolation=cv2.INTER_AREA)[..., None]

def caja_redonda(d, xy, r, **kw): d.rounded_rectangle(xy, r, **kw)

# ---------------- Piezas gráficas ----------------
def pastilla_paso(paso):
    num, nombre = paso.replace('Paso ', '').split(' · ', 1)
    fk, f2 = P7(26), P6(30)
    etq = 'PASO ' + num; kw = int(fk.getlength(etq)) + 32
    tw = int(f2.getlength(nombre)); w = 10 + kw + 16 + tw + 28; h = 62
    im = Image.new('RGBA', (w + 20, h + 20), (0, 0, 0, 0))
    sombra = Image.new('RGBA', im.size, (0, 0, 0, 0)); ImageDraw.Draw(sombra).rounded_rectangle((10, 14, 10 + w, 14 + h), 31, fill=(0, 0, 0, 70))
    im = Image.alpha_composite(im, sombra.filter(ImageFilter.GaussianBlur(6))); d = ImageDraw.Draw(im)
    d.rounded_rectangle((10, 10, 10 + w, 10 + h), 31, fill=NAVY + (240,))
    d.rounded_rectangle((18, 18, 18 + kw, 64), 23, fill=NAR + (255,))
    d.text((18 + kw // 2, 41), etq, font=fk, fill='white', anchor='mm')
    d.text((18 + kw + 16, 41), nombre, font=f2, fill='white', anchor='lm')
    return rgba_a_cv(im)

def tarjeta_capitulo(paso):
    num, nombre = paso.replace('Paso ', '').split(' · ', 1)
    fk, ft = P7(30), P8(76)
    w = max(720, int(ft.getlength(nombre)) + 140); h = 250
    im = Image.new('RGBA', (w + 60, h + 60), (0, 0, 0, 0))
    sh = Image.new('RGBA', im.size, (0, 0, 0, 0)); ImageDraw.Draw(sh).rounded_rectangle((30, 40, 30 + w, 40 + h), 36, fill=(0, 0, 0, 110))
    im = Image.alpha_composite(im, sh.filter(ImageFilter.GaussianBlur(16))); d = ImageDraw.Draw(im)
    d.rounded_rectangle((30, 30, 30 + w, 30 + h), 36, fill=NAVY + (248,))
    d.rounded_rectangle((30 + w // 2 - 90, 30 + 52, 30 + w // 2 + 90, 30 + 100), 24, fill=AZUL + (255,))
    d.text((30 + w // 2, 30 + 76), 'PASO ' + num, font=fk, fill=NAVY, anchor='mm')
    d.text((30 + w // 2, 30 + 170), nombre, font=ft, fill='white', anchor='mm')
    return rgba_a_cv(im)

def partir_lineas(texto, f, maxw):
    pal, lineas, act = texto.split(), [], ''
    for p in pal:
        prueba = (act + ' ' + p).strip()
        if f.getlength(prueba) <= maxw: act = prueba
        else: lineas.append(act); act = p
    if act: lineas.append(act)
    return lineas

def subtitulo(texto):
    f = I6(38); lineas = partir_lineas(texto, f, 1460)
    lh = 52; w = int(max(f.getlength(l) for l in lineas)) + 64; h = lh * len(lineas) + 34
    im = Image.new('RGBA', (w, h), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    d.rounded_rectangle((0, 0, w - 1, h - 1), 22, fill=(8, 20, 36, 222))
    for i, l in enumerate(lineas):
        d.text((w // 2, 17 + lh * i + lh // 2), l, font=f, fill=(255, 255, 255), anchor='mm')
    return rgba_a_cv(im)

def cursor_img():
    s = 2; im = Image.new('RGBA', (40 * s, 48 * s), (0, 0, 0, 0))
    pts = [(4, 3), (4, 33), (12, 26), (17, 38), (22, 36), (17, 24), (28, 24)]
    sh = Image.new('RGBA', im.size, (0, 0, 0, 0)); ImageDraw.Draw(sh).polygon([((x + 2) * s, (y + 3) * s) for x, y in pts], fill=(0, 0, 0, 110))
    im = Image.alpha_composite(im, sh.filter(ImageFilter.GaussianBlur(3 * s))); d = ImageDraw.Draw(im)
    d.polygon([(x * s, y * s) for x, y in pts], fill=(255, 255, 255, 255), outline=(15, 23, 42, 255))
    d.line([(x * s, y * s) for x, y in pts + [pts[0]]], fill=(15, 23, 42, 255), width=2 * s, joint='curve')
    im = im.resize((40, 48), Image.LANCZOS)
    return rgba_a_cv(im)

def fondo_marca():
    im = Image.new('RGB', (W, H), NAVY); px = np.zeros((H, W, 3), np.float32)
    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    g = np.exp(-(((xx - 1500) / 760) ** 2 + ((yy - 180) / 520) ** 2))
    base = np.array(NAVY, np.float32); luz = np.array((0, 120, 200), np.float32)
    px = base[None, None, :] * (1 - g[..., None] * 0.55) + luz[None, None, :] * g[..., None] * 0.55
    return Image.fromarray(px.clip(0, 255).astype(np.uint8)).convert('RGBA')

def logo(alto):
    lg = Image.open(os.path.join(REPO, 'logo-refrimar-blanco.png')).convert('RGBA')
    return lg.resize((int(lg.width * alto / lg.height), alto), Image.LANCZOS)

def capas_portada():
    capas = []
    fondo = fondo_marca(); capas.append((rgba_a_cv(fondo), 0, 0, 0.0))
    l = Image.new('RGBA', (W, H), (0, 0, 0, 0)); l.alpha_composite(logo(64), (130, 110)); capas.append((rgba_a_cv(l), 0, 0, 0.2))
    k = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(k); fk = P7(26)
    tw = int(fk.getlength('CAPACITACIÓN · PUNTO DE VENTA')); d.rounded_rectangle((130, 330, 130 + tw + 44, 380), 25, fill=AZUL + (255,))
    d.text((152, 355), 'CAPACITACIÓN · PUNTO DE VENTA', font=fk, fill=NAVY, anchor='lm'); capas.append((rgba_a_cv(k), 0, 0, 0.45))
    t = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(t)
    d.text((126, 400), 'Cómo usar la caja', font=P8(112), fill='white')
    d.text((130, 548), 'Refrimar App · Guía paso a paso para cajeras', font=I5(42), fill=(207, 227, 242)); capas.append((rgba_a_cv(t), 0, 0, 0.7))
    pasos = ['Entrar', 'Abrir turno', 'Vender', 'Cobrar', 'Facturar', 'Cerrar turno']
    x = 130
    for i, p in enumerate(pasos):
        c = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(c); f = P6(30)
        w = int(f.getlength(p)) + 96
        d.rounded_rectangle((x, 720, x + w, 790), 35, fill=(255, 255, 255, 26), outline=(255, 255, 255, 60), width=2)
        d.ellipse((x + 12, 732, x + 58, 778), fill=NAR + (255,)); d.text((x + 35, 755), str(i + 1), font=P7(26), fill='white', anchor='mm')
        d.text((x + 70, 755), p, font=f, fill='white', anchor='lm')
        capas.append((rgba_a_cv(c), 0, 0, 1.0 + i * 0.18)); x += w + 18
    n = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(n)
    fn = I5(26); txt = 'Demostración en la caja de prácticas · datos ficticios'
    d.text((W - 130 - fn.getlength(txt), 138), txt, font=fn, fill=(159, 183, 202)); capas.append((rgba_a_cv(n), 0, 0, 2.2))
    return capas

def capas_cierre():
    capas = [(rgba_a_cv(fondo_marca()), 0, 0, 0.0)]
    l = Image.new('RGBA', (W, H), (0, 0, 0, 0)); l.alpha_composite(logo(56), (130, 110)); capas.append((rgba_a_cv(l), 0, 0, 0.2))
    t = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(t)
    d.text((126, 300), '¡Lista para tu primer día!', font=P8(96), fill='white')
    d.text((130, 432), 'Ten la hoja rápida junto a la caja.', font=I5(42), fill=(207, 227, 242)); capas.append((rgba_a_cv(t), 0, 0, 0.4))
    reglas = [('Lee el aviso completo', 'antes de tocar otra cosa'), ('No repitas una venta', 'revisa primero en Facturas'), ('Llama al encargado', 'si tienes dudas o algo falla')]
    for i, (a, b) in enumerate(reglas):
        c = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(c); x = 130 + i * 560
        d.rounded_rectangle((x, 560, x + 520, 760), 28, fill=(255, 255, 255, 22), outline=(255, 255, 255, 55), width=2)
        d.ellipse((x + 30, 590, x + 86, 646), fill=NAR + (255,)); d.text((x + 58, 618), str(i + 1), font=P7(30), fill='white', anchor='mm')
        d.text((x + 30, 668), a, font=P7(36), fill='white'); d.text((x + 30, 716), b, font=I5(28), fill=(207, 227, 242))
        capas.append((rgba_a_cv(c), 0, 0, 1.0 + i * 0.35))
    return capas

def dibujar_capas(capas, t):
    out = np.zeros((H, W, 3), np.uint8)
    for (cap, x, y, t0) in capas:
        a = suave((t - t0) / 0.6)
        if a <= 0: continue
        if t0 == 0.0: out[:] = cap[0].astype(np.uint8); continue
        dy = (1 - a) * 18
        pegar(out, cap, x, y + dy, a)
    return out

# ---------------- Línea de tiempo (todo en segundos desde el inicio del video) ----------------
def rel(t): return None if t is None else t - T0
FULL = (0.0, 0.0, SW)  # cámara: (x, y, ancho) en px CSS; alto = ancho * 9/16 aprox.
def cam_h(w): return w * SH / SW
def cam_zoom(f):
    m = 150
    w = max(f['w'] + 2 * m, (f['h'] + 2 * 110) * SW / SH, SW / 1.55)
    if w >= SW * 0.9: return FULL
    w = min(w, SW); h = cam_h(w)
    cx, cy = f['x'] + f['w'] / 2, f['y'] + f['h'] / 2
    x = min(max(0, cx - w / 2), SW - w); y = min(max(0, cy - h / 2), SH - h)
    return (x, y, w)

class Anim:
    """Valor que se mueve suavemente hacia el último objetivo dado (orden cronológico)."""
    def __init__(self, v): self.ini = v; self.fin = v; self.t0 = -1e9; self.d = 1.0; self.ev = []
    def a(self, t, v, d): self.ev.append((t, v, d))
    def preparar(self): self.ev.sort(key=lambda e: e[0]); self.i = 0
    def val(self, t):
        while self.i < len(self.ev) and self.ev[self.i][0] <= t:
            tt, v, d = self.ev[self.i]; self.ini = self._en(tt); self.fin = v; self.t0 = tt; self.d = d; self.i += 1
        return self._en(t)
    def _en(self, t):
        k = ease((t - self.t0) / self.d) if self.d > 0 else 1.0
        if isinstance(self.fin, tuple): return tuple(a + (b - a) * k for a, b in zip(self.ini, self.fin))
        return self.ini + (self.fin - self.ini) * k

camara, foco, foco_a = Anim(FULL), Anim((SW / 2 - 50, SH / 2 - 30, 100.0, 60.0)), Anim(0.0)
cursor, cursor_a = Anim((SW * 0.62, SH * 0.72)), Anim(0.0)
clics, capitulos, pasos, subs, tarjetas = [], [], [], [], []
for e in reg['escenas']:
    t0, t1 = rel(e['t0']), rel(e['t1']); ini = rel(e.get('tvoz', e['t0'])) - 0.5
    if e.get('tarjeta'): tarjetas.append((e['tarjeta'], t0, t1))
    if e.get('paso') and (not pasos or pasos[-1][1] != e['paso']): pasos.append((t0 if not e.get('tcap') else rel(e['tcap']) + 1.2, e['paso']))
    if e.get('tcap'): capitulos.append((rel(e['tcap']), e['paso']))
    f = e.get('foco')
    if f:
        p = 10; fr = (f['x'] - p, f['y'] - p, f['w'] + 2 * p, f['h'] + 2 * p)
        foco.a(ini, fr, 0.6 if foco_a.ev and foco_a.ev[-1][1] > 0 else 0.0)
        foco_a.a(ini, 1.0, 0.55)
        camara.a(ini, cam_zoom(f) if e.get('zoom', True) else FULL, 1.0)
    else:
        foco_a.a(ini, 0.0, 0.5); camara.a(ini, FULL, 1.0)
    for c in e.get('clics', []):
        tc = rel(c['t']); clics.append((tc, c['x'], c['y']))
        cursor_a.a(tc - 0.95, 1.0, 0.3); cursor.a(tc - 0.8, (c['x'], c['y']), 0.68)
    if e.get('clics'):
        cursor_a.a(t1 - 0.35, 0.0, 0.3)
    if e.get('tvolver'):
        tv = rel(e['tvolver']); camara.a(tv, FULL, 1.0); foco_a.a(tv, 0.0, 0.6)
    # Subtítulos: frases con el tiempo real de cada palabra
    v = voz[e['id']]; tv0 = rel(e['tvoz']) if e.get('tvoz') else None
    if tv0 is None: continue
    pal = v['palabras'] or [{'t': 0, 'd': v['dur'], 'w': e['texto']}]
    texto = esc[e['id']]['texto']
    trozos, act = [], []
    for w0 in pal:
        act.append(w0)
        txt = ' '.join(x['w'] for x in act)
        if (txt.endswith(('.', '?', '!', ':', '…')) and len(txt) > 25) or len(txt) > 78: trozos.append(act); act = []
    if act: trozos.append(act)
    # el texto de la escena (con su puntuación) se reparte en los trozos por número de palabras
    palabras_txt = texto.split(); k = 0
    for i, tr in enumerate(trozos):
        n = len(tr); frase = ' '.join(palabras_txt[k:k + n]) if len(palabras_txt) >= k + n else ' '.join(x['w'] for x in tr); k += n
        a = tv0 + tr[0]['t']; b = tv0 + tr[-1]['t'] + tr[-1]['d'] + 0.35
        if i + 1 < len(trozos): b = min(b, tv0 + trozos[i + 1][0]['t'])
        subs.append([a, b, frase, None])
    if k < len(palabras_txt) and subs: subs[-1][2] += ' ' + ' '.join(palabras_txt[k:])
for an in (camara, foco, foco_a, cursor, cursor_a): an.preparar()

# ---------------- Recursos pre-dibujados ----------------
print('preparando gráficos…', flush=True)
CUR = cursor_img()
PAST = {p: pastilla_paso(p) for _, p in pasos}
CAPS = {p: tarjeta_capitulo(p) for _, p in capitulos}
for s in subs: s[3] = subtitulo(s[2])
PORTADA, CIERRE = capas_portada(), capas_cierre()

cache = {'i': -1, 'img': None}
def cuadro(t):
    i = max(0, bisect.bisect_right(TS, T0 + t) - 1)
    if i != cache['i']:
        cache['img'] = cv2.imread(os.path.join(SAL, 'cuadros', cuadros[i]['f']), cv2.IMREAD_COLOR); cache['i'] = i
    return cache['img']

def con_camara(src, cam):
    sx = src.shape[1] / SW
    x, y, w = cam; h = cam_h(w)
    x0, y0 = int(round(x * sx)), int(round(y * sx)); x1, y1 = int(round((x + w) * sx)), int(round((y + h) * sx))
    x1, y1 = min(src.shape[1], max(x0 + 2, x1)), min(src.shape[0], max(y0 + 2, y1))
    rec = src[y0:y1, x0:x1]
    inter = cv2.INTER_AREA if rec.shape[1] > W else cv2.INTER_CUBIC
    return cv2.resize(rec, (W, H), interpolation=inter)

def a_pantalla(cam, x, y):
    cx, cy, cw = cam; k = W / cw
    return (x - cx) * k, (y - cy) * k, k

def redondeado(img, x0, y0, x1, y1, r, color, grosor):
    x0, y0, x1, y1, r = int(x0), int(y0), int(x1), int(y1), int(max(2, min(r, (x1 - x0) / 2, (y1 - y0) / 2)))
    lt = cv2.LINE_AA
    cv2.line(img, (x0 + r, y0), (x1 - r, y0), color, grosor, lt); cv2.line(img, (x0 + r, y1), (x1 - r, y1), color, grosor, lt)
    cv2.line(img, (x0, y0 + r), (x0, y1 - r), color, grosor, lt); cv2.line(img, (x1, y0 + r), (x1, y1 - r), color, grosor, lt)
    cv2.ellipse(img, (x0 + r, y0 + r), (r, r), 180, 0, 90, color, grosor, lt); cv2.ellipse(img, (x1 - r, y0 + r), (r, r), 270, 0, 90, color, grosor, lt)
    cv2.ellipse(img, (x1 - r, y1 - r), (r, r), 0, 0, 90, color, grosor, lt); cv2.ellipse(img, (x0 + r, y1 - r), (r, r), 90, 0, 90, color, grosor, lt)

def foco_luz(img, cam, fr, alfa):
    if alfa < 0.01: return None
    x, y, k = a_pantalla(cam, fr[0], fr[1]); w, h = fr[2] * k, fr[3] * k
    x0, y0, x1, y1 = x, y, x + w, y + h
    q = 4; m = np.ones((H // q, W // q), np.float32); r = 16
    cv2.rectangle(m, (int((x0 + r) / q), int(y0 / q)), (int((x1 - r) / q), int(y1 / q)), 0, -1)
    cv2.rectangle(m, (int(x0 / q), int((y0 + r) / q)), (int(x1 / q), int((y1 - r) / q)), 0, -1)
    for cx, cy in ((x0 + r, y0 + r), (x1 - r, y0 + r), (x0 + r, y1 - r), (x1 - r, y1 - r)): cv2.circle(m, (int(cx / q), int(cy / q)), int(r / q), 0, -1)
    m = cv2.GaussianBlur(m, (5, 5), 0); m = cv2.resize(m, (W, H), interpolation=cv2.INTER_LINEAR)[..., None] * (0.64 * alfa)
    oscuro = np.array((38, 26, 16), np.float32)  # BGR gris azulado
    img[:] = (img.astype(np.float32) * (1 - m) + oscuro * m).astype(np.uint8)
    capa = img.copy()
    redondeado(capa, x0 - 5, y0 - 5, x1 + 5, y1 + 5, r + 5, (255, 190, 90), 7)   # brillo azul
    redondeado(capa, x0 - 1, y0 - 1, x1 + 1, y1 + 1, r + 1, (255, 255, 255), 3)
    cv2.addWeighted(capa, 0.9 * alfa, img, 1 - 0.9 * alfa, 0, img)
    return (x0, y0, x1, y1)

def dibujar_cursor(img, cam, t):
    a = cursor_a.val(t); pos = cursor.val(t)
    if a < 0.01: return
    x, y, k = a_pantalla(cam, pos[0], pos[1])
    for (tc, cx, cy) in clics:
        dt = t - tc
        if -0.45 <= dt < 0:   # pulso de atención antes del clic
            px, py, _ = a_pantalla(cam, cx, cy); fase = (dt + 0.45) / 0.45
            capa = img.copy(); cv2.circle(capa, (int(px), int(py)), int(30 - 10 * fase), (31, 90, 255), 3, cv2.LINE_AA)
            cv2.addWeighted(capa, 0.85 * a, img, 1 - 0.85 * a, 0, img)
        if 0 <= dt < 0.55:    # onda del clic
            px, py, _ = a_pantalla(cam, cx, cy); f = dt / 0.55
            capa = img.copy(); cv2.circle(capa, (int(px), int(py)), int(14 + 46 * ease(f)), (31, 90, 255), 4, cv2.LINE_AA)
            cv2.circle(capa, (int(px), int(py)), int(10 * (1 - f)) + 1, (31, 90, 255), -1, cv2.LINE_AA)
            cv2.addWeighted(capa, (1 - f) * 0.9 * a, img, 1 - (1 - f) * 0.9 * a, 0, img)
    hundido = any(0 <= t - tc < 0.15 for tc, _, _ in clics)
    c = escalar(CUR, 0.9) if hundido else CUR
    pegar(img, c, x - 4, y - 3, a)

def render(t):
    tar = next((x for x in tarjetas if x[1] - 0.01 <= t <= x[2] + 0.01), None)
    cam = camara.val(t); fr = foco.val(t); fa = foco_a.val(t)
    img = con_camara(cuadro(t), cam)
    rect = foco_luz(img, cam, fr, fa)
    dibujar_cursor(img, cam, t)
    # Portada y cierre
    if tar:
        kind, a0, b0 = tar
        capas = PORTADA if kind == 'intro' else CIERRE
        card = dibujar_capas(capas, t - a0 + (0.0 if kind == 'intro' else -0.2))
        if kind == 'intro': al = 1 - suave((t - (b0 - 0.8)) / 0.8)
        else: al = suave((t - a0) / 0.8)
        cv2.addWeighted(card, al, img, 1 - al, 0, img)
    # Pastilla del paso (arriba a la izquierda)
    act = None
    for tp, p in pasos:
        if tp <= t: act = (tp, p)
    if act:
        a = suave((t - act[0]) / 0.45)
        pegar(img, PAST[act[1]], 22 - (1 - a) * 24, 18, a)
    # Presentación del paso
    for tc, p in capitulos:
        dt = t - tc
        if 0 <= dt <= 1.75:
            a = suave(dt / 0.35) * (1 - suave((dt - 1.35) / 0.4))
            m = np.float32(0.38 * a); img[:] = (img.astype(np.float32) * (1 - m) + np.array((38, 26, 16), np.float32) * m).astype(np.uint8)
            c = escalar(CAPS[p], 0.94 + 0.06 * suave(dt / 0.5)); h, w = c[1].shape[:2]
            pegar(img, c, (W - w) / 2, (H - h) / 2 - 20, a)
    # Subtítulos (abajo; arriba si tapan lo que se explica)
    for a0, b0, _, cap in subs:
        if a0 - 0.15 <= t <= b0 + 0.15:
            al = suave((t - a0 + 0.15) / 0.2) * (1 - suave((t - b0) / 0.15)); h, w = cap[1].shape[:2]
            y = H - h - 46
            if rect and rect[3] > y - 10 and rect[1] < H - 30: y = 112
            pegar(img, cap, (W - w) / 2, y, al)
    # Entrada y salida a negro
    k = min(suave(t / 0.6), 1 - suave((t - (FIN - 0.9)) / 0.9))
    if k < 1: img[:] = (img.astype(np.float32) * k).astype(np.uint8)
    return img

# ---------------- Audio: voz + clics suaves + campana de cada paso ----------------
print('mezclando audio…', flush=True)
SR = 48000
pista = np.zeros(int((FIN + 1) * SR), np.float32)
def poner(x, t, vol=1.0):
    i = int(t * SR)
    if i < 0: x = x[-i:]; i = 0
    n = min(len(x), len(pista) - i)
    if n > 0: pista[i:i + n] += x[:n] * vol
for e in reg['escenas']:
    if not e.get('tvoz'): continue
    wav = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', os.path.join(SAL, 'voz', e['id'] + '.mp3'), '-f', 'f32le', '-ac', '1', '-ar', str(SR), '-'])
    poner(np.frombuffer(wav, np.float32), rel(e['tvoz']))
tt = np.arange(int(0.05 * SR)) / SR
clic = (np.random.RandomState(1).randn(len(tt)) * np.exp(-tt * 160) * 0.25 + np.sin(2 * np.pi * 2200 * tt) * np.exp(-tt * 90) * 0.12).astype(np.float32)
for tc, _, _ in clics: poner(clic, tc, 0.5)
tt = np.arange(int(0.9 * SR)) / SR
campana = ((np.sin(2 * np.pi * 880 * tt) + 0.5 * np.sin(2 * np.pi * 1320 * tt)) * np.exp(-tt * 5) * 0.05).astype(np.float32)
for tc, _ in capitulos: poner(campana, tc + 0.05)
pista = pista[:int(FIN * SR)]
pista = np.clip(pista, -1, 1)
wav_path = os.path.join(SAL, 'pista.f32'); pista.tofile(wav_path)

# ---------------- Video ----------------
salida = os.path.join(SAL, 'prueba.mp4' if PRUEBA else 'video.mp4')
print(f'renderizando {NFR} cuadros ({FIN:.1f} s)…', flush=True)
ff = subprocess.Popen(['ffmpeg', '-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'bgr24', '-s', f'{W}x{H}', '-r', str(FPS), '-i', '-',
                       '-f', 'f32le', '-ar', str(SR), '-ac', '1', '-i', wav_path,
                       '-c:v', 'libx264', '-preset', 'veryfast' if PRUEBA else 'medium', '-crf', '20', '-pix_fmt', 'yuv420p', '-tune', 'stillimage',
                       '-af', 'loudnorm=I=-16:TP=-1.5:LRA=11', '-c:a', 'aac', '-b:a', '192k', '-ac', '2', '-movflags', '+faststart', '-shortest', salida], stdin=subprocess.PIPE)
for n in range(NFR):
    ff.stdin.write(render(n / FPS).tobytes())
    if n % (FPS * 30) == 0: print(f'  {n / FPS:.0f} s', flush=True)
ff.stdin.close(); ff.wait()
print('listo', salida, os.path.getsize(salida) // 1024 // 1024, 'MB')
