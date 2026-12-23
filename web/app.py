"""Akilli Slot ve Kapi Tahsis Sistemi - web arayuzu (Flask + PostgreSQL).

Kurulum (bir kez):   pip install flask pg8000
(pg8000 tamamen Python ile yazilmistir, DLL icermez; Windows Akilli Uygulama
Denetimi tarafindan engellenmez.)
Calistirma:          python app.py
Tarayicida:          http://127.0.0.1:5000

Veritabani sifresi calisirken sorulur (dosyaya yazilmaz). Istersen PGPASSWORD
ortam degiskeniyle de verebilirsin. Diger ayarlar: PGHOST, PGPORT, PGUSER, PGDATABASE.
"""
import datetime as dt
import getpass
import os

import pg8000.dbapi as pg
from flask import Flask, flash, redirect, render_template, request, url_for

HAVALIMANI = "LTAU"
TR_SAATI = dt.timezone(dt.timedelta(hours=3))   # Turkiye 2016'dan beri yil boyu UTC+3

# PostgreSQL hata kodlari (SQLSTATE)
CAKISMA_KODU = "23P01"   # exclusion_violation  -> kapi_cakisma_yok kisiti
CHECK_KODU = "23514"     # check_violation      -> bitis > baslangic
TETIK_KODU = "P0001"     # raise_exception      -> govde_uyumu_kontrol() tetikleyicisi
pg.paramstyle = "pyformat"   # %s ve %(ad)s yer tutuculari

app = Flask(__name__)
app.secret_key = os.urandom(16)

DB = {
    "host": os.environ.get("PGHOST", "localhost"),
    "port": int(os.environ.get("PGPORT", "5432")),
    "user": os.environ.get("PGUSER", "postgres"),
    "database": os.environ.get("PGDATABASE", "aodb"),
    "password": os.environ.get("PGPASSWORD"),
}


def baglan():
    con = pg.connect(**DB)
    cur = con.cursor()
    cur.execute("SET TIME ZONE 'Europe/Istanbul'")
    con.commit()
    return con


def _yerel(d):
    """Zaman damgalarini Turkiye saatine cevirir."""
    if isinstance(d, dt.datetime) and d.tzinfo is not None:
        return d.astimezone(TR_SAATI)
    return d


def sorgu(sql, params=None):
    """SELECT calistirir, satirlari sozluk listesi olarak dondurur."""
    con = baglan()
    try:
        cur = con.cursor()
        cur.execute(sql, params if params is not None else ())
        adlar = [c[0] for c in cur.description]
        return [{a: _yerel(v) for a, v in zip(adlar, satir)} for satir in cur.fetchall()]
    finally:
        con.close()


def hata_kodu(e):
    bilgi = e.args[0] if e.args and isinstance(e.args[0], dict) else {}
    return bilgi.get("C"), bilgi.get("M", str(e))


# Erkilet'e gelen/giden tum ucuslar, yon, karsi havalimani ve atanan kapi ile.
UCUS_SQL = """
SELECT u.ucus_id, u.ucus_no, hy.ad AS havayolu,
       (r.varis_havalimani_id = e.havalimani_id) AS inis,
       karsi.icao_kodu AS karsi_icao, karsi.sehir AS karsi_sehir,
       CASE WHEN r.varis_havalimani_id = e.havalimani_id
            THEN u.planlanan_varis ELSE u.planlanan_kalkis END AS saat,
       a.kuyruk_no, t.icao_tipi, t.govde_sinifi,
       k.kapi_kodu, kt.tahsis_id, kt.baslangic, kt.bitis, kt.tahsis_turu
FROM ucus u
JOIN rota r       ON r.rota_id = u.rota_id
JOIN havayolu hy  ON hy.havayolu_id = r.havayolu_id
JOIN havalimani e ON e.icao_kodu = %(hv)s
                 AND e.havalimani_id IN (r.kalkis_havalimani_id, r.varis_havalimani_id)
JOIN havalimani karsi ON karsi.havalimani_id =
     CASE WHEN r.varis_havalimani_id = e.havalimani_id
          THEN r.kalkis_havalimani_id ELSE r.varis_havalimani_id END
LEFT JOIN ucak a          ON a.ucak_id = u.ucak_id
LEFT JOIN ucak_tipi t     ON t.ucak_tipi_id = a.ucak_tipi_id
LEFT JOIN kapi_tahsisi kt ON kt.ucus_id = u.ucus_id
LEFT JOIN kapi k          ON k.kapi_id = kt.kapi_id
"""

