-- 3 temel sorgu: Akilli Slot ve Kapi Tahsis Sistemi (Kayseri Erkilet, LTAU)
-- Calistir:  \i C:/aodb/sorgular.sql
\encoding UTF8
\pset footer on

-- ---------------------------------------------------------------
-- SORGU 1: Erkilet ucus tablosu (son 15 hareket)
-- Ucus, rota, havayolu, havalimani, ucak, ucak_tipi, kapi_tahsisi ve
-- kapi tablolarini birlestirir. Inis mi kalkis mi oldugunu rotadan bulur,
-- saati Turkiye saatine cevirir.
-- ---------------------------------------------------------------
\echo '=== SORGU 1: Erkilet ucus tablosu (son 15 hareket) ==='
SELECT u.ucus_no,
       hy.ad                                              AS havayolu,
       CASE WHEN r.varis_havalimani_id = e.havalimani_id
            THEN 'Inis' ELSE 'Kalkis' END                 AS yon,
       karsi.icao_kodu                                    AS karsi_havalimani,
       karsi.sehir,
       to_char(CASE WHEN r.varis_havalimani_id = e.havalimani_id
                    THEN u.planlanan_varis ELSE u.planlanan_kalkis END
               AT TIME ZONE 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI') AS saat,
       a.kuyruk_no,
       t.icao_tipi                                        AS ucak_tipi,
       k.kapi_kodu                                        AS kapi
FROM ucus u
JOIN rota r        ON r.rota_id = u.rota_id
JOIN havayolu hy   ON hy.havayolu_id = r.havayolu_id
JOIN havalimani e  ON e.icao_kodu = 'LTAU'
                  AND e.havalimani_id IN (r.kalkis_havalimani_id, r.varis_havalimani_id)
JOIN havalimani karsi ON karsi.havalimani_id =
        CASE WHEN r.varis_havalimani_id = e.havalimani_id
             THEN r.kalkis_havalimani_id ELSE r.varis_havalimani_id END
LEFT JOIN ucak a        ON a.ucak_id = u.ucak_id
LEFT JOIN ucak_tipi t   ON t.ucak_tipi_id = a.ucak_tipi_id
LEFT JOIN kapi_tahsisi kt ON kt.ucus_id = u.ucus_id
LEFT JOIN kapi k        ON k.kapi_id = kt.kapi_id
ORDER BY CASE WHEN r.varis_havalimani_id = e.havalimani_id
              THEN u.planlanan_varis ELSE u.planlanan_kalkis END DESC
LIMIT 15;

-- ---------------------------------------------------------------
-- SORGU 2: Kapi kullanim raporu
-- Her kapi icin tahsis sayisi ve toplam dolu sure (dakika).
-- GROUP BY + toplama fonksiyonlari; hic kullanilmayan kapilar da
-- LEFT JOIN sayesinde 0 ile listelenir.
-- ---------------------------------------------------------------
\echo '=== SORGU 2: Kapi kullanim raporu ==='
SELECT te.ad                                   AS terminal,
       k.kapi_kodu,
       k.kapi_tipi,
       k.en_buyuk_govde_sinifi                 AS sinif,
       count(kt.tahsis_id)                     AS tahsis_sayisi,
       COALESCE(round(sum(extract(epoch FROM kt.bitis - kt.baslangic)) / 60), 0)
                                               AS toplam_dolu_dk
FROM kapi k
JOIN terminal te   ON te.terminal_id = k.terminal_id
JOIN havalimani h  ON h.havalimani_id = te.havalimani_id AND h.icao_kodu = 'LTAU'
LEFT JOIN kapi_tahsisi kt ON kt.kapi_id = k.kapi_id
GROUP BY te.terminal_id, te.ad, k.kapi_id, k.kapi_kodu, k.kapi_tipi, k.en_buyuk_govde_sinifi
ORDER BY te.terminal_id, substring(k.kapi_kodu FROM '^[0-9]+')::int, k.kapi_kodu;

-- ---------------------------------------------------------------
-- SORGU 3: Belirli bir zaman araliginda bos kapilar
-- Ornek: 20 Aralik 2026, 08:30-09:30 (Turkiye saati), dar govde (sinif 1).
-- NOT EXISTS + tstzrange cakisma operatoru (&&): ayni mantik
-- kapi_tahsisi tablosundaki EXCLUDE kisitinda da kullanilir.
-- ---------------------------------------------------------------
\echo '=== SORGU 3: 20.12.2026 08:30-09:30 arasinda bos kapilar (dar govde) ==='
SELECT te.ad AS terminal, k.kapi_kodu, k.kapi_tipi, k.en_buyuk_govde_sinifi AS sinif
FROM kapi k
JOIN terminal te  ON te.terminal_id = k.terminal_id
JOIN havalimani h ON h.havalimani_id = te.havalimani_id AND h.icao_kodu = 'LTAU'
WHERE k.en_buyuk_govde_sinifi >= 1
  AND NOT EXISTS (
        SELECT 1 FROM kapi_tahsisi kt
        WHERE kt.kapi_id = k.kapi_id
          AND tstzrange(kt.baslangic, kt.bitis) &&
              tstzrange('2026-12-20 08:30+03', '2026-12-20 09:30+03'))
ORDER BY te.terminal_id, substring(k.kapi_kodu FROM '^[0-9]+')::int, k.kapi_kodu;
