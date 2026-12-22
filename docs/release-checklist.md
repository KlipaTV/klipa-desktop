# External distribution release checklist

Nothing in this checklist authorizes publishing. Apart from the Linux
releases recorded below, every artifact remains local until the owner explicitly
approves a release destination and audience.

## Status update: 2026-12-22, v0.1.11

Cut on 2026-12-22 with the owner's approval.

- Tag `v0.1.11` (annotated, unsigned) resolves to `192efd6`. CI run
  `50949316890`, `linux-release` run `50949323241` and `windows-release` run
  `50949323267` passed.
- Privacy fix: 0.1.10 could request a programme picture as soon as it opened
  with a saved library, against the zero-startup-network contract. 0.1.11 loads
  logos and pictures only after the user plays, adds, refreshes or syncs
  something. The release notes and klipa.tv/privacy say so.
- Linux: the GitHub release is published by the workflow. Asset
  `klipa-player_0.1.11-1_amd64.deb` (10,811,368 bytes, SHA-256
  `c7c9a98418da17020fc304363e0e74c6b4c235afb188f671649ddbc28bea51b5`), with
  `SHA256SUMS.txt`, `sbom-source.cdx.json` and `THIRD_PARTY_NOTICES.md`.
  klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.11-1_amd64.deb` (hash of the public
  download checked) and keeps the older packages.
- Windows: `KlipaPlayer-0.1.11.0-x64.msix` (58,190,480 bytes, SHA-256
  `cdfc9db5b5df4240fc14d2911afe39303617668848c0cb895073ffe50b954827`, kept in
  `dist/windows-store/0.1.11/`). The test-signed copy installed on the runner,
  started with zero TCP connections, played Big Buck Bunny, went full screen
  and passed WACK (overall PASS; its "Archive files usage" and "Blocked
  executables" notes do not change the result).
- Partner Center: Submission 6 for `9N20B60FQ5XP` has `0.1.11.0` x64 in place
  of `0.1.10.0` (the usual `runFullTrust` warning, justification carried over).
  All 11 listings were rewritten: description, features, release notes, search
  terms (empty until now), three screenshots per language with captions, and
  poster and box art. Set to publish as soon as it passes: **Update in
  certification** at the time of writing.
- Gates run: `dart format`, `flutter analyze --fatal-infos --fatal-warnings`
  (0 issues), `flutter test` on Linux (244 passed, 3 skipped), Store listing
  check (11 locales pass), grype over the source SBOM (152 components, 0
  findings), and the container install check on Ubuntu 24.04 and Debian 13.
  Ubuntu 22.04 and Debian 12 fail as documented: they are below the glibc 2.38
  floor.
- Not run: the GPU media matrix, a Wayland session, and an in-place MSIX
  upgrade.
- 0.1.9 (`c5eb81a`, 2026-12-13) and 0.1.10 (`5662b85`, 2026-12-14) were
  released without an entry here. Their packages are in their GitHub releases
  and `dist/windows-store/`; 0.1.10 was Submission 5, live since 2026-12-15.

## Status update: 2026-12-11, v0.1.8

Cut on 2026-12-11 with the owner's approval ("en windows publica tu"). The
app's Klipa Connect and source-transfer calls go to `api.klipa.tv` instead of
`klipa.tv` (`0afb8b3`, `lib/data/klipa_api.dart`); pairing links and website
links stay on `klipa.tv`.

- Tag `v0.1.8` (annotated, unsigned) resolves to `831964e`, the `main` HEAD.
  It was first cut on the version commit `0e7e264`; the first CI and
  `windows-release` runs failed when the five 100,001-channel tests in
  `test/data/connect_service_test.dart` hit the 30 s default timeout on
  Windows (then `PathAccessException` errno 32 on cleanup). `831964e` gives
  them a 3-minute timeout, and the tag was moved there before any release
  existed. CI run `48830443276` and `windows-release` run `48831951175` passed.
- Linux: the GitHub release "Klipa Player 0.1.8 (Linux amd64)" is published and
  is the latest. Assets: `klipa-player_0.1.8-1_amd64.deb` (10,119,938 bytes,
  SHA-256 `643eccbddee023bef3a66944ca47e5c079a1ccc44535e8704fe8dfd332da3f34`),
  `SHA256SUMS.txt`, `sbom-source.cdx.json` (syft 1.57.2, 145 components) and
  `THIRD_PARTY_NOTICES.md`. klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.8-1_amd64.deb` (verified after the
  deploy, klipa-web operations row 57); the older packages stay served and the
  site's `SHA256SUMS.txt` lists all seven. The site's notices file was already
  identical to the 0.1.8 bundle's.
- Gates run: `dart format` (78 files, 0 changed), `flutter analyze
  --fatal-infos --fatal-warnings` (0 issues), `flutter test` on Linux (218
  passed, 3 skipped as Windows-only), Store listing check (11 locales pass),
  `flutter build linux --release`, `tool/package_linux.sh` (`SOURCE_DATE_EPOCH`
  `1797008121`, reproducible), and `tool/validate_linux_install.sh --engine
  docker` on Ubuntu 24.04 and Debian 13 (install, verify, start with zero TCP
  connections, purge: PASS), and grype 0.121.1 over the source SBOM (0
  findings).
- Packaging pitfall: a bundle built after `flutter test` contained a stray
  `native_assets.json` with an absolute G5 path. Remove `build/linux` and
  `build/native_assets` before `flutter build linux --release`.
- Windows: `windows-release` run `48831951175` packaged
  `KlipaPlayer-0.1.8.0-x64.msix` with the Partner Center identity (57,374,553
  bytes, SHA-256
  `ff25f0cde291710e57fdff941d4cb177a668781ef7729a755f19fc23abaef21b`, kept in
  `dist/windows-store/0.1.8/`). 217 tests passed, the HTTPS TLS probe passed,
  and its test-signed copy installed, started with zero TCP connections and
  passed WACK (overall PASS).
- Partner Center (2026-12-11): Submission 3 for `9N20B60FQ5XP` uploaded and
  validated `0.1.8.0` x64 (replacing `0.1.7.0`; the usual `runFullTrust`
  warning, justification carried over) with all 11 locale "What's new" notes.
  Set to publish as soon as it passes certification and submitted: **Update in
  certification** at the time of writing.
- Not run: the parser fuzz (no parser changed), the GPU media matrix, a Wayland
  session, and an in-place MSIX upgrade.

## Status update: 2026-12-03, v0.1.7

Cut on 2026-12-03 with the owner's explicit approval, shipping Klipa Connect
(beta) end-to-end encrypted household sync and QR pairing (`0550f8d`).