KAPI_SQL = """
SELECT k.kapi_id, k.kapi_kodu, k.kapi_tipi, k.en_buyuk_govde_sinifi AS sinif,
       te.ad AS terminal, te.terminal_id
FROM kapi k
JOIN terminal te  ON te.terminal_id = k.terminal_id
JOIN havalimani h ON h.havalimani_id = te.havalimani_id AND h.icao_kodu = %(hv)s
"""
KAPI_SIRA = " ORDER BY te.terminal_id, substring(k.kapi_kodu FROM '^[0-9]+')::int, k.kapi_kodu"

# Havayolu renkleri: sabit sirali kategorik palet (dataviz varsayilan paleti).
# Renk havayoluna baglidir (toplam ucus sayisina gore sabit sira), filtreyle degismez.
PALET = [("#257de0", "#fff"), ("#f47230", "#191919"), ("#00b894", "#191919"),
         ("#6a4ce2", "#fff"), ("#ee7fac", "#191919"), ("#008a17", "#fff"), ("#ec4647", "#fff")]
DIGER = ("#8a96a3", "#fff")


def havayolu_renkleri():
    sirali = sorgu("""SELECT hy.ad, count(*) AS n FROM ucus u
                      JOIN rota r USING (rota_id) JOIN havayolu hy USING (havayolu_id)
                      GROUP BY hy.ad ORDER BY n DESC, hy.ad""")
    renk = {}
    for i, s in enumerate(sirali):
        renk[s["ad"]] = PALET[i] if i < len(PALET) else DIGER
    return renk


@app.route("/")
def panel():
    p = {"hv": HAVALIMANI}
    ozet = sorgu("""
        SELECT count(*) AS ucus,
               count(DISTINCT kuyruk_no) AS ucak,
               count(DISTINCT havayolu) AS havayolu,
               count(DISTINCT karsi_icao) AS karsi,
               count(tahsis_id) AS tahsisli,
               count(*) FILTER (WHERE inis) AS inis,
               count(*) FILTER (WHERE NOT inis) AS kalkis,
               min(saat)::date AS ilk, max(saat)::date AS son
        FROM (""" + UCUS_SQL + ") x", p)[0]
    gunluk = sorgu("""
        WITH g AS (SELECT saat::date AS gun, count(*) AS n FROM (""" + UCUS_SQL + """) x GROUP BY 1)
        SELECT d::date AS gun, COALESCE(g.n, 0) AS n
        FROM generate_series((SELECT min(gun) FROM g), (SELECT max(gun) FROM g), interval '1 day') d
        LEFT JOIN g ON g.gun = d::date ORDER BY 1""", p)
    havayollari = sorgu("SELECT havayolu, count(*) AS n FROM (" + UCUS_SQL +
                        ") x GROUP BY 1 ORDER BY 2 DESC, 1", p)
    rotalar = sorgu("""SELECT karsi_icao, karsi_sehir, count(*) AS n FROM (""" + UCUS_SQL +
                    """) x GROUP BY 1, 2 ORDER BY 3 DESC, 1 LIMIT 6""", p)
    kapilar = sorgu("""
        SELECT x.kapi_kodu, x.kapi_tipi, count(kt.tahsis_id) AS n,
               COALESCE(round(sum(extract(epoch FROM kt.bitis - kt.baslangic)) / 60), 0) AS dk
        FROM (""" + KAPI_SQL + """) x LEFT JOIN kapi_tahsisi kt ON kt.kapi_id = x.kapi_id
        GROUP BY x.terminal_id, x.kapi_id, x.kapi_kodu, x.kapi_tipi
        ORDER BY x.terminal_id, substring(x.kapi_kodu FROM '^[0-9]+')::int, x.kapi_kodu""", p)
    son = sorgu("SELECT * FROM (" + UCUS_SQL + ") x ORDER BY saat DESC LIMIT 6", p)
    yogun_gun = max(gunluk, key=lambda g: g["n"]) if gunluk else None
    return render_template("panel.html", ozet=ozet, gunluk=gunluk, havayollari=havayollari,
                           rotalar=rotalar, kapilar=kapilar, son=son, yogun_gun=yogun_gun,
                           renk=havayolu_renkleri())


