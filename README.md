# MagicKeyCatcher

Native SwiftUI Disneyland Magic Key reservation availability monitor and quick-booker for iPhone and iPhone Duo.

**Version 2.1.9** signs out for real on Clear Cookies & Reset Session, keeps Quick Book closed after Done, and hides Book on a date the party cannot reserve. **Version 2.1.8** finishes the Disney session wipe before any poll can run, opens the Disney login page after reset, and shows each calendar park filter once. **Version 2.1.7** makes Clear Cookies & Reset Session wipe the Disney data store and open a fresh sign-in, and builds the IPA with the iOS 27.1 SDK. **Version 2.1.6** keeps Clear Cookies & Reset Session from quitting the app, leaves the Create Your Party page up after it renders, and keeps one watch per date with the parks that are actually available. **Version 2.1.5** marks a date Verified only after a successful per-park Disney response, keeps the Disneyland filter labeled DL, and stops Quick Book from crashing the Disney page. **Version 2.1.4** makes the single-park calendar agree with Either and lets Book select the Imagine Key party and jump to the watched date. **Version 2.1.3** makes Clear Cookies & Reset Session sign out of Disney and keeps the sign-in page alive on a second reset. **Version 2.1.2** restores the native iPhone Duo full-screen layout and keeps the Disney sign-in page alive across repeated session resets. **Version 2.1.1** stops the Quick Book page from reloading in a loop, selects the chosen passes after the party page settles, and keeps the watchlist when the Disney sheet closes. **Version 2.1.0** keeps a Disney reset signed out, checks the selected party together, restores the last verified result after relaunch, and stops hung polls. **Version 2.0.9** fixed the signed-in availability check, which failed on every poll because Disney's `get-client-token` endpoint rejects the `POST` the app sent (HTTP 405). The client token is still requested with `GET`. **Version 2.0.8** counts each signed-in Magic Key pass once. **Version 2.0.7 (build 21)** rebuilt availability around the signed-in Magic Key party and added the Calendar tab and Disneyland-inspired themes.

MagicKeyCatcher is unofficial and is not affiliated with The Walt Disney Company.

## Screenshots

These images use mock data only. They do not show real guest names, pass numbers, or account details.

| Watch | Passes after reset |
| --- | --- |
| ![Watch screen with a verified mock date](docs/screenshots/watch-verified.png) | ![Passes screen after a session reset](docs/screenshots/passes-signed-out.png) |

| Calendar | Settings |
| --- | --- |
| ![Calendar with mock January dates](docs/screenshots/calendar-party.png) | ![Settings with version 2.1.0](docs/screenshots/settings-reset.png) |

## Why pass-first availability

Disney’s public Magic Key calendar (`/passes/blockout-dates/api/get-availability/`) can show a date as open even when the signed-in reservation flow later crosses that date out for your party. v1-style public polling therefore produced false positives.

v2 keeps a persistent Disney session in `WKWebView` (`WKWebsiteDataStore.default()`), pointed at:

`https://disneyland.disney.go.com/entry-reservation/add/select-party`

After you sign in once, the app:

1. Detects linked Magic Key passes (`visualId` / SKU) and lets you toggle which passes to check. **Select All** is the default. Deselecting every pass does **not** silently check the whole party.
2. Queries Disney’s signed-in availability API once for the whole selected party:
   - `POST https://cme-dlr.wdprapps.disney.com/availability/api/v3/availabilities` with `products: [{ sku, quantity }]` and every selected `visualId`
   - `GET` v2 fallback if v3 is unavailable
3. A date is open only when that party can book it together. **Either Park** requires one common park for every selected pass.
4. Fires a local notification only when a watched date flips to **Verified Available**.

If you are signed out or Disney rejects the availability request with HTTP 401, the home screen shows **Sign In Required for Verified Pass Availability** or **Session expired**. You can still preview the public calendar, but it is badged unverified and never treated as a booking alert.

## Features

- **Watch Today** for same-day drop hunting, plus a multi-date watchlist with park preference
- Configurable polling (30s / 60s / 2m / 5m) with jitter, foreground refresh, and `BGAppRefreshTask`
- Quick Book opens the signed-in reservation page and selects only the passes you checked
- Adaptive two-pane layout on the unfolded iPhone Duo display, full-bleed edge-to-edge chrome, and System / Light / Dark appearance
- Optional self-hosted companion watcher URL in Settings (empty by default)
- **Party-together checks (v2.1.0):** availability is requested for the selected party in one reservation, not one pass at a time. Changing the selection invalidates the previous result.
- **Session reset (v2.1.0):** **Clear Cookies & Reset Session** cancels in-flight checks, destroys the old Disney web views, wipes cookies and website data, stays signed out, and opens a fresh Disney sign-in. The watchlist and pass selection are kept for when the same passes return.
- **Last result on relaunch (v2.1.0):** Watch restores the last verified or unverified result with its time. While a check is running the row shows progress. If a later check fails, the last verified result stays visible and is marked stale.
- **Timeouts (v2.1.0):** document loads, Disney page scripts, network calls, and the whole check have timeouts. Only one foreground poll loop runs at a time.
- **Accurate session state (v2.1.0):** **Session active** is not shown after Disney returns HTTP 401. The Verbose Log records a redacted diagnostic with endpoint, status, token source, app version, and date. Tokens, cookies, and passwords are never written.
- **Check Now and pull-to-refresh:** tap **Check Now**, pull down on the Watch screen, tap the status line, or use the toolbar refresh button to run an availability check immediately.
- **Failure banner:** when the signed-in check fails, a banner shows the exact HTTP status, endpoint, and time of the last attempt.
- **Calendar availability:** the Calendar tab loads the public Magic Key calendar for the signed-in pass type, caches it, and reloads if the pass type changes while a fetch is already running.
- **Disneyland-inspired themes:** Settings → Appearance offers **Castle Night** (default), **Fantasyland**, **Tomorrowland**, **Haunted Mansion**, and **Main Street Classic**
- **Lag fix:** no repeating 1.5-second pass scan; duplicate pass captures no longer rewrite state