- Tag `v0.1.7` (annotated, unsigned) resolves to
  `0550f8d1105273672a8b092e10a76cfddab9a04b`, the `main` HEAD it was cut from.
  CI passed on that commit on `windows-latest` (run `47055037398`).
- Linux: the GitHub release "Klipa Player 0.1.7 (Linux amd64)" is published and
  is the latest. Assets: `klipa-player_0.1.7-1_amd64.deb` (10,119,722 bytes,
  SHA-256 `b57bdb7a5c5c9f1da26f54a9b01821362026b1dee03cd412111bd466cde4900e`),
  `SHA256SUMS.txt`, `sbom-source.cdx.json` (syft 1.57.2, 145 components) and
  `THIRD_PARTY_NOTICES.md`. klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.7-1_amd64.deb`; older packages (`0.1.1`,
  `0.1.2`, `0.1.3`, `0.1.5`, `0.1.6`) stay served and the site's
  `SHA256SUMS.txt` lists all six. The site's `THIRD_PARTY_NOTICES.txt` was
  updated to `1,456,034` bytes from the 0.1.7 bundle's `NOTICES.Z` (adds
  `cryptography`, Apache-2.0).
- Gates run: `dart format --output=none --set-exit-if-changed lib test tool`
  (77 files, 0 changed), `flutter analyze --fatal-infos --fatal-warnings` (0
  issues), `flutter test` on Linux (218 passed, 3 skipped as Windows-only),
  Store listing check (11 locales pass), `flutter build linux --release`,
  `tool/package_linux.sh` (`SOURCE_DATE_EPOCH` `1796281493`, two packagings of
  one commit gave identical SHA-256), install, `dpkg --verify`, start (6 s,
  zero TCP connections) and purge removal in throwaway Ubuntu 24.04 and
  Debian 13 containers, and grype 0.121.1 over the source SBOM (0 findings).
- Windows: the tag's `windows-release` run `47055043452` packaged
  `KlipaPlayer-0.1.7.0-x64.msix` with the Partner Center identity (artifact
  `windows-store-msix-0.1.7.0-47055043452`, ID `15693629042`, 57,374,527 bytes,
  MSIX SHA-256
  `85f059c5ac363670399676dc3f00d5bc70e5477574127442049619cdab82ab5f`). 217
  tests passed (4 skipped), HTTPS TLS probe passed, and its test-signed copy
  installed, started with zero TCP connections, left no package data after
  removal, and passed WACK (overall PASS).
- Partner Center submission (2026-12-06): Submission 2 submitted to Microsoft
  Store certification for `9N20B60FQ5XP`, uploaded and validated
  `KlipaPlayer-0.1.7.0-x64.msix` (`0.1.7.0` x64, replacing `0.1.4`; SHA-256
  `85f059c5…2ab5f` verified at destination) with all 11 locale "What's new"
  notes from `packaging/windows/store/listing/*/release_notes.txt`. Passed
  Microsoft Store certification (including `runFullTrust`) the same day; owner
  authorized manual release and **Publish now** was triggered on 2026-12-06
  (`Update in publishing`, rolling out to Microsoft Store).
- Publication was verified in Partner Center on 2026-12-06. Submission 2
  showed **In Microsoft Store** for version 0.1.7.0. The public listing also
  responded successfully.
- Not run: the parser fuzz (no parser changed), the GPU media matrix, a Wayland
  session, and an in-place MSIX upgrade from 0.1.4.

## Status update: 2026-11-27, v0.1.6

Cut on 2026-11-27 with the owner's explicit approval ("Luz verde trabaja"),
shipping phone-to-desktop source transfer (`aafac6e`, `6dc0e2b`) together with
the 0.10 interface so Windows Partner Center can jump directly from `0.1.4` to
`0.1.6` in one submission.

- Tag `v0.1.6` (annotated, unsigned) resolves to
  `0c148c081ce7ea2d57781002dc0ae9aa290b83d3`, the `main` HEAD it was cut from.
  CI passed on that commit on `windows-latest` (run `45961606254`).
- Linux: the GitHub release "Klipa Player 0.1.6 (Linux amd64)" is published and
  is the latest. Assets: `klipa-player_0.1.6-1_amd64.deb` (9,946,916 bytes,
  SHA-256 `87e9d265e8a495f8ff35b11bbdc2c68543ab80ea83017b61f95a46b3c3d2492f`),
  `SHA256SUMS.txt`, `sbom-source.cdx.json` (syft 1.57.2, 144 components) and
  `THIRD_PARTY_NOTICES.md`. klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.6-1_amd64.deb`; older packages (`0.1.1`,
  `0.1.2`, `0.1.3`, `0.1.5`) stay served and the site's `SHA256SUMS.txt` lists
  all five (klipa-web OPERATIONS row 40). The site's `THIRD_PARTY_NOTICES.txt`
  is unchanged: the 0.1.6 bundle's Flutter `NOTICES.Z` decompresses
  byte-identically to 0.1.5's (`1,445,766` bytes).
- Gates run: `dart format --output=none --set-exit-if-changed lib test tool`
  (60 files, 0 changed), `flutter analyze` (0 issues), `flutter test` (157
  passed, 3 skipped as Windows-only), Store listing check (11 locales pass),
  `flutter build linux --release`, `tool/package_linux.sh` (`SOURCE_DATE_EPOCH`
  `1795766013`, two packagings of one commit gave identical SHA-256), install,
  start (6 s, zero TCP connections) and purge removal as root in throwaway
  Ubuntu 24.04 and Debian 13 containers, and grype 0.121.1 over the source SBOM
  (no vulnerabilities found).
- Windows: the tag's `windows-release` run `45961609515` packaged
  `KlipaPlayer-0.1.6.0-x64.msix` with the Partner Center identity (artifact
  `windows-store-msix-0.1.6.0-45961609515`, ID `15181093983`, 57,194,207 bytes,
  MSIX SHA-256
  `07da16613b3b8ac2ac27771ba0da505c2e2a51360c886777d032c9ff0c252122`). 156 tests
  passed (4 skipped), HTTPS TLS probe passed, and its test-signed copy
  installed, started with zero TCP connections, left no package data after
  removal, and passed WACK (overall PASS).
- Not yet done: Partner Center submission of `KlipaPlayer-0.1.6.0-x64.msix`
  with the 0.1.6 `packaging/windows/store/listing/*/release_notes.txt` text
  (owner-only web upload). Until submitted, the Store serves 0.1.4.
- Not run: the parser fuzz (no parser changed), `tool/validate_linux_install.sh`,
  the GPU media matrix, a Wayland session, and an upgrade from the 0.1.4 MSIX.

## Status update: 2026-11-22, v0.1.5

Cut on 2026-11-22 with the owner's explicit approval ("Windows y linux publica
cuando quieras"), to ship the 0.10 interface (`2e12c64`) on both platforms.

- Tag `v0.1.5` (annotated, unsigned) resolves to
  `b658a3b023c81e27ccdb3403d8e17bb7a3a753f8`, the `main` HEAD it was cut from.
  CI passed on that commit on `windows-latest` (run 45031326841).
- Linux: the GitHub release "Klipa Player 0.1.5 (Linux amd64)" is published and
  is the latest. Assets: `klipa-player_0.1.5-1_amd64.deb` (9,929,488 bytes,
  SHA-256 `dedd6737264d917350d6f42be2b5b8047d9424fad51b0fdca800b719110f2316`),
  `SHA256SUMS.txt`, `sbom-source.cdx.json` (syft 1.51.1, 144 components) and
  `THIRD_PARTY_NOTICES.md`. klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.5-1_amd64.deb`; the older packages stay
  served and the site's `SHA256SUMS.txt` lists all four (klipa-web OPERATIONS
  row 37). The site's `THIRD_PARTY_NOTICES.txt` is unchanged: the 0.1.5
  bundle's Flutter `NOTICES` is byte-identical to 0.1.3's.
