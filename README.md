# White Label Kumanda

iPhone veya iOS Simulator’dan Mac’inde çalışan Android TV emülatörünün görüntüsünü izle ve kumanda et. Fiziksel Android cihaz gerekmez.

## İlk kez kur

1. [Xcode](https://apps.apple.com/app/xcode/id497799835) ve [Android Studio](https://developer.android.com/studio) kur. Xcode’u ilk kez açıp iOS Simulator desteğini yükle. Android Studio’da **SDK Manager** üzerinden **Android Emulator** ve **Android SDK Platform-Tools** kur. **Device Manager → Create Device → TV** bölümünden bir Android TV profili oluştur ve Mac’inin işlemcisine uygun TV sistem görüntüsünü indir. AVD adını not et. [Android Studio AVD adımları](https://developer.android.com/studio/run/managing-avds.html)
2. Depoyu indir. Terminal’de [Homebrew](https://brew.sh/) ile XcodeGen’i bir kez kur, ardından Xcode projesini oluştur ve aç. Ad sorulduğunda boş bırakırsan **TV Kumandası** oluşur. [XcodeGen kurulumu](https://github.com/yonaskolb/XcodeGen#installing)

   ```sh
   git clone https://github.com/egemenkayalidere/white-label-kumanda.git
   cd white-label-kumanda
   brew install xcodegen
   python3 setup.py --open
   ```

3. Xcode’da **TVRemote** şemasını ve bir iPhone Simulator’ı seç. **Run ▶** ile uygulamayı aç.

## Her kullanımda

Proje klasöründe şu komutu çalıştır. Android TV ve Mac köprüsü açılır. Tek AVD varsa otomatik seçilir.

```sh
python3 start.py
```

Birden çok AVD varsa başlatıcı kullanılabilir adları listeler. Listeden TV’nin tam adını `--avd` ile ver. Başka bir Mac ağ arayüzü için `--address` kullan.

```sh
python3 start.py --avd "TV_1080p"
```

Terminal’de **Mac köprüsü hazır** mesajını bekle. **İlk eşleşme için** proje klasöründeki ikinci Terminal sekmesinde cihazına ait komutu çalıştır.

| Cihaz | Eşleşme |
| --- | --- |
| iPhone | `open .local/bridge/Eslesme.png` ile QR’ı göster ve uygulamada tara. |
| Simulator | `swift MacBridge/QR.swift --copy-link .local/bridge/Eslesme.png` ile bağlantıyı kopyala. QR ekranındaki klavye simgesine dokun. Bağlantı alanına dokunup **Yapıştır** veya **⌘V** ile bağlantıyı ekle ve **Bağlan**’ı seç. Yapıştırma izni istenirse izin ver. |

**Bağlı** durumuyla canlı önizleme açılır. Başlatıcı yalnız seçtiğin AVD’yi kumandaya gösterir. Yön tuşlarıyla TV’de gezin, **OK** ile aç ve **Geri** ile dön.

**Sonraki açılışlarda** aynı komut yeterli. Mac’in adresi, köprü portu ve `.local/bridge/` korunursa geçerli eşleşme kullanılır. Terminal’de **Ctrl+C** köprüyü durdurur. Android TV’yi emülatör penceresinden kapatabilirsin.

## Fiziksel iPhone

İlk kurulumda proje için Apple hesabına ait benzersiz bir bundle ID ver:

```sh
python3 setup.py --name "Ev" --bundle-id "com.ornek.evtvkumandasi" --open
```

Xcode’da **Signing & Capabilities** altında kendi takımını seç ve otomatik imzalamayı etkinleştir. iPhone’u bağla, gerekirse **Geliştirici Modu**’nu etkinleştir ve cihazı seçip **Run ▶**’a bas. iPhone ile Mac aynı yerel ağda olmalı. Uygulamaya kamera ve yerel ağ izni verip QR’ı okut. [Apple’ın cihazda çalıştırma rehberi](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)

## Sorun giderme

- **SDK bulunamadı:** Launcher, `ANDROID_HOME`, `ANDROID_SDK_ROOT` ve macOS’un varsayılan Android SDK dizinini kontrol eder. Özel kurulumda SDK yolunu bu değişkenlerden biriyle belirt.
- **Mac’e erişilemiyor:** iPhone’daki **Ayarlar → Gizlilik ve Güvenlik → Yerel Ağ** izinlerini ve iki cihazın aynı ağa erişebildiğini kontrol et.
- **Port kullanımda:** `python3 start.py --port 8785` gibi farklı bir port seç ve yeni QR ile bir kez eşleş.
- **İsim veya ayar değiştirme:** `python3 setup.py --name "Çağrı Ev" --open`. Tekrar ürettiğinde fiziksel iPhone için kullandığın bundle ID’yi yeniden ver.

Köprü Python 3.9+, Xcode araçları ve `req -addext` destekleyen OpenSSL kullanır. Köprü testleri `python3 -B -m unittest discover -s Tests -p '*_test.py' -v` ile çalışır.

## Lisans

Kaynak kodu, belgeler ve uygulama ikonu [MIT lisansı](LICENSE) ile paylaşılır.
