# Siri commands

Three lead commands by voice, on iPhone, iPad and Mac. They also appear in the Shortcuts app.
Siri is on the car's screen in CarPlay, so they are meant to work there too. That still has to be tried in a car.

| Say | What happens |
|---|---|
| "Hey Siri, who's waiting for me in Workstation CRM" | Says who is waiting for an answer, and how much else there is to do. |
| "Hey Siri, set a call reminder in Workstation CRM" | Asks who and when, reads it back, saves after a yes. |
| "Hey Siri, add a note in Workstation CRM" | Asks who and what, reads it back, saves after a yes. |

- Apple needs the app's name in the phrase, and a phrase can't hold a free name or time. That is why Siri asks for
  them. "Remind me to call Norris" on its own goes to Apple's Reminders.
- **"Workstation CRM hasn't added support for that with Siri"** means one of two things. Either the app's Siri switch is
  off: open Settings › Siri in the app, tap the Shortcuts button, tap the app under Apps, then ⓘ, and turn Siri on.
  Siri may also offer it when a phrase is said with the app open. Or the words weren't one of the phrases in
  `WorkstationShortcuts`: Siri takes only those. iOS gives an app no way to read or turn on that switch.
- **Who can use it:** Settings › Siri. Never, when the device is unlocked (the default), or even when it's locked
  (for driving). It goes back to the default at sign-out.
- **What it may do** is what the person's role allows: the same server routes as the Leads screens. No AI is used.
  Emails, prices and contracts are left out on purpose.
- Daybook has no leads, so it has no Siri commands.

Code: `WSLCRM/Features/Siri`. `SiriLeads` makes the calls and names the workspace itself, because Siri can start the
app in the background before a workspace is opened. Every command must use `SiriSession.environment`'s API client:
a second client would refresh the sign-in separately and sign the person out. Tests: `WSLCRMTests/SiriCommandsTests.swift`.

## Checking on a real device

Unit tests can't talk to Siri. Before a release, on an iPhone:

1. On a phone that never had the app: a phrase before and after turning on the app's Siri switch.
2. Each phrase, then a name that two leads share, a name nobody has, and "no" at the read-back (nothing is saved).
3. With the iPhone locked: refused by default, answered with "Even when it's locked".
4. With the app force-closed, and signed out.
5. In a car, or Xcode's CarPlay Simulator, with the iPhone locked.
