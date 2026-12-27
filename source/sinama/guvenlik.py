# -*- coding: utf-8 -*-
"""Guvenlik sinamalari. Yalnizca gecici klasorlerde calisir; gercek arac dosyalarina dokunmaz.
Kullanim: python -B guvenlik.py   (Stormworks kurulu olmali: blok tanimlari okunur)"""
import hashlib, json, os, re, shutil, socket, subprocess, sys, tempfile, threading, time

KOK = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, KOK)
import kopma_yardimci as K

PROGRAM = sys.argv[1:] or [sys.executable, "-B", os.path.join(KOK, "kopma_yardimci.py")]
TANIM = os.path.join(K.oyun_bul(), "rom", "data", "definitions")
hata = 0


def bak(ad, k):
    global hata
    print(("  gecti " if k else "  KALDI ") + ad, flush=True)
    hata += not k


def ozetler(kok):
    return {os.path.relpath(os.path.join(d, a), kok): hashlib.sha256(open(os.path.join(d, a), "rb").read()).hexdigest()
            for d, _, L in os.walk(kok) for a in L}


def ortam(kok):
    """Kullanicinin olabilecek her turlu dosya"""
    v, d = os.path.join(kok, "data", "vehicles"), os.path.join(kok, "data", "missions", "Shatterworks", "dump")
    for k in (v, d, os.path.join(v, "tmp"), os.path.join(kok, "data", "backups", "vehicles")):
        os.makedirs(k)
    O = "0123456789abcdef"
    for k in (v, d):
        for ad in ("_kopma_ornek.xml", "_kopma_ornek.xml.bak", "_kopma_1a2b_3_kaza.xml", "_kopma_a.xml.tmp", "_shw_benim.xml", "_shw_%s_1_kaza.xml" % O,
                   "_shw_%s_1_kaza.xml.bak" % O, "Ucagim.xml", "notlar.txt"):
            with open(os.path.join(k, ad), "w") as f:
                f.write("<vehicle/>" + ad)
    with open(os.path.join(v, "tmp", "autosave.xml"), "w") as f:
        f.write(K.test_araci())
    with open(os.path.join(v, "Test Araci.xml"), "w") as f:
        f.write(K.test_araci())
    with open(os.path.join(kok, "data", "backups", "vehicles", "autosave_1.xml"), "w") as f:
        f.write("<vehicle/>")
    return v, d


def bizimkiler(*klasorler):
    return [a for k in klasorler for a in os.listdir(k) if K.KIMLIK.fullmatch(a[:-4]) and "0123456789abcdef" not in a]


def ham(port, veri, sure=8):
    """Ham baytlari gonderir, yaniti dondurur ("" = yanitsiz kapatildi)"""
    try:
        with socket.create_connection(("127.0.0.1", port), sure) as s:
            s.sendall(veri)
            y = b""
            while True:
                p = s.recv(65536)
                if not p:
                    break
                y += p
    except OSError:
        return ""
    return y.split(b"\r\n\r\n", 1)[-1].decode("utf-8", "replace") if y else ""


def al(port, yol, ek=""):
    return ham(port, ("GET %s HTTP/1.1\r\nHost: localhost:%d\r\n%s\r\n" % (yol, port, ek)).encode())


def bos_kapi():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Calisan:
    def __init__(self, v, cikti):
        self.port, self.cikti = bos_kapi(), cikti
        self.p = subprocess.Popen(PROGRAM + ["--araclar", v, "--port", str(self.port)], stdout=open(cikti, "ab"), stderr=subprocess.STDOUT)
        for _ in range(100):
            try:
                socket.create_connection(("127.0.0.1", self.port), .3).close()
                break
            except OSError:
                time.sleep(.1)

    def anahtar(self, v, yer="dump"):
        """Oyunun yaptigi gibi: dosyanin adini sor, dosyadaki dugme adlarini oku"""
        a = al(self.port, "/selam?yer=" + yer).split("|")
        with open(os.path.normpath(os.path.join(v, a[3] + ".xml")), encoding="utf-8") as f:
            return "".join(k for _, k in sorted(re.findall(r'custom_name="shw(\d) ([0-9a-f]{8})"', f.read()))), a[3]

    def oldur(self):
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(self.p.pid)], capture_output=True) if os.name == "nt" else self.p.kill()
        self.p.wait()


