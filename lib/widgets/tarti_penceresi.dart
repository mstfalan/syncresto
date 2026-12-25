// POS 1.7.13 — TARTI PENCERESI. Tartili urune dokununca / urun barkodu okutulunca acilir.
//   "Terazi etiketini okutun"  +  (urunde elle giris aciksa) miktar kutusu: alt birim | ana birim | TL
// Kurallar: services/tarti_kurallari.dart (Web POS ile birebir). Gorunum mevcut pencerelerle ayni dil
// (Dialog, 16 yuvarlak kose, tema ana rengi).
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/barkod_cozucu.dart';
import '../services/barkod_tamponu.dart';
import '../services/tarti_kurallari.dart';

class TartiSonuc {
  final int? miktar; // alt birim; null ise [baskaKod] dolu
  final bool elle;
  final String? baskaKod; // pencere acikken BASKA urunun barkodu okutuldu -> cagirana geri verilir
  const TartiSonuc.miktar(int this.miktar, {required this.elle}) : baskaKod = null;
  const TartiSonuc.baska(String this.baskaKod)
      : miktar = null,
        elle = false;
}

Future<TartiSonuc?> tartiPenceresiAc(
  BuildContext context, {
  required Map<String, dynamic> urun,
  required Color anaRenk,
  required BarkodSonuc Function(String kod) coz,
}) {
  return showDialog<TartiSonuc>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TartiPenceresi(urun: urun, anaRenk: anaRenk, coz: coz),
  );
}

class _TartiPenceresi extends StatefulWidget {
  final Map<String, dynamic> urun;
  final Color anaRenk;
  final BarkodSonuc Function(String kod) coz;
  const _TartiPenceresi({required this.urun, required this.anaRenk, required this.coz});
  @override
  State<_TartiPenceresi> createState() => _TartiPenceresiState();
}

