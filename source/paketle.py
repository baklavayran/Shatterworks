# -*- coding: utf-8 -*-
# Shatterworks, copyright (c) 2026 NC. SPDX-License-Identifier: GPL-3.0-only
"""Paylasim paketini hazirlar: paket/Steam/Shatterworks (mod) ve paket/GitHub/Shatterworks.exe (yardimci program).
Yalniz mod:  py -B paketle.py mod
Kullanim: py -B paketle.py <PyInstaller kurulu python.exe> <gecici klasor>"""
import hashlib, os, re, shutil, subprocess, sys

KOK = os.path.dirname(os.path.abspath(__file__))
SURUM = re.search(r'SURUM, YAPAN = "([^"]+)"', open(os.path.join(KOK, "kopma_yardimci.py"), encoding="utf-8").read()).group(1)
MOD = re.search(r'"Shatterworks ([\d.]+) by NC', open(os.path.join(KOK, "eklenti", "script.lua"), encoding="utf-8").read()).group(1)
BASLIK = """-- Shatterworks %s by NC
-- Copyright (c) 2026 NC. License: GNU GPL v3, no warranty.
-- Source code: https://github.com/baklavayran/Shatterworks
-- Needs the free helper program Shatterworks.exe (see the Workshop page).
""" % MOD


def yorumsuz(s):
    """Lua yorumlarini atar; metinlerin icindeki "--" korunur."""
    c, i, n = [], 0, len(s)
    while i < n:
        k = s[i]
        if k in "\"'":
            j = i + 1
            while s[j] != k:
                j += 2 if s[j] == "\\" else 1
            c.append(s[i:j + 1]); i = j + 1
        elif s.startswith("--[[", i):
            i = s.index("]]", i) + 2
        elif s.startswith("--", i):
            i = s.find("\n", i) if "\n" in s[i:] else n
        elif s.startswith("[[", i):
            j = s.index("]]", i) + 2
            c.append(s[i:j]); i = j
        else:
            c.append(k); i += 1
    return "\n".join(x.rstrip() for x in "".join(c).split("\n") if x.strip()) + "\n"


def main(python, gecici):
    steam, github = os.path.join(KOK, "paket", "Steam", "Shatterworks"), os.path.join(KOK, "paket", "GitHub")
    for k in (steam, github, gecici):
        os.makedirs(k, exist_ok=True)
    with open(os.path.join(KOK, "eklenti", "script.lua"), encoding="utf-8") as f:
        lua = BASLIK + yorumsuz(f.read())
    with open(os.path.join(steam, "script.lua"), "w", encoding="utf-8", newline="\n") as f:
        f.write(lua)
    with open(os.path.join(KOK, "eklenti", "playlist.xml"), encoding="utf-8") as f:
        liste = f.read().replace("missions/Kopma_Denemesi", "missions/Shatterworks")
    with open(os.path.join(steam, "playlist.xml"), "w", encoding="utf-8", newline="") as f:
        f.write(liste)
    if not python:                                   # yalniz mod guncellemesi: GitHub'daki .exe aynen kalir
        return print("Mod hazir: %s (program %s aynen kaldi)" % (MOD, SURUM))
    shutil.copyfile(os.path.join(KOK, "gorsel", "kapak.png"), os.path.join(KOK, "paket", "Steam", "Shatterworks_cover.png"))
    shutil.copyfile(os.path.join(KOK, "gorsel", "simge.png"), os.path.join(github, "icon.png"))
    shutil.copyfile(os.path.join(KOK, "kopma_yardimci.py"), os.path.join(gecici, "Shatterworks.py"))
    a, b = (SURUM.split(".") + ["0"])[:2]
    with open(os.path.join(gecici, "surum.txt"), "w", encoding="utf-8") as f:
        f.write("""VSVersionInfo(ffi=FixedFileInfo(filevers=(%s,%s,0,0), prodvers=(%s,%s,0,0), mask=0x3f, flags=0, OS=0x40004, fileType=1, subtype=0, date=(0,0)),
kids=[StringFileInfo([StringTable('040904B0', [StringStruct('CompanyName','NC'), StringStruct('FileDescription','Shatterworks helper for Stormworks'),
StringStruct('FileVersion','%s'), StringStruct('ProductName','Shatterworks'), StringStruct('ProductVersion','%s'),
StringStruct('LegalCopyright','Copyright (c) 2026 NC. License: GNU GPL v3.'), StringStruct('OriginalFilename','Shatterworks.exe')])]),
VarFileInfo([VarStruct('Translation', [1033, 1200])])])""" % (a, b, a, b, SURUM, SURUM))
    subprocess.run([python, "-m", "PyInstaller", "--onefile", "--console", "--noupx", "--clean", "--noconfirm", "--log-level", "WARN", "--optimize", "2",
                    "--name", "Shatterworks", "--version-file", "surum.txt", "--icon", os.path.join(KOK, "gorsel", "Shatterworks.ico"), "--exclude-module", "ssl", "--exclude-module", "tkinter",
                    "--exclude-module", "unittest", "--exclude-module", "pydoc", "--distpath", "cikti", "--workpath", "ara", "--specpath", ".", "Shatterworks.py"],
                   cwd=gecici, check=True)
    exe = os.path.join(github, "Shatterworks.exe")
    shutil.copyfile(os.path.join(gecici, "cikti", "Shatterworks.exe"), exe)
    ozet = hashlib.sha256(open(exe, "rb").read()).hexdigest()
    with open(os.path.join(github, "Shatterworks.exe.sha256.txt"), "w", newline="\n") as f:
        f.write(ozet + "  Shatterworks.exe\n")
    print("Tamam: %s, %.1f MB, sha256 %s" % (SURUM, os.path.getsize(exe) / 1e6, ozet))


if __name__ == "__main__":
    if sys.argv[1:] == ["mod"]:
        main(None, os.path.join(KOK, "paket"))
    else:
        main(sys.argv[1], os.path.abspath(sys.argv[2]))
