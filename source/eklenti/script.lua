-- Shatterworks - Stormworks break-apart mod (oyun tarafi)
-- Carpmayi olcer, yardimci programa bildirir, donen parcalari eski aracin yerine koyar.

local KAPI = 8734          -- kopma_yardimci.py ile ayni olmali
local SILAH = {
	HASAR_ESIGI = 50,  -- carpma olmadan (mermi vb.) kopma icin bir noktadaki toplam hasar
	PATLAMA_ESIGI = 150,  -- hasar daginik cok bloga yayildiysa: 3 karedeki toplam hasar
	PATLAMA_BLOK = 8,  -- oyunda olculdu: patlama vurdugu her bloga yalniz 1-3 hasar verir (kucuk HE 18-45, roket 870 blok)
	MERMI = 6,  -- oyunda olculdu: tufek mermisi 1 hasar, 7 karede bir. Ayni yere bu kadar birikince delik acilir
	BOMBA = 2500,  -- bundan cok toplam hasar araci boler, azi yalniz vurulan yeri koparir
}
local BEKLEME = 90         -- yeni dogan aracin korumali suresi (tik, 60 = 1 sn)
local EN_COK_PARCA = 120   -- dunyada ayni anda duran en cok kopmus parca
local EN_COK_KIRINTI = 230  -- dunyada ayni anda duran en cok kucuk kirinti
local SAKLAMA = 3000       -- asil arac enkazin bu kadar ustunde bekler (metre)
local YANGIN_SURESI = 7200 -- aktarilan yangin en cok bu kadar yanar (tik)
local ZAMAN_ASIMI = 900    -- parcalarin yuklenmesi icin en uzun sure (tik)

g_savedata = { esik = 4, guc = 2, savur = 1, kirinti = 5, yangin = 3, silah = 1, otomatik = true, ayar = 9, idler = {}, sakli = {} }

local tik = 0
local araclar = {}         -- izlenen araclar: id -> durum
local parcalar = {}        -- kopmus parcalar, eskiden yeniye
local yuklu = {}           -- onVehicleLoad gelmis araclar
local bekleyen = {}        -- yanit beklenen istekler
local dugme_isleri = {}    -- kopmadan sonra durumu denetlenecek dugmeler
local alan_gorulen = {}
local basis_raporu = 0
local degisimler = {}      -- suren arac degisimleri
local taninacak = {}       -- tezgahtan birakilmis, henuz taninmamis araclar
local hasar_sirasi = {}    -- yeni parcalara yeniden uygulanacak hasarlar
local yanginlar = {}       -- arac -> bu eklentinin surdurdugu yanginlar
-- Yardimci programin oturum anahtari: program onu gecici bir arac dosyasindaki dugme adlarina yazar, biz okuruz.
-- .dump = true ise gecici dosyalar modun kendi klasorunde durur.
local sonda = { asama = "bekle", sonraki = 60 }
local anahtar                                            -- her istege eklenir; g_savedata'ya hic yazilmaz
local anahtarsiz = {}      -- anahtar gelmeden yapilan istekler
local basladi = false      -- yardimci program bu dunyanin acildigini ogrendi mi
local silinecek = {}       -- yuklenince gecici dosyasi silinecek araclar
local en_cok_deneme = 0
local yolcular = {}        -- enkaza gecirilen, gectigi henuz dogrulanmamis kisiler
local cisimler = {}        -- yeni kopan parcalarin kaba sekli: ic ice gecmesinler
local ucanlar = {}         -- havada savrulan parca ve kirintilar
local yerler = {}          -- yeni kopmalar: duran buyuk parcalardan gercek yer yuksekligi ogrenilir
local agirlar = {}         -- yeni kopan buyuk parcalar ve govde: yerin altina dusen var mi diye izlenir
local bekletilen = {}      -- carpmis, parcalari hazirlanan araclar: o arada yere gomulmesinler
local inisler = {}         -- yere yavasca indirilen kucuk parcalar
local inenler = {}         -- yeni inen kucuk parcalar: topraga gomulen var mi diye izlenir
local kirinti_grup = {}    -- dogmus, henuz sacilmamis kirintilar
local kirinti_liste = {}   -- yerdeki kirintilar, eskiden yeniye
-- Oyunun hizi: her tasima emri oyuna pahali; oyun yavaslayinca seviye artar, emirler seyreklesir
local kare_ms, kare_ort, seviye, seviye_tik = nil, 17, 0, 0
local sakin = 0            -- kalabalik kopmada buyuk parcalar bu ana kadar iki karede bir tasinir: birbirinden daha iyi ayriliyorlar
local kare_akis = 17      -- kare_ort gibi, ama tek bir uzun kare (kopma ani) oyunu yavas saydirmaz
local kare_olc                                           -- carpmadan sonraki saniyelerin suresi (kayit icin)
local ARA_PARCA = { [0] = 1, 1, 2, 2, 3, 4 }             -- parca kac karede bir tasinir
local ARA_KIRINTI = { [0] = 1, 2, 3, 5, 8, 10 }
local sifirla = {}         -- tezgaha donunce onarilacak araclar
local korunan = {}         -- kopma aninda oturanlar: dunyanin altina dusen olursa enkazin yanina alinir
local donusler = {}        -- biri tezgaha donen, ayri parcalardan olusan araclar
local vurma_sirasi = {}    -- ayni anda cok ekstra parca carparsa sirayla kopsunlar
local suren_vurma = 0
local KILIT_UZAK = 30      -- askili parca tasarimdaki yerinden bu kadar (metre) uzaklasmadikca kilitli sayilir
local EN_AZ_EK = 8          -- ekstra parca bundan az bloksa kendi basina kirilmaz
local EN_COK_ES = 3
local grup_bekleyen = {}   -- birakilmis, henuz taninmamis cok parcali araclar
local EN_COK_GRUP = 60
local izlenen = {}         -- titreme olcumu yapilan parcalar
local sayac = 0

local function yaz(metin, kisi) server.announce("[Shatterworks]", metin, kisi or -1) end

local function kodla(s)
	return (tostring(s):gsub("[^%w%-_%.,]", function(c) return string.format("%%%02X", string.byte(c)) end))
end

