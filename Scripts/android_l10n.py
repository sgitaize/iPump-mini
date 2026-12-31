#!/usr/bin/env python3
"""Translations of the Android app for all texts it shares with the iOS app.

  python3 Scripts/android_l10n.py          write apps/android/app/src/main/assets/l10n/*.json
  python3 Scripts/android_l10n.py check    fail if a file is out of date or a text is missing

The key is the German text. Translations come from the iOS string catalog; texts that only the
Android app has are in Scripts/android_l10n_extra.json. Texts in res/values*/strings.xml are not
touched, only checked for missing entries and wrong placeholders. Exception: values-de is a copy of
values (German). Without it Android takes the English texts on a German phone that also has English
in its language list.
"""
import json, pathlib, re, sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "apps/android/app/src/main"
KIT = ROOT / "core/MiniMedKitKotlin/src/main/kotlin/de/sgitaize/minimedkit"
CATALOG = ROOT / "apps/ios/Shared/Localizable.xcstrings"
EXTRA = ROOT / "Scripts/android_l10n_extra.json"
OUT = APP / "assets/l10n"
LANGUAGES = ["en", "ru", "es", "it", "nl"]
STRING = r'"((?:[^"\\]|\\.)*)"'


def java(text):
    """Placeholders of the iOS catalog as java.util.Formatter wants them."""
    return re.sub(r"%(\d+\$)?(lld|@)", lambda m: "%" + (m[1] or "") + ("d" if m[2] == "lld" else "s"), text)


def placeholders(text):
    found, n = {}, 0
    for pos, kind in re.findall(r"%(?:(\d+)\$)?([sd%])", text):
        if kind != "%":
            n += 1
            found[int(pos) if pos else n] = kind
    return [found[k] for k in sorted(found)]


def keys():
    found = set()
    for f in APP.rglob("*.kt"):
        source = f.read_text()
        found.update(re.findall(r"\btr\(\s*" + STRING, source))
        found.update(re.findall(r"const val \w+_NOTE =\s*" + STRING, source))
    # Texts from the protocol library that the app passes through L10n.tr(...) at runtime.
    for name in ["PumpAlarms", "PumpAlarmDetail", "PumpBattery", "Records"]:
        for s in re.findall(STRING, re.sub(r"(?m)//.*$|^\s*\*.*$|/\*.*?\*/", "", (KIT / f"{name}.kt").read_text())):
            if re.search(r"[A-ZÄÖÜ][a-zäöüß]|[a-zäöüß] ", s) and "$" not in s:
                found.add(s)
    engine = (APP / "java/de/sgitaize/openminipump/alarms/AlarmEngine.kt").read_text()
    found.update(re.findall(STRING, engine[engine.index("fun sensorText"):engine.index("fun sensorText") + 400]))
    return {k.replace('\\"', '"').replace("\\n", "\n") for k in found if k and "0x%" not in k}


def tables():
    catalog = {java(k): v for k, v in json.loads(CATALOG.read_text())["strings"].items()}
    extra = json.loads(EXTRA.read_text())
    errors, out = [], {}
    wanted = keys() | set(extra)
    for lang in LANGUAGES:
        table = {}
        for k in sorted(wanted):
            t = extra.get(k, {}).get(lang)
            if t is None and k in catalog:
                unit = catalog[k].get("localizations", {}).get(lang, {}).get("stringUnit")
                t = java(unit["value"]) if unit else None
            if t is None:
                errors.append(f"{lang}: missing: {k}")
            elif placeholders(t) != placeholders(k):
                errors.append(f"{lang}: placeholders: {k} -> {t}")
            else:
                table[k] = t
        out[lang] = table
    return out, errors


def resources():
    def load(folder):
        f = APP / f"res/{folder}/strings.xml"
        return {e.get("name"): "".join(e.itertext()) for e in ET.parse(f).getroot() if e.get("translatable") != "false"} if f.exists() else {}
    source, errors = load("values"), []
    for lang in LANGUAGES:
        t = load(f"values-{lang}")
        errors += [f"{lang}: string missing: {k}" for k in source if k not in t]
        errors += [f"{lang}: string unknown: {k}" for k in t if k not in source]
        errors += [f"{lang}: string placeholders: {k}" for k in t if k in source and placeholders(t[k]) != placeholders(source[k])]
    return errors


def german_copy():
    text = (APP / "res/values/strings.xml").read_text()
    text = re.sub(r"<!-- German is the source.*?-->", "<!-- Generated from values/ by Scripts/android_l10n.py, do not edit. -->", text)
    return re.sub(r'(?m)^ *<string name="app_name".*\n', "", text)


def main():
    out, errors = tables()
    errors += resources()
    files = {OUT / f"{lang}.json": json.dumps(table, ensure_ascii=False, indent=1, sort_keys=True) + "\n" for lang, table in out.items()}
    files[APP / "res/values-de/strings.xml"] = german_copy()
    for f, text in files.items():
        if sys.argv[1:] == ["check"]:
            if not f.exists() or f.read_text() != text:
                errors.append(f"{f.relative_to(APP)} is out of date")
        else:
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(text)
    print("\n".join(errors) or f"{len(out['en'])} texts, all languages complete")
    sys.exit(bool(errors))


if __name__ == "__main__":
    main()