- Gates run: format, analyze and `flutter test` (151 passed, 3 skipped as
  Windows-only), the Store listing check (11 locales), `flutter build linux
  --release`, `tool/package_linux.sh` (two packagings of one commit gave one
  SHA-256), install, start (6 s, zero TCP connections) and removal as root in
  throwaway Ubuntu 24.04 and Debian 13 containers, and grype 0.121.1 over the
  source SBOM (no findings).
- Windows: the tag's `windows-release` run 45032738440 packaged
  `KlipaPlayer-0.1.5.0-x64.msix` with the Partner Center identity (artifact
  `windows-store-msix-0.1.5.0-45032738440`, 57,128,563 bytes, SHA-256
  `3a986dbd88a204841e0745b955fd720bdf88df5f743ca6bd777a9078d4ace5c9`). Its
  test-signed copy installed as
  `KlipaPlayer.KlipaPlayer_0.1.5.0_x64__s6nebh57ks44p`, started with zero TCP
  connections, played the HTTPS probe with TLS verification on, left no package
  data after removal and passed WACK (overall PASS). The Store screenshots in
  its `smoke/` folder show the 0.10 interface.
- Not yet done: the Partner Center submission of that MSIX, with the 0.1.5
  "What's new" text of `packaging/windows/store/listing/*/release_notes.txt`
  and the new screenshots. The owner set it for 2026-11-23. Until then the
  Store serves 0.1.4.
- Not run: the parser fuzz (no parser changed), `tool/validate_linux_install.sh`,
  the GPU media matrix, a Wayland session, and an upgrade from the 0.1.4 MSIX.

## Status update: 2026-11-03, Windows through the Microsoft Store

Windows ships as an MSIX through the Microsoft Store (D-0024). Version 0.1.4
is the first submission: its package went to Partner Center on 2026-11-03,
set to "Publish this submission manually". It passed certification and has
been live since 2026-11-04 14:19 UTC as Store ID `9N20B60FQ5XP` (klipa-web
`infra/server/docs/OPERATIONS.md`, row 26). This record reached `main` only
on 2026-11-22, with 0.1.5.

- The media runtime is the GitHub release `media-runtime-v1`, a build input
  that is not marked latest. `windows-media-runtime.zip` (SHA-256
  `091dc868570039ad5606d26af077fc75799366c15cfabc656930b90ddc12cb9f`) holds
  `libmpv-2.dll` (SHA-256
  `80c74bae1a0d158ceae7f04002a08929dc06126913c2a4a5d27a84da8303cfc8`), built
  by run 41506945975 at `dded8e6` and pinned in
  `third_party/windows-media/media-runtime-v1.sha256`. Its evidence was
  reviewed: 41 imports, all Windows system libraries or the Universal CRT;
  FFmpeg "LGPL version 3 or later" with TLS through Schannel; mpv
  `-Dgpl=false`; no GPL package in the 53-package dependency closure; license
  text for every compiled component; and a corresponding-source archive
  (SHA-256 `2e658b6da50831a3d2ace8ed291179e24867ed3107a05e9c7a44ade87c6bd112`)
  with the source of all 55 compiled components.
- That review changed the profile: libarchive's LZO support, Little CMS's
  fast_float and threaded plugins and FFmpeg's libzvbi teletext decoder were
  GPL and are gone (DVB subtitles stay, teletext subtitles do not), and
  FFmpeg's TLS moved from OpenSSL to Schannel.
- With OpenSSL, or the mbedTLS of the pub package's DLL, FFmpeg has no CA
  store on Windows, so with the player's `tls-verify=yes` every HTTPS stream
  failed its handshake. `tool/probe_windows_libmpv.ps1` now gates every
  Windows release on playing an HTTPS test stream with verification on.
- `windows-release` run 41622468979 at `a8ddc11` (dispatched on
  `feat/windows-store-msix`, placeholder identity, no "Support Klipa" link)
  built and tested the release bundle with `media-runtime-v1`, passed the
  probe and packaged `KlipaPlayer-0.1.4.0-x64.msix` (57,121,711 bytes,
  SHA-256 `f41558f8b1ba15d7910725699375ee8096565fc74d1817f3ad4d1d097bf7637e`).
  A test-signed copy installed on `windows-latest`, started with zero TCP
  connections, played Big Buck Bunny for the listing screenshots, left no
  package data after removal, and passed the Windows App Certification Kit
  (overall PASS). Two optional tests report FAIL: Archive files usage, for
  Flutter's `NOTICES.Z`, and Blocked executables, for references to
  `CreateProcessW`, `ShellExecuteW` (opening klipa.tv in the browser) and
  strings such as "cmd" in Flutter, ANGLE and libmpv. A third, Debug
  configuration, failed on ANGLE's debug `zlib.dll` in runs 41597786817 and
  41620878537, until `a8ddc11` left that DLL out.
- The submitted package comes from `windows-release` run 41627354856, a
  dispatch on `main` at `06c56ce` after `ci` run 41626484039 passed, with
  the Partner Center identity of `packaging/windows/msix/store-identity.json`
  (`KlipaPlayer.KlipaPlayer`, `CN=785DBEC0-8C8A-4A32-98B9-B557264BD63D`,
  publisher display name "Klipa Player", package family name
  `KlipaPlayer.KlipaPlayer_s6nebh57ks44p`). Artifact
  `windows-store-msix-0.1.4.0-41627354856`: `KlipaPlayer-0.1.4.0-x64.msix`,
  57,121,689 bytes, SHA-256
  `54cafc69c90087eee904a2234ab4f07f3987f28b1fa8d3df49980e8b32ce02dd`. Its
  test-signed copy installed under that package family name, started with
  zero TCP connections and passed WACK (overall PASS, the same two optional
  FAILs). Two runs of the same commit do not give the same MSIX (run
  41625233963 at `06c56ce` packaged 57,121,695 bytes, `77441bb5…`), so this
  hash, not the commit, names the uploaded file.
