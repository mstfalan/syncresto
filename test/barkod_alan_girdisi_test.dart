import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncresto_pos/services/barkod_alan_girdisi.dart';
import 'package:syncresto_pos/services/barkod_cozucu.dart';
import 'package:syncresto_pos/services/barkod_tamponu.dart';

/// 31 Ara 2026 Istasyon fisi: tek karekodda 3 terazi barkodu
const fis = ['2701011000802', '2701002001702', '2701012001006'];

class Ekran extends StatefulWidget {
  final bool yeni;
  const Ekran({super.key, required this.yeni});
  @override
  State<Ekran> createState() => EkranDurumu();
}

class EkranDurumu extends State<Ekran> {
  final ctrl = TextEditingController(), odak = FocusNode(), tampon = BarkodTamponu();
  final okunan = <String>[];
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(tus);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(tus);
    super.dispose();
  }

  void odakla() => WidgetsBinding.instance.addPostFrameCallback((_) => odak.requestFocus());

  bool tus(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final z = DateTime.now().millisecondsSinceEpoch, k = e.logicalKey;
    if (widget.yeni && odak.hasPrimaryFocus) {
      final r = BarkodAlanGirdisi.isle(ctrl, tampon, k, e.character, z);
      if (r.kod != null) okunan.add(r.kod!);
      return r.yut;
    }
    if (odak.hasPrimaryFocus) {
      // ESKI yol: motor karakteri alana yazar, Enter onSubmitted'i calistirir
      if (k == LogicalKeyboardKey.enter) {
        final v = ctrl.text;
        ctrl.clear();
        odak.unfocus(); // TextField varsayilani (_finalizeEditing)
        if (v.length >= 3) okunan.add(v);
        odakla();
      } else {
        ctrl.text += e.character ?? '';
      }
      return true;
    }
    if (k == LogicalKeyboardKey.enter) {
      final r = tampon.bitir(z);
      if (r.kod != null) okunan.add(r.kod!);
      return r.yut;
    }
    if (e.character != null) tampon.karakter(e.character!, z);
    return false;
  }

  @override
  Widget build(BuildContext c) => MaterialApp(home: Scaffold(body: TextField(controller: ctrl, focusNode: odak, autofocus: true, onEditingComplete: () {})));
}

Future<EkranDurumu> oku(WidgetTester t, {required bool yeni, required int kareAraligi, bool odaksiz = false, int? odakGeri}) async {
  await t.pumpWidget(Ekran(yeni: yeni));
  await t.pump();
  final d = t.state<EkranDurumu>(find.byType(Ekran));
  if (odaksiz) {
    d.odak.unfocus();
    await t.pump();
  }
  var n = 0;
  for (final b in fis) {
    for (final c in b.split('')) {
      await t.sendKeyEvent(LogicalKeyboardKey(c.codeUnitAt(0)), character: c);
      n++;
      if (n == odakGeri) d.odak.requestFocus();
      if (n % kareAraligi == 0) await t.pump();
    }
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    n++;
    if (n % kareAraligi == 0) await t.pump();
  }
  await t.pump();
  return d;
}

void main() {
  test('fisteki barkodlar gecerli', () => expect(fis.every(BarkodCozucu.eanGecerli), isTrue));

  testWidgets('ESKI yol: Enter sonrasi odak boslugunda siradaki barkod bolunur', (t) async {
    final d = await oku(t, yeni: false, kareAraligi: 5);
    expect(d.okunan, isNot(equals(fis)));
    expect(d.okunan.first, fis.first);
  });

  for (final k in [1, 2, 3, 5, 7, 13, 1000]) {
    testWidgets('YENI: karekoddaki 3 barkod da okunur (kare araligi $k)', (t) async {
      final d = await oku(t, yeni: true, kareAraligi: k);
      expect(d.okunan, fis);
      expect(d.ctrl.text, isEmpty);
      expect(d.odak.hasPrimaryFocus, isTrue);
    });
  }
  for (final g in [1, 6, 13, 14, 15, 20, 28]) {
    testWidgets('YENI: odak seri ortasinda alana donerse barkod bolunmez ($g)', (t) async {
      final d = await oku(t, yeni: true, kareAraligi: 1, odaksiz: true, odakGeri: g);
      expect(d.okunan, fis);
    });
  }

  test('eskimis tampon barkodun basina eklenmez', () {
    final a = TextEditingController(), b = BarkodTamponu();
    b.karakter('9', 1000);
    BarkodAlanGirdisi.isle(a, b, LogicalKeyboardKey.digit1, '1', 2000);
    expect(a.text, '1');
  });
  test('bos alanda Enter kod uretmez; silme/yapistirma alana birakilir; 512 siniri', () {
    final a = TextEditingController(), b = BarkodTamponu();
    expect(BarkodAlanGirdisi.isle(a, b, LogicalKeyboardKey.enter, '\r', 1).kod, isNull);
    expect(BarkodAlanGirdisi.isle(a, b, LogicalKeyboardKey.backspace, '\b', 1).yut, isFalse);
    expect(BarkodAlanGirdisi.isle(a, b, LogicalKeyboardKey.keyV, 'v', 1, degistirici: true).yut, isFalse);
    a.text = '1' * 512;
    BarkodAlanGirdisi.isle(a, b, LogicalKeyboardKey.digit1, '1', 1);
    expect(a.text.length, 512);
  });
}