@app.route("/cizelge")
def cizelge():
    p = {"hv": HAVALIMANI}
    gunler = sorgu("""SELECT kt.baslangic::date AS gun, count(*) AS n FROM kapi_tahsisi kt
                      GROUP BY 1 ORDER BY 1""")
    gun = request.args.get("gun")
    if not gun and gunler:
        gun = max(gunler, key=lambda g: (g["n"], g["gun"]))["gun"].isoformat()
    kapilar = sorgu(KAPI_SQL + KAPI_SIRA, p)
    cubuklar, bas_saat, bit_saat = [], 0, 24
    if gun:
        p["gun"] = gun
        cubuklar = sorgu("""
            SELECT kt.kapi_id, kt.baslangic, kt.bitis, kt.tahsis_turu, x.*
            FROM kapi_tahsisi kt JOIN (""" + UCUS_SQL + """) x ON x.ucus_id = kt.ucus_id
            WHERE kt.baslangic < (%(gun)s::date + 1) AND kt.bitis > %(gun)s::date
            ORDER BY kt.baslangic""", p)
        if cubuklar:
            bas_saat = max(0, min(c["baslangic"].hour for c in cubuklar) - 1)
            bit_saat = min(24, max(c["bitis"].hour + (1 if c["bitis"].minute else 0)
                                   for c in cubuklar) + 1)
            if bit_saat - bas_saat < 8:
                bit_saat = min(24, bas_saat + 8)
                bas_saat = max(0, bit_saat - 8)
    gun_d = dt.date.fromisoformat(gun) if gun else None
    gun_bas = dt.datetime.combine(gun_d, dt.time(bas_saat), TR_SAATI) if gun_d else None
    aralik = (bit_saat - bas_saat) * 60
    for c in cubuklar:
        b = max(0, (c["baslangic"] - gun_bas).total_seconds() / 60)
        e = min(aralik, (c["bitis"] - gun_bas).total_seconds() / 60)
        c["sol"] = round(b / aralik * 100, 3)
        c["gen"] = round(max(e - b, 1) / aralik * 100, 3)
    satirlar = {}
    for c in cubuklar:
        satirlar.setdefault(c["kapi_id"], []).append(c)
    gun_list = [g["gun"].isoformat() for g in gunler]
    i = gun_list.index(gun) if gun in gun_list else -1
    onceki = gun_list[i - 1] if i > 0 else None
    sonraki = gun_list[i + 1] if 0 <= i < len(gun_list) - 1 else None
    renk = havayolu_renkleri()
    gorunen = sorted({c["havayolu"] for c in cubuklar}, key=lambda h: list(renk).index(h))
    return render_template("cizelge.html", gun=gun, gunler=gunler, kapilar=kapilar,
                           satirlar=satirlar, saatler=list(range(bas_saat, bit_saat + 1)),
                           bas_saat=bas_saat, bit_saat=bit_saat, adet=len(cubuklar),
                           onceki=onceki, sonraki=sonraki, renk=renk, gorunen=gorunen)


@app.route("/ucuslar")
def ucuslar():
    gun = request.args.get("gun", "")
    yon = request.args.get("yon", "")
    sql = "SELECT * FROM (" + UCUS_SQL + ") x WHERE true"
    p = {"hv": HAVALIMANI}
    if gun:
        sql += " AND saat::date = %(gun)s"
        p["gun"] = gun
    if yon in ("inis", "kalkis"):
        sql += " AND inis = %(inis)s"
        p["inis"] = (yon == "inis")
    sql += " ORDER BY saat DESC"
    satirlar = sorgu(sql, p)
    ozet = sorgu("""SELECT count(*) AS ucus,
                           count(kt.tahsis_id) AS tahsisli,
                           min(least(u.planlanan_kalkis, u.planlanan_varis))::date AS ilk,
                           max(greatest(u.planlanan_kalkis, u.planlanan_varis))::date AS son
                    FROM ucus u LEFT JOIN kapi_tahsisi kt USING (ucus_id)""")[0]
    return render_template("ucuslar.html", satirlar=satirlar, gun=gun, yon=yon, ozet=ozet,
                           renk=havayolu_renkleri())


