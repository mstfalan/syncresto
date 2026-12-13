import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/masa_acan_etiketi.dart';

void main() {
  test('Web POS kimligi "Web" olur, garsonla birlesir', () {
    expect(masaAcanEtiketi('Web-3f9a12', 'Ali'), 'Web - Ali');
    expect(masaAcanEtiketi('web-xx', 'Ayşe'), 'Web - Ayşe');
    expect(masaAcanEtiketi('Web-3f9a12', null), 'Web');
  });
  test('kasa adi + garson', () {
    expect(masaAcanEtiketi('Salon', 'Mehmet'), 'Salon - Mehmet');
    expect(masaAcanEtiketi(' Bahçe 2 ', ' Ali '), 'Bahçe 2 - Ali');
  });
  test('eksik alanlar', () {
    expect(masaAcanEtiketi(null, 'Ali'), 'Ali');
    expect(masaAcanEtiketi('Salon', ''), 'Salon');
    expect(masaAcanEtiketi(null, null), isNull);
    expect(masaAcanEtiketi('', '  '), isNull);
  });
}
