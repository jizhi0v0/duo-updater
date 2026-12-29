# Signed DMG redirects and release selection

Keep the public download gateways for [Comet, Foxmail and WhatsApp](https://github.com/jizhi0v0/duo-updater/issues/2789).
On 2026-12-29 UTC all three gateways returned the same release at check
and download. None of these samples justifies retaining a signed URL from
the check. A later release or a different rollout cohort could still diverge.

## Check against the downloaded app

On an Apple Silicon Mac, make a GET with redirects disabled using the
[probe's user agent](../../DuoUpdaterCore/Sources/DuoUpdaterCore/Sources/VendorProbeSource.swift).
Read the version from Location. Wait five seconds, then GET the **public
entry point** again and follow redirects. Compare both redirect versions
with the app inside the read-only image. Keep headers in memory and
discard signed URLs. Each second request ended in HTTP 200.

| Direct Mac release and public entry point | Both redirects | App identifier and Team ID | Marketing version (build) |
| --- | --- | --- | --- |
| [Comet stable, mac_arm64](https://www.perplexity.ai/rest/browser/download?channel=stable&platform=mac_arm64) | 307 · 159.0.8154.572 | ai.perplexity.comet · 7S8W4W365S | 159.0.8154.572 (8154.572) |
| [Foxmail for Mac](https://www.foxmail.com/mac/download) | 302 · 1.5.8.95111 | com.tencent.Foxmail · 5A4RE8SF68 | 1.5.8 (95111) |
| [WhatsApp Release](https://web.whatsapp.com/desktop/mac_native/release/?configuration=Release&src=whatsapp_downloads_desktop_page) | 302 · 27.1.19 after removing the filename prefix | net.whatsapp.WhatsApp · 57T9237FN3 | 27.1.19 (1139994972) |

All three main executables contained arm64 and x86_64. Security.framework's
`SecStaticCodeCheckValidity` returned success with the [verifier's](../../DuoUpdaterCore/Sources/DuoUpdaterCore/Install/SignatureVerifier.swift)
all-architectures, nested-code and strict flags on an unmodified ditto copy
of Comet and on the mounted Foxmail and WhatsApp apps. Separately, strict
command-line codesign rejected Finder metadata on Comet and passed on a
second copy after removing FinderInfo. Both copies passed the framework
check. No app was launched, installed or compared with a user's installed copy.

## What the redirects establish

- **Comet.** GET returned a versioned R2 path. HEAD redirected to example.com.
  Keep the shared stable GET gateway for both requests. The nominal deadline
  is the UTC signing time plus the lifetime in seconds, one hour here
  ([R2 presigned URLs](https://developers.cloudflare.com/r2/api/s3/presigned-urls/),
  [SigV4 query parameters](https://docs.aws.amazon.com/AmazonS3/latest/API/sigv4-query-string-auth.html)).
  [Sweep #920](https://github.com/jizhi0v0/duo-updater/issues/920) did observe
  153.0.8010.191 followed by 152.0.7977.197. The [last good sweep](https://github.com/jizhi0v0/duo-updater/blob/9c80a01ea/verify/baseline.json)
  and [first warning](https://github.com/jizhi0v0/duo-updater/blob/f587cdbac/verify/baseline.json)
  were about six hours apart. That leaves the time of the change unknown.
  The sweeps cannot establish that the earlier URL was still usable.
- **Foxmail.** The numeric `t` matched the HTTP Date to the second when
  interpreted as Unix time. This gives no reliable lifetime for `sign`.
  Preserve the exact marketing version and build checks even if only the
  build changes.
- **WhatsApp.** Interpreting `oe` as hexadecimal Unix seconds gave a time
  roughly four days ahead. We did not verify when the CDN stops accepting
  `oh`. Keep the filename conversion and exclude App Store copies.

Revisit reuse if a paired check and download disagree or acquisition fails
while the original link still works. Record the elapsed time, channel,
architecture and sealed versions. Before enabling reuse, test early refusal,
expiry, restart, missing metadata and a failed single gateway retry on Mac
and VM. Reject changes of copy, owner, channel, signer or release before
replacement. Keep automatic updates unchanged and report parser degradation
without storing or logging credentials.
