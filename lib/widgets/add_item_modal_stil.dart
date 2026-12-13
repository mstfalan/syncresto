// 13 Ara 2026 (Mustafa) — SATIS EKRANI GORSEL OLCEK: yazi boyutu, bosluk ve kose yaricapi icin TEK kaynak.
// Eskiden boyutlar 9.5-18 px arasinda, bosluklar gelisiguzel dagilmisti. Baslik, kategoriler, urun kartlari,
// adisyon paneli ve islem paneli bu sabitleri kullanir.
// YALNIZ GORSEL: hicbir is kurali / tutar hesabi / yetki burada degildir.
// add_item_modal.dart'in PARCASI.
part of 'add_item_modal.dart';

class _St {
  _St._();

  // Yazi boyutlari (12 / 14 / 16 / 20 + toplam icin tek "gosterim" boyutu)
  static const double yaziXs = 12; // rozet, ikincil bilgi, dugme etiketi
  static const double yaziS = 14; // govde metni, urun adi
  static const double yaziM = 16; // vurgulu metin, fiyat, kalem adi
  static const double yaziL = 20; // baslik
  static const double yaziToplam = 30; // ODENECEK tutari

  // Bosluklar (8 tabanli olcek)
  static const double b4 = 4;
  static const double b8 = 8;
  static const double b12 = 12;
  static const double b16 = 16;
  // ignore: unused_field
  static const double b24 = 24; // olcegin ust basamagi (buyuk bolum araliklari icin; su an kullanan yok)

  static const double yaricap = 12;

  // Islem dugmesi renkleri — ANLAMA gore (rastgele renk yok)
  static const Color nakit = Color(0xFF16A34A); // odeme: nakit ailesi (yesil)
  static const Color kart = Color(0xFF2563EB); // odeme: kart ailesi (mavi)
  static const Color odemeDiger = Color(0xFF0369A1); // parcali odeme + panelden gelen diger odeme yontemleri (mavi aile)
  static const Color tehlike = Color(0xFFDC2626); // geri alinamaz / kayip: Urun Iptal, Adisyon Iptal, Zayi
  static const Color notr = Color(0xFF334155); // digerleri: beyaz kart ustunde notr (slate) ikon

  static const Color metin = Color(0xFF1F2937);

  /// [zemin] ustunde okunur yazi rengi (koyu zeminde beyaz, acik zeminde koyu). Isletme ana rengi
  /// siyah (#000000) ya da cok acik olsa da secili durumlar / toplam bandi okunur kalir.
  static Color ustYazi(Color zemin) => zemin.computeLuminance() > 0.55 ? const Color(0xFF111827) : Colors.white;

  /// Ana renk BEYAZ zemin uzerinde yazi/ikon rengi olarak kullanilacaksa: cok acik ana renk (sari, beyaz)
  /// okunmaz -> koyu notr renge duser. Koyu / siyah ana renk aynen kullanilir. Tema rengi DEGISMEZ.
  static Color beyazUstunde(Color anaRenk) => anaRenk.computeLuminance() > 0.6 ? const Color(0xFF1F2937) : anaRenk;

  /// Mutfak / Yazdir dugmesinin (bos durumdaki) rengi: isletme ana rengi. Ana renk KIRMIZIYA yakinsa
  /// uyari kirmizisiyla (gitmeyen kalem) ve 'geri alinamaz' dugmeleriyle karismasin diye koyu notr renk.
  static Color fisRengi(Color anaRenk) {
    final h = HSLColor.fromColor(anaRenk);
    final kirmizimsi = h.saturation > 0.45 && h.lightness > 0.2 && h.lightness < 0.8 && (h.hue < 22 || h.hue > 338);
    return kirmizimsi ? metin : anaRenk;
  }

  /// Adet: tam sayiysa "3", degilse "1,5".
  static String adetMetni(double a) =>
      (a - a.roundToDouble()).abs() < 0.005 ? a.round().toString() : a.toStringAsFixed(1).replaceAll('.', ',');
}

