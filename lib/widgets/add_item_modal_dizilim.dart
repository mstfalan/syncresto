// 13 Ara 2026 (Mustafa) — KISISEL DIZILIM (bu bilgisayara ozel): sag ustteki "Duzenle" ile kategoriler,
// kategori icindeki urunler ve sagdaki islem dugmeleri iPhone'daki gibi titrer; basili tutup surukleyerek
// sira degistirilir. Kayit yalniz bu cihazda (KisiselDizilim); panele/sunucuya HICBIR SEY gitmez.
//
// GUVENLIK KURALI — DUZENLEME MODUNDA PARA / FIS / ADISYON ISLEMI YAPILAMAZ:
//  - urun kartlari (her gorunumde: kategori, Tumu, favoriler, arama sonucu) ve islem dugmeleri dokunmaya
//    VE klavyeye kapali (AbsorbPointer + ExcludeFocus) -> yanlislikla urun eklenmez / adisyon kapanmaz;
//  - adisyon paneli (kalem secme, adet, Tumunu Gor) kapali;
//  - barkod okutma yok sayilir (_okutmaEkle kancasi) ve _addProductDirectly ayrica korunur;
//  - X / ESC / geri: ekrani KAPATMAZ, yalniz duzenlemeden cikar (_handleClose kancasi).
// Kategori dugmeleri duzenlemede de secilebilir (urun sirasini kategori kategori ayarlamak icin).
// add_item_modal.dart'in PARCASI; ana dosyada yalniz ince kancalar var.
part of 'add_item_modal.dart';

/// Islem panelindeki bir dugme grubu (ÜRÜN İŞLEMLERİ / ADİSYON / ÖDEME / İptal). [anahtar] kalici ve sabittir.
/// [ayracli]: normal gorunumde baslik yerine ince cizgiyle ayrilir (Adisyon Iptal grubu, eskisi gibi).
class _DugmeGrubu {
  final String anahtar;
  final String baslik;
  final List<Widget> dugmeler;
  final bool ayracli;
  const _DugmeGrubu(this.anahtar, this.baslik, this.dugmeler, {this.ayracli = false});
}

/// Surukleme sirasinda kenara yaklasinca listeyi kendiliginden kaydirir (uzun kategori/urun listesi,
/// kaydirilabilir islem paneli). Yalniz gorsel; durumu _AddItemModalState'te tek alanda tutulur.
class _DizilimSurukleme {
  Timer? _zamanlayici;
  ScrollableState? _kaydirilan;
  Offset? _konum;

  /// Parmak SABITKEN liste kendiliginden kaydiysa true: birakma hedefi yalniz parmak oynayinca
  /// yeniden hesaplanir, bu yuzden o anda birakilan oge ekranda artik parmagin altinda OLMAYAN
  /// (kayip gitmis) hedefe duserdi. Bu durumda birakma YOK SAYILIR (_dizilimTasi bakar).
  /// durdur() bunu SIFIRLAMAZ: parmak kalkinca once durdur() calisir, birakma ondan sonra gelir.
  bool kaydiVeParmakOynamadi = false;

  void baslat(BuildContext ogeBaglami) {
    durdur();
    kaydiVeParmakOynamadi = false;
    _kaydirilan = Scrollable.maybeOf(ogeBaglami);
    if (_kaydirilan == null) return;
    _zamanlayici = Timer.periodic(const Duration(milliseconds: 40), (_) => _adim());
  }

  void guncelle(Offset genelKonum) {
    _konum = genelKonum;
    kaydiVeParmakOynamadi = false; // parmak oynadi: hedef yeniden hesaplandi
  }

  void durdur() {
    _zamanlayici?.cancel();
    _zamanlayici = null;
    _kaydirilan = null;
    _konum = null;
  }

