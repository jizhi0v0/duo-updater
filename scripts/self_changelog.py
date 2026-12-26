"""Build complete localized What's New documents from the release notes."""
import argparse
import datetime
import re
from pathlib import Path

VERSION = r"[0-9][0-9A-Za-z.\-]*"
SOURCE = re.compile(rf"^## ({VERSION})[ \t]*$", re.M)
PUBLISHED = re.compile(rf"^## \[({VERSION})\](?: - (\d{{4}}-\d{{2}}-\d{{2}}))?$", re.M)
LEGACY = ("Added", "Changed", "Deprecated", "Removed", "Fixed", "Security")


# Each row follows the English display order. Compare category positions as
# well as bullet counts so equally sized sections cannot swap meanings.
HEADINGS = {
    "en": ("Upgrade Notes", "Highlights", "New Features", "Improvements", "Changes",
           "New App Support", "Fixes", "Security", "Deprecated", "Removed"),
    "de": ("Update-Hinweise", "Highlights", "Neue Funktionen", "Verbesserungen", "Änderungen",
           "Neu unterstützte Apps", "Fehlerbehebungen", "Sicherheit", "Abgekündigt", "Entfernt"),
    "es": ("Notas de actualización", "Lo más destacado", "Nuevas funciones", "Mejoras", "Cambios",
           "Nuevas aplicaciones compatibles", "Correcciones", "Seguridad", "En desuso", "Eliminaciones"),
    "fr": ("Consignes de mise à jour", "Points forts", "Nouvelles fonctionnalités", "Améliorations", "Modifications",
           "Nouvelles applications prises en charge", "Corrections", "Sécurité", "Fonctionnalités obsolètes", "Suppressions"),
    "it": ("Istruzioni per l’aggiornamento", "In evidenza", "Nuove funzionalità", "Miglioramenti", "Modifiche",
           "Nuove app supportate", "Correzioni", "Sicurezza", "Funzionalità deprecate", "Rimozioni"),
    "ja": ("アップデート時の注意事項", "ハイライト", "新機能", "改善", "変更",
           "新たに対応したアプリ", "修正", "セキュリティ", "非推奨", "削除"),
    "pt-BR": ("Instruções de atualização", "Destaques", "Novos recursos", "Melhorias", "Alterações",
              "Novos apps compatíveis", "Correções", "Segurança", "Recursos obsoletos", "Remoções"),
    "ru": ("Инструкции по обновлению", "Главное", "Новые функции", "Улучшения", "Изменения",
           "Новые поддерживаемые приложения", "Исправления", "Безопасность", "Устаревшие функции", "Удалено"),
    "tr": ("Güncelleme notları", "Öne çıkanlar", "Yeni özellikler", "İyileştirmeler", "Değişiklikler",
           "Yeni desteklenen uygulamalar", "Düzeltmeler", "Güvenlik", "Kullanımdan kaldırılacaklar", "Kaldırılanlar"),
    "zh-Hans": ("升级须知", "本次亮点", "新功能", "优化", "变更", "新增支持", "问题修复", "安全性", "即将移除", "已移除"),
    "zh-Hant": ("升級須知", "本次亮點", "新功能", "最佳化", "變更", "新增支援", "問題修正", "安全性", "即將移除", "已移除"),
}


def sections(path):
    parts = SOURCE.split(path.read_text())
    entries = dict(zip(parts[1::2], (s.strip() for s in parts[2::2])))
    if len(entries) != len(parts[1::2]):
        raise ValueError(f"duplicate version in {path}")
    return entries


def check_notes(body, *, locale="en", legacy=False):
    # Historical translations used free-form titles. Preserve their count checks.
    headings = (LEGACY if locale == "en" else None) if legacy else HEADINGS.get(locale)
    if not legacy and not headings:
        raise ValueError(f"missing category translations for {locale}")
    seen = set()
    groups = []
    for line in body.splitlines():
        if not line.strip():
            continue
        if line.startswith("### "):
            if groups and not groups[-1][1]:
                raise ValueError("empty category")
            category = line[4:].strip()
            if not category or category in seen or (headings and category not in headings):
                raise ValueError(f"unexpected or duplicate category: {category}")
            position = headings.index(category) if headings else None
            if headings and groups and position < previous:
                raise ValueError(f"{category} is out of order")
            previous = position
            seen.add(category)
            groups.append((None if legacy else position, 0))
        elif groups and line.startswith("- ") and line[2:].strip():
            key, count = groups[-1]
            if not legacy and key == HEADINGS["en"].index("Highlights") and count >= 3:
                raise ValueError("use at most three highlights")
            groups[-1] = (key, count + 1)
        elif not (groups and groups[-1][1] and line.startswith("  ")):
            raise ValueError(f"expected a category and a user-facing bullet: {line}")
    if not groups or not groups[-1][1]:
        raise ValueError("release needs at least one categorized change")
    return groups


