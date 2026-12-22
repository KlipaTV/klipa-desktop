# Microsoft Store listing

Everything Partner Center asks for when Klipa Player is submitted to the
Microsoft Store, ready to paste. Nothing here is uploaded automatically, and
no tool signs in to Partner Center. Check the text after any edit with:

```bash
dart tool/check_store_listing.dart
```

It enforces the field limits below, the "free IPTV" ban in every language, no
em or en dash, and links only to Klipa's own sites and the GNU licenses.

## Files

| File | Partner Center field | Limit |
| --- | --- | --- |
| `listing/<locale>/description.txt` | Store listings > Description | 10,000 characters |
| `listing/<locale>/short_description.txt` | Store listings > Short description | 1,000 |
| `listing/<locale>/features.txt` | Store listings > Product features, one per line | 20 features, 200 each |
| `listing/<locale>/search_terms.txt` | Store listings > Search terms, one per line | 7 terms, 30 each, 21 words in all |
| `listing/<locale>/release_notes.txt` | Store listings > What's new in this version | 1,500 |
| `listing/<locale>/screenshot_captions.txt` | Store listings > Screenshot captions, one per line | 3, 200 each |
| `copyright.txt` | Store listings > Copyright and trademark info (every language) | 200 |
| `additional_license_terms.txt` | Store listings > Additional license terms (every language) | 10,000 |
| `certification_notes.txt` | Additional Testing Information > Description (write addresses without `https://`) | 6,000 |

The text follows the app as it is: live channels only (the Xtream login is
live-only), now and next from the provider's guide, an interface in eleven
languages. It names no provider and claims no content, and it repeats the zero-network start
recorded in `docs/product.md` and `docs/security-model.md`. A change to what the
app does with data changes this text, the privacy page and the klipa.tv copy
together.

Listing languages, and the Partner Center language to pick for each folder:

| Folder | Language | Folder | Language |
| --- | --- | --- | --- |
| `en` | English (United States) | `eu` | Basque |
| `es` | Spanish (Spain) | `pl` | Polish |
| `pt` | Portuguese (Portugal) | `tr` | Turkish |
| `fr` | French (France) | `ar` | Arabic (Saudi Arabia) |
| `de` | German (Germany) | `zh` | Chinese (Simplified, China) |
| `it` | Italian (Italy) | | |

The package declares the same eleven languages in its manifest
(`../msix/AppxManifest.xml.in`), so Partner Center asks for a listing in each
one and Windows starts the app in the user's language.
`test/app/desktop_l10n_test.dart` keeps the manifest, these folders and the
interface languages equal.

Fields that are the same in every language: **Product name** is the reserved
name (`displayName` in `../msix/store-identity.json`). The Store shows the
account's publisher display name, "Klipa Player", which the manifest's
`PublisherDisplayName` must equal (`publisherDisplayName` in the same file).
**Developed by** is a free field: `Klipa Project`, the copyright holder in
`copyright.txt`, or blank to show the publisher display name.

**Screenshots:** three per language, 1920 x 1200, drawn by the maintainer from
the app's own widgets over a made-up library, with the names and logos of
public broadcasters and invented programme titles: a channel playing beside the
list, the first screen, and the ways to add a source. They are not in this
repository. Every `store-msix` run also saves `store-01-library.png` and
`store-02-full-screen.png` in the artifact's `smoke/` folder: the installed
package on the runner with Big Buck Bunny (c) Blender Foundation, CC BY 3.0,
from `certification-test.m3u`. They are the evidence that the packaged app
plays. `certification-test.m3u` holds only open test streams and is also the
playlist the certification notes give the tester.

**Store logos:** `images/poster-art-1440x2160.png` (9:16) and
`images/box-art-2160x2160.png` (1:1), the same in every language.

**Bulk edit:** Partner Center's **Export listings** gives a CSV with one column
per language; fill it from these files and upload it with the images, in one
folder, through **Import listings**.

