import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ek_yazici.dart';
import 'local_db_service.dart';
import 'saatli_fiyat.dart';
import 'kuyruk_hata_sinifi.dart'; // 13 Ara 2026: suruyorUrunKaydiSayaci
import 'connectivity_service.dart';
import 'ikram_rules.dart';
import 'sync_service.dart';
import 'auth_failure_classifier.dart'; // 6 Eyl 2026: yanlis PIN cache silmesin
import 'lan_sync_service.dart';
import 'log_service.dart';
import 'odenmis_iptal_kurali.dart';
import 'istek_olcum.dart';
import 'websocket_service.dart';

/// Cevrimdisi masa takip sorgusu duserse firlatilir. Cagiran ekran son bilinen listeyi
/// KORUR (bos liste = "siparis yok" yanilgisi) ve kullaniciya uyari gosterir.
class CevrimdisiListeHatasi implements Exception {
  final Object neden;
  CevrimdisiListeHatasi(this.neden);
  @override
  String toString() => 'CevrimdisiListeHatasi: $neden';
}

class ApiService {
  static const String defaultBaseUrl = 'https://api.syncresto.com';

  late Dio _dio;
  String? _waiterToken;
  String? _apiKey;
  String _baseUrl = defaultBaseUrl;
  String? _backendUrl;

  String? get backendUrl => _backendUrl;

  void setBackendUrl(String? url) {
    _backendUrl = url;
    _syncService.setBackendUrl(url);
  }

  /// Converts relative image path to full URL using backend URL
  String getImageUrl(String? imagePath) {
    if (imagePath == null || imagePath.isEmpty) return '';
    if (imagePath.startsWith('http')) return imagePath;
    if (_backendUrl == null) return imagePath;
    return '$_backendUrl$imagePath';
  }

  final LocalDbService _localDb = LocalDbService();
  final ConnectivityService _connectivity = ConnectivityService();
  final SyncService _syncService = SyncService();
  final LogService _logService = LogService();
  // 16 May 2026: panel socket id'sini almak için (X-Socket-Id header)
  final WebSocketService _webSocketService = WebSocketService();

  bool get isOnline => _connectivity.isOnline;

  ApiService() {
    _initDio();
    // 13 Ara 2026 (K2/Fable 5): kuyruktaki kapanis, kaydi suren ekleme bitmeden gonderilmesin.
    suruyorUrunKaydiSayaci = () => _suruyorUrunKayitlari.length;
  }

  void _initDio() {
    _dio = Dio(BaseOptions(
      baseUrl: _baseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'Content-Type': 'application/json',
        // 8 Eyl 2026 HIZLI SATIS (Fable Y2): sunucu (panel-direct/tables.js) hizli-satis salonunu ve
        // gizli masayi YALNIZ bu header gelince doner -> eski POS surumleri + WebPOS hic gormez.
        'X-POS-Quick-Sale': '1',
      },
    ));

    // 19 May 2026: IPv4 force — IPv6 lookup OK + connect timeout sorunu icin.
    // HttpOverrides.global main.dart'ta global olarak set ediliyor; burada
    // ayrica koruma katmani olarak adapter override (eger HttpOverrides
    // herhangi bir nedenle calismazsa fallback).
    try {
      (_dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        return HttpClient()..connectionTimeout = const Duration(seconds: 10);
      };
    } catch (e) {
      if (kDebugMode) print('[API] adapter override skip: $e');
    }