@app.route("/kapilar")
def kapilar():
    kullanim = sorgu("""
        SELECT x.terminal, x.kapi_kodu, x.kapi_tipi, x.sinif,
               count(kt.tahsis_id) AS tahsis_sayisi,
               COALESCE(round(sum(extract(epoch FROM kt.bitis - kt.baslangic)) / 60), 0) AS dolu_dk
        FROM (""" + KAPI_SQL + """) x
        LEFT JOIN kapi_tahsisi kt ON kt.kapi_id = x.kapi_id
        GROUP BY x.terminal_id, x.terminal, x.kapi_id, x.kapi_kodu, x.kapi_tipi, x.sinif
        ORDER BY x.terminal_id, substring(x.kapi_kodu FROM '^[0-9]+')::int, x.kapi_kodu""",
                      {"hv": HAVALIMANI})

    bas = request.args.get("bas", "")
    bit = request.args.get("bit", "")
    sinif = request.args.get("sinif", "1")
    bos = dolu = None
    if bas and bit:
        p = {"hv": HAVALIMANI, "bas": bas, "bit": bit, "sinif": int(sinif)}
        try:
            bos = sorgu("SELECT * FROM (" + KAPI_SQL + """) x
                WHERE sinif >= %(sinif)s AND NOT EXISTS (
                    SELECT 1 FROM kapi_tahsisi kt WHERE kt.kapi_id = x.kapi_id
                      AND tstzrange(kt.baslangic, kt.bitis) && tstzrange(%(bas)s::timestamptz, %(bit)s::timestamptz))
                ORDER BY terminal_id, substring(kapi_kodu FROM '^[0-9]+')::int, kapi_kodu""", p)
            dolu = sorgu("""
                SELECT k.kapi_kodu, u.ucus_no, kt.baslangic, kt.bitis
                FROM kapi_tahsisi kt JOIN kapi k USING (kapi_id) JOIN ucus u USING (ucus_id)
                WHERE tstzrange(kt.baslangic, kt.bitis) && tstzrange(%(bas)s::timestamptz, %(bit)s::timestamptz)
                ORDER BY kt.baslangic""", p)
        except pg.Error as e:
            flash("Arama yapilamadi: " + hata_kodu(e)[1], "hata")
    return render_template("kapilar.html", kullanim=kullanim, bos=bos, dolu=dolu,
                           bas=bas, bit=bit, sinif=sinif)


@app.route("/tahsis", methods=["GET"])
def tahsis():
    ucus_id = request.args.get("ucus_id", type=int)
    secili = None
    if ucus_id:
        r = sorgu("SELECT * FROM (" + UCUS_SQL + ") x WHERE ucus_id = %(id)s",
                  {"hv": HAVALIMANI, "id": ucus_id})
        secili = r[0] if r else None
    ucus_listesi = sorgu("SELECT * FROM (" + UCUS_SQL + ") x ORDER BY saat DESC", {"hv": HAVALIMANI})
    kapi_listesi = sorgu(KAPI_SQL + KAPI_SIRA, {"hv": HAVALIMANI})
    son = sorgu("""
        SELECT kt.tahsis_id, u.ucus_no, k.kapi_kodu, kt.baslangic, kt.bitis, kt.tahsis_turu,
               COALESCE(ku.ad, '-') AS olusturan
        FROM kapi_tahsisi kt JOIN ucus u USING (ucus_id) JOIN kapi k USING (kapi_id)
        LEFT JOIN kullanici ku ON ku.kullanici_id = kt.olusturan_id
        ORDER BY kt.tahsis_id DESC LIMIT 15""")
    return render_template("tahsis.html", secili=secili, ucus_listesi=ucus_listesi,
                           kapi_listesi=kapi_listesi, son=son)


@app.route("/tahsis/otomatik", methods=["POST"])
def otomatik():
    con = baglan()
    try:
        cur = con.cursor()
        cur.execute("SELECT * FROM otomatik_tahsis(%s)", (HAVALIMANI,))
        ok, yok = cur.fetchone()
        con.commit()
        flash(f"Otomatik tahsis tamamlandi: {ok} ucus tahsis edildi, {yok} ucus icin bos kapi bulunamadi.", "tamam")
    except pg.Error as e:
        con.rollback()
        flash("Otomatik tahsis basarisiz: " + hata_kodu(e)[1], "hata")
    finally:
        con.close()
    return redirect(url_for("tahsis"))


