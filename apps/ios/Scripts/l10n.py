#!/usr/bin/env python3
"""Localisation helper for Shared/Localizable.xcstrings (German = source language).

  python3 Scripts/l10n.py keys            add keys used via L10n.tr and texts from MiniMedKit
                                          (pump alarms, sensor messages, modes)
  python3 Scripts/l10n.py missing [lang]        print keys without translation as JSON (default: en)
  python3 Scripts/l10n.py apply file.json [lang]  merge {"German key": "translation"} into the catalog
  python3 Scripts/l10n.py check                 missing texts and wrong placeholders in all languages

SwiftUI texts are extracted by the compiler (SWIFT_EMIT_LOC_STRINGS) and merged with
`xcrun xcstringstool sync` – see docs/en/translating.md.
"""
import json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Shared/Localizable.xcstrings"
KIT = ROOT.parent.parent / "core/MiniMedKit/Sources/MiniMedKit"


LANGUAGES = ["en", "ru", "es", "it", "nl"]


def placeholders(text):
    """Placeholder types in argument order, so that "%2$@ … %1$d" equals "%d … %@"."""
    found, n = {}, 0
    for pos, kind in re.findall(r"%(?:(\d+)\$)?(lld|[@d%])", text):
        if kind == "%":
            continue
        n += 1
        found[int(pos) if pos else n] = kind
    return [found[k] for k in sorted(found)]


def load():
    return json.loads(CATALOG.read_text())


def save(d):
    # Empty labels (chart values) and pure symbols need no translation.
    for k in ("", "–"):
        if k in d["strings"]:
            d["strings"][k]["shouldTranslate"] = False
    d["strings"] = dict(sorted(d["strings"].items(), key=lambda kv: kv[0].lower()))
    CATALOG.write_text(json.dumps(d, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n")


def unescape(s):
    return s.encode().decode("unicode_escape").encode("latin-1").decode("utf-8") if "\\" in s else s


# Texts passed to L10n.tr through variables (not found by the scan).
EXTRA_KEYS = {"Kein Sensor aktiv"}


def code_keys():
    keys = set(EXTRA_KEYS)
    tr = re.compile(r'L10n\.tr\(\s*"((?:[^"\\]|\\.)*)"')
    for folder in ["OpenMinipump", "Shared", "Widgets", "Watch", "WatchWidgets"]:
        for f in (ROOT / folder).rglob("*.swift"):
            keys.update(unescape(m) for m in tr.findall(f.read_text()))
    # Texts from MiniMedKit that the app passes through L10n.tr(...) at runtime.
    alarms = (KIT / "Alarms/PumpAlarms.swift").read_text()
    keys.update(re.findall(r'title: "([^"]+)"', alarms))
    keys.update(re.findall(r'case \.\w+: "([^"]+)"', alarms))
    detail = (KIT / "Alarms/PumpAlarmDetail.swift").read_text()
    keys.update(re.findall(r'0x[0-9A-Fa-f]+: "([^"]+)"', detail))
    keys.update(re.findall(r'return "([^"]+)"', detail))
    keys.update(re.findall(r'case \.\w+: "([^"]+)"', (KIT / "Insights/PumpBattery.swift").read_text()))
    idd = (KIT / "Protocol/IDDRecords.swift").read_text()
    keys.update(re.findall(r'case (?:0x[0-9A-Fa-f]+|\.\w+): "([^"]+)"', idd))
    return {k for k in keys if k and k != "–"}


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "missing"
    d = load()
    strings = d["strings"]
    lang = sys.argv[-1] if sys.argv[-1] in LANGUAGES else "en"
    if cmd == "keys":
        added = 0
        used = code_keys()
        for k in sorted(used):
            if k not in strings:
                strings[k] = {"extractionState": "manual"}
                added += 1
        # Texts of App Intents, HealthKit prompts and helper functions are not found by the scan.
        # So only remove a text that no longer appears anywhere in the sources.
        folders = [ROOT / "OpenMinipump", ROOT / "Shared", ROOT / "Widgets", ROOT / "Watch", ROOT / "WatchWidgets", KIT]
        source = "".join(f.read_text() for folder in folders for f in folder.rglob("*.swift"))
        removed = [k for k, v in strings.items()
                   if v.get("extractionState") == "manual" and k not in used and f'"{k}"' not in source]
        for k in removed:
            del strings[k]
        save(d)
        print(f"{added} keys added, {len(removed)} unused removed, {len(strings)} total")
    elif cmd == "missing":
        out = {k: "" for k, v in strings.items()
               if v.get("shouldTranslate", True) and lang not in v.get("localizations", {})
               and v.get("extractionState") != "stale"}
        print(json.dumps(out, ensure_ascii=False, indent=1))
    elif cmd == "apply":
        tr = json.loads(pathlib.Path(sys.argv[2]).read_text())
        n = 0
        for k, text in tr.items():
            if not text or k not in strings:
                continue
            strings[k].setdefault("localizations", {})[lang] = {"stringUnit": {"state": "translated", "value": text}}
            n += 1
        save(d)
        print(f"{n} translations applied")
    elif cmd == "check":
        problems = 0
        for k, v in strings.items():
            if not v.get("shouldTranslate", True) or v.get("extractionState") == "stale":
                continue
            for code in LANGUAGES:
                unit = v.get("localizations", {}).get(code, {}).get("stringUnit")
                if not unit:
                    print(f"{code}: missing: {k}")
                elif placeholders(unit["value"]) != placeholders(k):
                    print(f"{code}: placeholders differ: {k} -> {unit['value']}")
                elif re.search(r"%\d+\$", unit["value"]) and re.search(r"%(?:lld|[@d])", unit["value"]):
                    print(f"{code}: numbered and plain placeholders mixed: {unit['value']}")
                else:
                    continue
                problems += 1
        print(f"{problems} problems")
        sys.exit(1 if problems else 0)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
