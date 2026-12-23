// 23 Ara 2026 — ODENMIS KALEM IPTAL KILIDI testleri.
//
// 1) OdenmisIptalKurali: canli kodun kendisi (kopya degil) — kasa penceresi, ApiService (cevrimdisi yol) ve
//    sync_service ayni fonksiyonlari cagirir.
// 2) iptaliGeriAl: repo deseni (bkz. ikram_offline_db_test.dart) — LocalDbService path_provider istedigi icin
//    SORGULARI birebir kopyalanip gercek sqlite (ffi) uzerinde dogrulanir.

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncresto_pos/services/odenmis_iptal_kurali.dart';

Map<String, dynamic> kalem(double fiyat, {int adet = 1, String? odeme, String durum = 'active', double? pay, dynamic fiyatHam}) => {
      'unit_price': fiyatHam ?? fiyat,
      'quantity': adet,
      'payment_status': odeme,
      'status': durum,
      if (pay != null) 'paid_discount': pay,
    };

/// local_db_service.dart iptaliGeriAl ile AYNI sorgular.
Future<bool> iptaliGeriAl(Database db, int localTicketId) async {
  final t = await db.query('local_tickets',
      columns: ['table_id', 'status'], where: 'local_id = ?', whereArgs: [localTicketId], limit: 1);
  if (t.isEmpty || t.first['status'] != 'voided') return false;
  final tableId = t.first['table_id'];
  if (tableId != null) {
    final baska = await db.query('local_tickets',
        columns: ['local_id'],
        where: "table_id = ? AND status = 'open' AND local_id != ?",
        whereArgs: [tableId, localTicketId], limit: 1);
    if (baska.isNotEmpty) return false;
  }
  final n = await db.update('local_tickets', {'status': 'open', 'closed_at': null},
      where: "local_id = ? AND status = 'voided'", whereArgs: [localTicketId]);
  if (n == 0) return false;
  if (tableId != null) {
    await db.update('cached_tables', {'status': 'occupied'}, where: 'id = ?', whereArgs: [tableId]);
  }
  return true;
}

