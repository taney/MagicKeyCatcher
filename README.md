# MagicKeyCatcher

Native SwiftUI Disneyland Magic Key reservation availability monitor and quick-booker for iPhone and iPhone Duo.

**Version 2.0.9** fixes the signed-in availability check, which failed on every poll because Disney's `get-client-token` endpoint rejects the `POST` the app sent (HTTP 405), so no client token was attached and the availability API answered HTTP 401. The Watch screen now shows the exact failure reason and time, adds **Check Now**, makes pull-to-refresh run a check, confirms **Watch Today**, opens the Disney session from **Session active**, and adds **Clear Cookies & Reset Session** on Passes and in Settings. **Version 2.0.8** counts each signed-in Magic Key pass once and reports Disney availability authentication failures with the HTTP status and endpoint instead of the raw `NSURLErrorDomain error -1013` text. **Version 2.0.7 (build 21)** rebuilt availability around your signed-in Magic Key party. The Calendar tab loads public Magic Key calendar availability when it opens, when you change months, and when you tap refresh, so you can see which dates are Available, Sold Out, or Blocked Out. Settings includes Disneyland-inspired themes, with **Castle Night** as the default in place of the old orange, brown, and yellow accents. v2.0.6 fixed the lag in v2.0.5, where a hidden 1.5-second page-scan loop kept re-storing unchanged passes and rewriting app state every second or two even though the refresh interval was set to 60 seconds. The timer loop is gone, unchanged pass captures are ignored, and polling waits for the configured refresh interval. Watch, Passes, and the poller share one Disney session state, and watch dates stay on the calendar until midnight Pacific Time. The Disney Account / Passes browser stays open until you close it, and pass sync reads visible Create Your Party text, shadow roots, frames, and reservation API responses. A date is **Verified Available** only when every selected pass can book the chosen park. The public blockout calendar is optional preview data and is always labeled **Public Calendar (Unverified)**. v2.0.5 also adds a single-line status monitor on the Watch screen and a **Verbose Log** in Settings so you can see what each check did.

MagicKeyCatcher is unofficial and is not affiliated with The Walt Disney Company.

## Why pass-first availability

Disney’s public Magic Key calendar (`/passes/blockout-dates/api/get-availability/`) can show a date as open even when the signed-in reservation flow later crosses that date out for your party. v1-style public polling therefore produced false positives.

v2 keeps a persistent Disney session in `WKWebView` (`WKWebsiteDataStore.default()`), pointed at:

`https://disneyland.disney.go.com/entry-reservation/add/select-party`

After you sign in once, the app:

1. Detects linked Magic Key passes (`visualId` / SKU) and lets you toggle which passes to check. **Select All** is the default.
2. Queries Disney’s signed-in availability API with those pass identifiers:
   - `POST https://cme-dlr.wdprapps.disney.com/availability/api/v3/availabilities` with `products: [{ sku, quantity }]` and `visualIds`
   - `GET` v2 fallback if v3 is unavailable
3. Intersects calendars across the selected party. Disneyland Park (`DLR_DP`), Disney California Adventure (`DLR_CA`), or Either must be open for **every** selected pass.
4. Fires a local notification only when a watched date flips to **Verified Available**.

If you are signed out or the Disney session expires, the home screen shows **Sign In Required for Verified Pass Availability**. You can still preview the public calendar, but it is badged unverified and never treated as a booking alert.

## Features

- **Watch Today** for same-day drop hunting, plus a multi-date watchlist with park preference
- Configurable polling (30s / 60s / 2m / 5m) with jitter, foreground refresh, and `BGAppRefreshTask`
- Quick Book opens the signed-in reservation page and can auto-select your passes and jump to the target date
- Adaptive two-pane layout on the unfolded iPhone Duo display, full-bleed edge-to-edge chrome, and System / Light / Dark appearance
- Optional self-hosted companion watcher URL in Settings (empty by default)
- **Check Now and pull-to-refresh (v2.0.9):** tap **Check Now**, pull down on the Watch screen, tap the status line, or use the toolbar refresh button to run an availability check immediately. The check ignores the polling interval, waits for any check already running, and restarts the countdown. The status card shows the last check time and outcome (Verified, Signed-in check failed, Sign-in required, or No passes synced), and the status line no longer says Verified when the signed-in check failed.
- **Failure banner (v2.0.9):** when the signed-in check fails, a banner shows the exact HTTP status, endpoint, and time of the last attempt, with **Check Now** and either **Clear Session & Sign In** (authentication failures) or **Open Disney Session**. The banner disappears after a successful check or a session reset.
- **Watch Today feedback (v2.0.9):** tapping **Watch Today** adds today's Pacific date and shows a confirmation under the button, or says today is already on the watchlist, then checks immediately.
- **Disney session (v2.0.9):** **Session active** and **Open Disney Session / Re-sign In** on Passes (and **Open Disney Session** in Settings) open the Disney session page so you can inspect it or sign in again. **Clear Cookies & Reset Session** on Passes and in Settings asks for confirmation, then deletes Disney cookies and WebKit website data, forgets synced passes and the last error, reloads the hidden session page, and opens a fresh Disney sign-in. Your watchlist is kept.
- **Status monitor:** a single line on the Watch screen shows the current check, last check time, countdown to the next poll, and whether results are Verified or Public Calendar fallback
- **Verbose Log** in Settings → Diagnostics & Activity Log, with a Verbose logging toggle plus **Copy Log** and **Clear Log**; cookies, tokens, and passwords are redacted
- Watch, Passes, and the background poller share one Disney session state, so saved passes keep the session marked active
- Watch dates stay on the list until midnight Pacific Time instead of disappearing when UTC rolls to the next day
- **Calendar availability (v2.0.7):** the Calendar tab loads the public Magic Key calendar on open, on month change, and on refresh. It fetches several months at once and caches them for your pass type, so changing months reuses the cached data and there is no polling loop. Each day is marked **Available** (with DL, DCA, or Both), **Sold Out**, **Blocked Out** (struck through), **Past**, or **Not Checked**, with a legend and a retry banner if the calendar cannot be loaded. Public calendar colors stay unverified until a signed-in pass check confirms the date
- **Disneyland-inspired themes (v2.0.7):** Settings → Appearance offers **Castle Night** (default, replacing the orange/brown/yellow accents), **Fantasyland**, **Tomorrowland**, **Haunted Mansion**, and **Main Street Classic**; the choice is saved on the device
- **Lag fix (v2.0.6):** no repeating 1.5-second pass scan; duplicate pass captures no longer rewrite state or spam `Pass scan stored` lines in the Verbose Log; activity log saves are debounced and written off the main thread; the Verbose Log uses a lazy list so it stays responsive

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

