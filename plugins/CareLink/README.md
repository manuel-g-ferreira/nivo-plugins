# Medtronic CareLink

Nivo CGM plugin for Medtronic CareLink (MiniMed 7xxG pumps) via the CareLink Connect / Care Partner API, following [carelink-python-client](https://github.com/ondrej1024/carelink-python-client).

## Sign in

CareLink requires a captcha, so sign-in happens in your browser:

1. In Nivo pick your **Region**, press **Open CareLink sign-in**, and log in with your Care Partner (or patient) account.
2. The browser ends on an address starting with `com.medtronic.carepartner:/sso?code=…`. Copy that address (Safari/Firefox keep it in the address bar; in Chrome copy the `Location` of the last redirect from DevTools → Network) and paste it into **Address after sign-in**.
3. Press Sign in. The plugin exchanges the one-time code for tokens.

Fallback: paste the contents of `logindata.json` (from carelink-python-client) into the optional field instead.

Tokens refresh automatically; if the refresh token lapses (about a week unused), sign in again. Rotated tokens are stored in `~/.nivo-plugins/carelink-tokens.json`.

## Build

```bash
dart run tool/glucose_plugin.dart build plugins/CareLink
```

Install `dist/carelink.nivo` via **Settings → Plugins**. API notes: `docs/carelink-api-analysis.md`.
