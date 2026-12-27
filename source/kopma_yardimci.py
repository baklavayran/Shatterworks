# -*- coding: utf-8 -*-
# Shatterworks, copyright (c) 2026 NC. SPDX-License-Identifier: GPL-3.0-only
"""Stormworks Kopma Denemesi - yardimci program.

Oyundaki eklenti carpmayi bildirir; bu program aracin kayitli dosyasini
okuyup kopan bloklari ayri arac dosyalarina boler.

* Yalnizca bu bilgisayardan (127.0.0.1) gelen istekleri kabul eder.
* Senin arac dosyalarini SADECE OKUR. Yazdigi butun dosyalar "_kopma_" ile baslar.
  Bunlar modun kendi "dump" klasorune yazilir ve oyun okuduktan hemen sonra silinir.
"""
import argparse, glob, html, math, os, random, re, socketserver, sys, threading, time
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict, deque
from urllib.parse import parse_qs, unquote, urlsplit

# ---------------------------------------------------------------- AYARLAR
PORT = 8734
ESIK = 4.0            # normal blogun kirilma esigi (m/s hiz degisimi)
YAYILMA = 0.17        # siddetin govdeye yayilmasi (blok / (m/s)); buyurse daha cok blok kopar
EN_COK_PARCA = 20     # bir carpmada olusacak en cok kopan parca
EN_COK_ADA = 26       # gövdeden ayri kalan en cok buyuk bolum
EN_COK_TOPLAM = 40    # ic ice gecenler bolundukten sonra en cok parca
ARALIK = 0.05         # parcalar arasinda birakilan bosluk (metre)
KESIT = 32.0          # govde kesitinin dayanimi; kuculurse govde daha kolay bolunur
EN_COK_KESIT = 18     # bir carpmada en cok govde kesigi
EN_AZ_BOLUM = 0.012   # aracin bu kadarindan hafif bolum kesilmez
EN_COK_KIRINTI = 150  # bir carpmada sacilacak en cok kucuk kirinti (?kopma kirinti ile carpilir)
EN_AZ_EK = 8                    # ayri parca bundan az bloksa kendi basina kirilmaz
EN_COK_BLOK = 25000   # bundan buyuk araclari kabul etme
ONEK = "_kopma_"
EKLENTILER = ("Shatterworks", "Kopma_Denemesi")   # modun missions altindaki klasoru (varsa dump oraya yazilir)
GECICI = "shatterworks_temp"                       # mod Atolye'den geldiyse: data altindaki gecici klasor
SURUM, YAPAN = "1.0", "NC"
SADE = getattr(sys, "frozen", False)               # paylasilan .exe: teknik kayit yerine kisa Ingilizce satirlar
DOSYA_OMRU = 120      # silme istegi gelmese de gecici dosya en cok bu kadar durur (sn)
# Blok adinda gecen kelime -> dayaniklilik carpani (ilk eslesen kullanilir)
DAYANIM = [("window", 0.4), ("light", 0.5), ("wing", 0.7), ("rudder", 0.7),
           ("weight", 2.0), ("seat", 1.6), ("engine", 1.5), ("gearbox", 1.5)]

YANICI = ("engine", "fuel", "fluid_tank", "water_spawner", "battery", "jet", "turbine", "diesel")   # yangin buralarda surer

YONLER = [(1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)]
ETIKET = re.compile(r'<(/?)([\w.]+)((?:[^>"\']|"[^"]*"|\'[^\']*\')*?)(/?)>', re.S)
OZELLIK = re.compile(r'([\w.]+)="([^"]*)"')


def gunluk(*a, **k):
    """Teknik kayit; paylasilan programda yazilmaz."""
    if not SADE:
        print(*a, **k)


def sade_satir(istek, yanit):
    """Paylasilan programin penceresinde gorunen kisa satir (yoksa None)."""
    yol, y = istek.split("?")[0], yanit.split("|")
    if len(y) > 2 and y[1] == "HATA":
        return "Problem: " + y[2]
    if yol in ("/tani", "/ac") and y[1] == "ARAC":
        return "Vehicle ready: %s (%s blocks)" % (y[3], y[4])
    if yol == "/tanig" and y[1] == "GRUP":
        return "Vehicle ready: %s (%s blocks)" % (y[2], y[3])
    if yol == "/vur" and y[1] == "PARCA":
        return "Crash: %s blocks broke off" % y[3]
    return None


