import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/ek_yazici.dart';
import 'package:syncresto_pos/services/local_db_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  Map<String, dynamic> y(int id, String ip, [int port = 9100]) => {'id': id, 'name': 'Y$id', 'ip_address': ip, 'port': port};
  final hepsi = {1: y(1, '10.0.0.1'), 2: y(2, '10.0.0.2'), 3: y(3, ''), 4: y(4, '10.0.0.1'), 5: y(5, '10.0.0.1', 9101)};
  List<int> h(List<int> e, {int b = 1, Map<String, dynamic>? by}) =>
      EkYazici.hedefler(birinciId: b, birinci: by ?? hepsi[b], ekler: e, yazicilar: hepsi).map((m) => m['id'] as int).toList();

  test('okuma: dizi, metin, bos, bozuk', () {
    expect(EkYazici.idler([2, '3', 0, null]), [2, 3]);
    expect(EkYazici.idler('[2,5]'), [2, 5]);
    for (final v in [null, '', '{', 7, <int>[]]) {
      expect(EkYazici.idler(v), isEmpty);
      expect(EkYazici.metin(v), isNull);
    }
    expect(EkYazici.metin([2, 5]), '[2,5]');
  });
  test('hedefler: kendisi, ayni adres, IPsiz, onbellekte olmayan ve tekrar elenir', () {
    expect(h([2, 1, 3, 4, 9, 2, 5]), [2, 5]);
    expect(h([]), isEmpty);
    expect(h([1, 2], b: 99, by: {'ip_address': null, 'port': 9100}), [1, 2]);
  });
  test('v28 gocu: kolon eklenir, tekrar calisir, eski satir NULL', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE cached_products (id INTEGER PRIMARY KEY, name TEXT)');
    await db.insert('cached_products', {'id': 1, 'name': 'Cay'});
    await LocalDbService.migrasyonV28(db);
    await LocalDbService.migrasyonV28(db);
    expect((await db.query('cached_products')).first['extra_printer_ids'], isNull);
    await db.close();
  });
}
