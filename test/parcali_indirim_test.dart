import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncresto_pos/services/local_db_service.dart';
import 'package:syncresto_pos/services/parcali_indirim.dart';

// Sunucu _parcaliIndirim.js ile ayni senaryolar (JS tarafinda da ayni sonuclar dogrulandi).
void main() {
  group('ParcaliIndirim', () {
    test('1000 TL adisyon, 100 TL indirim: 400 TL urun 40 TL pay alir', () {
      final r = ParcaliIndirim.hesapla(100, 0, [(id: 1, deger: 400), (id: 2, deger: 600)], {1});
      expect(r.pay, 40);
      expect(r.paylar[1], 40);
    });
    test('son odeme kalan payin tamamini alir', () {
      final r = ParcaliIndirim.hesapla(100, 40, [(id: 2, deger: 600)], {2});
      expect(r.pay, 60);
    });
    test('kurus dagitimi: paylar toplami = pay', () {
      final r = ParcaliIndirim.hesapla(100, 0, [(id: 1, deger: 333.33), (id: 2, deger: 333.33), (id: 3, deger: 333.34)], {1, 2});
      expect(r.pay, 66.67);
      expect((r.paylar.values.fold<double>(0, (a, b) => a + b) - r.pay).abs() < 1e-9, isTrue);
    });
    test('indirim yok / kaldirilmis -> pay 0', () {
      expect(ParcaliIndirim.hesapla(0, 0, [(id: 1, deger: 100)], {1}).pay, 0);
      expect(ParcaliIndirim.hesapla(50, 80, [(id: 1, deger: 100)], {1}).pay, 0);
    });
    test('pay kalem degerini asamaz', () {
      final r = ParcaliIndirim.hesapla(500, 0, [(id: 1, deger: 100), (id: 2, deger: 100)], {1, 2});
      expect(r.pay, 200);
      expect(r.paylar[1], 100);
    });
    test('cok kucuk kalem', () {
      final r = ParcaliIndirim.hesapla(10, 0, [(id: 1, deger: 0.01), (id: 2, deger: 999.99)], {1});
      expect(r.pay, 0);
    });
    test('yarisi', () {
      expect(ParcaliIndirim.hesapla(100, 0, [(id: 1, deger: 500), (id: 2, deger: 500)], {1}).pay, 50);
    });
  });
  group('v27 gocu (paid_discount)', () {
    late Database db;
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });
    tearDown(() async => db.close());
    test('kolonu ekler, mevcut kalem KORUNUR, idempotent', () async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE local_ticket_items (local_id INTEGER PRIMARY KEY, unit_price REAL, payment_status TEXT)');
      await db.insert('local_ticket_items', {'local_id': 1, 'unit_price': 400.0, 'payment_status': 'paid'});
      await LocalDbService.migrasyonV27(db);
      await LocalDbService.migrasyonV27(db);
      final it = (await db.query('local_ticket_items')).single;
      expect(it['unit_price'], 400.0);
      expect(it['payment_status'], 'paid');
      expect(it['paid_discount'], isNull);
    });
    test('tablo yoksa FIRLATIR', () async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      expect(() => LocalDbService.migrasyonV27(db), throwsA(isA<StateError>()));
    });
  });
}