GitHub Actions builds an unsigned IPA named `MagicKeyCatcher-v<version>-b<build>-unsigned.ipa` and attaches that `.ipa` directly to the release (no zip wrapper).

Latest build: [MagicKeyCatcher v2.0.7 (build 21)](https://github.com/taney/MagicKeyCatcher/releases/tag/v2.0.7-b21) — [MagicKeyCatcher-v2.0.7-b21-unsigned.ipa](https://github.com/taney/MagicKeyCatcher/releases/download/v2.0.7-b21/MagicKeyCatcher-v2.0.7-b21-unsigned.ipa) (4,129,475 bytes)

1. Download the `.ipa` from the latest GitHub Release.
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
- 4-pass intersection
- public-open vs signed-in sold-out false positives
- watchlist date and park matching
- settings persistence
- Disney browser presentation staying open across navigation, capture, and refresh
- offline sheet-presentation invariants with no live WebKit or network calls
- Create Your Party HTML and party API pass extraction
- signed-in cookie detection that does not depend on finding passes
- shared signed-in session state across Passes and Watch
- Pacific Time same-day watchlist pruning
- status monitor text and activity log redaction with ring-buffer limit
- duplicate pass captures leaving stored passes unchanged and poll scheduling that respects the refresh interval
- Calendar day states (Available by park filter, Sold Out, Blocked Out, Past) and the Castle Night default theme with saved theme selection

```bash
xcodebuild -scheme MagicKeyCatcher -destination 'platform=iOS Simulator,name=iPhone 16' test
```

## Privacy

Disney credentials stay in the on-device WebKit cookie store. Pass identifiers are stored locally so the watchlist can be checked later. Do not commit personal pass IDs, cookies, or private watcher URLs.

## Changelog

- **v2.0.9:** Fixed verified availability failing on every check: the app requested Disney's client token with `POST`, which Disney answers with HTTP 405, so requests went out without a bearer token and the availability API returned HTTP 401. The client token is now requested with `GET`, and if a stored signed-in cookie token is rejected the check retries once with a fresh client token. The status line no longer reports Verified when the signed-in check failed. Added a failure banner with the exact reason and time, **Check Now**, pull-to-refresh that runs a check, confirmation text for **Watch Today**, and a fix so **Session active** opens the Disney session page by presenting it from the on-screen view controller and retrying if UIKit drops it. Added **Clear Cookies & Reset Session** on Passes and in Settings. Pass deduplication from v2.0.8 is unchanged.
- **v2.0.8:** Each Magic Key pass is counted once when the reservation API returns a product slug (`imagine-key-pass`) and the visible party text returns the display name (`Imagine Key Pass`) for the same pass, including passes already stored as duplicates. Verified Pass Availability runs inside the signed-in Disney web view with the session credentials and a client token, retries once after refreshing the hidden reservation page, and sends the signed-in Disney cookie on the URLSession fallback. A rejected check now names HTTP 401/403, the endpoint, and authentication required instead of `NSURLErrorDomain error -1013`. `Session active · loginPage false` only means the reservation page is not the login form; it does not mean the availability API accepted the session. The public calendar fallback repeats that same verified-check error on the poll-end line.
- **v2.0.7 (build 21):** Calendar tab loads public Magic Key calendar availability on open, month change, and refresh (cached per pass type, no polling loop) and marks each day Available, Sold Out, Blocked Out, Past, or Not Checked, with a retry banner on load failure; Disneyland-inspired theme picker in Settings with Castle Night as the default in place of orange/brown/yellow, plus Fantasyland, Tomorrowland, Haunted Mansion, and Main Street Classic.
- **v2.0.6 (build 20):** Fixes the v2.0.5 lag. Removed the 1.5-second DOM pass-scan loop and its mutation observer; unchanged pass captures and sign-in status no longer republish state or log `Pass scan stored` every second or two; scheduled polls are skipped until the configured refresh interval (for example 60 seconds) has elapsed; activity log persistence is debounced and moved to a background queue; the Verbose Log screen renders with a lazy list.
- **v2.0.5 (build 19):** Watch, Passes, and the poller share one Disney session state; watch dates stay until midnight Pacific Time; single-line status monitor on the Watch screen; Verbose Log in Settings with redaction; bearer tokens are fully redacted in the log.
- **v2.0.4 (build 17):** Pass capture scans frames and shadow roots and tolerates the `Age 3+` line; **Scan Page Now** in the Disney sheet; empty scans no longer mark the session expired.
- **v2.0.3 (build 14):** Reads Create Your Party shadow-DOM rows and reservation API responses; Detect Passes shows loading and a result.
- **v2.0.2 (build 11):** Disney Account / Passes sheet stays open until you close it.