local function bol(s, ayrac)
	local t = {}
	for p in (s .. ayrac):gmatch("(.-)%" .. ayrac) do t[#t + 1] = p end
	return t
end

local function gonder(yol, is, hata, yeniden)
	sayac = sayac + 1
	local istek = yol .. (yol:find("?", 1, true) and "&" or "?") .. "n=" .. sayac .. (anahtar and "&k=" .. anahtar or "")
	bekleyen[istek] = { is = is, hata = hata, son = tik + 600, yol = yol, yeniden = yeniden }
	server.httpGet(KAPI, istek)
end

-- Yardimci programa istek; bitince is(alanlar) ya da olmazsa hata(neden) cagrilir
local function iste(yol, is, hata)
	if anahtar and basladi then return gonder(yol, is, hata) end
	if yol:find("/rapor", 1, true) == 1 or yol:find("/sil", 1, true) == 1 then return end      -- bekletmeye degmez
	if sonda.kod and sonda.asama == "bekle" or #anahtarsiz >= 50 then return hata(sonda.neden or "The helper program is not connected yet") end
	anahtarsiz[#anahtarsiz + 1] = { yol = yol, is = is, hata = hata, son = tik + 600 }
	if sonda.asama == "bekle" and sonda.neden then sonda.sonraki = tik end      -- program yeni acilmis olabilir: hemen dene
end

function httpReply(port, istek, yanit)
	if port ~= KAPI then return end
	local b = bekleyen[istek]
	if not b then return end
	bekleyen[istek] = nil
	local a = bol(tostring(yanit), "|")
	if a[1] ~= "KOPMA" then
		b.hata("Could not reach the helper program. Is Shatterworks.exe running? The download link is on the Workshop page. (" .. tostring(yanit):sub(1, 60) .. ")")
	elseif a[2] == "HATA" and a[3] == "KEY" and not b.yeniden then
		-- Yardimci program yeniden acilmis: yeni anahtari al, istegi bir kez daha dene
		if anahtar and istek:find(anahtar, 1, true) then anahtar = nil sonda = { asama = "bekle", sonraki = tik, dump = sonda.dump } end
		anahtarsiz[#anahtarsiz + 1] = { yol = b.yol, is = b.is, hata = b.hata, son = tik + 600, yeniden = true }
	elseif a[2] == "HATA" then
		b.hata(a[3] or "?")
	else
		b.is(a)
	end
end

local function dosya_sil(ad) iste("/sil?ad=" .. kodla(ad), function() end, function() end) end

local function dump_eki() return sonda.dump and "&dump=1" or "" end

-------------------------------------------------------------------- MATRIS
-- Donusu m'den, konumu (x,y,z) olan yeni matris
local function konumla(m, x, y, z)
	local r = {}
	for i = 1, 16 do r[i] = m[i] end
	r[13], r[14], r[15] = x, y, z
	return r
end

local function blok_konumu(id, v)
	local m, ok = server.getVehiclePos(id)
	local n, ok2 = server.getVehiclePos(id, v[1], v[2], v[3])
	if not (ok and ok2) then return nil end
	local x, y, z = matrix.position(n)
	return konumla(m, x, y, z), m
end

local function mesafe(a, b)
	local x, y, z = matrix.position(a)
	local p, q, r = matrix.position(b)
	return math.sqrt((x - p) ^ 2 + (y - q) ^ 2 + (z - r) ^ 2)
end

-------------------------------------------------------------------- ARAC IZLEME
local function kaydet_id(id) g_savedata.idler[tostring(id)] = true end

local function yangin_sil(id)
	for _, y in ipairs(yanginlar[id] or {}) do server.despawnObject(y.nesne, true) end
	yanginlar[id] = nil
end

local function sil(id)
	yangin_sil(id)
	SILAH.npc_temizle(id)
	server.despawnVehicle(id, true)
	g_savedata.idler[tostring(id)] = nil
	araclar[id], yuklu[id] = nil, nil
	SILAH.enkaz_sil(id)
end

-- Yardimci programin bellekte tuttugu araclar. Oyunda hicbir seyin kullanmadigi ad iki bakista ust uste bosta gorulurse biraktirilir.
local acik_adlar = {}
local function birak_tik()
	if tik % 120 ~= 0 or not anahtar then return end
	local dolu, n = {}, 0
	for _, a in pairs(araclar) do dolu[a.ad or ""] = true end
	for _, k in pairs(g_savedata.sakli) do if k.ad then dolu[k.ad] = true end end      -- tezgaha donunce saglam haliyle gerekir
	for _, d in ipairs(degisimler) do dolu[d.ad or ""] = true end
	for ad, bos in pairs(acik_adlar) do
		if dolu[ad] then acik_adlar[ad] = 0
		elseif bos < 1 then acik_adlar[ad] = bos + 1
		elseif n < 5 then
			n = n + 1
			acik_adlar[ad] = nil
			iste("/birak?ad=" .. kodla(ad), function() end, function(neden)
				if tostring(neden):lower():find("busy", 1, true) then acik_adlar[ad] = 0 end      -- sonra yeniden dene
			end)
		end
	end
end

-- kok: saglam aracin adi, birakildigi yer ve kopan butun parcalari
local function izle(id, ad, etiket, kok)
	if ad then acik_adlar[ad] = 0 end
	araclar[id] = { ad = ad, etiket = etiket, kok = kok or { ad = ad, etiket = etiket, parcalar = {} },
		toplam = {}, sagir = 0, korumali = tik + BEKLEME, iz = {}, hasar = {}, mermi = {}, basim = {} }
end

local function dogur(kisi, ad, yukseklik)
	iste("/ac?ad=" .. kodla(ad) .. dump_eki(), function(a)
		local m, ok = server.getPlayerPos(kisi)
		if not ok then return yaz("Could not read the player position", kisi) end
		local x, y, z = matrix.position(m)
		local id, oldu = server.spawnVehicle(matrix.translation(x + 10, y + tonumber(a[6]) + 0.5 + yukseklik, z), a[3])
		if not oldu then
			dosya_sil(a[3])
			return yaz("The game could not open the vehicle file: " .. a[3], kisi)
		end
		silinecek[id] = a[3]
		kaydet_id(id)
		izle(id, a[3], a[4])
		yaz(a[4] .. " spawned (" .. a[5] .. " blocks). Break threshold: " .. g_savedata.esik .. " m/s", kisi)
	end, function(n) yaz(n, kisi) end)
end

-------------------------------------------------------------------- TEZGAHA DONUS
-- Haritadaki "tezgaha gotur" yalnizca oyuncunun biraktigi asil aracta calisir. O yuzden asil arac
-- silinmez: enkazin cok ustunde bekletilir, haritadaki simgesi enkazla birlikte gezer.
local ARA_YUKSEKLIK = 60
-- Askiyla birbirine kilitli araclar ancak ayni anda, ayni miktarda tasinabilir; biri tek basina
-- cekilirse oyunun fizigi patlayip hepsini (icindekiyle birlikte) dunyanin disina firlatiyor.
local function takim_tasi(id, kok, x, y, z)
	local function tasi(e, m)
		if server.getVehicleSimulating(e) then server.moveVehicle(e, m) else server.setVehiclePos(e, m) end
	end
	kok.y = y
	tasi(id, konumla(kok.yer, x, y, z))
	for _, e in ipairs(kok.takim) do
		local k = g_savedata.sakli[tostring(e)]
		if k and k.lider == id then
			k.y, k.asama, k.bas, k.olculdu = k.yer[14] + y - kok.yer[14], kok.asama, kok.bas, kok.olculdu
			tasi(e, konumla(k.yer, k.yer[13] + x - kok.yer[13], k.y, k.yer[15] + z - kok.yer[15]))
		end
	end
end

local function lideri_var(kok)
	if kok.lider and not g_savedata.sakli[tostring(kok.lider)] then kok.lider = nil end
	return kok.lider ~= nil
end

local function sakla(id, kok, lider)
	kok.lider = lider
	local m = server.getVehiclePos(id)
	local x, y, z = matrix.position(m)
	-- Once az yukarida bekler; ancak icinde kimse kalmadigi dogrulaninca 3 km yukari cikar
	kok.yer, kok.asama, kok.temiz, kok.deneme = konumla(m, x, y, z), 1, 0, 0
	kok.y, kok.bas = y + ARA_YUKSEKLIK, tik
	araclar[id] = nil
	yangin_sil(id)
	g_savedata.sakli[tostring(id)] = kok
	server.setVehicleInvulnerable(id, true)
	server.moveVehicle(id, konumla(m, x, kok.y, z))
end

-- Kisi hangi aracta? (bilinmiyorsa nil)
local function kisinin_araci(kim)
	local v, ok = server.getCharacterVehicle(kim)
	if ok and v and v > 0 then return v end
end

-- Bu aracta oturan oyuncular ve gecirilmeyi bekleyen kisiler
local function icindekiler(id)
	local liste, var = {}, {}
	for _, o in pairs(server.getPlayers() or {}) do
		local kim, ok = server.getPlayerCharacterID(o.id)
		if ok and kim and kisinin_araci(kim) == id then
			liste[#liste + 1] = { kim = kim, oyuncu = o.id }
			var[kim] = true
		end
	end
	for _, y in ipairs(yolcular) do
		if not var[y.kim] and not SILAH.npc(y.kim) and kisinin_araci(y.kim) == id then
			liste[#liste + 1] = { kim = y.kim }
			var[y.kim] = true
		end
	end
	return liste
end

local function yolcu_ekle(kim, e, pos)
	for i = #yolcular, 1, -1 do if yolcular[i].kim == kim then table.remove(yolcular, i) end end
	local n = SILAH.npc(kim)
	if n then n.a, n.x, n.y, n.z, n.bekler = e, pos.x, pos.y, pos.z, true end
	local kaynak = kisinin_araci(kim)
	server.setSeated(kim, e, pos.x, pos.y, pos.z)
	yolcular[#yolcular + 1] = { kim = kim, kaynak = kaynak, arac = e, x = pos.x, y = pos.y, z = pos.z, bas_tik = tik, son = tik + 60, deneme = 1 }
end

-- Gectigi dogrulanana kadar her tik yeniden oturt
local function yolcu_tik()
	for i = #yolcular, 1, -1 do
		local y = yolcular[i]
		local v = kisinin_araci(y.kim)
		local oturdu = v == y.arac
		if v and not oturdu and v ~= y.kaynak then             -- bu arada baska bir araca binmis: geri cekme
			table.remove(yolcular, i)
			local n = SILAH.npc(y.kim)
			if n then n.a, n.bekler, n.yeni = v, nil, nil end
		elseif oturdu or tik > y.son then
			table.remove(yolcular, i)
			local n = SILAH.npc(y.kim)
			if n then n.bekler = nil end
			if n and n.yeni then
				if oturdu then n.yeni = nil else SILAH.npc_sil(y.kim) SILAH.npc_olmadi = SILAH.npc_olmadi + 1 end
			end
		elseif tik > y.bas_tik then
			y.deneme = y.deneme + 1
			en_cok_deneme = math.max(en_cok_deneme, y.deneme)
			-- Israr eden olursa once koltugun yanina isinla, sonraki tikte oturt
			if y.deneme % 10 == 0 then
				local m, ok = server.getVehiclePos(y.arac, y.x, y.y, y.z)
				if ok then server.setObjectPos(y.kim, m) end
			else
				server.setSeated(y.kim, y.arac, y.x, y.y, y.z)
			end
		end
	end
end

-- Koltuklara oturtulan NPC'ler (?shw npc). Kopmada koltuklariyla birlikte kopan parcaya gecerler.
-- g_savedata.npc: nesne -> { a = oturdugu arac, kok = oyuncunun biraktigi asil arac, x, y, z = koltugun tasarimdaki yeri }
SILAH.npc_sira, SILAH.npc_olmadi = {}, 0
SILAH.KIYAFET = { 11, 11, 11, 6, 6, 1, 1, 5, 7, 8, 9 }
function SILAH.npc_yaz(n) return n .. (n == 1 and " NPC" or " NPCs") end
function SILAH.npc(kim) return g_savedata.npc and g_savedata.npc[tostring(kim)] end
function SILAH.npc_sil(kim)
	g_savedata.npc[tostring(kim)] = nil
	for i = #yolcular, 1, -1 do if yolcular[i].kim == kim then table.remove(yolcular, i) end end
	for _, o in pairs(server.getPlayers() or {}) do if server.getPlayerCharacterID(o.id) == kim then return end end      -- numara bir oyuncununsa dokunma
	server.despawnObject(kim, true)
end
-- id: kalkan arac (nil: hepsi). Iceride oturanlar ve o aractan dusmus olanlar gider
function SILAH.npc_temizle(id)
	local l = {}
	for k, n in pairs(g_savedata.npc or {}) do
		local v = id and n.kok ~= id and n.a == id and kisinin_araci(tonumber(k))
		if v and v ~= id and not n.bekler then n.a = v                       -- coktan baska araca gecmis
		elseif not id or n.a == id or n.kok == id then l[#l + 1] = tonumber(k) end
	end
	for _, k in ipairs(l) do SILAH.npc_sil(k) end
	for i = #SILAH.npc_sira, 1, -1 do
		local n = SILAH.npc_sira[i]
		if not id or n.a == id or n.kok == id then table.remove(SILAH.npc_sira, i) end
	end
	return #l
end
function SILAH.oyuncu_koltugu(id, m)
	for _, o in ipairs(icindekiler(id)) do
		local p, ok = server.getObjectPos(o.kim)
		if ok and mesafe(p, m) < 0.8 then return true end
	end
	return false
end
function SILAH.npc_tik()
	SILAH.npc_can_tik()
	SILAH.npc_ucus_tik()
	local n = SILAH.npc_sira[1]
	if n and tik >= n.bas and tik % 2 == 0 then                            -- 118 koltuklu ucakta oyun takilmasin: iki karede bir kisi
		table.remove(SILAH.npc_sira, 1)
		local a = araclar[n.a]
		local m, ok = server.getVehiclePos(n.a, n.x, n.y, n.z)
		if a and not a.mesgul and yuklu[n.a] and ok and not SILAH.oyuncu_koltugu(n.a, m) then
			local kim, oldu = server.spawnCharacter(m, SILAH.KIYAFET[math.random(#SILAH.KIYAFET)])
			if oldu and kim then
				g_savedata.npc[tostring(kim)] = { a = n.a, kok = n.kok, x = n.x, y = n.y, z = n.z, yeni = true }
				server.setCharacterData(kim, 100, true, false)
				yolcu_ekle(kim, n.a, n)
			else
				SILAH.npc_olmadi = SILAH.npc_olmadi + 1
			end
		end
	end
	if SILAH.npc_olmadi > 0 and not n and #yolcular == 0 then
		yaz(SILAH.npc_yaz(SILAH.npc_olmadi) .. " could not be seated")
		SILAH.npc_olmadi = 0
	end
	if tik % 60 == 0 then
		for k, q in pairs(g_savedata.npc or {}) do
			local v = not q.bekler and kisinin_araci(tonumber(k))
			if q.tekrar and not v then
				if yuklu[q.tekrar] then q.a = q.tekrar q.tekrar = nil yolcu_ekle(tonumber(k), q.a, { x = q.x, y = q.y, z = q.z }) end
			elseif not q.bekler then q.a, q.tekrar, q.yeni = v, nil, nil end
		end
	end
end
-- NPC'ye zarar: can 0 olursa olur. Kopmada once yerine oturur, sonra yaralanir (olen kisi koltuga oturtulamayabilir)
function SILAH.npc_yarala(kim, n, can)
	if n.olu then return end
	local b = server.getCharacterData(kim)
	can = math.max(0, math.floor(math.min(can, b and b.hp or 100)))
	n.olu = can <= 0 or nil
	server.setCharacterData(kim, can, true, false)
end
-- Mermi, patlama ve darbe, 2 metre yakinindaki NPC'yi yaralar. Hasar olaylari bir karede toplanip bir kez islenir
SILAH.npc_vurus, SILAH.bos = {}, {}
function SILAH.npc_vuruldu(id, x, y, z, miktar)
	if miktar < 3 or SILAH.enkaz[id] or not next(g_savedata.npc or {}) then return end
	local l = SILAH.npc_vurus[id] or {}
	SILAH.npc_vurus[id] = l
	if #l < 60 then l[#l + 1] = { x, y, z, miktar } end
end
function SILAH.npc_can_tik()
	for k, n in pairs(g_savedata.npc or {}) do
		local kim = tonumber(k)
		if n.can and not n.bekler and not n.tekrar then
			SILAH.npc_yarala(kim, n, n.can)
			if n.uc and n.olu then SILAH.npc_firlat(kim, n.uc) end
			n.can, n.uc = nil, nil
		end
		local zarar = 0
		for _, v in ipairs(not n.olu and SILAH.npc_vurus[n.a or 0] or SILAH.bos) do
			local u = math.sqrt((v[1] - n.x) ^ 2 + (v[2] - n.y) ^ 2 + (v[3] - n.z) ^ 2)
			if u < 8 then zarar = zarar + v[4] * 3 * (1 - u / 8) end
		end
		if zarar >= 1 and kisinin_araci(kim) == n.a then
			local b = server.getCharacterData(kim)
			SILAH.npc_yarala(kim, n, (b and b.hp or 100) - zarar)
		end
	end
	SILAH.npc_vurus = {}
end
-- Yeniden yuklenecek aractaki NPC'ler de geri oturtulsun
function SILAH.npc_oturanlar(id, liste, gecen)
	for k, n in pairs(g_savedata.npc or {}) do
		local kim = tonumber(k)
		if not gecen[kim] and kisinin_araci(kim) == id then
			gecen[kim] = true
			liste[#liste + 1] = { kim = kim, pos = { x = n.x, y = n.y, z = n.z } }
		end
	end
end
-- Kopma: her NPC koltugunun gittigi parcaya. Koltugu yok olduysa oldugu yerde disari duser
function SILAH.npc_aktar(d, koltuklar, eskide, gecen)
	if not next(g_savedata.npc or {}) then return end
	for _, k in pairs(koltuklar) do                                       -- biri onu baska koltuga oturtmus olabilir
		local n = k.pos and k.seated_id and SILAH.npc(k.seated_id)
		if n and eskide(kisinin_araci(k.seated_id)) then n.x, n.y, n.z = k.pos.x, k.pos.y, k.pos.z end
	end
	local dolu, onceki = {}, nil
	-- Kurtulma sansi gercekteki gibi hiza bagli: 10 m/s %83, 15 m/s %65, 20 m/s %40, 30 m/s %8, 36 m/s ve ustu %3. Kurtulan da hiza gore yaralanir
	local hiz, carpma = SILAH.npc_siddet(d), not (d.zaman and d.zaman.isabet)
	local sans = math.max(0.03, 1 / (1 + math.exp((hiz - 18) / 5)))
	local kisi, sag = 0, 0
	for k, n in pairs(g_savedata.npc) do
		local kim = tonumber(k)
		gecen[kim] = true
		local v = kisinin_araci(kim)
		if not n.bekler then n.a = v end                                  -- olup koltuktan dusen, eski aracla birlikte silinmesin
		if eskide(v) or not v and n.bekler and eskide(n.a) then
			local eski = v or n.a
			d.npc = true
			n.kok, n.yeni = d.kok.oyuncu, nil
			local function dene(e)
				local yer = e .. ":" .. n.x .. ":" .. n.y .. ":" .. n.z
				if dolu[yer] then return end
				local _, var = server.getVehicleSeat(e, n.x, n.y, n.z)
				if not var then return end
				dolu[yer], onceki = true, e
				yolcu_ekle(kim, e, { x = n.x, y = n.y, z = n.z })
				return true
			end
			local oldu = onceki and dene(onceki)                              -- yan yana koltuklar cogu zaman ayni parcada
			for _, e in ipairs(oldu and {} or d.idler) do
				if e ~= onceki and dene(e) then oldu = true break end
			end
			if not oldu then
				for i = #yolcular, 1, -1 do if yolcular[i].kim == kim then table.remove(yolcular, i) end end
				n.a, n.bekler = nil, nil
				local m, ok = server.getVehiclePos(eski, n.x, n.y, n.z)
				if ok then server.setObjectPos(kim, konumla(m, m[13], m[14] + 1, m[15])) end
			end
			if carpma and not n.olu then
				kisi = kisi + 1
				local yasar = math.random() < sans * (oldu and 1 or 0.5)      -- disari savrulanin sansi yari yariya
				n.can = yasar and math.max(10, 100 - hiz * (1 + 2.5 * math.random())) or 0
				if yasar then sag = sag + 1 end
				if not oldu then SILAH.npc_firlat(kim, SILAH.npc_hiz(d)) elseif not yasar then n.uc = SILAH.npc_hiz(d, n.a) end
			end
		end
	end
	if kisi > 0 and g_savedata.mesaj then yaz(sag .. " of " .. SILAH.npc_yaz(kisi) .. " survived") end
end
-- Asil arac yukari cikmadan NPC'ler de inmis olsun; yarim saniyede inmeyen silinir, kopma geri alinmaz
function SILAH.npc_bekle(id, kok)
	if kok.asama ~= 1 or not next(g_savedata.npc or {}) then return false end
	kok.npc_son = kok.npc_son or tik + 30
	local eski, l = { [id] = true }, {}
	for _, e in ipairs(kok.takim or {}) do eski[e] = true end
	for k in pairs(g_savedata.npc) do
		if eski[kisinin_araci(tonumber(k)) or 0] then l[#l + 1] = tonumber(k) end
	end
	if tik <= kok.npc_son then return #l > 0 end
	for _, k in ipairs(l) do SILAH.npc_sil(k) end
	return false
end

local function enkaz_sil(kok)
	for _, e in ipairs(kok.parcalar) do sil(e) end
	if kok.govde then sil(kok.govde) end
	kok.parcalar, kok.govde = {}, nil
end

local function tezgaha_dondu(id, kok)
	SILAH.npc_temizle(id)
	g_savedata.sakli[tostring(id)] = nil
	enkaz_sil(kok)
	server.setVehicleInvulnerable(id, false)
	izle(id, kok.ad, kok.etiket, { ad = kok.ad, etiket = kok.etiket, parcalar = {}, oyuncu = id, grup = kok.grup, sira = kok.sira, ek = kok.ek, kucuk = kok.kucuk, kilitli = kok.kilitli })
	araclar[id].korumali = tik + 300
	sifirla[id] = tik + 30
	yaz(kok.etiket .. " returned to the workbench, wreckage removed")
end

-- Ayri parcalardan olusan aracin bir parcasi tezgaha alindi: yukarida bekleyen esleri de yanina gelsin
local function donus_ekle(id, kok)
	if not kok or not kok.grup then return end
	if kok.takim or kok.lider then donusler[#donusler + 1] = { id = id, grup = kok.grup, son = tik } end      -- kilitliler beklemeden
	donusler[#donusler + 1] = { id = id, grup = kok.grup, son = tik + 15 }
end

local function donus_tik()
	for i = #donusler, 1, -1 do
		local t = donusler[i]
		if tik >= t.son then
			table.remove(donusler, i)
			local ilk, var = server.getVehiclePos(t.id, 0, 0, 0)
			for _, e in ipairs(var and t.grup or {}) do
				local kok = g_savedata.sakli[tostring(e)]
				local sifir, var2 = server.getVehiclePos(e, 0, 0, 0)
				if e ~= t.id and kok and var2 then
					-- Tasarimdaki ayni yere: iki aracin sifir noktasi ust uste gelsin
					local hedef = matrix.multiply(matrix.multiply(ilk, matrix.invert(sifir)), (server.getVehiclePos(e)))
					tezgaha_dondu(e, kok)
					if server.getVehicleSimulating(e) then server.moveVehicle(e, hedef) else server.setVehiclePos(e, hedef) end
				end
			end
		end
	end
end

-- Oturan kisi enkaza gecirilemedi: kopmayi geri al, araci eski yerine koy
local function geri_koy(id, kok)
	g_savedata.sakli[tostring(id)] = nil
	enkaz_sil(kok)
	server.moveVehicle(id, kok.yer)
	for _, e in ipairs(kok.takim or {}) do
		local k = g_savedata.sakli[tostring(e)]
		if k and k.lider == id then
			g_savedata.sakli[tostring(e)] = nil
			server.moveVehicle(e, k.yer)
			server.setVehicleInvulnerable(e, false)
			izle(e, k.ad, k.etiket, { ad = k.ad, etiket = k.etiket, parcalar = {}, oyuncu = e, grup = k.grup, sira = k.sira, ek = k.ek, kucuk = k.kucuk, kilitli = k.kilitli })
			araclar[e].korumali = tik + 120
		end
	end
	server.setVehicleInvulnerable(id, false)
	izle(id, kok.ad, kok.etiket, { ad = kok.ad, etiket = kok.etiket, parcalar = {}, oyuncu = id, grup = kok.grup, sira = kok.sira, ek = kok.ek, kucuk = kok.kucuk, kilitli = kok.kilitli })
	araclar[id].korumali = tik + 120
	yaz("Break undone: the person inside could not be moved to the wreckage")
	iste("/rapor?geri_alindi=1&deneme=" .. kok.deneme, function() end, function() end)
end

-- Asil arac, icinde biri varken asla yukari cikmaz
local function bosalma_tik()
	for anahtar, kok in pairs(g_savedata.sakli) do
		local id = tonumber(anahtar)
		if not lideri_var(kok) and (kok.asama == 1 or tik % 5 == 0) and tik > kok.bas and server.getVehicleSimulating(id) then
			local ic = icindekiler(id)
			for _, e in ipairs(kok.takim or {}) do
				for _, k in ipairs(icindekiler(e)) do ic[#ic + 1] = k end
			end
			if #ic == 0 and SILAH.npc_bekle(id, kok) then
				kok.temiz = 0
			elseif #ic == 0 then
				kok.temiz = (kok.temiz or 0) + 1
				if kok.asama == 1 and kok.temiz >= 3 then
					kok.asama, kok.olculdu, kok.bas = 2, nil, tik
					kok.y = kok.yer[14] + SAKLAMA + (kok.sira or 0) * 80      -- esler yukarida carpismasin
					if kok.takim then takim_tasi(id, kok, kok.yer[13], kok.y, kok.yer[15])
					else server.moveVehicle(id, matrix.translation(kok.yer[13], kok.y, kok.yer[15])) end
				end
			else
				kok.temiz, kok.deneme = 0, (kok.deneme or 0) + 1
				if kok.asama ~= 1 and kok.yer then        -- yukaridayken birine rastlandi: hemen indir
					kok.asama, kok.deneme, kok.bas = 1, 1, tik
					kok.y = kok.yer[14] + ARA_YUKSEKLIK
				end
				if kok.yer and kok.deneme > 45 then
					geri_koy(id, kok)
					return
				end
				if kok.takim then takim_tasi(id, kok, kok.yer[13], kok.y, kok.yer[15])
				elseif kok.yer then server.moveVehicle(id, konumla(kok.yer, kok.yer[13], kok.y, kok.yer[15])) end
				for _, k in ipairs(ic) do
					local bekliyor = false
					for _, y in ipairs(yolcular) do bekliyor = bekliyor or y.kim == k.kim end
					local bilgi = not bekliyor and kok.govde and server.getVehicleComponents(kok.govde)
					for _, koltuk in pairs(bilgi and bilgi.components and bilgi.components.seats or {}) do
						yolcu_ekle(k.kim, kok.govde, koltuk.pos)
						break
					end
				end
			end
		end
	end
end

local function sakli_tik()
	if tik % 5 ~= 0 then return end
	for anahtar, kok in pairs(g_savedata.sakli) do
		local id = tonumber(anahtar)
		local m, ok = server.getVehiclePos(id)
		if not ok then
			g_savedata.sakli[anahtar] = nil
			enkaz_sil(kok)
			break
		end
		local x, y, z = matrix.position(m)
		if lideri_var(kok) then                          -- lideriyle birlikte tasinir; yalnizca oyuncu aldi mi diye bak
			if kok.asama ~= 1 and tik > kok.bas + 60 and y < kok.y - 1000 then
				tezgaha_dondu(id, kok)
				donus_ekle(id, kok)
				break
			end
			goto sonraki
		end
		if kok.asama == 1 or tik < kok.bas + 5 then      -- daha yukari cikmadi / yeni cikti
			if kok.asama == 1 and kok.takim then takim_tasi(id, kok, kok.yer[13], kok.y, kok.yer[15])
			elseif kok.asama == 1 then server.moveVehicle(id, konumla(kok.yer, kok.yer[13], kok.y, kok.yer[15])) end
			goto sonraki
		end
		if not kok.olculdu then            -- oyun daha alcakta tuttuysa o yuksekligi benimse
			kok.olculdu = true
			if math.abs(y - kok.y) > 200 then kok.y = y end
		elseif y < kok.y - 1000 then       -- olay gelmese de asagi indirilmisse oyuncu almistir
			tezgaha_dondu(id, kok)
			donus_ekle(id, kok)
			break
		end
		if kok.govde then
			local g, var = server.getVehiclePos(kok.govde)
			if var then x, _, z = matrix.position(g) end
		end
		local hx, _, hz = matrix.position(m)
		if kok.takim then
			if server.getVehicleSimulating(id) or math.abs(hx - x) + math.abs(hz - z) > 25 then takim_tasi(id, kok, x, kok.y, z) end
		elseif server.getVehicleSimulating(id) then
			server.moveVehicle(id, matrix.translation(x, kok.y, z))
		elseif math.abs(hx - x) + math.abs(hz - z) > 25 then
			server.setVehiclePos(id, matrix.translation(x, kok.y, z))
		end
		::sonraki::
	end
	for id, t in pairs(sifirla) do
		if tik >= t then
			sifirla[id] = nil
			server.resetVehicleState(id)
			break
		end
	end
end

-- Tezgahtan birakilan araci yardimci programa tanit
local function tani(id, t)
	local bilgi, ok = server.getVehicleComponents(id)
	if not ok or not bilgi then return end
	local p = {}
	for _, tur in ipairs({ "seats", "buttons", "batteries", "tanks", "signs", "dials", "guns", "hoppers", "rope_hooks" }) do
		for _, k in pairs(bilgi.components and bilgi.components[tur] or {}) do
			if #p < 60 and k.pos then p[#p + 1] = string.format("%d,%d,%d", math.floor(k.pos.x), math.floor(k.pos.y), math.floor(k.pos.z)) end
		end
	end
	t.bekliyor = true
	iste(string.format("/tani?hucre=%.0f&kutle=%.2f&p=%s", bilgi.voxels or 0, bilgi.mass or 0, table.concat(p, "_")), function(a)
		taninacak[id] = nil
		if not yuklu[id] then return end
		izle(id, a[3], a[4], { ad = a[3], etiket = a[4], parcalar = {}, oyuncu = id })
		yaz(a[4] .. " recognized (" .. a[5] .. " blocks), it can now break apart", t.kisi)
	end, function(n)
		t.bekliyor, t.deneme, t.sonraki = false, t.deneme + 1, tik + 60
		if t.deneme >= 3 then
			taninacak[id] = nil
			yaz("This vehicle will not break apart: " .. n, t.kisi)
		end
	end)
end

-------------------------------------------------------------------- SAVRULMA
-- Oyunda araca hiz veren komut yok. Parca, yorunge boyunca her tik tasinir; bir seye degince,
-- inince ya da suresi dolunca oyunun fizigine birakilir.
local function rast(a, b) return a + (b - a) * math.random() end

local function firlat(id, bas, v, taban, d)
	local hiz = math.sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2)
	local k = hiz > 32 and 32 / hiz or 1
	ucanlar[#ucanlar + 1] = { id = id, bas = bas, v = { v[1] * k, v[2] * k, v[3] * k }, hiz = hiz * k, t = 0, omur = 0, sekme = 0,
		taban = math.min(bas[2], taban), d = d }
	d.ucan = (d.ucan or 0) + 1
end

-- Buyuk govde bolumleri havaya firlamaz: yer cekimi oyunda kalir, yatayda yavaslayarak surunur
local function surukle(id, v, d)
	local hiz = math.sqrt(v[1] ^ 2 + v[3] ^ 2)
	if hiz < 0.5 then return end
	local k = hiz > 30 and 30 / hiz or 1
	ucanlar[#ucanlar + 1] = { id = id, kay = true, v = { v[1] * k, 0, v[3] * k }, hiz = hiz * k, t = 0, omur = 0, sekme = 0, d = d }
	d.suruklenen = (d.suruklenen or 0) + 1
end

-- Oyunda parcalar arasi carpismayi kapatan komut yok. Onun yerine ilk saniyelerde parcalari biz tasirken
-- kaba sekillerine (kurelere) bakar, hicbirini otekinin icine sokmaz ve ic iceyken fizige birakmayiz.
local nobet_son = 0
local dolacak, govdeler = {}, { tik = -1 }
local YAVAS = 40          -- oyunun bir karesi bundan uzunsa (ms) halka ici hesabi yapilmaz
-- Oyuk govdenin (ucak halkasi) ici: kabuk kureleri orayi bos gosterir, ince parca icine girip takili kaliyordu.
-- En az iki eksende iki yanindan da kabukla cevrili noktalara kure koy.
local function dolgu_bul(kure)
	local alt, ust, r = { 1e9, 1e9, 1e9 }, { -1e9, -1e9, -1e9 }, 0
	for _, q in ipairs(kure) do
		r = r + q[4] / #kure
		for k = 1, 3 do alt[k], ust[k] = math.min(alt[k], q[k]), math.max(ust[k], q[k]) end
	end
	local g = math.max(r * 1.3, math.max(ust[1] - alt[1], ust[2] - alt[2], ust[3] - alt[3]) / 11)
	local dolu, az, cok = {}, { {}, {}, {} }, { {}, {}, {} }      -- izgarada kabuk; her eksende sutunun en az ve en cogu
	for _, q in ipairs(kure) do
		local n, b = {}, {}
		for k = 1, 3 do
			n[k] = math.max(0, math.ceil((q[k] - q[4] * 0.8 - alt[k]) / g))
			b[k] = math.floor((q[k] + q[4] * 0.8 - alt[k]) / g)
			if n[k] > b[k] then n[k] = math.floor((q[k] - alt[k]) / g + 0.5) b[k] = n[k] end
		end
		for x = n[1], b[1] do for y = n[2], b[2] do for z = n[3], b[3] do
			dolu[x * 4096 + y * 64 + z] = true
			local s1, s2, s3 = y * 64 + z, x * 64 + z, x * 64 + y
			az[1][s1], cok[1][s1] = math.min(az[1][s1] or x, x), math.max(cok[1][s1] or x, x)
			az[2][s2], cok[2][s2] = math.min(az[2][s2] or y, y), math.max(cok[2][s2] or y, y)
			az[3][s3], cok[3][s3] = math.min(az[3][s3] or z, z), math.max(cok[3][s3] or z, z)
		end end end
	end
	local l = {}
	for x = 0, math.floor((ust[1] - alt[1]) / g) do
		for y = 0, math.floor((ust[2] - alt[2]) / g) do
			for z = 0, math.floor((ust[3] - alt[3]) / g) do
				if not dolu[x * 4096 + y * 64 + z] then
					local s1, s2, s3, n = y * 64 + z, x * 64 + z, x * 64 + y, 0
					if az[1][s1] and az[1][s1] < x and cok[1][s1] > x then n = n + 1 end
					if az[2][s2] and az[2][s2] < y and cok[2][s2] > y then n = n + 1 end
					if az[3][s3] and az[3][s3] < z and cok[3][s3] > z then n = n + 1 end
					if n >= 2 then
						l[#l + 1] = { alt[1] + x * g, alt[2] + y * g, alt[3] + z * g, g * 0.6 }
						if #l >= 40 then return l end
					end
				end
			end
		end
	end
	return l
end

-- Buyuk parcanin 64 kuresi seyrek kalir: ince genis levhada kurelerin arasi metrelerce bos gorunuyor, oteki parca oradan
-- icine giriyordu. Komsu kurelerin arasini ayni kalinlikta kurelerle doldur.
function SILAH.sikla(kure)
	local n, toplam = #kure, 0
	if n < 12 then return end
	for i = 1, n do
		local en, p = 1e9, kure[i]
		for k = 1, n do
			if k ~= i then
				local q = kure[k]
				en = math.min(en, (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2)
			end
		end
		toplam = toplam + math.sqrt(en)
	end
	local sinir = toplam / n * 2.4             -- gercek carpma kaydinda 1.8 govdenin uclarini acikta birakiyordu
	for i = 1, n - 1 do
		local p = kure[i]
		for k = i + 1, n do
			local q = kure[k]
			local r = math.min(p[4], q[4])
			local u = math.sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2)
			if u < sinir and u > (p[4] + q[4]) * 1.1 then
				local m = math.min(3, math.max(1, math.floor((u - p[4] - q[4]) / (2 * r) + 0.5)))
				for j = 1, m do
					local a = j / (m + 1)
					kure[#kure + 1] = { p[1] + (q[1] - p[1]) * a, p[2] + (q[2] - p[2]) * a, p[3] + (q[3] - p[3]) * a, r }
					if #kure >= 200 then return end
				end
			end
		end
	end
end

local TEMASSIZ = 5         -- kopan parcalarin birbirini itmesinin yok sayildigi sure (saniye)
local function cisim_ekle(id, p, merkez)
	if not merkez or not p.kure or #p.kure == 0 then return end
	local c = { id = id, kure = {}, boy = 0, hucre = p.hucre, kirinti = p.kirinti, son = tik + 1500, bak = -99, kont = tik - id % 3, ilk = {}, izin = {}, icte = {} }
	for i, k in ipairs(p.kure) do
		local q = { (k[1] - merkez[1]) / 4, (k[2] - merkez[2]) / 4, (k[3] - merkez[3]) / 4, k[4] / 4 }
		c.kure[i] = q
		c.boy = math.max(c.boy, math.sqrt(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2) + q[4])
	end
	if not c.kirinti then SILAH.sikla(c.kure) end
	c.dolgu = {}
	if not c.kirinti and p.hucre >= 150 and #c.kure >= 8 then dolacak[#dolacak + 1] = c end      -- her karede bir tane hesaplanir
	c.orta, c.dogum = p.orta, tik
	if not c.kirinti then nobet_son = tik + TEMASSIZ * 290 end
	cisimler[id] = c
end

-- Parcayi hep kendi ortasindan tut. Oyunun bildirdigi merkez bazen tasarimin 0,0,0 noktasi oluyor: oradan
-- tutunca hafifce donen parca metrelerce savrulup otekilerin icine giriyordu.
local function orta_konum(id, c)
	local m, ok = server.getVehiclePos(id)
	if not ok or not c or not c.orta then return m, ok, m end
	local q, var = server.getVehiclePos(id, c.orta[1], c.orta[2], c.orta[3])
	if not var then return m, ok, m end
	return konumla(m, q[13], q[14], q[15]), true, m
end

local function cisim_koy(c, m)
	-- Ayni pozda dunya kurelerini tekrar hesaplama. Donus de ayni olmali.
	local o = c.m
	if o and o[13] == m[13] and o[14] == m[14] and o[15] == m[15]
		and o[1] == m[1] and o[2] == m[2] and o[3] == m[3] and o[5] == m[5] and o[6] == m[6] and o[7] == m[7]
		and o[9] == m[9] and o[10] == m[10] and o[11] == m[11] then
		c.bak = tik
		return
	end
	-- Kure onbellegi tam eslesme ister. Dinlenme karari ise milimlik oynamalari kaldirir.
	local s = c.dinlen
	if not s or (m[13]-s[13])^2 + (m[14]-s[14])^2 + (m[15]-s[15])^2 > 0.0001
		or c.boy*c.boy*((m[1]-s[1])^2+(m[2]-s[2])^2+(m[3]-s[3])^2+(m[5]-s[5])^2+(m[6]-s[6])^2+(m[7]-s[7])^2) > 0.0001 then
		c.dinlen, c.dinlen_tik = m, tik
	end
	c.degisti = tik
	c.m, c.bak, c.nokta, c.ic_nokta = m, tik, nil, nil
end

-- Oyun, dogduktan 5 saniye sonra yere ya da baska parcaya yaslanan enkaza her karede carpma hasari yazmaya baslar: buyuk
-- parcada saniyede 200.000 kez. Oyun saniyede 10 kareye duser, duran govde de vurulmus sanilip yeniden kirilirdi.
-- Boyle surekli ezilen, duran enkaz parcasi bir sure hasar almaz; yerinden oynarsa ya da suresi dolunca yeniden alir.
SILAH.enkaz, SILAH.degen, SILAH.kapali = {}, {}, {}
SILAH.KAPALI_SURE = { 900, 3600, 10800 }
function SILAH.enkaz_ekle(id) SILAH.enkaz[id] = SILAH.enkaz[id] or { olay = 0, kare = 0, son = -100, bas = 0, kez = 0, dogum = tik, takla = 0, sakin = 0, tit = 0, kal = 0 } end
function SILAH.enkaz_sil(id)
	SILAH.enkaz[id], SILAH.degen[id], SILAH.kapali[id] = nil, nil, nil
	if SILAH.eski then SILAH.eski[id] = nil end
	if g_savedata.kapali then g_savedata.kapali[tostring(id)] = nil end
end
function SILAH.degdi(id, s)                      -- her hasar olayinda cagrilir: ucuz kalmali
	if s.son ~= tik then
		if tik - s.son > 3 then s.bas, s.olay, s.kare, s.yer, s.bak = tik, 0, 0, nil, nil end
		s.son, s.kare, s.anlik = tik, s.kare + 1, 0
		SILAH.degen[id] = s
	end
	s.olay, s.anlik = s.olay + 1, s.anlik + 1
	-- Yoklamak icin yeni acildi, sel aninda geri geldi: karenin sonunu bekleme, oyun takilmasin
	if s.anlik == 300 and s.acildi and tik - s.acildi < 10 then SILAH.kapat(id, s) end
end
function SILAH.kapat(id, s, m)
	local ok = true
	if not m then m, ok = server.getVehiclePos(id) end
	if not ok then return end
	s.kez = math.min(#SILAH.KAPALI_SURE, s.kez + 1)
	s.ac, s.yer, s.bak = tik + SILAH.KAPALI_SURE[s.kez], { m[13], m[14], m[15] }, tik
	SILAH.degen[id], SILAH.kapali[id] = nil, s
	server.setVehicleInvulnerable(id, true)
	g_savedata.kapali[tostring(id)] = true
	local a = araclar[id]
	if a then a.hasar, a.mermi, a.alt_hasar, a.alt_kare = {}, {}, nil, nil end
end
-- Silah kararindan once kisa bir bekleme: patlama ve mermi bir anda biter, yaslanma her karede surer
function SILAH.yaslaniyor(id)
	local s = SILAH.enkaz[id]
	if not s or tik - s.son > 2 then return false end
	local sure = tik - s.bas + 1
	return sure <= 3 or sure <= 90 and s.kare >= sure * 0.6
end
function SILAH.yaslanma_tik()
	for id, s in pairs(SILAH.degen) do
		local sure = tik - s.bas
		if tik - s.son > 3 then SILAH.degen[id] = nil
		elseif not s.yer then
			local m, ok = server.getVehiclePos(id)
			if ok then s.yer, s.bak = { m[13], m[14], m[15] }, tik end
		elseif s.kare >= 2 and s.kare >= sure * 0.6 and (s.olay >= 300 * s.kare or sure >= (s.kez > 0 and 2 or 5) and s.olay >= 40 * s.kare
			or sure >= 30 and s.kare >= sure * 0.8) then
			local m, ok = server.getVehiclePos(id)
			if ok and tik > s.bak then
				local yol = math.sqrt((m[13] - s.yer[1]) ^ 2 + (m[14] - s.yer[2]) ^ 2 + (m[15] - s.yer[3]) ^ 2)
				if yol * 60 / (tik - s.bak) < 3 then                        -- duruyor: hasari kapat
					SILAH.kapat(id, s, m)
				elseif tik - s.bak >= 10 then s.yer, s.bak = { m[13], m[14], m[15] }, tik end
			end
		end
	end
	for id, s in pairs(SILAH.kapali) do
		if tik >= s.ac or (tik + id) % 15 == 0 then
			local m, ok = server.getVehiclePos(id)
			local git = false
			if ok and s.yer then
				local yol = math.sqrt((m[13] - s.yer[1]) ^ 2 + (m[14] - s.yer[2]) ^ 2 + (m[15] - s.yer[3]) ^ 2)
				local o = s.onceki or m
				local hiz = math.sqrt((m[13] - o[13]) ^ 2 + (m[14] - o[14]) ^ 2 + (m[15] - o[15]) ^ 2) * 60 / math.max(1, tik - (s.onceki_tik or tik))
				s.onceki, s.onceki_tik = m, tik
				git = yol > 6 or hiz > 3                            -- yamacta agir agir kayan enkaz sayilmaz
			end
			if git or tik >= s.ac then
				SILAH.kapali[id] = nil
				s.onceki, s.onceki_tik, s.son, s.acildi = nil, nil, -100, not git and tik or nil
				server.setVehicleInvulnerable(id, false)
				g_savedata.kapali[tostring(id)] = nil
			end
		end
	end
end

-- Kendi kendine takla atan enkaz: motorlu mafsalli bir mekanizma (inis takimi gibi) kopan kucuk parcada kendi govdesiyle
-- guresir, oyun bunu harekete cevirir ve parca hic durmaz. Oldugu yerde donup duran, icinde kimse olmayan parcanin once
-- akuleri bosaltilir (mafsallar gucsuz kalsin), yetmezse hizi sifirlanip oldugu yere konur.
function SILAH.takla_tik()
	for id, s in pairs(SILAH.enkaz) do
		if (tik + id) % 15 == 0 and tik - s.dogum >= 480 and s.sakin < 4 and yuklu[id] then
			local m, ok = server.getVehiclePos(id)
			local o = s.durus
			if ok and not o then s.durus, s.durus_tik = m, tik
			elseif ok then
				local iz = m[1] * o[1] + m[2] * o[2] + m[3] * o[3] + m[5] * o[5] + m[6] * o[6] + m[7] * o[7] + m[9] * o[9] + m[10] * o[10] + m[11] * o[11]
				if (m[13] - o[13]) ^ 2 + (m[14] - o[14]) ^ 2 + (m[15] - o[15]) ^ 2 > 225 or tik - s.durus_tik > 600 then
					s.durus, s.durus_tik, s.takla = m, tik, 0                    -- yol aliyor ya da duruyor
				elseif iz < 0.65 then                                            -- son durusundan 100 dereceden cok dondu
					s.durus, s.durus_tik, s.takla = m, tik, s.takla + 1
					if s.takla >= (s.sakin > 0 and 3 or 4) then
						s.takla = 0
						SILAH.sakinlestir(id, s, m)
					end
				end
			end
		end
	end
end
function SILAH.sakinlestir(id, s, m)
	local bilgi, ok = server.getVehicleComponents(id)
	if not ok or not bilgi or #icindekiler(id) > 0 then return end
	if (bilgi.voxels or 0) < 40 then s.sakin = 4 return end
	s.sakin = s.sakin + 1
	if s.sakin == 1 then
		local n = 0
		for _, b in pairs(bilgi.components and bilgi.components.batteries or {}) do
			if b.pos then n = n + 1 server.setVehicleBattery(id, b.pos.x, b.pos.y, b.pos.z, 0) end
		end
		if n > 0 then return end
		s.sakin = 2
	end
	SILAH.kaldir(id, s, m)
end

-- Enkaz bir daha kirilinca once kopmus parcalar hala orada yatiyor: takibi bitmis olsa da yeniden say, yoksa yeni
-- parcalar onlarin icine konuyordu. Suresi suren parcalarin da ayrilma suresi bastan baslar.
SILAH.eski = {}
function SILAH.tazele(c)
	c.dogum, c.son = tik, tik + 1500
	c.itme, c.yine, c.tekrar, c.yine_tik, c.tarandi = 0, 0, 0, nil, nil
	c.kac, c.engel, c.dur, c.dur_tik, c.olcum, c.atla = nil, nil, nil, nil, nil, nil
end
function SILAH.hatirla(d)
	local g, yeni = cisimler[d.idler[1]], {}
	if not g or not g.m then return end
	for _, e in ipairs(d.idler) do yeni[e] = true end
	local function yakin(c, m)
		local t = c.boy + g.boy + 25
		return (m[13] - g.m[13]) ^ 2 + (m[14] - g.m[14]) ^ 2 + (m[15] - g.m[15]) ^ 2 < t * t
	end
	local tazele = SILAH.tazele
	SILAH.gec_son = tik + 10800
	for id, c in pairs(cisimler) do
		if not yeni[id] and not c.kirinti and not c.inis and c.m and (not c.u or c.u.birakildi) and yakin(c, c.m) then tazele(c) end
	end
	for id, c in pairs(SILAH.eski) do
		local m, ok = orta_konum(id, c)
		if not ok then
			SILAH.eski[id] = nil
		elseif yuklu[id] and yakin(c, m) then
			SILAH.eski[id] = nil
			tazele(c)
			c.u, c.inis, c.icte, c.izin, c.ilk = nil, nil, {}, {}, {}
			cisim_koy(c, m)
			cisimler[id] = c
			nobet_son = math.max(nobet_son, tik + TEMASSIZ * 290)
		end
	end
end

local function dunyaya(m, kure)
	local n = {}
	for i, q in ipairs(kure) do
		n[i] = { m[1] * q[1] + m[5] * q[2] + m[9] * q[3] + m[13], m[2] * q[1] + m[6] * q[2] + m[10] * q[3] + m[14],
			m[3] * q[1] + m[7] * q[2] + m[11] * q[3] + m[15], q[4] }
	end
	return n
end
local function noktalar(c)
	if not c.nokta then c.nokta = dunyaya(c.m, c.kure) end
	return c.nokta
end
local function ic_noktalar(c)
	if not c.ic_nokta then c.ic_nokta = dunyaya(c.m, c.dolgu) end
	return c.ic_nokta
end

-- Cismin en alcak noktasi (dunya yuksekligi)
local function dip(c)
	local y = math.huge
	for _, q in ipairs(noktalar(c)) do y = math.min(y, q[2] - q[4]) end
	return y
end

-- l kurelerinden, m merkezli ve boy yaricapli cisme yetisebilenler
local function yetisen(l, x, y, z, boy)
	local n = {}
	for i = 1, #l do
		local q = l[i]
		local ex, ey, ez, t = q[1] - x, q[2] - y, q[3] - z, q[4] + boy
		if ex * ex + ey * ey + ez * ez < t * t then n[#n + 1] = q end
	end
	return n
end

-- b'nin ici (pb kureleri) a icin dolu sayilsin mi? Icinde dogan parca (koltuk, motor) cikana kadar yalniz kabuga bakar.
local function ici_dolu(a, b, pa, pb, deneme)
	local s = a.icte[b.id]
	if deneme then return s == false end  -- sanal hedef, gercek giris/cikis durumunu degistirmesin
	if s == false then return true end
	if s and tik < s then return false end               -- az once icerideydi: her karede yeniden bakma
	for _, p in ipairs(pa) do
		for _, q in ipairs(pb) do
			if (p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2 < (p[4] + q[4]) ^ 2 then
				if s == nil and tik - math.max(a.dogum, b.dolgu_tik) > 30 then a.icte[b.id] = false return true end      -- sonradan girmis
				a.icte[b.id] = tik + 12
				return false
			end
		end
	end
	a.icte[b.id] = false
	return true
end

-- a, (dx,dy,dz) kadar kayarsa b'nin ne kadar icine girer? Derinlik ve disari yonu
local function girme(a, b, dx, dy, dz, pay, deneme)
	local en, nx, ny, nz, top = 0, 0, 0, 0, 0
	local function bak(pa, pb)
		for i = 1, #pa do
			local p = pa[i]
			local x, y, z, r = p[1] + dx, p[2] + dy, p[3] + dz, p[4] + pay
			for k = 1, #pb do
				local q = pb[k]
				local ex, ey, ez, t = x - q[1], y - q[2], z - q[3], r + q[4]
				local u = ex * ex + ey * ey + ez * ez
				if u < t * t then
					u = math.sqrt(u)
					local derin = t - u
					if derin > en then en = derin end
					if u < 0.001 then ex, ey, ez, u = 0, 1, 0, 1 end
					top = top + derin
					nx, ny, nz = nx + ex / u * derin, ny + ey / u * derin, nz + ez / u * derin
				end
			end
		end
	end
	local am, bm = a.m, b.m
	local bx, by, bz, ax, ay, az = bm[13] - dx, bm[14] - dy, bm[15] - dz, am[13] + dx, am[14] + dy, am[15] + dz
	local pa, pb = yetisen(noktalar(a), bx, by, bz, b.boy + pay), yetisen(noktalar(b), ax, ay, az, a.boy + pay)
	bak(pa, pb)
	if kare_ort < YAVAS then
		if #b.dolgu > 0 and #pa > 0 then
			local ic = yetisen(ic_noktalar(b), ax, ay, az, a.boy + pay)
			if #ic > 0 and ici_dolu(a, b, pa, ic, deneme) then bak(pa, ic) end
		end
		if #a.dolgu > 0 and #pb > 0 then
			local ic = yetisen(ic_noktalar(a), bx, by, bz, b.boy + pay)
			if #ic > 0 and ici_dolu(b, a, pb, ic, deneme) then bak(ic, pb) end
		end
	end
	local boy = math.sqrt(nx * nx + ny * ny + nz * nz)
	-- Oyuk govdenin icindeyken itmeler birbirini goturur: eksik kalani b'nin ortasindan disari dogru tamamla
	local ox, oy, oz = a.m[13] + dx - b.m[13], a.m[14] + dy - b.m[14], a.m[15] + dz - b.m[15]
	local o = math.sqrt(ox * ox + oy * oy + oz * oz)
	if o > 0.01 and top > 0 then
		local k = (top - boy) / o
		nx, ny, nz = nx + ox * k, ny + oy * k, nz + oz * k
		boy = math.sqrt(nx * nx + ny * ny + nz * nz)
	end
	if boy < 0.0001 then return en, 0, 1, 0 end
	return en, nx / boy, ny / boy, nz / boy
end

-- Bu cisme (kayinca) degebilecek otekiler
local function komsular(c, dx, dy, dz, pay)
	if govdeler.tik ~= tik then
		govdeler = { tik = tik }
		for _, b in pairs(cisimler) do if not b.kirinti then govdeler[#govdeler + 1] = b end end
	end
	local l = {}
	local x, y, z = c.m[13] + dx, c.m[14] + dy, c.m[15] + dz
	for i = 1, #govdeler do
		local b = govdeler[i]
		if b ~= c and b.m and cisimler[b.id] == b then
			local t = c.boy + b.boy + pay
			local ex, ey, ez = x - b.m[13], y - b.m[14], z - b.m[15]
			if ex * ex + ey * ey + ez * ez < t * t then l[#l + 1] = b end
		end
	end
	return l
end

local function simdiki_hiz(u)
	if u.kay then
		local k = math.max(0, u.hiz - 5 * u.t) / math.max(u.hiz, 0.01)
		return u.v[1] * k, 0, u.v[3] * k
	end
	return u.v[1], u.v[2] - 9.81 * u.t, u.v[3]
end

-- Yorungeyi bu noktadan bu hizla yeniden baslat
local function yeniden(u, x, y, z, vx, vy, vz)
	u.bas, u.v, u.t = { x, y, z }, { vx, u.kay and 0 or vy, vz }, 0
	u.hiz = math.sqrt(vx * vx + (u.kay and 0 or vy * vy) + vz * vz)
end

-- Buyuk parca kucuge yol vermez: 3 blokluk bir parca 800 blokluk parcayi baska birinin icinde tutabiliyordu
local function sayilir(c, b) return b.hucre * 4 >= c.hucre end

-- n noktasina giderken baska parcanin icine girecekse yonunu degistir. Yeni nokta doner.
local function carpismasiz(u, c, n)
	local dx, dy, dz = n[1] - c.m[13], n[2] - c.m[14], n[3] - c.m[15]
	for _, b in ipairs(komsular(c, dx, dy, dz, 0)) do if sayilir(c, b) then
		local derin, nx, ny, nz = girme(c, b, dx, dy, dz, 0)
		if not c.izin[b.id] then                       -- yan yana dogdular: ilk degme serbest, yalniz artmasin
			c.izin[b.id] = u.omur < 0.15 and derin or 0
			c.ilk[b.id] = c.izin[b.id]
		end
		-- Kopma anindaki ic ice durus ilk 1,5 saniyede bitsin: izin azalir, parca disari itilir
		c.izin[b.id] = math.min(c.izin[b.id], c.ilk[b.id] * math.max(0, 1 - u.omur / 1.5) + 0.05)
		if derin > c.izin[b.id] + 0.03 then
			if u.kay then
				local yan = math.sqrt(nx * nx + nz * nz)
				if yan < 0.05 then nx, nz, yan = 1, 0, 1 end
				nx, ny, nz = nx / yan, 0, nz / yan
			end
			local vx, vy, vz = simdiki_hiz(u)
			local bx, by, bz = 0, 0, 0
			local pay = 1
			if b.u and not b.u.birakildi then
				bx, by, bz = simdiki_hiz(b.u)
				pay = math.max(0.3, b.hucre / (b.hucre + c.hucre))
			end
			local vn = (vx - bx) * nx + (vy - by) * ny + (vz - bz) * nz
			local ek = vn < 0.5 and (0.5 - vn * 1.35) * pay or 0
			local it = math.min(0.12, derin - c.izin[b.id])
			n = { n[1] + nx * it, n[2] + ny * it, n[3] + nz * it }
			yeniden(u, n[1], n[2], n[3], vx + nx * ek, vy + ny * ek, vz + nz * ek)
			dx, dy, dz = n[1] - c.m[13], n[2] - c.m[14], n[3] - c.m[15]
			u.d.temas = (u.d.temas or 0) + 1
		else
			c.izin[b.id] = math.min(c.izin[b.id], derin)
		end
	end end
	return n
end

-- Icine girdigi butun komsulardan birlikte uzaklasma yonu: (en derin girme, yon). Yon asagi bakmaz.
local function ayrilma(c, sinir, buyukler)
	local en, ex, ey, ez, x, y, z = 0, 0, 0, 0, 0, 0, 0
	for _, b in ipairs(komsular(c, 0, 0, 0, 0)) do
		if sayilir(c, b) and (not buyukler or b.hucre > c.hucre or b.hucre == c.hucre and b.id < c.id) then
			local derin, nx, ny, nz
			-- Iki sabit parca icin onceden olculen derinligi kullan. Gecici dolgu kararlarini saklama.
			if buyukler and c.degisti < tik and b.degisti < tik and not c.icte[b.id] and not b.icte[c.id] and kare_ort < YAVAS then
				c.olcum = c.olcum or {}
				local r = c.olcum[b.id]
				if r and r.a == c.degisti and r.b == b.degisti and r.da == c.dolgu_tik and r.db == b.dolgu_tik then
					derin, nx, ny, nz = r[1], r[2], r[3], r[4]
				else
					derin, nx, ny, nz = girme(c, b, 0, 0, 0, 0)
					c.olcum[b.id] = {derin, nx, ny, nz, a=c.degisti, b=b.degisti, da=c.dolgu_tik, db=b.dolgu_tik}
				end
			else
				derin, nx, ny, nz = girme(c, b, 0, 0, 0, 0)
			end
			if derin > sinir(b) then
				x, y, z = x + nx * derin, y + ny * derin, z + nz * derin
				if derin > en then en, ex, ey, ez = derin, nx, ny, nz end
			end
		end
	end
	if en == 0 then return end
	if math.sqrt(x * x + y * y + z * z) < 0.3 * en then x, y, z = ex, ey, ez end      -- iki yandan sikismis: en derin olandan cik
	if y < 0 then y = 0 end                                                          -- yerin icine degil, yana
	local boy = math.sqrt(x * x + y * y + z * z)
	if boy < 0.05 * en then return en, 1, 0, 0 end
	return en, x / boy, y / boy, z / boy
end

-- Yalnizca duran kabuklar icin bir kez bak. En az iki farkli kure iki tarafta da destek vermeli.
-- 10 cm arama payi, en yakin temas en fazla 1 cm acik ve itis yaklasik yatay.
function SILAH.kabuk(c)
	local m = c.m
	for _, b in ipairs(komsular(c, 0, 0, 0, 0.1)) do
		if (b.hucre > c.hucre or b.hucre == c.hucre and b.id < c.id) and not b.inis
			and (not b.u or b.u.birakildi) and tik - b.dinlen_tik >= 15 and yuklu[b.id] then
			local pa = yetisen(noktalar(c), b.m[13], b.m[14], b.m[15], b.boy + 0.1)
			local pb = yetisen(noktalar(b), m[13], m[14], m[15], c.boy + 0.1)
			local pi, qi, cokp, cokq
			local en, nx, ny, nz, t = -1, 0, 0, 0, 0
			for i = 1, #pa do
				local p = pa[i]
				for j = 1, #pb do
					local q = pb[j]
					local x, y, z, r = p[1]-q[1], p[2]-q[2], p[3]-q[3], p[4]+q[4]
					local u = x*x + y*y + z*z
					if u < (r+0.1)*(r+0.1) and u > 0.000001 then
						u = math.sqrt(u)
						local w = (r + 0.1 - u) / u
						en, t = math.max(en, r-u), t+w*u
						nx, ny, nz = nx+x*w, ny+y*w, nz+z*w
						pi, qi = pi or i, qi or j
						cokp, cokq = cokp or pi ~= i, cokq or qi ~= j
					end
				end
			end
			local yatay = math.sqrt(nx*nx + nz*nz)
			if cokp and cokq and en >= -0.01 and yatay > 0.85*t then
				local x, z = nx/yatay, nz/yatay
				for _, o in ipairs(komsular(c, x*0.125, 0, z*0.125, 0)) do
					if sayilir(c,o) and girme(c,o,x*0.125,0,z*0.125,0,true) > 0.01 then return end
				end
				return x, 0, z
			end
		end
	end
end

-- Sekiz yonu ayni noktadan tara. Komut yerine sonraki olcumun izdususunu say.
function SILAH.cikis(c, sinir)
	local k, m = c.kac, c.m
	if not k then
		k = {i=0, en=1e9, git=0, ox=m[13], oy=m[14], oz=m[15]}
		c.kac = k
	end
	local dx, dy, dz = m[13]-k.ox, m[14]-k.oy, m[15]-k.oz
	if not k.yol then
		if dx*dx + dy*dy + dz*dz > 0.01 then c.kac = nil return end
		local a = k.i * math.pi / 4
		local x, z = math.cos(a), math.sin(a)
		if k.i ~= c.engel then
			for _, u in ipairs({ 0.4, 0.8, 1.3, 2, 3, 4.5, 6.5 }) do
				if u >= k.en then break end
				local bos = true
				for _, b in ipairs(komsular(c, x*u, 0, z*u, 0)) do
					if sayilir(c,b) and girme(c,b,x*u,0,z*u,0,true) > sinir*0.7 then bos = false break end
				end
				if bos then k.en, k.x, k.z, k.yon = u, x, z, k.i break end
			end
		end
		k.i = k.i + 1
		if k.i < 8 and k.en > 0.4 then return end
		if not k.x then
			c.dur, c.kac = true, nil
			-- Yanlarda yer yok: ustunde bos yer varsa oraya kaldir, kendi agirligiyla ustune otursun
			if (c.atla or 0) < 4 then
				for _, u in ipairs({ 0.4, 0.8, 1.3, 2, 3, 4.5 }) do
					local bos = true
					for _, b in ipairs(komsular(c, 0, u, 0, 0)) do
						if sayilir(c,b) and girme(c,b,0,u,0,0,true) > sinir*0.7 then bos = false break end
					end
					if bos then c.atla, c.dur = (c.atla or 0) + 1, nil return 0, 1, 0, u end
				end
			end
			return
		end
		k.yol, k.ox, k.oy, k.oz = k.en, m[13], m[14], m[15]
	else
		local git = dx*k.x + dz*k.z
		k.takil = git < k.git + 0.01 and (k.takil or 0)+1 or 0
		k.git = git
		if k.takil >= 2 or git < -0.1 or math.abs(dy) > 0.2 or math.abs(dx*k.z-dz*k.x) > 0.2 or git >= k.yol-0.01 then
			c.kac, c.dur, c.engel = nil, c.engel ~= nil, k.yon
			-- Oyunun fizigi kucuk adimlari geri itiyor (gercek kayitta 73 adimda cikamadi): varilacak yer bossa kalani bir kerede git
			local kal = k.yol - git
			local yuk = 0.1 * kal
			if kal > 0.2 and kal <= 6.5 and (c.atla or 0) < 4 then
				for _, b in ipairs(komsular(c, k.x*kal, yuk, k.z*kal, 0)) do
					if sayilir(c,b) and girme(c,b,k.x*kal,yuk,k.z*kal,0,true) > sinir*0.7 then return end
				end
				c.atla, c.dur = (c.atla or 0) + 1, nil
				return k.x, 0.1, k.z, kal
			end
			return
		end
	end
	return k.x, 0, k.z, math.min(0.15, k.yol-k.git)
end

-- Fizige birakmadan once: hala birinin icindeyse disari dogru kaydirilacak yon
local function sikisik(c, omur)
	local erken = omur and omur < TEMASSIZ
	return ayrilma(c, function(b) return erken and 0.1 or (c.ilk[b.id] or 0) + 0.06 end)      -- sure dolduysa dogustan gelen ortusmeye razi ol
end

-- Oyunun geri ittigi parca baska bir kopan parcaya mi degiyor?
local function esine_degdi(c)
	for _, b in ipairs(komsular(c, 0, 0, 0, 0.5)) do
		if girme(c, b, 0, 0, 0, 0.35) > 0 then return true end
	end
	return false
end

-- Yer yuksekligini soran komut yok: tepeye dogru ucan ya da devrilen govdeyle asagi tasinan kucuk parca topragin
-- icinde kalirsa altindan denize kadar dusuyor. Dusmeye devam edeni enkazin yanina, yerin ustune geri koy.

-- Oyunda olculdu: her kare tasinan parca yine de dusme hizi biriktirir (2 sn'de 16 m/s), birakilinca ince zeminin
-- icinden gecer; setVehiclePos hizi geri verir. O yuzden ufak parca yere degene kadar biz indiririz: her karede
-- koydugumuz yerden ne kadar dustugune bakilir, dusmuyorsa altinda bir sey vardir. Orada hizi silinip birakilir.
-- Kirintinin birikmis hizi inmeden once de silinir ve yarim saniyede bir yeniden silinir: hizli parcayi (6 m/s) zemin
-- durduramiyor, yalniz yavaslatiyor. Hizi silinen parca oyunda 11 kare kadar donuk kalir; o sirada temas aranmaz.
local KONMA, INIS_COK = 3, 80
local konma = { tik = 0, n = 0 }
local function konabilir()
	if konma.tik ~= tik then konma.tik, konma.n = tik, 0 end
	return konma.n < KONMA
end
local function inis_ekle(id, c, d, x, y, z, deneme)
	c.inis, c.u, c.d = true, nil, d
	inisler[#inisler + 1] = { id = id, c = c, d = d, x = x, y = y, z = z, ust = y, en = 0, n = 0, t = 0, deneme = deneme or 0 }
end

-- Inen parca, yakinda durmus buyuk parcalarin yamac payiyla da cok altina indiyse zaten yerin altindan baslamistir
local function yerin_altinda(n)
	local yakin, uzak
	for _, o in pairs(n.d.durmus or {}) do
		local u = math.sqrt((o.x - n.x) ^ 2 + (o.z - n.z) ^ 2)
		if u < 40 and o.y > 2.5 and (not yakin or o.y < yakin) then yakin, uzak = o.y, u end
	end
	return yakin and n.y < yakin - 1.2 - 0.5 * uzak
end

local function inis_tik()
	local etkin, i = 0, 1
	while i <= #inisler do
		local n = inisler[i]
		local m, ok, ham = orta_konum(n.id, n.c)
		local bitti = not ok
		if ok then
			cisim_koy(n.c, m)
			etkin = etkin + 1
			local iz_a = araclar[n.id]
			if iz_a then iz_a.korumali, iz_a.olay, iz_a.hasar = math.max(iz_a.korumali, tik + 45), nil, {} end
			if etkin > INIS_COK then                       -- sirasini havada beklesin
				if (tik + n.id) % 2 == 0 then server.moveVehicle(n.id, konumla(ham, ham[13] + n.x - m[13], ham[14] + n.y - m[14], ham[15] + n.z - m[15])) end
				n.son = nil
			else
				local sifirla = n.c.kirinti or n.deneme > 0      -- kirinti olmayanin ici var: yalniz zemini bir kez gectiyse sifirla
				if sifirla and (not n.sil or n.akis and tik - n.akis >= 14 and n.n == 0) then
					if konabilir() then
						konma.n = konma.n + 1
						server.resetVehicleState(n.id)
						n.sil, n.akis, n.en, n.n, n.t = tik, nil, 0, 0, 0
					end
				elseif sifirla and not n.akis then           -- donuk: cozulup dusmeye baslamasini bekle
					if n.y - m[14] > 0.002 and n.son == tik - 1 then n.akis = tik
					elseif tik - n.sil > 30 then n.n = 2 end     -- hic dusmuyor: zaten bir seyin ustunde
				elseif n.son == tik - 1 then
					local dus = n.y - m[14]
					n.t = n.t + 1
					if n.t >= 3 and dus < math.max(0.001, 0.3 * n.en) then n.n = n.n + 1 else n.n, n.en = 0, math.max(n.en, dus) end
				end
				local takili = false
				if not n.c.kirinti and (n.cikis or 0) < 120 and kare_ort < YAVAS and (n.takili or (tik + n.id) % 4 == 0) then
					local en, nx, ny, nz = ayrilma(n.c, function() return n.takili and 0.02 or 0.05 end, true)
					if en then
						local a = math.min(0.07, en)
						n.x, n.y, n.z = n.x + nx * a, n.y + ny * a, n.z + nz * a
						n.ust, n.n, n.t, n.en, n.cikis, takili = math.max(n.ust, n.y), 0, 0, 0, (n.cikis or 0) + 1, true
					end
					n.takili = takili
				end
				local hedef = n.y
				if takili then
				elseif n.n >= 2 and sifirla and konabilir() then
					konma.n = konma.n + 1
					server.resetVehicleState(n.id)
					bitti, hedef = true, math.max(m[14], n.y) + 0.05      -- degmeden bir onceki yukseklik: ortasi zeminin ustunde kalsin
				elseif n.n >= 4 and not sifirla then
					bitti, hedef = true, m[14] + 0.01      -- hizini zemin zaten soguruyor; durumu sifirlanmasin
				elseif n.y < 0.2 or n.y < n.ust - 8 or (tik + n.id) % 15 == 0 and yerin_altinda(n) then       -- deniz ya da ucurum: kendi dussun
					bitti = true
				elseif n.n == 0 and (n.akis or not sifirla) then
					n.y = n.y - (n.y > n.ust - 1.5 and 0.05 or 0.08)
					hedef = n.y
				end
				n.son = tik
				server.moveVehicle(n.id, konumla(ham, ham[13] + n.x - m[13], ham[14] + hedef - m[14], ham[15] + n.z - m[15]))
				if bitti then
					inenler[#inenler + 1] = { id = n.id, d = n.d, x = n.x, z = n.z, yer = n.n >= 2 and hedef or nil, bak = tik + 40, son = tik + 1800, deneme = n.deneme }
				end
			end
		end
		if bitti then n.c.inis = nil table.remove(inisler, i) else i = i + 1 end
	end
end

function SILAH.npc_var(id)                       -- bu parcada oturan NPC var mi?
	for k in pairs(g_savedata.npc or {}) do if kisinin_araci(tonumber(k)) == id then return true end end
	return false
end
local function kurtar_tik()
	for i = #inenler, 1, -1 do
		local n = inenler[i]
		if tik >= n.bak then
			local c, d = cisimler[n.id], n.d
			local m, ok, ham = orta_konum(n.id, c)
			if not ok or not c or tik > n.son then
				table.remove(inenler, i)
			else
				local y, hiz = m[14], n.y and (m[14] - n.y) * 60 / (tik - n.yt) or 0
				n.y, n.yt, n.bak = y, tik, tik + (n.y and 25 or 5)
				-- En guvenilir yer olcusu: yakinda durmus buyuk parcalarin alti. Ust uste yigilan olabilir, en alcagina bak.
				-- Denizde duranlar cogunluktaysa parca da gercekten denize dusmustur.
				local yakin, uzak, kara = nil, 1e9, 0
				for _, o in pairs(d.durmus or {}) do
					local u = math.sqrt((o.x - m[13]) ^ 2 + (o.z - m[15]) ^ 2)
					if u < 40 then
						kara = kara + (o.y > 2.5 and 1 or -1)
						if o.y > 2.5 and (not yakin or o.y < yakin.y) then yakin, uzak = o, u end
					end
				end
				if kara < 0 then yakin = nil end
				-- Deniz kiyisinda karisma: orada batan parca gercekten suya dusmustur. Yokus asagi giden de alcalir.
				local fark = yakin and yakin.y - y or 0
				local yer = n.yer or yakin and yakin.y
				if n.yer and c.kirinti and math.abs(y - n.yer) < 0.3 and math.abs(hiz) < 0.3 and not n.saglam then
					n.saglam, d.saglam = true, d.saglam or {}
					if #d.saglam < 20 then d.saglam[#d.saglam + 1] = { m[13], y, m[15] } end
				end
				-- Kucuk parca yerde birkac saniye durduktan sonra da zeminden gecebiliyor: saglam durulan yerleri ogren
				if not c.kirinti and not n.saglam and c.hucre <= 60 and y > 2.5 and math.abs(hiz) < 0.1 and n.durdu then
					n.saglam, d.duran = true, d.duran or {}
					cisim_koy(c, m)
					if #d.duran < 30 then d.duran[#d.duran + 1] = { m[13], dip(c) + 0.1, m[15], n.id } end
				end
				n.durdu = math.abs(hiz) < 0.1 and n.ex and (m[13] - n.ex) ^ 2 + (m[15] - n.ez) ^ 2 < 0.01
				n.ex, n.ez = m[13], m[15]
				-- Kendi indigi yerin tam altina, durmadan inen parca zeminden gecmistir. Iskele kiyisinda yuzen ya da yana kayan degil
				n.alt = n.yer and n.yer > 2.5 and y < n.yer - 1.2 and hiz < -2 and (m[13] - n.x) ^ 2 + (m[15] - n.z) ^ 2 < math.max(2, 0.1 * (n.yer - y) ^ 2) and (n.alt or 0) + 1 or 0
				local kayip = not c.kirinti and n.deneme >= 4 and n.alt >= 2 and #icindekiler(n.id) == 0 and not SILAH.npc_var(n.id)
				if kayip then                                              -- her denemede zeminden gecti
					local l = {}
					for _, q in ipairs(d.duran or {}) do
						if q[4] ~= n.id and (q[1] - m[13]) ^ 2 + (q[3] - m[15]) ^ 2 < 1600 then l[#l + 1] = q end
					end
					local s = #l > 0 and l[math.random(#l)]
					if s and n.deneme < 7 then                 -- baska bir kucuk parcanin gercekten durdugu yere
						table.remove(inenler, i)
						d.kurtarilan = (d.kurtarilan or 0) + 1
						inis_ekle(n.id, c, d, s[1] + rast(-1, 1), s[2] + c.boy + 0.4, s[3] + rast(-1, 1), n.deneme + 1)
					elseif c.hucre <= 100 and n.alt >= 3 then      -- yine olmadi: yerin altinda sonsuza dek dusmesin
						table.remove(inenler, i)
						d.batan_silinen = (d.batan_silinen or 0) + 1
						cisimler[n.id] = nil
						sil(n.id)
					end
				elseif c.kirinti and n.deneme >= 2 and yer and y < yer - 0.7 and hiz < -2 then
					local s = d.saglam and #d.saglam > 0 and d.saglam[math.random(1, #d.saglam)]
					table.remove(inenler, i)
					if s and n.deneme < 4 then                 -- burada tutunamiyor: yerde durdugu gorulen bir kirintinin yanina
						d.kurtarilan = (d.kurtarilan or 0) + 1
						inis_ekle(n.id, c, d, s[1] + rast(-0.6, 0.6), s[2] + 0.5, s[3] + rast(-0.6, 0.6), n.deneme + 1)
					elseif n.deneme >= 4 then                  -- yine olmadi: yerin altinda dolasmasin
						d.batan_silinen = (d.batan_silinen or 0) + 1
						cisimler[n.id] = nil
						for j = #kirinti_liste, 1, -1 do if kirinti_liste[j] == n.id then table.remove(kirinti_liste, j) end end
						sil(n.id)
					else
						inis_ekle(n.id, c, d, n.x, yer + 0.8, n.z, n.deneme + 1)
					end
				else
				if n.yer and y < n.yer - 0.7 and hiz < -2 and n.deneme < 4 then       -- degdigi yerin icinden gecti: oradan yeniden indir
					d.kurtarilan = (d.kurtarilan or 0) + 1
					inis_ekle(n.id, c, d, n.x, n.yer + 0.5, n.z, n.deneme + 1)
					table.remove(inenler, i)
				elseif yakin and fark > 1.2 and (n.deneme < 4 and hiz < -3 and fark > 0.5 * uzak or n.deneme < 4 and y < 1.5 and fark > 0.3 * uzak and (hiz < -1 or c.kirinti or #icindekiler(n.id) == 0 and not SILAH.npc_var(n.id)) or n.deneme < 4 and n.asagi and fark > 0.7 * uzak) then
					n.deneme = n.deneme + 1
					local ex, ez = m[13] - yakin.x, m[15] - yakin.z
					local kx, kz = rast(-1, 1), rast(-1, 1)
					if uzak > 0.5 and n.deneme < 3 then kx, kz = ex / uzak, ez / uzak end
					for k = 1, 6 do
						local a, r = rast(-0.35, 0.35) * k, math.min(uzak, yakin.boy * 0.6 + rast(1, 7)) + 0.5 * k
						if n.deneme > 1 then r = yakin.boy * 0.5 + rast(0.5, 3) + 0.5 * k end
						local ca, sa = math.cos(a), math.sin(a)
						local h = konumla(m, yakin.x + (kx * ca - kz * sa) * r, yakin.y + c.boy + 0.5 + n.deneme * 0.5 + r * 0.1 * n.deneme, yakin.z + (kx * sa + kz * ca) * r)
						cisim_koy(c, h)
						if k == 6 or not sikisik(c, 0) then
							inis_ekle(n.id, c, d, h[13], h[14], h[15], n.deneme)
							break
						end
					end
					d.kurtarilan = (d.kurtarilan or 0) + 1
					table.remove(inenler, i)
				else
					n.asagi = yakin and fark > 1.2
				end
				end
			end
		end
	end
end

-- Buyuk parcalar yerin ustunde durur (oyun onlari topraktan disari iter). Duranlarin altindaki yukseklik gercek yerdir;
-- kopma aninda arac topraga saplanmissa basta tahmin edilen yer cok asagida kalmis olabilir.
local function durmus_tik()
	for i = #yerler, 1, -1 do
		local d = yerler[i]
		if tik > d.yer_son then
			table.remove(yerler, i)
			d.durmus = nil
		elseif tik % (d.yer_son - tik > 840 and 6 or 30) == 0 then      -- ilk 18 saniye sik
			d.durmus = d.durmus or {}
			local en
			for k, e in ipairs(d.idler) do
				local c = cisimler[e]
				if c and c.m and (k == 1 or c.hucre > 40) and yuklu[e] and not (c.u and not c.u.birakildi and not c.u.kay) then
					if tik - c.bak > 5 then
						local m, ok = orta_konum(e, c)
						if ok then cisim_koy(c, m) end
					end
					local m, o = c.m, c.onceki
					local yol = o and math.sqrt((m[13] - o[1]) ^ 2 + (m[14] - o[2]) ^ 2 + (m[15] - o[3]) ^ 2) or 9
					-- yatayda biz surukluyor olabiliriz: yerde kayan da sayilir, dusen ya da ziplayan sayilmaz
					local dik = o and math.abs(m[14] - o[2]) or 9
					c.sakin = dik < 0.12 and yol < 4 and (c.sakin or 0) + 1 or 0
					c.onceki = { m[13], m[14], m[15] }
					d.durmus[e] = c.sakin >= 2 and { x = m[13], y = dip(c) + 0.1, z = m[15], boy = c.boy } or nil
					if d.durmus[e] and d.durmus[e].y > 2.5 and (not en or d.durmus[e].y < en) then en = d.durmus[e].y end
				else
					d.durmus[e] = nil
				end
			end
			-- Hala ucan parcalar da yeni yeri bilsin: toprak altinda ucan hemen yukari cikar
			if en and d.zemin and en > d.zemin + 0.4 and en < d.zemin + 12 then
				d.zemin, d.alcalma = en, 0
				for _, u in ipairs(ucanlar) do
					if u.d == d and not u.kay and u.taban then u.taban = math.max(u.taban, en + 0.4) end
				end
			end
		end
	end
end

-- Uzaga savrulan parcada yokus payi buyur, karin altina dustugu anlasilmaz. Yaninda duran buyuk parcalarin en alcagi
-- daha iyi bir yer olcusudur: ondan (yamac payiyla) da asagidaysa yerin altindadir.
function SILAH.komsu_yer(d, id, x, z)
	local y, uzak
	for e, o in pairs(d.durmus or {}) do
		local u = math.sqrt((o.x - x) ^ 2 + (o.z - z) ^ 2)
		if e ~= id and u < 25 then
			if o.y <= 2.5 then return end                       -- deniz kiyisi: gercekten suya dusmus olabilir
			if not y or o.y < y then y, uzak = o.y, u end
		end
	end
	return y and y - 1.2 - 0.5 * uzak
end

-- Govde ve buyuk parcalar: yere carptiktan sonra yerin altina serbestce dusmeye baslayani son saglam yerine al.
-- Ayni yerden ikinci kez duserse orasi gercekten ucurumdur, karisma.
local function agir_tik()
	for i = #agirlar, 1, -1 do
		local n = agirlar[i]
		if (tik + n.id) % (n.son - tik > 1320 and 4 or 12) == 0 then      -- ilk 8 saniye sik, sonra seyrek
			local c, d = cisimler[n.id], n.d
			local m, ok, ham = orta_konum(n.id, c)
			if not ok or not c or tik > n.son then
				table.remove(agirlar, i)
			else
				cisim_koy(c, m)
				local y = dip(c)
				local yol = math.sqrt((m[13] - n.bas[13]) ^ 2 + (m[15] - n.bas[15]) ^ 2)
				local hiz = n.y and (y - n.y) * 60 / (tik - n.yt) or 0
				local serbest = n.hiz and hiz - n.hiz < -0.1 * (tik - n.yt)      -- hizlanarak dusuyor: altinda bir sey yok
				local komsu = SILAH.komsu_yer(d, n.id, m[13], m[15])
				if komsu and y < komsu then
					if serbest and hiz < -4 then n.n, n.komsu = n.n + 1, komsu end
				elseif not d.yerde then                              -- ilk degdigi yer olculmemis: yalniz komsulara bakilir
					if not serbest or hiz > -4 then n.iyi, n.n = m, 0 end
				elseif y >= d.zemin - 0.3 - (0.15 + d.degme.egim) * yol then n.iyi, n.n = m, 0
				elseif serbest and hiz < -4 and y < d.zemin - 1 - (0.3 + d.degme.egim) * yol then n.n = n.n + 1 end
				if hiz > -1 and n.n < 2 then n.n, n.komsu = 0, nil end      -- arada durdu: iki ayri dususu bir sayma
				n.y, n.yt, n.hiz = y, tik, hiz
				if n.n >= 2 then
					local h = n.iyi or n.bas
					cisim_koy(c, h)
					local ek = math.max(0, (n.komsu and n.komsu + 1.2 or d.zemin or -math.huge) - dip(c)) + 0.3
					h = konumla(h, h[13], h[14] + ek, h[15])
					cisim_koy(c, h)
					for _, u in ipairs(ucanlar) do if u.id == n.id and not u.birakildi then u.zorla = true end end
					local iz_a = araclar[n.id]
					if iz_a then iz_a.korumali, iz_a.olay, iz_a.hasar, iz_a.iz = math.max(iz_a.korumali, tik + 45), nil, {}, {} end
					server.moveVehicle(n.id, konumla(h, ham[13] + h[13] - m[13], ham[14] + h[14] - m[14], ham[15] + h[15] - m[15]))
					d.agir_kurtarilan = (d.agir_kurtarilan or 0) + 1
					table.remove(agirlar, i)
				end
			end
		end
	end
end

-- Titreyen enkaz: mafsalli parcanin (inis takimi gibi) oynak ucu sikisinca ya da agir parca hafifin ustune binince parca
-- yerinden gitmeden gidip gelir ve surekli carpma sesi cikarir. Oldugu yere yeniden koymak, durumunu sifirlamak, hasarini
-- kapatmak durdurmuyor; az kaldirip birakmak ya da degdigi parcadan ayirmak durduruyor (gercek oyunda olculdu).
-- Duran parca kare basina 1 mm bile oynamaz. 40 karede bir, ust uste 12 kare olculur: gidilen yol, alinan yoldan ne kadar cok?
function SILAH.titreme_tik()
	for id, s in pairs(SILAH.enkaz) do
		local k = (tik + id) % 40
		if k <= 12 and s.vox ~= 0 and yuklu[id] and tik - s.dogum >= 600 then
			if not s.vox then
				local b, var = server.getVehicleComponents(id)
				if var and b then s.vox = (b.voxels or 0) >= 40 and b.voxels or 0 end          -- kucuk kirintiyla ugrasma
			end
			local m, ok = server.getVehiclePos(id)
			if (s.vox or 0) == 0 then s.t_k = nil
			elseif ok and k == 0 then
				s.t_ilk, s.t_son, s.t_yol, s.t_k = m, m, 0, 0
			elseif ok and s.t_k == k - 1 then
				local o = s.t_son
				s.t_yol = s.t_yol + math.sqrt((m[13] - o[13]) ^ 2 + (m[14] - o[14]) ^ 2 + (m[15] - o[15]) ^ 2)
				s.t_son, s.t_k = m, k
				if k == 12 then
					o = s.t_ilk
					local net = math.sqrt((m[13] - o[13]) ^ 2 + (m[14] - o[14]) ^ 2 + (m[15] - o[15]) ^ 2)
					local titrer = s.t_yol - net > 0.012 and s.t_yol > 1.5 * net
					if titrer then s.tit, s.tit_son = math.min(6, s.tit + 1), tik else s.tit = math.max(0, s.tit - 1) end
					if s.kal > 0 and tik - (s.tit_son or 0) > 3600 then s.kal = 0 end
					if titrer and s.tit >= 5 and s.kal < 6 and tik >= (SILAH.kal_ara or 0) and SILAH.sira_bende(id, s, m) and #icindekiler(id) == 0 then
						s.tit = 0
						SILAH.kaldir(id, s, m)
					end
				end
			end
		end
	end
end
-- Ikisi birden titriyorsa kucugu oynat: birlikte kaldirilirlarsa yine ust uste duserler
function SILAH.sira_bende(id, s, m)
	for e, o in pairs(SILAH.enkaz) do
		if e ~= id and o.tit >= 3 and o.kal < 6 and o.t_son and yuklu[e] and tik - (o.tit_son or 0) < 200 and (o.vox or 0) > 0 and (o.vox < s.vox or o.vox == s.vox and e < id)
			and (o.t_son[13] - m[13]) ^ 2 + (o.t_son[14] - m[14]) ^ 2 + (o.t_son[15] - m[15]) ^ 2 < 225 then return false end
	end
	return true
end
-- Parcayi once biraz yukari al; yetmedikce komsulardan uzaga, bos olan yone
function SILAH.kaldir(id, s, m)
	local c = cisimler[id]
	if c and (c.inis or c.u and not c.u.birakildi) then return end
	s.kal, SILAH.kal_ara = s.kal + 1, tik + 90
	local yan, kx, kz = 0.8 * (s.kal - 1), 0, 0
	for e, o in pairs(SILAH.enkaz) do                                     -- komsulardan uzaklasma yonu
		if e ~= id and (o.vox or 0) > 0 and o.t_son then
			local x, z = m[13] - o.t_son[13], m[15] - o.t_son[15]
			local u = math.sqrt(x * x + z * z)
			if u > 0.1 and u < 20 then kx, kz = kx + x / (u * u), kz + z / (u * u) end
		end
	end
	local boy = math.sqrt(kx * kx + kz * kz)
	if boy > 0.0001 then kx, kz = kx / boy, kz / boy else kx, kz = 1, 0 end
	local dx, dy, dz = kx * yan, 0.3 + 0.4 * yan, kz * yan
	if c and c.kure and c.m then
		local simdi, ok = orta_konum(id, c)
		if ok then cisim_koy(c, simdi) end
		local en = math.huge
		if yan > 0 then
			for g = 0, 2 do
				local y = math.min(4, yan * (1 + 0.5 * g))
				for k = 0, 11 do
					local ex, ez = math.cos(k * 0.5236) * y, math.sin(k * 0.5236) * y
					local derin = 0
					for _, b in ipairs(komsular(c, ex, 0.3 + 0.4 * y, ez, 0.15)) do derin = math.max(derin, (girme(c, b, ex, 0.3 + 0.4 * y, ez, 0.15, true))) end
					derin = derin + 0.02 * (1 - (ex * kx + ez * kz) / y)            -- esitse komsulardan uzak olan
					if derin < en then en, dx, dy, dz = derin, ex, 0.3 + 0.4 * y, ez end
				end
				if en < 0.05 then break end
			end
		end
		cisim_koy(c, konumla(c.m, c.m[13] + dx, c.m[14] + dy, c.m[15] + dz))
		c.gec = nil
	end
	local a = araclar[id]
	if a then a.korumali, a.olay, a.hasar, a.iz = math.max(a.korumali or 0, tik + 90), nil, {}, {} end
	s.t_k = nil
	server.setVehiclePos(id, konumla(m, m[13] + dx, m[14] + dy, m[15] + dz))
end

-- Gec nobet: ayirma isi 20 saniye surer, ama yamactaki enkaz daha sonra da agir agir kayip baska parcanin icine giriyor.
-- Uc dakika boyunca yarim saniyede bir, yalniz yeri degisen parcalara bakilir; ic ice olanin ayrilma suresi bastan baslar.
function SILAH.gec_tik()
	if tik % 30 ~= 17 or tik > (SILAH.gec_son or 0) or #ucanlar > 0 or kare_ort > YAVAS then return end
	local l = {}
	for id, c in pairs(cisimler) do
		if not c.kirinti then c.son = math.max(c.son, SILAH.gec_son + 1500) end      -- komsular da listede kalsin
		if not c.kirinti and c.kure and c.m and yuklu[id] and tik - c.dogum >= TEMASSIZ * 240 and (c.itme or 0) == 0 then
			local m, ok = orta_konum(id, c)
			if ok then
				cisim_koy(c, m)
				local o = c.gec
				if not o or (m[13] - o[1]) ^ 2 + (m[14] - o[2]) ^ 2 + (m[15] - o[3]) ^ 2 > 0.0064 or math.abs(m[2] - o[4]) + math.abs(m[6] - o[5]) + math.abs(m[10] - o[6]) > 0.03 then
					c.gec = { m[13], m[14], m[15], m[2], m[6], m[10] }
					l[#l + 1] = c
				end
			end
		end
	end
	for _, c in ipairs(l) do
		for _, b in ipairs(komsular(c, 0, 0, 0, 0)) do
			local k = b.hucre < c.hucre and b or c
			if not b.kirinti and tik - k.dogum >= TEMASSIZ * 240 and (k.gec_kez or 0) < 4 and girme(c, b, 0, 0, 0, 0, true) > 0.12 then
				k.gec_kez = (k.gec_kez or 0) + 1
				SILAH.tazele(k)
				k.icte, k.izin, k.ilk = {}, {}, {}
				nobet_son = math.max(nobet_son, tik + TEMASSIZ * 290)
			end
		end
	end
end

local function ucus_tik()
	local dol = table.remove(dolacak)
	if dol and cisimler[dol.id] == dol then dol.dolgu, dol.dolgu_tik, dol.ic_nokta = dolgu_bul(dol.kure), tik, nil end
	if #ucanlar == 0 and tik > nobet_son then
		seviye = 0
		return
	end
	if #ucanlar > 0 and (not kare_olc or tik - kare_olc.bas > 600) then kare_olc = { bas = tik, sn = {}, en = 0, seviye = 0, silinen = 0 } end
	if kare_olc and kare_olc.bas > tik - 30 and #ucanlar > 60 and seviye < 2 and kare_akis > 20 then seviye, seviye_tik = 2, tik end      -- kalabalik kopma, oyun zaten zorlaniyor: bastan seyrek
	if kare_olc and kare_olc.bas > tik - 30 and #ucanlar > 60 then sakin = kare_olc.bas + 75 end
	if kare_akis > 23 and seviye < 5 and tik - seviye_tik >= 10 then
		seviye, seviye_tik = seviye + 1, tik
	elseif kare_akis < 18.5 and seviye > 0 and tik - seviye_tik >= 20 then
		seviye, seviye_tik = seviye - 1, tik
	end
	if kare_olc then kare_olc.seviye = math.max(kare_olc.seviye, seviye) end
	local dt = math.max(1 / 60, math.min(1 / 30, kare_ort / 1000))       -- yavas oyunda ucus gercek surede bitsin
	-- Yetmezse once kirintilar fizige birakilir, sonra fazlasi silinir; parcalar en son birakilir
	-- (oyun birakilanin hizini siliyor, parca oldugu yere dusuyor)
	local birak = seviye == 5 and kare_ort > 40 and 4 or 0
	if seviye == 5 and kare_ort > 60 and #kirinti_liste > 60 and tik % 2 == 0 then
		sil(table.remove(kirinti_liste, 1))
		if kare_olc then kare_olc.silinen = kare_olc.silinen + 1 end
	end
	ucus_agir = seviye == 5 and kare_ort > 110 and (ucus_agir or 0) + 1 or 0
	for _, u in ipairs(ucanlar) do
		local c, d = cisimler[u.id], u.d
		if c then c.u = u end
		if birak > 0 and c and c.kirinti and u.omur > 0.5 then u.zorla, birak = true, birak - 1 end
		-- Kopma havadaysa yer, govdenin dustugu yerdir: parcalarin tabani govdeyle birlikte iner
		local g = d.bak_tik ~= tik and d.idler and cisimler[d.idler[1]]
		d.bak_tik = tik
		if g and g.m and g.bak ~= d.govde_tik then
			local y = dip(g)                                 -- ortasi degil: devrilen govdenin ortasi iner ama yer inmez
			if d.govde_y then
				d.dusus = (d.dusus or 0) * 0.7 + (y - d.govde_y) * 18 / math.max(1, g.bak - d.govde_tik)
				-- Alti kopan govde yere kadar iner; yer ancak kopma anindaki en alcak noktanin da altina inerse asagidadir
				d.havada = y < d.zemin + 0.3
				local sinir = -math.huge
				if d.yerde then                              -- yere carptiysa yer ancak yokus kadar alcalir; govde batiyorsa sayma
					d.govde_bas = d.govde_bas or g.m
					sinir = -1 - (0.3 + d.degme.egim) * math.sqrt((g.m[13] - d.govde_bas[13]) ^ 2 + (g.m[15] - d.govde_bas[15]) ^ 2)
					if y - d.zemin < sinir then d.dusus, d.havada = 0, false end
				end
				if y < d.zemin - 0.3 then d.alcalma = math.min(d.alcalma or 0, math.max(sinir, y - d.zemin)) end
			end
			d.govde_y, d.govde_tik = y, g.bak
		end
	end
	for id, c in pairs(cisimler) do
		if tik > c.son then
			if not c.kirinti then SILAH.eski[id] = c end         -- enkaz yeniden kirilirsa yeri yine hesaba katilsin
			cisimler[id] = nil
		elseif not (c.u and not c.u.birakildi) and not c.inis and not c.kirinti and tik - (c.kont or 0) >= (tik - c.dogum < TEMASSIZ * 60 and 3 or 5) then      -- duran parca: arada bir bak
			c.kont = tik                                     -- c.bak'i baska isler de yeniliyor: ona bakinca buyuk parcalara sira gelmiyordu
			local m, ok, ham = orta_konum(id, c)
			if ok then cisim_koy(c, m) else cisimler[id] = nil end
			-- Ilk saniyelerde durmus parcalar da ic ice kalmasin: kucuk olan yavasca disari alinir
			local yas = tik - c.dogum
			local etkin = (c.itme or 0) > 0
			if ok and c.orta and yas < TEMASSIZ * (etkin and 280 or 240) and yas > 20 and yuklu[id]
				and not (c.d and ((c.yine or 0) >= 6 or tik < (c.yine_tik or 0))) then
				-- Itmeye basladiysa tam cikana kadar surdur. Gercek oyun kaydinda 5 cm: ic ice olanlarin cogu ustunde, yalniz yan yana duranlar altinda
				local sinir = c.d and 0.06 or etkin and 0.01 or (c.tekrar or 0) > 5 and 0.15 or 0.05
				if c.dur then                                     -- cikis bulunamadi: cevresi kipirdamis olabilir, arada bir yeniden dene
					c.dur_tik = c.dur_tik or tik
					if tik - c.dur_tik >= 120 then c.dur, c.dur_tik, c.engel = nil, nil, nil end
				end
				local en, nx, ny, nz = ayrilma(c, function() return sinir end, true)
				local a
				if not en then
					c.itme, c.kac, c.engel, c.dur = 0, nil, nil, nil
					if not c.d and not c.tarandi and c.hucre >= 150 and yas >= 150 and tik - c.dinlen_tik >= 15
						and kare_ort < YAVAS and SILAH.tarama ~= tik then
						c.tarandi, SILAH.tarama = true, tik
						nx, ny, nz = SILAH.kabuk(c)
						if nx then a = 0.125 end
					end
				elseif c.d then
					c.itme, c.kac = (c.itme or 0) + 1, nil
					c.yine, c.yine_tik = (c.yine or 0) + 1, tik + 90
					local eski
					for i = #inenler, 1, -1 do if inenler[i].id == id then eski = inenler[i].deneme table.remove(inenler, i) end end
					inis_ekle(id, c, c.d, m[13], m[14] + 0.16, m[15], eski)      -- ilk uc kare 15 cm iniyor: zeminin altina istenmesin
				elseif not c.dur then
					if not etkin then c.tekrar = (c.tekrar or 0) + 1 end      -- yaslanan parca her seferinde geri donuyorsa bosuna titretme
					c.itme = (c.itme or 0) + 1
					if c.itme > 8 then nx, ny, nz, a = SILAH.cikis(c, sinir)
					else a = math.min(0.15, en) end
				end
				if a then
					server.moveVehicle(id, konumla(ham, ham[13]+nx*a, ham[14]+ny*a, ham[15]+nz*a))
					cisim_koy(c, konumla(m, m[13]+nx*a, m[14]+ny*a, m[15]+nz*a))
				end
			else
				c.itme, c.kac, c.engel, c.dur = 0, nil, nil, nil
			end
		end
	end
	for i = #ucanlar, 1, -1 do
		local u = ucanlar[i]
		local ufak = cisimler[u.id] and cisimler[u.id].kirinti
		local govde = u.kay and u.d.idler and u.id == u.d.idler[1]
		local ara = ufak and ARA_KIRINTI[seviye] or (govde or u.omur < 0.2) and 1 or ARA_PARCA[math.max(seviye, tik < sakin and 2 or 0)]
		u.bek = (u.bek or 0) + dt
		local sira = u.birakildi or not u.son or u.zorla or (tik + u.id) % ara == 0
		local m, ok, ham
		if sira then m, ok, ham = orta_konum(u.id, cisimler[u.id]) end
		if not sira then
			-- sirasi gelmedi: bu karede oyuna emir yok, gecen sure bir sonrakine eklenir
		elseif not ok then
			cisimler[u.id] = nil
			table.remove(ucanlar, i)
		elseif u.birakildi then                 -- fizige kalinca hizini koruyor mu? (olcum)
			local x, _, z = matrix.position(m)
			u.d.kalan_hiz = math.max(u.d.kalan_hiz or 0, math.sqrt((x - u.birakildi[1]) ^ 2 + (z - u.birakildi[3]) ^ 2) * 60)
			table.remove(ucanlar, i)
		else
			local x, y, z = matrix.position(m)
			local son, bitti = u.son, false
			local c = cisimler[u.id]
			if c then cisim_koy(c, m) end
			local gecen = u.bek
			u.bek = 0
			u.t, u.omur = u.t + gecen, u.omur + gecen
			if son then
				local ex, ey, ez = x - son[1], y - son[2], z - son[3]
				local yan = math.sqrt(ex * ex + ez * ez)
				if yan > 0.3 + u.hiz * gecen or ey > 0.3 + u.hiz * gecen then              -- bir seye degdi, geri itildi
					if c and u.omur < TEMASSIZ and esine_degdi(c) then
						u.d.temas = (u.d.temas or 0) + 1                             -- kopan parcalar birbirini itmesin
					else
						u.d.degen = (u.d.degen or 0) + 1
						local boy = math.sqrt(ex * ex + ey * ey + ez * ez)
						local nx, ny, nz = ex / boy, ey / boy, ez / boy
						local vx, vy, vz = simdiki_hiz(u)
						local vn = vx * nx + vy * ny + vz * nz
						if u.kay or u.sekme >= 3 or vn > -1.5 or boy > 3 then
							bitti = true
						else                                                         -- duvardan ya da yerden sek
							vx, vy, vz = vx - 1.45 * vn * nx, vy - 1.45 * vn * ny, vz - 1.45 * vn * nz
							yeniden(u, x, y, z, vx * 0.8, vy, vz * 0.8)
							u.sekme = u.sekme + 1
							u.d.seken = (u.d.seken or 0) + 1
						end
					end
				end
			end
			-- Suruklenmeyi biz durduruyoruz: ana govdenin bu durusu yeni bir carpma sayilmasin
			local iz_a = araclar[u.id]
			if iz_a and govde then
				iz_a.suruk = tik + 2                       -- gercek dusus ve yere carpma yine de sayilsin
			elseif iz_a then
				iz_a.korumali, iz_a.olay, iz_a.hasar = math.max(iz_a.korumali, tik + 45), nil, {}
			end
			local n
			if u.kay then
				-- Havada yer surtunmesi yok: yere inene kadar hizini koru, yarida birakma
				if u.son_y and (y - u.son_y) * 60 / math.max(1, tik - u.son_yt) < -2 and tik - u.ilk_tik < 900 then
					u.t, u.omur = math.max(0, u.t - gecen), math.min(u.omur, TEMASSIZ)
				end
				u.son_y, u.son_yt, u.ilk_tik = y, tik, u.ilk_tik or tik
				local kalan = math.max(0, u.hiz - 5 * u.t) / math.max(u.hiz, 0.01)        -- surtunme: 5 m/s2
				local e = son or { x, y, z }
				n = { e[1] + u.v[1] * kalan * gecen, y, e[3] + u.v[3] * kalan * gecen }
				if kalan * u.hiz < 0.3 then bitti = true end
			else
				n = { u.bas[1] + u.v[1] * u.t, u.bas[2] + u.v[2] * u.t - 4.905 * u.t * u.t, u.bas[3] + u.v[3] * u.t }
				local vx, vy, vz = simdiki_hiz(u)
				local taban, dusus = u.taban + (u.d.alcalma or 0), u.d.havada and u.d.dusus or 0
				if n[2] <= taban and vy < 0 and dusus <= -1.5 and u.omur < TEMASSIZ then      -- govde de dusuyor: onunla birlikte in
					n[2] = math.min(y, taban)
					yeniden(u, n[1], n[2], n[3], vx, math.max(vy, dusus), vz)
				elseif n[2] <= taban and vy < 0 then
					local geri = -vy * rast(0.4, 0.6)
					if u.sekme < 3 and geri > 0.9 then                                         -- yerde sek
						n[2] = taban
						local k = rast(0.7, 0.85)
						yeniden(u, n[1], n[2], n[3], vx * k, geri, vz * k)
						u.sekme = u.sekme + 1
						u.d.seken = (u.d.seken or 0) + 1
					else
						bitti = true
					end
				end
				if u.omur > (ufak and 3 or TEMASSIZ) then bitti = true end
			end
			if u.omur > TEMASSIZ + 2 or u.zorla or ucus_agir > 60 then
				bitti = true
				if u.omur <= TEMASSIZ + 2 then u.d.zorla = (u.d.zorla or 0) + 1 end
			elseif bitti and c then
				local derin, nx, ny, nz = sikisik(c, u.omur)
				if derin then                                                                -- ic ice birakma: once disari al
					bitti = false
					local a = math.min(0.07 * ara, derin)
					n = { x + nx * a, y + ny * a, z + nz * a }
					yeniden(u, n[1], n[2], n[3], nx * 0.6, 0, nz * 0.6)
					if not u.ayrildi then u.d.ayrilan = (u.d.ayrilan or 0) + 1 end
					u.ayrildi = true
				end
			elseif c then
				if ara > 1 or (tik + i) % 2 == 0 or u.omur < 0.2 then n = carpismasiz(u, c, n) end
			end
			local ince = c and not u.kay and (ufak or c.hucre <= 60)
			if bitti and ince then
				if sikisik(c, 0) then u.d.icice = (u.d.icice or 0) + 1 end
				inis_ekle(u.id, c, u.d, x, math.max(y, u.taban + (u.d.alcalma or 0)) + 0.4, z)
				table.remove(ucanlar, i)
			elseif bitti then
				u.birakildi = { x, y, z }
				if c and sikisik(c, 0) then u.d.icice = (u.d.icice or 0) + 1 end
			else
				local h = konumla(m, n[1], n[2], n[3])
				server.moveVehicle(u.id, konumla(ham, ham[13] + n[1] - x, ham[14] + n[2] - y, ham[15] + n[3] - z))
				if c then cisim_koy(c, h) end
				u.son = n
			end
		end
	end
end

-- Yerel yonu dunya yonune cevir
local function yone(m, x, y, z)
	local a, b, c = matrix.multiplyXYZW(m, x, y, z, 0)
	return { a, b, c }
end

-- Kopan parcalarin savrulma hizlari: aracin kalan hizi + govdeden disari + engelden geri sekme
local function savurma_hesapla(d, m)
	local V, g = math.min(60, d.siddet), g_savedata.savur
	local boy = math.sqrt(d.yon[1] ^ 2 + d.yon[2] ^ 2 + d.yon[3] ^ 2)
	d.engel = boy > 0.01 and yone(m, d.yon[1] / boy, d.yon[2] / boy, d.yon[3] / boy) or { 0, 0, 0 }
	local s = d.hiz or { 0, 0, 0 }
	local sb = math.sqrt(s[1] ^ 2 + s[3] ^ 2)
	local sk = sb > 25 and 25 / sb or 1
	d.kalan = { s[1] * sk, math.max(0, math.min(5, s[2])), s[3] * sk }
	d.hizlar, d.taban = {}, math.huge
	local toplam, uzak = 0, 0.1
	for _, p in ipairs(d.parcalar) do
		toplam = toplam + p.hucre
		local a = d.parcalar[1]
		local u = 0
		for k = 1, 3 do u = u + ((p.alt[k] + p.ust[k] - a.alt[k] - a.ust[k]) / 2) ^ 2 end
		p.uzak = math.sqrt(u)
		uzak = math.max(uzak, p.uzak)
	end
	local ana = d.parcalar[1]
	for i, p in ipairs(d.parcalar) do
		local orta = {}
		for k = 1, 3 do orta[k] = ((p.alt[k] + p.ust[k]) - (ana.alt[k] + ana.ust[k])) / 2 end
		local _, y = matrix.position(matrix.multiply(m, matrix.translation((p.alt[1] + p.ust[1]) / 8, (p.alt[2] + p.ust[2]) / 8, (p.alt[3] + p.ust[3]) / 8)))
		local o = math.sqrt(orta[1] ^ 2 + orta[2] ^ 2 + orta[3] ^ 2)
		local dis = o > 0.1 and yone(m, orta[1] / o, orta[2] / o, orta[3] / o) or { 0, 1, 0 }
		local k = 1 / (1 + p.hucre / 130)                -- agir parca daha az savrulur
		local v = {}
		for e = 1, 3 do
			v[e] = d.kalan[e] * 0.8 + (dis[e] * (2.2 + V * 0.17) * rast(0.7, 1.4) - d.engel[e] * V * 0.12 + rast(-1, 1) * (0.5 + V * 0.07)) * k
		end
		v[2] = math.min(12, math.max(1.2 * k, v[2] + (2.4 + V * 0.1) * k * rast(0.7, 1.3)))
		local ic = v[1] * dis[1] + v[2] * dis[2] + v[3] * dis[3]       -- ana govdenin icine dogru gitmesin
		if ic < 0.3 then for e = 1, 3 do v[e] = v[e] + dis[e] * (0.3 - ic) end end
		for e = 1, 3 do v[e] = v[e] * g end
		p.buyuk = i > 1 and p.hucre >= math.max(60, toplam * 0.03)
		if p.buyuk then
			local yb = math.sqrt(dis[1] ^ 2 + dis[3] ^ 2)
			local it = (2.7 + V * 0.11) * (0.6 + 0.8 * p.uzak / uzak) * rast(0.95, 1.05) * g / math.max(yb, 0.2)
			v = { d.kalan[1] * 0.9 + dis[1] * it, 0, d.kalan[3] * 0.9 + dis[3] * it }
		end
		d.hizlar[i] = v
		p.boy = math.max(p.ust[1] - p.alt[1], p.ust[2] - p.alt[2], p.ust[3] - p.alt[3]) / 8 + 0.15
	end
end

local function kirinti_dogur(d, metin, m)
	local s = bol(metin, ";")
	local x, y, z = matrix.position(m)
	local id, oldu, grup = server.spawnVehicle(matrix.translation(x, y + 90, z), s[2])
	if not oldu then return dosya_sil(s[2]) end
	local g = { idler = {}, yerler = {}, dosya = s[2], son = tik + 300, d = d }
	for _, e in pairs(type(grup) == "table" and grup or { id }) do g.idler[#g.idler + 1] = e end
	for _, r in ipairs(bol(s[3] or "", "_")) do
		local t = bol(r, ",")
		for k = 1, 6 do t[k] = tonumber(t[k]) or 0 end
		g.yerler[#g.yerler + 1] = t
	end
	for _, e in ipairs(g.idler) do
		kaydet_id(e)
		server.setVehicleShowOnMap(e, false)
	end
	kirinti_grup[#kirinti_grup + 1] = g
end

-- Degisim aninda, eski arac daha yerindeyken cikis noktalarini dunyaya cevir
local function kirinti_hazirla(d, m)
	for _, g in ipairs(kirinti_grup) do
		if g.d == d then
			g.hazir = {}
			local V = math.min(60, d.siddet)
			for i, r in ipairs(g.yerler) do
				local n = server.getVehiclePos(d.eski, r[1], r[2], r[3])
				local dis = yone(m, r[4], r[5], r[6])
				local x, y, z = matrix.position(n)
				local v, hiz = {}, rast(2, 6 + V * 0.17)
				local pay = rast(0.3, 0.9)
				for k = 1, 3 do v[k] = dis[k] * hiz + d.kalan[k] * pay - d.engel[k] * rast(0, V * 0.08) + rast(-1, 1) * (1 + V * 0.05) end
				v[2] = math.min(12, math.max(1.5, v[2] + rast(1.5, 4.5 + V * 0.07)))
				local ic = v[1] * dis[1] + v[2] * dis[2] + v[3] * dis[3]
				if ic < 1 then for k = 1, 3 do v[k] = v[k] + dis[k] * (1 - ic) end end
				g.hazir[i] = { bas = { x + dis[1] * 0.35, y + dis[2] * 0.35 + 0.1, z + dis[3] * 0.35 }, v = v }
			end
		end
	end
end

-- Olculdu: govdenin altindan hesaplanan yer gercek zeminden 0.1-0.6 m asagida cikar; ortasi zeminin altina inen parca batar
local KIRINTI_YER = 0.65
local function kirinti_tik()
	for i = #kirinti_grup, 1, -1 do
		local g = kirinti_grup[i]
		local hepsi = true
		for _, e in ipairs(g.idler) do hepsi = hepsi and yuklu[e] end
		if g.d.iptal or tik > g.son then
			for _, e in ipairs(g.idler) do sil(e) end
			dosya_sil(g.dosya)
			table.remove(kirinti_grup, i)
		elseif hepsi and g.hazir then
			dosya_sil(g.dosya)
			for j, e in ipairs(g.idler) do
				local h = g.hazir[(j - 1) % #g.hazir + 1]
				cisim_ekle(e, { hucre = 1, kirinti = true, kure = { { 0, 0, 0, 0.6 } } }, { 0, 0, 0 })
				if g.d.zemin then h.bas[2] = math.max(h.bas[2], g.d.zemin + KIRINTI_YER) end       -- govdenin altindan cikan yere saplanmasin
				firlat(e, h.bas, h.v, math.max(g.d.taban + 0.15, (g.d.zemin or -math.huge) + KIRINTI_YER), g.d)
				kirinti_liste[#kirinti_liste + 1] = e
				g.d.kok.parcalar[#g.d.kok.parcalar + 1] = e
				SILAH.enkaz_ekle(e)
			end
			g.d.kirinti = #g.idler
			while #kirinti_liste > EN_COK_KIRINTI do sil(table.remove(kirinti_liste, 1)) end
			table.remove(kirinti_grup, i)
		end
	end
end

local function degisim_iptal(d, neden)
	d.iptal = true
	bekletilen[d.eski] = nil
	for _, id in ipairs(d.idler) do sil(id) end
	dosya_sil(d.dosya)
	d.bitti = true
	local a = araclar[d.eski]
	if a then a.mesgul, a.korumali = false, tik + BEKLEME end
	for _, e in ipairs(d.es) do
		local b = araclar[e]
		if b then b.mesgul, b.iz, b.korumali = false, {}, tik + BEKLEME end
	end
	yaz("Break cancelled: " .. neden)
end

-- Ana govdeye kilitli ekstralar onunla ayni anda degistirilir
local function es_birak(es)
	for _, e in ipairs(es or {}) do
		local b = araclar[e]
		if b then b.mesgul, b.iz, b.korumali = false, {}, tik + 30 end
	end
end

-- Yanit: KOPMA|PARCA|ad|kopan|kablo|dosya|govde adi|govde|parca1|...
local function degisim_baslat(eski, a, siddet, zaman)
	local arac = araclar[eski]
	local m, ok = server.getVehiclePos(eski)
	if not arac or not ok then return es_birak(zaman.es) end
	local d = { eski = eski, es = zaman.es or {}, etiket = arac.etiket, kok = arac.kok, kopan = a[4], kablo = a[5], ad = a[7], dosya = a[6],
		siddet = siddet, zaman = zaman, basla = tik, asama = "yukle", parcalar = {}, idler = {}, saat = server.getTimeMillisec() }
	local kirinti = a[#a]:sub(1, 2) == "K;" and table.remove(a) or nil
	d.yon, d.yolculu, d.yakitlar = zaman.yon, {}, {}
	while #a > 8 and a[#a]:sub(1, 2) == "Y;" do                       -- yanabilecek yakit ve bataryalar
		local s = bol(table.remove(a), ";")
		local y = { tur = s[2], sivi = tonumber(s[3]), egilim = tonumber(s[4]), dolu = tonumber(s[5]), hacim = tonumber(s[6]), bakis = {}, yerler = {} }
		for _, n in ipairs(bol(s[7] or "", "_")) do
			local k = bol(n, ",")
			y.bakis[#y.bakis + 1] = { tonumber(k[1]), tonumber(k[2]), tonumber(k[3]) }
		end
		for _, n in ipairs(bol(s[8] or "", "_")) do
			local k = bol(n, ",")
			y.yerler[#y.yerler + 1] = { parca = tonumber(k[1]), v = { tonumber(k[2]), tonumber(k[3]), tonumber(k[4]) } }
		end
		table.insert(d.yakitlar, 1, y)
	end
	d.dugmeler = {}
	if #a > 8 and a[#a]:sub(1, 2) == "B;" then                         -- ac-kapa dugmeleri: parca, yer
		for _, n in ipairs(bol(table.remove(a):sub(3), "_")) do
			local k = bol(n, ",")
			d.dugmeler[#d.dugmeler + 1] = { parca = tonumber(k[1]), x = tonumber(k[2]), y = tonumber(k[3]), z = tonumber(k[4]) }
		end
	end
	for i = 8, #a do
		local s = bol(a[i], ";")
		d.parcalar[#d.parcalar + 1] = { v = { tonumber(s[1]), tonumber(s[2]), tonumber(s[3]) },
			kay = { tonumber(s[4]), tonumber(s[5]), tonumber(s[6]) }, hucre = tonumber(s[7]),
			alt = { tonumber(s[9]), tonumber(s[10]), tonumber(s[11]) }, ust = { tonumber(s[12]), tonumber(s[13]), tonumber(s[14]) }, yanici = {} }
		for _, n in ipairs(bol(s[15] or "", "_")) do
			local k = bol(n, ",")
			if #k == 3 then table.insert(d.parcalar[#d.parcalar].yanici, { tonumber(k[1]), tonumber(k[2]), tonumber(k[3]) }) end
		end
		local kure = {}
		for _, n in ipairs(bol(s[16] or "", "_")) do
			local k = bol(n, ",")
			if #k == 4 then kure[#kure + 1] = { tonumber(k[1]), tonumber(k[2]), tonumber(k[3]), tonumber(k[4]) } end
		end
		d.parcalar[#d.parcalar].kure, d.parcalar[#d.parcalar].kaynak = kure, tonumber(s[17]) or 0
	end
	d.degme = zaman.degme or nil
	if d.degme then
		local n = {}
		for _, p in ipairs(d.parcalar) do
			for _, k in ipairs(p.kure) do n[#n + 1] = { k[1] / 4, k[2] / 4, k[3] / 4, k[4] / 4 } end
		end
		if #n > 0 then
			d.degme.nokta = n
			d.olc_temas = true
		end
	end
	-- Butun parcalar tek dosyadan, tek arac grubu olarak, eski aracla ayni yone bakarak dogar.
	-- (moveVehicle donusu baska bir nokta etrafinda yapiyor; sonradan dondurmek araci kaydiriyordu.)
	local x, y, z = matrix.position(m)
	local id, oldu, grup = server.spawnVehicle(konumla(m, x, y + 40, z), a[6])
	degisimler[#degisimler + 1] = d
	if not oldu then return degisim_iptal(d, "the game could not open the pieces file") end
	if type(grup) == "table" then
		for _, e in pairs(grup) do d.idler[#d.idler + 1] = e end
	end
	if #d.idler == 0 then d.idler[1] = id end
	table.sort(d.idler)
	for _, e in ipairs(d.idler) do kaydet_id(e) end
	if kirinti then kirinti_dogur(d, kirinti, m) end
end

-- Aracin merkezi, dosyadaki yerlesime gore (blok cinsinden)
local function tasarim_merkezi(id)
	local m, ok = server.getVehiclePos(id)
	local n, ok2 = server.getVehiclePos(id, 0, 0, 0)
	if not (ok and ok2) then return nil end
	local x, y, z = matrix.position(m)
	local a, b, c = matrix.position(n)
	local k = matrix.invert(konumla(m, 0, 0, 0))
	local p, q, r = matrix.multiplyXYZW(k, x - a, y - b, z - c, 0)
	return { p * 4, q * 4, r * 4 }
end

-- Hangi arac hangi parca? Oyun dosyadaki sirayla numaralar; merkezi parcanin kutusunda mi diye
-- dogrula. Sira tutmuyorsa her parcaya merkezi en yakin araci ver.
local function parca_esle(d)
	if #d.idler ~= #d.parcalar then return false end
	local merkez, sirali = {}, true
	for i, p in ipairs(d.parcalar) do
		local c = tasarim_merkezi(d.idler[i])
		if not c then return false end
		merkez[i] = c
		for k = 1, 3 do sirali = sirali and c[k] >= p.alt[k] - 1.5 and c[k] <= p.ust[k] + 1.5 end
	end
	if sirali then return true end
	sirali = true                                     -- merkez disarida kalsa da hucre sayilari tutuyorsa sira dogrudur
	for i, p in ipairs(d.parcalar) do
		local bilgi, ok = server.getVehicleComponents(d.idler[i])
		if not (ok and bilgi and bilgi.voxels) or math.abs(bilgi.voxels - p.hucre) > p.hucre * 0.15 + 2 then sirali = false end
	end
	if sirali then return true end
	local bos, yeni = {}, {}
	for i in ipairs(d.idler) do bos[i] = true end
	for i, p in ipairs(d.parcalar) do
		local en, sec
		for j in pairs(bos) do
			local u = 0
			for k = 1, 3 do u = u + math.max(p.alt[k] - 1.5 - merkez[j][k], 0, merkez[j][k] - p.ust[k] - 1.5) ^ 2 end
			local bilgi = server.getVehicleComponents(d.idler[j])
			if u == 0 then u = math.abs((bilgi and bilgi.voxels or 0) - p.hucre) / 1e6 end
			if not en or u < en then en, sec = u, j end
		end
		if en > 0.5 then return false end
		yeni[i], bos[sec] = d.idler[sec], nil
	end
	d.idler, d.karisik = yeni, true
	return true
end

-- Elektrik salteri acik mi? Oyun soylemiyor; acikken aku dolulugu surekli degisir, kapaliyken sabit kalir
local function akim_olc(id, a)
	if not a.akuler then
		local bilgi, ok = server.getVehicleComponents(id)
		if not ok or not bilgi then return end
		a.akuler, a.akim_bas, a.dugme_adi = {}, tik, {}
		for _, b in pairs(bilgi.components and bilgi.components.batteries or {}) do
			if #a.akuler < 6 and b.pos then a.akuler[#a.akuler + 1] = { x = b.pos.x, y = b.pos.y, z = b.pos.z, ilk = b.charge } end
		end
		for _, b in pairs(bilgi.components and bilgi.components.buttons or {}) do a.dugme_adi[b.name or ""] = true end
	end
	a.dolu = 0
	for _, b in ipairs(a.akuler) do
		local t, ok = server.getVehicleBattery(id, b.x, b.y, b.z)
		if ok and t and t.charge then
			if b.ilk and t.charge ~= b.ilk then a.akim = tik end
			b.ilk = t.charge
			a.dolu = math.max(a.dolu, t.charge)
		end
	end
end

-- "1": son saniyelerde akim var, "0": 10 saniyedir yok, "": bilinmiyor
local function akim_durumu(a)
	if not a or not a.akuler or #a.akuler == 0 then return "" end
	if a.akim and tik - a.akim < 300 then return "1" end
	if tik - (a.akim or a.akim_bas) > 600 and a.dolu > 0 and a.dolu < 0.9999 then return "0" end
	return ""
end

function onButtonPress(id, kisi, ad, basili)
	local a = araclar[id]
	if not a or basili == false or not ad or ad == "" then return end
	if a.dugme_adi and a.dugme_adi[ad] then return end          -- durumu zaten okunabilen dugme
	a.basim[ad] = (a.basim[ad] or 0) + 1
	if basis_raporu < 10 then
		basis_raporu = basis_raporu + 1
		iste("/rapor?basildi=" .. kodla(ad) .. "&deger=" .. tostring(basili), function() end, function() end)
	end
end

-- Su an acik olan dugmeler; parcalar ayni durumda dogsun diye yardimci programa gider
local function dugme_eki(id, es)
	local a = araclar[id]
	local basim = {}
	for ad, n in pairs(a and a.basim or {}) do
		if #basim < 12 then basim[#basim + 1] = kodla((kodla(ad):gsub("_", "%%%%5F"))) .. ":" .. n end
	end
	local ek = "&salter=" .. table.concat(basim, "_") .. "&akim=" .. akim_durumu(a) .. "&kul=" .. (#icindekiler(id) > 0 and 1 or 0)
	local t = {}
	for i = 0, #(es or {}) do
		local bilgi = server.getVehicleComponents(i == 0 and id or es[i])
		for _, b in pairs(bilgi and bilgi.components and bilgi.components.buttons or {}) do
			if b.on == true and b.pos and #t < 200 then t[#t + 1] = string.format("%.0f,%.0f,%.0f", b.pos.x, b.pos.y, b.pos.z) end
		end
	end
	return ek .. "&dugme=" .. table.concat(t, "_")
end

local function en_alt(noktalar_, m)
	local y = math.huge
	for _, q in ipairs(noktalar_) do y = math.min(y, m[2] * q[1] + m[6] * q[2] + m[10] * q[3] + m[14] - q[4]) end
	return y
end

-- Yer yuksekligini soran komut yok; ama arac yere carptiysa yer, carpma anindaki en alcak noktasindadir.
-- Asagi inisin birden kesildigi kareyi bulur; yere carpma degilse (havada, duvara, mermi) nil doner.
local function temas_bul(id, a, vuruslar)
	local iz, en, j = a.iz, 1.5, nil
	for k = 1, math.min(#iz - 2, 22) do
		local f = (iz[k][2] - 2 * iz[k + 1][2] + iz[k + 2][2]) * 60
		if f > en then en, j = f, k + 1 end
	end
	if not j then return end
	local once, sonra, fark = {}, {}, 0
	for k = 1, 3 do
		once[k], sonra[k] = (iz[j][k] - iz[j + 1][k]) * 60, (iz[1][k] - iz[2][k]) * 60
		fark = fark + (sonra[k] - once[k]) ^ 2
	end
	if en < 0.3 * math.sqrt(fark) or fark > 160000 then return end
	local tas, ok = server.getVehiclePos(id, 0, 0, 0)
	if not ok then return end
	local pay = matrix.multiply(matrix.invert(iz[1][4]), tas)
	local t = { m = matrix.multiply(iz[j][4], pay), m0 = matrix.multiply(iz[j + 1][4], pay), hiz = { sonra[1], 0, sonra[3] }, nokta = {} }
	-- Yokus asagi: yerin itisi gidis yonune yatiktir, arac ilerledikce yer de alcalir
	local yatay = math.sqrt(once[1] ^ 2 + once[3] ^ 2)
	t.egim = yatay > 1 and math.max(0, math.min(1, ((sonra[1] - once[1]) * once[1] + (sonra[3] - once[3]) * once[3]) / yatay / en)) or 0
	for i = 1, math.min(12, #vuruslar) do t.nokta[i] = { vuruslar[i].x / 4, vuruslar[i].y / 4, vuruslar[i].z / 4, 0.12 } end
	return t
end

local function temas_olc(t)
	t.yer = en_alt(t.nokta, t.m)
	t.ust = math.max(t.yer, math.min(t.yer + 1.5, en_alt(t.nokta, t.m0)))      -- yer bu ikisinin arasinda
end

-- Arac temastan sonra yerin altina indiyse kac metre kaldirilmali (m: tasarimin 0,0,0 noktasi)
local function batik(t, m)
	if #t.nokta == 0 or t.yer < 2.5 then return 0 end                          -- deniz: orada batmak dogaldir
	local yol = math.sqrt((m[13] - t.m[13]) ^ 2 + (m[15] - t.m[15]) ^ 2)
	local y = en_alt(t.nokta, m)
	-- Yokus asagi kayan arac da alcalir ama hizlanarak dusmez; serbest dusmuyorsa genis pay birak
	if y >= t.yer - 0.5 - ((t.serbest and 0.15 or 0.5) + t.egim) * yol then return 0 end
	return t.ust - t.egim * yol - y + 0.05
end

-- Parcalar hazirlanana kadar (0,2-1,5 sn) arac kendi haline kalir; zemini delerse ilk yere degdigi yukseklikte tut
local function beklet_tik()
	for id, b in pairs(bekletilen) do
		if not araclar[id] or not server.getVehicleSimulating(id) or tik > b.son then
			bekletilen[id] = nil
		else
			if not b.tut then
				local m, ok = server.getVehiclePos(id, 0, 0, 0)
				local o = server.getVehiclePos(id)
				table.insert(b.y, 1, o[14])
				b.y[8] = nil
				if #b.y == 7 then                                  -- son 6 karede yer cekimiyle hizlaniyor mu
					local v1, v0 = (b.y[1] - b.y[3]) * 30, (b.y[5] - b.y[7]) * 30
					b.t.serbest = v1 < -1.5 and v1 - v0 < -0.33
				end
				local k = ok and batik(b.t, m) or 0
				if k > 0 then
					b.tut, b.t.tutulan = {}, k
					for j = 0, #b.es do
						local e = b.es[j] or id
						local h, var = server.getVehiclePos(e)
						if var then b.tut[e] = konumla(h, h[13], h[14] + k, h[15]) end
					end
				end
			end
			for e, h in pairs(b.tut or {}) do server.moveVehicle(e, h) end
		end
	end
end

-- Gaz kolunun degerini oyun yalnizca kendi durum dosyasina yaziyor, onu da arac bosaltilirken. Kopacagi kesinlesen
-- araci oldugu yerde bir an yeniden yukletip dosyayi yazdiririz (2 kare; hizi ve durumu korunur, oturanlar geri oturtulur).
local function kol_yazdir(id, a)
	if not a or a.bagli or not yuklu[id] or not server.getVehicleSimulating(id) then return 0 end
	local m, ok = server.getVehiclePos(id)
	if not ok then return 0 end
	local bilgi, gecen = server.getVehicleComponents(id), {}
	a.oturanlar = {}
	for _, k in pairs(bilgi and bilgi.components and bilgi.components.seats or {}) do
		if k.seated_id and k.seated_id > 0 and k.pos and not gecen[k.seated_id] and kisinin_araci(k.seated_id) == id then
			gecen[k.seated_id] = true
			a.oturanlar[#a.oturanlar + 1] = { kim = k.seated_id, pos = k.pos }
		end
	end
	SILAH.npc_oturanlar(id, a.oturanlar, gecen)
	a.yeniden = tik
	server.setVehiclePos(id, m)
	return id
end

local function vur(id, siddet, yon, vuruslar, ilk, isabet)
	local a = araclar[id]
	if not a or a.mesgul then return end
	a.mesgul = true
	if a.kok.ek and suren_vurma + #degisimler >= EN_COK_ES then
		vurma_sirasi[#vurma_sirasi + 1] = { a = a, id = id, siddet = siddet, yon = yon, vuruslar = vuruslar, ilk = ilk, isabet = isabet, son = tik + 180 }
		return
	end
	suren_vurma = suren_vurma + 1
	local es, es_ad = {}, {}
	for _, e in ipairs(not a.kok.ek and a.kok.oyuncu == id and a.kok.grup or {}) do
		local b = araclar[e]
		if b and b.bagli == id and not b.mesgul and yuklu[e] then
			b.mesgul = true
			es[#es + 1], es_ad[#es_ad + 1] = e, kodla(b.ad)
		end
	end
	local zaman = { ilk = ilk or tik, istek = tik, nokta = #vuruslar, isabet = isabet, yon = yon, es = es, degme = ilk and temas_bul(id, a, vuruslar) }
	if zaman.degme then
		if #zaman.degme.nokta > 0 then temas_olc(zaman.degme) end
		bekletilen[id] = { t = zaman.degme, es = es, y = {}, son = tik + ZAMAN_ASIMI + 700 }
	end
	local v = {}
	for i = 1, math.min(12, #vuruslar) do v[i] = vuruslar[i].x .. "," .. vuruslar[i].y .. "," .. vuruslar[i].z end
	local yol = string.format("/vur?ad=%s&s=%.2f&esik=%.2f&yon=%.3f,%.3f,%.3f&v=%s",
		kodla(a.ad), siddet * (isabet and isabet.kat or 1), isabet and 4 * isabet.kat or g_savedata.esik, yon[1], yon[2], yon[3], table.concat(v, "_")) .. "&guc=" .. (isabet and isabet.guc or g_savedata.guc) .. "&kir=" .. g_savedata.kirinti * (a.kok.ek and 0.1 or isabet and isabet.kir or 1) .. dugme_eki(id, es) .. dump_eki() .. (a.kanit or "") .. (#es > 0 and string.format("&esneme=%.2f&es=", a.bag_en or 0) .. table.concat(es_ad, ",") or "")
	a.kanit = nil
	if #es == 0 and not a.bagli then yol = yol .. "&kol=1" end
	local yanit, olmadi
	yanit = function(c)
		if c[2] == "KOL" then return iste(string.format("/kol?ad=%s&durum=%.0f", kodla(a.ad), kol_yazdir(id, araclar[id])), yanit, olmadi) end
		suren_vurma = math.max(0, suren_vurma - 1)
		if c[2] == "PARCA" then
			if c[7] then acik_adlar[c[7]] = 0 end
			if isabet then isabet.yara.zor = math.max(0, isabet.yara.zor - 1) end
			degisim_baslat(id, c, siddet, zaman)
		else
			es_birak(es)
			bekletilen[id] = nil
			if not araclar[id] then return end
			a.mesgul, a.korumali = false, tik + 30
			if isabet then
				local y = isabet.yara
				y.zor, y.tik = y.zor + 1, tik                   -- yalniz vurulan yer zayiflar; sonraki isabet orada daha cok koparir
				if y.zor > 7 then y.zor, y.sus = 5, tik + 1800 end      -- hic kopmuyorsa bir sure ugrasma
				a.kok.mermi_son = tik + 30
			end
			if g_savedata.mesaj and (#vuruslar > 0 or not ilk) and not isabet and not a.kok.ek then yaz(string.format("Crash %.1f m/s: the hull held", siddet)) end
		end
	end
	olmadi = function(n)
		suren_vurma = math.max(0, suren_vurma - 1)
		es_birak(es)
		bekletilen[id] = nil
		if araclar[id] then a.mesgul, a.korumali = false, tik + 300 end
		yaz(n)
	end
	iste(yol, yanit, olmadi)
end

local function vurma_tik()
	while #vurma_sirasi > 0 and suren_vurma + #degisimler < EN_COK_ES do
		local v = table.remove(vurma_sirasi, 1)
		if araclar[v.id] == v.a then
			v.a.mesgul = false
			if tik <= v.son then vur(v.id, v.siddet, v.yon, v.vuruslar, v.ilk, v.isabet) else v.a.iz = {} end
		end
	end
end

-- Oyun hasari, arac yavaslamadan bir iki kare once bildirebiliyor: isabet kararindan once carpma mi diye bu kadar bekle
local CARPMA_PAYI = 5
-- Son 30 tikteki hasari noktalara topla, en cok hasar alan once (yas: bundan yeni olanlari katma)
local function hasar_topla(a, yas)
	local t, liste = {}, {}
	for z in pairs(a.hasar.tas or {}) do if z < tik - 30 then a.hasar.tas[z] = nil end end
	for i = #a.hasar, 1, -1 do
		local h = a.hasar[i]
		if h.tik < tik - 30 or h.nokta and h.nokta.onarildi then
			table.remove(a.hasar, i)
		elseif h.tik <= tik - (yas or 0) then
			local k = h.x .. "," .. h.y .. "," .. h.z
			if not t[k] then
				t[k] = { x = h.x, y = h.y, z = h.z, miktar = 0 }
				liste[#liste + 1] = t[k]
			end
			t[k].miktar = t[k].miktar + h.miktar
		end
	end
	table.sort(liste, function(p, q) return p.miktar > q.miktar end)
	return liste
end

-- Son 3 karede bir anda gelen toplam hasar (yerde surtunme hasari zamana yayilir, patlama yayilmaz)
local function ani_hasar(a)
	local toplam = 0
	for _, h in ipairs(a.hasar) do if h.tik >= tik - 3 - CARPMA_PAYI and h.tik <= tik - CARPMA_PAYI then toplam = toplam + h.miktar end end
	for z, q in pairs(a.hasar.tas or {}) do if z >= tik - 3 - CARPMA_PAYI and z <= tik - CARPMA_PAYI then toplam = toplam + q.miktar end end
	return toplam
end

-- Listeye en cok 400 nokta girer; fazlasinin yalniz sayisi ve toplami tutulur (tas), boylece buyuk patlama kucuk sanilmaz
function SILAH.ekle(liste, h)
	if #liste < 400 then liste[#liste + 1] = h return end
	local tas = liste.tas or {}
	liste.tas = tas
	local q = tas[h.tik] or { n = 0, miktar = 0 }
	tas[h.tik] = q
	q.n, q.miktar = q.n + 1, q.miktar + h.miktar
end

-- Mermi gecmisi: bir karede 7'den cok nokta zaten mermi degildir, sekizinciden sonrasi saklanmaz
function SILAH.mermi_ekle(l, h)
	if l.tik ~= h.tik then l.tik, l.n = h.tik, 0 end
	l.n = l.n + 1
	if l.n > 8 then return end
	if #l >= 400 then table.remove(l, 1) end
	l[#l + 1] = h
end

-- Aracin vurulan yerleri: { x, y, z, zor (tutmayan kopma), tik }. 2 dakika hatirlanir.
local YARA_OMRU = 7200
local function yara_bul(a, h)
	local l = a.kok.yaralar or {}
	a.kok.yaralar = l
	local en, uzak
	for i = #l, 1, -1 do
		local y = l[i]
		if y.tik > tik or y.tik < tik - YARA_OMRU then
			table.remove(l, i)
		else
			local u = math.max(math.abs(y.x - h.x), math.abs(y.y - h.y), math.abs(y.z - h.z))
			if u <= 8 and (not uzak or u < uzak) then en, uzak = y, u end
		end
	end
	if not en then
		en = { x = h.x, y = h.y, z = h.z, zor = 0, tik = tik, sus = 0 }
		l[#l + 1] = en
		if #l > 16 then table.remove(l, 1) end
	end
	en.tik = tik
	return en
end

-- Patlama: tek karede, birbirine bitisik cok blok hasar alir. Degme ve surtunme ise dagiliktir ya da ardi ardina karelerde surer.
-- Donen: patlamanin ortasindaki nokta, o patlamanin toplam hasari
local function patlama_bul(a, en_az)
	local kare = {}
	for _, h in ipairs(a.hasar) do
		local k = kare[h.tik] or { n = 0, tik = h.tik }
		kare[h.tik] = k
		k.n, k[#k + 1] = k.n + 1, h
	end
	local p, dolu = nil, 0
	for t, k in pairs(kare) do
		if k.n >= 4 then dolu = dolu + 1 end
		-- Taze olsun: eskiyince oncesi unutulur, surtunmenin son karesi patlama sanilir
		if t <= tik - CARPMA_PAYI - (k.n < 14 and 2 or 0) and t >= tik - 15 and (not p or k.n > p.n or k.n == p.n and t < p.tik) then p = k end
	end
	if not p or p.n < en_az or dolu >= 5 then return end
	-- Oncesi ve sonrasi sessiz olmali (seri atan top 7-8 karede bir vurur); kucuk patlamada daha genis bak
	local genis = p.n < 14 and 5 or 3
	for f = -genis, genis do
		local k = kare[p.tik + f]
		if k and f ~= 0 and f ~= 1 and k.n > p.n * 0.25 then return end
	end
	if kare[p.tik + 1] and kare[p.tik + 1].n > p.n * 0.5 then return end
	-- Birbirine bitisik en kalabalik kume (2 blokluk hucreler): ayni karedeki uzak vuruslar ayri sayilir
	local hucre, sira = {}, {}
	for _, h in ipairs(p) do
		local k = (math.floor(h.x / 2) + 5000) * 100000000 + (math.floor(h.y / 2) + 5000) * 10000 + math.floor(h.z / 2) + 5000
		local c = hucre[k]
		if not c then
			c = { k = k, toplam = 0 }
			hucre[k], sira[#sira + 1] = c, c
		end
		c.toplam = c.toplam + h.miktar
		local var = false
		for _, q in ipairs(c) do var = var or q.x == h.x and q.y == h.y and q.z == h.z end
		if not var then c[#c + 1] = h end
	end
	local kume
	for _, ilk in ipairs(sira) do
		if not ilk.gorulen then
			local l, u, i = { toplam = 0 }, { ilk }, 1
			ilk.gorulen = true
			while u[i] do
				local c = u[i]
				l.toplam = l.toplam + c.toplam
				for _, h in ipairs(c) do l[#l + 1] = h end
				for x = -1, 1 do
					for y = -1, 1 do
						for z = -1, 1 do
							local b = hucre[c.k + x * 100000000 + y * 10000 + z]
							if b and not b.gorulen then b.gorulen, u[#u + 1] = true, b end
						end
					end
				end
				i = i + 1
			end
			if not kume or #l > #kume then kume = l end
		end
	end
	if #kume < en_az then return end
	local tas = a.hasar.tas and a.hasar.tas[p.tik]
	if tas and #kume * 2 < p.n then tas = nil end
	local n = #kume + (tas and tas.n or 0)
	local alt, ust, orta, ince = {}, {}, {}, false
	for i, e in ipairs({ "x", "y", "z" }) do
		local t = 0
		for _, h in ipairs(kume) do
			alt[i], ust[i], t = math.min(alt[i] or h[e], h[e]), math.max(ust[i] or h[e], h[e]), t + h[e]
		end
		orta[i] = t / #kume
		if ust[i] - alt[i] > 2.6 * n ^ (1 / 3) + 2 then return end
		ince = ince or ust[i] == alt[i]
	end
	-- Hasarla birlikte arac sarsildiysa kucuk ya da tek katli iz bir yere degmedir
	if (a.sarsma or -99) >= p.tik - 1 and a.sarsma <= tik and (n < 14 or ince) then return end
	local en, uzak
	for _, h in ipairs(kume) do
		local u = (h.x - orta[1]) ^ 2 + (h.y - orta[2]) ^ 2 + (h.z - orta[3]) ^ 2
		if not uzak or u < uzak then en, uzak = h, u end
	end
	return { x = en.x, y = en.y, z = en.z, miktar = en.miktar, n = n }, kume.toplam + (tas and tas.miktar or 0)
end

-- Son 10 saniyede ayni bolgeye gelen mermiler (3 saniyeden eskileri giderek az sayilir): { x, y, z, miktar } ya da nil. Surtunme ve degme sayilmaz:
-- onlar bir karede cok noktaya ya da ardi ardina her karede hasar verir, mermi araliklidir.
-- Yanan aracta yangin da araliklarla hasar verir ama her noktaya tek tek; mermi ayni noktaya pes pese gelir (tufek 7 karede bir).
local function mermi_topla(a, yaniyor)
	local kare, dizi, son = {}, {}, nil
	for i = #a.mermi, 1, -1 do
		local h = a.mermi[i]
		if h.tik < tik - 600 or h.nokta and h.nokta.onarildi then
			table.remove(a.mermi, i)
		else
			kare[h.tik] = (kare[h.tik] or 0) + 1
			local o = dizi[h.tik] or { h = h, x = 0, y = 0, z = 0 }
			dizi[h.tik] = o
			o.x, o.y, o.z = math.max(o.x, math.abs(h.x - o.h.x)), math.max(o.y, math.abs(h.y - o.h.y)), math.max(o.z, math.abs(h.z - o.h.z))
		end
	end
	local tekrar, onceki = {}, {}
	if yaniyor then
		for _, h in ipairs(a.mermi) do
			local k = h.x .. "," .. h.y .. "," .. h.z
			local o = onceki[k]
			if o and h.tik - o.tik >= 3 and h.tik - o.tik <= 30 then tekrar[h], tekrar[o] = true, true end
			if not o or h.tik - o.tik >= 3 then onceki[k] = h end
		end
	end
	-- Delici mermi tek karede art arda dizili birkac blogu deler
	local delici = {}
	for t, n in pairs(kare) do
		if n >= 4 and n <= 7 and not (kare[t - 1] or kare[t + 1] or kare[t - 2] or kare[t + 2]) then
			local o = dizi[t]
			if (o.x > 0 and 1 or 0) + (o.y > 0 and 1 or 0) + (o.z > 0 and 1 or 0) == 1 and o.x + o.y + o.z <= 7 then delici[t] = true end
		end
	end
	local function mermi_mi(h)
		if delici[h.tik] and not yaniyor then return true end
		if yaniyor then return h.miktar >= SILAH.MERMI or tekrar[h] and kare[h.tik] <= 5 end
		return h.miktar >= SILAH.MERMI or kare[h.tik] <= 3 and not (kare[h.tik - 1] and kare[h.tik + 1]) and not (kare[h.tik - 1] and kare[h.tik - 2]) and not (kare[h.tik + 1] and kare[h.tik + 2])
	end
	for _, h in ipairs(a.mermi) do if h.tik <= tik - CARPMA_PAYI and mermi_mi(h) then son = h end end
	if not son or son.tik <= (a.mermi_islenen or -1) then return end      -- son denemeden beri yeni mermi yok
	local n = { x = son.x, y = son.y, z = son.z, miktar = 0, tik = son.tik }
	for _, h in ipairs(a.mermi) do
		if h.tik <= tik - CARPMA_PAYI and mermi_mi(h) and math.abs(h.x - son.x) <= 5 and math.abs(h.y - son.y) <= 5 and math.abs(h.z - son.z) <= 5 then n.miktar = n.miktar + h.miktar * math.min(1, (h.tik - tik + 600) / 420) * (h.miktar < SILAH.MERMI and delici[h.tik] and 3 / kare[h.tik] or 1) end
	end
	return n
end

-- En cok hasar goren yer ve cevresinde r bloklik kure: yardimci program bu noktalarin arasini koparir
local function delik(h, r)
	local o, l = h[1], { h[1] }
	for i = 0, 10 do
		local z = 1 - 2 * (i + 0.5) / 11
		local k, c = math.sqrt(1 - z * z) * r, i * 2.39996
		l[#l + 1] = { x = math.floor(o.x + k * math.cos(c) + 0.5), y = math.floor(o.y + k * math.sin(c) + 0.5), z = math.floor(o.z + r * z + 0.5) }
	end
	return l
end

-- Isabetin yonu: aracin agirlik merkezinden vurulan yere dogru (carpmada engelin oldugu yon gibi)
local function isabet_yonu(id, h)
	local m, ok = server.getVehiclePos(id)
	local t, var = server.getVehiclePos(id, 0, 0, 0)
	if not ok or not var then return { 0, 0, 1 } end
	local ox, oy, oz = matrix.multiplyXYZW(matrix.invert(t), m[13], m[14], m[15], 1)
	local x, y, z, n = 0, 0, 0, 0
	for _, q in ipairs(h) do x, y, z, n = x + q.x * q.miktar, y + q.y * q.miktar, z + q.z * q.miktar, n + q.miktar end
	x, y, z = x / n / 4 - ox, y / n / 4 - oy, z / n / 4 - oz
	local boy = math.sqrt(x * x + y * y + z * z)
	if boy < 0.1 then return { 0, 0, 1 } end
	return { x / boy, y / boy, z / boy }
end

local function arac_tik(id, a)
	local m, ok = orta_konum(id, a)
	if not ok then
		araclar[id] = nil
		return
	end
	if a.bagli and not araclar[a.bagli] then a.bagli = nil end
	if not yuklu[id] or a.mesgul or a.bagli or a.kok.kucuk then      -- kilitli ekstra ana govdeyle birlikte kopar
		a.iz, a.teyit, a.olay = {}, nil, nil
		return
	end
	if (tik + id) % 30 == 0 then akim_olc(id, a) end
	local x, y, z = matrix.position(m)
	-- Kopmadan sonra govdeyi yatayda biz suruklariz: o sirada yalniz dikey hiz gercektir (dusup yere carpma)
	local sur = a.suruk ~= nil and tik <= a.suruk
	if sur ~= (a.sur_on or false) then
		a.sur_on, a.iz, a.olay, a.teyit, a.hasar, a.mermi = sur, {}, nil, nil, {}, {}
		if not sur then a.korumali = math.max(a.korumali, tik + 45) end
	end
	if sur then x, z = 0, 0 end
	local iz = a.iz
	table.insert(iz, 1, { x, y, z, m })
	iz[32] = nil
	if #iz < 7 or tik < a.korumali then return end
	-- Hiz: simdiki ve 5 tik onceki (m/s). Fark, carpmanin siddeti.
	local s, e = {}, {}
	for k = 1, 3 do
		s[k] = (iz[1][k] - iz[2][k]) * 60
		e[k] = (iz[6][k] - iz[7][k]) * 60
	end
	local dx, dy, dz = e[1] - s[1], e[2] - s[2], e[3] - s[3]
	local fark = math.sqrt(dx * dx + dy * dy + dz * dz)
	if fark > 400 then       -- isinlanma, carpma degil
		a.iz, a.teyit = {}, nil
		return
	end
	a.hiz = math.sqrt(e[1] ^ 2 + e[2] ^ 2 + e[3] ^ 2)
	local t = a.teyit
	if t and tik >= t.son then
		a.teyit = nil
		local hiz = 0
		for k = 1, 3 do hiz = hiz + ((iz[1][k] - iz[math.min(#iz, 12)][k]) * 60 / (math.min(#iz, 12) - 1)) ^ 2 end
		local kayip = t.once - math.sqrt(hiz)
		if kayip >= math.max(g_savedata.esik * 2, t.o.fark * 0.5) then
			a.olay, a.kanit = nil, t.kanit .. string.format("&teyit=%.1f", kayip)
			vur(id, t.o.fark, t.o.yon, hasar_topla(a), t.o.ilk)
			a.hasar = {}
			return
		end
		local r = a.sarsinti
		if not r or tik > r.son then r = { n = 0, en = 0, son = 0 } end
		a.sarsinti = { n = r.n + 1, en = math.max(r.en, t.o.fark), son = tik + 180 }
	end
	local o = a.olay
	-- Az once elenen sarsintinin geri donusunu yeni bir carpma sanma (daha sertse ya da hasar varsa say)
	local r = a.elenen
	local yanki = r and tik < r.son and #a.hasar == 0 and fark < r.fark + 2
	local yeter = fark >= g_savedata.esik
	if sur then yeter = fark >= math.max(5, g_savedata.esik * 1.5) and e[2] <= -g_savedata.esik end
	if yeter and not yanki and (not o or fark > o.fark + 0.5) then
		local lx, ly, lz = matrix.multiplyXYZW(matrix.invert(m), dx, dy, dz, 0)
		a.olay = { fark = fark, yon = { lx, ly, lz }, ilk = o and o.ilk or tik, tepe = tik,
			once = o and o.once or e }
		o = a.olay
	end
	if o then
		a.mermi = {}
		-- Yavaslama artmayi birakinca (en gec 4 tik) hemen kir
		local h = hasar_topla(a)
		-- Bir iki noktadaki ufak hasar (mermi kovani, suren yangin) carpma kaniti degildir
		local toplam = 0
		for _, n in ipairs(h) do toplam = toplam + n.miktar end
		local yaniyor = yanginlar[id] and #yanginlar[id] > 0
		local zayif = #h <= 2 and toplam < 10 or yaniyor and #h <= 3 and h[1] and h[1].miktar < SILAH.HASAR_ESIGI
		local r = a.sarsinti                    -- ust uste titreyen aracta parcalar birbirine de vurur
		if r and r.n >= 3 and tik <= r.son and toplam < 30 then zayif = true end
		if #h > 0 and not zayif then
			if tik > o.tepe or tik >= o.ilk + 4 then
				a.olay = nil
				a.kanit = string.format("&nokta=%d&hasar=%.0f", #h, toplam)
				vur(id, o.fark, o.yon, h, o.ilk)
				a.hasar = {}
			end
		elseif tik >= o.tepe + 4 or tik >= o.ilk + 10 then
			-- Oyun hic hasar bildirmedi: sarsinti, suspansiyon ya da sert manevra olabilir.
			-- Ancak hiz iki kat esik kadar degistiyse VE oyle kaldiysa carpma say.
			a.olay = nil
			local kalici, bas = 0, tik - o.ilk + 6
			-- Olaydan onceki hiz: titreyen aracta tek kare yaniltir, uc karenin ortalamasini al
			if #iz >= bas + 3 then
				for k = 1, 3 do o.once[k] = (iz[bas][k] - iz[bas + 3][k]) * 20 end
			end
			for k = 1, 3 do kalici = kalici + (o.once[k] - (iz[1][k] - iz[4][k]) * 20) ^ 2 end
			kalici = math.sqrt(kalici)
			local once, simdi = 0, 0
			for k = 1, 3 do once, simdi = once + o.once[k] ^ 2, simdi + ((iz[1][k] - iz[4][k]) * 20) ^ 2 end
			local kayip = math.sqrt(once) - math.sqrt(simdi)
			-- Manevra: hiz degismeye devam eder ama azalmaz. Carpma: degisim bir anda biter ya da hiz duser.
			local manevra = kalici > o.fark * 1.4 and kayip < o.fark * 0.5
			-- Carpmadan once ve sonra ucus duzgundur. Olayin disindaki karelerde de benzer sarsinti varsa titremedir.
			local olayda, oncesinde = 0, 0
			for i = 1, math.min(#iz - 2, bas + 12) do
				local d2 = 0
				for k = 1, 3 do d2 = d2 + ((iz[i][k] - 2 * iz[i + 1][k] + iz[i + 2][k]) * 60) ^ 2 end
				if i > 2 and i <= bas then olayda = math.max(olayda, d2) else oncesinde = math.max(oncesinde, d2) end
			end
			olayda, oncesinde = math.sqrt(olayda), math.sqrt(oncesinde)
			local titriyor = oncesinde > olayda * 0.5
			-- Hiz dusmediyse degisim ani olmali: 5 kareye yayilan yumusak degisim savrulma ya da sallanmadir
			local titreme = kayip < o.fark * 0.5 and (titriyor or olayda < o.fark * 0.3)
			-- Ust uste sarsilan aracta (sert ucus, geri tepme) hasarsiz carpma icin daha sert degisim iste
			local t = a.sarsinti
			if not t or tik > t.son then t = { n = 0, en = 0, son = 0 } end
			local sinir = g_savedata.esik * 2
			if t.n >= 3 then sinir = math.max(sinir, math.min(t.en * 2, g_savedata.esik * 5)) end
			if o.fark >= sinir and kalici >= o.fark * 0.6 and not manevra and not titreme then
				a.kanit = string.format("&kalici=%.1f&kayip=%.1f&sinir=%.1f&hasar=%.0f&ani=%.1f&once=%.1f", kalici, kayip, sinir, toplam, olayda, oncesinde)
				if titriyor then
					-- Titreyen aracta hemen karar verme: hiz gercekten dusmus mu, 12 kare sonra bak
					local n, once2 = math.min(12, #iz - bas), 0
					for k = 1, 3 do once2 = once2 + ((iz[bas][k] - iz[bas + n][k]) * 60 / n) ^ 2 end
					a.teyit = { son = tik + 12, once = math.sqrt(once2), o = o, kanit = a.kanit }
					a.kanit = nil
				else
					vur(id, o.fark, o.yon, h, o.ilk)
				end
			else
				a.yersiz = (a.yersiz or 0) + 1
				a.elenen = { fark = o.fark, son = tik + 8 }
				a.sarsinti = { n = t.n + 1, en = math.max(t.en, o.fark), son = tik + 180 }
				if tik >= (a.yersiz_son or 0) then
					a.yersiz_son = tik + 300
					iste(string.format("/rapor?yersiz=%d&s=%.2f&kalici=%.2f&kayip=%.1f&yon=%.1f,%.1f,%.1f&once=%.1f,%.1f,%.1f", a.yersiz, o.fark, kalici, kayip,
						o.yon[1], o.yon[2], o.yon[3], o.once[1], o.once[2], o.once[3]), function() end, function() end)
				end
			end
		end
	elseif #a.hasar > 0 or a.alt_hasar then
		if a.hasar[1] and a.hasar[1].kapali and g_savedata.silah > 0 then      -- "weapons 0" iken gelen hasar silah sayilmaz
			for i = #a.hasar, 1, -1 do if a.hasar[i].kapali then table.remove(a.hasar, i) end end
		end
		if a.alt_hasar then                       -- ayri govdeye (kule) gelen vuruslar; arac sarsildiysa vurus degil carpmadir
			if not sur and fark <= math.max(1, a.hiz * 0.06) then
				for _, q in ipairs(a.alt_hasar) do
					SILAH.ekle(a.hasar, q)
					SILAH.mermi_ekle(a.mermi, q)
				end
				for z, q in pairs(a.alt_hasar.tas or {}) do
					a.hasar.tas = a.hasar.tas or {}
					local e = a.hasar.tas[z] or { n = 0, miktar = 0 }
					a.hasar.tas[z] = { n = e.n + q.n, miktar = e.miktar + q.miktar }
				end
			end
			a.alt_hasar = nil
		end
		local h = hasar_topla(a, CARPMA_PAYI)
		if sur then return end                    -- yerde suruklenirken surtunen bloklar yeni bir carpma degildir
		-- Kendi cikardigimiz yangin blogu yavas yavas yakar; bunu mermi hasari sanma
		-- Yangini biz sondurunce kor bir sure daha yakar: hosgoru o an bitmesin, yatan enkaz kendi kendine kiriliyordu
		local kat = (yanginlar[id] and #yanginlar[id] > 0 or a.sonen and tik >= a.sonen and tik < a.sonen + 900) and 3 or 1
		local ani = ani_hasar(a)
		local hizi = 0
		for k = 1, 3 do hizi = hizi + ((iz[1][k] - iz[4][k]) * 20) ^ 2 end
		hizi = math.sqrt(hizi)
		local silah = g_savedata.silah
		if silah <= 0 then return end                     -- silahlar arac parcalamasin
		local yangin_kat = (server.getVehicleFireCount(id) or 0) > 0 and 3 or kat
		local patlama = #h >= 4 and ani >= SILAH.PATLAMA_ESIGI * yangin_kat / silah
		-- Ani hiz degisimi varsa arac bir yere degmistir: o zaman yalniz cok buyuk hasar patlama sayilir
		local orta, guclu
		if fark > math.max(1, hizi * 0.06) then a.sarsma = tik end
		if #a.hasar >= SILAH.PATLAMA_BLOK and fark <= math.max(1, hizi * 0.06) then
			orta, guclu = patlama_bul(a, SILAH.PATLAMA_BLOK * (yangin_kat > 1 and 1.5 or 1) / math.min(1, silah))      -- yangin noktalari tek tek yakar, patlama gibi topluca degil
		end
		if SILAH.yaslaniyor(id) then return end
		if h[1] and (h[1].miktar >= SILAH.HASAR_ESIGI * kat / math.min(1, silah) or patlama or orta) then
			local toplam = 0
			for _, q in ipairs(h) do toplam = toplam + q.miktar end
			toplam = math.max(toplam, patlama and ani or 0)
			if orta then h, toplam = { orta }, guclu end     -- delik patlamanin ortasinda acilsin, gucu yalniz o patlamadan gelsin
			-- Kopan arac hizinin bir kismini yitirir: hizli giderken ufak mermiyle koparma
			if hizi > 15 and toplam < 20 then return end
			-- Mermi yalniz vurdugu yerde delik acar, bomba araci boler: guc toplam hasarla artar
			local guc = toplam * g_savedata.guc / 2 * 4 / g_savedata.esik * silah
			a.kanit = string.format("&isabet=%d&en=%.0f&toplam=%.0f&ani=%.0f", orta and orta.n or #h, h[1].miktar, toplam, ani)
			local yara = yara_bul(a, h[1])
			if guc < SILAH.BOMBA then
				-- Zirh (agirlik bloklari iki kat dayanikli): her tutmayan isabetten sonra ayni yerde daha buyuk delik.
				-- "mermi": yardimci program buyuk aracta da birkac bloklik kopmayi kabul etsin
				local zor = math.min(6, yara.zor + math.max(0, silah - 1))
				a.kanit = a.kanit .. string.format("&mermi=%.0f&zor=%.0f", toplam, zor)
				vur(id, math.min(15.4, 4 + 3.2 * guc ^ 0.19 + 0.35 * zor), isabet_yonu(id, h), delik(h, math.min(5, 0.5 + 0.42 * guc ^ (1 / 3)) + 0.5 * zor), nil,
					{ guc = 0.2, kir = 0.3, kat = 1 + 0.25 * zor, yara = yara })
			else
				vur(id, 4 + math.min(25, 7 + guc / 800), isabet_yonu(id, h), delik(h, 5), nil, { guc = 0.6, kir = 1, kat = 1, yara = yara })
			end
			a.hasar = {}
			a.mermi = {}
			return
		end
		-- Hafif isabetler (tufek, makineli). Hizi degisen arac bir yere degmistir: o hasar mermi degildir
		if fark > math.max(1, hizi * 0.06) then
			for i = #a.mermi, 1, -1 do if a.mermi[i].tik >= tik - 6 and a.mermi[i].miktar < SILAH.MERMI then table.remove(a.mermi, i) end end
		end
		if (a.kok.mermi_son or 0) > tik + 1800 then a.kok.mermi_son = nil end      -- dunya yeniden yuklendi: sayac bastan basladi
		local n = tik >= (a.kok.mermi_son or 0) and mermi_topla(a, (server.getVehicleFireCount(id) or 0) > 0)
		if n then
			local puan = n.miktar * g_savedata.guc / 2 * 4 / g_savedata.esik * silah
			local yara = puan >= (hizi > 15 and 20 or hizi > 3 and SILAH.MERMI * 2 or SILAH.MERMI) and yara_bul(a, n)
			if yara and (yara.sus < tik or yara.sus > tik + 1800) then
				-- Yardimci program buyuk aracta birkac bloklik kopmayi bosa sayar: tutmazsa bir sonraki delik daha genis
				local zor = math.min(6, yara.zor + math.max(0, silah - 1))
				a.kanit = string.format("&mermi=%.0f&zor=%.0f", n.miktar, zor)
				a.kok.mermi_son = tik + 120
				a.mermi_islenen = n.tik
				vur(id, math.min(15.4, 4 + math.min(14, 7 + puan / 20 + zor)), isabet_yonu(id, { n }), delik({ n }, math.min(6, 0.5 + puan / 25 + zor)), nil,
					{ guc = 0.2, kir = 0.2, kat = 1 + 0.15 * zor, yara = yara })
				a.hasar = {}
			end
		end
	end
end

-------------------------------------------------------------------- DEGISIM
-- Cok sert carpmada (hiz kaybi + parcalanma 20 m/s ve ustu) elektrik kesilir: motorlu mafsallar enkazi dondurup durmasin, bosa donsun.
-- Silah isabeti sayilmaz. Oyuncu akuyu yeniden doldurabilir
function SILAH.guc_kesilir(d) return not (d.zaman and d.zaman.isabet) and SILAH.npc_siddet(d) >= 20 end
local function icerik_aktar(d, bilgi)
	local c, kes = bilgi and bilgi.components or {}, SILAH.guc_kesilir(d)
	for _, e in ipairs(d.idler) do
		for _, t in pairs(c.tanks or {}) do
			local yeni, var = server.getVehicleTank(e, t.pos.x, t.pos.y, t.pos.z)
			if var then
				for sivi, miktar in pairs(t.values or {}) do
					if miktar > 0 then server.setVehicleTank(e, t.pos.x, t.pos.y, t.pos.z, miktar, sivi) end
				end
				for sivi, miktar in pairs(yeni and yeni.values or {}) do      -- bitmis yakit dosyadan geri gelmesin
					if miktar > 0 and t.values and (t.values[sivi] or 0) <= 0 then server.setVehicleTank(e, t.pos.x, t.pos.y, t.pos.z, 0, sivi) end
				end
			end
		end
		for _, b in pairs(c.batteries or {}) do
			local _, var = server.getVehicleBattery(e, b.pos.x, b.pos.y, b.pos.z)
			if var and (kes or b.charge) then server.setVehicleBattery(e, b.pos.x, b.pos.y, b.pos.z, kes and 0 or b.charge) end
		end
		for _, h in pairs(c.hoppers or {}) do
			local yeni, var = server.getVehicleHopper(e, h.pos.x, h.pos.y, h.pos.z)
			if var then
				for tur, adet in pairs(h.values or {}) do
					if adet ~= (yeni and yeni.values and yeni.values[tur] or 0) then server.setVehicleHopper(e, h.pos.x, h.pos.y, h.pos.z, adet, tur) end
				end
			end
		end
		for _, g in pairs(c.guns or {}) do
			local _, var = server.getVehicleWeapon(e, g.pos.x, g.pos.y, g.pos.z)
			if var and g.ammo and (g.capacity or 0) > 0 then server.setVehicleWeapon(e, g.pos.x, g.pos.y, g.pos.z, math.min(1, g.ammo / g.capacity)) end
		end
	end
end

-- Tus takimina yazilmis sayi yeni aracta da ayni olsun
local function tus_aktar(d, bilgi)
	local n = 0
	for _, b in pairs(bilgi and bilgi.components and bilgi.components.buttons or {}) do
		if b.pos and type(b.value) == "number" and (b.value ~= 0 or (b.value2 or 0) ~= 0) then
			for _, e in ipairs(d.idler) do
				local t, ok = server.getVehicleButton(e, b.pos.x, b.pos.y, b.pos.z)
				if ok and t and type(t.value) == "number" then
					if b.value2 then server.setVehicleKeypad(e, b.pos.x, b.pos.y, b.pos.z, b.value, b.value2)
					else server.setVehicleKeypad(e, b.pos.x, b.pos.y, b.pos.z, b.value) end
					n = n + 1
				end
			end
		end
	end
	return n
end

-- Dugmeler dosyada dogru durumda dogar; burada yalnizca denetlenir. (pressVehicleButton kullanma: gaz kolunda eklentiyi durduruyor.)
local function dugme_hazirla(d, bilgi, tus)
	local eski = {}
	for _, b in pairs(bilgi and bilgi.components and bilgi.components.buttons or {}) do
		if b.pos and type(b.on) == "boolean" then eski[string.format("%.0f,%.0f,%.0f", b.pos.x, b.pos.y, b.pos.z)] = b.on end
	end
	local g = { liste = {}, son = tik + 6, tur = 0, acik = 0, tus = tus or 0 }
	for _, b in ipairs(d.dugmeler) do
		local on = eski[string.format("%.0f,%.0f,%.0f", b.x, b.y, b.z)]
		if on ~= nil then
			g.liste[#g.liste + 1] = { arac = d.idler[d.eslesti and b.parca or 1], x = b.x, y = b.y, z = b.z, on = on }
			if on then g.acik = g.acik + 1 end
		end
	end
	if #g.liste > 0 or g.tus > 0 then dugme_isleri[#dugme_isleri + 1] = g end
end

local function dugme_tik()
	for i = #dugme_isleri, 1, -1 do
		local g = dugme_isleri[i]
		if tik >= g.son then
			local yanlis = 0
			for _, b in ipairs(g.liste) do
				local t, ok = server.getVehicleButton(b.arac, b.x, b.y, b.z)
				if ok and t and type(t.on) == "boolean" and t.on ~= b.on then
					yanlis = yanlis + 1
				end
			end
			g.tur, g.son = g.tur + 1, tik + 12
			if yanlis == 0 or g.tur > 2 then
				table.remove(dugme_isleri, i)
				iste(string.format("/rapor?dugme=%d&acik=%d&tus=%d&yanlis_kalan=%d", #g.liste, g.acik, g.tus, yanlis), function() end, function() end)
			end
		end
	end
end

-- Oyunun kol, koltuk ve kadran icin gercekte ne verdigini (arac basina bir kez) yardimci programa yaz
local function alan_raporu(d, bilgi)
	if alan_gorulen[d.etiket or ""] then return end
	alan_gorulen[d.etiket or ""] = true
	for _, tur in ipairs({ "buttons", "seats", "dials" }) do
		local yazi, n = {}, 0
		for _, b in pairs(bilgi and bilgi.components and bilgi.components[tur] or {}) do
			n = n + 1
			if n <= 8 then
				local alan = {}
				for k, v in pairs(b) do
					if type(v) ~= "table" then alan[#alan + 1] = tostring(k) .. "=" .. tostring(v):sub(1, 14) end
				end
				table.sort(alan)
				yazi[#yazi + 1] = table.concat(alan, ",")
			end
		end
		iste("/rapor?alan=" .. tur .. "&adet=" .. n .. "&ilk=" .. kodla(table.concat(yazi, "/")), function() end, function() end)
	end
end

local function oturanlari_aktar(d, bilgi)
	local koltuklar = bilgi and bilgi.components and bilgi.components.seats or {}
	local gecen, ham = {}, {}
	local function eskide(arac)
		for j = 0, #d.es do if arac == (d.es[j] or d.eski) then return true end end
	end
	local function gecir(kim, pos)
		for _, e in ipairs(d.idler) do
			local _, var = server.getVehicleSeat(e, pos.x, pos.y, pos.z)
			if var then
				yolcu_ekle(kim, e, pos)
				gecen[kim] = true
				d.yolculu[e] = true
				d.oturan[#d.oturan + 1] = kim
				return true
			end
		end
	end
	SILAH.npc_aktar(d, koltuklar, eskide, gecen)
	for _, k in pairs(koltuklar) do
		local kim = k.seated_id
		ham[#ham + 1] = tostring(kim)
		-- Oyun bos koltuklara da numara yazabiliyor; yalnizca gercekten bu aracta oturani al
		if kim and kim > 0 and not gecen[kim] and eskide(kisinin_araci(kim)) then gecir(kim, k.pos) end
	end
	for _, o in ipairs(araclar[d.eski] and araclar[d.eski].oturanlar or {}) do
		local v = kisinin_araci(o.kim)
		if not gecen[o.kim] and (not v or eskide(v)) then gecir(o.kim, o.pos) end
	end
	local kalan = {}
	for j = 0, #d.es do for _, k in ipairs(icindekiler(d.es[j] or d.eski)) do kalan[#kalan + 1] = k end end
	for _, k in ipairs(kalan) do                       -- koltuk listesinde gorunmeyen oyuncu
		if not gecen[k.kim] then
			for _, koltuk in pairs(koltuklar) do
				if gecir(k.kim, koltuk.pos) then break end
			end
		end
	end
	-- Kimin nerede oturdugu ogrenilemediyse koltuk listesindeki numaralari dene
	if #d.oturan == 0 then
		for _, k in pairs(koltuklar) do
			local v = k.seated_id and k.seated_id > 0 and kisinin_araci(k.seated_id)
			for _, e in ipairs(k.seated_id and k.seated_id > 0 and not SILAH.npc(k.seated_id) and (not v or eskide(v)) and d.idler or {}) do
				local _, var = server.getVehicleSeat(e, k.pos.x, k.pos.y, k.pos.z)
				if var then
					server.setSeated(k.seated_id, e, k.pos.x, k.pos.y, k.pos.z)
					break
				end
			end
		end
	end
	d.koltuk = table.concat(ham, "_")
end

local function kutuda(p, x, y, z)
	return x >= p.alt[1] and x <= p.ust[1] and y >= p.alt[2] and y <= p.ust[2] and z >= p.alt[3] and z <= p.ust[3]
end

-- Eski aractaki hasari ayni bloklara yeniden uygulamak icin siraya koy
local function hasar_aktar(d)
	local n = 0
	for _, h in pairs(d.toplam) do
		for i, e in ipairs(d.idler) do
			if not d.eslesti or kutuda(d.parcalar[i], h.x, h.y, h.z) then
				hasar_sirasi[#hasar_sirasi + 1] = { arac = e, x = h.x, y = h.y, z = h.z, miktar = math.min(100, h.miktar) }
				n = n + 1
			end
		end
	end
	return n
end

local function hasar_tik()
	for _ = 1, math.min(150, #hasar_sirasi) do
		local h = table.remove(hasar_sirasi)
		if yuklu[h.arac] then
			if araclar[h.arac] then araclar[h.arac].sagir = tik + 5 end
			server.addDamage(h.arac, h.miktar, h.x, h.y, h.z, 0.2)
		end
	end
end

-- Kaynagin su anki doluluguna oyundan bak (bos tank yanmaz); oyun bilmiyorsa dosyadaki ilk doluluk kalir
local YANAR_SIVI = { [1] = true, [2] = true, [5] = true, [12] = true }     -- dizel, jet yakiti, ham petrol, hidrojen
local function yakit_olc(id, y, bilgi)
	local c = bilgi and bilgi.components or {}
	if y.tur == "kati" then return end
	local toplam, kapasite, n = 0, 0, 0
	for _, b in ipairs(y.bakis) do
		if y.tur == "batarya" then
			local t, ok = server.getVehicleBattery(id, b[1], b[2], b[3])
			if ok and t and t.charge then toplam, kapasite, n = toplam + t.charge, kapasite + 1, n + 1 end
		else
			local t, ok = server.getVehicleTank(id, b[1], b[2], b[3])
			if not (ok and t and t.values) then
				t = nil
				for _, q in pairs(c.tanks or {}) do
					if q.values and q.pos and q.pos.x == b[1] and q.pos.y == b[2] and q.pos.z == b[3] then t = q end
				end
			end
			local var = 0
			for _, miktar in pairs(t and t.values or {}) do var = var + (tonumber(miktar) or 0) end
			-- Oyun bazi blok havuzlarinin miktarini vermiyor (kapasite 0): bos sayma, dosyadaki dolulugu kullan
			if t and y.tur == "havuz" and (tonumber(t.capacity) or 0) <= 0 and var <= 0 then t = nil end
			if t then
				n = n + 1
				kapasite = kapasite + (tonumber(t.capacity) or 0)
				for sivi, miktar in pairs(t.values) do
					if YANAR_SIVI[tonumber(sivi)] then toplam = toplam + (tonumber(miktar) or 0) end
				end
				if y.tur == "havuz" then break end             -- iki hucresi de ayni havuz
			end
		end
	end
	if n == 0 then return end
	y.canli = true
	if y.tur == "batarya" then
		y.dolu = toplam / kapasite
	else
		if kapasite > 0 then y.hacim = kapasite end
		y.dolu = math.min(1, toplam / math.max(1, y.hacim))
	end
end

local function yangin_yak(e, v, boy, sure)
	local m = blok_konumu(e, v)
	if not m then return end
	local nesne, ok = server.spawnFire(m, boy or 1, 0.5, true, false, e, 0)
	if ok then
		yanginlar[e] = yanginlar[e] or {}
		table.insert(yanginlar[e], { nesne = nesne, v = v, son = tik + (sure or YANGIN_SURESI) })
	end
end

-- Oyun yanginin yerini vermiyor; en cok hasar almis yakit/motor bloklarinda surdur
local function yangin_aktar(d)
	local n = 0
	for _, v in ipairs(d.yanan) do          -- daha once aktarilmis, hala yanan
		for i, e in ipairs(d.idler) do
			if not d.eslesti or kutuda(d.parcalar[i], v[1], v[2], v[3]) then
				yangin_yak(e, v)
				n = n + 1
				break
			end
		end
	end
	if d.yangin <= 0 then return n end
	local aday = {}
	local function ekle(e, v, taban)
		local puan = taban
		for _, h in pairs(d.toplam) do
			if math.abs(h.x - v[1]) + math.abs(h.y - v[2]) + math.abs(h.z - v[3]) <= 5 then puan = puan + h.miktar end
		end
		aday[#aday + 1] = { arac = e, v = v, puan = puan }
	end
	for i, e in ipairs(d.idler) do
		if d.eslesti or i == 1 then
			for _, v in ipairs(d.parcalar[i].yanici) do ekle(e, v, 1) end
		end
	end
	if #aday == 0 then
		for _, h in pairs(d.toplam) do
			for i, e in ipairs(d.idler) do
				if d.eslesti and kutuda(d.parcalar[i], h.x, h.y, h.z) then
					aday[#aday + 1] = { arac = e, v = { h.x, h.y, h.z }, puan = h.miktar }
					break
				end
			end
		end
	end
	if #aday == 0 then aday[1] = { arac = d.idler[1], v = d.parcalar[1].v, puan = 0 } end
	table.sort(aday, function(a, b) return a.puan > b.puan end)
	for i = 1, math.min(#aday, 4, math.ceil(d.yangin / 4)) do
		yangin_yak(aday[i].arac, aday[i].v)
		n = n + 1
	end
	return n
end

-- Carpma yangin cikarmadiysa: zarar goren yakit ve bataryalar turune, doluluguna ve carpmanin sertligine gore tutusur
local function tutustur(d)
	local n, yazi = 0, {}
	for _, y in ipairs(d.yakitlar) do
		local sans = 0
		if y.dolu > 0.01 then sans = math.min(0.95, y.egilim * (0.35 + 0.65 * math.sqrt(math.min(1, y.dolu))) * g_savedata.yangin) end
		local yaniyor = d.yangin > 0
		for _, v in ipairs(d.yanan) do
			local ilk = y.yerler[1].v
			if math.abs(v[1] - ilk[1]) + math.abs(v[2] - ilk[2]) + math.abs(v[3] - ilk[3]) <= 10 then yaniyor = true end
		end
		local tuttu = not yaniyor and math.random() < sans
		if tuttu then
			local litre = y.hacim * y.dolu
			local adet = y.tur == "batarya" and 1 or math.max(1, math.ceil(#y.yerler * math.min(1, litre / 1500)))
			local boy = y.tur == "batarya" and 0.7 or 1 + 1.5 * math.min(1, litre / 3000)
			local sure = y.tur == "batarya" and 1800 or math.floor(math.min(YANGIN_SURESI, 1200 + litre * 4))
			for i = 1, adet do
				local r = y.yerler[i]
				yangin_yak(d.idler[d.eslesti and r.parca or 1], r.v, boy, sure)
				n = n + 1
			end
		end
		yazi[#yazi + 1] = string.format("%s:%s:%.0f:%.2f:%.2f:%s", y.tur, y.canli and "canli" or "dosya", y.hacim, y.dolu, sans, tuttu and "yandi" or yaniyor and "zaten" or "yok")
	end
	d.yakit_yazi = table.concat(yazi, "_")
	return n
end

local function yangin_tik()
	if tik % 60 ~= 0 then return end
	for id, l in pairs(yanginlar) do
		for i = #l, 1, -1 do
			if tik > l[i].son then
				if araclar[id] then araclar[id].sonen = tik end
				server.despawnObject(l[i].nesne, true)
				table.remove(l, i)
			end
		end
	end
end

-- Bir sey ters giderse geri getirebilmek icin: araclardaki kisilerin tasimadan onceki yeri
local function koru_ekle(d)
	local bak = { d.eski }
	for _, e in ipairs(d.kok.grup or {}) do if e ~= d.eski then bak[#bak + 1] = e end end
	for _, e in ipairs(bak) do
		for _, k in ipairs(icindekiler(e)) do
			local var = false
			for _, q in ipairs(korunan) do if q.kim == k.kim then var, q.govde, q.son = true, d.idler[1], tik + 600 end end
			local m, ok = server.getObjectPos(k.kim)
			if not var and ok and m then
				korunan[#korunan + 1] = { kim = k.kim, govde = d.idler[1], yer = { m[13], m[14], m[15] }, son = tik + 600, n = 0 }
			end
		end
	end
end

local function degisim_tik(d)
	if d.asama == "yukle" then
		if d.olc_temas then
			d.olc_temas = nil
			temas_olc(d.degme)
		end
		local eski_a = araclar[d.eski]
		if eski_a and eski_a.yeniden and tik - eski_a.yeniden < 90 and not yuklu[d.eski] then return end      -- kol okunurken bosaltildi, geri geliyor
		if not server.getVehicleSimulating(d.eski) then return degisim_iptal(d, "the vehicle is no longer loaded") end
		for _, e in ipairs(d.es) do
			if not araclar[e] or not server.getVehicleSimulating(e) then return degisim_iptal(d, "an attached part is no longer loaded") end
		end
		if tik - d.basla > ZAMAN_ASIMI then return degisim_iptal(d, "the pieces could not be loaded") end
		local ex, ey, ez = matrix.position((server.getVehiclePos(d.eski)))
		if d.onceki then d.hiz = { (ex - d.onceki[1]) * 60, (ey - d.onceki[2]) * 60, (ez - d.onceki[3]) * 60 } end
		d.onceki = { ex, ey, ez }
		if d.degme and d.degme.tutulan then d.hiz = d.degme.hiz end
		for _, e in ipairs(d.idler) do if not yuklu[e] then return end end
		if #d.idler == 0 then return degisim_iptal(d, "no piece was spawned") end
		d.yuklendi = tik
		d.eslesti = parca_esle(d)
		if d.eslesti and not d.donduruldu then
			-- Parcalar yuklenirken arac donmusse once yukarida, birbirinden ayri dururken dondur; bir tik sonra
			-- yerine koy. (Tasirken dondurmek buyuk araclarda metrelerce kaydirip parcalari ic ice sokuyordu.)
			d.donduruldu = true
			local pm = server.getVehiclePos(d.idler[1])
			local fark, uzak = 0, 1
			for j = 0, #d.es do
				local em = server.getVehiclePos(d.es[j] or d.eski)
				for k = 1, 11 do if k % 4 ~= 0 then fark = math.max(fark, math.abs(em[k] - pm[k])) end end
			end
			for _, p in ipairs(d.parcalar) do
				for k = 1, 3 do uzak = math.max(uzak, math.abs(p.alt[k]) / 4, math.abs(p.ust[k]) / 4) end
			end
			if fark * uzak > 0.1 then
				local ek = 5
				for i, e in ipairs(d.idler) do
					local p, x, y, z = d.parcalar[i], matrix.position((server.getVehiclePos(e)))
					server.moveVehicle(e, konumla((server.getVehiclePos(d.es[p.kaynak] or d.eski)), x, y + ek, z))
					ek = ek + math.sqrt((p.ust[1] - p.alt[1] + 1) ^ 2 + (p.ust[2] - p.alt[2] + 1) ^ 2 + (p.ust[3] - p.alt[3] + 1) ^ 2) / 4 + 1
				end
				d.onden = 1
				return
			end
		end
		local hedef, blok_hedef, alcak = {}, {}, 0
		for i, e in ipairs(d.idler) do
			-- Eslesme yoksa parcalari hic kaydirmadan, ana govdenin noktasina gore yerlestir
			local p = d.parcalar[d.eslesti and i or 1]
			local kay = d.eslesti and p.kay or { 0, 0, 0 }
			local eski = blok_konumu(d.es[p.kaynak] or d.eski, p.v)      -- parca hangi asil aractan geldiyse onun yerine
			local yeni = blok_konumu(d.eslesti and e or d.idler[1], p.v)
			if not eski or not yeni then return degisim_iptal(d, "the position could not be read") end
			local h = matrix.multiply(eski, matrix.translation(kay[1], kay[2], kay[3]))
			local _, y1 = matrix.position(eski)
			local _, y2 = matrix.position(h)
			alcak = math.min(alcak, y2 - y1)
			hedef[i] = matrix.multiply(matrix.multiply(h, matrix.invert(yeni)), (server.getVehiclePos(e)))
			blok_hedef[i] = h
			if i == 1 then d.beklenen = konumla(h, matrix.position(h)) end
		end
		-- Hicbir parca eskisinden asagida (zeminin icinde) baslamasin
		local kaldir = 0.03 - alcak
		local em, tasarim = server.getVehiclePos(d.eski), server.getVehiclePos(d.eski, 0, 0, 0)
		if d.degme then                                  -- arac o sirada yere gomulduyse parcalar yerin ustunde baslasin
			local k = batik(d.degme, tasarim)
			kaldir = math.max(kaldir, k)
			d.degme.tutulan = d.degme.tutulan or k > 0 and k or nil
			if k > 0 then d.hiz = d.degme.hiz end
			em, tasarim = konumla(em, em[13], em[14] + k, em[15]), konumla(tasarim, tasarim[13], tasarim[14] + k, tasarim[15])
			d.yerde = d.degme.yer > 2.5
		end
		bekletilen[d.eski] = nil
		for _, h in ipairs(hedef) do h[14] = h[14] + kaldir end
		for _, h in ipairs(blok_hedef) do h[14] = h[14] + kaldir end
		d.beklenen[14] = d.beklenen[14] + kaldir
		savurma_hesapla(d, konumla(em, tasarim[13], tasarim[14], tasarim[15]))
		d.hedef, d.blok_hedef = hedef, blok_hedef
		for i, h in ipairs(hedef) do
			local _, y = matrix.position(h)
			d.taban = math.min(d.taban, y)
		end
		kirinti_hazirla(d, em)
		local bilgi = server.getVehicleComponents(d.eski)
		d.oturan, d.toplam, d.yanan, d.yangin = {}, {}, {}, 0
		if #d.es > 0 then                                -- askidaki ekstralarin tanki, koltugu, dugmesi de tasinsin
			local hepsi = {}
			for j = 0, #d.es do
				local b = j == 0 and bilgi or server.getVehicleComponents(d.es[j])
				for tur, l in pairs(b and b.components or {}) do
					if type(l) == "table" then
						hepsi[tur] = hepsi[tur] or {}
						for _, k in pairs(l) do table.insert(hepsi[tur], k) end
					end
				end
			end
			bilgi = { voxels = bilgi and bilgi.voxels, mass = bilgi and bilgi.mass, components = hepsi }
		end
		for j = 0, #d.es do
			local e = d.es[j] or d.eski
			for k, h in pairs(araclar[e] and araclar[e].toplam or {}) do d.toplam[k] = h end
			d.yangin = d.yangin + (server.getVehicleFireCount(e) or 0)
			for _, y in ipairs(yanginlar[e] or {}) do
				local yaniyor, var = server.getFireData(y.nesne)
				if var and yaniyor then d.yanan[#d.yanan + 1] = y.v end
			end
			for _, y in ipairs(d.yakitlar) do if not y.canli then yakit_olc(e, y, bilgi) end end
		end
		koru_ekle(d)
		oturanlari_aktar(d, bilgi)
		if d.kok.oyuncu == d.eski then
			d.kok.govde, d.kok.takim = d.idler[1], #d.es > 0 and d.es or nil
			local es_kok = {}
			for j, e in ipairs(d.es) do es_kok[j] = araclar[e].kok end
			sakla(d.eski, d.kok)
			for j, e in ipairs(d.es) do sakla(e, es_kok[j], d.eski) end
		else
			-- Eski arac bir tik bile yeni parcalarla ic ice kalmasin
			if #d.oturan == 0 and not d.npc then
				local x, y, z = matrix.position((server.getVehiclePos(d.eski)))
				server.moveVehicle(d.eski, konumla((server.getVehiclePos(d.eski)), x, y + 300, z))
			end
			sil(d.eski)
		end
		for i, e in ipairs(d.idler) do server.moveVehicle(e, hedef[i]) end
		icerik_aktar(d, bilgi)
		dugme_hazirla(d, bilgi, tus_aktar(d, bilgi))
		alan_raporu(d, bilgi)
		d.asama = "bitir"
	elseif d.asama == "bitir" then
		d.bitti = true
		dosya_sil(d.dosya)              -- oyun okudu, artik gerekmiyor
		local g, v = d.idler[1], d.parcalar[1].v
		local z, simdi = d.zaman, blok_konumu(g, v)
		-- Donme payi yuzunden kayan (buyuk araclarda 1 m'ye kadar) parcalari tam yerine al
		for i, e in ipairs(d.idler) do
			local b = blok_konumu(e, d.parcalar[d.eslesti and i or 1].v)
			local m = server.getVehiclePos(e)
			local hx, hy, hz = matrix.position(d.blok_hedef[i])
			if b and mesafe(b, d.blok_hedef[i]) > 0.25 and mesafe(b, d.blok_hedef[i]) < 15 then
				d.hedef[i] = konumla(m, m[13] + hx - b[13], m[14] + hy - b[14], m[15] + hz - b[15])
				server.moveVehicle(e, d.hedef[i])
				d.duzeltilen = (d.duzeltilen or 0) + 1
			end
		end
		izle(g, d.ad, d.etiket, d.kok)
		d.kok.govde = g
		SILAH.enkaz_ekle(g)
		local hasar_n = hasar_aktar(d)
		for k, h in pairs(d.toplam) do
			if not d.eslesti or kutuda(d.parcalar[1], h.x, h.y, h.z) then araclar[g].toplam[k] = h end
		end
		local yangin_n = yangin_aktar(d) + tutustur(d)
		d.bekleyen, d.titreyen, d.en_cok = #d.idler, 0, 0
		d.yer_son = tik + 1920
		yerler[#yerler + 1] = d
		if d.yakit_yazi ~= "" then iste("/rapor?yakit=" .. d.yakit_yazi, function() end, function() end) end
		if d.eslesti then
			d.taban = math.huge
			for i, e in ipairs(d.idler) do
				local p, c = d.parcalar[i], tasarim_merkezi(e)
				if c and math.abs(c[1]) + math.abs(c[2]) + math.abs(c[3]) < 0.01 then d.merkezsiz = (d.merkezsiz or 0) + 1 end
				p.orta = {}
				for k = 1, 3 do p.orta[k] = math.floor((p.alt[k] + p.ust[k]) / 2 + 0.5) end
				cisim_ekle(e, p, p.orta)
				if araclar[e] then araclar[e].orta, araclar[e].iz = p.orta, {} end    -- carpma algilama da ortadan olcsun
				-- hedef: oyunun tuttugu nokta; bas: parcanin ortasi
				local q, ham = blok_konumu(e, p.orta), server.getVehiclePos(e)
				local h = d.hedef[i]
				p.bas = q and { h[13] + q[13] - ham[13], h[14] + q[14] - ham[14], h[15] + q[15] - ham[15] } or { h[13], h[14], h[15] }
				d.taban = math.min(d.taban, p.bas[2])
				if cisimler[e] then
					cisim_koy(cisimler[e], konumla(h, p.bas[1], p.bas[2], p.bas[3]))
					d.zemin = math.min(d.zemin or math.huge, dip(cisimler[e]))
				end
			end
		end
		if d.eslesti then SILAH.hatirla(d) end
		for i, e in ipairs(d.idler) do
			-- Ana govdenin yerini haritada asil aracin simgesi gosterir
			server.setVehicleShowOnMap(e, i > 1 or not d.kok.oyuncu)
			if i > 1 and d.eslesti and g_savedata.savur > 0 and not d.yolculu[e] then
				local em = d.parcalar[i].bas
				if d.parcalar[i].buyuk then
					surukle(e, d.hizlar[i], d)
				else
				firlat(e, { em[1], em[2] + 0.02, em[3] }, d.hizlar[i], d.taban + d.parcalar[i].boy, d)
				end
			elseif i == 1 and d.eslesti and g_savedata.savur > 0 then      -- ana govde kalan hiziyla suruklensin
				surukle(e, { d.kalan[1] * 0.9, 0, d.kalan[3] * 0.9 }, d)
				if araclar[e] then araclar[e].korumali = tik + 40 end
			end
			local c = cisimler[e]
			if c and d.eslesti and (i == 1 or c.hucre > 60) then agirlar[#agirlar + 1] = { id = e, d = d, bas = c.m, son = tik + 1800, n = 0 } end
			if i > 1 then
				parcalar[#parcalar + 1] = e
				d.kok.parcalar[#d.kok.parcalar + 1] = e
				SILAH.enkaz_ekle(e)
			end
			izlenen[#izlenen + 1] = { id = e, v = d.parcalar[d.eslesti and i or 1].v, bas = tik + 450, son = tik + 570, yol = 0, grup = d }
		end
		while #parcalar > EN_COK_PARCA do sil(table.remove(parcalar, 1)) end
		if g_savedata.mesaj then yaz(string.format("%s: %s blocks broke off, %d pieces, %s cables cut (%.2f s)",
			z.isabet and "Hit" or string.format("Crash %.1f m/s", d.siddet), d.kopan, #d.idler - 1, d.kablo, (tik - 1 - z.ilk) / 60)) end
		d.rapor = string.format("/rapor?algilama=%d&yanit=%d&yukleme=%d&gercek_ms=%d&en_uzun_kare=%d&hasar_noktasi=%d&yer_hatasi=%.3f&arac=%d&parca=%d&eslesti=%s&hasar_aktarilan=%d&yanan_yuzey=%d&yangin=%d&oturan=%d&koltuk=%s",
			z.istek - z.ilk, d.basla - z.istek, d.yuklendi - d.basla, server.getTimeMillisec() - d.saat, d.en_uzun or 0, z.nokta,
			simdi and mesafe(simdi, d.beklenen) or -1, #d.idler, #d.parcalar, d.karisik and "karisik" or tostring(d.eslesti), hasar_n, d.yangin, yangin_n, #d.oturan, (d.koltuk:gsub("_?4294967295", "")))
	end
end

-- Kopmadan 5-7 sn sonra duran parcalar titriyor mu? Sonuc yardimci programin penceresine yazilir.
-- Parcalar kopma yerinden ne kadar uzakta? ortalama_en cok (kayit icin)
local function uzaklik(d)
	local t, en, n = 0, 0, 0
	for i, e in ipairs(d.idler) do
		local p = d.parcalar[i]
		local m = i > 1 and p and p.orta and p.bas and blok_konumu(e, p.orta)
		if m then
			local u = math.sqrt((m[13] - p.bas[1]) ^ 2 + (m[15] - p.bas[3]) ^ 2)
			t, en, n = t + u, math.max(en, u), n + 1
		end
	end
	return string.format("%.1f_%.1f", t / math.max(1, n), en)
end

-- Her karenin suresi: oyunun yavasligini olcer
local function kare_tik()
	local ms = server.getTimeMillisec()
	local kare = kare_ms and ms - kare_ms or 17
	kare_ms = ms
	kare_ort = kare_ort + (math.min(kare, 250) - kare_ort) * 0.08
	kare_akis = kare_akis + (math.min(kare, 45) - kare_akis) * 0.08
	local k = kare_olc
	if k and tik - k.bas < 600 then
		local sn = math.floor((tik - k.bas) / 60) + 1
		k.sn[sn] = (k.sn[sn] or 0) + kare
		if kare > k.en then k.en, k.en_tik = kare, tik - k.bas end
	end
end

local function kare_raporu()
	local k = kare_olc
	if not k then return "" end
	local t = {}
	for i = 1, #k.sn do t[i] = string.format("%.1f", k.sn[i] / 1000) end
	return string.format("&saniyeler=%s&en_kare=%d_%d&seviye=%d&silinen=%d", table.concat(t, "_"), k.en, k.en_tik or 0, k.seviye, k.silinen)
end

local function titreme_tik()
	for i = #izlenen, 1, -1 do
		local t = izlenen[i]
		if tik >= t.bas then
			local m = blok_konumu(t.id, t.v)
			if m then
				if t.once then t.yol = t.yol + mesafe(m, t.once) else t.ilk = m end
				t.once = m
			end
			if not m or tik >= t.son then
				table.remove(izlenen, i)
				local d = t.grup
				d.bekleyen = d.bekleyen - 1
				-- Cok yol alip yerinde sayiyorsa titriyordur
				if m and t.ilk then
					local bos = t.yol - mesafe(m, t.ilk)
					d.en_cok = math.max(d.en_cok, bos)
					if bos > 0.1 then d.titreyen = d.titreyen + 1 end
				end
				if d.bekleyen == 0 then
					local ic, en, l = 0, 0, {}
					for _, e in ipairs(d.idler) do if cisimler[e] and cisimler[e].m then l[#l + 1] = cisimler[e] end end
					for _, c in ipairs(l) do local m, ok = orta_konum(c.id, c) if ok then cisim_koy(c, m) end end
					for i = 1, #l do
						for j = i + 1, #l do
							local derin = girme(l[i], l[j], 0, 0, 0, 0)
							if derin > 0.2 then ic, en = ic + 1, math.max(en, derin) end
						end
					end
					d.rapor = d.rapor .. string.format("&son_icice=%d&son_derin=%.2f&merkezsiz=%d&zorla=%d&alcalma=%.1f&uzaklik=%s", ic, en, d.merkezsiz or 0, d.zorla or 0, d.alcalma or 0, uzaklik(d)) .. kare_raporu()
					iste(d.rapor .. string.format("&titreyen=%d&en_cok_titreme=%.3f&oturtma_denemesi=%d&savrulan=%d&suruklenen=%d&duzeltilen=%d&degen=%d&kirinti=%d&kurtarilan=%d&tutulan=%s&agir_kurtarilan=%d&kalan_hiz=%.1f&temas=%d&seken=%d&ayrilan=%d&icice=%d&onden=%d&bagli=%d&akim=%s",
						d.titreyen, d.en_cok, en_cok_deneme, d.ucan or 0, d.suruklenen or 0, d.duzeltilen or 0, d.degen or 0, d.kirinti or 0, d.kurtarilan or 0, d.degme and string.format("%.1f", d.degme.tutulan or 0) or "yok", d.agir_kurtarilan or 0, d.kalan_hiz or 0, d.temas or 0, d.seken or 0, d.ayrilan or 0, d.icice or 0, d.onden or 0, #d.es, akim_durumu(araclar[d.idler[1]])),
						function() end, function() end)
				end
			end
		end
	end
end

-------------------------------------------------------------------- OYUN OLAYLARI
local sonda_tik
-- Birbirine bagli olmayan parcalardan olusan arac: her parca kendi basina taninir ve kopar
local function grup_tani(t)
	local idler, v = {}, {}
	for _, id in ipairs(t.idler) do
		local bilgi, ok = server.getVehicleComponents(id)
		if yuklu[id] and ok and bilgi then
			-- Oyun merkezi bazen 0,0,0 bildirir; asil kanit koltuk, dugme, tank gibi parcalarin yerleridir
			local c = tasarim_merkezi(id) or { 0, 0, 0 }
			local yazi, n = string.format("%.0f,%.1f,%.1f,%.1f,%.1f", bilgi.voxels or 0, bilgi.mass or 0, c[1], c[2], c[3]), 0
			for _, tur in ipairs({ "seats", "buttons", "batteries", "tanks", "signs", "dials", "guns", "hoppers", "rope_hooks" }) do
				for _, k in pairs(bilgi.components and bilgi.components[tur] or {}) do
					if n < (#t.idler <= 12 and 10 or 3) and k.pos then
						n, yazi = n + 1, yazi .. string.format("*%.0f,%.0f,%.0f", k.pos.x, k.pos.y, k.pos.z)
					end
				end
			end
			idler[#idler + 1] = id
			v[#v + 1] = yazi
		end
	end
	if #idler == 0 then return end
	t.bekliyor = true
	iste("/tanig?v=" .. table.concat(v, "_"), function(a)
		t.bitti = true
		local en, cok, n, kilit = nil, 0, 0, nil
		for i in ipairs(idler) do
			local blok = tonumber((a[4 + i] or ""):match(":(%d+)$"))
			if blok and blok > cok then en, cok = i, blok end
		end
		for i, id in ipairs(idler) do
			local ad = (a[4 + i] or ""):match("^(.-):%d+$")
			kilit = kilit or bol((a[5 + #idler] or ""):sub(2), ",")
			if ad and yuklu[id] then
				local etiket = i == en and a[3] or a[3] .. " extra part"
				izle(id, ad, etiket, { ad = ad, etiket = etiket, parcalar = {}, oyuncu = id, grup = idler, sira = i, ek = i ~= en,
					kucuk = i ~= en and tonumber((a[4 + i]):match(":(%d+)$")) < EN_AZ_EK,
					kilitli = i ~= en and kilit[i] == "1" })
				if not araclar[id].kok.kucuk then n = n + 1 end
			end
		end
		yaz(string.format("%s recognized (%s blocks, %d separate parts), %d of them can break apart", a[3], a[4], #idler, n), t.kisi)
	end, function(n)
		t.bekliyor, t.deneme, t.sonraki = false, t.deneme + 1, tik + 60
		if t.deneme >= 3 then
			t.bitti = true
			yaz("This vehicle will not break apart: " .. n, t.kisi)
		end
	end)
end

-- Hangi ekstra parca su an ana govdeye bagli? (askiya kilitli ya da onunla birlikte cekiliyor)
local function bag_tik()
	if tik % 10 ~= 5 then return end
	for id, a in pairs(araclar) do
		if a.kok.grup and not a.kok.ek and a.kok.oyuncu == id and yuklu[id] and not a.mesgul then
			local function olc(b, e)
				local m, ok = server.getVehiclePos(e, 0, 0, 0)
				if not ok then return end
				local o, h = b.bag_iz, nil
				if o and o.tik == tik - 10 then h = { (m[13] - o.m[13]) * 6, (m[14] - o.m[14]) * 6, (m[15] - o.m[15]) * 6 } end
				b.bag_iz = { m = m, tik = tik }
				return m, h
			end
			local m, h = olc(a, id)
			local adlar = {}
			for _, e in ipairs(m and a.kok.grup or {}) do
				local b = araclar[e]
				if e ~= id and b and yuklu[e] and not b.mesgul then
					local n, k = olc(b, e)
					local tamam, yer = false, 1e9
					if n then
						yer = mesafe(m, n)
						local cekili = false
						if h and k and yer < 60 then
							cekili = h[1] ^ 2 + h[2] ^ 2 + h[3] ^ 2 > 9 and (h[1] - k[1]) ^ 2 + (h[2] - k[2]) ^ 2 + (h[3] - k[3]) ^ 2 < 2
						end
						b.bag_say = cekili and (b.bag_say or 0) + 1 or 0
						-- Askidaki parca hizli ucusta metrelerce esniyor/geriden geliyor; yakindaysa hala kilitli say.
						-- (Yanlislikla "ayri" sayip tek basina tasimak butun araci patlatir, tersi zararsizdir.)
						tamam = b.kok.kilitli and yer < KILIT_UZAK or b.bag_say >= 4
						if b.kok.kilitli and yer < KILIT_UZAK then a.bag_en = math.max(a.bag_en or 0, yer) end
					end
					if tamam then b.bagli, b.bag_yok = id, 0
					elseif b.bagli then
						b.bag_yok = (b.bag_yok or 0) + 1
						if b.bag_yok >= 3 then b.bagli = nil end
					end
					if b.bagli then adlar[#adlar + 1] = kodla(b.ad) end
				end
			end
			local yazi = table.concat(adlar, ",")
			if m and yazi ~= (a.bag_ad or "") then           -- yardimci program carpmadan once hazirlansin
				a.bag_ad = yazi
				iste("/bagla?ad=" .. kodla(a.ad) .. "&es=" .. yazi, function() end, function() end)
			end
		end
	end
end

-- Koltugundan kopan kisi, enkazin hiziyla ve carpmadan onceki gidis yonunde ucar; hiz arttikca daha uzaga. Oyunda kisiye hiz
-- veren komut yok: yorunge boyunca her kare tasinir, yere degince seker, sonra oyunun fizigine birakilir.
SILAH.npc_ucus = {}
-- Icindekiler icin carpmanin gercek siddeti: oyunun o andaki hiz kaybi + parcalanan aracin kalan hizi. Ucak burun ustu cakilinca
-- ilk anda yalniz 14 m/s kaybediyor ama 90 m/s ile dagiliyor. Kanat ucu kopan arac ise neredeyse hic etkilenmez.
function SILAH.npc_siddet(d)
	local ana, toplam = 0, 0
	for i, p in ipairs(d.parcalar) do
		toplam = toplam + p.hucre
		if i == 1 then ana = p.hucre end
	end
	local h = d.hiz or { 0, 0, 0 }
	local kalan = math.min(120, math.sqrt(h[1] ^ 2 + h[2] ^ 2 + h[3] ^ 2))
	return (d.siddet or 0) + 0.6 * kalan * (toplam > 0 and 1 - ana / toplam or 0)
end
function SILAH.npc_hiz(d, e)
	local V, g = math.min(45, d.siddet or 0), g_savedata.savur
	local n, k = d.engel or { 0, 0, 0 }, d.kalan or { 0, 0, 0 }
	local ileri = V * (0.3 + 0.6 * math.random()) * math.min(1, V / 30)
	local pay, yan = 0.8 + 0.5 * math.random(), 0.3 + V * 0.06
	local v = { arac = e or d.idler[1] }
	local kb = math.sqrt(k[1] ^ 2 + k[3] ^ 2)
	if kb > 3 and n[1] * k[1] + n[3] * k[3] < 0 then n = { k[1] / kb, 0, k[3] / kb } end      -- arac hala gidiyorsa kimse geriye ucmaz
	for _, i in ipairs({ 1, 3 }) do v[i] = (k[i] * pay + n[i] * ileri + (math.random() * 2 - 1) * yan) * g end
	v[2] = (1 + V * 0.12 * (0.4 + 1.2 * math.random())) * g
	local boy = math.sqrt(v[1] ^ 2 + v[3] ^ 2)
	-- Herkes ayri hizla ve ayri yone: yoksa hizli kazada hepsi ust sinirda ucup ayni yere yigiliyordu
	if boy > 0 then
		local kat = math.min(42, boy * 1.2) / boy * (0.3 + 0.7 * math.random())
		local aci = (math.random() - math.random()) * 0.5                       -- cogu 10 derece, en cok 28 derece sapar
		local ca, sa = math.cos(aci) * kat, math.sin(aci) * kat
		v[1], v[3] = v[1] * ca - v[3] * sa, v[1] * sa + v[3] * ca
	end
	return v
end
function SILAH.npc_firlat(kim, v)
	if g_savedata.savur <= 0 or #SILAH.npc_ucus >= 120 then return end
	SILAH.npc_ucus[#SILAH.npc_ucus + 1] = { kim = kim, v = v, bas = tik + 3, omur = 0, sek = 0 }
end
-- Yer, kisinin koptugu parcanin su anki en alcak noktasi sayilir: parca yamac boyunca kaysa da dogru kalir
function SILAH.npc_yer(arac, y)
	local b = SILAH.npc_dip
	if not b or b.tik ~= tik then b = { tik = tik } SILAH.npc_dip = b end
	if b[arac] == nil then
		local c = cisimler[arac]
		b[arac] = c and c.m and dip(c) or false
	end
	return b[arac] or y
end
function SILAH.npc_ucur(u, dt)                                              -- true: ucus bitti
	local m, ok = server.getObjectPos(u.kim)
	if not ok then return true end
	local v = u.v
	if not u.m then
		if tik > u.bas + 30 then return true end
		if kisinin_araci(u.kim) then return false end                          -- koltuktan kalkmasini bekle
		u.m, u.yer = m, m[14] - 3
	else
		local dx, dy, dz = m[13] - u.m[13], m[14] - u.m[14], m[15] - u.m[15]
		if dx * dx + dz * dz > 16 then u.m = nil return true end                -- biri tasiyor ya da isinladi: tumden birak
		if dy * dy > 16 then return true end
		local yer = dy > 0.1 and u.omur > 0.1                                  -- yer yukari itti
		if yer or u.omur > 0.35 and dx * dx + dy * dy + dz * dz > 0.0625 then
			u.sek = u.sek + 1
			if u.sek > 3 then return true end
			u.m = konumla(u.m, m[13], math.max(m[14], u.m[14]) + (yer and 0.3 or 0), m[15])
			v[1], v[2], v[3] = v[1] * 0.55, math.max(1.5, math.abs(v[2]) * 0.35), v[3] * 0.55
		end
	end
	v[2] = v[2] - 9.81 * dt
	u.omur = u.omur + dt
	local y = u.m[14] + v[2] * dt
	local yer = SILAH.npc_yer(v.arac, u.yer) + 0.5
	if v[2] < 0 and y <= yer then                                           -- yere geldi: seker, yavaslar
		u.sek = u.sek + 1
		if u.sek > 3 or v[1] ^ 2 + v[3] ^ 2 < 4 then return true end
		y = math.max(y, math.min(yer, u.m[14]))
		v[1], v[2], v[3] = v[1] * 0.55, math.max(1.2, -v[2] * 0.35), v[3] * 0.55
	end
	u.m = konumla(u.m, u.m[13] + v[1] * dt, y, u.m[15] + v[3] * dt)
	server.setObjectPos(u.kim, u.m)
	return u.omur > 5
end
function SILAH.npc_ucus_tik()
	local adim = seviye >= 3 and 2 or 1                                       -- oyun zorlaniyorsa iki karede bir
	local dt = math.max(1 / 60, math.min(1 / 30, kare_ort / 1000)) * adim
	for i = #SILAH.npc_ucus, 1, -1 do
		local u = SILAH.npc_ucus[i]
		local bak = u.m and (u.birak and (tik + i) % 20 == 0 or not u.birak and tik % adim == 0)
		if not SILAH.npc(u.kim) or bak and kisinin_araci(u.kim) then
			table.remove(SILAH.npc_ucus, i)
		elseif u.birak then                                                   -- topraga giren var mi: 10 saniye bak, enkazin yanina al
			if tik > u.birak + 600 or u.kurtar and u.kurtar >= 3 then
				table.remove(SILAH.npc_ucus, i)
			elseif (tik + i) % 20 == 0 then
				local m, ok = server.getObjectPos(u.kim)
				local g, var = server.getVehiclePos(u.v.arac)
				if ok and var and m[14] < math.min(u.m[14], SILAH.npc_yer(u.v.arac, g[14])) - 8 then
					u.kurtar = (u.kurtar or 0) + 1
					u.m = konumla(m, g[13], g[14] + 3, g[15])
					server.setObjectPos(u.kim, u.m)
				end
			end
		elseif tik >= u.bas and (tik % adim == 0) and SILAH.npc_ucur(u, dt) then
			if u.m then u.birak = tik else table.remove(SILAH.npc_ucus, i) end
		end
	end
end

-- Kopmadan sonra dunyanin altina ya da cok uzaga firlayan kisiyi enkazin yanina al
local function koru_tik()
	if tik % 10 ~= 0 then return end
	for i = #korunan, 1, -1 do
		local k = korunan[i]
		local m, ok = server.getObjectPos(k.kim)
		if tik > k.son or k.n >= 3 then
			table.remove(korunan, i)
		elseif ok and m then
			local g, var = server.getVehiclePos(k.govde)
			local yer = k.yer
			if var and math.abs(g[13] - yer[1]) + math.abs(g[14] - yer[2]) + math.abs(g[15] - yer[3]) < 3000 then yer = { g[13], g[14], g[15] } end
			local x, y, z = m[13], m[14], m[15]
			if x ~= x or y ~= y or z ~= z or (y < -20 and y < yer[2] - 150) or math.abs(x - k.yer[1]) + math.abs(y - k.yer[2]) + math.abs(z - k.yer[3]) > 8000 then
				k.n = k.n + 1
				server.setObjectPos(k.kim, matrix.translation(yer[1], yer[2] + 4, yer[3]))
				iste("/rapor?kurtarilan=" .. k.n, function() end, function() end)
			end
		end
	end
end

local function grup_tik()
	for i = #grup_bekleyen, 1, -1 do
		local t = grup_bekleyen[i]
		local hazir, var = true, false
		for _, id in ipairs(t.idler) do hazir, var = hazir and yuklu[id], var or yuklu[id] end
		if t.bitti or (not var and tik > t.son + 3600) then
			table.remove(grup_bekleyen, i)
		elseif not t.bekliyor and tik >= t.sonraki and var and (hazir or tik > t.son) then
			grup_tani(t)
		end
	end
end

function onTick(oyun_tik)
	tik = tik + 1
	kare_tik()
	local liste = {}
	for id in pairs(araclar) do liste[#liste + 1] = id end
	for _, id in ipairs(liste) do
		if (oyun_tik or 1) > 1 then araclar[id].iz = {} end      -- uyurken zaman atlar
		arac_tik(id, araclar[id])
	end
	for i = #degisimler, 1, -1 do
		local d, ms = degisimler[i], server.getTimeMillisec()
		if d.son_ms then d.en_uzun = math.max(d.en_uzun or 0, ms - d.son_ms) end
		d.son_ms = ms
		if not d.bitti then degisim_tik(d) end
		if degisimler[i].bitti then table.remove(degisimler, i) end
	end
	birak_tik()
	beklet_tik()
	kirinti_tik()
	durmus_tik()
	kurtar_tik()
	agir_tik()
	ucus_tik()
	inis_tik()
	titreme_tik()
	SILAH.yaslanma_tik()
	SILAH.gec_tik()
	SILAH.takla_tik()
	SILAH.titreme_tik()
	hasar_tik()
	yangin_tik()
	dugme_tik()
	vurma_tik()
	donus_tik()
	bag_tik()
	koru_tik()
	grup_tik()
	SILAH.npc_tik()
	yolcu_tik()
	bosalma_tik()
	sakli_tik()
	sonda_tik()
	for id, t in pairs(taninacak) do
		if yuklu[id] and not t.bekliyor and tik >= t.sonraki then
			tani(id, t)
			break
		end
	end
	for istek, b in pairs(bekleyen) do
		if tik > b.son then
			bekleyen[istek] = nil
			b.hata("The helper program did not answer. Is Shatterworks.exe running?")
			break
		end
	end
end

function onGroupSpawn(grup, kisi)
	if not g_savedata.otomatik or not kisi or kisi < 0 then return end      -- -1: betikle dogan
	local idler, ok = server.getVehicleGroup(grup)
	if not ok then return end
	local liste = {}
	for _, id in pairs(idler) do liste[#liste + 1] = id end
	if #liste == 1 then
		taninacak[liste[1]] = { kisi = kisi, deneme = 0, sonraki = tik + 10 }
	elseif #liste > EN_COK_GRUP then
		yaz("This vehicle will not break apart: it has " .. #liste .. " separate parts (max " .. EN_COK_GRUP .. ")", kisi)
	elseif #liste > 1 then
		table.sort(liste)
		grup_bekleyen[#grup_bekleyen + 1] = { idler = liste, kisi = kisi, deneme = 0, sonraki = tik + 10, son = tik + 300 }
	end
end

function onVehicleTeleport(id, kisi)
	local kok = g_savedata.sakli[tostring(id)]
	if kok and kisi and kisi >= 0 then                                        -- haritadan "tezgaha gotur"
		tezgaha_dondu(id, kok)
		return donus_ekle(id, kok)
	end
	local a = araclar[id]                                                     -- isinlanma carpma sayilmasin
	if a then a.teyit, a.alt_hasar, a.alt_kare = nil, nil, nil a.iz, a.olay, a.hasar, a.mermi, a.korumali = {}, nil, {}, {}, math.max(a.korumali, tik + 60) end
	if a and kisi and kisi >= 0 then donus_ekle(id, a.kok) end
end

function onVehicleLoad(id)
	yuklu[id] = true
	local a = araclar[id]
	if a and a.oturanlar and a.yeniden and tik - a.yeniden < 90 then
		for _, o in ipairs(a.oturanlar) do yolcu_ekle(o.kim, id, o.pos) end
		a.korumali = math.max(a.korumali or 0, tik + 30)
	end
	if silinecek[id] then
		dosya_sil(silinecek[id])
		silinecek[id] = nil
	end
end

function onVehicleUnload(id)
	yuklu[id] = nil
	if araclar[id] then araclar[id].iz = {} end
end

function onVehicleDespawn(id)
	araclar[id], yuklu[id], taninacak[id] = nil, nil, nil
	SILAH.enkaz_sil(id)
	g_savedata.idler[tostring(id)] = nil
	yangin_sil(id)
	SILAH.npc_temizle(id)
	local kok = g_savedata.sakli[tostring(id)]
	if kok then
		g_savedata.sakli[tostring(id)] = nil
		enkaz_sil(kok)
	end
end

-- Aracin ayri donen govdelerine (tank kulesi gibi) gelen silah hasari. Oyun, firlatilan fuzeyi de aracin govdesi sayar:
-- fuze bir kez patlar, kule vurulmaya devam eder. Bu yuzden ilk vurus yalnizca kanittir, hasari sayilmaz; ayni govde yarim
-- saniyeden sonra yine vurulursa o vurus ve sonrakiler sayilir. 2 dakika vurulmayan govde yeniden kanit ister.
local function alt_govde_ekle(a, anahtar, h)
	local l = a.kok.altlar or {}
	a.kok.altlar = l
	local g = l[anahtar]
	if not g or g.son > tik or g.son < tik - 7200 then
		for k, q in pairs(l) do if q.son > tik or q.son < tik - 7200 then l[k] = nil end end
		g = { ilk = tik, son = tik, n = 1 }
		l[anahtar] = g
	end
	if g.son ~= tik then
		g.n = g.n + 1
		if tik > g.ilk + 30 and (tik > g.son + 6 or g.n >= 5) then g.saglam = true end
		g.son = tik
	end
	if not g.saglam then return end
	a.alt_hasar = a.alt_hasar or {}
	SILAH.ekle(a.alt_hasar, h)
end

local function alt_govde_hasari(a, anahtar, h)
	if h.miktar < SILAH.MERMI and (a.hiz or 0) > 3 then                 -- giden aracin tekerlegi, paleti ufak ufak hasar alir; patlama bir anda
		local t = a.alt_kare
		if not t or t.tik ~= h.tik then
			t = { tik = h.tik }
			a.alt_kare = t
		end
		local q = t[anahtar] or { n = 0 }
		t[anahtar] = q
		q.n = q.n + 1
		if q.n < SILAH.PATLAMA_BLOK then q[q.n] = h return end
		if q.n == SILAH.PATLAMA_BLOK then for i = 1, q.n - 1 do alt_govde_ekle(a, anahtar, q[i]) end end
	end
	alt_govde_ekle(a, anahtar, h)
end

function onVehicleDamaged(id, miktar, x, y, z, govde)
	local s = SILAH.enkaz[id]
	if s then
		if SILAH.kapali[id] then return end
		if miktar > 0 then SILAH.degdi(id, s) end
	end
	local a = araclar[id]
	if not a or tik <= a.sagir then return end          -- kendi aktardigimiz hasari sayma
	x, y, z = math.floor(x), math.floor(y), math.floor(z)
	local k = x .. "," .. y .. "," .. z
	local h = a.toplam[k] or { x = x, y = y, z = z, miktar = 0 }
	h.miktar = math.min(100, h.miktar + miktar)         -- eksi miktar onarimdir
	a.toplam[k] = h.miktar > 0 and h or nil
	if miktar < 0 and h.miktar <= 0 then                 -- tamamen onarildi: eski vurusu ve o yerin zayifligini unut
		h.onarildi = true
		for _, r in ipairs(a.kok.yaralar or {}) do
			if math.max(math.abs(r.x - x), math.abs(r.y - y), math.abs(r.z - z)) <= 4 then r.zor = math.max(0, r.zor - 1) end
		end
	end
	local kaynak = a
	a = a.bagli and araclar[a.bagli] or a               -- askidaki parcaya gelen darbe ana govdeyi de kirar
	if miktar <= 0 or a.mesgul or tik < a.korumali then return end
	SILAH.npc_vuruldu(id, x, y, z, miktar)
	govde = govde or 0
	local v = { tik = tik, x = x, y = y, z = z, miktar = miktar, nokta = h }
	local kapali = g_savedata.silah <= 0                 -- silahlar kapaliyken yalniz carpma icin tutulur
	if govde ~= 0 then                                   -- kule, kol, tekerlek; ama firlatilmis fuze de olabilir
		if not kapali then alt_govde_hasari(a, (kaynak ~= a and id .. ":" or "") .. govde, v) end
	elseif kapali then
		v.kapali = true
		if #a.hasar < 400 then a.hasar[#a.hasar + 1] = v end
	else
		SILAH.ekle(a.hasar, v)
		SILAH.mermi_ekle(a.mermi, v)
	end
end

function onCreate()
	g_savedata.idler = g_savedata.idler or {}
	-- Varsayilanlar. ayar numarasi artinca eski dunya kayitlari da bir kez bu degerlere gecer.
	local ilk = { esik = 4, guc = 2, savur = 1, kirinti = 5, yangin = 3, silah = 1, otomatik = true }
	if g_savedata.ayar == 8 then g_savedata.savur, g_savedata.ayar = ilk.savur, 9 end      -- yalniz savurma degisti
	for ad, deger in pairs(ilk) do
		if g_savedata.ayar ~= 9 or g_savedata[ad] == nil then g_savedata[ad] = deger end
	end
	g_savedata.ayar = 9
	if g_savedata.mesaj == nil then g_savedata.mesaj = true end
	g_savedata.sakli = g_savedata.sakli or {}
	for _, kok in pairs(g_savedata.sakli) do             -- sayac dunya acilinca bastan baslar: eski zamanlari bekleme
		kok.bas, kok.altlar, kok.yaralar, kok.mermi_son, kok.npc_son = 0, nil, nil, nil, nil
		if kok.govde then SILAH.enkaz_ekle(kok.govde) end
		for _, e in ipairs(kok.parcalar or {}) do SILAH.enkaz_ekle(e) end
	end
	g_savedata.npc = g_savedata.npc or {}
	for _, n in pairs(g_savedata.npc) do
		n.tekrar = n.bekler and n.a or n.tekrar
		n.bekler, n.yeni, n.uc = nil, n.tekrar and n.yeni, nil
	end
	g_savedata.kapali = g_savedata.kapali or {}
	for k in pairs(g_savedata.kapali) do                 -- hasara kapali kalmis enkaz: bir saniye sonra ac
		local id = tonumber(k)
		SILAH.enkaz_ekle(id)
		SILAH.enkaz[id].ac = 60
		SILAH.kapali[id] = SILAH.enkaz[id]
	end
end

local GEREKEN = "1.1"      -- bu eklentinin calisabildigi en eski Shatterworks.exe; exe'nin yenisi gerekince artir
local ESKI_PROGRAM = "This version of the addon needs Shatterworks.exe " .. GEREKEN .. " or newer. Close the helper, download the new one and start it again: github.com/baklavayran/Shatterworks/releases/latest"
local function eski_mi(surum)
	local a, b = tostring(surum):match("^(%d+)%.(%d+)")
	local c, d = GEREKEN:match("^(%d+)%.(%d+)")
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	return not a or a < c or a == c and b < d
end
local function anahtar_geldi(k, dump)
	anahtar = k
	if dump ~= nil then sonda.dump = dump end
	sonda.asama, sonda.neden, sonda.kod = "bitti", nil, nil
	local function aktar()
		basladi = true
		local l = anahtarsiz
		anahtarsiz = {}
		for _, b in ipairs(l) do gonder(b.yol, b.is, b.hata, b.yeniden) end
		gonder("/rapor?dump=" .. tostring(sonda.dump), function() end, function() end)
	end
	if basladi then return aktar() end
	-- Onceki dunyanin araclari bellekten kalksin; yukarida bekleyen asil araclar tezgaha donebilir, onlar kalsin.
	-- Oteki istekler bu bitmeden gitmez: yeni birakilan arac da silinmesin.
	local tut = {}
	for _, kok in pairs(g_savedata.sakli) do
		local no = tostring(kok.ad):match("_(%d+)_%a+$")
		if no then
			tut[#tut + 1] = no
			acik_adlar[kok.ad] = 0
		end
	end
	if #tut > 800 then return aktar() end      -- istek satirina sigmaz: hicbir sey silinmesin
	gonder("/basla?tut=" .. table.concat(tut, ","), aktar, aktar, true)
end

local function bekleyenlere_soyle(neden)
	local l = anahtarsiz
	sonda.neden, anahtarsiz = neden, {}
	for _, b in ipairs(l) do b.hata(neden) end
	return #l
end

-- Anahtar dosyasi okunamadi: once vehicles klasorunu dene, o da olmazsa oyuncudan eslestirme kodunu iste
local function sonda_olmadi()
	if sonda.id then server.despawnVehicle(sonda.id, true) sonda.id = nil end
	if sonda.yer ~= "vehicles" then
		sonda.yer, sonda.asama, sonda.sonraki = "vehicles", "bekle", tik + 5
	else
		sonda.yer, sonda.asama, sonda.sonraki = nil, "bekle", tik + 1800
		local ilk = not sonda.kod
		sonda.kod = true
		if bekleyenlere_soyle("Could not connect to the helper automatically. Type the pairing code shown in the Shatterworks.exe window: ?shw pair ABCD-EFGH") == 0 and ilk then yaz(sonda.neden) end
	end
end

function sonda_tik()
	for i = #anahtarsiz, 1, -1 do
		local b = anahtarsiz[i]
		if tik > b.son then
			table.remove(anahtarsiz, i)
			b.hata(sonda.neden or "The helper program is not connected. Is Shatterworks.exe running?")
			break
		end
	end
	if sonda.asama == "bekle" and tik >= sonda.sonraki then
		sonda.sonraki = tik + 600
		local kisi = (server.getPlayers() or {})[1]
		if not kisi then return end
		local m, ok = server.getPlayerPos(kisi.id)
		if not ok then return end
		sonda.asama = "sor"
		gonder("/selam?yer=" .. (sonda.yer or "dump"), function(a)
			if sonda.asama ~= "sor" then return end
			if a[2] ~= "SELAM" or eski_mi(a[3]) or not a[4] then
				sonda.asama, sonda.sonraki = "bekle", tik + 1800
				if bekleyenlere_soyle(ESKI_PROGRAM) == 0 and not sonda.uyari then yaz(ESKI_PROGRAM) end
				sonda.uyari = true
				return
			end
			sonda.neden = nil
			local x, y, z = matrix.position(m)
			sonda.yer, sonda.son = a[5], tik + 300
			local id, oldu = server.spawnVehicle(matrix.translation(x, y + 400, z), a[4])
			if not oldu then return sonda_olmadi() end
			sonda.id, sonda.asama = id, "yukle"
		end, function(n)
			if sonda.asama ~= "sor" then return end
			sonda.asama, sonda.sonraki = "bekle", tik + (n == "BUSY" and 120 or 600)
			if n ~= "BUSY" then bekleyenlere_soyle(n) end
		end)
	elseif sonda.asama == "yukle" then
		if yuklu[sonda.id] then
			local bilgi, ok = server.getVehicleComponents(sonda.id)
			local p = {}
			for _, b in pairs(ok and bilgi and bilgi.components and bilgi.components.buttons or {}) do
				local n, k = tostring(b.name):match("^shw(%d) (%x%x%x%x%x%x%x%x)$")
				if n then p[tonumber(n)] = k end
			end
			if not (p[1] and p[2] and p[3] and p[4]) then return sonda_olmadi() end
			server.despawnVehicle(sonda.id, true)
			sonda.id = nil
			anahtar_geldi(p[1] .. p[2] .. p[3] .. p[4], sonda.yer == "dump")
		elseif tik > sonda.son then
			sonda_olmadi()
		end
	end
end

local function yakin_arac(kisi)
	local m, ok = server.getPlayerPos(kisi)
	local en, id_en
	for id, a in pairs(araclar) do
		local v, var = server.getVehiclePos(id)
		local uzak = ok and var and yuklu[id] and mesafe(m, v) + (a.kok.ek and 1e6 or 0)      -- once ana arac
		if uzak and (not en or uzak < en) then en, id_en = uzak, id end
	end
	return id_en
end

-- Eski Turkce komutlar da calisir
local ESKI_ADLAR = { durum = "status", dogur = "spawn", dusur = "drop", vur = "explode", esik = "threshold", guc = "power",
	savur = "scatter", kirinti = "debris", yangin = "fire", silah = "weapons", weapon = "weapons", otomatik = "auto", temizle = "clear" }

SILAH.KOMUTLAR = {
	{ "status", "status - version, helper program, settings" },
	{ "npc", "npc full | half | <number> | clear - NPCs in the seats" },
	{ "message", "message show | hide - texts after a crash" },
	{ "explode", "explode <force> - break the nearest vehicle (try 30)" },
	{ "threshold", "threshold <m/s> - speed needed to break" },
	{ "power", "power <0.2-4> - how many blocks break off" },
	{ "weapons", "weapons <0-5> - weapon damage" },
	{ "scatter", "scatter <0-3> - how far pieces fly" },
	{ "debris", "debris <0-5> - amount of small debris" },
	{ "fire", "fire <0-3> - fire chance after a crash" },
	{ "auto", "auto on | off - workbench vehicles break" },
	{ "spawn", "spawn <vehicle> - spawn a saved vehicle" },
	{ "drop", "drop <vehicle> <meters> - drop it from a height" },
	{ "clear", "clear - remove wrecks, vehicles and NPCs" },
	{ "pair", "pair <code> - connect the helper program by code" },
	{ "help", "help - this list" },
}
-- Taninan komut yanlis yazildiysa yalniz onun satiri, yoksa butun liste: her komut ayri satirda
function SILAH.yardim(kisi, alt)
	for _, k in ipairs(SILAH.KOMUTLAR) do
		if k[1] == alt and alt ~= "help" then return yaz("Usage: ?shw " .. k[2], kisi) end
	end
	if alt ~= "" and alt ~= "help" then return yaz("Unknown command: " .. alt:sub(1, 20) .. ". Type ?shw help for the list", kisi) end
	yaz("Commands:", kisi)
	for _, k in ipairs(SILAH.KOMUTLAR) do yaz("?shw " .. k[2], kisi) end
end

local function ayarlar()
	local g = g_savedata
	return string.format("threshold %s | power %s | weapons %s | scatter %s | debris %s | fire %s | auto %s | crash messages %s", g.esik, g.guc, g.silah, g.savur, g.kirinti, g.yangin,
		g.otomatik and "on" or "off", g.mesaj and "shown" or "hidden")
end

-- ?shw npc full: bos koltuklarin hepsi; <sayi>: rastgele o kadar koltuk (0: kaldir); half: rastgele koltuklar, toplamin yarisina kadar (en az bir); clear: NPC'leri kaldir
function SILAH.npc_komut(kisi, tur)
	local istenen = tur:match("^%d+$") and tonumber(tur)
	if tur == "clear" or istenen == 0 then
		return yaz(SILAH.npc_yaz(SILAH.npc_temizle()) .. " removed", kisi)
	elseif tur ~= "full" and tur ~= "half" and not istenen then
		return yaz("?shw npc full | half | <number> | clear", kisi)
	end
	local ben, ok = server.getPlayerCharacterID(kisi)
	local id = ok and ben and kisinin_araci(ben)
	if not id or not araclar[id] or araclar[id].kok.ek then id = yakin_arac(kisi) end
	local a = id and araclar[id]
	if not a then return yaz("No vehicle nearby; spawn one from the workbench first", kisi) end
	if a.mesgul then return yaz("This vehicle is breaking apart right now, try again in a moment", kisi) end
	local idler, var = { id }, { [id] = true }
	for _, e in ipairs(not a.kok.ek and a.kok.grup or {}) do
		if not var[e] and araclar[e] and yuklu[e] then idler[#idler + 1], var[e] = e, true end
	end
	local bos, toplam = {}, 0
	for _, e in ipairs(idler) do
		local bilgi = server.getVehicleComponents(e)
		local liste, oturan = {}, {}
		for _, k in pairs(bilgi and bilgi.components and bilgi.components.seats or {}) do
			if k.pos then
				toplam = toplam + 1
				local kim = k.seated_id
				if kim and kim > 0 and not SILAH.npc(kim) and kisinin_araci(kim) == e then oturan[kim] = true      -- dolu koltuk
				else liste[#liste + 1] = k.pos end
			end
		end
		for _, o in ipairs(icindekiler(e)) do                               -- koltugu listede gorunmeyen oyuncu: ona en yakin koltuk onundur
			local m, var2 = server.getObjectPos(o.kim)
			local en, sira
			for i, p in ipairs(not oturan[o.kim] and var2 and liste or {}) do
				local u = mesafe(m, (server.getVehiclePos(e, p.x, p.y, p.z)))
				if not en or u < en then en, sira = u, i end
			end
			if sira then table.remove(liste, sira) end
		end
		for _, p in ipairs(liste) do bos[#bos + 1] = { a = e, kok = a.kok.oyuncu, x = p.x, y = p.y, z = p.z, bas = tik + 10 } end
	end
	if toplam == 0 then return yaz("This vehicle has no seats", kisi) end
	if #bos == 0 then return yaz("There is no free seat in this vehicle", kisi) end
	for _, e in ipairs(idler) do SILAH.npc_temizle(e) end                    -- komut tekrarlaninca bastan oturt
	local n = istenen and math.min(#bos, istenen) or tur == "full" and #bos or math.min(#bos, math.max(1, math.floor(toplam / 2)))
	for i = 1, n do
		local j = math.random(i, #bos)
		bos[i], bos[j] = bos[j], bos[i]
		SILAH.npc_sira[#SILAH.npc_sira + 1] = bos[i]
	end
	yaz("Seating " .. SILAH.npc_yaz(n) .. " (" .. toplam .. (toplam == 1 and " seat)" or " seats)"), kisi)
end

function onCustomCommand(tam, kisi, yonetici, yetkili, komut, alt)
	komut = tostring(komut):lower()
	if komut ~= "?shw" and komut ~= "?kopma" then return end
	if not yonetici then return yaz("Only an admin can use this command", kisi) end
	alt = tostring(alt or ""):lower()
	alt = ESKI_ADLAR[alt] or alt
	local kalan = tostring(tam):match("^%s*%S+%s+%S+%s+(.-)%s*$") or ""
	local sayi = tonumber(kalan)
	if alt == "status" and kalan == "" then
		yaz("Shatterworks 1.4 by NC", kisi)
		yaz("Settings: " .. ayarlar(), kisi)
		yaz("All commands: ?shw help", kisi)
		iste("/durum", function(a)
			yaz("Helper program" .. (a and a[3] and " " .. a[3] or "") .. ": ACTIVE (connected, ready)", kisi)
			yaz("Temporary files: " .. (sonda.dump and "the mod's dump folder" or "the vehicles folder (the dump folder did not work)"), kisi)
		end, function(n) yaz("Helper program: NOT ACTIVE. " .. n, kisi) end)
	elseif alt == "pair" and kalan ~= "" then
		gonder("/esles?kod=" .. kodla(kalan:sub(1, 20)), function(a)
			if not tostring(a[3]):match("^%x+$") then return yaz("Pairing failed", kisi) end
			if sonda.id then server.despawnVehicle(sonda.id, true) sonda.id = nil end
			anahtar_geldi(a[3])
			yaz("Helper program connected, ready.", kisi)
		end, function(n) yaz(n, kisi) end)
	elseif alt == "spawn" and kalan ~= "" then
		dogur(kisi, kalan, 0)
	elseif alt == "drop" and kalan ~= "" then
		local ad, metre = kalan:match("^(.-)%s+(%d+)$")
		dogur(kisi, ad or kalan, math.min(500, tonumber(metre or 30)))
	elseif alt == "explode" and (kalan == "" or sayi and sayi >= 0 and sayi < math.huge) then
		local id = yakin_arac(kisi)
		if not id then return yaz("No breakable vehicle nearby; spawn one from the workbench first", kisi) end
		vur(id, math.min(200, sayi or 20), { 0, 0, 1 }, {})
	elseif alt == "threshold" and sayi then
		g_savedata.esik = math.max(1, math.min(100, sayi))
		yaz("Break threshold: " .. g_savedata.esik .. " m/s", kisi)
	elseif alt == "power" and sayi then
		g_savedata.guc = math.max(0.2, math.min(4, sayi))
		yaz("Break power: " .. g_savedata.guc .. " (1 = normal, higher = more blocks and pieces)", kisi)
	elseif alt == "weapons" and sayi then
		g_savedata.silah = math.max(0, math.min(5, sayi))
		if g_savedata.silah <= 0 then for _, b in pairs(araclar) do b.mermi, b.alt_hasar = {}, nil end end
		yaz("Weapon damage: " .. g_savedata.silah .. " (0 = off, 1 = normal, max 5; use 3-5 for heavily armoured vehicles)", kisi)
	elseif alt == "fire" and sayi then
		g_savedata.yangin = math.max(0, math.min(3, sayi))
		yaz("Crash fire chance: " .. g_savedata.yangin .. " (0 = off, 1 = normal, max 3)", kisi)
	elseif alt == "scatter" and sayi then
		g_savedata.savur = math.max(0, math.min(3, sayi))
		yaz("Piece scatter: " .. g_savedata.savur .. " (0 = off, 1 = normal, max 3)", kisi)
	elseif alt == "debris" and sayi then
		g_savedata.kirinti = math.max(0, math.min(5, sayi))
		yaz("Debris amount: " .. g_savedata.kirinti .. " (0 = off, 1 = normal, max 5)", kisi)
	elseif alt == "auto" and (kalan == "on" or kalan == "off" or kalan == "ac" or kalan == "kapat") then
		g_savedata.otomatik = kalan == "on" or kalan == "ac"
		yaz("Workbench vehicles break apart: " .. (g_savedata.otomatik and "on" or "off"), kisi)
	elseif (alt == "message" or alt == "messages") and (kalan:lower() == "show" or kalan:lower() == "hide") then
		g_savedata.mesaj = kalan:lower() == "show"
		yaz(g_savedata.mesaj and "Crash messages are shown" or "Crash messages are hidden (?shw message show brings them back)", kisi)
	elseif alt == "npc" then
		SILAH.npc_komut(kisi, kalan:lower())
	elseif alt == "clear" and kalan == "" then          -- "clear npc" yazan araclarini kaybetmesin
		local n, kisiler = 0, SILAH.npc_temizle()
		local idler = {}
		for id in pairs(g_savedata.idler) do idler[#idler + 1] = tonumber(id) end
		for _, id in ipairs(idler) do
			sil(id)
			n = n + 1
		end
		local sakli = g_savedata.sakli                  -- enkazi silinen asil araclar da kalkar
		g_savedata.sakli = {}
		for id in pairs(sakli) do sil(tonumber(id)) end
		-- Kopmasi yarida kalan ya da sira bekleyen arac mesgul kalmasin: yoksa bir daha kirilmaz
		for _, d in ipairs(degisimler) do es_birak({ d.eski }) es_birak(d.es) end
		for _, v in ipairs(vurma_sirasi) do es_birak({ v.id }) end
		parcalar, degisimler, izlenen, hasar_sirasi = {}, {}, {}, {}
		vurma_sirasi, donusler, korunan = {}, {}, {}
		inisler, ucanlar, kirinti_grup, kirinti_liste, cisimler, inenler, agirlar, bekletilen, yerler = {}, {}, {}, {}, {}, {}, {}, {}, {}
		iste("/bosalt", function() end, function() end)
		yaz(n .. " vehicles/pieces" .. (kisiler > 0 and " and " .. SILAH.npc_yaz(kisiler) or "") .. " removed", kisi)
	else
		SILAH.yardim(kisi, alt)
	end
end
