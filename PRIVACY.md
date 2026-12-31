# Holt privacy notes

Holt is designed as a local-first application. This document describes the
open-source build; distributors should adapt it to their store listing and any
services they add.

## Stored on the device

- Conversations, character data, memories, summaries and usage records
- App preferences, downloaded models and user-selected media
- API credentials, which are stored through platform secure storage where the
  platform supports it
- The age eligibility result, after self-declaration. The exact age is not
  retained. The result is excluded from portable backups and cannot be changed
  in the app. Holt does not collect an IP address or device identifier for the
  age check.
- The current legal document version and whether the user accepts or declines
  it, also excluded from portable backups. No acceptance record is sent to the
  maintainer.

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

Some features send their own requests. Summaries, memory processing, image
descriptions and vector recall send the relevant conversation text or images to
the model selected for that purpose, which may belong to a different provider
from the chat model. On Android, the optional cache keep-alive feature, disabled
by default, resends the current window's prompt in the background for the
duration the user sets.

On Android, translating selected text hands that text to a translation app
installed on the device.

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
location and uses it to look up current conditions. On iPhone, the location is
sent to Apple WeatherKit first. On Android, and on iPhone when WeatherKit is
unavailable, coordinates rounded to two decimal places are sent to Open-Meteo.
The resulting conditions (weather, temperature, humidity and wind) are included
in the prompt and sent to the chat model's provider. A place name or coordinates
are never included.

### Optional body sense (iOS)

Body sense is disabled by default and requires permission from Apple Health.
When enabled, Holt reads the items the user selects: heart rate, sleep, activity,
and blood oxygen and respiratory rate. Holt does not write to Apple Health.
Readings are included in the prompt and sent to the chat model's provider when
the app adds a short status line or the character reads them. Body sense settings
and the read log are excluded from backups, but a character's replies may
mention the readings.

### Web search

Web search is enabled by default and can be turned off in the feature settings.
It runs only when a supported provider is configured. While it is enabled, the
app executes detected web-search requests without asking before each search. The
in-chat search activity shows the outgoing request and the selected providers.
Only the search request is sent for the search itself, not the whole
conversation. A provider may rewrite it into one or more underlying queries.

- Gemini sends the request to the selected Gemini model and Google Search.
  Google states that grounding prompt, context and output data may be retained
  for 30 days. If the API project uses unpaid quota, Google may use submitted
  content and generated responses to improve its products, and human reviewers
  may process them.
- OpenRouter sends the request to OpenRouter, the inference endpoint it selects
  for the named model, and the Exa web-search tool. Holt does not request Zero
  Data Retention for these searches. Retention depends on the user's OpenRouter
  account settings and each recipient's terms.
- xAI sends the request to the selected xAI model and its web-search tool.
- A custom search relay sends the request to the HTTPS endpoint configured by
  the user.

In automatic mode, if one provider fails, Holt may send the same request to
another provider the user has configured. The app blocks credential-like text
and checks for some recognizable personal-data patterns, but this detection is
not complete. Do not search for personal, sensitive or confidential information.

The full search results and the outgoing request are kept in memory for the
current app session. The names of the providers used, the titles and host names
of up to five sources, and any failure message are saved with the reply and are
included in backups. The model's reply may itself contain information from the
search. The on-device usage ledger stores operational metadata for limits and
cost: identifiers, provider, route, model, timestamps, execution state,
token/search counts and reported cost.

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

Users can delete characters and conversations in the app, clear the app's
storage through Android settings, or uninstall the app. Remote providers may
retain requests according to their own policies; deleting local data cannot
delete provider records.

## Logs

Holt keeps the five most recent error records and crash diagnostics on the
device, filtered to remove credentials and conversation text where recognized.
They are not sent automatically. They leave the device only when the user exports
or emails them, or asks the in-app Guide about an error, in which case an excerpt
is sent to the model the Guide uses. Users can clear them in the app.

Debug builds can also emit diagnostic metadata to system logs.

## Contact

Privacy questions: wrenmyco@proton.me
