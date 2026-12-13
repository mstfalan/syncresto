import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:esc_pos_utils/esc_pos_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'log_service.dart';
import 'local_db_service.dart';
import 'connectivity_service.dart'; // Faz 2 K6: offline'da rapor aninda persist
import 'storage_service.dart'; // 24 Agu 2026: 'Fis Basim' satiri toggle (getShowKitchenPrintTime)
import 'mutfak_birlestir.dart'; // 6 Eki 2026: mutfak fisinde ayni kalemleri birlestir
import 'kalem_bolme.dart'; // 28 Eki 2026: bolunmus kalem (parcali odeme "Bol") fis kurallari

/// Yazıcı türleri
enum PrinterType {
  kitchen,  // Mutfak
  bar,      // Bar
  cashier,  // Kasa/Adisyon
}

class PrinterService {
  static final PrinterService _instance = PrinterService._internal();
  factory PrinterService() => _instance;
  PrinterService._internal();

  final LogService _logService = LogService();
  final LocalDbService _localDb = LocalDbService();

  /// 6 Eyl 2026: kuyruk işi tamamlanınca (arka plan retry veya manuel) queue id yayınlanır —
  /// KitchenPrintRetryModal açıkken ilgili satırı düşürür, kullanıcı aynı fişi ikinci kez basmaz.
  final StreamController<int> _queueJobCompletedCtrl = StreamController<int>.broadcast();
  Stream<int> get queueJobCompleted => _queueJobCompletedCtrl.stream;

  /// Kuyruk kaydının anlık durumu ('pending' | 'printing' | 'completed' | 'failed' | null=yok).
  Future<String?> getQueueJobStatus(int queueId) async {
    try {
      final job = await _localDb.getPrintJob(queueId);
      return job?['status'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Manuel (popup) basım için işi ATOMİK sahiplen (pending → printing). false = dokunma.
  Future<bool> claimQueueJobForManual(int queueId) async {
    try {
      return await _localDb.claimPrintJobForSending(queueId);
    } catch (_) {
      return false;
    }
  }

  /// Manuel basım başarısız → claim'i bırak ki arka plan kuyruğu denemeye devam etsin.
  Future<void> releaseQueueJobClaim(int queueId) async {
    try {
      await _localDb.releasePrintJobClaim(queueId);
    } catch (_) {}
  }

  String? _cachedBrandName;
  Future<String> _getBrandName({String? overrideFromSettings}) async {
    if (overrideFromSettings != null && overrideFromSettings.trim().isNotEmpty) {
      return overrideFromSettings;
    }
    if (_cachedBrandName != null) return _cachedBrandName!;
    try {
      final prefs = await SharedPreferences.getInstance();
      _cachedBrandName = prefs.getString('theme_brand_name') ?? 'SyncResto POS';
    } catch (_) {
      _cachedBrandName = 'SyncResto POS';
    }
    return _cachedBrandName!;
  }

  void invalidateBrandNameCache() {
    _cachedBrandName = null;
  }

  Map<String, Map<String, dynamic>> _printers = {};

  // Sunucudan gelen yazıcılar (read-only cache)
  List<Map<String, dynamic>> _serverPrinters = [];

  // Eski tek yazıcı desteği (geriye uyumluluk)
  Map<String, dynamic>? _printerSettings;

  // Callback for print status
  Function(String message, bool isError)? onStatusChange;

  // Callback for discovered printers
  Function(List<Map<String, dynamic>>)? onPrintersFound;

  /// Sunucudan gelen yazıcılar (read-only)
  List<Map<String, dynamic>> get serverPrinters => List.unmodifiable(_serverPrinters);

  Future<void> loadSettings() async {
    try {
      await _loadBeepIps(); // beep ayarları (IP bazlı, printers_multi'den bağımsız)
      final prefs = await SharedPreferences.getInstance();

      // Yeni çoklu yazıcı ayarlarını yükle
      final printersJson = prefs.getString('printers_multi');
      if (printersJson != null) {
        final decoded = jsonDecode(printersJson) as Map<String, dynamic>;
        _printers = decoded.map((key, value) =>
          MapEntry(key, Map<String, dynamic>.from(value)));
        print('[Printer] Coklu yazici ayarlari yuklendi: ${_printers.keys.toList()}');
      }

      // Eski tek yazıcı ayarlarını da yükle (geriye uyumluluk)
      final settingsJson = prefs.getString('printer_settings');
      if (settingsJson != null) {
        _printerSettings = jsonDecode(settingsJson);
        print('[Printer] Eski ayarlar yuklendi: $_printerSettings');

        // Eski ayarı kasa yazıcısı olarak migrate et
        if (_printers.isEmpty && _printerSettings != null) {
          _printers['cashier'] = Map<String, dynamic>.from(_printerSettings!);
          _printers['cashier']!['type'] = 'cashier';
          _printers['cashier']!['name'] = _printerSettings!['name'] ?? 'Kasa Yazicisi';
          await _savePrinters();
        }
      }
    } catch (e) {
      print('[Printer] Ayarlar yuklenemedi: $e');
    }
  }

  /// Sunucudan yazıcı listesini yükle (ApiService üzerinden)
  /// Bu metod admin panelden eklenen yazıcıları getirir
  Future<void> loadFromServer(Future<List<Map<String, dynamic>>> Function() fetchPrinters) async {
    try {
      final printers = await fetchPrinters();

      if (printers.isNotEmpty) {
        _serverPrinters = printers;
        print('[Printer] Sunucudan ${printers.length} yazici yuklendi');

        // Önce sunucudan gelen yazıcıları temizle (yeniden yükle)
        _printers.removeWhere((key, value) => value['fromServer'] == true);

        // Sunucu yazıcılarını local cache'e ekle - HER YAZICI AYRI KEY İLE
        for (final p in printers) {
          // Sadece aktif yazıcıları ekle
          if (p['is_active'] != true && p['is_active'] != 1) continue;

          final departments = p['departments'] as List? ?? [];
          final printerId = p['id'];

          // Her yazıcı kendi ID'siyle kaydedilir: printer_1, printer_2, ...
          final key = 'printer_$printerId';

          // Departman bilgisi (birincil, UI/geriye uyum için — dizideki ilk bilinen departman)
          String department = 'other';
          for (final dep in const ['kitchen', 'bar', 'cashier']) {
            if (departments.contains(dep)) { department = dep; break; }
          }

          _printers[key] = {
            'id': printerId,
            'name': p['name'],
            'ip': p['ip_address'] ?? p['ip'],
            'port': p['port'] ?? 9100,
            'type': key,
            'department': department,
            'departments': departments,
            'fromServer': true,
          };
          print('[Printer] Yazici eklendi: ${p['name']} (${p['ip_address'] ?? p['ip']}) -> $key');

          // 15 Tem 2026: departman ALIAS KEY(ler). _getPrinterConfig('cashier'/'kitchen'/'bar') KEY arar;
          // 'printer_$id' key'i onu bulamiyordu -> "Yazdir" (cashier) fallback ilk yaziciya basiyordu.
          // FABLE FIX: bir yazıcı BİRDEN ÇOK departmana ait olabilir (departments dizisi) -> HER departman
          // için alias yaz (if/else-if değil for). Aynı departmanda 2. yazıcı gelirse İLK gelen KORUNUR
          // (ezme yok — ürün-bazlı yönlendirme zaten printer_$id ile yapılır, alias sadece fallback hedefi).
          for (final dep in const ['kitchen', 'bar', 'cashier']) {
            if (!departments.contains(dep)) continue;
            if (_printers.containsKey(dep)) continue; // ilk gelen korunur, ezme yok
            _printers[dep] = {
              ..._printers[key]!,
              'type': dep,
              'fromServer': true,
              'isAlias': true, // allPrinters bunu gizler (cift kart olmasin)
            };
          }
        }
        await _savePrinters();
        print('[Printer] Toplam ${_printers.length} yazici kayitli');
      }
    } catch (e) {
      print('[Printer] Sunucudan yazici yuklenemedi: $e');
    }
  }

  /// Sunucudan gelen yazıcı var mı?
  bool get hasServerPrinters => _serverPrinters.isNotEmpty;

  Future<void> _savePrinters() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('printers_multi', jsonEncode(_printers));
      print('[Printer] Coklu yazici ayarlari kaydedildi');
    } catch (e) {
      print('[Printer] Ayarlar kaydedilemedi: $e');
    }
  }

  /// Yeni yazıcı ekle veya güncelle
  Future<void> addPrinter(String type, Map<String, dynamic> settings) async {
    settings['type'] = type;
    _printers[type] = settings;
    await _savePrinters();

    // Geriye uyumluluk için eski ayarı da güncelle (ilk yazıcı)
    if (_printerSettings == null) {
      _printerSettings = settings;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('printer_settings', jsonEncode(settings));
    }
  }

  /// Yazıcı sil
  Future<void> removePrinter(String type) async {
    _printers.remove(type);
    await _savePrinters();
  }

  /// Tüm yazıcıları getir (departman ALIAS kayıtları hariç — çift kart olmasın)
  List<Map<String, dynamic>> get allPrinters {
    return _printers.entries
      .where((e) => e.value['isAlias'] != true)
      .map((e) => {
        ...e.value,
        'type': e.key,
      }).toList();
  }

  /// Belirli türdeki yazıcıyı getir
  Map<String, dynamic>? getPrinter(String type) {
    return _printers[type];
  }

  /// Eski API - geriye uyumluluk için
  Future<void> saveSettings(Map<String, dynamic> settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('printer_settings', jsonEncode(settings));
      _printerSettings = settings;

      // Yeni sisteme de ekle (kasa yazıcısı olarak)
      final type = settings['type'] ?? 'cashier';
      _printers[type] = settings;
      await _savePrinters();

      print('[Printer] Ayarlar kaydedildi');
    } catch (e) {
      print('[Printer] Ayarlar kaydedilemedi: $e');
    }
  }

  Map<String, dynamic>? get settings => _printerSettings;

  bool get isConfigured {
    // En az bir yazıcı ayarlı mı?
    if (_printers.isNotEmpty) {
      return _printers.values.any((p) =>
        p['ip'] != null && p['ip'].toString().isNotEmpty);
    }
    // Eski tek yazıcı kontrolü
    return _printerSettings != null &&
        _printerSettings!['ip'] != null &&
        _printerSettings!['ip'].toString().isNotEmpty;
  }

  /// Belirli tür yazıcı ayarlı mı?
  bool isPrinterConfigured(String type) {
    final printer = _printers[type];
    return printer != null &&
        printer['ip'] != null &&
        printer['ip'].toString().isNotEmpty;
  }

  /// Yazıcı türü için Türkçe isim
  static String getPrinterTypeName(String type) {
    switch (type) {
      case 'kitchen': return 'Mutfak';
      case 'kitchen2': return 'Mutfak 2';
      case 'bar': return 'Bar';
      case 'cashier': return 'Kasa';
      default:
        if (type.startsWith('printer_')) return 'Ozel';
        return type;
    }
  }

  /// Yazıcı IP ve port bilgisini al (tür veya varsayılan)
  Map<String, dynamic>? _getPrinterConfig(String? type) {
    if (type != null && _printers.containsKey(type)) {
      return _printers[type];
    }
    // Varsayılan: kasa yazıcısı veya ilk bulunan
    if (_printers.containsKey('cashier')) {
      return _printers['cashier'];
    }
    if (_printers.isNotEmpty) {
      return _printers.values.first;
    }
    return _printerSettings;
  }

  /// 6 Tem 2026 (offline fix Adim 4): Default mutfak yazicisinin ip/port'unu doner (varsa).
  /// add_item_modal, printer_ip=null grubu (urun yazicisi atanmamis) default yaziciya basilip
  /// o da BASARISIZ olursa item'lari retry kuyruguna almak icin kullanir -> SESSIZ FIS KAYBI onlenir.
  /// null donerse default yazici da yok demektir (kuyruga alinamaz, kullanici uyarilir).
  Map<String, dynamic>? getKitchenPrinterConfig() {
    final config = _getPrinterConfig('kitchen');
    if (config == null || config['ip'] == null || (config['ip'] as String).isEmpty) return null;
    return {'ip': config['ip'], 'port': config['port'] ?? 9100};
  }

  /// Prints a ticket receipt
  /// 24 Agu 2026 (P4): targetIp verilirse o yaziciya basar ("Yazdir" coklu-yazici secimi).
  /// Verilmezse BUGUNKU yol aynen: _getPrinterConfig('cashier'). addToPrintQueue printerIp=ip
  /// (=hedef) oldugu icin kuyruk retry'i de AYNI hedefe gider (ek is yok).
  Future<bool> printTicket(Map<String, dynamic> ticket,
      {String? printerType, String? targetIp, int? targetPort, String? targetName}) async {
    final config = (targetIp != null && targetIp.isNotEmpty)
        ? <String, dynamic>{'ip': targetIp, 'port': targetPort ?? 9100, 'name': targetName ?? 'Yazici'}
        : _getPrinterConfig(printerType ?? 'cashier');
    if (config == null || config['ip'] == null) {
      onStatusChange?.call('Yazici ayarlanmamis', true);
      _logService.warning(LogType.action, 'Fis yazdirma basarisiz: yazici ayarlanmamis', details: {
        'ticket_number': ticket['ticket_number'],
        'printer_type': printerType ?? 'cashier',
      });
      return false;
    }

    try {
      onStatusChange?.call('Yazici baglaniyor...', false);

      final ip = config['ip'] as String;
      final port = config['port'] as int? ?? 9100;
      final printerName = config['name'] as String? ?? 'Yazici';

      // Generate receipt bytes
      final bytes = await _generateTicketReceipt(ticket);

      // Send to printer
      final success = await _sendToPrinter(ip, port, bytes);

      if (success) {
        onStatusChange?.call('Fis yazdirildi', false);
        _logService.logAction('Fis yazdirildi', details: {
          'ticket_number': ticket['ticket_number'],
          'printer_ip': ip,
          'printer_type': printerType ?? 'cashier',
        });
        return true;
      }

      // Print failed — enqueue for retry. Status is reported through onStatusChange.
      // We return TRUE because the system has accepted responsibility for the job
      // (queue will retry); a hard "Yazici hatasi" red toast on top is misleading.
      await _localDb.addToPrintQueue(
        printType: 'ticket',
        printerIp: ip,
        printerPort: port,
        printerName: printerName,
        receiptData: {'ticket': ticket, 'printerType': printerType ?? 'cashier'},
      );
      onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
      _logService.warning(LogType.action, 'Fis kuyruga eklendi', details: {
        'ticket_number': ticket['ticket_number'],
        'printer_ip': ip,
      });
      return true;
    } catch (e) {
      print('[Printer] Ticket yazdirilirken hata: $e');

      // Hata durumunda da kuyruğa ekle — kuyruğa eklenirse caller'a true dön ki
      // çift hata bildirimi gösterilmesin.
      final cfg = config; // P4: hedef verildiyse ona, yoksa bugunku cashier config'i (guard sonrasi non-null)
      if (cfg['ip'] != null) {
        await _localDb.addToPrintQueue(
          printType: 'ticket',
          printerIp: cfg['ip'] as String,
          printerPort: cfg['port'] as int? ?? 9100,
          printerName: cfg['name'] as String? ?? 'Yazici',
          receiptData: {'ticket': ticket, 'printerType': printerType ?? 'cashier'},
        );
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
        // Gercek error sadece kuyruga bile alinmayan durumlarda atilir.
        _logService.warning(LogType.action, 'Fis kuyruga alindi (otomatik retry)', details: {
          'ticket_number': ticket['ticket_number'],
          'error': e.toString(),
        });
        return true;
      }

      onStatusChange?.call('Hata: $e', true);
      _logService.error(LogType.error, 'Fis yazdirma hatasi (kuyruga eklenemedi)', error: e, details: {
        'ticket_number': ticket['ticket_number'],
      });
      return false;
    }
  }