## Requirements

- iOS 17.0 or later
- Xcode 27.1 / `iphoneos27.1` SDK for native iPhone Duo full-screen layout
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)

## Build from source

```bash
brew install xcodegen
xcodegen generate
open MagicKeyCatcher.xcodeproj
```

Bundle ID: `co.taney.magickeycatcher`

The app uses no third-party Swift packages.

## Sideloading

GitHub Actions builds an unsigned IPA named `MagicKeyCatcher-v<version>-b<build>-unsigned.ipa` and uploads it as a workflow artifact. A GitHub Release is published only from a `v*` tag or from **Run workflow** with **Publish a GitHub Release** enabled.

1. Download the `.ipa` from the latest GitHub Release, or from the workflow artifact if a release has not been published yet.
2. Install it with AltStore, Sideloadly, or another IPA installer you already use.
3. Trust the developer certificate on the device if iOS asks.
4. Open **Passes**, sign in to Disney, then confirm the detected Magic Key party.

## First-run checklist

1. Open **Passes** and sign in on the Disneyland reservation page.
2. Tap **Detect Passes** and leave **Select All** on unless you want a subset.
3. Tap **Watch Today** or add dates on **Calendar**.
4. Allow notifications so verified openings can alert you.
5. When a watched date is **Verified Available**, tap **Book** to jump into the signed-in reservation flow.

## Companion watcher

Settings can point at an optional companion watcher you host yourself. Leave the field empty unless you run one. This repository does not include a default server address.

## Tests

Unit tests cover:

- v2 / v3 / public-calendar response parsing
- 4-pass intersection and Either Park requiring one common park
- public-open vs signed-in sold-out false positives
- watchlist date and park matching
- settings persistence
- Disney browser presentation staying open across navigation, capture, and refresh
- session reset staying signed out and restoring pass selection on the next sign-in
- stale checks discarded after reset, and an empty party never verified
- deselecting every pass skipping the availability request
- relaunch restoring the last verified result and time
- a failed check keeping the last verified result marked stale
- timeout helper, redacted availability diagnostics, and Quick Book selecting only chosen passes
- Create Your Party HTML and party API pass extraction
- signed-in cookie detection that does not depend on finding passes
- shared signed-in session state across Passes and Watch
- Pacific Time same-day watchlist pruning
- status monitor text and activity log redaction with ring-buffer limit
- Calendar day states and the Castle Night default theme

```bash
xcodebuild -scheme MagicKeyCatcher -destination 'platform=iOS Simulator,name=iPhone 16' test
```

## Privacy

Disney credentials stay in the on-device WebKit cookie store. Pass identifiers are stored locally so the watchlist can be checked later. Do not commit personal pass IDs, cookies, private watcher URLs, activity logs, or screen recordings.

## Changelog

