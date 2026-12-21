/// 21 Ara 2026 INDIRIM YETKILERI AYRI (Mustafa: "kupon, anlasmali firma, manuel indirim hepsi yetkiye tabi;
/// manuel girmeyi kapatirsam o gozukmesin"). Sunucu tickets.js `_indirimIzni` ile AYNI kural:
///  - Yetki verisi Map degilse HICBIRI yok (para yetkisi; varsayilan acilmaz).
///  - Turun kendi anahtari (discount_*) true/false olarak kayitliysa o gecerli.
///  - Kayitli degilse (panelde ayri kutular hic kaydedilmemis eski garson) eski 'apply_discount' gecerli.
class IndirimYetkisi {
  static const kampanya = 'campaign';
  static const kupon = 'coupon';
  static const kurum = 'agreement';
  static const elle = 'manual';

  static const anahtarlar = <String, String>{
    kampanya: 'discount_campaign',
    kupon: 'discount_coupon',
    kurum: 'discount_agreement',
    elle: 'discount_manual',
  };

  static bool izinVar(dynamic yetkiler, String tur) {
    if (yetkiler is! Map) return false;
    final anahtar = anahtarlar[tur];
    if (anahtar == null) return false;
    final v = yetkiler[anahtar];
    if (v is bool) return v;
    return yetkiler['apply_discount'] == true;
  }

  /// Indirim dugmesi: en az bir tur acik.
  static bool herhangi(dynamic yetkiler) => anahtarlar.keys.any((t) => izinVar(yetkiler, t));
}
