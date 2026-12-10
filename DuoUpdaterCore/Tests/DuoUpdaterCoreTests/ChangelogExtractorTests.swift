import Testing
import Foundation
@testable import DuoUpdaterCore

// A trimmed fixture mirroring CleanShot's real markup (Nuxt `data-v-*` attrs and
// `<!--[-->` fragment markers, `&quot;` entity, multiple entries, one with several
// items and one with a single item). Kept inline so the parser is tested offline,
// no network.
//
// Re-cut 2026-09-01 against the page as it was rebuilt for the 5.0 release: the
// date now precedes the number, and `content` > `topbar` wrap it. The items are the
// ones this file's tests have always asserted on; only the structure around them
// moved. See CleanShotChangelogRecipeTests for the two blocks kept verbatim.
private let cleanshotFixture = """
<div class="col-1224" data-v-0266dac0><h1 class="heading">Changelog</h1>
<section class="versions" data-v-0266dac0>
<div class="version" data-v-0266dac0 data-v-55b70507><div class="date" data-v-55b70507>23 March, 2026</div>\
<div class="content" data-v-55b70507><div class="topbar" data-v-55b70507>\
<div class="number" data-v-55b70507>4.8.8</div><!----></div><!--[--><!--]--><!--[-->\
<ul class="changes" data-v-0266dac0 data-v-55b70507-s>\
<li class="change" data-v-55b70507-s>Fixed issue with recording microphone</li>\
<li class="change" data-v-55b70507-s>Fixed bug with the &quot;Ask for Name&quot; dialog not receiving focus</li>\
<li class="change" data-v-55b70507-s>Minor fixes &amp; UX improvements</li>\
</ul><!--]--></div></div>\
<div class="version" data-v-0266dac0 data-v-55b70507><div class="date" data-v-55b70507>22 December, 2025</div>\
<div class="content" data-v-55b70507><div class="topbar" data-v-55b70507>\
<div class="number" data-v-55b70507>4.8.7</div><!----></div><!--[--><!--]--><!--[-->\
<ul class="changes" data-v-0266dac0 data-v-55b70507-s>\
<li class="change" data-v-55b70507-s>Fixed an issue that caused CleanShot to crash</li>\
</ul><!--]--></div></div>\
</section></div>
"""

// Trimmed real markup from tableplus.com/osx/changelog: two version blocks,
// each with the standard h3/h4/h5 header then a <ul> of change items.
private let tablePlusFixture = """
<h3 id="version-710-710---liquid-glass">Version 7.1.0 (710) - Liquid Glass</h3>
<h4 id="release-date-26-may-2026">Release date: 26 May 2026.</h4>
<h5 id="download"><a href="https://files.tableplus.com/macos/710/TablePlus.dmg">Download</a></h5>
<h5 id="sha-abc">SHA: <code class="language-plaintext highlighter-rouge">abc123</code></h5>

<ul>
  <li>[DeepSeek] Fixed a bug with tool invocation.</li>
  <li>Fixed a bug where the Set Contains button was not displayed on the right sidebar.</li>
  <li>Added an auto pretty JSON feature.</li>
</ul>

<h3 id="version-706-706---liquid-glass">Version 7.0.6 (706) - Liquid Glass</h3>
<h4 id="release-date-21-may-2026">Release date: 21 May 2026.</h4>
<h5 id="download-1"><a href="https://files.tableplus.com/macos/706/TablePlus.dmg">Download</a></h5>
<h5 id="sha-def">SHA: <code class="language-plaintext highlighter-rouge">def456</code></h5>

<ul>
  <li>Optimize Liquid Glass</li>
  <li>Bug fixes and improvements.</li>
</ul>
"""

// Two consecutive releases from the macOS blog, with the older list trimmed.
private let vmPalFixture = """
<h3 id="version-0124-124">Version 0.124 (124)</h3>
<h4 id="release-date-19-november-2026">Release date: 19 November 2026.</h4>
<h5 id="downloadhttpsfilesvmpalcommacos0124vmpaldmg"><a href="https://files.vmpal.com/macos/0.124/VMPal.dmg">Download</a></h5>
<ul>
<li>Reclaim Disk Space now gives back all the free space.</li>
<li>Bug fixes and improvements.</li>
</ul>
<h3 id="version-0123-123">Version 0.123 (123)</h3>
<h4 id="release-date-18-november-2026">Release date: 18 November 2026.</h4>
<h5 id="downloadhttpsfilesvmpalcommacos0123vmpaldmg"><a href="https://files.vmpal.com/macos/0.123/VMPal.dmg">Download</a></h5>
<ul>
<li>AI agents read Windows and macOS apps faster, without screenshots.</li>
</ul>
"""

// A trimmed fixture mirroring LM Studio's real Next.js /changelog/lmstudio index
// markup: the version lives in a `sr-only` span on the entry's anchor, the notes
// are in a `markdown-body` div closed by three nested </div>, there is no per-entry
// date, and items use nested <ul> for sub-bullets (the second item below) plus a
// `&gt;` entity to prove decoding. Two entries, the second with a single item.
// Note the per-version slug is nested (`/changelog/lmstudio/lmstudio-v…`) since the
// 2026-08 Bionic rebrand took over the bare `/changelog` root.
private let lmStudioFixture = """
<a class="absolute inset-0 z-0" href="/changelog/lmstudio/lmstudio-v0.4.15"><span class="sr-only">LM Studio 0.4.15</span></a>\
<div class="pointer-events-none relative z-10"><div class="flex flex-col gap-2">\
<h2 class="text-base font-semibold"><span class="rounded-sm underline">LM Studio 0.4.15</span></h2>\
<div class="relative h-40 overflow-hidden md:h-44">\
<div class="markdown-body blog-markdown-body text-sm leading-6">\
<p><strong class="text-foreground/95">Build 2</strong></p>
<ul class="list-disc">
<li>[CUDA] Added tensor parallelism support for multi-GPU model loading</li>
<li>LM Studio Engine Protocol beta 2
<ul class="list-disc">
<li>Turn it on in Settings &gt; Developer</li>
</ul>
</li>
</ul>
</div></div></div>\
<a class="absolute inset-0 z-0" href="/changelog/lmstudio/lmstudio-v0.4.14"><span class="sr-only">LM Studio 0.4.14</span></a>\
<div class="pointer-events-none relative z-10"><div class="flex flex-col gap-2">\
<h2 class="text-base font-semibold"><span class="rounded-sm underline">LM Studio 0.4.14</span></h2>\
<div class="relative h-40 overflow-hidden md:h-44">\
<div class="markdown-body blog-markdown-body text-sm leading-6">\
<p><strong class="text-foreground/95">Build 4</strong></p>
<ul class="list-disc">
<li>Stable release of MTP Speculative Decoding!</li>
</ul>
</div></div></div>
"""

// Trimmed real markup from conductor.build/changelog: two articles, one with 3
// list items (0.61.2) and one with 1 item (0.61.1). Both share the font-mono /
// text-muted-foreground / min-w-0 structure present in every Conductor entry.
private let conductorFixture = """
<article id="0-61-2" class="relative mb-14">\
<div class="mb-5"><div class="flex flex-col items-start gap-3"><a href="/changelog/0.61.2-bug-fixes">\
<div class="inline-flex font-mono tracking-wider uppercase">0.61.2</div></a>\
<span class="text-sm text-muted-foreground">June 1, 2026</span>\
</div></div>\
<div class="min-w-0">\
<a href="/changelog/0.61.2-bug-fixes">Bug fixes</a>\
<h3>Fixes</h3>\n<ul>\n\
<li class="text-base text-foreground">Fixed an issue with linking workspaces.</li>\n\
<li class="text-base text-foreground">Fixed an issue where the agent could hang.</li>\n\
<li class="text-base text-foreground">Fixed an issue where the plan approval message might appear out of order.</li>\n\
</ul></div></article>\
<article id="0-61-1" class="relative mb-14">\
<div class="mb-5"><div class="flex flex-col items-start gap-3"><a href="/changelog/0.61.1-claude-code-2-1-156">\
<div class="inline-flex font-mono tracking-wider uppercase">0.61.1</div></a>\
<span class="text-sm text-muted-foreground">May 31, 2026</span>\
</div></div>\
<div class="min-w-0">\
<a href="/changelog/0.61.1-claude-code-2-1-156">Claude Code 2.1.156</a>\
<h3>Fixes</h3>\n<ul>\n\
<li class="text-base text-foreground">Bumped the Claude Code binary to fix Opus 4.8 thinking&#x2011;block errors.</li>\n\
</ul></div></article>
"""

// Trimmed real markup from freemacsoft.net/appcleaner/releasenotes.html: two
// version blocks to cover the typical single-item and multi-item cases.
private let appCleanerFixture = """
<div class="releasenotes">
  <h2>AppCleaner 3.6.8 <span class="releasedate">- 4 July, 2023</span></h2>
  <ul>
    <li>New app icon (finally!), thanks to Octavio Viotti.</li>
    <li>Allow searching for related files of system apps, although system apps cannot be removed.</li>
  </ul>

  <h2>AppCleaner 3.6.7 <span class="releasedate">- 9 Dec, 2022</span></h2>
  <ul>
    <li>Fixed a bug causing SmartDelete to crash.</li>
  </ul>
</div>
"""

// Two entries lifted VERBATIM (assets and hashes included) from a real
// releases.chatwise.app/releases response fetched 2026-08-21, in the order the
// endpoint emits them. Kept byte-for-byte, and in a raw literal so the `\n`
// escapes inside `changelog` stay two characters, because the shape that broke
// us was exactly that escaping: 26.6.0's notes do NOT end in a trailing `\n`,
// which is what made the old regex item pattern lose its last (here: only)
// bullet. 26.5.2 is the multi-bullet counterpart.
private let chatWiseFixture = #"""
[
{"version":"26.6.0","changelog":"- new provider: cloudflare workers ai","assets":[{"name":"ChatWise-26.6.0-x64.zip","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0-x64.zip","sha512":"hR0mkg45XrysNVY8TCDaXw3gqVeP+NAAvvYhlF5MYYZrhTTT7Y77FYDIoAHGAT7dEikSsmcuQ5nxXXbdBBGmOA=="},{"name":"ChatWise-26.6.0-arm64.zip","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0-arm64.zip","sha512":"PdsVbVwbQgYdW2HcmR1U5FaKr3zslAGy82eYVb2iRwT875VlYNi9/MHvdZceSDEvRV8979cU2N8Q8sC6IPaA2g=="},{"name":"ChatWise-26.6.0-x64.dmg","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0-x64.dmg","sha512":"iWgVJGPSlye6Ay7uJ08zhkBXY+h8FfD+sPY7C8rKQxO+jImxrWTF+qvbr9Lly9Rqu7Yyt32/04IucEXsmXAmXA=="},{"name":"ChatWise-26.6.0-arm64.dmg","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0-arm64.dmg","sha512":"Ue2BUmAkDB2MfUFo89oQcrWXvOr2q9wlwA0zs4KZYhpvx6kWyZKer1sMFUAHLcuxzsmveRYj4NzWH5dPcUoysw=="},{"name":"ChatWise-26.6.0-setup.exe","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0-setup.exe","sha512":"3PfSmUXs9mtAs/25n3oZUKh6BOwXPYHuDna+mw6uZdfC7R+SzzAgWlDo8mHpEpNWB7//213UvPQArgwezwUqEg=="},{"name":"ChatWise-26.6.0.AppImage","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0.AppImage","sha512":"oDnIZ36PKHbm8ShzIxuHtdl2hHCUmbLm/9TR7+aUqd8XeslcteMS6BNtGgHfDIC1Jhqbg0pdaP/+mia4Bl6MVw=="},{"name":"ChatWise-26.6.0.deb","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0.deb","sha512":"u6eRy6Yx40P+D1GcTXf8e7wA5m71mpf5v3fnBFAEBGfE4dpcivJqxU5E+jVO2vPoIf5E7uEDgza5b5efaq7sGQ=="},{"name":"ChatWise-26.6.0.rpm","url":"https://releases.chatwise.app/26.6.0/ChatWise-26.6.0.rpm","sha512":"US8qTdbIf75Kh5K18g267WXH9BqGD2OOEPyPgel8cUaM5GDmbawqT0GIkOcn2kL5dP8X9xYEQwu5iFR3faN/ow=="}],"date":"2026-06-26T16:04:26.161Z"},
{"version":"26.5.2","changelog":"- Add `curl.md` web fetch provider support\n- Custom provider: add Responses API support for openai-compatible providers\n- Set user-agent for LLM requests to `ChatWise/$version`\n- Add CJK-friendly remark plugins for better markdown rendering\n","assets":[{"name":"ChatWise-26.5.2-x64.zip","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2-x64.zip","sha512":"O98u9F82JZ6ZSPjt8MHYt+GoEH7gAeyetStz04GVFIlkfQdSaplh0GoM8IxtWo05o0IXmt4jtHeIePYx4AOBzw=="},{"name":"ChatWise-26.5.2-arm64.zip","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2-arm64.zip","sha512":"5thP89IXREnbenfzZRvT3p6amfPFW2zOB6/zFA410lHZBpjIx/PLirqVfhrGUTMLMTbb/YbJ+k8c2c4cDlskNw=="},{"name":"ChatWise-26.5.2-x64.dmg","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2-x64.dmg","sha512":"aCHj9cCyz7i3jLd55WIDTWnVnMxpLNeG6nMRI6HE5CdQkXMOzsEN21o/3AMnNfM+TUgY0y7x/OBeg3bXCQR8Pw=="},{"name":"ChatWise-26.5.2-arm64.dmg","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2-arm64.dmg","sha512":"0XFpaeX4d3skvOBtYkGo3hsMf0gpQxSkkIlFC3wxOVCB7uAGrPHRge6Gan0/B4QISJUuD2RU8LDR1H6dUK9YNw=="},{"name":"ChatWise-26.5.2-setup.exe","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2-setup.exe","sha512":"ybIFl3MghEN3Mx9odKS6hcjESib0IILBiMj6efcNXLxVc9//aMYRryTDjZSyjO4Bj9CHi4x9XqXaW4SzHso+Uw=="},{"name":"ChatWise-26.5.2.AppImage","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2.AppImage","sha512":"VhXtsqJ79aBxz2QiPCN6xuWGmINV//EnnUSqXlVniE21GeH/goL8oZf9HeJjrTEVWkAfQOZFYRoBAV+nM62QcA=="},{"name":"ChatWise-26.5.2.deb","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2.deb","sha512":"TNLNJ6EDdTV/ql3yAEiE1163hflarImlXVcg+6n/hNvucTk4oNo2oM53jFwZdKIjySWrWwNo5f7T7pWqCoKmCA=="},{"name":"ChatWise-26.5.2.rpm","url":"https://releases.chatwise.app/26.5.2/ChatWise-26.5.2.rpm","sha512":"nhaFrSermyq+eXqPddMElQIBKAk2nr2VFOe/Ukqs+bsi7VXeaDaBH930JODI83SAkvkC2tirFkTkDTj2gyVVog=="}],"date":"2026-05-27T06:20:07.532Z"}
]
"""#

// Byte-for-byte slices of two adjacent array elements each, taken from a real
// `curl` of central.github.com/deployments/desktop/desktop/changelog.json (stable)
// and the same URL with `?env=beta` appended — captured 2026-08-21. Both feeds
// are flat JSON arrays, newest-first, of `{name, notes, pub_date, version}` with
// `notes` already an array of one-line strings — no markdown, nothing to regex.
//
// The stable slice's 3.6.3 entry happens to carry a real `\"@null\"` JSON escape
// (a Git ref name quoted in the note text), so it doubles as the "does the decoder
// see a literal quote, not a backslash-quote" proof — no constructed case needed.
private let ghDesktopStableFixture = #"""
[{"name":"","notes":["[Improved] Update Git for Windows to v2.53.0.windows.4","[Improved] Update Git Credential Manager to 2.9.0"],"pub_date":"2026-08-11T22:07:40Z","version":"3.6.4"},{"name":"","notes":["[Fixed] Resolve error that prevented Copilot-based features from working correctly on Windows - #22509","[Fixed] Keep commit message @-mention autocomplete from surfacing users without a profile name when typing queries like \"@null\" - #22414. Thanks @sukanth!","[Fixed] Resolve a crash where the truncated repository path text could enter an infinite re-render loop - #22458","[Fixed] Fall back to the main worktree so a repository no longer appears as missing when its linked worktree folder was deleted outside Desktop - #22474","[Fixed] Keep files visible in the Changes list after Desktop returns from being backgrounded - #22497","[Fixed] Show an error dialog instead of silently doing nothing when Copilot fails to generate a commit message due to a Git error - #22496","[Fixed] Copilot sessions from generating commit messages or resolving conflicts do not show up in VS Code - #22443","[Fixed] Repository list scrolling no longer gets stuck or jitters when scrolling over tall groups (e.g. large organizations) - #22438. Thanks @peteski22!","[Improved] Clarify the line-ending conversion warning to explain that Git will automatically convert the file's line endings on next checkout, with a link to learn more - #21446. Thanks @Whitebrim!"],"pub_date":"2026-07-14T17:47:41Z","version":"3.6.3"}]
"""#

// Beta slice: two adjacent 3.6.3-beta entries, the first (beta3) also carrying a
// real `\"@null\"` escape — same proof as the stable slice, on the beta feed.
private let ghDesktopBetaFixture = #"""
[{"name":"","notes":["[Fixed] Resolve error that prevented Copilot-based features from working correctly on Windows - #22509","[Fixed] Keep commit message @-mention autocomplete from surfacing users without a profile name when typing queries like \"@null\" - #22414. Thanks @sukanth!"],"pub_date":"2026-07-08T12:55:09Z","version":"3.6.3-beta3"},{"name":"","notes":["[Fixed] Resolve a crash where the truncated repository path text could enter an infinite re-render loop - #22458","[Fixed] Fall back to the main worktree so a repository no longer appears as missing when its linked worktree folder was deleted outside Desktop - #22474","[Fixed] Keep files visible in the Changes list after Desktop returns from being backgrounded - #22497","[Fixed] Show an error dialog instead of silently doing nothing when Copilot fails to generate a commit message due to a git error - #22496","[Fixed] Copilot sessions from generating commit messages or resolving conflicts do not show up in VS Code - #22443"],"pub_date":"2026-07-07T17:21:05Z","version":"3.6.3-beta2"}]
"""#

// Trimmed real markup from the latest VS Code updates page (v1_123): one release
// header and its highlight bullets. Includes the trailing <blockquote> aside
// that 1.123 introduced between the highlights <ul> and "Happy Coding!" — the
// addition that regressed the old close anchor into a webview fallback.
private let vscodeFixture = """
<h1>Visual Studio Code 1.123</h1>
<p>Follow us on <a href="https://www.linkedin.com/showcase/vs-code">LinkedIn</a></p>
<hr>
<p><em>Release date: June 3, 2026</em></p>
<p>Downloads: Windows: <a href="https://update.code.visualstudio.com/1.123.0/win32-x64-user/stable">x64</a></p>
<hr>
<p>Welcome to the 1.123 release of Visual Studio Code.</p>
<ul>
<li><a href="#_session-sync-and-chronicle">Session sync</a>: Automatically sync your chat sessions across machines and search your coding history.</li>
<li><a href="#_agents-window-preview">Agents window</a>: Open multiple agent sessions side-by-side to compare or review work in parallel.</li>
<li><a href="#_research-agent-preview">Research agent</a>: Run deep research on a topic and get a thorough, well-cited Markdown report.</li>
</ul>
<blockquote><p>Make sure to join <a href="https://aka.ms/VSCode/Livestage" class="external-link" target="_blank">VS Code Live at Build 2026</a> on June 3!</p>
</blockquote><p>Happy Coding!</p>
"""

// Trimmed real markup from developers.openai.com/codex/changelog. Includes one
// prose-only general entry and one bullet-heavy app entry, while intentionally
// excluding the `github-release-*` CLI items.
private let codexFixture = """
<section class="flex flex-col gap-6" id="month-2026-06-section" aria-labelledby="month-2026-06" data-changelog-month-section>
<div class="flex items-center gap-3 text-gray-900 dark:text-white">
  <h2 id="month-2026-06" data-changelog-month class="text-xl font-semibold tracking-tight"> June 2026 </h2>
</div>
<ul class="[&>li+li]:mt-12">
<li id="codex-2026-06-01" class="scroll-mt-28" data-product="codex" data-products="codex" data-codex-topics="general" aria-hidden="false">
  <div class="flex flex-wrap flex-col items-baseline gap-2">
    <div class="flex flex-wrap items-center gap-2"><time class="text-sm text-secondary">2026-06-01</time></div>
    <h3 class="group flex items-center gap-2 heading-xl mb-4"><span> Use Codex with Amazon Bedrock </span></h3>
  </div>
  <article class="prose-content prose dark:prose-invert max-w-none pt-2 pb-6 prose-img:w-full break-words">
    <p>Codex can now use supported OpenAI models available through Amazon Bedrock.</p>
    <p>Configure <a href="/codex/amazon-bedrock">Amazon Bedrock as your model provider</a> to run Codex locally with AWS-managed authentication, account controls, and billing.</p>
  </article>
</li>
<li id="codex-2026-05-28-app" class="scroll-mt-28" data-product="codex" data-products="codex" data-codex-topics="codex-app" aria-hidden="false">
  <div class="flex flex-wrap flex-col items-baseline gap-2">
    <div class="flex flex-wrap items-center gap-2"><time class="text-sm text-secondary">2026-05-29</time></div>
    <h3 class="group flex items-center gap-2 heading-xl mb-4"><span> Computer use and mobile access on Windows <span class="text-tertiary"> 26.527</span> </span></h3>
  </div>
  <article class="prose-content prose dark:prose-invert max-w-none pt-2 pb-6 prose-img:w-full break-words">
    <h3 id="new-features">New features</h3>
    <ul>
      <li><p><a href="/codex/app/computer-use">Computer Use</a> now works on Windows. Codex can control Windows apps the same way it already can on macOS.</p></li>
      <li><p><a href="/codex/remote-connections">Remote control</a> now supports Windows devices.</p></li>
    </ul>
  </article>
</li>
<li id="github-release-332669350" class="scroll-mt-28" data-product="codex" data-products="codex" data-codex-topics="codex-cli" aria-hidden="false">
  <div class="flex flex-wrap items-center gap-2"><time class="text-sm text-secondary">2026-06-01</time></div>
  <h3 class="group flex items-center gap-2 heading-xl mb-4"><span>Codex CLI<span class="text-tertiary"> 0.136.0</span></span></h3>
