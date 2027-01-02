# Daybook for Android

Books, tax estimates and returns on Android, in Kotlin, Jetpack Compose and Material 3. This version reads and shows;
it can't change, approve or file anything.

**This repository is public.** No passwords, tokens, keys or real customer data here.

## Builds

Everything that names the app (name, colours, server addresses) is in [`daybook.properties`](daybook.properties).

| Build | App ID | Signs in to |
|---|---|---|
| `debug` | `uk.co.daybook.app.int` | int |
| `staging` | `uk.co.daybook.app.acc` | acc |
| `release` | `uk.co.daybook.app` | the published server |

The three install side by side. "Explore a demo" uses the published demo server in every build. `release` is unsigned:
the signing key belongs in CI.

## Build and test in Docker

No Android SDK needed on your computer. From this folder:

```bash
docker run --rm -u "$(id -u):$(id -g)" -e HOME=/h -e GRADLE_USER_HOME=/h/gradle -e ANDROID_USER_HOME=/h/.android \
  -v "$HOME/.cache/daybook-android:/h" -v "$PWD:/w" -w /w ghcr.io/cirruslabs/android-sdk:36 \
  ./gradlew --no-daemon testDebugUnitTest lintDebug assembleDebug
```

Create `~/.cache/daybook-android` first, or Docker makes it as root.

**Live check.** Set `DAYBOOK_DEMO_PASSWORD` (published on daybook.co.uk) and add `-e DAYBOOK_DEMO_PASSWORD`. `LiveDemosTest`
then opens all ten demos with the app's own code and checks each screen has data. It only reads. Without the variable it
is skipped. The demos are rebuilt every 30 minutes: a run that lands on a rebuild can fail, so run it again.

**A test demo list.** Debug builds take `-Pdaybook.demoList=http://10.0.2.2:8099/demos.json`, an address on the computer
running the emulator.

## How it fits together

| Folder | What's in it |
|---|---|
| `core/` | Money, dates, the session (sign-in, refresh, reads), encrypted storage, the app lock |
| `data/` | The server's answers, one method per read (`Books`), the open workspace (`Place`), demos |
| `ui/` | Theme, shared parts, and the screens |

- **Money** is `BigDecimal`, read from the raw JSON text and shown as sent. The app adds nothing up and works out no tax.
- **Two sessions.** A person's own sign-in is encrypted on the phone. An open demo is a separate `Session` held in memory.
  Opening or leaving a demo never touches the other one.
- **Reads only.** `Session.get` is the only way to reach business data. The only things posted are sign-in, the emailed code,
  refresh and sign-out.
- **Refresh.** One at a time, in the session's own scope, and never written back after signing out.
- **Lock.** After 5 minutes away, a person's own account needs a fingerprint, face or screen lock.
- **Screenshots** are blocked on sign-in and everywhere inside a workspace. The one exception is a demo in a debug build.
- **The strip at the top** is always shown in a demo. In a person's own account it says "Test" only when the server says it uses
  HMRC's test service.
- **Demo list.** Read from `daybook.co.uk/demos.json`. The copy in `assets/` has no password, so without a connection people
  can browse the demos but not open one. The server address always comes from the app, never from the list.
