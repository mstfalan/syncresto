// 13 Ara 2026 — denetim K2 (kapanis bekleyen kalemi beklemiyor) + hizli satis cift kapatma + surum denetimi
// kilitleri. Repo deseni: kaynak kilidi (kalem_bolme_db_v24_test) + bekleyenKalemKaydiVar sorgusunun gercek
// sqlite uzerinde ayni WHERE ile calistigi dogrulamasi.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _oku(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

String _arasi(String s, String bas, String son) {
  final i = s.indexOf(bas);
  expect(i, greaterThanOrEqualTo(0), reason: 'bulunamadi: $bas');
  final j = s.indexOf(son, i + bas.length);
  expect(j, greaterThan(i), reason: 'bulunamadi: $son');
  return s.substring(i, j);
}

void main() {
  group('K2 — kapanis/iptal bekleyen kalemden ONCE sunucuya gitmez', () {
    final api = _oku('lib/services/api_service.dart');

    for (final ad in ['closeTicket', 'voidTicket']) {
      test('$ad: once kaydi suren eklemeleri bekler, kuyrukta kalem varsa dogrudan POST atmaz', () {
        final govde = _arasi(api, 'Future<Map<String, dynamic>> $ad(', 'on DioException catch (e)');
        final bekle = govde.indexOf('await bekleyenUrunKayitlariniBekle();');
        final kontrol = govde.indexOf('bekleyenKalemKaydiVar(resolvedLocalId)');
        final post = govde.indexOf('_dio.post(');
        expect(bekle, greaterThan(0));
        expect(kontrol, greaterThan(bekle));
        expect(post, greaterThan(kontrol));
        expect(govde.contains('_connectivity.isOnline && !kuyruktaKalemVar &&'), isTrue);
        expect(govde.contains('bekleyenUrunKaydi > 0 ||'), isTrue); // Fable 5: suren ekleme de kuyruga yonlendirir
      });
    }

    test('sync: close/void, kendinden once kuyruga girmis bekleyen kalem varsa bu tur bekler (hata sayilmaz)', () {
      final sync = _oku('lib/services/sync_service.dart');
      final g = _arasi(sync, 'Future<bool> _processSyncItem(', 'switch (entityType)');
      // 21 Ara 2026 (Fable D-6): cevrimdisi kurum/kampanya indirimi de ayni kapidan gecer
      // 21 Ara 2026: cevrimdisi parcali odeme / bolme de onceki kalem kaydini bekler
      expect(g.contains("(action == 'close' || action == 'void' || action == 'discount' || action == 'pay_items' || action == 'split_items')"), isTrue);
      expect(g.contains('bekleyenKalemKaydiVar(localId, oncekiSyncId: syncId)'), isTrue);
      final bekletme = g.substring(g.indexOf('bekleyenKalemKaydiVar'));
      expect(bekletme.indexOf('return false;'), lessThan(bekletme.indexOf('markSyncFailed') < 0 ? 1 << 30 : bekletme.indexOf('markSyncFailed')));
    });

    test('addTicketItem 404: yalniz aynalanmis adisyon kapandiysa eklemez; emin degilse eski cevrimdisi yol', () {
      final f = _arasi(api, 'Future<bool> _adisyonBaskaYerdeKapandi(int ticketId)', '// 6 Eki 2026');
      expect(f.contains('getLocalTicketByServerId(ticketId)'), isTrue);
      expect(f.contains('if (ayna == null) return false;'), isTrue);
      expect(f.contains('} on DioException {\n      // Sunucu "masada acik adisyon yok" icin 200'), isTrue); // hata -> eski yol
      expect(f.contains("if (yerel != null && yerel['server_id'] == null) return false;"), isTrue);
      expect(f.contains("if (!d.containsKey('ticket')) return false;"), isTrue);
      final ekle = _arasi(api, 'Future<Map<String, dynamic>> addTicketItem(', '// Offline - local\'e ekle');
      expect(ekle.contains("if (sc == 404) {"), isTrue);
      expect(ekle.contains("'code': 'adisyon_kapali'"), isTrue);
    });

    test('cagiranlar adisyon_kapali sonucunu basari saymaz', () {
      expect(_oku('lib/widgets/add_item_modal.dart').contains("response['code'] == 'adisyon_kapali'"), isTrue);
      expect(_oku('lib/widgets/product_detail_modal.dart').contains("sonuc['code'] == 'adisyon_kapali'"), isTrue);
    });
  });

  group('bekleyenKalemKaydiVar sorgusu — gercek sqlite', () {
    late Database db;
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });
    setUp(() async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE sync_queue (id INTEGER PRIMARY KEY, action TEXT, status TEXT, payload TEXT, '
          'retry_count INTEGER DEFAULT 0, max_retries INTEGER DEFAULT 3)');
    });
    tearDown(() async => db.close());

    // local_db_service.dart'taki sorgunun birebir kopyasi (kaynak kilidiyle ayni metin aranir)
    Future<bool> var_(int lt, {int? once}) async {
      final r = await db.rawQuery('''
      SELECT 1 FROM sync_queue
       WHERE action IN ('add_item','update_item','delete_item')
         AND status IN ('pending','in_progress')
         AND retry_count < max_retries
         AND (payload LIKE ? OR payload LIKE ?)
         ${once != null ? 'AND id < ?' : ''}
       LIMIT 1
    ''', ['%"local_ticket_id":$lt,%', '%"local_ticket_id":$lt}%', if (once != null) once]);
      return r.isNotEmpty;
    }

    test('sorgu metni uretim koduyla ayni', () {
      final kaynak = _oku('lib/services/local_db_service.dart');
      expect(kaynak.contains("AND status IN ('pending','in_progress')\n         AND retry_count < max_retries\n         AND (payload LIKE ? OR payload LIKE ?)\n         \${oncekiSyncId != null ? 'AND id < ?' : ''}"), isTrue);
    });

    test('bekleyen kalem → true; baska adisyon / failed / sonra eklenen → false; 1 ile 12 karismaz', () async {
      await db.insert('sync_queue', {'id': 5, 'action': 'add_item', 'status': 'pending', 'payload': '{"local_ticket_id":12,"x":1}'});
      await db.insert('sync_queue', {'id': 6, 'action': 'add_item', 'status': 'failed', 'payload': '{"local_ticket_id":7}'});
      await db.insert('sync_queue', {'id': 9, 'action': 'update_item', 'status': 'pending', 'payload': '{"local_ticket_id":3}'});
      expect(await var_(12), isTrue);
      expect(await var_(1), isFalse); // 12 icin kayit, 1'i tetiklememeli
      expect(await var_(7), isFalse); // failed kilitlemez
      expect(await var_(12, once: 8), isTrue); // kapanis 8, kalem 5 -> bekle
      expect(await var_(3, once: 8), isFalse); // kalem 9 kapanistan sonra -> kilitlemez
      expect(await var_(3), isTrue);
      // Fable 6a: hakki bitmis ama 'pending' kalmis eski kayit kapanisi KILITLEMEZ
      await db.insert('sync_queue', {'id': 11, 'action': 'add_item', 'status': 'pending', 'retry_count': 3, 'payload': '{"local_ticket_id":44}'});
      expect(await var_(44), isFalse);
    });
  });

  group('denetim kucuk duzeltmeler', () {
    test('hizli satis onExit tek sefer + pop hatasi cagirana sizmaz', () {
      final t = _oku('lib/screens/tables_screen.dart');
      final g = _arasi(t, 'var cikildi = false;', 'Widget _buildSectionTabs()');
      expect(g.contains('if (cikildi) return;'), isTrue);
      expect(g.contains('if (context.mounted) Navigator.of(context).pop();'), isTrue);
    });

    test('surum denetimi surec genelinde 3 saatte bir; ilk zamanlayici iptal edilir', () {
      final t = _oku('lib/screens/tables_screen.dart');
      expect(t.contains('static DateTime? _sonSurumDenetimi;'), isTrue);
      expect(t.contains('_ilkSurumTimer?.cancel();'), isTrue);
    });

    test('kisisel dizilim prefs.reload() CAGIRMAZ (bos ayar dosyasi tum ayarlari silmesin)', () {
      final k = _oku('lib/services/kisisel_dizilim.dart');
      expect(k.contains('await prefs.reload()'), isFalse);
    });
  });
}
