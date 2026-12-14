# SyncResto POS - Changelog & Yapılanlar

## v1.7.16+78 (14 Aralık 2026)

### Ekran düzeni
- **Görselli ürün kartı**: ekran ölçeği / yazı büyütmesi açık kasalarda ürün adı artık ezilmiyor; kart yüksekliği yazının ihtiyacına göre hesaplanıyor.
- **Parçalı Ödeme satırı**: dar ekranda ürün adı harf harf kırılmıyor; ad üstte, parça/Böl/rozet ve fiyat altta (fiyat hep sağda). Geniş ekran değişmedi.

## v1.7.14+76 (1 Aralık 2026)

### Parçalı ödeme
- **Adisyon fişi**: parçalı ödemeden sonra alınan fişte ödenmiş ürünler ayrı **ÖDENENLER** bölümünde, altında ödeme yöntemiyle (Nakit, Kredi Kartı…) basılır; en altta **Ödenen** ve **KALAN** yazar. Ödenmiş ürün yoksa fiş birebir eskisi gibidir. Çevrimdışında da aynı.
- **Ekrandaki Kalan** artık indirimi, paket indirimini ve ikramı düşer (fiş ve sunucuyla aynı tutar).
- **İndirim son ödemede düşer**: parçalı ödeme penceresinde kalan ürünlerin tamamı seçilince tahsil edilecek tutar indirimli gösterilir ("Ürünler / İndirim" satırıyla); "Öde ve Kapat" onay metinleri de indirimli tutarı yazar. Ara ödemeler tam fiyattır.

## v1.7.13+75 (29 Kasım 2026)

### Yeni — Tartılı ürün ve barkod
- Tartılı ürüne dokununca / ürün barkodu okutulunca **"Terazi etiketini okutun"** penceresi. Üründe elle giriş açıksa aynı pencerede **gram | Kg | TL** kutusu (TL'de tutarı aşmayan en büyük miktar).
- Adisyon ekranında **barkod okutma alanı**: ürün barkodu, varyant barkodu, terazi etiketi (EAN-13). Art arda okutmalar sırayla eklenir; ekran değişirse okutma eklenmez ve uyarı verir.
- Tartı bilgisi kalem notu olarak taşınır ("0,750 Kg x 1.800,00 TL"); **fiş üreten koda dokunulmadı**. Çevrimdışı tartılı satış desteklenir.
- Kurallar Web POS ve sunucuyla ortak fixture ile birebir (`test/tarti_parite_test.dart`).

### Yeni — Zayi
- İkramın yanında **Zayi** düğmesi (ayrı yetki, ayrı sebep listesi, sebep zorunlu). Zayi kalemi müşteri adisyon ve kapanış fişinde **basılmaz**; mutfak fişi değişmez. Bu sürümde yalnız çevrimiçi.

### Yeni — Ayarlar ve görünüm
- **Tek Ayarlar ekranı**: Satış Ekranı · Fişler · Yazıcılar · Cihaz ve Bağlantı. Panel varsayılanı / "bu kasaya özel" modeli. Güncellenen kasada fiş ayarları **kendiliğinden değişmez**.
- **En Çok Tercih Edilenler** kategorisi (panelden yönetilir), aramada yalnız ürün adı + Türkçe harf duyarsız arama.
- Yeni ürün kartları (okunaklı ad/fiyat, baş harf dairesi, tartılı ve seçenekli işareti) ve tek tip rozetler; son eklenen satır kısa vurguyla gelir.

### Yeni — Hızlı satış
- "Başka kasada açık" uyarısında **Bu kasaya al** düğmesi.
- **Sadece Hızlı Satış** kipi (panelden): masalar yerine giriş ekranı görünümünde kasa seçimi.

### Teknik
- SQLite **v25** (tartı/barkod kolonları, ayar önbelleği) ve **v26** (zayi). Doğrulamalı göç; mevcut veri korunur.

## v1.7.6+68 (19 Eylül 2026)

### Bug Fix — Çevrimdışı mutfak fişinde ÜRÜN SEÇİMİ kayboluyordu (kritik)
- Seçimler (`extras`) online jsonb dizi, çevrimdışı JSON **metin** olarak saklanıyor; fiş üreticisi yalnız dizi biçimini tanıdığı için çevrimdışı basılan mutfak fişinde seçim satırları sessizce düşüyordu. Artık iki biçim de basılıyor (bozuk veri fişi düşürmez). Seçimi olmayan kalemde fiş çıktısı **bayt bayt aynı**.
- Çevrimdışı mutfak kolu online kolla parite: `skip_pos_print` ürünü sessizce atlanır, yazıcısı atanmamış ürün "yazıcısız" uyarısına düşer (önceden varsayılan yazıcıya basıyordu), combo grupları çevrimdışı da gruplanır.
- SQLite **v22**: `cached_products.skip_pos_print` + v11'de sessizce atlanmış olabilen `local_ticket_items.skip_pos_print` onarımı (doğrulamalı; başarısız olursa sürüm 21'de kalır, veri kaybı yok).

