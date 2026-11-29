// POS 1.7.13 — v25 gecisi (uretim fonksiyonu, gercek sqlite): tarti/barkod kolonlari + cached_settings.
// Kilitlenen kurallar:
//   1) 10 kolon eklenir; SAHADAKI urunler, acik adisyon kalemleri ve bekleyen kuyruk KAYBOLMAZ, DEGISMEZ.
//   2) Yeni kolonlar NULL/0 = tartisiz (bugunku davranis). Idempotent. Tablo yoksa FIRLATIR (surum 24 korunur).
//   3) tartiUrunAlanlari: sunucu satiri (bool/sayi/metin/eksik) -> SQLite satiri.
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncresto_pos/services/local_db_service.dart';

void main() {
  late Database db;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  tearDown(() async => db.close());

  Future<void> v24Semasi({bool kalemTablosu = true}) async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE cached_products (id INTEGER PRIMARY KEY, name TEXT NOT NULL, price REAL NOT NULL, cached_at TEXT NOT NULL)');
    await db.insert('cached_products', {'id': 7, 'name': 'Adana', 'price': 200.0, 'cached_at': 'x'});
    if (kalemTablosu) {
      await db.execute('''CREATE TABLE local_ticket_items (local_id INTEGER PRIMARY KEY AUTOINCREMENT,
        local_ticket_id INTEGER NOT NULL, product_id INTEGER NOT NULL, product_name TEXT NOT NULL,
        quantity INTEGER DEFAULT 1, unit_price REAL NOT NULL, notes TEXT, printed INTEGER DEFAULT 0, created_at TEXT NOT NULL)''');
      await db.insert('local_ticket_items', {'local_ticket_id': 1, 'product_id': 7, 'product_name': 'Adana',
        'quantity': 2, 'unit_price': 200.0, 'notes': 'acili', 'printed': 1, 'created_at': '2026-11-29T10:00:00'});
    }
    await db.execute('CREATE TABLE sync_queue (id INTEGER PRIMARY KEY AUTOINCREMENT, action TEXT, payload TEXT)');
    await db.insert('sync_queue', {'action': 'add_item', 'payload': '{"product_id":7,"quantity":2}'});
  }

  Future<Set<String>> kolonlar(String t) async =>
      (await db.rawQuery('PRAGMA table_info($t)')).map((k) => (k['name'] ?? '').toString()).toSet();

  test('kolonlari ekler, mevcut veriyi KORUR, varsayilan tartisiz', () async {
    await v24Semasi();
    final onceKalem = await db.query('local_ticket_items');
    final onceKuyruk = await db.query('sync_queue');
    await LocalDbService.migrasyonV25(db);
    expect((await kolonlar('cached_products')).containsAll(LocalDbService.v25UrunKolonlari.keys), isTrue);
    expect((await kolonlar('local_ticket_items')).containsAll(LocalDbService.v25KalemKolonlari), isTrue);
    expect((await kolonlar('cached_settings')).containsAll(['key', 'value', 'cached_at']), isTrue);
    final u = (await db.query('cached_products')).single;
    expect(u['name'], 'Adana');
    expect(u['price'], 200.0);
    expect(u['is_weighable'], 0);
    expect(u['weigh_manual'], 0);
    expect(u['barcode'], isNull);
    expect(u['weigh_factor'], isNull);
    final k = (await db.query('local_ticket_items')).single;
    for (final e in onceKalem.single.entries) {
      expect(k[e.key], e.value, reason: 'eski kolon ${e.key} degismemeli');
    }
    expect(k['weigh_amount'], isNull);
    expect(k['weigh_factor'], isNull);
    expect(k['weigh_manual'], isNull);
    expect(await db.query('sync_queue'), onceKuyruk);
  });

  test('idempotent: ikinci cagri zararsiz, veri ayni', () async {
    await v24Semasi();
    await LocalDbService.migrasyonV25(db);
    await db.update('cached_products', {'is_weighable': 1, 'weigh_factor': 1000, 'barcode': '869'});
    await db.insert('cached_settings', {'key': 'a', 'value': '1', 'cached_at': 'x'});
    await LocalDbService.migrasyonV25(db);
    final u = (await db.query('cached_products')).single;
    expect(u['is_weighable'], 1);
    expect(u['weigh_factor'], 1000);
    expect(u['barcode'], '869');
    expect((await db.query('cached_settings')).length, 1);
  });

  test('tablo yoksa FIRLATIR (surum 24 korunur)', () async {
    await v24Semasi(kalemTablosu: false);
    expect(() => LocalDbService.migrasyonV25(db), throwsA(isA<StateError>()));
  });

  test('tartiUrunAlanlari: bool/sayi/metin/eksik', () {
    expect(LocalDbService.tartiUrunAlanlari({'id': 1}), {
      'barcode': null, 'is_weighable': 0, 'weigh_unit_name': null, 'weigh_sub_name': null,
      'weigh_factor': null, 'scale_plu': null, 'weigh_manual': 0,
    });
    expect(LocalDbService.tartiUrunAlanlari({'barcode': ' 8690000000017 ', 'is_weighable': true, 'weigh_unit_name': 'Kg',
      'weigh_sub_name': 'g', 'weigh_factor': '1000', 'scale_plu': 1007, 'weigh_manual': 1}), {
      'barcode': '8690000000017', 'is_weighable': 1, 'weigh_unit_name': 'Kg', 'weigh_sub_name': 'g',
      'weigh_factor': 1000, 'scale_plu': '1007', 'weigh_manual': 1,
    });
    expect(LocalDbService.tartiUrunAlanlari({'barcode': '', 'scale_plu': ' ', 'is_weighable': false, 'weigh_manual': 'false'})['barcode'], isNull);
    expect(LocalDbService.tartiElleBayragi(null), isNull);
    expect(LocalDbService.tartiElleBayragi(true), 1);
    expect(LocalDbService.tartiElleBayragi(false), 0);
  });

  test('onbellek satiri tarti kurallariyla okunur (SQLite sekli)', () async {
    await v24Semasi();
    await LocalDbService.migrasyonV25(db);
    await db.update('cached_products', LocalDbService.tartiUrunAlanlari(
      {'is_weighable': true, 'weigh_factor': 1000, 'weigh_unit_name': 'Kg', 'weigh_sub_name': 'g', 'scale_plu': '00123', 'weigh_manual': true}));
    final u = (await db.query('cached_products')).single;
    expect(u['is_weighable'], 1);
    expect(u['scale_plu'], '00123');
  });
}
