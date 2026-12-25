// 25 Ara 2026 — Indirimli saat ACIK ekranda biter/baslar: kart fiyati kendiliginden degisir, sepetteki kalem degismez,
// pencere acikken biterse eski fiyatla urun eklenmez.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncresto_pos/services/api_service.dart';
import 'kisisel_dizilim_ekran_test.dart' as ortak;

class _Api extends ortak.SahteApi {
  final eklenen = <double>[];
  @override
  Future<List<dynamic>> getCachedProducts() async => ApiService.testFiyatla(urunler);
  @override
  Future<List<dynamic>> getProducts() async => ApiService.testFiyatla(urunler);
  @override
  Future<List<dynamic>> urunleriYenidenFiyatla() async => ApiService.testFiyatla(urunler);
  @override
  Future<void> kampanyaFiyatlariniTazele() async {}
  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #addTicketItem) {
      eklenen.add((i.namedArguments[#unitPrice] as num).toDouble());
      return Future<Map<String, dynamic>>.value({'success': false, 'error': 'deneme'});
    }
    return super.noSuchMethod(i);
  }
}

void main() {
  final tr = (int s, int d, [int sn = 0]) => DateTime.utc(2026, 12, 25, s - 3, d, sn);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.testKampanyaBellegi({'saatli': [
      {'id': 1, 'yuzde': 20, 'bas': '11:00', 'bit': '12:00', 'urunler': [], 'kategoriler': [], 'varyant': true}
    ]});
  });
  tearDown(() { ApiService.testKampanyaBellegi(null); ApiService.saat = DateTime.now; });

  Future<void> ilerle(WidgetTester t, int sn) async {
    for (var i = 0; i < sn; i++) { await t.pump(const Duration(seconds: 1)); }
  }

  for (final hal in ['biter', 'baslar']) {
    testWidgets('ekrana dokunulmadan saat $hal: kartlar yenilenir', (t) async {
      final once = hal == 'biter' ? tr(12, 0, 55) : tr(10, 59, 55), sonra = hal == 'biter' ? tr(12, 1) : tr(11, 0);
      ApiService.saat = () => once;
      await ortak.ekraniAc(t, _Api(), onClose: () {});
      final indirimli = find.textContaining('80 TL'), asil = find.textContaining('100 TL');
      expect(indirimli.evaluate().isNotEmpty, hal == 'biter');
      ApiService.saat = () => sonra;
      await ilerle(t, 11);
      expect(find.textContaining('80 TL').evaluate().isNotEmpty, hal == 'baslar');
      expect(find.textContaining('100 TL'), findsWidgets);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('saat biter bitmez dokunus: guncel fiyatla eklenir', (t) async {
    final api = _Api();
    ApiService.saat = () => tr(11, 30);
    await ortak.ekraniAc(t, api, onClose: () {});
    ApiService.saat = () => tr(12, 1);
    await t.tap(find.text('Mercimek').last);
    await ilerle(t, 1);
    expect(api.eklenen, [100.0]);
    await t.pumpWidget(const SizedBox());
  });

  for (final bitti in [false, true]) {
    testWidgets('varyant penceresi acikken saat ${bitti ? 'biter: eklenmez' : 'surer: indirimli eklenir'}', (t) async {
      SharedPreferences.setMockInitialValues({'variant_on_tap': true});
      final api = _Api();
      api.urunler[0]['variants'] = [{'id': 5, 'name': 'Buyuk', 'price_modifier': 50}];
      api.urunler[0]['variants_required_pos'] = true;
      ApiService.saat = () => tr(11, 30);
      await ortak.ekraniAc(t, api, onClose: () {});
      await t.tap(find.text('Mercimek').last);
      await ilerle(t, 1);
      expect(find.textContaining('Buyuk ('), findsWidgets);
      if (bitti) ApiService.saat = () => tr(12, 1);
      await t.tap(find.textContaining('Buyuk (').last);
      await ilerle(t, 2);
      expect(api.eklenen, bitti ? isEmpty : [120.0]);
      if (bitti) expect(find.textContaining('yeniden seçin'), findsWidgets);
      await t.pumpWidget(const SizedBox());
    });
  }
}
