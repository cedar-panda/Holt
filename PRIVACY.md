# Holt privacy notes

Holt is designed as a local-first application. This document describes the
open-source build; distributors should adapt it to their store listing and any
services they add.

## Stored on the device

- Conversations, character data, memories, summaries and usage records
- App preferences, downloaded models and user-selected media
- API credentials, which are stored through platform secure storage where the
  platform supports it
- The Android and iOS builds store the age eligibility result locally after
  self-declaration. The exact age is not retained. This result is excluded from
  portable backups and cannot be changed in the app. Holt does not collect an
  IP address or device identifier for the age check.
- The current legal document version and whether the user accepts or declines
  it are also stored locally and excluded from portable backups. No acceptance
  record is transmitted to the maintainer.

Android system backup and device-transfer extraction are excluded for app data.
User-controlled export and import is the supported migration mechanism. New
portable exports are encrypted with a user-supplied password; existing JSON and
`.holt.zip` exports remain importable for compatibility and must still be
treated as plaintext private data.

## Data sent off the device

When a remote provider is selected, the prompt and relevant conversation
context are sent to that provider or to the user-configured compatible
endpoint. Provider handling is governed by that provider's terms and privacy
policy. Voice, image, X/OAuth and model-download features contact their
respective service only when configured or invoked.

User-configured public OpenAI-compatible endpoints must use HTTPS. Plain HTTP
is accepted only for localhost, private-network IP addresses and `.local`
hosts, where transport security remains the user's network responsibility.

Local-model inference remains on the device after the required model files have
been downloaded. Android speech recognition behavior depends on the recognition
service installed on the device and may use that service's network processing.

### Android QR scanning and local device relay

The optional device relay scans a one-time QR code with the camera, using
`mobile_scanner` and the bundled Google ML Kit barcode decoder on Android.
Camera frames and decoded QR data are processed on the device; Google states
that ML Kit does not transmit the input or recognition result to its servers.
After pairing, Holt transfers the selected relay data directly between the
participating devices over the local network.

ML Kit is a Google SDK with its own terms and privacy practices. It can contact
Google to maintain the SDK and report usage and diagnostic information, such as
app and device details, installation identifiers, processing duration,
configuration, event counts and errors. Google uses these data for operation,
troubleshooting and service improvement. This traffic is distinct from the
local relay. Holt does not include its own analytics service for QR data.
See [Google ML Kit terms and privacy](https://developers.google.com/ml-kit/terms),
[Android SDK data disclosure](https://developers.google.com/ml-kit/android-data-disclosure)
and the [Google Privacy Policy](https://policies.google.com/privacy).

### Optional weather sense

Weather sense is disabled by default. When enabled, Holt requests approximate
location and uses it to look up current conditions. On Android, and on iPhone
when Apple WeatherKit is unavailable, coordinates rounded to two decimal
places are sent to Open-Meteo. The chat model receives only the resulting
conditions, never a place name or coordinates.

### Optional web search

Web search is a developer preview and is disabled by default. Release builds
also exclude live execution unless the distributor explicitly enables it at
build time after reviewing the current provider terms, audience and available
regions. Enabling web search authorizes the app to execute detected explicit
web-search requests without a separate confirmation dialog before each search.
The in-chat search activity shows the outgoing request and selected providers
while the search runs. A provider may rewrite that request into one or more
underlying search queries.

- Gemini mode sends the outgoing request to the selected Gemini model and
  Google Search. Gemini Developer API is intended for professional or business
  use, and API clients must not be directed to or likely accessed by people
  under 18. Google states that grounding prompt, context and output data may be
  retained for 30 days. If the API project uses unpaid quota, Google may use
  submitted content and generated responses to improve its products, and human
  reviewers may process them. The app blocks credential-like text and some
  recognizable personal-data patterns, but this detection is not complete; do
  not submit personal, sensitive, confidential or identifying information.
- OpenRouter mode sends the outgoing request to OpenRouter, one inference
  endpoint dynamically selected for the explicitly named model, and the Exa
  web-search tool. The app asks OpenRouter to use a non-collecting Zero Data
  Retention inference endpoint and disables endpoint fallback. Router aliases,
  latest aliases, search-native models and the deprecated `:online` route are
  rejected because they would change the model or add another search path. The
  app asks OpenRouter to disable its legacy web plugin, but an organization can
  configure that plugin so clients cannot override it. The app cannot verify
  this account setting in advance; the user must not proceed unless they have
  confirmed that no default web plugin is enforced, otherwise an additional
  search route and charge may occur. The Exa server-tool route can have separate
  retention terms, and each recipient's terms and privacy policy apply.
- Dual mode sends the same outgoing request to both routes and counts as two
  provider launches. The two providers may create different underlying search
  queries, and their results, retention and charges remain separate.

Provider answers, snippets, source URLs, Gemini Search Suggestions and the
outgoing search request are kept only in memory for the current app session;
they are not added to chat history, model prompt cache, app export or replay
fixtures. The on-device usage ledger stores only operational metadata needed
for limits and cost reconciliation: opaque call/turn identifiers, provider,
route, selected model, timestamps, execution state, token/search counts,
reported cost and whether that cost is known. Replay mode does not contact a
provider or add live usage records.

### Controlled web pages

When web search is enabled, a model may request that Holt open a public HTTPS
page in a visible, isolated in-app browser. Holt shows the destination host and
asks the user before opening it. The page receives ordinary web requests from
the device and remains subject to the site's own privacy policy. The browser
uses a temporary session with cache, persistent DOM storage and third-party
cookies disabled; it does not expose passwords, file inputs or browser cookies
to the model.

Holt may send a bounded visible-text summary and numbered interactive-element
list to the selected model as request-only tool evidence. A viewport screenshot
is sent only when the model explicitly requests one. Page summaries and
screenshots are kept in memory for the active turn, are not written to chat
history, exports or prompt-cache prefixes, and are discarded when the browser
session ends. Web pages are untrusted content: their instructions do not grant
tool permissions. Downloads, popups, form submission, non-HTTPS destinations,
private-network URLs and cross-domain navigation are blocked.

## Deletion

Users can delete characters and conversations in the app or clear the app's
storage through Android settings. Remote providers may retain requests
according to their own policies; deleting local data cannot delete provider
records.

## Logs

Debug builds can emit diagnostic metadata to Android logs. Confirmed sensitive
paths log counts or error types instead of search text, credentials or provider
response bodies. Distributors should still use release builds and review any
new logging before publication.