**Languages:** the package declares `eu-es`, `pl-pl`, `tr-tr` and `zh-cn`, and
the listings use `eu`, `pl`, `tr` and `zh-hans-cn`. After a package upload,
Partner Center can add the first four as empty listings and mark the section
Incomplete: remove those four under **Add/remove languages** and keep the
complete ones.

## Properties

- **Category:** Photo & video (Google Play files the Android app under video
  players). Entertainment is the alternative.
- **Privacy policy URL:** `https://klipa.tv/privacy/#desktop`. The desktop
  section of that page ships on the klipa-web branch prepared for this
  release and must be live before the submission is sent.
- **Website:** `https://klipa.tv/desktop/`
- **Support contact info:** `hello@klipa.tv`
- **Product declarations:** leave "This app has been tested to meet
  accessibility guidelines" unchecked (not measured). Uncheck "Windows can
  include this app's data in automatic backups to OneDrive": the library key
  is sealed to the Windows account with DPAPI, so a library restored on
  another PC cannot be opened and the app would reset it.
- **System requirements:** Windows 10 version 1809 or later, x64 (the
  manifest's `MinVersion` is 10.0.17763.0).

## Age ratings (IARC questionnaire)

Category: **Utility, Productivity, Communication, or Other** (a media player
for the user's own sources, like other players in the Store).

| Question | Answer | Why |
| --- | --- | --- |
| Violence, fear, sexuality, nudity, language, drugs, gambling in the product | No to each | The app's own interface has none of it and ships no content |
| Users can interact or exchange content with other users | No | No chat, sharing or accounts |
| Shares the user's location with other users | No | No location access |
| Allows purchases of digital goods | No | No purchases in the app and no link to a payment (D-0009) |
| Unrestricted internet access, such as a web browser | No | It plays only the addresses the user enters; it does not browse the web |

Expected result: IARC 3+, PEGI 3, ESRB Everyone, USK 0. Before sending, open
Google Play Console > App content > Content rating for the Android app and
keep both stores' answers the same; if Play answered the last question with
Yes, answer Yes here too.

## Pricing, markets and publishing

- **Pricing:** Free. **Markets:** the owner's choice (all markets by default).
- **In-app offers:** none. The app has no purchase, donation or support
  link: the "Support Klipa" link of D-0025 stays out until
  `https://klipa.tv/support/` is live.
- **Packages:** the unsigned `KlipaPlayer-<version>-x64.msix` from a green
  `windows-release` run whose artifact name has no `PLACEHOLDER-IDENTITY`
  suffix. The Store signs it after certification.
- **Publishing:** "Publish this submission manually", so the klipa.tv change
  goes live the same day as the listing.

## Steps left to the owner

No agent signs in to Partner Center, GitHub settings or any account, so each
of these is the owner's:

1. Register a Microsoft Store developer account in Partner Center.
2. Reserve the name "Klipa Player" (Apps and games > New product > MSIX or
   PWA app).
3. Copy Package/Identity/Name, Package/Identity/Publisher and
   Package/Properties/PublisherDisplayName from Product management > Product
   identity into `packaging/windows/msix/store-identity.json`, or pass them
   as the `windows-release` dispatch inputs.
4. Run `windows-release` from `main` (Actions > windows-release > Run
   workflow; no tag is needed) and take the MSIX from the artifact whose name
   has no `PLACEHOLDER-IDENTITY` suffix, with the screenshots in its `smoke/`
   folder. 0.1.4 was the first Store version (live since 2026-11-04, Store
   ID `9N20B60FQ5XP`); each later submission moves
   `pubspec.yaml` and `packaging/windows/klipa-player.iss` past the last one.
5. Make `https://klipa.tv/privacy/#desktop` live (the privacy commit of
   klipa-web branch `feat/desktop-windows-store`).
6. Fill the submission: the MSIX under Packages, the Properties and the age
   ratings above, the listing of each of the eleven languages, the
   screenshots with their caption, pricing and markets, and the
   certification notes; choose "Publish this submission manually".
7. After certification, publish, then deploy klipa-web's `/desktop/` with the
   Store ID in place of every `MSSTORE-ID-PENDING`.
