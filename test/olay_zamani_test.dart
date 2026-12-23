// 23 Ara 2026 — cevrimdisi satis SATILDIGI ana yazilir: kasa kuyruk isteklerine event_at + sent_at ekler.
// (1) saf islev, (2) sunucunun kabul ettigi bicim (_olayZamani.js _BICIM ile ayni duzenli ifade),
// (3) kaynak kilidi: acilis / kalem ekleme / kalem odeme / kapanis istekleri alanlari tasir, digerleri tasimaz.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/olay_zamani.dart';

// sunucu: routes/pos/panel-direct/_olayZamani.js
final _sunucuBicimi = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(\.\d{1,6})?Z$');

String _oku(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  group('olayZamaniAlanlari', () {
    test('kuyruk zamani (yerel, ofsetsiz) -> UTC Z; yas = gonderim - olay', () {
      final olay = DateTime(2026, 12, 22, 21, 15, 30, 123, 456); // kasanin yerel saati
      final simdi = olay.add(const Duration(hours: 13, minutes: 5));
      final a = olayZamaniAlanlari(olay.toIso8601String(), simdi: simdi);
      expect(a.keys.toSet(), {'event_at', 'sent_at'});
      expect(_sunucuBicimi.hasMatch(a['event_at'] as String), isTrue, reason: '${a['event_at']}');
      expect(_sunucuBicimi.hasMatch(a['sent_at'] as String), isTrue, reason: '${a['sent_at']}');
      final e = DateTime.parse(a['event_at'] as String), s = DateTime.parse(a['sent_at'] as String);
      expect(e.isUtc && s.isUtc, isTrue);
      expect(e.isAtSameMomentAs(olay), isTrue);
      expect(s.difference(e), const Duration(hours: 13, minutes: 5));
    });

    test('mikrosaniyesiz / milisaniyesiz zamanlar da sunucu bicimine uyar', () {
      for (final d in [DateTime(2026, 1, 2, 3, 4, 5), DateTime(2026, 1, 2, 3, 4, 5, 7), DateTime(2026, 12, 31, 23, 59, 59, 999, 999)]) {
        final a = olayZamaniAlanlari(d.toIso8601String(), simdi: d);
        expect(_sunucuBicimi.hasMatch(a['event_at'] as String), isTrue, reason: '${a['event_at']}');
        expect(_sunucuBicimi.hasMatch(a['sent_at'] as String), isTrue, reason: '${a['sent_at']}');
      }
    });

    test('kasa saati yanlis olsa da yas ayni: iki damga birlikte kayar', () {
      final olay = DateTime(2026, 12, 22, 21, 0, 0), simdi = DateTime(2026, 12, 23, 9, 30, 0);
      Duration yas(Duration kayma) {
        final a = olayZamaniAlanlari(olay.add(kayma).toIso8601String(), simdi: simdi.add(kayma));
        return DateTime.parse(a['sent_at'] as String).difference(DateTime.parse(a['event_at'] as String));
      }
      expect(yas(Duration.zero), const Duration(hours: 12, minutes: 30));
      expect(yas(const Duration(hours: 3)), yas(Duration.zero));
      expect(yas(const Duration(hours: -7)), yas(Duration.zero));
    });

    test('cozulemeyen / bos kuyruk zamani -> alan EKLENMEZ (istek eskisi gibi gider)', () {
      expect(olayZamaniAlanlari(null), isEmpty);
      expect(olayZamaniAlanlari(''), isEmpty);
      expect(olayZamaniAlanlari('dun aksam'), isEmpty);
      expect(olayZamaniAlanlari(12345), isEmpty);
    });

    test('sent_at verilmezse su an (her cagri yeniden damgalar)', () {
      final once = DateTime.now().toUtc().subtract(const Duration(seconds: 1));
      final a = olayZamaniAlanlari(DateTime.now().subtract(const Duration(hours: 2)).toIso8601String());
      final s = DateTime.parse(a['sent_at'] as String);
      expect(s.isAfter(once) && s.isBefore(DateTime.now().toUtc().add(const Duration(seconds: 1))), isTrue);
    });
  });

  group('kaynak kilidi — sync_service', () {
    final src = _oku('lib/services/sync_service.dart');

    test('olay ani kuyruk kaydinin created_at degerinden okunur', () {
      final i = src.indexOf('Future<Map<String, dynamic>> _olayZamani(int syncId)');
      expect(i, greaterThan(0));
      final govde = src.substring(i, src.indexOf('Future<bool> _syncTicket(', i));
      expect(govde, contains("db.query('sync_queue', columns: ['created_at'], where: 'id = ?', whereArgs: [syncId]"));
      expect(govde, contains("olayZamaniAlanlari(r.first['created_at'])"));
    });

    test('acilis, kalem ekleme, kalem odeme, kapanis istekleri alanlari tasir (her biri is_offline ile birlikte)', () {
      final uclar = <String, String>{
        "'/api/pos/tickets/open'": 'acilis',
        "'/api/pos/tickets/\$closeServerId/close'": 'kapanis',
        "'/api/pos/tickets/\$serverTicketId/items'": 'kalem',
        "'/api/pos/tickets/\$sid/pay-items'": 'kalem odeme',
      };
      for (final u in uclar.entries) {
        final i = src.indexOf('.post(${u.key}, data: {');
        expect(i, greaterThan(0), reason: 'istek bulunamadi: ${u.value}');
        final govde = src.substring(i, src.indexOf('});', i));
        expect(govde, contains("'is_offline': true"), reason: u.value);
        expect(govde, contains('...await _olayZamani(syncId)'), reason: u.value);
      }
      expect('...await _olayZamani(syncId)'.allMatches(src).length, 4, reason: 'yalniz dort istek (iptal/tasima/bolme/indirim DEGIL)');
    });

    test('kuyruk kaydinin created_at degeri yazildiktan sonra degistirilmez', () {
      final db = _oku('lib/services/local_db_service.dart');
      // tek ekleme noktasi
      expect("insert('sync_queue'".allMatches(db).length, 1);
      // sync_queue guncellemelerinde created_at yok
      final guncelleme = RegExp(r"update\(\s*'sync_queue',\s*\{[^}]*\}", multiLine: true).allMatches(db).map((m) => m.group(0)!).toList();
      expect(guncelleme, isNotEmpty);
      for (final g in guncelleme) {
        expect(g.contains('created_at'), isFalse, reason: g);
      }
      for (final m in RegExp(r'UPDATE sync_queue\s+SET[\s\S]*?WHERE').allMatches(db)) {
        expect(m.group(0)!.contains('created_at'), isFalse, reason: m.group(0));
      }
    });
  });
}
