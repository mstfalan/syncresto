// POS 1.7.13 — BARKOD COZUCU (saf Dart). Web POS pos-tarti.js `coz` ile BIREBIR ayni sira:
//   1) urun barkodu BIREBIR  2) varyant barkodu BIREBIR
//   3) DENK (12/13/14 haneli sayisal kodlarda bastaki sifir farki; GS1 karekoddan cikan urun numarasi)
//   4) terazi etiketi (EAN-13, onek + PLU + miktar + kontrol)  5) bulunamadi
import 'tarti_kurallari.dart';

enum BarkodTip { urun, varyant, terazi, teraziYok, yok }

class BarkodSonuc {
  final BarkodTip tip;
  final Map? urun;
  final Map? varyant;
  final int? miktar; // terazi: alt birim
  final String? plu; // teraziYok
  const BarkodSonuc(this.tip, {this.urun, this.varyant, this.miktar, this.plu});
  static const BarkodSonuc yok = BarkodSonuc(BarkodTip.yok);
}

class BarkodCozucu {
  static final RegExp _kontrol = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _okuyucuOnEk = RegExp(r'^\][A-Za-z][0-9A-Za-z]');

  /// Kontrol karakterleri (GS1 ayraci vb.) ve okuyucu on eki (]C1 ]d2 ]Q3 ...) atilir.
  static String temizle(String? kod) => (kod ?? '').replaceAll(_kontrol, '').replaceFirst(_okuyucuOnEk, '').trim();

  /// Denklik anahtari: 12-14 haneli sayisal kod 14'e sifirla doldurulur (UPC-A 12 = EAN-13 '0'+12).
  static String anahtar(dynamic k) {
    final t = (k ?? '').toString().trim();
    if (RegExp(r'^\d{12,14}$').hasMatch(t)) return 'N${t.padLeft(14, '0')}';
    return 'S$t';
  }

  /// GS1 karekod / DataMatrix / Digital Link icinden 14 haneli urun numarasi.
  static String? gs1Gtin(String k) {
    final m = RegExp(r'\(01\)\s*(\d{14})').firstMatch(k) ??
        RegExp(r'(?:^|/)01/(\d{14})(?:/|$|\?)').firstMatch(k) ??
        RegExp(r'^01(\d{14})').firstMatch(k);
    return m?.group(1);
  }

  static bool eanGecerli(String kod) {
    if (!RegExp(r'^\d{13}$').hasMatch(kod)) return false;
    var t = 0;
    for (var i = 0; i < 12; i++) {
      t += (kod.codeUnitAt(i) - 48) * (i % 2 == 0 ? 1 : 3);
    }
    return ((10 - (t % 10)) % 10) == (kod.codeUnitAt(12) - 48);
  }

  static String? _barkod(dynamic o) {
    if (o is! Map) return null;
    final b = o['barcode'];
    if (b == null) return null;
    final s = b.toString();
    return s.isEmpty ? null : s;
  }

  static List _varyantlar(dynamic u) => (u is Map && u['variants'] is List) ? u['variants'] as List : const [];

  static BarkodSonuc coz(String? kod, List urunler, TeraziAyari ayar) {
    final ham = temizle(kod);
    if (ham.isEmpty) return BarkodSonuc.yok;
    for (final u in urunler) {
      if (_barkod(u) == ham) return BarkodSonuc(BarkodTip.urun, urun: u as Map);
    }
    for (final u in urunler) {
      for (final v in _varyantlar(u)) {
        if (_barkod(v) == ham) return BarkodSonuc(BarkodTip.varyant, urun: u as Map, varyant: v as Map);
      }
    }
    final adaylar = <String>[ham];
    final g = gs1Gtin(ham);
    if (g != null) adaylar.add(g);
    for (final a in adaylar) {
      final key = anahtar(a);
      for (final u in urunler) {
        final b = _barkod(u);
        if (b != null && anahtar(b) == key) return BarkodSonuc(BarkodTip.urun, urun: u as Map);
      }
      for (final u in urunler) {
        for (final v in _varyantlar(u)) {
          final b = _barkod(v);
          if (b != null && anahtar(b) == key) return BarkodSonuc(BarkodTip.varyant, urun: u as Map, varyant: v as Map);
        }
      }
    }
    if (eanGecerli(ham) && ayar.prefixes.contains(ham.substring(0, 2))) {
      final plu = ham.substring(2, 2 + ayar.pluLen).replaceFirst(RegExp(r'^0+'), '');
      final mik = int.parse(ham.substring(2 + ayar.pluLen, 12));
      for (final u in urunler) {
        if (u is! Map || !TartiKurallari.gerekli(u)) continue;
        final sp = u['scale_plu'];
        if (sp != null && sp.toString().isNotEmpty && sp.toString() == plu) {
          return BarkodSonuc(BarkodTip.terazi, urun: u, miktar: mik);
        }
      }
      return BarkodSonuc(BarkodTip.teraziYok, plu: plu);
    }
    return BarkodSonuc.yok;
  }
}
