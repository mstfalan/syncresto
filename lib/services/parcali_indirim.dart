/// 21 Ara 2026 PARCALI ODEMEDE INDIRIM PAYI — sunucu routes/pos/panel-direct/_parcaliIndirim.js ile BIREBIR hesap.
/// Her kalem odemesi, secilen kalemlerin degeri oraninda adisyon indiriminden (elle/kampanya/kurum + combo) pay alir;
/// son odeme (kalan tum kalemler) kalan payin tamamini alir. Sunucu payi kalem satirina yazar (paid_discount);
/// kasa ayni hesabi ekranda gostermek ve cevrimdisinda yerel kalem isaretlemek icin kullanir.
class ParcaliIndirim {
  /// [odenmemis]: (id, deger) — odenmemis, iptal ve ikram/zayi olmayan kalemler (deger = birim x adet).
  /// Donen: toplam pay (TL) ve secili her kaleme dusen pay (TL; kurus duzeyinde, toplami = pay).
  static ({double pay, Map<int, double> paylar}) hesapla(
      double indirim, double odenmisPay, List<({int id, double deger})> odenmemis, Set<int> secili) {
    int kurus(double v) => (v * 100).round();
    final liste = [for (final x in odenmemis) (id: x.id, k: kurus(x.deger) < 0 ? 0 : kurus(x.deger))];
    final secilen = liste.where((x) => secili.contains(x.id)).toList();
    final paylarK = <int, int>{for (final x in secilen) x.id: 0};
    final u = liste.fold<int>(0, (a, x) => a + x.k);
    final s = secilen.fold<int>(0, (a, x) => a + x.k);
    final kalan = kurus(indirim) - kurus(odenmisPay);
    Map<int, double> tl() => paylarK.map((k, v) => MapEntry(k, v / 100));
    if (kalan <= 0 || s <= 0 || u <= 0) return (pay: 0.0, paylar: tl());
    final hepsi = secilen.length == liste.length;
    var pay = hepsi ? kalan : (kalan * s / u).round();
    if (pay > s) pay = s;
    if (pay <= 0) return (pay: 0.0, paylar: tl());
    var dagitilan = 0;
    for (final x in secilen) {
      final p = (pay * x.k) ~/ s;
      paylarK[x.id] = p;
      dagitilan += p;
    }
    var artan = pay - dagitilan;
    final sira = [...secilen]..sort((a, b) => b.k != a.k ? b.k.compareTo(a.k) : a.id.compareTo(b.id));
    for (var i = 0; artan > 0 && i < sira.length * 2; i++) {
      final x = sira[i % sira.length];
      if (paylarK[x.id]! < x.k) {
        paylarK[x.id] = paylarK[x.id]! + 1;
        artan--;
      }
    }
    return (pay: (pay - artan) / 100, paylar: tl());
  }
}
