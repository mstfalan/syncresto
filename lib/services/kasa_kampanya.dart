import 'dart:convert';

/// 21 Ara 2026 KASA KAMPANYASI ("isletmede de gecerli") — CEVRIMDISI hesap.
///
/// Sunucu routes/pos/panel-direct/_kampanyaMotoru.js (syncresto-web services/campaignEngine.js'in birebir kopyasi)
/// normalize / eligibility / computeDiscount ile AYNI kural. Yalniz kasada cevrimdisi uygulanabilen KODSUZ turler
/// gelir (GET /api/pos/campaigns kupon kodu dondurmez): default, happy_hour, nth_item_discount, buy_x_get_y.
/// Musteri gerektiren kurallar (ilk siparis, musteri basina sinir) kasada zaten yoktur.
/// Otorite sunucudur: baglanti gelince indirim kaydi sunucuda AYNI anla (campaign_at) yeniden hesaplanir.
class KasaKampanya {
  KasaKampanya._();

  static double _d(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  static int? _i(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().split('.').first);
  }

  static List<int> _idler(dynamic v) {
    dynamic x = v;
    if (x is String && x.trim().isNotEmpty) {
      try {
        x = jsonDecode(x);
      } catch (_) {
        return const [];
      }
    }
    if (x is! List) return const [];
    return x.map(_i).whereType<int>().toList();
  }

  static double _yuvarla(double x) => (x * 100).roundToDouble() / 100;

  /// Turkiye duvar saati (dakika) — sunucu trDakika ile ayni (cihaz saat diliminden bagimsiz).
  static int trDakika(DateTime t) {
    final u = t.toUtc().add(const Duration(hours: 3));
    return u.hour * 60 + u.minute;
  }

  static int? _saatDakika(dynamic s) {
    if (s == null) return null;
    final p = s.toString().split(':');
    final h = int.tryParse(p[0]);
    final m = int.tryParse(p.length > 1 ? p[1] : '0');
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  /// null = uygun; aksi halde ekranda gosterilecek sebep (sunucu _KAMPANYA_SEBEP ile ayni metinler).
  static String? uygunluk(Map k, double araToplam, DateTime simdi) {
    if (k['is_active'] != true) return 'Kampanya pasif';
    final bas = k['start_date'] == null ? null : DateTime.tryParse(k['start_date'].toString());
    final bit = k['end_date'] == null ? null : DateTime.tryParse(k['end_date'].toString());
    if (bas != null && bas.isAfter(simdi)) return 'Kampanya henüz başlamadı';
    if (bit != null && bit.isBefore(simdi)) return 'Kampanyanın süresi doldu';
    final azami = _i(k['max_usage']);
    if (azami != null && (_i(k['usage_count']) ?? 0) >= azami) return 'Kampanya kullanım sınırına ulaştı';
    final enAz = _d(k['min_order_amount']);
    if (enAz > 0 && araToplam < enAz) return 'Adisyon kampanyanın en az tutarının altında';
    if (k['campaign_type'] == 'happy_hour') {
      final b = _saatDakika(k['happy_hour_start']);
      final s = _saatDakika(k['happy_hour_end']);
      if (b == null || s == null) return 'İndirimli saatlerin dışında';
      final su = trDakika(simdi);
      final icinde = b <= s ? (su >= b && su <= s) : (su >= b || su <= s);
      if (!icinde) return 'İndirimli saatlerin dışında';
    }
    return null;
  }

  static bool _eslesir(Map k, Map<String, dynamic> it) {
    final urunler = _idler(k['applicable_products']);
    final kategoriler = _idler(k['applicable_categories']);
    if (urunler.isEmpty && kategoriler.isEmpty) return true;
    final id = _i(it['product_id']);
    final kat = _i(it['category_id']);
    return (id != null && urunler.contains(id)) || (kat != null && kategoriler.contains(kat));
  }

  /// Kampanya tutari. [kalemler]: {product_id, category_id, price, quantity(tamsayi)} — iptal/ikram/combo disi.
  static double hesapla(Map k, List<Map<String, dynamic>> kalemler, double araToplam) {
    final tur = (k['campaign_type'] ?? '').toString();
    final hedef = kalemler.where((it) => _eslesir(k, it)).toList();

    if (tur == 'nth_item_discount') {
      final tablo = k['nth_item_discounts'];
      Map? t;
      if (tablo is Map) {
        t = tablo;
      } else if (tablo is String && tablo.trim().isNotEmpty) {
        try {
          final c = jsonDecode(tablo);
          if (c is Map) t = c;
        } catch (_) {}
      }
      if (t == null) return 0;
      double toplam = 0;
      for (final it in hedef) {
        final adet = _i(it['quantity']) ?? 0;
        final fiyat = _d(it['price']);
        t.forEach((nthStr, bilgi) {
          final nth = int.tryParse(nthStr.toString()) ?? 0;
          if (nth == 0 || adet < nth || bilgi is! Map) return;
          final kez = adet ~/ nth;
          final tip = (bilgi['type'] ?? 'percent').toString().toLowerCase();
          final deger = _d(bilgi['value']);
          final birim = tip == 'percent' ? fiyat * (deger / 100) : deger;
          toplam += birim * kez;
        });
      }
      return _sinirla(_yuvarla(toplam), araToplam);
    }

    if (tur == 'buy_x_get_y') {
      if (hedef.isEmpty) return 0;
      final birimler = <double>[];
      for (final it in hedef) {
        final adet = _i(it['quantity']) ?? 0;
        for (var n = 0; n < adet; n++) {
          birimler.add(_d(it['price']));
        }
      }
      birimler.sort();
      final al = (_i(k['buy_quantity']) ?? 2) < 1 ? 1 : (_i(k['buy_quantity']) ?? 2);
      final ver = (_i(k['get_quantity']) ?? 1) < 1 ? 1 : (_i(k['get_quantity']) ?? 1);
      final grup = al + ver;
      final gruplar = birimler.length ~/ grup;
      double tasarruf = 0;
      for (var g = 0; g < gruplar; g++) {
        for (var x = 0; x < ver; x++) {
          tasarruf += birimler[g * grup + x];
        }
      }
      return _sinirla(_yuvarla(tasarruf), araToplam);
    }

    // default / happy_hour: eslesen ara toplam uzerinden yuzde ya da sabit, tavanli
    final filtreli = _idler(k['applicable_products']).isNotEmpty || _idler(k['applicable_categories']).isNotEmpty;
    double taban = 0;
    for (final it in hedef) {
      taban += _d(it['price']) * (_i(it['quantity']) ?? 0);
    }
    if (!filtreli && taban <= 0) taban = araToplam;
    if (taban <= 0) return 0;
    final tip = (k['discount_type'] ?? 'percent').toString().toLowerCase();
    final deger = _d(k['discount_value']);
    double d = (tip == 'percent' || tip == 'percentage') ? taban * (deger / 100) : deger;
    final tavan = k['max_discount'] == null ? null : _d(k['max_discount']);
    if (tavan != null && d > tavan) d = tavan;
    if (d < 0) d = 0;
    return _sinirla(_yuvarla(d), araToplam);
  }

  static double _sinirla(double d, double araToplam) => _yuvarla(d > araToplam ? araToplam : d);
}