def oyun_bul():
    """Oyunun klasoru: Steam'in kendi kayitlarindan, butun kutuphanelerde aranir."""
    kokler = []
    try:
        import winreg
        for kok, yol, ad in ((winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam", "SteamPath"),
                             (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath")):
            try:
                with winreg.OpenKey(kok, yol) as k:
                    kokler.append(winreg.QueryValueEx(k, ad)[0])
            except OSError:
                pass
    except ImportError:
        pass
    for kok in list(kokler):
        try:
            with open(os.path.join(kok, "steamapps", "libraryfolders.vdf"), encoding="utf-8", errors="replace") as f:
                kokler += [y.replace("\\\\", "\\") for y in re.findall(r'"path"\s+"([^"]+)"', f.read())]
        except OSError:
            pass
    for kok in kokler:
        yol = os.path.normpath(os.path.join(kok, "steamapps", "common", "Stormworks"))
        if os.path.isdir(os.path.join(yol, "rom", "data", "definitions")):
            return yol
    return None


def pencere(atolye):
    """Paylasilan program: baslik; tiklayinca donmasin (hizli duzenleme kapali); carpiyla kapaninca da temizlensin."""
    try:
        import ctypes
        k = ctypes.windll.kernel32
        k.SetConsoleTitleW("Shatterworks %s by %s" % (SURUM, YAPAN))
        k.GetStdHandle.restype = ctypes.c_void_p
        giris, kip = ctypes.c_void_p(k.GetStdHandle(-10)), ctypes.c_uint()
        if k.GetConsoleMode(giris, ctypes.byref(kip)):
            k.SetConsoleMode(giris, (kip.value & ~0x40) | 0x80)
        tur = ctypes.WINFUNCTYPE(ctypes.c_int, ctypes.c_uint)

        def kapan(olay):
            if olay in (2, 5, 6):                   # pencere kapandi, oturum kapandi, bilgisayar kapaniyor
                atolye.temizle()
            return 0
        pencere.kapan = tur(kapan)
        k.SetConsoleCtrlHandler(pencere.kapan, 1)
    except (ImportError, AttributeError, OSError):
        pass


def dur(neden):
    print(neden, flush=True)
    if SADE and sys.stdin and sys.stdin.isatty():
        input("Press Enter to close.")
    sys.exit(1)


class Hata(Exception):
    """Oyuncuya gosterilecek anlasilir hata."""


def topla(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def uzaklik(a, b):
    return math.sqrt((a[0]-b[0])**2 + (a[1]-b[1])**2 + (a[2]-b[2])**2)


# ---------------------------------------------------------------- BLOK TANIMLARI
class Tanimlar:
    def __init__(self, klasor):
        self.klasor, self.onbellek = klasor, {}

    def al(self, ad):
        if ad not in self.onbellek:
            self.onbellek[ad] = self._oku(ad)
        return self.onbellek[ad]

    def _oku(self, ad):
        bos = {"hucre": [(0, 0, 0)], "yuz": [((0, 0, 0), n) for n in YONLER],
               "kutle": 1.0, "cocuk": "", "cocuk_yeri": (0, 0, 0), "dugme": False, "kilit": False}
        yol = os.path.join(self.klasor, ad + ".xml")
        if not re.fullmatch(r"[\w.\-]+", ad) or not os.path.isfile(yol):
            return bos          # tanimi olmayan (modlu) blok: tek kup say
        with open(yol, encoding="utf-8", errors="replace") as f:
            ham = re.sub(r'(\s)(\d\d)=', r'\1_\2=', f.read())
        try:
            kok = ET.fromstring(ham)
        except ET.ParseError:
            return bos

        def yer(e):
            return (0, 0, 0) if e is None else tuple(int(float(e.get(k, 0))) for k in "xyz")
        yuzler, hucreler = kok.find("surfaces"), kok.find("voxels")
        return {
            "hucre": [yer(v.find("position")) for v in (hucreler if hucreler is not None else ())] or [(0, 0, 0)],
            "yuz": [(yer(s.find("position")), YONLER[int(s.get("orientation", 0)) % 6])
                    for s in (yuzler if yuzler is not None else ())],
            "kutle": max(0.1, float(kok.get("mass") or 1)),
            "cocuk": kok.get("child_name") or "",
            "dugme": kok.get("type") == "8" and kok.get("button_type") in ("1", "2"),   # ac-kapa dugmesi, anahtar
            "kilit": kok.get("type") == "17",              # aski, konnektor gibi kendiliginden kenetlenen parca
            "cocuk_yeri": yer(kok.find("voxel_location_child")),
        }


# ---------------------------------------------------------------- ARAC MODELI
class Blok:
    __slots__ = ("ham", "ad", "yer", "hucre", "yuz", "kutle", "govde", "saglam", "cocuk", "cocuk_yeri")


class Arac:
    """Arac dosyasi. Her blogun ham metni harfi harfine saklanir."""
    def __init__(self, bas, govdeler, bloklar, baglar, kenarlar):
        self.bas, self.govdeler = bas, govdeler          # govdeler: ham <body ...> etiketleri
        self.bloklar, self.baglar, self.kenarlar = bloklar, baglar, kenarlar
        self.kesit = self.yakit = None
        self.kirilmis = False                            # daha once parca kaybetti mi (havuzu bosalmis olabilir)
        self.temas = None
        self.hucreler = self.takim = None                # ilk gerekince kurulur

    def metin(self):
        p = [self.bas, "<bodies>"]
        sirali = defaultdict(list)
        for b in self.bloklar:
            sirali[b.govde].append(b.ham)
        for g, etiket in enumerate(self.govdeler):
            p += [etiket, "<components>", *sirali[g], "</components></body>"]
        p.append("</bodies>")
        p.append("<logic_node_links>" + "".join(h for h, _, _ in self.baglar) + "</logic_node_links>"
                 if self.baglar else "<logic_node_links/>")
        p.append("</vehicle>")
        return "".join(p)

    def alt(self, secili):
        """Secili blok numaralarindan yeni arac; iki ucu birlikte kalmayan baglar duser."""
        secili = sorted(secili)
        yeni_no = {e: y for y, e in enumerate(secili)}
        kullanilan = sorted({self.bloklar[i].govde for i in secili})
        govde_no = {e: y for y, e in enumerate(kullanilan)}
        bloklar = []
        for i in secili:
            e, y = self.bloklar[i], Blok()
            for s in Blok.__slots__:
                setattr(y, s, getattr(e, s))
            y.govde = govde_no[e.govde]
            bloklar.append(y)
        hucreler = {h for b in bloklar for h in b.hucre}
        baglar = [b for b in self.baglar if b[1] in hucreler and b[2] in hucreler]
        kenarlar = [{yeni_no[k] for k in self.kenarlar[i] if k in yeni_no} for i in secili]
        return Arac(self.bas, [self.govdeler[g] for g in kullanilan], bloklar, baglar, kenarlar)

    def kaza(self, sahip):
        """Butun parcalar tek dosyada: her parca ayri govde(ler). Oyun bunlari
        ayni arac grubunda, birbirinden bagimsiz araclar olarak dogurur."""
        no = max([int(x) for x in re.findall(r'(?:bodies_id|unique_id)="(\d+)"', self.bas + "".join(self.govdeler))] or [0])
        sira = sorted({(sahip[i], b.govde) for i, b in enumerate(self.bloklar)})
        yeni_no = {pg: y for y, pg in enumerate(sira)}
        etiketler = []
        for p, g in sira:
            if p == 0:
                etiketler.append(self.govdeler[g])
            else:
                no += 1
                etiketler.append(re.sub(r'unique_id="\d+"', 'unique_id="%d"' % no, self.govdeler[g]))
        bloklar = []
        for i, e in enumerate(self.bloklar):
            y = Blok()
            for alan in Blok.__slots__:
                setattr(y, alan, getattr(e, alan))
            y.govde = yeni_no[(sahip[i], e.govde)]
            bloklar.append(y)

        uclar = {u for _, a, b in self.baglar for u in (a, b)}
        kimde = defaultdict(set)                    # ayni hucrede birden cok blok olabilir
        for i, e in enumerate(self.bloklar):
            for h in e.hucre:
                if h in uclar:
                    kimde[h].add(sahip[i])
        baglar = [b for b in self.baglar if kimde[b[1]] & kimde[b[2]]]
        return Arac(re.sub(r'bodies_id="\d+"', 'bodies_id="%d"' % no, self.bas), etiketler, bloklar, baglar, None)

    def sinirlar(self):
        h = [c for b in self.bloklar for c in b.hucre]
        return tuple(min(c[k] for c in h) for k in range(3)), tuple(max(c[k] for c in h) for k in range(3))


def yer_oku(metin):
    d = dict(OZELLIK.findall(metin))
    return tuple(int(float(d.get(k, 0))) for k in "xyz")


def arac_oku(metin, tanimlar):
    bas = govde_etiketi = None
    govdeler, bloklar, baglar = [], [], []
    yigin, blok_bas, bag_bas, uclar = [], None, None, {}
    for m in ETIKET.finditer(metin):
        kapanis, ad, oz, tek = m.group(1), m.group(2), m.group(3), m.group(4)
        yol = yigin
        if kapanis:
            if not yigin or yigin[-1] != ad:
                raise Hata("The vehicle file is not in the expected format")
            yigin.pop()
            if ad == "c" and yigin == ["vehicle", "bodies", "body", "components"]:
                bloklar.append((len(govdeler) - 1, metin[blok_bas:m.end()]))
            elif ad == "logic_node_link" and bag_bas is not None:
                baglar.append((metin[bag_bas:m.end()], uclar.get(0, (0, 0, 0)), uclar.get(1, (0, 0, 0))))
                bag_bas = None
            continue
        if ad == "bodies" and yol == ["vehicle"]:
            bas = metin[:m.start()]
        elif ad == "body" and yol == ["vehicle", "bodies"]:
            govdeler.append(m.group(0))
        elif ad == "c" and yol == ["vehicle", "bodies", "body", "components"]:
            blok_bas = m.start()
            if tek:
                bloklar.append((len(govdeler) - 1, m.group(0)))
        elif ad == "logic_node_link" and not tek:
            bag_bas, uclar = m.start(), {}
        elif bag_bas is not None and ad.startswith("voxel_pos_"):
            uclar[int(ad[-1])] = yer_oku(oz)
        if not tek:
            yigin.append(ad)
    if bas is None or yigin or not bloklar:
        raise Hata("The vehicle file is empty or could not be read")
    if len(bloklar) > EN_COK_BLOK:
        raise Hata("the vehicle is too big: %d blocks (limit %d)" % (len(bloklar), EN_COK_BLOK))
    nesneler = [blok_yap(g, h, tanimlar) for g, h in bloklar]
    return Arac(bas, govdeler, nesneler, baglar, kenar_bul(nesneler))


def blok_yap(govde, ham, tanimlar):
    b = Blok()
    b.govde, b.ham = govde, ham
    ilk = ETIKET.match(ham)
    c = dict(OZELLIK.findall(ilk.group(3)))
    b.ad = c.get("d") or "01_block"
    ayna = int(c.get("t", 0))
    r, b.yer, derinlik = (1, 0, 0, 0, 1, 0, 0, 0, 1), (0, 0, 0), 1
    for m in ETIKET.finditer(ham, ilk.end()):       # yalnizca c/o ve c/o/vp
        if m.group(1):
            derinlik -= 1
            continue
        if m.group(2) == "o" and derinlik == 1:
            d = dict(OZELLIK.findall(m.group(3)))
            if "r" in d:
                r = tuple(int(float(x)) for x in d["r"].split(","))
        elif m.group(2) == "vp" and derinlik == 2:
            b.yer = yer_oku(m.group(3))
            break
        if not m.group(4):
            derinlik += 1
    isaret = [-1 if ayna & bit else 1 for bit in (1, 2, 4)]

    def cevir(p):
        q = [p[k] * isaret[k] for k in range(3)]
        return tuple(sum(r[3 * j + i] * q[j] for j in range(3)) for i in range(3))
    t = tanimlar.al(b.ad)
    hucre, yuz = t["hucre"], t["yuz"]
    if b.ad == "microprocessor":                    # boyutu tanimda degil, arac dosyasinda yazar
        m = re.search(r"<microprocessor_definition[^>]*>", ham)
        d = dict(OZELLIK.findall(m.group(0))) if m else {}
        ekler = [(x, 0, z) for x in range(int(d.get("width", 2))) for z in range(int(d.get("length", 2)))]
        hucre = ekler or hucre
        yuz = [(topla(p, e), n) for e in ekler for p, n in yuz if topla(e, n) not in ekler] or yuz
    b.hucre = [topla(b.yer, cevir(h)) for h in hucre]
    b.yuz = [(topla(b.yer, cevir(p)), cevir(n)) for p, n in yuz]
    b.kutle = t["kutle"]
    b.cocuk, b.cocuk_yeri = t["cocuk"], topla(b.yer, cevir(t["cocuk_yeri"]))
    b.saglam = next((k for a, k in DAYANIM if a in b.ad), 1.0)
    return b


def kenar_bul(bloklar):
    """Hangi blok hangisine tutunuyor?"""
    n = len(bloklar)
    kenar = [set() for _ in range(n)]
    dolu = defaultdict(list)
    for i, b in enumerate(bloklar):
        for h in b.hucre:
            dolu[(b.govde, h)].append(i)

    def bagla(i, j):
        if i != j:
            kenar[i].add(j)
            kenar[j].add(i)
    for l in dolu.values():
        for j in l[1:]:
            bagla(l[0], j)
    for i, b in enumerate(bloklar):
        for p, yon in b.yuz:
            for j in dolu.get((b.govde, topla(p, yon)), ()):
                bagla(i, j)
    # Bastan havada duran parcalari kendi govdelerindeki en yakin bloga bagla
    for g in {b.govde for b in bloklar}:
        gruplar = sorted(ada_bul(kenar, [i for i in range(n) if bloklar[i].govde == g]), key=len)
        ana = gruplar.pop()
        for grup in gruplar:
            i, j = min(((i, j) for i in grup[:40] for j in ana), key=lambda c: uzaklik(bloklar[c[0]].yer, bloklar[c[1]].yer))
            bagla(i, j)
    # Mafsal cifti (pivot vb.) iki govdeyi birbirine baglar; deneme surumunde kirilmaz
    for i, b in enumerate(bloklar):
        if b.cocuk:
            es = [j for j, k in enumerate(bloklar) if k.govde != b.govde and k.ad == b.cocuk]
            tam = [j for j in es if bloklar[j].yer in (b.cocuk_yeri, b.yer)]
            for j in tam or [j for j in es if uzaklik(bloklar[j].yer, b.yer) == 1]:      # tam yerinde yoksa bitisigindeki
                bagla(i, j)
                b.saglam = bloklar[j].saglam = 1e9
    adalar = sorted(ada_bul(kenar, range(n)), key=len)          # eslesmeyen govde kalmasin
    while len(adalar) > 1:
        kucuk = adalar.pop(0)
        buyuk = [j for a in adalar for j in a]
        i, j = min(((i, j) for i in kucuk[:40] for j in buyuk),
                   key=lambda c: uzaklik(bloklar[c[0]].yer, bloklar[c[1]].yer))
        bagla(i, j)
        bloklar[i].saglam = bloklar[j].saglam = 1e9
        hedef = next(a for a in adalar if j in a)
        hedef.extend(kucuk)
        adalar.sort(key=len)
    return kenar


def ayri_gruplar(arac, bitisik=True):
    """Birbirine mafsalla da bagli olmayan bolumler: [blok numaralari], dosyadaki govde sirasiyla.
    Oyun bunlarin her birini ayri arac olarak dogurur."""
    ust, yer = list(range(len(arac.govdeler))), defaultdict(list)

    def bul(g):
        while ust[g] != g:
            g = ust[g]
        return g
    for b in arac.bloklar:
        yer[(b.ad, b.yer)].append(b.govde)
    for b in arac.bloklar:
        if not b.cocuk:
            continue
        for adaylar in ([b.cocuk_yeri, b.yer], [topla(b.yer, y) for y in YONLER] if bitisik else []):     # tam yeri, olmazsa bitisigi
            es = {g for y in adaylar for g in yer.get((b.cocuk, y), ()) if g != b.govde}
            for g in es:
                p, q = sorted((bul(b.govde), bul(g)))
                ust[q] = p
            if es:
                break
    gruplar = defaultdict(list)
    for i, b in enumerate(arac.bloklar):
        gruplar[bul(b.govde)].append(i)
    return [gruplar[g] for g in sorted(gruplar)]


def birlestir_gruplar(asil, gruplar, tekler):
    """Birbirine askiyla kilitli bolumler tek arac gibi kirilsin; aralarinda blok bagi kurulmaz.
    (arac, her blogun hangi bolumden geldigi)"""
    govdeler, bloklar, kenarlar, kaynak = [], [], [], []
    for k, tek in enumerate(tekler):
        g0, n0 = len(govdeler), len(bloklar)
        govdeler += tek.govdeler
        for e in tek.bloklar:
            y = Blok()
            for alan in Blok.__slots__:
                setattr(y, alan, getattr(e, alan))
            y.govde += g0
            bloklar.append(y)
        kenarlar += [{j + n0 for j in ks} for ks in tek.kenarlar]
        kaynak += [k] * len(tek.bloklar)
    baglar = asil.alt([i for g in gruplar for i in g]).baglar
    return Arac(asil.bas, govdeler, bloklar, baglar, kenarlar), kaynak


def kilitli_gruplar(arac, gruplar, tanimlar, menzil=4):
    """Ana bolume (en buyuk) aski, konnektor ya da miknatisla dogrudan veya zincirleme tutunan bolumler."""
    yer, komsu = defaultdict(list), defaultdict(set)
    for n, g in enumerate(gruplar):
        for i in g:
            b = arac.bloklar[i]
            if tanimlar.al(b.ad)["kilit"] or "magnet" in b.ad:
                for h in b.hucre:
                    q = tuple(c // 4 for c in h)
                    for x, y, z in ((x, y, z) for x in (-1, 0, 1) for y in (-1, 0, 1) for z in (-1, 0, 1)):
                        for m, e in yer.get((q[0] + x, q[1] + y, q[2] + z), ()):
                            if m != n and max(abs(h[k] - e[k]) for k in range(3)) <= menzil:
                                komsu[n].add(m)
                                komsu[m].add(n)
                    yer[q].append((n, h))
    ana = max(range(len(gruplar)), key=lambda n: len(gruplar[n]))
    bulunan, kuyruk = {ana}, [ana]
    while kuyruk:
        for m in komsu[kuyruk.pop()] - bulunan:
            bulunan.add(m)
            kuyruk.append(m)
    return bulunan


def kilit_ayir(arac, butun, sahip, tanimlar, menzil=3):
    """Ayri parcalara dusen konnektorler dogunca yeniden kenetlenip parcalari cekistirir:
    kucuk parcadakini ayni yeri kaplayan duz bloga cevir. {blok: yeni metin}"""
    kon = [i for i, b in enumerate(arac.bloklar) if tanimlar.al(b.ad)["kilit"]]
    boy, yer, yeni = defaultdict(int), defaultdict(list), {}
    for p in sahip:
        boy[p] += 1
    for i in kon:
        for h in arac.bloklar[i].hucre:
            yer[tuple(c // 4 for c in h)].append((i, h))
    for i in sorted(kon, key=lambda i: (boy[sahip[i]], i)):
        for h in arac.bloklar[i].hucre:
            q = tuple(c // 4 for c in h)
            if i not in yeni and any(
                    sahip[j] != sahip[i] and j not in yeni and max(abs(h[k] - g[k]) for k in range(3)) <= menzil
                    for x in (-1, 0, 1) for y in (-1, 0, 1) for z in (-1, 0, 1)
                    for j, g in yer.get((q[0] + x, q[1] + y, q[2] + z), ())):
                renk = "".join(re.findall(r'\s(?:bc|ac)="[^"]*"', arac.bloklar[i].ham[:400])[:2])
                yeni[i] = "".join('<c><o r="1,0,0,0,1,0,0,0,1"%s sc="6"><vp x="%d" y="%d" z="%d"/></o></c>' % ((renk,) + tuple(c))
                                  for c in arac.bloklar[i].hucre)
    for i, ham in yeni.items():
        butun.bloklar[i].ham = ham
    if yeni:
        giden = {h for i in yeni for h in arac.bloklar[i].hucre}
        butun.baglar = [b for b in butun.baglar if b[1] not in giden and b[2] not in giden]
    return yeni


def ada_bul(kenar, secili):
    kalan, adalar = set(secili), []
    for ilk in secili:
        if ilk not in kalan:
            continue
        kalan.discard(ilk)
        kuyruk, ada = deque([ilk]), []
        while kuyruk:
            i = kuyruk.popleft()
            ada.append(i)
            for j in kenar[i]:
                if j in kalan:
                    kalan.discard(j)
                    kuyruk.append(j)
        adalar.append(ada)
    return adalar


# ---------------------------------------------------------------- GOVDE KESITLERI
def kesitler(arac):
    """Aracin bolunebilecegi yerler. Her eksende blok blok ilerleyip o ana kadarki bagli
    bolumlerin agirligini, kesitte tutan bag sayisini ve agirlik merkezini cikarir.
    Carpmadan bagimsizdir; arac basina bir kez hesaplanir."""
    if arac.kesit is not None:
        return arac.kesit
    B, K = arac.bloklar, arac.kenarlar
    toplam, sonuc = sum(b.kutle for b in B), []
    bag = [min(b.saglam, 1000.0) for b in B]
    for k in range(3):
        for s in (1, -1):
            sira = sorted(range(len(B)), key=lambda i: s * B[i].yer[k])
            ust = [-1] * len(B)                     # -1: henuz eklenmedi
            kutle, kes, an, ilk, adet, buyuk = {}, {}, {}, {}, {}, set()

            def bul(i):
                while ust[i] != i:
                    ust[i] = ust[ust[i]]
                    i = ust[i]
                return i
            n = 0
            while n < len(sira):
                v = s * B[sira[n]].yer[k]
                while n < len(sira) and s * B[sira[n]].yer[k] == v:
                    i = sira[n]
                    n += 1
                    ust[i] = i
                    kutle[i], kes[i], an[i], ilk[i], adet[i] = B[i].kutle, 0.0, B[i].kutle * v, i, 1
                    r = i
                    for j in K[i]:
                        g = min(bag[i], bag[j])
                        if ust[j] < 0:
                            kes[r] += g
                            continue
                        q = bul(j)
                        if q != r:
                            if adet[q] > adet[r]:
                                r, q = q, r
                            ust[q] = r
                            kutle[r] += kutle.pop(q)
                            kes[r] += kes.pop(q)
                            an[r] += an.pop(q)
                            adet[r] += adet.pop(q)
                            a = ilk.pop(q)
                            if s * B[a].yer[k] < s * B[ilk[r]].yer[k]:
                                ilk[r] = a
                            buyuk.discard(q)
                        kes[r] -= g
                    if kutle[r] >= toplam * EN_AZ_BOLUM:
                        buyuk.add(r)
                for r in buyuk:
                    m = kutle[r]
                    if toplam - m >= toplam * EN_AZ_BOLUM and kes[r] > 0:
                        orta = an[r] / m
                        sonuc.append((k, s, v, ilk[r], m, adet[r], kes[r], (v + 0.5 - orta) / 4))
    arac.kesit = sonuc
    return sonuc


def etkin(siddet, esik, guc):
    """guc yalnizca esigi asan kismi buyutur; esikteki hafif sarsinti her gucte hafif kalir."""
    return esik + (siddet - esik) * guc if siddet > esik else siddet


def bolumle(arac, vuruslar, siddet, yon, esik, guc, rast):
    """Her blogun bolum numarasi. Yuk = kesitin otesindeki kutle x yavaslama x kaldirac kolu;
    kesitte onu tutan bag sayisina bolununce en zorlanan yerler bulunur."""
    B, K = arac.bloklar, arac.kenarlar
    bolum = [0] * len(B)
    oran = etkin(siddet, esik, guc) / esik
    if oran < 1.6 or len(B) < 60:
        return bolum
    toplam = sum(b.kutle for b in B)
    boy = math.sqrt(sum(x * x for x in yon)) or 1.0
    yan = [math.sqrt(max(0.0, 1 - (x / boy) ** 2)) for x in yon]      # eksene dik yavaslama: egilme
    merkez = [sum(v[k] for v in vuruslar) / len(vuruslar) for k in range(3)]
    oynama, adaylar = {}, []
    for k, s, v, ilk, m, adet, kes, kol in kesitler(arac):
        icinde = s * merkez[k] <= v                 # carpan uc bu yanda: yuku karsi taraf bindirir
        yuk = toplam - m if icinde else m
        uzak = abs(s * merkez[k] - v) / 4
        oy = oynama.setdefault((k, s * v // 4), rast.uniform(0.75, 1.3))
        puan = oran * yuk * (0.5 + min(kol, 8.0) / 2 * yan[k]) / kes * oy * (0.5 if k == 1 else 1.0) / (1 + uzak / 25)
        if puan >= KESIT:
            adaylar.append((puan, k, s, v, ilk))
    boyut = min(1.6, max(0.7, (len(B) / 800) ** (1 / 3)))
    istenen = min(EN_COK_KESIT, max(1, int((oran - 1) * 1.5 * boyut + 0.5)))
    agirlik, kesik, secilen = {0: toplam}, 0, []
    for _ in range(istenen * 3):
        # Her kesikten sonra yuk yeniden dagilir: siradaki, kalan bolumlerin en zorlanani
        # (yakininda kesik olan yer elenir: ayni yeri dilim dilim kesme)
        adaylar = [a for a in adaylar if a[0] * agirlik[bolum[a[4]]] / toplam >= KESIT and not any(
            a[1] == k2 and abs(a[2] * a[3] - yer2) < 5 and b2 == bolum[a[4]] for k2, yer2, b2 in secilen)]
        if kesik >= istenen or not adaylar:
            break
        en = max(adaylar, key=lambda a: a[0] * agirlik[bolum[a[4]]])
        puan, k, s, v, ilk = en
        adaylar.remove(en)
        l, o = [e for e in range(3) if e != k]
        yuz = [B[i].yer for i in range(len(B)) if v - 1 <= s * B[i].yer[k] <= v and bolum[i] == bolum[ilk]]
        ol, oo = (sum(y[e] for y in yuz) / max(1, len(yuz)) for e in (l, o))
        el, eo = (rast.uniform(0.1, 0.35) * rast.choice((-1, 1)) for _ in range(2))    # egik kirilma yuzeyi

        def bu_yanda(i):
            y = B[i].yer
            return s * y[k] + el * (y[l] - ol) + eo * (y[o] - oo) <= v + 0.5
        if not bu_yanda(ilk):
            continue
        ana = bolum[ilk]
        kume, kuyruk = {ilk}, deque([ilk])
        while kuyruk:
            for j in K[kuyruk.popleft()]:
                if j not in kume and bolum[j] == ana and bu_yanda(j):
                    kume.add(j)
                    kuyruk.append(j)
        m = sum(B[i].kutle for i in kume)
        if min(m, agirlik[ana] - m) < toplam * EN_AZ_BOLUM:
            continue
        kesik += 1
        for i in kume:
            bolum[i] = kesik
        agirlik[kesik], agirlik[ana] = m, agirlik[ana] - m
        secilen += [(k, s * v, ana), (k, s * v, kesik)]
    return bolum


# ---------------------------------------------------------------- YAKIT VE YANGIN
# Oyunun sivi numaralari -> tutusma egilimi. Listede olmayan sivi (su, hava, azot...) yanmaz.
YANAR_SIVI = {1: 0.75, 2: 1.0, 5: 0.5, 12: 1.2}     # dizel, jet yakiti, ham petrol, hidrojen


def havuz_bul(arac, i):
    """Sivi dolduran parcanin (Fluid Spawner) ucunun baktigi, bloklarla cevrili bosluk ve kapali mi.
    Parca iki hucredir: yer'deki duvarda durur, digeri havuzun icine uzanir."""
    b, dolu = arac.bloklar[i], arac.hucreler
    alt, ust = arac.sinirlar()
    havuz, kapali = {h for h in b.hucre if h != b.yer}, True
    for uc in sorted(havuz):
        for d in YONLER:                            # uc borularla bolunmus bosluklara da degebilir
            bas = topla(uc, d)
            if bas in dolu or bas in havuz:
                continue
            kume, kuyruk, acik, sira = {bas}, deque([bas]), False, [bas]
            while kuyruk and not acik:
                h = kuyruk.popleft()
                acik = any(h[k] < alt[k] or h[k] > ust[k] for k in range(3))
                for y in YONLER:
                    q = topla(h, y)
                    if q not in kume and q not in dolu:
                        kume.add(q)
                        kuyruk.append(q)
                        sira.append(q)
            if acik:                                # tam kapali gorunmuyor: yalnizca doldurucunun yakini
                kume = {h for h in sira[:60] if uzaklik(h, uc) <= 5}
                kapali = False
            havuz |= kume
    return havuz, kapali


def yakitlar(arac):
    """Yanabilecek kaynaklar: hazir tanklar, bloklarla yapilmis havuzlar, bataryalar, kati yakit.
    Her biri: tur, sivi, uyeler (blok no), cevre (duvar bloklari), hacim (hucre), dolu (dosyadaki doluluk)."""
    if arac.yakit is not None:
        return arac.yakit
    if arac.hucreler is None:
        bitisik(arac, [0] * len(arac.bloklar))
    L, gorulen = [], set()
    for i, b in enumerate(arac.bloklar):
        oz = dict(OZELLIK.findall(b.ham[:b.ham.find("<vp") if "<vp" in b.ham else 1500]))
        if b.ad.startswith("fluid_tank_") or b.ad == "water_spawner":
            sivi, dolu = int(oz.get("fluid_type", 1)), float(oz.get("fluid_fill", 1))
            if b.ad == "water_spawner":
                bosluk, kapali = havuz_bul(arac, i)
                if arac.kirilmis and not kapali:
                    dolu *= 0.4                     # delinmis havuzun cogu akmistir
                if not bosluk or min(bosluk) in gorulen:
                    continue
                gorulen.add(min(bosluk))
                duvar = {arac.hucreler[q] for h in bosluk for y in YONLER for q in [topla(h, y)] if q in arac.hucreler}
                L.append({"tur": "havuz", "sivi": sivi, "uyeler": [i], "cevre": duvar | {i}, "hacim": len(bosluk), "dolu": dolu})
            else:
                L.append({"tur": "tank", "sivi": sivi, "uyeler": [i], "cevre": {i}, "hacim": len(b.hucre), "dolu": dolu})
        elif b.ad.startswith("battery_"):
            L.append({"tur": "batarya", "sivi": -1, "uyeler": [i], "cevre": {i}, "hacim": len(b.hucre), "dolu": float(oz.get("spawn_charge", 1))})
        elif b.ad.startswith("rocket_fuel") or b.ad.startswith("solid_rocket"):
            L.append({"tur": "kati", "sivi": -2, "uyeler": [i], "cevre": {i}, "hacim": len(b.hucre), "dolu": 1.0})
    # Yan yana ayni tur kaynaklar tek kaynak sayilir (yoksa 25 batarya 25 kez sans denerdi)
    birlesik = []
    for a in L:
        y = arac.bloklar[a["uyeler"][0]].yer
        es = None if a["tur"] == "havuz" else next((e for e in birlesik if e["tur"] == a["tur"] and e["sivi"] == a["sivi"] and any(
            uzaklik(arac.bloklar[j].yer, y) <= 4 for j in e["uyeler"])), None)
        if es is None:
            birlesik.append(a)
        else:
            es["dolu"] = (es["dolu"] * es["hacim"] + a["dolu"] * a["hacim"]) / (es["hacim"] + a["hacim"])
            es["uyeler"] += a["uyeler"]
            es["cevre"] |= a["cevre"]
            es["hacim"] += a["hacim"]
    arac.yakit = birlesik
    return birlesik


def dugme_kur(ham, acik):
    """Dugmenin dogdugu andaki durumu (carpmadan onceki haliyle ayni olsun)."""
    def yaz(m):
        ic = re.sub(r'\s+default_state="[^"]*"', "", m.group(1))
        return "<o" + ic + (' default_state="true"' if acik else "") + m.group(2)
    return re.sub(r'<o\b([^>]*?)(/?>)', yaz, ham, count=1)


SALTER = "electric_curcuit_breaker"
MARS = re.compile(r"start|mar[s\u015f]|igni", re.I)


def salter_durumu(arac, q, olay_var):
    """Elektrik salterlerinin su anki durumu: {blok no: acik mi}. Oyun bunu dogrudan vermiyor.
    Once saltere basma olaylari, yoksa akunun son saniyelerde calisip calismadigi belirler."""
    basilan = dict((unquote(a), int(n)) for a, _, n in (v.rpartition(":") for v in q.get("salter", "").split("_")) if a and n.isdigit())
    akim, kullanan, sonuc = q.get("akim", ""), q.get("kul") == "1", {}
    tek = sum(b.ad == SALTER for b in arac.bloklar) == 1    # akim varsa ancak ondan geciyordur
    for i, b in enumerate(arac.bloklar):
        if b.ad != SALTER:
            continue
        oz = dict(OZELLIK.findall(re.search(r"<o\b[^>]*>", b.ham).group(0)))
        ad, ilk = html.unescape(oz.get("custom_name", "")), oz.get("default_state") == "true"
        if ad and ad in basilan:
            olay_var = True
            sonuc[i] = ilk ^ (basilan[ad] % 2 == 1)
        elif olay_var and ad and not (tek and akim == "1"):     # oyun basislari bildiriyor, buna basilmamis
            sonuc[i] = ilk
        elif MARS.search(ad):
            sonuc[i] = ilk
        elif akim in ("0", "1"):
            sonuc[i] = akim == "1"
        else:                                       # henuz olculemedi
            sonuc[i] = ilk if arac.kirilmis else ilk or kullanan
    return sonuc, olay_var


def hazirla(arac):
    """Carpma aninda beklenmesin diye arac basina bir kez yapilan butun hesaplar."""
    bitisik(arac, [0] * len(arac.bloklar))
    if arac.takim is None:
        arac.takim = takimlar(arac)
    yakitlar(arac)
    kesitler(arac)


def tutusmalar(arac, vuruslar, siddet, esik, sahip):
    """Carpmada yanabilecek kaynaklar: tutusma egilimi (0-1) ve yanginin cikacagi yerler.
    Egilim = carpmanin sertligi x kaynagin gordugu zarar x yakitin turu. Doluluk oyunda bakilir."""
    sertlik = min(1.0, max(0.0, (siddet / esik - 2) / 5))
    if sertlik <= 0:
        return []
    menzil, L = 2 + siddet * 0.5, []
    for y in yakitlar(arac):
        tur = {"batarya": 0.8, "kati": 1.2}.get(y["tur"], YANAR_SIVI.get(y["sivi"], 0))
        if tur <= 0:
            continue
        yakin = {i: min(uzaklik(h, v) for h in arac.bloklar[i].hucre for v in vuruslar) for i in y["cevre"]}
        ezik = max(0.0, 1 - min(yakin.values()) / menzil)
        if y["tur"] == "havuz":                     # duvari birden cok parcaya dagildiysa yirtilmistir
            say = defaultdict(int)
            for i in y["cevre"]:
                say[sahip[i]] += 1
            yirtik = min(1.0, (1 - max(say.values()) / len(y["cevre"])) * 5)
        else:                                       # kendi bolunmez: baglandigi bloklardan ne kadari koptu
            es = [(i, j) for i in y["cevre"] for j in arac.kenarlar[i] if j not in y["cevre"]]
            yirtik = 0.6 * sum(sahip[i] != sahip[j] for i, j in es) / max(1, len(es))
        zarar = max(ezik, yirtik)
        if zarar < 0.1:
            continue
        # Yangin yerleri: once carpilan, sonra yirtilan duvarlar; birbirinden en az 1 m uzak
        def sira(i):
            return yakin[i] - (menzil if any(sahip[j] != sahip[i] for j in arac.kenarlar[i]) else 0)
        noktalar = []
        for i in sorted(y["cevre"], key=lambda i: (sira(i), i)):
            if all(uzaklik(arac.bloklar[i].yer, arac.bloklar[j].yer) >= 4 for j in noktalar):
                noktalar.append(i)
                if len(noktalar) == 4:
                    break
        L.append((min(1.0, sertlik * zarar * tur * 1.3), y, noktalar))
    return sorted(L, key=lambda t: -t[0])[:8]


def tutusma_satiri(arac, egilim, y, noktalar, sahip):
    bakis = [h for i in y["uyeler"] for h in arac.bloklar[i].hucre[:2 if y["tur"] == "havuz" else 1]][:10]
    return "Y;%s;%d;%.3f;%.3f;%.1f;%s;%s" % (
        y["tur"], y["sivi"], egilim, y["dolu"], y["hacim"] * 15.6, "_".join("%d,%d,%d" % h for h in bakis),
        "_".join("%d,%d,%d,%d" % ((sahip[i] + 1,) + tuple(arac.bloklar[i].yer)) for i in noktalar))


# ---------------------------------------------------------------- KIRILMA
def on_taraf(arac, yon):
    """Carpma yeri bilinmiyorsa: hareket yonunde en onde duran hucreler."""
    boy = math.sqrt(sum(x * x for x in yon)) or 1.0
    yon = [x / boy for x in yon]
    puan = [(sum(h[k] * yon[k] for k in range(3)), h) for b in arac.bloklar for h in b.hucre]
    en = max(p for p, _ in puan)
    onde = sorted(h for p, h in puan if p >= en - 0.6)
    return onde[::max(1, len(onde) // 12)][:12]


def kir(arac, vuruslar, siddet, esik=ESIK, tohum=1, guc=1.0, yon=(0, -1, 0)):
    """(ana_parca, [kopan_parcalar]) blok numaralari olarak; kirilma yoksa None.
    Hicbir blok kaybolmaz, ortadan bolunmez: her numara tam bir parcada yer alir."""
    if siddet < esik * 0.4 or not vuruslar:
        return None
    buyukluk = min(1.5, max(1.0, (len(arac.bloklar) / 800) ** (1 / 3)))
    guclu = etkin(siddet, esik, guc)
    menzil = 1.0 + guclu * YAYILMA * buyukluk
    kirik = set()
    alt = [min(v[k] for v in vuruslar) - menzil for k in range(3)]
    ust = [max(v[k] for v in vuruslar) + menzil for k in range(3)]
    for i, b in enumerate(arac.bloklar):
        yakin = [h for h in b.hucre if alt[0] <= h[0] <= ust[0] and alt[1] <= h[1] <= ust[1] and alt[2] <= h[2] <= ust[2]]
        if not yakin:
            continue
        d = min(uzaklik(h, v) for h in yakin for v in vuruslar)
        if d < menzil and siddet * (1 - d / menzil) > esik * b.saglam:
            kirik.add(i)
    bolum = bolumle(arac, vuruslar, siddet, yon, esik, guc, random.Random(tohum * 7 + 3))
    if not kirik and not any(bolum):
        return None
    gruplar = defaultdict(list)
    for i, b in enumerate(bolum):
        if i not in kirik:
            gruplar[b].append(i)
    adalar = [a for g in gruplar.values() for a in ada_bul(arac.kenarlar, g)]
    parcalar = obekle(arac, sorted(kirik), 3 + int(guclu / 2), random.Random(tohum)) if kirik else []

    def agirlik(p):
        kutle = sum(arac.bloklar[i].kutle for i in p)
        return kutle * (3 if any("seat" in arac.bloklar[i].ad for i in p) else 1)
    if not adalar:                                  # her sey dagildi
        adalar = [max(parcalar, key=agirlik)]
        parcalar.remove(adalar[0])
    adalar.sort(key=agirlik, reverse=True)
    ana, diger = adalar[0], adalar[1:]
    parcalar += diger[:EN_COK_ADA]
    for kucuk in diger[EN_COK_ADA:]:                # fazlalari en yakin parcaya kat
        y = arac.bloklar[kucuk[0]].yer
        min(parcalar, key=lambda p: min(uzaklik(arac.bloklar[i].yer, y) for i in p)).extend(kucuk)
    return (ana, parcalar) if parcalar else None


def obekle(arac, kirik, istenen, rast):
    adet = min(EN_COK_PARCA, istenen, len(kirik))
    tohumlar = [rast.choice(kirik)]
    while len(tohumlar) < adet:
        aday = max(kirik, key=lambda i: min(uzaklik(arac.bloklar[i].yer, arac.bloklar[t].yer) for t in tohumlar))
        if aday in tohumlar:
            break
        tohumlar.append(aday)
    sahip = {t: k for k, t in enumerate(tohumlar)}
    kume, kuyruk = set(kirik), deque(tohumlar)
    while kuyruk:                                   # tohumlardan komsu komsu yayil
        i = kuyruk.popleft()
        for j in sorted(arac.kenarlar[i]):
            if j in kume and j not in sahip:
                sahip[j] = sahip[i]
                kuyruk.append(j)
    for i in kirik:                                 # hicbirine degmeyen: en yakinina
        if i not in sahip:
            sahip[i] = min(range(len(tohumlar)), key=lambda k: uzaklik(arac.bloklar[i].yer, arac.bloklar[tohumlar[k]].yer))
    gruplar = defaultdict(list)
    for i in kirik:
        gruplar[sahip[i]].append(i)
    return list(gruplar.values())


# ---------------------------------------------------------------- PARCALARI AYIRMA
def bitisik(arac, sahip):
    """{(p, q): {yon: p'nin o yonde q'ya degen bloklari}}, p < q. Ana parca 0'dir."""
    if arac.hucreler is None:
        arac.hucreler = {h: i for i, b in enumerate(arac.bloklar) for h in b.hucre}
    if arac.temas is None:                          # blok komsuluklari degismez: bir kez cikar
        yer, t = arac.hucreler, {}
        for i, b in enumerate(arac.bloklar):
            for h in b.hucre:
                for n, d in enumerate(YONLER):
                    j = yer.get((h[0] + d[0], h[1] + d[1], h[2] + d[2]))
                    if j is not None and j != i:
                        t[(i, n, j)] = None
        arac.temas = list(t)
    c = {}
    for i, n, j in [t for t in arac.temas if sahip[t[0]] != sahip[t[2]]]:
        p, q = sahip[i], sahip[j]
        if p == 0:
            continue
        if p < q:
            c.setdefault((p, q), {}).setdefault(n, set()).add(i)
        elif q == 0:                    # ana parca taranmadigi icin ters yonden ekle
            c.setdefault((q, p), {}).setdefault(n ^ 1, set()).add(j)
    return c


def sikisik(yonler):
    """Bir parca digerinin iki yanindan tuttugu eksen (0,1,2) ya da None."""
    return next((k for k in range(3) if 2 * k in yonler and 2 * k + 1 in yonler), None)


def takimlar(arac):
    """Ayrilmamasi gereken bloklar: ayni hucreyi paylasanlar ve mafsal ciftleri."""
    ust = list(range(len(arac.bloklar)))

    def bul(i):
        while ust[i] != i:
            ust[i] = ust[ust[i]]
            i = ust[i]
        return i
    ilk = {}
    for i, b in enumerate(arac.bloklar):
        for h in b.hucre:
            ust[bul(i)] = bul(ilk.setdefault((b.govde, h), i))
        for j in arac.kenarlar[i]:
            if arac.bloklar[j].govde != b.govde:
                ust[bul(i)] = bul(j)
    return [bul(i) for i in ust]


def cikis_yonu(arac, uyeler, sahip, yon):
    """Yuvasina sikismis parcanin disari cikabilecegi bos yon (tercihen carpmanin tersine)."""
    ben, yer = sahip[uyeler[0]], arac.hucreler
    hucreler = [h for i in uyeler for h in arac.bloklar[i].hucre]
    for d in sorted(YONLER, key=lambda d: sum(a * b for a, b in zip(d, yon))):
        if all(sahip[yer.get((x + d[0] * m, y + d[1] * m, z + d[2] * m), uyeler[0])] == ben
               for x, y, z in hucreler for m in (1, 2)):
            return d
    return None


def coz(arac, ana, parcalar, yon=(0, -1, 0)):
    """Dis gibi ic ice gecen parcalari boler, yuvasindan cikarir ya da birlestirir.
    Hicbir blok kaybolmaz. (ana, parcalar, sahip, {parca: cikis yonu})"""
    n, cikan, ilk_tur = len(arac.bloklar), {}, [True]
    if arac.takim is None:
        arac.takim = takimlar(arac)
    takim = arac.takim
    sahip = [0] * n
    for k, p in enumerate(parcalar, 1):
        for i in p:
            sahip[i] = k

    def duzenle():
        """Takimlari birlestir, kopuk bolumleri ayri parca say, kirintilari komsusuna ver."""
        lider = {}
        for i, t in enumerate(takim):
            lider[t] = min(lider.get(t, sahip[i]), sahip[i])
        uye = defaultdict(list)
        for i, t in enumerate(takim):
            sahip[i] = lider[t]
            uye[sahip[i]].append(i)
        govde = uye.pop(0, [])
        liste = []
        if ilk_tur[0]:                              # sonraki turlarda govde yalnizca buyur
            liste = sorted(ada_bul(arac.kenarlar, govde), key=len)[:-1]
            ilk_tur[0] = False
        for k in sorted(uye):
            liste += ada_bul(arac.kenarlar, uye[k])
        for k, p in enumerate(liste, 1):
            for i in p:
                sahip[i] = k
        liste.sort(key=len)
        while len(liste) > EN_COK_TOPLAM:
            p = next((p for p in liste if any(sahip[j] != sahip[p[0]] for i in p for j in arac.kenarlar[i])), None)
            if p is None:                           # hicbir seye tutunmayan (ayri) parcalar oldugu gibi kalir
                break
            liste.remove(p)
            birlestir(p, liste)
            liste.sort(key=len)
        for i in range(n):
            sahip[i] = 0
        for k, p in enumerate(liste, 1):
            for i in p:
                sahip[i] = k
        return liste

    def birlestir(p, liste, hedef=None):
        ben = sahip[p[0]]
        if hedef is None:
            komsu = {sahip[j] for i in p for j in arac.kenarlar[i]} - {ben}
            hedef = max(komsu, key=lambda k: (k != 0, k), default=0)
        for i in p:
            sahip[i] = hedef
        for q in liste:
            if hedef and sahip[q[0]] == hedef:
                q.extend(p)
                return

    toplam = sum(b.kutle for b in arac.bloklar)

    def buyuk(p):                                   # govde bolumu: ne bolunur ne geri yapistirilir
        return p == 0 or sum(arac.bloklar[i].kutle for i in liste[p - 1]) >= toplam * EN_AZ_BOLUM
    liste = duzenle()
    for tur in range(80):
        for (p, q), yonler in sorted(bitisik(arac, sahip).items()):
            k = sikisik(yonler)
            if k is None or any(x and frozenset(liste[x - 1]) in cikan for x in (p, q)):
                continue
            if buyuk(p) and buyuk(q):
                continue                            # uzaklastir() bunlari kirilma yonunde ayirir
            kucuk, diger = (q, p) if p == 0 or len(liste[q - 1]) <= len(liste[p - 1]) else (p, q)
            uyeler = liste[kucuk - 1]
            boy = {}
            for i in uyeler:                        # takimlar bolunmeden, sikismanin ortasindan
                boy[takim[i]] = max(boy.get(takim[i], -1e9), arac.bloklar[i].yer[k])
            sira = sorted(set(boy.values()))
            if len(sira) < 2 or len(liste) >= EN_COK_TOPLAM or len(uyeler) < 4 or tur > 50:
                d = cikis_yonu(arac, uyeler, sahip, yon)
                if d is not None:                   # bolunemiyor: yuvasindan ciksin
                    cikan[frozenset(uyeler)] = d
                    break
                for i in uyeler:                    # cikamiyor da: tutundugu parcada kalsin
                    sahip[i] = diger
            else:
                uc = [arac.bloklar[i].yer[k] for y in (2 * k, 2 * k + 1) for i in (min(yonler[y]), max(yonler[y]))]
                orta = min(max(sum(uc) / 4, sira[0]), sira[-1] - 0.5)
                for i in uyeler:
                    if boy[takim[i]] > orta:
                        sahip[i] = len(liste) + 1
            liste = duzenle()
            break
        else:
            break
    ilk_tur[0] = True
    liste = duzenle()
    return ([i for i in range(n) if sahip[i] == 0], liste, sahip,
            {k: cikan[frozenset(p)] for k, p in enumerate(liste, 1) if frozenset(p) in cikan})


def uzaklastir(arac, sahip):
    """Buyuk govde bolumlerini kirilma yonunde birbirinden ayirir (tam blok birimi).
    Onunde duran parcalari da birlikte goturur; ana parcaya ya da yolu kapaliya girmez."""
    adet = max(sahip) + 1
    ofs, kutle, orta, hucre = [(0, 0, 0)] * adet, [0.0] * adet, [[0.0] * 3 for _ in range(adet)], [[] for _ in range(adet)]
    for i, p in enumerate(sahip):
        b = arac.bloklar[i]
        kutle[p] += b.kutle
        hucre[p].extend(b.hucre)
        for k in range(3):
            orta[p][k] += b.kutle * b.yer[k]
    toplam = sum(kutle)
    orta = [[v / max(m, 1e-9) for v in o] for o, m in zip(orta, kutle)]
    bolumler = sorted((p for p in range(1, adet) if kutle[p] >= toplam * EN_AZ_BOLUM), key=lambda p: kutle[p])
    if not bolumler:
        return ofs
    komsu = bitisik(arac, sahip)
    hucre = [list(dict.fromkeys(h)) for h in hucre]
    yer, ortak = {}, {}                             # hucre -> parca; ortak: birden cok parcanin paylastiklari

    def koy(e):
        o = ofs[e]
        for h in hucre[e]:
            c = (h[0] + o[0], h[1] + o[1], h[2] + o[2])
            r = yer.setdefault(c, e)
            if r != e:
                ortak.setdefault(c, {r}).add(e)
                yer[c] = min(r, e)

    def kaldir(e):
        o = ofs[e]
        for h in hucre[e]:
            c = (h[0] + o[0], h[1] + o[1], h[2] + o[2])
            if c in ortak:
                ortak[c].discard(e)
                yer[c] = min(ortak[c])
                if len(ortak[c]) == 1:
                    del ortak[c]
            else:
                del yer[c]
    for e in range(adet):
        koy(e)
    for p in bolumler:
        esler = [q for c in komsu for q in c if p in c and q != p and (q == 0 or q in bolumler)]
        if not esler:
            continue
        q = max(esler, key=lambda e: kutle[e])
        fark = [orta[p][k] - orta[q][k] for k in range(3)]
        for d in sorted((d for d in YONLER if d != (0, -1, 0)), key=lambda d: -sum(a * b for a, b in zip(d, fark)))[:3]:
            if sum(a * b for a, b in zip(d, fark)) <= 0:
                break
            grup, sonuc = {p}, None
            for m in range(1, 4):
                while True:                         # yoldaki parcalar da birlikte kaysin
                    engel = set()
                    for e in grup:
                        o = ofs[e]
                        for h in hucre[e]:
                            c = (h[0] + o[0] + d[0] * m, h[1] + o[1] + d[1] * m, h[2] + o[2] + d[2] * m)
                            r = yer.get(c)
                            if r is not None and r not in grup:
                                engel.add(r)
                            elif r is not None and c in ortak:
                                engel |= ortak[c] - grup
                    if not engel or 0 in engel or q in engel:
                        break
                    grup |= engel
                if engel:
                    break
                sonuc = m, set(grup)                # sonraki deneme yarida kalirsa bu gecerli
                yanlar = {}                         # iki yandan tutan kaldi mi?
                for h in hucre[p]:
                    c = tuple(h[k] + ofs[p][k] + d[k] * m for k in range(3))
                    for n, y in enumerate(YONLER):
                        r = yer.get((c[0] + y[0], c[1] + y[1], c[2] + y[2]))
                        if r is not None and r not in grup:
                            yanlar.setdefault(r, set()).add(n)
                if all(sikisik(y) is None for y in yanlar.values()):
                    break
            if sonuc:
                for e in sonuc[1]:
                    kaldir(e)
                for e in sonuc[1]:
                    ofs[e] = tuple(ofs[e][k] + d[k] * sonuc[0] for k in range(3))
                    koy(e)
                break
    return ofs


def kaymalar(arac, sahip, cikan):
    """Her parcaya, hicbiri digerinin icine girmeyecek kucuk bir kayma (blok birimi)."""
    g, adet, cikan = ARALIK / 0.25, max(sahip) + 1, dict(cikan)
    ofs = uzaklastir(arac, sahip)
    kural = [{}, {}, {}]                            # eksen -> {(p, q): en az q - p}
    for (p, q), yonler in bitisik(arac, sahip).items():
        if ofs[p] != ofs[q]:
            continue                                # zaten bir bloktan fazla ayrildilar
        for k in range(3):
            arti, eksi = 2 * k in yonler, 2 * k + 1 in yonler
            if arti or eksi:                        # iki yandan tutuyorsa birlikte hareket etsinler
                kural[k][(p, q)] = g if not eksi else 0.0
                kural[k][(q, p)] = g if not arti else 0.0
            if arti and not eksi:
                del kural[k][(q, p)]
            elif eksi and not arti:
                del kural[k][(p, q)]
    kapali, bellek = set(), {}
    for _ in range(20):
        x = [[0.0] * 3 for _ in range(adet)]
        for k in range(3):
            if k in kapali:
                continue
            for _tur in range(adet + 1):
                degisti = False
                for (p, q), f in kural[k].items():
                    if p in cikan or q in cikan:
                        continue
                    if x[q][k] < x[p][k] + f - 1e-9:
                        x[q][k] = x[p][k] + f
                        degisti = True
                if not degisti:
                    break
            if degisti or max(a[k] for a in x) > 0.9:   # celiskili eksen: hic kaydirma
                kapali.add(k)
                for a in x:
                    a[k] = 0.0
        for p, d in cikan.items():
            x[p] = [x[0][k] + d[k] * (1 + g) for k in range(3)]
        ek = cakisma(arac, sahip, [[a[k] + o[k] for k in range(3)] for a, o in zip(x, ofs)], bellek)
        if not ek:
            break
        sorunlu = {p for c in ek for p in c if p in cikan}
        if sorunlu:                                 # cikacak yeri kalmamis: yerinde kopuk dursun
            for p in sorunlu:
                del cikan[p]
            continue
        for p, q in ek:
            k = min((k for k in range(3) if k not in kapali), default=None,
                    key=lambda k: -abs(x[p][k] - x[q][k]))
            if k is None:
                continue
            a, b = (p, q) if x[p][k] > x[q][k] else (q, p)
            kural[k][(b, a)], kural[k][(a, b)] = 0.0, 0.0
    else:
        x = [[0.0] * 3 for _ in range(adet)]
    return [[a[k] + o[k] - x[0][k] - ofs[0][k] for k in range(3)] for a, o in zip(x, ofs)]


def kirintilar(arac, vuruslar, yon, sayi, rast, sahip=None):
    """Carpma yerinden sacilacak kucuk kirintilar: (cikis yerleri, renkler).
    Cikis yeri aracin dis yuzunde, onu bos olan ve engele bakmayan bir yondur."""
    boy = math.sqrt(sum(x * x for x in yon)) or 1.0
    yon = [x / boy for x in yon]
    if arac.hucreler is None:
        bitisik(arac, [0] * len(arac.bloklar))
    dolu = arac.hucreler
    def uzak(h):
        return min(sum((h[k] - v[k]) ** 2 for k in range(3)) for v in vuruslar)
    r = 6                                           # buyuk aracta butun hucreleri siralama
    while True:
        kutu = [(min(v[k] for v in vuruslar) - r, max(v[k] for v in vuruslar) + r) for k in range(3)]
        yakin = [h for h in dolu if all(kutu[k][0] <= h[k] <= kutu[k][1] for k in range(3))]
        if len(yakin) >= min(len(dolu), 400) or r > 400:
            break
        r *= 2
    yakin.sort(key=lambda h: (uzak(h), h))
    adaylar = []
    for h in yakin:
        for d in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, 0, 1), (0, 0, -1), (0, -1, 0)):
            if sum(d[k] * yon[k] for k in range(3)) > 0.5:
                continue                                    # engelin icine dogru firlamasin
            if any((h[0] + d[0] * n, h[1] + d[1] * n, h[2] + d[2] * n) in dolu for n in range(1, 9)):
                continue
            adaylar.append((h, d))
        if len(adaylar) >= sayi * 3:
            break
    if not adaylar:
        return [], []
    # Yarisi carpma yerinden, yarisi govdenin yirtildigi yerlerden (parcalar arasindaki dis yuz)
    yerler = []
    kesik = [i for i in range(len(sahip)) if any(sahip[j] != sahip[i] for j in arac.kenarlar[i])] if sahip else []
    rast.shuffle(kesik)
    for i in kesik:
        if len(yerler) >= sayi // 2:
            break
        h = rast.choice(sorted(arac.bloklar[i].hucre))
        yonler = [d for d in YONLER if d != (0, -1, 0) and sum(d[k] * yon[k] for k in range(3)) <= 0.5
                  and not any((h[0] + d[0] * n, h[1] + d[1] * n, h[2] + d[2] * n) in dolu for n in range(1, 9))]
        if yonler:
            yerler.append((h, rast.choice(yonler)))
    while len(yerler) < sayi:
        tur = adaylar[:]
        rast.shuffle(tur)
        yerler += tur[:sayi - len(yerler)]
    cevre = set(yakin[:120])
    renkler = []
    for b in arac.bloklar:
        if not cevre.isdisjoint(b.hucre):
            for m in re.finditer(r'(?:sc="\d+,([^"]*)"|bc="([0-9A-Fa-f]{6})")', b.ham[:600]):
                renkler += re.findall(r"\b[0-9A-Fa-f]{6}\b", m.group(1) or m.group(2))
    return yerler, renkler[:200] or ["9A9A9A"]


DONUSLER = ("1,0,0,0,1,0,0,0,1", "0,0,1,0,1,0,-1,0,0", "-1,0,0,0,1,0,0,0,-1", "0,0,-1,0,1,0,1,0,0",
            "1,0,0,0,0,-1,0,1,0", "1,0,0,0,-1,0,0,0,-1")


def kirinti_dosyasi(sayi, renkler, rast):
    """Her kirinti tek blokluk ayri bir arac: cogu piramit, biraz kama ve ince boru."""
    govde = []
    for i in range(sayi):
        renk, z = rast.choice(renkler), rast.random()
        ad, yuz = ("03_pyramid", 4) if z < 0.65 else ("02_wedge", 5) if z < 0.85 else (rast.choice(("trans_angle", "trans_straight")), 0)
        sc = "%d,%s" % (yuz, ",".join([renk] * yuz)) if yuz else "2"
        yer = "".join(' %s="%d"' % (e, v) for e, v in zip("xz", (i % 6 * 2 - 5, i // 6 * 2 - 6)) if v)
        govde.append('<body unique_id="%d"><components><c d="%s"><o r="%s" sc="%s"><vp%s/></o></c></components></body>'
                     % (i + 1, ad, rast.choice(DONUSLER), sc, yer))
    return ('<?xml version="1.0" encoding="UTF-8"?><vehicle data_version="3" bodies_id="%d"><authors/><bodies>' % sayi
            + "".join(govde) + "</bodies><logic_node_links/></vehicle>")


def cakisma(arac, sahip, x, bellek=None):
    """Kaydirilinca ic ice giren parca ciftleri. bellek: ayni bolunmede tekrar cagrilinca bakilmis yonler."""
    yer, cift = arac.hucreler, set()
    bellek = {} if bellek is None else bellek
    if "hucre" not in bellek:
        bellek["hucre"] = defaultdict(list)
        for i, p in enumerate(sahip):
            bellek["hucre"][p].extend(arac.bloklar[i].hucre)
    for p in set(sahip) - {0}:
        esler = defaultdict(set)                    # hucre farki -> bu farkta cakisan parcalar
        for q in range(len(x)):
            if q == p:
                continue
            f = [x[p][k] - x[q][k] for k in range(3)]
            if max(map(abs, f)) < 1e-6:
                continue                            # birlikte kayiyorlar: cakisamaz
            t = [[n for n in (math.floor(v), math.floor(v) + 1) if abs(n - v) < 1 - 1e-6] for v in f]
            for d in ((a, b, c) for a in t[0] for b in t[1] for c in t[2]):
                if d != (0, 0, 0):
                    esler[d].add(q)
        for d, qler in esler.items():
            deger = bellek.get((p, d))
            if deger is None:                       # p bu kadar kayarsa hangi parcalara rastlar
                a, b, c = d
                deger = bellek[(p, d)] = {sahip[yer[h]] for h in [(u + a, v + b, w + c) for u, v, w in bellek["hucre"][p]] if h in yer}
            for q in deger & qler:
                cift.add((min(p, q), max(p, q)))
    return cift


# ---------------------------------------------------------------- DENEME ARACI
def test_araci():
    """Ici bos pencereli kutu; icinde pil ve sabit acik sinyal, catida bunlara kabloyla bagli lamba."""
    p = ['<?xml version="1.0" encoding="UTF-8"?><vehicle data_version="3" bodies_id="1"><authors/>'
         '<bodies><body unique_id="1"><components>']
    kim = 'r="1,0,0,0,1,0,0,0,1"'
    for x in range(-3, 4):
        for y in range(0, 6):
            for z in range(-5, 6):
                if abs(x) == 3 or y in (0, 5) or abs(z) == 5:
                    pencere = abs(z) == 5 and abs(x) < 2 and y in (2, 3)
                    p.append('<c%s><o %s sc="6"><vp x="%d" y="%d" z="%d"/></o></c>'
                             % (' d="window_1x1"' if pencere else '', kim, x, y, z))
    p.append('<c d="battery_small"><o %s sc="10"><vp x="2" y="1" z="-3"/><logic_slots><slot/><slot/></logic_slots></o></c>' % kim)
    p.append('<c d="gate_bool_constant"><o %s sc="1"><vp x="2" y="1" z="-1"/><logic_slots>%s</logic_slots></o></c>' % (kim, "<slot/>" * 15))
    p.append('<c d="searchlight_small"><o %s sc="5"><vp x="-2" y="6" z="3"/><logic_slots><slot/><slot/></logic_slots></o></c>' % kim)
    p.append('</components></body></bodies><logic_node_links>'
             '<logic_node_link type="4"><voxel_pos_0 x="2" y="1" z="-3"/><voxel_pos_1 x="-2" y="6" z="3"/></logic_node_link>'
             '<logic_node_link><voxel_pos_0 x="2" y="1" z="-1"/><voxel_pos_1 x="-2" y="6" z="3"/></logic_node_link>'
             '</logic_node_links></vehicle>')
    return "".join(p)


# ---------------------------------------------------------------- ISTEKLER
class Atolye:
    def __init__(self, araclar, tanim, dump=None):
        veri = os.path.dirname(os.path.abspath(araclar))
        kendi = [e for e in EKLENTILER if os.path.isdir(os.path.join(veri, "missions", e))]
        self.dump_yolu = "missions/%s/dump" % kendi[0] if kendi else GECICI       # oyun dosyayi vehicles klasorune gore arar
        self.dump = dump or os.path.join(veri, *self.dump_yolu.split("/"))
        try:
            os.makedirs(self.dump, exist_ok=True)
        except OSError:
            self.dump = None
        self.klasor, self.tanimlar = araclar, Tanimlar(tanim)
        self.saglam = {}
        self.kaynak, self.birlesik = {}, {}              # cok parcali tasarimlar; askiyla kilitli olanlarin birlesmis hali
        self.acik, self.sayac, self.oturum = {}, 0, format(int(time.time()) % 46656, "x")
        self.kilit = threading.Lock()
        self.salter_olayi = False                       # oyun saltere basildigini bildiriyor mu

    def temizle(self, yas=0):
        """Yalnizca bu programin yazdigi gecici dosyalari siler."""
        for klasor in filter(None, (self.klasor, self.dump)):
            for yol in glob.glob(os.path.join(glob.escape(klasor), ONEK + "*.xml*")):
                try:
                    if time.time() - os.path.getmtime(yol) >= yas:
                        os.remove(yol)
                except OSError:
                    pass

    def bekci(self):
        while True:
            time.sleep(10)
            self.temizle(DOSYA_OMRU)

    def sil(self, q):
        ad = q.get("ad", "").rsplit("/", 1)[-1]
        if not re.fullmatch(re.escape(ONEK) + r"\w+", ad):
            raise Hata("The file to delete does not belong to this program")
        for klasor in filter(None, (self.klasor, self.dump)):
            try:
                os.remove(os.path.join(klasor, ad + ".xml"))
            except OSError:
                pass
        return "TAMAM"

    def bosalt(self, q):
        self.temizle()
        return "TAMAM"

    def sonda(self, q):
        """Oyun dump klasorunden okuyabiliyor mu? Uc blokluk deneme dosyasi yaz."""
        if not self.dump:
            return "YOK"
        kup = '<c><o r="1,0,0,0,1,0,0,0,1" sc="6"><vp x="%d"/></o></c>'
        self.sayac += 1
        ad = "%s%s_%d_sonda" % (ONEK, self.oturum, self.sayac)
        return "SONDA|" + self.dosyala(ad, '<?xml version="1.0" encoding="UTF-8"?><vehicle data_version="3" bodies_id="1"><authors/><bodies>'
                                       '<body unique_id="1"><components>' + "".join(kup % x for x in range(3)) +
                                       '</components></body></bodies><logic_node_links/></vehicle>', True)

    def dosyala(self, ad, metin, dumpa):
        """Dosyayi yazar, oyunun spawnVehicle'a verilecek adini dondurur."""
        dumpa = dumpa and self.dump
        yol = os.path.join(self.dump if dumpa else self.klasor, ad + ".xml")
        with open(yol + ".tmp", "w", encoding="utf-8", newline="") as f:
            f.write(metin)
        os.replace(yol + ".tmp", yol)
        return "../%s/%s" % (self.dump_yolu, ad) if dumpa else ad

    def adlar(self):
        return sorted((os.path.basename(p)[:-4] for p in glob.glob(os.path.join(glob.escape(self.klasor), "*.xml"))
                       if not os.path.basename(p).startswith(ONEK)), key=str.lower)

    def bul(self, istenen):
        if istenen.lower() == "test":
            return "test"
        adlar = self.adlar()
        kucuk = istenen.lower()
        tam = [a for a in adlar if a.lower() == kucuk]
        yakin = tam or [a for a in adlar if kucuk in a.lower()]
        if not kucuk or not yakin:
            raise Hata("No saved vehicle found: " + istenen)
        if len(yakin) > 1 and not tam:
            raise Hata("More than one vehicle matches: " + ", ".join(yakin[:4]))
        return yakin[0]

    def yaz(self, arac, ek, q):
        self.sayac += 1
        ad = "%s%s_%d_%s" % (ONEK, self.oturum, self.sayac, ek)
        return ad, self.dosyala(ad, arac.metin(), q.get("dump") == "1")

    @staticmethod
    def kureler(h):
        """Parcanin kaba sekli: en cok 64 kure (x,y,z,yaricap). Oyun tarafi parcalari bununla ic ice sokmadan tasir."""
        sinir = 12 if len(h) < 100 else 28 if len(h) < 1000 else 64
        k, kova = 1, {c: (1,) + c + c + c for c in h}      # sayi, toplam, en az, en cok
        while len(kova) > sinir:
            k += 1 if k < 4 else 2 if k < 12 else 4
            yeni = {}
            for (n, a, b, c, x0, y0, z0, x1, y1, z1) in kova.values():
                y = (round(a / n) // k, round(b / n) // k, round(c / n) // k)
                e = yeni.get(y)
                yeni[y] = (n, a, b, c, x0, y0, z0, x1, y1, z1) if e is None else (
                    n + e[0], a + e[1], b + e[2], c + e[3], min(x0, e[4]), min(y0, e[5]), min(z0, e[6]), max(x1, e[7]), max(y1, e[8]), max(z1, e[9]))
            kova = yeni
        L = []
        for (n, a, b, c, x0, y0, z0, x1, y1, z1) in kova.values():
            en = sorted((x1 - x0 + 1, y1 - y0 + 1, z1 - z0 + 1))
            L.append("%.1f,%.1f,%.1f,%.1f" % (a / n, b / n, c / n, (en[0] + en[1]) / 4))
        return "_".join(L)

    @staticmethod
    def parca_satiri(arac, uyeler, kayma):
        b = arac.bloklar[min(uyeler, key=lambda i: (arac.bloklar[i].govde, i))]
        h = [c for i in uyeler for c in arac.bloklar[i].hucre]
        kutu = [f(c[k] for c in h) for f in (min, max) for k in range(3)]
        yanici = [arac.bloklar[i].yer for i in uyeler if any(a in arac.bloklar[i].ad for a in YANICI)]
        yanici = yanici[::max(1, len(yanici) // 6)][:6]
        return ";".join([*map(str, b.hucre[0]), *("%.3f" % (k * 0.25) for k in kayma), str(len(h)), str(len(uyeler)),
                         *map(str, kutu), "_".join("%d,%d,%d" % y for y in yanici), Atolye.kureler(set(h))])

    def ac(self, q):
        ad = self.bul(q.get("ad", ""))
        if ad == "test":
            metin = test_araci()
        else:
            with open(os.path.join(self.klasor, ad + ".xml"), encoding="utf-8", newline="") as f:
                metin = f.read()
        arac = arac_oku(metin, self.tanimlar)
        hazirla(arac)
        yeni, dosya = self.yaz(arac, "arac", q)
        self.acik[yeni] = arac
        alt, ust = arac.sinirlar()
        return "ARAC|%s|%s|%d|%.2f" % (dosya, re.sub(r"[|;]", " ", ad), len(arac.bloklar), (ust[1] - alt[1] + 1) * 0.25)

    def otomatik_kayitlar(self):
        """Tezgahin otomatik kayitlari, en yenisi once: (yol, metin)"""
        yedek = os.path.join(os.path.dirname(os.path.abspath(self.klasor)), "backups", "vehicles")
        yollar = [os.path.join(self.klasor, "tmp", "autosave.xml")] + glob.glob(os.path.join(glob.escape(yedek), "autosave*.xml"))
        yollar = sorted((y for y in yollar if os.path.isfile(y)), key=os.path.getmtime, reverse=True)
        if not yollar:
            raise Hata("the workbench autosave was not found (it may be turned off in the game settings)")
        gorulen = set()
        for yol in yollar:
            with open(yol, encoding="utf-8", newline="") as f:
                metin = f.read()
            if metin not in gorulen:
                gorulen.add(metin)
                yield yol, metin

    def tanig(self, q):
        """Birbirine bagli olmayan parcalardan olusan arac: oyun her parcayi ayri arac yapar.
        v: her arac icin hucre,kutle,merkez x,y,z ve *x,y,z parca yerleri. Hangisinin tasarimin hangi bolumu oldugu bulunur."""
        gelen, noktalar = [], []
        for v in filter(None, q.get("v", "").split("_")):
            bas, *yerler = v.split("*")
            gelen.append(tuple(float(x) for x in bas.split(",")))
            noktalar.append([tuple(int(float(x)) for x in y.split(",")) for y in yerler])
        sorun = None
        for sira, (yol, metin) in enumerate(self.otomatik_kayitlar()):
            try:
                arac = arac_oku(metin, self.tanimlar)
            except Hata as h:
                sorun = sorun or (h if sira == 0 else None)
                continue
            bolmeler = [ayri_gruplar(arac)]             # oyun mafsali farkli yorumlarsa ikinci bolme denenir
            if len(bolmeler[0]) != len(gelen):
                bolmeler.append(ayri_gruplar(arac, False))
                bolmeler.sort(key=lambda b: abs(len(b) - len(gelen)))
            for gruplar in bolmeler:
                ozet = []
                for g in gruplar:
                    h = [c for i in g for c in arac.bloklar[i].hucre]
                    ozet.append(((len(set(h)), len(g), len(h)), [min(c[k] for c in h) - 1.5 for k in range(3)], [max(c[k] for c in h) + 1.5 for k in range(3)],
                                 set(h), sum(arac.bloklar[i].kutle for i in g)))

                def uyar(n, o):
                    v = gelen[n]
                    if min(abs(v[0] - k) for k in o[0]) > v[0] * 0.15 + 2:
                        return False
                    if noktalar[n]:
                        return sum(y in o[3] for y in noktalar[n]) >= 0.8 * len(noktalar[n])
                    if not any(v[2:5]):                 # merkez bildirilmemis: hucre ve agirlik yeter
                        return abs(v[1] - o[4]) <= o[4] * 0.35 + 3
                    return all(o[1][k] <= v[2 + k] <= o[2][k] for k in range(3))

                def uzaklik_(n, o):                     # kucuk olan daha iyi uyar
                    v = gelen[n]
                    yer = sum(abs(2 * v[2 + k] - o[1][k] - o[2][k]) for k in range(3)) if any(v[2:5]) else 0
                    return min(abs(v[0] - c) for c in o[0]), yer, abs(v[1] - o[4])
                if len(gelen) == len(gruplar) and all(uyar(n, o) for n, o in enumerate(ozet)):
                    es = list(range(len(gelen)))
                else:                                   # sira tutmuyor: en buyukten baslayarak en iyi uyani ver
                    es, bos = [None] * len(gelen), set(range(len(gruplar)))
                    for n in sorted(range(len(gelen)), key=lambda n: (not noktalar[n], -gelen[n][0])):
                        uygun = [g for g in sorted(bos) if uyar(n, ozet[g])]
                        if uygun:
                            es[n] = min(uygun, key=lambda g: uzaklik_(n, ozet[g]))
                            bos.discard(es[n])
                bulunan = sum(e is not None for e in es)
                h_oran = min(abs(sum(v[0] for v in gelen) / sum(o[0][k] for o in ozet) - 1) for k in range(3))
                taze = time.time() - os.path.getmtime(yol) < 120
                gunluk("          aday %s: %d parca, eslesen %d/%d, hucre farki %.3f, taze %s"
                      % (os.path.basename(yol), len(gruplar), bulunan, len(gelen), h_oran, taze), flush=True)
                en = max(range(len(gelen)), key=lambda n: gelen[n][0]) if gelen else None
                if (en is not None and es[en] is not None and h_oran <= (0.25 if taze else 0.03)
                        and (bulunan >= 0.6 * len(gelen) or h_oran <= 0.03)):
                    break
            else:
                continue
            satir, kilitli = [], kilitli_gruplar(arac, gruplar, self.tanimlar)
            for e in es:
                if e is None:
                    satir.append("-")
                    continue
                tek = arac_oku(arac.alt(gruplar[e]).metin(), self.tanimlar)
                hazirla(tek)
                self.sayac += 1
                ad = "%s%s_%d_tezgah" % (ONEK, self.oturum, self.sayac)
                self.acik[ad] = self.saglam[ad] = tek
                self.kaynak[ad] = (arac, gruplar[e], e)
                satir.append("%s:%d" % (ad, len(tek.bloklar)))
            return "GRUP|%s|%d|%s" % (re.sub(r"[|;]", " ", self.kayit_adi(metin)), len(arac.bloklar), "|".join(satir + ["L" + ",".join("1" if e in kilitli else "0" for e in es)]))
        raise sorun or Hata("the spawned vehicle did not match the workbench save")

    def tani(self, q):
        """Tezgahtan birakilan arac: oyun o anda tasarimi tmp/autosave.xml'e yazar.
        Dosyanin gercekten bu arac oldugu, parca yerleri ve agirlikla dogrulanir."""
        noktalar = [tuple(int(float(x)) for x in v.split(",")) for v in q.get("p", "").split("_") if v]
        hucre, kutle = float(q.get("hucre", 0)), float(q.get("kutle", 0))
        yollar = [os.path.join(self.klasor, "tmp", "autosave.xml")]
        yedek = os.path.join(os.path.dirname(os.path.abspath(self.klasor)), "backups", "vehicles")
        yollar += glob.glob(os.path.join(glob.escape(yedek), "autosave*.xml"))
        yollar = sorted((y for y in yollar if os.path.isfile(y)), key=os.path.getmtime, reverse=True)
        if not yollar:
            raise Hata("the workbench autosave was not found (it may be turned off in the game settings)")
        denenen, sorun = set(), None
        for yol in yollar:
            with open(yol, encoding="utf-8", newline="") as f:
                metin = f.read()
            if metin in denenen:
                continue
            denenen.add(metin)
            try:
                arac = arac_oku(metin, self.tanimlar)
            except Hata as h:
                if len(denenen) == 1:                   # yalnizca en yeni kayit onemli
                    sorun = h
                continue
            dolu = {h for b in arac.bloklar for h in b.hucre}
            uyan = sum(n in dolu for n in noktalar) / len(noktalar) if noktalar else None
            h_oran = min((abs(hucre / a - 1) for a in (len(dolu), len(arac.bloklar), sum(len(b.hucre) for b in arac.bloklar))))
            k_oran = abs(kutle / sum(b.kutle for b in arac.bloklar) - 1)
            taze = time.time() - os.path.getmtime(yol) < 120
            gunluk("          aday %s: yer %s, hucre farki %.3f, kutle farki %.3f, taze %s"
                  % (os.path.basename(yol), "yok" if uyan is None else "%.2f" % uyan, h_oran, k_oran, taze), flush=True)
            olcu = min(h_oran, k_oran)
            if (uyan is None or uyan >= 0.9) and olcu < (0.25 if taze and uyan is not None else 0.03):
                hazirla(arac)
                self.sayac += 1
                ad = "%s%s_%d_tezgah" % (ONEK, self.oturum, self.sayac)
                self.acik[ad] = self.saglam[ad] = arac
                return "ARAC|%s|%s|%d|0" % (ad, re.sub(r"[|;]", " ", self.kayit_adi(metin)), len(arac.bloklar))
        raise sorun or Hata("the spawned vehicle did not match the workbench save")

    def kayit_adi(self, metin):
        veri = metin.encode("utf-8")
        for ad in self.adlar():
            yol = os.path.join(self.klasor, ad + ".xml")
            if os.path.getsize(yol) == len(veri):
                with open(yol, "rb") as f:
                    if f.read() == veri:
                        return ad
        return "Workbench vehicle"

    def birlestir(self, ad, es):
        """ad ve ona kilitli ekstralar tek arac olarak: (arac, kaynak)"""
        es = [e for e in es if e in self.kaynak and e in self.saglam and self.kaynak[e][0] is self.kaynak[ad][0]]
        eski = self.birlesik.get(ad)
        if eski is None or eski[0] != es:
            adlar = [ad] + es
            arac, kaynak = birlestir_gruplar(self.kaynak[ad][0], [self.kaynak[a][1] for a in adlar], [self.saglam[a] for a in adlar])
            hazirla(arac)
            eski = self.birlesik[ad] = (es, arac, kaynak)
        return eski[1:]

    def bagla(self, q):
        """Hangi ekstralarin ana govdeye kilitli oldugu degisti: carpmadan once hazirlan."""
        ad, es = q.get("ad", ""), [e for e in q.get("es", "").split(",") if e]
        if ad not in self.kaynak or ad not in self.saglam:
            raise Hata("This vehicle is not open in the helper")
        if not es:
            self.birlesik.pop(ad, None)
            return "TAMAM"

        def is_():
            with self.kilit:
                if ad in self.kaynak:
                    self.birlestir(ad, es)
        z = threading.Timer(0.05, is_)
        z.daemon = True
        z.start()
        return "TAMAM"

    def vur(self, q):
        # Tezgah araci haritadan geri alininca saglam haliyle yeniden kirilabilir
        q["ad"] = q.get("ad", "").rsplit("/", 1)[-1]
        arac = self.acik.get(q["ad"]) or self.saglam.get(q.get("ad", ""))
        if arac is None:
            raise Hata("This vehicle is not open in the helper; spawn it again")
        es, kaynak = [e for e in q.get("es", "").split(",") if e], None
        if es and q["ad"] in self.kaynak:
            arac, kaynak = self.birlestir(q["ad"], es)
        siddet = max(0.0, min(500.0, float(q.get("s", 0))))
        esik = max(0.5, min(200.0, float(q.get("esik", ESIK))))
        vuruslar = [tuple(int(float(x)) for x in v.split(",")) for v in q.get("v", "").split("_") if v][:12]
        if not vuruslar:
            vuruslar = on_taraf(arac, [float(x) for x in q.get("yon", "0,-1,0").split(",")])
        guc = max(0.2, min(4.0, float(q.get("guc", 1))))
        sonuc = kir(arac, vuruslar, siddet, esik, self.sayac + 1, guc, [float(x) for x in q.get("yon", "0,-1,0").split(",")])
        if sonuc is None:
            return "SAGLAM|%s" % q.get("ad")
        bitisik(arac, [0] * len(arac.bloklar))          # hucre haritasini hazirla
        yon = [float(x) for x in q.get("yon", "0,-1,0").split(",")]
        ana, parcalar, sahip, cikan = coz(arac, *sonuc, yon=yon)
        if not parcalar:
            return "SAGLAM|%s" % q.get("ad")
        # Bir iki blok icin koca araci durdurup yeniden dogurmaya degmez
        kopan = sum(map(len, parcalar))
        if kaynak:                                      # yalnizca askidan ayrilan saglam ekstralar kopma sayilmaz
            boylar = Counter(kaynak)
            kopan -= sum(len(p) for p in parcalar if len(p) == boylar[kaynak[p[0]]])
        if kopan < max(2, len(arac.bloklar) // 200):
            return "SAGLAM|%s" % q.get("ad")
        butun = arac.kaza(sahip)
        dugmeler = [i for i, b in enumerate(arac.bloklar) if self.tanimlar.al(b.ad)["dugme"]]
        if "dugme" in q:
            acik = {tuple(int(float(x)) for x in v.split(",")) for v in q["dugme"].split("_") if v}
            for i in dugmeler:
                butun.bloklar[i].ham = dugme_kur(butun.bloklar[i].ham, not acik.isdisjoint(arac.bloklar[i].hucre))
        salterler = {}
        if "dugme" in q:
            salterler, self.salter_olayi = salter_durumu(arac, q, self.salter_olayi)
            for i, acik in salterler.items():
                butun.bloklar[i].ham = dugme_kur(butun.bloklar[i].ham, acik)
            if salterler:
                gunluk("          salter: " + ", ".join("%s %s" % (b.yer, "acik" if salterler[i] else "kapali") for i, b in enumerate(arac.bloklar) if i in salterler), flush=True)
        duz = kilit_ayir(arac, butun, sahip, self.tanimlar)
        dosya = self.yaz(butun, "kaza", q)[1]
        govde = arac.alt(ana)
        for i, b in zip(sorted(ana), govde.bloklar):    # sonraki carpma bu durumdan baslasin
            if i in duz:
                b.ham = duz[i]
            elif i in salterler:
                b.ham = dugme_kur(b.ham, salterler[i])
        self.sayac += 1
        ad = "%s%s_%d_govde" % (ONEK, self.oturum, self.sayac)
        govde.kirilmis = True
        self.acik[ad] = govde
        z = threading.Timer(0.5, self.sonra_hazirla, [ad])  # yanit gittikten sonra bir sonraki carpmaya hazirlan
        z.daemon = True
        z.start()
        self.acik.pop(q["ad"], None)
        satirlar = [self.parca_satiri(arac, p, k) + ";%d" % (kaynak[p[0]] if kaynak else 0)
                    for p, k in zip([ana] + parcalar, kaymalar(arac, sahip, cikan))]
        if dugmeler:
            satirlar.append("B;" + "_".join("%d,%d,%d,%d" % ((sahip[i] + 1,) + tuple(arac.bloklar[i].yer)) for i in dugmeler[:200]))
        satirlar += [tutusma_satiri(arac, *t, sahip) for t in tutusmalar(arac, vuruslar, siddet, esik, sahip)]
        kir_carpan = max(0.0, min(5.0, float(q.get("kir", 0))))
        sayi = int(min(EN_COK_KIRINTI, (14 + max(0.0, siddet - esik) * 1.6) * kir_carpan))
        if sayi:
            rast = random.Random(self.sayac)
            yerler, renkler = kirintilar(arac, vuruslar, yon, sayi, rast, sahip)
            if yerler:
                self.sayac += 1
                d2 = self.dosyala("%s%s_%d_kirinti" % (ONEK, self.oturum, self.sayac),
                                  kirinti_dosyasi(sayi, renkler, rast), q.get("dump") == "1")
                satirlar.append("K;%s;%s" % (d2, "_".join("%d,%d,%d,%d,%d,%d" % (h + d) for h, d in yerler)))
        return "PARCA|%s|%d|%d|%s|%s|%s" % (q["ad"], kopan, len(arac.baglar) - len(butun.baglar), dosya, ad, "|".join(satirlar))

    def sonra_hazirla(self, ad):
        with self.kilit:
            if ad in self.acik:
                hazirla(self.acik[ad])

    def yanit(self, hedef):
        u = urlsplit(hedef)
        q = {k: v[0] for k, v in parse_qs(u.query, keep_blank_values=True).items()}
        isler = {"/selam": lambda _: "SELAM|" + SURUM, "/rapor": lambda _: "TAMAM", "/ac": self.ac, "/tani": self.tani, "/tanig": self.tanig, "/sil": self.sil, "/bosalt": self.bosalt, "/sonda": self.sonda, "/vur": self.vur, "/bagla": self.bagla}
        with self.kilit:
            try:
                if u.path not in isler:
                    raise Hata("Unknown request")
                return "KOPMA|" + isler[u.path](q)
            except Hata as h:
                return "KOPMA|HATA|" + re.sub(r"[|\r\n]", " ", str(h))
            except Exception as h:
                return "KOPMA|HATA|Unexpected error: " + re.sub(r"[|\r\n]", " ", repr(h))[:160]


class Istek(socketserver.StreamRequestHandler):
    timeout = 5

    def handle(self):
        try:
            ilk = self.rfile.readline(8192).decode("utf-8", "replace").split(" ")
            tarayici = False
            for _ in range(100):
                satir = self.rfile.readline(8192).strip().lower()
                if not satir:
                    break
                tarayici = tarayici or satir.startswith((b"origin:", b"sec-fetch-", b"referer:"))
        except OSError:
            return
        if tarayici:                                # bir web sayfasi bu programa istek gonderemesin
            return
        if len(ilk) < 2 or ilk[0] != "GET":
            return
        t = time.time()
        govde = self.server.atolye.yanit(ilk[1])
        if not ilk[1].startswith(("/selam", "/sil")):
            satir = "%s  %s -> %s (%.0f ms)" % (time.strftime("%H:%M:%S"), unquote(ilk[1])[:900], govde[:70], (time.time() - t) * 1000)
            if SADE:
                satir = sade_satir(unquote(ilk[1]), govde)
                satir = satir and time.strftime("%H:%M:%S  ") + satir
            if satir:
                print(satir.encode("ascii", "replace").decode(), flush=True)
        veri = govde.encode("utf-8")
        try:
            self.wfile.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(veri) + veri)
        except OSError:
            pass


class Sunucu(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = False


def main():
    a = argparse.ArgumentParser(description="Shatterworks helper program")
    a.add_argument("--araclar", default=os.path.join(os.environ.get("APPDATA", ""), "Stormworks", "data", "vehicles"))
    a.add_argument("--oyun", "--game", default=None, help="Stormworks install folder")
    a.add_argument("--sade", action="store_true", help=argparse.SUPPRESS)
    a.add_argument("--port", type=int, default=PORT)
    a = a.parse_args()
    for akis in (sys.stdout, sys.stderr):           # Windows'un kendi dilindeki hata metinleri programi durdurmasin
        try:
            akis.reconfigure(errors="replace")
        except (AttributeError, OSError):
            pass
    global SADE
    SADE = SADE or a.sade
    print("Shatterworks %s by %s" % (SURUM, YAPAN), flush=True)
    a.oyun = a.oyun or oyun_bul()
    if not a.oyun and SADE and sys.stdin and sys.stdin.isatty():
        print("Stormworks was not found automatically.")
        a.oyun = input("Paste the Stormworks install folder here and press Enter: ").strip().strip('"')
    if not a.oyun:
        dur("Stormworks was not found. Start the program with --game \"folder\".")
    tanim = os.path.join(a.oyun, "rom", "data", "definitions")
    for ad, k in (("Vehicles folder", a.araclar), ("Block definitions", tanim)):
        if not os.path.isdir(k):
            dur("%s not found: %s" % (ad, k))
    atolye = Atolye(a.araclar, tanim)
    try:
        sunucu = Sunucu(("127.0.0.1", a.port), Istek)
    except OSError as h:
        dur("Could not open port %d; the helper may already be running. (%s)" % (a.port, h))
    atolye.temizle()
    sunucu.atolye = atolye
    if SADE:
        pencere(atolye)
    threading.Thread(target=atolye.bekci, daemon=True).start()
    print("Ready. Keep this window open while you play. Type ?shw in the game chat. Press Ctrl+C to close.", flush=True)
    try:
        sunucu.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        sunucu.server_close()
        atolye.temizle()
        print("Closed, temporary files deleted.")


if __name__ == "__main__":
    main()
