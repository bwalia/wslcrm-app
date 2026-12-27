"""Turn a phone recording into a finished 9:16 video with voice, captions and a cover picture.

  python3 compose.py <scenes.json> <recording folder> <out folder> [android|ios]

The recording folder holds raw.mp4 or raw.mov, and marks.json: [{"keep": [[1.2, 4.0], [6.5, 9.8]]}, ...], one entry a scene,
the stretches to keep, in seconds from the start of the recording. Run setup.sh first.
"""
import json, os, re, subprocess, sys
from PIL import Image, ImageDraw, ImageFont
from tts import say, WORK
import imageio_ffmpeg
FF = os.environ.get('FFMPEG') or imageio_ffmpeg.get_ffmpeg_exe()
W, H, PH, PY = 1080, 1920, 1300, 300
NAVY, GOLD, INK, SOFT, PAPER = (20, 33, 61), (212, 178, 106), (238, 241, 246), (179, 189, 206), (246, 244, 238)


OUTRO = {'android': 'Try this demo yourself at daybook.co.uk.', 'ios': 'Try this demo yourself at daybook.co.uk.'}


def font(kind, size):
    f = ImageFont.truetype(f'{WORK}/fonts/{kind}.ttf', size)
    if kind == 'Unbounded': f.set_variation_by_axes([700])
    return f


def lines(d, text, f, width):
    """Break text into as few lines as fit, then make them about as long as each other."""
    def fill(w):
        out = ['']
        for word in text.split():
            t = (out[-1] + ' ' + word).strip()
            if d.textlength(t, font=f) <= w: out[-1] = t
            else: out.append(word)
        return out
    best = fill(width)
    for w in range(width, 200, -20):
        t = fill(w)
        if len(t) > len(best) or any(d.textlength(l, font=f) > w for l in t): break
        best = t
    return best


def base():
    im = Image.new('RGBA', (W, H), NAVY + (255,)); d = ImageDraw.Draw(im)
    for y in range(47, H, 48): d.line([(0, y), (W, y)], fill=(33, 44, 64, 255))
    return im, d


