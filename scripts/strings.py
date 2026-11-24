#!/usr/bin/env python3
"""Lista os textos em português do código (literais de string vistos pelo usuário).

Uso: scripts/strings.py            → imprime as chaves, uma por linha (JSON)
     scripts/strings.py --check    → falha se alguma não tiver tradução em Resources/en.lproj/Localizable.strings

Regras: ignora comentários, linhas de log (ondoLog/NSLog/print), chaves de UserDefaults, env vars e
caminhos. Literal com interpolação \\( … ) é proibido em texto de interface: use String(format: L("… %@"), x).
"""
import json, re, sys, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "Sources" / "Ondo"
SKIP_LINE = re.compile(r'ondoLog\(|NSLog\(|print\(|static let \w+ = "|environment\[|forKey:|Notification\.Name\(|URL\(string:|fileURLWithPath|DispatchQueue\(label|UTType\(|kCG|\.rawValue|case \w+ = "|appendingPathComponent|appendingPathExtension|hasSuffix|hasPrefix|dateFormat|sysctlbyname|identifier|keyEquivalent: "[a-z,]"')
LITERAL = re.compile(r'"((?:[^"\\]|\\.)*)"')
PT = re.compile(r'[A-Za-zÀ-ÿ]{2,}')

def keys():
    found = {}
    for f in sorted(SRC.glob("*.swift")):
        off = False
        for n, line in enumerate(f.read_text().splitlines(), 1):
            stripped = line.strip()
            if "i18n:off" in line: off = True
            if "i18n:on" in line: off = False; continue
            if off or "i18n-ignore" in line or stripped.startswith("//"): continue
            if SKIP_LINE.search(line): continue
            code = line.split(" // ")[0]  # comentário no fim da linha
            for m in re.finditer(r'L\("((?:[^"\\]|\\.)*)"\)', code):  # dentro de L("…") é sempre chave
                found.setdefault(m.group(1), f"{f.name}:{n}")
            for m in LITERAL.finditer(code):
                s = m.group(1)
                if not PT.search(s): continue
                if re.fullmatch(r'[a-z0-9]+(\.[a-z0-9]+)+', s): continue  # SF Symbols
                if re.fullmatch(r':?[A-Za-z]+', s) and re.search(r'[a-z][A-Z]', s): continue  # identificadores
                if re.fullmatch(r'[a-z][A-Za-z0-9]*', s): continue  # chaves e rawValues
                if s.startswith(("http", "CFBundle")): continue
                found.setdefault(s, f"{f.name}:{n}")
    return found

def translations():
    path = ROOT / "Resources" / "en.lproj" / "Localizable.strings"
    if not path.exists(): return {}
    out = {}
    for m in re.finditer(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', path.read_text(), re.M):
        out[m.group(1)] = m.group(2)
    return out

if __name__ == "__main__":
    k = keys()
    if "--check" not in sys.argv:
        print(json.dumps(k, ensure_ascii=False, indent=1)); sys.exit(0)
    t = translations()
    interp = [f"{v}: {s}" for s, v in k.items() if "\\(" in s]
    missing = [f"{v}: {s}" for s, v in k.items() if s not in t and "\\(" not in s]
    for line in interp: print("interpolação em texto de interface (use String(format: L(...))):", line)
    for line in missing: print("sem tradução:", line)
    print(f"{len(k)} textos, {len(t)} traduções, {len(missing)} sem tradução, {len(interp)} com interpolação")
    sys.exit(1 if missing or interp else 0)
