# Daybook for iPhone and Android

Daybook is a white-label release of this app: the same code, with its own name, look, store listing and server
addresses, showing only bookkeeping, tax and the AI Accountant. This folder holds everything that is Daybook's own.

**This repository is public.** Keep server findings, saved API responses, credentials and customer data out of it.

Status: phase 1. See `android/README.md`, and `ios/README.md` once that lands.

## Layout

| Path | What goes in it |
|---|---|
| `ios/` | Its own XcodeGen project. It compiles the shared source in `../WSLCRM` and adds Daybook's config, icons and entitlements |
| `android/` | Its own Gradle project and code: the Workstation Android app has no tax or bookkeeping screens to share |

Workstation's project, bundle ID and releases stay as they are.

## How the white label works

1. **Brand.** The app already reads its name, mark, icon and colours from `BRAND_*` settings
   (`Config/Brand-Default.xcconfig`). Daybook gets its own `Brand-Daybook.xcconfig`: navy, gold and warm paper.
2. **Server addresses.** One per build: int, acc, production.
3. **Features.** A Daybook allowlist, applied on top of the server's menu, so a module that isn't listed can't be opened
   from the menu, search, a link or a notification.
4. **HMRC sign-in.** Uses Daybook's own return link instead of `wslcrm://hmrc`. The server must allow it first.

## What Daybook releases

| In | Module keys |
|---|---|
| Bookkeeping | `accounting`, `tax_bank_accounts`, `tax_statements`, `tax_transactions`, `tax_categories`, `tax_reports`, invoices |
| AI Accountant | `tax_agent`, `tax_agent_modes` |
| Payroll | `payroll`, `my_pay` |
| Tax | `tax`, `tax_my_income`, `tax_income_types`, `tax_hmrc`, `tax_file`, `tax_vat`, `tax_vat_clients`, `corporation_tax`, `tax_filing_requests` |

Everything else stays out: field service, shop, CRM, property, health, chat and the rest.

## Rules

- The server calculates, stores and files. The app never works out tax or calls HMRC.
- A person sends every submission. No AI mode, retry, notification or background job can.
- If the answer to a filing is lost, say it's unknown and check. Never send it again, and never say "nothing was filed".
- Native screens only, as in the main `CLAUDE.md`.

## Know before building

- The tax screens use shared parts from across the app (menu, workspace, shop, invoices), so Daybook starts by compiling
  all of the shared source and limiting what opens. Taking unused modules out of the build comes later.
- The Android app has no tax or bookkeeping screens yet. They are new work.
- Merging a change under `WSLCRM/`, `Config/` or `android/` to `main` uploads a Workstation test build. Changes only in this
  folder don't.
