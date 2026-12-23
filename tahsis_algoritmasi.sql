-- Akilli kapi tahsis algoritmasi (otomatik_tahsis) + slot kayitlari + yonetici kullanici.
-- Calistir:  \i C:/aodb/tahsis_algoritmasi.sql   (tekrar calistirmak guvenlidir)
--
-- KURALLAR (modelleme kararlari, README'de belgelenir):
--  * Inis ucusu: kapi, planlanan_varis (OpenSky'in son gozlem zamani) ile baslar ve
--    ucak tipinin min_yerde_kalis_dk suresi kadar surer.
--  * Kalkis ucusu: kapi, planlanan_kalkis'tan min_yerde_kalis_dk once baslar, kalkista biter.
--  * Ic hat ucusu (diger havalimani ayni ulkede) ic hat kapisina, dis hat dis hat kapisina gider;
--    Apron (uzak park) her iki tur icin yedektir.
--  * Once yolcu koprulu kapi, doluysa uzak park. Dar govdeli ucak once dar govdeli kapiyi dener,
--    boylece genis govde kapilari bos kalir.
--  * Kapi bulunamazsa ucus tahsis edilmez; sayisi raporlanir (uydurma kayit yazilmaz).
--  * Cakisma ve govde sinifi uyumu veritabani kisitlari tarafindan ayrica zorlanir.
\encoding UTF8

INSERT INTO kullanici (ad, eposta, sifre_ozeti, rol)
VALUES ('Sistem Yoneticisi', 'yonetici@ornek.local',
        encode(sha256(convert_to('degistir-beni', 'UTF8')), 'hex'), 'yonetici')
ON CONFLICT (eposta) DO NOTHING;

CREATE OR REPLACE FUNCTION otomatik_tahsis(p_havalimani TEXT DEFAULT 'LTAU')
RETURNS TABLE (tahsis_edilen INT, tahsis_edilemeyen INT) AS $$
DECLARE
    hv      INT;
    hv_ulke TEXT;
    yon     INT;
    r       RECORD;
    v_kapi  INT;
    v_bas   TIMESTAMPTZ;
    v_bit   TIMESTAMPTZ;
    v_olay  TIMESTAMPTZ;
    ok      INT := 0;
    yok     INT := 0;
BEGIN
    SELECT havalimani_id, ulke INTO hv, hv_ulke FROM havalimani WHERE icao_kodu = p_havalimani;
    IF hv IS NULL THEN
        RAISE EXCEPTION 'Havalimani bulunamadi: %', p_havalimani;
    END IF;
    SELECT kullanici_id INTO yon FROM kullanici WHERE rol = 'yonetici' ORDER BY kullanici_id LIMIT 1;

    FOR r IN
        SELECT u.ucus_id, u.planlanan_kalkis, u.planlanan_varis,
               (ro.varis_havalimani_id = hv) AS inis,
               COALESCE(t.govde_sinifi, 1)       AS sinif,
               COALESCE(t.min_yerde_kalis_dk, 45) AS bekleme,
               CASE WHEN dig.ulke = hv_ulke THEN 'ic' ELSE 'dis' END AS hat
        FROM ucus u
        JOIN rota ro ON ro.rota_id = u.rota_id
        JOIN havalimani dig ON dig.havalimani_id =
             CASE WHEN ro.varis_havalimani_id = hv THEN ro.kalkis_havalimani_id
                  ELSE ro.varis_havalimani_id END
        LEFT JOIN ucak a ON a.ucak_id = u.ucak_id
        LEFT JOIN ucak_tipi t ON t.ucak_tipi_id = a.ucak_tipi_id
        WHERE hv IN (ro.kalkis_havalimani_id, ro.varis_havalimani_id)
          AND NOT EXISTS (SELECT 1 FROM kapi_tahsisi x WHERE x.ucus_id = u.ucus_id)
        ORDER BY CASE WHEN ro.varis_havalimani_id = hv THEN u.planlanan_varis
                      ELSE u.planlanan_kalkis - make_interval(mins => COALESCE(t.min_yerde_kalis_dk, 45))
                 END, u.ucus_id
    LOOP
        IF r.inis THEN
            v_olay := r.planlanan_varis;
            v_bas := v_olay;
            v_bit := v_olay + make_interval(mins => r.bekleme);
        ELSE
            v_olay := r.planlanan_kalkis;
            v_bit := v_olay;
            v_bas := v_olay - make_interval(mins => r.bekleme);
        END IF;

        SELECT k.kapi_id INTO v_kapi
        FROM kapi k JOIN terminal te ON te.terminal_id = k.terminal_id
        WHERE te.havalimani_id = hv
          AND (te.hat_turu = r.hat OR te.hat_turu = 'karma')
          AND k.en_buyuk_govde_sinifi >= r.sinif
          AND NOT EXISTS (SELECT 1 FROM kapi_tahsisi x
                          WHERE x.kapi_id = k.kapi_id
                            AND tstzrange(x.baslangic, x.bitis) && tstzrange(v_bas, v_bit))
        ORDER BY (k.kapi_tipi = 'kapi') DESC, k.en_buyuk_govde_sinifi, k.kapi_id
        LIMIT 1;

        IF v_kapi IS NULL THEN
            yok := yok + 1;
        ELSE
            INSERT INTO kapi_tahsisi (ucus_id, kapi_id, baslangic, bitis, tahsis_turu, olusturan_id)
            VALUES (r.ucus_id, v_kapi, v_bas, v_bit, 'otomatik', yon);
            -- Slot: hareket aninin +-15 dk'lik havalimani islem penceresi (modelleme varsayimi)
            INSERT INTO slot (ucus_id, havalimani_id, baslangic, bitis, durum)
            SELECT r.ucus_id, hv, v_olay - interval '15 minutes', v_olay + interval '15 minutes', 'onayli'
            WHERE NOT EXISTS (SELECT 1 FROM slot s WHERE s.ucus_id = r.ucus_id);
            ok := ok + 1;
        END IF;
        v_kapi := NULL;
    END LOOP;

    RETURN QUERY SELECT ok, yok;
END;
$$ LANGUAGE plpgsql;

SELECT * FROM otomatik_tahsis('LTAU');

-- Rapor: kapi basina tahsis sayisi
SELECT te.ad AS terminal, k.kapi_kodu, k.kapi_tipi, count(kt.tahsis_id) AS tahsis_sayisi
FROM kapi k JOIN terminal te USING (terminal_id)
JOIN havalimani h ON h.havalimani_id = te.havalimani_id AND h.icao_kodu = 'LTAU'
LEFT JOIN kapi_tahsisi kt ON kt.kapi_id = k.kapi_id
GROUP BY te.terminal_id, te.ad, k.kapi_id, k.kapi_kodu, k.kapi_tipi
ORDER BY te.terminal_id, k.kapi_id;
