#!/usr/bin/env python3
"""
OpenSky Network'ten Kayseri Erkilet (LTAU) gelen ve giden ucuslarini gun gun indirir.

Kullanim (komut istemi / terminal):
    python opensky_cek.py                      # son 3 gunu indirir (ilk deneme icin)
    python opensky_cek.py --gun-sayisi 30      # son 30 gunu indirir
    python opensky_cek.py --son-gun 2026-12-10 --gun-sayisi 14

Kimlik bilgileri (uc yontem):
    1) Indirdiginiz kimlik dosyasi:  python opensky_cek.py --kimlik-dosyasi credentials.json
    2) Calisirken sorulur (client_id ve client_secret'i yapistirirsiniz).
    3) Ortam degiskenleri: OPENSKY_CLIENT_ID, OPENSKY_CLIENT_SECRET
    Kimlik dosyasini ve secret'i ASLA GitHub'a yuklemeyin, kimseyle paylasmayin.

Notlar:
    - OpenSky ucus verisini gece toplu isler: en gec DUNUN verisi alinabilir.
    - Her gun/yon icin ayri bir dosya kaydedilir (ham_ucus/ klasorune).
      Betik yarida kesilirse ayni komutu tekrar calistirin; indirilenler atlanir.
    - Veri: OpenSky Network (https://opensky-network.org), ticari olmayan arastirma/egitim kullanimi.
"""
import argparse
import datetime as dt
import getpass
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

TOKEN_URL = ("https://auth.opensky-network.org/auth/realms/opensky-network/"
             "protocol/openid-connect/token")
API_URL = "https://opensky-network.org/api/flights/{tip}"
HAVALIMANI = "LTAU"
CIKTI_KLASORU = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ham_ucus")
TOKEN_OMRU_SN = 25 * 60  # belge: token 30 dk gecerli; erken yeniliyoruz


def http(url, data=None, token=None):
    """(durum_kodu, govde_bayt, basliklar) dondurur. HTTP hatalarinda da dondurur."""
    istek = urllib.request.Request(url, data=data)
    if token:
        istek.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(istek, timeout=60) as yanit:
            return yanit.status, yanit.read(), yanit.headers
    except urllib.error.HTTPError as hata:
        return hata.code, hata.read(), hata.headers


def token_al(client_id, client_secret):
    veri = urllib.parse.urlencode({
        "grant_type": "client_credentials",
        "client_id": client_id,
        "client_secret": client_secret,
    }).encode()
    durum, govde, _ = http(TOKEN_URL, data=veri)
    if durum != 200:
        raise RuntimeError("Giris basarisiz (HTTP %s). Sunucu yaniti: %s\n"
                           "client_id / client_secret dogru mu? (Secret'i yenilediyseniz en yeni dosyayi kullanin.)"
                           % (durum, govde[:300].decode("utf-8", "replace")))
    return json.loads(govde)["access_token"]


def gun_baslangici(gun):
    """Gunun UTC 00:00 zamanini Unix saniyesi olarak dondurur."""
    return int(dt.datetime(gun.year, gun.month, gun.day, tzinfo=dt.timezone.utc).timestamp())


class KrediBitti(Exception):
    pass


def gunu_indir(tip, gun, token):
    """Bir gunluk (tek UTC gun) ucuslari ceker. 404 = o gun ucus yok -> bos liste."""
    bas = gun_baslangici(gun)
    bit = bas + 86399
    sorgu = urllib.parse.urlencode({"airport": HAVALIMANI, "begin": bas, "end": bit})
    durum, govde, basliklar = http(API_URL.format(tip=tip) + "?" + sorgu, token=token)
    if durum == 200:
        return json.loads(govde)
    if durum == 404:
        return []
    if durum == 401:
        raise PermissionError("token suresi doldu")
    if durum == 429:
        bekle = basliklar.get("X-Rate-Limit-Retry-After-Seconds", "?")
        raise KrediBitti(bekle)
    raise RuntimeError("Beklenmeyen yanit: HTTP %s - %s" % (durum, govde[:200]))


