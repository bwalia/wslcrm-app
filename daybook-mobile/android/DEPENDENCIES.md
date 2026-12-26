# Dependencies

Few, and each for a reason. No advertising, tracking or crash-reporting libraries.

| Library | Why |
|---|---|
| Jetpack Compose UI, Material 3 | The screens, with TalkBack, large text and dark mode built in |
| AndroidX Core, Activity | Edge-to-edge drawing and hosting Compose |
| AndroidX Lifecycle | Keeps an open workspace through rotation |
| AndroidX Navigation | Back button and screen history |
| AndroidX Biometric, Fragment | Fingerprint, face or screen lock. Biometric needs Fragment |
| OkHttp | HTTPS requests |
| kotlinx.serialization | Reads JSON, including the exact text of each amount |
| kotlinx.coroutines | Work off the main thread |
| JUnit, MockWebServer, coroutines-test | Tests only |

**Left out on purpose:** an icon library (nine icons are drawn in `ui/Icons.kt`), `security-crypto` (deprecated; the phone's
keystore is used directly), a dependency-injection framework, an image loader, and web fonts.