def kasa_sinamalari(kok):
    print("== gecici dosyalar (birim)")
    v, d = ortam(kok)
    df = os.path.join(kok, "defter")
    once = ozetler(kok)
    k = K.Kasa(v, d, df)
    ad = lambda n, t="kaza", o=None: "_shw_%s_%d_%s" % (o or k.oturum, n, t)
    for n, yer in ((1, "dump"), (2, "vehicles"), (3, "dump"), (4, "dump")):
        k.yaz(yer, ad(n), "<vehicle/>%d" % n)
    bak("dort dosya yazildi", len(bizimkiler(v, d)) == 4)
    k.sil(ad(1))
    bak("kendi dosyasini siler", not os.path.exists(os.path.join(d, ad(1) + ".xml")))
    with open(os.path.join(d, ad(3) + ".xml"), "w") as f:
        f.write("<vehicle/>oyuncu bunun uzerine kaydetti")
    k.temizle()
    bak("oyuncunun degistirdigi gecici dosya silinmez", os.path.exists(os.path.join(d, ad(3) + ".xml")))
    bak("temizlik yalniz kendi dosyalarini alir", bizimkiler(v, d) == [ad(3) + ".xml"])
    os.remove(os.path.join(d, ad(3) + ".xml"))
    with open(os.path.join(d, ad(9) + ".xml"), "w") as f:
        f.write("oyuncunun")
    try:
        k.yaz("dump", ad(9), "bizim")
        olmadi = False
    except FileExistsError:
        olmadi = True
    k.temizle()
    bak("var olan dosyanin uzerine yazilmaz ve silinmez", olmadi and open(os.path.join(d, ad(9) + ".xml")).read() == "oyuncunun")
    os.remove(os.path.join(d, ad(9) + ".xml"))
    for kotu in ("../x", "..\\..\\x", "Ucagim", "_shw_" + k.oturum + "_1_../../x", ad(1) + "\n", ad(1) + ".xml", "C:\\x", "_kopma_ornek"):
        try:
            k.yaz("vehicles", kotu, "x")
            bak("kotu ad reddedilir: %r" % kotu, False)
        except K.Hata:
            pass
    bak("kotu adlarin hepsi reddedildi", True)
    k.kapat()
    bak("kapaninca defter kalmaz", os.listdir(df) == [])
    os.rmdir(df)
    bak("kullanicinin butun dosyalari aynen duruyor", ozetler(kok) == once)

    print("== ayni adda ve ayni icerikte, ama bizim olmayan dosya")
    c = K.Kasa(v, d, df)
    ad1 = "_shw_%s_1_kaza" % c.oturum
    with open(os.path.join(d, ad1 + ".xml"), "w") as f:
        f.write("ayni icerik")
    try:
        c.yaz("dump", ad1, "ayni icerik")
    except FileExistsError:
        pass
    if c.defter:
        c.defter.close()                            # cokme
    e = K.Kasa(v, d, df)
    bak("cokme sonrasi temizlik onu silmez", e.eski_oturumlar() == 0 and os.path.exists(os.path.join(d, ad1 + ".xml")))
    os.remove(os.path.join(d, ad1 + ".xml"))
    e.kapat()
    shutil.rmtree(df)

    print("== cokme sonrasi (birim)")
    a = K.Kasa(v, d, df)
    adlar = ["_shw_%s_%d_kaza" % (a.oturum, n) for n in range(1, 5)]
    for n, x in enumerate(adlar):
        a.yaz("dump" if n else "vehicles", x, "<vehicle/>%d" % n)
    b = K.Kasa(v, d, df)
    bak("calisan oturumun dosyalarina dokunulmaz", b.eski_oturumlar() == 0 and len(bizimkiler(v, d)) == 4)
    a.defter.close()                                # surec cokunce isletim sistemi de boyle birakir
    with open(os.path.join(d, adlar[1] + ".xml"), "a") as f:
        f.write("degisti")
    # Kurcalanmis defter: baskasinin dosyasini, yol disini, yanlis oturumu gostersin
    o = lambda x: hashlib.sha256(open(x, "rb").read()).hexdigest()
    with open(a.defter_yolu, "a") as f:
        for ad_ in ("Ucagim", "_kopma_ornek", "..\\..\\..\\vehicles\\Ucagim", "../../../vehicles/Ucagim", "_shw_0123456789abcdef_1_kaza"):
            y = os.path.join(d, ad_ + ".xml")
            f.write(json.dumps({"yer": "dump", "ad": ad_, "boy": os.path.getsize(y), "ozet": o(y)}) + "\n")
        f.write('bozuk satir\n[1,2]\n{"yer":"dump"}\n{"yer":7,"ad":[],"boy":"x","ozet":3}\n')
    silinen = b.eski_oturumlar()
    bak("coken oturumun degismemis 3 dosyasi silindi (%d)" % silinen, silinen == 3)
    bak("degismis olan kaldi", bizimkiler(v, d) == [adlar[1] + ".xml"])
    os.remove(os.path.join(d, adlar[1] + ".xml"))
    bak("eski defter kalkti", os.listdir(df) == [os.path.basename(b.defter_yolu)])
    # Baska klasorle calismis oturumun defteri
    e = K.Kasa(v, d, df)
    e.yaz("dump", "_shw_%s_1_kaza" % e.oturum, "x")
    e.defter.close()
    baska = os.path.join(kok, "baska")
    os.makedirs(baska)
    f = K.Kasa(baska, baska, df)
    bak("baska klasorun oturumu temizlenmez", f.eski_oturumlar() == 0 and len(bizimkiler(d)) == 1 and os.path.exists(e.defter_yolu))
    f.kapat()
    bak("dogru klasorle acilinca temizlenir", b.eski_oturumlar() == 1 and not bizimkiler(d))
    # Dump klasoru sonradan baska yere baglanirsa
    if os.name == "nt":
        hedef = os.path.join(kok, "hedef")
        os.makedirs(hedef)
        c = K.Kasa(v, os.path.join(kok, "dump2"), df) if os.makedirs(os.path.join(kok, "dump2")) is None else None
        ad1 = "_shw_%s_1_kaza" % c.oturum
        c.yaz("dump", ad1, "x")
        os.rename(os.path.join(kok, "dump2"), os.path.join(kok, "dump3"))
        subprocess.run(["cmd", "/c", "mklink", "/J", os.path.join(kok, "dump2"), hedef], capture_output=True)
        shutil.copy(os.path.join(kok, "dump3", ad1 + ".xml"), hedef)
        c.temizle()
        bak("baska yere baglanan klasorde hicbir sey silinmez", os.listdir(hedef) == [ad1 + ".xml"])
        try:
            c.yaz("dump", "_shw_%s_2_kaza" % c.oturum, "x")
            bak("baska yere baglanan klasore yazilmaz", False)
        except K.Hata:
            bak("baska yere baglanan klasore yazilmaz", True)
        c.kapat()
        os.rmdir(os.path.join(kok, "dump2"))
        shutil.rmtree(os.path.join(kok, "dump3"))
        shutil.rmtree(hedef)
    b.kapat()
    os.rmdir(baska)
    shutil.rmtree(df)
    bak("kullanicinin butun dosyalari aynen duruyor", ozetler(kok) == once)


