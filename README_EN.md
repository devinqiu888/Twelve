<p align="center">
  <img src="Client/iOS/App/Assets.xcassets/AppIcon.appiconset/Twelve.png" alt="Twelve" width="112" height="112">
</p>

<h1 align="center">Twelve 拾贰</h1>

<p align="center">
  <strong>After the party, bring everyone's photos together.</strong>
</p>

<p align="center">
  <a href="https://testflight.apple.com/join/gkqp128K"><img src="https://img.shields.io/badge/iOS-TestFlight-147EFB?logo=apple&amp;logoColor=white" alt="iOS · TestFlight"></a>
  <a href="https://twelve.feedmebro.com/android"><img src="https://img.shields.io/badge/Android-APK-247A52?logo=android&amp;logoColor=white" alt="Android · APK"></a>
  <a href="https://appgallery.huawei.com/link/invite-test-wap?taskId=1bd36a5d5a8b05d04f03141dba96db65"><img src="https://img.shields.io/badge/HarmonyOS-AppGallery-C92836?logo=huawei&amp;logoColor=white" alt="HarmonyOS · AppGallery beta"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <a href="https://twelve.feedmebro.com/">Website</a> ·
  <a href="#download">Download</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="#self-hosting">Self-hosting</a> ·
  <a href="Docs/UserGuide.md">User guide (中文)</a> ·
  <a href="Docs/FAQ.md">FAQ (中文)</a> ·
  <a href="#license">License</a>
</p>

**Twelve** is a shared photo album for **iPhone, Android and HarmonyOS**. Send one album link to your group chat. Everyone can add photos, Live Photos and videos from their own phone, then save the originals they want to keep.

## Features