### Bug Fix — Masa kartında sahte "MUTFAĞA GİTMEDİ" rozeti
- Çevrimdışı masa takip sorgusu `skip_pos_print` okumuyordu; içecek/su gibi mutfağa hiç gitmeyen ürünler masaya kırmızı rozet taktırıyordu.
- Masa takip ekranı, lokal sorgu düşerse artık **boşalmıyor**: son bilinen liste kalır + "Liste tazelenemedi" uyarı şeridi (önceden "sipariş yok" gibi görünüyordu).

### Bug Fix — Gri ekran / açılmayan kasa (14 Eylül sahada)
- Bozuk `shared_preferences.json` (elektrik kesintisi) karantinaya alınıp yeniden kuruluyor; ayarlar yedekten geri geliyor, uygulama hiçbir durumda gri kalmıyor.
- `runApp` öncesi çökmede boş pencere yerine **onarım ekranı**; yakalanmayan hatalar kimliksiz çökme sinyali olarak sunucuya gidiyor.

### Teşhis
- Mutfak fişi loglarında `offline` bayrağı; bağlantı ONLINE/OFFLINE geçişleri POS loglarına (kararsız ağda sel koruması); her logda istemci saati (saat dilimi ofsetiyle).


## v1.4.4+36 (16 May 2026)