def brand(d, x, y, s=1.0):
    w, h, t = int(44 * s), int(36 * s), max(3, int(4 * s))
    d.rounded_rectangle([x, y, x + w, y + h], 5, outline=GOLD, width=t); d.line([(x + w // 2, y), (x + w // 2, y + h)], fill=GOLD, width=t)
    d.text((x + w + 16 * s, y + h / 2), 'Daybook', font=font('Unbounded', int(34 * s)), fill=INK, anchor='lm')


def frame(video, caption, note, pw, path):
    """The picture that goes over the phone's screen: everything but a rounded hole."""
    im, d = base(); brand(d, 60, 56)
    f = font('Unbounded', 46); title = lines(d, video['title'], f, W - 120)
    assert len(title) <= 2, video['title']
    for i, l in enumerate(title): d.text((60, 122 + i * 60 + (30 if len(title) == 1 else 0)), l, font=f, fill=GOLD if i == len(title) - 1 else INK)
    x = (W - pw) // 2
    d.rounded_rectangle([x - 12, PY - 12, x + pw + 12, PY + PH + 12], 56, fill=(8, 13, 26), outline=GOLD, width=3)
    hole = Image.new('L', (W, H), 255); ImageDraw.Draw(hole).rounded_rectangle([x, PY, x + pw, PY + PH], 44, fill=0); im.putalpha(hole)
    d = ImageDraw.Draw(im); f = font('Poppins-SemiBold', 46); cl = lines(d, caption, f, W - 120)
    assert len(cl) <= 2, caption
    y = 1712 if len(cl) == 2 else 1740
    for i, l in enumerate(cl): d.text((W / 2, y + i * 60 - 30), l, font=f, fill=INK, anchor='mt')
    d.text((W / 2, 1880), note, font=font('Poppins-Medium', 26), fill=SOFT, anchor='mm')
    im.save(path)


def end_card(video, note, path):
    im, d = base(); brand(d, 80, 620, 1.3); f = font('Unbounded', 68); y = 730
    for part, col in ((video.get('closing', 'The AI sorts.'), INK), (video.get('end', 'You check. You sign.'), GOLD)):
        for l in lines(d, part, f, W - 160): d.text((80, y), l, font=f, fill=col); y += 86
    f = font('Unbounded', 48); w = d.textlength('daybook.co.uk', font=f); y += 60
    d.rounded_rectangle([80, y, 80 + w + 70, y + 104], 10, fill=PAPER); d.rectangle([80, y, 90, y + 104], fill=GOLD); d.text((120, y + 52), 'daybook.co.uk', font=f, fill=NAVY, anchor='lm')
    d.text((W / 2, 1880), note, font=font('Poppins-Medium', 26), fill=SOFT, anchor='mm'); im.save(path)


def run(*a):
    r = subprocess.run([FF, '-y', '-loglevel', 'error', *map(str, a)], capture_output=True, text=True)
    if r.returncode: sys.exit(r.stderr[-1500:])


def stamp(t): return f'{int(t // 3600):02d}:{int(t % 3600 // 60):02d}:{t % 60:06.3f}'


def main(spec, rec, out, platform):
    video = json.load(open(spec)); video['scenes'] = [s for s in video['scenes'] if s.get('only', platform) == platform]; marks = json.load(open(f'{rec}/marks.json')); raw = next(f for f in (f'{rec}/raw.mp4', f'{rec}/raw.mov') if os.path.exists(f))
    if raw.endswith('.mov'):   # the Simulator writes a picture only when the screen changes: even it out
        run('-i', raw, '-vf', 'fps=30,tpad=stop_mode=clone:stop_duration=30', '-an', '-c:v', 'libx264', '-preset', 'veryfast', '-crf', 16, f'{rec}/even.mp4'); raw = f'{rec}/even.mp4'
    m = re.search(r'Video:.*? (\d{3,4})x(\d{3,4})', subprocess.run([FF, '-i', raw], capture_output=True, text=True).stderr)
    pw = round(PH * int(m[1]) / int(m[2]) / 2) * 2; x = (W - pw) // 2
    note = f"Fictional demo data. {'Daybook for iPhone' if platform == 'ios' else 'Daybook for Android, in development'}."
    slug = f"{video['slug']}-on-{'iphone' if platform == 'ios' else 'android'}"; tmp = f'{rec}/parts'; os.makedirs(tmp, exist_ok=True); os.makedirs(out, exist_ok=True)
    clock, cues, parts, chapters = 0.0, [], [], []
    enc = ['-r', 30, '-c:v', 'libx264', '-preset', 'veryfast', '-crf', 21, '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-ar', 48000, '-ac', 2, '-b:a', '128k']
    for i, sc in enumerate(video['scenes'] + [None]):
        part = f'{tmp}/{i:02d}.mp4'
        if sc is None:
            text = (video.get('outro') or OUTRO[platform]); wav, vd = say(text); length = vd + 1.4
            end_card(video, note, f'{tmp}/end.png')
            run('-loop', 1, '-t', length, '-i', f'{tmp}/end.png', '-i', wav, '-filter_complex', '[1:a]adelay=300:all=1,apad[a]', '-map', '0:v', '-map', '[a]', '-t', length, *enc, part)
        else:
            text = sc['say']; wav, vd = say(text); length = vd + 0.7; keep = [k for k in marks[i]['keep'] if k[1] - k[0] > .05]; have = sum(b - a for a, b in keep)
            speed = min(4, max(1, have / length)); length = max(length, have / speed)   # a slow screen is sped up, never cut short
            frame(video, sc['caption'], note, pw, f'{tmp}/{i:02d}.png')
            t0 = keep[0][0]; pick = '+'.join(f'between(t,{a - t0:.3f},{b - t0:.3f})' for a, b in keep)
            run('-ss', t0, '-t', keep[-1][1] - t0, '-i', raw, '-loop', 1, '-i', f'{tmp}/{i:02d}.png', '-i', wav, '-filter_complex',
                f"[0:v]setpts=PTS-STARTPTS,fps=30,select='{pick}',setpts=N/30/TB/{speed:.4f},fps=30,scale={pw}:{PH}:flags=lanczos,tpad=stop_mode=clone:stop_duration=30,pad={W}:{H}:{x}:{PY}[p];[p][1:v]overlay=0:0:shortest=0,setsar=1[v];[2:a]adelay=200:all=1,apad[a]",
                '-map', '[v]', '-map', '[a]', '-t', f'{length:.3f}', *enc, part)
            if sc.get('chapter'): chapters.append({'t': f'{int(clock // 60)}:{int(clock % 60):02d}', 'title': sc['chapter']})
        # Captions: the spoken words, a sentence or so at a time, shared out by length.
        bits = re.split(r'(?<=[.?!:]) ', text); tot = sum(map(len, bits)); t = clock + 0.2
        for b in bits:
            e = t + vd * len(b) / tot; cues.append(f'{stamp(t)} --> {stamp(e)}\n{b}\n'); t = e
        parts.append(part); clock += length
    open(f'{tmp}/list.txt', 'w').write(''.join(f"file '{os.path.abspath(p)}'\n" for p in parts))
    run('-f', 'concat', '-safe', 0, '-i', f'{tmp}/list.txt', '-c:v', 'copy', '-c:a', 'aac', '-b:a', '128k', '-af', 'loudnorm=I=-16:TP=-1.5', '-ar', 48000, '-movflags', '+faststart', f'{out}/{slug}.mp4')
    open(f'{out}/{slug}.vtt', 'w').write('WEBVTT\n\n' + '\n'.join(cues))
    run('-ss', 2.0, '-i', parts[video.get('cover', 1)], '-frames:v', 1, '-q:v', 3, f'{out}/{slug}.jpg')
    json.dump({'slug': slug, 'title': video['title'], 'seconds': round(clock, 1), 'duration': f'{int(clock // 60)}:{int(clock % 60):02d}', 'chapters': chapters,
               'transcript': ' '.join([s['say'] for s in video['scenes']] + [(video.get('outro') or OUTRO[platform])])}, open(f'{out}/{slug}.json', 'w'), indent=1, ensure_ascii=False)
    print(slug, f'{clock:.1f}s')


if __name__ == '__main__': main(*sys.argv[1:4], sys.argv[4] if len(sys.argv) > 4 else 'android')
