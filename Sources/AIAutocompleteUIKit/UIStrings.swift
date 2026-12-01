import Foundation

// Text the SDK draws itself, in the 18 languages the web SDK ships
// (`uiStrings.ts`). Keyed the same way: the language's primary subtag, with
// Portuguese read as Brazilian, Norwegian as Bokmål, and Chinese split into
// Simplified and Traditional by script or region. Anything else is English.
//
// The language is the explicit `controller.language` and nothing else, as in
// the web SDK's `uiStringsFor(opts.language)`: with no language set the words
// are English, whatever the device language (which still rides each request as
// `meta.language`).

enum UIStrings {
    /// The header over traditional autocomplete options, by language.
    private static let smartSuggestionByLanguage: [String: String] = [
        "en": "Smart Suggestion",
        "es": "Sugerencia inteligente",
        "fr": "Suggestion intelligente",
        "pt-BR": "Sugestão inteligente",
        "it": "Suggerimento intelligente",
        "tr": "Akıllı öneri",
        "id": "Saran cerdas",
        "pl": "Inteligentna podpowiedź",
        "de": "Intelligenter Vorschlag",
        "nl": "Slimme suggestie",
        "sv": "Smart förslag",
        "nb": "Smart forslag",
        "da": "Intelligent forslag",
        "fi": "Älykäs ehdotus",
        "ja": "スマート候補",
        "ko": "스마트 추천",
        "zh-CN": "智能建议",
        "zh-TW": "智慧建議"
    ]

    /// The time wheel's commit button, by language.
    private static let doneByLanguage: [String: String] = [
        "en": "Done",
        "es": "Listo",
        "fr": "Terminé",
        "pt-BR": "Concluído",
        "it": "Fatto",
        "tr": "Tamam",
        "id": "Selesai",
        "pl": "Gotowe",
        "de": "Fertig",
        "nl": "Klaar",
        "sv": "Klar",
        "nb": "Ferdig",
        "da": "Færdig",
        "fi": "Valmis",
        "ja": "完了",
        "ko": "완료",
        "zh-CN": "完成",
        "zh-TW": "完成"
    ]

    /// The time wheel's accessibility label, by language.
    private static let timeLabelByLanguage: [String: String] = [
        "en": "Time",
        "es": "Hora",
        "fr": "Heure",
        "pt-BR": "Horário",
        "it": "Ora",
        "tr": "Saat",
        "id": "Waktu",
        "pl": "Godzina",
        "de": "Uhrzeit",
        "nl": "Tijd",
        "sv": "Tid",
        "nb": "Tid",
        "da": "Tidspunkt",
        "fi": "Aika",
        "ja": "時刻",
        "ko": "시간",
        "zh-CN": "时间",
        "zh-TW": "時間"
    ]

    /// The location search field's placeholder and accessibility label, by language.
    private static let locationSearchByLanguage: [String: String] = [
        "en": "Search a city or address",
        "es": "Busca una ciudad o dirección",
        "fr": "Rechercher une ville ou une adresse",
        "pt-BR": "Pesquise uma cidade ou endereço",
        "it": "Cerca una città o un indirizzo",
        "tr": "Şehir veya adres arayın",
        "id": "Cari kota atau alamat",
        "pl": "Szukaj miasta lub adresu",
        "de": "Stadt oder Adresse suchen",
        "nl": "Zoek een stad of adres",
        "sv": "Sök efter en stad eller adress",
        "nb": "Søk etter en by eller adresse",
        "da": "Søg efter en by eller adresse",
        "fi": "Hae kaupunkia tai osoitetta",
        "ja": "都市名や住所で検索",
        "ko": "도시 또는 주소 검색",
        "zh-CN": "搜索城市或地址",
        "zh-TW": "搜尋城市或地址"
    ]

    /// The location field's note when a search found nothing, by language.
    private static let locationNoResultsByLanguage: [String: String] = [
        "en": "No places found",
        "es": "No se encontraron lugares",
        "fr": "Aucun lieu trouvé",
        "pt-BR": "Nenhum lugar encontrado",
        "it": "Nessun luogo trovato",
        "tr": "Yer bulunamadı",
        "id": "Tempat tidak ditemukan",
        "pl": "Nie znaleziono miejsc",
        "de": "Keine Orte gefunden",
        "nl": "Geen plaatsen gevonden",
        "sv": "Inga platser hittades",
        "nb": "Fant ingen steder",
        "da": "Ingen steder fundet",
        "fi": "Paikkoja ei löytynyt",
        "ja": "場所が見つかりません",
        "ko": "장소를 찾을 수 없습니다",
        "zh-CN": "未找到地点",
        "zh-TW": "找不到地點"
    ]