def program_sinamalari(kok):
    print("== program: anahtar ve istekler")
    v, d = ortam(kok)
    once, cikti = ozetler(kok), os.path.join(kok, "cikti.txt")
    c = Calisan(v, cikti)
    p = c.port
    try:
        s = al(p, "/selam?yer=dump")
        k, dosya = c.anahtar(v)
        bak("/selam yalniz dosya adini verir, anahtari vermez", s.startswith("KOPMA|SELAM|" + K.SURUM) and len(k) == 32 and k not in s)
        bak("eski eklentiye guncelle denir", "old version" in al(p, "/selam") and "old version" in al(p, "/tani?hucre=1"))
        for yol in ("/ac?ad=test", "/vur?ad=x", "/sil?ad=x", "/bosalt?a=1", "/rapor?x=1", "/durum?x=1", "/tani?p=", "/bagla?ad=x"):
            y = al(p, yol + "&k=" + "0" * 32)
            if y != "KOPMA|HATA|KEY":
                bak("yanlis anahtar: %s -> %s" % (yol, y), False)
        bak("yanlis anahtarla hicbir istek calismaz", True)
        K_ = "&k=" + k
        bak("dogru anahtarla calisir", al(p, "/durum?x=1" + K_) == "KOPMA|DURUM|" + K.SURUM)
        a = al(p, "/ac?ad=test&dump=1" + K_).split("|")
        bak("arac acilir", a[1] == "ARAC" and os.path.exists(os.path.join(v, a[2] + ".xml")))
        y = al(p, "/vur?ad=%s&s=30&esik=4&yon=0,-1,0&guc=2&kir=5&dump=1" % a[2] + K_)
        bak("vurus calisir", y.startswith("KOPMA|PARCA"))
        al(p, "/sil?ad=" + a[2] + K_)
        bak("silme istegi calisir", not os.path.exists(os.path.join(v, a[2] + ".xml")))
        O = "0123456789abcdef"
        for x in ("_kopma_ornek", "..%2FUcagim", "Ucagim", "_shw_benim", "..%2F..%2F..%2Fvehicles%2FUcagim", "_shw_%s_1_kaza" % O, "_shw_%s_1_kaza.xml.bak" % O, "C:%5CWindows%5Cx", "%00"):
            al(p, "/sil?ad=" + x + K_)
        al(p, "/bosalt?a=1" + K_)
        simdi = {a_: o for a_, o in ozetler(kok).items() if a_ in once}
        bak("/sil ve ?shw clear kullanici dosyalarina dokunmaz", simdi == once and not bizimkiler(v, d))

        print("== program: bozuk istekler")
        n = "_shw_%s_1_govde" % O
        kotu = ["/vur?ad=%s&s=nan" % n, "/vur?ad=%s&s=inf" % n, "/vur?ad=%s&s=1e999" % n, "/vur?ad=x&s=1", "/vur?ad=%s&v=1,2" % n, "/vur?ad=%s&yon=1,2" % n,
                "/vur?ad=%s&es=%s" % (n, ",".join([n] * 101)), "/tani?hucre=a", "/tani?p=1,2,3,4", "/tani?p=" + "_".join(["1,1,1"] * 401), "/tanig?v=1,2", "/tanig?v=", "/tanig?v=a*b", "/tanig?v=1,1,0,0,0*1",
                "/ac?ad=..%2F..%2Fgizli", "/ac?ad=" + "a" * 3000, "/ac?ad=", "/baska", "/", "/kol?ad=x&durum=1", "/kol?ad=%s&durum=1" % n, "/kol?ad=%s&durum=..%%2F..%%2Fgizli" % n, "/kol?", "/bagla?ad=" + n, "/ac?" + "&".join("a%d=1" % i for i in range(80)), "/ac?ad=%0d%0a", "/ac?a%20b=1", "/tani?hucre=" + "9" * 400]
        kotu_yanit = []
        for y in kotu:
            r = al(p, y + ("&" if "?" in y else "?") + "k=" + k)
            if not r.startswith("KOPMA|HATA|") or "Unexpected" in r or re.search(r"[A-Z]:\\|Users|Traceback|AppData", r):
                kotu_yanit.append((y[:60], r[:120]))
        bak("%d bozuk istek duzgun reddedildi %s" % (len(kotu), kotu_yanit), not kotu_yanit)
        g = lambda ek, yol="/durum?x=1" + K_: al(p, yol, ek)
        for ad, ek in (("Origin", "Origin: http://a.com\r\n"), ("Referer", "Referer: http://a.com/\r\n"), ("Sec-Fetch", "Sec-Fetch-Site: cross-site\r\n"), ("tarayici kimligi", "User-Agent: Mozilla/5.0\r\n"), ("cerez", "Cookie: a=1\r\n")):
            bak("tarayici istegi yanitsiz: " + ad, g(ek) == "")
        bak("alan adi oyunu (DNS rebinding) yanitsiz", ham(p, ("GET /durum?x=1%s HTTP/1.1\r\nHost: kotu.example.com:8734\r\n\r\n" % K_).encode()) == "")
        for h in ("Host: 127.0.0.1:8734\r\n", "Host: localhost\r\n", ""):
            if not ham(p, ("GET /durum?x=1%s HTTP/1.1\r\n%s\r\n" % (K_, h)).encode()).startswith("KOPMA|DURUM"):
                bak("oyun istegi: " + h, False)
        bak("oyunun gonderebilecegi basliklar kabul edilir", True)
        bak("POST yanitsiz", ham(p, ("POST /bosalt?a=1%s HTTP/1.1\r\n\r\n" % K_).encode()) == "")
        bak("cok uzun satir yanitsiz", ham(p, b"GET /ac?ad=" + b"a" * 9000 + b" HTTP/1.1\r\n\r\n") == "")
        bak("bitmeyen baslik yanitsiz", ham(p, b"GET /x HTTP/1.1\r\n" + b"a: b\r\n" * 5000) == "")
        bak("ikili cop yanitsiz", ham(p, bytes(range(256)) * 20 + b"\r\n\r\n") == "")
        t = time.time()
        yavas = [socket.create_connection(("127.0.0.1", p), 5) for _ in range(20)]
        for x in yavas:
            x.sendall(b"GET /du")
        r = al(p, "/durum?x=1" + K_)
        bak("20 yavas baglanti varken yanit %.1f sn" % (time.time() - t), r.startswith("KOPMA|DURUM") and time.time() - t < 2)
        time.sleep(5.6)
        kapali = 0
        for x in yavas:
            x.settimeout(1)
            try:
                kapali += x.recv(10) == b""
            except OSError as h:
                kapali += not isinstance(h, socket.timeout)
            x.close()
        bak("yavas baglantilar 5 saniyede kapatildi (%d/20)" % kapali, kapali == 20)

        print("== program: yogun istek")
        sonuc, kilit = [], threading.Lock()

        def yagdir(m):
            for _ in range(m):
                y = al(p, "/rapor?a=1" + K_)
                with kilit:
                    sonuc.append(y)
        t, L = time.time(), [threading.Thread(target=yagdir, args=(100,)) for _ in range(16)]
        [x.start() for x in L], [x.join() for x in L]
        dolu = sum("Too many" in y for y in sonuc)
        time.sleep(1)
        bak("1600 istek %.1f sn: %d sinirlandi, program ayakta" % (time.time() - t, dolu), al(p, "/durum?x=1" + K_).startswith("KOPMA|DURUM"))
        L = [al(p, "/esles?kod=AAAA%d" % i) for i in range(12)]
        bak("eslestirme kodu denemesi sinirli", sum("Wrong" in y for y in L) <= 6 and "Too many" in L[-1])
        for _ in range(60):
            al(p, "/selam?yer=dump"), al(p, "/selam?yer=vehicles")
        bak("/selam yagmuru dosya biriktirmez (%d)" % len(bizimkiler(v, d)), len(bizimkiler(v, d)) <= 4)
        with open(cikti, encoding="utf-8", errors="replace") as f:
            metin = f.read()
        bak("anahtar kayda yazilmaz", k not in metin)
        kod = re.search(r"\?shw pair (\w{4}-\w{4})", metin)
        bak("eslestirme kodu yalniz pencerede", bool(kod))
        dis = [i[4][0] for i in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET) if not i[4][0].startswith("127.")]
        acik = []
        for ip in dis:
            try:
                socket.create_connection((ip, p), 1).close()
                acik.append(ip)
            except OSError:
                pass
        bak("ag adresinden ulasilamaz (%d adres denendi)" % len(dis), not acik)
        try:
            with socket.socket() as s2:
                s2.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                s2.bind(("127.0.0.1", p))
            bak("kapi baskasiyla paylasilmaz", False)
        except OSError:
            bak("kapi baskasiyla paylasilmaz", True)
        ikinci = subprocess.run(PROGRAM + ["--araclar", v, "--port", str(p)], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=20)
        bak("ikinci kopya dosyalara dokunmadan kapanir", ikinci.returncode == 1 and "already be running" in ikinci.stdout and len(os.listdir(os.path.join(kok, "data", K.DEFTERLER))) == 1)

        print("== program: cokme")
        a = al(p, "/ac?ad=test&dump=1" + K_)
        b = al(p, "/ac?ad=test&dump=0" + K_)
        kalan = bizimkiler(v, d)
    finally:
        c.oldur()
    bak("cokunce gecici dosyalar kaldi (%d)" % len(kalan), len(kalan) >= 2 and sorted(bizimkiler(v, d)) == sorted(kalan))
    c = Calisan(v, cikti)
    try:
        time.sleep(.3)
        bak("sonraki acilis yalniz onlari temizledi", not bizimkiler(v, d))
        k2, _ = c.anahtar(v)
        bak("her acilista yeni anahtar", k2 != k and al(c.port, "/durum?x=1" + K_) == "KOPMA|HATA|KEY")
    finally:
        c.oldur()
    simdi = {a_: o for a_, o in ozetler(kok).items() if a_ in once}
    bak("kullanicinin %d dosyasinin hepsi aynen duruyor" % len(once), simdi == once)