  void _adim() {
    try {
      final s = _kaydirilan;
      final k = _konum;
      if (s == null || k == null) return;
      if (!s.mounted) {
        durdur();
        return;
      }
      final kutu = s.context.findRenderObject();
      if (kutu is! RenderBox || !kutu.hasSize) return;
      final ust = kutu.localToGlobal(Offset.zero).dy;
      final alt = ust + kutu.size.height;
      const kenar = 56.0, hiz = 16.0;
      final p = s.position;
      if (!p.hasPixels || !p.hasContentDimensions) return;
      double? hedef;
      if (k.dy < ust + kenar && p.pixels > p.minScrollExtent) {
        hedef = p.pixels - hiz;
      } else if (k.dy > alt - kenar && p.pixels < p.maxScrollExtent) {
        hedef = p.pixels + hiz;
      }
      if (hedef != null) {
        p.jumpTo(hedef.clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
        kaydiVeParmakOynamadi = true;
      }
    } catch (_) {
      durdur(); // kaydirma yalniz kolaylik; hata ekrani bozmasin
    }
  }
}

extension _Dizilim on _AddItemModalState {
  Future<void> _dizilimYukle() async {
    final d = await KisiselDizilim.yukle();
    if (!mounted) return;
    _yenile(() => _dizilim = d);
    _filterProducts();
  }

  void _duzenleAcKapa() {
    if (!mounted) return;
    _surukleme.durdur();
    _yenile(() => _duzenleModu = !_duzenleModu);
    if (!_duzenleModu) _barkodOdakla(); // duzenleme bitti: okuyucu yine barkod alanina yazsin
  }

  /// X / ESC / geri tusu duzenleme modundayken ekrani kapatmaz, yalniz duzenlemeden cikar.
  /// true donerse cagiran (_handleClose) kapatma islemini YAPMAZ.
  bool _duzenlemedenCik() {
    if (!_duzenleModu) return false;
    _duzenleAcKapa();
    return true;
  }

  /// Duzenleme modunda barkod okutma yok sayilir (urun eklenmesin). true -> okutma islenmez.
  bool _duzenlemedeOkutmaEngeli() {
    if (!_duzenleModu) return false;
    _showError('Düzenleme modunda ürün eklenmez. Önce "Bitti"ye basın.');
    return true;
  }

