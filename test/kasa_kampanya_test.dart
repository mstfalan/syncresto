// 21 Ara 2026 KASA KAMPANYASI — cevrimdisi hesap esitlik testi.
// Beklenen degerler sunucu motorundan (syncresto-api routes/pos/panel-direct/_kampanyaMotoru.js = web campaignEngine.js
// kopyasi) normalize + computeDiscount calistirilarak URETILDI (elle yazilmadi). Motor degisirse fixture yeniden uretilir.
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/kasa_kampanya.dart';

const _fixture = '{"items":[{"product_id":1,"category_id":10,"price":330,"quantity":1},{"product_id":2,"category_id":20,"price":470,"quantity":3},{"product_id":3,"category_id":10,"price":55.5,"quantity":2}],"sub":1851,"out":[{"ad":"yuzde_filtresiz","k":{"code":null,"campaign_type":"default","discount_type":"percent","discount_value":10,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[],"nth_item_discounts":null,"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":185.1},{"ad":"yuzde_tavanli","k":{"code":null,"campaign_type":"default","discount_type":"percent","discount_value":20,"min_order_amount":0,"max_discount":150,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[],"nth_item_discounts":null,"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":150},{"ad":"sabit","k":{"code":null,"campaign_type":"default","discount_type":"fixed","discount_value":75,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[],"nth_item_discounts":null,"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":75},{"ad":"kategori_filtreli","k":{"code":null,"campaign_type":"happy_hour","discount_type":"percent","discount_value":15,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[10],"nth_item_discounts":null,"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":66.15},{"ad":"urun_filtreli_sabit_fazla","k":{"code":null,"campaign_type":"default","discount_type":"amount","discount_value":5000,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[3],"applicable_categories":[],"nth_item_discounts":null,"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":1851},{"ad":"nth","k":{"code":null,"campaign_type":"nth_item_discount","discount_type":"percent","discount_value":0,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[],"nth_item_discounts":{"2":{"type":"percent","value":50},"3":{"type":"fixed","value":20}},"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":282.75},{"ad":"nth_filtreli","k":{"code":null,"campaign_type":"nth_item_discount","discount_type":"percent","discount_value":0,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[2],"applicable_categories":[],"nth_item_discounts":{"2":{"type":"percent","value":100}},"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":470},{"ad":"x_al_y_ode","k":{"code":null,"campaign_type":"buy_x_get_y","discount_type":"percent","discount_value":0,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[],"nth_item_discounts":null,"buy_quantity":2,"get_quantity":1,"is_active":true},"beklenen":525.5},{"ad":"x_al_y_ode_filtreli","k":{"code":null,"campaign_type":"buy_x_get_y","discount_type":"percent","discount_value":0,"min_order_amount":0,"max_discount":null,"max_usage":null,"usage_count":0,"max_usage_per_customer":null,"happy_hour_start":null,"happy_hour_end":null,"applicable_products":[],"applicable_categories":[10],"nth_item_discounts":null,"buy_quantity":1,"get_quantity":1,"is_active":true},"beklenen":55.5}]}';

void main() {
  final d = jsonDecode(_fixture) as Map<String, dynamic>;
  final kalemler = (d['items'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  final ara = (d['sub'] as num).toDouble();
  for (final v in (d['out'] as List).cast<Map>()) {
    test('motor esitligi: ${v['ad']}', () {
      expect(KasaKampanya.hesapla(Map<String, dynamic>.from(v['k'] as Map), kalemler, ara), closeTo((v['beklenen'] as num).toDouble(), 0.001));
    });
  }

  test('mutlu saat TR saatiyle (cihaz saat diliminden bagimsiz)', () {
    final k = {'is_active': true, 'campaign_type': 'happy_hour', 'happy_hour_start': '11:00:00', 'happy_hour_end': '14:00:00'};
    expect(KasaKampanya.uygunluk(k, 100, DateTime.utc(2026, 12, 21, 8, 30)), isNull); // TR 11:30
    expect(KasaKampanya.uygunluk(k, 100, DateTime.utc(2026, 12, 21, 11, 30)), isNotNull); // TR 14:30
    final gece = {'is_active': true, 'campaign_type': 'happy_hour', 'happy_hour_start': '22:00', 'happy_hour_end': '02:00'};
    expect(KasaKampanya.uygunluk(gece, 100, DateTime.utc(2026, 12, 21, 21, 30)), isNull); // TR 00:30
  });

  test('en az tutar, kullanim siniri, tarih', () {
    final simdi = DateTime.utc(2026, 12, 21, 9);
    expect(KasaKampanya.uygunluk({'is_active': true, 'min_order_amount': 500}, 400, simdi), isNotNull);
    expect(KasaKampanya.uygunluk({'is_active': true, 'max_usage': 3, 'usage_count': 3}, 400, simdi), isNotNull);
    expect(KasaKampanya.uygunluk({'is_active': true, 'end_date': '2026-12-20T20:59:00.000Z'}, 400, simdi), isNotNull);
    expect(KasaKampanya.uygunluk({'is_active': true, 'start_date': '2026-12-01T00:00:00.000Z'}, 400, simdi), isNull);
    expect(KasaKampanya.uygunluk({'is_active': false}, 400, simdi), isNotNull);
  });
}