| Feature | How it works |
| --- | --- |
| **Collect photos** | Each person picks what to share from their photo library. Twelve uploads only the selected items. |
| **Save originals** | Browse thumbnails, open a full-resolution photo or play a video. Save one original or a whole selection to your library. |
| **Live Photos** | Twelve keeps the original still image and its paired video together so compatible gallery apps can play them back. |
| **Invitations** | Let anyone with the link join or review each request. If a link gets forwarded, you can reset it or pause invitations. |
| **Permissions** | The album owner can let each member preview photos, save originals, or both upload and save. |
| **Storage** | Use the official service or [host your own](#self-hosting) with Cloudflare R2 or a NAS. |

## Screenshots

<p align="center">
  <a href="Docs/Screenshots/shared-album.png"><img src="Docs/Screenshots/shared-album.png" alt="One shared album for friends on iPhone, Android and HarmonyOS" width="23%"></a>
  <a href="Docs/Screenshots/upload.png"><img src="Docs/Screenshots/upload.png" alt="Invite friends to add photos and videos to a beach trip album" width="23%"></a>
  <a href="Docs/Screenshots/batch-save.png"><img src="Docs/Screenshots/batch-save.png" alt="Preview a full-size photo and save several originals at once" width="23%"></a>
  <a href="Docs/Screenshots/approval.png"><img src="Docs/Screenshots/approval.png" alt="Require approval before anyone joins a new album" width="23%"></a>
</p>

To try Twelve offline, tap **Explore sample album** on the iPhone welcome screen. You can browse *Weekend Postcards* without an invitation code.

## Download

| Platform | Minimum OS | Installation |
| --- | --- | --- |
| iPhone | iOS 17 | [Join the TestFlight beta](https://testflight.apple.com/join/gkqp128K) |
| Android | Android 10 (API 29) | [Download the APK and read the upgrade notes](https://twelve.feedmebro.com/android) |
| HarmonyOS | HarmonyOS 5.0 (API 12) | [Join the AppGallery beta](https://appgallery.huawei.com/link/invite-test-wap?taskId=1bd36a5d5a8b05d04f03141dba96db65) |

## Getting started

A beta invitation lets you install the app. To connect to the official service for the first time, enter a **device invitation code** on each phone's welcome screen. Then you can create or join an album.

- **Collect photos from friends.** Go to **My albums → + → Create album**. Give it a name like *Saturday Dinner*, choose how people can join, then share the **album invitation link** in your group chat.
- **Join a friend's album.** Open the link and enter a name your friend will recognize. If the album requires approval, wait for an admin to accept your request.

Inside the album, tap **+** to add photos or videos. To save several items, tap **Select**, pick your favorites and tap **Save**. If a button is missing, check your [album permissions (中文)](Docs/UserGuide.md#谁能做什么).

## Self-hosting

Once your service is running, friends scan its QR code to connect, then open an invitation link to join a specific album. The setup guides below are in Chinese.

| Option | Where originals live | What you need |
| --- | --- | --- |
| [Cloudflare Workers](Docs/SelfHosting.md#自建-cloudflare-workers) | Your R2 bucket | A domain and an R2 subscription. Review the [cost guide](Docs/SelfHosting.md#自建费用) before you deploy. Usage beyond the free allowance can incur charges. |
| [NAS](Docs/NAS.md) | A directory on your disks | Docker Compose, a data directory and a way to reach the service over your LAN, a VPN or public HTTPS. |

[![Deploy Twelve to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/devinqiu888/Twelve)

<details>
<summary>Prompt for an AI assistant to deploy on Cloudflare</summary>

```text
Help me deploy https://github.com/devinqiu888/Twelve to my Cloudflare account.
Read Docs/SelfHosting.md and Deploy/Cloud/SelfHosted/README.md first.
Follow the one-click deployment instructions. Explain my current plan, the R2
free allowance and possible costs. Ask before enabling billing or upgrading.
Check that R2 is enabled, the domain belongs to this account and the albums,
files and admin subdomains are free. Ask before using existing resources.
Let me handle browser sign-in. Generate two independent secrets in a password
manager or local terminal. Enter them directly in the secret fields, never in chat.
Verify the connection page, file API and admin console. Give me the connection
and admin URLs and the results of those checks.
```

</details>

<details>
<summary>Prompt for an AI assistant to deploy on a NAS</summary>

```text
Help me deploy https://github.com/devinqiu888/Twelve on my NAS.
Read Docs/NAS.md and check Docker Compose, existing installations, the data
directory and HTTPS access. Confirm the directory, domain and whether I want
LAN or VPN access only, or public access. If an instance exists, preserve its
data and confirm the upgrade plan with me first.
Configure and start the service. Generate a connection password on the NAS
and let me view it locally. Verify the connection page, album API and file API.
Give me the URL for the QR code I can scan on my phone and explain how to
invite my first friend.
```

</details>

## Development

The native apps use SwiftUI on iPhone, Jetpack Compose on Android and ArkUI on HarmonyOS. When building your own version, replace the example domains and configure your own signing credentials.

[Documentation (中文)](Docs/) · [Development guide](Docs/Development.md) · [Native clients](Docs/NativeClients.md) · [Self-hosted authentication](Docs/Auth.md) · [Album encryption](Docs/OfficialAlbumEncryption.md)

<details>
<summary>How does a Live Photo get from your phone to a friend's library?</summary>

A self-hosted Cloudflare deployment stores album, membership and file records in D1. R2 holds the originals and thumbnails.

1. **Request an upload.** The phone sends a list of files to the [album service](Backend/Cloud/Session/), including the original still, paired video and thumbnail. The service checks membership, upload permissions, file sizes and remaining space before issuing short-lived credentials.
2. **Transfer and verify.** The [transfer service](Backend/Cloud/Transfer/transfers.js) assembles the chunks and checks each file's length and SHA-256 digest. The photo appears only after all files pass verification and the service rechecks upload permissions.
3. **Refresh the album.** The [server](Backend/Cloud/albumEvents.js) notifies subscribed devices over WebSocket. The [iPhone app](Client/iOS/App/Albums/AlbumLibrary.swift) fetches the metadata and thumbnails the member can access and refreshes the album after reconnecting.
4. **Save to the library.** iPhone saves the pair as a Live Photo. Compatible Android devices can combine it into a Motion Photo. HarmonyOS saves a Moving Photo. Playback depends on the device and gallery app.

Standard albums use HTTPS, and the server processes the originals. The [end-to-end encryption implementation](Docs/OfficialAlbumEncryption.md) in this repository covers new uploads after encryption is enabled. It leaves earlier originals unchanged.

</details>

<details>
<summary>Future plans</summary>

I'd like to build desktop apps for Linux, macOS and Windows so you can pick photos on a larger screen and organize originals on disk. There's no release date yet. I also plan to explore where content moderation makes sense for shared albums.

</details>

## Why Twelve?

Twelve (拾贰) is the name of a friend's cat. Whenever we get together, each of us goes home with a little piece of the day on our phone. I wanted us to be able to open the same album years later and remember the whole day. So I borrowed the cat's name.

I built Twelve by vibe coding with GPT 6.2 Astra. I published the clients, the self-hosted services and the shared encryption and transfer code so you can use Twelve with friends, see where your photos live and decide how to keep them.

## License

Twelve's original code and documentation use the [MIT + NO CLAUDE (MITNC-1.0)](LICENSE) source-available license. Anyone except Anthropic and the other parties listed in Section 2 may use, modify, distribute and sell the work. When distributing copies or derivative works, keep the copyright notice, permission notice and Section 2 restrictions.

Independent developers may choose tools such as Claude Code for their own projects. This gives Anthropic no rights to retain the code or use it for training or evaluation. Third-party components keep their own licenses.
