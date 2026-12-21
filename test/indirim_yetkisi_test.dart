import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/indirim_yetkisi.dart';

void main() {
  group('IndirimYetkisi', () {
    test('yetki verisi Map degilse hicbiri yok', () {
      expect(IndirimYetkisi.herhangi(null), isFalse);
      expect(IndirimYetkisi.herhangi(<dynamic>[]), isFalse);
      expect(IndirimYetkisi.izinVar('x', IndirimYetkisi.elle), isFalse);
    });
    test('ayri anahtar yoksa eski apply_discount gecerli', () {
      final p = {'apply_discount': true};
      for (final t in IndirimYetkisi.anahtarlar.keys) {
        expect(IndirimYetkisi.izinVar(p, t), isTrue, reason: t);
      }
      expect(IndirimYetkisi.herhangi({'apply_discount': false}), isFalse);
      expect(IndirimYetkisi.herhangi(<String, dynamic>{}), isFalse);
    });
    test('ayri anahtar kayitliysa apply_discount yok sayilir', () {
      final p = {'apply_discount': true, 'discount_manual': false, 'discount_coupon': false, 'discount_campaign': false, 'discount_agreement': true};
      expect(IndirimYetkisi.izinVar(p, IndirimYetkisi.elle), isFalse);
      expect(IndirimYetkisi.izinVar(p, IndirimYetkisi.kupon), isFalse);
      expect(IndirimYetkisi.izinVar(p, IndirimYetkisi.kampanya), isFalse);
      expect(IndirimYetkisi.izinVar(p, IndirimYetkisi.kurum), isTrue);
      expect(IndirimYetkisi.herhangi(p), isTrue);
      final q = {'apply_discount': false, 'discount_manual': true};
      expect(IndirimYetkisi.izinVar(q, IndirimYetkisi.elle), isTrue);
      expect(IndirimYetkisi.izinVar(q, IndirimYetkisi.kurum), isFalse);
    });
    test('bool olmayan deger kayitli sayilmaz (eski kurala duser)', () {
      expect(IndirimYetkisi.izinVar({'apply_discount': true, 'discount_manual': 'false'}, IndirimYetkisi.elle), isTrue);
      expect(IndirimYetkisi.izinVar({'discount_manual': 1}, IndirimYetkisi.elle), isFalse);
    });
  });
}
