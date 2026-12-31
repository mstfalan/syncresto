// POS 1.7.13 — BARKOD TAMPONU (saf Dart). Klavye gibi yazan okuyucunun hizli tus serisini yakalar.
// Web POS pos-tarti.js ile ayni kural: karakterler arasi en cok [seriMs]; Enter (ya da hizli seri
// sonundaki Tab) okutmayi bitirir; en az 3 karakter.
class TamponSonucu {
  final String? kod; // okutma tamamlandiysa
  final bool yut; // Enter/Tab odaktaki dugmeye GITMESIN
  const TamponSonucu(this.kod, this.yut);
  static const TamponSonucu yok = TamponSonucu(null, false);
}

class BarkodTamponu {
  final int seriMs;
  BarkodTamponu({this.seriMs = 150});
  final StringBuffer _t = StringBuffer();
  int _son = 0;

  int get uzunluk => _t.length;
  void sifirla() {
    _t.clear();
    _son = 0;
  }

  /// Taze (seri suren) icerigi verir ve bosaltir; eskimisse bos doner.
  String devral(int zamanMs) {
    final t = _t.isNotEmpty && zamanMs - _son <= seriMs ? _t.toString() : '';
    sifirla();
    return t;
  }

  TamponSonucu karakter(String c, int zamanMs) {
    if (_t.isNotEmpty && zamanMs - _son > seriMs) _t.clear();
    if (_t.length < 512) _t.write(c);
    _son = zamanMs;
    return TamponSonucu.yok;
  }

  TamponSonucu bitir(int zamanMs, {bool tab = false}) {
    final dolu = _t.isNotEmpty && zamanMs - _son <= seriMs;
    if (tab && !(dolu && _t.length >= 3)) return TamponSonucu.yok;
    final kod = dolu ? _t.toString() : '';
    final vardi = _t.isNotEmpty;
    sifirla();
    if (!dolu) return TamponSonucu(null, false);
    return TamponSonucu(kod.length >= 3 ? kod : null, vardi);
  }
}
