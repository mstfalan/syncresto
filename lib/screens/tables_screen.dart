import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:async';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../services/printer_service.dart';
import '../services/websocket_service.dart';
import '../services/connectivity_service.dart';
import '../services/log_service.dart';
import '../services/license_service.dart';
import '../services/sync_service.dart';
import '../services/local_db_service.dart';
import '../providers/theme_provider.dart';
import 'pin_login_screen.dart';
import 'initial_sync_screen.dart';
import 'ayarlar_screen.dart';
import '../services/ayar_kaynagi.dart';
import '../widgets/ticket_modal.dart';
import '../widgets/add_item_modal.dart';
import '../widgets/offline_data_modal.dart';
import '../widgets/failed_print_badge.dart';
import '../widgets/failed_print_modal.dart';
import '../services/failed_prints_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'order_tracking_screen.dart';
import '../services/version_service.dart';
import '../widgets/update_modal.dart';
import '../services/quick_sale_rules.dart'; // 8 Eyl 2026: HIZLI SATIS
import '../services/quick_sale_flow.dart';
import '../widgets/quick_sale_host.dart';
import '../services/masa_acan_etiketi.dart'; // 13 Ara 2026: Web - garson / kasa - garson
import '../widgets/rezervasyon_dialog.dart'; // 21 Ara 2026: masa ustu R rozeti + olustur/kaldir

class TablesScreen extends StatefulWidget {
  final StorageService storageService;
  final ApiService apiService;
  final PrinterService printerService;
  final WebSocketService webSocketService;
  final Map<String, dynamic> waiter;

  const TablesScreen({
    super.key,
    required this.storageService,
    required this.apiService,
    required this.printerService,
    required this.webSocketService,
    required this.waiter,
  });

  @override
  State<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends State<TablesScreen> {
  List<dynamic> _sections = [];

  /// Garsona atanmis salon id'leri. Kaynak: login yaniti / cevrimdisi cache.
  /// Liste BOS ise "kisit yok" demektir (atama yapilmamis).
  Set<int> _garsonSalonIdleri() {
    final raw = widget.waiter?['sections'];
    final out = <int>{};
    if (raw is List) {
      for (final e in raw) {
        if (e is Map) {
          final id = _safeInt(e['id']);
          if (id != null) out.add(id);
        } else {
          final id = _safeInt(e);
          if (id != null) out.add(id);
        }
      }
    }
    return out;
  }

  /// Yetki okuma — permissions Map degilse (bozuk/eksik veri) ESKI davranis: izin ver.
  bool _yetkiVar(String anahtar) {
    final raw = widget.waiter?['permissions'];
    if (raw is! Map) return true;
    return raw[anahtar] == true;
  }
  List<dynamic> _tables = [];
  // 8 Eyl 2026 HIZLI SATIS (Mustafa): ayar DEFAULT KAPALI; panelde 'Hizli Satis' isaretli salonlar
  // normal sekmede ASLA gorunmez (ayar acik/kapali fark etmez), gizli masalari gridde ASLA gorunmez.
  bool _quickSaleEnabled = false;
  List<Map<String, dynamic>> _hizliSalonlar = [];
  bool _isLoading = true;
  int? _selectedSectionId;
  Timer? _clockTimer;
  Timer? _refreshTimer;
  String _currentTime = '';
  String _currentDate = '';
  int _pendingItemCount = 0; // MASA TAKIP buton badge'i icin
  // Masa rengi icin: tableId -> en eski bekleyen item'in created_at (UTC ISO).
  // Tum urunler teslim edildiyse o masa map'te yer almaz -> renk normale doner.
  Map<int, DateTime> _oldestPendingByTable = {};
  // 19 May 2026: Mutfaga gitmemis (printed=0) urun olan masalar. Kart ustunde
  // kirmizi badge "MUTFAGA GITMEMIS URUN VAR" gosterimi icin.
  Set<int> _unprintedByTable = {};
  // 11 Haz 2026: FIS CIKMADI. Backend printed=1 SET etti AMA panel_print_jobs
  // status=timeout/failed (fiziksel fis cikmadi olabilir). printed=1 oldugu icin
  // _unprintedByTable'a girmiyor -> ayri TURUNCU "FIS CIKMADI" badge gosterilir.
  Set<int> _printFailedByTable = {};

  // 11 Haz 2026 DONMA FIX: silent (2sn/5sn otomatik) poll'ler yavaş ağda üst üste
  // binmesin diye guard. Manuel/ilk yükleme guard'a takılmaz (kullanıcı aksiyonu bloklanmaz).
  bool _isFetchingData = false;
  bool _isFetchingPending = false;

  // Offline monitoring
  final ConnectivityService _connectivity = ConnectivityService();
  final LogService _logService = LogService();
  final LicenseService _licenseService = LicenseService();
  final SyncService _syncService = SyncService();
  final VersionService _versionService = VersionService();
  Timer? _versionCheckTimer;
  bool _updateModalOpen = false; // Ayni anda 2 modal acilmasin
  bool _isOnline = true;
  StreamSubscription<bool>? _connectivitySubscription;
  Timer? _licenseCheckTimer;

  // Ayarlar
  bool _showProductImages = true;
  String _appVersion = '';

  int? _safeInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _loadSettings();
    // 1.7.13: panel varsayilani / kasaya ozel ayar modeli. Panel degeri gelince (push) gorseller ve
    // Hizli Satis dugmesi ekranda guncellensin. Hata olursa ekran bugunku gibi calisir.
    AyarKaynagi.instance.addListener(_ayarDegisti);
    AyarKaynagi.instance.baslat().then((_) => _ayarDegisti()).catchError((_) {});
    _loadData();
    _startClock();
    _startAutoRefresh();
    _setupConnectivity();
    _startLicenseCheck();
    _startVersionCheck();
    // 24 Tem 2026: çıkmayan-fiş OTOMATİK pop-up dinleyicisi. Retry 5/5 tükenip mutfak fişi
    // çıkmayınca (main.dart notifier'ı tikler), toggle AÇIKSA bu kasada pop-up otomatik açılır.
    failedKitchenPrintsChanged.addListener(_maybeAutoOpenFailedModal);
    // 21 Tem 2026: masa durumu PUSH dinleyicisi (fan-out — main.dart TEK-SLOT'unu EZMEZ).
    // Backend adisyon aç/kapa/taşı/böl/ürün-ekle sonrası 'table_status' yollar → o an yenile.
    widget.webSocketService.addCacheInvalidateListener(_onCachePush);
    // 31 Tem 2026: ham payload (degisen masa satirlari) icin AYRI dinleyici.
    // _onCachePushRaw ONCE calisir (kayit sirasi), payload'i saklar; _onCachePush tuketir.
    widget.webSocketService.addCacheInvalidateRawListener(_onCachePushRaw);
    // 21 Tem 2026: poll süresini backend'den al (offline-safe cache) + canlı değişimi dinle.
    _loadPollSettings();
    _syncService.addSettingsListener(_onSettingsRefreshed);
  }

  // ==================== UPDATE CHECK (3 saatte bir) ====================
  // POS uygulamasi acik kalirken yeni sürüm cikinca pop-up göster.
  // initial_sync_screen sadece ilk acilista kontrol ediyordu, calisma
  // sirasinda yeni sürüm bildirimi yoktu — bu fix onu çozer.
  // Idempotent: kullanici 'Sonra' derse 24 saat tekrar gosterme (VersionService).
  // 13 Ara 2026 denetim: masalar ekrani her PIN girisinde yeniden kuruluyor; ilk kontrol her seferinde
  // calisip bir kasada 7 gunde 426 surum/lisans denetimi yapiyordu. Surec genelinde son denetim tutulur,
  // 3 saatten yeniyse ilk kontrol atlanir (3 saatlik periyodik kontrol aynen).
  static DateTime? _sonSurumDenetimi;
  Timer? _ilkSurumTimer;

  void _startVersionCheck() {
    // Ilk kontrol 60 saniye sonra (acilis sırasinda zaten initial_sync kontrol etti)
    _ilkSurumTimer = Timer(const Duration(seconds: 60), () {
      final son = _sonSurumDenetimi;
      if (son != null && DateTime.now().difference(son) < const Duration(hours: 3)) return;
      _checkVersion();
    });
    // Sonra her 3 saatte bir
    _versionCheckTimer = Timer.periodic(const Duration(hours: 3), (_) => _checkVersion());
  }

  Future<void> _checkVersion() async {
    if (!_isOnline || !mounted || _updateModalOpen) return;
    _sonSurumDenetimi = DateTime.now();
    try {
      final result = await _versionService.checkForUpdates();
      if (!mounted) return;
      if (!result.isUpdateRequired && !result.isUpdateAvailable) return;
      // Idempotent: kullanici bu sürümu erteledi mi (24 saat icinde)?
      final newVersion = result.versionInfo!.currentVersion;
      if (!result.isUpdateRequired) {
        final dismissed = await _versionService.isVersionDismissed(newVersion);
        if (dismissed) {
          print('[Version] Surum $newVersion 24 saat icinde ertelendi, modal acilmiyor');
          return;
        }
      }
      if (!mounted) return;
      _updateModalOpen = true;
      await UpdateModal.show(
        context,
        result,
        onLater: () async {
          await _versionService.dismissUpdate(newVersion);
        },
      );
      _updateModalOpen = false;
    } catch (e) {
      print('[Version] Check hata: $e');
    }
  }

