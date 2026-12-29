# CastFlow 1.1 — build and install on iPhone from Windows, free

CastFlow is a native SwiftUI app for iPhone, with a WKWebView browser, a real Google Cast SDK button, standard receiver playback, dark mode, local bookmarks, a browser ad blocker, and TV subtitles. It sends supported video URLs directly to the receiver; the PC is not a streaming server.

**Status:** Source project and automated device-build workflow are supplied. Eight JavaScript detector and ad-filter tests passed locally. Swift subtitle conversion and HTTP response tests are included in the macOS build workflow but have not yet been executed. This is not a precompiled or signed IPA; the iOS build and actual Proximus playback have not been tested in an Apple environment. The first GitHub Actions run will establish whether the Swift/SDK integration compiles. The project requires iOS 16 or newer (iPhone 15 is supported).

## 1 • Prepare your Windows PC

You need a free GitHub account, a free Apple Account, Windows, a USB cable and an iPhone 15. No Xcode on Windows, subscription, jailbreak or Apple Developer Program membership.

1. Extract the downloaded ZIP using Windows Explorer (right-click → Extract All).
2. Open the extracted **CastFlow** folder. It contains project.yml, README.md, .github, CastFlow, and tests.
3. Install [GitHub Desktop](https://desktop.github.com/) and sign in to a free [GitHub](https://github.com/) account.
4. In GitHub Desktop choose File → Add local repository. Browse to the extracted CastFlow folder containing project.yml. If it isn't a repository, click the offered **create a repository** link. Make sure that the full local path of the new repo is the extracted folder (not an extra empty CastFlow folder). If the wizard insists on making a new folder instead, create it elsewhere, then copy **all** the contents of the extracted folder into the new repo folder, including .github and .gitignore.
5. The Changes tab should show the Swift files and .github/workflows/build-ios.yml. If necessary use View → Show in Explorer to open the repo folder and confirm the files are there. Commit to main with a message such as "Initial CastFlow".
6. Click **Publish repository**. Make sure **Keep this code private is unchecked** for the public repository free-runner route, then publish. This makes the supplied source code and build logs publicly visible. Do not put credentials, viewing history, personal media links or private configuration in this repository. No Apple account information is needed for the build.

If you prefer Git commands, install Git for Windows and create an empty **public** GitHub repository (no README or license automatically generated). In PowerShell opened inside the extracted CastFlow directory:

    git init -b main
    git add .
    git commit -m "Initial CastFlow"
    git remote add origin https://github.com/YOUR-USERNAME/CastFlow.git
    git push -u origin main

If git requests author info, set your preferred GitHub display name and GitHub-provided no-reply email, then repeat the commit. Replace YOUR-USERNAME and repo name with your actual values.

## 2 • Build the IPA on GitHub (no Mac required)

1. Open your repository on github.com. Click **Actions**.
2. Select **Build CastFlow IPA (free macOS)**. A push to main automatically starts a run; otherwise select Run workflow → main → Run workflow.
3. Wait until the job finishes. It generates an Xcode project using XcodeGen, installs the pinned Google Cast iOS SDK 4.8.6 dynamic framework using Swift Package Manager, runs detector, ad-filter and Swift subtitle tests, compiles a Release iPhoneOS app without signing and packages it into an IPA.
4. Click the completed run and scroll to **Artifacts**.
5. Download **CastFlow-iPhone**, extract its ZIP, and find **CastFlow-unsigned.ipa**.
6. If the run fails, open the failed step, download CastFlow-build-log if present, and share the first actual error with us. Do not proceed to signing until the build succeeds.

GitHub states that standard hosted runners for public repos are free and unlimited. This workflow uses the standard macos-15 runner; it doesn't use larger paid runners or any secrets. The build artifacts are retained for 7 days; download promptly. GitHub may impose usage/abuse limits or change availability; do not activate paid billing. Private repositories have metered included allowance and are not the route described here.

A local Mac is an optional alternative only: install Xcode and XcodeGen, run xcodegen generate, open CastFlow.xcodeproj, and build. No Mac is required for the GitHub workflow.

## 3 • Sign and install with Sideloadly

The unsigned IPA cannot be opened on an iPhone directly. Sign it using your own free Apple Account on Windows.

1. Go to the official [Sideloadly](https://sideloadly.io/) site and download the Windows 64-bit version (unless using 32-bit Windows). Follow its prerequisites: install the web versions of iTunes and iCloud via the links on Sideloadly's site, rather than Microsoft Store versions, if required. Restart if requested.
2. Connect your iPhone 15 to the PC by USB, unlock it, and tap **Trust** if the phone asks whether to trust this computer.
3. Open Sideloadly and select your iPhone from the device selector.
4. Drag **CastFlow-unsigned.ipa** onto the IPA area. Enter your own Apple Account email in the program, not in GitHub or this chat.
5. Leave signing and installation options at their normal defaults (Apple ID sideload, not other injection or modification modes). Click Start. Follow its Apple authentication prompts, including 2FA if applicable. Consider a separate free Apple account for sideloading if preferred. Do not send your password to anyone.
6. When the app installs, check iPhone Settings → Privacy & Security → Developer Mode. If required, turn on Developer Mode, restart and confirm on the phone. This setting permits locally developer-signed apps, so only install software you trust.
7. If iOS says Untrusted Developer, go to Settings → General → VPN & Device Management, select the developer profile associated with your Apple Account, and use Trust or Verify if offered. Internet access may be necessary.
8. Tap **CastFlow** on your iPhone Home Screen.

### The seven-day rule

Apple's free provisioning expires after seven days. Reinstall/re-sign before expiry with the same Apple Account and the same bundle ID to avoid losing local data. Sideloadly can refresh via its background daemon while the PC is running and connected to the phone via USB or paired Wi-Fi. You do not need the PC on for normal watching while the app is signed. Apple limits free developer profiles to three apps on a device and imposes App ID/device registration limits. There is no charge for the normal free signing workflow, but third-party service availability may change.

## 4 • First cast to your Proximus TV box

1. Turn on the Proximus Android TV Box and switch the LG TV to its HDMI input.
2. Connect iPhone to your home Wi-Fi; the TV box must be reachable on the same local network (Ethernet is fine if it is on the same LAN; avoid guest networks).
3. Open CastFlow and tap the native Cast button at top right. Allow the iOS Local Network permission when requested.
4. Pick the Proximus box, which may have a custom friendly name.
5. In Videos choose **Flower · public test clip**, then tap **Cast video**. This uses a small public CC0 MP4 test clip from MDN.
6. Once connected, CastFlow's playback bar has play, pause, stop and **Controls** (Google's native expanded player with seeking/volume when supported). The Cast button also opens the device dialog for disconnecting or adjusting device volume.
7. If successful, return to Browser, enter the URL of a website you are allowed to use, start its video, then switch to Videos. Select a detected source, optionally select subtitles, and tap Cast video. Alternatively paste a direct MP4 or HLS link on the Videos tab. The PC may now be switched off.

### Browser ad blocker

Ad blocking is on by default and runs locally in WebKit. It blocks common third-party advertising and tracking requests with a bundled 31-domain, 62-rule list. Unsolicited popups are also rejected by the browser's existing popup policy. The shield button near the address field or Settings → Browser ad blocker toggles blocking and reloads the current page. If a legal site breaks, disable blocking and reload. Some advertising, first-party ads, and video/receiver-inserted ads can remain. No subscription, remote filter feed or DNS service is used.

### Subtitles on the TV (free)

1. Choose a compatible video from Videos. The Send to TV sheet contains **TV subtitles**. If the webpage has normal HTML subtitle/caption tracks with direct .vtt URLs, those tracks are offered automatically.
2. Select a detected language, or paste a direct HTTP(S) WebVTT (.vtt) link, choose a language, and tap Add. Remote links must be accessible by the TV and allow cross-origin requests (CORS). An extensionless subtitle, SRT web URL, hidden custom subtitle API or DRM-protected track may not be detected.
3. You can also choose **Import SRT or VTT file** to pick an authorized subtitle in the iPhone Files app. CastFlow converts SRT timestamp syntax to WebVTT locally and hosts the chosen in-memory subtitle at a random temporary local-network URL. UTF-8/UTF-16 text files up to 1 MB are supported. The file is not sent to an internet host; only the receiver (or anyone on the LAN who knows the random URL) can fetch it. Keep the app open and the phone on the same IPv4 Wi-Fi network during local subtitle playback; iOS suspension may stop serving requests. The temporary server is closed when CastFlow stops, disconnects, loads another video, or terminates.
4. Tap Cast video. The Google Cast SDK attaches the text track(s) to the media load and requests activation of the chosen track when loading is acknowledged.
5. The captions icon on CastFlow's playback bar lets you select an attached track or turn subtitles off while watching. If you initially cast with Off, the app sends no external subtitle tracks to avoid changing compatibility; reload the video with a track selected to use subtitles. Native Cast controls may also offer subtitles.
6. For a test: choose the Flower public clip → Use built-in test captions → Cast video. Look for "CastFlow subtitle test — subtitles are on!" on the TV during the first four seconds.

**Compatibility:** Google's free Default Media Receiver supports WebVTT text tracks; it does not guarantee every media URL supports them. The video and subtitles may both require CORS. Some receiver firmware blocks local HTTP subtitle URLs or private-network requests, and local hosting depends on Wi-Fi routing and iOS foreground execution. If imported subtitles do not display, try a direct authorized HTTPS WebVTT link on a CORS-enabled host you already have permission to use. There is no paid subtitle service, no automatic movie subtitle search, and no guarantee of playback on every website or Proximus firmware. The receiver's acknowledgement is not proof that captions are visible; confirm on your TV.

The receiver plays video independently from your phone browser after accepting it. You can usually use your phone or lock it while the video keeps playing, subject to the receiver and app lifecycle. For imported subtitles, keep CastFlow open to serve the subtitle file.

## 5 • Troubleshooting

| Symptom | What to check |
| --- | --- |
| Cast button finds no devices | In Settings → Privacy & Security → Local Network, enable CastFlow. Check your iPhone and TV box are on the same LAN (not guest networks), turn off VPN temporarily if appropriate, wake box, and restart both. |
| Box does not appear but desktop Chrome casts | Test an official iOS Cast sender such as YouTube to distinguish box or network issues from this build. Proximus models/firmware vary; this app requires a receiver that supports the Google Default Media Receiver. |
| Demo plays, other site doesn't | Phone-browser playback is not proof the TV can access the same media URL. The receiver may reject the format, CORS settings, expiring links, required authentication, DRM, or unsupported codec. Use direct authorized compatible sources. |
| No videos detected | Start the video first and wait a few seconds. This detector sees ordinary HTML video currentSrc/source elements, including ordinary iframes. Blob/MSE, many custom players, encryption and network-only sources are not supported. |
| Subtitles do not appear | First test with no subtitles, then try the built-in captions test and a direct HTTPS WebVTT URL with CORS. Keep the app open for imports. An accepted track-selection command does not prove that the receiver can fetch or display the file. |
| Site breaks after blocking | Toggle the ad blocker off and reload the site. |
| Video displays but no audio/seek | Receiver compatibility and media codecs or live-stream nature may limit functionality. Try a standard H.264/AAC MP4. |
| App stops opening after a week | Re-sign/reinstall with Sideloadly using the same Apple Account and bundle ID. |
| Sideloadly can't find the iPhone | Unlock and trust PC, try a data-capable USB cable, follow current official Sideloadly driver/iTunes instructions. |
| IPA fails to install | Check GitHub build succeeded, you extracted the artifact ZIP, the IPA is selected, free-account app limits, and Developer Mode. If a GoogleCast embedded framework signature issue occurs, share the exact Sideloadly log. |

## Development notes

- The app uses Google's free Default Media Receiver (CC1AD845), not a custom hosted or registered receiver.
- Cast discovery uses the native SDK and the Bonjour services/local-network declaration in project.yml.
- WKWebView keeps standard web content data on the phone; the detector reads public media element URLs in an isolated content world and does not intercept network requests, extract keys, forward cookies, spoof headers, or bypass authentication/DRM.
- The app is for your own or authorized videos. No sites are bundled, and CastFlow cannot guarantee arbitrary sites will work.
- There is no CastFlow account, advertising, subscription or custom backend. Sites and the SDK may make their normal requests.
- The provided project.yml is the XcodeGen source of truth; XcodeGen generates the .xcodeproj and Info.plist on macOS. Don't edit generated files for permanent changes.
- Version 1.1 includes a bundled WebKit ad blocker and SDK text tracks, with a temporary local server only for explicitly imported subtitles. It does not implement a video proxy, ad-free receiver playback, a download manager, universal screen mirroring, or network-stream extraction.
- Test detection and ad filtering locally with Node: node --test tests/detector.test.cjs. The macOS workflow also runs pure Swift subtitle conversion and HTTP response tests before compiling the iOS app.

## References (checked 29 December 2026)

- Google Cast SDK setup (dynamic SPM product, 4.8.6 and Bonjour services): https://developers.google.com/cast/docs/ios_sender/
- Google iOS integration and native Cast UI: https://developers.google.com/cast/docs/ios_sender/integrate
- Default Media Receiver, no custom receiver registration necessary: https://developers.google.com/cast/docs/web_receiver
- Proximus Android TV Box integrated Chromecast: https://www.proximus.be/nl/personal/catr_equipment/catr_tv_equipment/cr_android_tv_decoder.html
- GitHub standard hosted runner policy: https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax
- GitHub artifact downloads: https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts
- GitHub Desktop: https://docs.github.com/en/desktop/overview/creating-your-first-repository-using-github-desktop
- Apple free personal team limits: https://developer.apple.com/help/account/basics/about-your-developer-account/
- Apple Developer Mode: https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device
- Sideloadly official instructions: https://sideloadly.io/ and https://sideloadly.io/faq
- MDN public sample: https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4

- Google Cast iOS text-track API: https://developers.google.com/cast/docs/ios_sender/media_tracks
- Google supported subtitle formats and CORS: https://developers.google.com/cast/docs/media
- Apple WebKit content blocking: https://developer.apple.com/documentation/webkit/wkcontentruleliststore
