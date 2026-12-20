import Foundation

let version = "0.5.50"
let build = "182"

func matches(_ info: [String: Any], id: String) -> Bool {
    info["CFBundleIdentifier"] as? String == id &&
    info["CFBundleShortVersionString"] as? String == version &&
    info["CFBundleVersion"] as? String == build
}

let bundle = Bundle.main
guard let resources = bundle.resourceURL,
      let app = NSDictionary(contentsOf: resources.appendingPathComponent("Product.plist")) as? [String: Any],
      let helper = CFBundleCopyInfoDictionaryForURL(
        bundle.bundleURL.appendingPathComponent("Contents/MacOS/DuoUpdaterHelper") as CFURL
      ) as? [String: Any],
      matches(app, id: "com.duoupdater.app"),
      matches(helper, id: "com.duoupdater.helper") else { fatalError("Unexpected Release metadata") }
print("CASE release-targets")

var stale = app
stale["CFBundleShortVersionString"] = "0.5.49"
var previous = helper
previous["CFBundleVersion"] = "181"
guard !matches(stale, id: "com.duoupdater.app"),
      !matches(previous, id: "com.duoupdater.helper") else { fatalError("Accepted stale metadata") }
print("CASE reject-stale-version")

let samples = [
    "en": ["Changed", "Fixed", "Security", "less memory", "command-line tools", "app identifier", "daily builds"],
    "de": ["Geändert", "Behoben", "Sicherheit", "weniger Speicher", "Befehlszeilenprogramme", "App-Kennung", "Tägliche"],
    "es": ["Cambiado", "Corregido", "Seguridad", "menos memoria", "línea de comandos", "identificador de la app", "compilaciones diarias"],
    "fr": ["Modifié", "Corrigé", "Sécurité", "moins de mémoire", "ligne de commande", "identifiant de l’app", "versions quotidiennes"],
    "it": ["Modificato", "Corretto", "Sicurezza", "meno memoria", "riga di comando", "identificativo dell’app", "build giornaliere"],
    "ja": ["変更", "修正", "セキュリティ", "メモリ使用量", "コマンドラインツール", "アプリ識別子", "デイリービルド"],
    "pt-BR": ["Alterado", "Corrigido", "Segurança", "menos memória", "linha de comando", "identificador do app", "compilações diárias"],
    "ru": ["Изменено", "Исправлено", "Безопасность", "меньше памяти", "командной строки", "идентификатор приложения", "Ежедневные сборки"],
    "tr": ["Değişenler", "Düzeltilenler", "Güvenlik", "daha az bellek", "komut satırı", "uygulama kimliğini", "günlük"],
    "zh-Hans": ["变更", "修复", "安全性", "内存更少", "命令行工具", "应用标识", "每日构建版"],
    "zh-Hant": ["變更", "修正", "安全性", "記憶體更少", "命令列工具", "應用程式識別碼", "每日建置版本"]
]

func localized(_ notes: String, _ terms: [String]) -> Bool {
    let sections = notes.components(separatedBy: "\n## ").dropFirst().filter {
        $0.prefix(while: { $0 != "\n" }).trimmingCharacters(in: .whitespaces)
            .range(of: "^[0-9][0-9A-Za-z.-]*$", options: .regularExpression) != nil
    }
    guard let latest = sections.first, latest.hasPrefix(version + "\n"),
          sections.dropFirst().first?.hasPrefix("0.5.49\n") == true else { return false }
    let groups = latest.components(separatedBy: "\n### ").dropFirst()
    return groups.count == 3 && latest.contains("Blender") &&
        groups.enumerated().allSatisfy { i, group in
            let bullets = group.split(separator: "\n").filter { $0.hasPrefix("- ") }
            let expected = i == 1 ? [terms[4], terms[6]] : [terms[i + 3]]
            return group.hasPrefix(terms[i] + "\n") && bullets.count == expected.count &&
                zip(bullets, expected).allSatisfy { $0.contains($1) }
        }
}

let english = try String(contentsOf: resources.appendingPathComponent("notes/en.md"), encoding: .utf8)
for (language, terms) in samples {
    let file = resources.appendingPathComponent("notes/\(language).md")
    let notes = try String(contentsOf: file, encoding: .utf8)
    guard localized(notes, terms), localized("\n## [Unreleased]\n\n- Draft\n" + notes, terms),
          language == "en" || !localized(english, terms) else { fatalError("Wrong notes for \(language)") }
}
let german = try String(contentsOf: resources.appendingPathComponent("notes/de.md"), encoding: .utf8)
guard let original = german.split(separator: "\n").first(where: { $0.hasPrefix("- ") && $0.contains("Blender") }),
      let replacement = english.split(separator: "\n").first(where: { $0.hasPrefix("- ") && $0.contains("Blender") }),
      let terms = samples["de"],
      !localized(german.replacingOccurrences(of: String(original), with: String(replacement)), terms)
else { fatalError("Accepted an untranslated Blender entry") }
print("CASE localized-notes")
