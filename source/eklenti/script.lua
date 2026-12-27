-- Shatterworks, copyright (c) 2026 NC. SPDX-License-Identifier: GPL-3.0-only
-- Shatterworks - Stormworks break-apart mod (oyun tarafi)
-- Carpmayi olcer, yardimci programa bildirir, donen parcalari eski aracin yerine koyar.

local KAPI = 8734          -- kopma_yardimci.py ile ayni olmali
local HASAR_ESIGI = 50     -- carpma olmadan (mermi vb.) kopma icin bir noktadaki toplam hasar
local PATLAMA_ESIGI = 150  -- hasar cok bloga yayildiysa (mermi patlamasi, bomba): 3 karedeki toplam hasar
local BOMBA = 4000         -- bundan cok toplam hasar araci boler, azi yalniz vurulan yeri koparir
local BEKLEME = 90         -- yeni dogan aracin korumali suresi (tik, 60 = 1 sn)
local EN_COK_PARCA = 120   -- dunyada ayni anda duran en cok kopmus parca
local EN_COK_KIRINTI = 230  -- dunyada ayni anda duran en cok kucuk kirinti
local SAKLAMA = 3000       -- asil arac enkazin bu kadar ustunde bekler (metre)
local YANGIN_SURESI = 7200 -- aktarilan yangin en cok bu kadar yanar (tik)
local ZAMAN_ASIMI = 900    -- parcalarin yuklenmesi icin en uzun sure (tik)

g_savedata = { esik = 4, guc = 2, savur = 1, kirinti = 5, yangin = 3, otomatik = true, ayar = 9, idler = {}, sakli = {} }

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
local sonda = { asama = "bekle", sonraki = 60 }   -- dump klasoru denemesi; .dump = true ise orasi kullanilir
local silinecek = {}       -- yuklenince gecici dosyasi silinecek araclar
local en_cok_deneme = 0
local yolcular = {}        -- enkaza gecirilen, gectigi henuz dogrulanmamis kisiler
local cisimler = {}        -- yeni kopan parcalarin kaba sekli: ic ice gecmesinler
local ucanlar = {}         -- havada savrulan parca ve kirintilar
local agirlar = {}         -- yeni kopan buyuk parcalar ve govde: yerin altina dusen var mi diye izlenir
local bekletilen = {}      -- carpmis, parcalari hazirlanan araclar: o arada yere gomulmesinler
local inenler = {}         -- yeni inen kucuk parcalar: topraga gomulen var mi diye izlenir
local kirinti_grup = {}    -- dogmus, henuz sacilmamis kirintilar
local kirinti_liste = {}   -- yerdeki kirintilar, eskiden yeniye
-- Oyunun hizi: her tasima emri oyuna pahali; oyun yavaslayinca seviye artar, emirler seyreklesir
local kare_ms, kare_ort, seviye, seviye_tik = nil, 17, 0, 0
local kare_olc                                           -- carpmadan sonraki saniyelerin suresi (kayit icin)
local ARA_PARCA = { [0] = 1, 1, 2, 2, 3, 4 }             -- parca kac karede bir tasinir
local ARA_KIRINTI = { [0] = 2, 3, 4, 6, 8, 10 }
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

-- Yardimci programa istek; bitince is(alanlar) ya da olmazsa hata(neden) cagrilir
local function iste(yol, is, hata)
	sayac = sayac + 1
	local istek = yol .. (yol:find("?", 1, true) and "&" or "?") .. "n=" .. sayac
	bekleyen[istek] = { is = is, hata = hata, son = tik + 600 }
	server.httpGet(KAPI, istek)
end

function httpReply(port, istek, yanit)
	if port ~= KAPI then return end
	local b = bekleyen[istek]
	if not b then return end
	bekleyen[istek] = nil
	local a = bol(tostring(yanit), "|")
	if a[1] ~= "KOPMA" then
		b.hata("Could not reach the helper program. Is Shatterworks.exe running? The download link is on the Workshop page. (" .. tostring(yanit):sub(1, 60) .. ")")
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
	server.despawnVehicle(id, true)
	g_savedata.idler[tostring(id)] = nil
	araclar[id], yuklu[id] = nil, nil
end

