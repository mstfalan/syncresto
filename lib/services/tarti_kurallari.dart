// POS 1.7.13 — TARTILI URUN KURALLARI (saf Dart; Flutter import'u YOK, birim testi yazilabilir).
//
// KURAL KAYNAGI (BIREBIR ayni olmali — test/fixtures/tarti_parite.json Node ile uretilir):
//   Web POS : syncresto-panel/public/pos/js/pos-tarti.js  (elleCoz, bazFiyat, gerekli, ekran metni)
//   Sunucu  : syncresto-api/routes/pos/panel-direct/tickets.js  (_tartiKalemi: fiyat + fis notu)
//
// Fiyat  = POS fiyati (restaurant_price; null/0 ise price) x miktar / carpan, kurusa yuvarli.
// Miktar = ALT BIRIM tam sayisi (gram). Carpan = 1 ana birim kac alt birim (Kg -> 1000).
// Fis    : tarti bilgisi yalniz kalem NOTU olarak gider ("0,780 Kg x 1.700,00 TL"); fis kodu DEGISMEZ.
//          Not "(+N TL)" kalibina ASLA benzemez (sunucu safety-net regex'i tetiklenmez).
import 'dart:math' as math;

/// Terazi etiketi (EAN-13) ayari: onek(ler) + PLU hane sayisi. amountLen = 10 - pluLen.
class TeraziAyari {
  final List<String> prefixes;
  final int pluLen;
  final int amountLen;
  const TeraziAyari(this.prefixes, this.pluLen, this.amountLen);

  static const TeraziAyari varsayilan = TeraziAyari(['27'], 5, 5);

  /// Sunucudan gelen {prefixes:[..], plu_len, amount_len} (Map). Gecersizse [varsayilan].
  static TeraziAyari coz(dynamic ham) {
    if (ham is! Map) return varsayilan;
    final onekler = <String>[];
    final p = ham['prefixes'];
    if (p is List) {
      for (final x in p) {
        final s = x.toString().trim();
        if (RegExp(r'^2\d$').hasMatch(s) && !onekler.contains(s)) onekler.add(s);
      }
    }
    var plu = TartiKurallari.tamSayi(ham['plu_len']) ?? 5;
    if (plu < 4 || plu > 6) plu = 5;
    return TeraziAyari(onekler.isEmpty ? const ['27'] : onekler, plu, 10 - plu);
  }
}

enum ElleKip { alt, ana, tl }

/// [TartiKurallari.elleCoz] sonucu: bos | hata | miktar (alt birim). tl kipinde [tutar] = yazilan tutar.
class ElleSonuc {
  final bool bos;
  final String? hata;
  final int? miktar;
  final double? tutar;
  const ElleSonuc.bos()
      : bos = true,
        hata = null,
        miktar = null,
        tutar = null;
  const ElleSonuc.hata(String this.hata)
      : bos = false,
        miktar = null,
        tutar = null;
  const ElleSonuc.miktar(int this.miktar, {this.tutar})
      : bos = false,
        hata = null;
  bool get gecerli => !bos && hata == null && miktar != null;
}

class TartiKurallari {
  /// Elle giriste bu kadar ANA birimin ustu ek onay ister; [elleMax] ustu reddedilir (sunucu da reddeder).
  static const int elleOnay = 5;
  static const int elleMax = 50;

  static bool truthy(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';

  static int? tamSayi(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is double) return v.isFinite ? v.truncate() : null;
    final s = v.toString().trim();
    return int.tryParse(s) ?? double.tryParse(s)?.truncate();
  }

  static double sayi(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.isFinite ? v.toDouble() : 0;
    final d = double.tryParse(v.toString().trim());
    return (d == null || !d.isFinite) ? 0 : d;
  }

  static int carpan(Map p) => tamSayi(p['weigh_factor']) ?? 0;

  /// Urun tartili mi (is_weighable + gecerli carpan). Alan yoksa (eski sunucu/onbellek) tartisiz.
  static bool gerekli(Map? p) => p != null && truthy(p['is_weighable']) && carpan(p) > 0;

  /// Elle miktar/tutar girisi bu urunde acik mi.
  static bool elleAcik(Map? p) => gerekli(p) && truthy(p!['weigh_manual']);

  /// POS fiyati: restaurant_price (null degil, 0 degil) yoksa price.
  static double bazFiyat(Map p) {
    final rp = p['restaurant_price'];
    if (rp != null && rp.toString().trim().isNotEmpty) {
      final r = sayi(rp);
      if (r != 0) return r;
    }
    return sayi(p['price']);
  }

  /// Satir tutari. ISLEM SIRASI sunucu ile AYNI: baz * miktar / carpan * 100 -> yuvarla -> / 100.
  static double fiyat(double baz, int miktar, int factor) => (baz * miktar / factor * 100).round() / 100;

  /// tr-TR para bicimi: binlik '.', ondalik ',', tam 2 hane. (intl yerel verisine baglanmaz.)
  static String tl(double n) => _trBicim(n.toStringAsFixed(2));

  /// Ekran icin miktar: en cok 6 ondalik, gereksiz sifirsiz, tr-TR. Or. 750 g / 1000 -> "0,75".
  static String miktarMetni(int miktar, int factor) {
    var s = (miktar / factor).toStringAsFixed(6);
    if (s.contains('.')) {
      s = s.replaceFirst(RegExp(r'0+$'), '');
      if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    }
    return _trBicim(s);
  }

