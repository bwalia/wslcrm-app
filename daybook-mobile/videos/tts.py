"""The narrator: Kokoro, an open-source voice that runs on this computer. setup.sh fetches it."""
import hashlib, json, os, re, sys
import soundfile as sf
WORK = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'build', 'daybook-videos')
K = None
# How to say what the captions spell.
SPOKEN = [(r'\bHMRC\b', 'H M R C'), (r'\bAI\b', 'A I'), (r'\bVAT\b', 'V A T'), (r'\bUK\b', 'U K'), (r'daybook\.co\.uk', 'daybook dot co dot U K'),
          (r'Café', 'Caffay'), (r'\bB&Q\b', 'B and Q')]


def say(text):
    """Speak it (once: clips are kept) and return the sound file and how many seconds it lasts."""
    global K
    os.makedirs(f'{WORK}/voice', exist_ok=True)
    for a, b in SPOKEN: text = re.sub(a, b, text)
    f = f'{WORK}/voice/{hashlib.md5(text.encode()).hexdigest()[:12]}.wav'
    if not os.path.exists(f):
        from kokoro_onnx import Kokoro
        K = K or Kokoro(f'{WORK}/models/kokoro-v1.0.onnx', f'{WORK}/models/voices-v1.0.bin')
        audio, rate = K.create(text, voice='bf_emma', speed=1.0, lang='en-gb'); sf.write(f, audio, rate)
    return f, sf.info(f).duration


if __name__ == '__main__':   # python3 tts.py <scenes.json>: the same script, with how long each scene's words last
    script = json.load(open(sys.argv[1]))
    for scene in script['scenes']: scene['seconds'] = round(say(scene['say'])[1], 2)
    print(json.dumps(script))