- Not verified: a Windows 10 or 11 client with a GPU (the runner is Windows
  Server and draws video in software), an upgrade from one MSIX to the next,
  and Store certification.
- The MSIX takes its version from `pubspec.yaml`. 0.1.3 is the Linux release
  cut from `cb418ca` (below), before the Store commits, so the first Store
  version is 0.1.4 (`0.1.4.0` in the package) and one version keeps naming
  one source tree: a Linux 0.1.4, if one is cut, comes from the commit the
  submitted MSIX was built from.
- The "Support Klipa" link (D-0025) is out of the app until
  `https://klipa.tv/support/` is live (GitHub Sponsors is under review):
  reverting the commit that took it out brings it back, and that page must be
  live before any release built from a tree that has it.
- The steps left to the owner in Partner Center are in
  `packaging/windows/store/README.md`.

## Status update: 2026-11-03, v0.1.3

Cut on 2026-11-03 with the owner's explicit approval, to ship one fix:
https sources were sent as cleartext HTTP to port 443 in 0.1.1 and 0.1.2
(`d9819bb` on the Windows branch, cherry-picked to `main` as `1ec57b2`).

- Tag `v0.1.3` (annotated, unsigned) resolves to
  `cb418caf1f485dd7807c536538d00833ee98ac03`, the `main` HEAD it was cut from.
  CI passed on that commit on `windows-latest` (analyze, Windows release build,
  tests).
- The GitHub release "Klipa Player 0.1.3 (Linux amd64)" is published and is the
  latest. Assets: `klipa-player_0.1.3-1_amd64.deb` (9,925,536 bytes, SHA-256
  `d9a55d1e2a9de4ee48ead87aa18ff31de1cdc511f5c3e0243d06e73cae0d4f76`),
  `SHA256SUMS.txt`, `sbom-source.cdx.json` (syft 1.51.1, 139 components) and
  `THIRD_PARTY_NOTICES.md` (unchanged).
- klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.3-1_amd64.deb`. The 0.1.1 and 0.1.2
  packages stay served for links already published, and the site's
  `SHA256SUMS.txt` lists all three. The site's `THIRD_PARTY_NOTICES.txt` is
  unchanged: the 0.1.3 bundle's Flutter `NOTICES` is byte-identical to 0.1.2's.
- Gates run: format, analyze and `flutter test` (151 passed, 3 skipped as
  Windows-only), a download of two live https playlists (klipa.tv and
  raw.githubusercontent.com) through `BoundedHttpClient` from the release
  commit, `flutter build linux --release`, `tool/package_linux.sh`
  (`SOURCE_DATE_EPOCH` 1793691169, from the commit), install, start (6 s, zero
  TCP connections) and removal as root in throwaway Ubuntu 24.04 and Debian 13
  containers, and grype 0.121.1 over the source SBOM (no findings).
- Not run: the parser fuzz (no parser changed), `tool/validate_linux_install.sh`,
  the GPU media matrix and a Wayland session.
- The tag started `windows-release` (run 41599519799). With `media-runtime-v1`
  now published it staged the runtime and built the Windows bundle, then stopped
  at "Submit application signing request to SignPath": the repository has no
  SignPath secrets. Nothing for Windows was signed or
  published.
- The package does carry its revision (`Source-Revision` and
  `/usr/share/doc/klipa-player/SOURCE_REVISION`, since the 2026-09-16 packager);
  the v0.1.2 notes saying it embeds no commit were wrong.

## Status update: 2026-10-26, v0.1.2

Cut on 2026-10-26 with the owner's explicit approval.

- Tag `v0.1.2` (annotated, unsigned) resolves to
  `f46d373eda41836458fcb0e7177cce104bd0f131`, the `main` HEAD it was cut from.
  CI passed on that commit on `windows-latest` (analyze, Windows release build,
  tests).
- The GitHub release "Klipa Player 0.1.2 (Linux amd64)" is published and is the
  latest. Assets: `klipa-player_0.1.2-1_amd64.deb` (9,925,006 bytes, SHA-256
  `55ab6eeab13a204d1e6d1dc387da37dc0f66a65cee17aa970d84528484f3f349`),
  `SHA256SUMS.txt`, `sbom-source.cdx.json` (syft 1.51.1, 139 components) and
  `THIRD_PARTY_NOTICES.md`.
- klipa.tv serves the same bytes at
  `/downloads/desktop/klipa-player_0.1.2-1_amd64.deb`. The 0.1.1 package stays
  served for links already published, and the site's `SHA256SUMS.txt` lists
  both. The site's `THIRD_PARTY_NOTICES.txt` is the 0.1.2 bundle's Flutter
  `NOTICES`, as for 0.1.1.
- Gates run: format, analyze and `flutter test` (150 passed, 3 skipped as
  Windows-only), `flutter build linux --release`, `tool/package_linux.sh`
  (`SOURCE_DATE_EPOCH` 1793025978, from the commit), install, start (6 s, zero
  TCP connections) and removal as root in throwaway Ubuntu 24.04 and Debian 13
  containers, and grype 0.121.0 over the source SBOM (no findings).
- Not run: the parser fuzz (no parser changed), `tool/validate_linux_install.sh`,
  the GPU media matrix and a Wayland session.
- The tag started `windows-release`, which stopped at "Stage vetted Windows
  media runtime" as it did for `v0.1.1`: the `media-runtime-v1` asset does not
  exist yet. Nothing for Windows was signed or published.
- Since `3937dd1` the visual references are kept for Linux only; Windows runs
  every other test.

## Status update — 2026-09-12

Verified on a Linux host against `origin/main` and against the live production
download; a passing local build is not a release approval.

- One release has been cut. Tag `v0.1.1` exists on `origin` (annotated tag
  object `0e90a324a5d5edcf6c96c1b69131ad30ed155bff`) and resolves to commit
  `491d3f9c0a39ce0ba0be3f12f34c294847734f78`, which is the current `main` HEAD
  and `origin/main`. The GitHub release "Klipa Player 0.1.1 (Linux amd64)" is
  published, not a draft, and not marked pre-release. Its assets are
  `klipa-player_0.1.1-1_amd64.deb` (10,130,232 bytes), `SHA256SUMS.txt`
  (97 bytes), `sbom-source.cdx.json` (154,003 bytes), and
  `THIRD_PARTY_NOTICES.md` (2,607 bytes).
- The artifact served in production
  (`klipa.tv/downloads/desktop/klipa-player_0.1.1-1_amd64.deb`) returns HTTP 200
  and 10,130,232 bytes with SHA-256
  `d9ce557bcbc4908c858a7cfc1039aadf5d934cc4aecfee1e34333b734a9a3f51`.
- The copy published under the website's desktop download directory, the live
  production download, and the `v0.1.1` release asset are the same bytes:
  10,130,232 bytes and that same SHA-256. The `SHA256SUMS.txt` published beside
  the site artifact contains that hash and `sha256sum -c` succeeds; the
  `SHA256SUMS.txt` attached to the `v0.1.1` release carries the same line.
- Repository validation passes locally on Flutter 3.44.6 / Dart 3.12.2:
  `dart format --output=none --set-exit-if-changed lib test` (55 files,
  0 changed), `flutter analyze --fatal-infos --fatal-warnings` (No issues
  found), and `flutter test` (139 passed, 3 skipped as Windows-only).

### Traceability: partly closed by the tag, still not embedded

The released `.deb` carries no commit or revision provenance inside it.
`dpkg-deb -f` reports `Package: klipa-player`, `Version: 0.1.1-1`,
`Architecture: amd64`, a dependency list, and a description — no `Source:`, no
`Built-Using:`, and no revision field. Its control archive holds only `control`
(418 bytes): no `md5sums`, no changelog, no build metadata. The payload listing
contains no `.buildinfo`, SBOM, or revision file, and a repository-wide search
finds no occurrence of the commit SHA inside the package. The only embedded
version data is `data/flutter_assets/version.json`, which records an app name,
`version` 0.1.1, `build_number` 1, and no commit.

What moved when the release was tagged: the previous status recorded that the
served 0.1.0 artifact could not be attributed to a source revision because the
`0.1.0+1` version string was carried by 30 commits. `version: 0.1.1+1` in
`pubspec.yaml` now occurs in exactly one commit in this repository's history
(`491d3f9c0a39ce0ba0be3f12f34c294847734f78`), and tag `v0.1.1` resolves to that
same commit, so the released version string identifies a single revision and
the release record links the published SHA-256 to it.

What is still not established: that linkage rests on the tag/version convention
and on the published `SHA256SUMS.txt`, not on anything inside the `.deb`.
Nothing in the package shows which commit produced it, so a rebuild from a
different tree carrying `version: 0.1.1+1` would be indistinguishable from the
released artifact by inspection alone. The `v0.1.1` tag is an unsigned
annotated tag (`git verify-tag` reports "no signature found"), and the Linux
artifact is published unsigned, with no detached `.deb.asc`. Supply-chain
provenance therefore still depends on the release record itself; any future
release artifact must embed, or verifiably build from, the revision it claims
before its provenance can be called established.

### Blockers

Owner-gated (no engineering action can clear these):

- Approval of the release destination and audience.
- `SIGNPATH_API_TOKEN` and `SIGNPATH_ORGANIZATION_ID` repository secrets, plus
  the maintainer's manual approval of each signing request in the SignPath web
  UI.
- Explicit approval before pushing a `v*` tag or creating a release.

Engineering-gated. Measured on 2026-09-20, "need hardware not available on the
current development host" was the wrong description of most of this list:

- Corrupt-media and repeated channel-switch coverage across the documented
  Intel/AMD/NVIDIA matrix, including HLS and MPEG-TS. Re-measured: an Intel GPU
  is present and usable; an NVIDIA GPU is present but unusable because
  `nvidia-smi` fails with a driver/library version mismatch, so the NVIDIA leg
  cannot be run here today; no AMD device is present. The NVIDIA leg is blocked
  by a driver problem and the AMD leg by the absence of the device, while the
  Intel leg is not hardware-blocked at all. What is still missing across the
  whole matrix is the media corpus and the per-vendor coverage.
- No Windows host or VM is available here, so install, upgrade and zero-network
  clean-launch validation on Windows 10/11 has not been run. The only Windows
  coverage in this repository is CI (`.github/workflows/ci.yml` builds the
  Windows release bundle on `windows-latest`, and `windows-release.yml`), and a
  CI build is not an install onto a clean Windows machine.
- The container engine of `tool/validate_linux_install.sh` cannot run here: the
  Docker client is installed but the daemon socket is permission-denied for the
  user running the check, so the tool refuses that engine and exits non-zero
  instead of skipping it. The Debian/Ubuntu legs are covered by the same tool's
  `rootfs` engine, measured in the 2026-09-20 status update below.
- The old "install and upgrade validation on clean Debian/Ubuntu VMs" item is
  partly answered by that same run, which measures the package against four
  supported releases. It is not a VM install, and a VM run has not been done.

## Status update — 2026-09-16: the Linux packager is deterministic and self-attributing

Verified on 2026-09-16 on a Linux host (`dpkg-deb` 1.23.7, `zstd` 1.5.7, 16
processors) against the tree carrying this section, reusing the existing
`build/linux/x64/release/bundle`. This closes the engineering half of the
attribution gap for future artifacts. It does not change the published release,
and it does not make the published bytes reproducible; see the warning below.

### Triage: the two 0.1.1 artifacts differ in packaging, not in payload

The local `dist/linux/klipa-player_0.1.1-1_amd64.deb` (10,132,352 bytes) and the
published/served artifact (10,130,232 bytes, SHA-256
`d9ce557bcbc4908c858a7cfc1039aadf5d934cc4aecfee1e34333b734a9a3f51`) were
compared by unpacking both (`ar x`, decompress the member tars) and hashing every
entry: paths, modes, sizes, symlink targets, and per-file SHA-256 are **identical**
in both, and in two fresh repackages of the on-disk bundle. The 2,120-byte gap is
therefore packaging non-determinism, not a rebuild of the application bundle.

Two consecutive runs of the previous packager over that one bundle produced
different artifacts — 10,130,270 bytes
(`9bf15300870e5e8a5b7c173ff3257d33ceedeae97d8d27fe36ea1e2eee920d3c`) and
10,130,128 bytes
(`284b80d79d3560f219f6be096bd13f0f362db8efef00d7d79368edba3e7ae0bc`) — the
first difference at byte 33, inside the mtime field of the first ar member
header. The payload was unchanged between them.

### What changed

`tool/package_linux.sh` now pins `SOURCE_DATE_EPOCH` (derived from the commit,
integer-validated, with an explicit override for tagged rebuilds), normalises
every staging mtime to that epoch as its last write before packaging, and pins
the compressor to `--uniform-compression -Z zstd -z 19 --threads-max=1`. Two
consecutive runs over the same commit and bundle now yield one hash
(`d4f73f39b9450020749468918338e1b7fb9d3f25e0ae1a90d15a6ef0a1ae08d2`), `cmp`
reports no difference, and all 53 `data.tar` plus 2 `control.tar` entries carry
a single mtime equal to the epoch. The recipe and the empirically determined
zstd default are recorded in `docs/packaging.md`.

The package also identifies its source revision: `Source-Revision` in the
`control` member and `/usr/share/doc/klipa-player/SOURCE_REVISION` in the
payload.

This establishes **packaging** determinism, not build determinism: both runs
reused an existing Flutter release bundle. Reproducing a `.deb` from source still
requires reproducing the Flutter/Dart build that produces that bundle.

### The published `v0.1.1` artifact is not reproducible and must not be republished

The published artifact was built by the previous packager. Its bytes are
unchanged and remain the released artifact; the checksum recorded above stays
the authority for it. A rebuild of `v0.1.1` with the current packager will
**not** reproduce `d9ce557b…`: the package carries an additional payload file and
control field, its member mtimes are the commit's timestamp rather than the wall
clock, and its compressor flags are now explicit. No release should be re-cut or
re-uploaded on the expectation that the published hash can be regenerated.

A fixed compressor level and thread count remove build-host variation. They do
not remove toolchain-version variation: a different `libzstd` or `dpkg` produces
a different, self-consistent stream. Published checksums should therefore be
recorded together with the packaging toolchain that produced them.

## Status update — 2026-09-20: the Linux .deb measured on clean Debian and Ubuntu systems

Verified on 2026-09-20 on a Linux development host (`dpkg` 1.23.7,
`bubblewrap` 0.11.1), from two complete runs of
`tool/validate_linux_install.sh` against the tree at commit
`374f7e3bccdba15d9bf6fbc9f23b94bb79b8f867`, which is the revision the package
under test was built from; this section and the tool are committed on top of it.
Nothing was published, tagged, signed or uploaded, and this section changes no
artifact: the published `v0.1.1` bytes stay exactly as published.

The tool builds a clean base system for each release out of *that release's own
archive*: it resolves the package's dependency closure with `apt-get` against an
empty dpkg status, adds the release's Essential packages (apt omits those by
design, because it assumes a running system already has them), extracts the
closure into a private root filesystem, configures it with that release's own
dpkg running inside the root under `bubblewrap`, then installs the `.deb` under
test, inspects the installed layout, embedded provenance and dynamic links,
executes the binary under Xvfb inside the root, removes it again, and exercises
the upgrade path. It also verifies after each leg that the host's own dpkg and
loader state was unchanged. It is not a virtual machine: it is the same package
set a clean system of that release would have. It can therefore say nothing
about real hardware, a real kernel configuration or a real display.

Package under test: `klipa-player` 0.1.1-1, 10,132,798 bytes, SHA-256
`8432837a08372a88ba5f955ba79988c5a025fa36020b31fbb77c0f2f5f59f05d`.

### Result per release

- **Debian 12 (bookworm, glibc 2.36)** — FAIL. The release publishes every
  declared dependency (`libgtk-3-0` 3.24.38-2~deb12u3, `libmpv2` 0.35.1-4,
  `libsecret-1-0` 0.20.5-3) and resolves a 362-package closure on a clean
  bookworm system. The package installs and reaches `install ok installed`; all
  53 owned paths are present, of which 28 are files; the embedded
  `Source-Revision` names this commit; removal leaves no packaged file behind (28
  files removed, 8 owned directories retained, as dpkg intends); and the upgrade
  path `0.1.1-0` to `0.1.1-1` moves the version while keeping an identical path
  set and byte-identical file contents. What fails is the payload itself: the
  bundled `libflutter_secure_storage_linux_plugin.so` requires `GLIBC_2.38` and
  bookworm provides 2.36, so the loader refuses to start the program there,
  reporting "version `GLIBC_2.38' not found". No other ELF object in the package
  needs more than `GLIBC_2.34`.
