#!/usr/bin/env python3
"""OpenSky ham dosyalarini (ham_ucus/*.json) okuyup veritabanina yuklenecek CSV'yi uretir.

Kullanim (C:\\opensky klasorunde):
    python opensky_yukle.py
Uretilen:  opensky_ucuslar.csv   (sonra psql'de: \\i C:/opensky/opensky_yukle.sql)
Ucak kaydi (kuyruk no, tip) icin acik 'tar1090-db' ucak veritabani kullanilir
(ilk calistirmada GitHub'dan indirilir, aircraft.csv.gz olarak saklanir).
"""
import argparse, csv, glob, gzip, json, os, re, sys, urllib.request
from datetime import datetime, timezone

HAVALIMANI = "LTAU"
DB_URL = "https://raw.githubusercontent.com/wiedehopf/tar1090-db/csv/aircraft.csv.gz"
KLASOR = os.path.dirname(os.path.abspath(__file__))


def ucak_db_yukle(yol):
    if not os.path.exists(yol):
        print("Ucak veritabani indiriliyor (yaklasik 9 MB)...")
        urllib.request.urlretrieve(DB_URL, yol)
    sozluk = {}
    with gzip.open(yol, "rt", encoding="utf-8", newline="") as f:
        for satir in csv.reader(f, delimiter=";"):
            if len(satir) >= 5 and satir[0]:
                sozluk[satir[0].lower()] = (satir[1].strip(), satir[2].strip(), satir[4].strip())
    return sozluk


def iso(ts):
    return datetime.fromtimestamp(int(ts), tz=timezone.utc).strftime("%Y-%m-%d %H:%M:%S+00")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--klasor", default=os.path.join(KLASOR, "ham_ucus"))
    ap.add_argument("--ucak-db", default=os.path.join(KLASOR, "aircraft.csv.gz"))
    ap.add_argument("--cikti", default=os.path.join(KLASOR, "opensky_ucuslar.csv"))
    a = ap.parse_args()

    dosyalar = sorted(glob.glob(os.path.join(a.klasor, "*.json")))
    if not dosyalar:
        sys.exit(f"{a.klasor} icinde .json dosyasi yok.")
    ucak_db = ucak_db_yukle(a.ucak_db)

    toplam = tekrar = havalimani_yok = havayolu_degil = ucak_bilinmiyor = 0
    goruldu, satirlar = set(), []
    for yol in dosyalar:
        with open(yol, encoding="utf-8") as f:
            kayitlar = json.load(f)
        for k in kayitlar:
            toplam += 1
            dep, arr = k.get("estDepartureAirport"), k.get("estArrivalAirport")
            if not dep or not arr or HAVALIMANI not in (dep, arr):
                havalimani_yok += 1
                continue
            anahtar = (k["icao24"], k["firstSeen"], dep, arr)
            if anahtar in goruldu:
                tekrar += 1
                continue
            goruldu.add(anahtar)
            cs = (k.get("callsign") or "").strip().upper()
            if not re.fullmatch(r"[A-Z]{3}[0-9][0-9A-Z]{0,6}", cs):
                havayolu_degil += 1   # ozel/genel havacilik cagri isareti
                continue
            kuyruk, tip, aciklama = ucak_db.get(k["icao24"].lower(), ("", "", ""))
            if not kuyruk:
                ucak_bilinmiyor += 1
            satirlar.append([k["icao24"].lower(), kuyruk, tip, aciklama, cs, cs[:3],
                             dep, arr, int(k["firstSeen"]), int(k["lastSeen"])])

    satirlar.sort(key=lambda r: r[8])
    with open(a.cikti, "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["icao24", "kuyruk_no", "tip_kodu", "tip_adi", "callsign", "havayolu_icao",
                    "kalkis_icao", "varis_icao", "kalkis_ts", "varis_ts"])
        w.writerows(satirlar)

    print(f"Okunan dosya            : {len(dosyalar)}")
    print(f"Okunan kayit            : {toplam}")
    print(f"Havalimani bilgisi eksik: {havalimani_yok}  (kalkis veya varis havalimani bos, rota kurulamaz)")
    print(f"Tekrar eden kayit       : {tekrar}")
    print(f"Havayolu cagri isareti degil: {havayolu_degil}  (ozel/genel havacilik)")
    print(f"Ucak veritabaninda yok  : {ucak_bilinmiyor}  (ucus yine yuklenir, ucak_id bos kalir)")
    print(f"CSV'ye yazilan ucus     : {len(satirlar)}  -> {a.cikti}")


if __name__ == "__main__":
    main()
