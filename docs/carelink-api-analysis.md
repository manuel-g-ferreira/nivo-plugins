# Medtronic CareLink API (unofficial)

Reference implementation: [carelink-python-client](https://github.com/ondrej1024/carelink-python-client) (`carelink_client2.py`), which mirrors the CareLink Connect (Care Partner) Android app.

## Authentication

CareLink login is OAuth 2.0 (Auth0) behind a **captcha**, so it cannot be done headlessly. SSO config (`carelink_auth0_{us,ous}_sso_config_v1.json`) gives `client.{client_id, scope, redirect_uri, audience}`; the redirect URI is the custom scheme `com.medtronic.carepartner:/sso`.

Browser flow (what the plugin's `webLogin` field does):

1. Open `https://<sso host>/authorize?client_id=…&response_type=code&scope=…&redirect_uri=…&audience=…` (no PKCE, no state).
2. User logs in and solves the captcha; the server answers 302 to `com.medtronic.carepartner:/sso?code=…`.
3. User pastes that address; the plugin `POST <sso host>/oauth/token` with `grant_type=authorization_code`, `client_id`, `code`, `redirect_uri` → `access_token`, `refresh_token`.

Because the redirect is a custom scheme, desktop browsers cannot return it to Nivo; an embedded webview that intercepts the redirect would remove the paste step.

Alternative: run `carelink_carepartner_api_login.py` from carelink-python-client (drives Firefox, writes `logindata.json`) and paste its contents. Refresh tokens stay valid about a week after the last refresh. MFA is not supported.

## Flow

1. Decode the access-token JWT → `token_details.country`, `token_details.preferred_username`, `exp`.
2. `GET https://clcloud.minimed.eu/connect/carepartner/v13/discover/android/3.6` → pick the region for the country (`supportedCountries`), then the `CP` entry for that region: `baseUrlCareLink`, `baseUrlCumulus`, and the SSO config URL named by `UseSSOConfiguration`.
3. `GET <sso url>` → `server.{hostname,port,prefix}` + `system_endpoints.token_endpoint_path` = token URL.
4. `GET {baseUrlCareLink}/users/me` → `role` (`CARE_PARTNER`, `CARE_PARTNER_OUS`, or patient).
5. Care partners: `GET {baseUrlCareLink}/links/patients` → `[0].username` = `patientId`.
6. `POST {baseUrlCumulus}/display/message` with `{username, role: "carepartner", patientId}` or `{username, role: "patient"}` → `patientData`.
7. Refresh: `POST <token url>` form `refresh_token`, `client_id`, `grant_type=refresh_token` (+ `client_secret`, header `mag-identifier` when present). Refresh before expiry (<10 min left) or on 401/403. **Refresh tokens rotate.**

Headers: `Authorization: Bearer <access_token>`, `mag-identifier` (if present), Android `User-Agent`.

## Data

`patientData.lastSG` `{sg, timestamp, sensorState}`, `lastSGTrend` (`NONE`, `UP`, `UP_DOUBLE`, `UP_TRIPLE`, `DOWN`, `DOWN_DOUBLE`, `DOWN_TRIPLE`), and `sgs[]` (last 24 h, ~288 entries, `{sg, timestamp, sensorState}`; `sg` 0 = no value). Values are mg/dL. `timestamp` is **patient-local time without an offset** (e.g. `2026-11-16T00:05:01`, `clientTimeZoneName` "Western European Standard Time"); the plugin derives the UTC offset from `lastConduitDateTime` (local) vs `lastConduitUpdateServerDateTime` (epoch ms), rounded to 15 minutes.

## Nivo plugin mapping

| Protocol field | Source |
|----------------|--------|
| `authToken` | access token |
| `userId` | `preferred_username` |
| `sessionOptions.seed` | refresh token at sign-in (key for rotated tokens) |
| `sessionOptions.*` | `refreshToken`, `clientId`, `clientSecret`, `magIdentifier`, `tokenUrl`, `baseUrlCareLink`, `baseUrlCumulus`, `username`, `role`, `patientId` |

Rotated tokens are written to `~/.nivo-plugins/carelink-tokens.json` (mode 600) keyed by `seed`, because the host only persists the options returned by `authenticate`.

## Caveats

Verified against a live EU Care Partner account (read path, 2026-11-16). `lastSGTrend` was `NONE` there; other trend values follow community notes.
