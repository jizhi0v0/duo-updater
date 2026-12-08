import Foundation
import DuoUpdaterCore

/// Reads a flat `.pkg`'s declared `hostArchitectures` straight off the vendor's
/// server, without downloading the package.
///
/// **What this is for, and what it is emphatically not.** `PackageInstaller`
/// hands packages to macOS's own installer and never sees a `.app`, so the pkg
/// route runs neither Gate 5 (`verifyRunnableArchitecture`) nor Gate 5b — see
/// that actor's architecture-limitation comment, and #205/#415. The obvious
/// repair is "read the package's own `hostArchitectures` declaration instead",
/// and measuring it is how we learned that repair does not work:
///
///   - Measured 2026-09-07 across the whole pkg route (22 vendor specs + XQuartz):
///     **15 declared, all universal; 7 declared nothing; 1 unreadable** (Sunlogin
///     serves HTML at its install URL, and is a DMG-wrapped pkg besides).
///   - **The declaration has never once said "Intel-only" here**, so a gate built
///     on it would not have fired a single time.
///   - ⚠️ **The only architecture-specific packages in the registry are exactly
///     the ones that declare nothing**: WeChat DevTools ships
///     `wechat_devtools_..._darwin_arm64.pkg` with no `hostArchitectures` in its
///     `PackageInfo`. Where architecture varies the declaration is blind; where
///     the declaration exists architecture does not vary.
///
/// So this sweeps for DRIFT — a spec that stops declaring, or starts declaring a
/// single architecture — and must never be described as an installability check.
/// A vendor's claim is not the payload's slices; only reading the real Mach-O
/// answers that, which is Gate 5's whole point and what this cannot do.
///
/// `scripts/pkg_host_architectures.py` reads the same bytes in Python. It is kept
/// as the second witness, per CLAUDE.md: a rule this fiddly is worth checking
/// against an independent implementation on the real registry rather than
/// against its own unit tests.
public enum PackageArchitectureProbe {

    /// The endpoint answered without honouring `Range`. Surfaces as `infra` — it
    /// is a vendor/CDN property, not a recipe defect — but it must NOT be
    /// mistaken for a reading of the package.
    struct RangeUnsupported: LocalizedError {
        let status: Int
        var errorDescription: String? {
            "server ignored the Range request (HTTP \(status), expected 206)"
        }
    }

    /// What one package said about itself.
    public enum Declaration: Equatable, Sendable {
        /// `hostArchitectures` named every architecture we care about.
        case universal(String)
        /// It named exactly one. The event this sweep exists to notice.
        case single(String)
        /// No declaration in `Distribution` or `PackageInfo`. The common case,
        /// and NOT a defect — 7 of the 22 this sweep reads, including all three
        /// Edge channels and all three WeChat DevTools channels. Reported, never
        /// warned on.
        case absent
        /// The URL did not serve a flat package: a DMG-wrapped pkg, or a vendor
        /// serving an HTML interstitial. Not a finding either — `kind: .pkg`
        /// legitimately covers a `.dmg` that PackageInstaller unwraps.
        case notAFlatPackage(String)

        public var value: String {
            switch self {
            case .universal(let v), .single(let v): return v
            case .absent: return "ABSENT"
            case .notAFlatPackage(let why): return "NOT-XAR(\(why))"
            }
        }
    }

    /// A xar file is a 28-byte header, a zlib-compressed table of contents, then
    /// the heap. The TOC carries each member's offset and length inside the heap,
    /// so `Distribution` is reachable without the payload behind it.
    ///
    /// **THREE** range requests per package — header, TOC, member — and four when
    /// `Distribution` exists but carries no declaration and `PackageInfo` is tried
    /// after it. So the pkg route costs 66–88 requests, not the "two small
    /// requests" an earlier version of this comment claimed. Bytes are what stays
    /// small: ~197 KB for all 22, against GB-scale Office packages if the payload
    /// were expanded — which is why #400 ruled expansion out.
    static let headerLength = FlatPackageMetadata.headerLength
    static let maxMemberBytes = FlatPackageMetadata.maxMemberBytes

