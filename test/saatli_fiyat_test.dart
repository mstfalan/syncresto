import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/saatli_fiyat.dart';

import 'package:syncresto_pos/services/api_service.dart';

void main() {
  DateTime tr(int s, int d, [int gun = 25]) => DateTime.utc(2026, 12, gun, s, d).subtract(const Duration(hours: 3));
  final hh = {'id': 1, 'yuzde': 20, 'bas': '11:00', 'bit': '12:00', 'baslangic_ms': null, 'bitis_ms': null, 'urunler': [], 'kategoriler': []};
  test('saat araligi: once yok, baslangic dahil, bitis dakikasi dahil, sonra yok', () {
    expect(SaatliFiyat.gecerli([hh], tr(10, 59)), isEmpty);
    expect(SaatliFiyat.gecerli([hh], tr(11, 0)).length, 1);
    expect(SaatliFiyat.gecerli([hh], tr(12, 0)).length, 1);
    expect(SaatliFiyat.gecerli([hh], tr(12, 1)), isEmpty);
  });
  test('gece yarisini asan aralik', () {
    final g = {...hh, 'bas': '22:00', 'bit': '02:00'};
    expect(SaatliFiyat.gecerli([g], tr(23, 0)).length, 1);
    expect(SaatliFiyat.gecerli([g], tr(1, 30)).length, 1);
    expect(SaatliFiyat.gecerli([g], tr(3, 0)), isEmpty);
  });
  test('tarih araligi ve bozuk tanim', () {
    expect(SaatliFiyat.gecerli([{...hh, 'baslangic_ms': tr(11, 30).millisecondsSinceEpoch}], tr(11, 10)), isEmpty);
    expect(SaatliFiyat.gecerli([{...hh, 'bitis_ms': tr(11, 5).millisecondsSinceEpoch}], tr(11, 10)), isEmpty);
    expect(SaatliFiyat.gecerli([{...hh, 'yuzde': 0}, {...hh, 'yuzde': 100}, {...hh, 'bas': null}], tr(11, 10)), isEmpty);
    expect(SaatliFiyat.gecerli(null, tr(11, 10)), isEmpty);
  });
  test('kapsam ve en yuksek yuzde', () {
    final g = [{...hh, 'id': 1, 'yuzde': 10}, {...hh, 'id': 2, 'yuzde': 30, 'kategoriler': [33]}, {...hh, 'id': 3, 'yuzde': 50, 'urunler': [7]}];
    expect(SaatliFiyat.urunIcin(g, {'id': 5, 'category_id': 40})!['id'], 1);
    expect(SaatliFiyat.urunIcin(g, {'id': 5, 'category_id': '33'})!['id'], 2);
    expect(SaatliFiyat.urunIcin(g, {'id': 7, 'category_id': 33})!['id'], 3);
    expect(SaatliFiyat.urunIcin([g[1]], {'id': 5, 'category_id': 40}), isNull);
  });
  test('fiyat kurusa yuvarlanir', () {
    expect(SaatliFiyat.fiyat(185, hh), 148);
    expect(SaatliFiyat.fiyat(99.99, {'yuzde': 15}), 84.99);
  });
  final vs = [{'name': 'Orta', 'price_modifier': 30}, {'name': 'Kucuk', 'price_modifier': 0}, {'name': 'Dev', 'price_modifier': 99, 'restaurant_modifier': '50.00'}];
  double fark(Map p, int i) { final v = (p['variants'] as List)[i] as Map; return double.parse('${v['restaurant_modifier'] ?? v['price_modifier']}'); }
  test('varyant farki yalniz secenek aciksa iner', () {
    final u = {'id': 7, 'price': 480, 'restaurant_price': null, 'variants': vs};
    final k = SaatliFiyat.uygula(u, 384, 20);
    expect([k['restaurant_price'], fark(k, 0)], [384, 30]);
    final v = SaatliFiyat.uygula(u, 384, 20, varyant: true);
    expect([v['restaurant_price'], fark(v, 0), fark(v, 1), fark(v, 2)], [384, 24, 0, 40]);
    expect((v['variants'] as List)[0]['asil_fark'], 30);
    expect(vs[0].containsKey('asil_fark'), false); // asil liste bozulmaz
    final a = SaatliFiyat.asil(v);
    expect([SaatliFiyat.baz(a), fark(a, 0), a['flash_aktif']], [480, 30, null]);
  });
  test('kalem fiyat kilidi: baz ve varyant farki kalemin kuraliyla', () {
    final u = {'id': 7, 'category_id': 33, 'price': 185, 'variants': vs};
    final t = [{...hh, 'varyant': true}, {...hh, 'yuzde': 50, 'urunler': [99]}];
    final f = [{'product_id': 7, 'flash_price': 129.5, 'discount_percent': 30}, {'product_id': 8, 'flash_price': 1}];
    List k(Map p, double b, [dynamic tt, dynamic ff]) { final r = SaatliFiyat.kalemUrunu(p, b, tt, ff); return [SaatliFiyat.baz(r), fark(r, 0)]; }
    expect(k(u, 148, t, f), [148, 24]); // saat bitti, kalem indirimli kalir
    expect(k(SaatliFiyat.uygula(u, 148, 20, varyant: true, saatli: true), 185, t, f), [185, 30]); // saat basladi, onceki kalem indirim almaz
    expect(k(u, 129.5, t, f), [129.5, 30]); // flash, secenek kapali
    expect(k(u, 170, t, f), [185, 30]); // elle fiyat: simdiki hal
    expect(k(u, 92.5, t, f), [185, 30]); // baska urunun kampanyasi
    expect(k(u, 170), [185, 30]);
  });
  test('ayni yuzdede varyanti da indiren tanim', () {
    expect(SaatliFiyat.urunIcin([{...hh, 'id': 1}, {...hh, 'id': 2, 'varyant': true}, {...hh, 'id': 3}], {'id': 5})!['id'], 2);
  });
  test('eksi varyantli urunde kalem kurali degismez', () {
    ApiService.kampanyaBelleginiSifirla();
    expect(SaatliFiyat.baz(ApiService.kalemUrunu({'id': 1, 'price': '200', 'variants': [{'price_modifier': -40}]}, 160)), 200);
  });
  test('tartili urun hem flash hem indirimli saatte: flash yok sayilir, kg fiyati indirimli saatten', () {
    final u = {'id': 9, 'price': 100, 'restaurant_price': 100, 'is_weighable': true};
    final flash = {9: <String, dynamic>{'flash_price': 50, 'discount_percent': 50}};
    final r = ApiService.fiyatla([u], flash, [hh]).first as Map;
    expect(double.parse('${r['restaurant_price']}'), 80);
    expect(double.parse('${(ApiService.fiyatla([u], flash, const []).first as Map)['restaurant_price']}'), 100);
    final n = ApiService.fiyatla([{...u, 'is_weighable': false}], flash, [hh]).first as Map;
    expect(double.parse('${n['restaurant_price']}'), 50);
  });
}
