"""Film one use case in Daybook for Android.   python3 record_android.py <scenes.json> <folder>"""
import json, os, subprocess, sys, time
import imageio_ffmpeg
import phone as P
from tts import say
spec, out = sys.argv[1:3]; video = json.load(open(spec)); os.makedirs(out, exist_ok=True)
scenes = [s for s in video['scenes'] if s.get('only', 'android') == 'android']
for s in scenes: say(s['say'])   # before filming: speaking takes the whole computer
drops = []
_nodes = P.nodes
def nodes():   # reading the screen takes seconds; the film skips them
    a = time.time(); r = _nodes(); drops.append((a, time.time())); return r
P.nodes = nodes
def go(a):
    k, v = next(iter(a.items()))
    if k == 'tap': P.tap(v); time.sleep(1.1)
    elif k == 'tapexact': P.tap(v, True); time.sleep(1.1)
    elif k == 'tapnth': n = [b for t, b in P.nodes() if v[0].lower() in t.lower()]; P.tapb(n[v[1]]); time.sleep(1.1)
    elif k == 'find':
        for _ in range(14):
            b = P.find(v)
            if b and 300 < b[1] < 1500: break
            P.swipe(500, 600)
        else: raise SystemExit(f'not found: {v}')
    elif k == 'tab': P.tab(v); time.sleep(1.1)
    elif k == 'wait': P.wait(v)
    elif k == 'scroll':
        for _ in range(abs(v)): P.swipe(620 if v > 0 else -620, 900); time.sleep(.9)
    elif k == 'sleep': time.sleep(v)
    elif k == 'back': P.sh('input keyevent 4'); time.sleep(1.1)
    else: raise SystemExit(f'unknown action {k}')
P.tidy_status_bar()
P.sh(f'am force-stop {P.APP}; am start -n {P.APP}/uk.co.daybook.app.MainActivity'); P.wait('Explore a demo')
for a in video.get('android_before', [{'tap': 'Explore a demo'}, {'sleep': 1.5}]): go(a)
# Time zero is when the phone creates the file, on the phone's clock, moved to this computer's.
P.sh('rm -f /sdcard/v.mp4'); t = time.time(); d = float(P.sh('date +%s.%N')); skew = (t + time.time()) / 2 - d
rec = subprocess.Popen(P.ADB + ['shell', 'screenrecord --bit-rate 12000000 --time-limit 180 /sdcard/v.mp4 & while [ ! -s /sdcard/v.mp4 ]; do sleep 0.02; done; date +%s.%N; wait'], stdout=subprocess.PIPE, text=True)
T0 = float(rec.stdout.readline()) + skew; time.sleep(1)
marks = []
try:
    for s in scenes:
        hold = say(s['say'])[1] + .5; a = time.time(); n = len(drops)
        for act in s.get('android', []): go(act)
        lost = sum(y - x for x, y in drops[n:]); time.sleep(max(.8, hold - (time.time() - a - lost)))
        b = time.time(); keep, c = [], a
        for x, y in drops[n:]:
            if x > c: keep.append([c, x])
            c = y
        marks.append({'keep': keep + [[c, b]]})
finally:
    P.sh('pkill -INT screenrecord'); rec.wait(20); end = time.time(); time.sleep(1)
open(f'{out}/phone.mp4', 'wb').write(P.adb('exec-out', 'cat', '/sdcard/v.mp4', t=60, raw=True))
# The recorder writes a picture only when the screen changes. Even it out, and hold the last one to the end.
subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-y', '-loglevel', 'error', '-i', f'{out}/phone.mp4', '-vf', 'fps=30,tpad=stop_mode=clone:stop_duration=60', '-t', f'{end - T0:.2f}', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '16', f'{out}/raw.mp4'], check=True)
tiny = subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), '-loglevel', 'error', '-ss', str((end - T0) * .7), '-i', f'{out}/raw.mp4', '-frames:v', '1', '-vf', 'crop=iw:ih*0.7,scale=8:8', '-f', 'rawvideo', '-pix_fmt', 'gray', '-'], capture_output=True).stdout
if sum(tiny) < 40 * 64: raise SystemExit('The film is black. Only the debug build allows recording, and only in a demo.')
json.dump([{'keep': [[round(x - T0, 3), round(y - T0, 3)] for x, y in m['keep']]} for m in marks], open(f'{out}/marks.json', 'w'))
print('filmed', video['slug'], len(marks), 'scenes')
