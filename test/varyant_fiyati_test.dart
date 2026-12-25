import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/widgets/varyant_fiyati.dart';

void main() {
  test('kurus gosterimi', () {
    expect(VaryantFiyati.metin(384), '384');
    expect(VaryantFiyati.metin(129.5), '129.50');
    expect(VaryantFiyati.metin(414.0000001), '414');
    expect(VaryantFiyati.metin(-40), '-40');
  });
  test('eski fiyat', () {
    final u = {'flash_aktif': true, 'flash_original_price': 480.0, 'restaurant_price': 384.0};
    expect(VaryantFiyati.eskiFiyat(u), 480);
    expect(VaryantFiyati.eskiFiyat(u, varyant: {'price_modifier': 30}, fark: 30), 510);
    expect(VaryantFiyati.eskiFiyat(u, varyant: {'asil_fark': 30}, fark: 24), 510);
    expect(VaryantFiyati.eskiFiyat({'price': 480}), null);
  });
  testWidgets('56 yuksek dar kutucuga tasmadan sigar', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SizedBox(width: 200, height: 56, child: OutlinedButton(onPressed: () {},
      child: const Row(children: [Expanded(child: Text('Orta (+30 TL)', overflow: TextOverflow.ellipsis)),
        VaryantFiyati(fiyat: 1414.5, eski: 1510, renk: Colors.grey, yazi: 16, kucukYazi: 12)])))))));
    expect(t.takeException(), null);
    expect(find.text('₺1414.50'), findsOneWidget);
    expect(find.text('₺1510'), findsOneWidget);
  });
}