- **Debian 13 (trixie, glibc 2.41)** — PASS. `libgtk-3-0` is published as
  `libgtk-3-0t64` 3.24.49-3, which the declared alternative covers, alongside
  `libmpv2` 0.40.0-3+deb13u1 and `libsecret-1-0` 0.21.7-1; the closure is 349
  packages and 348 reach `install ok installed`. Every NEEDED library resolves,
  the binary starts under Xvfb inside the clean root and is still running when
  the check's timeout fires, and removal and the upgrade transition both pass.
- **Ubuntu 22.04 (jammy, glibc 2.35)** — UNSUPPORTED, and not by the package's
  contents. jammy publishes `libgtk-3-0` 3.24.33-1ubuntu1 and `libsecret-1-0`
  0.20.5-2 in `main universe`, but **no `libmpv2`**; it ships `libmpv1`, so the
  declared `Depends` cannot be satisfied on that release at all. This is a
  distribution-support limit of the package's metadata.
- **Ubuntu 24.04 (noble, glibc 2.39)** — PASS, on the same basis as Debian 13:
  `libgtk-3-0` is published as `libgtk-3-0t64` 3.24.41-4ubuntu1, with `libmpv2`
  0.37.0-1ubuntu4 and `libsecret-1-0` 0.21.4-1build3. The closure is 357 packages
  and 356 reach `install ok installed`; every NEEDED library resolves, the binary
  starts and stays running, and removal and the upgrade transition pass.

Both runs produced this same verdict for every release, with process exit status
1: Debian 12 FAIL, Debian 13 PASS, Ubuntu 22.04 UNSUPPORTED, Ubuntu 24.04 PASS.
Each run rebuilt every root filesystem from empty (the downloaded archives are
cached between runs; nothing about the base systems is), and each verified that
the host's dpkg and loader state was unchanged.

### Defect recorded, not fixed here: this artifact needs glibc 2.38, and nothing says so

`klipa-player` 0.1.1-1 declares `Depends: libgtk-3-0 | libgtk-3-0t64, libmpv2,
libsecret-1-0`. No Debian control field can express a minimum glibc version, and
this package needs one, because one bundled plugin is built against `GLIBC_2.38`.
The measured consequences on this tree:

- On Debian 12 the package installs cleanly, every declared dependency is
  satisfied, the upgrade path works — and the program will not start.
- On Ubuntu 22.04 the declared `Depends` cannot be satisfied, so the glibc
  question does not even arise.
- Debian 13 and Ubuntu 24.04 both pass every check.

So the practical floor for this artifact is glibc 2.38, which is one supported
release higher than the packaging and its "supported Debian/Ubuntu" phrasing
imply. The remedy belongs to the bundle's build environment and the package
metadata — build that plugin against an older glibc, or state the floor where a
user can see it before installing. Neither is done here.

