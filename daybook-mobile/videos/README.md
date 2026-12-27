# Daybook app videos

Short vertical videos of Daybook on a phone, one for each demo at daybook.co.uk/demos: a plumber, an electrician, a landlord,
a driver, a rider, a cleaner, a hairdresser, a practice, a payroll bureau and company clients.

Both phones follow the same script in `scenes/`: what is said, the caption, and what to tap on each app. Words that are
true of only one app are marked `only`. Filming opens the public read-only demos, so it needs no password, changes
nothing, and everything on screen is fictional.

| | Command | Needs |
|---|---|---|
| iPhone | `./record-iphone.sh` | A Mac with Xcode, XcodeGen and Python 3.10 or later |
| Android | `./make-android.sh` | `adb`, with the debug build of Daybook on an emulator or phone (the others block screen recording) |

Add names to film only some: `./record-iphone.sh plumbers landlords`. Videos, captions, covers and transcripts go to
`build/daybook-videos/`, which isn't in git.

- **Change the words:** edit `make_scenes.py`, run it, then film again. If only words changed, `compose.py` alone will do.
- **The voice** is Kokoro (British English, runs on your computer). `setup.sh` fetches it the first time.
- **What we may say:** never "HMRC approved" or "recognised", and never that something is filed when it isn't. A person
  checks and signs. Quote only figures the demo shows, and check them again if the demo data changes.
- `WSLCRMUITests/DaybookVideoUITests.swift` does the tapping on iPhone. It is skipped in normal test runs.
