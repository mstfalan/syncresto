// POS 1.7.13 — "Yalniz urun adinda ara" + Turkce harf duyarsizligi
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/urun_arama.dart';

void main() {
  final u = {'name': 'ISLAK Hamburger', 'description': 'İçinde turşu, soğan var'};
  test('Turkce I/ı/İ/i duyarsiz', () {
    for (final q in ['ıslak', 'ISLAK', 'islak', 'İSLAK', 'Islak']) {
      expect(UrunArama.eslesir(u, q, yalnizAd: true), isTrue, reason: q);
    }
    expect(UrunArama.eslesir({'name': 'İskender'}, 'iskender', yalnizAd: true), isTrue);
    expect(UrunArama.eslesir({'name': 'İskender'}, 'ISKENDER', yalnizAd: true), isTrue);
    expect(UrunArama.eslesir({'name': 'Çiğ Köfte'}, 'ÇİĞ', yalnizAd: true), isTrue);
    expect(UrunArama.eslesir({'name': 'Şiş'}, 'şIŞ', yalnizAd: true), isTrue);
  });
  test('yalnizAd acikken aciklama aranmaz, kapaliyken aranir', () {
    expect(UrunArama.eslesir(u, 'turşu', yalnizAd: true), isFalse);
    expect(UrunArama.eslesir(u, 'turşu', yalnizAd: false), isTrue);
    expect(UrunArama.eslesir(u, 'İÇİNDE', yalnizAd: false), isTrue);
    expect(UrunArama.eslesir(u, 'pizza', yalnizAd: false), isFalse);
  });
  test('bos sorgu ve eksik alanlar', () {
    expect(UrunArama.eslesir(u, '  ', yalnizAd: true), isTrue);
    expect(UrunArama.eslesir({'name': null}, 'a', yalnizAd: false), isFalse);
    expect(UrunArama.eslesir({}, 'a', yalnizAd: true), isFalse);
  });
}
