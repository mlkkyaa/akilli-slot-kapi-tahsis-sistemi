-- Kayseri Erkilet (LTAU) terminal ve kapi/stand envanteri.
-- KAYNAK NOTU: Stand numaralari DHMI AIP LTAU AD 2.8'den alinmistir ("1-9" ve "201A-207").
-- Kapi (yolcu koprusu) sayisi: 6 (kamuya acik kaynaklar).
-- VARSAYIM: hangi stand'in koprulu oldugu, terminal bolumu (ic/dis) ve govde sinifi
-- kamuya acik degildir; asagidaki degerler modelleme varsayimidir.
-- Havalimani isletmesinden gercek bilgi gelirse yalnizca bu dosyadaki degerleri
-- degistirip dosyayi yeniden calistirmak yeterlidir.
\encoding UTF8
ALTER TABLE kapi ADD COLUMN IF NOT EXISTS kaynak VARCHAR(200);

DELETE FROM terminal WHERE havalimani_id = (SELECT havalimani_id FROM havalimani WHERE icao_kodu = 'LTAU');

INSERT INTO terminal (havalimani_id, ad, hat_turu)
SELECT havalimani_id, t.ad, t.hat
FROM havalimani h,
     (VALUES ('Ic Hatlar', 'ic'),
             ('Dis Hatlar', 'dis'),
             ('Apron (uzak park)', 'karma')) AS t(ad, hat)
WHERE h.icao_kodu = 'LTAU';

-- Koprulu kapilar (6 adet): stand 1-6. Terminal bolumu ve sinif VARSAYIM.
INSERT INTO kapi (terminal_id, kapi_kodu, kapi_tipi, en_buyuk_govde_sinifi, kaynak)
SELECT t.terminal_id, k.kod, 'kapi', 1,
       'Stand no: AIP LTAU AD 2.8; kopru eslemesi ve terminal bolumu: varsayim'
FROM terminal t JOIN havalimani h USING (havalimani_id),
     (VALUES ('1','Ic Hatlar'), ('2','Ic Hatlar'), ('3','Ic Hatlar'),
             ('4','Dis Hatlar'), ('5','Dis Hatlar'), ('6','Dis Hatlar')) AS k(kod, bolum)
WHERE h.icao_kodu = 'LTAU' AND t.ad = k.bolum;

-- Uzak park standlari: 7-9 (PCR 890 grubu) dar govde; 201A-207 (PCR 1000 grubu) genis govdeye uygun varsayildi.
INSERT INTO kapi (terminal_id, kapi_kodu, kapi_tipi, en_buyuk_govde_sinifi, kaynak)
SELECT t.terminal_id, k.kod, 'uzak_park', k.sinif,
       'Stand no: AIP LTAU AD 2.8; govde sinifi: varsayim (PCR grubuna gore)'
FROM terminal t JOIN havalimani h USING (havalimani_id),
     (VALUES ('7',1), ('8',1), ('9',1),
             ('201A',2), ('202',2), ('203',2), ('204',2), ('205',2), ('206',2), ('207',2)) AS k(kod, sinif)
WHERE h.icao_kodu = 'LTAU' AND t.ad = 'Apron (uzak park)';

SELECT t.ad AS terminal, k.kapi_kodu, k.kapi_tipi, k.en_buyuk_govde_sinifi AS sinif
FROM kapi k JOIN terminal t USING (terminal_id)
JOIN havalimani h USING (havalimani_id)
WHERE h.icao_kodu = 'LTAU' ORDER BY t.terminal_id, k.kapi_id;
