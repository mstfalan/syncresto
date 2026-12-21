// 21 Ara 2026 — CEVRIMDISI BOLME + PARCALI ODEME: saf kurallar (canli kodun kendisi).
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/kalem_bolme.dart';
import 'package:syncresto_pos/services/parcali_indirim.dart';
import 'package:syncresto_pos/services/toplu_bolme.dart';

Map<String, dynamic> _ana({int? serverId, double fiyat = 100, int localId = 7}) => {
      'local_id': localId,
      'server_id': serverId,
      'local_ticket_id': 3,
      'product_id': 11,
      'product_name': 'Köfte',
      'quantity': 1,
      'unit_price': fiyat,
      'custom_price': null,
      'status': 'pending',
      'printed': 1,
      'payment_status': null,
    };

void main() {
  group('yerelParcalar', () {
    test('esit 3: kurus artigi SON parcaya (sunucuyla ayni)', () {
      final p = KalemBolme.yerelParcalar(_ana(), 7, 'equal', parca: 3);
      expect(p.anaGuncelleme['unit_price'], 33.33);
      expect(p.anaGuncelleme['split_seq'], 1);
      expect(p.anaGuncelleme['split_parts'], 3);
      expect(p.kopyalar.map((k) => k['unit_price']), [33.33, 33.34]);
      expect(p.kopyalar.map((k) => k['split_seq']), [2, 3]);
      for (final k in p.kopyalar) {
        expect(k.containsKey('local_id'), isFalse);
        expect(k['server_id'], isNull);
        expect(k['synced'], 0);
        expect(k['printed'], 1); // mutfaga yeniden gitmez
      }
    });

    test('grup anahtari: sunucudaki ana -> server_id, sunucuda olmayan -> -local_id', () {
      expect(KalemBolme.yerelParcalar(_ana(serverId: 900), 7, 'equal', parca: 2).kopyalar.first['split_parent_id'], 900);
      expect(KalemBolme.yerelParcalar(_ana(), 7, 'equal', parca: 2).kopyalar.first['split_parent_id'], -7);
    });

    test('tutarlarla bol: toplam tutmazsa hata, tutarsa aynen', () {
      final p = KalemBolme.yerelParcalar(_ana(), 7, 'amounts', tutarlar: [60, 40]);
      expect(p.anaGuncelleme['unit_price'], 60.0);
      expect(p.kopyalar.single['unit_price'], 40.0);
      expect(() => KalemBolme.yerelParcalar(_ana(), 7, 'amounts', tutarlar: [60, 30]), throwsStateError);
    });

    test('ozel fiyatli kalem: taban unit_price (sunucuyla ayni), custom_price de parcaya iner', () {
      final a = _ana(fiyat: 50)..['custom_price'] = 50.0;
      final p = KalemBolme.yerelParcalar(a, 7, 'equal', parca: 2);
      expect(p.anaGuncelleme['custom_price'], 25.0);
      expect(p.kopyalar.single['custom_price'], 25.0);
    });

    test('bolunemez: odenmis / adet 2 / zaten bolunmus / 11 parca', () {
      expect(() => KalemBolme.yerelParcalar(_ana()..['payment_status'] = 'paid', 7, 'equal', parca: 2), throwsStateError);
      expect(() => KalemBolme.yerelParcalar(_ana()..['quantity'] = 2, 7, 'equal', parca: 2), throwsStateError);
      expect(() => KalemBolme.yerelParcalar(_ana()..['split_parts'] = 2, 7, 'equal', parca: 2), throwsStateError);
      expect(() => KalemBolme.yerelParcalar(_ana(), 7, 'equal', parca: 11), throwsStateError);
    });
  });

  test('yerel gorunumde grup: -local_id anahtariyla ana + parcalar ayni grup', () {
    final ana = {..._ana(), 'id': 7, 'split_seq': 1, 'split_parts': 2};
    final parca = {..._ana(localId: 8), 'id': 8, 'split_parent_id': -7, 'split_seq': 2, 'split_parts': 2};
    final digerAna = {..._ana(serverId: 7, localId: 9), 'id': 9}; // sunucu id 7: -7 ile CAKISMAZ
    final g = KalemBolme.grupKalemleri(parca, [ana, parca, digerAna]);
    expect(g.map((x) => x['id']).toSet(), {7, 8});
  });

  test('toplu bolme sirasi yerel id gruplariyla da calisir', () {
    final gruplar = [
      {1: 7, 2: 20, 3: 21},
      {1: 8, 2: 22, 3: 23},
    ];
    var r = TopluBolme.siradakiOdeme(gruplar, {7, 8, 20, 21, 22, 23});
    expect(r!.sira, 1);
    expect(r.ids, {7, 8});
    r = TopluBolme.siradakiOdeme(gruplar, {20, 21, 22, 23});
    expect(r!.sira, 2);
    expect(r.ids, {20, 22});
  });

  test('cevrimdisi payler: toplu bolmenin her odemesi esit pay, son odeme kalani tamamlar', () {
    // 2 urun x 100 TL, %10 indirim (20 TL), 2'ye bolunmus: 4 parca x 50
    final kalemler = [for (final id in [1, 2, 3, 4]) (id: id, deger: 50.0)];
    final ilk = ParcaliIndirim.hesapla(20, 0, kalemler, {1, 3});
    expect(ilk.pay, 10);
    final son = ParcaliIndirim.hesapla(20, ilk.pay, kalemler.where((k) => k.id == 2 || k.id == 4).toList(), {2, 4});
    expect(son.pay, 10);
    expect(ilk.pay + son.pay, 20);
  });
}