  static String _trBicim(String s) {
    final eksi = s.startsWith('-');
    if (eksi) s = s.substring(1);
    final nokta = s.indexOf('.');
    final tam = nokta < 0 ? s : s.substring(0, nokta);
    final ond = nokta < 0 ? '' : s.substring(nokta + 1);
    final b = StringBuffer();
    for (var i = 0; i < tam.length; i++) {
      if (i > 0 && (tam.length - i) % 3 == 0) b.write('.');
      b.write(tam[i]);
    }
    return (eksi ? '-' : '') + b.toString() + (ond.isEmpty ? '' : ',$ond');
  }

  /// Fise giden tarti notu — sunucu _tartiKalemi ile BIREBIR: "0,780 Kg x 1.700,00 TL".
  static String tartiNotu(Map p, int miktar) {
    final factor = carpan(p);
    final baz = bazFiyat(p);
    final hane = math.max(0, math.min(6, (math.log(factor) / math.ln10).round()));
    final miktarM = (miktar / factor).toStringAsFixed(hane).replaceAll('.', ',');
    final birim = (p['weigh_unit_name'] ?? '').toString();
    return '$miktarM $birim x ${tl(baz)} TL';
  }

  /// Tarti notu + (varsa) kullanici notu: "…TL | az pismis".
  static String notBirlestir(String tartiNotu, String? kullaniciNotu) {
    final k = (kullaniciNotu ?? '').trim();
    return k.isEmpty ? tartiNotu : '$tartiNotu | $k';
  }

  /// Tartili kalemin notunu ayir: ilk " | " oncesi tarti metni, sonrasi kullanicinin serbest notu.
  static ({String tarti, String serbest}) notAyir(String? notes) {
    final n = notes ?? '';
    final i = n.indexOf(' | ');
    return i < 0 ? (tarti: n.trim(), serbest: '') : (tarti: n.substring(0, i).trim(), serbest: n.substring(i + 3).trim());
  }

  /// Yazilan degeri ALT BIRIM tam sayisina cevirir (web elleCoz + ortak sinir denetimi).
  /// [altAd]/[anaAd] yalniz hata metinleri icindir.
  static ElleSonuc elleCoz(String? ham, ElleKip kip, int factor, double baz, {String altAd = '', String anaAd = ''}) {
    final t = (ham ?? '').trim().replaceAll(RegExp(r'\s+'), '');
    if (t.isEmpty) return const ElleSonuc.bos();
    int miktar;
    double? tutar;
    if (kip == ElleKip.tl) {
      if (!RegExp(r'^\d{1,7}([.,]\d{1,2})?$').hasMatch(t)) {
        return const ElleSonuc.hata('Tutarı ayırıcısız yazın (ör. 1500 ya da 1500,50)');
      }
      final tut = (double.parse(t.replaceAll(',', '.')) * 100).round() / 100;
      if (!(baz > 0)) return const ElleSonuc.hata('Ürünün fiyatı tanımlı değil');
      // Tutar -> miktar: ASAGI yuvarla; satir tutari yazilan tutari ASMAZ ve asmayan EN BUYUK miktardir.
      var g = (tut / baz * factor + 1e-9).floor();
      while (g > 0 && fiyat(baz, g, factor) > tut + 1e-9) {
        g--;
      }
      var adim = 0;
      while (adim++ < 1000 && fiyat(baz, g + 1, factor) <= tut + 1e-9) {
        g++;
      }
      miktar = g;
      tutar = tut;
    } else if (kip == ElleKip.alt) {
      if (!RegExp(r'^\d{1,9}$').hasMatch(t)) return const ElleSonuc.hata('Yalnız tam sayı yazın');
      miktar = int.parse(t);
    } else {
      if (!RegExp(r'^\d{1,6}([.,]\d{1,6})?$').hasMatch(t)) return const ElleSonuc.hata('Geçersiz miktar');
      final v = double.parse(t.replaceAll(',', '.'));
      final m = (v * factor).round();
      if ((v * factor - m).abs() > 1e-6) return ElleSonuc.hata('En küçük birim 1 $altAd');
      miktar = m;
    }
    if (miktar < 1) {
      return ElleSonuc.hata(kip == ElleKip.tl ? 'Bu tutar 1 $altAd etmiyor' : 'En az 1 $altAd');
    }
    if (miktar > elleMax * factor) return ElleSonuc.hata('En fazla $elleMax $anaAd girilebilir');
    return ElleSonuc.miktar(miktar, tutar: tutar);
  }

  /// Elle giriste ek onay gerekir mi (5 ana birimin ustu).
  static bool onayGerekli(int miktar, int factor) => miktar > elleOnay * factor;

  /// Pencerede gosterilen ozet: "0,75 Kg → ₺1.275,00"  |  tl kipinde "500,00 TL → 0,294 Kg (₺499,80)".
  static String ozet(Map p, ElleSonuc r, ElleKip kip) {
    final factor = carpan(p);
    final f = fiyat(bazFiyat(p), r.miktar!, factor);
    final mik = '${miktarMetni(r.miktar!, factor)} ${(p['weigh_unit_name'] ?? '').toString()}';
    return kip == ElleKip.tl ? '${tl(r.tutar!)} TL → $mik (₺${tl(f)})' : '$mik → ₺${tl(f)}';
  }
}
