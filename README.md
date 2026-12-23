# akilli-slot-kapi-tahsis-sistemi

Havalimanı Operasyonel Veritabanı (AODB) - Akıllı Slot ve Kapı Tahsis Yönetim Sistemi

Veri Tabanı Yönetimi I dönem projesi · Kayseri Üniversitesi · 2026-2027 Güz

## Proje özeti

Bir havalimanında gelen ve giden uçuşlara zaman aralığı (slot) ve kapı atayan bir sistem.
Aynı kapıya aynı anda iki uçak atanmasını veritabanı seviyesinde engeller ve uçak tipine
(dar/geniş gövde) uygun kapıyı kontrol eder.

- Ana havalimanı: Kayseri Erkilet (ICAO: LTAU, IATA: ASR)
- Şema tek havalimanına bağlı değildir; `havalimani` tablosu birden çok satır tutabilir.
- Veritabanı: PostgreSQL
- Web arayüzü

## Veri kaynakları

- **OpenFlights** (https://github.com/jpatokal/openflights, ODbL lisanslı): havalimanı, havayolu, uçak tipi ve rota referans verisi. Rota ve uçak tipi dosyaları 2014'ten beri güncellenmemiştir.
- **OpenSky Network** (https://opensky-network.org, REST API): Erkilet'e (LTAU) iniş ve kalkış yapan gerçek uçuşlar, 10 Kasım – 22 Aralık 2026 arası. Ham yanıtlar `ham_ucus/` klasörüne kaydedilir.
- **tar1090-db** (https://github.com/wiedehopf/tar1090-db, açık uçak veritabanı): OpenSky'daki `icao24` kodunun kuyruk numarasına ve uçak tipine çevrilmesi.
- **DHMİ AIP, LTAU AD 2.8**: Erkilet'in stand numaraları (1-9 ve 201A-207). Yolcu köprüsü sayısı (6) kamuya açık kaynaklardan alınmıştır.

### Veri sınırları ve varsayımlar

Kayıtlı veri olmayan, projede belirlenen değerler şunlardır:

- Uçak tiplerinin gövde sınıfı (dar/geniş) bilinen geniş gövde tip kodlarına göre atanmıştır. Kapıda en az kalış süresi dar gövde için 45, geniş gövde için 90 dakika planlama parametresidir.
- Erkilet'in iç kapı kodları kamuya açık değildir. Stand numaraları AIP'den alınmıştır. Hangi standın köprülü olduğu, terminal bölümü (iç/dış hat) ve stand gövde sınıfı varsayımdır (`kapi.kaynak` sütununda belirtilir). Havalimanı işletmesinden gerçek bilgi gelirse `kapi_yukle.sql` içindeki değerler değiştirilip dosya yeniden çalıştırılır.
- OpenSky tüm uçuşları kapsamaz (alıcı kapsamı sınırlıdır); yüklenen uçuşlar bir örneklemdir, tam tarife değildir. Kalkış veya varış havalimanı bilinmeyen kayıtlar rota kurulamadığı için yüklenmedi.
- `ucus.planlanan_kalkis` ve `planlanan_varis` sütunları tarife saati değil, OpenSky'ın gözlediği ilk ve son görülme zamanlarıdır. İnişte son görülme, piste inişten önceki bir andır.
- Slot, hareket anının ±15 dakikalık işlem penceresi olarak modellenmiştir.

## Kurulum

1. PostgreSQL'de veritabanı oluştur: `CREATE DATABASE aodb ENCODING 'UTF8' TEMPLATE template0;`
2. `schema.sql` dosyasını çalıştır: `\i schema.sql`
3. OpenFlights dosyalarını (`airports.dat`, `airlines.dat`, `planes.dat`, `routes.dat`) `yukle_veri.sql` ile aynı klasöre koy ve çalıştır: `\i yukle_veri.sql`
4. Terminal ve kapıları yükle: `\i kapi_yukle.sql`
5. OpenSky uçuşlarını indir (OpenSky API kimlik bilgisi gerekir, depoya eklenmez): `python opensky_cek.py --kimlik-dosyasi <dosya>`
6. Ham veriyi CSV'ye çevir: `python opensky_yukle.py`, sonra veritabanına yükle: `\i opensky_yukle.sql`
7. Kapı tahsis algoritmasını çalıştır: `\i tahsis_algoritmasi.sql`
8. Temel sorgular: `\i sorgular.sql`

## Tablolar (11)

`havalimani`, `terminal`, `kapi`, `havayolu`, `ucak_tipi`, `ucak`, `rota`, `ucus`, `slot`,
`kapi_tahsisi`, `kullanici`

ER diyagramının kaynağı: [er_diyagrami.dbml](er_diyagrami.dbml) (dbdiagram.io ile açılır)

## Haftalık ilerleme

### 1. ve 2. Hafta
- Proje konusu seçildi ve sistem gereksinimleri belirlendi.
- GitHub reposu açıldı.
- Veritabanında kullanılacak 8 temel tablonun taslak listesi ve amaçları planlandı.

### 3. Hafta
- Kapsam netleştirildi: Kayseri Erkilet gerçek veri çapası, şema çok havalimanlı.
- Tablo listesi baştan tasarlandı: 8 taslak tablodan 11 tabloya çıkıldı.
- ER diyagramı hazırlandı (PK, FK, benzersizlik kısıtları): `er_diyagrami.dbml`
- CREATE TABLE şeması yazıldı: `schema.sql` (CHECK kısıtları, aynı kapıda zaman çakışmasını engelleyen EXCLUDE kısıtı, gövde sınıfı uyumu için tetikleyici)

### 4. Hafta
- OpenFlights verisi yüklendi: 7.692 havalimanı, 6.161 havayolu, 218 uçak tipi, 66.313 rota (`yukle_veri.sql`).
- Kayseri Erkilet (LTAU) kaydı ve Erkilet rotaları doğrulandı; Türkçe/Avrupa karakterleri UTF-8 olarak sorunsuz saklandı.
- Gövde sınıfı ve kapıda kalış süresi alanları belgelenen varsayımlarla dolduruldu.

### 5. Hafta
- Erkilet için 3 terminal bölümü ve 16 kapı/stand yüklendi (`kapi_yukle.sql`); stand numaraları AIP'den, köprü eşlemesi ve gövde sınıfı belgelenmiş varsayım.
- OpenSky API'den Erkilet'in gerçek iniş ve kalkışları indirildi (`opensky_cek.py`): 166 ham kayıt; 39 kaydın kalkış veya varış havalimanı bilinmediği, 1 kaydın havayolu çağrı işareti olmadığı için atlandı, 126 uçuş kaldı (10 Kasım – 22 Aralık 2026).
- Uçak kimlikleri açık uçak veritabanı ile kuyruk numarasına ve tipine çevrildi; 125 uçuş, 61 uçak ve 11 rota (10'u yeni eklendi) yüklendi (`opensky_yukle.py`, `opensky_yukle.sql`). Havayolu (AZO) ve havalimanı (HE32) bulunamayan 1 uçuş yüklenmedi.
- 10 Ekim öncesi, Ağustos, Haziran ve Ocak'tan seçilen günler denendi; OpenSky'da Erkilet için kayıt dönmedi (veri Kasım 2026'dan itibaren var).
- Kapı tahsis algoritması yazıldı (`tahsis_algoritmasi.sql`): 125 uçuşun tamamı çakışmasız tahsis edildi (0 tahsis edilemeyen); her tahsis için slot kaydı oluşturuldu (125 slot).
- Betikler tekrar çalıştırılabilir: yeni günler indirildikçe aynı komutlarla eklenir, var olan uçuşlar ikinci kez yüklenmez.

### 6. Hafta
- 3 temel sorgu yazıldı ve gerçek veri üzerinde çalıştırıldı (`sorgular.sql`):
  1. **Erkilet uçuş tablosu:** 8 tabloyu birleştiren JOIN; uçuşun iniş/kalkış yönü, karşı havalimanı, Türkiye saati, uçak ve atanan kapı.
  2. **Kapı kullanım raporu:** GROUP BY ile kapı başına tahsis sayısı ve toplam dolu süre; hiç kullanılmayan kapılar LEFT JOIN ile 0 olarak listelenir.
  3. **Boş kapı arama:** NOT EXISTS ve zaman aralığı çakışma operatörü (`&&`) ile belirli bir saat aralığında boş kapılar. Örnek: 20.12.2026 08:30-09:30 arasında 16 kapıdan 14'ü boş (kapı 1 ve 4 dolu).

### Sıradaki
- Web arayüzü
- Sık sorgular için indeks tasarımı ve EXPLAIN ANALYZE ölçümleri
