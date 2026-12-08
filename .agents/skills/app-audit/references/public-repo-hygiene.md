# Writing audits for a public repo

`docs/app-audits/` is **TRACKED** in a **PUBLIC** repository (`/docs/*` is
otherwise gitignored because a personal app list is a software fingerprint).
Everything written here gets pushed and remains reachable by commit SHA even
after a rewrite — apply these rules while drafting, not as an afterthought.

`scripts/check_app_audits.py` enforces the phrasing rules in `make test`.

## Never write

- Absolute paths containing an account name (`/Users/<name>/…`). Use `~/…`.
  (`/Applications/Foo.app` is fine.)
- Emails, account names, licence keys, order/receipt numbers, tokens, cookies,
  session IDs, serial numbers, or machine UUIDs/device IDs.
- IPs, hostnames, LAN topology, Wi-Fi names, VPN/tailnet names, node names.
- Enterprise software identifying an employer (corp VPN/IM, internal builds).
- The owner's purchase/subscription state ("我买了 Pro", "试用还剩 N 天").
- Machine-inventory wording (`已安装版本`, `本机已装`, `installed on this machine`,
  `~/Applications/<App>`). Always use **观测版本**.

## Three subtle shapes that slip through

1. **Revealing which channel a machine runs:**
   - ✗ `KDDefaults.plist IncludeBetaBuilds=true → 本机在 beta`
   - ✓ `KDDefaults.plist IncludeBetaBuilds=true 时判定为 beta`
2. **First-person narrative of toggling a preference on someone's Mac:**
   - ✗ `stable 也已本机验证（临时翻 sparkleIncludePrereleases → --scan → 还原）`
   - ✓ `stable 已在真实 bundle 上验证（sparkleIncludePrereleases=false 时 --scan 结果=stable；验证用的临时改动已还原）`
3. **Incidental facts about the machine's proxy/environment:**
   - ✗ `SSLV3_ALERT_HANDSHAKE_FAILURE 系本机 MITM 代理拦截所致`
   - ✓ `经中间人代理探测该端点时会看到 SSLV3_ALERT_HANDSHAKE_FAILURE，那是端点拒绝被拦截，与 auth 无关；直连即 200`

## Keep

Observed version numbers, observation dates, HTTP status codes, captured
response bodies, vendor endpoints, regexes, vendor Team IDs, and the audited
app's bundle ID. Engineering comparisons to other apps ("跟 Chrome 一样走
Keystone") are fine; listing what else is installed ("本机还装了 X、Y、Z") is
not.

## Two judgement calls to raise with the user

- **First audit for an unsupported app:** for an app already in a registry, an
  audit adds no new disclosure; for an unsupported app, committing the file
  implies someone ran it. Ask before adding the first audit for an unsupported
  app.
- **`docs/app-audits/README.md`:** highest-risk file because it aggregates
  everything. Keep each row to app name, link, coverage, and date — never
  per-app local channel state or hand-over placeholders (`待主会话` fails
  `check_app_audits.py`).