class _TartiPenceresiState extends State<_TartiPenceresi> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _odak = FocusNode();
  final BarkodTamponu _tampon = BarkodTamponu();
  ElleKip _kip = ElleKip.alt;
  String? _uyari; // okutma hatasi (kirmizi)
  bool _onayAcik = false;
  bool _kapandi = false; // okuyucu cift okursa ikinci pop ALTTAKI satis ekranini kapatmasin
  void _kapat(TartiSonuc? s) {
    if (_kapandi || !mounted) return;
    _kapandi = true;
    Navigator.pop(context, s);
  }
  // kutuya yazilan karakterlerin zamanlari: okuyucu mu insan mi (hepsi <= 50 ms arayla -> okuyucu)
  final List<int> _yazimZamanlari = [];

  Map<String, dynamic> get u => widget.urun;
  int get _factor => TartiKurallari.carpan(u);
  double get _baz => TartiKurallari.bazFiyat(u);
  String get _alt => (u['weigh_sub_name'] ?? '').toString();
  String get _ana => (u['weigh_unit_name'] ?? '').toString();
  bool get _elle => TartiKurallari.elleAcik(u);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_tus);
    if (_elle) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _odak.requestFocus(); });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_tus);
    _ctrl.dispose();
    _odak.dispose();
    super.dispose();
  }

  int get _simdi => DateTime.now().millisecondsSinceEpoch;

  // Odak miktar kutusunda DEGILKEN gelen tuslar: okuyucu serisi tamponda toplanir.
  bool _tus(KeyEvent e) {
    if (!mounted || _onayAcik || _kapandi) return false;
    if (e is! KeyDownEvent) return false;
    if (_odak.hasFocus) return false; // kutunun kendi akisi
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.tab) {
      final r = _tampon.bitir(_simdi, tab: k == LogicalKeyboardKey.tab);
      if (r.kod != null) _okutuldu(r.kod!);
      return r.yut;
    }
    if (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed || HardwareKeyboard.instance.isMetaPressed) return false;
    final c = e.character;
    if (c != null && c.length == 1 && c.codeUnitAt(0) >= 32) _tampon.karakter(c, _simdi);
    return false;
  }

  void _okutuldu(String kod) {
    if (_kapandi) return;
    final r = widget.coz(kod);
    final buId = u['id']?.toString();
    switch (r.tip) {
      case BarkodTip.terazi:
        if (r.urun?['id']?.toString() == buId) {
          final m = r.miktar ?? 0;
          if (m < 1) {
            setState(() => _uyari = 'Etiketteki miktar geçersiz');
          } else {
            _kapat(TartiSonuc.miktar(m, elle: false));
          }
        } else {
          setState(() => _uyari = 'Bu etiket ${r.urun?['name'] ?? ''} — beklenen: ${u['name'] ?? ''}');
        }
        break;
      case BarkodTip.urun:
        if (r.urun?['id']?.toString() == buId) {
          setState(() => _uyari = 'Ürün barkodu okundu. Terazinin bastığı etiketi okutun.');
        } else {
          _kapat(TartiSonuc.baska(kod)); // baska urun: pencere kapanir, o urun islenir
        }
        break;
      case BarkodTip.varyant:
        _kapat(TartiSonuc.baska(kod));
        break;
      case BarkodTip.teraziYok:
        setState(() => _uyari = 'Terazi kodu ${r.plu} hiçbir tartılı üründe yok');
        break;
      case BarkodTip.yok:
        setState(() => _uyari = 'Barkod bulunamadı: $kod');
        break;
    }
  }

  ElleSonuc get _sonuc => TartiKurallari.elleCoz(_ctrl.text, _kip, _factor, _baz, altAd: _alt, anaAd: _ana);

  Future<void> _ekle() async {
    if (_kapandi) return;
    final ham = _ctrl.text.trim();
    // Okuyucu kutuya yazdiysa OKUTMA say (elle miktar degil): hizli seri, uzun sayi ya da cozulebilen kod
    final hizli = _yazimZamanlari.length >= 3 &&
        _yazimZamanlari.length >= ham.length &&
        _araliklar().every((a) => a <= 50) &&
        (_simdi - _yazimZamanlari.last) <= 80;
    final cozulur = ham.length >= 8 && (RegExp(r'^\d{8,}$').hasMatch(ham) || widget.coz(ham).tip != BarkodTip.yok);
    if (ham.length >= 3 && (hizli || cozulur)) {
      _ctrl.clear();
      _yazimZamanlari.clear();
      setState(() {});
      _okutuldu(ham);
      return;
    }
    final r = _sonuc;
    if (!r.gecerli) return;
    if (TartiKurallari.onayGerekli(r.miktar!, _factor)) {
      _onayAcik = true;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Miktar doğru mu?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          content: Text(
            '${u['name'] ?? ''} — ${TartiKurallari.miktarMetni(r.miktar!, _factor)} $_ana\n'
            'Tutar: ₺${TartiKurallari.tl(TartiKurallari.fiyat(_baz, r.miktar!, _factor))}',
            style: const TextStyle(fontSize: 15),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Düzelt')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Evet, ekle'),
            ),
          ],
        ),
      );
      _onayAcik = false;
      if (ok != true || !mounted) return;
    }
    if (!mounted) return;
    _kapat(TartiSonuc.miktar(r.miktar!, elle: true));
  }

  List<int> _araliklar() {
    final a = <int>[];
    for (var i = 1; i < _yazimZamanlari.length; i++) {
      a.add(_yazimZamanlari[i] - _yazimZamanlari[i - 1]);
    }
    return a;
  }

  void _kipSec(ElleKip k) {
    if (k == _kip) return;
    // miktar <-> TL gecisinde kutu bosalir (750 gram, 750 TL sanilmasin)
    final bosalt = (k == ElleKip.tl) != (_kip == ElleKip.tl);
    setState(() {
      _kip = k;
      if (bosalt) {
        _ctrl.clear();
        _yazimZamanlari.clear();
      }
    });
    _odak.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final renk = widget.anaRenk;
    final r = _elle ? _sonuc : const ElleSonuc.bos();
    final String altSatir = r.bos ? '' : (r.hata ?? TartiKurallari.ozet(u, r, _kip));
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: 420,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Icon(Icons.scale, color: renk, size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(u['name']?.toString() ?? '',
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ),
                IconButton(icon: const Icon(Icons.close), onPressed: () => _kapat(null)),
              ]),
              Text.rich(TextSpan(style: TextStyle(fontSize: 13, color: Colors.grey[600]), children: [
                TextSpan(text: '1 $_ana = '),
                if (u['flash_aktif'] == true)
                  TextSpan(text: '₺${TartiKurallari.tl(TartiKurallari.sayi(u['flash_original_price']))} ', style: const TextStyle(decoration: TextDecoration.lineThrough)),
                TextSpan(text: '₺${TartiKurallari.tl(_baz)}'),
              ])),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
                decoration: BoxDecoration(
                  color: renk.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: renk.withOpacity(0.55), width: 2),
                ),
                child: Column(children: [
                  Icon(Icons.qr_code_scanner, color: renk, size: 34),
                  const SizedBox(height: 6),
                  Text('Terazi etiketini okutun', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: renk)),
                  const SizedBox(height: 4),
                  Text('Ürünü terazide tartın, bastığı etiketin barkodunu okutun.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Colors.grey[700])),
                ]),
              ),
              if (_uyari != null) ...[
                const SizedBox(height: 10),
                Text(_uyari!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red, fontSize: 13, fontWeight: FontWeight.w600)),
              ],
              if (_elle) ...[
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: Divider(color: Colors.grey[300])),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text('YA DA ELLE GİRİN', style: TextStyle(fontSize: 11, color: Colors.grey[600], fontWeight: FontWeight.w700, letterSpacing: 0.6)),
                  ),
                  Expanded(child: Divider(color: Colors.grey[300])),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _odak,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        textAlign: TextAlign.center,
                        maxLength: 512,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                        decoration: InputDecoration(
                          hintText: '0',
                          counterText: '',
                          contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: renk, width: 2)),
                        ),
                        onChanged: (v) {
                          if (v.isEmpty) {
                            _yazimZamanlari.clear();
                          } else {
                            _yazimZamanlari.add(_simdi);
                            if (_yazimZamanlari.length > 600) _yazimZamanlari.removeAt(0);
                          }
                          setState(() => _uyari = null);
                        },
                        onSubmitted: (_) {
                          _ekle();
                          if (mounted) _odak.requestFocus();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _kipDugmeleri(renk),
                ]),
                const SizedBox(height: 8),
                SizedBox(
                  height: 22,
                  child: Text(altSatir,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: r.hata != null ? Colors.red : const Color(0xFF1f2937))),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    onPressed: r.gecerli ? _ekle : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    child: const Text('Ekle'),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: OutlinedButton(
                  onPressed: () => _kapat(null),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.grey[800],
                    side: BorderSide(color: Colors.grey[400]!),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('Vazgeç'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kipDugmeleri(Color renk) {
    Widget d(ElleKip k, String ad) {
      final secili = _kip == k;
      return Material(
        color: secili ? renk : Colors.white,
        child: InkWell(
          onTap: () => _kipSec(k),
          child: Container(
            height: 52,
            constraints: const BoxConstraints(minWidth: 52),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            child: Text(ad, style: TextStyle(color: secili ? Colors.white : Colors.grey[800], fontWeight: FontWeight.bold, fontSize: 14)),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: renk, width: 2), borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          d(ElleKip.alt, _alt.isEmpty ? 'alt' : _alt),
          Container(width: 1, height: 52, color: renk.withOpacity(0.4)),
          d(ElleKip.ana, _ana.isEmpty ? 'ana' : _ana),
          Container(width: 1, height: 52, color: renk.withOpacity(0.4)),
          d(ElleKip.tl, 'TL'),
        ]),
      ),
    );
  }
}
