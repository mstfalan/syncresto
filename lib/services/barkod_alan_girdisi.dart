// POS — BARKOD ALANINA YAZAN OKUYUCU. Terazi fisindeki karekodda birden cok barkod alt alta olur; okuyucu hepsini
// arada Enter ile, durmadan yazar. TextField her Enter'da (onSubmitted) odagi birakip sonraki karede geri aliyordu:
// o arada gelen karakterler alana degil BarkodTamponu'na gidiyor, siradaki barkod ikiye bolunup dusuyordu.
// Cozum: alan odaktayken karakterleri ve Enter'i tus dinleyicisi KENDISI isler (tus tuketilir, odak hic birakilmaz).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'barkod_tamponu.dart';

class BarkodAlanGirdisi {
  static const int enUzun = 512;

  /// Alan odaktayken gelen tus. kod: tamamlanan okutma; yut: tus alana/odaga ayrica GITMESIN.
  static TamponSonucu isle(TextEditingController alan, BarkodTamponu tampon, LogicalKeyboardKey tus, String? karakter, int zamanMs,
      {bool degistirici = false}) {
    // Seri, odak alanin disindayken basladiysa bas kismi tampondadir: basa eklenir, barkod bolunmez.
    void devral() {
      final bas = tampon.devral(zamanMs);
      if (bas.isNotEmpty) _yaz(alan, bas + alan.text);
    }

    if (tus == LogicalKeyboardKey.enter || tus == LogicalKeyboardKey.numpadEnter) {
      devral();
      final kod = alan.text.trim();
      alan.clear();
      return TamponSonucu(kod.length >= 3 ? kod : null, true);
    }
    if (degistirici || karakter == null || karakter.length != 1 || karakter.codeUnitAt(0) < 32 || karakter.codeUnitAt(0) == 127) {
      return TamponSonucu.yok; // silme, ok tuslari, yapistirma: alanin kendi davranisi
    }
    devral();
    final d = alan.value, s = d.selection;
    if (s.isValid && !s.isCollapsed) {
      _yaz(alan, d.text.replaceRange(s.start, s.end, karakter), imlec: s.start + 1);
    } else if (d.text.length < enUzun) {
      final i = s.isValid ? s.baseOffset : d.text.length;
      _yaz(alan, d.text.replaceRange(i, i, karakter), imlec: i + 1);
    }
    return const TamponSonucu(null, true);
  }

  static void _yaz(TextEditingController alan, String metin, {int? imlec}) {
    final t = metin.length > enUzun ? metin.substring(0, enUzun) : metin;
    alan.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: (imlec ?? t.length).clamp(0, t.length)));
  }
}
