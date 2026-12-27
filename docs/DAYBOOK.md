# Daybook edition

Daybook (daybook.co.uk) is this same app under another name: its own App Store app (`uk.co.daybook.app`), with the
same screens for tax returns, VAT returns, CRM, invoices, timesheets, and expenses (in Accounting). What a person
sees is still decided by their workspace's modules and their role.

| | Where |
|---|---|
| Name, app ID, icon, colours | `Config/Brand-Daybook.xcconfig` |
| Server | `Config/Daybook-Int.xcconfig` (testers), `Config/Daybook-Prod.xcconfig` (real accounts) |
| Only in Daybook: palette, fonts, demos, videos | `WSLCRM/Daybook` (left out of every other build) |
| Differences in shared code | `#if DAYBOOK` |

Run it with the **Daybook** scheme. Tests: `WSLCRMTests/DaybookTests`, `WSLCRMUITests/DaybookUITests` (both open the live demos).

## Demos and videos

- The demos are the ones on the website, read from `https://daybook.co.uk/demos.json`. They need no account, always
  use the demo server, and run in a session of their own. `DemoGuard` refuses on the phone anything that would change one.
  `demo-tours.json` says what to look at in each.
- `videos.json` lists the site's published videos. Those with a file play in the app; the rest open on YouTube. Update it
  when videos are added to the website.

## Release

`scripts/release-daybook.sh` builds, signs and, only with `UPLOAD=1`, uploads to TestFlight.

## Before anyone files a real return

Tester builds use HMRC's sandbox: nothing they file is real. Real filing needs all of these on the server:

1. HMRC's production approval for Income Tax and VAT (Making Tax Digital), naming the mobile app's connection
   method `MOBILE_APP_VIA_SERVER` too. See opsapi `docs/plans/VAT_PRODUCTION_CHECKLIST.md`.
2. The production HMRC credentials in Vault, `HMRC_ENVIRONMENT=production` and `VAT_FILING_ENABLED=true`.
3. A Release-Daybook-Prod build pointed at that server.
