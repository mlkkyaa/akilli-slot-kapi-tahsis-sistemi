-- OpenFlights verisini şemaya yükler.
-- Gerekli dosyalar bu betikle aynı klasörde olmalı: airports.dat, airlines.dat, planes.dat, routes.dat
-- Önce schema.sql çalıştırılmış olmalı.
-- Çalıştırma (dosyaların bulunduğu klasörden):
--   psql -d aodb -f yukle_veri.sql
--
-- Kaynak: OpenFlights (https://github.com/jpatokal/openflights), Open Database License (ODbL).
-- Önemli: OpenFlights rota verisi güncel değildir (yaklaşık 2014). Bu betik havalimanı,
-- havayolu, uçak tipi ve rota tablolarını doldurur. Erkilet'in güncel uçuşları,
-- terminal/kapı bilgisi ve uçak (kuyruk no) kayıtları ayrı kaynaklardan eklenecektir.

BEGIN;

-- 1) Ham tablolar (geçici)
CREATE TEMP TABLE stg_airports (
    id text, ad text, sehir text, ulke text, iata text, icao text,
    enlem text, boylam text, yukseklik text, tz text, dst text, tzname text, tip text, kaynak text
);
CREATE TEMP TABLE stg_airlines (
    id text, ad text, alias text, iata text, icao text, callsign text, ulke text, aktif text
);
CREATE TEMP TABLE stg_planes (ad text, iata text, icao text);
CREATE TEMP TABLE stg_routes (
    havayolu text, havayolu_id text, kalkis text, kalkis_id text,
    varis text, varis_id text, codeshare text, duraklama text, ekipman text
);

\copy stg_airports FROM 'airports.dat' WITH (FORMAT csv, NULL '\N', ENCODING 'UTF8')
\copy stg_airlines FROM 'airlines.dat' WITH (FORMAT csv, NULL '\N', ENCODING 'UTF8')
\copy stg_planes   FROM 'planes.dat'   WITH (FORMAT csv, NULL '\N', ENCODING 'UTF8')
\copy stg_routes   FROM 'routes.dat'   WITH (FORMAT csv, NULL '\N', ENCODING 'UTF8')

-- 2) havalimani: OpenFlights kimliği korunur (rotalar bu kimliği kullanır)
INSERT INTO havalimani (havalimani_id, icao_kodu, iata_kodu, ad, sehir, ulke, enlem, boylam)
SELECT id::int, icao,
       CASE WHEN iata ~ '^[A-Z0-9]{3}$' AND rn_iata = 1 THEN iata END,
       ad, sehir, ulke, enlem::numeric, boylam::numeric
FROM (
    SELECT a.*,
           row_number() OVER (PARTITION BY icao ORDER BY id::int) AS rn_icao,
           row_number() OVER (PARTITION BY iata ORDER BY id::int) AS rn_iata
    FROM stg_airports a
    WHERE tip = 'airport' AND icao ~ '^[A-Z0-9]{4}$'
) t
WHERE rn_icao = 1;

-- 3) havayolu
INSERT INTO havayolu (havayolu_id, icao_kodu, iata_kodu, ad, ulke)
SELECT id::int,
       CASE WHEN icao ~ '^[A-Z0-9]{3}$' AND rn_icao = 1 THEN icao END,
       CASE WHEN iata ~ '^[A-Z0-9]{2}$' THEN iata END,
       ad, ulke
FROM (
    SELECT a.*, row_number() OVER (PARTITION BY icao ORDER BY (aktif = 'Y') DESC, id::int) AS rn_icao
    FROM stg_airlines a
    WHERE id::int > 0 AND ad IS NOT NULL
) t;

-- 4) ucak_tipi
-- OpenFlights'ta gövde sınıfı ve yerde kalış süresi YOKTUR. Gövde sınıfı aşağıdaki
-- bilinen geniş gövde tip kodlarına göre atanır (diğerleri dar gövde/turboprop = 1).
-- min_yerde_kalis_dk bir PLANLAMA PARAMETRESİDİR (kayıtlı veri değil): dar gövde 45, geniş gövde 90.
INSERT INTO ucak_tipi (icao_tipi, model, govde_sinifi, kapasite, min_yerde_kalis_dk)
SELECT icao, ad,
       CASE WHEN icao IN ('A306','A30B','A310','A332','A333','A337','A338','A339','A342','A343',
                          'A345','A346','A359','A35K','A388','A3ST','A124','A225',
                          'B741','B742','B743','B744','B748','B74D','B74R','B74S',
                          'B762','B763','B764','B772','B773','B77L','B77W','B788','B789','B78X',
                          'MD11','DC10','L101','IL86','IL96')
            THEN 2 ELSE 1 END AS govde_sinifi,
       NULL,
       CASE WHEN icao IN ('A306','A30B','A310','A332','A333','A337','A338','A339','A342','A343',
                          'A345','A346','A359','A35K','A388','A3ST','A124','A225',
                          'B741','B742','B743','B744','B748','B74D','B74R','B74S',
                          'B762','B763','B764','B772','B773','B77L','B77W','B788','B789','B78X',
                          'MD11','DC10','L101','IL86','IL96')
            THEN 90 ELSE 45 END
FROM (
    SELECT p.*, row_number() OVER (PARTITION BY icao ORDER BY ad) AS rn
    FROM stg_planes p
    WHERE icao ~ '^[A-Z0-9]{4}$'
) t
WHERE rn = 1;

-- 5) rota: yalnızca iki ucu ve havayolu tablomuzda bulunan, uçları farklı satırlar
INSERT INTO rota (havayolu_id, kalkis_havalimani_id, varis_havalimani_id)
SELECT DISTINCT r.havayolu_id::int, r.kalkis_id::int, r.varis_id::int
FROM stg_routes r
JOIN havayolu  h  ON h.havayolu_id     = r.havayolu_id::int
JOIN havalimani k ON k.havalimani_id   = r.kalkis_id ::int
JOIN havalimani v ON v.havalimani_id   = r.varis_id  ::int
WHERE r.havayolu_id  ~ '^[0-9]+$'
  AND r.kalkis_id    ~ '^[0-9]+$'
  AND r.varis_id     ~ '^[0-9]+$'
  AND r.kalkis_id <> r.varis_id;

-- 6) Seri sayaçlarını yüklenen en büyük kimliğe taşı
SELECT setval(pg_get_serial_sequence('havalimani', 'havalimani_id'), (SELECT max(havalimani_id) FROM havalimani));
SELECT setval(pg_get_serial_sequence('havayolu',   'havayolu_id'),   (SELECT max(havayolu_id)   FROM havayolu));

COMMIT;

-- 7) Özet
SELECT 'havalimani' AS tablo, count(*) FROM havalimani
UNION ALL SELECT 'havayolu',  count(*) FROM havayolu
UNION ALL SELECT 'ucak_tipi', count(*) FROM ucak_tipi
UNION ALL SELECT 'rota',      count(*) FROM rota;
