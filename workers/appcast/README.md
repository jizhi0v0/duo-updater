# updates.duoupdater.app

The Cloudflare Worker that serves DuoUpdater's Sparkle feed and estimates daily
installs. What it stores, and why that cannot identify anyone, is written at the
top of [`src/index.ts`](src/index.ts) and in the main README's *Privacy* section.

Releasing needs nothing here: `scripts/publish-release.sh` commits
`appcast.xml` to main and the Worker relays that file (cached for 60 s).

The same release PR publishes complete, dated Markdown files under
`changelog/published/`. The Worker serves them at `/changelog/<language>.md`.
Apply the updated path allowlist below when upgrading the existing deployment.

## First deploy

```sh
npm install
npx wrangler login
npx wrangler d1 create duoupdater-appcast   # put the id in wrangler.jsonc
npx wrangler d1 migrations apply duoupdater-appcast --remote
openssl rand -hex 32 | npx wrangler secret put HASH_KEY
npx wrangler deploy
```

`HASH_KEY` is never needed again and need not be saved anywhere.

Then, in the dashboard for the `duoupdater.app` zone, add two WAF rules. They
run before the Worker, so what they stop never counts against its daily
request allowance:

- **Custom rule, Block**: `http.host eq "updates.duoupdater.app" and
  (not http.request.uri.path in {"/appcast.xml" "/changelog/en.md" "/changelog/de.md"
  "/changelog/es.md" "/changelog/fr.md" "/changelog/it.md" "/changelog/ja.md"
  "/changelog/pt-BR.md" "/changelog/ru.md" "/changelog/tr.md" "/changelog/zh-Hans.md"
  "/changelog/zh-Hant.md"} or not http.request.method in
  {"GET" "HEAD"})`. A new hostname is crawled by vulnerability scanners within
  minutes, and every request they send would otherwise invoke the Worker.
- **Rate limiting rule, Block**: host `updates.duoupdater.app`, same IP, more
  than 20 requests in 10 seconds. Sparkle checks once an hour.

## Reading the numbers

```sh
# Finished days
npx wrangler d1 execute duoupdater-appcast --remote --command \
  "SELECT day, sum(installs) AS installs FROM daily GROUP BY day ORDER BY day DESC LIMIT 30"

# Today so far (occupied buckets per version, before the linear-counting correction)
npx wrangler d1 execute duoupdater-appcast --remote --command \
  "SELECT version, count(*) FROM buckets GROUP BY version"
```

A Mac that updates during the day is counted under both versions, so the
per-day sum can run slightly high on release days.