  Future<void> _dizilimVarsayilan() async {
    _surukleme.durdur();
    final onay = await _posDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Varsayılan sıraya dön'),
        content: const Text('Bu bilgisayardaki kategori, ürün ve düğme sıralaması silinip panelin sırasına dönülecek.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Varsayılana Dön')),
        ],
      ),
    );
    if (onay != true || !mounted) return;
    await KisiselDizilim.sifirla();
    if (!mounted) return;
    _yenile(() => _dizilim = <String, List<String>>{});
    _filterProducts();
  }

  // ---------- anahtarlar ----------
  // Kimlik sunucudan int, yerel onbellekten (SQLite) int gelir; "5" / 5 / 5.0 ayni anahtara insin.
  String _kimlikAnahtari(dynamic kayit) {
    final ham = kayit is Map ? kayit['id'] : null;
    return '${_safeInt(ham) ?? ham}';
  }

  // ---------- siralama uygulayicilar ----------
  List<dynamic> _kategorileriDiz(List<dynamic> liste) =>
      KisiselDizilim.uygula<dynamic>(liste, _dizilim[KisiselDizilim.kategoriler], _kimlikAnahtari);

  /// Yalniz GERCEK bir kategori secili ve arama bosken (Tumu / favoriler / arama sonucu sirasi degismez).
  bool get _urunDizilimiUygulanir => _duzenlenebilirKategoriId != null && _searchQuery.isEmpty;

  int? get _duzenlenebilirKategoriId {
    final id = _selectedCategoryId;
    if (id == null || id == _TartiBarkod.favKategoriId) return null;
    return id;
  }

  List<dynamic> _urunleriDiz(List<dynamic> liste) {
    final kid = _duzenlenebilirKategoriId;
    if (kid == null || !_urunDizilimiUygulanir) return liste;
    return KisiselDizilim.uygula<dynamic>(liste, _dizilim[KisiselDizilim.urunler(kid)], _kimlikAnahtari);
  }

  /// Kategori hucresi: duzenlemede suruklenebilir, dokunma ACIK (kategori secilebilsin).
  Widget _kategoriHucresi(dynamic cat, List<String> sira, Widget child) =>
      _bolumdeDizilebilir(bolum: KisiselDizilim.kategoriler, oge: _kimlikAnahtari(cat), sira: sira, child: child);

  /// Urun karti: duzenlemede HER ZAMAN dokunmaya kapali; yalniz gercek kategori gorunumunde suruklenebilir.
  Widget _urunHucresi(Map<String, dynamic> product, List<String> sira, Widget child) {
    if (!_duzenleModu) return child;
    final kid = _duzenlenebilirKategoriId;
    if (kid == null || !_urunDizilimiUygulanir) return _kilitli(child);
    return _bolumdeDizilebilir(
        bolum: KisiselDizilim.urunler(kid), oge: _kimlikAnahtari(product), sira: sira, dokunmaKapali: true, child: child);
  }

  // ---------- islem paneli: GRUPLAR + gruplar arasi dugme yerlesimi ----------
  static const String _dugmeVeri = 'dugme|'; // suruklenen islem dugmesi: 'dugme|<anahtar>'
  static const String _grupVeri = 'gruplar|'; // suruklenen grup: 'gruplar|<anahtar>'

  /// Islem panelinin icerigi. Bu bilgisayara ozel: (1) gruplarin sirasi, (2) her dugmenin HANGI grupta
  /// durdugu, (3) grup icindeki sira. Dugmelerin gorunurlugu / yetkisi / onTap'i burada DEGISMEZ — widget'lar
  /// cagiranin urettigi haliyle yalniz YER degistirir. Normal modda bos grup cizilmez; duzenleme modunda
  /// bos grup ince bir "buraya birakin" alaniyla gorunur (dugme geri birakilabilsin).
  List<Widget> _gruplariDiz(List<_DugmeGrubu> gruplar) {
    final grupAnahtarlari = [for (final g in gruplar) g.anahtar];
    final widgetler = <String, Widget>{};
    final varsayilan = <String, List<String>>{for (final g in gruplar) g.anahtar: <String>[]};
    // Anahtarsiz ya da anahtari yinelenen dugme (olmamali): tasinamaz, kendi grubunda sonda kalir.
    final sabitler = <String, List<Widget>>{for (final g in gruplar) g.anahtar: <Widget>[]};
    for (final g in gruplar) {
      for (final w in g.dugmeler) {
        final k = _dugmeAnahtari(w);
        if (k == null || widgetler.containsKey(k)) {
          sabitler[g.anahtar]!.add(w);
        } else {
          widgetler[k] = w;
          varsayilan[g.anahtar]!.add(k);
        }
      }
    }
    final yer = KisiselDizilim.yerlestir(gruplar: grupAnahtarlari, varsayilan: varsayilan, dizilim: _dizilim);
    final dizili = KisiselDizilim.uygula<_DugmeGrubu>(gruplar, _dizilim[KisiselDizilim.gruplar], (g) => g.anahtar)
        .where((g) => _duzenleModu || yer[g.anahtar]!.isNotEmpty || sabitler[g.anahtar]!.isNotEmpty)
        .toList();
    final sira = [for (final g in dizili) g.anahtar];
    return [
      for (var i = 0; i < dizili.length; i++) ...[
        if (i > 0) SizedBox(height: dizili[i].ayracli && !_duzenleModu ? 14 : 12),
        _grupBlogu(dizili[i], sira, grupAnahtarlari, yer[dizili[i].anahtar]!, widgetler, sabitler[dizili[i].anahtar]!, ilk: i == 0),
      ],
    ];
  }

  Widget _grupBlogu(
    _DugmeGrubu g,
    List<String> grupSirasi,
    List<String> tumGruplar,
    List<String> dugmeSirasi,
    Map<String, Widget> widgetler,
    List<Widget> sabitler, {
    required bool ilk,
  }) {
    if (!_duzenleModu) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!g.ayracli)
            _buildActionGroupHeader(g.baslik)
          else if (!ilk) ...[
            // Iptal grubu basliksiz, ince cizgiyle ayrilir (en ustteyse cizgi gereksiz)
            Divider(color: Colors.grey[300], height: 1),
            const SizedBox(height: 10),
          ],
          _buildActionGrid([for (final k in dugmeSirasi) widgetler[k]!, ...sabitler]),
        ],
      );
    }
    final veri = '$_grupVeri${g.anahtar}';
    // Dugme birakma: [hedefDugme] verilirse onun yanina, verilmezse (baslik / bosluk / bos grup) grubun sonuna.
    void dugmeBirak(String v, String? hedefDugme) =>
        _dugmeTasi(v.substring(_dugmeVeri.length), g.anahtar, hedefDugme, dugmeSirasi, tumGruplar);
    final bos = dugmeSirasi.isEmpty && sabitler.isEmpty;
    final Widget icerik = bos
        ? Container(
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: const Text('Düğmeyi buraya bırakın',
                style: TextStyle(fontSize: _St.yaziXs, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
          )
        : _buildActionGrid([
            for (final k in dugmeSirasi)
              _dizilebilir(
                veri: '$_dugmeVeri$k',
                // Pasif (onTap == null) dugme de suruklenir: kilit yalniz dugmenin KENDI eylemini kapatir.
                kabulEder: (v) => v.startsWith(_dugmeVeri) && v != '$_dugmeVeri$k' && widgetler.containsKey(v.substring(_dugmeVeri.length)),
                birakildi: (v) => dugmeBirak(v, k),
                dokunmaKapali: true,
                child: widgetler[k]!,
              ),
            for (final w in sabitler) _kilitli(w),
          ]);
    Widget tutamac() => Container(
          constraints: const BoxConstraints(minHeight: 40),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Row(
            children: [
              const Icon(Icons.drag_indicator_rounded, size: 20, color: Color(0xFF2563EB)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(g.baslik,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: _St.yaziXs, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: Color(0xFF1E3A8A))),
              ),
            ],
          ),
        );
    return LayoutBuilder(
      key: ValueKey<String>('dz|$veri'),
      builder: (ctx, c) => DragTarget<String>(
        // Blok iki sey kabul eder: BASKA bir grup (grup sirasi) ya da bir DUGME (bu grubun sonuna).
        // Dugme bir dugmenin tam ustune birakilirsa icteki hedef once davranir (o dugmenin yanina).
        onWillAcceptWithDetails: (d) {
          final v = d.data;
          if (v.startsWith(_grupVeri)) return v != veri && grupSirasi.contains(v.substring(_grupVeri.length));
          return v.startsWith(_dugmeVeri) && widgetler.containsKey(v.substring(_dugmeVeri.length));
        },
        onAcceptWithDetails: (d) {
          final v = d.data;
          if (v.startsWith(_grupVeri)) {
            _dizilimTasi(KisiselDizilim.gruplar, grupSirasi, v.substring(_grupVeri.length), g.anahtar);
          } else {
            dugmeBirak(v, null);
          }
        },
        builder: (ctx, aday, red) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: aday.isNotEmpty ? const Color(0xFF2563EB) : Colors.transparent, width: 3),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (grupSirasi.length < 2)
                tutamac()
              else
                _suruklenir(
                  baglam: ctx,
                  veri: veri,
                  geriBildirim: SizedBox(width: c.maxWidth.isFinite ? c.maxWidth : 220, child: Opacity(opacity: 0.92, child: tutamac())),
                  suruklenirken: Opacity(opacity: 0.25, child: tutamac()),
                  child: Semantics(
                    hint: 'Grubun sırasını değiştirmek için basılı tutup sürükleyin',
                    child: _Titrek(tohum: g.anahtar.hashCode, child: tutamac()),
                  ),
                ),
              icerik,
            ],
          ),
        ),
      ),
    );
  }

  /// Dugmeyi [hedefGrup]a (gerekirse baska gruptan) tasir ve kaydeder.
  void _dugmeTasi(String suruklenen, String hedefGrup, String? hedefDugme, List<String> hedefGorunen, List<String> tumGruplar) {
    if (!_birakmaGecerli()) return;
    final yeni = KisiselDizilim.dugmeTasi(_dizilim,
        gruplar: tumGruplar, suruklenen: suruklenen, hedefGrup: hedefGrup, hedefDugme: hedefDugme, hedefGorunen: hedefGorunen);
    _yenile(() => _dizilim = yeni);
    KisiselDizilim.kaydet(_dizilim);
  }

  /// Surukleme tutamaci: FARE ile hemen (tikla-surukle), DOKUNMATIKTE 300 ms basili tutunca baslar
  /// (dokunmatikte listeyi kaydirma hareketi suruklemeye donusmesin). Ic ice iki surukleyici: her biri
  /// yalniz kendi aygit turunu dinler.
  Widget _suruklenir({
    required BuildContext baglam,
    required String veri,
    required Widget geriBildirim,
    required Widget suruklenirken,
    required Widget child,
  }) {
    final fb = Material(color: Colors.transparent, elevation: 8, borderRadius: BorderRadius.circular(12), child: geriBildirim);
    return _FareSuruklenir(
      data: veri,
      maxSimultaneousDrags: 1,
      onDragStarted: () => _surukleme.baslat(baglam),
      onDragUpdate: (d) => _surukleme.guncelle(d.globalPosition),
      onDragEnd: (_) => _surukleme.durdur(),
      onDraggableCanceled: (hiz, konum) => _surukleme.durdur(),
      feedback: fb,
      childWhenDragging: suruklenirken,
      child: _DokunmaSuruklenir(
        data: veri,
        maxSimultaneousDrags: 1,
        delay: const Duration(milliseconds: 300),
        onDragStarted: () => _surukleme.baslat(baglam),
        onDragUpdate: (d) => _surukleme.guncelle(d.globalPosition),
        onDragEnd: (_) => _surukleme.durdur(),
        onDraggableCanceled: (hiz, konum) => _surukleme.durdur(),
        feedback: fb,
        childWhenDragging: suruklenirken,
        child: child,
      ),
    );
  }

  /// Dugmenin kalici anahtari (metin degerli ValueKey). Etiket degisse de ('Mutfak • 3') anahtar sabittir.
  String? _dugmeAnahtari(Widget w) {
    final k = w.key;
    if (k is ValueKey<String> && k.value.isNotEmpty) return k.value;
    assert(false, 'Islem dugmesine dizilimAnahtari verilmeli (kisisel dizilim)');
    return null;
  }

  /// Dokunmaya ve klavye odagina kapali (Enter/Space ile de tetiklenmez).
  Widget _kilitli(Widget child) => ExcludeFocus(child: AbsorbPointer(child: child));

  /// Duzenleme modunda adisyon paneli: kalem secimi / adet / Tumunu Gor kapali, soluk.
  Widget _duzenlemedeKapali(Widget child) {
    if (!_duzenleModu) return child;
    return Opacity(opacity: 0.45, child: _kilitli(child));
  }

  /// Urun panelinin ustundeki kisa yonlendirme (yalniz duzenleme modunda).
  Widget _duzenlemeIpucu() {
    final String metin;
    if (_searchQuery.isNotEmpty) {
      metin = 'Arama sonuçları sıralanamaz. Aramayı temizleyip soldan bir kategori seçin.';
    } else if (_duzenlenebilirKategoriId == null) {
      metin = 'Ürünleri sıralamak için soldan bir kategori seçin. Kategoriler, sağdaki düğmeler ve grup başlıkları sürüklenerek taşınır (dokunmatikte önce basılı tutun).';
    } else {
      metin = 'Sürükleyip bırakmak istediğiniz yerin üzerine bırakın (dokunmatikte önce basılı tutun). Bitince "Bitti"ye basın.';
    }
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Row(
        children: [
          const Icon(Icons.open_with_rounded, size: 18, color: Color(0xFF2563EB)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(metin,
                style: const TextStyle(fontSize: _St.yaziS, fontWeight: FontWeight.w600, color: Color(0xFF1E3A8A))),
          ),
        ],
      ),
    );
  }

  // ---------- surukle-birak ----------
  /// Birakma islenebilir mi? Liste kendiliginden kaydi ve parmak hic oynamadiysa hedef bayattir
  /// (ekrandaki yer degil) -> tasima yapilmaz.
  bool _birakmaGecerli() {
    _surukleme.durdur();
    if (!mounted || !_duzenleModu) return false;
    return !_surukleme.kaydiVeParmakOynamadi;
  }

  void _dizilimTasi(String bolum, List<String> gorunenSira, String suruklenen, String hedef) {
    if (!_birakmaGecerli()) return;
    // Gorunmeyen ogelerin (pasif urun, gizli grup) kayitli yeri korunur.
    final yeni = KisiselDizilim.birlestirTasi(_dizilim[bolum], gorunenSira, suruklenen, hedef);
    _yenile(() => _dizilim = {..._dizilim, bolum: yeni});
    KisiselDizilim.kaydet(_dizilim); // her birakmada kaydedilir: ekran nasil kapanirsa kapansin sira kalir
    if (bolum.startsWith('urunler_')) _filterProducts();
  }

  /// Kategori / urun: ayni bolum icinde sira degistirme ('bolum|oge' verisi; baska bolum kabul edilmez).
  Widget _bolumdeDizilebilir({
    required String bolum,
    required String oge,
    required List<String> sira,
    required Widget child,
    bool dokunmaKapali = false,
  }) {
    if (!_duzenleModu) return child;
    // Tek ogeli listede tasinacak yer yok: yalniz kilit (gerekirse), surukleme/titreme kurulmaz.
    if (sira.length < 2 || !sira.contains(oge)) return dokunmaKapali ? _kilitli(child) : child;
    final veri = '$bolum|$oge';
    return _dizilebilir(
      veri: veri,
      kabulEder: (v) => v != veri && v.startsWith('$bolum|') && sira.contains(v.substring(bolum.length + 1)),
      birakildi: (v) => _dizilimTasi(bolum, sira, v.substring(bolum.length + 1), oge),
      dokunmaKapali: dokunmaKapali,
      child: child,
    );
  }

  /// Duzenleme modunda ogeyi titreyen, suruklenebilen ve uzerine birakilabilen hale getirir.
  /// [dokunmaKapali]: true ise ogenin kendi dokunma eylemi (urun ekle, adisyon kapat...) CALISMAZ;
  /// surukleme bundan ETKILENMEZ (kilit, surukleyicinin ICINDE durur) -> pasif dugme de tasinir.
  Widget _dizilebilir({
    required String veri,
    required bool Function(String veri) kabulEder,
    required void Function(String veri) birakildi,
    required Widget child,
    bool dokunmaKapali = false,
  }) {
    if (!_duzenleModu) return child;
    final govde = dokunmaKapali ? _kilitli(child) : child;
    return LayoutBuilder(
      key: ValueKey<String>('dz|$veri'),
      builder: (ctx, c) {
        final w = c.maxWidth.isFinite ? c.maxWidth : 120.0;
        final double? h = c.maxHeight.isFinite ? c.maxHeight : null;
        return DragTarget<String>(
          // Oge KENDI ustune birakilirsa birakmayi kendisi yutar (hicbir sey degismez). Yutmasaydi birakma
          // dis hedefe (grup blogu) duser ve dugme grubun sonuna atlardi.
          onWillAcceptWithDetails: (d) => d.data == veri || kabulEder(d.data),
          onAcceptWithDetails: (d) {
            if (d.data == veri) {
              _surukleme.durdur();
              return;
            }
            birakildi(d.data);
          },
          builder: (ctx, aday, red) {
            final uzerinde = aday.any((a) => a != veri);
            return _suruklenir(
              baglam: ctx,
              veri: veri,
              geriBildirim: SizedBox(width: w, height: h, child: Opacity(opacity: 0.92, child: _kilitli(child))),
              suruklenirken: Opacity(opacity: 0.25, child: _kilitli(child)),
              child: Semantics(
                hint: 'Sırasını değiştirmek için basılı tutup sürükleyin',
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  // foregroundDecoration: cerceve icerigi DARALTMAZ (kart olculeri duzenlemede de ayni).
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: uzerinde ? const Color(0xFF2563EB) : Colors.transparent,
                      width: 3,
                    ),
                  ),
                  child: _Titrek(tohum: veri.hashCode, child: govde),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ---------- baslik dugmeleri ----------
  Widget _duzenleDugmeleri() {
    // Dar ekranda (1024 px) baslik tasmasin: yazi yerine yalniz ikon (ipucu metniyle).
    final darEkran = MediaQuery.of(context).size.width < 1200;
    Widget kutu({required IconData ikon, required String yazi, required VoidCallback onTap, Color? renk, bool hepYazili = false}) {
      final dar = darEkran && !hepYazili;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Tooltip(
          message: yazi,
          child: Material(
            color: renk ?? Colors.white.withOpacity(0.2),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: _kBaslikKontrolYuk, // arama / barkod / kapat ile ayni yukseklik
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 64),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(ikon, color: Colors.white, size: 24, semanticLabel: dar ? yazi : null),
                        if (!dar) ...[
                          const SizedBox(width: 6),
                          Text(yazi, style: const TextStyle(color: Colors.white, fontSize: _St.yaziM, fontWeight: FontWeight.bold)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (!_duzenleModu) {
      // 13 Ara 2026 (Mustafa: "yetkiye gore"): yalniz panelde "Ekran Düzenle" yetkisi olan garsona gorunur.
      if (!_duzenleYetkisi) return const SizedBox.shrink();
      return kutu(ikon: Icons.edit_rounded, yazi: 'Düzenle', onTap: _duzenleAcKapa);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        kutu(ikon: Icons.restart_alt_rounded, yazi: 'Varsayılan', onTap: _dizilimVarsayilan),
        // 'Bitti' her ekranda yazili: ipucu ve barkod uyarisi "Bitti'ye basin" diyor.
        kutu(ikon: Icons.check_rounded, yazi: 'Bitti', onTap: _duzenleAcKapa, renk: const Color(0xFF16A34A), hepYazili: true),
      ],
    );
  }
}

/// iPhone ana ekranindaki gibi hafif titreme (yalniz gorsel). Sistemde "hareketi azalt" aciksa titremez.
class _Titrek extends StatefulWidget {
  final Widget child;
  final int tohum;
  const _Titrek({required this.child, required this.tohum});

  @override
  State<_Titrek> createState() => _TitrekState();
}

class _TitrekState extends State<_Titrek> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: Duration(milliseconds: 240 + (widget.tohum.abs() % 60)))
      ..value = (widget.tohum.abs() % 100) / 100.0
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeOf(context)?.disableAnimations == true) return widget.child;
    // RepaintBoundary: titreme her karede yalniz donusu yeniler, kartin icerigi yeniden cizilmez.
    return AnimatedBuilder(
      animation: _c,
      builder: (ctx, child) => Transform.rotate(angle: (_c.value - 0.5) * 0.04, child: child),
      child: RepaintBoundary(child: widget.child),
    );
  }
}

/// FARE: tikla-surukle ile HEMEN baslar (basili tutma beklemez). Dokunmatik bu surukleyiciyi tetiklemez.
class _FareSuruklenir extends Draggable<String> {
  const _FareSuruklenir({
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDraggableCanceled,
    super.onDragEnd,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) {
    return _FareSurukleTaniyici()..onStart = onStart;
  }
}

/// Fare icin surukleme taniyici: 8 px oynayinca baslar. (Flutter'in hazir "hemen" taniyicisi farede
/// 1 px'te basliyordu: duzenlemede kategoriye TIKLARKEN eldeki kucuk titreme suruklemeye donusurdu.)
class _FareSurukleTaniyici extends MultiDragGestureRecognizer {
  _FareSurukleTaniyici() : super(debugOwner: null, supportedDevices: const {PointerDeviceKind.mouse});

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _FareSurukleDurumu(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'fare surukle';
}

class _FareSurukleDurumu extends MultiDragPointerState {
  _FareSurukleDurumu(super.initialPosition, super.kind, super.gestureSettings);

  @override
  void checkForResolutionAfterMove() {
    if ((pendingDelta?.distance ?? 0) > 8) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) => starter(initialPosition);
}

/// DOKUNMATIK / kalem: basili tutunca baslar. Fare bu surukleyiciyi tetiklemez (o _FareSuruklenir'de).
class _DokunmaSuruklenir extends LongPressDraggable<String> {
  const _DokunmaSuruklenir({
    required super.child,
    required super.feedback,
    super.data,
    super.childWhenDragging,
    super.maxSimultaneousDrags,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDraggableCanceled,
    super.onDragEnd,
    super.delay,
  });

  @override
  DelayedMultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) {
    return DelayedMultiDragGestureRecognizer(
      delay: delay,
      supportedDevices: PointerDeviceKind.values.toSet()..remove(PointerDeviceKind.mouse),
    )..onStart = (Offset konum) {
        final d = onStart(konum);
        if (d != null && hapticFeedbackOnStart) HapticFeedback.selectionClick();
        return d;
      };
  }
}

