import 'kasa_kampanya.dart';

/// 25 Ara 2026 — INDIRIMLI SAATLER URUN FIYATINDA (flash gibi). Sunucu GET pos/flash yanitinda `saatli` tanimlarini verir
/// (routes/pos/panel-direct/_saatliFiyat.js: yalniz yuzde + kodsuz + sartsiz kampanya). Saat gelince kasadaki urun fiyati
/// kendiliginden duser, bitince doner; kalem eklendigi an fiyat kilitlenir. Web kasa pos-flash.js ile AYNI kural.
class SaatliFiyat {
  SaatliFiyat._();

  static int? _dakika(dynamic s) {
    final p = '${s ?? ''}'.split(':');
    if (p.length < 2) return null;
    final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
    return (h == null || m == null) ? null : h * 60 + m;
  }

  static int? _i(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');
  static double? _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');

  /// Su an gecerli tanimlar. Bitis dakikasi DAHIL (online motor isHappyHourActive ile ayni); gece yarisini asan aralik olur.
  static List<Map> gecerli(dynamic tanimlar, DateTime simdi) {
    if (tanimlar is! List) return const [];
    final su = KasaKampanya.trDakika(simdi);
    final ms = simdi.millisecondsSinceEpoch;
    return tanimlar.whereType<Map>().where((k) {
      final y = _d(k['yuzde']);
      final b = _dakika(k['bas']), s = _dakika(k['bit']);
      if (y == null || y <= 0 || y >= 100 || b == null || s == null) return false;
      final ilk = _i(k['baslangic_ms']), son = _i(k['bitis_ms']);
      if (ilk != null && ilk > ms) return false;
      if (son != null && son < ms) return false;
      return b <= s ? (su >= b && su <= s) : (su >= b || su <= s);
    }).toList();
  }

  /// Urune uyan en yuksek yuzdeli tanim; yoksa null. Urun/kategori listesi ikisi de bossa tum urunler.
  static Map? urunIcin(List<Map> gecerliler, Map urun) {
    final id = _i(urun['id']), kat = _i(urun['category_id']);
    Map? enIyi;
    for (final k in gecerliler) {
      final u = (k['urunler'] is List ? k['urunler'] as List : const []).map(_i).toSet();
      final c = (k['kategoriler'] is List ? k['kategoriler'] as List : const []).map(_i).toSet();
      final uyar = (u.isEmpty && c.isEmpty) || (id != null && u.contains(id)) || (kat != null && c.contains(kat));
      final y = _d(k['yuzde'])!, e = enIyi == null ? -1.0 : _d(enIyi['yuzde'])!;
      if (uyar && (y > e || (y == e && _evet(k['varyant']) && !_evet(enIyi!['varyant'])))) enIyi = k;
    }
    return enIyi;
  }

  static double fiyat(double taban, Map k) => (taban * (1 - _d(k['yuzde'])! / 100) * 100).roundToDouble() / 100;

  static double? sayi(dynamic v) => _d(v);

  static bool _evet(dynamic v) => v == true || v == 1;

  /// "Indirim varyant farkina da uygulansin" isaretliyse ARTI farklar ayni yuzdeyle iner (asil fark `asil_fark`ta kalir;
  /// ekranda ustu cizili eski fiyat icin). Eksi farkli varyantli urun zaten kampanya fiyati almaz.
  static List<dynamic> varyantlariIndir(List v, double yuzde) => v.map((x) {
        if (x is! Map) return x;
        final f = _d(x['restaurant_modifier'] ?? x['price_modifier']) ?? 0;
        if (f <= 0) return x;
        return <String, dynamic>{...x, 'restaurant_modifier': fiyat(f, {'yuzde': yuzde}), 'asil_fark': f};
      }).toList();

  /// Urunun kampanyali KOPYASI: fiyat okuyan butun yollar (varyant, combo, barkod, duzenleme) ayni fiyati gorur.
  static Map<String, dynamic> uygula(Map p, double yeniFiyat, dynamic yuzde, {bool varyant = false, bool saatli = false}) {
    final m = Map<String, dynamic>.from(p);
    final rp = _d(p['restaurant_price']);
    m['flash_original_price'] = (rp != null && rp != 0) ? rp : _d(p['price']);
    m['restaurant_price'] = yeniFiyat;
    m['flash_aktif'] = true;
    m['flash_yuzde'] = yuzde;
    if (saatli) m['saatli_aktif'] = true;
    final y = _d(yuzde) ?? 0;
    if (varyant && y > 0 && y < 100 && p['variants'] is List) {
      m['asil_variants'] = p['variants'];
      m['variants'] = varyantlariIndir(p['variants'] as List, y);
    }
    return m;
  }

  /// Kampanyasiz (asil fiyatli) hali.
  static Map<String, dynamic> asil(Map p) {
    final m = Map<String, dynamic>.from(p);
    if (p['flash_aktif'] != true) return m;
    m['restaurant_price'] = p['flash_original_price'];
    if (p['asil_variants'] is List) m['variants'] = p['asil_variants'];
    for (final k in const ['flash_original_price', 'flash_aktif', 'flash_yuzde', 'saatli_aktif', 'asil_variants']) { m.remove(k); }
    return m;
  }

  static double baz(Map p) {
    final rp = _d(p['restaurant_price']);
    return (rp != null && rp != 0) ? rp : (_d(p['price']) ?? 0);
  }

  /// KALEM FIYAT KILIDI: kalem eklendigi andaki fiyat kuraliyla durur. Duzenlemede (varyant/not) [kalemBazi] bilinen bir
  /// kampanya ya da asil fiyatsa urun O kuralla (baz + varyant farklari) doner; degilse (elle fiyat, eski kayit) simdiki hali.
  static Map<String, dynamic> kalemUrunu(Map p, double kalemBazi, dynamic tanimlar, dynamic flashlar) {
    bool ayni(double a) => (kalemBazi - a).abs() < 0.01;
    final simdiki = Map<String, dynamic>.from(p);
    if (ayni(baz(p))) return simdiki;
    final a = asil(p); final taban = baz(a); final id = _i(p['id']);
    if (ayni(taban)) return a;
    if (tanimlar is List) {
      for (final k in tanimlar.whereType<Map>()) {
        final y = _d(k['yuzde']) ?? 0;
        if (y > 0 && y < 100 && urunIcin([k], p) != null && ayni(fiyat(taban, k))) {
          return uygula(a, fiyat(taban, k), k['yuzde'], varyant: _evet(k['varyant']), saatli: true);
        }
      }
    }
    if (flashlar is List) {
      for (final f in flashlar.whereType<Map>()) {
        final ff = _d(f['flash_price']);
        if (id != null && _i(f['product_id']) == id && ff != null && ayni(ff)) {
          return uygula(a, ff, f['discount_percent'], varyant: _evet(f['varyant']));
        }
      }
    }
    return simdiki;
  }

  /// Fiyatlar degisti mi karsilastirmasi icin (gecerli tanimlarin kimligi + yuzdesi + kapsami).
  static String imza(List<Map> g) => g.map((k) => '${k['id']}:${k['yuzde']}:${k['varyant']}:${k['urunler']}:${k['kategoriler']}').join('|');
}