  Future<void> _loadVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() => _appVersion = packageInfo.version);
    }
  }

  void _ayarDegisti() {
    if (mounted) _loadSettings();
  }

  Future<void> _loadSettings() async {
    final showImages = await widget.storageService.getShowProductImages();
    final quickSale = await widget.storageService.getQuickSaleEnabled(); // 8 Eyl: HIZLI SATIS ayari
    if (mounted) {
      setState(() {
        _showProductImages = showImages;
        _quickSaleEnabled = quickSale;
      });
    }
  }

  @override
  void dispose() {
    AyarKaynagi.instance.removeListener(_ayarDegisti);
    _clockTimer?.cancel();
    _refreshTimer?.cancel();
    _licenseCheckTimer?.cancel();
    _pendingCountTimer?.cancel();
    _versionCheckTimer?.cancel();
    _ilkSurumTimer?.cancel();
    _connectivitySubscription?.cancel();
    _pushDebounce?.cancel(); // 21 Tem 2026: masa push debounce
    failedKitchenPrintsChanged.removeListener(_maybeAutoOpenFailedModal); // 24 Tem: oto-pop dinleyici
    widget.webSocketService.removeCacheInvalidateListener(_onCachePush); // 21 Tem 2026: fan-out kaydı kaldır
    widget.webSocketService.removeCacheInvalidateRawListener(_onCachePushRaw); // 31 Tem 2026
    _syncService.removeSettingsListener(_onSettingsRefreshed); // 21 Tem 2026: poll settings listener kaldır
    super.dispose();
  }

  Timer? _pendingCountTimer;

  // 21 Tem 2026: Poll süreleri BACKEND'den (panel_settings → /api/pos/settings). Push güvenli
  // çalıştıkça panelden 6→8→10sn UZAKTAN artırılır, YENİ FLUTTER SÜRÜMÜ DAĞITMADAN. Backend değer
  // göndermezse/bozuksa/0 ise FALLBACK (mevcut davranış). Poll ASLA kapatılamaz (clamp min).
  static const int _kDefaultTablePollSec = 6;   // fallback = mevcut davranış
  static const int _kDefaultBadgePollSec = 15;
  int _tablePollSec = _kDefaultTablePollSec;
  int _badgePollSec = _kDefaultBadgePollSec;
  // 31 Tem 2026 — kismi guncelleme (push payload'indaki masa satirlari) ve debounce.
  // Varsayilan ACIK; backend push_partial_enabled=0 gonderirse uzaktan kapanir.
  static const int _kDefaultPushDebounceMs = 400;   // eski sabit deger
  bool _pushPartialEnabled = true;
  int _pushDebounceMs = _kDefaultPushDebounceMs;

  void _startAutoRefresh() {
    // Masa gridi + badge poll. Süreler backend'den (yoksa 6/15sn fallback). Masa değişiklikleri
    // PUSH ile ANINDA gelir ('table_status' → _onCachePush); poll = EMNİYET AĞI (offline/reconnect/
    // push'suz uç-yollar). OFFLINE'da lokal cache okur (ucuz). Poll KALDIRILMAZ, sadece gevşetilir.
    _refreshPendingCount(); // ilk cagri hemen
    _restartPollTimers();
  }

  // Backend'den gelen (veya fallback) sürelerle timer'ları (yeniden) kur. Canlı değişimde
  // (settings push) çağrılır → eski timer cancel + yeni Duration. mounted + _isFetching guard'lı.
  void _restartPollTimers() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(Duration(seconds: _tablePollSec), (_) {
      if (mounted) _loadData(silent: true);
    });
    _pendingCountTimer?.cancel();
    _pendingCountTimer = Timer.periodic(Duration(seconds: _badgePollSec), (_) {
      if (mounted) _refreshPendingCount();
    });
  }

  // 0/negatif/bozuk → fallback (poll ASLA kapanmaz, Mustafa kuralı); aralık dışı → clamp.
  int _parsePollSec(dynamic v, int fallback, int min, int max) {
    final n = int.tryParse(v?.toString() ?? '');
    if (n == null || n <= 0) return fallback;
    return n.clamp(min, max);
  }

  // Açılışta SQLite cache'ten oku (offline-safe: cache yok → hardcoded 6/15 kalır).
  Future<void> _loadPollSettings() async {
    try {
      _applyPollSettings(await LocalDbService().getCachedSettings());
    } catch (_) {}
  }

  // Settings push/sweep geldiğinde (SyncService fan-out) canlı güncelle.
  void _onSettingsRefreshed(Map<String, dynamic> settings) {
    if (mounted) _applyPollSettings(settings);
  }

  void _applyPollSettings(Map<String, dynamic> s) {
    final t = _parsePollSec(s['table_poll_sec'], _kDefaultTablePollSec, 3, 60);
    final b = _parsePollSec(s['badge_poll_sec'], _kDefaultBadgePollSec, 5, 300);

    // 31 Tem 2026 — KISMI GUNCELLEME KILL-SWITCH + AYARLANABILIR DEBOUNCE.
    // push_partial_enabled=0 → payload'daki masa satirlari YOK SAYILIR, eski tam-fetch
    // davranisina UZAKTAN donulur (POS surumu dagitmadan, panel_settings ile).
    // Bu, poll-sec ayarinin kanitlanmis desenidir; sorun cikarsa saniyeler icinde kapatilir.
    final pe = s['push_partial_enabled'];
    _pushPartialEnabled = !(pe == false || pe == 0 || pe == '0' || pe == 'false');
    final dRaw = int.tryParse(s['push_debounce_ms']?.toString() ?? '');
    _pushDebounceMs = (dRaw == null || dRaw <= 0) ? _kDefaultPushDebounceMs : dRaw.clamp(200, 5000);

    if (t == _tablePollSec && b == _badgePollSec) return; // değişmedi → timer'a dokunma
    _tablePollSec = t;
    _badgePollSec = b;
    print('[Tables] Poll süreleri backend\'den: grid=${t}sn badge=${b}sn '
        'kismi=${_pushPartialEnabled ? "acik" : "KAPALI"} debounce=${_pushDebounceMs}ms');
    if (mounted) _restartPollTimers();
  }

  // 21 Tem 2026: Backend adisyon aç/kapa/taşı/böl/ürün-ekle/indirim sonrası
  // cache:invalidate {types:['table_status']} yollar. 400ms debounce: merge/split/ardışık
  // emit'leri TEK fetch'e indirger. _loadData(silent) zaten _isFetchingData guard'lı → 6sn
  // poll ile üst üste binmez. Offline'da soket kopuk → event gelmez; poll emniyet ağı devrede.
  // 'table_status' DIŞI tipler (products/printers...) main.dart global handler'ında işlenir.
  Timer? _pushDebounce;

  // 31 Tem 2026 — HAM PAYLOAD YOLU (kismi guncelleme).
  // Backend artik push'a degisen masalarin GUNCEL SATIRLARINI koyuyor (internal-print-emit.js).
  // Satirlar gelirse tam listeyi CEKMEDEN gridi guncelliyoruz: 31 Tem olcumunde yogun saatte
  // /tables + /sections isteklerinin buyuk kismi (~7.8k/saat) bu yuzden dogmustu.
  // Payload'da satir YOKSA (4002 kaynakli emit, eski backend, SQL hatasi) → eski tam-fetch yolu.
  Map<String, dynamic>? _sonPayload;
  void _onCachePushRaw(List<String> types, Map<String, dynamic> raw) {
    if (!types.contains('table_status')) return;
    _sonPayload = raw;          // _onCachePush hemen ardindan cagrilir, orada tuketilir
  }

  /// Payload'daki satirlari mevcut _tables listesine id ile uygular.
  /// true donerse tam fetch'e GEREK YOK.
  bool _kismiUygula(Map<String, dynamic>? raw) {
    if (!_pushPartialEnabled || raw == null) return false;
    final list = raw['tables'];
    if (list is! List || list.isEmpty) return false;
    // Fetch suruyorsa merge etme — bayat tam-fetch taze merge'i ezebilir.
    if (_isFetchingData) return false;
    try {
      final gelen = <int, Map<String, dynamic>>{};
      for (final e in list) {
        if (e is Map) {
          final id = _safeInt(e['id']);
          if (id != null) gelen[id] = Map<String, dynamic>.from(e);
        }
      }
      if (gelen.isEmpty) return false;
      // 21 Ara 2026: rezervasyon rozeti alanlari olmayan (eski sunucu) push satiri rozeti silmesin -> tam fetch.
      if (!gelen.values.every((m) => m.containsKey('reservation_id'))) return false;
      // Bilinmeyen masa id'si (yeni masa eklenmis) → tam fetch gerekir.
      final mevcutIdler = _tables.map((t) => _safeInt(t['id'])).whereType<int>().toSet();
      if (!gelen.keys.every(mevcutIdler.contains)) return false;

      setState(() {
        for (var i = 0; i < _tables.length; i++) {
          final id = _safeInt(_tables[i]['id']);
          if (id != null && gelen.containsKey(id)) _tables[i] = gelen[id]!;
        }
      });
      print('[Tables] Kismi guncelleme: ${gelen.length} masa (istek ATILMADI)');
      return true;
    } catch (e) {
      print('[Tables] Kismi guncelleme hatasi, tam fetch\'e dusuluyor: $e');
      return false;
    }
  }

  void _onCachePush(List<String> types) {
    if (!types.contains('table_status')) return;
    if (!mounted) return;
    _pushDebounce?.cancel();
    _pushDebounce = Timer(Duration(milliseconds: _pushDebounceMs), () async {
      if (!mounted) return;
      // 21 Tem 2026 SELF-ECHO GUARD + ardışık refresh (DONMA FIX):
      // Kullanıcının kendi aksiyonu (masa kapat/ürün ekle) zaten close/ekleme sonrası _loadData
      // çağırıp masayı taze yükler. AMA backend o aksiyonun push'unu KENDİ kasasına da yollar
      // (self-echo) → 400ms sonra TEKRAR _loadData = çift refresh = modal animasyonu anında takılma.
      // Son 1sn içinde masa gridi zaten tam yüklendiyse (kendi aksiyonunun sonucu) _loadData'yı ATLA;
      // yabancı-kasa olayını 6sn poll telafi eder. _loadData + _refreshPendingCount'u AYNI ANDA değil
      // ARDIŞIK await ile çağır → tek setState dalgası (çift rebuild yerine).
      // 21 Tem 2026: pencere 500ms (Fable: 1sn çok geniş, yabancı-kasa olayını kaçırma riski).
      // Sadece kendi aksiyonunun echo'sunu ele; yabancı olay 500ms'i aşarsa _loadData çalışır.
      final last = _lastLoadStartedAt;
      final freshLoad = last != null && DateTime.now().difference(last).inMilliseconds < 500;

      // 31 Tem 2026 — ONCE KISMI GUNCELLEME DENE (istek atmadan).
      // Payload'da degisen masalarin satirlari varsa gridi yerinde guncelle; tam fetch YOK.
      // Basarisizsa (kismi kapali / satir yok / bilinmeyen masa / fetch suruyor) eski yola dus.
      final payload = _sonPayload;
      _sonPayload = null;
      final kismiOldu = _kismiUygula(payload);

      if (!freshLoad && !kismiOldu) {
        await _loadData(silent: true);
      }
      if (mounted) {
        // 31 Tem 2026: Badge de self-echo guard'ina alindi. Eskiden HER push'ta calisiyordu
        // ("badge push'suz yolu yok" gerekcesiyle) — ama kendi aksiyonunun modallari zaten
        // kapanista _loadData cagiriyor ve badge'i tazeliyor; kendi echo'sunda tekrar cekmek
        // gereksizdi. Bu yuzden badge ayari 30sn olmasina ragmen olculen ~12sn idi.
        // YABANCI kasa olayinda badge HALA aninda yenilenir (freshLoad false) — FIS CIKMADI
        // ve mutfak uyarilarinin anlik gorunmesi KORUNUR.
        if (!freshLoad) {
          await _refreshPendingCount();
        }
      }
    });
  }

  /// Periyodik lisans kontrolü - her 12 saatte bir
  /// Online: API'den kontrol et
  /// Offline: Local cache'den kontrol et (son 48 saat içinde online kontrol yapılmış olmalı)
  void _startLicenseCheck() {
    // İlk kontrol hemen (uygulama açıldığında)
    _checkLicense();

    // Her 12 saatte bir kontrol (43200 saniye = 12 saat)
    _licenseCheckTimer = Timer.periodic(const Duration(hours: 12), (_) {
      _checkLicense();
    });
  }

  Future<void> _checkLicense() async {
    if (!mounted) return;

    try {
      final result = await _licenseService.checkLicense(forceOnline: _isOnline);

      if (!mounted) return;

      // Lisans geçersiz ve offline kullanım da mümkün değil
      // VEYA 48 saatten fazla offline (internet bağlantısı gerekli)
      bool shouldBlock = !result.isValid && !result.canUseOffline;
      String errorMsg = '';

      // Son online kontrol ne zaman yapıldı?
      // 26 Eki 2026: esik 12 -> 48 sa (canUseOffline ile ayni: > 48). 6 Tem'de canUseOffline 48 sa'e
      // cikarilmisti ama bu esik 12'de kalmisti: sabah ilk acilis + kisa kesinti = kasa girise atiliyordu.
      if (!shouldBlock && result.licenseInfo != null) {
        final hoursSinceCheck = result.licenseInfo!.hoursSinceLastCheck;
        if (hoursSinceCheck > 48) {
          // 48 saatten fazla offline - internet bağlantısı gerekli
          if (!_isOnline) {
            shouldBlock = true;
            errorMsg = 'İnternet Bağlantısı Gerekli\n\n'
                'Son ${hoursSinceCheck} saattir offline çalışıyorsunuz.\n\n'
                'Lisans doğrulaması için lütfen internete bağlanın.';
            _logService.warning(LogType.general, 'Offline sure asimi - internet gerekli', details: {
              'hours_since_check': hoursSinceCheck,
              'waiter': widget.waiter['name'],
            });
          }
          // Online ise zaten checkLicense içinde kontrol yapılıyor
        }
      }

      if (!shouldBlock && !result.isValid && !result.canUseOffline) {
        shouldBlock = true;
      }

      if (shouldBlock) {
        // Hata mesajı belirlenmemişse lisans durumuna göre belirle
        if (errorMsg.isEmpty) {
          _logService.warning(LogType.general, 'Lisans gecersiz - oturum sonlandiriliyor', details: {
            'status': result.status.name,
            'waiter': widget.waiter['name'],
          });

          if (result.status == LicenseStatus.inactive) {
            errorMsg = 'Lisans devre dışı bırakıldı.\n\nLütfen SyncResto yöneticinize başvurun.';
          } else if (result.status == LicenseStatus.expired) {
            errorMsg = 'Lisans süresi doldu.\n\nLütfen lisansınızı yenileyiniz.';
          } else {
            errorMsg = 'Lisans doğrulanamadı.\n\nLütfen internet bağlantınızı kontrol edin.';
          }

          // Cache'i temizle (sadece lisans hatası durumunda)
          await _syncService.clearAllCache();
          await _licenseService.clearLicense();
        }

        // Hata mesajı göster ve InitialSyncScreen'e yönlendir
        if (mounted) {
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => AlertDialog(
              title: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: Colors.red[700], size: 28),
                  const SizedBox(width: 12),
                  Text(errorMsg.contains('İnternet') ? 'Bağlantı Gerekli' : 'Lisans Hatası'),
                ],
              ),
              content: Text(errorMsg),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    // InitialSyncScreen'e yönlendir (tekrar lisans kontrolü için)
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(
                        builder: (context) => InitialSyncScreen(
                          storageService: widget.storageService,
                          apiService: widget.apiService,
                          printerService: widget.printerService,
                          webSocketService: widget.webSocketService,
                        ),
                      ),
                      (route) => false,
                    );
                  },
                  child: const Text('Tamam'),
                ),
              ],
            ),
          );
        }
      }
    } catch (e) {
      print('[License] Kontrol hatası: $e');
      // Hata olursa sessizce devam et, sonraki kontrolde tekrar denenecek
    }
  }

  void _setupConnectivity() {
    _isOnline = _connectivity.isOnline;
    _connectivitySubscription = _connectivity.connectionStream.listen((isOnline) {
      setState(() => _isOnline = isOnline);
      if (isOnline) {
        // Online olunca verileri yenile ve sync et
        _loadData();
        widget.apiService.syncPendingItems();
        // Masa durumlarını server'dan yenile
        widget.apiService.refreshTablesFromServer();
      }
    });
  }

  void _startClock() {
    _updateClock();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) => _updateClock());
  }

  void _updateClock() {
    final now = DateTime.now();
    setState(() {
      _currentTime = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
      _currentDate = '${now.day} ${_getMonthName(now.month)} ${now.year}';
    });
  }

  String _getMonthName(int month) {
    const months = ['Ocak', 'Subat', 'Mart', 'Nisan', 'Mayis', 'Haziran',
                    'Temmuz', 'Agustos', 'Eylul', 'Ekim', 'Kasim', 'Aralik'];
    return months[month - 1];
  }

  bool _reloadQueued = false; // 21 Tem 2026: silent load guard'a takılınca "bir kez daha çalış" bayrağı
  Future<void> _loadData({bool silent = false}) async {
    // 11 Haz 2026 DONMA FIX: silent (otomatik 6sn) poll yavaş ağda üst üste binmesin.
    // Manuel/ilk yükleme (silent=false) HER ZAMAN çalışır (kullanıcı aksiyonu bloklanmaz).
    // 21 Tem 2026: guard'a takılan silent load'u YUTMA — kuyruğa al, mevcut bitince tekrar çalış
    // (masa kapatınca onClose silent _loadData poll fetch'ine denk gelip yutulursa masa DOLU
    // kalırdı = REGRESYON. Trailing reload bunu kapatır).
    if (silent && _isFetchingData) { _reloadQueued = true; return; }
    _isFetchingData = true;
    _reloadQueued = false;
    // Self-echo guard için damgayı fetch BAŞLANGICINDA vur (bitişte değil — close'dan ÖNCE
    // başlamış bayat fetch'i "taze" saymamak için).
    final loadStartedAt = DateTime.now();
    // Sadece ilk yüklemede loading göster
    if (!silent) {
      setState(() => _isLoading = true);
    }
    try {
      final sections = await widget.apiService.getSections();
      final tables = await widget.apiService.getTables();

      if (!mounted) return;

      // 🔴 3 Agu 2026 (Mustafa) — GARSONUN SALONLARI ARTIK UYGULANIYOR.
      // panel_pos_waiters.sections DOLDURULUYOR, login yaniti tasiyor, sync cache'liyor
      // ama HICBIR YERDE FILTRE OLARAK KULLANILMIYORDU -> her garson TUM salonlari
      // goruyordu. (Ayni desen bugun 4 kez cikti: veri akiyor, tuketen taraf yok.)
      //
      // KURAL:
      //  • Garsona salon ATANMAMISSA (bos liste) -> kisit YOK (eski davranis, 0 regresyon:
      //    bugun kimseye atama yapilmamis olabilir, kimseyi kilitlemeyelim).
      //  • Atama VARSA -> SADECE o salonlar.
      //
      //  • 'view_all_tables' yetkisi VARSA -> kisit YOK, hepsini gorur (yonetici/sef).
      //
      // 3 Agu 2026 — Mustafa'nin KARARI: "tum masalari gor daha dogru SECILDIYSE;
      // eger onu kaldirirsam salon 2 gozukmeyecekse problem yok." Yani yetki
      // hiyerarsisi KORUNUR: 'view_all_tables' UST yetkidir ve salon atamasini EZER.
      // Salon kisiti isteniyorsa o yetki garsondan KALDIRILIR (panel 8 Garson 1'de
      // acikti, bu yuzden Salon 2 goruluyordu — hata degil, yetki hiyerarsisi).
      final _izinliIdler = _garsonSalonIdleri();
      final _tumunuGor = _yetkiVar('view_all_tables');
      final _gorunur = (_tumunuGor || _izinliIdler.isEmpty)
          ? sections
          : sections.where((s) => _izinliIdler.contains(_safeInt(s['id']))).toList();

      // 8 Eyl 2026 HIZLI SATIS: hizli salonlar sekmeden AYRILIR (garson salon kisiti yukarida
      // uygulandi -> kisitli garson yalniz atandigi hizli salonu gorur, view_all_tables ust yetki).
      final _hizli = QuickSaleRules.hizliSalonlar(_gorunur);
      final _normal = QuickSaleRules.normalSalonlar(_gorunur);
      setState(() {
        _sections = _normal;
        _hizliSalonlar = _hizli;
        _tables = tables;
        // Secili salon artik gorunmuyorsa ilk gorunur salona kay (bos ekran kalmasin).
        final _hala = _normal.any((s) => _safeInt(s['id']) == _selectedSectionId);
        if (_normal.isNotEmpty && (_selectedSectionId == null || !_hala)) {
          _selectedSectionId = _safeInt(_normal[0]['id']);
        }
      });

    } catch (e) {
      if (!silent) {
        _showError('Veri yuklenemedi: $e');
      }
    } finally {
      _isFetchingData = false;
      // 21 Tem 2026: damgayı fetch BAŞLANGICIYLA vur (bitiş değil) — bu load ne kadar
      // ÖNCEKİ veriyi getirdi bilgisi self-echo guard için doğru olur.
      _lastLoadStartedAt = loadStartedAt;
      // 16 Eki 2026: try icindeki 'if (!mounted) return' finally'yi atlatmaz — burada da kontrol sart.
      if (!silent && mounted) {
        setState(() => _isLoading = false);
      }
      // Guard'a takılan silent load kuyruğa alındıysa bir kez daha çalış (yutma yok).
      if (_reloadQueued && mounted) {
        _reloadQueued = false;
        _loadData(silent: true);
      }
    }
  }

  // 21 Tem 2026: masa gridi son yüklemesinin BAŞLANGIÇ zamanı (self-echo guard).
  DateTime? _lastLoadStartedAt;

  Future<void> _refreshPendingCount() async {
    // 11 Haz 2026 DONMA FIX: 5sn otomatik poll yavaş ağda üst üste binmesin.
    if (_isFetchingPending) return;
    _isFetchingPending = true;
    try {
      // 6 Tem 2026 (offline fix Adim 4b): OFFLINE'da getPendingOrders bos doner ->
      // "FIS CIKMADI" badge'i kaybolur. Bunun yerine LOKAL print_queue'dan cikmamis
      // (pending/failed) mutfak fisi olan masalari isaretle -> masa kartinda badge gorunur
      // (online'daki gibi ama lokal kaynaktan). Diger sayaclar (total/oldest/unprinted)
      // offline'da guvenilir olmadigi icin dokunulmaz.
      if (!_isOnline) {
        final offlinePrintFailed = await LocalDbService().getPrintFailedTableIds();
        if (mounted) {
          setState(() => _printFailedByTable = offlinePrintFailed);
        }
        _isFetchingPending = false;
        return;
      }
      final rows = await widget.apiService.getPendingOrders();
      // Hem badge sayisi hem masa-bazli en eski bekleyen zamani — masa rengi icin.
      int total = 0;
      final Map<int, DateTime> oldest = {};
      // 19 May 2026: Mutfaga gitmemis (printed=0) urun olan masalari topla
      final Set<int> unprintedTables = {};
      // 11 Haz 2026: FIS CIKMADI (backend print_failed=true) olan masalar
      final Set<int> printFailedTables = {};
      for (final r in rows) {
        if (r is! Map) continue;
        if (r['delivered_at'] != null) continue;
        total++;
        final tidRaw = r['table_id'];
        final tid = tidRaw is int ? tidRaw : int.tryParse(tidRaw?.toString() ?? '');
        // Mutfaga gitmemis (printed=0/false) ise masayi isaretle.
        // skip_pos_print=true (icecek/su gibi) ürünler hic basilmadigi icin
        // unprinted sayilmaz; aksi halde masa bos yere kirmizi badge alir.
        final isPrinted = r['printed'] == 1 || r['printed'] == true;
        // 19 Eyl 2026: SQLite 0/1 (int) doner, backend true/false; '1'/'t' bicimleri de
        // gelebilir. Tek bicime bakmak cevrimdisi kolda sahte rozet uretiyordu.
        final skipRaw = r['skip_pos_print'];
        final isSkip = skipRaw == true || skipRaw == 1 || skipRaw == '1' || skipRaw == 'true' || skipRaw == 't';
        if (!isPrinted && !isSkip && tid != null) {
          unprintedTables.add(tid);
        }
        // 11 Haz 2026: Backend print_failed=true -> bu ticket'in mutfak fisi
        // timeout/failed (printed=1 olsa bile fiziksel cikmamis olabilir).
        if (r['print_failed'] == true && tid != null) {
          printFailedTables.add(tid);
        }
        final iso = r['item_created_at']?.toString();
        if (tid == null || iso == null || iso.isEmpty) continue;
        try {
          final dt = DateTime.parse(iso).toLocal();
          final cur = oldest[tid];
          if (cur == null || dt.isBefore(cur)) oldest[tid] = dt;
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _pendingItemCount = total;
          _oldestPendingByTable = oldest;
          _unprintedByTable = unprintedTables;
          _printFailedByTable = printFailedTables;
        });
      }
    } catch (_) {
      // Sessiz: bu endpoint henuz deploy edilmemis olabilir
    } finally {
      _isFetchingPending = false; // 11 Haz 2026: guard mutlaka serbest (kalıcı kilit önle)
    }
    // 24 Tem 2026: çıkmayan-fiş sayısı ARTTIYSA notifier'ı tikle → badge yenilenir + toggle
    // açıksa otomatik pop-up (gerçek retry-tükendi anını main.dart zaten tikler; bu poll,
    // uygulama açıkken oluşan/lokal DB'ye düşen yeni failed'ı da yakalar — çift-tik zararsız,
    // guard'lar var). SADECE arttığında tik (azalma/aynıda spam yok).
    try {
      final failedNow = (await LocalDbService().getFailedKitchenPrints()).length;
      if (failedNow > _lastFailedKitchenCount) {
        _lastFailedKitchenCount = failedNow;
        failedKitchenPrintsChanged.value = failedKitchenPrintsChanged.value + 1;
      } else {
        _lastFailedKitchenCount = failedNow;
      }
    } catch (_) {}
  }

  int _lastFailedKitchenCount = 0; // 24 Tem: çıkmayan-fiş sayısı (sadece artışta notifier tik)

  void _openTableTracking() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OrderTrackingScreen(
          apiService: widget.apiService,
          storageService: widget.storageService,
          waiter: widget.waiter,
        ),
      ),
    ).then((_) => _loadData(silent: true));
  }

  void _showError(String message) {
    if (!mounted) return; // 16 Eki 2026: kapanmis pencerede context yok
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red),
    );
  }

  List<dynamic> get _filteredTables {
    // 8 Eyl 2026: gizli hizli-satis masasi gridde/sayaclarda ASLA gorunmez.
    final filtered = _tables.where((t) => t['section_id'] == _selectedSectionId && !QuickSaleRules.masaGizli(t)).toList();
    // Masa numarasına göre sırala
    filtered.sort((a, b) {
      final numA = int.tryParse(a['table_number']?.toString() ?? '0') ?? 0;
      final numB = int.tryParse(b['table_number']?.toString() ?? '0') ?? 0;
      return numA.compareTo(numB);
    });
    return filtered;
  }

  int get _emptyCount => _filteredTables.where((t) => t['status'] != 'occupied' && t['current_ticket_id'] == null).length;
  int get _occupiedCount => _filteredTables.where((t) => t['status'] == 'occupied' || t['current_ticket_id'] != null).length;

  Future<void> _openTable(Map<String, dynamic> table) async {
    final tableId = table['id'] as int;

    // Online ise önce server'dan güncel masa durumunu al
    if (widget.apiService.isOnline) {
      try {
        final ticketData = await widget.apiService.getTableTicket(tableId);

        if (ticketData == null && (table['status'] == 'occupied' || table['current_ticket_id'] != null)) {
          print('[Tables] Server\'da ticket yok, masa durumu güncelleniyor...');
          table['status'] = 'empty';
          table['current_ticket_id'] = null;
          await _loadData();
          final updatedTable = _tables.firstWhere(
            (t) => t['id'] == tableId,
            orElse: () => table,
          );
          table = Map<String, dynamic>.from(updatedTable);
        }
      } catch (e) {
        print('[Tables] Masa durumu kontrol hatası: $e');
      }
    }

    final currentSection = _sections.firstWhere(
      (s) => s['id'] == _selectedSectionId,
      orElse: () => <String, dynamic>{},
    );

    // Ticket var mı kontrol et
    final ticketData = await widget.apiService.getTableTicket(tableId);
    Map<String, dynamic>? ticket;
    if (ticketData != null && ticketData['ticket'] != null) {
      ticket = ticketData['ticket'] as Map<String, dynamic>?;
    } else if (ticketData != null && !ticketData.containsKey('ticket') && ticketData['id'] != null) {
      ticket = ticketData;
    }

    // 🔴 7 Tem 2026 (LAN Faz 2 — Fable K1/KRİTİK): Masa SADECE LAN yansimasiyla dolu ise
    // (baska kasada acik, bu cihaz sadece goruyor) uzerine YENI adisyon ACTIRMA -> cift kayit/
    // ciro karismasi olur. Masayi ACAN cihaz backend'e sync eder. Bu cihazda SALT-OKUNUR: uyar.
    if (ticket == null) {
      final lanOnly = await LocalDbService().hasLanOnlyOpenTicket(tableId);
      if (lanOnly) {
        // 17 Tem 2026 (filo #26): SnackBar yerine SALT-OKUMA özet — tutar + adisyon no + hangi kasa.
        // Hiçbir yazma yok (K1 kuralı korunur), garson masanın durumunu görebilir.
        final summary = await LocalDbService().getLanTicketSummary(tableId);
        if (mounted) {
          final total = (summary?['total'] as num?)?.toDouble() ?? 0.0;
          final ticketNo = summary?['ticket_number']?.toString() ?? '-';
          final dev = summary?['opened_by_device']?.toString();
          final tableNo = summary?['table_number']?.toString() ?? tableId.toString();
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text('Masa $tableNo — Başka Kasada Açık'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Toplam: ${total.toStringAsFixed(2)} TL',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text('Adisyon No: $ticketNo'),
                  if (dev != null && dev.isNotEmpty) Text('Açan Kasa: $dev'),
                  const SizedBox(height: 12),
                  const Text('Bu masada işlem, masayı açan kasadan yapılmalıdır.',
                      style: TextStyle(color: Color(0xFFB45309), fontSize: 13)),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Kapat')),
              ],
            ),
          );
        }
        return;
      }
    }

    if (ticket != null) {
      // Adisyon var → direkt ürün ekle ekranını aç
      final ticketId = (ticket['id'] as num?)?.toInt() ?? (ticket['local_id'] as num?)?.toInt();
      if (ticketId == null) return;
      // 16 Eki 2026: pencere await sirasinda kapandiysa sessizce cik (POS-CRASH "Null check" raporlarinin kaynagi).
      if (!mounted) return;

      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => AddItemModal(
          apiService: widget.apiService,
          printerService: widget.printerService,
          ticketId: ticketId,
          waiterId: (widget.waiter['id'] as num).toInt(),
          tableId: tableId,
          table: table,
          waiter: widget.waiter,
          section: currentSection.isNotEmpty ? currentSection : null,
          showProductImages: _showProductImages,
          onItemAdded: () {},
          onClose: () {
            Navigator.of(context).pop();
            _loadData(silent: true); // 21 Tem 2026: spinner flash kalksın (grid yerinde güncellenir, donma azalır)
          },
        ),
      );
    } else {
      // Adisyon yok
      final skipCount = table['skip_customer_count'] == true || table['skip_customer_count'] == 1;

      if (skipCount) {
        // Kişi sayısı sorma → direkt adisyon aç + ürün ekle
        try {
          final result = await widget.apiService.openTicket(
            tableId: tableId,
            waiterId: (widget.waiter['id'] as num).toInt(),
            customerCount: 1,
          );
          if (result['lan_denied'] == true) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Bu masa başka kasada açık'), backgroundColor: Color(0xFFF59E0B)));
            }
            return;
          }
          if (result['success'] == true) {
            // Yeni açılan ticket'ı al
            final newTicketData = await widget.apiService.getTableTicket(tableId);
            Map<String, dynamic>? newTicket;
            if (newTicketData != null && newTicketData['ticket'] != null) {
              newTicket = newTicketData['ticket'] as Map<String, dynamic>?;
            }
            if (newTicket != null) {
              final newTicketId = (newTicket['id'] as num?)?.toInt() ?? (newTicket['local_id'] as num?)?.toInt();
              if (newTicketId != null) {
                if (!mounted) return; // 16 Eki 2026: pencere kapandiysa sessizce cik
                await showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => AddItemModal(
                    apiService: widget.apiService,
                    printerService: widget.printerService,
                    ticketId: newTicketId,
                    waiterId: (widget.waiter['id'] as num).toInt(),
                    tableId: tableId,
                    table: table,
                    waiter: widget.waiter,
                    section: currentSection.isNotEmpty ? currentSection : null,
                    showProductImages: _showProductImages,
                    onItemAdded: () {},
                    onClose: () {
                      Navigator.of(context).pop();
                      _loadData(silent: true); // 21 Tem 2026: spinner flash kalksın (donma azalır)
                    },
                  ),
                );
                return;
              }
            }
          }
        } catch (e) {
          print('[Tables] Otomatik adisyon açma hatası: $e');
        }
      }

      // Normal akış → kişi sayısı seç + adisyon aç popup'ı
      if (!mounted) return; // 16 Eki 2026: pencere kapandiysa sessizce cik
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => TicketModal(
          table: table,
          apiService: widget.apiService,
          printerService: widget.printerService,
          waiter: widget.waiter,
          showProductImages: _showProductImages,
          section: currentSection.isNotEmpty ? currentSection : null,
          onClose: () {
            Navigator.of(context).pop();
            _loadData(silent: true); // 21 Tem 2026: spinner flash kalksın (donma azalır)
          },
        ),
      );
    }
  }

  /// Garson değiştir — mevcut session'ı kapatıp PIN ekranına dön.
  /// Restoran açıkken farklı garson devreye girebilir.
  Future<void> _switchWaiter() async {
    _logService.logAction('Garson değiştir tıklandı', details: {
      'previous_waiter_id': widget.waiter['id'],
      'previous_waiter_name': widget.waiter['name'],
    });
    await widget.storageService.clearWaiterSession();
    widget.apiService.clearWaiterToken();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (context) => PinLoginScreen(
          storageService: widget.storageService,
          apiService: widget.apiService,
          printerService: widget.printerService,
          webSocketService: widget.webSocketService,
        ),
      ),
    );
  }

  void _logout() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cikis Yap'),
        content: const Text('Oturumu kapatmak istiyor musunuz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Iptal'),
          ),
          TextButton(
            onPressed: () async {
              // Logout log'u
              _logService.logAction('Oturum kapatildi', details: {
                'waiter_id': widget.waiter['id'],
                'waiter_name': widget.waiter['name'],
              });

              await widget.storageService.clearWaiterSession();
              widget.apiService.clearWaiterToken();
              if (mounted) {
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute(
                    builder: (context) => PinLoginScreen(
                      storageService: widget.storageService,
                      apiService: widget.apiService,
                      printerService: widget.printerService,
                      webSocketService: widget.webSocketService,
                    ),
                  ),
                );
              }
            },
            child: const Text('Cikis', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  // ==================== 1.7.13 — SADECE HIZLI SATIS ====================
  // Panel > POS Ayarlari > "Sadece Hizli Satis" (masaustu kasa) acik VE bu kasada en az bir hizli satis salonu
  // varsa masalar ekrani yerine kasa secim ekrani cizilir. Salon yoksa (silinmis / henuz gelmemis) kasa bos
  // ekranda KALMAZ: normal masalar ekrani gorunur.
  bool get _yalnizHizliAktif => AyarKaynagi.instance.yalnizHizliSatis && _hizliSalonlar.isNotEmpty;
  bool _yalnizHizliOtoAcildi = false; // tek kasa varsa giristen sonra satis ekrani BIR KEZ kendiliginden acilir
  bool _hizliSatisAciliyor = false;

  Future<void> _kasaSec(Map<String, dynamic> salon) async {
    if (_hizliSatisAciliyor) return;
    if (!_yetkiVar('open_ticket')) {
      _showError('Adisyon açma yetkiniz yok');
      return;
    }
    _hizliSatisAciliyor = true;
    try {
      await _hizliSatisBaslat(salon);
    } finally {
      _hizliSatisAciliyor = false;
    }
  }

  void _yalnizHizliOtoAc() {
    if (_yalnizHizliOtoAcildi || !_yalnizHizliAktif || _hizliSalonlar.length != 1) return;
    // Bu ekran en ustte degilken (giris ekrani / acik masa / ayarlar ustteyken) ACMA; bayrak takilmaz, uste gelince dener.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    _yalnizHizliOtoAcildi = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false) && _yalnizHizliAktif && _hizliSalonlar.length == 1) {
        _kasaSec(_hizliSalonlar.first);
      }
    });
  }

  String? _markaLogoUrl(ThemeProvider theme) {
    final raw = theme.brandLogoUrl;
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    final base = widget.storageService.getBackendUrl() ?? widget.storageService.getApiUrl();
    if (base == null || base.isEmpty) return null;
    final b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return '$b${raw.startsWith('/') ? raw : '/$raw'}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    if (_yalnizHizliAktif) {
      _yalnizHizliOtoAc();
      return KasaSecimEkrani(
        garsonAdi: widget.waiter['name']?.toString() ?? '',
        cihazAdi: widget.storageService.getApiKeyName() ?? 'POS',
        surum: _appVersion.isEmpty ? '' : 'v$_appVersion',
        logoUrl: _markaLogoUrl(theme),
        cevrimici: _isOnline,
        yukleniyor: _isLoading,
        salonlar: _hizliSalonlar.map((s) {
          final o = QuickSaleRules.acikOzet(_tables, [_safeInt(s['id']) ?? -1]);
          return KasaSecimSalonu(salon: s, ad: s['name']?.toString() ?? 'Hızlı Satış', acikAdet: o.adet, acikTutar: o.tutar);
        }).toList(),
        onSalon: _kasaSec,
        onCikis: _logout, // sag ustteki "Çıkış Yap" (onayli)
        onKilitle: _switchWaiter, // kart altindaki "Kilitle / garson değiştir" (aninda; altta ekran birakmaz)
        onAyarlar: _openPrinterSettings,
        onOfflineVeriler: _openOfflineDataModal,
        ekRozet: FailedPrintBadge(color: const Color(0xFFDC2626), onTap: _openFailedPrintModal),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9), // 13 Ara 2026 MODERN: acik gri-mavi zemin
      body: Column(
        children: [
          // Header
          _buildHeader(theme),

          // Section Tabs
          _buildSectionTabs(),

          // Tables Grid
          Expanded(
            child: _isLoading
                ? Center(child: CircularProgressIndicator(color: theme.primaryColor))
                : _buildTablesGrid(theme),
          ),

          // Status Legend
          _buildStatusLegend(theme),
        ],
      ),
    );
  }

  Widget _buildHeader(ThemeProvider theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Row(
        children: [
          // Logo + Version
          Row(
            children: [
              Image.asset(
                'assets/images/logo.png',
                width: 140,
                height: 45,
                fit: BoxFit.contain,
              ),
              if (_appVersion.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    'v$_appVersion',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),

          const Spacer(),

          // Offline indicator
          if (!_isOnline)
            Container(
              margin: const EdgeInsets.only(right: 16),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFFFDBA74)),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud_off_rounded, color: Color(0xFFC2410C), size: 16),
                  SizedBox(width: 6),
                  Text(
                    'Offline Mod',
                    style: TextStyle(
                      color: Color(0xFFC2410C),
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),

          // Clock
          Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                _currentTime,
                style: const TextStyle(
                  color: Color(0xFF0F172A),
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                _currentDate,
                style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),

          const Spacer(),

          // Garson Değiştir (Kilit) — tıklayınca PIN ekranı açılır, garson değiştirilebilir
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Tooltip(
              message: 'Kilitle / garson değiştir',
              child: Material(
                color: theme.primaryColor.withOpacity(0.10),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: _switchWaiter,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    child: Icon(Icons.lock_outline_rounded, color: theme.primaryColor, size: 28),
                  ),
                ),
              ),
            ),
          ),

          // Waiter info
          PopupMenuButton<String>(
            offset: const Offset(0, 50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onSelected: (value) async {
              if (value == 'toggle_images') {
                setState(() => _showProductImages = !_showProductImages);
                await widget.storageService.setShowProductImages(_showProductImages);
                // 1.7.13: kasada degistirildi -> "bu kasaya ozel" (panel varsayilani bunu ezmesin)
                await AyarKaynagi.instance.kasaDegistir('show_images', _showProductImages);
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'toggle_images',
                child: Row(
                  children: [
                    Icon(
                      _showProductImages ? Icons.image : Icons.image_not_supported,
                      color: _showProductImages ? theme.primaryColor : Colors.grey,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    const Text('Urun Gorselleri'),
                    const Spacer(),
                    Switch(
                      value: _showProductImages,
                      onChanged: null,
                      activeColor: theme.primaryColor,
                    ),
                  ],
                ),
              ),
            ],
            child: Container(
              padding: const EdgeInsets.fromLTRB(6, 6, 10, 6),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: theme.backgroundGradient,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      (widget.waiter['name'] ?? 'G')[0].toUpperCase(),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.waiter['name'] ?? 'Garson',
                        style: const TextStyle(color: Color(0xFF0F172A), fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      const Text(
                        'Garson',
                        style: TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B)),
                ],
              ),
            ),
          ),

          const SizedBox(width: 16),

          // Offline data button (Sync + Print Queue)
          FutureBuilder<List<dynamic>>(
            future: Future.wait([
              widget.apiService.getOfflineDataSummary(),
              LocalDbService().getPrintQueueSummary(),
            ]),
            builder: (context, snapshot) {
              // Sync queue
              final syncData = snapshot.data?[0] as Map<String, dynamic>? ?? {};
              final syncPending = syncData['pending_count'] ?? 0;
              final syncFailed = syncData['failed_count'] ?? 0;

              // Print queue
              final printData = snapshot.data?[1] as Map<String, int>? ?? {};
              final printPending = printData['pending_count'] ?? 0;
              final printFailed = printData['failed_count'] ?? 0;

              // Toplam
              final totalPending = syncPending + printPending;
              final totalFailed = syncFailed + printFailed;
              final hasData = totalPending > 0 || totalFailed > 0;

              return Stack(
                children: [
                  IconButton(
                    onPressed: _openOfflineDataModal,
                    icon: Icon(
                      Icons.cloud_sync,
                      color: totalFailed > 0
                          ? Colors.red
                          : (hasData ? Colors.orange : Colors.grey[700]),
                    ),
                    tooltip: 'Offline Veriler',
                  ),
                  if (hasData)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: totalFailed > 0 ? Colors.red : Colors.orange,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${totalPending + totalFailed}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),

          // 24 Tem 2026: Çıkmayan-fiş rozeti (retry 5/5 tükenmiş mutfak fişi). Yanıp söner,
          // tıklayınca pop-up. Sayaç 0 → gizli. Yazıcı ikonundan ÖNCE.
          FailedPrintBadge(
            color: const Color(0xFFDC2626),
            onTap: _openFailedPrintModal,
          ),

          // Ayarlar butonu (9 Agu: yazici + POS davranisi + fis ayarlarini kapsadigi icin
          // ikon yazicidan genel "ayarlar"a cevrildi).
          IconButton(
            onPressed: _openPrinterSettings,
            icon: Icon(
              Icons.settings,
              color: widget.printerService.isConfigured ? theme.primaryColor : Colors.grey[700],
            ),
            tooltip: 'Ayarlar',
          ),

          // Logout button
          IconButton(
            onPressed: _logout,
            icon: Icon(Icons.logout, color: Colors.grey[700]),
            tooltip: 'Cikis Yap',
          ),
        ],
      ),
    );
  }

  // 24 Tem 2026: Çıkmayan-fiş pop-up'ı (badge tıklama VE otomatik). _failedModalOpen guard
  // ile aynı anda 2 pop-up açılmaz.
  bool _failedModalOpen = false;
  Future<void> _openFailedPrintModal() async {
    if (_failedModalOpen || !mounted) return;
    _failedModalOpen = true;
    try {
      await FailedPrintModal.show(context,
          printerService: widget.printerService, apiService: widget.apiService);
    } finally {
      _failedModalOpen = false;
    }
  }

  // Notifier tetiklenince (yeni çıkmayan fiş): toggle AÇIKSA + modal kapalıysa otomatik aç.
  // Toggle SharedPreferences'tan (default AÇIK). Toggle kapalıyken sadece badge görünür.
  Future<void> _maybeAutoOpenFailedModal() async {
    if (!mounted || _failedModalOpen) return;
    final prefs = await SharedPreferences.getInstance();
    final autoOpen = prefs.getBool(StorageService.failedPrintAutoPopupKey) ?? true;
    if (!autoOpen || !mounted) return;
    // Gerçekten gösterilecek fiş var mı (rolling 18h) — boşsa açma
    final rows = await LocalDbService().getFailedKitchenPrints();
    if (rows.isEmpty || !mounted || _failedModalOpen) return;
    _openFailedPrintModal();
  }

  void _openPrinterSettings() {
    Navigator.push(
      context,
      MaterialPageRoute(
        // 1.7.13: tek Ayarlar ekrani (Satis Ekrani · Fisler · Yazicilar · Cihaz ve Baglanti)
        builder: (context) => AyarlarScreen(
          printerService: widget.printerService,
          apiService: widget.apiService, // Sunucudan yazıcı çekmek için
          onOfflineVeriler: _openOfflineDataModal,
        ),
      ),
    ).then((_) {
      // Ayarlar değiştiğinde UI'ı güncelle
      _loadSettings(); // 8 Eyl: HIZLI SATIS ayari degismis olabilir
      setState(() {});
    });
  }

  void _openOfflineDataModal() {
    showDialog(
      context: context,
      builder: (context) => OfflineDataModal(
        apiService: widget.apiService,
        onSyncComplete: () {
          _loadData(); // Masaları yenile
          setState(() {}); // Badge'i güncelle
        },
      ),
    );
  }

  // ==================== HIZLI SATIS (8 Eyl 2026) ====================
  // Perakende: masa acmadan satis. Buton salon sekmelerinin BASINDA (ayar acikken). Tek hizli salon
  // -> dogrudan; birden fazla -> pop-up ile salon sec. Salonun gizli masasinda BU kasanin acik adisyonu
  // varsa devam, yoksa yeni adisyon. Akis QuickSaleHost icinde: odeme sonrasi ekran KAPANMAZ.
  Widget _buildQuickSaleButton() {
    final ozet = QuickSaleRules.acikOzet(_tables, _hizliSalonlar.map((s) => _safeInt(s['id']) ?? -1));
    const amber = Color(0xFFF59E0B);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: _openQuickSale,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 56, minWidth: 150),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Color(0xFFF59E0B), Color(0xFFEA580C)]),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: amber, width: 2),
              boxShadow: [BoxShadow(color: amber.withValues(alpha: 0.35), blurRadius: 10, offset: const Offset(0, 4))],
            ),
            child: Row(
              children: [
                const Icon(Icons.bolt, color: Colors.white, size: 24),
                const SizedBox(width: 6),
                const Text('HIZLI SATIŞ',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: 0.5)),
                if (ozet.adet > 0) ...[
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                    child: Text(
                      ozet.adet == 1 ? (ozet.tutar > 0 ? '${ozet.tutar.toStringAsFixed(0)} TL' : 'Açık') : '${ozet.adet} açık',
                      style: const TextStyle(color: Color(0xFFB45309), fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _bilgiDialog(String baslik, String metin) async {
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(baslik),
        content: Text(metin, style: const TextStyle(fontSize: 15)),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Tamam'))],
      ),
    );
  }

  Future<void> _openQuickSale() async {
    if (!_yetkiVar('open_ticket')) {
      _showError('Adisyon açma yetkiniz yok');
      return;
    }
    if (_hizliSalonlar.isEmpty) {
      await _loadData(silent: true);
      if (!mounted) return;
      if (_hizliSalonlar.isEmpty) {
        await _bilgiDialog('Hızlı Satış salonu yok',
            'Panelde Restoran (POS) → Salonlar bölümünde bir salonu "Hızlı Satış" olarak işaretleyin. '
            'Salon adında gizli bir masa otomatik açılır; her kasa için ayrı salon önerilir. '
            'Bu kasa çevrimdışıysa ayar ilk bağlantıda gelir.');
        return;
      }
    }
    Map<String, dynamic>? salon;
    if (_hizliSalonlar.length == 1) {
      salon = _hizliSalonlar.first;
    } else {
      salon = await _secHizliSalon();
    }
    if (salon == null || !mounted) return;
    await _hizliSatisBaslat(salon);
  }

  /// Birden fazla hizli salon: pop-up ile sec (acik adisyon tutari rozetli).
  Future<Map<String, dynamic>?> _secHizliSalon() async {
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(children: [
          Icon(Icons.bolt, color: Color(0xFFF59E0B)),
          SizedBox(width: 8),
          Text('Hızlı Satış — salon seçin'),
        ]),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _hizliSalonlar.map((s) {
              final sid = _safeInt(s['id']) ?? -1;
              final ozet = QuickSaleRules.acikOzet(_tables, [sid]);
              final color = _parseColor(s['color'] ?? '#F59E0B');
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SizedBox(
                  width: double.infinity,
                  height: 60,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(s),
                    style: ElevatedButton.styleFrom(backgroundColor: color, foregroundColor: Colors.white),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(s['name']?.toString() ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        if (ozet.adet > 0)
                          Text('Açık: ${ozet.tutar.toStringAsFixed(0)} TL', style: const TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('Vazgeç'))],
      ),
    );
  }

  Future<void> _hizliSatisBaslat(Map<String, dynamic> salon) async {
    final sectionId = _safeInt(salon['id']);
    if (sectionId == null) return;
    var masa = QuickSaleRules.gizliMasa(_tables, sectionId);
    if (masa == null) {
      await _loadData(silent: true);
      if (!mounted) return;
      masa = QuickSaleRules.gizliMasa(_tables, sectionId);
    }
    if (masa == null) {
      await _bilgiDialog('Hızlı satış masası bulunamadı',
          '"${salon['name']}" salonunun gizli masası bu kasaya henüz gelmedi. İnternet bağlantısını ve '
          'paneldeki salon ayarını kontrol edin.');
      return;
    }
    final flow = QuickSaleFlow(apiService: widget.apiService);
    final waiterId = (widget.waiter['id'] as num).toInt();
    QuickSaleOpenResult r;
    try {
      r = await flow.hazirla(table: masa, waiterId: waiterId, resume: true);
    } catch (e) {
      _showError('Hızlı satış açılamadı: $e');
      return;
    }
    if (!mounted) return;
    switch (r.kind) {
      case 'ok':
        break;
      case 'other_device':
        // 1.7.13: "Bu kasaya al" — kasiyer kasa degistirdi / diger kasa kapali kaldi. Adisyon bu kasaya gecer.
        final tid = _safeInt(masa['current_ticket_id']) ?? _safeInt(masa['active_ticket_id']);
        final al = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Başka kasada açık'),
            content: Text(
                'Bu hızlı satış adisyonu ${r.deviceName ?? "başka"} kasasında açık. Hızlı satış adisyonu yalnız açan kasada devam eder.\n\n'
                'Adisyonu bu kasaya alırsanız satışa buradan devam edilir; ${r.deviceName ?? "diğer"} kasası bu adisyona artık giremez. '
                'O kasada satış ekranı açıksa önce kapatın.',
                style: const TextStyle(fontSize: 15)),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
              if (tid != null && widget.apiService.isOnline)
                ElevatedButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Bu kasaya al'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B), foregroundColor: Colors.white),
                ),
            ],
          ),
        );
        if (al != true || tid == null || !mounted) return;
        final d = await widget.apiService.devralTicket(ticketId: tid, waiterId: waiterId);
        if (!mounted) return;
        if (d['success'] != true) {
          _showError(d['error']?.toString() ?? 'Adisyon bu kasaya alınamadı');
          return;
        }
        await _loadData(silent: true);
        if (!mounted) return;
        // _loadData(silent) suren yenilemeye denk gelirse hemen doner -> liste bayat kalir ve ayni uyari yeniden
        // cikardi. Sunucunun yazdigi kasa adini yerel masa kaydina isle.
        final yeniAd = d['opened_by_device']?.toString();
        if (yeniAd != null && yeniAd.isNotEmpty) {
          for (final t in _tables) {
            if (t is Map && _safeInt(t['id']) == _safeInt(masa['id'])) {
              try { t['opened_by_device'] = yeniAd; } catch (_) {}
            }
          }
        }
        await _hizliSatisBaslat(salon); // artik bu kasanin adisyonu -> normal akis
        return;
      case 'lan_only':
        await _bilgiDialog('Başka kasada açık (LAN)',
            'Bu masa ${r.deviceName ?? "başka"} kasasında açık. İşlem o kasadan yapılmalıdır.');
        return;
      case 'already_open':
        await _loadData(silent: true);
        if (!mounted) return;
        await _bilgiDialog('Salon başka kasada kullanılıyor',
            'Bu hızlı satış salonunda başka bir kasadan açılmış adisyon var. Liste yenilendi; her kasa için ayrı hızlı satış salonu kullanın.');
        return;
      case 'lan_denied':
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Bu masa başka kasada açık'), backgroundColor: Color(0xFFF59E0B)));
        return;
      default:
        _showError(r.error ?? 'Hızlı satış açılamadı');
        return;
    }
    _logService.logAction('Hizli satis acildi', details: {
      'section_id': sectionId,
      'table_id': masa['id'],
      'ticket_id': r.ticketId,
      'offline': r.offline,
    });
    final masaMap = masa;
    // 13 Ara 2026 denetim: onExit iki kez gelirse (cift kapatma) ikinci pop() masalar ekranini da
    // kapatmaya calisip "Null check"/"Bad state: No element" ile cokuyordu (sahada 2 olay). Tek sefer.
    var cikildi = false;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => QuickSaleHost(
        apiService: widget.apiService,
        printerService: widget.printerService,
        waiter: widget.waiter,
        section: salon,
        table: masaMap,
        showProductImages: _showProductImages,
        initialTicketId: r.ticketId!,
        flow: flow,
        onExit: () {
          if (cikildi) return;
          cikildi = true;
          // Kapanis istisnasi cagirana (or. _sendToKitchen) sizip fis basilmisken "Mutfaga gonderilemedi"
          // dedirtmesin: pop hatasi yutulur, liste yine yenilenir.
          try {
            if (context.mounted) Navigator.of(context).pop();
          } catch (_) {}
          _loadData(silent: true);
        },
      ),
    );
    if (mounted) _loadData(silent: true);
  }

  Widget _buildSectionTabs() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            if (_quickSaleEnabled) _buildQuickSaleButton(), // 8 Eyl 2026: salonlarin BASINDA
            ..._sections.map((section) {
              final sectionId = _safeInt(section['id']);
              final isSelected = sectionId == _selectedSectionId;
              final color = _parseColor(section['color'] ?? '#16A34A');

              return Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => setState(() => _selectedSectionId = sectionId),
                    borderRadius: BorderRadius.circular(14),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      constraints: const BoxConstraints(minHeight: 56, minWidth: 120),
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                      decoration: BoxDecoration(
                        color: isSelected ? color : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected ? color : const Color(0xFFE2E8F0),
                          width: 1.5,
                        ),
                        boxShadow: isSelected
                            ? [BoxShadow(color: color.withValues(alpha: 0.30), blurRadius: 12, offset: const Offset(0, 4))]
                            : null,
                      ),
                      child: Row(
                        children: [
                          if (!isSelected) ...[
                            Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            section['name'],
                            style: TextStyle(
                              color: isSelected ? Colors.white : const Color(0xFF334155),
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: isSelected ? Colors.white.withValues(alpha: 0.22) : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${section['table_count'] ?? 0}',
                              style: TextStyle(
                                color: isSelected ? Colors.white : const Color(0xFF64748B),
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
            // MASA TAKIP butonu — en sağda, badge overlay'li
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 12, top: 4, bottom: 4),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _openTableTracking,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFEA580C), Color(0xFFDC2626)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.12),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: const Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.track_changes, color: Colors.white, size: 22),
                          SizedBox(width: 10),
                          Text(
                            'MASA TAKİP',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                  if (_pendingItemCount > 0)
                    Positioned(
                      top: -10,
                      right: -10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.amber[700],
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.2),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                        child: Text(
                          'Bekleyen Ürün: $_pendingItemCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTablesGrid(ThemeProvider theme) {
    final tables = _filteredTables;

    if (tables.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.table_restaurant, size: 64, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text(
              (_sections.isEmpty && _quickSaleEnabled) ? 'Salon yok — HIZLI SATIŞ butonunu kullanın' : 'Bu salonda masa yok',
              style: TextStyle(color: Colors.grey[500], fontSize: 18),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final tableCount = tables.length;
        final availableWidth = constraints.maxWidth - 48; // padding
        final availableHeight = constraints.maxHeight - 48;

        // En uygun grid boyutunu bul (tüm masalar ekrana sığmalı)
        int bestCols = 1;
        int bestRows = tableCount;
        double bestCellSize = 0;

        for (int cols = 1; cols <= tableCount; cols++) {
          final rows = (tableCount / cols).ceil();
          final cellWidth = (availableWidth - (cols - 1) * 12) / cols;
          final cellHeight = (availableHeight - (rows - 1) * 12) / rows;
          final cellSize = cellWidth < cellHeight ? cellWidth : cellHeight;

          if (cellSize > bestCellSize) {
            bestCellSize = cellSize;
            bestCols = cols;
            bestRows = rows;
          }
        }

        final cellWidth = (availableWidth - (bestCols - 1) * 12) / bestCols;
        final cellHeight = (availableHeight - (bestRows - 1) * 12) / bestRows;

        return GridView.builder(
          padding: const EdgeInsets.all(24),
          physics: const NeverScrollableScrollPhysics(), // Scroll kapalı
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: bestCols,
            childAspectRatio: cellWidth / cellHeight,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: tables.length,
          itemBuilder: (context, index) {
            final table = tables[index];
            return _buildTableCard(table, theme);
          },
        );
      },
    );
  }

  Widget _buildTableCard(Map<String, dynamic> table, ThemeProvider theme) {
    final isOccupied = table['status'] == 'occupied' || table['current_ticket_id'] != null || table['active_ticket_id'] != null;
    final tableNumber = (table['table_number'] ?? 'M${table['id']}').toString().replaceAll('Masa ', '');
    final totalRaw = table['current_total'];
    final total = totalRaw is num ? totalRaw.toDouble() : double.tryParse(totalRaw?.toString() ?? '') ?? 0.0;
    final openedAt = table['ticket_opened_at'];
    final lastItemAt = table['last_item_at'];
    // 17 Tem 2026: masayı hangi kasa açtı (opened_by_device). null/boş ise satır render edilmez.
    // 13 Ara 2026: "Web-xxxx" yerine "Web - <garson>" / "<kasa> - <garson>" (masa_acan_etiketi.dart).
    final openedByDevice = masaAcanEtiketi(
        table['opened_by_device']?.toString(), table['opened_by_waiter']?.toString());
    final paidRaw = table['paid_total'];
    final paidTotal = paidRaw is num ? paidRaw.toDouble() : double.tryParse(paidRaw?.toString() ?? '') ?? 0.0;
    final unpaidRaw = table['unpaid_total'];
    final unpaidTotal = unpaidRaw is num ? unpaidRaw.toDouble() : double.tryParse(unpaidRaw?.toString() ?? '') ?? 0.0;
    final hasPartialPayment = paidTotal > 0 && unpaidTotal > 0;

    // Bekleme süresi rengi — masada TESLIM EDILMEMIS bekleyen urun varsa,
    // o urunun girilis zamanina gore renk degisir. Tum urunler teslimse normal renk.
    // 0-10 dk yesil (taze), 10-20 dk sari (uyari), 20+ dk kirmizi (gec kaldi).
    final tableId = table['id'] as int?;
    final oldestPending = tableId != null ? _oldestPendingByTable[tableId] : null;
    final hasPending = oldestPending != null;
    final waitSeconds = hasPending ? DateTime.now().difference(oldestPending).inSeconds : 0;
    // 19 May 2026: Mutfaga gitmemis urun var mi (printed=0 olan item)
    final hasUnprinted = tableId != null && _unprintedByTable.contains(tableId);
    // 11 Haz 2026: Fis cikmadi mi (backend print_failed=true, printed=1 olsa bile
    // mutfak fisi timeout/failed). hasUnprinted'tan ayri TURUNCU badge.
    final hasPrintFailed = tableId != null && _printFailedByTable.contains(tableId);

    Color tableBorder;
    Gradient? tableGradient;
    if (!isOccupied) {
      tableBorder = Colors.grey[300]!;
      tableGradient = null;
    } else if (hasPending && waitSeconds >= 1200) {
      tableBorder = const Color(0xFFB91C1C);
      tableGradient = const LinearGradient(
        colors: [Color(0xFFDC2626), Color(0xFFB91C1C)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      );
    } else if (hasPending && waitSeconds >= 600) {
      tableBorder = const Color(0xFFD97706);
      tableGradient = const LinearGradient(
        colors: [Color(0xFFF59E0B), Color(0xFFD97706)],
        begin: Alignment.topLeft, end: Alignment.bottomRight,
      );
    } else {
      // Hic bekleyen yok VEYA bekleyen var ama 10dk altinda -> normal tema rengi
      tableBorder = theme.primaryColor;
      tableGradient = theme.backgroundGradient;
    }

    // 21 Ara 2026: panelde "Isletmede gozuksun" isaretli bugunun rezervasyonu -> "R - AD SOYAD - SAAT"
    final rezEtiket = rezervasyonEtiketi(table);

    return GestureDetector(
      onTap: () => _openTable(table),
      onLongPress: () => _rezervasyonMenusu(table), // 21 Ara 2026: rezervasyon olustur / kaldir (yetkili)
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          // 22 May 2026: Tum metin/padding kutu boyutuna gore olcekleniyor.
          // Bug: Alt katta cok masa olunca kartlar kucuk, sabit font'lar
          // (8/10/14/24) tasiyordu. Olcum: 140px referans width — bunun
          // altinda font'lar kuculur, ustunde olceklenir (max 1.35x).
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          final scale = ((w + h) / 2 / 140).clamp(0.55, 1.35);

          // Olcekli font/padding hesaplari
          double fs(double base) => (base * scale).clamp(7.0, 48.0);
          double sp(double base) => (base * scale).clamp(1.0, 24.0);

          // 13 Ara 2026 MODERN: renk ANLAMLARI aynen (bekleme yesil/sari/kirmizi, mutfaga gitmedi kirmizi
          // cerceve, fis cikmadi turuncu cerceve); yalniz kose/golge/kenar yenilendi.
          final golgeRengi = hasUnprinted
              ? const Color(0xFFDC2626).withValues(alpha: 0.45)
              : (hasPrintFailed
                  ? const Color(0xFFF97316).withValues(alpha: 0.45)
                  : (isOccupied ? tableBorder.withValues(alpha: 0.28) : Colors.black.withValues(alpha: 0.04)));
          final kart = Container(
            decoration: BoxDecoration(
              gradient: isOccupied ? tableGradient : null,
              color: isOccupied ? null : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: hasUnprinted
                    ? const Color(0xFFDC2626)
                    : (hasPrintFailed
                        ? const Color(0xFFF97316)
                        : (isOccupied ? tableBorder : const Color(0xFFE2E8F0))),
                width: (hasUnprinted || hasPrintFailed) ? 2.5 : 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: golgeRengi,
                  blurRadius: isOccupied || hasUnprinted || hasPrintFailed ? 12 : 6,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            padding: EdgeInsets.symmetric(horizontal: sp(4), vertical: sp(6)),
            child: Column(
              mainAxisAlignment: isOccupied ? MainAxisAlignment.start : MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isOccupied) SizedBox(height: sp(4)),
                // Table number (en buyuk)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    tableNumber,
                    maxLines: 1,
                    style: TextStyle(
                      color: isOccupied ? Colors.white : const Color(0xFF0F172A),
                      fontSize: fs(isOccupied ? 24 : 32),
                      fontWeight: FontWeight.w800,
                      height: 1.0,
                    ),
                  ),
                ),
                SizedBox(height: sp(isOccupied ? 4 : 6)),

                // Status badge (Dolu / Bos / MUTFAGA GITMEDI / FIS CIKMADI)
                // Oncelik: hasUnprinted (kirmizi, hic gonderilmemis) > hasPrintFailed
                // (turuncu, gonderildi ama fis cikmadi) > Dolu/Bos.
                Container(
                  padding: EdgeInsets.symmetric(horizontal: sp(8), vertical: sp(2)),
                  decoration: BoxDecoration(
                    color: hasUnprinted
                        ? const Color(0xFFDC2626)
                        : (hasPrintFailed
                            ? const Color(0xFFF97316)
                            : (isOccupied
                                ? Colors.white.withValues(alpha: 0.2)
                                : const Color(0xFFF1F5F9))),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      hasUnprinted
                          ? 'MUTFAĞA GİTMEDİ'
                          : (hasPrintFailed ? 'FİŞ ÇIKMADI' : (isOccupied ? 'Dolu' : 'Boş')),
                      maxLines: 1,
                      style: TextStyle(
                        color: (hasUnprinted || hasPrintFailed || isOccupied)
                            ? Colors.white
                            : const Color(0xFF94A3B8),
                        fontSize: fs(isOccupied ? 10 : 12),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),

                // Total (occupied)
                if (isOccupied) ...[
                  SizedBox(height: sp(3)),
                  if (hasPartialPayment) ...[
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${unpaidTotal.toStringAsFixed(0)} TL',
                        maxLines: 1,
                        style: TextStyle(
                          color: Colors.orange[200],
                          fontSize: fs(14),
                          fontWeight: FontWeight.bold,
                          height: 1.0,
                        ),
                      ),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Ödenen: ${paidTotal.toStringAsFixed(0)} TL',
                        maxLines: 1,
                        style: TextStyle(color: Colors.green[200], fontSize: fs(9), fontWeight: FontWeight.w600),
                      ),
                    ),
                  ] else ...[
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${total.toStringAsFixed(0)} TL',
                        maxLines: 1,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: fs(14),
                          fontWeight: FontWeight.bold,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ],
                ],

                // Açılış + son sipariş + süre (occupied)
                if (isOccupied && openedByDevice != null) ...[
                  SizedBox(height: sp(2)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      openedByDevice,
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: fs(9),
                        fontWeight: FontWeight.w700,
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
                if (isOccupied && openedAt != null) ...[
                  SizedBox(height: sp(2)),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Açılış: ${_formatTime(openedAt)}',
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: fs(9),
                        fontWeight: FontWeight.w600,
                        height: 1.1,
                      ),
                    ),
                  ),
                  if (lastItemAt != null)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Son: ${_formatTime(lastItemAt)}',
                        maxLines: 1,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: fs(9),
                          height: 1.1,
                        ),
                      ),
                    ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _formatDuration(openedAt),
                      maxLines: 1,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: fs(9),
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
          if (rezEtiket == null) return kart;
          // Rozet kartin UST KENARINA oturur (icerigi itmez -> kucuk kartta tasma yok).
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: kart),
              Positioned(
                top: -sp(8),
                left: sp(4),
                right: sp(4),
                child: Center(
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: sp(7), vertical: sp(2)),
                    decoration: BoxDecoration(
                      color: kRezervasyonRenk,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white, width: 1.5),
                      boxShadow: [BoxShadow(color: kRezervasyonRenk.withValues(alpha: 0.35), blurRadius: 6, offset: const Offset(0, 2))],
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        rezEtiket,
                        maxLines: 1,
                        style: TextStyle(color: Colors.white, fontSize: fs(10), fontWeight: FontWeight.w800, height: 1.1),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 21 Ara 2026: masa kartina uzun basinca rezervasyon menusu (yetki: reservation).
  Future<void> _rezervasyonMenusu(Map<String, dynamic> table) async {
    final tableId = (table['id'] as num?)?.toInt();
    if (tableId == null) return;
    // Yetkisizde sessiz: ozellik cogu isletmede kapali, her uzun basista uyari gurultu olurdu.
    if (!rezervasyonYetkisi(widget.apiService, widget.waiter)) return;
    final waiterId = (widget.waiter['id'] as num).toInt();
    final masaAdi = (table['table_number'] ?? 'Masa $tableId').toString();
    final rid = rezervasyonId(table);
    final secim = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(masaAdi, style: const TextStyle(fontWeight: FontWeight.w800))),
          if (rid != null)
            ListTile(
              leading: const Icon(Icons.event_busy, color: Color(0xFFDC2626)),
              title: const Text('Rezervasyonu kaldır'),
              subtitle: Text(rezervasyonEtiketi(table) ?? ''),
              onTap: () => Navigator.of(ctx).pop('kaldir'),
            ),
          ListTile(
            leading: const Icon(Icons.event_available, color: kRezervasyonRenk),
            title: const Text('Rezervasyon oluştur'),
            onTap: () => Navigator.of(ctx).pop('olustur'),
          ),
        ]),
      ),
    );
    if (!mounted || secim == null) return;
    final ok = secim == 'kaldir'
        ? await rezervasyonKaldirDialog(context,
            api: widget.apiService, reservationId: rid!, waiterId: waiterId, etiket: rezervasyonEtiketi(table) ?? '')
        : (await rezervasyonOlusturDialog(context,
                api: widget.apiService, tableId: tableId, waiterId: waiterId, masaAdi: masaAdi)) !=
            null;
    if (ok && mounted) _loadData(silent: true);
  }


  Widget _buildStatusLegend(ThemeProvider theme) {
    // Bekleme threshold'una gore aciklama (0-10 yesil, 10-20 sari, 20+ kirmizi)
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          _buildLegendItem('Bos', _emptyCount, Colors.grey[300]!),
          _buildLegendItem('Yeni (0-10dk)', null, theme.primaryColor),
          _buildLegendItem('Bekliyor (10-20dk)', null, const Color(0xFFF59E0B)),
          _buildLegendItem('Geç Kaldı (20+dk)', null, const Color(0xFFDC2626)),
          _buildLegendItem('Dolu Toplam', _occupiedCount, Colors.grey[600]!),
        ],
      ),
    );
  }

  Widget _buildLegendItem(String label, int? count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
          Text(
            count == null ? label : '$label: $count',
            style: const TextStyle(
              color: Color(0xFF334155),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(String dateStr) {
    try {
      final dt = DateTime.parse(dateStr).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (e) {
      return '';
    }
  }

  // Verilen ISO tarihinden bu yana geçen dakika (UTC parse + lokal compare).
  // Masa rengi threshold'u (10/20 dk) için kullanılır.
  int _minutesSince(String iso) {
    try {
      return DateTime.now().difference(DateTime.parse(iso).toLocal()).inMinutes;
    } catch (_) {
      return 0;
    }
  }

  String _formatDuration(String openedAt) {
    try {
      final opened = DateTime.parse(openedAt).toLocal();
      final now = DateTime.now();
      final diff = now.difference(opened);

      if (diff.inMinutes < 60) {
        return '${diff.inMinutes} dk';
      } else {
        final hours = diff.inHours;
        final mins = diff.inMinutes % 60;
        return '${hours}s ${mins}dk';
      }
    } catch (e) {
      return '';
    }
  }

  Color _parseColor(String colorStr) {
    try {
      // # işaretini kaldır ve parse et
      String hex = colorStr.replaceAll('#', '');
      if (hex.length == 6) {
        hex = 'FF$hex';
      }
      return Color(int.parse(hex, radix: 16));
    } catch (e) {
      print('[Tables] Renk parse hatası: $colorStr - $e');
      return Provider.of<ThemeProvider>(context, listen: false).primaryColor;
    }
  }
}
