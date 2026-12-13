import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncresto_pos/services/kisisel_dizilim.dart';

String k(String s) => s;

void main() {
  group('uygula', () {
    test('sira yoksa liste aynen', () {
      expect(KisiselDizilim.uygula(['a', 'b', 'c'], null, k), ['a', 'b', 'c']);
      expect(KisiselDizilim.uygula(['a', 'b', 'c'], [], k), ['a', 'b', 'c']);
    });
    test('kayitli siraya gore dizer', () {
      expect(KisiselDizilim.uygula(['a', 'b', 'c'], ['c', 'a', 'b'], k), ['c', 'a', 'b']);
    });
    test('yeni oge sona, varsayilan sirasiyla', () {
      expect(KisiselDizilim.uygula(['a', 'x', 'b', 'y', 'c'], ['c', 'b', 'a'], k), ['c', 'b', 'a', 'x', 'y']);
    });
    test('silinmis oge yok sayilir', () {
      expect(KisiselDizilim.uygula(['a', 'c'], ['c', 'silindi', 'a'], k), ['c', 'a']);
    });
    test('yinelenen anahtar kaybolmaz ve cogalmaz', () {
      final r = KisiselDizilim.uygula(['a', 'b', 'a'], ['b', 'a'], k);
      expect(r, ['b', 'a', 'a']);
      expect(r.length, 3);
    });
    test('kayitta yinelenen anahtar ilk konumu kullanir', () {
      expect(KisiselDizilim.uygula(['a', 'b', 'c'], ['b', 'a', 'b'], k), ['b', 'a', 'c']);
    });
    test('girdi listesi degistirilmez', () {
      final g = ['a', 'b'];
      KisiselDizilim.uygula(g, ['b', 'a'], k);
      expect(g, ['a', 'b']);
    });
  });

  group('tasi', () {
    test('ileri ve geri tasima', () {
      expect(KisiselDizilim.tasi(['a', 'b', 'c', 'd'], 'a', 'c'), ['b', 'c', 'a', 'd']);
      expect(KisiselDizilim.tasi(['a', 'b', 'c', 'd'], 'd', 'b'), ['a', 'd', 'b', 'c']);
    });
    test('ayni oge ya da bilinmeyen: degismez', () {
      expect(KisiselDizilim.tasi(['a', 'b'], 'a', 'a'), ['a', 'b']);
      expect(KisiselDizilim.tasi(['a', 'b'], 'z', 'a'), ['a', 'b']);
      expect(KisiselDizilim.tasi(['a', 'b'], 'a', 'z'), ['a', 'b']);
    });
  });

  group('coz', () {
    test('bozuk ya da bos kayit bos harita', () {
      expect(KisiselDizilim.coz(null), isEmpty);
      expect(KisiselDizilim.coz('bozuk{'), isEmpty);
      expect(KisiselDizilim.coz('[1,2]'), isEmpty);
    });
    test('gecerli kayit', () {
      final m = KisiselDizilim.coz('{"kategoriler":["3",5],"x":"liste-degil"}');
      expect(m['kategoriler'], ['3', '5']);
      expect(m.containsKey('x'), isFalse);
    });
  });

  group('birlestirTasi (gorunmeyen ogenin kayitli yeri korunur)', () {
    test('kayit yokken gorunen sira taban olur', () {
      expect(KisiselDizilim.birlestirTasi(null, ['a', 'b', 'c'], 'c', 'a'), ['c', 'a', 'b']);
    });
    test('gizli oge (cevrimdisi Ikram, yetkisiz dugme) kayittan silinmez', () {
      // kayit: indirim, ikram, zayi, parcali ; cevrimdisi -> ikram+zayi gorunmuyor
      final yeni = KisiselDizilim.birlestirTasi(['indirim', 'ikram', 'zayi', 'parcali'], ['indirim', 'parcali'], 'parcali', 'indirim');
      expect(yeni, ['parcali', 'indirim', 'ikram', 'zayi']);
      // tekrar cevrimici: dort dugme de kayitli sirayla gorunur
      expect(KisiselDizilim.uygula(['indirim', 'parcali', 'ikram', 'zayi'], yeni, k), ['parcali', 'indirim', 'ikram', 'zayi']);
    });
    test('gizli oge aradayken gorunenler birbirinin yanina gelir', () {
      final yeni = KisiselDizilim.birlestirTasi(['a', 'gizli', 'b'], ['a', 'b'], 'a', 'b');
      expect(KisiselDizilim.uygula(['a', 'b'], yeni, k), ['b', 'a']);
      expect(yeni.contains('gizli'), isTrue);
    });
    test('kayitta olmayan yeni gorunen oge sona eklenip tasinabilir', () {
      final yeni = KisiselDizilim.birlestirTasi(['b', 'a'], ['b', 'a', 'yeni'], 'yeni', 'b');
      expect(yeni, ['yeni', 'b', 'a']);
    });
    test('ekranda gorunen sira ile kaydedilen sira tutarli', () {
      final kayitli = ['c', 'silinmis', 'a'];
      final ogeler = ['a', 'b', 'c', 'd'];
      final gorunen = KisiselDizilim.uygula(ogeler, kayitli, k); // c a b d
      final yeni = KisiselDizilim.birlestirTasi(kayitli, gorunen, 'd', 'a');
      expect(KisiselDizilim.uygula(ogeler, yeni, k), ['c', 'd', 'a', 'b']);
    });
    test('yinelenen anahtar tabanda teklesir; kendine birakma degistirmez', () {
      expect(KisiselDizilim.birlestirTasi(['a', 'a', 'b'], ['a', 'b'], 'b', 'b'), ['a', 'b']);
    });
    test('bilinmeyen suruklenen/hedef: cokme yok, sira korunur', () {
      expect(KisiselDizilim.birlestirTasi(['a', 'b'], ['a', 'b'], 'yok', 'a'), ['a', 'b']);
      expect(KisiselDizilim.birlestirTasi(null, [], 'x', 'y'), isEmpty);
    });
  });

  group('coz: bozuk bicimler', () {
    test('liste icinde null / ic ice yapi metne cevrilir, cokme yok', () {
      final m = KisiselDizilim.coz('{"kategoriler":[null,{"a":1},7],"dugmeler_odeme":[]}');
      expect(m['kategoriler']!.length, 3);
      expect(m['kategoriler']!.last, '7');
      expect(m['dugmeler_odeme'], isEmpty);
      // bozuk icerikli sira uygulansa da ogeler kaybolmaz
      expect(KisiselDizilim.uygula(['7', '8'], m['kategoriler'], k), ['7', '8']);
    });
    test('bos metin, sayi, null json', () {
      expect(KisiselDizilim.coz(''), isEmpty);
      expect(KisiselDizilim.coz('42'), isEmpty);
      expect(KisiselDizilim.coz('null'), isEmpty);
    });
  });

  group('saklama (SharedPreferences, yalniz bu cihaz)', () {
    test('kaydet -> yukle ayni dizilim; sifirla temizler', () async {
      SharedPreferences.setMockInitialValues({});
      await KisiselDizilim.kaydet({
        KisiselDizilim.kategoriler: ['3', '1'],
        KisiselDizilim.urunler(3): ['9', '8'],
        KisiselDizilim.dugmeler('odeme'): ['kart_kapat', 'pm_yemek_karti', 'nakit_kapat'],
      });
      final d = await KisiselDizilim.yukle();
      expect(d[KisiselDizilim.kategoriler], ['3', '1']);
      expect(d['urunler_3'], ['9', '8']);
      expect(d['dugmeler_odeme'], ['kart_kapat', 'pm_yemek_karti', 'nakit_kapat']);
      await KisiselDizilim.sifirla();
      expect(await KisiselDizilim.yukle(), isEmpty);
    });
    test('bozuk kayit: bos dizilim, sonraki kaydet uzerine yazar', () async {
      SharedPreferences.setMockInitialValues({'kisisel_dizilim_v1': '{bozuk'});
      expect(await KisiselDizilim.yukle(), isEmpty);
      await KisiselDizilim.kaydet({'kategoriler': ['2']});
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('kisisel_dizilim_v1')!), {'kategoriler': ['2']});
    });
    test('yanlis tipte kayit (metin yerine sayi): cokme yok', () async {
      SharedPreferences.setMockInitialValues({'kisisel_dizilim_v1': 5});
      expect(await KisiselDizilim.yukle(), isEmpty);
    });
  });

  group('yerlestir / dugmeTasi (gruplar arasi)', () {
    const gruplar = ['urun', 'adisyon', 'odeme', 'iptal'];
    Map<String, List<String>> vars() => {
          'urun': ['not', 'varyant', 'mutfak'],
          'adisyon': ['indirim', 'ikram'],
          'odeme': ['nakit', 'kart'],
          'iptal': ['adisyon_iptal'],
        };
    test('kayit yokken varsayilan gruplar ve sira', () {
      expect(KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: vars(), dizilim: {}), vars());
    });
    test('baska gruba tasima: hedef dugmenin onune; eski gruptan cikar', () {
      final d = KisiselDizilim.dugmeTasi({}, gruplar: gruplar, suruklenen: 'not', hedefGrup: 'odeme', hedefDugme: 'kart', hedefGorunen: ['nakit', 'kart']);
      final y = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: vars(), dizilim: d);
      expect(y['odeme'], ['nakit', 'not', 'kart']);
      expect(y['urun'], ['varyant', 'mutfak']);
    });
    test('grubun sonuna birakma (hedef dugme yok) ve bos gruba birakma', () {
      var d = KisiselDizilim.dugmeTasi({}, gruplar: gruplar, suruklenen: 'adisyon_iptal', hedefGrup: 'urun', hedefGorunen: ['not', 'varyant', 'mutfak']);
      var y = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: vars(), dizilim: d);
      expect(y['urun'], ['not', 'varyant', 'mutfak', 'adisyon_iptal']);
      expect(y['iptal'], isEmpty);
      // bos kalan gruba geri birak
      d = KisiselDizilim.dugmeTasi(d, gruplar: gruplar, suruklenen: 'nakit', hedefGrup: 'iptal', hedefGorunen: const []);
      y = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: vars(), dizilim: d);
      expect(y['iptal'], ['nakit']);
      expect(y['odeme'], ['kart']);
    });
    test('ayni grupta tasima eski kuralla (tasi) ayni', () {
      final d = KisiselDizilim.dugmeTasi({}, gruplar: gruplar, suruklenen: 'not', hedefGrup: 'urun', hedefDugme: 'mutfak', hedefGorunen: ['not', 'varyant', 'mutfak']);
      expect(d['dugmeler_urun'], ['varyant', 'mutfak', 'not']);
    });
    test('gizli dugme (cevrimdisi ikram) baska gruba tasinmissa yeri ve sirasi korunur', () {
      // ikram odeme grubuna, nakitin onune tasindi
      var d = KisiselDizilim.dugmeTasi({}, gruplar: gruplar, suruklenen: 'ikram', hedefGrup: 'odeme', hedefDugme: 'nakit', hedefGorunen: ['nakit', 'kart']);
      // cevrimdisi: ikram gorunmuyor; bu sirada odeme icinde baska tasima yapiliyor
      final cevrimdisi = vars()..['adisyon'] = ['indirim'];
      final y0 = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: cevrimdisi, dizilim: d);
      expect(y0['odeme'], ['nakit', 'kart']);
      d = KisiselDizilim.dugmeTasi(d, gruplar: gruplar, suruklenen: 'kart', hedefGrup: 'odeme', hedefDugme: 'nakit', hedefGorunen: y0['odeme']!);
      // tekrar cevrimici: ikram hala odeme grubunda ve en basta
      final y = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: vars(), dizilim: d);
      expect(y['odeme'], ['ikram', 'kart', 'nakit']);
      expect(y['adisyon'], ['indirim']);
    });
    test('yeni (kayitsiz) dugme varsayilan grubunda sonda; bilinmeyen grup kaydi yok sayilir', () {
      final d = {
        'dugmeler_urun': ['mutfak', 'not'],
        'dugmeler_eskigrup': ['nakit'],
      };
      final v = vars()..['urun'] = ['not', 'varyant', 'mutfak', 'yeni_dugme'];
      final y = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: v, dizilim: d);
      expect(y['urun'], ['mutfak', 'not', 'varyant', 'yeni_dugme']);
      expect(y['odeme'], ['nakit', 'kart']);
    });
    test('iki grup listesinde yazili dugme (bozuk kayit): tek yerde gorunur, kaybolmaz', () {
      final d = {
        'dugmeler_urun': ['nakit'],
        'dugmeler_iptal': ['nakit'],
      };
      final y = KisiselDizilim.yerlestir(gruplar: gruplar, varsayilan: vars(), dizilim: d);
      expect(y.values.expand((l) => l).where((x) => x == 'nakit').length, 1);
      expect(y['urun']!.contains('nakit'), isTrue);
      expect(y.values.expand((l) => l).length, 8);
    });
    test('dugmeTasi girdiyi degistirmez; bilinmeyen hedef grup: degisiklik yok', () {
      final d = {'dugmeler_urun': ['not', 'varyant']};
      final y = KisiselDizilim.dugmeTasi(d, gruplar: gruplar, suruklenen: 'not', hedefGrup: 'odeme', hedefGorunen: ['nakit']);
      expect(d['dugmeler_urun'], ['not', 'varyant']);
      expect(y['dugmeler_urun'], ['varyant']);
      expect(identical(KisiselDizilim.dugmeTasi(d, gruplar: gruplar, suruklenen: 'not', hedefGrup: 'yok', hedefGorunen: const []), d), isTrue);
    });
  });
}