def durum_sinamalari(kok):
    """Oyunun durum dosyasi yalnizca okunur; baska dosyaya ulasilamaz, eski ya da yarim dosya kullanilmaz."""
    print("== kol degeri: oyunun durum dosyasi")
    from types import SimpleNamespace
    w = os.path.join(kok, "working", "vehicles")
    os.makedirs(w)
    tam = '<?xml version="1.0"?><vehicle_state><b_0><c_1 output_float="0.7"/></b_0></vehicle_state>'
    for ad, metin in (("5_state.xml", tam), ("6_state.xml", tam[:60]), ("7_state.xml", tam), ("gizli_state.xml", tam)):
        with open(os.path.join(w, ad), "w") as f:
            f.write(metin)
    with open(os.path.join(kok, "9_state.xml"), "w") as f:
        f.write(tam)
    eski = time.time() - 60
    os.utime(os.path.join(w, "7_state.xml"), (eski, eski))
    once, o = ozetler(kok), SimpleNamespace(durum_yolu=w)
    oku = lambda no: K.Atolye.durum_metni(o, no)
    bak("taze durum dosyasi okunur", oku("5") == tam)
    bak("yarim, eski ve olmayan dosya kullanilmaz", not oku("6") and not oku("7") and not oku("8"))
    bak("arac numarasi disinda bir sey kabul edilmez", not any(map(oku, ("", "0", "gizli", "../9", "..\\..\\9", "5_state.xml", "-5", "5 ", "5\n", "\u0665", "5" * 40, "../../9_state.xml#"))))
    bak("durum dosyalarina hic yazilmaz", ozetler(kok) == once)
    b = lambda ad, g=0: SimpleNamespace(ad=ad, govde=g, ham="<c/>")
    a = SimpleNamespace(bloklar=[b("01_block"), b("button_throttle_lever"), b("button_throttle_lever", 1)])
    bak("kol degeri dogru bloga gider", K.kol_oku(a, tam, [1, 2]) == {1: "0.7"})
    kotu = [tam.replace("b_0", "b_4"), tam.replace("c_1", "c_99"), tam.replace('output_float="0.7"', 'button_is_on="true"').replace("c_1", "c_0"), tam[:-3]]
    bak("uymayan durum dosyasi kullanilmaz", all(K.kol_oku(a, x, [1]) is None for x in kotu))
    bak("sayi olmayan deger alinmaz", K.kol_oku(a, tam.replace("0.7", "1&quot;/><x"), [1]) == {1: "0"})