    /// Read the same XAR directory as the detection source while retaining the
    /// architecture sweep's distinct diagnostics and request accounting.
    public static func declaration(
        at url: URL, session: URLSession = .updates
    ) async -> Result<Declaration, any Error> {
        do {
            func fetch(_ start: Int, _ end: Int) async throws -> Data {
                try await bytes(url, start, end, session)
            }
            let head = try await fetch(0, headerLength - 1)
            let metadata = try await FlatPackageMetadata(header: head, fetch: fetch)
            for name in ["Distribution", "PackageInfo"] {
                guard let body = try await metadata.member(named: name, fetch: fetch),
                      let value = hostArchitecturesAttribute(in: body) else { continue }
                return .success(classify(value))
            }
            return .success(.absent)
        } catch let unreadable as FlatPackageMetadata.Unreadable {
            return .success(.notAFlatPackage(unreadable.detail))
        } catch {
            return .failure(error)
        }
    }

    /// Universal vs single is decided by counting the architectures named, not by
    /// matching a spelling. Both orders are live — measured 2026-09-07, the
    /// PACKAGES declare `arm64,x86_64` 9 times and `x86_64,arm64` 6 times — so the
    /// order means nothing and a string comparison against one spelling would call
    /// the other single-architecture.
    ///
    /// ⚠️ Those counts are a property of the vendors' packages, not of this
    /// repository: `grep hostArchitectures` over the registry returns nothing. An
    /// earlier version of this comment said "the registry carries both", which
    /// sends a reader looking for something that is not there.
    ///
    /// An empty declaration (`hostArchitectures=""`) names nothing, so it counts as
    /// single and warns. That is deliberate — a vendor publishing an empty
    /// architecture list is worth a human look — but it has never been seen.
    static func classify(_ value: String) -> Declaration {
        // LINT.IfChange(classify)
        let names = value.split(whereSeparator: { $0 == "," || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        return Set(names).count <= 1 ? .single(value) : .universal(value)
        // LINT.ThenChange(scripts/pkg_host_architectures.py:classify)
    }

    /// Whitespace around `=` is allowed because the attribute is XML, not a fixed
    /// vendor spelling — `xmllint --format` and hand edits both produce it.
    ///
    /// Built per call rather than held in a `static let`: `Regex` is not
    /// `Sendable`, and this runs from a concurrent sweep. Compiling one small
    /// pattern per package is nothing beside the two network round trips it sits
    /// between.
    static func hostArchitecturesAttribute(in body: Data) -> String? {
        guard let text = String(data: body, encoding: .utf8)
            ?? String(data: body, encoding: .isoLatin1) else { return nil }
        guard let pattern = try? NSRegularExpression(
            pattern: #"hostArchitectures\s*=\s*"([^"]*)""#) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = pattern.firstMatch(in: text, range: range),
              let captured = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[captured])
    }

    /// Reads AT MOST the requested range, and stops the transfer rather than
    /// truncating after the fact.
    ///
    /// ⚠️ This must not go back to `countedData`. That buffers the whole response
    /// before returning, so `data.prefix(n)` on the result protects nothing: a
    /// server that ignores `Range` answers 200 with the entire file, and these
    /// URLs are installers measured in gigabytes. An earlier version of this
    /// function did exactly that and carried a comment claiming the prefix was
    /// what kept an Office package out of memory — it was not.
    ///
    /// `.other` rather than a purpose of its own, deliberately. These bytes are
    /// produced only by `duo verify --pkgarch` — the app never makes this request
    /// — and every row is already tagged `RequestClient.cli`, so they are
    /// separable without a new category. A new `RequestPurpose` case would have to
    /// be spelled in `RequestLogPane`'s three exhaustive switches, one of which is
    /// a `String(localized:)` legend, putting a new user-facing string and seven
    /// translations in front of every user for a bucket only a developer sweep can
    /// fill. Revisit if the app itself ever reads installer metadata.
    private static func bytes(
        _ url: URL, _ start: Int, _ end: Int, _ session: URLSession
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        let limit = end - start + 1
        let (stream, response) = try await session.countedBytes(for: request, purpose: .other)
        // ⚠️ A server that ignores `Range` answers **200 with the whole file**, and
        // the first `limit` bytes of a package are not the bytes that were asked
        // for. Reading them anyway is the worst outcome available: the TOC read
        // would get the file's opening bytes, fail to inflate, and the package
        // would be filed `notAFlatPackage` — status `ok`. A green verdict produced
        // by reading the wrong bytes, with the drift check silently off for that
        // vendor. Partial Content or nothing.
        if let http = response as? HTTPURLResponse, http.statusCode != 206 {
            throw PackageArchitectureProbe.RangeUnsupported(status: http.statusCode)
        }
        var out = Data()
        out.reserveCapacity(min(limit, maxMemberBytes))
        for try await byte in stream {
            out.append(byte)
            if out.count >= limit { break }
        }
        return out
    }
}