### Yeni Özellikler
- **Masa Birleştirme**: Dolu masaya transfer → iki adisyon birleşir (ürünler + ödemeler aktarılır, kaynak adisyon void/merged)
- **Ürün Taşıma**: Adisyondan tek ürün başka masaya/adisyona taşınabilir (yeni "Ürün Taşı" butonu)
  - Boş masaya taşırsa otomatik yeni adisyon açılır
  - Dolu masaya taşırsa mevcut adisyona eklenir
  - Yeni yetki: `move_item` (panel.syncresto.com/admin#pos-waiters)
  - Online + offline destek (sync queue ile)
- **İptal Fişi**: Mutfağa basılmış ürün iptal edilince yazıcıya "!!! IPTAL URUN !!!" bilgilendirme fişi otomatik gider (sebep + masa + garson + saat)
- **Çapraz POS Mutfak Yazdırma**: Aynı tenant'taki başka POS'ta "Mutfağa Gönder" basıldığında, kendi PC'mizdeki yazıcılara da fiş broadcast olur (Socket.io)
  - `panel.syncresto.com` ek socket bağlantısı (mevcut tenant WS aynen durur, paralel)
  - SR_xxx API key ile authentication
  - Çift baskı önleme: source_socket_id check
  - Aktif: panel admin → Yazıcılar → "Otomatik Yazdırma — Web POS" toggle

### Bug Fix
- `cached_tables` UNIQUE constraint violation fix (server duplicate id gönderirse REPLACE)
- Windows pencere ekrana göre otomatik boyutlanır (working area %95, max 1280x720)
- DiagnosticleLog: `%TEMP%\syncresto_startup.log` her açılışta adım log'u

## v1.4.0+32 (15 May 2026 — KRITIK WINDOWS FIX)

### Eski GPU Donanım Desteği — Software Rendering Default
- `windows/runner/main.cpp`: Software rendering **VARSAYILAN AÇIK** (`--enable-software-rendering`)
  - Sebep: Intel HD 2014-2016 model GPU'lar D3D11 ile `flutter_windows.dll` 0xc0000005 ACCESS_VIOLATION crash veriyordu
  - Process açılıyor ama pencere oluşmuyordu (RAM'de 47MB asılı kalıyordu)
  - POS UI 3D olmadığı için software rendering performans kaybı yok
  - Modern PC'lerde GPU rendering isteyenler için: `FLUTTER_DISABLE_SW_RENDER=1` env var ile bypass
- `windows/runner/main.cpp`: Pencere ekran ortasında açılır (multi-monitor / DPI offscreen sorunu için)
- `windows/runner/win32_window.cpp::Show()`: SW_RESTORE + SW_SHOWNORMAL + SetForegroundWindow + BringWindowToTop

### Test Edilen Donanım
- DESKTOP-UAJ9KMI: Intel i5-4300U (2014) + Intel HD 4400 + 4GB RAM + Win10 19045
- Önceki sürüm v1.3.5+27: hiç açılmıyor (3 kez crash)
- Önceki sürüm v1.3.9+31: arka planda asılı kalıyor (pencere yok)

## v1.0.2 (Beklemede)

### Fiş Formatı Güncellemesi (GreenChef Uyumlu)
- ✅ Dinamik brand_name ve contact_phone (settings'den)
- ✅ Web sipariş fişi GreenChef formatına uyumlu
- ✅ Mutfak fişi GreenChef formatına uyumlu
- ✅ Ürün bazlı yazıcı yönlendirme (printer_id)
- ✅ Puan indirimi (points_discount) desteği
- ✅ Ödeme yöntemi label'ları güncel (Kapıda Nakit/Kart, Online Ödeme)
- ✅ auto_print_web_orders ayarı desteği

### Dosya Değişiklikleri
- `lib/services/printer_service.dart` - Fiş formatları güncellendi
- `lib/screens/initial_sync_screen.dart` - Settings'i PrinterService'e aktarma

---

## v1.0.1 (17 Mart 2026)

### Otomatik Güncelleme Sistemi
- ✅ Versiyon kontrolü API endpoint'i (`/api/pos/version`)
- ✅ Güncelleme bildirimi modal'ı (zorunlu/opsiyonel)
- ✅ ZIP indirme ve progress bar
- ✅ Checksum doğrulama (SHA-256)
- ✅ macOS: ~/Applications'a otomatik kurulum
- ✅ Windows: %LOCALAPPDATA%\SyncResto POS'a otomatik kurulum
- ✅ Güncelleme sonrası otomatik yeniden başlatma
- ✅ macOS sandbox devre dışı (dosya sistemi erişimi için)

### Dosya Değişiklikleri
- `lib/services/version_service.dart` - Versiyon kontrol ve güncelleme servisi
- `lib/widgets/update_modal.dart` - Güncelleme bildirimi UI
- `lib/screens/initial_sync_screen.dart` - Başlangıçta versiyon kontrolü
- `macos/Runner/DebugProfile.entitlements` - Sandbox kapalı
- `macos/Runner/Release.entitlements` - Sandbox kapalı
- `windows/runner/CMakeLists.txt` - EXE ismi "SyncResto POS"
- `windows/runner/Runner.rc` - Windows metadata (şirket, ürün adı vb.)

### API (SyncResto Server)
- `/api/pos/version` - Versiyon bilgisi endpoint'i
- `/api/pos/logs` - Log gönderme endpoint'i (merkezi log)

---

## v1.0.0 (16 Mart 2026)

### Temel Özellikler
- ✅ Multi-tenant POS sistemi
- ✅ Offline çalışma desteği (SQLite cache)
- ✅ Lisans kontrolü (12 saat offline limit)
- ✅ WebSocket ile gerçek zamanlı senkronizasyon
- ✅ Yazıcı entegrasyonu (ESC/POS)
- ✅ Masa/adisyon yönetimi
- ✅ Garson PIN girişi

---

## Planlanan / Bekleyen

### Yapılacaklar
- [ ] Windows için icon ekleme
- [ ] Merkezi log sistemi admin paneli
- [ ] Checksum'ları GitHub release'e ekleme

### Notlar
- **Yeni sürüm göndermeden önce MUTLAKA sor!**
- GitHub Actions otomatik Windows build yapıyor
- macOS build manuel (flutter build macos --release)

---

## GitHub Releases

- **v1.0.0**: https://github.com/mstfalan/syncresto/releases/tag/v1.0.0
- **v1.0.1**: https://github.com/mstfalan/syncresto/releases/tag/v1.0.1

## API Versiyon Yönetimi

Sunucu: `https://api.syncresto.com`
Dosya: `/home/ubuntu/syncresto-api/routes/pos-version.js`

```javascript
const CURRENT_VERSION = {
  current_version: '1.0.1',      // En son sürüm
  min_required_version: '1.0.0', // Minimum desteklenen (altı zorunlu güncelleme)
  is_critical: false             // true = zorunlu güncelleme
};
```

## Build Komutları

```bash
# macOS Release Build
flutter build macos --release

# macOS ZIP oluştur
cd build/macos/Build/Products/Release
zip -r /tmp/SyncResto-macOS.zip "SyncResto POS.app"

# Windows (GitHub Actions otomatik yapıyor)
# Push yap, workflow çalışacak

# Windows artifact indir
gh run download <RUN_ID> -n SyncResto-Windows -D /tmp/windows-build

# Release'e yükle
gh release upload v1.x.x /tmp/SyncResto-macOS.zip --clobber
gh release upload v1.x.x /tmp/windows-build/SyncResto-Windows.zip --clobber
```