// ====================================================================================================
// 13 Ara 2026 (Mustafa) — SATIS EKRANINDAN ACILAN PENCERELER: ortak gorunum.
// Bu kutuphanedeki TUM pencereler showDialog yerine _posDialog ile acilir; pencere icerigi ayni tema ile
// sarilir: yaricap 12, baslik 20 / govde 16, rakamlar esit genislikli (tutarlar alt alta hizali),
// birincil dugme = isletme ana rengi (yazi parlakliga gore), ikincil dugme (TextButton) = cerceveli,
// metin kutulari yaricap 12. Dugme EN KUCUK olculeri uygulama temasindakiyle AYNI (56 / 52) -> yerlesim
// degismez. YALNIZ GORSEL: builder, donus degeri, barrierDismissible aynen aktarilir.
// ====================================================================================================

const List<FontFeature> _kTabular = [FontFeature.tabularFigures()];

/// Isletme ana rengi (ThemeProvider; yoksa uygulama temasi). Pencerelerde vurgu rengi olarak kullanilir.
Color _posAnaRenk(BuildContext context) {
  try {
    return Provider.of<ThemeProvider>(context, listen: false).primaryColor;
  } catch (_) {
    return Theme.of(context).colorScheme.primary;
  }
}

ThemeData _posDialogTema(BuildContext context) {
  final taban = Theme.of(context);
  Color ana = taban.colorScheme.primary;
  try {
    ana = Provider.of<ThemeProvider>(context, listen: false).primaryColor;
  } catch (_) {
    // ThemeProvider yoksa uygulama temasinin ana rengi
  }
  final anaYazi = _St.ustYazi(ana);
  final sekil = RoundedRectangleBorder(borderRadius: BorderRadius.circular(_St.yaricap));
  TextStyle? tab(TextStyle? s) => s?.copyWith(fontFeatures: _kTabular);
  final tt = taban.textTheme;
  // Yazi ailesi (Roboto) uygulama temasindan MIRAS alinir: ailesiz TextStyle sistem yazi tipine duser.
  TextStyle yz(TextStyle? kok, double boyut, FontWeight kalinlik, {Color? renk, double? satir}) =>
      (kok ?? const TextStyle()).copyWith(fontSize: boyut, fontWeight: kalinlik, color: renk, height: satir, letterSpacing: 0, fontFeatures: _kTabular);
  return taban.copyWith(
    textTheme: tt.copyWith(
      bodyLarge: tab(tt.bodyLarge),
      bodyMedium: tab(tt.bodyMedium),
      bodySmall: tab(tt.bodySmall),
      titleLarge: tab(tt.titleLarge),
      titleMedium: tab(tt.titleMedium),
      titleSmall: tab(tt.titleSmall),
      labelLarge: tab(tt.labelLarge),
      headlineSmall: tab(tt.headlineSmall),
    ),
    dialogTheme: taban.dialogTheme.copyWith(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_St.yaricap)),
      titleTextStyle: yz(tt.titleLarge, _St.yaziL, FontWeight.w800, renk: _St.metin),
      contentTextStyle: yz(tt.bodyMedium, _St.yaziM, FontWeight.w400, renk: const Color(0xFF374151), satir: 1.35),
      actionsPadding: const EdgeInsets.fromLTRB(_St.b16, 0, _St.b16, _St.b16),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: ana,
        foregroundColor: anaYazi,
        elevation: 0,
        minimumSize: const Size(88, 56),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        textStyle: yz(tt.labelLarge, _St.yaziM, FontWeight.w700),
        shape: sekil,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: _St.notr,
        minimumSize: const Size(88, 52),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        textStyle: yz(tt.labelLarge, _St.yaziM, FontWeight.w700),
        side: const BorderSide(color: Color(0xFFCBD5E1)),
        shape: sekil,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: _St.notr,
        minimumSize: const Size(88, 52),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        textStyle: yz(tt.labelLarge, _St.yaziM, FontWeight.w700),
        side: const BorderSide(color: Color(0xFFCBD5E1)),
        shape: sekil,
      ),
    ),
    inputDecorationTheme: taban.inputDecorationTheme.copyWith(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(_St.yaricap)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(_St.yaricap), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(_St.yaricap), borderSide: BorderSide(color: _St.beyazUstunde(ana), width: 2)),
    ),
  );
}