</li>
</ul>
</section>
"""

// MARK: - SunLogin/AweSun (client-webapi.oray.com/softwares/… → structured decoder)

// Trimmed real response from client-webapi.oray.com/softwares/SUNLOGIN_X_MAC_ARM
// (re-verified live 2026-08-21: GET returns 200/~15KB, matching this shape):
// three entries chosen to cover single-item (V16.5.0.30757), multi-item numbered
// (v16.0.0.22931), and multi-item unnumbered (V16.3.0.29006). JSON uses \uXXXX
// for all non-ASCII text and \/ for forward slashes inside HTML strings — both
// resolved for free by JSONDecoder before the fragment parser ever sees them,
// which is why the structured decoder needs no entity/unicode-escape pass of
// its own (unlike the regex path it replaces).
private let aweSunFixture = #"""
{"logs":[{"logid":3299,"softwareid":187,"versionid":"3239","lang":"zh","logs":"<ol><li>V16.5.0.30757<\/li><li>1、修复已知bug<\/li><\/ol>","memoen":"V16.5.0.30757\r\n1、修复已知bug","memo":"V16.5.0.30757\r\n1、修复已知bug","updatedate":"2026-05-28 00:00:00","createtime":"2026-05-28 14:41:53"},{"logid":2881,"softwareid":187,"versionid":"2822","lang":"zh","logs":"<ol><li>v16.0.0.22931<\/li><li>1、【优化】功能交互，提升操作体验<\/li><li>2、【修复】已知问题，提升稳定性<\/li><\/ol>","memoen":"v16.0.0.22931 \r\n1、【优化】功能交互，提升操作体验\r\n2、【修复】已知问题，提升稳定性","memo":"v16.0.0.22931 \r\n1、【优化】功能交互，提升操作体验\r\n2、【修复】已知问题，提升稳定性","updatedate":"2025-07-17 00:00:00","createtime":"2025-07-17 14:57:37"},{"logid":3212,"softwareid":187,"versionid":"3153","lang":"zh","logs":"<ol><li>V16.3.0.29006<\/li><li>【新增】向日葵 MCP<\/li><li>【新增】端上支持分组<\/li><li>【新增】网络代理<\/li><li>【新增】跟随被控鼠标自动切换屏幕<\/li><li>【新增】支持设置低 \/ 中 \/ 高码率<\/li><li>【新增】Mac 跨平台文件拖拽<\/li><li>【新增】Mac 主控 HDR 支持<\/li><li>【新增】远程控控支持切换触摸 \/ 鼠标模式<\/li><li>【新增】智能远控硬件线缆状态<\/li><li>【优化】若干操作交互体验<\/li><li>【修复】若干已知问题<\/li><\/ol>","memoen":"V16.3.0.29006\r\n【新增】向日葵 MCP","memo":"V16.3.0.29006\r\n【新增】向日葵 MCP","updatedate":"2026-03-26 00:00:00","createtime":"2026-03-26 16:53:17"}]}
"""#

// The OLD regex-based recipe this format replaces. Kept only here (deliberately
// NOT in the registry any more) so the new structured decoder can be
// cross-checked against it on the exact same fixture below.
private let aweSunLegacyRegexRecipe = ChangelogRecipe(
    bundleID: "com.oray.sunlogin.macclient",
    source: URL(string: "https://client-webapi.oray.com/softwares/SUNLOGIN_X_MAC_ARM?versiontype=stable")!,
    entryPattern:
        #""logid":\d+.*?"logs":"<ol><li>(?<version>[^<]+)<\\/li>(?<body>.*?)<\\/ol>".*?"updatedate":"(?<date>\d{4}-\d{2}-\d{2})"#,
    itemPatterns: [#"<li>(?<item>.*?)<\\/li>"#],
    mode: .json)

@Test func sunLoginRecipeIsStructuredJSON() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.oray.sunlogin.macclient"))
    #expect(recipe.structuredFormat == .sunLoginSoftwareLogs)
    #expect(recipe.mode == .json)
}

@Test func decodesSunLoginEntriesFromLogsArray() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        aweSunFixture, format: .sunLoginSoftwareLogs, channel: nil, maxEntries: 40))

    #expect(changelog.entries.count == 3)

    // Entry 0: single item, \uXXXX Chinese text decoded (by JSONDecoder).
    #expect(changelog.entries[0].version == "V16.5.0.30757")
    #expect(changelog.entries[0].date == "2026-05-28")
    #expect(changelog.entries[0].items == ["1、修复已知bug"])

    // Entry 1: two numbered items.
    #expect(changelog.entries[1].version == "v16.0.0.22931")
    #expect(changelog.entries[1].date == "2025-07-17")
    #expect(changelog.entries[1].items == [
        "1、【优化】功能交互，提升操作体验",
        "2、【修复】已知问题，提升稳定性",
    ])

    // Entry 2: eleven unnumbered items; \/ inside text resolved to a literal /.
    // The LAST item is pinned explicitly — a regex-based cut is exactly the
    // kind of thing that silently drops the final bullet (see ChatWise).
    let entry2 = changelog.entries[2]
    #expect(entry2.version == "V16.3.0.29006")
    #expect(entry2.date == "2026-03-26")
    #expect(entry2.items.count == 11)
    #expect(entry2.items[0] == "【新增】向日葵 MCP")
    #expect(entry2.items[4] == "【新增】支持设置低 / 中 / 高码率")
    #expect(entry2.items.last == "【修复】若干已知问题")
}

@Test func sunLoginDecodeRespectsMaxEntries() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        aweSunFixture, format: .sunLoginSoftwareLogs, channel: nil, maxEntries: 1))
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "V16.5.0.30757")
}

@Test func sunLoginDecodeDegradesToNilOnGarbage() {
    #expect(StructuredChangelogDecoder.decode(
        "not json", format: .sunLoginSoftwareLogs, channel: nil, maxEntries: 40) == nil)
    #expect(StructuredChangelogDecoder.decode(
        #"{"logs":[]}"#, format: .sunLoginSoftwareLogs, channel: nil, maxEntries: 40) == nil)
}

// Old regex path vs new structured decoder, run against the SAME fixture:
// version/date/item-count/exact-text must match entry for entry.
@Test func sunLoginOldRegexAndNewDecoderAgree() throws {
    let legacy = try #require(ChangelogExtractor.extract(from: aweSunFixture, using: aweSunLegacyRegexRecipe))
    let structured = try #require(StructuredChangelogDecoder.decode(
        aweSunFixture, format: .sunLoginSoftwareLogs, channel: nil, maxEntries: 40))

    #expect(legacy.entries.count == structured.entries.count)
    for (old, new) in zip(legacy.entries, structured.entries) {
        #expect(old.version == new.version)
        #expect(old.date == new.date)
        #expect(old.items == new.items)
    }
}

@Test func extractsAppCleanerEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "net.freemacsoft.AppCleaner"))
    let changelog = try #require(ChangelogExtractor.extract(from: appCleanerFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "3.6.8")
    #expect(changelog.entries[0].date == "4 July, 2023")
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0] == "New app icon (finally!), thanks to Octavio Viotti.")
    #expect(changelog.entries[1].version == "3.6.7")
    #expect(changelog.entries[1].date == "9 Dec, 2022")
    #expect(changelog.entries[1].items.count == 1)
    #expect(changelog.entries[1].items[0] == "Fixed a bug causing SmartDelete to crash.")
}

@Test func chatWiseRecipeIsStructuredJSON() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "app.chatwise"))
    #expect(recipe.structuredFormat == .chatwiseReleases)
    #expect(recipe.source.absoluteString == "https://releases.chatwise.app/releases")
}

@Test func decodesChatWiseKeepingTheLastBullet() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        chatWiseFixture, format: .chatwiseReleases, channel: nil, maxEntries: 20))

    #expect(changelog.entries.count == 2)

    // 26.6.0's changelog string has no trailing `\n` escape, so its only bullet
    // IS its last bullet — the case the previous regex pattern dropped outright.
    #expect(changelog.entries[0].version == "26.6.0")
    #expect(changelog.entries[0].date == "2026-06-26")
    #expect(changelog.entries[0].items == ["new provider: cloudflare workers ai"])

    // Multi-bullet entry: pin the count AND the final item specifically, so a
    // regression that silently truncates the tail fails here rather than merely
    // shrinking a count somewhere.
    let multi = changelog.entries[1]
    #expect(multi.version == "26.5.2")
    #expect(multi.date == "2026-05-27")
    #expect(multi.items.count == 4)
    #expect(multi.items.first == "Add `curl.md` web fetch provider support")
    #expect(multi.items.last == "Add CJK-friendly remark plugins for better markdown rendering")
}

@Test func extractsGitHubDesktopPerChannelFromStructuredJSON() throws {
    // Stable channel → recipe wiring: bundle id resolves to the .stable recipe,
    // and it's declared structured (no regex left to exercise).
    let stable = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "com.github.GitHubClient", channel: .stable))
    #expect(stable.structuredFormat == .gitHubDesktopChangelog)
    let scl = try #require(StructuredChangelogDecoder.decode(
        ghDesktopStableFixture, format: stable.structuredFormat!,
        channel: stable.channel, maxEntries: stable.maxEntries))
    #expect(scl.entries.count == 2)
    #expect(scl.entries[0].version == "3.6.4")
    #expect(scl.entries[0].date == "2026-08-11")
    #expect(scl.entries[0].items.count == 2)
    #expect(scl.entries[0].items[0] == "[Improved] Update Git for Windows to v2.53.0.windows.4")
    #expect(scl.entries[1].version == "3.6.3")
    #expect(scl.entries[1].date == "2026-07-14")
    #expect(scl.entries[1].items.count == 9)
    // A real JSON `\"@null\"` escape inside the entry must decode to a literal
    // quote, not survive as a backslash-quote.
    #expect(scl.entries[1].items[1] == "[Fixed] Keep commit message @-mention autocomplete from surfacing users without a profile name when typing queries like \"@null\" - #22414. Thanks @sukanth!")
    #expect(scl.entries[1].items.last == "[Improved] Clarify the line-ending conversion warning to explain that Git will automatically convert the file's line endings on next checkout, with a link to learn more - #21446. Thanks @Whitebrim!")

    // Beta channel — SAME bundle id, a DIFFERENT recipe/URL (`?env=beta`),
    // selected by `channel: .beta`. Same structured format.
    let beta = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "com.github.GitHubClient", channel: .beta))
    #expect(beta.structuredFormat == .gitHubDesktopChangelog)
    let bcl = try #require(StructuredChangelogDecoder.decode(
        ghDesktopBetaFixture, format: beta.structuredFormat!,
        channel: beta.channel, maxEntries: beta.maxEntries))
    #expect(bcl.entries.count == 2)
    #expect(bcl.entries[0].version == "3.6.3-beta3")
    #expect(bcl.entries[0].date == "2026-07-08")
    #expect(bcl.entries[0].items.count == 2)
    #expect(bcl.entries[0].items[0] == "[Fixed] Resolve error that prevented Copilot-based features from working correctly on Windows - #22509")
    #expect(bcl.entries[0].items.last == "[Fixed] Keep commit message @-mention autocomplete from surfacing users without a profile name when typing queries like \"@null\" - #22414. Thanks @sukanth!")
    #expect(bcl.entries[1].version == "3.6.3-beta2")
    #expect(bcl.entries[1].items.count == 5)
    #expect(bcl.entries[1].items.last == "[Fixed] Copilot sessions from generating commit messages or resolving conflicts do not show up in VS Code - #22443")
}

@Test func extractsLatestVSCodeReleaseHighlights() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.microsoft.VSCode"))
    let changelog = try #require(ChangelogExtractor.extract(from: vscodeFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "1.123")
    #expect(changelog.entries[0].date == "June 3, 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "Session sync: Automatically sync your chat sessions across machines and search your coding history.")
    #expect(changelog.entries[0].items[2] == "Research agent: Run deep research on a topic and get a thorough, well-cited Markdown report.")
}

// Trimmed real markup from code.visualstudio.com/updates/v1_138 (#697): the
// Copilot disclaimer `<p><em>` sits between the highlights `</ul>` and
// "Happy Coding!", where 1.123 had a `<blockquote>`. The old close anchor
// allowed only the blockquote there, so this page extracted nothing.
private let vscodeCopilotNoteFixture = """
<h1>Visual Studio Code 1.138</h1>
<p>Follow us on <a href="https://www.linkedin.com/showcase/vs-code" class="external-link" target="_blank">LinkedIn</a></p>
<hr>
<p><em>Release date: September 16, 2026</em></p>
<p>Downloads: Mac: <a href="https://update.code.visualstudio.com/1.138.0/darwin-universal-dmg/stable">Universal</a></p>
<hr>
<p>Welcome to the 1.138 release of Visual Studio Code. This release helps agents work in your project's development environment, gives Codex sessions more flexibility, and keeps completed sessions organized.</p>
<ul>
<li>
<p><a href="#_run-agent-sessions-in-local-dev-containers">Agent sessions in Dev Containers</a>: Run agents with your project's tools and dependencies in a local Dev Container.</p>
</li>
<li>
<p><a href="#_expanded-codex-support-in-the-agent-host">Expanded Codex harness</a>: Continue Codex sessions across apps, choose between Copilot and ChatGPT subscriptions, and use VS Code tools.</p>
</li>
<li>
<p><a href="#_keep-completed-sessions-organized-preview">Session cleanup (Preview)</a>: Automatically mark merged sessions as done and optionally delete them after a grace period.</p>
</li>
</ul>
<p><em>These release notes were generated using GitHub Copilot and might contain inaccuracies.</em></p>
<p>Happy Coding!</p>
"""

@Test func extractsVSCodeHighlightsPastAParagraphAside() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.microsoft.VSCode"))
    let changelog = try #require(ChangelogExtractor.extract(from: vscodeCopilotNoteFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "1.138")
    #expect(changelog.entries[0].date == "September 16, 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "Agent sessions in Dev Containers: Run agents with your project's tools and dependencies in a local Dev Container.")
    #expect(changelog.entries[0].items[2] == "Session cleanup (Preview): Automatically mark merged sessions as done and optionally delete them after a grace period.")
}

// Trimmed real markup from code.visualstudio.com/updates/v1_139, the first page
// in the redesigned layout: the date moved into `release-metadata`, the
// download links into a `<details>` of `<dl>`s, the highlights into a
// `<section class="release-highlights">`, and "Happy Coding!" is gone — so the
// layout-1 anchors extracted nothing and the pane fell back to the web page.
// The commented-out TOC after the section carries a `<ul>` of its own, which
// the `</section>` close anchor must keep out of the body.
private let vscodeReleaseHighlightsSectionFixture = """
<h1>Visual Studio Code 1.139</h1>
<p class="release-metadata"><span>Released September 23, 2026</span> <span class="release-channel">Stable</span></p>
<p><strong>Update 1.139.1</strong>: The update addresses these <a href="https://github.com/microsoft/vscode/pulls?q=is%3Apr+milestone%3A1.139.1+is%3Aclosed+label%3Acandidate" class="external-link" target="_blank">issues</a>.</p>
<details class="release-downloads" aria-labelledby="release-downloads-heading"><summary><h2 id="release-downloads-heading">Downloads for 1.139.1</h2></summary><dl><div class="release-downloads-platform"><dt>macOS</dt><dd><a href="https://update.code.visualstudio.com/1.139.1/darwin-universal-dmg/stable" aria-label="Download VS Code 1.139.1 Universal for macOS">Universal</a></dd></div></dl></details>
<p class="release-update-guidance">Already installed? Use <strong>Check for Updates</strong> in VS Code. For upcoming features, use the <a href="https://code.visualstudio.com/insiders">Insiders build</a>.</p>
<section class="release-highlights" aria-labelledby="_release-highlights">
<h2 id="_release-highlights" data-needslink="_release-highlights">Release highlights</h2>
<p>This release makes large agent session lists faster, extends Dev Container support to remote projects, and improves everyday editing.</p>
<ul>
<li>
<p><a href="#_run-agent-sessions-in-dev-containers-on-remote-hosts">Remote Dev Container sessions</a>: Run agents inside your project's Dev Container on SSH, Tunnel, and WSL hosts.</p>
</li>
<li>
<p><a href="#_faster-session-list-loading">Session list improvements</a>: Load large session lists faster, fit more sessions on screen, and in-place session renaming.</p>
</li>
<li>
<p><a href="#_editor-experience">Editor experience</a>: Identify wrapped lines at a glance and avoid duplicate closing brackets as you type.</p>
</li>
</ul>
</section>
<!-- TOC
<div class="toc-nav-layout">
  <nav id="toc-nav">
    <div>In this update</div>
    <ul>
      <li><a href="#release-highlights">Release highlights</a></li>
      <li><a href="#agents">Agents</a></li>
    </ul>
  </nav>
Navigation End -->
<hr class="release-section-divider" aria-hidden="true"><h2 id="_agents" data-needslink="_agents">Agents</h2>
"""

@Test func extractsVSCodeHighlightsFromTheReleaseHighlightsSection() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.microsoft.VSCode"))
    let changelog = try #require(ChangelogExtractor.extract(from: vscodeReleaseHighlightsSectionFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "1.139")
    #expect(changelog.entries[0].date == "September 23, 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "Remote Dev Container sessions: Run agents inside your project's Dev Container on SSH, Tunnel, and WSL hosts.")
    #expect(changelog.entries[0].items[2] == "Editor experience: Identify wrapped lines at a glance and avoid duplicate closing brackets as you type.")
}

// Trimmed real markup from code.visualstudio.com/updates/v1_144, where the
// redesign moved on again: the date is now labelled `Release date:` (it was
// `Released` on 1.139–1.143), and a `<p>` "Read all about this…" sits between
// the highlights `</ul>` and `</section>`. The old anchor wanted `</section>`
// right after the list and accepted only the `Released` wording, so this page
// extracted nothing. The commented-out TOC after the section still carries a
// `<ul>` of its own, which the close anchor must keep out of the body.
private let vscodeReleaseDateLayoutFixture = """
<h1>Visual Studio Code 1.144</h1>
<p class="release-metadata"><span>Release date: October 28, 2026</span> <span class="release-channel">Stable</span></p>
<details class="release-downloads" aria-labelledby="release-downloads-heading"><summary><h2 id="release-downloads-heading">Downloads for 1.144.0</h2></summary><dl><div class="release-downloads-platform"><dt>macOS</dt><dd><a href="https://update.code.visualstudio.com/1.144.0/darwin-universal-dmg/stable" aria-label="Download VS Code 1.144.0 Universal for macOS">Universal</a></dd></div></dl></details>
<p class="release-update-guidance">Already installed? Use <strong>Check for Updates</strong> in VS Code. For upcoming features, use the <a href="https://code.visualstudio.com/insiders">Insiders build</a>.</p>
<section class="release-highlights" aria-labelledby="_release-highlights">
<h2 id="_release-highlights" data-needslink="_release-highlights">Release highlights</h2>
<p>This release adds shared canvases for agent workflows, lets you move chats without losing context, expands the Markdown editor, and gives administrators more control over agent permissions.</p>
<ul>
<li>
<p>Remember when agent sessions would stop as soon as you closed your client? We built the <a href="https://code.visualstudio.com/docs/agents/concepts/agent-host">Agent Host</a>, a separate process that keeps your agents running, on your local machine or remotely.</p>
</li>
<li>
<p>With language servers in mind, we designed the <a href="https://microsoft.github.io/agent-host-protocol/" class="external-link" target="_blank">Agent Host Protocol (AHP)</a> to allow any client to interact with agent sessions.</p>
</li>
<li>
<p>And if you didn't notice, we also <a href="https://code.visualstudio.com/blogs/2026/10/15/modern-ui">refreshed the overall look and feel of VS Code</a>, so it looks fresh and beautiful in light and dark themes.</p>
</li>
</ul>
<p>Read all about this, and more, in our <a href="https://code.visualstudio.com/blogs/2026/10/28/vscode-wrapped">VS Code Wrapped blog post</a>.</p>
</section>
<!-- TOC
<div class="toc-nav-layout">
  <nav id="toc-nav">
    <div>In this update</div>
    <ul>
      <li><a href="#release-highlights">Release highlights</a></li>
      <li><a href="#agents">Agents</a></li>
    </ul>
  </nav>
Navigation End -->
<hr class="release-section-divider" aria-hidden="true"><h2 id="_agents" data-needslink="_agents">Agents</h2>
"""

@Test func extractsVSCodeHighlightsFromTheReleaseDateLayout() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.microsoft.VSCode"))
    let changelog = try #require(ChangelogExtractor.extract(from: vscodeReleaseDateLayoutFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "1.144")
    #expect(changelog.entries[0].date == "October 28, 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "Remember when agent sessions would stop as soon as you closed your client? We built the Agent Host, a separate process that keeps your agents running, on your local machine or remotely.")
    #expect(changelog.entries[0].items[2] == "And if you didn't notice, we also refreshed the overall look and feel of VS Code, so it looks fresh and beautiful in light and dark themes.")
}

@Test func extractsCodexAppEntriesAndSkipsGeneralAndCLIReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.openai.codex"))
    let changelog = try #require(ChangelogExtractor.extract(from: codexFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].title == "Computer use and mobile access on Windows")
    #expect(changelog.entries[0].version == "26.527")
    #expect(changelog.entries[0].date == "2026-05-29")
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0] == "Computer Use now works on Windows. Codex can control Windows apps the same way it already can on macOS.")
}

// Trimmed real markup from git-fork.com/releasenotes: two version blocks. Each
// opens with an h4 (version) and h5 (date), then any number of media items
// (badge + media-body/p.lead). The second block starts a new h4, which also
// acts as the end-sentinel for the first block's entryPattern lookahead.
private let forkFixture = """
<div class="col-sm-6">
    <h4 class="header4 release-notes">Fork 2.67</h4>
</div>
<div class="col-sm-6">
    <h5 class="date">15 May 2026</h5>
</div>
<hr />
<div class="row">
    <div class="col-sm-12">
        <div class="media">
            <div class="media-left">
                <p class="lead text-right"><span class="badge badge-success"> New </span></p>
            </div>
            <div class="media-body">
                <p class="lead">New keyboard shortcut for create tag: Shift+Cmd+G</p>
            </div>
        </div>
        <div class="media">
            <div class="media-left">
                <p class="lead text-right"><span class="badge badge-danger"> Fixed </span></p>
            </div>
            <div class="media-body">
                <p class="lead">Submodule add not updating nested submodules</p>
            </div>
        </div>
    </div>
</div>

<div class="col-sm-6">
    <h4 class="header4 release-notes">Fork 2.64</h4>
</div>
<div class="col-sm-6">
    <h5 class="date">6 Mar 2026</h5>
</div>
<hr />
<div class="row">
    <div class="col-sm-12">
        <div class="media">
            <div class="media-body">
                <p class="lead">Add Codex support for AI commit messages and code review</p>
            </div>
        </div>
    </div>