void main() {
  group('OdenmisIptalKurali — adisyon', () {
    test('330 TL nakit alinmis adisyon: engel var, metin tutari ve yapilacagi soyler', () {
      final kalemler = [kalem(330, odeme: 'paid'), kalem(50, adet: 2)];
      expect(OdenmisIptalKurali.odenmisKalemVar(kalemler), isTrue);
      expect(OdenmisIptalKurali.odenenTutar(kalemler), 330);
      final m = OdenmisIptalKurali.adisyonEngeli(kalemler)!;
      expect(m, contains('Bu adisyondan 330,00 TL ödeme alınmış'));
      expect(m, contains('iptal edilemez'));
      expect(m, contains('kapatın'));
      expect(m, contains('yönetici'));
    });

    test('odeme yoksa engel yok (bos / null liste dahil)', () {
      expect(OdenmisIptalKurali.adisyonEngeli([kalem(330), kalem(50, odeme: 'unpaid')]), isNull);
      expect(OdenmisIptalKurali.adisyonEngeli(const []), isNull);
      expect(OdenmisIptalKurali.adisyonEngeli(null), isNull);
    });

    test('odenmis ama IPTAL edilmis kalem (gecmis kayit) engel sayilmaz — sunucu ile ayni', () {
      expect(OdenmisIptalKurali.adisyonEngeli([kalem(330, odeme: 'paid', durum: 'cancelled'), kalem(50)]), isNull);
    });

    test('tutar: adet x fiyat - indirim payi; birden cok odenmis kalem toplanir', () {
      final kalemler = [
        kalem(330, odeme: 'paid', pay: 30), // 300
        kalem(50, adet: 3, odeme: 'paid'), // 150
        kalem(40), // odenmemis
      ];
      expect(OdenmisIptalKurali.odenenTutar(kalemler), 450);
      expect(OdenmisIptalKurali.adisyonEngeli(kalemler), contains('450,00 TL'));
    });

    test('yerel sqlite / sunucu bicimleri: metin fiyat, price alani, eksik adet, kurus', () {
      expect(OdenmisIptalKurali.odenenTutar([kalem(0, odeme: 'paid', fiyatHam: '330.50')]), 330.5);
      expect(OdenmisIptalKurali.odenenTutar([{'price': 120, 'payment_status': 'paid'}]), 120);
      expect(OdenmisIptalKurali.tl(330.5), '330,50');
      expect(OdenmisIptalKurali.tl(0.1 + 0.2), '0,30');
      expect(OdenmisIptalKurali.odenenTutar([kalem(10, odeme: 'paid', pay: 25)]), 0); // pay tutari asamaz
      expect(OdenmisIptalKurali.odenmisMi('bozuk'), isFalse);
    });
  });

  group('OdenmisIptalKurali — kalem', () {
    test('odenmis kalem iptal edilemez, odenmemis edilir', () {
      expect(OdenmisIptalKurali.kalemEngeli(kalem(330, odeme: 'paid')), contains('330,00 TL'));
      expect(OdenmisIptalKurali.kalemEngeli(kalem(330)), isNull);
      expect(OdenmisIptalKurali.kalemEngeli(kalem(330, odeme: 'paid', durum: 'cancelled')), isNull);
    });
  });

  group('OdenmisIptalKurali — sunucu yaniti', () {
    test('cevrimdisi tekrar yaniti (200 + success:false + kilit) ret sayilir', () {
      expect(OdenmisIptalKurali.sunucuReddiMi({'success': false, 'reddedildi': true, 'kilit': 'odenmis_kalem', 'error': 'x'}), isTrue);
    });
    test('basari / baska ret / bozuk govde ret sayilmaz', () {
      expect(OdenmisIptalKurali.sunucuReddiMi({'success': true, 'ticket': {'status': 'voided'}}), isFalse);
      expect(OdenmisIptalKurali.sunucuReddiMi({'success': true, 'already_voided': true}), isFalse);
      expect(OdenmisIptalKurali.sunucuReddiMi({'success': false, 'kilit': 'split_paid'}), isFalse);
      expect(OdenmisIptalKurali.sunucuReddiMi({'error': 'Kapanmis adisyon kasadan iptal edilemez.'}), isFalse);
      expect(OdenmisIptalKurali.sunucuReddiMi(null), isFalse);
      expect(OdenmisIptalKurali.sunucuReddiMi('metin'), isFalse);
    });
  });

  group('kismiIptalIdleri (sunucu adisyonu acik birakip odenmemisleri iptal etti)', () {
    test('kismi_iptal yaniti: id listesi (sayi ya da metin)', () {
      expect(OdenmisIptalKurali.kismiIptalIdleri({'success': false, 'reddedildi': true, 'kismi_iptal': true, 'kilit': 'odenmis_kalem', 'cancelled_item_ids': [5001, '5002', 5003.0]}), [5001, 5002, 5003]);
    });
    test('eski sunucu / duz ret / bozuk govde: bos liste', () {
      expect(OdenmisIptalKurali.kismiIptalIdleri({'success': false, 'reddedildi': true, 'kilit': 'odenmis_kalem'}), isEmpty);
      expect(OdenmisIptalKurali.kismiIptalIdleri({'kismi_iptal': true}), isEmpty);
      expect(OdenmisIptalKurali.kismiIptalIdleri({'cancelled_item_ids': [1]}), isEmpty); // bolunmus grup iptali yaniti degil
      expect(OdenmisIptalKurali.kismiIptalIdleri({'kismi_iptal': true, 'cancelled_item_ids': 'x'}), isEmpty);
      expect(OdenmisIptalKurali.kismiIptalIdleri(null), isEmpty);
    });
    test('kismi iptal yaniti hala RET sayilir (adisyon iptal edilmedi)', () {
      expect(OdenmisIptalKurali.sunucuReddiMi({'success': false, 'reddedildi': true, 'kismi_iptal': true, 'kilit': 'odenmis_kalem', 'cancelled_item_ids': [1]}), isTrue);
    });
  });

  group('iptaliGeriAl (sunucu cevrimdisi iptali reddedince yerel adisyon yeniden acilir)', () {
    late Database db;
    setUpAll(() => sqfliteFfiInit());
    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await db.execute("CREATE TABLE local_tickets (local_id INTEGER PRIMARY KEY AUTOINCREMENT, server_id INTEGER, table_id INTEGER, status TEXT DEFAULT 'open', closed_at TEXT)");
      await db.execute("CREATE TABLE cached_tables (id INTEGER PRIMARY KEY, status TEXT, current_ticket_id INTEGER, current_total REAL)");
      await db.insert('cached_tables', {'id': 7, 'status': 'empty'});
    });
    tearDown(() => db.close());

    test('iptal edilmis adisyon yeniden acik, masa dolu', () async {
      final id = await db.insert('local_tickets', {'server_id': 900, 'table_id': 7, 'status': 'voided', 'closed_at': '2026-12-23T10:00:00'});
      expect(await iptaliGeriAl(db, id), isTrue);
      final t = (await db.query('local_tickets', where: 'local_id = ?', whereArgs: [id])).first;
      expect(t['status'], 'open');
      expect(t['closed_at'], isNull);
      expect((await db.query('cached_tables')).first['status'], 'occupied');
    });

    test('ayni masada bu arada yeni adisyon acildiysa dokunulmaz (iki acik adisyon olusmaz)', () async {
      final eski = await db.insert('local_tickets', {'server_id': 900, 'table_id': 7, 'status': 'voided'});
      await db.insert('local_tickets', {'table_id': 7, 'status': 'open'});
      expect(await iptaliGeriAl(db, eski), isFalse);
      expect((await db.query('local_tickets', where: 'local_id = ?', whereArgs: [eski])).first['status'], 'voided');
    });

    test('kapali / acik / olmayan adisyona dokunulmaz', () async {
      final kapali = await db.insert('local_tickets', {'table_id': 7, 'status': 'closed'});
      expect(await iptaliGeriAl(db, kapali), isFalse);
      expect((await db.query('local_tickets', where: 'local_id = ?', whereArgs: [kapali])).first['status'], 'closed');
      expect(await iptaliGeriAl(db, 9999), isFalse);
      expect((await db.query('cached_tables')).first['status'], 'empty');
    });
  });
}