  /// Prints an order receipt (for kitchen/bar)
  /// targetPrinter: Sunucudan gelen hedef yazıcı bilgisi (online siparişler için)
  Future<bool> printOrderReceipt(
    Map<String, dynamic> order,
    String department,
    {String? printerType, Map<String, dynamic>? targetPrinter, bool enqueueOnFail = true}
  ) async {
    // 24 Tem 2026 (Fable D): enqueueOnFail=false → başarısızlıkta kuyruğa YENİ satır EKLEME.
    // Çıkmayan-fiş pop-up'ının "Tekrar Yazdır"ı bunu kullanır: fiş zaten kuyrukta failed;
    // tekrar fail olursa mükerrer satır + çift bildirim + kuyruk şişme OLMASIN (modal'ın
    // kitchen yolunda printKitchenReceiptToIp bare-send kullanması gibi). Normal online
    // yazdırma (onPrintRequest) enqueueOnFail=true (varsayılan) — otomatik retry için kuyruğa alır.
    String ip;
    int port;
    String type;

    // Hedef yazıcı belirtilmişse onu kullan (online sipariş)
    final printerIp = targetPrinter?['ip_address'] ?? targetPrinter?['ip'];
    if (targetPrinter != null && printerIp != null) {
      ip = printerIp as String;
      port = (targetPrinter['port'] as num?)?.toInt() ?? 9100;
      type = targetPrinter['name'] ?? 'online';
      print('[Printer] Hedef yazici kullaniliyor: $ip:$port (${targetPrinter['name']})');
    } else {
      // Eski davranış: departmana göre yazıcı türünü belirle
      type = printerType ?? _departmentToPrinterType(department);
      final config = _getPrinterConfig(type);

      if (config == null || config['ip'] == null) {
        onStatusChange?.call('${PrinterService.getPrinterTypeName(type)} yazicisi ayarlanmamis', true);
        _logService.warning(LogType.action, 'Siparis fisi yazdirma basarisiz: yazici ayarlanmamis', details: {
          'order_number': order['order_number'],
          'department': department,
          'printer_type': type,
        });
        return false;
      }

      ip = config['ip'] as String;
      port = config['port'] as int? ?? 9100;
    }

    try {
      onStatusChange?.call('Siparis fisi yazdirilyor...', false);

      // Generate order receipt bytes
      final bytes = await _generateOrderReceipt(order, department);

      // Send to printer
      final success = await _sendToPrinter(ip, port, bytes);

      if (success) {
        final printerName = targetPrinter?['name'] ?? PrinterService.getPrinterTypeName(type);
        onStatusChange?.call('Siparis fisi yazdirildi ($printerName)', false);
        _logService.logAction('Siparis fisi yazdirildi', details: {
          'order_number': order['order_number'],
          'department': department,
          'printer_ip': ip,
          'printer_name': printerName,
          'is_online_order': targetPrinter != null,
        });
      } else if (enqueueOnFail) {
        // Başarısız - kuyruğa ekle (SADECE enqueueOnFail=true; pop-up retry'ta false → mükerrer önlenir)
        final printerName = targetPrinter?['name'] ?? PrinterService.getPrinterTypeName(type);
        await _localDb.addToPrintQueue(
          printType: _orderQueueType(department),
          printerIp: ip,
          printerPort: port,
          printerName: printerName,
          receiptData: {'order': order, 'department': department},
        );
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
        _logService.warning(LogType.action, 'Siparis fisi kuyruga alindi (otomatik retry)', details: {
          'order_number': order['order_number'],
          'department': department,
          'printer_ip': ip,
        });
      }

      return success;
    } catch (e) {
      print('[Printer] Order yazdirilirken hata: $e');
      // Hata durumunda kuyruğa ekle (SADECE enqueueOnFail=true)
      if (enqueueOnFail) {
        final printerName = targetPrinter?['name'] ?? PrinterService.getPrinterTypeName(type);
        await _localDb.addToPrintQueue(
          printType: _orderQueueType(department),
          printerIp: ip,
          printerPort: port,
          printerName: printerName,
          receiptData: {'order': order, 'department': department},
        );
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
        _logService.warning(LogType.action, 'Siparis fisi kuyruga alindi (exception path)', details: {
          'order_number': order['order_number'],
          'department': department,
          'error': e.toString(),
        });
      }
      return false;
    }
  }

  /// Departman adından yazıcı türünü belirle
  String _departmentToPrinterType(String department) {
    final dept = department.toLowerCase();
    if (dept.contains('mutfak') || dept.contains('kitchen')) {
      return 'kitchen';
    } else if (dept.contains('bar')) {
      return 'bar';
    }
    return 'kitchen'; // Varsayılan mutfak
  }

  /// 24 Tem 2026: printOrderReceipt fail'inde kuyruk print_type'i.
  /// MUTFAK/BAR fişi ise 'kitchen_order' (çıkmayan-fiş bildirimi görsün — getFailedKitchenPrints
  /// hem 'kitchen' hem 'kitchen_order' okur; retry _regenerateReceipt order-formatını kullanır).
  /// KASA/WEB-özet fişi ise 'order' (mutfak DEĞİL, bildirime girmemeli). Bug fix: eskiden hep
  /// 'order' idi → online Web POS mutfak fişi fail olunca 'order' etiketiyle bildirime görünmez,
  /// SESSİZ KAYIP (24 Tem Masa 36/28 IZGARA vakasi). department'a bakarak dogru etiket.
  String _orderQueueType(String department) {
    final dept = department.toLowerCase();
    if (dept.contains('mutfak') || dept.contains('kitchen') || dept.contains('bar')) {
      return 'kitchen_order';
    }
    return 'order'; // KASA, WEB SIPARIS ozet vb — mutfak degil
  }

