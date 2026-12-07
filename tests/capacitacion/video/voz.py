# Narración del video: una pista por escena con voz neural en español (edge-tts) y el momento de cada palabra
# (para los subtítulos). Con --simulado crea silencios del largo estimado (para probar sin internet).
import asyncio, json, os, subprocess, sys

AQUI = os.path.dirname(os.path.abspath(__file__))
SAL = os.path.join(AQUI, 'salida', 'voz')
os.makedirs(SAL, exist_ok=True)
datos = json.load(open(os.path.join(AQUI, 'escenas.json'), encoding='utf-8'))
VOZ, SIM = datos['voz'], '--simulado' in sys.argv

def duracion(f):
    return float(subprocess.check_output(['ffprobe', '-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', f]).decode().strip())

async def una(e):
    mp3 = os.path.join(SAL, e['id'] + '.mp3')
    palabras = []
    if SIM:
        d = max(1.2, len(e['texto']) / 14)
        subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i', 'anullsrc=r=24000:cl=mono', '-t', f'{d:.2f}', mp3], check=True)
        ws = e['texto'].split(); paso = d / max(1, len(ws))
        palabras = [{'t': i * paso, 'd': paso, 'w': w} for i, w in enumerate(ws)]
    else:
        import edge_tts
        for intento in range(4):
            try:
                palabras = []
                try: c = edge_tts.Communicate(e['texto'], VOZ, rate='+0%', boundary='WordBoundary')
                except TypeError: c = edge_tts.Communicate(e['texto'], VOZ, rate='+0%')
                with open(mp3, 'wb') as f:
                    async for ch in c.stream():
                        if ch['type'] == 'audio': f.write(ch['data'])
                        elif ch['type'] in ('WordBoundary', 'SentenceBoundary'):
                            palabras.append({'t': ch['offset'] / 1e7, 'd': ch['duration'] / 1e7, 'w': ch['text']})
                break
            except Exception as ex:
                print('reintento', e['id'], ex); await asyncio.sleep(3 + intento * 3)
        else:
            sys.exit('No se pudo generar la voz de ' + e['id'])
    return e['id'], {'dur': duracion(mp3), 'palabras': palabras}

async def main():
    out = {}
    for e in datos['escenas']:
        k, v = await una(e); out[k] = v; print(k, round(v['dur'], 2), 's')
    json.dump(out, open(os.path.join(AQUI, 'salida', 'voz.json'), 'w'), ensure_ascii=False)
    print('total', round(sum(v['dur'] for v in out.values()), 1), 's')

asyncio.run(main())
