# Translating

- **Source language is German:** the German texts in the code are the keys. Translations live in `apps/ios/Shared/Localizable.xcstrings` (app and widgets); system dialogs in `apps/ios/OpenMinipump/InfoPlist.xcstrings`.
- **In-app switch:** Settings › Appearance › Language (System, Deutsch, English, Español, Italiano, Nederlands, Русский). “System” uses the first of the iPhone's preferred languages that the app offers, otherwise English.
  - Technically the app sets `\.locale` at the root (`appPreferences`), so SwiftUI texts follow the choice.
  - Texts built as `String` in code (notifications, status messages, texts from MiniMedKit) go through `L10n.tr("German text", args…)`.
- **SwiftUI rule:** `Text("…")` with a literal is translated, `Text(stringVariable)` is not. For variables use `L10n.tr` or declare the parameter as `LocalizedStringKey`. Numbers and units with `Text(verbatim:)`.

## Adding translations
```sh
cd apps/ios
Scripts/l10n-sync.sh                        # builds and collects all texts into the catalog
python3 Scripts/l10n.py missing en > en.json   # missing translations as JSON (en, es, it, nl, ru)
# fill in en.json
python3 Scripts/l10n.py apply en.json en && rm en.json
python3 Scripts/l10n.py check                  # missing texts and wrong placeholders, all languages
```

## Android
The newer Android pages use the same German keys. `python3 Scripts/android_l10n.py` generates `apps/android/app/src/main/assets/l10n/*.json` from the iPhone catalog plus `Scripts/android_l10n_extra.json` (texts that only exist on Android); `check` lists missing texts. Older texts and system texts are in `apps/android/app/src/main/res/values*/strings.xml` (`values-de` is a generated copy of `values`).

## Adding a language
1. `AppLanguage` in `apps/ios/Shared/Appearance.swift` (case, own name, locale), `CFBundleLocalizations` in `apps/ios/project.yml` (twice), `LANGUAGES` in `Scripts/l10n.py`.
2. Translate `Localizable.xcstrings` (see above) and `InfoPlist.xcstrings`.
3. For another order of the values use numbered placeholders for all of them (`%1$@ … %2$d`).

Spanish, Italian, Dutch and the iPhone part of Russian are machine-made and **not yet checked by native speakers**. Corrections are welcome.
