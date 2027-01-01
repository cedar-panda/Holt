<p align="center">
  <img src="screenshots/splash_otter.png" width="185" alt="Holt Splash">
</p>

<h1 align="center">Holt</h1>

<p align="center">
  <strong>An AI companion &amp; long-form RP app that lives right on your phone.</strong><br>
  Bring your own API key · No backend server · Built to keep costs low
</p>

<div align="center">

**🔞 18+ Only · Holt is intended for users aged 18 and above and requires local age eligibility confirmation, agreement to the [Terms of use](assets/legal/terms.en.txt), and acknowledgment of the [Disclaimer](assets/legal/disclaimer.en.txt) before use.**

**English** · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [Privacy Notes](PRIVACY.md) · [Security Policy](SECURITY.md) · [Third-Party Notices](THIRD_PARTY_NOTICES.md)

**[📥 Download Android APK (v3.0.0 · Ready to use, bring your own API key)](https://github.com/cedar-panda/Holt/releases/latest)**

</div>

---

### Hey, you're here! Let's meet Holt ( *｀ω´)

Holt is a bring-your-own-API AI chat &amp; RP app — **your conversations, memories, diaries and images are stored locally on your phone.**<br>
**|| Free || Serverless**

Chat every day with a **daily companion** who remembers you, keeps a diary, and leaves little whispers above your input box.<br>
Into AI RP? Try spinning up parallel **RP storylines**~ (your worldbook, relationships, and timeline are all maintained automatically in the background).<br>
For AI buddies who could never meet otherwise, pull models from different providers into the same **group chat** to hang out together.

<sub>Currently distributed for Android (arm64) — iOS is still in the works. Chat requests go to the APIs you configure; optional platform integrations are described in the privacy notes. Holt supports English, Traditional Chinese, and Simplified Chinese UI (previews below were recorded on iOS in Chinese; Android shares the same UI).<br>As I am continuously making adjustments and fixes, the open-source repository may slightly lag behind the latest APK release. Thank you very much for your understanding!</sub>

## Quick Preview

### Custom Backgrounds for an Immersive Experience

<sub>Showcase background images are AI-generated for demonstration purposes only.</sub>

<p align="center">
  <a href="screenshots/custom_bg_1.png"><img src="screenshots/custom_bg_1.png" width="152" alt="Custom Background Preview 1"></a>
  <a href="screenshots/custom_bg_2.png"><img src="screenshots/custom_bg_2.png" width="152" alt="Custom Background Preview 2"></a>
  <a href="screenshots/custom_bg_3.png"><img src="screenshots/custom_bg_3.png" width="152" alt="Custom Background Preview 3"></a>
  <a href="screenshots/custom_bg_4.png"><img src="screenshots/custom_bg_4.png" width="152" alt="Custom Background Immersive Chat Preview 4"></a>
  <a href="screenshots/custom_bg_5.png"><img src="screenshots/custom_bg_5.png" width="152" alt="Custom Background Immersive Chat Preview 5"></a>
</p>

### Companion, Group Chat & Mood Calendar

<p align="center">
  <a href="screenshots/chat_whisper.gif"><img src="screenshots/chat_whisper.gif" width="220" alt="1-on-1 Chat & Composer Whisper"></a>
  <a href="screenshots/group_chat.gif"><img src="screenshots/group_chat.gif" width="220" alt="Multi-Model Group Chat"></a>
  <a href="screenshots/mood_calendar.gif"><img src="screenshots/mood_calendar.gif" width="220" alt="Mood Calendar"></a>
</p>

### Self-Updating Character Cards

<sub>When enabled, characters autonomously update their own profile cards with accent-highlighted diffs and one-tap undo (independent Daily / RP toggles).</sub>

<p align="center">
  <a href="screenshots/profile_evolve.gif"><img src="screenshots/profile_evolve.gif" width="230" alt="Self-Updating Character Card Demo"></a>
  <a href="screenshots/profile_evolve_diff.png"><img src="screenshots/profile_evolve_diff.png" width="230" alt="Character Card Diff View"></a>
</p>

### 16 Light & Dark Themes

<p align="center">
  <a href="screenshots/theme_wheel.gif"><img src="screenshots/theme_wheel.gif" width="255" alt="Theme Workshop Wheel"></a>
  <a href="screenshots/themes_strip.png"><img src="screenshots/themes_strip.png" width="504" alt="16 Light & Dark Theme Swatches"></a>
</p>

<details>
  <summary>Expand full chat-bubble cards (8 Light + 8 Dark)</summary>
  <br>
  <p align="center">
    <a href="screenshots/themes_light.png"><img src="screenshots/themes_light.png" width="380" alt="8 Light Themes"></a>
    <a href="screenshots/themes_dark.png"><img src="screenshots/themes_dark.png" width="380" alt="8 Dark Themes"></a>
  </p>
</details>

### Selected In-App Background Effects

<p align="center">
  <a href="screenshots/effect_aquarium.gif"><img src="screenshots/effect_aquarium.gif" width="255" alt="Interactive ASCII Aquarium"></a>
  <a href="screenshots/effect_chime.gif"><img src="screenshots/effect_chime.gif" width="255" alt="Red Thread Wind Chimes"></a>
  <a href="screenshots/effect_heart.gif"><img src="screenshots/effect_heart.gif" width="255" alt="3D ASCII Beating Heart"></a>
</p>

### Role-Play Mode — Parallel Storylines, Story Archive & Worldbook (Shared Theme Workshop)

<sub>Worldbook | Character Relationships | Timeline — all can be handled by Flash-tier models while you just relax and chat.</sub>

<p align="center">
  <a href="screenshots/rp_storylines.png"><img src="screenshots/rp_storylines.png" width="195" alt="RP Storylines"></a>
  <a href="screenshots/rp_archive.png"><img src="screenshots/rp_archive.png" width="195" alt="RP Story Archive"></a>
  <a href="screenshots/rp_worldbook.png"><img src="screenshots/rp_worldbook.png" width="195" alt="Auto-Organized Worldbook"></a>
  <a href="screenshots/rp_settings.png"><img src="screenshots/rp_settings.png" width="195" alt="RP Summary & Budget Controls"></a>
</p>

## Key Features

- **Multi-Provider API Support**: Connect to major official APIs, OpenRouter, AIHubMix, or any OpenAI-compatible endpoint. *Note: some API providers have not been fully tested — if you run into any issues, feel free to reach out via email below and I will get back to you as soon as possible.*
  <details>
    <summary>Email (click to reveal)</summary>
    <code>wrenmyco@proton.me</code>
  </details>
- **Cost Control**: Separates cacheable static/window prefixes (character profile, window snapshots, control rules) from per-turn dynamic recall (`liveStatePart`), paired with background cache keep-alive, per-character model snapshots, decoupled reasoning effort & thinking display (Off / Native / Handwritten), and in-window safety quarantine recovery.
- **Living Companion System (Daily Mode)**:
  - **Advanced Memory**: Active-day clarity decay, emotional weight, reviewable memory links, and deep-memory sparks — writing new memories requires zero extra LLM requests.
  - **Self-Updating Character Cards**: When enabled, characters can autonomously refine and update their own profile card fields over time, with separate Daily/RP switches, highlighted text diffs, and one-tap revision rollback.
  - **Emotion Coordinates, Bio-Clock & Mood Calendar**: 5-axis emotion tracking with mood glow, character daily routine learning, diaries, composer whispers written to you, stickers & stamps (text, emoji, and kaomoji), and a solar-term mood calendar.
- **Daily ⇄ RP Dual Mode**: Run multiple independent RP storylines per character without mixing memories, summaries, or emotions with daily chat. Background summary models automatically maintain character profiles, aliases, pairwise relationships, mutable story states, timelines, and triggered/scene/always-on worldbooks within character budgets.
- **Multi-Model Group Chat**: Chat with 2–5 characters (each powered by its own provider/model) in daily or RP groups, with shared group memories ("who was there & remembers"), group worldbooks, message unsend/restore, and shell (in-app game currency) lucky packets.
- **Voice Calls & Voice Strips**: Integrates OpenAI, ElevenLabs (with vocal tone & breathing audio tags), and Fish Audio. Currently tested with ElevenLabs progressive sentence streaming for fast first audio, on-device streaming Chinese ASR (`sherpa_onnx`), and per-character voice binding.
- **Local-First Backup & LAN QR Relay Sync (In Testing)**: Android cloud backup is disabled by default (`allowBackup="false"`). Supports password-encrypted AES-GCM portable bundles, external chat / Markdown memory imports, and direct Wi-Fi LAN one-time QR relay sync with diff checks and 24-hour rollback snapshots *(LAN QR relay sync is still in testing)*.
- **Theme Workshop & Visual Polish**: 16 WCAG AA–calibrated light & dark themes, custom home/chat backgrounds with adaptive ink & pre-baked blur, 14 ambient particle & ASCII effects (including interactive feedable aquarium and tilt-aware rain), and Traditional Chinese, Simplified Chinese, and English UI.

## Android Build Requirements

- Flutter 3.44.2 / Dart 3.11 or a compatible newer toolchain
- Android arm64-v8a device
- Java 17

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Release signing is read from `android/key.properties`. Release APK/AAB tasks fail when it or the referenced keystore is missing; the project never falls back to a debug signature for a release artifact.

## Data and Network Behavior

Chats and app settings are stored locally. Network requests are sent only to providers or endpoints configured by the user, except for explicitly requested model/file downloads and platform integrations, including SDK traffic described in the privacy notes. Public compatible endpoints must use HTTPS; plain HTTP is accepted only for localhost and private-network model servers. See [PRIVACY.md](PRIVACY.md).

Changing the visible product name does not change the Android application ID or the backup data format. New portable exports are password-encrypted; existing JSON and `.holt.zip` exports remain importable.

## Visual Assets

Showcase custom background images and the app logo are AI-generated; the in-app shell icon is hand-drawn by the developer.

## Licensing

Holt source code is available under the [GNU AGPL-3.0](LICENSE) — free to use and modify, but derivative works must remain open source under the same license. Third-party components, native libraries, fonts and their notices remain under their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [`third_party/dependencies/`](third_party/dependencies/).

The dependency inventory is reproducible:

```sh
ruby third_party/scripts/generate_inventory.rb
ruby third_party/scripts/verify_inventory.rb
```

Artwork and audio committed to this repository are treated as part of the Software under the top-level license unless a nearby notice states otherwise.

## Acknowledgements

Special thanks to **Elowen** for testing every beta release and promptly reporting issues along the way — helping polish Holt step by step to where it is today.