    /// The location field's note on what Return does with typed text, by language.
    private static let locationUseTypedByLanguage: [String: String] = [
        "en": "Press Enter to use what you typed",
        "es": "Pulsa Intro para usar lo que escribiste",
        "fr": "Appuyez sur Entrée pour utiliser votre saisie",
        "pt-BR": "Pressione Enter para usar o que você digitou",
        "it": "Premi Invio per usare ciò che hai scritto",
        "tr": "Yazdığınızı kullanmak için Enter'a basın",
        "id": "Tekan Enter untuk memakai yang Anda ketik",
        "pl": "Naciśnij Enter, aby użyć wpisanego tekstu",
        "de": "Drücke Enter, um deine Eingabe zu verwenden",
        "nl": "Druk op Enter om je invoer te gebruiken",
        "sv": "Tryck på Enter för att använda det du skrev",
        "nb": "Trykk Enter for å bruke det du skrev",
        "da": "Tryk på Enter for at bruge det, du skrev",
        "fi": "Paina Enteriä käyttääksesi kirjoittamaasi",
        "ja": "入力した内容を使うには Enter を押してください",
        "ko": "입력한 내용을 사용하려면 Enter를 누르세요",
        "zh-CN": "按 Enter 使用你输入的内容",
        "zh-TW": "按 Enter 使用你輸入的內容"
    ]

    /// The pill bar's skip button title, by language.
    private static let skipByLanguage: [String: String] = [
        "en": "skip",
        "es": "omitir",
        "fr": "passer",
        "pt-BR": "pular",
        "it": "salta",
        "tr": "atla",
        "id": "lewati",
        "pl": "pomiń",
        "de": "überspringen",
        "nl": "overslaan",
        "sv": "hoppa över",
        "nb": "hopp over",
        "da": "spring over",
        "fi": "ohita",
        "ja": "スキップ",
        "ko": "건너뛰기",
        "zh-CN": "跳过",
        "zh-TW": "略過"
    ]

    /// The skip button's VoiceOver label, before the pill it skips, by language.
    private static let skipLabelByLanguage: [String: String] = [
        "en": "Skip",
        "es": "Omitir",
        "fr": "Passer",
        "pt-BR": "Pular",
        "it": "Salta",
        "tr": "Atla",
        "id": "Lewati",
        "pl": "Pomiń",
        "de": "Überspringen",
        "nl": "Overslaan",
        "sv": "Hoppa över",
        "nb": "Hopp over",
        "da": "Spring over",
        "fi": "Ohita",
        "ja": "スキップ",
        "ko": "건너뛰기",
        "zh-CN": "跳过",
        "zh-TW": "略過"
    ]

    /// The built-in submit button's VoiceOver label, by language.
    private static let submitByLanguage: [String: String] = [
        "en": "Submit",
        "es": "Buscar",
        "fr": "Rechercher",
        "pt-BR": "Buscar",
        "it": "Cerca",
        "tr": "Ara",
        "id": "Cari",
        "pl": "Szukaj",
        "de": "Suchen",
        "nl": "Zoeken",
        "sv": "Sök",
        "nb": "Søk",
        "da": "Søg",
        "fi": "Hae",
        "ja": "検索",
        "ko": "검색",
        "zh-CN": "搜索",
        "zh-TW": "搜尋"
    ]

    private static let languageAliases = ["pt": "pt-BR", "no": "nb", "nn": "nb"]

    /// The product strip's section label, by language.
    private static let productsByLanguage: [String: String] = [
        "en": "Best match",
        "es": "Mejor coincidencia",
        "fr": "Meilleure correspondance",
        "pt-BR": "Melhor correspondência",
        "it": "Migliore corrispondenza",
        "tr": "En iyi eşleşme",
        "id": "Paling cocok",
        "pl": "Najlepsze dopasowanie",
        "de": "Beste Treffer",
        "nl": "Beste match",
        "sv": "Bästa matchning",
        "nb": "Beste treff",
        "da": "Bedste match",
        "fi": "Paras vastaavuus",
        "ja": "ベストマッチ",
        "ko": "최적 일치",
        "zh-CN": "最佳匹配",
        "zh-TW": "最佳匹配"
    ]