def kopma_sinamalari(kok):
    """Ayni anda carpisan araclar, iptal edilen kopma ve bellek."""
    print("== iki arac ayni anda")
    v, d = ortam(kok)
    kol = '<c d="button_throttle_lever"><o r="1,0,0,0,1,0,0,0,1" sc="6"><vp x="0" y="6" z="0"/></o></c>'
    for ad in ("KolluA", "KolluB"):
        with open(os.path.join(v, ad + ".xml"), "w") as f:
            f.write(K.test_araci().replace("</components>", kol + "</components>"))
    a = K.Atolye(v, TANIM)
    iste = lambda yol: a.yanit(yol + "&k=" + a.anahtar)[0].split("|")
    ac = lambda ad: re.search(r"_shw_\w+", iste("/ac?ad=" + ad)[2])[0]
    vur = lambda x: iste("/vur?ad=%s&s=30&esik=4&yon=0,0,1&v=0,2,5&guc=2&kir=1&kol=1" % x)
    bitir = lambda x: iste("/kol?ad=%s&durum=0" % x)
    for sira in ("AaBb", "ABab", "ABba", "BAab"):
        ad, son = {"a": ac("KolluA"), "b": ac("KolluB")}, {}
        for h in sira:
            son[h] = (vur if h.isupper() else bitir)(ad[h.lower()])
        bak("sira %s: iki arac da kopar" % sira, [son[h][1] for h in "ABab"] == ["KOL", "KOL", "PARCA", "PARCA"] and son["a"][2] == ad["a"] and son["b"][2] == ad["b"])
    x = ac("KolluA")
    vur(x)
    bak("taninmayan aracin istegi baskasininkini bozmaz", bitir("_shw_%s_9999_arac" % a.oturum)[1] == "HATA" and bitir(x)[1] == "PARCA")
    bak("ayni kopma iki kez tamamlanmaz", bitir(x)[1] == "HATA")
    print("== oyun parcalari doguramazsa")
    bak("eski arac yeniden kirilabilir", vur(x)[1] == "KOL" and bitir(x)[1] == "PARCA")
    print("== bellek")
    hepsi = lambda: [len(getattr(a, s, ())) for s in ("acik", "saglam", "kaynak", "birlesik")] + [len(a.yarim or ())]
    for ad in set(a.acik) | set(a.saglam):
        iste("/birak?ad=" + ad)
    bak("birakilan araclar bellekten kalkar %s" % hepsi(), not any(hepsi()))
    adlar = [ac("KolluA") for _ in range(30)]
    vur(adlar[0])
    adlar += [ac("KolluB") for _ in range(30)]
    bak("kullanilan arac boyut yuzunden silinmez (60 arac)", all(x in a.acik for x in adlar) and bitir(adlar[0])[1] == "PARCA" and vur(adlar[1])[1] == "KOL")
    no = lambda x: x.split("_")[3]
    iste("/basla?tut=%s,%s" % (no(adlar[3]), no(adlar[40])))
    bak("yeni dunyada yalniz istenen araclar kalir", set(a.acik) == {adlar[3], adlar[40]} and not a.yarim and vur(adlar[3])[1] == "KOL")
    iste("/basla?tut=")
    bak("hicbiri istenmezse bellek bosalir", not any(hepsi()))
    with open(os.path.join(v, "Buyuk.xml"), "w") as f:
        f.write('<?xml version="1.0" encoding="UTF-8"?><vehicle data_version="3" bodies_id="1"><authors/><bodies><body unique_id="1"><components>'
                + "".join('<c><o r="1,0,0,0,1,0,0,0,1" sc="6"><vp x="%d" y="%d" z="0"/></o></c>' % (n % 200, n // 200) for n in range(25001))
                + "</components></body></bodies><logic_node_links/></vehicle>")
    bak("arac basina 25000 blok siniri isler", "too big" in iste("/ac?ad=Buyuk")[2])
    print("== bagli bolum")
    govde = lambda x0, n: "".join('<c><o r="1,0,0,0,1,0,0,0,1" sc="6"><vp x="%d" y="%d" z="%d"/></o></c>' % (x0 + i % 4, i // 4 % 4, i // 16) for i in range(n))
    metin = ('<?xml version="1.0" encoding="UTF-8"?><vehicle data_version="3" bodies_id="2"><authors/><bodies><body unique_id="1"><components>' + govde(0, 320)
             + '</components></body><body unique_id="2"><components>' + govde(20, 160) + "</components></body></bodies><logic_node_links/></vehicle>")
    butun = K.arac_oku(metin, a.tanimlar)
    g = K.ayri_gruplar(butun)
    es = [a.yeni_ad("tezgah") for _ in g]
    for x, k in zip(es, g):
        tek = K.arac_oku(butun.alt(k).metin(), a.tanimlar)
        K.hazirla(tek)
        a.acik[x] = a.saglam[x] = tek
        a.kaynak[x] = (butun, k, 0)
    kop = lambda: iste("/vur?ad=%s&es=%s&s=30&esik=4&yon=0,0,1&v=0,2,5&guc=2&kir=1" % (es[0], es[1]))
    r = kop()
    bak("bagli bolum hesaba katilir", len(g) == 2 and r[1] == "PARCA" and len(a.birlesik[es[0]][1].bloklar) == 480)
    iste("/birak?ad=" + es[1])
    once = set(a.acik)
    r = kop()
    bak("bagli bolum eksikse yarim enkaz uretilmez", r[1] == "HATA" and "attached part" in r[2] and set(a.acik) == once)
    time.sleep(0.8)                                 # arka plan hazirligi bitsin
    a.kasa.kapat()
    print("== defter yazilamiyor")
    with open(os.path.join(kok, "engel"), "w"):
        pass
    k = K.Kasa(v, d, os.path.join(kok, "engel", "defter"))
    k.yaz("dump", "_shw_%s_1_kaza" % k.oturum, "x")
    bak("kullanici uyarilir, calismaya devam eder", getattr(k, "uyarildi", False) and len(bizimkiler(d)) == 1)
    k.temizle()
    bak("kapanista dosyasi yine silinir", not bizimkiler(v, d))


for is_ in (kasa_sinamalari, durum_sinamalari, kopma_sinamalari, program_sinamalari):
    g = tempfile.mkdtemp(prefix="shw_sinama_")
    try:
        is_(g)
    finally:
        shutil.rmtree(g, ignore_errors=True)
print("KALAN HATA", hata)
sys.exit(bool(hata))