> **Correction, 2026-09-21.** One sentence above is wrong. A Debian control field
> *can* express a minimum glibc version: the 2026-09-21 status update below does
> it with `Depends: libc6 (>= 2.38)`, which a package manager enforces before it
> unpacks anything. What is true, and what the sentence was reaching for, is that
> the **published `v0.1.1` artifact carries no such field** and is not going to
> be rebuilt or republished to gain one.

### One observation about the declared dependency set

On a base system that satisfies the declared `Depends` and carries an X server
and a GL stack, the program aborted at startup with
`Couldn't open libGLESv2.so.2` until the release's `libgles2` was added to that
base system; with it present, the program starts and stays running. Flutter's GTK
embedder opens a GL ES library directly and none of the declared `Depends` pulls
one in. Recorded as an observation rather than a defect: a desktop installation
will normally already have one, which is why the check adds it explicitly.

### Which engine produced this, and which one could not run

These results come from the tool's `rootfs` engine. Its `docker` engine was not
exercised: the Docker client is installed on this host, but the daemon socket is
permission-denied for the user running the check, so the tool reports that engine
as unavailable and exits non-zero instead of skipping it. The `rootfs` engine
prints, with each run, the base-system properties it cannot reproduce; the group
ownership of base-system files is the material one.

## Status update — 2026-09-21: the package declares its glibc floor and its GL ES provider

Verified on 2026-09-21 on the same Linux development host (`dpkg` 1.23.7,
`bubblewrap` 0.11.1), with complete runs of `tool/validate_linux_install.sh` (the
`rootfs` engine) against the corrected metadata. **Nothing was published, tagged,
signed or uploaded, and no released byte changed**: the published `v0.1.1`
artifact (10,130,232 bytes, SHA-256
`d9ce557bcbc4908c858a7cfc1039aadf5d934cc4aecfee1e34333b734a9a3f51`) keeps the
control metadata it was built with and is not rebuilt to gain the new one. The
corrected metadata lands with the next release, whenever it is cut.

### Measured: the floor is `GLIBC_2.38` and the missing provider is `libgles2`

- Every ELF object in the packaged payload was read with `objdump -T`. The
  highest versioned glibc symbol any of them requires is **`GLIBC_2.38`**, in
  `lib/libflutter_secure_storage_linux_plugin.so`, and the two symbols are
  `__isoc23_strtoll` and `__isoc23_strtoull`. The next highest requirement in the
  package is `GLIBC_2.34` (the `klipa_player` executable, `libdartjni.so`,
  `libsqlite3mc.so`); `libflutter_linux_gtk.so` needs 2.18, and the remaining
  plugins need 2.2.5. One object sets the floor, and 2.38 is measured rather than
  rounded up.
- Measured against each release's published `libc6` with dpkg's own comparator:
  `dpkg --compare-versions 2.36-9+deb12u14 ge 2.38` fails (bookworm),
  `dpkg --compare-versions 2.35-0ubuntu3 ge 2.38` fails (jammy), while
  `2.41-12+deb13u4` (trixie) and `2.39-0ubuntu8` (noble) succeed. The floor sits
  between the two supported pairs.
- `libgles2` is the package that ships `/usr/lib/x86_64-linux-gnu/libGLESv2.so.2`,
  the SONAME the Flutter GTK embedder opens as the process starts. Confirmed by
  listing the archive on each release (bookworm 1.6.0-1, trixie 1.7.0-1+b2, noble
  1.7.0-1build1) and by the tool's own resolution check on all four legs,
  including jammy 1.4.0-1. The older alternative name `libgles2-mesa` is published
  only on bookworm and jammy, so it is not used.
- The two readings are recorded with their commands in `docs/packaging.md`.

### What changed, and what each release's apt does now

`packaging/linux/control.in`:

```
Depends: libgtk-3-0 | libgtk-3-0t64, libmpv2, libsecret-1-0, libgles2, libc6 (>= 2.38)
```

Each release's own `apt-get -s install` against an empty dpkg status (simulation
only: nothing is downloaded or installed by this test):

| release | before this change | with the corrected metadata |
| ------- | ------------------ | --------------------------- |
| Debian 12 bookworm | installs, then cannot start | refuses the install; the solver names `klipa-player:amd64 Depends libc6 (>= 2.38)`, exit 100 |
| Ubuntu 22.04 jammy | refuses (no `libmpv2`) | refuses on `libmpv2` — unchanged |
| Debian 13 trixie | installs and runs | resolves, `Inst libc6 (2.41-12+deb13u4)`, `Inst libgles2 (1.7.0-1+b2)`, exit 0 |
| Ubuntu 24.04 noble | installs and runs | resolves, `Inst libc6 (2.39-0ubuntu8)`, `Inst libgles2 (1.7.0-1build1)`, exit 0 |

The packaging path is otherwise untouched, and its determinism still holds: two
consecutive local builds of one commit
(`eec8867de1da0c2fe0cfe1f1bd2b2be672a2ac12`, `SOURCE_DATE_EPOCH` 1789927961),
both reusing the same existing release bundle, produced one artifact, 10,132,512
bytes, SHA-256
`2b750d90c292e46269baa1a0ea48ada54dd8a00805455795e9828df66cc2a0e7`, and `cmp`
reported no difference. That artifact is local and is not a release.

### The class is now checkable

`tool/validate_linux_install.sh` gained two checks, and both are exercised by the
same command that produced the results below:

- The declared `Depends` are evaluated **with their version constraints** against
  the release's own index, using `dpkg --compare-versions` and each release's
  published version. A release that publishes every declared *name* but no
  satisfying *version* is reported as `METADATA-UNSUPPORTED` - its own verdict,
  mapped into the unsupported exit class (process exit 2) - with the unmet floor
  named in the summary line. A release that does not publish a name at all stays
  `UNSUPPORTED`, so the 2026-09-20 jammy classification is unchanged.
- The closure of the package **alone** (before the leg's own X/GL runtime extras
  are added) is searched for an archive that actually ships `libGLESv2.so.2`.
  Finding none is a `FAIL`, with the abort message quoted in the verdict. The
  launch check cannot make this distinction on its own, because the extras it
  installs include `libgles2` and would mask the gap.

### Demonstrated in both directions, on a scratch copy

A copy of the tree was repackaged from the same release bundle with one
dependency removed at a time, and the tool was run against each build. The
committed tree was not touched.

