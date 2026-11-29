// POS 1.7.13 — BarkodTamponu: okuyucu serisi (karakterler arasi <= 150 ms), Enter/Tab ile bitis, Enter yutma.
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/barkod_tamponu.dart';

void main() {
  BarkodTamponu yaz(String s, {int ara = 10, int bas = 1000}) {
    final t = BarkodTamponu();
    var z = bas;
    for (final c in s.split('')) {
      t.karakter(c, z);
      z += ara;
    }
    return t;
  }

  test('hizli seri + Enter -> kod, Enter yutulur', () {
    final t = yaz('2701001007507');
    final r = t.bitir(1000 + 13 * 10);
    expect(r.kod, '2701001007507');
    expect(r.yut, isTrue);
    expect(t.uzunluk, 0);
  });
  test('insan yazisi (yavas) + Enter -> kod yok, Enter yutulmaz', () {
    final t = yaz('abc', ara: 400);
    final r = t.bitir(1000 + 3 * 400 + 500);
    expect(r.kod, isNull);
    expect(r.yut, isFalse);
  });
  test('yavas yazilan karakter onceki tamponu siler', () {
    final t = BarkodTamponu();
    t.karakter('9', 0);
    t.karakter('8', 10);
    t.karakter('1', 1000); // 990 ms sonra: yeni seri
    t.karakter('2', 1010);
    t.karakter('3', 1020);
    expect(t.bitir(1030).kod, '123');
  });
  test('3 karakterden kisa seri: kod yok ama Enter yutulur (son dokunulan dugme tiklanmasin)', () {
    final t = yaz('12');
    final r = t.bitir(1030);
    expect(r.kod, isNull);
    expect(r.yut, isTrue);
  });
  test('Tab yalniz hizli ve >=3 karakterlik seriyi bitirir', () {
    expect(yaz('12345').bitir(1060, tab: true).kod, '12345');
    final kisa = yaz('12').bitir(1030, tab: true);
    expect(kisa.kod, isNull);
    expect(kisa.yut, isFalse);
    final bayat = yaz('12345').bitir(5000, tab: true);
    expect(bayat.kod, isNull);
    expect(bayat.yut, isFalse);
  });
  test('bos tamponda Enter hicbir sey yapmaz', () {
    final r = BarkodTamponu().bitir(100);
    expect(r.kod, isNull);
    expect(r.yut, isFalse);
  });
}
