// 23 Ara 2026 — ODENMIS KALEM IPTAL KILIDI (saf, bagimliliksiz — testler DOGRUDAN bunu kullanir).
//
// IS KURALI (isletme sahibi onayi): icinde odemesi ALINMIS kalem bulunan ACIK adisyon iptal edilemez;
// odemesi alinmis kalem tek basina da iptal edilemez. Eskiden 330 TL nakit alinmis adisyon iptal
// edilebiliyor, para ciroda gorunmuyordu. Sunucu ayni kurali uygular (panel-direct/tickets.js
// voidTicket/deleteItem -> kilit: 'odenmis_kalem'); buradaki kural CEVRIMDISINDA yerel veriden ayni
// karari verir ve kasiyere ne yapacagini soyler.
//
// "Odenmis" = payment_status == 'paid' ve iptal edilmemis kalem. Tutar = birim fiyat x adet - o odemede
// alinan indirim payi (paid_discount) — sunucunun paid_amount formuluyle ayni.
class OdenmisIptalKurali {
  OdenmisIptalKurali._();

  /// Sunucunun ret yanitindaki isaret (409 govdesi ya da cevrimdisi tekrarda 200 + success:false).
  static const String kilit = 'odenmis_kalem';

  static double _sayi(dynamic v, [double yoksa = 0]) {
    if (v is num) return v.toDouble();
    if (v == null) return yoksa;
    return double.tryParse(v.toString().replaceAll(',', '.')) ?? yoksa;
  }

  /// Kalem odenmis ve hala adisyonda mi?
  static bool odenmisMi(dynamic kalem) {
    if (kalem is! Map) return false;
    if ((kalem['status'] ?? '').toString() == 'cancelled') return false;
    return (kalem['payment_status'] ?? '').toString() == 'paid';
  }

  /// Tek kalemden tahsil edilen tutar (odenmemisse 0).
  static double kalemTutari(dynamic kalem) {
    if (!odenmisMi(kalem)) return 0;
    final m = kalem as Map;
    final birim = _sayi(m['unit_price'] ?? m['price']);
    final adet = _sayi(m['quantity'], 1);
    final t = birim * adet - _sayi(m['paid_discount']);
    return t < 0 ? 0 : t;
  }

  /// Adisyondan bugune kadar kalem odemesiyle alinan toplam.
  static double odenenTutar(Iterable<dynamic>? kalemler) {
    if (kalemler == null) return 0;
    double t = 0;
    for (final k in kalemler) {
      t += kalemTutari(k);
    }
    return (t * 100).round() / 100;
  }

  static bool odenmisKalemVar(Iterable<dynamic>? kalemler) =>
      kalemler != null && kalemler.any(odenmisMi);

  /// 330 -> "330,00"
  static String tl(double tutar) => tutar.toStringAsFixed(2).replaceAll('.', ',');

  static String adisyonMetni(double tutar) =>
      'Bu adisyondan ${tl(tutar)} TL ödeme alınmış; adisyon iptal edilemez.\n\n'
      'Kalan ürünleri iptal edin ya da ödemesini alıp adisyonu kapatın. '
      'Ödeme yanlış alındıysa adisyonu kapattıktan sonra yönetici panelden iptal/iade yapabilir.';

  static String kalemMetni(double tutar) =>
      'Bu ürünün ödemesi alınmış (${tl(tutar)} TL); iptal edilemez. '
      'Ödeme yanlış alındıysa adisyonu kapattıktan sonra yönetici panelden iptal/iade yapabilir.';

  /// Adisyon iptaline engel varsa kasiyere gosterilecek metin; yoksa null.
  static String? adisyonEngeli(Iterable<dynamic>? kalemler) =>
      odenmisKalemVar(kalemler) ? adisyonMetni(odenenTutar(kalemler)) : null;

  /// Kalem iptaline engel varsa metin; yoksa null.
  static String? kalemEngeli(dynamic kalem) =>
      odenmisMi(kalem) ? kalemMetni((kalemTutari(kalem) * 100).round() / 100) : null;

  /// Cevrimdisi adisyon iptali reddedilirken sunucunun iptal ettigi ODENMEMIS kalemlerin sunucu id'leri
  /// (yanit: kismi_iptal + cancelled_item_ids). Alan yoksa / eski sunucu ise bos liste.
  static List<int> kismiIptalIdleri(dynamic govde) {
    if (govde is! Map || govde['kismi_iptal'] != true) return const <int>[];
    final l = govde['cancelled_item_ids'];
    if (l is! List) return const <int>[];
    return l.map((x) => x is num ? x.toInt() : int.tryParse('$x')).whereType<int>().toList();
  }

  /// Sunucu yaniti (govde) bu kuralla mi reddetti?
  static bool sunucuReddiMi(dynamic govde) =>
      govde is Map && govde['success'] == false && govde['kilit'] == kilit;
}
