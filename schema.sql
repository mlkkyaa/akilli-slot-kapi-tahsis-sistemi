-- Akıllı Slot ve Kapı Tahsis Yönetim Sistemi
-- PostgreSQL 13+ için şema
-- Çalıştırma: psql -d aodb -f schema.sql

CREATE EXTENSION IF NOT EXISTS btree_gist;

DROP TABLE IF EXISTS kapi_tahsisi, slot, ucus, rota, ucak, ucak_tipi, havayolu,
                     kapi, terminal, havalimani, kullanici CASCADE;

CREATE TABLE havalimani (
    havalimani_id SERIAL PRIMARY KEY,
    icao_kodu     VARCHAR(4)  NOT NULL UNIQUE,
    iata_kodu     VARCHAR(3)  UNIQUE,
    ad            VARCHAR(150) NOT NULL,
    sehir         VARCHAR(100),
    ulke          VARCHAR(100) NOT NULL,
    enlem         NUMERIC(9,6) CHECK (enlem BETWEEN -90 AND 90),
    boylam        NUMERIC(9,6) CHECK (boylam BETWEEN -180 AND 180)
);

CREATE TABLE terminal (
    terminal_id   SERIAL PRIMARY KEY,
    havalimani_id INT NOT NULL REFERENCES havalimani(havalimani_id) ON DELETE CASCADE,
    ad            VARCHAR(100) NOT NULL,
    hat_turu      VARCHAR(10) NOT NULL CHECK (hat_turu IN ('ic', 'dis', 'karma')),
    UNIQUE (havalimani_id, ad)
);

CREATE TABLE kapi (
    kapi_id               SERIAL PRIMARY KEY,
    terminal_id           INT NOT NULL REFERENCES terminal(terminal_id) ON DELETE CASCADE,
    kapi_kodu             VARCHAR(10) NOT NULL,
    kapi_tipi             VARCHAR(20) NOT NULL CHECK (kapi_tipi IN ('kapi', 'uzak_park')),
    en_buyuk_govde_sinifi SMALLINT NOT NULL CHECK (en_buyuk_govde_sinifi IN (1, 2)),
    kaynak                VARCHAR(200),
    UNIQUE (terminal_id, kapi_kodu)
);

CREATE TABLE havayolu (
    havayolu_id SERIAL PRIMARY KEY,
    icao_kodu   VARCHAR(3) UNIQUE,
    iata_kodu   VARCHAR(2),
    ad          VARCHAR(150) NOT NULL,
    ulke        VARCHAR(100)
);

CREATE TABLE ucak_tipi (
    ucak_tipi_id       SERIAL PRIMARY KEY,
    icao_tipi          VARCHAR(4) NOT NULL UNIQUE,
    model              VARCHAR(100) NOT NULL,
    govde_sinifi       SMALLINT NOT NULL CHECK (govde_sinifi IN (1, 2)),
    kapasite           INT CHECK (kapasite > 0),
    min_yerde_kalis_dk INT NOT NULL CHECK (min_yerde_kalis_dk > 0)
);

CREATE TABLE ucak (
    ucak_id      SERIAL PRIMARY KEY,
    kuyruk_no    VARCHAR(10) NOT NULL UNIQUE,
    ucak_tipi_id INT NOT NULL REFERENCES ucak_tipi(ucak_tipi_id),
    havayolu_id  INT NOT NULL REFERENCES havayolu(havayolu_id)
);

CREATE TABLE rota (
    rota_id              SERIAL PRIMARY KEY,
    havayolu_id          INT NOT NULL REFERENCES havayolu(havayolu_id),
    kalkis_havalimani_id INT NOT NULL REFERENCES havalimani(havalimani_id),
    varis_havalimani_id  INT NOT NULL REFERENCES havalimani(havalimani_id),
    CHECK (kalkis_havalimani_id <> varis_havalimani_id)
);

CREATE TABLE ucus (
    ucus_id          SERIAL PRIMARY KEY,
    ucus_no          VARCHAR(10) NOT NULL,
    rota_id          INT NOT NULL REFERENCES rota(rota_id),
    ucak_id          INT REFERENCES ucak(ucak_id),
    planlanan_kalkis TIMESTAMPTZ NOT NULL,
    planlanan_varis  TIMESTAMPTZ NOT NULL,
    durum            VARCHAR(15) NOT NULL DEFAULT 'planli'
                     CHECK (durum IN ('planli', 'gecikmeli', 'iptal', 'tamamlandi')),
    CHECK (planlanan_varis > planlanan_kalkis)
);

