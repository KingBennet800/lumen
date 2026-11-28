# Lumen

A YouTube client for iPad, built around iPadOS 26's Liquid Glass.

- **No ads.** Videos play in Apple's own player straight from YouTube's
  servers, so video ads never load. Ad, promo and shopping shelves are
  removed from every feed.
- **SponsorBlock.** Sponsor reads, intros and "like and subscribe" segments
  are skipped automatically (each category can be set to skip, ask or ignore).
- **Native playback.** Up to 4K on iPads with AV1 hardware, adaptive quality,
  Picture in Picture, AirPlay, background audio, lock-screen controls,
  captions with translation, and dubbed audio tracks.
- **iPad first.** Sidebar navigation, a side-by-side watch page with Up next,
  Comments and Chapters, a floating mini player you can drag to any corner,
  hardware keyboard shortcuts, and ambient color from the video behind the glass.
- **Google sign-in** for your subscriptions, playlists, likes and trending.
  Browsing never uses your account.
- Private by default: history, Watch Later and local subscriptions stay on the iPad.

## Install

Every push to `main` builds an unsigned `Lumen.ipa` on GitHub's Macs and
publishes it as the [latest release](../../releases/tag/latest).

- **SideStore / AltStore:** add this source and install Lumen from it, so updates show up automatically:
  `https://github.com/KingBennet800/lumen/releases/download/latest/source.json`
- Or download `Lumen.ipa` from the release and open it with SideStore,
  AltStore or LiveContainer.

Needs iPadOS 26 or later.

## Google sign-in

Sign-in uses your own free Google Cloud client ID (Settings → Account →
*Show me how* walks through it):

1. In [Google Cloud](https://console.cloud.google.com) create a project and
   enable **YouTube Data API v3**.
2. Set up the OAuth consent screen (External), add yourself as a test user,
   then **Publish app** so sign-in doesn't expire weekly.
3. Create an **iOS** OAuth client ID with bundle ID `io.github.kingbennet800.lumen`.
4. Paste the client ID into Lumen's Settings, or save it as the
   `GOOGLE_CLIENT_ID` repository variable (Settings → Secrets and variables →
   Actions → Variables) so every build has it built in.

## Keyboard shortcuts (player)

| Key | Action |
| --- | --- |
| Space / K | Play or pause |
| ← / J, → / L | Back / forward |
| F | Full screen |
| C | Captions |
| P | Picture in Picture |
| Shift-N | Next video |
| Shift-< / Shift-> | Slower / faster |
| Esc | Minimize |

## How it works

- `Lumen/Core/InnerTube.swift` talks to YouTube's app API for search, feeds,
  channels, comments and streams. `Parser.swift` reads its responses.
- `Lumen/Core/HLS.swift` turns YouTube's separate video and audio files into an
  HLS stream that AVPlayer plays natively.
- `Lumen/Core/GoogleAuth.swift` and `DataAPI.swift` handle sign-in (OAuth with
  PKCE) and the official YouTube Data API.
- `.github/workflows/ios.yml` builds, runs the tests (including real playback
  on an iPad simulator), takes screenshots and publishes the IPA.

Lumen isn't affiliated with YouTube or Google.