</div>
"""

// Trimmed real markup from ghostty.org/docs/install/release-notes/1-3-1, fetched
// 2026-08-25 after the heading id changed. The version and date are in the
// <meta name="description"> near the top; items come from
// <li class="...weightRegular..."> elements in the Full Changelog section
// (now id="full-changelog"). Nav <li> elements (no class) are skipped.
private let ghosttyFixture = """
<meta name="description" content="Release notes for Ghostty 1.3.1, released on March 13, 2026."/>
<h1 class="Text-module__3468va__text">Ghostty 1.3.1</h1>
<div id="full-changelog"><div class="JumplinkHeader-module__SpWIGW__content JumplinkHeader-module__SpWIGW__h2"><h2>Full Changelog</h2></div></div>
<p class="Text-module__3468va__text">In each section, we try to sort improvements before bug fixes.</p>
<ul>
<li class="Text-module__3468va__text pretendardstdvariable_75f3002f-module__N7oTcq__className Text-module__3468va__weightRegular">New configuration: <code>progress-style</code> controls whether OSC 9;4 progress bars are shown. <a href="https://github.com/ghostty-org/ghostty/issues/11289">#11289</a></li>
<li class="Text-module__3468va__text pretendardstdvariable_75f3002f-module__N7oTcq__className Text-module__3468va__weightRegular">macOS: Fix stale mouse state leading to phantom drag/selection behavior after focus changes. <a href="https://github.com/ghostty-org/ghostty/issues/11276">#11276</a></li>
</ul>
</main>
"""

@Test func extractsForkEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.DanPristupov.Fork"))
    let changelog = try #require(ChangelogExtractor.extract(from: forkFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "2.67")
    #expect(changelog.entries[0].date == "15 May 2026")
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0] == "New keyboard shortcut for create tag: Shift+Cmd+G")
    #expect(changelog.entries[0].items[1] == "Submodule add not updating nested submodules")
    #expect(changelog.entries[1].version == "2.64")
    #expect(changelog.entries[1].date == "6 Mar 2026")
    #expect(changelog.entries[1].items.count == 1)
    #expect(changelog.entries[1].items[0] == "Add Codex support for AI commit messages and code review")
}

@Test func extractsGhosttyEntryFromVersionPage() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.mitchellh.ghostty"))
    let changelog = try #require(ChangelogExtractor.extract(from: ghosttyFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "1.3.1")
    #expect(changelog.entries[0].date == "March 13, 2026")
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0] == "New configuration: progress-style controls whether OSC 9;4 progress bars are shown. #11289")
    #expect(changelog.entries[0].items[1] == "macOS: Fix stale mouse state leading to phantom drag/selection behavior after focus changes. #11276")
}

@Test func extractsKittyDetailedChangesInOrder() throws {
    let fixture = """
    <section id="recent-major-new-features">
    <h2>Recent major new features</h2>
    <section id="docked-windows-0-50">
    <h3>Docked windows [0.50]<a class="headerlink" href="#docked-windows-0-50" title="Link to this heading">¶</a></h3>
    <p>kitty windows can now be docked to an edge of another window.</p>
    </section>
    </section>
    <section id="detailed-list-of-changes">
    <h2>Detailed list of changes</h2>
    <section id="id1">
    <h3>0.51.1 [2026-11-23]<a class="headerlink" href="#id1" title="Link to this heading">¶</a></h3>
    <ul class="simple">
    <li><p>Fix the third and subsequent actions in a mouse mapping not
    being run for the window that was clicked</p></li>
    <li><p>macOS: Fix multiple font files sharing the same PostScript name sometimes
    causing the wrong variant to be loaded (<a href="https://github.com/kovidgoyal/kitty/issues/10906">#10906</a>)</p></li>
    </ul>
    </section>
    <section id="id2">
    <h3>0.51.0 [2026-11-18]<a class="headerlink" href="#id2" title="Link to this heading">¶</a></h3>
    <ul class="simple">
    <li><p>Allow docking kitty windows to an edge of the OS window, below the tab bar,
    with <code class="code docutils literal notranslate"><span class="pre">launch</span> <span class="pre">--type=os-window-dock</span></code>.
    Resize with <code class="code docutils literal notranslate"><span class="pre">kitten</span> <span class="pre">&#64;</span> <span class="pre">resize-window</span></code>.</p></li>
    </ul>
    </section>
    </section>
    <ul><li><a href="#id2">0.51.0 [2026-11-18]</a></li></ul>
    """
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "net.kovidgoyal.kitty"))
    let changelog = try #require(ChangelogExtractor.extract(from: fixture, using: recipe))

    #expect(changelog.entries.map(\.version) == ["0.51.1", "0.51.0"])
    #expect(changelog.entries.map(\.date) == ["2026-11-23", "2026-11-18"])
    #expect(changelog.entries.map(\.items) == [
        [
            "Fix the third and subsequent actions in a mouse mapping not being run for the window that was clicked",
            "macOS: Fix multiple font files sharing the same PostScript name sometimes causing the wrong variant to be loaded (#10906)",
        ],
        [
            "Allow docking kitty windows to an edge of the OS window, below the tab bar, with launch --type=os-window-dock. Resize with kitten @ resize-window.",
        ],
    ])
}

@Test func extractsTablePlusEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tinyapp.TablePlus"))
    let changelog = try #require(ChangelogExtractor.extract(from: tablePlusFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "7.1.0")
    #expect(changelog.entries[0].date == "26 May 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "[DeepSeek] Fixed a bug with tool invocation.")
    #expect(changelog.entries[0].items[2] == "Added an auto pretty JSON feature.")
    #expect(changelog.entries[1].version == "7.0.6")
    #expect(changelog.entries[1].date == "21 May 2026")
    #expect(changelog.entries[1].items.count == 2)
    #expect(changelog.entries[1].items[0] == "Optimize Liquid Glass")
}

@Test func extractsVMPalEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tableplus.VMPal"))
    let changelog = try #require(ChangelogExtractor.extract(from: vmPalFixture, using: recipe))

    try #require(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "0.124")
    #expect(changelog.entries[0].date == "19 November 2026")
    #expect(changelog.entries[0].items == [
        "Reclaim Disk Space now gives back all the free space.",
        "Bug fixes and improvements.",
    ])
    #expect(changelog.entries[1].version == "0.123")
    #expect(changelog.entries[1].date == "18 November 2026")
    #expect(changelog.entries[1].items == [
        "AI agents read Windows and macOS apps faster, without screenshots.",
    ])
}

@Test func partialVMPalEntriesCannotBorrowTheNextReleaseNotes() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tableplus.VMPal"))
    let partialFixture = """
    <h3 id="version-0127-127">Version 0.127 (127)</h3>
    <ul><li>Unfinished list.</li>
    <h3 id="version-0126-126">Version 0.126 (126)</h3>
    <h4>Release date: 21 November 2026.</h4>
    <h3 id="version-0125-125">Version 0.125 (125)</h3>
    <ul><li>Undated release.</li></ul>
    """ + "\n" + vmPalFixture
    let changelog = try #require(ChangelogExtractor.extract(from: partialFixture, using: recipe))

    #expect(changelog.entries.map(\.version) == ["0.125", "0.124", "0.123"])
    let first = try #require(changelog.entries.first)
    #expect(first.date == nil)
    #expect(first.items == ["Undated release."])
}

@Test func extractsConductorEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.conductor.app"))
    let changelog = try #require(ChangelogExtractor.extract(from: conductorFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "0.61.2")
    #expect(changelog.entries[0].date == "June 1, 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "Fixed an issue with linking workspaces.")
    #expect(changelog.entries[1].version == "0.61.1")
    #expect(changelog.entries[1].date == "May 31, 2026")
    #expect(changelog.entries[1].items.count == 1)
}

@Test func extractsLMStudioEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "ai.elementlabs.lmstudio"))
    let changelog = try #require(ChangelogExtractor.extract(from: lmStudioFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "0.4.15")
    #expect(changelog.entries[0].date == nil)            // index prints no date
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0] == "[CUDA] Added tensor parallelism support for multi-GPU model loading")
    #expect(changelog.entries[1].version == "0.4.14")
    #expect(changelog.entries[1].items.count == 1)
    #expect(changelog.entries[1].items[0] == "Stable release of MTP Speculative Decoding!")
}

@Test func decodesEntitiesAndFoldsNestedListForLMStudio() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "ai.elementlabs.lmstudio"))
    let changelog = try #require(ChangelogExtractor.extract(from: lmStudioFixture, using: recipe))

    // &gt; → > and the nested sub-bullet is folded into its parent line.
    #expect(changelog.entries[0].items[1].contains("Turn it on in Settings > Developer"))
}

// The recipe must read /changelog/lmstudio, NOT the bare /changelog root — that root
// now serves the changelog of **Bionic**, a different Element Labs product on a 1.0.x
// train, while `ai.elementlabs.lmstudio` is still 0.4.x. Pinning the URL in a test
// because the failure mode of getting this wrong is silent and wrong-looking-right:
// Bionic notes rendered under an LM Studio version.
@Test func lmStudioRecipeReadsTheLMStudioSubpageNotTheBionicRoot() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "ai.elementlabs.lmstudio"))
    #expect(recipe.source.absoluteString == "https://lmstudio.ai/changelog/lmstudio")
}

// Real shape of a Bionic entry on the rebranded /changelog root: identical markup,
// only the product name in the `sr-only` span and the `bionic-v…` slug differ. The
// `LM Studio ` literal in the entry pattern is what keeps it out, so a Bionic-only
// body must extract nothing at all (→ nil → fall back to the embedded page).
private let bionicFixture = """
<a class="absolute inset-0 z-0" href="/changelog/bionic-v1.0.6"><span class="sr-only">Bionic 1.0.6</span></a>\
<div class="pointer-events-none relative z-10"><div class="flex flex-col gap-2">\
<h2 class="text-base font-semibold"><span class="rounded-sm underline">Bionic 1.0.6</span></h2>\
<div class="relative h-40 overflow-hidden md:h-44">\
<div class="markdown-body blog-markdown-body text-sm leading-6">\
<ul class="list-disc">
<li>Bionic-only change that must never appear under LM Studio</li>
</ul>
</div></div></div>
"""

@Test func lmStudioRecipeRejectsBionicEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "ai.elementlabs.lmstudio"))
    #expect(ChangelogExtractor.extract(from: bionicFixture, using: recipe) == nil)
}

@Test func extractsCleanShotEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "pl.maketheweb.cleanshotx"))
    let changelog = try #require(ChangelogExtractor.extract(from: cleanshotFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "4.8.8")
    #expect(changelog.entries[0].date == "23 March, 2026")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[1].version == "4.8.7")
    #expect(changelog.entries[1].items.count == 1)
}

@Test func decodesHTMLEntitiesInItems() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "pl.maketheweb.cleanshotx"))
    let changelog = try #require(ChangelogExtractor.extract(from: cleanshotFixture, using: recipe))

    // &quot; → " and &amp; → &
    #expect(changelog.entries[0].items[1] == "Fixed bug with the \"Ask for Name\" dialog not receiving focus")
    #expect(changelog.entries[0].items[2] == "Minor fixes & UX improvements")
}

@Test func registryIsCaseInsensitiveAndMissesUnknown() {
    #expect(ChangelogRecipeRegistry.recipe(forBundleID: "PL.MakeTheWeb.CleanShotX") != nil)
    #expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.example.nope") == nil)
    #expect(ChangelogRecipeRegistry.recipe(forBundleID: nil) == nil)
}

@Test func entryWithNoItemsIsDropped() {
    // A version block with an empty list contributes nothing; with all blocks
    // empty the extractor returns nil so the UI falls back to the web view.
    let html = """
    <div class="version"><div class="date">today</div><div class="content">\
    <div class="topbar"><div class="number">9.9.9</div></div>\
    <ul class="changes"></ul></div></div>
    """
    let recipe = ChangelogRecipeRegistry.recipe(forBundleID: "pl.maketheweb.cleanshotx")!
    #expect(ChangelogExtractor.extract(from: html, using: recipe) == nil)
}

@Test func invalidPatternDegradesToNil() {
    let recipe = ChangelogRecipe(
        bundleID: "x",
        source: URL(string: "https://example.com")!,
        entryPattern: "(unclosed",          // malformed → compile fails
        itemPatterns: ["<li>(?<item>.*?)</li>"])
    #expect(ChangelogExtractor.extract(from: cleanshotFixture, using: recipe) == nil)
}

@Test func maxEntriesCapsOutput() throws {
    // The cap is the only thing under test, so the recipe is the registry's own
    // with that one field changed. Written out by hand, this test kept a private
    // copy of CleanShot's entry pattern — which went stale the day the vendor
    // rebuilt the page (2026-09-01) and had to be repaired twice for one change.
    var recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "pl.maketheweb.cleanshotx"))
    recipe.maxEntries = 1
    let changelog = ChangelogExtractor.extract(from: cleanshotFixture, using: recipe)
    #expect(changelog?.entries.count == 1)
    #expect(changelog?.entries.first?.version == "4.8.8")
}

// Byte-for-byte slice of the real feed (curled 2026-08-21 from
// mkt.cdn.postman.com/www-next/release-notes/app-release-notes.json), four
// "notes[]" objects verbatim, covering every shape the decoder has to handle:
//   - 12.24.3: a `#### ` feature heading (kept, prefix stripped) followed by a
//     bold safety line, two prose paragraphs, and a trailing `[text](url)` link
//     line — 5 items, `\r\n` separators.
//   - 12.23.7: the same shape but with a `- ` bullet list in the middle — 8
//     items, exercises "not just single-paragraph" bodies.
//   - 12.17.3: the entry the OLD regex path truncated. Its one bug-fix line
//     contains an escaped quote (`\"8000\"`) — the old itemPattern's
//     `[^\\]{10,}` capture stopped at that backslash and silently dropped the
//     rest of the sentence. This fixture pins the FULL, correct sentence.
//   - 9.18.2: a legacy entry whose body uses a bare `\n` separator (only the
//     very last blank line is `\r\n\r\n`) — the format older entries actually
//     shipped in, which the old itemPattern (anchored on `\\r\\n`) could never
//     match at all.
private let postmanFeedFixture = #"""
{"notes":[
{"version":"12.24.3","content":"## Postman 12.24.3\r\nAugust 19, 2026\r\n\r\n### What’s New\r\n#### Mocks are now available in Cloud View\r\n**Available on Solo, Team, and Enterprise plans**\r\n\r\nMocks let you simulate APIs using custom JavaScript request handlers. In Cloud View, each mock receives a unique URL and is always available to handle requests.\r\n\r\nYou can also deploy a mock as a mock server, giving your team a cloud-hosted service they can send requests to at any time. By default, mock servers deployed from a mock are private and require workspace access or a valid Postman API key.\r\n\r\nTo learn more, see [Build API mocks with JavaScript](https://learning.postman.com/docs/design-apis/mock-apis/local-mock-servers).\r\n\r\n","createdAt":"2026-08-19T06:06:19.000Z"},
{"version":"12.23.7","content":"## Postman 12.23.7\r\nAugust 14, 2026\r\n\r\n### What’s New\r\n#### Buy Postman from AWS Marketplace\r\n\r\nYou can now purchase Postman Team and Enterprise plans directly through the AWS Marketplace, consolidating Postman within your existing AWS billing.\r\n\r\nThere are two ways to get started:\r\n\r\n- Subscribe from the AWS Marketplace listing and complete setup on a Postman-hosted page.\r\n- In the Postman app, click **Buy with AWS** to purchase without leaving Postman.\r\n\r\nBoth flows support purchasing for your own team or on behalf of another team in your organization. All subscription changes are managed through the AWS Marketplace console.\r\n\r\nAvailable for net-new Team and Enterprise plans.\r\n\r\nTo learn more, see [Purchase AWS from AWS Marketplace](https://learning.postman.com/docs/billing/buying-aws).\r\n\r\n","createdAt":"2026-08-14T02:32:42.000Z"},
{"version":"12.17.3","content":"## Postman 12.17.3\r\nJuly 2, 2026\r\n\r\n### Bug fixes\r\nFixed an issue in Postman Flows where configuration values typed as Number arrived as text at runtime (for example, 8000 became \"8000\" ), which could break blocks expecting a real number.\r\n","createdAt":"2026-07-02T02:32:20.000Z"},
{"version":"9.18.2","content":"## Postman v9.18.2\n\n### Bug Fixes\n- Fixed the issue of cookies not showing up in the interceptor debug session - [Github #10901](https://github.com/postmanlabs/postman-app-support/issues/10901)\r\n\r\n","createdAt":"2022-05-11T10:42:53.000Z"}
]}
"""#

@Test func postmanRecipeIsStructuredJSON() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.postmanlabs.mac"))
    #expect(recipe.structuredFormat == .postmanReleaseNotes)
    #expect(recipe.maxEntries == 30)
    #expect(recipe.entryPattern.isEmpty)
    #expect(recipe.itemPatterns.isEmpty)
}

@Test func decodesPostmanFeedSliceExactly() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        postmanFeedFixture, format: .postmanReleaseNotes, channel: nil, maxEntries: 10))

    #expect(changelog.entries.count == 4)

    let a = changelog.entries[0]
    #expect(a.version == "12.24.3")
    #expect(a.date == "2026-08-19")
    #expect(a.items.count == 5)
    #expect(a.items[0] == "Mocks are now available in Cloud View")
    #expect(a.items[1] == "**Available on Solo, Team, and Enterprise plans**")
    #expect(a.items.last == "To learn more, see [Build API mocks with JavaScript](https://learning.postman.com/docs/design-apis/mock-apis/local-mock-servers).")
    // The "## Postman 12.24.3" title line, the "August 19, 2026" date line, and
    // the "### What's New" section heading must all be filtered out — none of
    // them are a change line.
    #expect(!a.items.contains { $0.contains("## Postman") })
    #expect(!a.items.contains { $0.contains("August 19, 2026") })
    #expect(!a.items.contains { $0.contains("What’s New") })

    let b = changelog.entries[1]
    #expect(b.version == "12.23.7")
    #expect(b.date == "2026-08-14")
    #expect(b.items.count == 8)
    #expect(b.items[0] == "Buy Postman from AWS Marketplace")
    #expect(b.items[3] == "- Subscribe from the AWS Marketplace listing and complete setup on a Postman-hosted page.")
    #expect(b.items.last == "To learn more, see [Purchase AWS from AWS Marketplace](https://learning.postman.com/docs/billing/buying-aws).")

    // 12.17.3: the old regex path's item capture (`[^\\]{10,}`) stopped at the
    // backslash in `\"8000\"`, truncating this to "...8000 became ". The
    // structured decoder reads the real, unescaped string and must not lose the
    // rest of the sentence.
    let c = changelog.entries[2]
    #expect(c.version == "12.17.3")
    #expect(c.items.count == 1)
    #expect(c.items[0] == "Fixed an issue in Postman Flows where configuration values typed as Number arrived as text at runtime (for example, 8000 became \"8000\" ), which could break blocks expecting a real number.")

    // 9.18.2: legacy entry whose body is `\n`-separated (not `\r\n`) — a shape
    // the old itemPattern could never match, so this release's notes were
    // structurally invisible under the regex path. The decoder must still find it.
    let d = changelog.entries[3]
    #expect(d.version == "9.18.2")
    #expect(d.date == "2022-05-11")
    #expect(d.items == ["- Fixed the issue of cookies not showing up in the interceptor debug session - [Github #10901](https://github.com/postmanlabs/postman-app-support/issues/10901)"])
}

@Test func postmanDecodeRespectsMaxEntries() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        postmanFeedFixture, format: .postmanReleaseNotes, channel: nil, maxEntries: 2))
    #expect(changelog.entries.count == 2)
    #expect(changelog.entries.map(\.version) == ["12.24.3", "12.23.7"])
}

@Test func postmanMalformedBodyDecodesToNil() {
    #expect(StructuredChangelogDecoder.decode(
        "not json at all", format: .postmanReleaseNotes, channel: nil, maxEntries: 30) == nil)
    #expect(StructuredChangelogDecoder.decode(
        #"{"notes": []}"#, format: .postmanReleaseNotes, channel: nil, maxEntries: 30) == nil)
}

// Verbatim leading slice (lines 1-17, plus one trailing blank line so the last
// item's line-end still has a following "\n" for the item pattern's lookahead —
// see the note on that below) of the real response body from
// https://hx.dcloud.net.cn/zh-cn/Tutorial/changelog/ReleaseNote_release.md,
// fetched 2026-08-21. Two version blocks: 5.24.2026081301 has a single
// link-free item; 5.23.2026080626 has 13 items, all but one carrying a
// trailing `[详情](url)` markdown link, and one (the uni-network-cronet line)
// carrying both a `[文档](url)` link AND a bare `<url>` autolink after it — the
// item pattern must strip all of that, in sequence, off the end of the line.
// No date field — the version itself encodes YYYYMMDD (5.23.2026080626 =
// 2026-08-06), same as the old HTML source; this is not a regression.
private let hbuilderxFixture = """
## 5.24.2026081301
* 修复 uniapp框架的一些Bug

## 5.23.2026080626
* Windows平台 修复 Windows 上使用在外部资源管理器打开文件时未选中目标文件 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=29907)
* 修复 5.0版本引发的 AI对比工具栏缺少跟随移动，多窗口下进行部分操作导致工具栏不消失 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31128)
* 修复 4.81版本引发的 部分git操作导致的文件变更无法在editor内同步 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=28392)
* 修复 条件编译置灰和 对比选中文件/uni-agent插件代码修改 的预览样式冲突 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=26579)
* 修复 在uniapp项目下uni.没有提示 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31477)
* 新增 HBuilderX CLI 支持通过 config get/set 命令行工具动态查询与管理全局配置项 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31115)
* 新增 HBuilderX CLI 独立编译 App 端 UTS 文件及 uni_modules 模块 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31116)
* 修复 HBuilderX cli launch 命令运行鸿蒙元服务时会卡住 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31740)
* 新增 manifest.json uni-app x Android平台 打包是否压缩so库的可视化选项 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31099)
* 新增 manifest.json uni-app x iOS平台可选模块配置 uni-oauth apple登录 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31102)
* 新增 manifest.json uni-app x 蒸汽模式 Android平台 可选模块配置 uni-network-cronet [文档](https://doc.dcloud.net.cn/uni-app-x/collocation/manifest-android.html#modulesnetwork) <https://issues.dcloud.net.cn/pages/issues/detail?id=31450>
* 新增 鸿蒙App配置增加可选模块配置uni-requestMerchantTransfer [文档](https://doc.dcloud.net.cn/uni-app-x/api/request-merchant-transfer.html) <https://issues.dcloud.net.cn/pages/issues/detail?id=31481>
* 新增 对应用打包所包含的动态库进行体积优化 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31285)

"""

@Test func extractsHBuilderXMarkdownEntriesWithLinksStripped() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "io.dcloud.HBuilderX"))
    let changelog = try #require(ChangelogExtractor.extract(from: hbuilderxFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "5.24.2026081301")
    #expect(changelog.entries[0].date == nil)
    #expect(changelog.entries[0].items.count == 1)
    #expect(changelog.entries[0].items[0] == "修复 uniapp框架的一些Bug")

    #expect(changelog.entries[1].version == "5.23.2026080626")
    #expect(changelog.entries[1].date == nil)
    #expect(changelog.entries[1].items.count == 13)
    // First item: trailing `[详情](url)` stripped clean off the end.
    #expect(
        changelog.entries[1].items.first
            == "Windows平台 修复 Windows 上使用在外部资源管理器打开文件时未选中目标文件")
    // Last item: same — the trailing link is gone, not left as a literal
    // "[详情](https://...)" tail.
    #expect(changelog.entries[1].items.last == "新增 对应用打包所包含的动态库进行体积优化")
    // The uni-network-cronet line carries a `[文档](url)` link immediately
    // followed by a bare `<url>` autolink — both must be stripped, not just one.
    let cronetItem = try #require(
        changelog.entries[1].items.first { $0.contains("uni-network-cronet") })
    #expect(
        cronetItem
            == "新增 manifest.json uni-app x 蒸汽模式 Android平台 可选模块配置 uni-network-cronet")
    #expect(!cronetItem.contains("["))
    #expect(!cronetItem.contains("<"))
}

// Verbatim leading slice (lines 1-13, plus trailing blank line for the same
// lookahead reason as above) of
// https://hx.dcloud.net.cn/zh-cn/Tutorial/changelog/ReleaseNote_alpha.md,
// fetched 2026-08-21. Every version heading carries the "-alpha" suffix, which
// the alpha recipe's version group requires (and the stable recipe's doesn't
// allow) — confirms the suffix survives capture intact rather than being eaten
// by the version pattern's dot-number matching.
private let hbuilderxAlphaFixture = """
## 5.23.2026080313-alpha
* 修复 cli launch 命令运行鸿蒙元服务时会卡住 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31740)

