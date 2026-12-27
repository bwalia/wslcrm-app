"""Drives Daybook on an Android phone or emulator through adb."""
import html, os, re, shlex, subprocess, time

ADB = shlex.split(os.environ.get('ADB', 'adb'))   # e.g. ADB="docker exec phone adb"
APP = os.environ.get('APP', 'uk.co.daybook.app.int')   # the debug build: the others block screen recording


def adb(*a,t=30,raw=False):
    r=subprocess.run([*ADB, *a],capture_output=True,timeout=t).stdout
    return r if raw else r.decode(errors='replace')
def sh(c,t=30): return adb('shell',c,t=t)
def nodes():
    for _ in range(4):
        x=sh('uiautomator dump /sdcard/u.xml >/dev/null 2>&1; cat /sdcard/u.xml')
        if '<node' in x: break
        time.sleep(.5)
    o=[]
    for m in re.finditer(r'<node [^>]*>',x):
        n=m.group(0); g=lambda k:html.unescape(re.search(rf' {k}="([^"]*)"',n).group(1))
        b=list(map(int,re.findall(r'\d+',g('bounds')))); t=(g('text') or g('content-desc')).replace('\n',' ')
        if t: o.append((t,b))
    return o
def texts(): return [t for t,_ in nodes()]
def find(s,exact=False,ns=None):
    for t,b in ns or nodes():
        if (t==s) if exact else (s.lower() in t.lower()): return b
def tapb(b): sh(f'input tap {(b[0]+b[2])//2} {(b[1]+b[3])//2}')
def swipe(d=700,ms=700): sh(f'input swipe 540 {1300 if d>0 else 600} 540 {1300-d if d>0 else 600-d} {ms}')
def tap(s,exact=False,tries=12,top=230,bottom=1590):
    for i in range(tries):
        b=find(s,exact)
        if b and top<(b[1]+b[3])/2<bottom: tapb(b); return True
        if b is None and i<2: time.sleep(1); continue
        swipe()
    raise SystemExit(f'not found: {s} | on screen: {texts()}')
def tab(s):
    for _ in range(6):
        b = [b for t, b in nodes() if t == s]
        if b: return tapb(b[-1])   # the tab bar is last on the screen
        time.sleep(1)
    raise SystemExit(f'no tab called {s} | on screen: {texts()}')
def wait(s,t=40):
    e=time.time()+t
    while time.time()<e:
        if find(s): return True
        time.sleep(.4)
    raise SystemExit(f'waited for: {s} | on screen: {texts()}')
def tidy_status_bar():
    demo = 'am broadcast -a com.android.systemui.demo -e command '
    sh('settings put global sysui_demo_allowed 1; ' + '; '.join(demo + c for c in (
        'enter', 'clock -e hhmm 0941', 'notifications -e visible false', 'battery -e level 100 -e plugged false', 'network -e wifi show -e level 4 -e fully true -e mobile hide')))