  /// Test printer connection
  Future<bool> testConnection(String ip, int port) async {
    try {
      final socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(seconds: 5),
      );
      await socket.close();
      return true;
    } catch (e) {
      print('[Printer] Baglanti testi basarisiz: $e');
      return false;
    }
  }

  /// Discover network printers by scanning local network
  Future<List<Map<String, dynamic>>> discoverPrinters({
    int port = 9100,
    Duration timeout = const Duration(seconds: 1),
  }) async {
    try {
      print('[Printer] Ag yazicilari taraniyor...');
      onStatusChange?.call('Yazicilar araniyor...', false);

      final List<Map<String, dynamic>> foundPrinters = [];

      // Get local IP to determine subnet
      final interfaces = await NetworkInterface.list();
      String? localIp;

      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            localIp = addr.address;
            break;
          }
        }
        if (localIp != null) break;
      }

      if (localIp == null) {
        onStatusChange?.call('Yerel IP bulunamadi', true);
        return [];
      }

      // Get subnet (e.g., 192.168.1.)
      final parts = localIp.split('.');
      final subnet = '${parts[0]}.${parts[1]}.${parts[2]}.';

      print('[Printer] Subnet taraniyor: $subnet*:$port');

      // Scan common IP ranges in parallel
      final futures = <Future<Map<String, dynamic>?>>[];

      for (int i = 1; i <= 254; i++) {
        final ip = '$subnet$i';
        futures.add(_checkPrinter(ip, port, timeout));
      }

      final results = await Future.wait(futures);

      for (final result in results) {
        if (result != null) {
          foundPrinters.add(result);
        }
      }

      if (foundPrinters.isEmpty) {
        onStatusChange?.call('Yazici bulunamadi', true);
      } else {
        onStatusChange?.call('${foundPrinters.length} yazici bulundu', false);
      }

      onPrintersFound?.call(foundPrinters);
      return foundPrinters;
    } catch (e) {
      print('[Printer] Yazici tarama hatasi: $e');
      onStatusChange?.call('Tarama hatasi: $e', true);
      return [];
    }
  }

  Future<Map<String, dynamic>?> _checkPrinter(String ip, int port, Duration timeout) async {
    try {
      final socket = await Socket.connect(ip, port, timeout: timeout);
      await socket.close();
      print('[Printer] Yazici bulundu: $ip:$port');
      return {
        'ip': ip,
        'port': port,
        'name': 'Yazici ($ip)',
      };
    } catch (e) {
      // Not a printer or not reachable
      return null;
    }
  }

  /// Send bytes to printer via TCP
  /// 19 May 2026: TCP unreachable hatalarinda inline 1 retry ekledik.
  /// Wifi paket kaybi / ARP timeout / DHCP yenileme gibi gecici sebepler
  /// genelde 1-2sn icinde duzeliyor → kuyruga atmadan once 1 kez daha dene.
  /// 15 Tem 2026: Beep ayarı IP bazlı AYRI saklanır (SharedPreferences 'printer_beep_ips').
  /// printers_multi'den BAĞIMSIZDIR — çünkü loadFromServer her sunucu çekiminde printers_multi'yi
  /// sıfırdan yazıyor ve beep bayrağını silerdi. IP bazlı ayrı map bu ezmeden etkilenmez.
  Set<String> _beepIps = {};

  Future<void> _loadBeepIps() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('printer_beep_ips') ?? [];
      _beepIps = raw.where((s) => s.trim().isNotEmpty).toSet();
    } catch (_) {}
  }

  Future<void> setBeepForIp(String ip, bool enabled) async {
    if (ip.trim().isEmpty) return;
    if (enabled) {
      _beepIps.add(ip);
    } else {
      _beepIps.remove(ip);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('printer_beep_ips', _beepIps.toList());
    } catch (_) {}
  }

  bool isBeepEnabledForIp(String ip) => ip.isNotEmpty && _beepIps.contains(ip);

  /// ESC/POS beep komutu (yazıcının dahili buzzer'ı). SADECE ESC B n t (0x1B 0x42).
  /// n=2 bip, t=3. esc_pos_utils Generator.beep de birebir bu komutu üretir; PalmX/Xprinter/
  /// çoğu termal yazıcı destekler. (GS ( A KULLANILMAZ — o Epson'da buzzer değil TEST-PRINT'tir,
  /// boş sayfa bastırır. Epson buzzer isteyen ayrı komut ister; şimdilik ESC B evrensel-güvenli.)
  List<int> _beepBytes() {
    return const [0x1B, 0x42, 0x02, 0x03];
  }

  Future<bool> _sendToPrinter(String ip, int port, List<int> bytes) async {
    // Beep açıksa fiş byte'larının SONUNA (cut'tan sonra) ekle — AYNI bağlantıda gider.
    // Ayrı bağlantı KULLANILMAZ: tek-bağlantılı klon yazıcılar (PalmX/Xprinter) 2. bağlantıyı reddeder.
    // Retry aynı toSend'i kullanır (beep dahil); flush-timeout'ta çift-fiş riski beep'ten bağımsız,
    // zaten mevcut retry mimarisinde var, beep bu riski değiştirmez.
    final List<int> toSend = isBeepEnabledForIp(ip)
        ? (List<int>.from(bytes)..addAll(_beepBytes()))
        : bytes;
    // 18 Tem 2026: retry merdiveni kısaltıldı (Aysel çoklu-yazıcı 10sn mutfak gecikmesi teşhisi).
    // LAN'da termal yazıcı ya <1sn bağlanır ya reddeder; 4sn beklemek gereksiz. Eskiden 4+1.5+6=11.5sn
    // en kötü hal → şimdi 2+0.5+3=~5.5sn. LAN için 2sn bol pay (wifi ARP/DHCP ilk-connect payı korunur,
    // 1sn altına inilmez = çalışan ama yavaş yazıcıyı arızalı sayma riski). IP-bucketing korunur.
    // 1. deneme — hızlı timeout (2sn). Sağlıklı yazıcı çoktan bağlanır; ulaşılamayana boşuna bekleme.
    final firstTry = await _attemptSend(ip, port, toSend, timeoutSec: 2);
    if (firstTry) return true;

    // 2. deneme — kısa bekleme sonrası (wifi paket kaybi / ARP yenileme icin)
    print('[Printer] 1. deneme basarisiz ($ip:$port), 0.5sn sonra tekrar deniyorum...');
    await Future.delayed(const Duration(milliseconds: 500));

    final secondTry = await _attemptSend(ip, port, toSend, timeoutSec: 3);
    if (secondTry) {
      print('[Printer] 2. deneme BASARILI ($ip:$port) — inline retry kurtardi');
      return true;
    }

    print('[Printer] 2 deneme de basarisiz ($ip:$port) — kuyruga ekleniyor');
    return false;
  }

  /// Tek bir gonderim denemesi. _sendToPrinter bunu 2 kez cagiriyor.
  /// Strategy: connect+write+flush is the actual print operation. If those succeed,
  /// the printer has the bytes and will print regardless of whether the TCP close
  /// completes cleanly. Many thermal printers (PalmX etc.) reset the connection
  /// immediately after receiving data, which makes close() throw — but the print
  /// already happened.
  Future<bool> _attemptSend(String ip, int port, List<int> bytes, {int timeoutSec = 4}) async {
    Socket? socket;
    bool wroteSuccessfully = false;
    bool flushTimedOut = false;
    try {
      socket = await Socket.connect(
        ip,
        port,
        timeout: Duration(seconds: timeoutSec),
      );

      socket.add(bytes);
      await socket.flush().timeout(const Duration(seconds: 5), onTimeout: () {
        // 12 Haz 2026: flush 5sn'de bitmediyse yazici veriyi almamis olabilir
        // (kapak acik / kagit yok / buffer dolu). Basari SAYMA — false don ki
        // _sendToPrinter'in mevcut retry/kuyruk yolu devreye girsin.
        flushTimedOut = true;
        print('[Printer] flush timeout - $ip:$port');
      });
      if (flushTimedOut) {
        print('[Printer] flush tamamlanamadi ($ip:$port) — basarisiz sayiliyor');
        return false;
      }
      wroteSuccessfully = true;

      // Small grace period so the printer fully consumes the buffer before close()
      await Future.delayed(const Duration(milliseconds: 150));

      // 18 Tem 2026 KÖK ÇÖZÜM: soketi HEMEN destroy et (arka plana atma). Eskiden close() fire-and-forget
      // idi → aynı IP'ye ardışık fiş gönderiminde önceki soket henüz kapanmadan yeni connect gidiyordu,
      // tek-bağlantılı klon yazıcı (PalmX/Xprinter) 2. bağlantıyı reddedip 1. denemeyi timeout'a düşürüyordu
      // (= ~10sn mutfak gecikmesinin ana tetikleyicisi). destroy() anında TCP'yi serbest bırakır; veri
      // zaten flush edildi (print gerçekleşti). Aynı-IP bucket içinde sıra bütünlüğü korunur.
      final socketRef = socket;
      socket = null;
      try { socketRef.destroy(); } catch (e) {
        print('[Printer] destroy ignored ($ip:$port): $e');
      }

      return true;
    } catch (e) {
      if (wroteSuccessfully) {
        print('[Printer] post-write error ignored ($ip:$port): $e');
        return true;
      }
      print('[Printer] TCP gonderim hatasi ($ip:$port): $e');
      return false;
    } finally {
      if (socket != null) {
        try { socket.destroy(); } catch (_) {}
      }
    }
  }

  /// Generate ticket receipt bytes
  Future<List<int>> _generateTicketReceipt(Map<String, dynamic> ticket) async {
    final profile = await CapabilityProfile.load();
    final generator = Generator(PaperSize.mm80, profile);
    List<int> bytes = [];

    bytes += generator.setGlobalFont(PosFontType.fontA);

    final brandName = _turkishToAscii(await _getBrandName()).toUpperCase();
    bytes += generator.text(
      brandName,
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size2,
      ),
    );
    bytes += generator.hr();

    // Ticket info
    final ticketNumber = ticket['ticket_number'] ?? '';
    final tableName = _turkishToAscii(ticket['table_name'] ?? ticket['table_number'] ?? 'Masa ${ticket['table_id']}');
    final sectionName = _turkishToAscii(ticket['section_name'] ?? '');
    final waiterName = _turkishToAscii(ticket['waiter_name'] ?? '');
    final createdAt = ticket['created_at'] ?? ticket['opened_at'] ?? '';

    bytes += generator.text('Adisyon: $ticketNumber');
    bytes += generator.text('Masa: ${sectionName.isNotEmpty ? "$sectionName - " : ""}$tableName');
    if (waiterName.isNotEmpty) {
      bytes += generator.text('Garson: $waiterName');
    }
    bytes += generator.text('Tarih: ${_formatDate(createdAt)}');
    bytes += generator.hr();

    // Items
    final items = ticket['items'] as List? ?? [];
    // 1 Ara 2026 (Mustafa) — PARCALI ODEME FISI: odenmis kalemler (payment_status=='paid') ana
    // listeden ayrilir, toplamlarin ustunde "ODENENLER" bolumunde odeme yontemiyle basilir;
    // TOPLAM yerine KALAN (= toplam - odenen) yazilir. Odenen = birim fiyat x adet (iptal haric) —
    // ekrandaki "Kalan" ile ayni formul (add_item_modal _paidTotal).
    // 🔴 FIS SOZLESMESI: odenmis kalem YOKSA liste ve toplam BIREBIR eski (0 regresyon).
    // Ayirma patlarsa eski davranisa donulur (fis dusmez).
    // Bolum baytlari ana listeden ONCE uretilir: uretim patlarsa ayirma HIC yapilmaz (eski fis) —
    // listede olmayan kalemin tutari toplamda kalsin diye tutarsiz fis cikmaz (Fable FIS B2).
    List<dynamic> _anaKalemler = items;
    List<int> _odenenBaytlari = const [];
    double _odenenToplam = 0;
    try {
      final od = items
          .where((k) => k is Map && (k['payment_status'] ?? '').toString() == 'paid' && k['status'] != 'cancelled')
          .toList();
      if (od.isNotEmpty) {
        final List<int> odBytes = [];
        double odTop = 0;
        odBytes.addAll(generator.hr());
        odBytes.addAll(generator.text('ODENENLER', styles: const PosStyles(bold: true)));
        for (final k in od) {
          final m = k as Map;
          final ad = _turkishToAscii((m['product_name'] ?? '').toString());
          final q = m['quantity'] ?? 1;
          final birim = (m['unit_price'] is num)
              ? (m['unit_price'] as num).toDouble()
              : (double.tryParse('${m['unit_price'] ?? ''}') ?? 0.0);
          final adet = (q is num) ? q.toDouble() : (double.tryParse('$q') ?? 1.0);
          final tutar = birim * adet;
          odTop += tutar;
          odBytes.addAll(generator.row([
            PosColumn(text: '$q x $ad', width: 8, styles: const PosStyles(align: PosAlign.left)),
            PosColumn(text: '${tutar.toStringAsFixed(2)} TL', width: 4, styles: const PosStyles(align: PosAlign.right)),
          ]));
          // Yontem AYRI satirda: uzun urun adinda kesilmesin (Fable FIS B1)
          final pm = m['payment_method'];
          if (pm != null && pm.toString().isNotEmpty) {
            odBytes.addAll(generator.text('   (${_turkishToAscii(_paymentMethodLabel(pm.toString()))})'));
          }
        }
        _odenenBaytlari = odBytes;
        _odenenToplam = odTop;
        _anaKalemler = items.where((k) => !od.contains(k)).toList();
      }
    } catch (odErr) {
      print('[Printer] ODENENLER hazirlanamadi (eski fis): $odErr');
      _anaKalemler = items;
      _odenenBaytlari = const [];
      _odenenToplam = 0;
    }
    // 9 Agu 2026 — kalem garson·saat gosterimi (kasa toggle, Yazici Ayarlari; varsayilan ACIK).
    final bool _gsKasa = await _kalemGarsonSaatGoster(mutfak: false);
    // 1 Agu 2026 — COMBO GRUPLAMA (Mustafa: "ana urunun adi yazicak, secilenler altinda
    // sanki o urunun varyantiymis gibi listelensin").
    // 🔴 FIS SOZLESMESI: gruplama SADECE kanit varsa (combo_group_id dolu + ayni kimlikte >=2
    // kalem). Kanit yoksa `_comboGrupla` listeyi AYNEN, SIRASI BOZULMADAN doner -> combo'suz
    // siparislerde cikti BIREBIR eskisi gibi. Hesaplama patlasa bile fis DUSMEZ: catch ile
    // duz listeye donuluyor.
    // 28 Eki 2026 — BOLUNMUS KALEM (parcali odeme "Bol"): parca satirlari ANA satira KATLANIR,
    // musteri 1 urun gorur (tek satir, tutar = grup toplami). Kanit (split_parent_id) yoksa
    // liste AYNEN doner -> fis BIREBIR eski. Hata -> katlamasiz (fis dusmez). Toplamlar
    // adisyondan gelir, degismez (parca tutarlari zaten subtotal'da).
    List<dynamic> _kasaKalemler = _anaKalemler;
    try {
      _kasaKalemler = KalemBolme.parcalariAnaSatiraKatla(_anaKalemler);
    } catch (bolErr) {
      print('[Printer] bolunmus kalem katlama atlandi (parcalar ayri basiliyor): $bolErr');
    }
    List<Map<String, dynamic>> _satirlar;
    try {
      _satirlar = _comboGrupla(_kasaKalemler);
    } catch (grupErr) {
      print('[Printer] combo gruplama atlandi (duz listeye donuldu): $grupErr');
      _satirlar = _kasaKalemler.map((e) => {'tip': 'tek', 'kalem': e}).toList();
    }
    // 12 Eki 2026 (Mustafa) — KASA FISINDE DE AYNI KALEMLER TEK SATIR (mutfaktaki gibi):
    // 5 sade kofte -> "5 x Kofte  <toplam> TL". Fiyat, ikram, odeme durumu, not, secim ya da
    // garson·saat farkli olan AYRI satirda kalir. Birlesecek kalem yoksa liste aynen doner ->
    // fis BIREBIR eski. Hata -> birlestirmesiz (fis dusmez). Toplamlar adisyondan gelir, degismez.
    try {
      _satirlar = ayniKalemleriBirlestir(
          _satirlar, (k) => _kasaBirlesmeAnahtari(k, ticket, _gsKasa));
    } catch (birErr) {
      print('[Printer] KASA birlestirme atlandi (tek tek basiliyor): $birErr');
    }

    for (final _s in _satirlar) {
      // ---- COMBO GRUBU: ana urun ustte, secimler altinda ----
      if (_s['tip'] == 'grup') {
        final gAd = _turkishToAscii(_s['ad'] ?? '');
        final gAdet = _s['adet'] ?? 1;
        final gTutar = (_s['tutar'] ?? 0).toDouble();
        // Garson·saat = grup temsilcisi (ilk uye). Toggle+veri varsa ad ile fiyat ARASINDA
        // kucuk font; yoksa ESKI 2 sutun BIREBIR.
        final _gGs = _gsKasa
            ? _kalemGarsonSaatStr(
                (_s['uyeler'] as List).isNotEmpty ? (_s['uyeler'] as List).first : const {}, ticket)
            : '';
        if (_gGs.isEmpty) {
          bytes += generator.row([
            PosColumn(text: '$gAdet x $gAd', width: 8, styles: const PosStyles(align: PosAlign.left, bold: true)),
            PosColumn(text: '${gTutar.toStringAsFixed(2)} TL', width: 4, styles: const PosStyles(align: PosAlign.right, bold: true)),
          ]);
        } else {
          bytes += generator.row([
            PosColumn(text: '$gAdet x $gAd', width: 6, styles: const PosStyles(align: PosAlign.left, bold: true)),
            PosColumn(text: _gGs, width: 3, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
            PosColumn(text: '${gTutar.toStringAsFixed(2)} TL', width: 3, styles: const PosStyles(align: PosAlign.right, bold: true)),
          ]);
        }
        for (final sec in (_s['secimler'] as List)) {
          bytes += generator.text('   - ${_turkishToAscii(sec)}');
        }
        // Grup uyelerinin notlari kaybolmasin — AMA not, zaten ustte yazilan secim adiyla
        // ayniysa TEKRAR BASMA. 2 Agu 2026: POS varyant adini hem combo_pick_name hem notes'a
        // yaziyor; ikisi de basilinca her secim fiste IKI KEZ gorunuyordu ("- San Remo" + "* San Remo").
        final _secimSeti = (_s['secimler'] as List)
            .map((e) => e.toString().trim().toLowerCase())
            .toSet();
        for (final u in (_s['uyeler'] as List)) {
          final n = (u is Map) ? u['notes'] : null;
          final nt = n?.toString().trim() ?? '';
          if (nt.isEmpty) continue;
          if (_secimSeti.contains(nt.toLowerCase())) continue; // secim adiyla ayni -> atla
          bytes += generator.text('   * ${_turkishToAscii(nt)}');
        }
        continue;
      }

      // ---- TEK KALEM: eski akis, HIC DEGISMEDI ----
      final item = _s['kalem'];
      final name = _turkishToAscii(item['product_name'] ?? '');
      final qty = item['quantity'] ?? 1;
      final price = (item['unit_price'] ?? 0).toDouble() * qty;

      // 9 Agu 2026 — garson·saat (kasa toggle): veri+toggle varsa ad ile fiyat ARASINDA
      // kucuk font; yoksa ESKI 2 sutunlu satir BIREBIR (0 regresyon).
      final _iGs = _gsKasa ? _kalemGarsonSaatStr(item, ticket) : '';
      if (_iGs.isEmpty) {
        bytes += generator.row([
          PosColumn(text: '$qty x $name', width: 8, styles: const PosStyles(align: PosAlign.left)),
          PosColumn(text: '${price.toStringAsFixed(2)} TL', width: 4, styles: const PosStyles(align: PosAlign.right)),
        ]);
      } else {
        bytes += generator.row([
          PosColumn(text: '$qty x $name', width: 6, styles: const PosStyles(align: PosAlign.left)),
          PosColumn(text: _iGs, width: 3, styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
          PosColumn(text: '${price.toStringAsFixed(2)} TL', width: 3, styles: const PosStyles(align: PosAlign.right)),
        ]);
      }

      // 31 Tem 2026 — POS varyant coklu secimleri (extras) MUSTERI fisinde de gorunsun.
      // Kalemde extras YOKSA hicbir sey basilmaz -> combo'suz/eski siparislerde cikti
      // BIREBIR eskisi gibi kalir. Hata olursa fis DUSMEZ (try/catch, duz listeye don).
      try {
        final ex = _extrasListesi(item['extras']);
        if (ex.isNotEmpty) {
          for (final e in ex) {
            final satir = _extraSatiri(e);
            if (satir.isNotEmpty) {
              bytes += generator.text('  + ${_turkishToAscii(satir)}');
            }
          }
        }
      } catch (_) {/* fis biciminden ONEMLI: hata fisi dusuremez */}

      // Notes
      if (item['notes'] != null && item['notes'].toString().isNotEmpty) {
        bytes += generator.text(
          '  * ${_turkishToAscii(item['notes'])}',
        );
      }
    }

    // 1 Ara 2026 — PARCALI ODEME: hazirlanmis ODENENLER bolumu (yoksa 0 bayt -> fis BIREBIR eski).
    // Bolum ana listeden ONCE uretildigi icin kitaplik basina hizalama komutu koymaz; akista ana listeden
    // SONRA basildigindan acik sifirlama (ESC a 0 sola hizala + ESC E 0 kalin kapali) eklenir (Fable FIS2 B5).
    if (_odenenBaytlari.isNotEmpty) bytes += <int>[0x1b, 0x61, 0x00, 0x1b, 0x45, 0x00] + _odenenBaytlari;

    bytes += generator.hr();

    // Totals
    final subtotal = (ticket['subtotal'] ?? ticket['total_amount'] ?? 0).toDouble();
    final discount = (ticket['discount_amount'] ?? 0).toDouble();
    // 🔴 3 Agu 2026 — IKRAM FISTEN DUSULUR (denetim bulgusu 9).
    // `subtotal` ikram DAHIL geliyordu ve `??` sirasi yuzunden `total_amount` (ikram
    // dusulmus) ASLA okunmuyordu -> POS ekrani dogru "Kalan" gosterirken musterinin
    // eline FAZLA tutarli fis gidiyordu. Cevrimdisinda dogru, cevrimicinde yanlisti.
    // KANIT KAPISI: alan yoksa/0 ise cikti BIREBIR eskisi gibi (0 regresyon).
    final _ik = ticket['ikram_total'];
    final ikram = (_ik is num) ? _ik.toDouble() : (double.tryParse('${_ik ?? ''}') ?? 0.0);
    final total = subtotal - discount - (ikram > 0 ? ikram : 0);

    if (ikram > 0) {
      bytes += generator.row([
        PosColumn(text: 'Ara Toplam:', width: 8),
        PosColumn(
          text: '${subtotal.toStringAsFixed(2)} TL',
          width: 4,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
      bytes += generator.row([
        PosColumn(text: 'IKRAM:', width: 8),
        PosColumn(
          text: '-${ikram.toStringAsFixed(2)} TL',
          width: 4,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
    }

    if (discount > 0) {
      bytes += generator.row([
        PosColumn(text: 'Ara Toplam:', width: 8),
        PosColumn(
          text: '${subtotal.toStringAsFixed(2)} TL',
          width: 4,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
      bytes += generator.row([
        PosColumn(text: 'Indirim:', width: 8),
        PosColumn(
          text: '-${discount.toStringAsFixed(2)} TL',
          width: 4,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
    }

    // 1 Ara 2026 — PARCALI ODEME: odenen dusulur, etiket KALAN. Odenen yoksa BIREBIR eski.
    final bool _parcali = _odenenToplam > 0;
    double _yazilacak = total;
    if (_parcali) {
      if (ikram <= 0 && discount <= 0) {
        bytes += generator.row([
          PosColumn(text: 'Ara Toplam:', width: 8),
          PosColumn(
            text: '${subtotal.toStringAsFixed(2)} TL',
            width: 4,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]);
      }
      bytes += generator.row([
        PosColumn(text: 'Odenen:', width: 8),
        PosColumn(
          text: '-${_odenenToplam.toStringAsFixed(2)} TL',
          width: 4,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
      _yazilacak = total - _odenenToplam;
      if (_yazilacak < 0.005) _yazilacak = 0;
    }

    bytes += generator.row([
      PosColumn(
        text: _parcali ? 'KALAN:' : 'TOPLAM:',
        width: 8,
        styles: const PosStyles(bold: true, height: PosTextSize.size2),
      ),
      PosColumn(
        text: '${_yazilacak.toStringAsFixed(2)} TL',
        width: 4,
        styles: const PosStyles(
          align: PosAlign.right,
          bold: true,
          height: PosTextSize.size2,
        ),
      ),
    ]);

    // Payment method
    final paymentMethod = ticket['payment_method'];
    if (paymentMethod != null) {
      bytes += generator.hr();
      bytes += generator.text(
        'Odeme: ${_turkishToAscii(_paymentMethodLabel(paymentMethod.toString()))}',
        styles: const PosStyles(align: PosAlign.center),
      );
    }

    // Footer
    bytes += generator.hr();
    bytes += generator.text(
      'Afiyet olsun!',
      styles: const PosStyles(align: PosAlign.center, bold: true),
    );
    bytes += generator.text(
      'SyncResto POS',
      styles: const PosStyles(align: PosAlign.center),
    );

    bytes += generator.feed(3);
    bytes += generator.cut();

    return bytes;
  }

  /// Generate web order receipt (same format as server)
  Future<List<int>> _generateOrderReceipt(Map<String, dynamic> order, String department) async {
    final profile = await CapabilityProfile.load();
    final generator = Generator(PaperSize.mm80, profile);
    List<int> bytes = [];

    bytes += generator.setGlobalFont(PosFontType.fontA);

    // ===== HEADER =====
    final settings = order['_settings'] as Map<String, dynamic>?;
    final brandName = _turkishToAscii(await _getBrandName(overrideFromSettings: settings?['brand_name'] as String?));
    final contactPhone = settings?['contact_phone'] ?? '';

    bytes += generator.text(
      brandName.toUpperCase(),
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size2,
      ),
    );
    if (contactPhone.isNotEmpty) {
      bytes += generator.text(
        'Tel: ${_turkishToAscii(contactPhone.toString())}',
        styles: const PosStyles(align: PosAlign.center),
      );
    }
    bytes += generator.hr(ch: '=');

    // ===== ORDER INFO =====
    final orderNumber = order['order_number'] ?? order['ticket_number'] ?? '';
    bytes += generator.text(
      'SIPARIS: #${_turkishToAscii(orderNumber.toString())}',
      styles: const PosStyles(bold: true),
    );
    bytes += generator.text('Tarih: ${_formatDate(order['created_at']?.toString())}');
    bytes += generator.hr();

    // ===== CUSTOMER INFO =====
    bytes += generator.text(
      'MUSTERI BILGILERI',
      styles: const PosStyles(bold: true),
    );

    final customerName = _turkishToAscii((order['customer_name'] ?? 'Misafir').toString());
    bytes += generator.text(customerName);

    if (order['customer_phone'] != null && order['customer_phone'].toString().isNotEmpty) {
      bytes += generator.text('Tel: ${_turkishToAscii(order['customer_phone'].toString())}');
    }

    if (order['customer_address'] != null && order['customer_address'].toString().isNotEmpty) {
      bytes += generator.text(_turkishToAscii(order['customer_address'].toString()));
    }

    if (order['courier_notes'] != null && order['courier_notes'].toString().isNotEmpty) {
      bytes += generator.text('Not: ${_turkishToAscii(order['courier_notes'])}');
    }

    if (order['notes'] != null && order['notes'].toString().isNotEmpty) {
      bytes += generator.text('Siparis Notu: ${_turkishToAscii(order['notes'])}');
    }
    bytes += generator.hr();

    // ===== PRODUCTS =====
    bytes += generator.text(
      'URUNLER',
      styles: const PosStyles(bold: true),
    );

    final items = order['items'] as List? ?? [];
    for (final item in items) {
      final name = _turkishToAscii(item['product_name'] ?? item['name'] ?? '');
      final qty = item['quantity'] ?? 1;

      // Ürün adı kalın ve büyük (fiyat yok)
      bytes += generator.text(
        '$qty x $name',
        styles: const PosStyles(
          bold: true,
          height: PosTextSize.size2,
        ),
      );

      // Extras — 31 Tem 2026: eskiden extra.toString() idi; POS varyant coklu secimi
      // {name, price} map gonderdiginde mutfak fisine "{name: X, price: 50}" diye HAM
      // basiyordu. _extraSatiri String ogelerde ESKI CIKTIYI birebir korur.
      try {
        final ex = item['extras'];
        if (ex is List && ex.isNotEmpty) {
          for (final extra in ex) {
            final satir = _extraSatiri(extra);
            if (satir.isNotEmpty) {
              bytes += generator.text('  + ${_turkishToAscii(satir)}');
            }
          }
        }
      } catch (_) {/* mutfak fisi ASLA dusmemeli */}

      // Notes
      if (item['notes'] != null && item['notes'].toString().isNotEmpty) {
        bytes += generator.text(
          '  >>> ${_turkishToAscii(item['notes'])} <<<',
          styles: const PosStyles(bold: true),
        );
      }

      bytes += generator.text(''); // Boşluk
    }
    bytes += generator.hr();

    // ===== TOTALS (sadece KASA fişinde) =====
    final isKasa = department.toUpperCase() == 'KASA';
    if (isKasa) {
      final subtotal = ((order['subtotal'] ?? 0) as num).toDouble();
      final deliveryFee = ((order['delivery_fee'] ?? 0) as num).toDouble();
      final discountAmount = ((order['discount_amount'] ?? order['discount'] ?? 0) as num).toDouble();
      final total = ((order['total'] ?? subtotal) as num).toDouble();

      bytes += generator.row([
        PosColumn(text: 'Ara Toplam:', width: 8),
        PosColumn(
          text: '${subtotal.toStringAsFixed(2)} TL',
          width: 4,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);

      if (deliveryFee > 0) {
        bytes += generator.row([
          PosColumn(text: 'Teslimat:', width: 8),
          PosColumn(
            text: '${deliveryFee.toStringAsFixed(2)} TL',
            width: 4,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]);
      }

      if (discountAmount > 0) {
        bytes += generator.row([
          PosColumn(text: 'Indirim:', width: 8),
          PosColumn(
            text: '-${discountAmount.toStringAsFixed(2)} TL',
            width: 4,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]);
      }

      bytes += generator.hr();
      bytes += generator.row([
        PosColumn(
          text: 'TOPLAM:',
          width: 6,
          styles: const PosStyles(bold: true, height: PosTextSize.size2),
        ),
        PosColumn(
          text: '${total.toStringAsFixed(2)} TL',
          width: 6,
          styles: const PosStyles(
            align: PosAlign.right,
            bold: true,
            height: PosTextSize.size2,
          ),
        ),
      ]);

      // Ödeme yöntemi
      final paymentMethod = order['payment_method'];
      if (paymentMethod != null) {
        bytes += generator.hr();
        bytes += generator.text(
          'Odeme: ${_turkishToAscii(_paymentMethodLabel(paymentMethod.toString()))}',
          styles: const PosStyles(align: PosAlign.center, bold: true),
        );
      }
    }

    // ===== FOOTER =====
    bytes += generator.hr(ch: '=');
    bytes += generator.text(
      'Afiyet olsun!',
      styles: const PosStyles(align: PosAlign.center, bold: true),
    );
    bytes += generator.text(
      'SyncResto POS',
      styles: const PosStyles(align: PosAlign.center),
    );

    bytes += generator.feed(3);
    bytes += generator.cut();

    return bytes;
  }

  /// 1 Agu 2026 — COMBO GRUPLAMA (Mustafa: "ana urunun adi yazicak, secilenler altinda
  /// sanki o urunun varyantiymis gibi listelensin").
  ///
  /// 🔴 FIS SOZLESMESI (feedback_fis_akisi_bozulamaz):
  ///  - Gruplama SADECE KANIT varsa devreye girer: combo_group_id DOLU **ve** ayni kimlikte
  ///    **>=2** kalem. Tek kalemlik "grup" gruplanmaz (gorsel kazanc yok, risk var).
  ///  - Kanit yoksa liste AYNEN, SIRASI BOZULMADAN geri doner -> combo'suz siparislerde
  ///    cikti BIREBIR eskisi gibi kalir.
  ///  - Cagiran taraf try/catch ile sarar; herhangi bir hata -> duz liste.
  ///
  /// Doner: her ogesi ya {tip:'tek', kalem} ya da {tip:'grup', ad, adet, tutar, secimler[]}.
  /// Grubun SIRASI = o gruba ait ILK kalemin listedeki sirasi (fis sirasi korunur).
  List<Map<String, dynamic>> _comboGrupla(List<dynamic> kalemler) {
    final sonuc = <Map<String, dynamic>>[];
    // 1. gecis: hangi grup kimliginde kac kalem var
    final sayac = <String, int>{};
    for (final k in kalemler) {
      if (k is! Map) continue;
      final g = (k['combo_group_id'] ?? '').toString().trim();
      if (g.isEmpty) continue;
      sayac[g] = (sayac[g] ?? 0) + 1;
    }
    // 2. gecis: sirayi koruyarak kur
    final acilanlar = <String>{};
    for (final k in kalemler) {
      if (k is! Map) { sonuc.add({'tip': 'tek', 'kalem': k}); continue; }
      final g = (k['combo_group_id'] ?? '').toString().trim();
      // KANIT YOK -> tek kalem, eski davranis
      if (g.isEmpty || (sayac[g] ?? 0) < 2) {
        sonuc.add({'tip': 'tek', 'kalem': k});
        continue;
      }
      if (acilanlar.contains(g)) continue; // grup zaten kuruldu
      acilanlar.add(g);
      final uyeler = kalemler.where((x) =>
          x is Map && (x['combo_group_id'] ?? '').toString().trim() == g).toList();
      double tutar = 0;
      final secimler = <String>[];
      // 2 Agu 2026 (Mustafa: "1'er tane var fiyat dogru ama 2x yaziyor") — PAKET ADEDI.
      // ESKI: uye adetleri TOPLANIYORDU -> 2 uyeli tek paket "2 x Lezzet Partisi Menu" yaziyordu.
      // DOGRUSU: bir combo grubu = BIR paket. Kasiyer paketi cogaltirsa TUM uyelerin adedi artar,
      // o yuzden paket adedi = uyelerin EN KUCUK adedi (biri tek basina artmissa paket 1 kalir).
      int? enKucukAdet;
      for (final u in uyeler) {
        final m = u as Map;
        final q = (_sayi(m['quantity']) ?? 1).toInt();
        if (enKucukAdet == null || q < enKucukAdet) enKucukAdet = q;
        tutar += (_ondalik(m['unit_price']) ?? 0) * q;
        final sec = (m['combo_pick_name'] ?? m['product_name'] ?? '').toString().trim();
        if (sec.isNotEmpty) secimler.add(sec);
      }
      final adet = (enKucukAdet == null || enKucukAdet < 1) ? 1 : enKucukAdet;
      final ad = (uyeler.first as Map)['combo_group_name']?.toString().trim();
      sonuc.add({
        'tip': 'grup',
        'ad': (ad != null && ad.isNotEmpty)
            ? ad
            : ((uyeler.first as Map)['product_name'] ?? '').toString(),
        'adet': adet,
        'tutar': tutar,
        'secimler': secimler,
        'uyeler': uyeler,
      });
    }
    return sonuc;
  }

  num? _sayi(dynamic v) {
    if (v is num) return v;
    return num.tryParse('${v ?? ''}');
  }

  double? _ondalik(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('${v ?? ''}');
  }

  /// 19 Eyl 2026 — extras iki bicimde gelebilir: sunucu yolunda LISTE (jsonb),
  /// cevrimdisi yolda JSON METIN (SQLite TEXT). Okuyucular ikisini de kabul etmeli
  /// (reference_secim_alani_extras_vs_variants). Bozuk/bos veri -> bos liste = eski davranis.
  /// 6 Eki 2026 — mutfak fisinde iki kalemin TEK SATIRA birlesip birlesemeyecegini belirler.
  /// Fiste gorunen HER alan anahtarda: urun, ad, porsiyon, not (ham metin), secimler, garson·saat.
  /// Combo uyesi ya da adsiz kalem ASLA birlesmez (null).
  String? _mutfakBirlesmeAnahtari(Map k, Map<String, dynamic> ticket, bool garsonSaat) {
    final ad = (k['product_name'] ?? '').toString();
    if (ad.trim().isEmpty) return null;
    if ((k['combo_group_id'] ?? '').toString().trim().isNotEmpty) return null;
    final secimler = _extrasListesi(k['extras'])
        .map((e) => e is Map ? jsonEncode(e) : e.toString())
        .toList();
    return jsonEncode([
      (k['product_id'] ?? '').toString(),
      ad,
      (k['portion'] ?? '').toString(),
      (k['notes'] ?? '').toString(),
      secimler,
      garsonSaat ? _kalemGarsonSaatStr(k, ticket, maxLen: 15) : '',
      (k['combo_pick_name'] ?? '').toString(),
    ]);
  }

  /// 12 Eki 2026 — kasa (adisyon) fisinde iki kalemin TEK SATIRA birlesip birlesemeyecegi.
  /// Mutfak anahtarina ek olarak BIRIM FIYAT, ikram ve odeme durumu da ayni olmali
  /// (satir tutari = birim fiyat x adet). Garson·saat kasa fisindeki metinle ayni (maxLen 16).
  /// Combo uyesi ya da adsiz kalem ASLA birlesmez (null).
  String? _kasaBirlesmeAnahtari(Map k, Map<String, dynamic> ticket, bool garsonSaat) {
    final ad = (k['product_name'] ?? '').toString();
    if (ad.trim().isEmpty) return null;
    if ((k['combo_group_id'] ?? '').toString().trim().isNotEmpty) return null;
    // Cevrimdisi adisyon listesi iptal edilen kalemleri de getirebiliyor (Fable) -> asla birlesmez.
    if ((k['status'] ?? '').toString() == 'cancelled') return null;
    final fiyat = _ondalik(k['unit_price']);
    if (fiyat == null) return null;
    final secimler = _extrasListesi(k['extras'])
        .map((e) => e is Map ? jsonEncode(e) : e.toString())
        .toList();
    return jsonEncode([
      (k['product_id'] ?? '').toString(),
      ad,
      (k['portion'] ?? '').toString(),
      (k['notes'] ?? '').toString(),
      secimler,
      garsonSaat ? _kalemGarsonSaatStr(k, ticket) : '',
      (k['combo_pick_name'] ?? '').toString(),
      fiyat.toStringAsFixed(4),
      (k['is_ikram'] ?? '').toString(),
      (k['payment_status'] ?? '').toString(),
    ]);
  }

  /// 12 Eki 2026 — salon ozet fisinde (tutarsiz) iki kalemin TEK SATIRA birlesmesi.
  /// Fiste gorunen alanlar ayni olmali: urun, ad, porsiyon, not, secimler, garson·saat (maxLen 31,
  /// ozet fisindeki satirla ayni). Fiyat basilmadigi icin anahtarda yok. Combo uyesi, adsiz ya da
  /// iptal edilmis kalem ASLA birlesmez (null).
  String? _ozetBirlesmeAnahtari(Map k, Map<String, dynamic> ticket, bool garsonSaat) {
    final ad = (k['product_name'] ?? k['name'] ?? '').toString();
    if (ad.trim().isEmpty) return null;
    if ((k['combo_group_id'] ?? '').toString().trim().isNotEmpty) return null;
    if ((k['status'] ?? '').toString() == 'cancelled') return null;
    final secimler = _extrasListesi(k['extras'])
        .map((e) => e is Map ? jsonEncode(e) : e.toString())
        .toList();
    return jsonEncode([
      (k['product_id'] ?? '').toString(),
      ad,
      (k['portion'] ?? '').toString(),
      (k['notes'] ?? '').toString(),
      secimler,
      garsonSaat ? _kalemGarsonSaatStr(k, ticket, maxLen: 31) : '',
      (k['combo_pick_name'] ?? '').toString(),
    ]);
  }

  List<dynamic> _extrasListesi(dynamic v) {
    if (v is List) return v;
    if (v is String && v.trim().isNotEmpty) {
      try {
        final d = jsonDecode(v);
        return d is List ? d : const [];
      } catch (_) {
        return const [];
      }
    }
    return const [];
  }

  /// 31 Tem 2026 — Fiste bir `extras` ogesinin satiri.
  /// GERI UYUMLULUK MUTLAK: oge String ise ESKISI GIBI aynen basilir (eski kayitlar,
  /// eski POS surumleri) — cikti BIREBIR degismez. Yeni POS varyant coklu secimi
  /// {name, price} map gonderir; fiyat 0 ise tutar YAZILMAZ (anlamsiz "+0.00 TL" olmasin).
  /// ⚠️ Bu yardimci OLMADAN map'ler fise "{name: X, price: 50}" diye HAM basardi.
  String _extraSatiri(dynamic e) {
    if (e is Map) {
      var ad = (e['name'] ?? e['label'] ?? e['title'] ?? '').toString().trim();
      if (ad.isEmpty) return '';
      // 1 Agu 2026: CIKARILAN malzemeler '-' onekiyle gelir (icerik ekrani boyle yaziyor).
      // Fiste onek TEMIZLENIR, yerine acik "CIKAR:" etiketi konur — mutfak "-Sogan" yerine
      // "CIKAR: Sogan" gorsun, yanlis okuma olmasin.
      final cikarilan = ad.startsWith('-');
      if (cikarilan) ad = ad.substring(1).trim();
      if (ad.isEmpty) return '';
      final f = e['price'] ?? e['amount'];
      final tutar = f is num ? f.toDouble() : double.tryParse('${f ?? ''}') ?? 0;
      final onek = cikarilan ? 'CIKAR: ' : '';
      if (tutar == 0) return onek + ad;
      final isaret = tutar > 0 ? '+' : '-';
      return '$onek$ad ($isaret${tutar.abs().toStringAsFixed(2)} TL)';
    }
    return e?.toString() ?? '';
  }

  String _turkishToAscii(String text) {
    const turkishChars = 'ÇçĞğİıÖöŞşÜü';
    const asciiChars = 'CcGgIiOoSsUu';

    String result = text;
    for (int i = 0; i < turkishChars.length; i++) {
      result = result.replaceAll(turkishChars[i], asciiChars[i]);
    }

    // 🔴 6 Agu 2026 — FIS OLDUREN KARAKTERLER.
    // Bu fonksiyon SADECE 12 Turkce harfi ceviriyordu; ₺ ve emoji gibi ASCII disi
    // karakterler ESC/POS encoder'a ulasip "Invalid argument (string): Contains invalid
    // characters" ile PATLATIYORDU. Ornekler: "1 x Ilave 15₺", "termosta pls 😊".
    // Retry KURTARAMIYORDU: kitchen_print_retry_modal ayni veriyle TCP retransmit yapar,
    // encoder ayni hatayi verir -> fis ASLA cikmaz. Guvenlik aginin delindigi TEK yer buydu
    // (3 fis kayboldu, 2 farkli panelde).
    //
    // ⚠️ SIRA ONEMLI: Turkce donusum ONCE bitmeli. Ters olsaydi s/g/i harfleri de silinirdi.
    // ⚠️ Mevcut fisleri DEGISTIRMEZ: Turkce donusumden sonra normal icerik zaten saf ASCII,
    //    bu blok orada NO-OP'tur. Sadece daha once PATLAYAN karakterlere dokunur.
    result = result.replaceAll('₺', 'TL');   // Mustafa: "TL yazsin"

    // Aksanli LATIN harfleri: ASCII karsiligina cevrilir, ATILMAZ.
    // Bunlar encoder'i patlatMIYORdu (latin1 araligindalar) — koru-cevir, yoksa
    // "Hilâl" -> "Hill", "yâda" -> "yda" gibi HARF DUSER, bu bir regresyon olurdu.
    // Canli veride gorulenler: â û î ò · (7 metin).
    // ⚠️ Iki dizinin uzunlugu BIREBIR ayni olmali (indeks eslesmesi).
    const latinChars = 'àáâãäåèéêëìíîïòóôõöùúûüñýÀÁÂÃÄÅÈÉÊËÌÍÎÏÒÓÔÕÖÙÚÛÜÑÝ·';
    const latinAscii = 'aaaaaaeeeeiiiiooooouuuunyAAAAAAEEEEIIIIOOOOOUUUUNY.';
    for (int i = 0; i < latinChars.length; i++) {
      result = result.replaceAll(latinChars[i], latinAscii[i]);
    }

    // Geri kalan ASCII disi her sey (emoji, diger para birimleri, yabanci alfabeler)
    // ATILIR — bunlar zaten fisi patlatiyordu, basilamiyorlardi.
    // \n \r \t korunur — ESC/POS satir sonu icin sart.
    result = result.replaceAll(RegExp(r'[^\x09\x0A\x0D\x20-\x7E]'), '');
    return result;
  }

  String _formatDate(String? isoDate) {
    if (isoDate == null || isoDate.isEmpty) return '';
    try {
      final dt = DateTime.parse(isoDate).toLocal();
      return '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (e) {
      return isoDate;
    }
  }

  String _formatTime(String? isoDate) {
    if (isoDate == null || isoDate.isEmpty) return '';
    try {
      final dt = DateTime.parse(isoDate).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (e) {
      return isoDate;
    }
  }

  // ==========================================================================
  // 9 Agu 2026 (Mustafa) — HER KALEMIN sag tarafinda KUCUK fontla: garson adi + giris saati.
  // Amac: kalemi KIM ne ZAMAN girdi denetimi ("garson mutfaga gondermeyi unuttu mu").
  // Yerlesim (cagiran taraf yapar, ALT SATIR EKLENMEZ — fis duzeni bozulmaz):
  //   • KASA (adisyon/kapanis): fiyat sagda oldugu icin garson·saat ad ile fiyat ARASINDA.
  //   • MUTFAK: fiyat yok -> garson·saat EN SAGA.
  // Aç/kapa: Yazici Ayarlari > POS Davranisi (kasa AYRI, mutfak AYRI; ikisi de VARSAYILAN ACIK).
  //
  // 🔴 FIS SOZLESMESI:
  //  • Veri (garson+saat) YOKSA bos string -> cagiran taraf ESKI satiri aynen basar (0 regresyon).
  //  • Isim _turkishToAscii'den GECER — ham Turkce karakter 1.6.8'de fisleri OLDUREN
  //    "Invalid argument (string)" hatasini geri getirir (bu dosyada her deger ayri cevrilir).
  //  • Hata olursa bos string (try/catch) — fis DUSMEZ.
  //  • Garson: kalemin GIRDIGI garson (added_by_name); yoksa kalem/adisyon garsonuna duser.
  //  • Saat: kalemin girildigi an (created_at / item_created_at) — _formatTime ile HH:mm.
  String _kalemGarsonSaatStr(dynamic item, Map<String, dynamic> ticket, {int maxLen = 16}) {
    try {
      final m = (item is Map) ? item : const {};
      var gAd = _turkishToAscii(
          (m['added_by_name'] ?? m['waiter_name'] ?? ticket['waiter_name'] ?? '')
              .toString()
              .trim());
      final caRaw = (m['created_at'] ?? m['item_created_at'] ?? '').toString().trim();
      final saat = caRaw.isNotEmpty ? _formatTime(caRaw) : '';
      // 🔴 esc_pos_utils 1.1.0 row() tasmayi ALT SATIRA SARMAZ, SESSIZCE KIRPAR (Fable denetimi).
      // Bu yuzden guvenli genislige (maxLen = sutun karakter kapasitesi) burada kisaltiyoruz:
      // SAAT hep korunur (dakika kirpilmasin), gerekirse yalniz AD kisalir.
      if (gAd.isEmpty && saat.isEmpty) return '';
      if (saat.isEmpty) return gAd.length > maxLen ? gAd.substring(0, maxLen) : gAd;
      if (gAd.isEmpty) return saat;
      final room = maxLen - saat.length - 1; // ad icin kalan (saat + bosluk dusuldu)
      if (room <= 0) return saat; // yer yok -> yalniz saat
      if (gAd.length > room) gAd = gAd.substring(0, room);
      return '$gAd $saat';
    } catch (_) {
      return '';
    }
  }

  /// POS Davranisi toggle'lari (Yazici Ayarlari). VARSAYILAN ACIK (failedPrintAutoPopup deseni).
  /// Kasa = adisyon + kapanis fisi; Mutfak = mutfak fisi. Kapaliyken fis BIREBIR eski hali.
  Future<bool> _kalemGarsonSaatGoster({required bool mutfak}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(mutfak ? 'show_waiter_time_kitchen' : 'show_waiter_time_cash') ?? true;
    } catch (_) {
      return true; // ayar okunamazsa varsayilan ACIK
    }
  }

  /// 10 Agu 2026 — Mutfak fisinde gruplu varyant BASLIKLARI (grup adi) gosterilsin mi.
  /// VARSAYILAN ACIK. Kapaliyken/grup verisi yokken fis BIREBIR eski hali.
  Future<bool> _grupBasligiGoster() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('show_group_titles_kitchen') ?? true;
    } catch (_) {
      return true;
    }
  }

  String _paymentMethodLabel(String method) {
    switch (method) {
      case 'cash':
        return 'Nakit';
      case 'card':
        return 'Kredi Karti';
      case 'multinet':
        return 'Multinet';
      case 'sodexo':
        return 'Sodexo';
      case 'setcard':
        return 'Setcard';
      default:
        return method;
    }
  }

  /// Mutfak fişi yazdır (sadece yazdırılmamış ürünler)
  Future<bool> printKitchenReceipt({
    required Map<String, dynamic> ticket,
    required List<dynamic> items,
    String printerType = 'kitchen',
  }) async {
    final config = _getPrinterConfig(printerType);

    if (config == null || config['ip'] == null) {
      onStatusChange?.call('${PrinterService.getPrinterTypeName(printerType)} yazicisi ayarlanmamis', true);
      _logService.warning(LogType.action, 'Mutfak fisi yazdirma basarisiz: yazici ayarlanmamis', details: {
        'ticket_number': ticket['ticket_number'],
        'printer_type': printerType,
        'item_count': items.length,
      });
      return false;
    }

    if (items.isEmpty) {
      onStatusChange?.call('Yazdirilacak urun yok', false);
      return true;
    }

    try {
      onStatusChange?.call('Mutfak fisi yazdirilyor...', false);

      final ip = config['ip'] as String;
      final port = config['port'] as int? ?? 9100;

      final bytes = await _generateKitchenReceipt(ticket, items);
      // 11 May 2026 GERI SARMA: v1.2.0 davranisi — direkt _sendToPrinter.
      // sendWithVerification (DLE EOT pre-check) bazi yazicilarda 2. TCP connection
      // refuse edilmesine yol aciyordu; production kesintisine sebep oldu.
      final success = await _sendToPrinter(ip, port, bytes);

      if (success) {
        onStatusChange?.call('Mutfak fisi yazdirildi (${items.length} urun)', false);
        _logService.logAction('Mutfak fisi yazdirildi', details: {
          'ticket_number': ticket['ticket_number'],
          'printer_ip': ip,
          'printer_type': printerType,
          'item_count': items.length,
        });
      } else {
        // Başarısız - kuyruğa ekle
        final printerName = config['name'] as String? ?? 'Mutfak Yazicisi';
        await _localDb.addToPrintQueue(
          printType: 'kitchen',
          printerIp: ip,
          printerPort: port,
          printerName: printerName,
          receiptData: {
            'ticket': ticket,
            'items': items,
            'printerType': printerType,
          },
        );
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
        _logService.warning(LogType.action, 'Mutfak fisi kuyruga eklendi', details: {
          'ticket_number': ticket['ticket_number'],
          'printer_ip': ip,
          'item_count': items.length,
        });
      }

      return success;
    } catch (e) {
      print('[Printer] Mutfak fisi yazdirilirken hata: $e');

      // Hata durumunda da kuyruğa ekle
      final config = _getPrinterConfig(printerType);
      if (config != null && config['ip'] != null) {
        await _localDb.addToPrintQueue(
          printType: 'kitchen',
          printerIp: config['ip'] as String,
          printerPort: config['port'] as int? ?? 9100,
          printerName: config['name'] as String? ?? 'Mutfak Yazicisi',
          receiptData: {
            'ticket': ticket,
            'items': items,
            'printerType': printerType,
          },
        );
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
      } else {
        onStatusChange?.call('Hata: $e', true);
      }

      if (config != null && config['ip'] != null) {
        _logService.warning(LogType.action, 'Mutfak fisi kuyruga alindi (otomatik retry)', details: {
          'ticket_number': ticket['ticket_number'],
          'item_count': items.length,
          'error': e.toString(),
        });
      } else {
        _logService.error(LogType.error, 'Mutfak fisi yazdirilamadi (kuyruga alinamadi)', error: e, details: {
          'ticket_number': ticket['ticket_number'],
          'item_count': items.length,
        });
      }
      return false;
    }
  }

  /// Belirli IP'ye mutfak fişi yazdır (sunucudan gelen yazıcı bilgileriyle)
  Future<bool> printKitchenReceiptToIp({
    required Map<String, dynamic> ticket,
    required List<dynamic> items,
    required String ip,
    int port = 9100,
  }) async {
    if (items.isEmpty) {
      onStatusChange?.call('Yazdirilacak urun yok', false);
      return true;
    }

    try {
      onStatusChange?.call('Mutfak fisi yazdirilyor ($ip)...', false);

      final bytes = await _generateKitchenReceipt(ticket, items);
      // 11 May 2026 GERI SARMA: v1.2.0 davranisi — direkt _sendToPrinter.
      // sendWithVerification (DLE EOT pre-check) bazi yazicilarda 2. TCP connection
      // refuse edilmesine yol aciyordu; production kesintisine sebep oldu.
      final success = await _sendToPrinter(ip, port, bytes);

      if (success) {
        onStatusChange?.call('Mutfak fisi yazdirildi ($ip)', false);
        _logService.logAction('Mutfak fisi yazdirildi (IP)', details: {
          'ticket_number': ticket['ticket_number'],
          'printer_ip': ip,
          'printer_port': port,
          'item_count': items.length,
        });
      } else {
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
        _logService.warning(LogType.action, 'Mutfak fisi (IP) gonderilemedi, retry edilecek', details: {
          'ticket_number': ticket['ticket_number'],
          'printer_ip': ip,
          'item_count': items.length,
        });
      }

      return success;
    } catch (e) {
      print('[Printer] Mutfak fisi yazdirilirken hata ($ip): $e');
      onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
      _logService.warning(LogType.action, 'Mutfak fisi (IP) exception, retry edilecek', details: {
        'ticket_number': ticket['ticket_number'],
        'printer_ip': ip,
        'item_count': items.length,
        'error': e.toString(),
      });
      return false;
    }
  }

  /// Mutfak fişi formatı oluştur
  Future<List<int>> _generateKitchenReceipt(
    Map<String, dynamic> ticket,
    List<dynamic> items,
  ) async {
    print('[Printer] ============================================');
    print('[Printer] _generateKitchenReceipt CAGRILDI - V2');
    print('[Printer] ticket: $ticket');
    print('[Printer] items: ${items.length} adet');
    print('[Printer] ============================================');

    final profile = await CapabilityProfile.load();
    final generator = Generator(PaperSize.mm80, profile);
    List<int> bytes = [];

    bytes += generator.setGlobalFont(PosFontType.fontA);

    // ===== ÜST BOŞLUK (70px ~ 10 satır) =====
    bytes += generator.feed(10);
    // 9 Agu 2026 — kalem garson·saat gosterimi (mutfak toggle, Yazici Ayarlari; varsayilan ACIK).
    final bool _gsMutfak = await _kalemGarsonSaatGoster(mutfak: true);
    // 10 Agu 2026 (Mustafa) — GRUPLU VARYANT BASLIKLARI mutfak fisinde gosterilsin mi
    // (VARSAYILAN ACIK). Amac: sadece "2. yan urun" secilince, sira nedeniyle mutfak
    // "1. yan urun" degistirildi sanmasin — grup adi basligiyla netlesir.
    final bool _gtMutfak = await _grupBasligiGoster();

    // ===== MASA BİLGİSİ (EN BÜYÜK) =====
    final ticketNumber = ticket['ticket_number'] ?? '';
    final tableName = _turkishToAscii(ticket['table_number']?.toString() ?? 'Masa');
    final sectionName = _turkishToAscii(ticket['section_name'] ?? '');
    final waiterName = _turkishToAscii(ticket['waiter_name'] ?? '');

    // Masa numarası çok büyük ve belirgin
    bytes += generator.text(
      'MASA: $tableName',
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size2,
      ),
    );

    // Salon adı (varsa)
    if (sectionName.isNotEmpty) {
      bytes += generator.text(
        sectionName,
        styles: const PosStyles(
          align: PosAlign.center,
          bold: true,
          height: PosTextSize.size2,
        ),
      );
    }

    bytes += generator.hr(ch: '=');
    // Adisyon, garson ve saat
    bytes += generator.text('Adisyon: $ticketNumber', styles: const PosStyles(bold: true));
    if (waiterName.isNotEmpty) {
      bytes += generator.text('Garson: $waiterName', styles: const PosStyles(bold: true));
    }
    // 🔴 6 Agu 2026 — MUTFAK IKI FISI AYIRT EDEMIYORDU (Mustafa fis fotografi, masa 17).
    // Tek "Saat" satiri vardi ve ADISYONUN ACILIS saatini basiyordu, fisin basildigi ani
    // DEGIL. Ayni adisyona farkli zamanlarda gelen siparisler BIREBIR AYNI gorunuyordu:
    //   20:48 Hira 2 cay  -> "Adisyon 260806-9694 ... Saat: 20:08"
    //   20:55 Merve 2 cay -> "Adisyon 260806-9694 ... Saat: 20:08"
    // Ayirt edilebilen tek alan garson adiydi, mutfak oraya bakmaz. RISK: ikinci fis
    // "bu zaten geldi" diye atilirsa 4 cay yerine 2 cay cikar (ya da tereddutle 2 kez yapilir).
    // Artik IKI satir: masanin acilisi + BU girisin saati. Bilgi kaybi YOK.
    //
    // ⚠️ ETIKETLER ASCII: bu dosyada Turkce->ASCII cevirisi HER DEGERE AYRI uygulanir
    // (_turkishToAscii), genel bir sarmalayici YOKTUR. Literalde "Açılış"/"Ürün" yazmak
    // ham Turkce karakteri ESC/POS encoder'a gonderir ve 1.6.8'de fisleri OLDUREN
    // "Invalid argument (string): Contains invalid characters" hatasini geri getirir.
    // Dosyadaki tum etiketler bu yuzden ASCII: Adisyon, Garson, Porsiyon, Toplam...
    final openedAt = ticket['opened_at'] ?? ticket['created_at'] ?? DateTime.now().toIso8601String();
    bytes += generator.text('Masa Acilis: ${_formatTime(openedAt.toString())}');
    // 24 Agu 2026 (P1, Fable-denetli): 'Urun Girisi' = BU baskidaki kalemlerin EN YENI
    // created_at'i. Gec/yeniden baskida GERCEK giris saatini basar (masa 37 / 260823-5248:
    // 10:47 girisi 19:10 diye basilmisti). Normal add'de kalemler yeni -> ~simdi (batch
    // ayrimi korunur). Veri yok/parse edilemez -> BUGUNKU davranis aynen now(). Fis
    // sozlesmesi: try/catch, fis dusmez. ETIKET ASCII (Turkce char ESC/POS'u bozar).
    String girisIso = '';
    try {
      DateTime? enYeni;
      for (final it in items) {
        if (it is! Map) continue;
        final raw = (it['created_at'] ?? it['item_created_at'] ?? '').toString().trim();
        if (raw.isEmpty) continue;
        final dt = DateTime.tryParse(raw);
        if (dt != null && (enYeni == null || dt.isAfter(enYeni))) enYeni = dt;
      }
      if (enYeni != null) girisIso = enYeni.toIso8601String();
    } catch (_) {
      girisIso = '';
    }
    if (girisIso.isEmpty) girisIso = DateTime.now().toIso8601String();
    bytes += generator.text('Urun Girisi: ${_formatTime(girisIso)}',
        styles: const PosStyles(bold: true));
    // 24 Agu 2026: 'Fis Basim' = fisin FIZIKSEL cikis ani (now). 'Urun Girisi'nden AYRI —
    // garson urunu 10'da girip fisi 12'de bastiysa ikisi net ayrilir. Ayardan kapatilabilir,
    // DEFAULT ACIK. Kapaliyken satir HIC eklenmez (eski gorunum). ETIKET ASCII.
    bool fisBasimGoster = true;
    try {
      // 24 Agu (K-2 fix): POS StorageService singleton DEGIL → ham SharedPreferences + statik key.
      final prefs = await SharedPreferences.getInstance();
      fisBasimGoster = prefs.getBool(StorageService.showKitchenPrintTimeKey) ?? true;
    } catch (_) {
      fisBasimGoster = true;
    }
    if (fisBasimGoster) {
      bytes += generator.text('Fis Basim: ${_formatTime(DateTime.now().toIso8601String())}');
    }
    bytes += generator.hr(ch: '=');

    // ===== ÜRÜNLER =====
    // 🔴 1 Agu 2026 — COMBO GRUPLAMA, MUTFAK FISI. EN SONA BIRAKILDI (fis sozlesmesi:
    // "mutfak fisi cikmazsa siparis HAZIRLANMAZ, en riskli yol odur").
    // Mustafa: "bu gorunumun aynisi mutfak ekraninda da olacak."
    // Kural aynen musteri fisindeki gibi: gruplama SADECE kanit varsa (combo_group_id +
    // ayni kimlikte >=2 kalem); kanit yoksa liste AYNEN doner -> mevcut mutfak fisleri
    // BIREBIR degismez. Gruplama patlarsa catch ile DUZ LISTEYE donulur, fis yine basilir.
    // 28 Eki 2026 — BOLUNMUS KALEM: parca satiri (split_parent_id dolu) mutfaga BASILMAZ (fiziksel
    // urun degil; ana satir zaten listede, printed ana satirdan kopya). Kaynaklar (sunucu
    // printKitchen / getUnprintedLocalItems) parcayi zaten suzer; bu SON savunma. Parca yoksa
    // AYNI liste -> fis BIREBIR eski. Hata -> suzgecsiz (fis dusmez).
    List<dynamic> _mKalemler = items;
    try {
      _mKalemler = KalemBolme.parcasiz(items);
    } catch (bolErr) {
      print('[Printer] MUTFAK parca suzgeci atlandi: $bolErr');
    }
    List<Map<String, dynamic>> _mSatirlar;
    try {
      _mSatirlar = _comboGrupla(_mKalemler);
    } catch (grupErr) {
      print('[Printer] MUTFAK combo gruplama atlandi (duz listeye donuldu): $grupErr');
      _mSatirlar = _mKalemler.map((e) => {'tip': 'tek', 'kalem': e}).toList();
    }
    // 6 Eki 2026 (Mustafa) — AYNI KALEMLER TEK SATIR: 10 sade kofte -> "10 x Kofte"; notlu /
    // secimli / farkli garson·saatli olan AYRI satirda kalir (mutfak_birlestir.dart). Birlesecek
    // kalem yoksa liste aynen doner -> fis BIREBIR eski. Hata -> birlestirmesiz (fis dusmez).
    // 'Toplam N urun' satiri BILEREK degismedi (items.length).
    try {
      _mSatirlar = ayniKalemleriBirlestir(
          _mSatirlar, (k) => _mutfakBirlesmeAnahtari(k, ticket, _gsMutfak));
    } catch (birErr) {
      print('[Printer] MUTFAK birlestirme atlandi (tek tek basiliyor): $birErr');
    }

    for (final _ms in _mSatirlar) {
      // ---- COMBO GRUBU: ana urun BUYUK, secimler altinda kalin ----
      // Mutfak PARAYLA ILGILENMEZ -> bu fiste hicbir yerde tutar yok, burada da yazilmaz.
      if (_ms['tip'] == 'grup') {
        // Mutfakta fiyat YOK -> garson·saat EN SAGA (kucuk font). Toggle+veri yoksa ESKI text BIREBIR.
        final _gGs = _gsMutfak
            ? _kalemGarsonSaatStr(
                (_ms['uyeler'] as List).isNotEmpty ? (_ms['uyeler'] as List).first : const {}, ticket,
                maxLen: 15)
            : '';
        final _gAdSatir = '${_ms['adet'] ?? 1} x ${_turkishToAscii(_ms['ad'] ?? '')}';
        // Uzun ad KIRPILMASIN (Fable): 33'u asarsa ESKI text() ile tam ad, garson·saat yok.
        if (_gGs.isEmpty || _gAdSatir.length > 33) {
          bytes += generator.text(
            _gAdSatir,
            styles: const PosStyles(bold: true, height: PosTextSize.size2),
          );
        } else {
          bytes += generator.row([
            PosColumn(text: _gAdSatir, width: 9,
                styles: const PosStyles(bold: true, height: PosTextSize.size2)),
            PosColumn(text: _gGs, width: 3,
                styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
          ]);
        }
        for (final sec in (_ms['secimler'] as List)) {
          bytes += generator.text('   - ${_turkishToAscii(sec)}',
              styles: const PosStyles(bold: true));
        }
        for (final u in (_ms['uyeler'] as List)) {
          if (u is! Map) continue;
          final po = u['portion'];
          if (po != null && po.toString().isNotEmpty) {
            bytes += generator.text('   Porsiyon: ${_turkishToAscii(po)}');
          }
          // 2 Agu 2026: not, ustte yazilan secim adiyla AYNIYSA tekrar basma (musteri fisiyle
          // ayni kural). Mutfakta gercek not (or. "az acili") YINE BASILIR — sadece varyant
          // adinin ikinci kez yazilmasi engellenir.
          final _msSecimSeti = (_ms['secimler'] as List)
              .map((e) => e.toString().trim().toLowerCase())
              .toSet();
          final nt = u['notes'];
          final _ntStr = nt?.toString().trim() ?? '';
          if (_ntStr.isNotEmpty && !_msSecimSeti.contains(_ntStr.toLowerCase())) {
            bytes += generator.text('   >>> ${_turkishToAscii(_ntStr)} <<<',
                styles: const PosStyles(bold: true));
          }
        }
        bytes += generator.text(''); // Boşluk
        continue;
      }

      // ---- TEK KALEM: eski akis, HIC DEGISMEDI ----
      final item = _ms['kalem'];
      final name = _turkishToAscii(item['product_name'] ?? '');
      final qty = item['quantity'] ?? 1;
      final portion = item['portion'];
      final notes = item['notes'];

      // Ürün adı ve miktarı büyük fontla. 9 Agu: mutfakta fiyat YOK -> garson·saat EN SAGA
      // (kucuk font, maxLen 15). Toggle+veri yoksa ESKI text BIREBIR (0 regresyon).
      // 🔴 esc_pos_utils row() UZUN adi KIRPAR (Fable); mutfakta ad KRITIK -> ad+adet 33'u
      // asarsa ESKI text() ile TAM ad basilir (o kalemde garson·saat yok, ad KAYBOLMAZ).
      final _iGs = _gsMutfak ? _kalemGarsonSaatStr(item, ticket, maxLen: 15) : '';
      final _adSatir = '$qty x $name';
      if (_iGs.isEmpty || _adSatir.length > 33) {
        bytes += generator.text(
          _adSatir,
          styles: const PosStyles(
            bold: true,
            height: PosTextSize.size2,
          ),
        );
      } else {
        bytes += generator.row([
          PosColumn(text: _adSatir, width: 9,
              styles: const PosStyles(bold: true, height: PosTextSize.size2)),
          PosColumn(text: _iGs, width: 3,
              styles: const PosStyles(align: PosAlign.right, fontType: PosFontType.fontB)),
        ]);
      }

      // Porsiyon bilgisi
      if (portion != null && portion.toString().isNotEmpty) {
        bytes += generator.text('   Porsiyon: ${_turkishToAscii(portion)}');
      }

      // 31 Tem 2026 — SECIMLER (POS varyant coklu secim). MUTFAK BUNU GORMEK ZORUNDA:
      // "Afrodit Waffle" tek basina yetmez, HANGI dondurmalar konacak orada yaziyor.
      // Backend print job payload'i extras'i ZATEN tasiyordu (printers.js:637 "ileriye
      // hazir"), basan taraf eksikti.
      // ⚠️ Mutfak fisinde TUTAR YAZILMAZ — bu fiste hicbir yerde fiyat yok, mutfak parayla
      // ilgilenmez. Sadece ADLAR, porsiyon satiriyla ayni girintide.
      // extras yoksa HICBIR SEY basilmaz -> mevcut fisler BIREBIR ayni kalir.
      try {
        final ex = _extrasListesi(item['extras']);
        if (ex.isNotEmpty) {
          // 10 Agu 2026 — GRUP BASLIKLARI (toggle _gtMutfak, default acik). Grup adi olan
          // secimler (POS 1.7.1+ extras'ta 'group') grup basligi altinda toplanir. Grup
          // degisince baslik basilir. Grupsuz/'-' cikarilan/eski veri -> ESKI davranis BIREBIR.
          String _sonGrup = ''; // en son basilan grup basligi (tekrar basmamak icin)
          for (final e in ex) {
            var ad = (e is Map)
                ? (e['name'] ?? e['label'] ?? e['title'] ?? '').toString().trim()
                : (e?.toString() ?? '');
            final _grp = (e is Map) ? (e['group'] ?? '').toString().trim() : '';
            // 1 Agu 2026: '-' onekli = CIKARILACAK malzeme. Mutfakta bu KRITIK —
            // "+ -Sogan" diye basmak yanlis okunur; "CIKAR: Sogan" diye basiyoruz.
            final _cikar = ad.startsWith('-');
            if (_cikar) ad = ad.substring(1).trim();
            if (ad.isEmpty) continue;
            if (_gtMutfak && _grp.isNotEmpty && !_cikar) {
              // Grup degisince BASLIK bas, secimi bir kademe iceride goster.
              if (_grp != _sonGrup) {
                bytes += generator.text('   ${_turkishToAscii(_grp)}:',
                    styles: const PosStyles(bold: true));
                _sonGrup = _grp;
              }
              bytes += generator.text('      + ${_turkishToAscii(ad)}',
                  styles: const PosStyles(bold: true));
            } else {
              // ESKI davranis (grupsuz / toggle kapali / cikarilan): duz satir.
              _sonGrup = ''; // grupsuz gelince basligi sifirla (araya girerse tekrar bassin)
              bytes += generator.text(
                  _cikar ? '   CIKAR: ${_turkishToAscii(ad)}' : '   + ${_turkishToAscii(ad)}',
                  styles: const PosStyles(bold: true));
            }
          }
        }
      } catch (_) {/* MUTFAK FISI ASLA DUSMEMELI — hata olursa secim satiri atlanir */}

      // Not varsa belirgin şekilde göster
      if (notes != null && notes.toString().isNotEmpty) {
        bytes += generator.text(
          '   >>> ${_turkishToAscii(notes)} <<<',
          styles: const PosStyles(bold: true),
        );
      }

      bytes += generator.text(''); // Boşluk
    }

    bytes += generator.hr(ch: '=');
    bytes += generator.text(
      'Toplam ${_mKalemler.length} urun', // 28 Eki 2026: parca satiri sayilmaz (parca yoksa = items.length)
      styles: const PosStyles(align: PosAlign.center),
    );

    bytes += generator.feed(3);
    bytes += generator.cut();

    return bytes;
  }

  /// Hesap kapama özet fişi yazdır (salon bazlı yazıcıya)
  Future<bool> printClosingReceipt({
    required Map<String, dynamic> ticket,
    required Map<String, dynamic> table,
    required String waiterName,
    required String paymentMethod,
    required String targetIp,
    required int targetPort,
    String? brandName,
  }) async {
    // 12 Eki 2026 — kategoride "Salon Ozet Fisinde Gosterme" acik urunler bu fise basilmaz.
    // Kaynak yerel urun onbellegi (cevrimici/cevrimdisi ayni). Okunamazsa HICBIR SEY gizlenmez
    // (fis eksiksiz basilir). Kuyruga da FILTRELI adisyon yazilir -> tekrar basimda ayni sonuc.
    // Kalem bayragi once (sunucu adisyon kalemiyle gonderir: pasif/stoksuz urun de dahil), yoksa
    // yerel urun onbellegi. Cevrimdisi adisyon iptal edilmis kalemleri de getirebilir -> cikarilir.
    try {
      final kalemler = ticket['items'];
      if (kalemler is List) {
        Set<int> gizli = const {};
        try {
          gizli = await _localDb.ozetFisindeGizliUrunIdleri();
        } catch (oErr) {
          print('[Printer] ozet fis gizli urun onbellegi okunamadi: $oErr');
        }
        final kalan = kalemler.where((i) => !(i is Map &&
            ((i['status'] ?? '').toString() == 'cancelled' ||
                LocalDbService.skipBayragi(i['hide_on_summary_receipt']) == 1 ||
                gizli.contains(int.tryParse('${i['product_id']}'))))).toList();
        if (kalan.length != kalemler.length) {
          ticket = Map<String, dynamic>.from(ticket)..['items'] = kalan;
        }
      }
    } catch (gErr) {
      print('[Printer] ozet fis gizli kategori filtresi atlandi: $gErr');
    }
    try {
      onStatusChange?.call('Ozet fis yazdiriliyor...', false);

      // Generate closing receipt bytes
      final bytes = await _generateClosingReceipt(
        ticket: ticket,
        table: table,
        waiterName: waiterName,
        paymentMethod: paymentMethod,
        brandName: brandName,
      );

      // Send to printer
      final success = await _sendToPrinter(targetIp, targetPort, bytes);

      if (success) {
        onStatusChange?.call('Ozet fis yazdirildi', false);
        _logService.logAction('Ozet fis yazdirildi', details: {
          'ticket_number': ticket['ticket_number'],
          'table': table['table_number'],
          'printer_ip': targetIp,
        });
      } else {
        // Başarısız - kuyruğa ekle
        await _localDb.addToPrintQueue(
          printType: 'closing',
          printerIp: targetIp,
          printerPort: targetPort,
          printerName: 'Kasa Yazicisi',
          receiptData: {
            'ticket': ticket,
            'table': table,
            'waiterName': waiterName,
            'paymentMethod': paymentMethod,
            'brandName': brandName,
          },
        );
        onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
      }

      return success;
    } catch (e) {
      print('[Printer] Ozet fis yazdirilirken hata: $e');

      // Hata durumunda da kuyruğa ekle
      await _localDb.addToPrintQueue(
        printType: 'closing',
        printerIp: targetIp,
        printerPort: targetPort,
        printerName: 'Kasa Yazicisi',
        receiptData: {
          'ticket': ticket,
          'table': table,
          'waiterName': waiterName,
          'paymentMethod': paymentMethod,
          'brandName': brandName,
        },
      );
      onStatusChange?.call('Yazıcıya anlık ulaşılamadı ama kuyruğa ekledik, ulaşıldığı ilk anda tekrar göndereceğiz.', true);
      return false;
    }
  }

  /// Salon özet fişi oluştur — 12 Eki 2026'dan beri TUTARSIZ (ürünler + ödeme yöntemi).
  Future<List<int>> _generateClosingReceipt({
    required Map<String, dynamic> ticket,
    required Map<String, dynamic> table,
    required String waiterName,
    required String paymentMethod,
    String? brandName,
  }) async {
    print('[Printer] _generateClosingReceipt cagrildi');
    final profile = await CapabilityProfile.load();
    final generator = Generator(PaperSize.mm80, profile);
    List<int> bytes = [];

    bytes += generator.reset();
    bytes += generator.setGlobalFont(PosFontType.fontA);

    final brand = _turkishToAscii(brandName ?? await _getBrandName());
    bytes += generator.text(
      brand.toUpperCase(),
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size2,
      ),
    );
    bytes += generator.hr(ch: '=');

    // Başlık
    bytes += generator.text(
      'SIPARIS OZETI',
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
      ),
    );
    bytes += generator.hr();

    // Masa bilgisi
    final sectionName = _turkishToAscii(table['section_name'] ?? '');
    final tableNumber = _turkishToAscii((table['table_number'] ?? '-').toString());
    bytes += generator.text(
      'Masa: ${sectionName.isNotEmpty ? "$sectionName - " : ""}$tableNumber',
      styles: const PosStyles(bold: true, height: PosTextSize.size2),
    );

    // Garson bilgisi
    bytes += generator.text(
      'Garson: ${_turkishToAscii(waiterName)}',
      styles: const PosStyles(bold: true),
    );

    // Tarih ve saat - siparişin girildiği saat
    final ticketOpenedAt = ticket['opened_at'] ?? ticket['created_at'] ?? '';
    bytes += generator.text('Tarih: ${_formatDate(ticketOpenedAt.toString())}');

    bytes += generator.hr(ch: '=');

    // ===== ÜRÜNLER =====
    // 12 Eki 2026 (Mustafa: "salon ozet fisinde tutarlar olmasin") — bu fiste HICBIR TUTAR YOK:
    // satir tutari, Ara Toplam, Indirim, TOPLAM kaldirildi (normal "Yazdir" fisi tutarli kalir).
    // Ayni kalemler tek satir ("5 x Kofte", mutfak/kasa ile ayni yardimci). Kategoride
    // "Salon Ozet Fisinde Gosterme" acik olan urunler printClosingReceipt'te listeden cikarilir.
    final items = ticket['items'] as List? ?? [];
    // 9 Agu 2026 — kalem garson·saat (kasa toggle; kapanis fisi de kasa grubu). Varsayilan ACIK.
    final bool _gsKasa = await _kalemGarsonSaatGoster(mutfak: false);
    // 28 Eki 2026 — BOLUNMUS KALEM: ozet fisi FIZIKSEL (tutarsiz) -> parca satiri basilmaz,
    // salon 1 urun gorur. Parca yoksa AYNI liste -> fis BIREBIR eski. Hata -> suzgecsiz.
    List<dynamic> _ozKalemler = items;
    try {
      _ozKalemler = KalemBolme.parcasiz(items);
    } catch (bolErr) {
      print('[Printer] OZET parca suzgeci atlandi: $bolErr');
    }
    List<Map<String, dynamic>> _ozSatirlar =
        _ozKalemler.map((e) => <String, dynamic>{'tip': 'tek', 'kalem': e}).toList();
    try {
      _ozSatirlar = ayniKalemleriBirlestir(
          _ozSatirlar, (k) => _ozetBirlesmeAnahtari(k, ticket, _gsKasa));
    } catch (birErr) {
      print('[Printer] OZET birlestirme atlandi (tek tek basiliyor): $birErr');
    }

    for (final _os in _ozSatirlar) {
      final item = _os['kalem'];
      if (item is! Map) continue;
      final name = _turkishToAscii(item['product_name'] ?? item['name'] ?? '?');
      final qty = item['quantity'] ?? 1;
      final notes = item['notes']?.toString() ?? '';

      // Ürün adı ve miktarı büyük kalın fontla
      bytes += generator.text(
        '$qty x $name',
        styles: const PosStyles(
          bold: true,
          height: PosTextSize.size2,
        ),
      );

      // Garson·saat (kasa toggle) — tutar yok, yalniz kucuk font satir.
      final _iGs = _gsKasa ? _kalemGarsonSaatStr(item, ticket, maxLen: 31) : '';
      if (_iGs.isNotEmpty) {
        bytes += generator.text(_iGs, styles: const PosStyles(fontType: PosFontType.fontB));
      }

      // Ürün notu varsa ekle
      if (notes.isNotEmpty) {
        bytes += generator.text(
          '   NOT: ${_turkishToAscii(notes)}',
          styles: const PosStyles(fontType: PosFontType.fontB),
        );
      }
    }

    // Tum kalemler gizli/iptal ise fis bos gorunmesin (fis yine basilir: masa kapandi + odeme).
    if (_ozSatirlar.isEmpty) {
      bytes += generator.text('(Bu fiste gosterilecek urun yok)',
          styles: const PosStyles(align: PosAlign.center, fontType: PosFontType.fontB));
    }

    bytes += generator.hr(ch: '=');

    // Ödeme yöntemi — 12 Eki 2026 (Fable): eski iki secenekli harita multinet/sodexo vb.
    // HEPSINI "KREDI KARTI" basiyordu. Adisyon fisiyle ayni etiket; bilinmeyen kod HAM basilir.
    final paymentText = _turkishToAscii(_paymentMethodLabel(paymentMethod)).toUpperCase();
    bytes += generator.text(
      'Odeme: $paymentText',
      styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2),
    );

    // SyncResto imzası
    bytes += generator.feed(1);
    bytes += generator.text(
      'SyncResto POS',
      styles: const PosStyles(align: PosAlign.center),
    );

    bytes += generator.feed(3);
    bytes += generator.cut();

    return bytes;
  }

  // ==================== YAZICI KUYRUĞU İŞLEMLERİ ====================

  // ==================== FAZ 2: KUYRUK BASIM RAPORU (22 Tem 2026) ====================
  // Lokal yazici kuyrugu (retryPrintJob) basarili basinca sunucuya 'printed' raporu.
  // SADECE TELEMETRI: basim karari rapora BAGLI DEGIL — rapor gitmese de fis TEKRAR
  // BASILMAZ (markPrintCompleted zaten cagrildi, kuyruktan dustu). Faz 3'te havuz bu
  // raporu okuyup ayni fisi baska kasaya BASTIRMAYACAK (cift-fis kanali kapanir).

  /// Feature flag (SharedPreferences, DEFAULT ACIK). false -> rapor tamamen kapali.
  static const String kitchenReportPrefKey = 'kitchen_report_enabled';

  /// main.dart'ta kablolanir: (serverTicketId, serverJobId) -> ApiService.markItemsPrinted.
  /// PrinterService, ApiService'i DOGRUDAN import etmez (webpos configure deseni).
  Future<bool> Function(int serverTicketId, int serverJobId)? onQueueKitchenPrinted;

  /// 24 Tem 2026: retry TÜKENDİĞİNDE (5/5 denendi, kitchen fişi çıkmadı) tetiklenir.
  /// main.dart kablolar: (a) sunucu logu (pos_logs — biz uzaktan görelim), (b) POS sağ-üst
  /// "çıkmayan fiş" badge sayacını yenile. FAZ 3 UYUMU: bu sadece "dikkat, retry tükendi"
  /// sinyali — Faz 3 havuzu başka kasadan kurtarırsa o kasa mark_job_printed raporlar,
  /// bildirim bir sonraki badge-poll'da sunucudaki 'printed'i görüp kendini düşürür.
  /// details: {table, printer_name, item_count, ticket_id, error}
  void Function(Map<String, dynamic> info)? onQueueKitchenFailed;

  Future<bool> _isKitchenReportEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(kitchenReportPrefKey) ?? true; // default ACIK
    } catch (_) {
      return true;
    }
  }

  /// Rapor cagrilari icin hafif backoff: ILK deneme CAGIRAN tarafta yapilir; bu
  /// fonksiyon SADECE 2sn + 5sn sonraki max 2 tekrari kosar (toplam ~7sn < 10sn).
  /// Fire-and-forget kullanilmali — basim/poll akisini bloklamaz.
  static Future<bool> retryReportWithBackoff(
    Future<bool> Function() attempt, {
    String tag = 'report',
  }) async {
    for (final delay in const [Duration(seconds: 2), Duration(seconds: 5)]) {
      await Future.delayed(delay);
      try {
        if (await attempt()) return true;
      } catch (_) {}
    }
    print('[Printer] $tag: backoff sonrasi rapor gonderilemedi');
    return false;
  }

  /// Fire-and-forget rapor: online -> callback (markItemsPrinted) + backoff'la 2 tekrar;
  /// hala olmadi / offline / callback yok -> sync_queue mark_job_printed (replay).
  /// receiptData'da server_job_id/server_ticket_id yoksa (eski kayit, offline fis) NO-OP.
  Future<void> _reportQueueJobPrinted(Map<String, dynamic> receiptData) async {
    try {
      final serverJobId = (receiptData['server_job_id'] as num?)?.toInt();
      final serverTicketId = (receiptData['server_ticket_id'] as num?)?.toInt();
      if (serverJobId == null || serverTicketId == null) return;
      if (!await _isKitchenReportEnabled()) return; // flag kapali -> hicbir iz yok

      // Fable K6 FIX: OFFLINE ise callback+backoff'la 7sn RAM'de bekletme (kasa o pencerede
      // kapanirsa rapor kaybolur → job sonsuza 'failed' → Faz 3'te cift fis). Offline'da
      // ANINDA sync_queue'ya persist et (online olunca replay). Online'da callback+backoff.
      if (ConnectivityService().isOnline) {
        final cb = onQueueKitchenPrinted;
        if (cb != null) {
          bool ok = false;
          try {
            ok = await cb(serverTicketId, serverJobId);
          } catch (_) {}
          if (!ok) {
            ok = await retryReportWithBackoff(
              () => cb(serverTicketId, serverJobId),
              tag: 'kuyruk fisi job#$serverJobId',
            );
          }
          if (ok) return; // rapor gitti
        }
      }
      // Offline VEYA rapor gitmedi VEYA callback yok -> sync_queue'ya al (kalici, replay).
      await _localDb.enqueueMarkJobPrinted(
        serverTicketId: serverTicketId,
        serverJobId: serverJobId,
      );
    } catch (e) {
      print('[Printer] Kuyruk basim raporu hatasi (yutuldu): $e');
    }
  }

  /// 18 May 2026: Mutfak fisi TCP fail olunca arka plan kuyruguna ekle.
  /// PrintQueueService 5sn'de bir otomatik retry yapar — kullanici pop-up kapatsa
  /// bile kuyrukta calismaya devam eder. UI'daki sag ust badge bu sayilari gosterir.
  /// Backend printKitchen zaten printed=1 SET ettigi icin bu retransmit sadece TCP'ye
  /// gider, DB'ye dokunmaz — mukerrer fis riski yoktur.
  Future<int?> enqueueKitchenForRetry({
    required String ip,
    required int port,
    String? printerName,
    required Map<String, dynamic> ticketInfo,
    required List<dynamic> items,
    int? serverJobId,     // Faz 2: panel_print_jobs id (backend printKitchen yanitindan)
    int? serverTicketId,  // Faz 2: server ticket id (basim raporu icin)
  }) async {
    try {
      final id = await _localDb.addToPrintQueue(
        printType: 'kitchen',
        printerIp: ip,
        printerPort: port,
        printerName: printerName,
        receiptData: {
          'ticket': ticketInfo,
          'items': items,
          // Faz 2 (22 Tem 2026): SQLite semasi DEGISMEDEN job kimligi JSON'a gomulur.
          // retryPrintJob basarili basinca sunucuya 'printed' raporu icin okunur.
          // Offline fiste job_id yoktur -> gomulmez -> rapor da denenmez (dogru davranis).
          if (serverJobId != null) 'server_job_id': serverJobId,
          if (serverTicketId != null) 'server_ticket_id': serverTicketId,
        },
      );
      return id;
    } catch (e) {
      print('[Printer] Kuyruga ekleme hatasi: $e');
      return null;
    }
  }

  /// 18 May 2026: Pop-up'ta TCP retry basarili olunca kuyruktan temizle —
  /// arka plan retry'inin ayni isi tekrar yazdirmasini onler.
  Future<void> markQueueJobCompleted(int queueId) async {
    try { await _localDb.markPrintCompleted(queueId); } catch (_) {}
    try { _queueJobCompletedCtrl.add(queueId); } catch (_) {}
  }

  /// Kuyruktan yazdırma işini tekrar dene
  Future<bool> retryPrintJob(int queueId) async {
    final job = await _localDb.getPrintJob(queueId);
    if (job == null) {
      print('[Printer] Print job bulunamadi: $queueId');
      return false;
    }

    final printType = job['print_type'] as String;
    final ip = job['printer_ip'] as String;
    final port = job['printer_port'] as int;
    final receiptDataJson = job['receipt_data'] as String;
    final receiptData = jsonDecode(receiptDataJson) as Map<String, dynamic>;

    // 6 Eyl 2026 (kuyruk×popup yarışı): zaten basıldıysa TEKRAR BASMA; pending değilse (başka aktör
    // 'printing' / tükenmiş 'failed') DOKUNMA. Sahiplenme ATOMİK (WHERE status='pending').
    final currentStatus = job['status'] as String?;
    if (currentStatus == 'completed') {
      print('[Printer] Print job $queueId zaten completed — tekrar basilmadi');
      return true;
    }
    bool claimed;
    try {
      claimed = await _localDb.claimPrintJobForSending(queueId);
    } catch (e) {
      // Fable K-5: DB istisnasi _processQueue dongusunu kesmesin; retry sayacina dokunma.
      print('[Printer] Print job $queueId claim hatasi: $e');
      return false;
    }
    if (!claimed) {
      print('[Printer] Print job $queueId sahiplenilemedi (status=$currentStatus) — atlandi');
      return false;
    }

    print('[Printer] Retry print job: $queueId (type: $printType, ip: $ip)');

    try {
      // Fiş verilerini yeniden oluştur
      final bytes = await _regenerateReceipt(printType, receiptData);

      if (bytes.isEmpty) {
        print('[Printer] Fis olusturulamadi: $printType');
        final exhausted = await _localDb.markPrintFailed(queueId, 'Fis olusturulamadi');
        await _notifyIfKitchenExhausted(queueId, exhausted, printType, receiptData, 'Fis olusturulamadi');
        return false;
      }

      // Yazıcıya gönder
      final success = await _sendToPrinter(ip, port, bytes);

      if (success) {
        await _localDb.markPrintCompleted(queueId);
        print('[Printer] Print job basarili: $queueId');
        // 6 Eyl 2026: sunucuya KANIT (eskiden sadece console) + popup'a haber (satır düşer).
        try {
          LogService().logAction(
            'Fis kuyruk tekrar BASARILI (PrintQueue): ${job['printer_name'] ?? ip}',
            details: {
              'queue_id': queueId,
              'print_type': printType,
              'printer_ip': ip,
              'retry_count': job['retry_count'],
              'server_job_id': receiptData['server_job_id'],
              'server_ticket_id': receiptData['server_ticket_id'],
            },
          );
        } catch (_) {}
        try { _queueJobCompletedCtrl.add(queueId); } catch (_) {}
        // Faz 2: fire-and-forget sunucu raporu — donus degerini ETKILEMEZ, basim tekrari YOK.
        // 24 Tem: kitchen_order da dahil (tutarlılık; server_job_id yoksa _reportQueueJobPrinted
        // zaten no-op — online orders claim/markItemsPrinted ile ayrı reconcile eder).
        if (printType == 'kitchen' || printType == 'kitchen_order') {
          unawaited(_reportQueueJobPrinted(receiptData));
        }
        return true;
      } else {
        final exhausted = await _localDb.markPrintFailed(queueId, 'Yaziciya ulasilamadi');
        print('[Printer] Print job basarisiz: $queueId');
        await _notifyIfKitchenExhausted(queueId, exhausted, printType, receiptData, 'Yaziciya ulasilamadi');
        return false;
      }
    } catch (e) {
      print('[Printer] Retry hatasi: $e');
      final exhausted = await _localDb.markPrintFailed(queueId, e.toString());
      await _notifyIfKitchenExhausted(queueId, exhausted, printType, receiptData, e.toString());
      return false;
    }
  }

  /// 24 Tem 2026 (Fable H1/M4): aynı job için "retry tükendi" bildirimini/logunu gün içinde
  /// SADECE 1 KEZ tetikle. Yoksa manuel retry tekrar tükenince pos_logs SPAM olur (log-diyeti
  /// sonrası). In-memory Set — kasa restart'ında sıfırlanır (kabul edilebilir, restart nadir).
  final Set<int> _kitchenExhaustNotified = <int>{};

  /// retry TÜKENDİYSE (5/5) ve KITCHEN fişiyse "çıkmayan fiş" bildirimini tetikle (bir kez).
  /// receipt_data'dan masa/ürün/ticket çöz, onQueueKitchenFailed callback'i çağır (main.dart:
  /// sunucu log + panel hard-failed sinyali + badge yenile). Best-effort — akışı ETKİLEMEZ.
  Future<void> _notifyIfKitchenExhausted(int queueId, bool exhausted, String printType,
      Map<String, dynamic> receiptData, String error) async {
    // 24 Tem: 'kitchen' (garson direkt) VEYA 'kitchen_order' (online Web POS mutfak fişi) ikisi de bildirir.
    if (!exhausted || (printType != 'kitchen' && printType != 'kitchen_order') || onQueueKitchenFailed == null) return;
    if (_kitchenExhaustNotified.contains(queueId)) return; // Fable H1: gün içi 1 kez
    _kitchenExhaustNotified.add(queueId);
    try {
      String table = '-';
      int itemCount = 0;
      int? ticketId;
      // 'kitchen' → receiptData.ticket + items; 'kitchen_order' → receiptData.order + items (order-formatı)
      final ticket = receiptData['ticket'];
      final order = receiptData['order'];
      if (ticket is Map) {
        table = (ticket['table_number'] ?? ticket['table_name'] ?? ticket['table_id'] ?? '-').toString();
        final tid = ticket['id'] ?? ticket['ticket_id'];
        ticketId = tid is int ? tid : int.tryParse('${tid ?? ''}');
      } else if (order is Map) {
        table = (order['table_number'] ?? order['table_name'] ?? order['table_id'] ?? order['order_number'] ?? '-').toString();
        final tid = order['ticket_id'] ?? order['id'];
        ticketId = tid is int ? tid : int.tryParse('${tid ?? ''}');
      }
      final items = (ticket is Map ? receiptData['items'] : (order is Map ? (order['items'] ?? receiptData['items']) : null));
      if (items is List) itemCount = items.length;
      onQueueKitchenFailed!({
        'queue_id': queueId,
        'table': table,
        'item_count': itemCount,
        'ticket_id': ticketId,
        'server_job_id': receiptData['server_job_id'],
        'server_ticket_id': receiptData['server_ticket_id'],
        'printer_name': _printerNameFromReceipt(receiptData),
        'error': error,
      });
    } catch (e) {
      print('[Printer] onQueueKitchenFailed bildirim hatasi (yutuldu): $e');
    }
  }

  String _printerNameFromReceipt(Map<String, dynamic> receiptData) {
    final p = receiptData['printer_name'] ?? receiptData['printer'];
    return (p ?? '-').toString();
  }

  /// Fiş verilerinden ESC/POS baytlarını yeniden oluştur
  Future<List<int>> _regenerateReceipt(String printType, Map<String, dynamic> data) async {
    switch (printType) {
      case 'ticket':
        final ticket = data['ticket'] as Map<String, dynamic>;
        return await _generateTicketReceipt(ticket);

      case 'kitchen':
        final ticket = data['ticket'] as Map<String, dynamic>;
        final items = data['items'] as List<dynamic>;
        return await _generateKitchenReceipt(ticket, items);

      case 'order':
      case 'kitchen_order': // 24 Tem: MUTFAK online fişi — order-formatında (aynı blob) üretilir
        final order = data['order'] as Map<String, dynamic>;
        final department = data['department'] as String? ?? 'WEB SIPARIS';
        // Settings zaten order['_settings'] içinde saklanıyor
        return await _generateOrderReceipt(order, department);

      case 'closing':
        final ticket = data['ticket'] as Map<String, dynamic>;
        final table = data['table'] as Map<String, dynamic>;
        final waiterName = data['waiterName'] as String;
        final paymentMethod = data['paymentMethod'] as String;
        final brandName = data['brandName'] as String?;
        return await _generateClosingReceipt(
          ticket: ticket,
          table: table,
          waiterName: waiterName,
          paymentMethod: paymentMethod,
          brandName: brandName,
        );

      default:
        print('[Printer] Bilinmeyen print type: $printType');
        return [];
    }
  }

  /// Yazıcı kuyruğu özeti
  Future<Map<String, int>> getPrintQueueSummary() async {
    return await _localDb.getPrintQueueSummary();
  }

  /// Tüm bekleyen işleri getir
  Future<List<Map<String, dynamic>>> getPendingPrintJobs() async {
    return await _localDb.getPendingPrintJobs();
  }

  /// Tüm işleri getir (modal için)
  Future<List<Map<String, dynamic>>> getAllPrintJobs() async {
    return await _localDb.getAllPrintJobs();
  }

  /// Print job sil
  Future<void> deletePrintJob(int id) async {
    await _localDb.deletePrintJob(id);
  }

  /// Print job sıfırla (manuel retry için)
  Future<void> resetPrintJob(int id) async {
    await _localDb.resetPrintJob(id);
  }

  /// Başarısız tüm işleri sil
  Future<void> clearFailedPrintJobs() async {
    await _localDb.clearFailedPrintJobs();
  }

  /// ESC/POS yazici saglik kontrolu: TCP connect + DLE EOT n status query.
  /// Detail seviyeleri:
  ///   1) TCP connect basarisiz → status='offline', error='unreachable'
  ///   2) DLE EOT 1 (printer status):  bit2=1 → drawer open (yok say); bit3=1 → offline (cover/paper sorun)
  ///   3) DLE EOT 4 (paper sensor):   bit5,6 → kagit yok
  ///   4) DLE EOT 2 (offline cause):  bit2=1 cover open; bit3=1 paper feed; bit5=1 paper end; bit6=1 error
  /// Yazici DLE EOT'a cevap vermezse 'online' kabul edilir (bazi modeller bunu desteklemiyor).
  ///
  /// Donus: {id, status: online|offline|paper_out|cover_open|unreachable, error?}
  Future<Map<String, dynamic>> _probePrinterHealth(Map<String, dynamic> p) async {
    final id = p['id'];
    final ip = (p['ip_address'] ?? p['ip'])?.toString();
    final port = (p['port'] is int) ? p['port'] as int : int.tryParse('${p['port'] ?? 9100}') ?? 9100;
    if (ip == null || ip.isEmpty || id == null) {
      return {'id': id, 'status': 'unknown', 'error': 'IP/ID eksik'};
    }

    Socket? sock;
    try {
      sock = await Socket.connect(ip, port, timeout: const Duration(seconds: 1));
    } catch (e) {
      return {'id': id, 'status': 'offline', 'error': 'unreachable: $ip:$port'};
    }

    // DLE EOT 1 (printer status), 2 (offline cause), 4 (paper sensor)
    // Yazici cevap vermezse 1.5sn icinde ignore et (online kabul).
    try {
      final responses = <int>[];
      final completer = Completer<List<int>>();
      final sub = sock.listen(
        (data) { responses.addAll(data); },
        onError: (_) {},
        onDone: () { if (!completer.isCompleted) completer.complete(responses); },
        cancelOnError: false,
      );
      // DLE EOT 1, 2, 4 — 3 ardisik query
      sock.add([0x10, 0x04, 0x01]);
      sock.add([0x10, 0x04, 0x02]);
      sock.add([0x10, 0x04, 0x04]);
      await sock.flush();
      // 1.2sn cevap bekle (yeterli; flush sonrasi yazici hemen ack atar)
      await Future.any([
        Future.delayed(const Duration(milliseconds: 1200)),
        completer.future,
      ]);
      await sub.cancel();
      try { sock.destroy(); } catch (_) {}

      if (responses.isEmpty) {
        // Yazici DLE EOT desteklemiyor olabilir — connect basarili oldu, online kabul et
        return {'id': id, 'status': 'online'};
      }

      // Cevap byte'larini analiz et
      // ESC/POS: bit4 her zaman 1, bit0 ve bit7 her zaman 0
      String status = 'online';
      String? error;

      for (final byte in responses) {
        // Status (DLE EOT 1): bit3=1 offline
        // Offline cause (DLE EOT 2): bit2=1 cover open, bit5=1 paper end, bit6=1 error
        // Paper sensor (DLE EOT 4): bit5=1 OR bit6=1 paper end
        if ((byte & 0x04) != 0) { // cover open (DLE EOT 2 bit2)
          status = 'cover_open';
          error = 'Kapak acik';
          break;
        }
        if ((byte & 0x60) != 0 || (byte & 0x20) != 0) { // paper end bits
          status = 'paper_out';
          error = 'Kagit yok';
          break;
        }
        if ((byte & 0x40) != 0) { // error bit (DLE EOT 2 bit6)
          status = 'offline';
          error = 'Yazici hata bayragi';
          break;
        }
      }

      return error != null
          ? {'id': id, 'status': status, 'error': error}
          : {'id': id, 'status': 'online'};
    } catch (e) {
      try { sock.destroy(); } catch (_) {}
      // DLE EOT exception'i online'i bozmaz — connect basarili oldu
      return {'id': id, 'status': 'online'};
    }
  }

  /// Tek bir yaziciyi IP+port ile saglik kontrolu yap (pre-print check icin).
  /// Donus: {status: online|offline|paper_out|cover_open|unreachable, error?}
  /// 11 May 2026 incident sonrasi eklendi: yazdırmadan once kapak/kagit/baglanti
  /// kontrolu — eski yazicilarin sessizce kayit yutmasini engeller.
  Future<Map<String, dynamic>> probePrinterHealthByIp(String ip, {int port = 9100}) async {
    return await _probePrinterHealth({'id': 'adhoc', 'ip_address': ip, 'port': port});
  }

  /// Yazdirma + dogrulama wrapper:
  ///   1) Pre-check (TCP connect + opsiyonel DLE EOT) — sadece OFFLINE/UNREACHABLE engeller.
  ///      Kapak/kagit teshisi byte yorumlama icin GUVENILMEZ (farkli yazici modelleri farkli
  ///      byte format donuyor — false positive cok yuksek). Bu yuzden cover_open/paper_out
  ///      bilgisi sadece LOGLANIR, yazdirma yine denenir.
  ///   2) Yazdir (_sendToPrinter)
  ///   3) Post-check YOK — false positive sebebiyle kaldirildi (11 May 2026 PalmX
  ///      yazicilarinda "Kapak acik" yanlis teshisi yuzunden uretim kesintisi yasandi).
  /// Donus: {ok: bool, healthBefore?, error?}
  Future<Map<String, dynamic>> sendWithVerification({
    required String ip,
    required int port,
    required List<int> bytes,
  }) async {
    // Pre-check — sadece TCP connectivity icin
    final pre = await probePrinterHealthByIp(ip, port: port);
    final preStatus = pre['status'] as String? ?? 'unknown';

    // SADECE offline/unreachable durumunda yazdirma iptal — TCP bagliti yoksa zaten
    // yazdirma da fail olur, gereksiz timeout beklemeyelim.
    if (preStatus == 'offline' || preStatus == 'unreachable') {
      _logService.warning(LogType.error, 'Yazdirma iptal: yazici TCP unreachable', details: {
        'ip': ip, 'port': port, 'pre_status': preStatus, 'pre_error': pre['error'],
      });
      return {'ok': false, 'healthBefore': pre, 'error': pre['error'] ?? preStatus};
    }

    // cover_open/paper_out DLE EOT byte yorumu guvenilmez — sadece logla, yazdirmaya devam.
    // Eger yazici GERCEKTEN kagitsiz/kapak acik ise zaten basamayacak veya TCP write fail olacak.
    if (preStatus == 'paper_out' || preStatus == 'cover_open') {
      _logService.warning(LogType.action, 'Pre-check uyari (ama yazdirma deneniyor)', details: {
        'ip': ip, 'port': port, 'pre_status': preStatus,
        'note': 'DLE EOT byte yorumu guvenilmez — TCP write sonucu nihai karar',
      });
      // FALL THROUGH — yazdirmayi dene
    }

    // Yazdir
    final sent = await _sendToPrinter(ip, port, bytes);
    if (!sent) {
      return {'ok': false, 'healthBefore': pre, 'error': 'TCP write fail'};
    }

    // TCP write basarili → basarili kabul et. Post-check yapilmaz (false positive riski).
    return {'ok': true, 'healthBefore': pre};
  }

  /// Concurrently probes every active server-side printer and returns a list
  /// of {id, status, error?} maps. Use from a Timer to feed printer_health events.
  Future<List<Map<String, dynamic>>> probeAllPrintersHealth() async {
    final printers = _serverPrinters.where((p) {
      final active = p['is_active'];
      return active == true || active == 1 || active == '1' || active == 't';
    }).toList();
    if (printers.isEmpty) return [];
    final results = await Future.wait(printers.map(_probePrinterHealth));
    return results;
  }

  /// 16 May 2026: İptal edilen mutfak ürünü için "İPTAL ÜRÜN" fişi yazdır.
  /// Backend cancel_print payload'unu kullanarak — printer_ip/port doğrudan
  /// gelir (mevcut printKitchenReceiptToIp pattern'i ile aynı).
  /// Bu sayede products → printers JOIN backend tarafında çözülür.
  Future<bool> printCancelItem({
    required String productName,
    required int quantity,
    required String tableName,
    required String waiterName,
    required String reason,
    required String timeStr,
    String notes = '',
    String? printerIp,
    int? printerPort,
  }) async {
    // 1. Öncelik: payload'tan IP/port (backend'in JOIN ile bulduğu)
    String? ip = printerIp;
    int port = printerPort ?? 9100;

    // 2. Yedek: default mutfak yazıcısı config (lokal SharedPreferences)
    if (ip == null || ip.isEmpty) {
      final cfg = _getPrinterConfig('kitchen');
      if (cfg != null && cfg['ip'] != null) {
        ip = cfg['ip'] as String;
        port = (cfg['port'] as int?) ?? 9100;
      }
    }

    if (ip == null || ip.isEmpty) {
      print('[Printer] Iptal fisi yazicisi bulunamadi');
      _logService.warning(LogType.action, 'Iptal fisi yazici yok', details: {
        'product': productName,
      });
      return false;
    }

    try {
      final bytes = await _generateCancelReceipt(
        productName: productName,
        quantity: quantity,
        tableName: tableName,
        waiterName: waiterName,
        reason: reason,
        timeStr: timeStr,
        notes: notes,
      );
      final ok = await _sendToPrinter(ip, port, bytes);
      if (ok) {
        onStatusChange?.call('Iptal fisi gonderildi ($ip)', false);
        _logService.logAction('Iptal fisi yazdirildi', details: {
          'product': productName,
          'quantity': quantity,
          'table': tableName,
          'reason': reason,
          'printer_ip': ip,
        });
      }
      return ok;
    } catch (e) {
      print('[Printer] Iptal fisi yazdirma hatasi: $e');
      _logService.error(LogType.error, 'Iptal fisi yazdirma hatasi', error: e, details: {
        'product': productName, 'printer_ip': ip,
      });
      return false;
    }
  }

  /// İptal fişi ESC/POS formatında üret — Türkçe karakter ASCII translit
  Future<List<int>> _generateCancelReceipt({
    required String productName,
    required int quantity,
    required String tableName,
    required String waiterName,
    required String reason,
    required String timeStr,
    String notes = '',
  }) async {
    final profile = await CapabilityProfile.load();
    final generator = Generator(PaperSize.mm80, profile);
    List<int> bytes = [];

    bytes += generator.reset();
    bytes += generator.setGlobalFont(PosFontType.fontA);
    bytes += generator.feed(1);

    // Başlık — kalın + büyük + ortalı
    bytes += generator.text(
      '!!! IPTAL URUN !!!',
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size3,
        width: PosTextSize.size2,
      ),
    );
    bytes += generator.feed(1);

    // Sebep — büyük + ortalı
    bytes += generator.text(
      '-- ${_turkishToAscii(reason).toUpperCase()} --',
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size1,
      ),
    );
    bytes += generator.feed(1);
    bytes += generator.hr(ch: '=');

    // Ürün bilgisi — büyük
    bytes += generator.text(
      '$quantity X ${_turkishToAscii(productName)}',
      styles: const PosStyles(
        align: PosAlign.left,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size1,
      ),
    );
    if (notes.isNotEmpty) {
      bytes += generator.text(
        '   NOT: ${_turkishToAscii(notes)}',
        styles: const PosStyles(align: PosAlign.left, height: PosTextSize.size1),
      );
    }
    bytes += generator.feed(1);
    bytes += generator.hr();

    // Masa + garson + saat
    bytes += generator.text(
      _turkishToAscii(tableName),
      styles: const PosStyles(align: PosAlign.left, bold: true, height: PosTextSize.size2),
    );
    bytes += generator.text(
      'Garson: ${_turkishToAscii(waiterName)}',
      styles: const PosStyles(align: PosAlign.left),
    );
    bytes += generator.text(
      'Saat  : $timeStr',
      styles: const PosStyles(align: PosAlign.left),
    );
    bytes += generator.feed(1);
    bytes += generator.hr(ch: '=');

    // Alt uyarı
    bytes += generator.text(
      'HAZIRLAMAYIN / DURDURUN',
      styles: const PosStyles(
        align: PosAlign.center,
        bold: true,
        height: PosTextSize.size2,
        width: PosTextSize.size1,
      ),
    );
    bytes += generator.feed(3);
    bytes += generator.cut();

    return bytes;
  }
}