CREATE TABLE slot (
    slot_id       SERIAL PRIMARY KEY,
    ucus_id       INT NOT NULL REFERENCES ucus(ucus_id) ON DELETE CASCADE,
    havalimani_id INT NOT NULL REFERENCES havalimani(havalimani_id),
    baslangic     TIMESTAMPTZ NOT NULL,
    bitis         TIMESTAMPTZ NOT NULL,
    durum         VARCHAR(15) NOT NULL DEFAULT 'talep'
                  CHECK (durum IN ('talep', 'onayli', 'iptal')),
    CHECK (bitis > baslangic)
);

CREATE TABLE kullanici (
    kullanici_id SERIAL PRIMARY KEY,
    ad           VARCHAR(100) NOT NULL,
    eposta       VARCHAR(150) NOT NULL UNIQUE,
    sifre_ozeti  VARCHAR(255) NOT NULL,
    rol          VARCHAR(20) NOT NULL CHECK (rol IN ('yonetici', 'operator', 'izleyici'))
);

CREATE TABLE kapi_tahsisi (
    tahsis_id    SERIAL PRIMARY KEY,
    ucus_id      INT NOT NULL REFERENCES ucus(ucus_id) ON DELETE CASCADE,
    kapi_id      INT NOT NULL REFERENCES kapi(kapi_id),
    baslangic    TIMESTAMPTZ NOT NULL,
    bitis        TIMESTAMPTZ NOT NULL,
    tahsis_turu  VARCHAR(10) NOT NULL CHECK (tahsis_turu IN ('otomatik', 'manuel')),
    olusturan_id INT REFERENCES kullanici(kullanici_id),
    CHECK (bitis > baslangic),
    -- Akıllı kural 1: aynı kapıda zaman aralıkları örtüşemez
    CONSTRAINT kapi_cakisma_yok
        EXCLUDE USING gist (kapi_id WITH =, tstzrange(baslangic, bitis) WITH &&)
);

-- Akıllı kural 2: uçağın gövde sınıfı kapının kaldırabildiğinden büyük olamaz
CREATE OR REPLACE FUNCTION govde_uyumu_kontrol() RETURNS trigger AS $$
DECLARE
    ucak_sinifi SMALLINT;
    kapi_sinifi SMALLINT;
BEGIN
    SELECT t.govde_sinifi INTO ucak_sinifi
    FROM ucus u
    JOIN ucak a ON a.ucak_id = u.ucak_id
    JOIN ucak_tipi t ON t.ucak_tipi_id = a.ucak_tipi_id
    WHERE u.ucus_id = NEW.ucus_id;

    SELECT en_buyuk_govde_sinifi INTO kapi_sinifi FROM kapi WHERE kapi_id = NEW.kapi_id;

    -- Uçağa henüz kuyruk numarası atanmadıysa kontrol atlanır
    IF ucak_sinifi IS NOT NULL AND ucak_sinifi > kapi_sinifi THEN
        RAISE EXCEPTION 'Uçak gövde sınıfı (%) bu kapının sınırını (%) aşıyor', ucak_sinifi, kapi_sinifi;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_govde_uyumu
BEFORE INSERT OR UPDATE ON kapi_tahsisi
FOR EACH ROW EXECUTE FUNCTION govde_uyumu_kontrol();

-- İndeksler (3. hafta konusu: sık sorgular için)
CREATE INDEX idx_ucus_kalkis        ON ucus (planlanan_kalkis);
CREATE INDEX idx_ucus_rota          ON ucus (rota_id);
CREATE INDEX idx_tahsis_kapi_zaman  ON kapi_tahsisi (kapi_id, baslangic);
CREATE INDEX idx_slot_havalimani    ON slot (havalimani_id, baslangic);
CREATE INDEX idx_rota_kalkis_varis  ON rota (kalkis_havalimani_id, varis_havalimani_id);
-- Bir havalimanina GELEN rotalar icin (bilesik indeksin ikinci sutunu tek basina verimli kullanilamaz; bkz. indeks_demo.sql)
CREATE INDEX idx_rota_varis         ON rota (varis_havalimani_id);
