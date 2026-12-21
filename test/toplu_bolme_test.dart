import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/toplu_bolme.dart';

void main() {
  final gruplar = TopluBolme.yanittanGruplar([
    {'parent_id': 10, 'parts': [{'id': 10, 'seq': 1, 'amount': 50}, {'id': 11, 'seq': 2, 'amount': 50}]},
    {'parent_id': 20, 'parts': [{'id': 20, 'seq': 1, 'amount': 30}, {'id': 21, 'seq': 2, 'amount': 30}]},
  ]);
  test('1. odeme: her urunun 1. parcasi', () {
    final r = TopluBolme.siradakiOdeme(gruplar, {10, 11, 20, 21});
    expect(r!.sira, 1);
    expect(r.ids, {10, 20});
  });
  test('1. odeme odenince 2. odeme secilir', () {
    final r = TopluBolme.siradakiOdeme(gruplar, {11, 21});
    expect(r!.sira, 2);
    expect(r.ids, {11, 21});
  });
  test('garson elle karisik odediyse kalan en kucuk sira', () {
    final r = TopluBolme.siradakiOdeme(gruplar, {11, 20});
    expect(r!.sira, 1);
    expect(r.ids, {20});
  });
  test('hepsi odendi -> null', () {
    expect(TopluBolme.siradakiOdeme(gruplar, {}), isNull);
  });
}