| scratch `Depends` | leg | observed verdict |
| ----------------- | --- | ---------------- |
| `libc6 (>= 2.38)`, **no `libgles2`** | debian:13 | **FAIL** - "no package in the declared dependency closure ships `libGLESv2.so.2`", reported before the root filesystem is built; process exit 1 |
| **no floor**, with `libgles2` | debian:12 | **FAIL** - the closure check passes (`libgles2 (libgles2_1.6.0-1_amd64.deb) ships libGLESv2.so.2`), the package installs, and the leg then fails on the payload itself: "needs `GLIBC_2.38` ... (newer than 2.36)" and `version 'GLIBC_2.38' not found`; process exit 1 |
| `libc6 (>= 2.38)` **and** `libgles2` (the committed metadata) | debian:12 | **METADATA-UNSUPPORTED** - declared floor unmet, jammy-style name absence not involved; process exit 2 |
| the same committed metadata | debian:13 | **PASS** - the floor is met, `libgles2 (libgles2_1.7.0-1+b2_amd64.deb)` is found in the declared closure, and every later check runs at full level |

The second row is the reason the class needed a verdict of its own: without the
declared floor, that leg looks like a defect of a package that claims support for
the release it fails on.

### Verdict per release

`tool/validate_linux_install.sh --engine rootfs`, package under test the locally
rebuilt `klipa-player` 0.1.1-1 (10,132,512 bytes, SHA-256 `2b750d90…`):

| release | verdict | exit | evidence |
| ------- | ------- | ---- | -------- |
| Debian 12 bookworm | `METADATA-UNSUPPORTED` | 2 | declared floor unmet: bookworm publishes `libc6` 2.36-9+deb12u14, the package requires `libc6 (>= 2.38)` |
| Debian 13 trixie | `PASS` | 0 | install, layout, provenance, dynamic link, execution under Xvfb, uninstall and the upgrade transition all at full level |
| Ubuntu 22.04 jammy | `UNSUPPORTED` | 2 | `libmpv2` is not published in jammy `main universe` (the declared floor is unmet there too, and the verdict says so) |
| Ubuntu 24.04 noble | `PASS` | 0 | same basis as Debian 13 |

Process exit status is 2 (a release-support or declared-floor class, not a
package defect). The verdicts match the 2026-09-20 run for jammy, trixie and
noble; Debian 12 moved from `FAIL` to `METADATA-UNSUPPORTED` because the package
now states the requirement instead of being installed onto a system that cannot
run it. Full transcript: `dist/validation/report-20260921T191156Z.txt` (local and
git-ignored; the tool commits no report).

### What this does not establish

- It is not a virtual-machine install. The engine builds a private root
  filesystem from each release's own archive, which is a different check, and it
  says nothing about real hardware, a real kernel or a real display.
- It says nothing about Windows; there is no Windows host or VM here, and this
  change does not touch the Windows signing route.
- The published `v0.1.1` artifact's own behaviour is unchanged by this work: on
  Debian 12 it still installs and still cannot start. The fix is in the metadata
  the next package carries, not in the bytes already released.
- The container engine of the tool still cannot run on this host (the daemon
  socket is permission-denied), and it does not implement the two new checks; a
  container leg reports only `PASS` or `FAIL`.

## Automated gates completed locally

- Strict Flutter analysis and complete Windows/Linux test suites.
- Native Windows and Linux x64 release builds.
- Real per-user Windows and Debian/Ubuntu install, zero-network clean launch,
  and uninstall smoke tests.
- Deterministic release executable fuzzing for 20,000 M3U/XMLTV mutations and
  1,000 Xtream payloads.
- CycloneDX inventory of 123 locked Flutter/Dart components.
- SHA-256 and version inventory for every native release file.
- Current package advisory scan with zero high or critical matches.
- Optional Authenticode and detached GPG signing paths that do not accept or
  persist private-key passwords.

Re-run these gates from the exact proposed release commit. Generated reports
and artifacts under `dist` are local and ignored by Git.

## Engineering gates still open

- Run corrupt-media and repeated channel-switch tests on the documented Intel,
  AMD, and NVIDIA matrix, including HLS and MPEG-TS. Not hardware-blocked on
  Intel here; blocked on NVIDIA by a driver/library version mismatch and on AMD
  by the absence of any AMD device (measured 2026-09-20). The media corpus and
  the per-vendor coverage are missing regardless.
- Validate install, upgrade and zero-network clean launch on Windows 10/11.
  `windows-release` installs a test-signed MSIX on `windows-latest` (Windows
  Server), starts it with zero TCP connections and removes it; a Windows 10
  or 11 client and an upgrade between MSIX versions are still untested.
- Validate install and upgrade on a real supported Debian/Ubuntu VM or machine.
  The 2026-09-20 status update below measures a private root filesystem built
  from each release's own archive, which is a different check.
- The glibc floor recorded in the 2026-09-20 status update is now declared by the
  metadata a package built from this tree carries (`libc6 (>= 2.38)`, plus
  `libgles2` for the GL ES provider), and the check reports
  `METADATA-UNSUPPORTED` for a leg that cannot meet it. The published `v0.1.1`
  artifact keeps its old metadata and is not republished; see the 2026-09-21
  status update.

## Accepted product security decision

- Keep HLS/DASH support and trust each user-added provider or local playlist to
  choose playback network destinations. Import UI discloses that libmpv may
  follow nested media references outside the app validator. Media and metadata
  remain untrusted input; a validating proxy/sandbox is outside lightweight v1.

## Owner-provided release inputs

- Windows ships through the Microsoft Store, which signs the MSIX after
  certification. The owner's Partner Center account, the reserved name and
  its identity values (`packaging/windows/msix/store-identity.json`) are the
  inputs; `packaging/windows/store/README.md` lists the steps. The SignPath
  job (`docs/code-signing-policy.md`) stays off (`vars.SIGNPATH_ENABLED`) for
  a possible direct download later. A locally installed certificate
  thumbprint plus an approved HTTPS RFC 3161 timestamp URL remain an optional
  path for local, non-release packaging only.
- Optional Linux signing-key fingerprint and, if using APT, a separately signed
  repository-metadata workflow.
- `hello@klipa.tv` is the monitored private security and package contact.
- Final first-party source-license posture and Klipa trademark approval.
- Explicit approval before pushing a `v*` release tag, uploading artifacts
  outside the release workflow, or creating store/repository listings.

## Windows media runtime gate

- Build `libmpv-2.dll` with `tool/build_windows_media.sh --archive-source`.
- Confirm mpv GPL mode is disabled; FFmpeg is LGPLv3-compatible with TLS
  through Schannel; GPL, nonfree, the Vulkan loader, and unused
  scripting/plugin branches are absent from the profile, and
  `lgpl-graph.txt` lists no GPL package in mpv's dependency closure.
- Verify the staged SHA-256 files, PE import inventory, source revisions,
  licenses, toolchain versions, and corresponding-source archive.
- Build and test the release bundle through `tool/build_windows.ps1`; it must
  reject a missing or hash-mismatched vetted runtime.
- Keep the corresponding-source archive in the runtime's release
  (`media-runtime-v<n>`) for as long as any distributed MSIX ships that DLL.