    /// A sold-out product card's badge, by language.
    private static let soldOutByLanguage: [String: String] = [
        "en": "Sold out",
        "es": "Agotado",
        "fr": "Épuisé",
        "pt-BR": "Esgotado",
        "it": "Esaurito",
        "tr": "Tükendi",
        "id": "Habis",
        "pl": "Wyprzedane",
        "de": "Ausverkauft",
        "nl": "Uitverkocht",
        "sv": "Slutsåld",
        "nb": "Utsolgt",
        "da": "Udsolgt",
        "fi": "Loppuunmyyty",
        "ja": "売り切れ",
        "ko": "품절",
        "zh-CN": "售罄",
        "zh-TW": "售完"
    ]

    /// The product strip's section label for a BCP 47 language tag (`nil`
    /// reads English).
    static func products(language: String? = nil) -> String {
        productsByLanguage[key(for: language)] ?? productsByLanguage["en"] ?? ""
    }

    /// A sold-out card's badge for a BCP 47 language tag (`nil` reads English).
    static func soldOut(language: String? = nil) -> String {
        soldOutByLanguage[key(for: language)] ?? soldOutByLanguage["en"] ?? ""
    }

    /// The traditional autocomplete header for a BCP 47 language tag (`nil`
    /// reads English).
    static func smartSuggestion(language: String? = nil) -> String {
        smartSuggestionByLanguage[key(for: language)] ?? smartSuggestionByLanguage["en"] ?? ""
    }

    /// The time wheel's commit button title for a BCP 47 language tag.
    static func done(language: String? = nil) -> String {
        doneByLanguage[key(for: language)] ?? doneByLanguage["en"] ?? ""
    }

    /// The time wheel's accessibility label for a BCP 47 language tag.
    static func timeLabel(language: String? = nil) -> String {
        timeLabelByLanguage[key(for: language)] ?? timeLabelByLanguage["en"] ?? ""
    }

    /// The location search field's placeholder for a BCP 47 language tag.
    static func locationSearch(language: String? = nil) -> String {
        locationSearchByLanguage[key(for: language)] ?? locationSearchByLanguage["en"] ?? ""
    }

    /// The location field's "nothing found" note for a BCP 47 language tag.
    static func locationNoResults(language: String? = nil) -> String {
        locationNoResultsByLanguage[key(for: language)] ?? locationNoResultsByLanguage["en"] ?? ""
    }

    /// The location field's "Enter uses what you typed" note for a BCP 47
    /// language tag. The web's wording is kept: Return answers the field on a
    /// hardware keyboard, and the software key reads "Done".
    static func locationUseTyped(language: String? = nil) -> String {
        locationUseTypedByLanguage[key(for: language)] ?? locationUseTypedByLanguage["en"] ?? ""
    }

    /// The skip button's title for a BCP 47 language tag.
    static func skip(language: String? = nil) -> String {
        skipByLanguage[key(for: language)] ?? skipByLanguage["en"] ?? ""
    }

    /// The skip button's VoiceOver label: "Skip" alone, or "Skip <pill>".
    static func skipLabel(pill: String?, language: String? = nil) -> String {
        let word = skipLabelByLanguage[key(for: language)] ?? skipLabelByLanguage["en"] ?? ""
        return pill.map { "\(word) \($0)" } ?? word
    }

    /// The built-in submit button's VoiceOver label for a BCP 47 language tag.
    static func submit(language: String? = nil) -> String {
        submitByLanguage[key(for: language)] ?? submitByLanguage["en"] ?? ""
    }

    /// The table key for a language tag, following the web SDK's `uiStringsFor`
    /// (`nil` reads English).
    static func key(for language: String?) -> String {
        guard let language else { return "en" }
        let tags = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let primary = tags.first else { return "en" }
        if primary == "zh" {
            let traditional = tags.dropFirst().contains { ["hant", "tw", "hk", "mo"].contains($0) }
            return traditional ? "zh-TW" : "zh-CN"
        }
        return languageAliases[primary] ?? primary
    }
}
