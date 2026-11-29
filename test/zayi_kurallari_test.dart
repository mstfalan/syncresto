// POS 1.7.13 — ZAYI kurallari + fisten cikarma + v26 gocu.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncresto_pos/services/ikram_rules.dart';
import 'package:syncresto_pos/services/local_db_service.dart';
import 'package:syncresto_pos/services/zayi_kurallari.dart';

void main() {
  Map<String, dynamic> k(int id, double fiyat, {int adet = 1, dynamic ikram = false, String? tur, String durum = 'active'}) =>
      {'id': id, 'unit_price': fiyat, 'quantity': adet, 'is_ikram': ikram, 'ikram_type': tur, 'status': durum, 'product_name': 'U$id'};

  test('yetki KATI: yalniz zayi == true; ikram yetkisi zayi yaptirmaz', () {
    expect(ZayiKurallari.yetkiVarMi({'zayi': true}), isTrue);
    for (final kotu in [null, 'x', ['zayi'], {'zayi': 1}, {'zayi': 'true'}, {'ikram': true}, {}]) {
      expect(ZayiKurallari.yetkiVarMi(kotu), isFalse, reason: '$kotu');
    }
    expect(IkramRules.yetkiVarMi({'zayi': true}), isFalse, reason: 'zayi yetkisi ikram yaptirmaz');
  });

  test('tur ayrimi: zayi kalemi para yolunda ikramdir; NULL/ikram tur = gercek ikram', () {
    final z = k(1, 150, ikram: true, tur: 'zayi'), i1 = k(2, 100, ikram: 1, tur: null), i2 = k(3, 100, ikram: true, tur: 'ikram'), n = k(4, 50);
    expect(ZayiKurallari.kalemZayiMi(z), isTrue);
    expect(IkramRules.kalemIkramMi(z), isTrue, reason: 'para kilitleri turu bilmeden calisir');
    for (final x in [i1, i2]) {
      expect(ZayiKurallari.kalemZayiMi(x), isFalse);
      expect(ZayiKurallari.kalemGercekIkramMi(x), isTrue);
    }
    expect(ZayiKurallari.kalemZayiMi(n), isFalse);
    expect(ZayiKurallari.kalemGercekIkramMi(n), isFalse);
    expect(ZayiKurallari.kalemZayiMi(k(5, 10, ikram: false, tur: 'zayi')), isFalse, reason: 'is_ikram yoksa zayi sayilmaz');
    final hepsi = [z, i1, i2, n, k(6, 999, ikram: true, tur: 'zayi', durum: 'cancelled'), k(7, 20, adet: 3, ikram: '1', tur: 'zayi')];
    expect(ZayiKurallari.zayiToplami(hepsi), 150 + 60);
    expect(IkramRules.ikramToplami(hepsi), 150 + 100 + 100 + 60, reason: 'ikramToplami = toplam dusum (ikram + zayi)');
  });

  test('sebep her zaman zorunlu', () {
    expect(ZayiKurallari.onaylanabilirMi(''), isFalse);
    expect(ZayiKurallari.onaylanabilirMi('   '), isFalse);
    expect(ZayiKurallari.onaylanabilirMi('Düştü'), isTrue);
  });

  test('sunucu paritesi: yuzde indirim ve kapanis tutari (tickets.js ile ayni ornekler)', () {
    expect(ZayiKurallari.yuzdeIndirimTutari(200, 100, 10), 10);
    expect(ZayiKurallari.yuzdeIndirimTutari(1000, 150, 10), 85);
    expect(ZayiKurallari.yuzdeIndirimTutari(100, 200, 10), 0);
    expect(ZayiKurallari.kapanisTutari(1000, 0, 150), 850);
    expect(ZayiKurallari.kapanisTutari(100, 50, 100), 0);
  });

  group('fisIcinSuz', () {
    test('zayi yoksa AYNI nesne (fis girdisi degismez)', () {
      final t = <String, dynamic>{'subtotal': 300.0, 'ikram_total': 100.0, 'items': [k(1, 200), k(2, 100, ikram: true)]};
      expect(identical(ZayiKurallari.fisIcinSuz(t), t), isTrue);
      final bos = <String, dynamic>{'x': 1};
      expect(identical(ZayiKurallari.fisIcinSuz(bos), bos), isTrue);
    });
    test('cevrimici bicim: kalem cikar, subtotal ve ikram_total zayisiz; TOPLAM ayni', () {
      final t = <String, dynamic>{'subtotal': 1000.0, 'discount_amount': 0.0, 'ikram_total': 150.0, 'zayi_total': 150.0, 'total_amount': 850.0,
        'items': [k(1, 500), k(2, 350), k(3, 150, ikram: true, tur: 'zayi')]};
      final f = ZayiKurallari.fisIcinSuz(t);
      expect((f['items'] as List).length, 2);
      expect(f['subtotal'], 850.0);
      expect(f['ikram_total'], 0.0);
      expect((f['subtotal'] as double) - 0.0 - (f['ikram_total'] as double), 850.0);
      expect((t['items'] as List).length, 3, reason: 'asil adisyon degismez');
      expect(t['subtotal'], 1000.0);
    });
    test('zayi + ikram + indirim birlikte', () {
      final t = <String, dynamic>{'subtotal': 1000.0, 'discount_amount': 75.0, 'ikram_total': 250.0,
        'items': [k(1, 500), k(2, 250), k(3, 150, ikram: true, tur: 'zayi'), k(4, 100, ikram: true)]};
      final f = ZayiKurallari.fisIcinSuz(t);
      expect((f['items'] as List).length, 3);
      expect(f['subtotal'], 850.0);
      expect(f['ikram_total'], 100.0);
      expect((f['subtotal'] as double) - 75.0 - (f['ikram_total'] as double), 1000.0 - 75.0 - 250.0);
    });
    test('cevrimdisi bicim (ikram_total yok): yalniz kalem cikar', () {
      final t = <String, dynamic>{'subtotal': 850.0, 'items': [k(1, 850), k(3, 150, ikram: 1, tur: 'zayi')]};
      final f = ZayiKurallari.fisIcinSuz(t);
      expect((f['items'] as List).length, 1);
      expect(f['subtotal'], 850.0);
      expect(f.containsKey('ikram_total'), isFalse);
    });
    test('tamami zayi; iptal edilmis zayi kalemi', () {
      final t = <String, dynamic>{'subtotal': 150.0, 'ikram_total': 150.0, 'items': [k(3, 150, ikram: true, tur: 'zayi')]};
      final f = ZayiKurallari.fisIcinSuz(t);
      expect(f['items'], isEmpty);
      expect(f['subtotal'], 0.0);
      final t2 = <String, dynamic>{'subtotal': 500.0, 'ikram_total': 0.0, 'items': [k(1, 500), k(3, 150, ikram: true, tur: 'zayi', durum: 'cancelled')]};
      final f2 = ZayiKurallari.fisIcinSuz(t2);
      expect((f2['items'] as List).length, 1);
      expect(f2['subtotal'], 500.0, reason: 'iptal zayi toplamdan dusulmez');
    });
  });

  group('v26 gocu', () {
    late Database db;
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });
    tearDown(() async => db.close());
    test('kolonlari ekler, mevcut ikram ve adisyon KORUNUR, idempotent', () async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE local_tickets (local_id INTEGER PRIMARY KEY, subtotal REAL, discount_amount REAL, discount_type TEXT)');
      await db.execute('CREATE TABLE local_ticket_items (local_id INTEGER PRIMARY KEY, local_ticket_id INTEGER, unit_price REAL, is_ikram INTEGER DEFAULT 0, ikram_reason TEXT)');
      await db.insert('local_tickets', {'local_id': 1, 'subtotal': 300.0, 'discount_amount': 30.0, 'discount_type': 'percentage'});
      await db.insert('local_ticket_items', {'local_id': 1, 'local_ticket_id': 1, 'unit_price': 100.0, 'is_ikram': 1, 'ikram_reason': 'Misafir'});
      await LocalDbService.migrasyonV26(db);
      await LocalDbService.migrasyonV26(db);
      final it = (await db.query('local_ticket_items')).single;
      expect(it['is_ikram'], 1);
      expect(it['ikram_reason'], 'Misafir');
      expect(it['ikram_type'], isNull, reason: 'eski ikram tursuz = ikram');
      final t = (await db.query('local_tickets')).single;
      expect(t['discount_amount'], 30.0);
      expect(t['discount_percent'], isNull);
      expect(await db.query('cached_zayi_reasons'), isEmpty);
    });
    test('tablo yoksa FIRLATIR', () async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE local_tickets (local_id INTEGER PRIMARY KEY)');
      expect(() => LocalDbService.migrasyonV26(db), throwsA(isA<StateError>()));
    });
    test('indirimOrani', () {
      expect(LocalDbService.indirimOrani({'manual_percent': 10}), 10.0);
      expect(LocalDbService.indirimOrani('{"manual_percent":"12.5"}'), 12.5);
      for (final yok in [null, '', 'x', {}, {'manual_percent': 0}, {'manual_percent': 'a'}, []]) {
        expect(LocalDbService.indirimOrani(yok), isNull, reason: '$yok');
      }
    });
  });
}
