# Daybook for iPhone

The shared app code in `../../WSLCRM`, built as Daybook: its own first screen, five tabs, colours, fonts and icon.

    brew install xcodegen
    xcodegen generate && open Daybook.xcodeproj

| Scheme / configuration | Server | App ID |
|---|---|---|
| Daybook, Debug | int | `uk.co.daybook.app.int` |
| Daybook-Staging | acc | `uk.co.daybook.app.acc` |
| Daybook, Release | published service | `uk.co.daybook.app` |

- **Name, addresses:** `Config/`. **Colours:** `Daybook/Brand/Palette.swift` and the asset catalogue.
- **What people can open:** `Daybook/App/DaybookTabs.swift`. Workstation's tabs, search and app launcher aren't used.
- **Demos:** `Daybook/Demos/`. Always `demo-api.daybook.co.uk`, in memory, apart from the person's own session.
  `DemoGuard` refuses anything that would change a demo before it leaves the phone.
- **Demo list:** https://daybook.co.uk/demos.json. The bundled copy has no password, so opening a demo needs a connection.
- **Tests:** `DemoTests` need nothing. `LiveDemosTests` and `DemoUITests` open the real demos; they skip if no password is
  available. To pass one: `TEST_RUNNER_DAYBOOK_DEMO_PASSWORD=… xcodebuild test …`.
