-- OpenSky ucuslarini veritabanina yukler. Once: python opensky_yukle.py
-- psql'de (C:\opensky klasorunden degil, oradaki dosya yoluyla):  \i C:/opensky/opensky_yukle.sql
-- Tekrar calistirmak guvenlidir: ayni ucus ikinci kez eklenmez.
\encoding UTF8
\cd C:/opensky

DROP TABLE IF EXISTS stg_opensky;
CREATE TABLE stg_opensky (
    icao24 TEXT, kuyruk_no TEXT, tip_kodu TEXT, tip_adi TEXT, callsign TEXT,
    havayolu_icao TEXT, kalkis_icao TEXT, varis_icao TEXT, kalkis_ts BIGINT, varis_ts BIGINT
);
\copy stg_opensky FROM 'opensky_ucuslar.csv' WITH (FORMAT csv, HEADER true, ENCODING 'UTF8')

-- 1) Eksik ucak tipleri (OpenFlights 2014 verisinde yok). Govde sinifi ve yerde kalis suresi
--    PLANLAMA VARSAYIMIDIR: bilinen genis govde kodlari 2/90 dk, digerleri 1/45 dk.
INSERT INTO ucak_tipi (icao_tipi, model, govde_sinifi, kapasite, min_yerde_kalis_dk)
SELECT DISTINCT ON (s.tip_kodu) s.tip_kodu, COALESCE(NULLIF(s.tip_adi, ''), s.tip_kodu),
       CASE WHEN s.tip_kodu IN ('A306','A30B','A310','A332','A333','A337','A338','A339','A342','A343',
                                'A345','A346','A359','A35K','A388','A3ST','A124','A225',
                                'B741','B742','B743','B744','B748','B74D','B74R','B74S',
                                'B762','B763','B764','B772','B773','B77L','B77W','B788','B789','B78X',
                                'MD11','DC10','L101','IL86','IL96') THEN 2 ELSE 1 END,
       NULL,
       CASE WHEN s.tip_kodu IN ('A306','A30B','A310','A332','A333','A337','A338','A339','A342','A343',
                                'A345','A346','A359','A35K','A388','A3ST','A124','A225',
                                'B741','B742','B743','B744','B748','B74D','B74R','B74S',
                                'B762','B763','B764','B772','B773','B77L','B77W','B788','B789','B78X',
                                'MD11','DC10','L101','IL86','IL96') THEN 90 ELSE 45 END
FROM stg_opensky s
WHERE s.tip_kodu ~ '^[A-Z0-9]{2,4}$'
  AND NOT EXISTS (SELECT 1 FROM ucak_tipi t WHERE t.icao_tipi = s.tip_kodu)
ORDER BY s.tip_kodu;

-- 2) Ucaklar (kuyruk no + tip + havayolu)
INSERT INTO ucak (kuyruk_no, ucak_tipi_id, havayolu_id)
SELECT DISTINCT ON (s.kuyruk_no) left(s.kuyruk_no, 10), t.ucak_tipi_id, h.havayolu_id
FROM stg_opensky s
JOIN ucak_tipi t ON t.icao_tipi = s.tip_kodu
JOIN havayolu  h ON h.icao_kodu = s.havayolu_icao
WHERE s.kuyruk_no <> ''
ORDER BY s.kuyruk_no
ON CONFLICT (kuyruk_no) DO NOTHING;

-- 3) Rotalar (havayolu + kalkis + varis); yoksa eklenir
INSERT INTO rota (havayolu_id, kalkis_havalimani_id, varis_havalimani_id)
SELECT DISTINCT h.havayolu_id, k.havalimani_id, v.havalimani_id
FROM stg_opensky s
JOIN havayolu   h ON h.icao_kodu = s.havayolu_icao
JOIN havalimani k ON k.icao_kodu = s.kalkis_icao
JOIN havalimani v ON v.icao_kodu = s.varis_icao
WHERE NOT EXISTS (SELECT 1 FROM rota r WHERE r.havayolu_id = h.havayolu_id
                  AND r.kalkis_havalimani_id = k.havalimani_id
                  AND r.varis_havalimani_id = v.havalimani_id);

-- 4) Ucuslar. planlanan_kalkis/varis = OpenSky'in GOZLEDIGI zamanlar (firstSeen/lastSeen);
--    tarifeli plan saati degildir. Durum: gerceklesmis ucus oldugu icin 'tamamlandi'.
INSERT INTO ucus (ucus_no, rota_id, ucak_id, planlanan_kalkis, planlanan_varis, durum)
SELECT s.callsign, r.rota_id, a.ucak_id, to_timestamp(s.kalkis_ts), to_timestamp(s.varis_ts), 'tamamlandi'
FROM stg_opensky s
JOIN havayolu   h ON h.icao_kodu = s.havayolu_icao
JOIN havalimani k ON k.icao_kodu = s.kalkis_icao
JOIN havalimani v ON v.icao_kodu = s.varis_icao
JOIN rota r ON r.havayolu_id = h.havayolu_id
           AND r.kalkis_havalimani_id = k.havalimani_id
           AND r.varis_havalimani_id = v.havalimani_id
LEFT JOIN ucak a ON a.kuyruk_no = left(s.kuyruk_no, 10) AND s.kuyruk_no <> ''
WHERE s.varis_ts > s.kalkis_ts
  AND NOT EXISTS (SELECT 1 FROM ucus u WHERE u.ucus_no = s.callsign AND u.rota_id = r.rota_id
                  AND u.planlanan_kalkis = to_timestamp(s.kalkis_ts));

-- Rapor
SELECT count(*) AS csv_ucus FROM stg_opensky;
SELECT count(*) AS veritabanindaki_ucus FROM ucus;
SELECT havayolu_icao AS havayolu_bulunamadi, count(*) AS ucus_sayisi
FROM stg_opensky s WHERE NOT EXISTS (SELECT 1 FROM havayolu h WHERE h.icao_kodu = s.havayolu_icao)
GROUP BY 1 ORDER BY 2 DESC;
SELECT x AS havalimani_bulunamadi, count(*) AS ucus_sayisi FROM (
    SELECT kalkis_icao AS x FROM stg_opensky UNION ALL SELECT varis_icao FROM stg_opensky) q
WHERE x <> 'LTAU' AND NOT EXISTS (SELECT 1 FROM havalimani h WHERE h.icao_kodu = q.x)
GROUP BY 1 ORDER BY 2 DESC;