/// showDialog'un birebir karsiligi + ortak pencere temasi. Yalniz gorsel sarmalayici.
Future<T?> _posDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (ctx) => Theme(data: _posDialogTema(ctx), child: Builder(builder: builder)),
  );
}

/// Ortak pencere basligi: solda (istege bagli) ikon + baslik, sagda buyuk kapat dugmesi (52x52).
/// [onKapat] null ise kapat dugmesi cizilmez (pencerenin kendi Vazgec dugmesi vardir).
class _PosPencereBasligi extends StatelessWidget {
  final String baslik;
  final String? altBaslik;
  final IconData? ikon;
  final VoidCallback? onKapat;
  const _PosPencereBasligi({required this.baslik, this.altBaslik, this.ikon, this.onKapat});

  @override
  Widget build(BuildContext context) {
    final zemin = _posAnaRenk(context);
    final yazi = _St.ustYazi(zemin);
    return Container(
      padding: const EdgeInsets.fromLTRB(_St.b16, _St.b8, _St.b8, _St.b8),
      decoration: BoxDecoration(
        color: zemin,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(_St.yaricap)),
      ),
      child: Row(
        children: [
          if (ikon != null) ...[
            Icon(ikon, color: yazi, size: 24),
            const SizedBox(width: _St.b12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(baslik,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: yazi, fontSize: _St.yaziL, fontWeight: FontWeight.w800, fontFeatures: _kTabular)),
                if (altBaslik != null && altBaslik!.isNotEmpty)
                  Text(altBaslik!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: yazi.withOpacity(0.85), fontSize: _St.yaziS, fontFeatures: _kTabular)),
              ],
            ),
          ),
          if (onKapat != null)
            Material(
              color: yazi.withOpacity(0.14),
              borderRadius: BorderRadius.circular(_St.yaricap),
              child: InkWell(
                onTap: onKapat,
                borderRadius: BorderRadius.circular(_St.yaricap),
                child: SizedBox(width: 52, height: 52, child: Icon(Icons.close, color: yazi, size: 28)),
              ),
            )
          else
            const SizedBox(height: 52),
        ],
      ),
    );
  }
}

/// Ozet blogu satiri (Secili / Kalan / indirim ...): solda etiket, sagda SAGA HIZALI esit genislikli tutar.
/// Bloga yeni satir / dugme eklemek icin Column'a eleman eklemek yeter.
class _PosOzetSatiri extends StatelessWidget {
  final String etiket;
  final String deger;
  final Color? renk;
  const _PosOzetSatiri(this.etiket, this.deger, {this.renk});

  @override
  Widget build(BuildContext context) {
    final r = renk ?? _St.metin;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(etiket,
                style: TextStyle(fontSize: _St.yaziS, fontWeight: FontWeight.w600, color: r)),
          ),
          const SizedBox(width: _St.b12),
          Text(deger,
              textAlign: TextAlign.right,
              style: TextStyle(
                  fontSize: _St.yaziM, fontWeight: FontWeight.w700, color: r, fontFeatures: _kTabular)),
        ],
      ),
    );
  }
}

/// Ozet blogunun kabi (acik zemin, yaricap 12). Icerik bir Column: ileride (or. "N'ye bol" dugmeleri)
/// [children] sonuna eklenerek genisletilir.
class _PosOzetBlogu extends StatelessWidget {
  final List<Widget> children;
  const _PosOzetBlogu({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: _St.b16, vertical: _St.b12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(_St.yaricap),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

