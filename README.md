# Nerox

Android telefonlar için sade bir belge tarayıcı.

- Sayfayı otomatik bulur, çeker, kırpar ve düzeltir.
- Eğri satırları düzeltir, kâğıdı beyazlatır, yan sayfayı ve kenar gölgelerini temizler. Orijinal tarama da saklanır.
- Taramadaki yazıyı telefonda, kopyalanabilir metne çevirir.
- Kimlik ve benzeri kartların iki yüzünü gerçek boyutunda tek A4 sayfaya yerleştirir.
- Galerideki resimleri ve telefondaki PDF dosyalarını içe aktarır. Başka uygulamalardaki resim ve PDF'ler "Paylaş" ya da "Birlikte aç" ile buraya gönderilebilir.
- Eski basılı fotoğrafları arka arkaya çeker, kenarından ve beyaz çerçevesinden keser, hiçbir yerini eksiltmeden kendi oranında saklar (istenirse hepsini 10×15 ya da 13×18 yapar), solmuş renklerini canlandırır ve telefonun galerisine kaydeder. Kenarlardan emin olmadığında kendisi çekmez; köşeler elle de düzeltilebilir, sonradan da. Aslı da saklanır.
- Birden çok sayfayı tek PDF'te toplar. PDF'in içinde arama yapılabilir, yazısı seçilip kopyalanabilir.
- Taramadaki yazıyı Word belgesi olarak da verir.
- Taramaları listeler, yeniden adlandırır, klasörlere ayırır, siler ve paylaşır.
- Listeyi tarihe ya da ada göre sıralar, belgeleri istenirse büyük resimlerle ızgarada gösterir ve bu seçimi hatırlar.
- Belgelerin adında ve içindeki yazıda arar, bulduğu sayfayı açar.
- Açık belgenin içinde arar, bulduğu yerleri sayfada işaretler.
- Belgeleri tek belgede birleştirir, sayfaların sırasını değiştirir, sayfa siler.
- Sayfaların üzerinde parmakla vurgu, çizim ve kısa not yapılır. Sayfanın kendisi değişmez; notlar sonradan silinebilir, paylaşılan PDF'te ve resimlerde görünür.
- Belgeyi kaldığı sayfadan açar. Gece görünümü uygulamayı ve sayfaları koyulaştırır.
- Seçilen sayfalardan yeni bir PDF yapar. İçe aktarılmış bir PDF'in yazısı orada da yazı olarak kalır.
- Belgeye parmakla çizilen imzayı koyar.
- PDF'i şifreleyerek paylaşır (AES-256).
- Fişlerdeki işyeri, tarih, KDV, toplam ve ürünleri Excel tablosuna aktarır.
- Bütün belgeleri tek dosyaya yedekler ve o dosyadan geri yükler.
- Üyelik ve sunucu yoktur. Taramalar telefonda kalır.

64 bit bir telefon, Android 7 veya üstü ve Google Play hizmetleri gerekir. Tarama ekranı
[Google ML Kit](https://developers.google.com/ml-kit/vision/doc-scanner) ile çalışır.

Yazıyı iki motor birlikte okur: Google ML Kit satırları bulur, Tesseract Türkçe
sözcükleri düzeltir. `assets/tessdata/tur.traineddata` dosyası
[tessdata_fast](https://github.com/tesseract-ocr/tessdata_fast) projesinden gelir
(Apache 2.0). Sözcük listesi `kelimeler.bin` de aynı dosyadan çıkarılmış,
gzip ile sıkıştırılmıştır.

## Geliştirme

```sh
flutter pub get
flutter test
(cd android && ./gradlew :app:testDebugUnitTest)
flutter run
```

## Yayın için derleme

Güncellemelerin telefondaki uygulamanın üzerine kurulabilmesi için her sürüm aynı
anahtarla imzalanmalıdır. Anahtar bu depoda durmaz. `android/key.properties`
dosyasına `storeFile`, `storePassword`, `keyAlias` ve `keyPassword` yazılır, sonra:

```sh
flutter build apk --release --target-platform android-arm64
```