## 5.22.2026072503-alpha
* 修复 条件编译置灰和 对比选中文件/uni-agent插件代码修改 的预览样式冲突 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=26579)
* 修复 5.0版本引发的 AI对比工具栏缺少跟随移动，多窗口下进行部分操作导致工具栏不消失 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31128)
* 新增 HBuilderX CLI 支持通过 config get/set 命令行工具动态查询与管理全局配置项 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31115)
* 新增 HBuilderX CLI 独立编译 App 端 UTS 文件及 uni_modules 模块 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31116)
* 新增 manifest.json uni-app x Android平台 打包是否压缩so库的可视化选项 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31099)
* 新增 manifest.json uni-app x iOS平台可选模块配置 uni-oauth apple登录 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31102)
* 新增 manifest.json uni-app x 蒸汽模式 Android平台 可选模块配置 uni-network-cronet [文档](https://doc.dcloud.net.cn/uni-app-x/collocation/manifest-ios.html#modulesoauth) <https://issues.dcloud.net.cn/pages/issues/detail?id=31450>
* 新增 鸿蒙App配置增加可选模块配置uni-requestMerchantTransfer [文档](https://doc.dcloud.net.cn/uni-app-x/api/request-merchant-transfer.html) <https://issues.dcloud.net.cn/pages/issues/detail?id=31481>
* 新增 对应用打包所包含的动态库进行体积优化 [详情](https://issues.dcloud.net.cn/pages/issues/detail?id=31285)

"""

@Test func extractsHBuilderXAlphaMarkdownEntriesWithSuffix() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "io.dcloud.HBuilderXAlpha"))
    let changelog = try #require(ChangelogExtractor.extract(from: hbuilderxAlphaFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "5.23.2026080313-alpha")
    #expect(changelog.entries[0].items.count == 1)
    #expect(changelog.entries[0].items[0] == "修复 cli launch 命令运行鸿蒙元服务时会卡住")

    #expect(changelog.entries[1].version == "5.22.2026072503-alpha")
    #expect(changelog.entries[1].items.count == 9)
    #expect(
        changelog.entries[1].items.first
            == "修复 条件编译置灰和 对比选中文件/uni-agent插件代码修改 的预览样式冲突")
    #expect(changelog.entries[1].items.last == "新增 对应用打包所包含的动态库进行体积优化")
}

// Trimmed real markup from github.com/ollama/ollama/releases. Two sections:
// v0.24.0 (6 items including a bold model name) and v0.23.4 (2 items). The
// version group strips the leading "v" so stored versions are plain dotted numbers.
private let ollamaFixture = """
<section id="release-v0.24.0" aria-labelledby="hd-abc123">
  <h2 class="sr-only" id="hd-abc123">v0.24.0</h2>
  <div class="d-flex flex-column flex-md-row">
    <div>
      <div class="mb-2 f4">
        <relative-time class="no-wrap" prefix="" datetime="2026-05-14T12:00:00Z">
          14 May 12:00
        </relative-time>
      </div>
    </div>
    <div>
      <div class="markdown-body tmp-my-3"><ul>
        <li><strong>kimi-k2.6</strong> (with vision support)</li>
        <li>New model: <code>qwen3</code></li>
        <li>Faster inference on Apple Silicon</li>
        <li>Fixed crash on model load failure</li>
        <li>Improved error messages</li>
        <li>Updated dependencies</li>
      </ul></div>
    </div>
  </div>
</section>
<section id="release-v0.23.4" aria-labelledby="hd-def456">
  <h2 class="sr-only" id="hd-def456">v0.23.4</h2>
  <div class="d-flex flex-column flex-md-row">
    <div>
      <div class="mb-2 f4">
        <relative-time class="no-wrap" prefix="" datetime="2026-05-13T09:00:00Z">
          13 May 09:00
        </relative-time>
      </div>
    </div>
    <div>
      <div class="markdown-body tmp-my-3"><ul>
        <li><code>ollama launch opencode</code> now supports vision models with image inputs</li>
        <li>Bug fixes &amp; stability improvements</li>
      </ul></div>
    </div>
  </div>
</section>
"""

// Trimmed real markup from github.com/ollama/ollama/releases, read 2026-09-11.
// v0.34.0 is written as prose — paragraphs and no <li> at all — and v0.33.0 puts
// a prose paragraph ahead of its bullet lists. Section ids and timestamps are the
// live ones; the frame between them is abbreviated as in `ollamaFixture`. Bodies
// are verbatim except that v0.34.0's signed image URL is replaced, v0.33.0's image
// is dropped, and v0.33.0 keeps 3 of its 7 bullets.
private let ollamaProseFixture = """
<section id="release-v0.34.0" aria-labelledby="hd-ddc17a0b" data-release-anchor="release-v0.34.0" style="scroll-margin-top: 24px;">
        <h2 class="sr-only" id="hd-ddc17a0b">v0.34.0</h2>
        <div class="tmp-my-5">
          <relative-time class="no-wrap" prefix="" datetime="2026-09-05T23:49:00Z">
        05 Sep 23:49
      </relative-time>
        <div data-pjax="true" data-test-selector="body-content" data-view-component="true" class="markdown-body tmp-my-3"><h2>Use Ollama models in ChatGPT Desktop</h2>
<p>Ollama models can now be used directly in ChatGPT Desktop, so you can keep your existing workflow while running open models. Setup is available from the Ollama app on MacOS.</p>
<a target="_blank" rel="noopener noreferrer" href="https://example.invalid/image.png"><img width="1374" height="1300" alt="CleanShot 2026-09-08 at 11 04 07 AM@2x" src="https://example.invalid/image.png" style="max-width: 100%; height: auto; max-height: 1300px;"></a>
<p>This release also improves structured output performance on Apple Silicon, adds support for OpenAI-compatible client tool search and response compaction.</p>
<p><strong>Full Changelog</strong>: <a class="commit-link" href="https://github.com/ollama/ollama/compare/v0.33.3...v0.34.0"><tt>v0.33.3...v0.34.0</tt></a></p></div>
</div>
</section>
<section id="release-v0.33.0" aria-labelledby="hd-9722df32" data-release-anchor="release-v0.33.0" style="scroll-margin-top: 24px;">
        <h2 class="sr-only" id="hd-9722df32">v0.33.0</h2>
        <div class="tmp-my-5">
          <relative-time class="no-wrap" prefix="" datetime="2026-08-21T22:52:46Z">
        21 Aug 22:52
      </relative-time>
        <div data-pjax="true" data-test-selector="body-content" data-view-component="true" class="markdown-body tmp-my-3"><h2>What's Changed</h2>
<h3>Claude Desktop</h3>
<p>Developers can now easily configure Claude Desktop to seamlessly work with Ollama as a third-party gateway provider.</p>
<h3>Improved caching</h3>
<ul>
<li>Fixed a hang where agent clients that cancel long prefills</li>
<li>Disabled Claude Code's "tokens left" token-countdown system message, which Ollama moved to the front of the prompt and broke the KV cache on every request</li>
</ul>
<h3>Other improvements</h3>
<ul>
<li>Fixed broken default packaging caused by macOS-specific assumptions affecting Linux/Windows builds</li>
</ul>
<p><strong>Full Changelog</strong>: <a class="commit-link" href="https://github.com/ollama/ollama/compare/v0.32.15...v0.33.0"><tt>v0.32.15...v0.33.0</tt></a></p></div>
</div>
</section>
"""

// Trimmed real markup from github.com/rustdesk/rustdesk/releases. Same GitHub
// release-section shape as Ollama, but the sr-only <h2> carries a bare version
// ("1.4.7", no leading "v"). Body opens with a screenshot link before the
// change bullets, and one item uses &amp; to prove entity decoding.
private let rustDeskFixture = """
<section aria-labelledby="hd-ff5db60a">
  <h2 class="sr-only" id="hd-ff5db60a">1.4.7</h2>
  <div class="d-flex flex-column flex-md-row">
    <div>
      <div class="mb-2 f4">
        <relative-time class="no-wrap" prefix="" datetime="2026-06-02T10:14:04Z">
          02 Jun 10:14
        </relative-time>
      </div>
    </div>
    <div>
      <div class="markdown-body tmp-my-3">
        <p><a href="https://example.com/shot.png"><img src="shot.png" alt="screenshot"></a></p>
        <ul>
          <li>Allow disabling the clipboard for security <a href="#1">#14440</a></li>
          <li>Better multi-monitor handling &amp; performance fixes</li>
        </ul>
      </div>
    </div>
  </div>
</section>
<section aria-labelledby="hd-aa11bb22">
  <h2 class="sr-only" id="hd-aa11bb22">1.4.5</h2>
  <div class="d-flex flex-column flex-md-row">
    <div>
      <div class="mb-2 f4">
        <relative-time class="no-wrap" prefix="" datetime="2026-01-09T08:00:00Z">
          09 Jan 08:00
        </relative-time>
      </div>
    </div>
    <div>
      <div class="markdown-body tmp-my-3"><ul>
        <li>Allow configuring remote control permissions for different users</li>
      </ul></div>
    </div>
  </div>
</section>
"""

@Test func extractsRustDeskEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.carriez.rustdesk"))
    let changelog = try #require(ChangelogExtractor.extract(from: rustDeskFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "1.4.7")
    #expect(changelog.entries[0].date == "2026-06-02")
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[1] == "Better multi-monitor handling & performance fixes")
    #expect(changelog.entries[1].version == "1.4.5")
    #expect(changelog.entries[1].date == "2026-01-09")
    #expect(changelog.entries[1].items.count == 1)
}

// Trimmed real markup from docs.orbstack.dev/release-notes. Two VitePress
// h2 entries: v2.1.3 (3 items, May 10) and v2.1.2 (2 items, May 9, one with
// a <strong> tag to prove stripping). OrbStack does not print a year so date
// is kept verbatim as the "(Month Day)" text inside parentheses.
private let orbStackFixture = """
<h2 id="v2-1-3-may-10" tabindex="-1">v2.1.3 (May 10) \
<a class="header-anchor" href="#v2-1-3-may-10" aria-label="Permalink">\u{200B}</a></h2>
<ul>
<li>Fixed proxy support breaking cross-container connections</li>
<li>Fully fixed MongoDB 8 and rseq compatibility issues</li>
<li>Updates: Linux 7.0.5</li>
</ul>
<h2 id="v2-1-2-may-9" tabindex="-1">v2.1.2 (May 9) \
<a class="header-anchor" href="#v2-1-2-may-9" aria-label="Permalink">\u{200B}</a></h2>
<ul>
<li><strong>Activity Monitor TUI: <code>orb top</code></strong></li>
<li>Fixed Dirty Frag (CVE-2026-43284) privilege escalation</li>
</ul>
"""

@Test func extractsOllamaEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.electron.ollama"))
    let changelog = try #require(ChangelogExtractor.extract(from: ollamaFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "0.24.0")
    #expect(changelog.entries[0].date == "2026-05-14")
    #expect(changelog.entries[0].items.count == 6)
    #expect(changelog.entries[0].items[0] == "kimi-k2.6 (with vision support)")
    #expect(changelog.entries[1].version == "0.23.4")
    #expect(changelog.entries[1].date == "2026-05-13")
    #expect(changelog.entries[1].items.count == 2)
    #expect(changelog.entries[1].items[1] == "Bug fixes & stability improvements")
}

// A release written as prose used to yield no items and be dropped — and it was
// the newest one, so the pane started a release behind and `duo verify` said so
// (#507). Each assertion is one way to get the fallback wrong: without it the
// entry disappears; without its compare-link exclusion that line becomes the last
// item; tried before the bullets, v0.33.0's intro paragraph replaces its list.
@Test func extractsOllamaProseReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.electron.ollama"))
    let changelog = try #require(ChangelogExtractor.extract(from: ollamaProseFixture, using: recipe))

    #expect(changelog.entries.map(\.version) == ["0.34.0", "0.33.0"])
    #expect(changelog.entries[0].date == "2026-09-05")
    #expect(changelog.entries[0].items == [
        "Ollama models can now be used directly in ChatGPT Desktop, so you can keep your existing workflow while running open models. Setup is available from the Ollama app on MacOS.",
        "This release also improves structured output performance on Apple Silicon, adds support for OpenAI-compatible client tool search and response compaction.",
    ])
    #expect(changelog.entries[1].items == [
        "Fixed a hang where agent clients that cancel long prefills",
        #"Disabled Claude Code's "tokens left" token-countdown system message, which Ollama moved to the front of the prompt and broke the KV cache on every request"#,
        "Fixed broken default packaging caused by macOS-specific assumptions affecting Linux/Windows builds",
    ])
}

// Trimmed real markup from github.com/ollama/ollama/releases, read 2026-10-06.
// The release candidate tagged `v0.40.0-rc3` is NAMED `v0.40.0`, so its h2 reads
// like a final release; only the "Pre-release" labels (verbatim, both of them)
// mark it. `/releases/latest` answered `v0.35.1` the same day. Section ids, h2s,
// labels and timestamps are the live ones; bodies keep their opening paragraphs.
private let ollamaPrereleaseFixture = """
<section id="release-v0.40.0-rc3" aria-labelledby="hd-358e1fde" data-release-anchor="release-v0.40.0-rc3" style="scroll-margin-top: 24px;">
    <h2 class="sr-only" id="hd-358e1fde">v0.40.0</h2>
    <div class="tmp-my-5">
        <span data-view-component="true" class="tmp-mr-3 f1 text-bold d-inline"><a href="/ollama/ollama/releases/tag/v0.40.0-rc3" data-view-component="true" class="Link--primary Link">v0.40.0</a></span>
      <span>
        <span data-view-component="true" class="Label Label--warning Label--large v-align-text-bottom d-none d-md-inline-block">Pre-release</span>
      </span>
    <div class="tmp-mt-3 ml-2 d-md-none">
      <span data-view-component="true" class="Label Label--warning Label--large v-align-text-bottom">Pre-release</span>
    </div>
      <relative-time class="no-wrap" prefix="" datetime="2026-09-25T03:31:52Z">
        25 Sep 03:31
      </relative-time>
        <div data-pjax="true" data-test-selector="body-content" data-view-component="true" class="markdown-body tmp-my-3"><h2>What's Changed</h2>
<p><strong>Models run on MLX on Apple Silicon by default</strong></p>
<p>In this release, on Apple Silicon devices, model architectures supported by the MLX runtime will automatically run on MLX.</p></div>
</div>
</section>
<section id="release-v0.35.1" aria-labelledby="hd-fd0b7d40" data-release-anchor="release-v0.35.1" style="scroll-margin-top: 24px;">
    <h2 class="sr-only" id="hd-fd0b7d40">v0.35.1</h2>
    <div class="tmp-my-5">
        <span data-view-component="true" class="tmp-mr-3 f1 text-bold d-inline"><a href="/ollama/ollama/releases/tag/v0.35.1" data-view-component="true" class="Link--primary Link">v0.35.1</a></span>
      <relative-time class="no-wrap" prefix="" datetime="2026-09-29T20:14:22Z">
        29 Sep 20:14
      </relative-time>
        <div data-pjax="true" data-test-selector="body-content" data-view-component="true" class="markdown-body tmp-my-3"><h2>Clef decision models</h2>
<p>Clef (27B) and Clef Flash (9B) are multimodal: requests can now include images alongside the text state, shared by all questions and scored jointly with it.</p></div>
</div>
</section>
"""

// A release candidate named after its target version read as that release, so
// the pane ran ahead of `/releases/latest` and `duo verify` flagged it (#872).
@Test func skipsOllamaPrereleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.electron.ollama"))
    let changelog = try #require(ChangelogExtractor.extract(from: ollamaPrereleaseFixture, using: recipe))

    #expect(changelog.entries.map(\.version) == ["0.35.1"])
    #expect(changelog.entries[0].date == "2026-09-29")
    #expect(changelog.entries[0].items == [
        "Clef (27B) and Clef Flash (9B) are multimodal: requests can now include images alongside the text state, shared by all questions and scored jointly with it.",
    ])
}

@Test func ollamaPreviewNotesUseTheTagAndIncludeStableFallback() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "com.electron.ollama", channel: .preview))
    let changelog = try #require(ChangelogExtractor.extract(from: ollamaPrereleaseFixture, using: recipe))
    #expect(changelog.entries.map(\.version) == ["0.40.0-rc3", "0.35.1"])
}

@Test func ollamaStableNotesRequireBothAFinalTagAndNoPrereleaseBadge() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.electron.ollama"))
    let unmarkedCandidate = ollamaPrereleaseFixture.replacingOccurrences(of: ">Pre-release<", with: ">Latest<")
    let markedFinalTag = ollamaPrereleaseFixture.replacingOccurrences(of: "v0.40.0-rc3", with: "v0.40.0")
    for feed in [unmarkedCandidate, markedFinalTag] {
        let changelog = try #require(ChangelogExtractor.extract(from: feed, using: recipe))
        #expect(changelog.entries.map(\.version) == ["0.35.1"])
    }
}

@Test func extractsOrbStackEntriesInOrder() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "dev.kdrag0n.MacVirt"))
    let changelog = try #require(ChangelogExtractor.extract(from: orbStackFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "2.1.3")
    #expect(changelog.entries[0].date == "May 10")
    #expect(changelog.entries[0].items.count == 3)
    #expect(changelog.entries[0].items[0] == "Fixed proxy support breaking cross-container connections")
    #expect(changelog.entries[1].version == "2.1.2")
    #expect(changelog.entries[1].date == "May 9")
    #expect(changelog.entries[1].items.count == 2)
    #expect(changelog.entries[1].items[0] == "Activity Monitor TUI: orb top")
}

// Real (trimmed) slice of api.github.com/repos/zed-industries/zed/releases as of
// 2026-08-21: 4 of the 100 sampled releases, in the API's actual newest-first
// order — v1.17.0-pre, v1.16.1, v1.16.1-pre, v1.15.1 — so decode order is a real
// property of this fixture, not something the test asserts into existence.
// Bodies are truncated to their first 1-2 bullets (full bodies ran 700–14000
// chars) and CRLF-normalized to LF (the live API mixes both across releases;
// `GitHubMarkdownParser`/`CharacterSet.newlines` treat them identically, so this
// is a lossless simplification for the fixture, not a behavior change). Tags,
// dates, and every character of the kept bullets are verbatim from the real
// response — including the real PR-link/attribution markdown, which is why the
// items below still carry `([#62577](...); thanks [x](...))`.
let zedGitHubReleasesFixture = #"""
[
  {
    "tag_name": "v1.17.0-pre",
    "prerelease": true,
    "published_at": "2026-08-19T17:47:30Z",
    "body": "This week's release includes tabular data previews for CSV, TSV, PSV, and SSV files with sortable and resizable columns, value-based row filtering, and right-click copying; new Git blame and stashing actions; and lower memory use when opening large files.\n\n## Shipped by the Zed Guild 🛡️\n\n- Added support for low reasoning effort for DeepSeek V4 Flash and V4 Pro. ([#62577](https://github.com/zed-industries/zed/pull/62577); thanks [lingyaochu](https://github.com/lingyaochu))\n- Improved JetBrains keymap behavior with CamelHump-style subword navigation for `alt-left`, `alt-right`, `shift-alt-left`, and `shift-alt-right` in editors. ([#51540](https://github.com/zed-industries/zed/pull/51540); thanks [loadingalias](https://github.com/loadingalias))"
  },
  {
    "tag_name": "v1.16.1",
    "prerelease": false,
    "published_at": "2026-08-19T16:11:34Z",
    "body": "This week's release includes Gemini 3.6 Flash support, collapsible grouped changes and optional stash messages in the Git Panel, zooming and horizontal scrolling for Mermaid diagrams, and a new setting for controlling whether the Terminal Panel opens automatically in new workspaces.\n\n## Shipped by the Zed Guild 🛡️\n\n- Improved Git Panel organization by making grouped change sections collapsible. ([#62441](https://github.com/zed-industries/zed/pull/62441); thanks [chirivelli](https://github.com/chirivelli))\n- Linux: Improved memory usage. ([#62192](https://github.com/zed-industries/zed/pull/62192); thanks [tidely](https://github.com/tidely))"
  },
  {
    "tag_name": "v1.16.1-pre",
    "prerelease": true,
    "published_at": "2026-08-18T15:58:22Z",
    "body": "- Fixed an issue where the Cursor ACP agent would fail to start ([#62826](https://github.com/zed-industries/zed/pull/62826))\n- Added git_gutter_width setting to the Settings UI with default (font-size-scaled) and custom (fixed pixel width) options ([#62813](https://github.com/zed-industries/zed/pull/62813))"
  },
  {
    "tag_name": "v1.15.1",
    "prerelease": false,
    "published_at": "2026-08-18T16:05:04Z",
    "body": "- Fixed an issue where the Cursor ACP agent would fail to start ([#62825](https://github.com/zed-industries/zed/pull/62825))\n- Git: Fixed the GPG passphrase modal appearing on every commit for users whose configured pinentry (e.g. pinentry-mac with the macOS Keychain) can supply the passphrase without Zed's help. Zed now only prompts when gpg cannot obtain the passphrase on its own. ([#62783](https://github.com/zed-industries/zed/pull/62783))"
  }
]
"""#

@Test func zedRecipesAreStructuredJSONSharingOneURL() throws {
    let stable = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "dev.zed.Zed"))
    let preview = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "dev.zed.Zed-Preview"))
    #expect(stable.structuredFormat == .zedGitHubReleases)
    #expect(preview.structuredFormat == .zedGitHubReleases)
    #expect(stable.channel == .stable)
    #expect(preview.channel == .preview)
    // Same endpoint for both — the whole reason `channel` exists on the format.
    #expect(stable.source == preview.source)
}

@Test func openMouseChangelogKeepsStableReleaseNotes() throws {
    let fixture = #"""
    [
      {
        "tag_name": "v1.0.3-arch-dev.1",
        "prerelease": true,
        "draft": false,
        "published_at": "2026-12-01T00:11:21Z",
        "body": "Development prerelease for Arch Linux (x86_64)"
      },
      {
        "tag_name": "v1.0.3",
        "prerelease": false,
        "draft": false,
        "published_at": "2026-12-01T00:09:12Z",
        "body": "### New\n\n- highlight Updates footer button when an update is available\n\n### Fixed\n\n- clip top/bottom footer row highlights to rounded corners and add OPENMOUSE_MOCK_UPDATE\n"
      }
    ]
    """#
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "app.openmouse.desktop"))
    let format = try #require(recipe.structuredFormat)
    let changelog = try #require(StructuredChangelogDecoder.decode(
        fixture, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries,
        tagPattern: recipe.tagPattern))
    #expect(changelog.entries.map(\.version) == ["1.0.3"])
    let entry = try #require(changelog.entries.first)
    #expect(entry.items == [
        "highlight Updates footer button when an update is available",
        "clip top/bottom footer row highlights to rounded corners and add OPENMOUSE_MOCK_UPDATE",
    ])
}

@Test func flickChangelogKeepsStableFeaturesAndFixes() throws {
    let fixture = #"""
    [
      {
        "tag_name": "v0.2.0-rc.1",
        "prerelease": false,
        "draft": false,
        "body": "- An unflagged release candidate"
      },
      {
        "tag_name": "v0.1.2",
        "prerelease": false,
        "draft": false,
        "body": "## Features\n\n### Library and Downloads pages say what's happening, with a way forward\n\n- Home no longer shows **See All** over nothing.\n\n## Fixes\n\n### Posters no longer flash black, and switches and buttons respond to the pointer\n\n- A poster that is still loading shows its placeholder instead of a black box."
      },
      {
        "tag_name": "v0.1.1",
        "prerelease": false,
        "draft": false,
        "body": "## Features\n\n### Flick tells you when a new version is out\n\nFlick checks when it opens and every 12 hours, with one request to GitHub's API."
      }
    ]
    """#
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "app.Flick.Flick"))
    let format = try #require(recipe.structuredFormat)
    let changelog = try #require(StructuredChangelogDecoder.decode(
        fixture, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries,
        tagPattern: recipe.tagPattern))
    #expect(changelog.entries.map(\.version) == ["0.1.2", "0.1.1"])
    #expect(changelog.entries.first?.items == [
        "Home no longer shows **See All** over nothing.",
        "A poster that is still loading shows its placeholder instead of a black box.",
    ])
    #expect(changelog.entries.last?.items.first?.contains("Flick checks when it opens") == true)
}

@Test func quietChangelogKeepsOneLanguageAndStableHistory() throws {
    let fixture = #"""
    [
      {
        "tag_name": "v0.2.2-rc.1",
        "prerelease": false,
        "draft": false,
        "body": "- An unflagged release candidate"
      },
      {
        "tag_name": "v0.2.1",
        "prerelease": false,
        "draft": false,
        "published_at": "2026-12-01T09:40:40Z",
        "body": "# Quiet 0.2.1\n\n## 中文\n\n- Markdown：\n  - 脚注显示成上标，保存时原样写回。\n\n## English\n\n- Markdown:\n  - footnotes read as superscripts, and are written back as they were;\n\n## Packages / 安装包\n\n- macOS: Apple Silicon and Intel DMGs"
      },
      {
        "tag_name": "v0.1.4",
        "prerelease": false,
        "draft": false,
        "body": "- 深色模式：跟随系统，也可以手动切换。"
      }
    ]
    """#
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.s1dashu.quietmd"))
    let changelog = try #require(ChangelogService.parse(recipe, body: fixture))

    #expect(changelog.entries.map(\.version) == ["0.2.1", "0.1.4"])
    let latest = try #require(changelog.entries.first)
    #expect(latest.items.contains { $0.contains("脚注显示成上标，保存时原样写回。") })
    #expect(!latest.items.contains { $0.contains("footnotes") || $0.contains("DMGs") })
    #expect(changelog.entries.last?.items.contains { $0.contains("深色模式") } == true)
}

@Test func decodesZedStableFromGitHubReleases() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        zedGitHubReleasesFixture, format: .zedGitHubReleases, channel: .stable, maxEntries: 15))

    // Only the two non-prerelease entries, in the API's newest-first order.
    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "1.16.1")
    #expect(changelog.entries[0].date == "2026-08-19")
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0]
        == "Improved Git Panel organization by making grouped change sections collapsible. ([#62441](https://github.com/zed-industries/zed/pull/62441); thanks [chirivelli](https://github.com/chirivelli))")
    #expect(changelog.entries[1].version == "1.15.1")
    #expect(changelog.entries[1].date == "2026-08-18")
    #expect(changelog.entries[1].items.count == 2)
    // Explicitly pin the last item: the version-normalization and the markdown
    // link both survive to the end of the list, not just the first entry.
    #expect(changelog.entries[1].items.last
        == "Git: Fixed the GPG passphrase modal appearing on every commit for users whose configured pinentry (e.g. pinentry-mac with the macOS Keychain) can supply the passphrase without Zed's help. Zed now only prompts when gpg cannot obtain the passphrase on its own. ([#62783](https://github.com/zed-industries/zed/pull/62783))")
}

@Test func decodesZedPreviewFromGitHubReleasesNormalizingPreSuffix() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        zedGitHubReleasesFixture, format: .zedGitHubReleases, channel: .preview, maxEntries: 15))

    #expect(changelog.entries.count == 2)
    // "v1.17.0-pre" -> "1.17.0": leading `v` and trailing `-pre` both stripped so
    // the rail version matches the installed CFBundleShortVersionString.
    #expect(changelog.entries[0].version == "1.17.0")
    #expect(changelog.entries[0].date == "2026-08-19")
    #expect(changelog.entries[1].version == "1.16.1")
    #expect(changelog.entries[1].date == "2026-08-18")
    #expect(changelog.entries[1].items.last
        == "Added git_gutter_width setting to the Settings UI with default (font-size-scaled) and custom (fixed pixel width) options ([#62813](https://github.com/zed-industries/zed/pull/62813))")
}

@Test func zedChannelsDoNotLeak() throws {
    // A stable decode must never surface a `-pre`-tagged version, and vice versa
    // — the whole point of routing both channels through one shared endpoint.
    let stable = try #require(StructuredChangelogDecoder.decode(
        zedGitHubReleasesFixture, format: .zedGitHubReleases, channel: .stable, maxEntries: 15))
    #expect(!stable.entries.contains { $0.version.contains("17.0") })
    #expect(stable.entries.allSatisfy { !$0.version.hasSuffix("-pre") })

    let preview = try #require(StructuredChangelogDecoder.decode(
        zedGitHubReleasesFixture, format: .zedGitHubReleases, channel: .preview, maxEntries: 15))
    #expect(!preview.entries.contains { $0.version == "1.16.1" && $0.date == "2026-08-19" })
}

@Test func recipeDecodesFromTerseJSON() throws {
    // Only `bundleID` and `source` are required; every omitted field takes the
    // initializer's default (`RecipeCoding`). The two patterns are set here only
    // because this recipe uses them.
    let json = """
    {
      "bundleID": "com.foo.bar",
      "source": "https://foo.example/changelog",
      "entryPattern": "<h2>(?<version>[^<]+)</h2>(?<body>.*?)<hr>",
      "itemPatterns": ["<li>(?<item>.*?)</li>"]
    }
    """
    let recipe = try JSONDecoder().decode(ChangelogRecipe.self, from: Data(json.utf8))
    #expect(recipe.bundleID == "com.foo.bar")
    #expect(recipe.mode == .html)        // defaulted
    #expect(recipe.stripTags == true)    // defaulted
    #expect(recipe.maxEntries == 40)     // defaulted
    #expect(recipe.minItemLength == 1)   // defaulted
}

// Trimmed real markup from tailscale.com/changelog. Two `-client` articles plus
// one service-only article (Kubernetes Operator, no "Tailscale v" h3) that must
// be silently skipped, yielding exactly two entries.
private let tailscaleFixture = """
<article id="2026-06-01" class="flex w-full">\
<aside class="md:flex-[0_1_200px]">\
<h2 class="date-heading text-subheading-black"><a href="#2026-06-01">Jun 1, 2026</a></h2>\
</aside>\
<div class="md:flex-[1_1_843px]"><div class="changelog-date-group dark space-y-6">\
<div id="2026-06-01-client" class="changelog-entry scroll-mt-28">\
<header><h3 class="changelog-title t-20">Tailscale v1.98.5</h3></header>\
<div><div class="t-b18 changelog-entry"><h5>All Apple Platforms</h5>\n\
<ul>\n<li data-change="changed">macOS and iOS clients are now built using the xCode 26.5 toolchain.</li>\n</ul>\n\
</div></div></div></div></div></article>\
<article id="2026-05-28" class="flex w-full">\
<aside class="md:flex-[0_1_200px]">\
<h2 class="date-heading text-subheading-black"><a href="#2026-05-28">May 28, 2026</a></h2>\
</aside>\
<div class="md:flex-[1_1_843px]"><div class="changelog-date-group dark space-y-6">\
<div id="2026-05-28-client" class="changelog-entry scroll-mt-28">\
<header><h3 class="changelog-title t-20">Tailscale v1.98.4</h3></header>\
<div><div class="t-b18 changelog-entry"><h5>All Platforms</h5>\n\
<ul>\n<li data-change="fixed">An issue causing a deadlock when processing peer changes.</li>\n</ul>\n\
</div></div></div></div></div></article>\
<article id="2026-05-29" class="flex w-full">\
<aside class="md:flex-[0_1_200px]">\
<h2 class="date-heading text-subheading-black"><a href="#2026-05-29">May 29, 2026</a></h2>\
</aside>\
<div class="md:flex-[1_1_843px]"><div class="changelog-date-group dark space-y-6">\
<div id="2026-05-29-service" class="changelog-entry scroll-mt-28">\
<header><h3 class="changelog-title t-20">Tailscale Kubernetes Operator v1.98.2</h3></header>\
<div><ul><li data-change="changed">A new release of the Tailscale Kubernetes Operator is available.</li></ul></div>\
</div></div></div></article>
"""

@Test func extractsTailscaleClientEntriesAndSkipsServiceOnly() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "io.tailscale.ipn.macsys"))
    let changelog = try #require(ChangelogExtractor.extract(from: tailscaleFixture, using: recipe))

    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "1.98.5")
    #expect(changelog.entries[0].date == "2026-06-01")
    #expect(changelog.entries[0].items.count == 1)
    #expect(changelog.entries[0].items[0] == "macOS and iOS clients are now built using the xCode 26.5 toolchain.")
    #expect(changelog.entries[1].version == "1.98.4")
    #expect(changelog.entries[1].date == "2026-05-28")
    #expect(changelog.entries[1].items.count == 1)
    #expect(changelog.entries[1].items[0] == "An issue causing a deadlock when processing peer changes.")
}

// Trimmed real shape of releases.warp.dev/channel_versions.json: a per-channel
// `changelogs` map whose entries are NOT in newest-first order (the June build is
// listed AFTER May), one entry with empty `markdown_sections` that must be skipped,
// markdown PR links to flatten, and a separate `preview` channel that must not leak
// into a `stable` decode. This is what the docs-site HTML scrape was replaced with.
private let warpFeedFixture = """
{
  "stable": { "version": "v0.2026.06.10.09.27.stable_01" },
  "changelogs": {
    "stable": {
      "v0.2026.05.20.09.21.stable_03": {
        "date": "2026-05-20T09:21:00+00:00",
        "markdown_sections": [
          { "title": "Improvements",
            "markdown": "* Added support for double-clicking pane dividers to evenly redistribute panes." }
        ]
      },
      "v0.2026.06.10.09.27.stable_01": {
        "date": "2026-06-10T09:27:00+0000",
        "markdown_sections": [
          { "title": "New features",
            "markdown": "* Git operations are now supported on remote sessions ([#12230](https://github.com/warpdotdev/warp/pull/12230))" },
          { "title": "Bug fixes",
            "markdown": "* Fixed a crash that could occur after clearing a terminal. ([#12085](https://github.com/warpdotdev/warp/pull/12085))\\n* Applied the latest security patches." }
        ]
      },
      "v0.2026.04.29.00.00.stable_00": {
        "date": "2026-04-29T00:00:00+0000",
        "markdown_sections": []
      }
    },
    "preview": {
      "v0.2026.06.11.10.00.preview_00": {
        "date": "2026-06-11T10:00:00+0000",
        "markdown_sections": [
          { "title": "New features", "markdown": "* A preview-only feature." }
        ]
      }
    }
  }
}
"""

@Test func warpRecipeIsStructuredJSON() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "dev.warp.Warp-Stable"))
    #expect(recipe.structuredFormat == .warpChannelVersions)
    #expect(recipe.channel == .stable)
    #expect(recipe.source.absoluteString == "https://releases.warp.dev/channel_versions.json")
}

@Test func decodesWarpStableSortedNewestFirstSkippingEmpty() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        warpFeedFixture, format: .warpChannelVersions, channel: .stable, maxEntries: 20))

    // The empty-`markdown_sections` April entry is dropped; the remaining two are
    // ordered newest-first despite the June build being listed second in the JSON.
    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "0.2026.06.10.09.27.01")
    #expect(changelog.entries[0].date == "2026-06-10")
    // Sections flatten into one ordered list: 1 (New features) + 2 (Bug fixes).
    #expect(changelog.entries[0].items.count == 3)
    // Markdown PR link `([#12230](url))` flattens to `(#12230)`.
    #expect(changelog.entries[0].items[0] == "Git operations are now supported on remote sessions (#12230)")
    #expect(changelog.entries[0].items[1] == "Fixed a crash that could occur after clearing a terminal. (#12085)")
    #expect(changelog.entries[0].items[2] == "Applied the latest security patches.")
    #expect(changelog.entries[1].version == "0.2026.05.20.09.21.03")
    #expect(changelog.entries[1].date == "2026-05-20")
    #expect(changelog.entries[1].items == ["Added support for double-clicking pane dividers to evenly redistribute panes."])
}

@Test func warpChannelsDoNotLeak() throws {
    // A `stable` decode must not surface the `preview`-only build, and vice versa.
    let stable = try #require(StructuredChangelogDecoder.decode(
        warpFeedFixture, format: .warpChannelVersions, channel: .stable, maxEntries: 20))
    #expect(!stable.entries.contains { $0.version.contains("06.11") })

    let preview = try #require(StructuredChangelogDecoder.decode(
        warpFeedFixture, format: .warpChannelVersions, channel: .preview, maxEntries: 20))
    #expect(preview.entries.count == 1)
    #expect(preview.entries[0].version == "0.2026.06.11.10.00.00")
}

// Warp's `changelogs.dev` sub-feed is fixture data, not release notes: one entry
// whose key tracks the live dev build but whose body is the pre-2022 `sections`
// shape carrying literal "dev 1"/"dev 2" placeholders under a 2021 date (plus
// `[TEST]` oz_updates). Two guards, because the failure would be showing that junk
// under a real installed version:
//   1. the decoder ignores `sections` entirely, so a dev-shaped feed yields nil;
//   2. no Warp-Dev recipe is registered, so the workbench never even asks.
private let warpDevPlaceholderFixture = """
{
  "dev": { "version": "v0.2026.08.07.08.31.dev_00" },
  "changelogs": {
    "dev": {
      "v0.2026.08.07.08.31.dev_00": {
        "date": "2021-11-23T10:07:01-06:00",
        "sections": [ { "title": "dev", "items": ["dev 1", "dev 2"] } ],
        "oz_updates": ["[TEST] Testing Oz recent updates!"]
      }
    }
  }
}
"""

@Test func warpDevPlaceholderFeedDecodesToNothing() {
    #expect(StructuredChangelogDecoder.decode(
        warpDevPlaceholderFixture, format: .warpChannelVersions,
        channel: .dev, maxEntries: 20) == nil)
}

@Test func warpDevHasNoChangelogRecipe() {
    #expect(ChangelogRecipeRegistry.recipe(
        forBundleID: "dev.warp.Warp-Dev", channel: .dev) == nil)
    // Stable and Preview still resolve to their own channel's recipe.
    #expect(ChangelogRecipeRegistry.recipe(
        forBundleID: "dev.warp.Warp-Preview", channel: .preview)?.channel == .preview)
    #expect(ChangelogRecipeRegistry.recipe(
        forBundleID: "dev.warp.Warp-Stable", channel: .stable)?.channel == .stable)
}

@Test func warpDecodeRespectsMaxEntries() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        warpFeedFixture, format: .warpChannelVersions, channel: .stable, maxEntries: 1))
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "0.2026.06.10.09.27.01")
}

// Two builds in the SAME minute-timestamp whose `_NN` counter has crossed into two
// digits: `_10` is newer than `_9`, but a plain descending lexical sort ranks `_9`
// first (because '9' > '1'). The decoder must compare the counter numerically.
@Test func warpSortHandlesWideBuildCounterNumerically() throws {
    let feed = """
    {
      "changelogs": {
        "stable": {
          "v0.2026.06.10.09.27.stable_9": {
            "date": "2026-06-10T09:27:00+0000",
            "markdown_sections": [ { "title": "x", "markdown": "* build nine" } ]
          },
          "v0.2026.06.10.09.27.stable_10": {
            "date": "2026-06-10T09:27:00+0000",
            "markdown_sections": [ { "title": "x", "markdown": "* build ten" } ]
          }
        }
      }
    }
    """
    let changelog = try #require(StructuredChangelogDecoder.decode(
        feed, format: .warpChannelVersions, channel: .stable, maxEntries: 20))
    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].items == ["build ten"])
    #expect(changelog.entries[1].items == ["build nine"])
}

// A change line that links to a URL containing parentheses must flatten to the link
// text with no dangling `)`, and an inline image must be stripped (not decay to a
// stray `!alt`).
@Test func warpBulletFlattensParenURLsAndStripsImages() throws {
    let feed = """
    {
      "changelogs": {
        "stable": {
          "v0.2026.06.10.09.27.stable_01": {
            "date": "2026-06-10T09:27:00+0000",
            "markdown_sections": [
              { "title": "Notes",
                "markdown": "* See [docs](https://en.wikipedia.org/wiki/Foo_(bar)) for details\\n* ![shot](https://x/y.png) Added a thing" }
            ]
          }
        }
      }
    }
    """
    let changelog = try #require(StructuredChangelogDecoder.decode(
        feed, format: .warpChannelVersions, channel: .stable, maxEntries: 20))
    #expect(changelog.entries[0].items[0] == "See docs for details")
    #expect(changelog.entries[0].items[1] == "Added a thing")
}

// Trimmed real markup from videolan.org/vlc/releases/3.0.23.html: the slash-form
// heading, two <ul> columns of fixes (one item carries an inline <a> link to be
// tag-stripped), then the "3.0 Highlights" marketing <h1> that the body lookahead
// must stop before — its feature bullets must NOT leak into the Fixes entry.
private let vlcFixture = """
<section class="features">
<div class="container">
<h1 style='margin-bottom: 12px;'>3.0.22/3.0.23 Fixes</h1>
<div class="row">
<div class="col-sm-6"><ul>
<li style="padding-bottom: 8px;">VLC 3.0.23 is the twenty-fourth update of "Vetinari":</li>
<li>Codec updates, notably dav1d, ffmpeg, libvpx</li>
</ul></div>
<div class="col-sm-6"><ul>
<li>Allow renaming/moving/deleting of playing file on Windows</li>
<li>Fixed multiple security issues, which are detailed <a href="/security/sb-vlc3022.html">here</a></li>
</ul></div>
</div>
</div>
<div class="container">
<h1 style='margin-bottom: 12px;'>3.0 Highlights</h1>
<ul><li>VLC 3.0 "Vetinari" is a new major update of VLC</li></ul>
</div>
</section>
"""

@Test func extractsVLCFixesAndSkipsMarketingHighlights() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.videolan.vlc"))
    let changelog = try #require(ChangelogExtractor.extract(from: vlcFixture, using: recipe))

    // One entry; version is the final (current) build, not the superseded 3.0.22.
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "3.0.23")
    // Four fixes across both columns; the "3.0 Highlights" bullet must be excluded.
    #expect(changelog.entries[0].items.count == 4)
    #expect(changelog.entries[0].items[1] == "Codec updates, notably dav1d, ffmpeg, libvpx")
    // Inline <a> link is tag-stripped to plain text.
    #expect(changelog.entries[0].items[3] == "Fixed multiple security issues, which are detailed here")
}

// Trimmed real markup from videolan.org/vlc/releases/3.0.24.html (issue #812):
// the release block is now headed "3.0.24 Highlights" instead of "X Fixes", and
// is followed by the generic "3.0 Highlights" marketing <h1>, which must not
// become an entry of its own (a two-part "3.0" is not a release version).
private let vlc3024Fixture = """
<section class="features">
<div class="container">
<h1 style='margin-bottom: 12px;'>3.0.24 Highlights</h1>
<div class="row">
<div class="col-sm-6"><ul>
<li><b>Over 130 security fixes</b> across VLC and its bundled libraries</li>
<li>Upgrades FFmpeg from 4.4 to 8.1.2</li>
</ul></div>
<div class="col-sm-6"><ul>
<li>Fixes the AudioToolbox MIDI synthesizer crash on macOS 26 and later</li>
</ul></div>
</div>
<p>Read the <a href="https://code.videolan.org/videolan/vlc/-/raw/3.0.24/NEWS">full changelog</a>.</p>
</div>
<div class="container">
<h1 style='margin-bottom: 12px;'>3.0 Highlights</h1>
<ul><li>VLC 3.0 "Vetinari" is a new major update of VLC</li></ul>
</div>
</section>
"""

@Test func extractsVLCReleaseHighlightsAndSkipsGenericHighlights() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.videolan.vlc"))
    let changelog = try #require(ChangelogExtractor.extract(from: vlc3024Fixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "3.0.24")
    #expect(changelog.entries[0].items == [
        "Over 130 security fixes across VLC and its bundled libraries",
        "Upgrades FFmpeg from 4.4 to 8.1.2",
        "Fixes the AudioToolbox MIDI synthesizer crash on macOS 26 and later",
    ])

    // With the release block gone, the generic "3.0 Highlights" block alone must
    // not be read as a release named "3.0".
    let genericOnly = vlc3024Fixture.replacingOccurrences(of: "3.0.24 Highlights", with: "Downloads")
    #expect(ChangelogExtractor.extract(from: genericOnly, using: recipe)?.entries.isEmpty ?? true)
}

// MARK: - Index link-following (two-stage resolution)

// Trimmed real markup from www.videolan.org/vlc/releases/: the newest-first list
// of per-version links. Nav/footer links to other *.html pages must NOT be picked
// — only /vlc/releases/<digit>… qualifies — and the merged "3.0.19/3.0.20" entry
// points at a page named after neither-version-alone (3.0.20.html), which is
// exactly why we follow the real href instead of templating a version number.
private let vlcIndexFixture = """
<a href="/vlc/features.html">Features</a>
<h1>VLC Releases</h1>
<h2>VLC 3.0.x branch</h2>
<a href="/vlc/releases/3.0.23.html">VLC 3.0.23</a>
<a href="/vlc/releases/3.0.21.html">VLC 3.0.21</a>
<a href="/vlc/releases/3.0.20.html">VLC 3.0.19/3.0.20</a>
<a href="/vlc/releases/3.0.18.html">VLC 3.0.18</a>
"""

private let ghosttyIndexFixture = """
<nav><a href="/docs/install">Install</a></nav>
<a href="/docs/install/release-notes/1-3-1">1.3.1</a>
<a href="/docs/install/release-notes/1-3-0">1.3.0</a>
<a href="/docs/install/release-notes/1-2-3">1.2.3</a>
"""

@Test func followsFirstVLCReleaseLinkSkippingNavLinks() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.videolan.vlc"))
    let pattern = try #require(recipe.indexLinkPattern)
    let url = ChangelogService.firstLink(in: vlcIndexFixture, pattern: pattern, base: recipe.source)
    // The /vlc/features.html nav link is skipped; the first release link wins and
    // resolves to an absolute URL against the index page.
    #expect(url?.absoluteString == "https://www.videolan.org/vlc/releases/3.0.23.html")
}

@Test func followsFirstGhosttyReleaseLink() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.mitchellh.ghostty"))
    let pattern = try #require(recipe.indexLinkPattern)
    let url = ChangelogService.firstLink(in: ghosttyIndexFixture, pattern: pattern, base: recipe.source)
    #expect(url?.absoluteString == "https://ghostty.org/docs/install/release-notes/1-3-1")
}

@Test func firstLinkReturnsNilWhenNoMatch() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.videolan.vlc"))
    let pattern = try #require(recipe.indexLinkPattern)
    let url = ChangelogService.firstLink(
        in: "<a href=\"/about.html\">About</a>", pattern: pattern, base: recipe.source)
    #expect(url == nil)
}

// Air — a trimmed slice of the real `data.services.jetbrains.com/products/
// releases?code=AIR&type=eap,preview,release` response (the per-build notes,
// two <li> of 262.834.41 kept), JSON-escaped on the wire. Covers every shape:
//   - 262.834.50: bare <p> prose + the "Share your feedback" footer <p>
//   - 262.834.41: <h4> headline + <ul><li> bullets + footer
//   - 262.43.32: <h4> + <p> prose + a "Learn more … and share your feedback" <p>
//   - 261.474.25: <meta> + <p>, footer as bare text outside any tag
//   - 261.311.29: empty `whatsnew` → skipped
// `version` is the shared "262.834" train; the entry must key on `build`.
private let airFixture = #"""
{"AIR":[{"date":"2026-09-22","type":"preview","version":"262.834","build":"262.834.50","whatsnew":"<p>Junie: improved reliability of AI access authentication, fixing intermittent sign-in failures in some environments.</p>\n<p>Share your feedback with us via the <a href=\"https://youtrack.jetbrains.com/newIssue?project=AIR\">issue tracker</a> or <a href=\"https://air-support.jetbrains.com/hc/en-us/requests/new\">contact form</a>.</p>"},{"date":"2026-09-10","type":"preview","version":"262.834","build":"262.834.41","whatsnew":"<h4>Run agents in any folder, improved Task list, and stability improvements</h4>\n<ul>\n <li>Git repository no longer required — open any folder and start a task</li>\n <li>In the Task list, you can now pin tasks, have more flexible task grouping, and control the list density</li>\n</ul>\n<p>Share your feedback with us via the <a href=\"https://youtrack.jetbrains.com/newIssue?project=AIR\">issue tracker</a> or <a href=\"https://air-support.jetbrains.com/hc/en-us/requests/new\">contact form</a>.</p>"},{"date":"2026-06-30","type":"preview","version":"262.43","build":"262.43.32","whatsnew":"<h4>Air lands on Windows</h4>\n<p>Air, the Agentic Development Environment, is now available for Windows. The full agentic workflow comes with it: plan tasks in Plan mode, run agents – including Claude, Codex, Gemini, and Junie – in parallel across Git worktrees, and review diffs with inline comments, including using one agent to review another's work.</p>\n<p>Learn more about Air at <a href=\"https://air.dev/\">air.dev</a> and share your feedback with us via the <a href=\"https://youtrack.jetbrains.com/newIssue?project=AIR\">issue tracker</a> or <a href=\"https://air-support.jetbrains.com/hc/en-us/requests/new\">contact form</a>.</p>"},{"date":"2026-04-28","type":"preview","version":"261.474","build":"261.474.25","whatsnew":"<meta charset=\"utf-8\">\n<p>Bugfix for the feedback form which might not work</p>\nShare your feedback with us via the <a href=\"https://youtrack.jetbrains.com/newIssue?project=AIR\">issue tracker</a> or <a href=\"https://air-support.jetbrains.com/hc/en-us/requests/new\">contact form</a>."},{"date":"2026-03-05","type":"preview","version":"261.311","build":"261.311.29","whatsnew":""}]}
"""#

@Test func decodesJetBrainsAirReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.jetbrains.air"))
    #expect(recipe.structuredFormat == .jetBrainsProductReleases)
    let cl = try #require(StructuredChangelogDecoder.decode(
        airFixture, format: .jetBrainsProductReleases, channel: nil, maxEntries: recipe.maxEntries))

    #expect(cl.entries.map(\.version) == ["262.834.50", "262.834.41", "262.43.32", "261.474.25"])
    #expect(cl.entries[0].date == "2026-09-22")

    // Prose only: no headline, footer dropped.
    #expect(cl.entries[0].title == nil)
    #expect(cl.entries[0].items == [
        "Junie: improved reliability of AI access authentication, fixing intermittent sign-in failures in some environments.",
    ])

    // <h4> is the title, not an item; the <li> bullets are the items.
    #expect(cl.entries[1].title == "Run agents in any folder, improved Task list, and stability improvements")
    #expect(cl.entries[1].items == [
        "Git repository no longer required — open any folder and start a task",
        "In the Task list, you can now pin tasks, have more flexible task grouping, and control the list density",
    ])

    // <h4> + prose; the "Learn more … share your feedback" footer variant dropped.
    #expect(cl.entries[2].title == "Air lands on Windows")
    #expect(cl.entries[2].items.count == 1)
    #expect(cl.entries[2].items[0].hasPrefix("Air, the Agentic Development Environment, is now available for Windows."))

    // Footer outside any tag never becomes an item.
    #expect(cl.entries[3].items == ["Bugfix for the feedback form which might not work"])
}

// Slack — two trimmed release <article>s from slack.com/release-notes/mac; the
// second carries `&lt;`/`&gt;` and `&#8217;` to prove entity decoding.
private let slackFixture = """
<article><a name="11727"></a><h2 class="u-flex u-align--center">Slack 4.50.128</h2>\
<p>May 26, 2026</p><h3>Bug Fixes</h3><ul><li>Thanks for updating the app! Here&#8217;s to incremental gains!</li></ul></article>\
<article><a name="1959"></a><h2 class="u-flex u-align--center">Slack 4.27.154</h2><p>June 14, 2022</p>\
<h3>What&#8217;s New</h3><ul><li>Going forward, you&#8217;ll see numbers in a &lt;MAJOR.MINOR.BUILD&gt; sequence.</li></ul></article>
"""

@Test func extractsSlackEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tinyspeck.slackmacgap"))
    let cl = try #require(ChangelogExtractor.extract(from: slackFixture, using: recipe))
    #expect(cl.entries.count == 2)
    #expect(cl.entries.first?.version == "4.50.128")
    #expect(cl.entries.first?.date == "May 26, 2026")
    #expect(cl.entries.first?.items.count == 1)
    #expect(cl.entries.first?.items.first == "Thanks for updating the app! Here\u{2019}s to incremental gains!")
    #expect(cl.entries.last?.items.first == "Going forward, you\u{2019}ll see numbers in a <MAJOR.MINOR.BUILD> sequence.")
}

// Notion — two product-changelog posts from notion.com/releases. The first has a
// `videoPlayer_errorLine` decoy <p> (must be excluded), a `&amp;` entity, and an
// inner <code> tag to prove stripping; the title stands in for the version.
private let notionFixture = #"""
<article class="release_release__p2Jug"><div class="release_releaseMeta__bvuES"><div class="release_dateRow__ew79j"><time class="release_date__P0TR_">May 26, 2026</time></div></div><div class="release_content__gxmgt"><a class="release_titleLink__zEwHf" href="/releases/2026-05-26"><h2 class="semanticTypography_semanticTypography__mWJkv release_title__o1nuh">Merge cells in simple tables</h2></a><article class="contentfulRichText_richText__rW7Oq"><p class="videoPlayer_errorLine__pR8bX">Uh-oh! Your ad blocker is preventing the video from playing.</p><p class="contentfulRichText_paragraph___hjRE">Finally! Merge cells in simple tables &amp; databases.</p><p class="contentfulRichText_paragraph___hjRE">Select multiple cells → open the cell menu → select <code class="contentfulRichText_code__RWBxk">Merge</code>.</p></article></div></article><article class="release_release__p2Jug"><div class="release_releaseMeta__bvuES"><div class="release_dateRow__ew79j"><time class="release_date__P0TR_">May 7, 2026</time></div></div><div class="release_content__gxmgt"><a class="release_titleLink__zEwHf" href="/releases/2026-05-07"><h2 class="semanticTypography_semanticTypography__mWJkv release_title__o1nuh">Plan Mode</h2></a><article class="contentfulRichText_richText__rW7Oq"><p class="contentfulRichText_paragraph___hjRE">Your agent now drafts a plan before making significant changes.</p></article></div></article></main>
"""#

/// The regex recipe this fixture exercises is no longer the ACTIVE `notion.id`
/// recipe in `ChangelogRecipeRegistry` — 2026-08-22 it was replaced by
/// `.notionPageChunk` (see that recipe's comment), because this page has no
/// build number at all and its post titles were standing in for one, which
/// never matched the installed app's real version. The old pattern is kept
/// commented out in the registry (not deleted) for reference, so it can no
/// longer be fetched via `ChangelogRecipeRegistry.recipe(forBundleID:)` — this
/// reconstructs it inline to keep the regression coverage for the pattern
/// itself (the CSS-modules-rename fixture in `NotionChangelogRecipeTests`
/// depends on the same pattern surviving).
func notionProductAnnouncementsRecipe() -> ChangelogRecipe {
    ChangelogRecipe(
        bundleID: "notion.id",
        source: URL(string: "https://www.notion.com/releases")!,
        entryPattern:
            #"<article class="(?:release_release__[^"]*|release-module-scss-module__[^"]*__release)">.*?"#
            + #"<time class="(?:release_date__[^"]*|release-module-scss-module__[^"]*__date)">(?<date>[^<]+)</time>.*?"#
            + #"<h2 class="[^"]*(?:release_title__[^"]*|release-module-scss-module__[^"]*__title)">(?<version>.*?)</h2>"#
            + #"(?<body>.*?)(?=<article class="(?:release_release__|release-module-scss-module__[^"]*__release")|</main>|<footer)"#,
        itemPatterns: [
            #"<p class="(?:contentfulRichText_paragraph__[^"]*|contentfulRichText-module-scss-module__[^"]*__paragraph)">(?<item>.*?)</p>"#,
        ],
        maxEntries: 20,
        minItemLength: 4)
}

@Test func extractsNotionEntries() throws {
    let recipe = notionProductAnnouncementsRecipe()
    let cl = try #require(ChangelogExtractor.extract(from: notionFixture, using: recipe))
    #expect(cl.entries.count == 2)
    #expect(cl.entries.first?.version == "Merge cells in simple tables")
    #expect(cl.entries.first?.date == "May 26, 2026")
    #expect(cl.entries.first?.items.count == 2)   // videoPlayer decoy <p> excluded
    #expect(cl.entries.first?.items.first == "Finally! Merge cells in simple tables & databases.")
    #expect(cl.entries.last?.version == "Plan Mode")
    #expect(cl.entries.last?.items.count == 1)
}

// Obsidian — a trimmed desktop block (1.12.3) from obsidian.md/changelog with a
// `&quot;` entity and an inline <code> tag.
private let obsidianFixture = #"""
<div class="flex py-16 flex-col md:flex-row">
	<div class="grow">
		<div class="md:sticky md:top-[var(--header-height)]">
			<a href="/changelog/2026-02-23-desktop-v1.12.3/" class="font-semibold text-3xl sm:text-xl">
				February 23, 2026
			</a>
			<div class="font-mono mt-2 text-muted">
				<a href="/changelog/2026-02-23-desktop-v1.12.3/" class="flex items-center gap-4">
					<span class="text-sm">1.12.3
						<span span class=""> Desktop</span>
					</span>
				</a>
			</div>
		</div>
	</div>
	<div class="md:basis-3/4">
		<div class="typeset break-words" dir="ltr">
			<h2>No longer broken</h2>
<ul>
<li>Fixed copy-paste converting links and callouts into standard Markdown.</li>
<li>File explorer: Fixed &quot;Duplicate&quot; menu item generating an incomplete folder name.</li>
</ul>
<h2>Developers</h2>
<ul>
<li>Added <code>appendBinary</code> method to the vault and adapter API.</li>
</ul>
		</div>
	</div>
</div>
"""#

@Test func extractsObsidianEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "md.obsidian"))
    let cl = try #require(ChangelogExtractor.extract(from: obsidianFixture, using: recipe))
    #expect(cl.entries.count == 1)
    #expect(cl.entries.first?.version == "1.12.3")
    #expect(cl.entries.first?.date == "February 23, 2026")
    #expect(cl.entries.first?.items.count == 3)
    #expect(cl.entries.first?.items[1] == "File explorer: Fixed \"Duplicate\" menu item generating an incomplete folder name.")
    #expect(cl.entries.first?.items[2] == "Added appendBinary method to the vault and adapter API.")
}

// Figma — three verbatim <entry> blocks copied byte-for-byte from the live Atom
// feed (https://www.figma.com/release-notes/feed/atom.xml, fetched 2026-08-19).
// The third entry's content carries a raw apostrophe inside the CDATA ("We've
// added…"), which exercises that the entry/item patterns land strictly inside
// the `<![CDATA[…]]>` delimiters rather than swallowing them — a naive
// `<[^>]*>` strip run before the CDATA is pulled out eats the whole
// `<![CDATA[…]]>` construct (`[^>]*` reads through to the `>` that closes
// `]]>`), which would otherwise corrupt exactly this kind of entry.
// Not `private`: reused by ChangelogParserGenerationGuardTests as one of the
// anchor fixtures for the mechanical parser-generation guard (issue #112) — a
// registry-driven fixture whose parse depends on the LIVE `ChangelogRecipe`
// for this bundle id, so a future recipe-data edit (entryPattern, itemPatterns,
// source) moves the guard's pinned output exactly the way a parser-code change
// does.
let figmaFixture = #"""
    <entry>
        <title type="html"><![CDATA[Recommend resources you want users to discover and use]]></title>
        <id>dece0d00-5f03-4a5d-aa04-3b0fad21b5eb</id>
        <link href="https://www.figma.com/release-notes/?title=recommend-resources-you-want-users-to-discover-and-use"/>
        <updated>2026-08-17T00:00:00.000Z</updated>
        <content type="html"><![CDATA[Admins can now choose which resources (skills, templates, libraries, and Make kits) are recommended to your organization or workspace.]]></content>
    </entry>
    <entry>
        <title type="html"><![CDATA[Get responsive text across screens with text wrap]]></title>
        <id>fdeb868a-690e-4286-9075-bc4d7fb7f1f9</id>
        <link href="https://www.figma.com/release-notes/?title=get-responsive-text-across-screens-with-text-wrap"/>
        <updated>2026-08-14T00:00:00.000Z</updated>
        <content type="html"><![CDATA[Text wrap makes your text responsive with two new options: Balance and Pretty. Set either on a text layer, a text style, or an individual paragraph in text settings.]]></content>
    </entry>
    <entry>
        <title type="html"><![CDATA[Try skills from the Community and make your own with the Figma agent]]></title>
        <id>c6056d47-fcc7-497d-aa75-ee928836bfe4</id>
        <link href="https://www.figma.com/release-notes/?title=weve-added-more-ways-to-discover-create-and-share-skills-for-the-figma-agent"/>
        <updated>2026-08-13T00:00:00.000Z</updated>
        <content type="html"><![CDATA[We've added more ways to discover, create, and share skills for the Figma agent.]]></content>
    </entry>
    """#

@Test func extractsFigmaEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.figma.Desktop"))
    let cl = try #require(ChangelogExtractor.extract(from: figmaFixture, using: recipe))
    #expect(cl.entries.count == 3)

    let first = try #require(cl.entries.first)
    #expect(first.version == "Recommend resources you want users to discover and use")
    #expect(!first.version.contains("CDATA"))
    #expect(!first.version.isEmpty)
    #expect(first.date == "2026-08-17")
    #expect(first.items.count == 1)
    #expect(first.items.last == "Admins can now choose which resources (skills, templates, libraries, and Make kits) are recommended to your organization or workspace.")

    let last = try #require(cl.entries.last)
    #expect(last.version == "Try skills from the Community and make your own with the Figma agent")
    #expect(!last.version.contains("CDATA"))
    #expect(last.date == "2026-08-13")
    #expect(last.items.count == 1)
    // Raw apostrophe survives untouched — nothing to decode, and the CDATA
    // delimiters themselves must not leak into the captured text.
    #expect(last.items.last == "We've added more ways to discover, create, and share skills for the Figma agent.")
}

// Checked against the live 444-entry feed on 2026-08-19: no entry's <title> or
// <content> carries an embedded HTML tag (e.g. <a>, <br>) inside its CDATA —
// every post today is plain sentence-style text. So there is no real-world
// fixture to pin that shape against; if the vendor starts embedding markup,
// stripTags will clean it (same as every other HTML-sourced recipe here), but
// there is nothing to regression-test until that actually happens.

// 1Password's changelog moved from this page to the stable channel's RSS feed
// on 2026-08-16 (see `OnePasswordFeedTests`), so the page fixture that used to
// live here is gone with the recipe it pinned. The feed is the sturdier read:
// fixed element names instead of `c-updates__*` styling classes.

// Sublime Text — two /download build blocks; the 4200 block keeps an `&amp;`
// entity and an inline <tt> tag. Versions are the full "Build NNNN".
private let sublimeFixture = """
<h2>Changelog</h2>
<article class="current">
<h3>Build 4200</h3>
<div class="release-date">21 May 2025</div>
<p>We're planning on making some changes to the supported plugin Python versions.</p>
<h3>New Features and Improvements</h3>
<ul class="topic">
    <li>Sidebar can now be moved to the right side using the <tt>"sidebar_on_right"</tt> setting</li>
    <li>Mac: Added security entitlements allowing plugins &amp; build systems to request the camera and microphone</li>
</ul>
</article>

<article>
<h3>Build 4192</h3>
<div class="release-date">20 Jan 2025</div>
<ul class="topic">
    <li>Fixed tab not working when tab completion is disabled</li>
</ul>
</article>
"""

@Test func extractsSublimeTextEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.sublimetext.4"))
    let cl = try #require(ChangelogExtractor.extract(from: sublimeFixture, using: recipe))
    #expect(cl.entries.count == 2)
    #expect(cl.entries.first?.version == "Build 4200")
    #expect(cl.entries.first?.date == "21 May 2025")
    #expect(cl.entries.first?.items.count == 2)
    #expect(cl.entries.first?.items[1] == "Mac: Added security entitlements allowing plugins & build systems to request the camera and microphone")
    #expect(cl.entries.last?.version == "Build 4192")
}

// sublimetext.com/download, fetched 2026-10-10: the current build and the head of
// the original v4 release, whose heading is "4 (Build 4107)". Lists are cut; every
// line kept is verbatim.
private let sublimeCurrentAndFirstFixture = #"""
    <h2>Changelog</h2>
    <article class="current">
<h3>Build 4215</h3>
<div class="release-date">25 Sep 2026</div>
<ul>
    <li>Fixed vintage "M" command not working</li>
    <li>Mac: Fixed compatibility issue with macOS 10.13 and 10.14</li>
</ul>
</article>

<article>
<h3>4 (Build 4107)</h3>
<div class="release-date">20 May 2021</div>
<div class="forum-link">See also the <a href="https://www.sublimetext.com/blog/articles/sublime-text-4">Announcement Post</a></div>

<h3>Release Highlights</h3>
<ul class="topic">
    <li>Multi-select tabs to view them side-by-side</li>
</ul>
</article>
"""#

@Test func sublimeTextEntryVersionsMatchTheInstalledBundle() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.sublimetext.4"))
    let cl = try #require(ChangelogExtractor.extract(from: sublimeCurrentAndFirstFixture, using: recipe))
    // "Build 4215" is the bundle's CFBundleShortVersionString (read from the
    // vendor's 4215 zip, 2026-10-10) and what the probe offers; "4 (" is dropped.
    #expect(cl.entries.map(\.version) == ["Build 4215", "Build 4107"])
    try #require(cl.entries.count == 2)
    #expect(cl.entries[0].date == "25 Sep 2026")
    #expect(cl.entries[0].items == [
        "Fixed vintage \"M\" command not working",
        "Mac: Fixed compatibility issue with macOS 10.13 and 10.14",
    ])
    #expect(cl.entries[1].items == ["Multi-select tabs to view them side-by-side"])
}

// Calibre — calibre-ebook.com/whats-new: version+date in the <h2> title; items
// are <span class="title"> only (bare news-source <li> dropped); &gt; entity.
private let calibreFixture = """
<div class="panes">
<div class="pane" id="release-pane">
<div class="release">
    <h2 class="release-title">Release: 9.9 [28 May, 2026]</h2>
<h3 class="category">New features</h3><ul class="entries">
<li class="minor"><span class="title">A new option to keep the current search when switching Virtual libraries under Preferences-&gt;Searching</span>
<p class="tickets">Closes tickets: <a href="https://bugs.launchpad.net/calibre/+bug/2151262">2151262</a></p>
</li>
</ul>
<h3 class="category">Bug fixes</h3><ul class="entries">
<li class="minor"><span class="title">Linux: Fix SSL certificate loading not working on Fedora 44</span>
</li>
</ul>
<h3 class="category">New news sources</h3>
<ul class="entries">
<li>SuperInteressante by Pedro Henrique Souza</li>
</ul>
    </div>
    </div>
    </div>
"""

@Test func extractsCalibreEntries() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "net.kovidgoyal.calibre"))
    let cl = try #require(ChangelogExtractor.extract(from: calibreFixture, using: recipe))
    #expect(cl.entries.count == 1)
    #expect(cl.entries.first?.version == "9.9")
    #expect(cl.entries.first?.date == "28 May, 2026")
    #expect(cl.entries.first?.items.count == 2)   // news-source <li> excluded
    #expect(cl.entries.first?.items.first == "A new option to keep the current search when switching Virtual libraries under Preferences->Searching")
}

// Calibre's whats-new as served for 9.15 and 9.13 (fetched 2026-10-08), trimmed
// to two items per category. 9.13 has no "New features" and ends on a news-source
// list, so its last block must still be a note.
private let calibreCategoryFixture = """
<div class="panes">

    <div class="pane" id="release-pane">

        <div class="release">
            <h2 class="release-title">Release: 9.15 [18 Sep, 2026]</h2>
<h3 class="category">New features</h3><ul class="entries">
<li class="major"><span class="title">A "Create your own adventure" writing game -- interactive storytelling with an AI managing the world you create</span>
<p class="description">This is a little different from the usual run of calibre features. Go to Preferences-&gt;Toolbars &amp; menus and add the "Create your own Adventure" to the main toolbar to use it</p>
</li>
<li class="minor"><span class="title">Cover grid: Allow choosing which corner of the cover emblems are placed on in Preferences-&gt;Look &amp; feel-&gt;Cover grid-&gt;Layout</span>
<p class="tickets">Closes tickets: <a href="https://bugs.launchpad.net/calibre/+bug/2167194" target="_blank">2167194</a></p>
</li>
</ul>
<h3 class="category">Bug fixes</h3><ul class="entries">
<li class="minor"><span class="title">E-book viewer: Fix Read Aloud stopping at some full screen images</span>
<p class="tickets">Closes tickets: <a href="https://bugs.launchpad.net/calibre/+bug/2165923" target="_blank">2165923</a></p>
</li>
<li class="minor"><span class="title">Content server: Sanitise supplied conversion options</span>
</li>
</ul>
<h3 class="category">New news sources</h3>
<ul class="entries">
<li>Briefing Service by Jordan Shelley</li>
</ul>
<h3 class="category">Improved news sources</h3>
<ul class="entries">
<li>The Week</li>
<li>Bloomberg</li>
</ul>
        </div>

        <div class="release">
            <h2 class="release-title">Release: 9.13 [07 Aug, 2026]</h2>
<h3 class="category">Bug fixes</h3><ul class="entries">
<li class="minor"><span class="title">Content server: Fix an error when uploading a data file to a book with no existing data files</span>
<p class="tickets">Closes tickets: <a href="https://bugs.launchpad.net/calibre/+bug/2162628" target="_blank">2162628</a></p>
</li>
<li class="minor"><span class="title">Edit book: Compress Images: Fix error when converting GIF to JPEG on Windows</span>
</li>
</ul>
<h3 class="category">Improved news sources</h3>
<ul class="entries">
<li>Nautilus Magazine</li>
</ul>
        </div>
    </div>
    </div>
"""

/// The feature and bug-fix categories head their own notes; the news-source
/// categories, which contribute no notes, contribute no headings either.
@Test func extractsCalibreCategoryHeadings() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "net.kovidgoyal.calibre"))
    let cl = try #require(ChangelogExtractor.extract(from: calibreCategoryFixture, using: recipe))
    #expect(cl.entries.map(\.version) == ["9.15", "9.13"])

    let latest = cl.entries[0]
    #expect(latest.content == [
        .heading("New features"),
        .note("A \"Create your own adventure\" writing game -- interactive storytelling with an AI managing the world you create"),
        .note("Cover grid: Allow choosing which corner of the cover emblems are placed on in Preferences->Look & feel->Cover grid->Layout"),
        .heading("Bug fixes"),
        .note("E-book viewer: Fix Read Aloud stopping at some full screen images"),
        .note("Content server: Sanitise supplied conversion options"),
    ])
    #expect(latest.items.count == 4)

    let older = cl.entries[1]
    #expect(older.content == [
        .heading("Bug fixes"),
        .note("Content server: Fix an error when uploading a data file to a book with no existing data files"),
        .note("Edit book: Compress Images: Fix error when converting GIF to JPEG on Windows"),
    ])
}
// Blender — dev-docs per-version page; "was released on" guard. &amp; entity.
private let blenderFixture = """
<h1 id="blender-51-release-notes">Blender 5.1 Release Notes<a class="headerlink" href="#blender-51-release-notes">&para;</a></h1>
<p>Blender 5.1 was released on March 17, 2026.</p>
<p>Check out the final <a href="https://www.blender.org/download/releases/5-1/">release notes on blender.org</a>.</p>
<ul>
<li><a href="animation_rigging/">Animation &amp; Rigging</a></li>
<li><a href="eevee/">EEVEE &amp; Viewport</a></li>
<li><a href="geometry_nodes/">Geometry Nodes</a></li>
</ul>
<h2 id="compatibility">Compatibility<a class="headerlink" href="#compatibility">&para;</a></h2>
<ul>
<li>Node Tools now have a global unique idname requirement.</li>
</ul>
<h2 id="bugfixes">Bugfixes<a class="headerlink" href="#bugfixes">&para;</a></h2>
<ul>
<li><a href="bugfixes/">Fixes for issues present in previous versions</a></li>
</ul>
<h2 id="corrective-releases"><a href="corrective_releases/">Corrective Releases</a></h2>
"""

@Test func extractsBlenderEntryWithReleasedGuard() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.blenderfoundation.blender"))
    let cl = try #require(ChangelogExtractor.extract(from: blenderFixture, using: recipe))
    #expect(cl.entries.count == 1)
    #expect(cl.entries.first?.version == "5.1")
    #expect(cl.entries.first?.date == "March 17, 2026")
    #expect(cl.entries.first?.items.first == "Animation & Rigging")   // &amp; decoded
    // An in-development page ("is currently in Beta") must NOT match → no entries.
    let beta = "<h1 id=\"x\">Blender 5.2 Release Notes</h1>\n<p>Blender 5.2 is currently in Beta until June 2026.</p>\n<h2 id=\"corrective-releases\">x</h2>"
    #expect(ChangelogExtractor.extract(from: beta, using: recipe) == nil)
}

// Trimmed real markup from chromereleases.googleblog.com/search/label/Stable%20updates.
// The label page mixes platforms/channels, so the recipe selects desktop *stable*
// posts via the exact title literal. Three posts here: a promotion post (no CVEs →
// lead-sentence fallback), a non-stable decoy (Android — must be skipped by the
// title filter even though it carries a 4-part version), and a security post whose
// fixes are inline spans (not <li>). One CVE description carries `&amp;` to prove
// entity decoding; each post body wraps its content in a `<script type='text/template'>`.
private let chromeFixture = """
<div class='post' itemscope='' itemtype='http://schema.org/BlogPosting'>
<h2 class='title' itemprop='name'>
<a href='https://chromereleases.googleblog.com/2026/06/stable-channel-update-for-desktop.html' itemprop='url' title='Stable Channel Update for Desktop'>
Stable Channel Update for Desktop
</a>
</h2>
<div class='post-header'><div class='published'>
<span class='publishdate' itemprop='datePublished'>
Tuesday, June 2, 2026
</span>
</div></div>
<div class='post-body'><div class='post-content' itemprop='articleBody'>
<script type='text/template'>
<p><span style="color: #666666;">The Chrome team is delighted to announce the promotion of Chrome 149 to the stable channel for Windows, Mac and Linux. This will roll out over the coming days/weeks.</span></p><div style="color: #666666;"><span>Chrome 149.0.7827.53 (Linux)&nbsp;149.0.7827.53/.54&nbsp;Windows/Mac</span></div><p><span>Interested in switching release channels? Find out how here. If you find a new issue, please let us know by filing a bug.</span></p><p>Srinivas Sista</p><p>Google Chrome</p>
</script>
</div></div>
</div>
<div class='post' itemscope='' itemtype='http://schema.org/BlogPosting'>
<h2 class='title' itemprop='name'>
<a href='https://chromereleases.googleblog.com/2026/06/chrome-for-android-update.html' itemprop='url' title='Chrome for Android Update'>
Chrome for Android Update
</a>
</h2>
<div class='post-header'><div class='published'>
<span class='publishdate' itemprop='datePublished'>
Monday, June 1, 2026
</span>
</div></div>
<div class='post-body'><div class='post-content' itemprop='articleBody'>
<script type='text/template'>
<p>Hi everyone! We've just released Chrome 149 (149.0.7827.46) for Android.</p>
</script>
</div></div>
</div>
<div class='post' itemscope='' itemtype='http://schema.org/BlogPosting'>
<h2 class='title' itemprop='name'>
<a href='https://chromereleases.googleblog.com/2026/05/stable-channel-update-for-desktop_27.html' itemprop='url' title='Stable Channel Update for Desktop'>
Stable Channel Update for Desktop
</a>
</h2>
<div class='post-header'><div class='published'>
<span class='publishdate' itemprop='datePublished'>
Wednesday, May 27, 2026
</span>
</div></div>
<div class='post-body'><div class='post-content' itemprop='articleBody'>
<script type='text/template'>
<p><span>The Stable channel has been updated to 148.0.7778.216/217 for Windows and 148.0.7778.215/216 Mac and 148.0.7778.215 for Linux.</span></p><p>This update includes 2 security fixes.</p><span style="font-weight: 700;"> Critical </span><span> CVE-2026-9872: Out of bounds write in GPU. </span><span style="font-weight: 700;"> High </span><span> CVE-2026-9873: Heap buffer overflow in Media &amp; Audio. </span>
</script>
</div></div>
</div>
"""

@Test func extractsChromeStableDesktopPostsAndSkipsOtherChannels() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.google.Chrome"))
    let cl = try #require(ChangelogExtractor.extract(from: chromeFixture, using: recipe))

    // The Android decoy is dropped by the title filter → only the two desktop posts.
    #expect(cl.entries.count == 2)

    // Promotion post: no CVEs, so the lead-sentence fallback yields exactly one
    // item — the announcement, never the boilerplate or signature paragraphs.
    #expect(cl.entries[0].version == "149.0.7827.53")
    #expect(cl.entries[0].date == "Tuesday, June 2, 2026")
    #expect(cl.entries[0].items.count == 1)
    #expect(cl.entries[0].items[0].contains("promotion of Chrome 149 to the stable channel"))

    // Security post: version is the first listed build; fixes come from the inline
    // CVE spans, and `&amp;` decodes to `&`.
    #expect(cl.entries[1].version == "148.0.7778.216")
    #expect(cl.entries[1].date == "Wednesday, May 27, 2026")
    #expect(cl.entries[1].items.count == 2)
    #expect(cl.entries[1].items[0] == "CVE-2026-9872: Out of bounds write in GPU.")
    #expect(cl.entries[1].items[1] == "CVE-2026-9873: Heap buffer overflow in Media & Audio.")
}

// #821. The plain *Stable updates* label page is a size-capped window shared with
// ChromeOS / Android / iOS posts: fetched 2026-10-11 it held exactly one post, a
// 190 KB ChromeOS one, so the recipe parsed nothing. Trimmed real markup of that
// page's only post — the failure mode the source move below exists to avoid.
private let chromeStableLabelChromeOSOnlyFixture = """
<div class='post' data-id='52083795167364607' itemscope='' itemtype='http://schema.org/BlogPosting'>
<h2 class='title' itemprop='name'>
<a href='https://chromereleases.googleblog.com/2026/10/stable-channel-update-for-chromeos.html' itemprop='url' title='Stable Channel Update for ChromeOS / ChromeOS Flex'>
Stable Channel Update for ChromeOS / ChromeOS Flex
</a>
</h2>
<div class='post-header'>
<div class='published'>
<span class='publishdate' itemprop='datePublished'>
Friday, October 9, 2026
</span>
</div>
</div>
<div class='post-body'>
<div class='post-content' itemprop='articleBody'>
<script type='text/template'>
                          <p>&nbsp;<span>The Stable channel is being updated to OS version 16805.33.0 (Browser version 154.0.8037.151) for most ChromeOS devices.&nbsp;</span></p><p><span>[N/A][</span><a href="https://issues.chromium.org/issues/1"><span>1</span></a><span>] High CVE-2026-100001: Use after free in Ash.</span></p>
                        </script>
</div></div></div>
<span id='blog-pager-older-link'>
<a class='blog-pager-older-link' href='https://chromereleases.googleblog.com/search/label/Stable%20updates?updated-max=2026-10-09T16:46:00-07:00&max-results=20&start=1&by-date=false' id='Blog1_blog-pager-older-link' title='Older Posts'>
"""

// Trimmed real markup of the page the recipe fetches now,
// `search/label/Desktop%20Update+Stable%20updates` (2026-10-11): only posts that
// carry both labels, newest first, so its first post is the newest desktop stable
// one however big the posts around it are. The body is cut to two of its 247 CVE
// lines; the `<noscript>` copy of the body and the pager follow it as on the page.
private let chromeDesktopStableLabelFixture = """
<div class='post' data-id='5682388230109762021' itemscope='' itemtype='http://schema.org/BlogPosting'>
<h2 class='title' itemprop='name'>
<a href='https://chromereleases.googleblog.com/2026/10/stable-channel-update-for-desktop_086471744.html' itemprop='url' title='Stable Channel Update for Desktop'>
Stable Channel Update for Desktop
</a>
</h2>
<div class='post-header'>
<div class='published'>
<span class='publishdate' itemprop='datePublished'>
Tuesday, October 6, 2026
</span>
</div>
</div>
<div class='post-body'>
<div class='post-content' itemprop='articleBody'>
<script type='text/template'>
                          <p><span style="font-size: large;"><span style="font-family: arial;">The Stable channel has been updated to 155.0.8059.39/.40 for Windows and</span><span style="font-family: arial;"> Mac and </span></span><span style="color: #666666; font-family: arial;">155.0.8059.39 to </span><span>Linux which will roll out over the coming days/weeks. A full list of changes in this build is available in the <a href="https://chromium.googlesource.com/chromium/src/+log/154.0.8037.99..155.0.8059.40?pretty=fuller&amp;n=10000">Log</a></span></p><p dir="ltr"><span>[N/A][</span><a href="https://issues.chromium.org/issues/534994449"><span>534994449</span></a><span>] Critical CVE-2026-106382: Use after free in Chromecast. </span><span style="font-style: italic;">Reported by Google on 2026-07-15</span></p><br /><p dir="ltr"><span>[TBD][</span><a href="https://issues.chromium.org/issues/534994450"><span>534994450</span></a><span>] High CVE-2026-106269: Use after free in CSS. </span></p>
                          <span itemprop='author' itemscope='itemscope' itemtype='http://schema.org/Person'>
                            <meta content='https://plus.google.com/116899029375914044550' itemprop='url'/>
                          </span>
                        </script>
<noscript>
<p><span>The Stable channel has been updated to 155.0.8059.39/.40 for Windows and Mac. CVE-2026-106382: Use after free in Chromecast.</span></p>
</noscript>
</div></div></div>
<span id='blog-pager-older-link'>
<a class='blog-pager-older-link' href='https://chromereleases.googleblog.com/search/label/Desktop%20Update%2BStable%20updates?updated-max=2026-10-06T10:17:00-07:00&max-results=20&start=1&by-date=false' id='Blog1_blog-pager-older-link' title='Older Posts'>
"""

@Test func chromeChangelogReadsTheDesktopAndStableIntersectionLabel() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.google.Chrome"))

    // The source must select by BOTH labels. `+` in a Blogger label path is the
    // intersection (Blogger's own pager link on that page spells it `%2B`); the
    // plain *Stable updates* label alone is the window that lost every desktop post.
    #expect(recipe.source.host == "chromereleases.googleblog.com")
    let labelPath = recipe.source.path   // decoded: "/search/label/Desktop Update+Stable updates"
    #expect(labelPath.hasPrefix("/search/label/"))
    let labels = Set(labelPath.dropFirst("/search/label/".count).split(separator: "+").map(String.init))
    #expect(labels == ["Desktop Update", "Stable updates"])

    // What the old source served on 2026-10-11: nothing for the pattern to match.
    #expect(ChangelogExtractor.extract(from: chromeStableLabelChromeOSOnlyFixture, using: recipe) == nil)

    // What the new source serves: the newest desktop stable post, and its body
    // stops at its own `</script>` — not the `<noscript>` copy, not the pager.
    let cl = try #require(ChangelogExtractor.extract(from: chromeDesktopStableLabelFixture, using: recipe))
    #expect(cl.entries.count == 1)
    #expect(cl.entries[0].version == "155.0.8059.39")
    #expect(cl.entries[0].date == "Tuesday, October 6, 2026")
    #expect(cl.entries[0].items == [
        "CVE-2026-106382: Use after free in Chromecast.",
        "CVE-2026-106269: Use after free in CSS.",
    ])
    #expect(ChangelogExtractor.anEntrySwallowsAnother(in: chromeDesktopStableLabelFixture, using: recipe) == false)
}

@Test func athasChangelogSeparatesTheCurrentTracksFromTheRetiredPreview() throws {
    let body = #"""
    [
      {"tag_name":"v0.19.0-beta.4","draft":false,"prerelease":true,"published_at":"2026-11-22T11:17:10Z","body":"Athas v0.19.0-beta.4: the native (GPUI) Athas."},
      {"tag_name":"v0.17.0","draft":false,"prerelease":false,"published_at":"2026-10-15T14:07:41Z","body":"* Add Cloud Agents for running agents in the cloud"},
      {"tag_name":"v0.14.1-preview.5","draft":false,"prerelease":true,"published_at":"2026-09-08T00:24:30Z","body":"* Remove continuous agent bot icons"}
    ]
    """#
    for (channel, expected) in [
        (ReleaseChannel.stable, ["0.17.0"]), (.beta, ["0.19.0-beta.4", "0.17.0"]),
    ] {
        let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: AthasChannel.bundleID, channel: channel))
        let format = try #require(recipe.structuredFormat)
        let changelog = try #require(StructuredChangelogDecoder.decode(
            body, format: format, channel: recipe.channel, maxEntries: recipe.maxEntries,
            includesPromotedStable: recipe.includesPromotedStable, tagPattern: recipe.tagPattern))
        #expect(changelog.entries.map(\.version) == expected)
    }
}

// TablePro deliberately has no recipe any more — the app's Sparkle appcast carries
// the notes inline, so the pane reads them from the feed we already fetch. Pin that
// absence: a future "add a changelog for TablePro" would silently preempt the feed.
@Test func tableProHasNoChangelogRecipe() {
    #expect(ChangelogRecipeRegistry.recipe(forBundleID: "com.TablePro") == nil)
}

// Trimmed real markup from corecode.io/macupdater/history3.html: two version
// blocks, each a <p><b>ver</b> (date):</p> header followed by bullet paragraphs.
private let macupdaterFixture = """
<p class="header"><a href="/macupdater/"><b>MacUpdater</b></a><b> History:</b></p>
<p><b>3.5.0</b> (Jan 2026):</p>
<p>• This is the last and final update to MacUpdater 3</p>
<p>• This version is free-to-use for everyone including "Pro" features</p>
<p><b>3.4.7</b> (Dec 2025):</p>
<p>• For its last 3 weeks in operation, MacUpdater is now free-to-use!</p>
"""

@Test func extractsMacUpdaterHistoryBullets() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.corecode.MacUpdater"))
    let cl = try #require(ChangelogExtractor.extract(from: macupdaterFixture, using: recipe))

    #expect(cl.entries.count == 2)
    #expect(cl.entries[0].version == "3.5.0")
    #expect(cl.entries[0].date == "Jan 2026")
    #expect(cl.entries[0].items.count == 2)
    #expect(cl.entries[0].items[0] == "This is the last and final update to MacUpdater 3")
    #expect(cl.entries[1].version == "3.4.7")
    #expect(cl.entries[1].items.count == 1)
}

// Trimmed real bytes from the live JetBrains TBA releases JSON
// (data.services.jetbrains.com/products/releases?code=TBA, fetched 2026-08-21).
// Raw string so the JSON escapes (\\n between tags, \\" in attrs) stay literal as
// on the wire — `StructuredChangelogDecoder` decodes this with `JSONDecoder`
// itself (not the regex `ChangelogExtractor`), so the escapes are unescaped by
// `Decodable`, never by a hand-written item pattern. The whatsnew mixes a
// feature <p>, a <ul><li> bullet list, and the "See the full list…" footer the
// decoder must skip. Verified against the real recipe (`ChangelogExtractor` on
// this same fixture with the pre-migration regex recipe): identical entry count,
// versions, dates, item counts, and last item per entry.
private let jbToolboxFixture = #"""
{"TBA":[{"date":"2026-06-02","type":"release","downloads":{"mac":{"link":"https://x"}},"notesLink":"https://y","version":"3.5","majorVersion":"3.5","build":"3.5.0.84344","whatsnew":"<h3>What's New in Toolbox App 3.5</h3>\n<h4>Zoom controls</h4>\n<p>You can now zoom in and out with Cmd/Ctrl +. <a href=\"https://youtrack.jetbrains.com/issue/TBX-17170/\">TBX-17170</a></p>\n<h4>Bug fixes</h4>\n<ul>\n <li>IDEs no longer randomly disappear from the home view. <a href=\"https://x/TBX-10600/\">TBX-10600</a></li>\n</ul>\n<p>See the full list of release notes <a href=\"https://x\">here</a>.</p>"},{"date":"2026-04-15","type":"release","version":"3.4.3","majorVersion":"3.4","build":"3.4.3.81140","whatsnew":"<h3>Toolbox App 3.4.3</h3>\n<ul>\n <li>Fixed an internal error.</li>\n</ul>"}]}
"""#

@Test func decodesJetBrainsToolboxReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.jetbrains.toolbox"))
    #expect(recipe.structuredFormat == .jetBrainsProductReleases)
    let cl = try #require(StructuredChangelogDecoder.decode(
        jbToolboxFixture, format: .jetBrainsProductReleases, channel: nil, maxEntries: nil))

    #expect(cl.entries.count == 2)
    #expect(cl.entries[0].version == "3.5")
    #expect(cl.entries[0].date == "2026-06-02")
    // One feature <p> + one <li>; footer <p> dropped.
    #expect(cl.entries[0].items.count == 2)
    #expect(cl.entries[0].items[0].hasPrefix("You can now zoom in and out with Cmd/Ctrl +."))
    #expect(cl.entries[0].items[1].hasPrefix("IDEs no longer randomly disappear"))
    #expect(!cl.entries[0].items.contains { $0.contains("See the full list") })
    #expect(cl.entries[0].items.last == "IDEs no longer randomly disappear from the home view. TBX-10600")
    #expect(cl.entries[1].version == "3.4.3")
    #expect(cl.entries[1].items == ["Fixed an internal error."])
    #expect(cl.entries[1].items.last == "Fixed an internal error.")
}

/// OpenCode desktop's notes are the OpenCode CLI's: the same releases list,
/// read the same way. v1.18.35's release, verbatim from
/// `api.github.com/repos/anomalyco/opencode/releases` (fetched 2026-10-08), ends
/// in a `**Thank you to 3 community contributors:**` block of pull-request
/// titles. The desktop recipe used to scrape github.com/…/releases with a `<li>`
/// pattern and showed those as changes (`@dc85: docs(web): add Fledge Alpha
/// Free to Zen docs (#52895)`); the CLI path already cut them
/// (`OpencodeRelease.withoutCredits`).
///
/// Mutation: point the recipe back at `.gitHubReleases` — the contributor
/// block's handles and titles come back as items and this fails.
@Test func openCodeDesktopNotesStopAtTheContributorCredits() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "ai.opencode.desktop"))
    let release: [String: Any] = [
        "tag_name": "v1.18.35", "prerelease": false, "draft": false,
        "published_at": "2026-10-06T20:18:39Z",
        "body": "## Core\n\n### Improvements\n- Added canonical redirects and JSON and Markdown data formats for agent-readable stats.\n\n### Bugfixes\n- xAI tool results now include supported images, while unsupported image formats are skipped. (@Jaaneek)\n\n**Thank you to 3 community contributors:**\n- @dc85:\n  - docs(web): add Fledge Alpha Free to Zen docs (#52895)\n- @jm0ney337:\n  - docs(ecosystem): add opencode-supabase to ecosystem plugins (#49848)\n- @Jaaneek:\n  - fix(opencode): bump @ai-sdk/xai to 3.0.139 so tool-result images reach xAI (#53549)\n",
    ]
    let json = try #require(String(data: try JSONSerialization.data(withJSONObject: [release]), encoding: .utf8))
    let cl = try #require(ChangelogService.parse(recipe, body: json))

    #expect(cl.entries.map(\.version) == ["1.18.35"])
    #expect(cl.entries[0].date == "2026-10-06")
    #expect(cl.entries[0].items == [
        "Added canonical redirects and JSON and Markdown data formats for agent-readable stats.",
        "xAI tool results now include supported images, while unsupported image formats are skipped. (@Jaaneek)",
    ])
    #expect(cl.itemSyntax == .markdown)
}

// Trimmed real bytes from the live JetBrains IIU releases JSON
// (data.services.jetbrains.com/products/releases?code=IIU&type=release, fetched
// 2026-08-21): two stable releases — 2026.1.2 (bug-fix with a <li> list, and a
// boilerplate lead <p> the decoder must NOT count as an item) and 2026.1 (major,
// same shape). Raw string so the JSON escapes stay literal as on the wire; see
// `jbToolboxFixture` above for why that matters. Verified against the real
// recipe (`ChangelogExtractor` on this same fixture with the pre-migration regex
// recipe): identical entry count, versions, dates, item counts, and last item.
private let intellijFixture = #"""
{"IIU":[{"date":"2026-05-15","type":"release","notesLink":"https://youtrack.jetbrains.com/articles/IDEA-A-2100662679","version":"2026.1.2","majorVersion":"2026.1","build":"261.24374.151","whatsnew":"<p>IntelliJ IDEA 2026.1.2 is out with the following improvements:\n <br></p>\n<ul>\n <li>Projects can now be opened correctly via <code>.ipr</code> files. [<a href=\"https://youtrack.jetbrains.com/issue/IJPL-242321\">IJPL-242321</a>]</li>\n <li>The indentation for Java ternary expressions has been fixed. [<a href=\"https://youtrack.jetbrains.com/issue/IDEA-387867\">IDEA-387867</a>]</li>\n</ul>"},{"date":"2026-03-25","type":"release","version":"2026.1","majorVersion":"2026.1","build":"261.23610.47","whatsnew":"<p>IntelliJ IDEA 2026.1 is now out! The highlights include:</p>\n<ul>\n <li>ACP Registry: Browse and install AI agents in one click.</li>\n <li>Git worktrees: Work in parallel branches.</li>\n</ul>"}]}
"""#

@Test func decodesIntelliJIDEAReleases() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.jetbrains.intellij"))
    #expect(recipe.structuredFormat == .jetBrainsProductReleases)
    let cl = try #require(StructuredChangelogDecoder.decode(
        intellijFixture, format: .jetBrainsProductReleases, channel: nil, maxEntries: nil))

    #expect(cl.entries.count == 2)
    #expect(cl.entries[0].version == "2026.1.2")
    #expect(cl.entries[0].date == "2026-05-15")
    #expect(cl.entries[0].items.count == 2)
    #expect(cl.entries[0].items[0].contains("Projects can now be opened correctly"))
    #expect(cl.entries[0].items[1].contains("ternary expressions"))
    #expect(cl.entries[0].items.last == "The indentation for Java ternary expressions has been fixed. [IDEA-387867]")
    #expect(!cl.entries[0].items.contains { $0.contains("is out with the following improvements") })
    #expect(cl.entries[1].version == "2026.1")
    #expect(cl.entries[1].date == "2026-03-25")
    #expect(cl.entries[1].items.count == 2)
    #expect(cl.entries[1].items[0].contains("ACP Registry"))
    #expect(cl.entries[1].items.last == "Git worktrees: Work in parallel branches.")
}

// MARK: - Thunderbird (Mozilla) — Stable / ESR / Beta share one page structure
// but live on different channels (Stable & ESR even share one bundle id). Each
// fixture is a trimmed slice of the real per-version notes page: an <h4> version
// heading, section <h3>s (ignored), and note-container → note-text → <p> items.
// `&amp;` proves entity decoding.

// Stable: the major .0 page the two-stage recipe resolves to (rich What's New +
// What's Fixed). Includes a non-note <div> after the items to prove the item
// pattern only sweeps note-text, not the footer.
private let thunderbirdStableFixture = """
<h4>Version 151.0 | Released May 19, 2026</h4>
<section><div class="container release-notes-container"><div class="section-text wide">
<h3 id="new" class="header-section">What’s New</h3>
<div id="note-0" class="note-container"><div class="note-flex">
<h4 class="note-category"><div class="category-container"><span class="category-icon"><svg></svg></span>new</div></h4>
<div class="note-text"><p>Enable Thundermail OAuth sign-in &amp; account auto-configuration</p></div>
</div></div>
<h3 id="fixes" class="header-section">What’s Fixed</h3>
<div id="note-1" class="note-container"><div class="note-flex">
<h4 class="note-category"><div class="category-container"><span class="category-icon"><svg></svg></span>fixed</div></h4>
<div class="note-text"><p>Forwarding/Redirecting Exchange message fails (see bug for work-around)</p></div>
</div></div>
<div class="see-all-releases"><a href="/en-US/thunderbird/releases">See All Releases</a></div>
</div></div></section>
"""

// ESR: the base major (140.0) notes page — same shape, different version literal.
private let thunderbirdESRFixture = """
<h4>Version 140.0 | Released July 2, 2025</h4>
<h3 id="new" class="header-section">What’s New</h3>
<div id="note-0" class="note-container"><div class="note-flex">
<h4 class="note-category"><div class="category-container">new</div></h4>
<div class="note-text"><p>Added ‘Mark as Spam’ and ‘Mark as Starred’ actions to mail notifications</p></div>
</div></div>
"""

// Beta: the cumulative cycle page — one "152.0beta" heading with several
// What's Fixed sections (b1/b2/b3); we sweep every note-text across them.
private let thunderbirdBetaFixture = """
<h4>Version 152.0beta | Released May 21, 2026</h4>
<h3 class="header-section">What’s New</h3>
<div id="note-0" class="note-container"><div class="note-text"><p>SecurityDevices enabled in enterprise policies</p></div></div>
<h3 class="header-section">What’s Fixed</h3>
<div id="note-1" class="note-container"><div class="note-text"><p>Calendar invitation parsing regression</p></div></div>
<h3 class="header-section">What’s Fixed</h3>
<div id="note-2" class="note-container"><div class="note-text"><p>Microsoft OAuth2 failed when HTTPS localhost redirect was not intercepted</p></div></div>
"""

@Test func extractsThunderbirdStableEntryAndDecodesEntities() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .stable))
    #expect(recipe.sourceTemplate != nil)   // stable is version-templated
    let cl = try #require(ChangelogExtractor.extract(from: thunderbirdStableFixture, using: recipe))
    #expect(cl.entries.count == 1)
    #expect(cl.entries[0].version == "151.0")
    #expect(cl.entries[0].date == "May 19, 2026")
    #expect(cl.entries[0].items.count == 2)   // one New + one Fixed, footer ignored
    #expect(cl.entries[0].items[0] == "Enable Thundermail OAuth sign-in & account auto-configuration")
}

@Test func extractsThunderbirdESREntryFromOwnChannelRecipe() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .esr))
    #expect(recipe.channel == .esr)
    let cl = try #require(ChangelogExtractor.extract(from: thunderbirdESRFixture, using: recipe))
    #expect(cl.entries.first?.version == "140.0")
    #expect(cl.entries.first?.items.count == 1)
}

// The per-version template + channel normalization is what makes the rendered
// version match the install: Stable uses the build as-is, ESR re-appends the
// `esr` suffix the install drops, Beta strips bN and appends "beta".
@Test func thunderbirdResolvedSourceMatchesExactVersionPerChannel() throws {
    let stable = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .stable))
    #expect(stable.resolvedSource(forVersion: "151.0.1").absoluteString
        == "https://www.thunderbird.net/en-US/thunderbird/151.0.1/releasenotes/")

    let esr = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .esr))
    // installed short version (esr suffix stripped) → suffix re-appended
    #expect(esr.resolvedSource(forVersion: "140.11.1").absoluteString
        == "https://www.thunderbird.net/en-US/thunderbird/140.11.1esr/releasenotes/")
    // probe version already carries the suffix → not doubled
    #expect(esr.resolvedSource(forVersion: "140.11.1esr").absoluteString
        == "https://www.thunderbird.net/en-US/thunderbird/140.11.1esr/releasenotes/")

    let beta = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbirdbeta", channel: .beta))
    #expect(beta.resolvedSource(forVersion: "152.0").absoluteString
        == "https://www.thunderbird.net/en-US/thunderbird/152.0beta/releasenotes/")
    #expect(beta.resolvedSource(forVersion: "152.0b3").absoluteString
        == "https://www.thunderbird.net/en-US/thunderbird/152.0beta/releasenotes/")

    // No version supplied → falls back to the recipe's fixed source untouched.
    #expect(stable.resolvedSource(forVersion: nil) == stable.source)
}

@Test func urlVersionTokenLeavesNonTemplatedChannelsUntouched() {
    #expect(ChangelogRecipe.urlVersionToken(for: "1.2.3", channel: nil) == "1.2.3")
    #expect(ChangelogRecipe.urlVersionToken(for: "1.2.3", channel: .stable) == "1.2.3")
}

@Test func extractsThunderbirdBetaCumulativeCycle() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbirdbeta", channel: .beta))
    let cl = try #require(ChangelogExtractor.extract(from: thunderbirdBetaFixture, using: recipe))
    #expect(cl.entries.first?.version == "152.0beta")
    #expect(cl.entries.first?.items.count == 3)   // swept across the three sections
}

@Test func thunderbirdStableAndESRSplitByChannelOnSharedBundleID() throws {
    let stable = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .stable))
    let esr = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .esr))
    #expect(stable.source != esr.source)
    #expect(stable.channel == .stable)
    #expect(esr.channel == .esr)
    // No channel given → falls back to the .stable recipe (not nil).
    let fallback = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.mozilla.thunderbird"))
    #expect(fallback.channel == .stable)
    // A channel with no recipe for this bundle id (.beta lives under a different
    // id) also degrades to the .stable recipe rather than returning nil.
    let betaOnStableID = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "org.mozilla.thunderbird", channel: .beta))
    #expect(betaOnStableID.channel == .stable)
}

@Test func channelAgnosticRecipeMatchesAnyChannel() throws {
    // Existing single-recipe apps carry no channel; passing one must not change
    // the result (backward compatibility for every non-Mozilla recipe).
    let onBeta = ChangelogRecipeRegistry.recipe(
        forBundleID: "pl.maketheweb.cleanshotx", channel: .beta)
    #expect(onBeta != nil)
    #expect(onBeta?.channel == nil)
}

// WeType (微信输入法) — trimmed slice of the real `__next_f` RSC blob: release
// objects for several platforms interleaved, OLDEST-FIRST (the macOS entries run
// 2.1.0 then 2.2.0 in document order), with a higher-versioned iOS entry between
// them to prove the `platform":3` anchor scopes to macOS. Notes carry a `&quot;`
// entity and a dash-bulleted `<h2>` line to prove decoding + the h2 item pattern.
private let weTypeFixture = """
[{"id":121,"title":"微信输入法 2.1.0 for Mac","release_date":1746000000,"version":"2.1.0","content":"","content_html":"<h2>- 新增「隔空传送」</h2>","platform":3,"download_url":""},\
{"id":130,"title":"微信输入法 3.4.0 for iOS","release_date":1747000000,"version":"3.4.0","content":"","content_html":"<h2>iOS only</h2>","platform":1,"download_url":""},\
{"id":152,"title":"微信输入法 2.2.0 for Mac","release_date":1748000000,"version":"2.2.0","content":"","content_html":"<h2>语音输入大模型升级</h2>\\n<h2>- 自动去掉&quot;嗯、啊&quot;等口水词</h2>","platform":3,"download_url":""}]
"""

@Test func extractsWeTypeMacOSEntriesNewestFirst() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "com.tencent.inputmethod.wetype"))
    #expect(recipe.newestLast)  // linchpin: the page lists releases oldest-first
    let changelog = try #require(ChangelogExtractor.extract(from: weTypeFixture, using: recipe))

    // Only the two macOS entries (iOS 3.4.0 is excluded by the platform:3 anchor),
    // flipped to newest-first by `newestLast`.
    #expect(changelog.entries.count == 2)
    #expect(changelog.entries[0].version == "2.2.0")
    #expect(changelog.entries[1].version == "2.1.0")
    // `&quot;` decoded, h2-line items captured.
    #expect(changelog.entries[0].items.count == 2)
    #expect(changelog.entries[0].items[0] == "语音输入大模型升级")
    #expect(changelog.entries[0].items[1] == "- 自动去掉\"嗯、啊\"等口水词")
}

// 豆包输入法 (DoubaoIme) — the real 2026-08-21 response of
// `ime.doubao.com/api/v1/version/list?channel=release&version_code=1&platform=macos`,
// verbatim. One release object; six `- ` bullets joined by escaped `\n`; a
// `push_message.title` carrying a SECOND "0.9.6" that the entry pattern must not
// reach.
private let doubaoImeVersionListFixture = #"""
{"code":0,"data":{"list":[{"id":7673437500949397514,"channel":"release","platform":"macOS","version_name":"0.9.6","version_code":90601,"change_log":"- 新增账号登录，词库定时云端同步，换设备也不丢数据；\n- 新增离线语音，可在无网环境下语音输入，飞机、高铁上也能用；\n- 新增 ①、② 等符号，输入特殊符号更方便；\n- 优化磁盘写入策略，减少不必要的读写，更护设备更省电；\n- 修复开启全局语音后，按 Ctrl 无法发起识别优化中的问题；\n- 修复全局语音偶现无法调起的问题。","pkg_url":"https://lf3-static.bytednsdoc.com/obj/eden-cn/x/macOS/DoubaoImeInstaller_v90601_release_20260814_120854_64003a2e.zip","build_branch":"","commit":"","invalid":false,"back_id":"7673437500949397514","push_message":{"title":"豆包输入法已更新至 0.9.6 版本","subtitle":"新增账号登录，可跨设备同步个人词库","jump_url":"","jump_title":"立即体验"}}]},"msg":"success"}
"""#

/// The LAST bullet is the point of this test. The obvious item pattern to copy here
/// was ChatWise's regex (retired for the `.chatwiseReleases` decoder), whose tail
/// alternative was `\\n?$` — a literal backslash, optionally
/// followed by `n`, then end-of-string. A body that ends in text rather than a
/// backslash never satisfies it, so the final bullet is silently dropped. Six in,
/// six out.
@Test func extractsAllDoubaoImeBulletsIncludingTheLast() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "com.bytedance.inputmethod.doubaoime"))
    let changelog = try #require(
        ChangelogExtractor.extract(from: doubaoImeVersionListFixture, using: recipe))

    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "0.9.6")
    #expect(changelog.entries[0].items.count == 6)
    #expect(changelog.entries[0].items[0] == "新增账号登录，词库定时云端同步，换设备也不丢数据；")
    #expect(changelog.entries[0].items[5] == "修复全局语音偶现无法调起的问题。")
}

/// The endpoint is a "what should a client on <version_code> be offered" query, not
/// a page: drop any of its three parameters and it 400s. `version_code=1` is the
/// load-bearing part — it says "I am an impossibly old client", so the newest
/// release's notes come back no matter what the reader has installed. `channel` must
/// stay on the user-facing `release` track (the installed bundle's Info.plist says
/// `CHANNEL_NAME = release`); `inhouse` and `test` answer too, with ByteDance's
/// internal builds.
@Test func doubaoImeChangelogQueryAsksAsAnAncientReleaseClient() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(
        forBundleID: "com.bytedance.inputmethod.doubaoime"))
    let query = try #require(recipe.source.query)
    #expect(query.contains("version_code=1"))
    #expect(query.contains("channel=release"))
    #expect(query.contains("platform=macos"))
}

// WeChat's official updates site renders ONE Mac version per page (the recipe is
// templated on `{version}`): a Nuxt SSR page with a `faq_title`, a `发布日期`, and
// the change lines as `<h4>- …</h4>` inside `#page_center`. Trimmed but faithful.
private let weChatChangelogFixture = #"""
<style>.faq_title{font-size:32px}</style>
<div class="faq_content"><div class="faq__wrap"><div class="faq__detail">
<div class="faq_title"><!--[-->微信 4.1.10 for Mac 全新发布<!--]--></div><p>发布日期： 2026-05-27</p>
<div id="page_top" class="page_top"><p> 发布版本： 微信 4.1.10 for Mac <a href="https://dldir1v6.qq.com/weixin/Universal/Mac/WeChatMac_4.1.10.dmg">下载最新版本</a></p></div>
<div id="page_center"><p class="page_center_title">该版本主要更新如下：</p>
<!--[--><h4>- 在发消息时，支持边写边译为指定的语言；</h4><p><img src="https://res/mac1.png"></p><!--]-->
<!--[--><h4>- 修复一些已知问题。</h4><!--]-->
</div>
<div class="faq_footer"><h4>不相关的页脚标题</h4></div>
</div></div></div>
"""#

@Test func resolvesWeChatPerVersionUpdatesPage() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tencent.xinWeChat"))
    // {version} is substituted with the offered/installed MARKETING version, so the
    // page fetched is exactly the release whose notes the user sees.
    #expect(recipe.resolvedSource(forVersion: "4.1.10").absoluteString
        == "https://weixin.qq.com/updates?platform=mac&version=4.1.10")
}

@Test func extractsWeChatNotesFromUpdatesPage() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.tencent.xinWeChat"))
    let changelog = try #require(ChangelogExtractor.extract(from: weChatChangelogFixture, using: recipe))

    // One entry — the page is per-version. Label + date match the official site.
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "4.1.10")
    #expect(changelog.entries[0].date == "2026-05-27")
    // The leading "- " bullet is stripped; the footer <h4> (outside #page_center) is
    // NOT picked up because `body` is bounded to the page_center container.
    #expect(changelog.entries[0].items == [
        "在发消息时，支持边写边译为指定的语言；",
        "修复一些已知问题。",
    ])
    // `content` preserves document order: the feature screenshot sits BETWEEN the two
    // change lines, exactly as on the vendor's page — not lumped at the end.
    #expect(changelog.entries[0].content == [
        .note("在发消息时，支持边写边译为指定的语言；"),
        .image(URL(string: "https://res/mac1.png")!),
        .note("修复一些已知问题。"),
    ])
}


// MARK: - Typeless (gzip'd __NEXT_DATA__ → structured decoder)

// Synthetic page in the LEGACY payload shape: `compressedData` is base64(gzip(JSON))
// of a `<version> -> <locale> -> {date, features:[{title, content}]}` map. Two
// versions out of semver order ("1.9.0" listed before "1.10.0") to prove the
// decoder sorts numerically (1.10 > 1.9, not lexically). 1.10.0 also carries a
// non-en locale that must be ignored in favor of `en`. Kept alongside the v3 array
// fixture below because `typelessNotes` still accepts both shapes.
private let typelessB64 = "H4sIAAAAAAAC/6WQQU+DMBTHv0rl5JIVWnCY7ep9J2/A4YFvo7GUhj62KeG7S9G4RaPJ9NTX37/5v/w6BDJchyLYsCFAMx8H7Jxq/fyRLVnwBIQexCJOuUh5nHhqNdCu7RqfNFC1zkOCvZtAVkzzDoH6Duf7EJAiPbdslUH/tGoNoSGPbrLitiaybhNF9GJRo3PcEZCqwqptIogOkq+5CI9Y2kVucuNLGGhbA7PQwb4DW4efQYl0yYOxGMelF5LiF9s5/KZ7z4X8j+7jtOoPtlJc6k4lZx92VFQzYJlW5vlcdQrxBI3VGNnFrDxtfa35w/Za0x9E8n6V3MkvLu8w79OyXOV9IkQ8f/b4Bok9TtBaAgAA"

private let typelessFixture = """
<!doctype html><html><body>
<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"platform":"macos","compressedData":"\(typelessB64)"}},"page":"/help/release-notes/[platform]"}</script>
</body></html>
"""

@Test func typelessRecipeIsStructuredJSON() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "now.typeless.desktop"))
    #expect(recipe.structuredFormat == .typelessReleaseNotes)
    #expect(recipe.source.absoluteString == "https://www.typeless.com/help/release-notes/macos")
}

@Test func gzipDecodeRoundTrips() throws {
    // GzipDecode handles the real base64+gzip member the page ships.
    let gz = try #require(Data(base64Encoded: typelessB64))
    let inflated = try #require(GzipDecode.decompress(gz, limit: 16 << 20))
    let json = try #require(String(data: inflated, encoding: .utf8))
    #expect(json.contains("\"1.10.0\""))
    #expect(json.contains("Ten paragraph"))
}

/// gzip's ISIZE trailer is four bytes of whoever served the response, and
/// `decompress` hands it to the inflater as a buffer hint. Unclamped, a vendor
/// page (or anything that can answer for one) could ask for a 4 GiB allocation
/// by writing `FF FF FF FF` at the end of a 500-byte member.
///
/// Two assertions because either one alone is vacuous: the ceiling is what
/// stops the allocation, and the round trip is what proves the ceiling did not
/// buy that by breaking the decode — the buffer is scratch the loop refills, so
/// a hint below the real output size only costs iterations.
@Test func gzipDecodeClampsAHostileISIZETrailer() throws {
    #expect(GzipDecode.chunkSize(hint: 0xFFFF_FFFF) == GzipDecode.maxChunkBytes)

    let honest = try #require(Data(base64Encoded: typelessB64))
    let expected = try #require(GzipDecode.decompress(honest, limit: 16 << 20))

    var hostile = honest
    hostile.replaceSubrange(hostile.count - 4..<hostile.count, with: [0xFF, 0xFF, 0xFF, 0xFF])
    #expect(GzipDecode.decompress(hostile, limit: 16 << 20) == expected)
}

@Test func decodesTypelessSortedNewestFirstWithImages() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        typelessFixture, format: .typelessReleaseNotes, channel: nil, maxEntries: 12))

    #expect(changelog.entries.count == 2)
    // 1.10.0 outranks 1.9.0 numerically (a lexical sort would invert this).
    let ten = changelog.entries[0]
    #expect(ten.version == "1.10.0")
    #expect(ten.date == "2026-07-01")
    #expect(ten.title == "Ten")           // single feature → title rides the entry
    #expect(ten.items == ["Ten paragraph with a link."])  // [link](url) flattened
    // content preserves order: hero image first, then the prose note.
    #expect(ten.content == [
        .image(URL(string: "https://typeless-static.com/a/v1-10-0.webp")!),
        .note("Ten paragraph with a link."),
    ])

    let nine = changelog.entries[1]
    #expect(nine.version == "1.9.0")
    #expect(nine.title == "Nine")
    #expect(nine.items == ["Nine alpha paragraph.", "Nine beta paragraph."])
    #expect(nine.content == [
        .image(URL(string: "https://typeless-static.com/a/v1-9-0.webp")!),
        .note("Nine alpha paragraph."),
        .note("Nine beta paragraph."),
    ])
}

@Test func typelessDecodeRespectsMaxEntries() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        typelessFixture, format: .typelessReleaseNotes, channel: nil, maxEntries: 1))
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "1.10.0")
}

@Test func typelessDecodeDegradesToNilOnGarbage() {
    #expect(StructuredChangelogDecoder.decode(
        "<html>no next data here</html>", format: .typelessReleaseNotes,
        channel: nil, maxEntries: 12) == nil)
}

// The CURRENT payload shape (`pageProps.dataKey == "typeless-release-notes--v3--macos"`,
// seen 2026-08-09): the inflated JSON is a flat ARRAY of notes with no locale nesting
// — the page is locale-scoped via `pageProps.embeddedLangCode` instead. The old
// map-only decode returned nil against this, which is why the page went to zero
// entries while still fetching 200. Ordering is not guaranteed, so "2.0.0" is listed
// before "2.2.0" here to prove the semver sort still runs.
private let typelessV3B64 = "H4sIAAAAAAAC/51QPW/CMBT8K66nIuXD8tBWzCwdmJpOaYZH8ogtHDuyH0kR4r/XrpBQBBPydPfO9+5efeYT+qCd5WsuC1EInvEOCBMU8i0X77n4iNxogPbOD5EfoHUhUgR94Ou6yfgegY4eEzpz0mTS92p2UdQ6S2gp4pdaoXfNqyIaw7os6TSiwRDyQEC6LVo3lFBOMhe5KGbcjasfm170YSN46D2Mis2aFANWG20P917/Jr+rIi42CN5unU9R+KW5ZMum8lFT+VzTT0vedcdW255twB/Y1nX4XHe57P4dkFVXLYuimItgZ05MW2bcnBvdK2JoJ+2dHeKucF89uwX9whipY5WKSRf5rgNKg9uxH52x+QNXCkU6MgIAAA=="

private let typelessV3Fixture = """
<!doctype html><html><body>
<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"platform":"macos","dataKey":"typeless-release-notes--v3--macos","embeddedLangCode":"en","compressedData":"\(typelessV3B64)"}},"page":"/help/release-notes/[platform]"}</script>
</body></html>
"""

@Test func decodesTypelessV3ArrayPayload() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        typelessV3Fixture, format: .typelessReleaseNotes, channel: nil, maxEntries: 12))

    #expect(changelog.entries.count == 2)

    // 2.2.0 sorts ahead of 2.0.0 despite being listed second. Two features, so each
    // title folds in as a heading note and none rides on the entry.
    let latest = changelog.entries[0]
    #expect(latest.version == "2.2.0")
    #expect(latest.date == "2026-07-28")
    #expect(latest.title == nil)
    #expect(latest.items == [
        "Introducing Dark Mode",
        "Use Typeless comfortably in low-light environments.",
        "Second Thing",
        "Second thing paragraph.",
    ])
    #expect(latest.content == [
        .note("Introducing Dark Mode"),
        .image(URL(string: "https://typeless-static.com/a/v2-2-0.webp")!),
        .note("Use Typeless comfortably in low-light environments."),
        .note("Second Thing"),
        .note("Second thing paragraph."),
    ])

    // Single feature → its title rides the entry, and the markdown link flattens.
    let prior = changelog.entries[1]
    #expect(prior.version == "2.0.0")
    #expect(prior.title == "Two")
    #expect(prior.items == ["Two paragraph with a link."])
    #expect(prior.content == [
        .image(URL(string: "https://typeless-static.com/a/v2-0-0.webp")!),
        .note("Two paragraph with a link."),
    ])
}

// Markdown permits raw HTML and Typeless writes a `<br>` hard break after a lead-in
// phrase ("**Dictate the way you think** <br>"). We render plain strings, so it has
// to be dropped rather than shown literally. Exercised through the Warp path because
// both formats share `bulletItems`.
@Test func bulletItemsDropRawHTMLLineBreaks() throws {
    let feed = """
    {
      "changelogs": {
        "stable": {
          "v0.2026.06.10.09.27.stable_01": {
            "date": "2026-06-10T09:27:00+0000",
            "markdown_sections": [
              { "title": "Notes", "markdown": "* Dictate the way you think <br>\\n* Second line<br/>after the break" }
            ]
          }
        }
      }
    }
    """
    let changelog = try #require(StructuredChangelogDecoder.decode(
        feed, format: .warpChannelVersions, channel: .stable, maxEntries: 20))
    #expect(changelog.entries[0].items == [
        "Dictate the way you think",
        "Second line after the break",
    ])
}

@Test func typelessV3DecodeRespectsMaxEntries() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        typelessV3Fixture, format: .typelessReleaseNotes, channel: nil, maxEntries: 1))
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "2.2.0")
}


// MARK: - Cursor

/// Trimmed real response from cursor.com/changelog: one post, **repeated**, then a
/// footer. Both of those are what the live page actually does — it ships its whole
/// `<main>` twice (two `</html>` tags, a Next.js streaming artifact) and ends with
/// chrome that contains `<li>` and `<p>` elements of its own. A recipe that handles
/// only the pretty middle produces every release twice and then swallows the footer
/// into the last entry.
@Suite struct CursorChangelogTests {

    static func recipe() throws -> ChangelogRecipe {
        try #require(ChangelogRecipeRegistry.recipe(
            forBundleID: "com.todesktop.230313mzl4w4u92"))
    }

    /// Cursor publishes no version numbers at all — the changelog is dated posts —
    /// so the date takes the version column and the headline becomes the title.
    @Test func readsDatedPostsAsEntries() throws {
        let log = try #require(
            ChangelogExtractor.extract(from: cursorFixture, using: try Self.recipe()))
        let entry = try #require(log.entries.first)
        #expect(entry.version == "Aug 3, 2026")
        #expect(entry.title == "Google Workspace Plugins")
        #expect(entry.items.contains { $0.hasPrefix("Google Drive: search files") })
    }

    /// The page carries its own content twice; the reader must not see each release
    /// listed two rows apart.
    @Test func theDuplicatedDocumentYieldsOneEntry() throws {
        let log = try #require(
            ChangelogExtractor.extract(from: cursorFixture, using: try Self.recipe()))
        #expect(log.entries.count == 1)
    }

    /// The last post has no next post to stop at. Without `<footer` closing the body
    /// the entry ran to the end of the document and adopted the page chrome.
    @Test func theFooterIsNotReadAsChanges() throws {
        let log = try #require(
            ChangelogExtractor.extract(from: cursorFixture, using: try Self.recipe()))
        let items = log.entries.flatMap(\.items)
        #expect(!items.contains { $0.contains("registered trademark") })
        #expect(!items.contains { $0.contains("nav item") })
    }
}

private let cursorFixture = #"""
p)] left-[-1px] inline-flex items-center"><a class="hover:text-theme-text inline-flex items-center" href="/changelog/google-workspace-plugins"><time dateTime="2026-08-03T00:00:00.000Z" class="type-base">Aug 3, 2026</time></a><span class="xl:hidden"> · </span><a class="text-theme-text-sec hover:text-theme-text active:text-theme-text xl:hidden" href="/changelog">Changelog</a></p></div><div class="col-span-full xl:col-start-7 xl:col-end-19"><div class="mx-auto w-full max-w-[48rem]"><header class="mb-v1 relative"><h1 class="type-lg text-balance" id="google-workspace-plugins"><a class="active:text-theme-text hover:opacity-90" href="/changelog/google-workspace-plugins">Google Workspace Plugins</a></h1></header><div class="prose prose--block"><p>Cursor can now read, write, and act across your Google Workspace.</p>
<p>New plugins give coding agents direct access to Gmail, Google Drive, and Calendar, so you can pull context, draft and update files, and manage your inbox and calendar without leaving Cursor.</p>
<p>Install plugins to connect:</p>
<ul>
<li><strong><a href="https://cursor.com/marketplace/cursor/google-drive" rel="noopener noreferrer" target="_blank">Google Drive</a>:</strong> search files and folders, open and download content, create and organize files</li>
<li><strong><a href="https://cursor.com/marketplace/cursor/gmail" rel="noopener noreferrer" target="_blank">Gmail</a>:</strong> search and read mail, draft and send messages, apply labels and manage threads</li>
<li><strong><a href="https://cursor.com/marketplace/cursor/google-calendar" rel="noopener noreferrer" target="_blank">Google Calendar</a>:</strong> read schedules, create and update events, find free time</li>
</ul>
<p>Browse the new plugins in the <a href="https://cursor.com/marketplace" rel="noopener noreferrer" target="_blank">Cursor Marketplace</a> or install them from the Customize page in Cursor. Learn more in our <a href="https://cursor.com/docs/plugins" rel="noopener noreferrer" target="_blank">docs</a>.</p></div></div></div></div></article><article><div class="grid-cursor gap-y-0 pb-v5 mb-v5 border-theme-border-02 border-b"><div class="mb-v2/12 col-span-full max-xl:mx-auto max-xl:w-full max-xl:max-w-[48rem] xl:col-end-7"><p class="text-theme-text-sec sticky top-[var(--site-sticky-top)] left-[-1px] inline-flex items-center"><a class="hover:text-theme-text inline-flex items-center" href="/changelog/google-workspace-plugins"><time dateTime="2026-08-03T00:00:00.000Z" class="type-base">Aug 3, 2026</time></a><span class="xl:hidden"> · </span><a class="text-theme-text-sec hover:text-theme-text active:text-theme-text xl:hidden" href="/changelog">Changelog</a></p></div><div class="col-span-full xl:col-start-7 xl:col-end-19"><div class="mx-auto w-full max-w-[48rem]"><header class="mb-v1 relative"><h1 class="type-lg text-balance" id="google-workspace-plugins"><a class="active:text-theme-text hover:opacity-90" href="/changelog/google-workspace-plugins">Google Workspace Plugins</a></h1></header><div class="prose prose--block"><p>Cursor can now read, write, and act across your Google Workspace.</p>
<p>New plugins give coding agents direct access to Gmail, Google Drive, and Calendar, so you can pull context, draft and update files, and manage your inbox and calendar without leaving Cursor.</p>
<p>Install plugins to connect:</p>
<ul>
<li><strong><a href="https://cursor.com/marketplace/cursor/google-drive" rel="noopener noreferrer" target="_blank">Google Drive</a>:</strong> search files and folders, open and download content, create and organize files</li>
<li><strong><a href="https://cursor.com/marketplace/cursor/gmail" rel="noopener noreferrer" target="_blank">Gmail</a>:</strong> search and read mail, draft and send messages, apply labels and manage threads</li>
<li><strong><a href="https://cursor.com/marketplace/cursor/google-calendar" rel="noopener noreferrer" target="_blank">Google Calendar</a>:</strong> read schedules, create and update events, find free time</li>
</ul>
<p>Browse the new plugins in the <a href="https://cursor.com/marketplace" rel="noopener noreferrer" target="_blank">Cursor Marketplace</a> or install them from the Customize page in Cursor. Learn more in our <a href="https://cursor.com/docs/plugins" rel="noopener noreferrer" target="_blank">docs</a>.</p></div></div></div></div></article><article><div class="grid-cursor gap-y-0 pb-v5 mb-v5 border-theme-border-02 border-b"><div class="mb-v2/12 col-span-full max-xl:mx-auto max-xl:w-full max-xl:max-w-[48rem] xl:col-end-7"><p class="text-theme-text-sec sticky top-[var(--site-sticky-to<footer class="site-footer"><p>Cursor is a registered trademark.</p><li>nav item that is not a change</li></footer>
"""#

// MARK: - MacWhisper (shared release-notes page, bare <li> under <h2>)

/// Trimmed from the live page the appcast's `sparkle:releaseNotesLink` points
/// every one of its 210 items at. Note the `<li>`s are NOT inside a `<ul>` —
/// that is the vendor's markup, and it is why the entry body has to run to the
/// next `<h2>` rather than to a list close tag.
private let macWhisperFixture = #"""
<html>
	<style>
		body { margin: 20px; }
	</style>

	<h2>14.8</h2>
	<h3>New:</h3>
	<li>Dictation: You can now export the audio recording of a dictation from its right-click menu in History.</li>

	<h3>Improvements:</h3>
	<li>Model downloads: Models are now prepared right after downloading, so your first transcription with a new model is no longer held up by a one-off preparation step.</li>

	<h3>Bugfixes:</h3>
	<li>Fixed: MacWhisper now tells you when macOS refuses access to the login keychain.</li>

	<h2>14.7.1</h2>
	<h3>New:</h3>
	<li>Cloud transcription: Added Cohere Transcribe and Speechmatics, including model, language, and region options.</li>