def published_sections(path):
    parts = PUBLISHED.split(path.read_text())
    return dict(zip(parts[1::3], parts[2::3])), dict(zip(parts[1::3], parts[3::3]))


def historical_layout(published):
    """Recognize old-only headings and old ordering from the shipped text."""
    if not published.strip().startswith("### "):
        return False
    try:
        check_notes(published)
    except ValueError:
        check_notes(published, legacy=True)
        return True
    return False


def unchanged_legacy_titles(index, version, english, localized, path):
    # A release containing only shared headings can fit both grammars.
    # Preserve free-form titles only for an already published pair of headings.
    def titles(body):
        return [line[4:].strip() for line in body.splitlines() if line.startswith("### ")]

    original = titles(english)
    if not original or not set(original).issubset(LEGACY):
        return False
    translation = index.with_name(path.name)
    if not translation.exists():
        return False
    _, history = published_sections(translation)
    previous = titles(history.get(version, ""))
    return previous != original and previous == titles(localized)


def require_source_versions(english, dates):
    missing = dates.keys() - english.keys()
    if missing:
        raise ValueError(f"release sources are missing published versions: {sorted(missing)}")


def generate(root, dates, output):
    english = sections(root / "CHANGELOG.md")
    require_source_versions(english, dates)
    output.mkdir(parents=True, exist_ok=True)
    sources = {"en": english}
    for path in sorted((root / "changelog").glob("*.md")):
        sources[path.stem] = sections(path)
    for locale, translated in sources.items():
        document = ["# Changelog"]
        for version, original in english.items():
            if version not in dates:
                continue  # Release preparation may already describe a future version.
            date = dates[version]
            heading = f"## [{version}]" + (f" - {date}" if date else "")
            document.extend([heading, translated.get(version) or original])
        (output / f"{locale}.md").write_text("\n\n".join(document) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("version")
    parser.add_argument("--refresh", action="store_true", help="regenerate localized documents after editing a published translation")
    parser.add_argument("--check-file", type=Path, help="verify supplied notes match the release section")
    parser.add_argument("--published-at")
    parser.add_argument("--publish-to", type=Path, help="output directory in the appcast checkout")
    parser.add_argument("--notes-file", type=Path, help="write the release section for GitHub and Sparkle")
    args = parser.parse_args()
    notes = sections(args.root / "CHANGELOG.md")
    if args.version not in notes:
        parser.error(f"missing release notes for {args.version}")
    source_history = args.root / "changelog/published"
    destination = args.publish_to or source_history
    index = destination / "en.md"
    if not index.exists():
        index = source_history / "en.md"
    dates, published = published_sections(index)
    if not dates:
        parser.error(f"no published versions in {index}")
    require_source_versions(notes, dates)
    # Already-shipped prose can be republished without rewriting history.
    if args.version not in dates or notes[args.version].startswith("### "):
        legacy = historical_layout(published.get(args.version, ""))
        layout = check_notes(notes[args.version], legacy=legacy)
        for path in (args.root / "changelog").glob("*.md"):
            localized = sections(path).get(args.version)
            if localized is None:
                continue
            expected = layout
            use_legacy = legacy
            shipped = published.get(args.version, "")
            if (not legacy and shipped.strip() == notes[args.version]
                    and unchanged_legacy_titles(index, args.version, shipped, localized, path)):
                expected = [(None, count) for _, count in layout]
                use_legacy = True
            if check_notes(localized, locale=path.stem, legacy=use_legacy) != expected:
                parser.error(f"{path}: categories or bullet counts differ from English")
    if args.check_file and args.check_file.read_text().strip() != notes[args.version]:
        parser.error(f"{args.check_file} differs from the curated section for {args.version}")
    if args.refresh and args.version not in dates:
        parser.error(f"{args.version} has not been published yet")
    if args.notes_file:
        args.notes_file.write_text(notes[args.version] + "\n")
    if args.published_at:
        timestamp = datetime.datetime.fromisoformat(args.published_at.replace("Z", "+00:00"))
        if timestamp.tzinfo is None:
            parser.error("published_at needs a time zone")
        dates[args.version] = timestamp.astimezone(datetime.timezone.utc).date().isoformat()
    if args.published_at or args.refresh:
        generate(args.root, dates, destination)