    _dio.interceptors.add(IstekOlcum()); // istek suresi olcumu (5 dk ozet + yavas istek)
    // 26 Eki 2026 (Fable O3): baglanti hatasi alan gercek istek -> hemen yoklama (gercek kesinti hizli tespit).
    _dio.interceptors.add(InterceptorsWrapper(onError: (e, handler) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.receiveTimeout) {
        try {
          ConnectivityService().agHatasiGoruldu();
        } catch (_) {}
      }
      handler.next(e);
    }));
    _dio.interceptors.add(LogInterceptor(
      requestBody: false,
      responseBody: false,
      requestHeader: false,
      responseHeader: false,
      error: true,
      logPrint: (obj) { if (kDebugMode) print('[API] $obj'); },
    ));
  }

  void setBaseUrl(String url) {
    _baseUrl = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
    // 31 Tem 2026 — CAPRAZ-KIRACI FIX. Eskiden burada _initDio() YENI bir Dio nesnesi
    // yaratiyordu. Oysa Dio nesnesi bir kez PAYLASILIYOR: SyncService (api_service:114),
    // ayrica LicenseService/LogService/VersionService (initial_sync_screen:63-65). Yeni nesne
    // uretilince o servisler ESKI nesneyi -> ESKI KIRACININ X-API-Key'ini tutmaya devam
    // ediyordu. Sonuc (Dora'da canli yakalandi): kasa Dora anahtariyla acikken SyncService'in
    // 5 dakikalik backgroundCacheUpdate'i /api/pos/products'i IZABELLA anahtariyla cekip
    // 316 Izabella urununu Dora'nin urun cache'ine yaziyordu; lisans karti da Izabella
    // gorunuyordu. Cozum: nesneyi DEGISTIRME, ayni ornegin baseUrl'unu guncelle — tum
    // tutucular otomatik olarak dogru anahtari kullanir. Interceptor'lar da korunur.
    _dio.options.baseUrl = _baseUrl;
    _connectivity.setProbeBaseUrl(_baseUrl); // 6 Tem 2026 (Adim 8): probe hedefini de guncelle
    if (_apiKey != null) {
      _dio.options.headers['X-API-Key'] = _apiKey;
    }
    if (_waiterToken != null) {
      _dio.options.headers['Authorization'] = 'Bearer $_waiterToken';
    }
  }

  void setApiKey(String apiKey) {
    _apiKey = apiKey;
    _dio.options.headers['X-API-Key'] = apiKey;
  }

  // 12 Haz 2026: WebposPrintService poll guard — API key set edilmeden
  // polling baslamasin (setup ekranindayken 5sn'de bir 401 spam onleme).
  bool get hasApiKey => _apiKey != null;

  Dio get dio => _dio;

  Future<void> initOfflineServices() async {
    await _localDb.init();
    // 6 Tem 2026 (offline fix Adim 8): probe hedefini connectivity init'ten ONCE ver
    // (init icinde ilk probe calisir). baseUrl = api.syncresto.com -> GET /health test edilir.
    _connectivity.setProbeBaseUrl(_baseUrl);
    await _connectivity.init();
    _syncService.init(_dio);

    // Secret backfill: mevcut kurulu kasalar setup'i tekrar yapmaz -> LAN secret'i validate'ten hic almadi.
    // Key var + secret yok + online ise sessizce bir kez validate-key yap (secret doldurulur, LAN baslar).
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasSecret = (prefs.getString('pos_lan_tenant_secret') ?? '').isNotEmpty;
      // 17 Tem 2026: cihaz adı da yoksa backfill tetikle (mevcut kurulu kasalar validate'i
      // tekrar yapmadan 'hangi kasa açtı' adını alsın).
      final hasDeviceName = (prefs.getString('pos_device_display_name') ?? '').isNotEmpty;
      if (_apiKey != null && (!hasSecret || !hasDeviceName) && _connectivity.isOnline) {
        // 5sn cap — init'in 8sn timeout'unu yeme; basarisizsa sonraki acilista tekrar denenir.
        await validateApiKey(_apiKey!).timeout(const Duration(seconds: 5), onTimeout: () => {});
      }
    } catch (e) {
      print('[API] LAN secret backfill atlandi (guvenli): $e');
    }

    // 7 Tem 2026 (LAN-senkron Faz 0): flag + device_id oku. Flag KAPALI (default) ise hicbir sey
    // yapmaz — mevcut akis aynen. device_id yoksa (henuz validateApiKey olmadi) graceful.
    try {
      await LanSyncService().init();
    } catch (e) {
      print('[API] LanSync init atlandi (guvenli): $e');
    }

    // Online ise cache'i guncelle
    if (_connectivity.isOnline) {
      await _syncService.refreshCache();
    }
  }

  void setWaiterToken(String token) {
    _waiterToken = token;
    _dio.options.headers['Authorization'] = 'Bearer $token';
  }

  void clearWaiterToken() {
    _waiterToken = null;
    _dio.options.headers.remove('Authorization');
  }

  // =============================================
  // API Key Validation
  // =============================================

  Future<Map<String, dynamic>> validateApiKey(String apiKey, {bool force = false}) async {
    try {
      setApiKey(apiKey);

      // Device ID oluştur (cihaza özgü)
      final deviceId = await _getDeviceId();
      final deviceName = await _getDeviceName();

      final body = <String, dynamic>{
        'device_id': deviceId,
        'device_name': deviceName,
      };
      if (force) body['force'] = true;

      final response = await _dio.post('/api/pos/validate-key', data: body);

      if (response.data['valid'] == true) {
        // LAN tenant-secret'i HER validate'te kaydet (setup + backfill). LanSync ayni pref'ten okur.
        final lanSecret = response.data['lan_tenant_secret'];
        if (lanSecret is String && lanSecret.isNotEmpty) {
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('pos_lan_tenant_secret', lanSecret);
          } catch (_) {}
        }
        // 17 Tem 2026: kasanın görünen adını kaydet. Mustafa kuralı: key OLUŞTURULURKEN verilen ad
        // (key_name) ÖNCELİKLİ (backend device_display_name = keyName ?? deviceName önceliğiyle döner;
        // eski backend bunu döndürmezse key_name'e düş). Offline "hangi kasa açtı" için.
        final devName = response.data['device_display_name'] ??
            response.data['key_name'] ??
            response.data['device_name'];
        if (devName is String && devName.isNotEmpty) {
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('pos_device_display_name', devName);
          } catch (_) {}
        }
        return response.data;
      }
      return {
        'valid': false,
        'error': response.data['error'] ?? 'Gecersiz API Key',
      };
    } on DioException catch (e) {
      // 409 = Başka cihazda kullanılıyor
      if (e.response?.statusCode == 409) {
        final data = e.response?.data;
        return {
          'valid': false,
          'error': 'DEVICE_CONFLICT',
          'message': data?['message'] ?? 'Bu API key baska bir cihazda kullanilmaktadir',
          'existing_device': data?['existing_device'] ?? 'Bilinmeyen Cihaz',
          'can_force': data?['can_force'] == true,
        };
      }
      // 19 May 2026: DETAYLI hata bilgisi UI'ya — kullanici sahada ne oldugunu
      // gorsun. Yoksa "Baglanti hatasi" generic mesaji root cause'u gizliyor.
      final detail = _formatDioErrorDetail(e);
      return {
        'valid': false,
        'error': e.response?.data?['error'] ?? detail,
        'detail': detail,
      };
    } catch (e, st) {
      // Dio disi exception (Socket, FormatException vs)
      if (kDebugMode) print('[API] validate-key exception: $e\n$st');
      return {
        'valid': false,
        'error': 'Beklenmeyen hata: ${e.runtimeType}: $e',
        'detail': '$e',
      };
    }
  }

  String _formatDioErrorDetail(DioException e) {
    final parts = <String>[];
    parts.add('Dio: ${e.type.name}');
    if (e.response != null) {
      parts.add('HTTP ${e.response!.statusCode}');
    }
    if (e.error != null) {
      parts.add('${e.error.runtimeType}: ${e.error}');
    }
    if (e.message != null && e.message!.isNotEmpty) {
      parts.add(e.message!);
    }
    final raw = parts.join(' | ');
    return raw.length > 250 ? raw.substring(0, 250) : raw;
  }

  Future<String> _getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString('pos_device_id');
    if (id == null) {
      // Platform bilgisi + unique ID
      final info = await DeviceInfoPlugin().deviceInfo;
      final raw = '${info.data['systemName'] ?? Platform.operatingSystem}:${info.data['model'] ?? 'unknown'}:${DateTime.now().microsecondsSinceEpoch}';
      id = sha256.convert(utf8.encode(raw)).toString().substring(0, 32);
      await prefs.setString('pos_device_id', id);
    }
    return id;
  }

  Future<String> _getDeviceName() async {
    try {
      final info = await DeviceInfoPlugin().deviceInfo;
      return '${info.data['computerName'] ?? info.data['model'] ?? Platform.operatingSystem}';
    } catch (_) {
      return Platform.operatingSystem;
    }
  }

  // =============================================
  // Waiter Auth (Offline destekli)
  // =============================================

  Future<Map<String, dynamic>> waiterLogin(String pin) async {
    // Oncelikle online dene
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.post('/api/pos/waiters/login', data: {
          'pin': pin,
        });

        // Basarili ise garsonu cache'le
        if (response.data['success'] == true && response.data['waiter'] != null) {
          await _syncService.cacheWaiter(response.data['waiter']);
          _logService.logLogin(
            response.data['waiter']['id'] as int? ?? 0,
            response.data['waiter']['name'] as String? ?? 'Bilinmeyen',
          );
        } else {
          _logService.warning(LogType.login, 'Basarisiz giris denemesi (online)');
        }

        return response.data;
      } on DioException catch (e) {
        // 401/403 — offline'a fallback YAPMA. 6 Eyl 2026 FIX: ESKİDEN her 401/403 "API key geçersiz"
        // sayılıp TÜM cache (print_queue/local_tickets/sync_queue/cached_*) siliniyordu; oysa 69/69
        // olay yanlış PIN'di (401 {error:'Gecersiz PIN'}). Artık AuthFailureClassifier: cache
        // YALNIZ açık API-key/lisans reddinde silinir; yanlış PIN ve bilinmeyen gövde (HTML/proxy) KORUR.
        final statusCode = e.response?.statusCode;
        if (statusCode == 401 || statusCode == 403) {
          final body = e.response?.data;
          final kind = AuthFailureClassifier.classify(statusCode, body);
          if (kind == AuthFailureKind.wrongPin) {
            _logService.warning(LogType.login, 'Basarisiz giris denemesi (online, yanlis PIN)');
            return {'success': false, 'error': AuthFailureClassifier.userMessage(kind, statusCode, body)};
          }
          if (AuthFailureClassifier.shouldWipeCache(kind)) {
            print('[API] API key gecersiz veya pasif: $statusCode');
            _logService.error(LogType.login, 'API key gecersiz veya pasif', details: {
              'status': statusCode,
              'error': body is Map ? body['error'] : AuthFailureClassifier.bodySnippet(body),
              'kind': kind.name,
            });
            // Cache'i temizle - kullanıcı artık bu cihazı kullanamaz (gerçek key/lisans reddi)
            await _syncService.clearAllCache();
            return {
              'success': false,
              'error': AuthFailureClassifier.userMessage(kind, statusCode, body),
              'api_key_invalid': true,
            };
          }
          // unknown: sunucu 401/403 dedi ama gövde API key/lisans belirtmiyor → cache KORUNUR.
          _logService.warning(LogType.login, 'Giris reddedildi (bilinmeyen 401/403 govdesi) — cache KORUNDU', details: {
            'status': statusCode,
            'body': AuthFailureClassifier.bodySnippet(body),
          });
          return {'success': false, 'error': AuthFailureClassifier.userMessage(kind, statusCode, body)};
        }

        // Network hatasi - offline dene
        print('[API] Online login basarisiz (network), offline deneniyor: ${e.message}');
        _logService.warning(LogType.login, 'Online login basarisiz, offline deneniyor', details: {'error': e.message});
      }
    }

    // Offline login - cache'den kontrol et
    print('[API] Offline login deneniyor...');
    final cachedWaiter = await _syncService.getCachedWaiterByPin(pin);

    if (cachedWaiter != null) {
      print('[API] Offline login basarili: ${cachedWaiter['name']}');
      _logService.logLogin(
        cachedWaiter['id'] as int? ?? 0,
        cachedWaiter['name'] as String? ?? 'Bilinmeyen',
      );
      _logService.info(LogType.login, 'Offline giris basarili', details: {'waiter': cachedWaiter['name']});
      return {
        'success': true,
        'waiter': cachedWaiter,
        'offline': true,
      };
    }

    _logService.warning(LogType.login, 'Basarisiz giris denemesi', details: {'offline': !_connectivity.isOnline});
    return {
      'success': false,
      'error': _connectivity.isOnline
          ? 'Giris basarisiz'
          : 'Internet yok ve bu PIN onceden giris yapmamis',
    };
  }

  // =============================================
  // Tables (Offline destekli)
  // =============================================

  Future<List<dynamic>> getSections() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/tables/sections');
        // Cache'e kaydet
        await _localDb.cacheSections(List<Map<String, dynamic>>.from(response.data));
        return response.data;
      } on DioException catch (e) {
        print('[API] Online sections basarisiz: ${e.message}');
      }
    }

    // Offline - cache'den getir
    print('[API] Sections cache\'den yukleniyor...');
    return await _localDb.getCachedSections();
  }

  Future<List<dynamic>> getTables() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/tables');
        final serverTables = List<Map<String, dynamic>>.from(response.data);

        // Cache'e kaydet
        await _localDb.cacheTables(serverTables);

        // Online modda server verisi doğrudur, offline merge yapma
        return serverTables;
      } on DioException catch (e) {
        print('[API] Online tables basarisiz: ${e.message}');
      }
    }

    // Offline - cache'den getir + offline degisiklikleri (offline acilan/kapatilan masa) birlestir.
    // 6 Tem 2026: mergeTablesWithOfflineChanges olu koddu (hicbir yerden cagrilmiyordu) -> offline
    // acilan masa cache'te occupied yazili olsa bile UI'da yesil kalabiliyordu. Simdi getCachedTables
    // uzerine getOfflineOpenTableIds/getOfflineClosedTableIds bindiriliyor. Kolon semasi getCachedTables
    // ile AYNI (merge sadece status/current_ticket_id degistirir), _buildTableCard bozulmaz.
    // NOT: SADECE offline dalda -> online modda server otoriter (commit 5b4cdc4 karari korunur).
    print('[API] Tables cache\'den yukleniyor (offline merge ile)...');
    final cachedTables = await _localDb.getCachedTables();
    return await _localDb.mergeTablesWithOfflineChanges(cachedTables);
  }

  // Online olunca masa durumlarını sunucudan yenile
  Future<void> refreshTablesFromServer() async {
    if (!_connectivity.isOnline) return;

    try {
      final response = await _dio.get('/api/pos/tables');
      await _localDb.cacheTables(List<Map<String, dynamic>>.from(response.data));
      print('[API] Masa durumları server\'dan güncellendi');
    } catch (e) {
      print('[API] Masa güncelleme hatası: $e');
    }
  }

  // =============================================
  // Products & Categories (Offline destekli)
  // =============================================

  Future<List<dynamic>> getCategories() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/categories');
        // Cache'e kaydet
        await _localDb.cacheCategories(List<Map<String, dynamic>>.from(response.data));
        return response.data;
      } on DioException catch (e) {
        print('[API] Online categories basarisiz: ${e.message}');
      }
    }

    // Offline - cache'den getir
    print('[API] Categories cache\'den yukleniyor...');
    return await _localDb.getCachedCategories();
  }

  Future<List<dynamic>> getProducts() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/products');
        await _localDb.cacheProducts(List<Map<String, dynamic>>.from(response.data));
        _hamUrunler = response.data as List;
        return _flashUygula(_hamUrunler!, await _bugunkuFlash(ag: true));
      } on DioException catch (e) {
        if (kDebugMode) print('[API] Online products basarisiz: ${e.message}');
      }
    }
    _hamUrunler = await _localDb.getCachedProducts();
    return _flashUygula(_hamUrunler!, await _bugunkuFlash(ag: false));
  }

  // Cache-first (UI aninda yuklensin)
  Future<List<dynamic>> getCachedCategories() async => await _localDb.getCachedCategories();
  Future<List<dynamic>> getCachedProducts() async {
    _hamUrunler = await _localDb.getCachedProducts();
    return _flashUygula(_hamUrunler!, await _bugunkuFlash(ag: false));
  }

  /// 25 Ara 2026: son okunan ASIL fiyatli liste; indirimli saat baslayinca/bitince ag ve SQLite'a gitmeden yeniden fiyatlanir.
  List<dynamic>? _hamUrunler;
  Future<List<dynamic>> urunleriYenidenFiyatla() async =>
      _hamUrunler == null ? getCachedProducts() : _flashUygula(_hamUrunler!, await _bugunkuFlash(ag: false));

  // =============================================
  // 21 Ara 2026 FLASH KASADA ("isletmede de gecerli")
  // Gunun flash urunu (panelde "isletmede de gecerli" isaretli) kasada indirimli fiyatla satilir. Liste tarihiyle
  // (TR gunu) cached_settings '_pos_flash'ta tutulur; YALNIZ ayni gun uygulanir (cevrimdisi gece yarisi gecse eski
  // fiyat kullanilmaz). Uygulama: bellekteki urun kopyasinda restaurant_price = flash fiyati (SQLite onbellegine
  // ASIL fiyat yazilir) -> fiyat okuyan tum yollar (varyant, ek, kalem duzenleme) ayni fiyati gorur; kalem eklendigi an
  // fiyat kilitlenir. Tartili urun flash olmaz (sunucu da dondurmez).
  // =============================================
  static Map<String, dynamic>? _flashBellek;
  static DateTime? _flashSonCekim;

  static String trBugun() {
    final t = DateTime.now().toUtc().add(const Duration(hours: 3));
    return '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }

  Future<Map<int, Map<String, dynamic>>> _bugunkuFlash({required bool ag}) async {
    final simdi = DateTime.now();
    if (ag && _connectivity.isOnline &&
        (_flashSonCekim == null || simdi.difference(_flashSonCekim!).inSeconds.abs() >= 290 || _flashBellek?['tarih'] != trBugun())) {
      try {
        final r = await _dio.get('/api/pos/flash',
            options: Options(receiveTimeout: const Duration(seconds: 4), sendTimeout: const Duration(seconds: 4)));
        if (r.data is Map && r.data['success'] == true) {
          final yeni = Map<String, dynamic>.from(r.data as Map);
          // 25 Ara 2026: sunucu saatli tanimlari okuyamadiysa alan gelmez -> eldeki korunur (fiyat sessizce yukselmesin)
          if (yeni['saatli'] is! List && _flashBellek?['saatli'] is List) yeni['saatli'] = _flashBellek!['saatli'];
          final sm = yeni['sunucu_ms'];
          if (sm is num) yeni['saat_farki_ms'] = sm.toInt() - DateTime.now().millisecondsSinceEpoch;
          _flashBellek = yeni;
          _flashSonCekim = simdi;
          try { await _localDb.cacheSettings({'_pos_flash': _flashBellek}); } catch (_) {}
        }
      } catch (e) {
        if (kDebugMode) print('[API] flash alinamadi: $e');
      }
    }
    if (_flashBellek == null) {
      try {
        final d = await _localDb.getCachedSettingJson('_pos_flash');
        if (d is Map) _flashBellek = Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    final f = _flashBellek;
    if (f == null || f['tarih'] != trBugun() || f['urunler'] is! List) return const {};
    final sonuc = <int, Map<String, dynamic>>{};
    for (final u in (f['urunler'] as List).whereType<Map>()) {
      final id = int.tryParse('${u['product_id']}');
      final fiyat = double.tryParse('${u['flash_price']}');
      if (id != null && fiyat != null && fiyat > 0) sonuc[id] = Map<String, dynamic>.from(u);
    }
    return sonuc;
  }

  /// 21 Ara 2026 (Fable 7 B-O6): urunun restoran kanalinda EKSI farkli varyanti var mi (or. "Res -940" baz-sifirlama).
  /// Flash yalniz bazi dusurdugu icin bu urunlerde flash uygulanmaz (web pos-flash.js ile ayni kural).
  static bool eksiVaryantliMi(Map p) {
    dynamic v = p['variants'];
    if (v is String) { try { v = jsonDecode(v); } catch (_) { return false; } }
    if (v is! List) return false;
    for (final x in v) {
      if (x is! Map) continue;
      final m = x['restaurant_modifier'] ?? x['price_modifier'];
      final d = m is num ? m.toDouble() : double.tryParse('${m ?? ''}');
      if (d != null && d < 0) return true;
    }
    return false;
  }

  // 25 Ara 2026 INDIRIMLI SAATLER URUN FIYATINDA (saatli_fiyat.dart). Saat, sunucu saatine gore duzeltilir (kasa bilgisayarinin
  // saati yanlis olabilir). Tanimlar cevrimdisi da gecerli: aralik ve tarih kasada denetlenir.
  static List<Map> _saatliGecerli() {
    final fark = _flashBellek?['saat_farki_ms'];
    return SaatliFiyat.gecerli(_flashBellek?['saatli'],
        saat().add(Duration(milliseconds: fark is num ? fark.toInt() : 0)));
  }

  /// Yalniz testte degistirilir (indirimli saatin bitisi acik ekranda denenir).
  static DateTime Function() saat = DateTime.now;
  static void testKampanyaBellegi(Map<String, dynamic>? b) => _flashBellek = b;
  static List<dynamic> testFiyatla(List<dynamic> u) => fiyatla(u, const {}, _saatliGecerli());

  /// Su anki kampanya fiyatlarinin imzasi (flash gunu + gecerli indirimli saatler). Degisirse urunler yeniden okunur.
  /// Isletme degisince (setup) eski isletmenin kampanya tanimlari yenisinin urunlerine UYGULANMASIN.
  static void kampanyaBelleginiSifirla() { _flashBellek = null; _flashSonCekim = null; _kampanyaOnbellek = const []; }

  /// Urun fiyatina islenen indirimli saat kampanyasi mi (cevrimdisi indirim penceresinde ikinci kez sunulmasin).
  static bool saatliKampanyaMi(dynamic id) {
    final l = _flashBellek?['saatli'];
    return l is List && l.whereType<Map>().any((k) => '${k['id']}' == '$id');
  }

  /// Duzenlenen kalemin KENDI fiyat kuraliyla urun (SaatliFiyat.kalemUrunu). Eksi varyantli urun kampanya fiyati hic almaz.
  static Map<String, dynamic> kalemUrunu(Map urun, double kalemBazi) => eksiVaryantliMi(urun)
      ? Map<String, dynamic>.from(urun)
      : SaatliFiyat.kalemUrunu(urun, kalemBazi, _flashBellek?['saatli'], _flashBellek?['urunler']);

  static String fiyatImzasi() {
    final f = _flashBellek;
    final flash = (f != null && f['tarih'] == trBugun() && f['urunler'] is List)
        ? (f['urunler'] as List).whereType<Map>().map((u) => '${u['product_id']}:${u['flash_price']}:${u['varyant']}').join(',') : '';
    return '$flash#${SaatliFiyat.imza(_saatliGecerli())}';
  }

  /// Acik satis ekrani icin: kampanya tanimlarini sunucudan tazeler (5 dk'da birden sik istek atmaz).
  Future<void> kampanyaFiyatlariniTazele() async => _bugunkuFlash(ag: true);

  List<dynamic> _flashUygula(List<dynamic> urunler, Map<int, Map<String, dynamic>> flash) => fiyatla(urunler, flash, _saatliGecerli());

  /// Saf hesap (test edilebilir): flash + su an gecerli indirimli saatler urun kopyalarina islenir.
  static List<dynamic> fiyatla(List<dynamic> urunler, Map<int, Map<String, dynamic>> flash, List<Map> saatli) {
    if (flash.isEmpty && saatli.isEmpty) return urunler;
    return urunler.map((p) {
      if (p is! Map) return p;
      final tarti = p['is_weighable'] == true || p['is_weighable'] == 1;
      Map<String, dynamic>? f = flash[int.tryParse('${p['id']}')];
      final k = saatli.isEmpty ? null : SaatliFiyat.urunIcin(saatli, p);
      if (k != null) {
        final r = double.tryParse('${p['restaurant_price']}');
        final taban = (r != null && r != 0) ? r : (double.tryParse('${p['price']}') ?? 0);
        final sf = SaatliFiyat.fiyat(taban, k);
        final ff = (f == null || tarti) ? null : double.tryParse('${f['flash_price']}'); // tartilida flash yok, indirimli saat gecerli
        // ikisi birden varsa ucuz olan (toplanmaz)
        if (sf > 0 && sf < taban && (ff == null || sf < ff || (sf == ff && k['varyant'] == true && f?['varyant'] != true))) {
          f = {'flash_price': sf, 'discount_percent': k['yuzde'], 'saatli': true, 'varyant': k['varyant'] == true};
        }
      }
      if (f == null) return p;
      if (tarti && f['saatli'] != true) return p; // tartili urunde yalniz indirimli saat: kg fiyati duser (sunucu ayni hesabi yapar)
      if (!tarti && eksiVaryantliMi(p)) return p; // Fable 7 B-O6: flash baz - eksi varyant farki eksi/0 fiyat uretmesin
      final yf = double.tryParse('${f['flash_price']}');
      return yf == null ? p : SaatliFiyat.uygula(p, yf, f['discount_percent'], varyant: f['varyant'] == true, saatli: f['saatli'] == true);
    }).toList();
  }

  // =============================================
  // Tickets (Adisyonlar) - Offline destekli
  // =============================================

  /// [forceOffline] (8 Eyl 2026, hizli satis / Fable E2): bu masada sunucuya gitmemis close/void
  /// varken sunucuya SORMADAN yerel adisyon ac (createLocalTicket priorClose zinciri sirayi korur).
  /// [offlineFallbackOn400] (Fable Y1): false ise sunucu 400 'zaten acik adisyon' dondugunde offline
  /// create YAPMAZ, {'success':false,'already_open':true,...} doner (baska kasanin adisyonuna sessiz
  /// merge onlenir). Varsayilanlar bugunku davranisin BIREBIR aynisi.
  Future<Map<String, dynamic>> openTicket({
    required int tableId,
    required int waiterId,
    int customerCount = 1,
    bool forceOffline = false,
    bool offlineFallbackOn400 = true,
  }) async {
    final lan = LanSyncService();
    if (lan.enabled) {
      final canWrite = await lan.claimTable(tableId);
      if (!canWrite) {
        return {'success': false, 'lan_denied': true, 'error': 'Masa baska kasada acik'};
      }
    }
    if (_connectivity.isOnline && !forceOffline) {
      try {
        final response = await _dio.post('/api/pos/tickets/open', data: {
          'table_id': tableId,
          'waiter_id': waiterId,
          'customer_count': customerCount,
        });
        if (response.data['success'] == true) {
          _logService.logAction('Masa acildi (online)', details: {
            'table_id': tableId,
            'ticket_id': response.data['ticket_id'],
            'waiter_id': waiterId,
          });
        }
        return response.data;
      } on DioException catch (e) {
        print('[API] Online openTicket basarisiz: ${e.message}');
        _logService.warning(LogType.action, 'Online masa acma basarisiz', details: {'table_id': tableId, 'error': e.message});
        if (!offlineFallbackOn400 && e.response?.statusCode == 400) {
          // Hizli satis: sunucu 'bu masada zaten acik adisyon var' dedi -> offline create ile
          // baska kasanin adisyonuna merge OLMASIN. LAN kirasi alindiysa geri birak.
          if (lan.enabled) {
            try { await lan.releaseTable(tableId); } catch (_) {}
          }
          final data = e.response?.data;
          return {
            'success': false,
            'already_open': true,
            'error': (data is Map && data['error'] != null) ? data['error'].toString() : 'Bu masada zaten acik adisyon var',
            'ticket_id': (data is Map) ? data['ticket_id'] : null,
          };
        }
      }
    }

    // Offline - local'de olustur ve sync queue'ya ekle
    print('[API] Offline ticket olusturuluyor...');

    // Masa numarasını bul
    final tables = await _localDb.getCachedTables();
    final table = tables.firstWhere(
      (t) => t['id'] == tableId,
      orElse: () => {'table_number': tableId.toString()},
    );
    final tableNumber = table['table_number']?.toString() ?? tableId.toString();

    final lanOwner = lan.enabled ? lan.deviceId : null;
    // 17 Tem 2026: offline açılan masa bu kasanın adıyla işaretlenir (sync sonrası backend
    // req.tenant'tan authoritative yazar, aynı kasa olduğu için tutarlı).
    String? openedByDevice;
    try {
      final prefs = await SharedPreferences.getInstance();
      openedByDevice = prefs.getString('pos_device_display_name');
    } catch (_) {}
    final localTicketId = await _localDb.createLocalTicket(
      tableId: tableId,
      waiterId: waiterId,
      customerCount: customerCount,
      tableNumber: tableNumber,
      ownerDeviceId: lanOwner,
      leaseTtlMs: lanOwner != null ? LanSyncService.leaseTtl.inMilliseconds : null,
      openedByDevice: openedByDevice,
    );

    // Oluşturulan ticket'ı getir
    final ticket = await _localDb.getLocalTicket(localTicketId);

    _logService.logAction('Masa acildi (offline)', details: {
      'table_id': tableId,
      'table_number': tableNumber,
      'local_ticket_id': localTicketId,
      'waiter_id': waiterId,
    });

    return {
      'success': true,
      'ticket_id': localTicketId,
      'ticket_number': ticket?['ticket_number'] ?? 'OFFLINE-$tableNumber',
      'offline': true,
      'offline_permissions': ticket?['offline_permissions'],
    };
  }

  Future<Map<String, dynamic>?> getTableTicket(int tableId) async {
    // 8 Eyl 2026 (Fable E-1/O-1, HIZLI SATIS): bu masada OFFLINE OLUSTURULMUS ve HENUZ sunucuya gitmemis
    // (server_id NULL + create sync bekleyen) acik adisyon varsa ONU dondur. Sunucuya sorarsak ya bayat
    // (kapanisi gitmemis) eski adisyon gelir ya 404 -> ekran yanlis adisyonu gosterir, kalem cift eklenir /
    // yeni online adisyon acilip merge olur. Normal masalarda da ayni sinif acigi kapatir. Sync tamamlaninca
    // server_id dolar -> bu dal atlanir, bugunku online akis aynen.
    try {
      final localOpen = await _localDb.getLocalTicketByTable(tableId);
      if (localOpen != null && localOpen['status'] == 'open' && localOpen['server_id'] == null) {
        final localId = (localOpen['local_id'] ?? localOpen['id']) as int;
        if (await _localDb.hasPendingSyncForTicket(localId)) {
          return _formatLocalTicket(localOpen);
        }
      }
    } catch (e) {
      print('[API] getTableTicket yerel-oncelik kontrolu atlandi: $e');
    }
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/tickets/table/$tableId');
        // 6 Tem 2026 (offline fix Adim 3): online acilan ticket'i item'lariyla lokale MIRROR et
        // ki internet gidince bu masaya da offline mutfak fisi basilabilsin + adisyon gorulsun.
        // Mirror sadece server_id'li kaydi yonetir, offline-olusturulan (sync bekleyen) ticket'a
        // dokunmaz. Print akisina dokunmaz (sadece lokal cache doldurur). Hata olursa online
        // akis ETKILENMEZ (best-effort try/catch).
        try {
          final t = response.data is Map ? response.data['ticket'] : null;
          if (t is Map<String, dynamic>) {
            await _localDb.upsertServerTicket(t);
          }
        } catch (mirrorErr) {
          print('[API] Ticket mirror atlandi (online akis etkilenmedi): $mirrorErr');
        }
        // 21 Ara 2026 (Fable K2): kuyrukta bu adisyonun parcali odeme/bolme kaydi bekliyorsa sunucu kopyasi BAYAT
        // (cevrimdisi odenen kalem odenmemis gorunur -> iki kez tahsil). Kuyruk bitene kadar yerel ayna gosterilir.
        try {
          final t = response.data is Map ? response.data['ticket'] : null;
          final sid = t is Map ? t['id'] : null;
          if (sid is int) {
            final yerel = await _localDb.getLocalTicketByServerId(sid);
            final lid = yerel?['local_id'] as int?;
            if (lid != null && await _localDb.bekleyenOdemeBolmeVar(lid)) {
              final tam = await _localDb.getLocalTicket(lid);
              if (tam != null) {
                // Fable 2. tur Y4: sunucu adisyonunun alanlari (indirim dokumu vb.) korunur, yalniz KALEMLER yerel aynadan;
                // kalem id'si sunucu id'si (varsa) -> cevrimici kalem islemleri (not/adet/ikram/tasima) dogru kaleme gider.
                // Sunucuda henuz olmayan (cevrimdisi bolunmus) parca yerel id'yle kalir; 'local_id' anahtari pencereyi yerel yola alir.
                final kalemler = [
                  for (final i in ((tam['items'] as List?) ?? const []).whereType<Map>())
                    {...Map<String, dynamic>.from(i), 'id': i['server_id'] ?? i['local_id']},
                ];
                final sunucuT = Map<String, dynamic>.from(t as Map);
                sunucuT['items'] = kalemler;
                sunucuT['local_id'] = lid;
                return {...Map<String, dynamic>.from(response.data as Map), 'ticket': sunucuT};
              }
            }
          }
        } catch (e) {
          print('[API] bekleyen odeme/bolme kontrolu atlandi: $e');
        }
        return response.data;
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          // Server'da ticket yok - local'deki açık ticket'ı da kapat.
          final localTicket = await _localDb.getLocalTicketByTable(tableId);
          if (localTicket != null && localTicket['status'] == 'open') {
            final localId = (localTicket['local_id'] ?? localTicket['id']) as int;
            // 🔴 7 Tem (Fable KRİTİK): create-sync'i HÂLÂ kuyrukta bekleyen offline masayı
            // KAPATMA. Reconnect penceresinde backend henüz görmediği için 404 döner; kapatırsak
            // masa lokalde kapanır ama create sonra push edilip server'da HAYALET açık ticket kalır
            // = ciro kaybı. Sadece bekleyen sync YOKSA (gerçekten kapanmış) kapat.
            final hasPending = await _localDb.hasPendingSyncForTicket(localId);
            if (!hasPending) {
              print('[API] Server\'da ticket yok, local ticket kapatılıyor...');
              await _localDb.markTicketAsSynced(localId);
            } else {
              print('[API] Masa $tableId 404 ama create-sync bekliyor, kapatma ATLANDI');
            }
          }
          // 6 Tem 2026 (offline fix Adim 3): masa kapandi (server'da ticket yok) -> bu masanin
          // MIRROR'lanmis (server_id'li, sync BEKLEMEYEN) kayitlarini sil ki lokal DB sismesin.
          // Offline-olusturulan (server_id NULL) veya pending-sync kayitlara DOKUNMAZ.
          await _localDb.deleteMirroredTicketByTable(tableId);
          // Masa tablosunu da güncelle - boş olarak işaretle
          await _localDb.updateTableStatus(tableId, 'empty', null);
          return null;
        }
        print('[API] Online getTableTicket basarisiz: ${e.message}');
      }
    }

    // Offline - local'den getir
    print('[API] Ticket cache\'den yukleniyor...');
    final localTicket = await _localDb.getLocalTicketByTable(tableId);
    if (localTicket != null && localTicket['status'] == 'open') {
      return _formatLocalTicket(localTicket);
    }
    return null;
  }

  Map<String, dynamic> _formatLocalTicket(Map<String, dynamic> localTicket) {
    return {
      'ticket': {
        'id': localTicket['server_id'] ?? localTicket['local_id'] ?? localTicket['id'],
        'local_id': localTicket['local_id'] ?? localTicket['id'],
        'table_id': localTicket['table_id'],
        'table_number': localTicket['table_number'],
        'waiter_id': localTicket['waiter_id'],
        // v11: gerçek garson adı (getLocalTicket COALESCE JOIN'den gelir); yoksa 'Garson' fallback.
        'waiter_name': localTicket['waiter_name']?.toString() ?? 'Garson',
        'section_name': localTicket['section_name'],
        'opened_by_device': localTicket['opened_by_device'], // 17 Tem 2026: hangi kasa açtı (offline)
        'customer_count': localTicket['customer_count'],
        'guest_count': localTicket['customer_count'],
        'ticket_number': localTicket['ticket_number'],
        'status': localTicket['status'],
        'subtotal': localTicket['subtotal'] ?? localTicket['total'] ?? 0,
        'total_amount': localTicket['total'] ?? localTicket['total_amount'] ?? 0,
        'discount_amount': localTicket['discount_amount'] ?? 0,
        'discount_type': localTicket['discount_type'],
        'created_at': localTicket['created_at'] ?? localTicket['opened_at'],
        'duration_minutes': _calculateDuration(localTicket['opened_at']),
        'items': localTicket['items'] ?? [],
        'offline': localTicket['server_id'] == null,
      }
    };
  }

  int _calculateDuration(String? openedAt) {
    if (openedAt == null) return 0;
    try {
      final opened = DateTime.parse(openedAt);
      return DateTime.now().difference(opened).inMinutes;
    } catch (e) {
      return 0;
    }
  }

  /// Adisyona urun ekler.
  ///
  /// FIYAT SOZLESMESI (12 Haz 2026, Web POS ticket.js:310-332 ile ayni model):
  /// [unitPrice] MUTLAK satir fiyatidir = bazFiyat + secilmis ekstra toplami.
  /// Parametre `required` oldugu icin payload'da `unit_price` HER ZAMAN gonderilir;
  /// backend katalog fiyatina dusmez. [extrasAmount] sadece bilgi amaclidir:
  /// backend panel-direct addItem `extras_amount` alanini OKUMAZ (tickets.js:169),
  /// fiyati ASLA unit_price + extras_amount diye toplamaz.
  Future<Map<String, dynamic>> addTicketItem({
    required int ticketId,
    required int productId,
    required String productName,
    required double unitPrice,
    int quantity = 1,
    String? notes,
    String? portion,
    int? waiterId,
    int? clientTempId,
    double extrasAmount = 0,
    // 31 Tem 2026 — COMBO PAKET KIMLIGI. Ayni secimden gelen kalemler ayni comboGroupId'yi
    // tasir; fis/mutfak/adisyon ekrani ANA URUN altinda gruplar. Alan adlari web standardiyla
    // AYNI (panel_orders.items[] + api/kitchen.js). Combo disi eklemede null → davranis degismez.
    String? comboGroupId,
    String? comboGroupName,
    String? comboPickName,
    // 31 Tem 2026 — POS VARYANT COKLU SECIM. [{name, price}] listesi; backend addItem bunu
    // ZATEN kabul edip panel_pos_ticket_items.extras'a yaziyor, getByTable geri donduruyor.
    // Urun adi TEMIZ kalir, secimler adisyon/fiste ALT SATIR olarak cikar (web deseni).
    List<Map<String, dynamic>>? extras,
    // POS 1.7.13 TARTI — [weighAmount] alt birim miktari (gram). Verilirse: adet 1, [unitPrice] = satir
    // tutari, [notes] = tarti notu. Cevrimici: sunucu fiyati ve notu KENDI hesaplar (web ile ayni).
    // Cevrimdisi: kasa fiyati/notu yerel satira yazilir, senkronda sunucu yeniden hesaplamaz.
    // Verilmezse bu fonksiyonun davranisi ve gonderdigi govde 1.7.12 ile AYNI.
    int? weighAmount,
    int? weighFactor,
    bool? weighManual,
  }) async {
    // 6 Eki 2026 — SURUYOR KAYIT IZI: printKitchen, burada kaydi bitmemis urun varken fisi
    // basmasin diye (Green Chef 261006-2159: Bonfile 15 sn askida kaldi, fis 3 sn once basildi,
    // urun mutfaga 13 dk gec gitti). Kume yalniz sayac/bekleme icin; akisa dokunmaz.
    final kayitIzi = Completer<void>();
    _suruyorUrunKayitlari.add(kayitIzi.future);
    try {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.post('/api/pos/tickets/$ticketId/items', data: {
          'product_id': productId,
          'name': productName,
          'product_name': productName,
          'unit_price': unitPrice,
          'extras_amount': extrasAmount,
          'quantity': quantity,
          // 1.7.13 TARTI: cevrimici tartili eklemede tarti notunu SUNUCU uretir; kasanin urettigi not gonderilirse
          // not ciftlenirdi. [notes] yalniz cevrimdisi yerel satir + kuyrukta kullanilir.
          if (notes != null && weighAmount == null) 'notes': notes,
          if (portion != null) 'portion': portion,
          if (waiterId != null) 'waiter_id': waiterId,
          if (clientTempId != null) 'client_temp_id': clientTempId,
          if (comboGroupId != null) 'combo_group_id': comboGroupId,
          if (comboGroupName != null) 'combo_group_name': comboGroupName,
          if (comboPickName != null) 'combo_pick_name': comboPickName,
          if (extras != null && extras.isNotEmpty) 'extras': extras,
          if (weighAmount != null) 'weigh_amount': weighAmount,
          if (weighAmount != null) 'weigh_manual': weighManual == true,
        });
        if (response.data['success'] == true) {
          _logService.logAction('Urun eklendi (online)', details: {
            'ticket_id': ticketId,
            'product_id': productId,
            'product_name': productName,
            'quantity': quantity,
            'unit_price': unitPrice,
          });
        }
        return response.data;
      } on DioException catch (e) {
        print('[API] Online addTicketItem basarisiz: ${e.message}');
        _logService.warning(LogType.action, 'Online urun ekleme basarisiz', details: {'ticket_id': ticketId, 'product_name': productName, 'error': e.message});
        // POS 1.7.13 TARTI: sunucu tartili satiri BILEREK reddettiyse (400/403/409: elle giris kapali,
        // sinir asimi, urun tartili degil...) cevrimdisi kuyruga DUSME — kasiyere sunucunun mesajini goster.
        // Ag hatasi / zaman asimi / 5xx / 404 -> asagidaki cevrimdisi yol (bugunku davranis). Tartisiz
        // kalemde bu dal HIC calismaz.
        final sc = e.response?.statusCode;
        // 13 Ara 2026 denetim (K2 senaryo B): 404 = sunucuda ACIK adisyon yok. Adisyon baska kasada/Web POS'ta
        // kapatildiysa kalemi kuyruga atmak, tekrar oynatmada KAPALI (odenmis) adisyona yazdiriyordu (P3 200303).
        // Yalniz sunucu kimligi bilinen (aynalanmis) adisyonda masaya sorulur; masada bu adisyon artik acik
        // degilse eklenmez, kasiyere soylenir. Soru basarisizsa / yerel kimlikse (sahte cevrimdisi) eski yol.
        if (sc == 404) {
          try {
            if (await _adisyonBaskaYerdeKapandi(ticketId)) {
              _logService.warning(LogType.action, 'Kapali adisyona urun eklenmedi (404)', details: {
                'ticket_id': ticketId,
                'product_name': productName,
              });
              return {
                'success': false,
                'error': 'Bu hesap başka bir kasada kapatılmış ya da iptal edilmiş. Ürün eklenmedi; masayı yeniden açın.',
                'code': 'adisyon_kapali',
                'status': 404,
              };
            }
          } catch (_) {}
        }
        if (weighAmount != null && (sc == 400 || sc == 403 || sc == 409)) {
          final d = e.response?.data;
          return {
            'success': false,
            'error': (d is Map && d['error'] != null) ? d['error'].toString() : 'Ürün eklenemedi',
            if (d is Map && d['code'] != null) 'code': d['code'].toString(),
            'status': sc,
          };
        }
      }
    }

    // Offline - local'e ekle ve sync queue'ya ekle
    print('[API] Offline item ekleniyor...');

    // 22 May 2026 FK constraint fix: ticketId hem local_id hem server_id olabilir.
    // Eskiden getLocalTicket(ticketId) sadece local_id'ye bakiyordu, server ile
    // olusturulmus ticket'larda null donuyor → fallback ticketId (server_id) ile
    // local_ticket_id olarak insert → FOREIGN KEY constraint failed (code 787).
    // Cozum: hem local_id hem server_id ile bak, bulamadiysan EXCEPTION fırlat.
    Map<String, dynamic>? localTicket = await _localDb.getLocalTicket(ticketId);
    localTicket ??= await _localDb.getLocalTicketByServerId(ticketId);
    if (localTicket == null) {
      throw Exception(
        'Lokal adisyon bulunamadi (ticket_id=$ticketId). Cevrim disi mod aktif '
        'oldugunda yeni adisyon hala server\'da, lokal kopya yok. Internet '
        'baglantinizi kontrol edin.',
      );
    }
    final localTicketId = localTicket['local_id'] as int;
    // 8 Eyl 2026 HIZLI SATIS: gizli masadaki adisyonun kalemi TESLIM EDILMIS dogar (online'da backend
    // addItem ticket.is_quick_sale'den ayni kurali uygular; sync replay de oradan gecer -> tutarli).
    bool autoDelivered = false;
    try {
      final tid = localTicket['table_id'];
      if (tid != null) autoDelivered = await _localDb.isQuickSaleTable((tid as num).toInt());
    } catch (_) {}

    final localItem = await _localDb.addLocalTicketItem(
      autoDelivered: autoDelivered,
      localTicketId: localTicketId,
      productId: productId,
      productName: productName,
      unitPrice: unitPrice,
      quantity: quantity,
      notes: notes,
      waiterId: waiterId ?? 1,
      portion: portion,
      comboGroupId: comboGroupId,
      comboGroupName: comboGroupName,
      comboPickName: comboPickName,
      extras: (extras != null && extras.isNotEmpty) ? jsonEncode(extras) : null,
      weighAmount: weighAmount,
      weighFactor: weighFactor,
      weighManual: weighManual,
    );

    _logService.logAction('Urun eklendi (offline)', details: {
      'local_ticket_id': localTicketId,
      'product_id': productId,
      'product_name': productName,
      'quantity': quantity,
      'unit_price': unitPrice,
    });

    return {
      'success': true,
      'item_id': localItem['id'],
      'offline': true,
    };
    } finally {
      _suruyorUrunKayitlari.remove(kayitIzi.future);
      if (!kayitIzi.isCompleted) kayitIzi.complete();
    }
  }

  /// 13 Ara 2026 denetim (K2): [ticketId] sunucu kimligiyle aynalanmis bir adisyonsa ve masasinda artik
  /// bu adisyon ACIK degilse true. Emin olunamayan her durumda (yerel kimlik, masa yok, ag hatasi, 5xx) false
  /// -> cagiran bugunku cevrimdisi yola devam eder (cevrimdisi davranisi degismez).
  Future<bool> _adisyonBaskaYerdeKapandi(int ticketId) async {
    // Fable 4c: cevrimdisi yol once YEREL kimlikle arar; henuz gitmemis yerel adisyonun local_id'si baska bir
    // aynanin server_id'sine denk gelirse yanlis masa sorulup kalem dusmesin.
    final yerel = await _localDb.getLocalTicket(ticketId);
    if (yerel != null && yerel['server_id'] == null) return false;
    final ayna = await _localDb.getLocalTicketByServerId(ticketId);
    if (ayna == null) return false;
    final masa = ayna['table_id'];
    final masaId = masa is int ? masa : int.tryParse('${masa ?? ''}');
    if (masaId == null) return false;
    try {
      final r = await _dio.get('/api/pos/tickets/table/$masaId',
          options: Options(receiveTimeout: const Duration(seconds: 5), sendTimeout: const Duration(seconds: 5)));
      // Fable 4a: yalniz uygulamanin JSON'u kabul edilir (proxy/captive portal HTML'i "adisyon yok" sayilmaz).
      final d = r.data;
      if (r.statusCode != 200 || d is! Map) return false;
      if (!d.containsKey('ticket')) return false;
      final t = d['ticket'];
      if (t == null) return true; // masada acik adisyon yok
      if (t is! Map) return false;
      final acikId = t['id'] is int ? t['id'] as int : int.tryParse('${t['id']}');
      return acikId != null && acikId != ticketId;
    } on DioException {
      // Sunucu "masada acik adisyon yok" icin 200 + {ticket:null} doner (tickets.js getByTable); 404 bu
      // anlama GELMEZ (proxy/deploy/genel hata). Emin olunamayan her durumda eski yol (kuyruk).
      return false;
    }
  }

  // 6 Eki 2026 — kaydi suren (sunucuya ya da lokale henuz yazilmamis) urun eklemeleri.
  final Set<Future<void>> _suruyorUrunKayitlari = {};

  /// Su an kaydi bitmemis urun ekleme sayisi (ekranda "urunler kaydediliyor" demek icin).
  int get bekleyenUrunKaydi => _suruyorUrunKayitlari.length;

  /// Kaydi suren tum urun eklemelerinin bitmesini bekler. Online istek en fazla ~15 sn
  /// (Dio zaman asimi) + lokale dusme surer; [azami] dolarsa BEKLEMEYI BIRAKIR ve devam eder
  /// (mutfak fisi asla sonsuza kadar bekletilmez — bekleyen urun yine "mutfaga gitmedi"
  /// olarak gorunur). Hata firlatmaz.
  Future<void> bekleyenUrunKayitlariniBekle({Duration azami = const Duration(seconds: 20)}) async {
    if (_suruyorUrunKayitlari.isEmpty) return;
    final baslangic = DateTime.now();
    final adet = _suruyorUrunKayitlari.length;
    try {
      await Future.wait(List<Future<void>>.of(_suruyorUrunKayitlari)).timeout(azami);
    } catch (_) {}
    try {
      _logService.logAction('Mutfak fisi oncesi bekleyen urun kaydi beklendi', details: {
        'adet': adet,
        'sure_ms': DateTime.now().difference(baslangic).inMilliseconds,
        'kalan': _suruyorUrunKayitlari.length,
      });
    } catch (_) {}
  }

  Future<Map<String, dynamic>> updateTicketItem({
    required int ticketId,
    required int itemId,
    int? quantity,
    String? notes,
    int? waiterId,
    double? unitPrice,
    double? extrasAmount,
    // 1 Agu 2026: POS varyant coklu secimi mevcut kalemde degistirilebilsin.
    // Gonderilmezse backend COALESCE ile mevcut extras'i KORUR (davranis degismez).
    List<Map<String, dynamic>>? extras,
  }) async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.put('/api/pos/tickets/$ticketId/items/$itemId', data: {
          if (quantity != null) 'quantity': quantity,
          if (extras != null) 'extras': extras,
          if (notes != null) 'notes': notes,
          if (waiterId != null) 'waiter_id': waiterId,
          if (extrasAmount != null) 'extras_amount': extrasAmount,
          // 12 Haz 2026 FIX: unit_price extrasAmount'tan BAGIMSIZ her zaman gonderilir.
          // Eski kod extrasAmount doluysa unit_price'i payload'dan dusuruyordu;
          // backend updateItem extras_amount OKUMAZ ve COALESCE($3, unit_price) ile
          // eski fiyati korur (tickets.js:308) → fiyat guncellemesi sessizce kayboluyordu.
          // unitPrice MUTLAK fiyattir (baz + ekstra), null ise eski fiyat korunur (COALESCE).
          if (unitPrice != null) 'unit_price': unitPrice,
        });
        if (response.data['success'] == true) {
          _logService.logAction('Urun guncellendi', details: {
            'ticket_id': ticketId,
            'item_id': itemId,
            'quantity': quantity,
          });
        }
        return response.data;
      } on DioException catch (e) {
        print('[API] Online updateTicketItem basarisiz: ${e.message}');
        _logService.error(LogType.error, 'Urun guncelleme hatasi', error: e, details: {'ticket_id': ticketId, 'item_id': itemId});
        rethrow;
      }
    }

    // OFFLINE — sync queue'ya update_item ekle, server_id resolve sync sirasinda yapilir
    // 🔴 7 Tem 2026 (Fable teshis): eski enqueue IKI id-uzayi hatasi tasiyordu:
    // (1) UI offline goruntude item['id'] = LOKAL id verir (getLocalTicket id=local_id) ->
    //     sync bunu SERVER id sanip yanlis URL'e PUT ediyordu (404 retry -> dead_letter = kayip).
    // (2) payload'da 'local_ticket_id' olmadigi + local_id kolonu NULL oldugu icin
    //     cleanup/404/mirror pending-guard'lari bu kaydi GOREMIYORDU.
    // FIX: lokal ticket+item cozulur; payload'a local_ticket_id/item_local_id yazilir
    // (guard'lar payload LIKE '%"local_ticket_id":X%' ile eslesir), gercek server id
    // biliniyorsa o kullanilir; bilinmiyorsa sync aninda item_local_id ile yeniden cozulur.
    final updResolved = await _resolveLocalTicketAndItem(ticketId, itemId);
    _logService.logAction('Urun guncellendi (offline-queued)', details: {'ticket_id': ticketId, 'item_id': itemId, 'quantity': quantity});
    // 🔴 Fable O1: item'ın bekleyen add_item'ına bağla -> _failIfParentDead guard çalışsın (zombi önle).
    final updDep = updResolved.itemLocalId != null ? await _localDb.pendingAddItemSyncId(updResolved.itemLocalId!) : null;
    await _localDb.enqueueServerTicketAction(
      action: 'update_item',
      entityType: 'ticket_item',
      serverId: updResolved.itemServerId ?? itemId, // gercek server id varsa o; yoksa eski davranis (sync'te re-resolve)
      dependsOnSyncId: updDep,
      payload: {
        'ticket_id': updResolved.ticketServerId ?? ticketId,
        if (updResolved.ticketLocalId != null) 'local_ticket_id': updResolved.ticketLocalId,
        if (updResolved.itemLocalId != null) 'item_local_id': updResolved.itemLocalId,
        if (quantity != null) 'quantity': quantity,
        if (notes != null) 'notes': notes,
        // 🔴 9 Agu 2026 (Fable Bulgu 2) — offline SECIM (extras) degisikligi de kuyruga girsin.
        // Eskiden extras payload'a YAZILMIYORDU: offline "Varyant/secim guncelle"de fiyat sync
        // olup secim (MAKARNA->PATATES, cikarilan malzeme) sunucuya HIC gitmiyordu -> online
        // olunca yeni fiyat + ESKI secim. Gruplu yolda tum secimler extras'ta oldugu icin kritik.
        if (extras != null) 'extras': extras,
        if (waiterId != null) 'waiter_id': waiterId,
        if (extrasAmount != null) 'extras_amount': extrasAmount,
        // 12 Haz 2026 FIX: online dal ile ayni — unit_price her zaman dolu gider (MUTLAK fiyat)
        if (unitPrice != null) 'unit_price': unitPrice,
      },
      description: 'Urun #$itemId offline guncellendi',
    );
    // 🔴 Fable: offline güncelleme LOKAL item'a da yansısın (fiş/tahsilat/tutar uyuşmazlığını önle).
    // Sadece görünüm/lokal — sync payload MUTLAK unit_price ile backend'e ayrıca gider (değişmez).
    if (updResolved.itemLocalId != null) {
      await _localDb.updateLocalItemFields(
        localItemId: updResolved.itemLocalId!,
        localTicketId: updResolved.ticketLocalId,
        unitPrice: unitPrice,
        quantity: quantity,
        notes: notes,
        // 9 Agu 2026 (Fable Bulgu 2): secim degisikligi lokal aynaya da yansisin ki
        // offline fis/adisyon alt-satirlari ESKI secimi gostermesin (JSON metin).
        extras: extras != null ? jsonEncode(extras) : null,
      );
    }
    return {'success': true, 'offline': true, 'queued': true};
  }

  /// 28 Eki 2026 (denetim ORTA-3): sunucunun İŞ KURALI reddi (400/409) ağ hatası DEĞİLDİR —
  /// offline kuyruğa düşürülmez. Eskiden her DioException offline yola düşüyordu: reddedilen
  /// istek kuyrukta dönüp dead-letter oluyor, yerelde ise "yapılmış" görünüyordu (bölünmüş
  /// kalemde ödenmiş parça varken iptal, combo/parça taşıma vb.). Yalnız ağ hatası (yanıt yok),
  /// 5xx ve 404 (geçici id yarışı) eski offline yola gider.
  /// Döner: çağırana gösterilecek red {'success':false,'error':..,'status':..}; null = offline yola devam.
  Map<String, dynamic>? _isKuraliReddi(DioException e) {
    final sc = e.response?.statusCode;
    if (sc != 400 && sc != 409) return null;
    final body = e.response?.data;
    final mesaj = body is Map ? body['error']?.toString() : null;
    return {
      'success': false,
      'error': (mesaj != null && mesaj.trim().isNotEmpty) ? mesaj : 'İşlem reddedildi',
      'status': sc,
    };
  }

  Future<Map<String, dynamic>> deleteTicketItem({
    required int ticketId,
    required int itemId,
    String? cancelReason,
    int? waiterId,
  }) async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.delete('/api/pos/tickets/$ticketId/items/$itemId', data: {
          'cancel_reason': cancelReason ?? 'Musteri istegi',
          if (waiterId != null) 'waiter_id': waiterId,
        });
        if (response.data['success'] == true) {
          _logService.logAction('Urun silindi', details: {
            'ticket_id': ticketId,
            'item_id': itemId,
            'cancel_reason': cancelReason,
          });
          // 28 Eki 2026 BÖL: sunucu bölünmüş grubu BİRLİKTE iptal edince cancelled_item_ids döner
          // -> yerel aynada hepsi iptal işaretlenir (sonraki aynalamayı beklemeden kart/toplam doğru).
          // Alan yoksa (eski sunucu / düz kalem) hiçbir şey yapılmaz = bugünkü davranış.
          try {
            final ids = response.data['cancelled_item_ids'];
            if (ids is List && ids.isNotEmpty) {
              await _localDb.cancelLocalItemsByServerIds(ids);
            }
          } catch (mErr) {
            print('[API] cancelled_item_ids yerel isaretleme atlandi: $mErr');
          }
        }
        return response.data;
      } on DioException catch (e) {
        // 28 Eki 2026 (ORTA-3): 400/409 = iş kuralı reddi -> kullanıcıya göster, kuyruğa ALMA.
        final red = _isKuraliReddi(e);
        if (red != null) {
          print('[API] deleteTicketItem sunucu reddi (${red['status']}): ${red['error']}');
          _logService.warning(LogType.action, 'Urun iptali sunucu tarafindan reddedildi', details: {
            'ticket_id': ticketId, 'item_id': itemId, 'status': red['status'], 'error': red['error'],
          });
          return red;
        }
        print('[API] Online deleteTicketItem basarisiz, offline path: ${e.message}');
        _logService.warning(LogType.action, 'Online delete basarisiz, offline path', details: {'ticket_id': ticketId, 'item_id': itemId});
        // Network hatasinda (yanit yok / 5xx / 404) offline yola dus
      }
    }

    // OFFLINE — sync queue'ya delete_item (backend cancel_item) ekle
    // 🔴 7 Tem 2026 (Fable teshis): update_item ile ayni id-uzayi + guard-gorunmezlik fix'i
    // (aciklama updateTicketItem offline dalinda).
    var delResolved = await _resolveLocalTicketAndItem(ticketId, itemId);
    // 23 Ara 2026 IS KURALI: odemesi alinmis kalem CEVRIMDISINDA da iptal edilemez (yerel kayittan; kuyruga girmez).
    if (delResolved.itemLocalId != null) {
      try {
        final kdb = await _localDb.database;
        final ks = await kdb.query('local_ticket_items',
            columns: ['status', 'payment_status', 'unit_price', 'quantity', 'paid_discount'],
            where: 'local_id = ?', whereArgs: [delResolved.itemLocalId], limit: 1);
        final kEngel = ks.isNotEmpty ? OdenmisIptalKurali.kalemEngeli(ks.first) : null;
        if (kEngel != null) {
          _logService.logAction('Urun iptali engellendi: odemesi alinmis', details: {'ticket_id': ticketId, 'item_id': itemId});
          return {'success': false, 'error': kEngel, 'kilit': OdenmisIptalKurali.kilit};
        }
      } catch (kErr) {
        print('[API] odenmis kalem denetimi atlandi: $kErr');
      }
    }
    // 21 Ara 2026 (Fable O3): bolunmus grubun parcasi -> iptal sunucuya ANA satir uzerinden gider (sunucu grubu birlikte
    // iptal eder; kasada bolunmus parcanin sunucu id'si olmayabilir).
    if (delResolved.itemLocalId != null) {
      final ana = await _localDb.grupAnaLocalId(delResolved.itemLocalId!);
      if (ana != null && ana != delResolved.itemLocalId) {
        final anaSid = await _localDb.kalemSunucuIdi(ana);
        delResolved = (ticketLocalId: delResolved.ticketLocalId, ticketServerId: delResolved.ticketServerId, itemLocalId: ana, itemServerId: anaSid);
      }
    }
    _logService.logAction('Urun silindi (offline-queued)', details: {'ticket_id': ticketId, 'item_id': itemId, 'cancel_reason': cancelReason});
    // Sira: kalemin kendi eklemesine, yoksa adisyonun son bekleyen kaydina (cevrimdisi bolme/odeme once gitsin)
    var delDep = delResolved.itemLocalId != null ? await _localDb.pendingAddItemSyncId(delResolved.itemLocalId!) : null;
    if (delDep == null && delResolved.ticketLocalId != null) delDep = await _localDb.sonBekleyenKalemKaydi(delResolved.ticketLocalId!);
    await _localDb.enqueueServerTicketAction(
      action: 'delete_item',
      entityType: 'ticket_item',
      serverId: delResolved.itemServerId ?? itemId,
      dependsOnSyncId: delDep,
      payload: {
        'ticket_id': delResolved.ticketServerId ?? ticketId,
        if (delResolved.ticketLocalId != null) 'local_ticket_id': delResolved.ticketLocalId,
        if (delResolved.itemLocalId != null) 'item_local_id': delResolved.itemLocalId,
        'cancel_reason': cancelReason ?? 'Musteri istegi',
        if (waiterId != null) 'waiter_id': waiterId,
      },
      description: 'Urun #$itemId offline silindi',
    );
    // 🔴 Fable: offline iptal LOKAL item'a yansısın (kartta/toplamda anında düşsün).
    if (delResolved.itemLocalId != null) {
      await _localDb.cancelLocalItemOffline(delResolved.itemLocalId!, localTicketId: delResolved.ticketLocalId);
    }
    return {'success': true, 'offline': true, 'queued': true};
  }

  /// 7 Tem 2026 (Fable): UI'dan gelen ticketId/itemId hangi id-uzayinda olursa olsun
  /// (offline goruntude LOKAL, online goruntude SERVER) her iki uzayin id'lerini coz.
  /// Bulunamazsa alanlar null doner ve cagiran eski davranisa (verbatim id) duser.
  Future<({int? ticketLocalId, int? ticketServerId, int? itemLocalId, int? itemServerId})>
      _resolveLocalTicketAndItem(int ticketId, int itemId) async {
    try {
      Map<String, dynamic>? lt = await _localDb.getLocalTicket(ticketId);
      lt ??= await _localDb.getLocalTicketByServerId(ticketId);
      if (lt == null) {
        return (ticketLocalId: null, ticketServerId: null, itemLocalId: null, itemServerId: null);
      }
      final tLocal = lt['local_id'] as int?;
      final tServer = lt['server_id'] as int?;
      int? iLocal;
      int? iServer;
      final items = (lt['items'] as List?) ?? const [];
      // Once LOKAL uzay eslesmesi (offline UI item['id'] = local_id verir); yoksa server uzayi.
      for (final it in items) {
        if (it is Map && it['local_id'] == itemId) {
          iLocal = it['local_id'] as int?;
          iServer = it['server_id'] as int?;
          break;
        }
      }
      if (iLocal == null) {
        for (final it in items) {
          if (it is Map && it['server_id'] == itemId) {
            iLocal = it['local_id'] as int?;
            iServer = it['server_id'] as int?;
            break;
          }
        }
      }
      return (ticketLocalId: tLocal, ticketServerId: tServer, itemLocalId: iLocal, itemServerId: iServer);
    } catch (e) {
      print('[API] _resolveLocalTicketAndItem hatasi (fallback verbatim id): $e');
      return (ticketLocalId: null, ticketServerId: null, itemLocalId: null, itemServerId: null);
    }
  }

  /// O-4: masa kapaninca LAN lease'ini serbest birak (best-effort). tableId null ise no-op.
  /// SADECE kapatma/void BASARILI olunca cagirilmali (yoksa erken serbest = baska kasa girer).
  Future<void> _releaseLanLease(int? tableId) async {
    if (tableId == null) return;
    final lan = LanSyncService();
    if (!lan.enabled) return;
    try { await lan.releaseTable(tableId); } catch (_) {}
  }

  Future<Map<String, dynamic>> closeTicket({
    required int ticketId,
    required String paymentMethod,
    double discountAmount = 0,
    String? discountType,
    int? waiterId,
  }) async {
    // Lokal cache'te kayit varsa al.
    // 6 Tem 2026 FINAL-FIX E: MIRROR adisyonlar (online acilip lokale kopyalanan) server_id ile
    // gelir; eski kod SADECE getLocalTicket (local_id uzayi) aradigindan mirror'i bulamiyor,
    // offline kapatista lokal mirror status=open + cached_tables occupied KALIYORDU (masa dolu
    // gorunmeye devam). Simdi server_id fallback ile mirror da cozulur ve GERCEK local_id kullanilir.
    Map<String, dynamic>? localTicket = await _localDb.getLocalTicket(ticketId);
    localTicket ??= await _localDb.getLocalTicketByServerId(ticketId);
    final resolvedLocalId = localTicket != null
        ? (localTicket['local_id'] as int? ?? ticketId)
        : ticketId;
    final serverId = localTicket != null ? localTicket['server_id'] as int? : null;

    // 13 Ara 2026 denetim (K2): kaydi suren urun eklemeleri bitmeden kapanis/iptal GITMEZ; bu adisyonun kuyrukta
    // bekleyen kalem kaydi varsa dogrudan sunucuya degil KUYRUK yoluna verilir (bagimlilik zinciri kalemleri
    // once gonderir). Aksi halde sunucu adisyonu eksik tutarla kapatip gec gelen kalemi kapali adisyona yaziyordu
    // (P6 193493: 135 TL nakit satis final_total=0). Cevrimdisinda davranis degismez (zaten kuyruk yolu).
    await bekleyenUrunKayitlariniBekle();
    var kuyruktaKalemVar = false;
    if (localTicket != null) {
      try {
        // Fable 5: 20 sn bekleme dolup ekleme hala suruyorsa da kuyruk yolu (sync kapisi sayaca bakar).
        kuyruktaKalemVar = bekleyenUrunKaydi > 0 || await _localDb.bekleyenKalemKaydiVar(resolvedLocalId);
      } catch (_) {}
      if (kuyruktaKalemVar) {
        _logService.logAction('Kapanis kuyruga verildi: bekleyen kalem kaydi var', details: {
          'local_ticket_id': resolvedLocalId,
          'server_id': serverId,
        });
      }
    }


    // ONLINE + (saf server ticket VEYA cache'lenmis sync edilmis) -> direkt backend POST
    if (_connectivity.isOnline && !kuyruktaKalemVar && (localTicket == null || serverId != null)) {
      final realTicketId = serverId ?? ticketId;
      try {
        final response = await _dio.post('/api/pos/tickets/$realTicketId/close', data: {
          'payment_method': paymentMethod,
          'discount_amount': discountAmount,
          if (discountType != null) 'discount_type': discountType,
          if (waiterId != null) 'waiter_id': waiterId,
        });
        if (response.data['success'] == true) {
          _logService.logAction('Adisyon kapatildi (online)', details: {
            'ticket_id': realTicketId,
            'payment_method': paymentMethod,
            'discount_amount': discountAmount,
          });
          // Lokal cache'te de kapat (masa anlik bosalsin)
          if (localTicket != null) {
            await _localDb.closeLocalTicket(
              localTicketId: resolvedLocalId,
              paymentMethod: paymentMethod,
              discountAmount: discountAmount,
              discountType: discountType,
              waiterId: waiterId ?? 1,
            );
            // 31 Tem 2026: closeLocalTicket kuyruga KOSULSUZ 'close' birakti; online zaten
            // basardik -> o kayit gereksiz. Birakilirsa ikinci POST atilir, adisyon silinmis/
            // yetim ise 404 -> dead_letter -> kasada kalici kirmizi uyari. Kapat.
            await _localDb.completeRedundantSync('close', resolvedLocalId);
          }
          await _releaseLanLease(localTicket?['table_id'] as int?); // O-4
        }
        return response.data;
      } on DioException catch (e) {
        print('[API] Online closeTicket basarisiz, offline path: ${e.message}');
        _logService.warning(LogType.action, 'Online close basarisiz, offline path', details: {'ticket_id': realTicketId});
        // Network hatasinda offline path'e dus
      }
    }

    // OFFLINE veya henuz sync olmamis lokal ticket -> lokal kapat + sync queue
    if (localTicket != null) {
      print('[API] Local ticket kapatiliyor: $resolvedLocalId (server_id=$serverId)');
      await _localDb.closeLocalTicket(
        localTicketId: resolvedLocalId,
        paymentMethod: paymentMethod,
        discountAmount: discountAmount,
        discountType: discountType,
        waiterId: waiterId ?? 1,
      );

      _logService.logAction('Adisyon kapatildi (local)', details: {
        'local_ticket_id': ticketId,
        'server_id': serverId,
        'payment_method': paymentMethod,
        'discount_amount': discountAmount,
        'total': localTicket['total'],
      });

      // Online ise hemen sync'i tetikle (arka planda)
      if (_connectivity.isOnline) {
        _syncService.syncPendingItems();
      }
      await _releaseLanLease(localTicket['table_id'] as int?); // O-4
      return {'success': true, 'offline': true};
    }

    // SADECE server ticket'i + offline + lokal cache yok -> manuel cache + sync queue (recovery)
    // Bu nadir senaryo: kullanici online iken masaya bakmadan internet kesildi, masa zaten acik (server'da var)
    // Bu durumda ticketId'yi server_id olarak kabul et, sync_queue'ya ekle
    print('[API] Server ticket offline kapama (cache yok, recovery): $ticketId');
    await _localDb.enqueueServerTicketAction(
      action: 'close',
      serverId: ticketId,
      payload: {
        'payment_method': paymentMethod,
        'discount_amount': discountAmount,
        if (discountType != null) 'discount_type': discountType,
        if (waiterId != null) 'waiter_id': waiterId,
      },
      description: 'Server ticket #$ticketId offline kapatildi',
    );
    _logService.logAction('Adisyon kapatildi (offline-recovery)', details: {
      'server_ticket_id': ticketId,
      'payment_method': paymentMethod,
    });
    return {'success': true, 'offline': true, 'queued': true};
  }

  Future<Map<String, dynamic>> voidTicket({
    required int ticketId,
    String? reason,
    int? waiterId,
  }) async {
    // Lokal cache'te kayit varsa al — server_id'sine bakacagiz.
    // 6 Tem 2026 FINAL-FIX E: mirror adisyonlar icin server_id fallback (closeTicket ile ayni).
    Map<String, dynamic>? localTicket = await _localDb.getLocalTicket(ticketId);
    localTicket ??= await _localDb.getLocalTicketByServerId(ticketId);
    final resolvedLocalId = localTicket != null
        ? (localTicket['local_id'] as int? ?? ticketId)
        : ticketId;
    final serverId = localTicket != null ? localTicket['server_id'] as int? : null;

    // 23 Ara 2026 IS KURALI: odemesi alinmis kalemi olan adisyon iptal edilemez. Yerel kayittan bakilir ->
    // CEVRIMDISINDA da ayni karar (yerel iptal + kuyruk HIC olusmaz). Cevrimicinde son soz sunucunun (409).
    if (localTicket != null) {
      final yerelKalemler = localTicket['items'];
      final engel = OdenmisIptalKurali.adisyonEngeli(yerelKalemler is List ? yerelKalemler : null);
      if (engel != null) {
        _logService.logAction('Adisyon iptali engellendi: odenmis kalem var', details: {
          'local_ticket_id': resolvedLocalId,
          'server_id': serverId,
          'odenen': OdenmisIptalKurali.odenenTutar(yerelKalemler as List),
        });
        return {
          'success': false,
          'error': engel,
          'kilit': OdenmisIptalKurali.kilit,
          'paid_amount': OdenmisIptalKurali.odenenTutar(yerelKalemler),
        };
      }
    }

    // 13 Ara 2026 denetim (K2): kaydi suren urun eklemeleri bitmeden kapanis/iptal GITMEZ; bu adisyonun kuyrukta
    // bekleyen kalem kaydi varsa dogrudan sunucuya degil KUYRUK yoluna verilir (bagimlilik zinciri kalemleri
    // once gonderir). Aksi halde sunucu adisyonu eksik tutarla kapatip gec gelen kalemi kapali adisyona yaziyordu
    // (P6 193493: 135 TL nakit satis final_total=0). Cevrimdisinda davranis degismez (zaten kuyruk yolu).
    await bekleyenUrunKayitlariniBekle();
    var kuyruktaKalemVar = false;
    if (localTicket != null) {
      try {
        // Fable 5: 20 sn bekleme dolup ekleme hala suruyorsa da kuyruk yolu (sync kapisi sayaca bakar).
        kuyruktaKalemVar = bekleyenUrunKaydi > 0 || await _localDb.bekleyenKalemKaydiVar(resolvedLocalId);
      } catch (_) {}
      if (kuyruktaKalemVar) {
        _logService.logAction('Iptal kuyruga verildi: bekleyen kalem kaydi var', details: {
          'local_ticket_id': resolvedLocalId,
          'server_id': serverId,
        });
      }
    }


    // ONLINE + (saf server ticket VEYA lokal cache'i sync edilmis ticket) -> direkt backend'e POST
    // Bu sayede log'a dusuyor, panel anlik gosteriyor, sebep dogru kayit oluyor.
    if (_connectivity.isOnline && !kuyruktaKalemVar && (localTicket == null || serverId != null)) {
      final realTicketId = serverId ?? ticketId;
      try {
        final response = await _dio.post('/api/pos/tickets/$realTicketId/void', data: {
          'reason': reason ?? 'Iptal',
          if (waiterId != null) 'waiter_id': waiterId,
        });
        if (response.data['success'] == true) {
          _logService.logAction('Adisyon iptal edildi (online)', details: {
            'ticket_id': realTicketId,
            'reason': reason,
          });
          // Lokal cache'te de void isaretle ki masa hemen bosalsin
          if (localTicket != null) {
            await _localDb.voidLocalTicket(
              localTicketId: resolvedLocalId,
              waiterId: waiterId ?? 1,
              reason: reason,
            );
            // 31 Tem 2026 DUZELTME: asagidaki eski not YANLISTI — sync_service'te "server_id
            // varsa skip" diye bir kontrol HIC YOKTU (case 'void' dogrudan yeniden POST atiyor).
            // Sonuc: her online iptal kuyrukta bir es birakiyor, o da 404 alip dead_letter'a
            // dusuyordu (kasada kalici kirmizi uyari). Artik kaydi burada kapatiyoruz.
            await _localDb.completeRedundantSync('void', resolvedLocalId);
          }
          await _releaseLanLease(localTicket?['table_id'] as int?); // O-4
        }
        return response.data;
      } on DioException catch (e) {
        print('[API] Online voidTicket basarisiz: ${e.message}');
        _logService.error(LogType.error, 'Adisyon iptal hatasi', error: e, details: {'ticket_id': realTicketId});
        // 1.7.15: sunucunun Turkce gerekcesi (or. 409 "Kapanmis adisyon kasadan iptal edilemez") ekrana gitsin.
        final govde = e.response?.data;
        final sunucuMesaji = (govde is Map && govde['error'] != null) ? govde['error'].toString() : null;
        return {
          'success': false,
          'error': sunucuMesaji ?? e.message,
          'status': e.response?.statusCode,
          if (govde is Map && govde['kilit'] != null) 'kilit': govde['kilit'], // 23 Ara 2026: odenmis kalem kilidi
        };
      }
    }

    // OFFLINE veya henuz sync olmamis (server_id NULL) lokal ticket -> sadece lokal void + queue
    if (localTicket != null) {
      print('[API] Local ticket iptal ediliyor: $resolvedLocalId (server_id=$serverId)');
      await _localDb.voidLocalTicket(
        localTicketId: resolvedLocalId,
        waiterId: waiterId ?? 1,
        reason: reason,
      );

      _logService.logAction('Adisyon iptal edildi (local)', details: {
        'local_ticket_id': ticketId,
        'reason': reason,
      });

      // Online geri gelirse hemen sync tetikle
      if (_connectivity.isOnline) {
        _syncService.syncPendingItems();
      }
      await _releaseLanLease(localTicket['table_id'] as int?); // O-4
      return {'success': true, 'offline': true};
    }

    // SADECE server ticket'i + offline + lokal cache yok -> recovery: sync_queue'ya ekle
    print('[API] Server ticket offline iptal (cache yok, recovery): $ticketId');
    await _localDb.enqueueServerTicketAction(
      action: 'void',
      serverId: ticketId,
      payload: {
        if (reason != null && reason.isNotEmpty) 'reason': reason,
        if (waiterId != null) 'waiter_id': waiterId,
      },
      description: 'Server ticket #$ticketId offline iptal edildi${reason != null ? " ($reason)" : ""}',
    );
    _logService.logAction('Adisyon iptal edildi (offline-recovery)', details: {
      'server_ticket_id': ticketId,
      'reason': reason,
    });
    return {'success': true, 'offline': true, 'queued': true};
  }

  /// İptal sebeplerini getir — online cache update + offline cache fallback
  /// v20 (3 Agu 2026): dedicated cached_cancel_reasons tablosuna DA yazilir; okuma once
  /// dedicated'a, bossa legacy cached_lookups'a duser (getCachedCancelReasons icinde).
  Future<List<dynamic>> getCancelReasons() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/cancel-reasons');
        final list = (response.data as List?) ?? [];
        // Cache update — offline icin
        try {
          final rows = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          await _localDb.cacheLookups(lookupType: 'cancel_reasons', rows: rows);
          await _localDb.cacheCancelReasons(rows);
        } catch (_) {}
        return list;
      } catch (e) {
        print('[API] getCancelReasons hatası, cache fallback: $e');
        // Network hatasinda cache fallback
        return await _localDb.getCachedCancelReasons();
      }
    }
    // Offline: direkt cache
    final cached = await _localDb.getCachedCancelReasons();
    print('[API] getCancelReasons offline cache: ${cached.length} kayit');
    return cached;
  }

  // =============================================
  // IKRAM (3 Agu 2026)
  // =============================================

  /// Ikram sebeplerini getir — online: panel ucu + cache update; offline: cache.
  /// Donen liste is_active filtreli + sort_order sirali (IkramRules.aktifSebepler).
  Future<List<Map<String, dynamic>>> getIkramReasons() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/settings-extra/ikram-reasons');
        final data = response.data;
        final list = data is List
            ? data
            : (data is Map ? ((data['reasons'] as List?) ?? (data['data'] as List?) ?? []) : []);
        final rows = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        try {
          await _localDb.cacheIkramReasons(rows);
        } catch (_) {}
        return IkramRules.aktifSebepler(rows);
      } catch (e) {
        print('[API] getIkramReasons hatası, cache fallback: $e');
        return IkramRules.aktifSebepler(await _localDb.getCachedIkramReasons());
      }
    }
    final cached = await _localDb.getCachedIkramReasons();
    print('[API] getIkramReasons offline cache: ${cached.length} kayit');
    return IkramRules.aktifSebepler(cached);
  }

  /// 1.7.13 — HIZLI SATIS ADISYONUNU BU KASAYA AL ("baska kasada acik" uyarisindaki dugme). Yalniz cevrimici.
  /// Sunucu adisyonun acan kasasini BU kasanin adiyla degistirir; para/kalem/fis durumuna dokunmaz.
  Future<Map<String, dynamic>> devralTicket({required int ticketId, required int waiterId}) async {
    if (!_connectivity.isOnline) {
      return {'success': false, 'error': 'Adisyonu bu kasaya almak için internet bağlantısı gerekli'};
    }
    try {
      final r = await _dio.put('/api/pos/tickets/$ticketId/devral', data: {'waiter_id': waiterId});
      final data = r.data is Map ? Map<String, dynamic>.from(r.data) : <String, dynamic>{'success': true};
      if (data['success'] != false) {
        _logService.logAction('Hizli satis adisyonu bu kasaya alindi',
            details: {'ticket_id': ticketId, 'onceki': data['onceki'], 'yeni': data['opened_by_device']});
      }
      return data;
    } on DioException catch (e) {
      final sc = e.response?.statusCode;
      final msg = sc == 404
          ? 'Sunucu güncel değil, adisyon bu kasaya alınamadı'
          : (e.response?.data is Map ? ((e.response!.data as Map)['error']?.toString() ?? e.message) : e.message);
      return {'success': false, 'error': msg};
    }
  }

  /// 1.7.13 ZAYI sebepleri (ikram sebepleriyle ayni kalip). Uc yoksa (eski sunucu) / hata -> onbellek; o da bossa
  /// bos liste -> pencere "sebep tanimli degil" der, islem yapilamaz (guvenli taraf).
  Future<List<Map<String, dynamic>>> getZayiReasons() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/settings-extra/zayi-reasons');
        final data = response.data;
        final list = data is List
            ? data
            : (data is Map ? ((data['reasons'] as List?) ?? (data['data'] as List?) ?? []) : []);
        final rows = list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        try {
          await _localDb.cacheZayiReasons(rows);
        } catch (_) {}
        return IkramRules.aktifSebepler(rows);
      } catch (e) {
        print('[API] getZayiReasons hatası, cache fallback: $e');
        return IkramRules.aktifSebepler(await _localDb.getCachedZayiReasons());
      }
    }
    return IkramRules.aktifSebepler(await _localDb.getCachedZayiReasons());
  }

  /// 1.7.13 ZAYI — kalemi zayi isaretle / geri al. Ikramla ayni para yolu, AYRI uc + yetki + zorunlu sebep.
  /// Bu surumde yalniz cevrimici (cevrimdisi zayi ayri adimda). 404 = sunucuda uc yok -> kuyruga DUSMEZ.
  Future<Map<String, dynamic>> setItemZayi({
    required int ticketId,
    required int itemId,
    String? zayiReason,
    int? waiterId,
    bool iptal = false,
  }) async {
    if (!_connectivity.isOnline) {
      return {'success': false, 'offline': true, 'error': 'Zayi için internet bağlantısı gerekli'};
    }
    try {
      final response = await _dio.put('/api/pos/tickets/$ticketId/items/$itemId/zayi', data: {
        'zayi_reason': zayiReason,
        if (waiterId != null) 'waiter_id': waiterId,
        'iptal': iptal,
      });
      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data)
          : <String, dynamic>{'success': true};
      if (data['success'] != false) {
        _logService.logAction(iptal ? 'Zayi geri alindi' : 'Zayi yapildi', details: {
          'ticket_id': ticketId,
          'item_id': itemId,
          if (zayiReason != null && zayiReason.isNotEmpty) 'zayi_reason': zayiReason,
        });
        try {
          final resolved = await _resolveLocalTicketAndItem(ticketId, itemId);
          await _localDb.markItemIkramMirror(
            serverItemId: resolved.itemServerId ?? itemId,
            localItemId: resolved.itemLocalId,
            isIkram: !iptal,
            reason: zayiReason,
            tur: 'zayi',
          );
        } catch (_) {}
      }
      return data;
    } on DioException catch (e) {
      final sc = e.response?.statusCode;
      final msg = sc == 404
          ? 'Sunucu güncel değil, zayi yapılamadı'
          : (e.response?.data is Map
              ? ((e.response!.data as Map)['error']?.toString() ?? e.message)
              : e.message);
      print('[API] setItemZayi hatasi: $msg');
      _logService.error(LogType.error, 'Zayi isaretleme hatasi',
          error: e, details: {'ticket_id': ticketId, 'item_id': itemId, 'iptal': iptal});
      return {'success': false, 'error': msg};
    }
  }

  /// `ikram_reason_required` ayari — /api/pos/settings'ten (mevcut ayar akisi; yeni uc YOK).
  /// Online: taze settings cek + cache'le; hata/offline: cached_settings. Deger hic
  /// BILINMIYORSA ZORUNLU (IkramRules.sebepZorunluMu null -> true, guvenli taraf).
  Future<bool> isIkramReasonRequired() async {
    if (_connectivity.isOnline) {
      try {
        final settings = await getSettings();
        try {
          await _localDb.cacheSettings(Map<String, dynamic>.from(settings));
        } catch (_) {}
        return IkramRules.sebepZorunluMu(settings['ikram_reason_required']);
      } catch (e) {
        print('[API] isIkramReasonRequired hatası, cache fallback: $e');
      }
    }
    final cached = await _localDb.getCachedSettings();
    return IkramRules.sebepZorunluMu(cached['ikram_reason_required']);
  }

  /// Kalemi IKRAM isaretle / geri al (iptal:true) — SADECE ONLINE.
  /// Backend: PUT /api/pos/tickets/:ticketId/items/:itemId/ikram
  ///   body {ikram_reason, waiter_id, iptal} — iptal edilmis/odenmis kalemi 400 ile reddeder.
  /// Basarida lokal mirror'a da yazilir (markItemIkramMirror, sync_queue izi YOK) ->
  /// internet hemen ardindan koparsa offline kapanis tutari dogru kalir.
  Future<Map<String, dynamic>> setItemIkram({
    required int ticketId,
    required int itemId,
    String? ikramReason,
    int? waiterId,
    bool iptal = false,
  }) async {
    if (!_connectivity.isOnline) {
      // Yetki katmani offline'da zaten reddediyor (_hasPermission katı listesi);
      // bu guard ikinci savunma hattı — offline kuyruklama BILEREK yok (backend
      // odenmis/iptal kalemi reddeder; cevrimdisi dogrulanamaz).
      return {'success': false, 'offline': true, 'error': 'İkram için internet bağlantısı gerekli'};
    }
    try {
      final response = await _dio.put('/api/pos/tickets/$ticketId/items/$itemId/ikram', data: {
        'ikram_reason': ikramReason,
        if (waiterId != null) 'waiter_id': waiterId,
        'iptal': iptal,
      });
      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data)
          : <String, dynamic>{'success': true};
      if (data['success'] != false) {
        _logService.logAction(iptal ? 'Ikram geri alindi' : 'Ikram yapildi', details: {
          'ticket_id': ticketId,
          'item_id': itemId,
          if (ikramReason != null && ikramReason.isNotEmpty) 'ikram_reason': ikramReason,
        });
        // Lokal mirror — kalem hangi id uzayindaysa coz (online UI server id verir).
        try {
          final resolved = await _resolveLocalTicketAndItem(ticketId, itemId);
          await _localDb.markItemIkramMirror(
            serverItemId: resolved.itemServerId ?? itemId,
            localItemId: resolved.itemLocalId,
            isIkram: !iptal,
            reason: ikramReason,
          );
        } catch (_) {}
      }
      return data;
    } on DioException catch (e) {
      // 400 = backend reddi (odenmis/iptal kalem) — mesaji kullaniciya tasi.
      final msg = e.response?.data is Map
          ? ((e.response!.data as Map)['error']?.toString() ?? e.message)
          : e.message;
      print('[API] setItemIkram hatasi: $msg');
      _logService.error(LogType.error, 'Ikram isaretleme hatasi',
          error: e, details: {'ticket_id': ticketId, 'item_id': itemId, 'iptal': iptal});
      return {'success': false, 'error': msg};
    }
  }

  /// Ürün notlarını getir — online cache update + offline cache fallback
  Future<List<dynamic>> getProductNotes() async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.get('/api/pos/product-notes');
        final list = (response.data as List?) ?? [];
        try {
          await _localDb.cacheLookups(
            lookupType: 'product_notes',
            rows: list.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
          );
        } catch (_) {}
        return list;
      } catch (e) {
        print('[API] getProductNotes hatası, cache fallback: $e');
        return await _localDb.getCachedLookups(lookupType: 'product_notes');
      }
    }
    final cached = await _localDb.getCachedLookups(lookupType: 'product_notes');
    print('[API] getProductNotes offline cache: ${cached.length} kayit');
    return cached;
  }

  Future<List<dynamic>> getGlobalVariants({int? categoryId}) async {
    if (_connectivity.isOnline) {
      try {
        final url = categoryId != null
            ? '/api/pos/global/variants/active?category_id=$categoryId'
            : '/api/pos/global/variants/active';
        final response = await _dio.get(url);
        final list = (response.data as List?) ?? [];
        try {
          await _localDb.cacheLookups(
            lookupType: 'global_variants',
            categoryId: categoryId,
            rows: list.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
          );
        } catch (_) {}
        return list;
      } catch (e) {
        print('[API] getGlobalVariants error, cache fallback: $e');
        return await _localDb.getCachedLookups(lookupType: 'global_variants', categoryId: categoryId);
      }
    }
    return await _localDb.getCachedLookups(lookupType: 'global_variants', categoryId: categoryId);
  }

  Future<List<dynamic>> getGlobalExtras({int? categoryId}) async {
    if (_connectivity.isOnline) {
      try {
        final url = categoryId != null
            ? '/api/pos/global/extras/active?category_id=$categoryId'
            : '/api/pos/global/extras/active';
        final response = await _dio.get(url);
        final list = (response.data as List?) ?? [];
        try {
          await _localDb.cacheLookups(
            lookupType: 'global_extras',
            categoryId: categoryId,
            rows: list.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
          );
        } catch (_) {}
        return list;
      } catch (e) {
        print('[API] getGlobalExtras error, cache fallback: $e');
        return await _localDb.getCachedLookups(lookupType: 'global_extras', categoryId: categoryId);
      }
    }
    return await _localDb.getCachedLookups(lookupType: 'global_extras', categoryId: categoryId);
  }

  /// Parçalı ödeme - seçili ürünleri öde
  // ==========================================================================
  // 21 Ara 2026 CEVRIMDISI PARCALI ODEME + BOLME (Mustafa: "internetsiz calisir olayimiz gider mi?").
  // Pencere kalemleri iki uzaydan gelebilir: cevrimici (sunucu id) ya da yerel (local_id anahtari var, id = local_id).
  // Internet yoksa, adisyon/kalem henuz sunucuda degilse ya da bu adisyonun kuyrukta bekleyen kaydi varsa islem
  // YERELDE yapilir + kuyruga yazilir (sira korunur); internet gelince sync_service oynatir.
  // ==========================================================================
  Future<({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler})?> _pencereKalemleriniCoz(
      int ticketId, List<Map<String, dynamic>> items, List<int> secili) async {
    final yerelUzay = items.any((i) => i['local_id'] is int);
    int? localTicketId;
    if (yerelUzay) {
      final ilk = items.firstWhere((i) => i['local_ticket_id'] is int, orElse: () => const {});
      localTicketId = ilk['local_ticket_id'] as int?;
    } else {
      final t = await _localDb.getLocalTicketByServerId(ticketId);
      localTicketId = t?['local_id'] as int?;
    }
    if (localTicketId == null) return null;
    final t = await _localDb.getLocalTicket(localTicketId);
    if (t == null) return null;
    final localIdler = <int, int>{};
    final sunucuIdler = <int, int?>{};
    for (final id in secili) {
      final item = items.firstWhere((i) => i['id'] == id, orElse: () => const {});
      if (item.isEmpty) return null;
      final l = await _localDb.kalemLocalIdBul(localTicketId, item);
      if (l == null) return null;
      localIdler[id] = l;
      sunucuIdler[id] = yerelUzay ? (item['server_id'] as num?)?.toInt() : id;
    }
    return (localTicketId: localTicketId, localIdler: localIdler, sunucuAdisyon: t['server_id'] as int?, sunucuIdler: sunucuIdler);
  }

  /// Bu islem kuyruk yoluna mi gitmeli? (internet yok / adisyon ya da kalem sunucuda degil / adisyonun bekleyen kaydi var)
  Future<bool> _kuyrukYoluMu(({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler})? c) async {
    if (!_connectivity.isOnline) return true;
    if (c == null) return false;
    if (c.sunucuAdisyon == null || c.sunucuIdler.values.any((v) => v == null)) return true;
    try {
      return await _localDb.bekleyenKalemKaydiVar(c.localTicketId);
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> _parcaliOdemeKuyruga(
      ({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler}) c,
      String paymentMethod, Map<int, double> paylar, int? waiterId) async {
    try {
      await _localDb.parcaliOdemeYerel(
        localTicketId: c.localTicketId,
        kalemLocalIdler: c.localIdler.values.toList(),
        odemeYontemi: paymentMethod,
        paylar: {for (final e in c.localIdler.entries) e.value: paylar[e.key] ?? 0.0},
        waiterId: waiterId,
      );
    } on StateError catch (e) {
      return {'success': false, 'error': e.message};
    }
    _logService.logAction('Parcali odeme (cevrimdisi/kuyruk)', details: {
      'local_ticket_id': c.localTicketId, 'kalem': c.localIdler.values.toList(), 'yontem': paymentMethod,
    });
    if (_connectivity.isOnline) _syncService.syncPendingItems();
    return {
      'success': true,
      'offline': true,
      'paid_items': [for (final id in c.localIdler.keys) {'id': id, 'paid_discount': paylar[id] ?? 0.0}],
    };
  }

  Future<Map<String, dynamic>> _bolmeKuyruga(
      ({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler}) c,
      String mod, int? parca, List<double>? tutarlar, int? waiterId) async {
    try {
      final gruplar = await _localDb.bolmeYerel(
        localTicketId: c.localTicketId,
        anaLocalIdler: c.localIdler.values.toList()..sort(),
        mod: mod,
        parca: parca,
        tutarlar: tutarlar,
        waiterId: waiterId,
      );
      final t = await _localDb.getLocalTicket(c.localTicketId);
      final kalemler = ((t?['items'] as List?) ?? const [])
          .whereType<Map>()
          .where((i) => (i['status'] ?? '').toString() != 'cancelled')
          .map((i) => Map<String, dynamic>.from(i))
          .toList();
      final tutar = {for (final i in kalemler) i['id']: i['unit_price']};
      final groups = [
        for (final g in gruplar)
          {
            'parent_id': g[1],
            'parts': [for (final e in g.entries) {'id': e.value, 'seq': e.key, 'amount': tutar[e.value]}],
          },
      ];
      _logService.logAction('Urun bolme (cevrimdisi/kuyruk)', details: {'local_ticket_id': c.localTicketId, 'mod': mod, 'parca': parca});
      if (_connectivity.isOnline) _syncService.syncPendingItems();
      return {
        'success': true,
        'offline': true,
        'items': kalemler,
        'groups': groups,
        'parts': groups.isNotEmpty ? groups.first['parts'] : const [],
        'parent_id': groups.isNotEmpty ? groups.first['parent_id'] : null,
      };
    } on StateError catch (e) {
      return {'success': false, 'error': e.message};
    }
  }

  Future<Map<String, dynamic>> payItems({
    required int ticketId,
    required List<int> itemIds,
    required String paymentMethod,
    int? waiterId,
    List<Map<String, dynamic>>? items, // 21 Ara 2026: verilirse cevrimdisi/kuyruk yolu acilir
    Map<int, double>? paidDiscounts, // pencere kimligi -> indirim payi (kasa hesabi; cevrimdisinda sunucuya aynen)
    bool payKarsilastir = false, // 21 Ara 2026: yalniz parcali odeme penceresi (ana kapanis kilitlenmesin)
  }) async {
    ({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler})? c;
    if (items != null) {
      try {
        c = await _pencereKalemleriniCoz(ticketId, items, itemIds);
      } catch (e) {
        print('[API] payItems yerel cozum hatasi: $e');
      }
      if (await _kuyrukYoluMu(c)) {
        if (c == null) return {'success': false, 'error': 'Bu adisyon kasada kayıtlı değil — internet gelince tekrar deneyin'};
        return _parcaliOdemeKuyruga(c, paymentMethod, paidDiscounts ?? const {}, waiterId);
      }
    } else if (!_connectivity.isOnline) {
      return {'success': false, 'error': 'Parçalı ödeme için internet gerekli'};
    }
    // Cevrimici: yerel uzaydaki kimlikler sunucu kimligine cevrilir
    final gercekAdisyon = (c != null && items!.any((i) => i['local_id'] is int)) ? c.sunucuAdisyon! : ticketId;
    final gercekKalemler = (c != null && items!.any((i) => i['local_id'] is int))
        ? itemIds.map((id) => c!.sunucuIdler[id]!).toList()
        : itemIds;
    try {
      final response = await _dio.post('/api/pos/tickets/$gercekAdisyon/pay-items', data: {
        'item_ids': gercekKalemler,
        'payment_method': paymentMethod,
        if (waiterId != null) 'waiter_id': waiterId,
        'indirim_payi': true, // 21 Ara 2026: bu surum indirim payini tahsil eder -> sunucu payi yazsin (eski surum yazdirmaz)
        // 21 Ara 2026: kasanin onayda gosterdigi pay; pencere acikken indirim degistiyse sunucu odemeyi YAZMAZ (409 pay_degisti)
        if (payKarsilastir && paidDiscounts != null)
          'beklenen_pay': (itemIds.fold<double>(0, (a, id) => a + (paidDiscounts[id] ?? 0)) * 100).round() / 100,
      });
      final data = response.data;
      // Yerel uzayda acilmis pencere: sunucu paylarini pencere kimliklerine geri cevir
      if (data is Map && c != null && items!.any((i) => i['local_id'] is int) && data['paid_items'] is List) {
        final geri = {for (final e in c.sunucuIdler.entries) if (e.value != null) e.value!: e.key};
        data['paid_items'] = [
          for (final x in (data['paid_items'] as List).whereType<Map>())
            {'id': geri[(x['id'] as num?)?.toInt()] ?? x['id'], 'paid_discount': x['paid_discount']},
        ];
      }
      return data is Map<String, dynamic> ? data : Map<String, dynamic>.from(data as Map);
    } on DioException catch (e) {
      // Ag hatasi (yanit yok) + yerel kayit var -> kuyruk yolu. Sunucu odenmis kalemi tekrar odemez (oynatma guvenli).
      if (e.response == null && c != null) {
        print('[API] payItems ag hatasi -> kuyruk yolu: ${e.message}');
        return _parcaliOdemeKuyruga(c, paymentMethod, paidDiscounts ?? const {}, waiterId);
      }
      print('[API] payItems hatası: status=${e.response?.statusCode} body=${e.response?.data}');
      String errorMsg;
      if (e.response?.statusCode == 404) {
        errorMsg = 'Adisyon sunucuda bulunamadi. Lutfen sayfayi tazeleyip tekrar deneyin.';
      } else {
        errorMsg = e.response?.data is Map
            ? (e.response!.data['error']?.toString() ?? 'Odeme basarisiz')
            : (e.message ?? 'Odeme basarisiz');
      }
      // 21 Ara 2026: 409 pay_degisti = pencere acikken indirim degisti, odeme YAZILMADI -> pencere kapatilip tazelenir
      final payDegisti = e.response?.statusCode == 409 && e.response?.data is Map && e.response!.data['pay_degisti'] == true;
      return {'success': false, 'error': errorMsg, if (payDegisti) 'pay_degisti': true};
    }
  }

  /// 28 Eki 2026 — BÖL: 1 ürünü N parçaya böl (parçalı ödeme; iki kişi 100+100 ödeyebilsin).
  /// SADECE ONLINE — kuyruğa ALINMAZ (sunucu tek transaction'da parça satırlarını üretir,
  /// offline'da parça kimliği üretilemez). payItems ile aynı hata deseni.
  /// Backend: POST /api/pos/tickets/:ticketId/items/:itemId/split
  ///   {mode:'equal', parts:N(2..10)} | {mode:'amounts', amounts:[120,80]} (+waiter_id)
  /// Yanıt 200: {success, parent_id, part_ids, parts:[{id,seq,amount}], items:[getByTable biçimi]}
  /// Hata 400/404/409: {success:false, error:'<Türkçe mesaj>'} — mesaj AYNEN kullanıcıya gösterilir.
  Future<Map<String, dynamic>> splitItem({
    required int ticketId,
    required int itemId,
    required String mode,
    int? parts,
    List<double>? amounts,
    int? waiterId,
    List<Map<String, dynamic>>? items, // 21 Ara 2026: verilirse cevrimdisi/kuyruk yolu acilir
  }) async {
    var gercekAdisyon = ticketId, gercekKalem = itemId;
    if (items != null) {
      ({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler})? c;
      try {
        c = await _pencereKalemleriniCoz(ticketId, items, [itemId]);
      } catch (e) {
        print('[API] splitItem yerel cozum hatasi: $e');
      }
      if (await _kuyrukYoluMu(c)) {
        if (c == null) return {'success': false, 'error': 'Bu adisyon kasada kayıtlı değil — internet gelince tekrar deneyin'};
        return _bolmeKuyruga(c, mode, parts, amounts, waiterId);
      }
      if (c != null && items.any((i) => i['local_id'] is int)) {
        gercekAdisyon = c.sunucuAdisyon!;
        gercekKalem = c.sunucuIdler[itemId]!;
      }
    } else if (!_connectivity.isOnline) {
      return {'success': false, 'error': 'Bölme için internet gerekli'};
    }
    try {
      final response = await _dio.post('/api/pos/tickets/$gercekAdisyon/items/$gercekKalem/split', data: {
        'mode': mode,
        if (parts != null) 'parts': parts,
        // TL, 2 ondalık (sözleşme): 33.333… gibi değer gitmesin, sunucu kuruş eşitliği arar.
        if (amounts != null) 'amounts': amounts.map((a) => double.parse(a.toStringAsFixed(2))).toList(),
        if (waiterId != null) 'waiter_id': waiterId,
      });
      final data = response.data;
      if (data is Map<String, dynamic>) {
        if (data['success'] == true) {
          _logService.logAction('Ürün bölündü', details: {
            'ticket_id': ticketId, 'item_id': itemId, 'mode': mode,
            'parts': parts, 'amounts': amounts, 'part_ids': data['part_ids'],
          });
        }
        return data;
      }
      return {'success': false, 'error': 'Sunucudan beklenmeyen yanıt'};
    } on DioException catch (e) {
      print('[API] splitItem hatası: status=${e.response?.statusCode} body=${e.response?.data}');
      final body = e.response?.data;
      final sunucuMesaji = body is Map ? body['error']?.toString() : null;
      String errorMsg;
      if (sunucuMesaji != null && sunucuMesaji.trim().isNotEmpty) {
        errorMsg = sunucuMesaji; // 400/404/409 Türkçe mesaj (zaten bölünmüş, ödenmiş, combo…)
      } else if (e.response?.statusCode == 404) {
        errorMsg = 'Adisyon sunucuda bulunamadi. Lutfen sayfayi tazeleyip tekrar deneyin.';
      } else {
        errorMsg = e.message ?? 'Bölme başarısız';
      }
      return {'success': false, 'error': errorMsg};
    }
  }

  /// 21 Ara 2026 TOPLU BOL: secili kalemlerin HER BIRI [parts]'a esit bolunur (sunucuda tek islem; biri
  /// bolunemezse hicbiri bolunmez, mesajda urun adi). Yalniz cevrimici. Yanit: {success, parts, groups, items}.
  Future<Map<String, dynamic>> splitItems({
    required int ticketId,
    required List<int> itemIds,
    required int parts,
    int? waiterId,
    List<Map<String, dynamic>>? items, // verilirse cevrimdisi/kuyruk yolu acilir
  }) async {
    var gercekAdisyon = ticketId;
    var gercekKalemler = itemIds;
    if (items != null) {
      ({int localTicketId, Map<int, int> localIdler, int? sunucuAdisyon, Map<int, int?> sunucuIdler})? c;
      try {
        c = await _pencereKalemleriniCoz(ticketId, items, itemIds);
      } catch (e) {
        print('[API] splitItems yerel cozum hatasi: $e');
      }
      if (await _kuyrukYoluMu(c)) {
        if (c == null) return {'success': false, 'error': 'Bu adisyon kasada kayıtlı değil — internet gelince tekrar deneyin'};
        return _bolmeKuyruga(c, 'equal', parts, null, waiterId);
      }
      if (c != null && items.any((i) => i['local_id'] is int)) {
        gercekAdisyon = c.sunucuAdisyon!;
        gercekKalemler = itemIds.map((id) => c!.sunucuIdler[id]!).toList();
      }
    } else if (!_connectivity.isOnline) {
      return {'success': false, 'error': 'Bölme için internet gerekli'};
    }
    try {
      final response = await _dio.post('/api/pos/tickets/$gercekAdisyon/items/split-bulk', data: {
        'item_ids': gercekKalemler,
        'parts': parts,
        if (waiterId != null) 'waiter_id': waiterId,
      });
      final data = response.data;
      if (data is Map<String, dynamic>) {
        if (data['success'] == true) {
          _logService.logAction('Ürünler toplu bölündü', details: {
            'ticket_id': ticketId, 'item_ids': itemIds, 'parts': parts,
          });
        }
        return data;
      }
      return {'success': false, 'error': 'Sunucudan beklenmeyen yanıt'};
    } on DioException catch (e) {
      print('[API] splitItems hatası: status=${e.response?.statusCode} body=${e.response?.data}');
      final body = e.response?.data;
      final sunucuMesaji = body is Map ? body['error']?.toString() : null;
      return {
        'success': false,
        'error': (sunucuMesaji != null && sunucuMesaji.trim().isNotEmpty) ? sunucuMesaji : (e.message ?? 'Bölme başarısız'),
      };
    } catch (e) {
      return {'success': false, 'error': 'Bölme başarısız: $e'};
    }
  }

  // 16 May 2026: Tek ürün taşı — online + offline
  // Online: backend POST → lokal DB update
  // Offline: lokal DB update + sync_queue'ya move_item operation ekle
  Future<Map<String, dynamic>> moveItem({
    required int ticketId,
    required int itemId,
    required int newTableId,
    required int waiterId,
  }) async {
    if (_connectivity.isOnline) {
      try {
        final response = await _dio.post(
          '/api/pos/tickets/$ticketId/items/$itemId/move',
          data: {'new_table_id': newTableId, 'waiter_id': waiterId},
        );
        if (response.data['success'] == true) {
          // Lokal DB'yi de güncelle (cache senkron kalsın)
          try {
            final targetTicketId = response.data['target_ticket_id'] ?? ticketId;
            // 28 Eki 2026 BÖL: sunucu bölünmüş grubu BİRLİKTE taşıyınca moved_item_ids döner ->
            // yerelde hepsi taşınır. Alan yoksa eski tek id (bugünkü davranış).
            final movedRaw = response.data['moved_item_ids'];
            final movedIds = (movedRaw is List)
                ? movedRaw.map((x) => x is num ? x.toInt() : int.tryParse('$x')).whereType<int>().toList()
                : const <int>[];
            final tasinacak = movedIds.isNotEmpty ? movedIds : <int>[itemId];
            for (final id in tasinacak) {
              await _localDb.moveLocalItem(
                itemId: id,
                sourceTicketId: ticketId,
                targetTicketId: targetTicketId,
                targetTableId: newTableId,
                waiterId: waiterId,
              );
            }
          } catch (_) {}
          _logService.logAction('Ürün taşındı', details: {
            'ticket_id': ticketId, 'item_id': itemId, 'new_table_id': newTableId,
            'moved_item_ids': response.data['moved_item_ids'],
          });
        }
        return response.data;
      } on DioException catch (e) {
        // 28 Eki 2026 (ORTA-3): 400/409 = iş kuralı reddi -> kullanıcıya göster, yerelde TAŞIMA,
        // kuyruğa ALMA. Ağ hatası / 5xx / 404 eski offline yola düşer.
        final red = _isKuraliReddi(e);
        if (red != null) {
          print('[API] moveItem sunucu reddi (${red['status']}): ${red['error']}');
          _logService.warning(LogType.action, 'Urun tasima sunucu tarafindan reddedildi', details: {
            'ticket_id': ticketId, 'item_id': itemId, 'status': red['status'], 'error': red['error'],
          });
          return red;
        }
        print('[API] moveItem online error, offline fallback: ${e.message}');
      } catch (e) {
        print('[API] moveItem online error, offline fallback: $e');
        // Online başarısızsa (ağ/beklenmeyen) offline akışa düş
      }
    }

    // 21 Ara 2026 (Fable O3): bolunmus grubun parcasi internetsizken TASINMAZ (sunucu grubu birlikte tasir; yerelde tek
    // satir tasinir ve parcanin sunucu id'si olmayabilir -> yanlis/olmayan kaleme gider).
    try {
      final rs = await _resolveLocalTicketAndItem(ticketId, itemId);
      if (rs.itemLocalId != null && await _localDb.grupAnaLocalId(rs.itemLocalId!) != null) {
        return {'success': false, 'error': 'Bölünmüş ürün internet yokken taşınamaz'};
      }
    } catch (_) {}

    // OFFLINE: Lokal'de taşı + sync_queue'ya ekle
    try {
      final result = await _localDb.moveLocalItem(
        itemId: itemId,
        sourceTicketId: ticketId,
        targetTicketId: null,  // hedef ticket varsa local DB bulur
        targetTableId: newTableId,
        waiterId: waiterId,
      );
      // Sync queue'ya ekle
      await _localDb.addToSyncQueue(
        action: 'move_item',
        entityType: 'ticket_item',
        serverId: itemId,
        payload: {
          'ticket_id': ticketId,
          'item_id': itemId,
          'new_table_id': newTableId,
          'waiter_id': waiterId,
        },
      );
      _logService.logAction('Ürün taşındı (offline)', details: {
        'ticket_id': ticketId, 'item_id': itemId, 'new_table_id': newTableId,
      });
      return {
        'success': true,
        'offline': true,
        'target_ticket_id': result['target_ticket_id'],
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> transferTable({
    required int ticketId,
    required int newTableId,
    required int waiterId,
  }) async {
    if (!_connectivity.isOnline) {
      _logService.warning(LogType.action, 'Masa degistirme basarisiz: internet yok', details: {'ticket_id': ticketId, 'new_table_id': newTableId});
      return {'success': false, 'error': 'Masa degistirme icin internet gerekli'};
    }

    try {
      final response = await _dio.post(
        '/api/pos/tickets/$ticketId/transfer',
        data: {
          'new_table_id': newTableId,
          'waiter_id': waiterId,
        },
      );
      if (response.data['success'] == true) {
        _logService.logAction('Masa degistirildi', details: {
          'ticket_id': ticketId,
          'new_table_id': newTableId,
          'waiter_id': waiterId,
        });
      }
      return response.data;
    } catch (e) {
      print('[API] transferTable error: $e');
      _logService.error(LogType.error, 'Masa degistirme hatasi', error: e, details: {'ticket_id': ticketId, 'new_table_id': newTableId});
      // 21 Ara 2026 (K6): sunucu aciklamasi (or. "Indirimli adisyon baska masayla birlestirilemez") kasiyere gosterilir
      if (e is DioException && e.response?.data is Map && (e.response!.data as Map)['error'] != null) {
        return {'success': false, 'error': '${(e.response!.data as Map)['error']}'};
      }
      return {'success': false, 'error': e.toString()};
    }
  }

  // 21 Ara 2026 ANLASMALI IS YERLERI: indirim penceresindeki kurum listesi. Kod ve personel listesi sunucuda kalir;
  // burada yalniz ad, oran ve neyin istenecegi (telefon / kod) gelir. Cevrimdisinda son basarili liste gosterilir
  // (indirimi uygulamak zaten sunucu ister).
  static List<Map<String, dynamic>> _anlasmaOnbellek = const [];
  List<Map<String, dynamic>> get anlasmaOnbellegi => _anlasmaOnbellek;

  /// 21 Ara 2026 CEVRIMDISI: kurum listesi SQLite'ta (cached_settings '_pos_anlasmalar') kalici tutulur;
  /// kasa yeniden acilip cevrimdisi kalsa da liste gelir. Bellek bossa diskten yuklenir.
  Future<List<Map<String, dynamic>>> anlasmalarOnbellekten() async {
    if (_anlasmaOnbellek.isNotEmpty) return _anlasmaOnbellek;
    try {
      final d = await _localDb.getCachedSettingJson('_pos_anlasmalar');
      if (d is List) _anlasmaOnbellek = d.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {}
    return _anlasmaOnbellek;
  }

  Future<List<Map<String, dynamic>>> getAgreements() async {
    if (!_connectivity.isOnline) return anlasmalarOnbellekten();
    try {
      final response = await _dio.get('/api/pos/agreements',
          options: Options(receiveTimeout: const Duration(seconds: 4), sendTimeout: const Duration(seconds: 4)));
      final data = response.data;
      final liste = (data is Map && data['agreements'] is List)
          ? (data['agreements'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      _anlasmaOnbellek = liste;
      try { await _localDb.cacheSettings({'_pos_anlasmalar': liste}); } catch (_) {}
      return liste;
    } catch (e) {
      print('[API] getAgreements error: $e');
      return anlasmalarOnbellekten();
    }
  }

  Future<Map<String, dynamic>> _kurumIndirimiCevrimdisi(
      int ticketId, int agreementId, int waiterId, String? telefon, double tutar, double? yuzde) async {
    Map<String, dynamic>? yerel = await _localDb.getLocalTicket(ticketId);
    yerel ??= await _localDb.getLocalTicketByServerId(ticketId);
    if (yerel == null || yerel['local_id'] == null) {
      return {'success': false, 'error': 'Adisyon bu kasada kayıtlı değil; internet gelince tekrar deneyin'};
    }
    if (yerel['status'] != null && yerel['status'] != 'open') {
      return {'success': false, 'error': 'Kapalı adisyona indirim uygulanamaz'};
    }
    await _localDb.kurumIndirimiYerelUygula(
      localTicketId: yerel['local_id'] as int,
      agreementId: agreementId,
      waiterId: waiterId,
      telefon: telefon,
      tutar: tutar,
      yuzde: yuzde,
    );
    _logService.logAction('Kurum indirimi (cevrimdisi) kuyruga verildi', details: {
      'local_ticket_id': yerel['local_id'], 'agreement_id': agreementId, 'tutar': tutar,
    });
    return {'success': true, 'cevrimdisi': true, 'discount_amount': tutar};
  }

  /// 21 Ara 2026 (Fable O-2): cevrimdisi kurum indirimi uygulandiktan SONRA kalem/ikram degistiyse kasa tutari
  /// bayat kalir; sunucu tekrar oynatirken guncel kalemlerden hesaplar -> ciro tahsilattan ayrisir. Kapanistan
  /// hemen once cagrilir: bekleyen kaydi siler, guncel kalemlerle hesaplanan tutarla yeniden kuyruga verir
  /// (yeni kayit en son kalem kaydina bagli -> sunucu da ayni kalem kumesini gorur). [hesapla] null donerse
  /// (en az tutarin altinda) indirim kaldirilir. Donus: degisiklik yapildiysa true.
  Future<bool> cevrimdisiKurumIndiriminiTazele(int ticketId,
      ({double tutar, double? yuzde})? Function(Map<String, dynamic> anlasma) hesapla) async {
    if (_connectivity.isOnline) return false;
    Map<String, dynamic>? yerel = await _localDb.getLocalTicket(ticketId);
    yerel ??= await _localDb.getLocalTicketByServerId(ticketId);
    final localId = yerel?['local_id'] as int?;
    if (localId == null) return false;
    final bekleyen = await _localDb.bekleyenKurumIndirimi(localId);
    if (bekleyen == null) return false;
    final yuk = bekleyen['payload'] as Map<String, dynamic>;
    final agrId = (yuk['agreement_id'] as num?)?.toInt();
    final liste = await anlasmalarOnbellekten();
    final a = liste.firstWhere((k) => (k['id'] as num?)?.toInt() == agrId, orElse: () => <String, dynamic>{});
    if (a.isEmpty) return false; // anlasma onbellekte yok -> dokunma (sunucu karar verir)
    final h = hesapla(a);
    if (!await _localDb.kurumIndirimiKaydiniSil(bekleyen['sync_id'] as int)) return false;
    if (h == null) {
      await _localDb.yerelIndirimiKaldir(localId);
      _logService.logAction('Cevrimdisi kurum indirimi kaldirildi (en az tutar alti)', details: {'local_ticket_id': localId, 'agreement_id': agrId});
      return true;
    }
    await _localDb.kurumIndirimiYerelUygula(
      localTicketId: localId,
      agreementId: agrId!,
      waiterId: (yuk['waiter_id'] as num?)?.toInt() ?? 0,
      telefon: yuk['customer_phone'] as String?,
      tutar: h.tutar,
      yuzde: h.yuzde,
    );
    return true;
  }

  // =============================================
  // 21 Ara 2026 KASA KAMPANYASI ("isletmede de gecerli") — kasiyer indirim penceresinden secer.
  // Cevrimici: liste + tutar sunucudan (kupon kodu sunucuda dogrulanir). Cevrimdisi: yalniz KODSUZ kampanyalar,
  // tanimlar cached_settings '_pos_kampanyalar'dan, tutar KasaKampanya (sunucu motoruyla ayni kural) ile; kuyruga
  // 'discount' (campaign_id + uygulandigi an) birakilir, sunucu ayni anla yeniden hesaplar.
  // =============================================
  static List<Map<String, dynamic>> _kampanyaOnbellek = const [];

  Future<List<Map<String, dynamic>>> kampanyalarOnbellekten() async {
    if (_kampanyaOnbellek.isNotEmpty) return _kampanyaOnbellek;
    try {
      final d = await _localDb.getCachedSettingJson('_pos_kampanyalar');
      if (d is List) _kampanyaOnbellek = d.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    } catch (_) {}
    return _kampanyaOnbellek;
  }

  /// Cevrimdisi hesap icin kodsuz kampanya tanimlarini sunucudan alip saklar (cevrimiciyken pencere acilisinda).
  Future<void> kasaKampanyalariniTazele() async {
    if (!_connectivity.isOnline) return;
    try {
      final r = await _dio.get('/api/pos/campaigns',
          options: Options(receiveTimeout: const Duration(seconds: 4), sendTimeout: const Duration(seconds: 4)));
      if (r.data is Map && r.data['kampanyalar'] is List) {
        _kampanyaOnbellek = (r.data['kampanyalar'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        try { await _localDb.cacheSettings({'_pos_kampanyalar': _kampanyaOnbellek}); } catch (_) {}
      }
    } catch (e) {
      if (kDebugMode) print('[API] kasa kampanyalari alinamadi: $e');
    }
  }

  /// Bu adisyona uyan kampanyalar (sunucu hesabi). [kod] verilirse eslesen kupon da listelenir.
  /// Donus: {'success': true, 'kampanyalar': [...]} ya da {'success': false, 'error': ...}.
  Future<Map<String, dynamic>> adisyonKampanyalari({required int ticketId, required int waiterId, String? kod}) async {
    try {
      final r = await _dio.post('/api/pos/tickets/$ticketId/campaigns',
          data: {'waiter_id': waiterId, if (kod != null && kod.trim().isNotEmpty) 'code': kod.trim()},
          options: Options(receiveTimeout: const Duration(seconds: 5), sendTimeout: const Duration(seconds: 5)));
      return Map<String, dynamic>.from(r.data as Map);
    } catch (e) {
      if (e is DioException) {
        final g = e.response?.data;
        if (g is Map && g['error'] != null) return {'success': false, 'error': g['error'].toString()};
      }
      return {'success': false, 'error': 'Kampanyalar alınamadı'};
    }
  }

  Future<Map<String, dynamic>> _kampanyaIndirimiCevrimdisi(int ticketId, int campaignId, int waiterId, double tutar) async {
    Map<String, dynamic>? yerel = await _localDb.getLocalTicket(ticketId);
    yerel ??= await _localDb.getLocalTicketByServerId(ticketId);
    if (yerel == null || yerel['local_id'] == null) {
      return {'success': false, 'error': 'Adisyon bu kasada kayıtlı değil; internet gelince tekrar deneyin'};
    }
    if (yerel['status'] != null && yerel['status'] != 'open') {
      return {'success': false, 'error': 'Kapalı adisyona indirim uygulanamaz'};
    }
    await _localDb.kampanyaIndirimiYerelUygula(
      localTicketId: yerel['local_id'] as int,
      campaignId: campaignId,
      waiterId: waiterId,
      tutar: tutar,
      uygulandigiAn: DateTime.now().toUtc().toIso8601String(),
    );
    _logService.logAction('Kampanya indirimi (cevrimdisi) kuyruga verildi', details: {
      'local_ticket_id': yerel['local_id'], 'campaign_id': campaignId, 'tutar': tutar,
    });
    return {'success': true, 'cevrimdisi': true, 'discount_amount': tutar};
  }

  /// Cevrimdisi kampanya indirimi uygulandiktan SONRA kalem degistiyse kapanistan once guncel kalemlerle yeniden
  /// hesaplanir (kurum tazelemesiyle ayni desen). [hesapla] 0/null donerse indirim kaldirilir. Degistiyse true.
  Future<bool> cevrimdisiKampanyaIndiriminiTazele(int ticketId, double? Function(Map<String, dynamic> kampanya, DateTime an) hesapla) async {
    if (_connectivity.isOnline) return false;
    Map<String, dynamic>? yerel = await _localDb.getLocalTicket(ticketId);
    yerel ??= await _localDb.getLocalTicketByServerId(ticketId);
    final localId = yerel?['local_id'] as int?;
    if (localId == null) return false;
    final bekleyen = await _localDb.bekleyenKurumIndirimi(localId); // bekleyen 'discount' kaydi (kurum ya da kampanya)
    if (bekleyen == null) return false;
    final yuk = bekleyen['payload'] as Map<String, dynamic>;
    final kid = (yuk['campaign_id'] as num?)?.toInt();
    if (kid == null) return false; // kurum kaydi: kurum tazelemesi bakar
    final liste = await kampanyalarOnbellekten();
    final k = liste.firstWhere((x) => (x['id'] as num?)?.toInt() == kid, orElse: () => <String, dynamic>{});
    if (k.isEmpty) return false;
    final an = DateTime.tryParse('${yuk['campaign_at']}') ?? DateTime.now();
    final t = hesapla(k, an);
    final eski = (yuk['tutar'] as num?)?.toDouble() ?? 0;
    if (t != null && (t - eski).abs() < 0.005) return false;
    if (!await _localDb.kurumIndirimiKaydiniSil(bekleyen['sync_id'] as int)) return false;
    if (t == null || t <= 0) {
      await _localDb.yerelIndirimiKaldir(localId);
      return true;
    }
    await _localDb.kampanyaIndirimiYerelUygula(
      localTicketId: localId,
      campaignId: kid,
      waiterId: (yuk['waiter_id'] as num?)?.toInt() ?? 0,
      tutar: t,
      uygulandigiAn: '${yuk['campaign_at'] ?? DateTime.now().toUtc().toIso8601String()}',
    );
    return true;
  }

  // 21 Ara 2026 REZERVASYON (kasa): olustur / masadan kaldir. Yetki sunucuda (permissions.reservation).
  // Hata govdesi {'success': false, 'error': ...} olarak doner (ekranda gosterilir).
  Future<Map<String, dynamic>> createReservation({
    required int tableId,
    required int waiterId,
    required String ad,
    required String baslangic,
    required String bitis,
    bool zorla = false, // 21 Ara 2026: cakisma uyarisina ragmen olustur (kasiyer onayladi)
  }) async {
    try {
      final r = await _dio.post('/api/pos/tables/$tableId/reservation',
          data: {'waiter_id': waiterId, 'ad': ad, 'baslangic': baslangic, 'bitis': bitis, if (zorla) 'zorla': true});
      return Map<String, dynamic>.from(r.data);
    } catch (e) {
      return _rezervasyonHatasi(e);
    }
  }

  Future<Map<String, dynamic>> removeReservation({required int reservationId, required int waiterId}) async {
    try {
      final r = await _dio.post('/api/pos/reservations/$reservationId/remove', data: {'waiter_id': waiterId});
      return Map<String, dynamic>.from(r.data);
    } catch (e) {
      return _rezervasyonHatasi(e);
    }
  }

  Map<String, dynamic> _rezervasyonHatasi(Object e) {
    print('[API] rezervasyon error: $e');
    if (e is DioException) {
      final govde = e.response?.data;
      if (govde is Map && govde['error'] != null) {
        return {'success': false, 'error': govde['error'].toString(), if (govde['cakisma'] is Map) 'cakisma': govde['cakisma']};
      }
    }
    return {'success': false, 'error': 'Bağlantı hatası, tekrar deneyin'};
  }

  Future<Map<String, dynamic>> applyDiscount({
    required int ticketId,
    required String discountType,
    required double discountValue,
    required int waiterId,
    int? agreementId, // 21 Ara 2026: kurum secildiyse oran/tutar SUNUCUDA anlasmadan okunur
    String? customerPhone,
    String? agreementCode,
    double? cevrimdisiTutar, // 21 Ara 2026: cevrimdisi kurum indirimi — kasanin hesapladigi tutar (yerel adisyon + fis)
    double? cevrimdisiYuzde, // yuzde kurum indiriminde oran (yerel discount_percent aynasi)
    int? campaignId, // 21 Ara 2026 KASA KAMPANYASI: tutar SUNUCUDA kampanyadan hesaplanir
    String? campaignCode,
  }) async {
    if (!_connectivity.isOnline && campaignId != null && cevrimdisiTutar != null) {
      return _kampanyaIndirimiCevrimdisi(ticketId, campaignId, waiterId, cevrimdisiTutar);
    }
    // 21 Ara 2026 CEVRIMDISI KURUM INDIRIMI: yalniz dogrulamasiz (kasada secilen) kurum. Yerel adisyona yazilir +
    // kuyruga 'discount' birakilir; baglanti gelince sunucu ORANI KENDISI yeniden hesaplar (otorite sunucu).
    if (!_connectivity.isOnline && agreementId != null && cevrimdisiTutar != null) {
      return _kurumIndirimiCevrimdisi(ticketId, agreementId, waiterId, customerPhone, cevrimdisiTutar, cevrimdisiYuzde);
    }
    try {
      final response = await _dio.post('/api/pos/tickets/$ticketId/discount', data: {
        'discount_type': discountType,
        'discount_value': discountValue,
        'waiter_id': waiterId,
        if (agreementId != null) 'agreement_id': agreementId,
        if (customerPhone != null && customerPhone.trim().isNotEmpty) 'customer_phone': customerPhone.trim(),
        if (agreementCode != null && agreementCode.trim().isNotEmpty) 'agreement_code': agreementCode.trim(),
        if (campaignId != null) 'campaign_id': campaignId,
        if (campaignCode != null && campaignCode.trim().isNotEmpty) 'campaign_code': campaignCode.trim(),
      });
      return Map<String, dynamic>.from(response.data);
    } catch (e) {
      print('[API] applyDiscount error: $e');
      // 1.7.15: sunucu reddinde (400 sinir / 409 kapali adisyon) gerekce ekrana gitsin.
      if (e is DioException) {
        final govde = e.response?.data;
        if (govde is Map && govde['error'] != null) {
          return {'success': false, 'error': govde['error'].toString(), 'status': e.response?.statusCode};
        }
      }
      return {'success': false, 'error': e.toString()};
    }
  }

  // =============================================
  // Settings
  // =============================================

  Future<Map<String, dynamic>> getSettings() async {
    final response = await _dio.get('/api/pos/settings');
    return response.data;
  }

  // =============================================
  // Printers (Yazıcılar) - SADECE OKUMA
  // =============================================

  /// Sunucudan yazıcı listesini çek (read-only)
  /// Güvenlik: Sadece GET isteği, veri değişikliği yok
  Future<List<Map<String, dynamic>>> getPrinters() async {
    if (!_connectivity.isOnline) {
      // 6 Tem 2026 FINAL-FIX F: offline'da BOS liste yerine cached_printers'tan don.
      // Eski davranis: bos liste -> _printSummaryReceipt 'Yazici bulunamadi' -> musteriye
      // KAPANIS/OZET FISI OFFLINE HIC verilemiyordu (mutfak fisi ayni yazicilari lokal
      // cache'ten zaten cozuyordu — tutarsizdi). Ayni sekil/anahtarlarla ('ip') map edilir.
      print('[API] getPrinters: Çevrimdışı, cached_printers dönüyor');
      final cached = await _localDb.getCachedPrinters();
      return cached.map((p) {
        final ip = p['ip_address']?.toString() ?? '';
        if (!_isValidIpAddress(ip)) return null;
        return <String, dynamic>{
          'id': p['id'],
          'name': p['name']?.toString() ?? 'Yazıcı',
          'ip': ip,
          'port': p['port'] is int ? p['port'] : 9100,
          'type': p['type']?.toString() ?? 'thermal',
          'departments': [],
          'is_active': p['is_active'] == 1,
        };
      }).whereType<Map<String, dynamic>>().toList();
    }

    try {
      final response = await _dio.get(
        '/api/pos/printers',
        options: Options(
          receiveTimeout: const Duration(seconds: 5), // Kısa timeout
        ),
      );

      if (response.data is List) {
        // Sadece gerekli alanları al, hassas veri filtrele
        return (response.data as List).map((p) {
          // IP ve port validation
          final ip = p['ip_address']?.toString() ?? '';
          final port = p['port'] is int ? p['port'] : 9100;

          // Basit IP formatı kontrolü (güvenlik)
          if (!_isValidIpAddress(ip)) {
            print('[API] Geçersiz IP formatı atlandı: $ip');
            return null;
          }

          return <String, dynamic>{
            'id': p['id'],
            'name': p['name']?.toString() ?? 'Yazıcı',
            'ip': ip,
            'port': port,
            'type': p['type']?.toString() ?? 'thermal',
            'departments': p['departments'] ?? [],
            'is_active': p['is_active'] == 1,
          };
        }).whereType<Map<String, dynamic>>().toList();
      }

      return [];
    } on DioException catch (e) {
      print('[API] getPrinters hatası: ${e.message}');
      return [];
    } catch (e) {
      print('[API] getPrinters beklenmeyen hata: $e');
      return [];
    }
  }

  /// 15 Tem 2026: POS'ta gösterilecek EK ödeme yöntemleri (panelden show_pos=true).
  /// Nakit/Kart Flutter'da HER ZAMAN built-in butondur; bu liste onlara EK dinamik yöntemlerdir
  /// (Yemek Kartı, Sodexo vb). Offline'da veya hata durumunda BOŞ liste -> sadece built-in görünür (geriye uyum).
  Future<List<Map<String, dynamic>>> getPaymentMethods() async {
    if (!_connectivity.isOnline) {
      // Offline: cached_payment_methods'tan don -> dinamik butonlar offline'da da görünür.
      // Cache boşsa built-in nakit/kart zaten Flutter'da hep var (geriye uyum).
      print('[API] getPaymentMethods: Çevrimdışı, cached_payment_methods dönüyor');
      final cached = await _localDb.getCachedPaymentMethods();
      return cached.map((m) {
        final code = (m['code'] ?? '').toString();
        if (code.isEmpty) return null;
        return <String, dynamic>{
          'code': code,
          'display_name': m['display_name']?.toString() ?? code,
          'icon': m['icon']?.toString(),
          'is_builtin': m['is_builtin'] == 1,
        };
      }).whereType<Map<String, dynamic>>().toList();
    }
    try {
      final response = await _dio.get(
        '/api/pos/payment-methods',
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
      if (response.data is List) {
        final list = (response.data as List).map((m) {
          final code = m['code']?.toString() ?? '';
          if (code.isEmpty) return null;
          return <String, dynamic>{
            'code': code,
            'display_name': m['display_name']?.toString() ?? code,
            'icon': m['icon']?.toString(),
            'is_builtin': m['is_builtin'] == true,
          };
        }).whereType<Map<String, dynamic>>().toList();
        // Online'da başarıyla çekince cache'le -> sonraki offline oturumlar için
        try { await _localDb.cachePaymentMethods(list); } catch (_) {}
        return list;
      }
      return [];
    } on DioException catch (e) {
      print('[API] getPaymentMethods hatası: ${e.message}');
      // Ağ hatası -> cache'ten dene (built-in fallback zaten var)
      return await _localDb.getCachedPaymentMethods().then((c) => c.map((m) => <String, dynamic>{
        'code': (m['code'] ?? '').toString(),
        'display_name': m['display_name']?.toString() ?? (m['code'] ?? '').toString(),
        'icon': m['icon']?.toString(),
        'is_builtin': m['is_builtin'] == 1,
      }).where((m) => (m['code'] as String).isNotEmpty).toList()).catchError((_) => <Map<String, dynamic>>[]);
    } catch (e) {
      print('[API] getPaymentMethods beklenmeyen hata: $e');
      return [];
    }
  }

  /// IP adresi formatı doğrulama (güvenlik)
  bool _isValidIpAddress(String ip) {
    if (ip.isEmpty) return false;

    // IPv4 formatı: x.x.x.x (her segment 0-255)
    final parts = ip.split('.');
    if (parts.length != 4) return false;

    for (final part in parts) {
      final num = int.tryParse(part);
      if (num == null || num < 0 || num > 255) return false;
    }

    // Sadece private IP aralıklarına izin ver (güvenlik)
    // 10.x.x.x, 172.16-31.x.x, 192.168.x.x
    final first = int.parse(parts[0]);
    final second = int.parse(parts[1]);

    if (first == 10) return true;
    if (first == 172 && second >= 16 && second <= 31) return true;
    if (first == 192 && second == 168) return true;

    print('[API] Public IP reddedildi (güvenlik): $ip');
    return false;
  }

  // =============================================
  // Kitchen Print (Mutfak Fişi)
  // =============================================

  /// Yazdırılmamış ürünleri getir ve yazdırıldı olarak işaretle
  // =============================================
  // MASA TAKIP (Sipariş Takip)
  // =============================================

  // Tum acik adisyonlarin acik item'larini tek sorguda getir
  // 🔴 Fable (tur 5): kalici hatada 2 sn'lik poll her turda ~3 KB'lik sqflite hatasi (SQL metni
  // dahil) logluyordu -> 1000'lik kuyruk 30 dk'da yalnizca bu hatayla dolup cevrimdisi birikmis
  // cokme/sync kayitlarini DUSURUYORDU. Ayni hata en fazla 5 dk'da bir yazilir; sorun bitince
  // bayrak sifirlanir, YENI kesinti tekrar loglanir.
  DateTime? _listeHataLogAn;
  static const Duration _listeHataLogAraligi = Duration(minutes: 5);

  void _listeHatasiniLogla(Object e) {
    final simdi = DateTime.now();
    final gecen = _listeHataLogAn == null ? null : simdi.difference(_listeHataLogAn!);
    if (gecen != null && !gecen.isNegative && gecen < _listeHataLogAraligi) return;
    _listeHataLogAn = simdi;
    final metin = e.toString();
    _logService.error(
      LogType.error,
      'Cevrimdisi masa takip sorgusu basarisiz',
      details: {
        // Ham sqflite hatasi SQL'in tamamini tasiyor; kirpilir (kuyruk ve 413 koruma).
        'hata': metin.length > 300 ? '${metin.substring(0, 300)}…' : metin,
        if (gecen != null) 'onceki_kayittan_sn': gecen.inSeconds,
      },
    );
  }

  Future<List<dynamic>> getPendingOrders() async {
    // v11: offline'da mirror'lanan item'lardan doldur (eskiden boş liste dönüyordu).
    // 🔴 Fable (19 Eyl / B6): lokal sorgu FIRLATIRSA (ör. eski kurulumda eksik kolon) hata
    // cagirana kadar cikiyor; masa takip ekraninin catch'i olmadigi icin spinner KILITLENIYOR.
    // Bos liste + error log: ekran acilir, sorun panelde gorunur.
    if (!_connectivity.isOnline) return await _pendingOrdersOfflineGuvenli();
    try {
      final response = await _dio.get('/api/pos/tickets/pending-orders');
      return (response.data['rows'] as List?) ?? [];
    } on DioException catch (_) {
      return await _pendingOrdersOfflineGuvenli(); // fake-online kurtarma
    } catch (e) {
      // 🔴 Fable (tur 5): Dio DISI hata (ornegin bicim/tip) da sessizce bos liste donuyordu —
      // ekran "siparis yok" gosterirdi. Ayni tipli hata: son bilinen liste korunur.
      _listeHatasiniLogla(e);
      throw CevrimdisiListeHatasi(e);
    }
  }

  Future<List<dynamic>> _pendingOrdersOfflineGuvenli() async {
    try {
      final r = await _localDb.getPendingOrdersOffline();
      _listeHataLogAn = null; // sorgu calisiyor: sonraki kesinti yeniden loglanabilsin
      return r;
    } catch (e) {
      // 🔴 Fable (tur 4): bos liste DONDURMEK gecici bir kilit/IO hatasinda masa takip
      // ekranini "siparis yok" gosteriyordu — garson bekleyen kalemleri GORMEZ. Tipli hata
      // firlatilir: ekran son bilinen listeyi korur ve uyari seridi gosterir.
      _listeHatasiniLogla(e);
      throw CevrimdisiListeHatasi(e);
    }
  }

  // Kalem teslim toggle (delivered_at null<->now())
  Future<Map<String, dynamic>> markItemAsServed({
    required int ticketId,
    required int itemId,
    int? waiterId,
  }) async {
    // v11: offline'da item'ı local'de teslim işaretle + sync_queue'ya mark_served ekle.
    if (!_connectivity.isOnline) {
      return await _localDb.markItemServedOffline(itemId, ticketId: ticketId, waiterId: waiterId);
    }
    try {
      final response = await _dio.post(
        '/api/pos/tickets/$ticketId/items/$itemId/mark-served',
        data: { if (waiterId != null) 'waiter_id': waiterId },
      );
      if (response.data['success'] == true) {
        // Fable K1: mirror'i da guncelle -> fallback poll teslimi gorsun (overlay TTL'de dusup geri gelmesin).
        await _localDb.markItemDeliveryMirror(itemId,
            ticketId: ticketId, delivered: response.data['action'] == 'delivered', waiterId: waiterId);
        _logService.logAction('Kalem teslim toggle', details: {
          'ticket_id': ticketId, 'item_id': itemId,
          'action': response.data['action'],
        });
      }
      return response.data;
    } on DioException catch (e) {
      return {'success': false, 'error': e.response?.data?['error'] ?? e.message};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  // 12 May 2026: v1.2.0 atomik akisa geri sarildi (race condition fix).
  // Backend printKitchen anlik printed=1 SET eder. Yazici fail olsa bile DB tutarli.
  // dryRun + markItemsPrinted/unmarkItemsPrinted 3-step flow KALDIRILDI cunku sahada
  // partial-failure / race condition cift fis ve "yazdirilacak urun yok" hatasi uretti.
  Future<Map<String, dynamic>> printKitchen({
    required int ticketId,
    int? waiterId,
    int? expectedTableId, // 🔴 6 Tem 2026 DÜZELTME 1: yanlis-masa fis guard (offline)
  }) async {
    // 6 Eki 2026 — KAYDI SUREN URUN VARSA ONCE ONU BEKLE. Cevrimici/cevrimdisi karari BEKLEMEDEN
    // SONRA verilir: bekleme sirasinda lokale dusen urun de cevrimdisi fise girer. Tum cagiranlar
    // (ticket_modal x2, add_item_modal x2, pos_screen) buradan gecer.
    await bekleyenUrunKayitlariniBekle();
    // OFFLINE PATH: lokal cache'lerden urun + yazici hesaplamasi yap, ayni format don.
    // - cached_products.printer_id (urun yazicisi)
    // - cached_sections.summary_printer_id (ozet fis)
    // - cached_printers (ip+port)
    // - local_ticket_items.printed=0 (yazdirilmamis urunler)
    // Yazdirma sonrasi mark_printed sync_queue'ya eklenir, online olunca backend'e printed=1 sync.
    if (!_connectivity.isOnline) {
      try {
        final result = await _buildOfflineKitchenResult(ticketId, expectedTableId: expectedTableId);
        if (result == null) {
          return {'success': false, 'error': 'Lokal ticket bulunamadi (offline)'};
        }
        // Sync queue'ya mark_printed ekle
        final items = result['items'] as List? ?? [];
        if (items.isNotEmpty) {
          final localItemIds = items.map((i) => i['local_id']).whereType<int>().toList();
          if (localItemIds.isNotEmpty) {
            await _localDb.markLocalItemsPrinted(localItemIds);
            // 21 Eki 2026: olcum logu — cevrimdisi fise giren kalemlerin sunucu id'leri. Sunucuda
            // panel_print_jobs ile karsilastirilip "daha once basilmis kalem yeniden basildi mi" kesin olculur.
            try {
              _logService.logAction('Mutfak fisi cevrimdisi hesaplandi', details: {
                'ticket_number': (result['ticket'] as Map?)?['ticket_number'],
                'local_item_ids': localItemIds,
                'server_item_ids': items.map((i) => i is Map ? i['server_id'] : null).whereType<int>().toList(),
                'item_count': items.length,
              });
            } catch (_) {}
            // 🟠 FINAL-FIX B: DOGRU id uzaylariyla enqueue. Eski kod ticketId'yi (offline ticket'ta
            // LOKAL id!) server_id kolonuna yaziyordu -> yanlis URL'e POST -> backend printed=0
            // kalir -> online devamda CIFT FIS. Simdi gercek local_id + (varsa) gercek server_id.
            final tLocalId = result['_local_ticket_id'] as int?;
            final tServerId = result['_server_ticket_id'] as int?;
            if (tLocalId != null) {
              await _localDb.enqueueMarkPrinted(
                localTicketId: tLocalId,
                serverTicketId: tServerId,
                itemLocalIds: localItemIds,
                waiterId: waiterId,
              );
            }
          }
        }
        return result;
      } catch (e) {
        _logService.error(LogType.error, 'Offline mutfak fisi hesapla hatasi', error: e, details: {'ticket_id': ticketId});
        return {'success': false, 'error': 'Offline mutfak fisi hatasi: $e'};
      }
    }

    try {
      // 21 Eki 2026 (I): cevrimdisi basilmis ama sunucuya ulasmamis printed=1 varsa ONCE ilet;
      // yoksa sunucu o kalemleri printed=0 gorup bu fiste YENIDEN basar.
      try {
        await _syncService.flushMarkPrintedForTicket(ticketId);
      } catch (e) {
        print('[API] mark_printed on-iletim atlandi: $e');
      }
      // 16 May 2026: Backend broadcast'te bu socket'i skip etmek için X-Socket-Id header
      String? mySocketId;
      try {
        mySocketId = _webSocketService.panelSocketId;
      } catch (_) {}
      // v1.2.0 davranisi: backend anlik printed=1 SET eder.
      final response = await _dio.post(
        '/api/pos/tickets/$ticketId/print-kitchen',
        data: { if (waiterId != null) 'waiter_id': waiterId },
        options: Options(
          headers: { if (mySocketId != null) 'X-Socket-Id': mySocketId },
        ),
      );
      if (response.data['success'] == true) {
        final sunucuKalemler = response.data['items'] as List? ?? const [];
        _logService.logAction('Mutfak fisi gonderildi', details: {
          'ticket_id': ticketId,
          'item_count': sunucuKalemler.length,
        });
        // 21 Eki 2026 (D): sunucu bu kalemleri atomik printed=1 yapti -> lokal ayna da hemen 1
        // (yoksa 90 sn icinde internet koparsa cevrimdisi fis bunlari yeniden basiyordu).
        // Yanit AYNEN doner; fis/kuyruk akisi degismez. Best-effort.
        final sIds = sunucuKalemler
            .map((i) => i is Map ? i['id'] : null)
            .map((v) => v is int ? v : int.tryParse('${v ?? ''}'))
            .whereType<int>()
            .toList();
        if (sIds.isNotEmpty) await _localDb.markItemsPrintedByServerIds(sIds);
      }
      return response.data;
    } on DioException catch (e) {
      print('[API] printKitchen hatası: ${e.message}');
      _logService.error(LogType.error, 'Mutfak fisi gonderme hatasi', error: e, details: {'ticket_id': ticketId});
      return {'success': false, 'error': e.response?.data?['error'] ?? e.message};
    }
  }

  /// Yaziciya basariyla bastiktan sonra item'lari printed=1 isaretle.
  /// Yazici fail olursa BU CAGRI YAPILMAZ; printed=0 kalir, sonraki "Mutfaga
  /// Gonder" tekrar dener (sessiz kayip onleme).
  ///
  /// jobIds: panel_print_jobs telemetri kayitlari (printed olarak isaretlenir).
  Future<bool> markItemsPrinted({
    required int ticketId,
    required List<int> itemIds,
    List<int>? jobIds,
  }) async {
    if (itemIds.isEmpty && (jobIds == null || jobIds.isEmpty)) return true;
    if (!_connectivity.isOnline) {
      _logService.warning(LogType.action, 'mark-items-printed atlandi: cevrimdisi', details: {
        'ticket_id': ticketId,
        'item_ids': itemIds,
        'job_ids': jobIds,
      });
      return false;
    }
    try {
      final response = await _dio.post(
        '/api/pos/tickets/$ticketId/mark-items-printed',
        data: {
          'item_ids': itemIds,
          if (jobIds != null && jobIds.isNotEmpty) 'job_ids': jobIds,
        },
      );
      return response.data['success'] == true;
    } on DioException catch (e) {
      print('[API] markItemsPrinted hatasi: ${e.message}');
      _logService.error(LogType.error, 'mark-items-printed hatasi', error: e, details: {
        'ticket_id': ticketId,
        'item_ids': itemIds,
        'job_ids': jobIds,
      });
      return false;
    }
  }

  /// Yazici fail olunca printed=1 -> printed=0 rollback + panel_print_jobs.status='failed'.
  /// printKitchen dryRun=true ile gonderildiyse zaten printed=0; bu cagri idempotent.
  /// Eski sunucuda endpoint yoksa 404 doner — sessizce false dondurulur, eski Flutter
  /// davranisi (printKitchen icinde printed=1 hemen set) bozulmaz.
  Future<bool> unmarkItemsPrinted({
    required int ticketId,
    required List<int> itemIds,
    List<int>? jobIds,
    String? error,
  }) async {
    if (itemIds.isEmpty && (jobIds == null || jobIds.isEmpty)) return true;
    if (!_connectivity.isOnline) return false;
    try {
      final response = await _dio.post(
        '/api/pos/tickets/$ticketId/unmark-items-printed',
        data: {
          'item_ids': itemIds,
          if (jobIds != null && jobIds.isNotEmpty) 'job_ids': jobIds,
          if (error != null) 'error': error,
        },
      );
      return response.data['success'] == true;
    } on DioException catch (e) {
      print('[API] unmarkItemsPrinted hatasi: ${e.message}');
      _logService.error(LogType.error, 'unmark-items-printed hatasi', error: e, details: {
        'ticket_id': ticketId,
        'item_ids': itemIds,
        'job_ids': jobIds,
      });
      return false;
    }
  }

  /// Yazdirma fail oldu — telemetriye bildir.
  /// Sunucuda panel_print_jobs.status = 'failed', failed_at = NOW(), error doldurulur.
  Future<bool> reportPrintFailed({
    required int ticketId,
    required int jobId,
    required String error,
  }) async {
    if (!_connectivity.isOnline) return false;
    try {
      final response = await _dio.post(
        '/api/pos/tickets/$ticketId/report-print-failed',
        data: {'job_id': jobId, 'error': error},
      );
      return response.data['success'] == true;
    } on DioException catch (e) {
      print('[API] reportPrintFailed hatasi: ${e.message}');
      return false;
    }
  }

  /// Yazici heartbeat — periyodik olarak DLE EOT 1 sonucunu sunucuya yaz.
  /// Sunucuda panel_pos_printers.last_seen_at, last_status, last_error guncellenir.
  Future<bool> printerHeartbeat({
    required int printerId,
    required String status, // 'online' | 'offline' | 'paper_out' | 'cover_open'
    String? error,
  }) async {
    if (!_connectivity.isOnline) return false;
    try {
      final response = await _dio.post(
        '/api/pos/printers/$printerId/heartbeat',
        data: {
          'status': status,
          if (error != null) 'error': error,
        },
      );
      return response.data['success'] == true;
    } on DioException catch (e) {
      // Heartbeat patlamasi POS akisini etkilemesin — sadece sessiz logla
      print('[API] printerHeartbeat hatasi: ${e.message}');
      return false;
    }
  }

  // =============================================
  // Web POS Print Jobs — DB-polling + atomic claim (12 Haz 2026)
  // Basim yetkisi SADECE claim'den gelir: 2 POS ayni job'i ayni anda gorse
  // bile claim'i kazanan TEK POS basar (cift fis onleme DB'de atomik).
  // ONLINE-ONLY: bu cagrilar offline sync kuyruguna ASLA GIRMEZ.
  // =============================================

  /// Bekleyen Web POS fis islerini getirir.
  /// Yanit elemanlari: { id, job_type, printer: {ip, port},
  /// items: [{product_name, quantity, notes, unit_price}], ticket: {...} }
  Future<List<dynamic>> getWebposPendingPrintJobs() async {
    if (!_connectivity.isOnline) return [];
    try {
      final response = await _dio.get('/api/pos/print-jobs/pending');
      final data = response.data;
      if (data is List) return data;
      if (data is Map && data['jobs'] is List) return data['jobs'] as List;
      return [];
    } on DioException catch (e) {
      print('[API] getWebposPendingPrintJobs hatasi: ${e.message}');
      return [];
    } catch (e) {
      print('[API] getWebposPendingPrintJobs beklenmeyen hata: $e');
      return [];
    }
  }

  /// Print job'i atomik olarak sahiplenir.
  /// SADECE HTTP 200 && claimed==true ise true doner; 409 (baska POS kapti)
  /// dahil diger HER durum false — false donerse YAZDIRMA YAPILMAZ.
  Future<bool> claimPrintJob(int jobId) async {
    if (!_connectivity.isOnline) return false;
    try {
      final response = await _dio.post('/api/pos/print-jobs/$jobId/claim');
      return response.statusCode == 200 &&
          response.data is Map &&
          response.data['claimed'] == true;
    } on DioException catch (e) {
      // 409 = job baska POS tarafindan claim edildi — normal akis, sessiz false
      if (e.response?.statusCode != 409) {
        print('[API] claimPrintJob hatasi (#$jobId): ${e.message}');
      }
      return false;
    } catch (e) {
      print('[API] claimPrintJob beklenmeyen hata (#$jobId): $e');
      return false;
    }
  }

  /// Claim edilen job'in yazdirma sonucunu sunucuya bildirir.
  Future<bool> reportPrintJobResult(int jobId, {required bool ok, String? error}) async {
    if (!_connectivity.isOnline) return false;
    try {
      final response = await _dio.post(
        '/api/pos/print-jobs/$jobId/result',
        data: {
          'ok': ok,
          if (error != null) 'error': error,
        },
      );
      return response.data is Map && response.data['success'] == true;
    } on DioException catch (e) {
      print('[API] reportPrintJobResult hatasi (#$jobId): ${e.message}');
      return false;
    } catch (e) {
      print('[API] reportPrintJobResult beklenmeyen hata (#$jobId): $e');
      return false;
    }
  }

  // =============================================
  // Sync & Connectivity
  // =============================================

  Future<void> syncPendingItems() async {
    await _syncService.syncPendingItems();
  }

  Future<void> refreshCache() async {
    await _syncService.refreshCache();
  }

  // =============================================
  // Offline Data Management
  // =============================================

  /// Offline işlemlerin özetini getir (UI için)
  Future<Map<String, dynamic>> getOfflineDataSummary() async {
    return await _syncService.getSyncStatus();
  }

  /// Hatalı işlemi tekrar dene
  Future<void> retrySyncItem(int syncId) async {
    await _syncService.retrySyncItem(syncId);
  }

  /// Hatalı işlemi sil
  Future<void> deleteSyncItem(int syncId) async {
    await _syncService.deleteSyncItem(syncId);
  }

  /// Bir işleme bağımlı (henüz sync olmamış) alt işlemler — manuel silme uyarısı için (Fable Fix 4).
  Future<List<Map<String, dynamic>>> getDependentSyncItems(int syncId) async {
    return await _localDb.getDependentSyncItems(syncId);
  }

  /// Tüm hatalı işlemleri temizle
  Future<void> clearFailedSyncItems() async {
    await _syncService.clearFailedItems();
  }

  // OFFLINE MUTFAK FISI HESABI — backend printKitchen mantigi lokal'de
  // Cikti formati backend ile birebir ayni ki add_item_modal._sendToKitchen
  // hem online hem offline ayni kodla calissin.
  // Format: { success, items, ticket, printerGroups: [{printer_id, printer_name,
  //          printer_ip, printer_port, items, type}] }
  Future<Map<String, dynamic>?> _buildOfflineKitchenResult(int ticketId, {int? expectedTableId}) async {
    // Lokal ticket cache + section + summary_printer_id.
    // ticketId local_id VEYA server_id olabilir (getLocalTicketWithSection ikisini de arar).
    final ticketRow = await _localDb.getLocalTicketWithSection(ticketId);
    if (ticketRow == null) return null;

    // 🔴 6 Tem 2026 DÜZELTME 1 (KRİTİK-PRINT): YANLIS-MASA GUARD. getLocalTicketWithSection
    // local_id/server_id cakismasinda (nadir ama mumkun) yanlis masanin ticket'ini donebilir.
    // Caller (add_item_modal/ticket_modal) hangi masada oldugunu BILIR -> expectedTableId gecer.
    // Donen ticket beklenen masaya AIT DEGILSE fis basma (baska masaya yanlis fis + printed=1'i onle).
    if (expectedTableId != null) {
      final rowTableId = ticketRow['table_id'];
      final rowTid = rowTableId is int ? rowTableId : int.tryParse(rowTableId?.toString() ?? '');
      if (rowTid != null && rowTid != expectedTableId) {
        print('[API] ⚠ Offline kitchen ABORT: ticket masasi ($rowTid) != beklenen ($expectedTableId) — yanlis-masa fis onlendi');
        return {'success': false, 'error': 'Ticket masa uyumsuzlugu (offline guard)'};
      }
    }
    // summary_printer_id JOIN'le geldi (cached_sections.summary_printer_id)
    int? summaryPrinterId = ticketRow['summary_printer_id'] as int?;

    // 6 Tem 2026 (offline fix Adim 3): item'lari GERCEK local_id ile cek. ticketId server_id
    // ise (online acilan/mirror'lanan ticket) getUnprintedLocalItems local_ticket_id bekledigi
    // icin dogrudan server_id ile arayamayiz; ticketRow'dan cozdugumuz local_id'yi kullan.
    final resolvedLocalId = ticketRow['local_id'] as int;
    // Yazdirilmamis itemlar (printed=0 + active)
    final unprinted = await _localDb.getUnprintedLocalItems(resolvedLocalId);
    if (unprinted.isEmpty) {
      return {
        'success': true,
        'message': 'Yazdirilacak yeni urun yok',
        'items': [],
        'ticket': {
          'ticket_number': ticketRow['ticket_number'],
          'table_number': ticketRow['table_number'],
          'section_name': ticketRow['section_name'],
          'waiter_name': ticketRow['waiter_name'],
        },
        'printerGroups': [],
      };
    }

    // Yazici gruplari olustur
    // 19 Eyl 2026 — ONLINE KOLLA PARITE (Mustafa karari): backend printers.js printKitchen
    //   (a) URUNUN skip_pos_print=true oldugu kalemi SESSIZCE atlar (icecek vb.) — bayrak
    //       v22'den beri cached_products'ta; sorgu COALESCE(urun, kalem, 0) okur,
    //   (b) yazicisi ATANMAMIS (printer_id NULL) kalemi atlar ve unassigned_items ile bildirir.
    // Cevrimdisi kol ikisini de yapmiyordu: 19 Eyl'de Didi x2 + Ayran (yazicisiz/skip) KASA
    // yazicisina "mutfak fisi" olarak cikti. Artik ayni kural burada da uygulanir.
    // ⚠️ AYRIM: printer_id VAR ama yazici onbellekte yoksa (IP cozulemedi) kalem ATILMAZ —
    // bu bizim cache eksigimiz, urun ayari degil; eski davranis (varsayilan yaziciya dusme)
    // korunur, yoksa sessiz fis kaybi olur (6 Tem 2026 offline fix Adim 4).
    final List<Map<String, dynamic>> unassignedItems = [];
    final Map<String, Map<String, dynamic>> printerGroups = {};
    // 25 Ara 2026: ek yazicilar. Hata -> bos harita -> yalniz birinci yazici (bugunku davranis).
    Map<int, List<int>> ekIdler = const {};
    final Map<int, Map<String, dynamic>> ekYazicilar = {};
    try {
      ekIdler = await _localDb.ekYaziciIdleri(unprinted.map((i) => i['product_id']).whereType<int>());
      if (ekIdler.isNotEmpty) {
        for (final y in await _localDb.getCachedPrinters()) {
          ekYazicilar[y['id'] as int] = y;
        }
      }
    } catch (e) {
      ekIdler = const {};
      print('[API] cevrimdisi ek yazicilar atlandi: $e');
    }
    for (final item in unprinted) {
      final skipPos = item['skip_pos_print'];
      if (skipPos == true || skipPos == 1) continue; // (a) sessizce atla
      final printerId = item['printer_id'] as int?;
      if (printerId == null) {
        // 🔴 Fable: pasif/stoksuz urun ONBELLEGE HIC GIRMIYOR (products ucu yalniz aktif+stokta
        // olani dondurur) -> p.printer_id NULL gelir ama urun "yazicisiz" DEGILDIR; backend o
        // urunu kendi yazicisina basar. Ayirt et: urun onbellekte yoksa ESKI davranis
        // (varsayilan yaziciya bas), yalnizca onbellekteki urunun yazicisi yoksa atla.
        if (item['cached_product_id'] == null) {
          final key = 'default';
          if (!printerGroups.containsKey(key)) {
            printerGroups[key] = {
              'printer_id': null,
              'printer_name': 'Varsayilan',
              'printer_ip': null,
              'printer_port': 9100,
              'items': <Map<String, dynamic>>[],
              'type': 'kitchen',
            };
          }
          (printerGroups[key]!['items'] as List).add(item);
          continue;
        }
        unassignedItems.add({
          'id': item['server_id'] ?? item['local_id'],
          'product_name': item['product_name'],
        });
        continue; // (b) yazicisiz urun basilmaz, garsona uyari gider
      }
      final groupKey = printerId.toString();
      if (!printerGroups.containsKey(groupKey)) {
        final Map<String, dynamic>? printer =
            await _localDb.getCachedPrinterById(printerId);
        printerGroups[groupKey] = {
          'printer_id': printerId,
          'printer_name': printer?['name'] ?? 'Varsayilan',
          'printer_ip': printer?['ip_address'],
          'printer_port': printer?['port'] ?? 9100,
          'items': <Map<String, dynamic>>[],
          'type': 'kitchen',
        };
      }
      (printerGroups[groupKey]!['items'] as List).add(item);
      final ekler = ekIdler[item['product_id']];
      // Birinci yazicinin IP'si cozulemediyse fis varsayilan yaziciya duser (eski davranis); ek eklenmez, ayni yaziciya iki kez gidebilirdi.
      if (ekler != null && (printerGroups[groupKey]!['printer_ip'] ?? '').toString().trim().isNotEmpty) {
        final b = printerGroups[groupKey]!;
        for (final y in EkYazici.hedefler(
            birinciId: printerId,
            birinci: {'ip_address': b['printer_ip'], 'port': b['printer_port']},
            ekler: ekler,
            yazicilar: ekYazicilar)) {
          final g = printerGroups.putIfAbsent(y['id'].toString(), () => {
                'printer_id': y['id'],
                'printer_name': y['name'] ?? 'Varsayilan',
                'printer_ip': y['ip_address'],
                'printer_port': int.tryParse((y['port'] ?? '').toString()) ?? 9100,
                'items': <Map<String, dynamic>>[],
                'type': 'kitchen',
              });
          (g['items'] as List).add(item);
        }
      }
    }

    // Ozet fis yazicisi (varsa, tum unprinted itemlari icerir)
    if (summaryPrinterId != null) {
      final summaryPrinter = await _localDb.getCachedPrinterById(summaryPrinterId);
      if (summaryPrinter != null) {
        printerGroups['summary_$summaryPrinterId'] = {
          'printer_id': summaryPrinterId,
          'printer_name': summaryPrinter['name'] ?? 'Ozet Fis',
          'printer_ip': summaryPrinter['ip_address'],
          'printer_port': summaryPrinter['port'] ?? 9100,
          'items': unprinted,
          'type': 'summary',
        };
      }
    }

    return {
      'success': true,
      'offline': true,
      'items': unprinted,
      'unassigned_items': unassignedItems, // online kolla ayni alan adi (turuncu uyari)
      'ticket': {
        'ticket_number': ticketRow['ticket_number'],
        'table_number': ticketRow['table_number'],
        'section_name': ticketRow['section_name'],
        'waiter_name': ticketRow['waiter_name'],
      },
      'printerGroups': printerGroups.values.toList(),
      // 🟠 6 Tem 2026 FINAL-FIX B: mark_printed enqueue'sunun DOGRU id uzaylarini bilmesi icin
      // cozulen ticket'in gercek local_id + server_id'si (ic kullanim, UI'da gosterilmez).
      '_local_ticket_id': ticketRow['local_id'],
      '_server_ticket_id': ticketRow['server_id'],
    };
  }

  void dispose() {
    _syncService.dispose();
    _connectivity.dispose();
  }
}