</html>
"""#

@Test func extractsMacWhisperNotesFromTheSharedReleaseNotesPage() throws {
    let recipe = try #require(
        ChangelogRecipeRegistry.recipe(forBundleID: "com.goodsnooze.MacWhisper"))
    let log = try #require(ChangelogExtractor.extract(from: macWhisperFixture, using: recipe))

    #expect(log.entries.count == 2)
    #expect(log.entries[0].version == "14.8")
    #expect(log.entries[1].version == "14.7.1")
    // The <h3> group headings ("New:", "Improvements:") are not items.
    #expect(log.entries[0].items.count == 3)
    #expect(log.entries[0].items[0].hasPrefix("Dictation: You can now export"))
    #expect(!log.entries[0].items.contains { $0 == "New:" })
    // The body stops at the next <h2>: 14.8 must not absorb 14.7.1's line.
    #expect(!log.entries[0].items.contains { $0.contains("Cohere Transcribe") })
}

// MARK: - GitHub Copilot for Xcode (Keep a Changelog markdown)

/// Verbatim slice of the repo's `CHANGELOG.md`.
private let copilotForXcodeFixture = #"""
# Changelog

All notable changes to this project will be documented in this file.

## 0.51.0 - August 12, 2026
### Added
- Support for Kimi K3 through the updated Copilot language server.