def dosya_yolu(tip, gun):
    return os.path.join(CIKTI_KLASORU, "%s_%s.json" % (tip, gun.isoformat()))


def kaydet(yol, kayitlar):
    gecici = yol + ".tmp"
    with open(gecici, "w", encoding="utf-8") as f:
        json.dump(kayitlar, f, ensure_ascii=False)
    os.replace(gecici, yol)


def temizle(deger):
    return deger.strip().strip('"').strip("'").strip()


def kimlik_oku(dosya=None):
    if dosya:
        with open(dosya, encoding="utf-8-sig") as f:
            veri = json.load(f)
        cid = veri.get("clientId") or veri.get("client_id")
        secret = veri.get("clientSecret") or veri.get("client_secret")
        if not cid or not secret:
            raise RuntimeError("Dosyada clientId / clientSecret bulunamadi: %s" % dosya)
        cid, secret = temizle(cid), temizle(secret)
    else:
        cid = temizle(os.environ.get("OPENSKY_CLIENT_ID") or input("client_id: "))
        secret = temizle(os.environ.get("OPENSKY_CLIENT_SECRET")
                         or getpass.getpass("client_secret (yazarken gorunmez): "))
    # Degerleri degil, yalnizca uzunluklarini gosteriyoruz (yapistirma hatasini anlamak icin)
    print("client_id uzunlugu: %d, client_secret uzunlugu: %d" % (len(cid), len(secret)))
    return cid, secret


def main(argv=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(errors="replace")
    ap = argparse.ArgumentParser(description="OpenSky: LTAU gelen/giden ucuslari indir")
    ap.add_argument("--gun-sayisi", type=int, default=3, help="kac gun geriye gidilecek (varsayilan 3)")
    ap.add_argument("--kimlik-dosyasi", help="OpenSky'dan indirdiginiz kimlik (json) dosyasi")
    ap.add_argument("--son-gun", type=dt.date.fromisoformat,
                    help="en son indirilecek gun, YYYY-AA-GG (varsayilan: dun, UTC)")
    args = ap.parse_args(argv)

    son_gun = args.son_gun or (dt.datetime.now(dt.timezone.utc).date() - dt.timedelta(days=1))
    os.makedirs(CIKTI_KLASORU, exist_ok=True)

    cid, secret = kimlik_oku(args.kimlik_dosyasi)
    token = token_al(cid, secret)
    token_zamani = time.time()
    print("Giris basarili.")

    indirilen = atlanan = 0
    try:
        for i in range(args.gun_sayisi):
            gun = son_gun - dt.timedelta(days=i)
            for tip in ("arrival", "departure"):
                yol = dosya_yolu(tip, gun)
                if os.path.exists(yol):
                    atlanan += 1
                    continue
                if time.time() - token_zamani > TOKEN_OMRU_SN:
                    token = token_al(cid, secret)
                    token_zamani = time.time()
                try:
                    kayitlar = gunu_indir(tip, gun, token)
                except PermissionError:
                    token = token_al(cid, secret)
                    token_zamani = time.time()
                    kayitlar = gunu_indir(tip, gun, token)
                kaydet(yol, kayitlar)
                indirilen += 1
                print("%s %s: %d kayit" % (gun, tip, len(kayitlar)))
                time.sleep(1)
    except KrediBitti as e:
        print("\nGunluk kredi bitti. %s saniye sonra tekrar denenebilir; "
              "yarin ayni komutu calistirirsaniz kaldigi yerden devam eder." % e)
    print("\nBitti. Indirilen dosya: %d, onceden var olan (atlanan): %d" % (indirilen, atlanan))
    print("Dosyalar: %s" % CIKTI_KLASORU)
    return 0


if __name__ == "__main__":
    sys.exit(main())
