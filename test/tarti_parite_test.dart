// POS 1.7.13 — TARTI / BARKOD KURALLARI: JS <-> Dart PARITE (PARA KRITIK)
//
// fixtures/tarti_parite.json, Web POS pos-tarti.js ve sunucu tickets.js icindeki GERCEK fonksiyonlar
// kaynak metinden kesilip Node'da calistirilarak uretildi (elle kopya yok). Beklenen degerler
// uretim kodunun ciktisidir. Kasa (Dart) cevrimdisiyken fiyati ve fis notunu KENDI hesaplar;
// sunucununkinden 1 kurus / 1 karakter ayrisirsa musteriye kesilen ile kaydedilen farkli olur.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/tarti_kurallari.dart';
import 'package:syncresto_pos/services/barkod_cozucu.dart';

void main() {
  final Map<String, dynamic> fx = jsonDecode(File('test/fixtures/tarti_parite.json').readAsStringSync());
  final List urunler = fx['urunler'];
  Map urun(int id) => urunler.firstWhere((u) => u['id'] == id) as Map;

  /// SQLite sekli: boolean yok (0/1), sayilar metin/INTEGER gelebilir.
  Map offline(Map u) {
    final o = Map<String, dynamic>.from(u);
    for (final k in ['is_weighable', 'weigh_manual']) {
      if (o[k] is bool) o[k] = (o[k] as bool) ? 1 : 0;
    }
    if (o['scale_plu'] != null) o['scale_plu'] = o['scale_plu'].toString();
    return o;
  }

  test('fixture bos degil', () {
    expect((fx['elle'] as List).length, greaterThan(5000));
    expect((fx['notlar'] as List).length, greaterThan(1000));
    expect((fx['barkod'] as List).length, greaterThan(100));
  });

  test('bazFiyat + gerekli (online ve SQLite sekli)', () {
    for (final b in fx['baz'] as List) {
      final u = urun(b['urun']);
      expect(TartiKurallari.bazFiyat(u), (b['baz'] as num).toDouble(), reason: 'urun ${b['urun']}');
      expect(TartiKurallari.bazFiyat(offline(u)), (b['baz'] as num).toDouble(), reason: 'offline urun ${b['urun']}');
    }
    for (final g in fx['gerekli'] as List) {
      final u = urun(g['urun']);
      expect(TartiKurallari.gerekli(u), g['gerekli'], reason: 'urun ${g['urun']}');
      expect(TartiKurallari.gerekli(offline(u)), g['gerekli'], reason: 'offline urun ${g['urun']}');
    }
  });

  test('tl bicimi tr-TR', () {
    for (final t in fx['tl'] as List) {
      expect(TartiKurallari.tl((t['n'] as num).toDouble()), t['s'], reason: '${t['n']}');
    }
  });

  test('satir tutari + fis notu sunucu _tartiKalemi ile BIREBIR', () {
    var n = 0;
    for (final k in fx['notlar'] as List) {
      for (final u in [urun(k['urun']), offline(urun(k['urun']))]) {
        final int miktar = k['miktar'];
        final f = TartiKurallari.fiyat(TartiKurallari.bazFiyat(u), miktar, TartiKurallari.carpan(u));
        expect(f, (k['unitPrice'] as num).toDouble(), reason: 'fiyat urun ${k['urun']} miktar $miktar');
        final not = TartiKurallari.notBirlestir(TartiKurallari.tartiNotu(u, miktar), k['userNote'] as String?);
        expect(not, k['notes'], reason: 'not urun ${k['urun']} miktar $miktar');
        expect(RegExp(r'\(\+').hasMatch(TartiKurallari.tartiNotu(u, miktar)), isFalse);
        n++;
      }
    }
    expect(n, greaterThan(3000));
  });

  test('elleCoz (gram / ana birim / TL) Web POS ile BIREBIR', () {
    const kip = {'alt': ElleKip.alt, 'ana': ElleKip.ana, 'tl': ElleKip.tl};
    for (final e in fx['elle'] as List) {
      final int factor = e['factor'];
      final double baz = (e['baz'] as num).toDouble();
      final Map s = e['sonuc'];
      final r = TartiKurallari.elleCoz(e['ham'] as String, kip[e['mod']]!, factor, baz);
      final neden = '${e['mod']} "${e['ham']}" f=$factor baz=$baz';
      if (s['bos'] == true) {
        expect(r.bos, isTrue, reason: neden);
      } else if (s['hata'] != null) {
        expect(r.hata, s['hata'], reason: neden);
      } else {
        // Web'de sinir denetimi pencere tarafinda (durum()); Dart'ta elleCoz icinde — ayni kural.
        final int m = s['miktar'];
        if (m < 1) {
          expect(r.hata, e['mod'] == 'tl' ? 'Bu tutar 1  etmiyor' : 'En az 1 ', reason: neden);
        } else if (m > 50 * factor) {
          expect(r.hata, 'En fazla 50  girilebilir', reason: neden);
        } else {
          expect(r.miktar, m, reason: neden);
          if (e['mod'] == 'tl') {
            expect(r.tutar, (s['tl'] as num).toDouble(), reason: neden);
            // tutari ASMAZ ve asmayan EN BUYUK miktardir
            expect(TartiKurallari.fiyat(baz, m, factor) <= r.tutar! + 1e-9, isTrue, reason: neden);
            // (alt birim fiyati 1 kurusun cok altindaysa web'deki 1000 adim siniri devreye girer; orada yalniz parite aranir)
            if (baz / factor >= 0.001) {
              expect(TartiKurallari.fiyat(baz, m + 1, factor) > r.tutar! + 1e-9, isTrue, reason: neden);
            }
          }
        }
      }
    }
  });

  test('barkod yardimcilari', () {
    for (final y in fx['yardimci'] as List) {
      final String kod = y['kod'];
      expect(BarkodCozucu.temizle(kod), y['temiz'], reason: kod);
      expect(BarkodCozucu.anahtar(kod), y['anahtar'], reason: kod);
      expect(BarkodCozucu.gs1Gtin(BarkodCozucu.temizle(kod)), y['gtin'], reason: kod);
      expect(BarkodCozucu.eanGecerli(kod), y['ean'], reason: kod);
    }
  });

  test('barkod cozme Web POS ile BIREBIR (online ve SQLite sekli)', () {
    const tip = {'urun': BarkodTip.urun, 'varyant': BarkodTip.varyant, 'terazi': BarkodTip.terazi, 'terazi_yok': BarkodTip.teraziYok};
    final off = urunler.map((u) => offline(u as Map)).toList();
    for (final b in fx['barkod'] as List) {
      final ayar = TeraziAyari.coz(b['ayar']);
      for (final liste in [urunler, off]) {
        final r = BarkodCozucu.coz(b['kod'] as String, liste, ayar);
        final neden = 'kod "${b['kod']}" ayar ${b['ayar']}';
        final s = b['sonuc'];
        if (s == null) {
          expect(r.tip, BarkodTip.yok, reason: neden);
          continue;
        }
        expect(r.tip, tip[s['tip']], reason: neden);
        expect(r.urun?['id'], s['urun'], reason: neden);
        expect(r.varyant?['id'], s['varyant'], reason: neden);
        expect(r.miktar, s['miktar'], reason: neden);
        expect(r.plu, s['plu'], reason: neden);
      }
    }
  });

  test('TeraziAyari.coz gecersiz girdide varsayilan', () {
    for (final h in [null, 'x', 5, {}, {'prefixes': ['99', 'ab'], 'plu_len': 9}]) {
      final a = TeraziAyari.coz(h);
      expect(a.prefixes, ['27']);
      expect(a.pluLen, 5);
      expect(a.amountLen, 5);
    }
    final a = TeraziAyari.coz({'prefixes': ['28', '29'], 'plu_len': '4'});
    expect(a.prefixes, ['28', '29']);
    expect(a.pluLen, 4);
    expect(a.amountLen, 6);
  });

  test('onay esigi ve ozet metni', () {
    expect(TartiKurallari.onayGerekli(5000, 1000), isFalse);
    expect(TartiKurallari.onayGerekli(5001, 1000), isTrue);
    final u = urun(1);
    final r = TartiKurallari.elleCoz('750', ElleKip.alt, 1000, 1800, altAd: 'g', anaAd: 'Kg');
    expect(TartiKurallari.ozet(u, r, ElleKip.alt), '0,75 Kg → ₺1.350,00');
    final t = TartiKurallari.elleCoz('500', ElleKip.tl, 1000, 1800, altAd: 'g', anaAd: 'Kg');
    expect(t.miktar, 277);
    expect(TartiKurallari.ozet(u, t, ElleKip.tl), '500,00 TL → 0,277 Kg (₺498,60)');
    expect(TartiKurallari.elleCoz('0,0005', ElleKip.ana, 1000, 1800, altAd: 'g').hata, 'En küçük birim 1 g');
    expect(TartiKurallari.elleCoz('51', ElleKip.ana, 1000, 1800, anaAd: 'Kg').hata, 'En fazla 50 Kg girilebilir');
  });
}
