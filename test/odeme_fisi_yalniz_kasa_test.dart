// 15 Ara 2026 (Mustafa: "odeme fisi yalniz kasadan") — kapanista odemeli ozet fis (closing)
// salon ozet yazicisina basilmaz; kuyrukta kalmis eski 'closing' isleri silinir, digerleri KALIR.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncresto_pos/services/local_db_service.dart';

void main() {
  sqfliteFfiInit();
  final factory = databaseFactoryFfi;

  group('odemeliOzetSil', () {
    late Database db;
    setUp(() async {
      db = await factory.openDatabase(inMemoryDatabasePath);
      await db.execute('''
        CREATE TABLE print_queue (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          print_type TEXT NOT NULL,
          printer_ip TEXT NOT NULL,
          printer_port INTEGER DEFAULT 9100,
          printer_name TEXT,
          receipt_data TEXT NOT NULL,
          status TEXT DEFAULT 'pending',
          retry_count INTEGER DEFAULT 0,
          max_retries INTEGER DEFAULT 5,
          error_message TEXT,
          created_at TEXT NOT NULL,
          last_attempt_at TEXT,
          completed_at TEXT
        )''');
      final now = DateTime.now().toIso8601String();
      Future<void> ekle(String tip, String durum) => db.insert('print_queue', {
            'print_type': tip,
            'printer_ip': '192.168.1.232',
            'receipt_data': '{}',
            'status': durum,
            'created_at': now,
          });
      for (final d in ['pending', 'failed', 'printing', 'completed']) {
        await ekle('closing', d);
        await ekle('kitchen', d);
        await ekle('ticket', d);
      }
    });
    tearDown(() async => db.close());

    test('yalniz closing satirlari (her durumda) silinir', () async {
      final n = await LocalDbService.odemeliOzetSil(db);
      expect(n, 4);
      final kalan = await db.query('print_queue');
      expect(kalan.where((r) => r['print_type'] == 'closing'), isEmpty);
      expect(kalan.where((r) => r['print_type'] == 'kitchen').length, 4);
      expect(kalan.where((r) => r['print_type'] == 'ticket').length, 4);
    });

    test('ikinci cagri bir sey silmez', () async {
      await LocalDbService.odemeliOzetSil(db);
      expect(await LocalDbService.odemeliOzetSil(db), 0);
      expect((await db.query('print_queue')).length, 8);
    });
  });

  group('kaynak kilitleri', () {
    final kuyruk = File('lib/services/print_queue_service.dart').readAsStringSync();
    final aim = File('lib/widgets/add_item_modal.dart').readAsStringSync();
    final tm = File('lib/widgets/ticket_modal.dart').readAsStringSync();

    test('kuyruk: her basma yolunda temizlik basmadan once', () {
      expect('odemeliOzetKuyrugunuTemizle()'.allMatches(kuyruk).length, 3);
      final i1 = kuyruk.indexOf('odemeliOzetKuyrugunuTemizle()');
      expect(i1 < kuyruk.indexOf('getPendingPrintJobs()'), isTrue);
      final r = kuyruk.indexOf('Future<bool> retryJob(');
      final rTemiz = kuyruk.indexOf('odemeliOzetKuyrugunuTemizle()', r);
      expect(rTemiz > r && rTemiz < kuyruk.indexOf('resetPrintJob(', r), isTrue);
    });

    test('modallar odemeli ozet fis basmaz', () {
      expect(aim.contains('printClosingReceipt('), isFalse);
      expect(tm.contains('printClosingReceipt('), isFalse);
    });
  });
}