### Changed
- Updated the Copilot language server from 1.488.0 to 1.523.3.

## 0.49.0 - May 15, 2026
### Added
- Native Anthropic Messages API (`/v1/messages`) endpoint support.
- See the [release notes](https://example.com/notes) for details.
"""#

@Test func extractsCopilotForXcodeNotesFromTheRepoChangelog() throws {
    let recipe = try #require(
        ChangelogRecipeRegistry.recipe(forBundleID: "com.github.CopilotForXcode"))
    let log = try #require(ChangelogExtractor.extract(from: copilotForXcodeFixture, using: recipe))

    #expect(log.entries.count == 2)
    #expect(log.entries[0].version == "0.51.0")
    #expect(log.entries[0].date == "August 12, 2026")
    #expect(log.entries[0].items == [
        "Support for Kimi K3 through the updated Copilot language server.",
        "Updated the Copilot language server from 1.488.0 to 1.523.3.",
    ])
    // `markdownSource` unwraps inline code and flattens [text](url) — otherwise
    // the backticks and the bracket/paren syntax reach the user as punctuation.
    #expect(log.entries[1].items[0] == "Native Anthropic Messages API (/v1/messages) endpoint support.")
    #expect(log.entries[1].items[1] == "See the release notes for details.")
}

// MARK: - TypeWhisper (one list, two platforms)

/// Four cards: a macOS release, a Windows release, a
/// macOS card with NO notes block (old cards on the live page look like this),
/// and a macOS card whose visible title is free text rather than its version.
/// Trimmed from the live page: the long `<ul>`s cut down, the month section's
/// `aria-labelledby` dropped, and `target`/`rel` dropped from three of the four
/// outbound links (the `mac-v1.7.0` card's link keeps them, as served).
/// The `<details>`, `<time>` and notes `<div>` tags are as served.
private let typeWhisperFixture = #"""
<details class="utility-entry" id="mac-v1.7.0" open="" data-entry="" data-testid="changelog-entry" data-kind="stable" data-platform="mac" data-date="2026-10-02T11:58:42Z"><summary class="utility-entry__summary"><h3 class="utility-entry__head"><span class="utility-entry__title"><span class="utility-entry__name">v1.7.0</span><span class="utility-entry__meta"><span>macOS</span></span></span><time class="utility-entry__date" dateTime="2026-10-02T11:58:42Z">October 2, 2026</time></h3></summary><div class="utility-entry__body"><div class="site-prose utility-notes"><p>TypeWhisper <code>1.7.0</code> is the stable <code>1.7</code> macOS release.</p>
<h4 data-look="4">Highlights</h4>
<ul>
<li>History and Inbox sync through iCloud.</li>
<li>Shortcuts are configured on a visual Mac keyboard.</li>
</ul></div><p class="utility-entry__links"><a href="https://github.com/TypeWhisper/typewhisper-mac/releases/tag/v1.7.0" target="_blank" rel="noopener noreferrer" class="utility-entry__link utility-entry__link--out">View on GitHub</a></p></div></details></div></section><section class="utility-month" data-month="2026-08"><div class="utility-month__entries" data-entries=""><details class="utility-entry" id="windows-v1.0.9" open="" data-entry="" data-testid="changelog-entry" data-kind="stable" data-platform="windows" data-date="2026-08-27T13:42:13Z"><summary class="utility-entry__summary"><h3 class="utility-entry__head"><span class="utility-entry__title"><span class="utility-entry__name">v1.0.9</span><span class="utility-entry__meta"><span>Windows</span></span></span><time class="utility-entry__date" dateTime="2026-08-27T13:42:13Z">August 27, 2026</time></h3></summary><div class="utility-entry__body"><div class="site-prose utility-notes"><ul>
<li>Added a configurable Filler Words plugin.</li>
</ul></div><p class="utility-entry__links"><a href="https://github.com/TypeWhisper/typewhisper-win/releases/tag/v1.0.9" class="utility-entry__link utility-entry__link--out">View on GitHub</a></p></div></details><details class="utility-entry" id="mac-v0.6.1" data-entry="" data-testid="changelog-entry" data-kind="stable" data-platform="mac" data-date="2026-02-16T21:39:28Z"><summary class="utility-entry__summary"><h3 class="utility-entry__head"><span class="utility-entry__title"><span class="utility-entry__name">v0.6.1</span><span class="utility-entry__meta"><span>macOS</span></span></span><time class="utility-entry__date" dateTime="2026-02-16T21:39:28Z">February 16, 2026</time></h3></summary><div class="utility-entry__body"><p class="utility-entry__none">No detailed release notes.</p><p class="utility-entry__links"><a href="https://github.com/TypeWhisper/typewhisper-mac/releases/tag/v0.6.1" class="utility-entry__link utility-entry__link--out">View on GitHub</a></p></div></details><details class="utility-entry" id="mac-v1.0.0" data-entry="" data-testid="changelog-entry" data-kind="stable" data-platform="mac" data-date="2026-03-28T10:11:00Z"><summary class="utility-entry__summary"><h3 class="utility-entry__head"><span class="utility-entry__title"><span class="utility-entry__name">TypeWhisper 1.0</span><span class="utility-entry__meta"><span>macOS</span><span>v1.0.0</span></span></span><time class="utility-entry__date" dateTime="2026-03-28T10:11:00Z">March 28, 2026</time></h3></summary><div class="utility-entry__body"><div class="site-prose utility-notes"><p>TypeWhisper 1.0 is the first stable release.</p></div><p class="utility-entry__links"><a href="https://github.com/TypeWhisper/typewhisper-mac/releases/tag/v1.0.0" class="utility-entry__link utility-entry__link--out">View on GitHub</a></p></div></details>
"""#

@Test func typeWhisperReadsOnlyTheMacCardsAndNeverCrossesOne() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.typewhisper.mac"))
    let log = try #require(ChangelogExtractor.extract(from: typeWhisperFixture, using: recipe))

    // The Windows release is not a version of this app. The last card's title
    // is "TypeWhisper 1.0"; the version comes from its id.
    #expect(log.entries.map(\.version) == ["1.7.0", "1.0.0"])
    #expect(!log.entries.contains { $0.version.hasPrefix("1.0.9") })

    // v0.6.1 has no notes block. The tempered scan must abandon it at its own
    // `</details>`, NOT run on into the next card — doing that both mislabels
    // 1.0.0's notes as 0.6.1's and consumes 1.0.0's own card, so the real entry
    // disappears.
    #expect(!log.entries.contains { $0.version == "0.6.1" })
    #expect(log.entries[1].items == ["TypeWhisper 1.0 is the first stable release."])

    #expect(log.entries[0].date == "October 2, 2026")
    #expect(log.entries[0].items == [
        "History and Inbox sync through iCloud.",
        "Shortcuts are configured on a visual Mac keyboard.",
    ])
}

/// The Copilot file with its `# Changelog` preamble gone, so the first heading
/// sits at offset 0. `ChangelogExtractor` does not compile with
/// `.anchorsMatchLines`, so a `\n##`-only pattern cannot see that heading: it
/// would drop the NEWEST release and still render every older one — a partial,
/// silent loss, and the newest entry is the one the row is about.
@Test func copilotForXcodeReadsAHeadingAtTheStartOfTheFile() throws {
    let recipe = try #require(
        ChangelogRecipeRegistry.recipe(forBundleID: "com.github.CopilotForXcode"))
    let trimmed = #"""
    ## 0.51.0 - August 12, 2026
    ### Added
    - Support for Kimi K3 through the updated Copilot language server.

    ## 0.50.0 - May 20, 2026
    ### Added
    - Reasoning effort control for supported models.
    """#
    let log = try #require(ChangelogExtractor.extract(from: trimmed, using: recipe))
    #expect(log.entries.map(\.version) == ["0.51.0", "0.50.0"])
}

/// A trimmed slice of Eudic's live Sparkle appcast (fetched 2026-09-01), keeping
/// every shape the recipe has to survive: the `<h2>` current release separated
/// from its own notes by an `<h3>更新内容</h3>` LABEL, a bare `<h3>` version, a
/// suffixed one, a suffixed one with no space, a section whose lines are wrapped
/// in `<b>`, the CDATA close, and one of the 2010-era stub `<item>`s that follows
/// it in the real feed.
private let eudicAppcastFixture = #"""
        <item>
            <title>《欧路词典》Mac 26.9.0</title>
            <description><![CDATA[
                <h2>《欧路词典》Mac 26.9.0 更新</h2>
                <h3>更新内容</h3>
                  <p>
                    - 全新 界面大改版 符合现代MacOS设计规范<br>
                    - 新增 可以隐藏Docker栏图标<br>
                    - 改进 2026秋季词库更新
                </p>
                <h3>4.9.0</h3>
                <p>
                    - 新增 词库在线同步功能<br>
                    - 新增 同声传译功能<br>
                    - 词库更新
                </p>
                <h3>3.6.0 改进</h3>
                <p>
                新增 导出生词本时可以单独导出笔记了<br />
                新增 浏览第三方词典库内单词<br />
                </p>
                <h3>3.5.0 改进</h3>
                <p>
                <b>支持TouchBar操作</b><br />
                <b>支持macOS Sierra系统</b><br />
                新增 支持Mdx格式词库全文检索<br />
                </p>
                <h3>2.5.2改进</h3>
                <p>
                - 新增 输入单词时即时提示（可在设置中心里开启）<br />
                - 新增 双击单词自动跳转解释
                </p>
            ]]></description>
            <pubDate>2026-08-31</pubDate>
        </item>
        <item>
            <title>《欧路词典》Mac 1.7.0</title>
            <description><![CDATA[<h2>新增功能</h2>
            <p>新增学习菜单，提供：<br />在线学习记录同步。</p>
            ]]></description>
        </item>
"""#

@Test func eudicSplitsOneAppcastDescriptionIntoOneEntryPerVersion() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.eusoft.eudic"))
    let log = try #require(ChangelogExtractor.extract(from: eudicAppcastFixture, using: recipe))

    // The whole history lives in ONE item's description, so the win is that it
    // becomes several entries rather than sixteen years under "26.9.0".
    #expect(log.entries.map(\.version) == ["26.9.0", "4.9.0", "3.6.0", "3.5.0", "2.5.2"])

    // "更新内容" is a label, not a release. Keying on the heading TAG would make it
    // an entry and steal 26.9.0's notes; keying on a dotted number steps over it.
    #expect(!log.entries.contains { $0.version.contains("更新") })
    #expect(log.entries[0].items == [
        "全新 界面大改版 符合现代MacOS设计规范",
        "新增 可以隐藏Docker栏图标",
        "改进 2026秋季词库更新",
    ])

    // The suffix forms the vendor uses, with and without a space before it.
    #expect(log.entries[2].version == "3.6.0")
    #expect(log.entries[4].version == "2.5.2")

    // Pre-3.7 sections wrap whole lines in <b>. A no-tag item capture (`[^<]+`)
    // silently dropped every one of them — the failure this pattern is shaped
    // against, because a partial parse suppresses the fallback.
    #expect(log.entries[3].items == [
        "支持TouchBar操作",
        "支持macOS Sierra系统",
        "新增 支持Mdx格式词库全文检索",
    ])

    // The last section must stop at the CDATA close. Without that terminator it
    // runs on into the 2010-era stub items that fill the rest of the feed.
    #expect(log.entries[4].items == [
        "新增 输入单词时即时提示（可在设置中心里开启）",
        "新增 双击单词自动跳转解释",
    ])
    #expect(!log.entries.contains { $0.items.contains { $0.contains("在线学习记录同步") } })
}

// Kimi's release-notes page, cut from the real one (2026-09-11): 3.2.1 is the
// release with a list nested inside a list item, 3.1.9 carries an entity, and 3.1.6
// is the last release — followed, as on the page, by the feedback widget and the
// table of contents, whose `<li>`s the last entry must not absorb.
private let kimiReleaseNotesFixture = #"""
<h2 id="321-2026-08-21" class="mt-8 scroll-mt-10 leading-[32px] text-[20px] font-semibold tracking-[-0.03em] text-(--Labels-Primary)">3.2.1 (2026-08-21)</h2>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>New</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Added a global Launcher: summon a floating capsule input box on the desktop anytime, anywhere with a global hotkey<!-- -->
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">When summoned, it automatically brings in the files currently selected in Finder / File Explorer, and supports pasting images, adding attachments, and dragging in screenshots</li>
<li class="text-[18px] leading-[28px]">Type “/” to open the plugin and skill menu (pinyin search supported) and choose a workspace</li>
<li class="text-[18px] leading-[28px]">Hold the hotkey to dictate; after submitting, it collapses into a mini capsule, and you can jump back to the main app with one click to view the answer</li>
</ul>
</li>
<li class="text-[18px] leading-[28px]">Added message queueing: while the Agent is responding, you can keep sending messages; new messages are queued automatically, with support for drag-to-reorder, edit, delete, and detail preview</li>
<li class="text-[18px] leading-[28px]">Voice dictation in the Work input box: click the microphone or hold the hotkey to start dictating, with mixed Chinese-English recognition</li>
</ul>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>Changed</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Message notification logic updated: you can switch message notification rules in Settings</li>
</ul>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>Fixed</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Optimized standby power consumption, reducing background resource usage while the app is idle</li>
<li class="text-[18px] leading-[28px]">Fixed an issue where the Dock icon disappeared on macOS</li>
<li class="text-[18px] leading-[28px]">Fixed several bugs and improved some interactions and stability</li>
</ul>
<h2 id="319-2026-08-15" class="mt-8 scroll-mt-10 leading-[32px] text-[20px] font-semibold tracking-[-0.03em] text-(--Labels-Primary)">3.1.9 (2026-08-15)</h2>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>New</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Personal plugin marketplace is live: the plugin marketplace now has a &quot;Personal Plugins&quot; section where you can browse and install plugins from individual developers</li>
</ul>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>Fixed</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Fixed an issue where streaming Markdown content occasionally failed to refresh</li>
<li class="text-[18px] leading-[28px]">Fixed several bugs and improved some interactions and stability</li>
</ul>
<h2 id="316-2026-07-29" class="mt-8 scroll-mt-10 leading-[32px] text-[20px] font-semibold tracking-[-0.03em] text-(--Labels-Primary)">3.1.6 (2026-07-29)</h2>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>New</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">PPT slide editor is live: open and edit slides right in the workspace — changes take effect immediately</li>
<li class="text-[18px] leading-[28px]">Screenshot annotation is now supported for files in the preview area and in the browser; finished annotations can be sent directly to the Agent for revision</li>
<li class="text-[18px] leading-[28px]">Storage drive migration is now supported on Windows: Work data can be moved to another drive</li>
<li class="text-[18px] leading-[28px]">The Windows installer now supports choosing a custom install location</li>
</ul>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>Changed</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Improved some token efficiency issues</li>
</ul>
<p class="mt-4 text-[18px] leading-[26px] text-(--Labels-Primary)"><strong>Fixed</strong></p>
<ul class="pl-4 text-(--Labels-Primary) [&amp;&gt;li]:mt-2 [&amp;&gt;li]:relative [&amp;&gt;li]:pl-4 [&amp;&gt;li]:before:absolute [&amp;&gt;li]:before:left-0 [&amp;&gt;li]:before:top-[11px] [&amp;&gt;li]:before:h-[6px] [&amp;&gt;li]:before:w-[6px] [&amp;&gt;li]:before:rounded-full [&amp;&gt;li]:before:bg-current">
<li class="text-[18px] leading-[28px]">Fixed several bugs and improved some interactions</li>
</ul></div><section class="my-12" aria-label="Document feedback"><div class="flex h-8 items-center justify-between gap-4"><p class="min-w-0 text-[16px] font-medium leading-6 text-(--Labels-Primary)">Was this article helpful?</p></section>
<nav aria-label="Table of contents"><ul class=""><li class="select-none"><button type="button" class="relative py-2 pr-6 w-full text-sm font-normal text-left transition-colors cursor-pointer hover:text-(--Labels-Primary) focus:outline-none text-(--Labels-Secondary)" style="padding-left:24px"><span class="absolute left-0 top-1/2 -translate-y-1/2 w-[2px] h-[calc(100%)] bg-(--Fills-F2)"></span><span class="block truncate" title="3.2.7 (2026-09-11)">3.2.7 (2026-09-11)</span></button></li><li class="select-none"><button type="button" class="relative py-2 pr-6 w-full text-sm font-normal text-left transition-colors cursor-pointer hover:text-(--Labels-Primary) focus:outline-none text-(--Labels-Secondary)" style="padding-left:24px"><span class="absolute left-0 top-1/2 -translate-y-1/2 w-[2px] h-[calc(100%)] bg-(--Fills-F2)"></span><span class="block truncate" title="3.2.6 (2026-09-07)">3.2.6 (2026-09-07)</span></button></li></ul></nav>
"""#

@Test func kimiReadsEachReleaseAndKeepsNestedLinesApart() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.moonshot.kimichat"))
    let log = try #require(ChangelogExtractor.extract(from: kimiReleaseNotesFixture, using: recipe))

    #expect(log.entries.map(\.version) == ["3.2.1", "3.1.9", "3.1.6"])
    #expect(log.entries.map(\.date) == ["2026-08-21", "2026-08-15", "2026-07-29"])

    // The nested list: the parent line and each child are lines of their own. A
    // lazy `<li>(.*?)</li>` glues the parent onto its first child (9 lines, not 10).
    #expect(log.entries[0].items.count == 10)
    #expect(log.entries[0].items[0]
        == "Added a global Launcher: summon a floating capsule input box on the desktop anytime, anywhere with a global hotkey")
    #expect(log.entries[0].items[1].hasPrefix("When summoned, it automatically brings in the files"))
    #expect(log.entries[0].items[4].hasPrefix("Added message queueing:"))

    #expect(log.entries[1].items.first
        == "Personal plugin marketplace is live: the plugin marketplace now has a \"Personal Plugins\" section where you can browse and install plugins from individual developers")

    // The last release stops at the article's `</div>`. Without that stop it runs
    // on into the table of contents and gains "3.2.7 (2026-09-11)" and
    // "3.2.6 (2026-09-07)" as change lines.
    #expect(log.entries[2].items.count == 6)
    #expect(log.entries[2].items.last == "Fixed several bugs and improved some interactions")
    #expect(!log.entries.contains { $0.items.contains { $0.contains("(2026-") || $0.contains("helpful") } })
}

// MARK: - Typeless, CRLF (the trap `bulletItems` and `postmanItems` already close)

// A v3 array payload whose one feature's `content` separates its two bullets with
// CRLF. `decodeTypeless` split that content on the literal "\n", and Swift treats
// "\r\n" as a SINGLE Character that does not equal "\n" — so the whole body came
// back as one "line", `bulletItems(from:).first` kept only the first bullet, and
// the second one silently vanished. Two sibling call sites in this same decoder
// (`bulletItems`, `postmanItems`) carry doc comments explaining exactly this trap;
// this one had been missed.
private let typelessCRLFB64 = "H4sIAAAAAAAC/03LMQ7CMAwF0KtYnkkVioQEJ+AObYfQOhDJTVDsslS9O0kmhr+8//+w45eyhBTxDth3trN4AlycUgPbX429mfOl6oed+pTX2qxuTlLRk9MtkxQcdtSg3J6P8HpzibbRnKJS1FoY8CGLwnNjJgUOkcY8RgNCZbX8Ox7TMf0An2tl66IAAAA="

private let typelessCRLFFixture = """
<!doctype html><html><body>
<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"platform":"macos","dataKey":"typeless-release-notes--v3--macos","embeddedLangCode":"en","compressedData":"\(typelessCRLFB64)"}},"page":"/help/release-notes/[platform]"}</script>
</body></html>
"""

@Test func typelessDecodeSplitsCRLFBodiesIntoSeparateNotes() throws {
    let changelog = try #require(StructuredChangelogDecoder.decode(
        typelessCRLFFixture, format: .typelessReleaseNotes, channel: nil, maxEntries: 12))
    #expect(changelog.entries.count == 1)
    #expect(changelog.entries[0].version == "2.0.0")
    #expect(changelog.entries[0].items == ["first bullet line", "second bullet line"])
}

// The release body uses paragraphs for headings, including the unbolded
// categories in earlier releases. A numeric tag can still be a prerelease.
@Test func fineTuneNotesKeepHeadingsAndExcludePrereleaseAndContributorRows() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "com.finetuneapp.FineTune"))
    let fixture = """
    <section id="release-v2.0.0">
        <span class="Label Label--warning">Pre-release</span>
        <relative-time datetime="2026-07-10T00:00:00Z"></relative-time>
        <div class="markdown-body tmp-my-3"><ul><li>Preview only</li></ul></div>
      </div>
    </section>
    <section id="release-v1.9.0">
        <relative-time datetime="2026-07-09T07:54:57Z"></relative-time>
        <div class="markdown-body tmp-my-3">
          <p>🐛 <strong>Bug Fixes</strong></p>
          <ul><li><strong>External-monitor volume changes stick.</strong></li></ul>
          <h2>New Contributors</h2>
          <ul><li>@maleadt made their first contribution.</li></ul>
        </div>
      </div>
    </section>
    <section id="release-v1.4.1">
        <relative-time datetime="2026-03-20T07:24:36Z"></relative-time>
        <div class="markdown-body tmp-my-3">
          <blockquote><p>⚠️ <strong>Auto-update is broken in this version.</strong>
          Please <a href="/releases/tag/v1.4.2">download the fix manually</a>.</p></blockquote>
          <p>🐛 Bug Fixes &amp; Performance</p>
          <ul><li>Earlier fix.</li></ul>
          <p><strong>Full Changelog</strong>: <a href="/compare/v1.4.0...v1.4.1">v1.4.0...v1.4.1</a></p>
        </div>
      </div>
    </section>
    """
    let notes = try #require(ChangelogExtractor.extract(from: fixture, using: recipe))
    #expect(notes.entries.map(\.version) == ["1.9.0", "1.4.1"])
    #expect(notes.entries.map(\.date) == ["2026-07-09", "2026-03-20"])
    #expect(notes.entries[0].content == [
        .heading("🐛 Bug Fixes"),
        .note("External-monitor volume changes stick."),
    ])
    #expect(notes.entries[1].content == [
        .note("⚠️ Auto-update is broken in this version. Please download the fix manually."),
        .heading("🐛 Bug Fixes & Performance"),
        .note("Earlier fix."),
    ])
}

// Two adjacent release blocks from Hammerspoon's 1.1.1 notes, with lists trimmed.
@Test func hammerspoonNotesSeparateVersionsAndKeepHeadings() throws {
    let recipe = try #require(ChangelogRecipeRegistry.recipe(forBundleID: "org.hammerspoon.Hammerspoon"))
    let fixture = """
    <section id="main-content">
        <h2>1.1.1 - 26 Feb 2026</h2>
        <p>Minimum macOS version: 13.0</p>
        <h2 id="fixed">Fixed</h2>
        <ul>
            <li>Download archive of Hammerspoon should no longer contain spurious resource forks that can confuse macOS Gatekeeper</li>
        </ul>
        <hr />
        <h2>1.1.0 - 24 Dec 2025</h2>
        <p>Minimum macOS version: 13.0</p>
        <h2 id="added">Added</h2>
        <ul>
            <li>hs.eventtap can now create smart magnify events. Closes #3282</li>
        </ul>
        <hr/>
    </section>
    """
    let notes = try #require(ChangelogExtractor.extract(from: fixture, using: recipe))
    #expect(notes.entries.map(\.version) == ["1.1.1", "1.1.0"])
    #expect(notes.entries.map(\.date) == ["26 Feb 2026", "24 Dec 2025"])
    #expect(notes.entries[0].content == [
        .heading("Fixed"),
        .note("Download archive of Hammerspoon should no longer contain spurious resource forks that can confuse macOS Gatekeeper"),
    ])
    #expect(notes.entries[1].content == [
        .heading("Added"),
        .note("hs.eventtap can now create smart magnify events. Closes #3282"),
    ])

    let notesURL = try #require(URL(string: "https://www.hammerspoon.org/releasenotes/1.1.1.html"))
    #expect(recipe.acceptedFeedPage(notesURL) == notesURL)
    #expect(recipe.acceptedFeedPage(URL(string: "https://www.hammerspoon.org/releasenotes/1.0.0-beta.7.html")) == nil)
    #expect(recipe.acceptedFeedPage(URL(string: "https://example.com/releasenotes/1.1.1.html")) == nil)
}