@app.route("/tahsis/manuel", methods=["POST"])
def manuel():
    f = request.form
    ucus_id, kapi_id = f.get("ucus_id", type=int), f.get("kapi_id", type=int)
    bas, bit = f.get("bas"), f.get("bit")
    con = baglan()
    try:
        cur = con.cursor()
        cur.execute("SELECT kullanici_id FROM kullanici WHERE rol = 'yonetici' ORDER BY kullanici_id LIMIT 1")
        r = cur.fetchone()
        yon = r[0] if r else None
        cur.execute("SELECT tahsis_id FROM kapi_tahsisi WHERE ucus_id = %s", (ucus_id,))
        var = cur.fetchone()
        if var:
            cur.execute("""UPDATE kapi_tahsisi
                           SET kapi_id = %s, baslangic = %s::timestamptz, bitis = %s::timestamptz,
                               tahsis_turu = 'manuel', olusturan_id = %s
                           WHERE tahsis_id = %s""", (kapi_id, bas, bit, yon, var[0]))
        else:
            cur.execute("""INSERT INTO kapi_tahsisi (ucus_id, kapi_id, baslangic, bitis, tahsis_turu, olusturan_id)
                           VALUES (%s, %s, %s::timestamptz, %s::timestamptz, 'manuel', %s)""",
                        (ucus_id, kapi_id, bas, bit, yon))
        con.commit()
        flash("Tahsis kaydedildi.", "tamam")
        return redirect(url_for("tahsis"))
    except pg.Error as e:
        con.rollback()
        kod, mesaj = hata_kodu(e)
    finally:
        con.close()

    if kod == CAKISMA_KODU:
        # Veritabanindaki EXCLUDE kisiti (kapi_cakisma_yok) reddetti: cakisan kaydi bulup gosterelim.
        cakisan = sorgu("""SELECT u.ucus_no, kt.baslangic, kt.bitis FROM kapi_tahsisi kt JOIN ucus u USING (ucus_id)
                           WHERE kt.kapi_id = %s AND kt.ucus_id <> %s
                             AND tstzrange(kt.baslangic, kt.bitis) && tstzrange(%s::timestamptz, %s::timestamptz)""",
                        (kapi_id, ucus_id, bas, bit))
        ayrinti = ", ".join(f"{c['ucus_no']} ({c['baslangic']:%d.%m %H:%M}-{c['bitis']:%H:%M})" for c in cakisan)
        flash("CAKISMA: Bu kapi secilen saatlerde dolu. Veritabani kaydi reddetti (kapi_cakisma_yok kisiti). "
              "Cakisan tahsis: " + ayrinti, "hata")
    elif kod == CHECK_KODU:
        flash("Hata: bitis zamani baslangictan sonra olmali.", "hata")
    elif kod == TETIK_KODU:
        # govde_uyumu_kontrol() tetikleyicisinin mesaji
        flash("GOVDE UYUMSUZLUGU: " + mesaj, "hata")
    else:
        flash("Kaydedilemedi: " + mesaj, "hata")
    return redirect(url_for("tahsis", ucus_id=ucus_id))


@app.template_filter("saat")
def saat_bicimi(d):
    return d.strftime("%d.%m.%Y %H:%M") if d else ""


@app.template_filter("girdi")
def girdi_bicimi(d):
    return d.strftime("%Y-%m-%dT%H:%M") if d else ""


if __name__ == "__main__":
    if not DB["password"]:
        DB["password"] = getpass.getpass("PostgreSQL sifresi (yazarken gorunmez): ")
    try:
        baglan().close()
    except Exception as e:
        kod, mesaj = hata_kodu(e) if isinstance(e, pg.Error) else (None, str(e))
        if kod == "28P01":
            raise SystemExit("Sifre yanlis. PostgreSQL kurulumunda belirlediginiz sifreyi girin.")
        raise SystemExit("Veritabanina baglanilamadi: " + mesaj +
                         "\nPostgreSQL calisiyor mu ve 'aodb' veritabani var mi?")
    print("Baglanti basarili. Tarayicida acin: http://127.0.0.1:5000  (durdurmak icin Ctrl+C)")
    app.run(host="127.0.0.1", port=5000, debug=False)