- **v2.1.9:** Reset clears the signed-in session before any cookie read, stops polling until a new sign-in, and opens the Disney login page. Closing Quick Book cancels the pending jump so the sheet stays closed. Book is hidden when the result is stale or the date is blocked.
- **v2.1.8:** Reset blocks polls until the website-data wipe finishes, logs the cookie count after the wipe, and opens the Disney login page. The calendar park filter lists DL, DCA, and Either once.
- **v2.1.7:** Clear Cookies & Reset Session wipes the Disney web view data store and cookies, logs the cookie count before and after, and opens a fresh Disney sign-in. The IPA build requires Xcode 27 and the iOS 27.1 SDK.
- **v2.1.6:** Clear Cookies & Reset Session tears the Disney web views down before wiping the data store and relaunches the web stack without quitting the app. The party page scan is bounded, the Disney data store stays alive while a page is open, and a stopped page waits for Reload. Watching the same date again updates the existing watch, and an Either watch shows DL, DCA, or both.
- **v2.1.5:** Verified Available requires a successful signed-in availability response with per-park facilities. The in-page check runs on the Disney reservation origin with the signed-in token and Disney's availability query, and the log records path, status, error name, and response size. Disneyland and California Adventure each read their own stored result. Quick Book uses a bounded shadow-root walk. Settings can copy the debug log.
- **v2.1.4:** Calendar checks store verified results for Disneyland, California Adventure, and Either, so a day that is Both under Either is available in each single-park view. Quick Book searches shadow roots, waits for a slow party page, and retries once before asking you to select the passes.
- **v2.1.3:** Reset retires every Disney web view, wipes the default and current data stores, and opens a new identified store so the next page is the Disney sign-in. A content-process crash retries once before asking for Reload.
- **v2.1.2:** The scene manifest and launch screen let the iPhone Duo use the full display. Layout width includes the status-rail safe area, and backgrounds extend under that rail. Clear Cookies & Reset Session drops the old web views before wiping website data, then creates a fresh web view. A blank Disney page reloads after a content-process crash, and Reload forces a fresh load.
- **v2.1.1:** Quick Book no longer reloads the Disney reservation page in a loop. The sheet waits for Create Your Party to settle, ticks only the selected passes, and jumps to the watched date. If that jump cannot finish, the sheet stays on the party page and says so. Availability checks keep using the hidden Disney session page so they do not restart the visible booking flow. Watchlist dates stay after Done and after relaunch.
- **v2.1.0:** **Clear Cookies & Reset Session** now cancels in-flight work, recreates the Disney web views, stays signed out, and opens a fresh sign-in while keeping the watchlist and pass selection. A check that finishes after reset is discarded, and an empty party is never verified or alerted. Availability is requested for the selected party together; **Either Park** needs one common park; changing the selection invalidates old results; deselecting every pass does not check the whole party. Watch restores the last result and time after relaunch, shows progress while checking, and marks the last verified result stale if a later check fails. Checks time out instead of hanging, and duplicate poll loops are avoided. HTTP 401 no longer leaves **Session active** on screen. The Verbose Log records redacted diagnostics (endpoint, status, token source, app version, date). Public calendar polls use the signed-in pass type. Tapping **Done** in the Disney browser runs a check. Quick Book selects only the chosen passes. A failed check no longer clears alert history. Notification errors are written to the Verbose Log. The signed-in `GET` client-token path from v2.0.9 is unchanged. GitHub Releases are no longer published automatically on branch pushes.
- **v2.0.9:** Fixed verified availability failing on every check: the app requested Disney's client token with `POST`, which Disney answers with HTTP 405, so requests went out without a bearer token and the availability API returned HTTP 401. The client token is now requested with `GET`, and if a stored signed-in cookie token is rejected the check retries once with a fresh client token. The status line no longer reports Verified when the signed-in check failed. Added a failure banner with the exact reason and time, **Check Now**, pull-to-refresh that runs a check, confirmation text for **Watch Today**, and a fix so **Session active** opens the Disney session page by presenting it from the on-screen view controller and retrying if UIKit drops it. Added **Clear Cookies & Reset Session** on Passes and in Settings. Pass deduplication from v2.0.8 is unchanged.
- **v2.0.8:** Each Magic Key pass is counted once when the reservation API returns a product slug (`imagine-key-pass`) and the visible party text returns the display name (`Imagine Key Pass`) for the same pass, including passes already stored as duplicates. Verified Pass Availability runs inside the signed-in Disney web view with the session credentials and a client token, retries once after refreshing the hidden reservation page, and sends the signed-in Disney cookie on the URLSession fallback. A rejected check now names HTTP 401/403, the endpoint, and authentication required instead of `NSURLErrorDomain error -1013`. `Session active · loginPage false` only means the reservation page is not the login form; it does not mean the availability API accepted the session. The public calendar fallback repeats that same verified-check error on the poll-end line.
- **v2.0.7 (build 21):** Calendar tab loads public Magic Key calendar availability on open, month change, and refresh (cached per pass type, no polling loop) and marks each day Available, Sold Out, Blocked Out, Past, or Not Checked, with a retry banner on load failure; Disneyland-inspired theme picker in Settings with Castle Night as the default in place of orange/brown/yellow, plus Fantasyland, Tomorrowland, Haunted Mansion, and Main Street Classic.
- **v2.0.6 (build 20):** Fixes the v2.0.5 lag. Removed the 1.5-second DOM pass-scan loop and its mutation observer; unchanged pass captures and sign-in status no longer republish state or log `Pass scan stored` every second or two; scheduled polls are skipped until the configured refresh interval (for example 60 seconds) has elapsed; activity log persistence is debounced and moved to a background queue; the Verbose Log screen renders with a lazy list.
- **v2.0.5 (build 19):** Watch, Passes, and the poller share one Disney session state; watch dates stay until midnight Pacific Time; single-line status monitor on the Watch screen; Verbose Log in Settings with redaction; bearer tokens are fully redacted in the log.
- **v2.0.4 (build 17):** Pass capture scans frames and shadow roots and tolerates the `Age 3+` line; **Scan Page Now** in the Disney sheet; empty scans no longer mark the session expired.
- **v2.0.3 (build 14):** Reads Create Your Party shadow-DOM rows and reservation API responses; Detect Passes shows loading and a result.
- **v2.0.2 (build 11):** Disney Account / Passes sheet stays open until you close it.