-- kok: saglam aracin adi, birakildigi yer ve kopan butun parcalari
local function izle(id, ad, etiket, kok)
	araclar[id] = { ad = ad, etiket = etiket, kok = kok or { ad = ad, etiket = etiket, parcalar = {} },
		toplam = {}, sagir = 0, korumali = tik + BEKLEME, iz = {}, hasar = {}, basim = {} }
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
		if not var[y.kim] and kisinin_araci(y.kim) == id then
			liste[#liste + 1] = { kim = y.kim }
			var[y.kim] = true
		end
	end
	return liste
end

local function yolcu_ekle(kim, e, pos)
	server.setSeated(kim, e, pos.x, pos.y, pos.z)
	yolcular[#yolcular + 1] = { kim = kim, arac = e, x = pos.x, y = pos.y, z = pos.z, bas_tik = tik, son = tik + 60, deneme = 1 }
end

-- Gectigi dogrulanana kadar her tik yeniden oturt
local function yolcu_tik()
	for i = #yolcular, 1, -1 do
		local y = yolcular[i]
		if kisinin_araci(y.kim) == y.arac or tik > y.son then
			table.remove(yolcular, i)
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

local function enkaz_sil(kok)
	for _, e in ipairs(kok.parcalar) do sil(e) end
	if kok.govde then sil(kok.govde) end
	kok.parcalar, kok.govde = {}, nil
end

local function tezgaha_dondu(id, kok)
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
			if #ic == 0 then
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
local TEMASSIZ = 5         -- kopan parcalarin birbirini itmesinin yok sayildigi sure (saniye)
local function cisim_ekle(id, p, merkez)
	if not merkez or not p.kure or #p.kure == 0 then return end
	local c = { id = id, kure = {}, boy = 0, hucre = p.hucre, kirinti = p.kirinti, son = tik + 1200, bak = -99, ilk = {}, izin = {} }
	for i, k in ipairs(p.kure) do
		local q = { (k[1] - merkez[1]) / 4, (k[2] - merkez[2]) / 4, (k[3] - merkez[3]) / 4, k[4] / 4 }
		c.kure[i] = q
		c.boy = math.max(c.boy, math.sqrt(q[1] ^ 2 + q[2] ^ 2 + q[3] ^ 2) + q[4])
	end
	c.orta, c.dogum = p.orta, tik
	if not c.kirinti then nobet_son = tik + TEMASSIZ * 60 end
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
	c.m, c.bak, c.nokta = m, tik, nil
end

local function noktalar(c)
	if not c.nokta then
		local m, n = c.m, {}
		for i, q in ipairs(c.kure) do
			n[i] = { m[1] * q[1] + m[5] * q[2] + m[9] * q[3] + m[13], m[2] * q[1] + m[6] * q[2] + m[10] * q[3] + m[14],
				m[3] * q[1] + m[7] * q[2] + m[11] * q[3] + m[15], q[4] }
		end
		c.nokta = n
	end
	return c.nokta
end

-- Cismin en alcak noktasi (dunya yuksekligi)
local function dip(c)
	local y = math.huge
	for _, q in ipairs(noktalar(c)) do y = math.min(y, q[2] - q[4]) end
	return y
end

-- a, (dx,dy,dz) kadar kayarsa b'nin ne kadar icine girer? Derinlik ve disari yonu
local function girme(a, b, dx, dy, dz, pay)
	local en, nx, ny, nz = 0, 0, 0, 0
	local pb = noktalar(b)
	for _, p in ipairs(noktalar(a)) do
		local x, y, z, r = p[1] + dx, p[2] + dy, p[3] + dz, p[4] + pay
		for i = 1, #pb do
			local q = pb[i]
			local ex, ey, ez, t = x - q[1], y - q[2], z - q[3], r + q[4]
			local u = ex * ex + ey * ey + ez * ez
			if u < t * t then
				u = math.sqrt(u)
				local derin = t - u
				if derin > en then en = derin end
				if u < 0.001 then ex, ey, ez, u = 0, 1, 0, 1 end
				nx, ny, nz = nx + ex / u * derin, ny + ey / u * derin, nz + ez / u * derin
			end
		end
	end
	local boy = math.sqrt(nx * nx + ny * ny + nz * nz)
	if boy < 0.0001 then return en, 0, 1, 0 end
	return en, nx / boy, ny / boy, nz / boy
end

-- Bu cisme (kayinca) degebilecek otekiler
local function komsular(c, dx, dy, dz, pay)
	local l = {}
	local x, y, z = c.m[13] + dx, c.m[14] + dy, c.m[15] + dz
	for id, b in pairs(cisimler) do
		if b ~= c and not b.kirinti and b.m then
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

-- n noktasina giderken baska parcanin icine girecekse yonunu degistir. Yeni nokta doner.
local function carpismasiz(u, c, n)
	local dx, dy, dz = n[1] - c.m[13], n[2] - c.m[14], n[3] - c.m[15]
	for _, b in ipairs(komsular(c, dx, dy, dz, 0)) do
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
	end
	return n
end

-- Fizige birakmadan once: hala birinin icindeyse disari dogru kaydirilacak yon
local function sikisik(c, omur)
	local pay = omur and omur < TEMASSIZ and 0.1 or 0.06      -- sure dolduysa dogustan gelen ortusmeye razi ol
	for _, b in ipairs(komsular(c, 0, 0, 0, 0)) do
		local derin, nx, ny, nz = girme(c, b, 0, 0, 0, 0)
		if derin > (omur and omur < TEMASSIZ and 0 or c.ilk[b.id] or 0) + pay then return derin, nx, math.max(0, ny), nz end
	end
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
				local g = cisimler[d.idler[1]]
				if g and g.m and d.enkaz_tik ~= tik then
					local gm, var = orta_konum(d.idler[1], g)
					if var then
						cisim_koy(g, gm)
						d.enkaz, d.enkaz_tik = { gm[13], gm[15], g.boy }, tik
						d.yer = math.min(d.yer or d.zemin, d.yerde and math.max(dip(g), d.zemin + (d.alcalma or 0)) or dip(g))
					end
				end
				local yer = d.yer or d.zemin
				-- Deniz kiyisinda karisma: orada batan parca gercekten suya dusmustur
				if yer and d.enkaz and yer > 2.5 and y < yer - 2.5 and (hiz < -3 or y < 1.5) then
					n.deneme = n.deneme + 1
					local ex, ez = n.x - d.enkaz[1], n.z - d.enkaz[2]
					local uz = math.sqrt(ex * ex + ez * ez)
					local kx, kz = rast(-1, 1), rast(-1, 1)
					if uz > 0.5 then kx, kz = ex / uz, ez / uz end
					for k = 1, 6 do
						local a, r = rast(-0.35, 0.35) * k, math.min(uz, d.enkaz[3] * 0.6 + rast(1, 7)) + 0.5 * k
						if n.deneme > 1 then r = d.enkaz[3] * 0.5 + rast(0.5, 3) + 0.5 * k end
						local ca, sa = math.cos(a), math.sin(a)
						local h = konumla(m, d.enkaz[1] + (kx * ca - kz * sa) * r, yer + c.boy + (n.deneme > 1 and 1.5 + r * 0.6 or 0.8 + r * 0.1), d.enkaz[2] + (kx * sa + kz * ca) * r)
						cisim_koy(c, h)
						if k == 6 or not sikisik(c, 0) then
							local iz_a = araclar[n.id]
							if iz_a then iz_a.korumali, iz_a.olay, iz_a.hasar = math.max(iz_a.korumali, tik + 45), nil, {} end
							server.moveVehicle(n.id, konumla(ham, ham[13] + h[13] - m[13], ham[14] + h[14] - m[14], ham[15] + h[15] - m[15]))
							break
						end
					end
					d.kurtarilan = (d.kurtarilan or 0) + 1
					n.y, n.bak = nil, tik + 40
					if n.deneme >= 3 then table.remove(inenler, i) end
				end
			end
		end
	end
end

-- Govde ve buyuk parcalar: yere carptiktan sonra yerin altina serbestce dusmeye baslayani son saglam yerine al.
-- Ayni yerden ikinci kez duserse orasi gercekten ucurumdur, karisma.
local function agir_tik()
	for i = #agirlar, 1, -1 do
		local n = agirlar[i]
		if (tik + n.id) % 4 == 0 then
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
				if y >= d.zemin - 0.3 - (0.15 + d.degme.egim) * yol then n.iyi, n.n = m, 0
				elseif serbest and hiz < -4 and y < d.zemin - 1 - (0.3 + d.degme.egim) * yol then n.n = n.n + 1 end
				n.y, n.yt, n.hiz = y, tik, hiz
				if n.n >= 2 then
					local h = n.iyi or n.bas
					cisim_koy(c, h)
					local ek = math.max(0, d.zemin - dip(c)) + 0.3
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

local function ucus_tik()
	if #ucanlar == 0 and tik > nobet_son then
		seviye = 0
		return
	end
	if #ucanlar > 0 and (not kare_olc or tik - kare_olc.bas > 600) then kare_olc = { bas = tik, sn = {}, en = 0, seviye = 0, silinen = 0 } end
	if kare_olc and kare_olc.bas > tik - 30 and #ucanlar > 60 and seviye < 2 then seviye, seviye_tik = 2, tik end      -- kalabalik kopma: bastan seyrek
	if kare_ort > 23 and seviye < 5 and tik - seviye_tik >= 10 then
		seviye, seviye_tik = seviye + 1, tik
	elseif kare_ort < 18.5 and seviye > 0 and tik - seviye_tik >= 45 then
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
			cisimler[id] = nil
		elseif not (c.u and not c.u.birakildi) and not c.kirinti and tik - c.bak >= (tik - c.dogum < TEMASSIZ * 60 and 3 or 5) then      -- duran parca: arada bir bak
			local m, ok, ham = orta_konum(id, c)
			if ok then cisim_koy(c, m) else cisimler[id] = nil end
			-- Ilk saniyelerde durmus parcalar da ic ice kalmasin: kucuk olan yavasca disari alinir
			if ok and c.orta and tik - c.dogum < TEMASSIZ * 60 and tik - c.dogum > 20 and yuklu[id] then
				local en, nx, ny, nz = 0.12, 0, 0, 0
				for _, b in ipairs(komsular(c, 0, 0, 0, 0)) do
					if b.hucre > c.hucre or b.hucre == c.hucre and b.id < id then
						local derin, x, y, z = girme(c, b, 0, 0, 0, 0)
						if derin > en then en, nx, ny, nz = derin, x, math.max(0, y), z end
					end
				end
				if en > 0.12 then
					local a = math.min(0.15, en)
					server.moveVehicle(id, konumla(ham, ham[13] + nx * a, ham[14] + ny * a, ham[15] + nz * a))
					cisim_koy(c, konumla(m, m[13] + nx * a, m[14] + ny * a, m[15] + nz * a))
				end
			end
		end
	end
	for i = #ucanlar, 1, -1 do
		local u = ucanlar[i]
		local ufak = cisimler[u.id] and cisimler[u.id].kirinti
		local govde = u.kay and u.d.idler and u.id == u.d.idler[1]
		local ara = ufak and ARA_KIRINTI[seviye] or (govde or u.omur < 0.2) and 1 or ARA_PARCA[seviye]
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
			if bitti then
				u.birakildi = { x, y, z }
				if c and not u.kay and (ufak or c.hucre <= 60) then inenler[#inenler + 1] = { id = u.id, d = u.d, x = x, z = z, bak = tik + 40, son = tik + 420, deneme = 0 } end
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
			local it = (2.7 + V * 0.11) * (0.6 + 0.8 * p.uzak / uzak) * rast(0.8, 1.2) * g / math.max(yb, 0.2)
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
				if g.d.zemin then h.bas[2] = math.max(h.bas[2], g.d.zemin + 0.4) end       -- govdenin altindan cikan yere saplanmasin
				firlat(e, h.bas, h.v, math.max(g.d.taban + 0.15, (g.d.zemin or -math.huge) + 0.4), g.d)
				kirinti_liste[#kirinti_liste + 1] = e
				g.d.kok.parcalar[#g.d.kok.parcalar + 1] = e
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
	if tik - a.akim_bas > 600 and a.dolu > 0 and a.dolu < 0.9999 then return "0" end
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
		kodla(a.ad), siddet, isabet and 4 or g_savedata.esik, yon[1], yon[2], yon[3], table.concat(v, "_")) .. "&guc=" .. (isabet and isabet.guc or g_savedata.guc) .. "&kir=" .. g_savedata.kirinti * (a.kok.ek and 0.1 or isabet and isabet.kir or 1) .. dugme_eki(id, es) .. dump_eki() .. (a.kanit or "") .. (#es > 0 and string.format("&esneme=%.2f&es=", a.bag_en or 0) .. table.concat(es_ad, ",") or "")
	a.kanit = nil
	iste(yol, function(c)
		suren_vurma = math.max(0, suren_vurma - 1)
		if c[2] == "PARCA" then
			degisim_baslat(id, c, siddet, zaman)
		else
			es_birak(es)
			bekletilen[id] = nil
			if not araclar[id] then return end
			a.mesgul, a.korumali = false, tik + 30
			if (#vuruslar > 0 or not ilk) and not isabet and not a.kok.ek then yaz(string.format("Crash %.1f m/s: the hull held", siddet)) end
		end
	end, function(n)
		suren_vurma = math.max(0, suren_vurma - 1)
		es_birak(es)
		bekletilen[id] = nil
		if araclar[id] then a.mesgul, a.korumali = false, tik + 300 end
		yaz(n)
	end)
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

-- Son 30 tikteki hasari noktalara topla, en cok hasar alan once
local function hasar_topla(a)
	local t, liste = {}, {}
	for i = #a.hasar, 1, -1 do
		local h = a.hasar[i]
		if h.tik < tik - 30 then
			table.remove(a.hasar, i)
		else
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
	for _, h in ipairs(a.hasar) do if h.tik >= tik - 3 then toplam = toplam + h.miktar end end
	return toplam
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
		a.sur_on, a.iz, a.olay, a.teyit, a.hasar = sur, {}, nil, nil, {}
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
		-- Yavaslama artmayi birakinca (en gec 4 tik) hemen kir
		local h = hasar_topla(a)
		-- Bir iki noktadaki ufak hasar (mermi kovani, suren yangin) carpma kaniti degildir
		local toplam = 0
		for _, n in ipairs(h) do toplam = toplam + n.miktar end
		local yaniyor = yanginlar[id] and #yanginlar[id] > 0
		local zayif = #h <= 2 and toplam < 10 or yaniyor and #h <= 3 and h[1] and h[1].miktar < HASAR_ESIGI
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
	elseif #a.hasar > 0 then
		local h = hasar_topla(a)
		if sur then return end                    -- yerde suruklenirken surtunen bloklar yeni bir carpma degildir
		-- Kendi cikardigimiz yangin blogu yavas yavas yakar; bunu mermi hasari sanma
		local kat = yanginlar[id] and #yanginlar[id] > 0 and 3 or 1
		local ani = ani_hasar(a)
		local patlama = #h >= 4 and ani >= PATLAMA_ESIGI * ((server.getVehicleFireCount(id) or 0) > 0 and 3 or kat)
		if h[1] and (h[1].miktar >= HASAR_ESIGI * kat or patlama) then
			local toplam = 0
			for _, q in ipairs(h) do toplam = toplam + q.miktar end
			-- Kopan arac hizinin bir kismini yitirir: hizli giderken ufak mermiyle koparma
			local yol = 0
			for k = 1, 3 do yol = yol + ((iz[1][k] - iz[4][k]) * 20) ^ 2 end
			if yol > 225 and toplam < 150 then return end
			-- Mermi yalniz vurdugu yerde delik acar, bomba araci boler: guc toplam hasarla artar
			local guc = toplam * g_savedata.guc / 2 * 4 / g_savedata.esik
			a.kanit = string.format("&isabet=%d&en=%.0f&toplam=%.0f&ani=%.0f", #h, h[1].miktar, toplam, ani)
			if guc < BOMBA then
				vur(id, 4 + math.min(10.5, 7 + guc / 60), isabet_yonu(id, h), delik(h, math.min(4, 2 + guc / 200)), nil, { guc = 0.2, kir = 0.3 })
			else
				vur(id, 4 + math.min(25, 7 + guc / 800), isabet_yonu(id, h), delik(h, 5), nil, { guc = 0.6, kir = 1 })
			end
			a.hasar = {}
		elseif h[1] and h[1].miktar >= 10 and tik >= (a.hasar_son or 0) then      -- ayar icin kayit: koparmayan isabet
			a.hasar_son = tik + 60
			iste(string.format("/rapor?koparmayan_isabet=%d&en=%.0f&ani=%.0f", #h, h[1].miktar, ani), function() end, function() end)
		end
	end
end

-------------------------------------------------------------------- DEGISIM
local function icerik_aktar(d, bilgi)
	local c = bilgi and bilgi.components or {}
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
			if var and b.charge then server.setVehicleBattery(e, b.pos.x, b.pos.y, b.pos.z, b.charge) end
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

-- Dugmeler dosyada dogru durumda dogar; yine de farkli kalan olursa bir kez bas ve yeniden bak
local function dugme_hazirla(d, bilgi)
	local eski = {}
	for _, b in pairs(bilgi and bilgi.components and bilgi.components.buttons or {}) do
		if b.pos and type(b.on) == "boolean" then eski[string.format("%.0f,%.0f,%.0f", b.pos.x, b.pos.y, b.pos.z)] = b.on end
	end
	local g = { liste = {}, son = tik + 6, tur = 0, acik = 0, basilan = 0 }
	for _, b in ipairs(d.dugmeler) do
		local on = eski[string.format("%.0f,%.0f,%.0f", b.x, b.y, b.z)]
		if on ~= nil then
			g.liste[#g.liste + 1] = { arac = d.idler[d.eslesti and b.parca or 1], x = b.x, y = b.y, z = b.z, on = on }
			if on then g.acik = g.acik + 1 end
		end
	end
	if #g.liste > 0 then dugme_isleri[#dugme_isleri + 1] = g end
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
					if g.tur < 2 then
						server.pressVehicleButton(b.arac, b.x, b.y, b.z)
						g.basilan = g.basilan + 1
					end
				end
			end
			g.tur, g.son = g.tur + 1, tik + 12
			if yanlis == 0 or g.tur > 2 then
				table.remove(dugme_isleri, i)
				iste(string.format("/rapor?dugme=%d&acik=%d&basilan=%d&yanlis_kalan=%d", #g.liste, g.acik, g.basilan, yanlis), function() end, function() end)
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
	for _, k in pairs(koltuklar) do
		local kim = k.seated_id
		ham[#ham + 1] = tostring(kim)
		-- Oyun bos koltuklara da numara yazabiliyor; yalnizca gercekten bu aracta oturani al
		if kim and kim > 0 and not gecen[kim] and eskide(kisinin_araci(kim)) then gecir(kim, k.pos) end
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
			for _, e in ipairs(k.seated_id and k.seated_id > 0 and d.idler or {}) do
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
	for _, l in pairs(yanginlar) do
		for i = #l, 1, -1 do
			if tik > l[i].son then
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
			if #d.oturan == 0 then
				local x, y, z = matrix.position((server.getVehiclePos(d.eski)))
				server.moveVehicle(d.eski, konumla((server.getVehiclePos(d.eski)), x, y + 300, z))
			end
			sil(d.eski)
		end
		for i, e in ipairs(d.idler) do server.moveVehicle(e, hedef[i]) end
		icerik_aktar(d, bilgi)
		dugme_hazirla(d, bilgi)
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
		local hasar_n = hasar_aktar(d)
		for k, h in pairs(d.toplam) do
			if not d.eslesti or kutuda(d.parcalar[1], h.x, h.y, h.z) then araclar[g].toplam[k] = h end
		end
		local yangin_n = yangin_aktar(d) + tutustur(d)
		d.bekleyen, d.titreyen, d.en_cok = #d.idler, 0, 0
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
			if c and d.yerde and (i == 1 or c.hucre > 60) then agirlar[#agirlar + 1] = { id = e, d = d, bas = c.m, son = tik + 480, n = 0 } end
			if i > 1 then
				parcalar[#parcalar + 1] = e
				d.kok.parcalar[#d.kok.parcalar + 1] = e
			end
			izlenen[#izlenen + 1] = { id = e, v = d.parcalar[d.eslesti and i or 1].v, bas = tik + 450, son = tik + 570, yol = 0, grup = d }
		end
		while #parcalar > EN_COK_PARCA do sil(table.remove(parcalar, 1)) end
		yaz(string.format("%s: %s blocks broke off, %d pieces, %s cables cut (%.2f s)",
			z.isabet and "Hit" or string.format("Crash %.1f m/s", d.siddet), d.kopan, #d.idler - 1, d.kablo, (tik - 1 - z.ilk) / 60))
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
	beklet_tik()
	kirinti_tik()
	kurtar_tik()
	agir_tik()
	ucus_tik()
	titreme_tik()
	hasar_tik()
	yangin_tik()
	dugme_tik()
	vurma_tik()
	donus_tik()
	bag_tik()
	koru_tik()
	grup_tik()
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
	if a then a.teyit = nil a.iz, a.olay, a.hasar, a.korumali = {}, nil, {}, math.max(a.korumali, tik + 60) end
	if a and kisi and kisi >= 0 then donus_ekle(id, a.kok) end
end

function onVehicleLoad(id)
	yuklu[id] = true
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
	g_savedata.idler[tostring(id)] = nil
	yangin_sil(id)
	local kok = g_savedata.sakli[tostring(id)]
	if kok then
		g_savedata.sakli[tostring(id)] = nil
		enkaz_sil(kok)
	end
end

function onVehicleDamaged(id, miktar, x, y, z, govde)
	local a = araclar[id]
	if not a or tik <= a.sagir then return end          -- kendi aktardigimiz hasari sayma
	x, y, z = math.floor(x), math.floor(y), math.floor(z)
	local k = x .. "," .. y .. "," .. z
	local h = a.toplam[k] or { x = x, y = y, z = z, miktar = 0 }
	h.miktar = math.min(100, h.miktar + miktar)         -- eksi miktar onarimdir
	a.toplam[k] = h.miktar > 0 and h or nil
	a = a.bagli and araclar[a.bagli] or a               -- askidaki parcaya gelen darbe ana govdeyi de kirar
	if miktar > 0 and (govde or 0) == 0 and not a.mesgul and tik >= a.korumali and #a.hasar < 400 then
		a.hasar[#a.hasar + 1] = { tik = tik, x = x, y = y, z = z, miktar = miktar }
	end
end

function onCreate()
	g_savedata.idler = g_savedata.idler or {}
	-- Varsayilanlar. ayar numarasi artinca eski dunya kayitlari da bir kez bu degerlere gecer.
	local ilk = { esik = 4, guc = 2, savur = 1, kirinti = 5, yangin = 3, otomatik = true }
	if g_savedata.ayar == 8 then g_savedata.savur, g_savedata.ayar = ilk.savur, 9 end      -- yalniz savurma degisti
	for ad, deger in pairs(ilk) do
		if g_savedata.ayar ~= 9 or g_savedata[ad] == nil then g_savedata[ad] = deger end
	end
	g_savedata.ayar = 9
	g_savedata.sakli = g_savedata.sakli or {}
end

-- Oyun modun dump klasorunden arac dogurabiliyor mu? Gorunmeyecek bir yukseklikte 3 bloklukla dene.
local function sonda_bitir(oldu)
	if sonda.id then server.despawnVehicle(sonda.id, true) end
	if sonda.ad then dosya_sil(sonda.ad) end
	sonda.asama, sonda.dump, sonda.id = "bitti", oldu, nil
	iste("/rapor?dump=" .. tostring(oldu), function() end, function() end)
end

function sonda_tik()
	if sonda.asama == "bekle" and tik >= sonda.sonraki then
		sonda.sonraki = tik + 600
		local kisi = (server.getPlayers() or {})[1]
		if not kisi then return end
		local m, ok = server.getPlayerPos(kisi.id)
		if not ok then return end
		sonda.asama = "sor"
		iste("/sonda", function(a)
			if a[2] ~= "SONDA" then return sonda_bitir(false) end
			local x, y, z = matrix.position(m)
			sonda.ad, sonda.son = a[3], tik + 300
			local id, oldu = server.spawnVehicle(matrix.translation(x, y + 400, z), a[3])
			if not oldu then return sonda_bitir(false) end
			sonda.id, sonda.asama = id, "yukle"
		end, function() sonda.asama = "bekle" end)
	elseif sonda.asama == "yukle" then
		if yuklu[sonda.id] then
			local bilgi, ok = server.getVehicleComponents(sonda.id)
			sonda_bitir(ok and bilgi and bilgi.voxels == 3 or false)
		elseif tik > sonda.son then
			sonda_bitir(false)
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
	savur = "scatter", kirinti = "debris", yangin = "fire", otomatik = "auto", temizle = "clear" }

local function ayarlar()
	local g = g_savedata
	return string.format("threshold %s | power %s | scatter %s | debris %s | fire %s | auto %s", g.esik, g.guc, g.savur, g.kirinti, g.yangin,
		g.otomatik and "on" or "off")
end

function onCustomCommand(tam, kisi, yonetici, yetkili, komut, alt)
	komut = tostring(komut):lower()
	if komut ~= "?shw" and komut ~= "?kopma" then return end
	if not yonetici then return yaz("Only an admin can use this command", kisi) end
	alt = tostring(alt or ""):lower()
	alt = ESKI_ADLAR[alt] or alt
	local kalan = tostring(tam):match("^%s*%S+%s+%S+%s+(.-)%s*$") or ""
	local sayi = tonumber(kalan)
	if alt == "status" then
		yaz("Settings: " .. ayarlar(), kisi)
		iste("/selam", function(a)
			if a[3] == "1.0" then                      -- yardimci programin surumu; mod ondan ayri guncellenebilir
				yaz("Shatterworks 1.2 by NC. Helper program connected, ready.", kisi)
				yaz("Temporary files: " .. (sonda.asama ~= "bitti" and "still checking, ask again in a moment"
					or sonda.dump and "the mod's dump folder" or "the vehicles folder (the dump folder did not work)"), kisi)
			else
				yaz("The helper program is an old version; close it and start it again", kisi)
			end
		end, function(n) yaz(n, kisi) end)
	elseif alt == "spawn" and kalan ~= "" then
		dogur(kisi, kalan, 0)
	elseif alt == "drop" and kalan ~= "" then
		local ad, metre = kalan:match("^(.-)%s+(%d+)$")
		dogur(kisi, ad or kalan, math.min(500, tonumber(metre or 30)))
	elseif alt == "explode" then
		local id = yakin_arac(kisi)
		if not id then return yaz("No breakable vehicle nearby; spawn one from the workbench first", kisi) end
		vur(id, math.min(200, sayi or 20), { 0, 0, 1 }, {})
	elseif alt == "threshold" and sayi then
		g_savedata.esik = math.max(1, math.min(100, sayi))
		yaz("Break threshold: " .. g_savedata.esik .. " m/s", kisi)
	elseif alt == "power" and sayi then
		g_savedata.guc = math.max(0.2, math.min(4, sayi))
		yaz("Break power: " .. g_savedata.guc .. " (1 = normal, higher = more blocks and pieces)", kisi)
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
	elseif alt == "clear" then
		local n = 0
		local idler = {}
		for id in pairs(g_savedata.idler) do idler[#idler + 1] = tonumber(id) end
		for _, id in ipairs(idler) do
			sil(id)
			n = n + 1
		end
		local sakli = g_savedata.sakli                  -- enkazi silinen asil araclar da kalkar
		g_savedata.sakli = {}
		for id in pairs(sakli) do sil(tonumber(id)) end
		parcalar, degisimler, izlenen, hasar_sirasi = {}, {}, {}, {}
		vurma_sirasi, donusler, korunan = {}, {}, {}
		ucanlar, kirinti_grup, kirinti_liste, cisimler, inenler, agirlar, bekletilen = {}, {}, {}, {}, {}, {}, {}
		iste("/bosalt", function() end, function() end)
		yaz(n .. " vehicles/pieces removed", kisi)
	else
		yaz("?shw status | explode <force> | threshold <m/s> | power <0.2-4> | scatter <0-3> | debris <0-5> | fire <0-3> | auto on/off | spawn <vehicle> | drop <vehicle> <meters> | clear", kisi)
		yaz("Example: ?shw explode 30", kisi)
	end
end
