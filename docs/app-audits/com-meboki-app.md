# Meboki

## Update detection

The [direct release](https://github.com/mebokihq/meboki/releases) uses `com.meboki.app` with the [stable feed](https://meboki.com/api/appcast.xml). The feed embeds detailed HTML with sections. The GitHub release text contains only a summary and system requirements, so keep the feed notes.

## Version checks

The feed and public key matched in samples back to 1.0.0 (build 1).

The previous release 1.0.12 (build 13) and current release 1.0.13 (build 14) share Team ID `ZGB4G2275P`. The current executable supports `arm64` and requires macOS 14.0 or later.

Duo could already detect the update through the previous version’s embedded Sparkle feed.

In an Apple Silicon VM running macOS 27.2, `channel-verify` selected Sparkle. With the app closed, the signed Release CLI upgraded 1.0.12 to 1.0.13 in place. The bundle directory inode changed. The installed version and build matched the expected release, the Team ID stayed the same, and both copies passed strict signature and Gatekeeper checks. Duo then reported the app as up to date.

With 1.0.12 running, I repeated the upgrade. After `duo restart`, the old process had exited and the new process was still running 10 seconds later. The installed version and build remained unchanged during that interval.

## One-click installation

The feed selects the [full archive](https://github.com/mebokihq/meboki/releases/download/v1.0.13/Meboki-1.0.13.dmg). The current copy embeds EdDSA public key `ODDN11dLOyDtbfenCjaFm6ZuR+SLjgIPEkOTPr8SzZc=`.

In the closed and running trials, Duo downloaded the full 13,714,318-byte archive. That size matched the independent full-package check. The channel verifier found no applicable delta. Before launch, before the running upgrade and after restart, the app’s user cache and its `.sparkle` variant held no installer archive or app staged under `Installation`. Reuse of a staged download remains untested.

## Changelog

The changelog pane in `channel-verify` showed 1 version from the Sparkle feed, with 5 items for 1.0.13. Section headings included “Check German, Dutch, Italian and Spanish”, “Oxford comma, your way”.

```text
changelog pane  source structured: 1 entries; newest 1.0.13: 5 items, headings ["Check German, Dutch, Italian and Spanish", "Oxford comma, your way"]; first items ["Meboki can now check text in German, Dut", "A new switch in Settings › Writing decid", "New: German spelling for Switzerland: wi"]
```

## Nightly monitoring

The stable archive check is `install:sparkle:com.meboki.app:stable`. `duo verify-install --full` passed. This was the first archive observation.
