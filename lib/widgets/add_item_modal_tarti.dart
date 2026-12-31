// POS 1.7.13 — SATIS EKRANI: tartili urun, barkod okutma, "En Cok Tercih Edilenler", arama ayari.
// add_item_modal.dart'in PARCASI (ayni kutuphane): ana dosyada yalniz ince kancalar var, mantik burada.
// Kurallar saf servislerde: tarti_kurallari / barkod_cozucu / urun_arama (Web POS ile birebir, testli).
// FIS / YAZICI KODUNA DOKUNMAZ: tarti bilgisi yalniz kalem NOTU olarak tasinir.
part of 'add_item_modal.dart';

extension _TartiBarkod on _AddItemModalState {
  static const int favKategoriId = -1; // gercek kategori kimlikleri pozitif

  // ---------- ayarlar ----------
  Future<void> _satisAyarlariniYukle() async {
    var barkod = true, yalnizAd = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      barkod = prefs.getBool(StorageService.barkodAlaniKey) ?? true;
      yalnizAd = prefs.getBool(StorageService.yalnizAdAraKey) ?? true;
    } catch (_) {}
    var terazi = TeraziAyari.varsayilan;
    var favGoster = false;
    var favIds = <int>[];
    try {
      final db = LocalDbService();
      terazi = TeraziAyari.coz(await db.getCachedSettingJson('scale_barcode'));
      final f = await db.getCachedSettingJson('favorites');
      if (f is Map) {
        favGoster = TartiKurallari.truthy(f['flutter']);
        final l = f['product_ids'];
        if (l is List) favIds = l.map((x) => TartiKurallari.tamSayi(x)).whereType<int>().toList();
      }
    } catch (_) {}
    if (!mounted) return;
    _yenile(() {
      _barkodAlani = barkod;
      _yalnizAdAra = yalnizAd;
      _terazi = terazi;
      _favGoster = favGoster;
      _favIds = favIds;
    });
    _favIlkSecim();
  }

  // ---------- En Cok Tercih Edilenler ----------
  bool _urunAktif(dynamic p) => p is Map && (p['is_active'] == 1 || p['is_active'] == true);

  /// Paneldeki SIRAYLA, bu kasada satilabilir (listede, aktif) favori urunler.
  List<dynamic> _favListe() {
    if (!_favGoster || _favIds.isEmpty) return const [];
    final m = <int, dynamic>{};
    for (final p in _products) {
      final id = _safeInt(p['id']);
      if (id != null && _urunAktif(p)) m[id] = p;
    }
    return _favIds.map((id) => m[id]).where((p) => p != null).toList();
  }

  bool get _favAktif => _favListe().isNotEmpty;

  /// Uygulama acildiktan sonraki ILK satis ekraninda favoriler secili gelir; sonra bugunku gibi "Tumu".
  void _favIlkSecim() {
    if (_AddItemModalState._favIlkAcilisYapildi || !mounted || !_favAktif) return;
    _AddItemModalState._favIlkAcilisYapildi = true;
    if (_selectedCategoryId == null && _searchQuery.isEmpty) {
      _yenile(() => _selectedCategoryId = favKategoriId);
      _filterProducts();
    }
  }

  /// _filterProducts'in kaynak listesi: favori kategorisi seciliyse (ve arama bossa) favoriler.
  List<dynamic> _filtreKaynagi() {
    if (_selectedCategoryId == favKategoriId) {
      if (!_favAktif) return _products; // liste bosaldi -> Tumu gibi davran
      if (_searchQuery.isEmpty) return _favListe();
    }
    return _products; // favori + arama: TUM urunlerde ara (favori disi urun "yok" gorunmesin)
  }

  bool _kategoriUyar(dynamic p) {
    if (_selectedCategoryId == null || _selectedCategoryId == favKategoriId) return true;
    return _safeInt(p['category_id']) == _selectedCategoryId;
  }

  // ---------- urun karti ----------
  String _fiyatEtiketi(Map<String, dynamic> product) {
    final ham = product['flash_aktif'] == true ? '${VaryantFiyati.metin(_restaurantBasePrice(product))} TL'
        : '${(product['restaurant_price'] != null && product['restaurant_price'] != 0) ? product['restaurant_price'] : product['price'] ?? 0} TL';
    if (!TartiKurallari.gerekli(product)) return ham; // tartisiz: 1.7.12 ile AYNI metin
    final birim = (product['weigh_unit_name'] ?? '').toString();
    return birim.isEmpty ? ham : '$ham/$birim';
  }

  // ---------- barkod alani ----------
  Widget _barkodAlaniWidget() {
    return Container(
      width: 190,
      height: _kBaslikKontrolYuk, // 13 Ara 2026: arama / Duzenle / kapat ile ayni yukseklik ve hiza
      alignment: Alignment.center,
      margin: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.2),
        borderRadius: BorderRadius.circular(12),
      ),
      // cerceve on katmanda: ic olcu arama kutusuyla AYNI kalir (yazi ayni hizada)
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.75), width: 1.5),
      ),
      child: TextField(
        controller: _barkodCtrl,
        focusNode: _barkodOdak,
        autofocus: true,
        keyboardType: TextInputType.none, // dokunmatikte ekran klavyesi acilmasin; okuyucu klavye gibi yazar
        maxLength: 512,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Barkod okutun',
          counterText: '',
          hintStyle: TextStyle(color: Colors.white.withOpacity(0.7), fontSize: 14),
          prefixIcon: Icon(Icons.qr_code_scanner, color: Colors.white.withOpacity(0.85), size: 20),
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
        onEditingComplete: () {}, // odak birakilmasin: ekran klavyesi/yedek yol (donanim okuyucusu _barkodTus'ta islenir)
        onSubmitted: (v) {
          final kod = v.trim();
          _barkodCtrl.clear();
          if (kod.length >= 3) _okutmaEkle(kod);
          _barkodOdakla();
        },
      ),
    );
  }

  void _barkodOdakla() {
    if (!mounted || !_barkodAlani) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_barkodAlani || _tartiPencereAcik) return;
      if (ModalRoute.of(context)?.isCurrent != true) return; // ustte baska pencere var
      final pf = FocusManager.instance.primaryFocus;
      // kullanici baska bir kutuya yaziyorsa dokunma
      if (pf != null && pf != _barkodOdak && pf.context?.findAncestorWidgetOfExactType<EditableText>() != null) return;
      _barkodOdak.requestFocus();
    });
  }

  /// Arama kutusunda Enter: yazilan sey bir barkodsa urunu ekle (okuyucu arama kutusuna yazmis olabilir).
  void _aramaEnter(String v) {
    final kod = v.trim();
    if (kod.length < 3 || kod.length > 512) return;
    final r = BarkodCozucu.coz(kod, _products, _terazi);
    if (r.tip != BarkodTip.yok) {
      _searchController.clear();
      _onSearch('');
      _okutmaEkle(kod);
    } else if (RegExp(r'^\d{8,}$').hasMatch(kod)) {
      _showError('Barkod bulunamadı: $kod');
    }
  }

  // Odak bir metin kutusunda DEGILKEN okutulan kod (urun kartina dokunulduktan sonra okutma gibi).
  bool _barkodTus(KeyEvent e) {
    if (!mounted || (e is! KeyDownEvent && e is! KeyRepeatEvent) || _tartiPencereAcik) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false; // odeme/varyant/not penceresi acik
    final pf = FocusManager.instance.primaryFocus;
    final k = e.logicalKey;
    final simdi = DateTime.now().millisecondsSinceEpoch;
    if (_barkodAlani && pf == _barkodOdak) {
      // Tek karekodda birden cok terazi barkodu: odak birakilmadan, karakter dusmeden islenir (barkod_alan_girdisi.dart)
      final h = HardwareKeyboard.instance;
      final r = BarkodAlanGirdisi.isle(_barkodCtrl, _barkodTampon, k, e.character, simdi,
          degistirici: h.isControlPressed || h.isAltPressed || h.isMetaPressed);
      if (r.kod != null) _okutmaEkle(r.kod!);
      return r.yut;
    }
    if (e is! KeyDownEvent) return false;
    if (pf?.context?.findAncestorWidgetOfExactType<EditableText>() != null) return false; // insan/okuyucu kutuya yaziyor
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter || k == LogicalKeyboardKey.tab) {
      final r = _barkodTampon.bitir(simdi, tab: k == LogicalKeyboardKey.tab);
      if (r.kod != null && _barkodAlani) _okutmaEkle(r.kod!);
      return r.yut; // okuyucunun Enter'i son dokunulan urunu/dugmeyi TIKLAMASIN
    }
    if (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isAltPressed || HardwareKeyboard.instance.isMetaPressed) return false;
    final c = e.character;
    if (c != null && c.length == 1 && c.codeUnitAt(0) >= 32) _barkodTampon.karakter(c, simdi);
    return false;
  }

  void _tartiBaslat() => HardwareKeyboard.instance.addHandler(_barkodTusIsleyici);

  void _tartiKapat() {
    HardwareKeyboard.instance.removeHandler(_barkodTusIsleyici);
    _barkodCtrl.dispose();
    _barkodOdak.dispose();
  }

  // ---------- okutma kuyrugu: art arda okutmalar SIRAYLA, hicbiri sessizce dusmez ----------
  void _okutmaEkle(String kod) {
    if (_duzenlemedeOkutmaEngeli()) return; // 13 Ara 2026: dizilim duzenlenirken okutulan barkod urun EKLEMEZ
    final tid = widget.ticketId;
    final mesajci = ScaffoldMessenger.maybeOf(context); // ekran yeniden kurulsa da uyari gosterebilmek icin
    _okutmaBekleyen++;
    _okutmaKuyrugu = _okutmaKuyrugu.then((_) async {
      try {
        await _okutmaIsle(kod, tid, mesajci);
      } catch (e) {
        _showError('Eklenemedi, tekrar okutun: $kod');
        LogService().logAction('Barkod okutma hatasi', details: {'kod': kod, 'hata': e.toString()});
      } finally {
        _okutmaBekleyen--;
        if (mounted) _yenile(() {});
      }
    });
    if (mounted) _yenile(() {});
  }

  Future<void> _okutmaKuyrugunuBekle() async {
    if (_okutmaBekleyen <= 0) return;
    await _okutmaKuyrugu;
  }

  Future<void> _okutmaIsle(String kod, int ticketIdAninda, ScaffoldMessengerState? mesajci) async {
    // Ekran degistiyse (hizli satista yeni adisyon, kapanis) okutma YENI adisyona EKLENMEZ; kasiyere soylenir.
    void eklenmedi() {
      LogService().logAction('Okutma eklenmedi (ekran degisti)', details: {'kod': kod});
      try {
        _posBildirimMesajciyla(mesajci, 'Okutma eklenmedi (ekran değişti), tekrar okutun: $kod', Colors.red);
      } catch (_) {}
    }

    if (!mounted || widget.ticketId != ticketIdAninda || _sahiplikKapaniyor) {
      eklenmedi();
      return;
    }
    // onceki eklemenin kaydi bitsin (en cok 8 sn)
    var bekleme = 0;
    while (widget.apiService.bekleyenUrunKaydi > 0 && bekleme < 8000) {
      await Future.delayed(const Duration(milliseconds: 60));
      bekleme += 60;
    }
    // beklerken ekran kapandi ya da odeme/iptal/not penceresi acildi -> EKLEME (Web POS ile ayni kural)
    if (!mounted || widget.ticketId != ticketIdAninda || ModalRoute.of(context)?.isCurrent != true) {
      eklenmedi();
      return;
    }
    await _fiyatlariGuncelle(); // indirimli saat tam bu an bitmis olabilir: etiket/varyant barkodu guncel fiyatla eklensin
    if (!mounted || widget.ticketId != ticketIdAninda || _sahiplikKapaniyor) {
      eklenmedi();
      return;
    }
    final r = BarkodCozucu.coz(kod, _products, _terazi);
    switch (r.tip) {
      case BarkodTip.yok:
        _showError('Barkod bulunamadı: $kod');
        break;
      case BarkodTip.teraziYok:
        _showError('Terazi kodu ${r.plu} hiçbir tartılı üründe yok');
        break;
      case BarkodTip.terazi:
        if ((r.miktar ?? 0) < 1) {
          _showError('Etiketteki miktar geçersiz');
        } else {
          await _tartiliEkle(Map<String, dynamic>.from(r.urun!), r.miktar!, false);
        }
        break;
      case BarkodTip.urun:
        // elle dokunmakla AYNI yol (tartiliysa pencere; combo/varyant ekrani gerekiyorsa acilir)
        await _addProductDirectly(Map<String, dynamic>.from(r.urun!));
        break;
      case BarkodTip.varyant:
        await _varyantBarkoduEkle(Map<String, dynamic>.from(r.urun!), Map<String, dynamic>.from(r.varyant!));
        break;
    }
    _barkodOdakla();
  }

  /// Varyant barkodu: kasada o varyanti ELLE secmekle birebir ayni satir (ad, not, fiyat) -> fis de ayni.
  /// Urun combo / coklu secim / icerik gerektiriyorsa secim ekrani acilir (elle dokunmakla ayni yol).
  Future<void> _varyantBarkoduEkle(Map<String, dynamic> product, Map<String, dynamic> variant) async {
    final cokluYaDaOzel = _comboIsActive(product) ||
        _posCokluVaryant(product) ||
        _urunGrupluVaryantli(product) ||
        _urunIcerikleri(product).isNotEmpty;
    if (cokluYaDaOzel) {
      await _addProductDirectly(product);
      return;
    }
    final productName = product['name']?.toString() ?? '';
    final basePrice = _restaurantBasePrice(product);
    final mod = _variantModifier(variant);
    final vname = variant['name']?.toString() ?? '';
    final label = mod != 0 ? '$vname (${mod > 0 ? '+' : ''}${VaryantFiyati.metin(mod)}TL)' : vname;
    await _addProductWithPrice(product, '$productName ($label)', basePrice + mod, variantNote: label);
  }

  // ---------- tartili urun ----------
  Future<void> _tartiAc(Map<String, dynamic> product) async {
    if (_tartiPencereAcik || !mounted) return;
    if (!_hasPermission('add_item')) {
      _showError('Urun ekleme yetkiniz yok');
      return;
    }
    _tartiPencereAcik = true;
    TartiSonuc? s;
    try {
      final theme = Provider.of<ThemeProvider>(context, listen: false);
      s = await tartiPenceresiAc(
        context,
        urun: product,
        anaRenk: theme.primaryColor,
        coz: (kod) => BarkodCozucu.coz(kod, _products, _terazi),
      );
    } finally {
      _tartiPencereAcik = false;
    }
    if (!mounted || s == null) {
      _barkodOdakla();
      return;
    }
    if (s.baskaKod != null) {
      _okutmaEkle(s.baskaKod!); // pencere acikken baska urun okutuldu
      return;
    }
    if (await _secimFiyatiEskidi(product)) { _barkodOdakla(); return; }
    await _tartiliEkle(product, s.miktar!, s.elle);
    _barkodOdakla();
  }

  Future<void> _tartiliEkle(Map<String, dynamic> product, int miktar, bool elle) async {
    final productId = _safeInt(product['id']);
    if (productId == null || !mounted) return;
    if (!_hasPermission('add_item')) {
      _showError('Urun ekleme yetkiniz yok');
      return;
    }
    final factor = TartiKurallari.carpan(product);
    final baz = TartiKurallari.bazFiyat(product);
    final fiyat = TartiKurallari.fiyat(baz, miktar, factor);
    final not = TartiKurallari.tartiNotu(product, miktar);
    final ad = product['name']?.toString() ?? '';
    final tempId = -DateTime.now().microsecondsSinceEpoch;
    final skipPosPrint = TartiKurallari.truthy(product['skip_pos_print']);
    _yenile(() {
      _ticketItems.add({
        'id': tempId,
        'product_id': productId,
        'product_name': ad,
        'unit_price': fiyat,
        'quantity': 1,
        'status': 'active',
        'printed': 0,
        'notes': not,
        'extras': const [],
        'skip_pos_print': skipPosPrint,
        'weigh_amount': miktar,
        'weigh_factor': factor,
        'weigh_manual': elle,
      });
      _selectedItemId = PosOtoSecim.eklemede(mevcut: _selectedItemId, tempId: tempId, secilsin: true);
      _vurgula(tempId);
    });
    Map<String, dynamic> yanit;
    try {
      yanit = await widget.apiService.addTicketItem(
        ticketId: widget.ticketId,
        productId: productId,
        productName: ad,
        unitPrice: fiyat,
        quantity: 1,
        notes: not, // cevrimici istekte GONDERILMEZ (sunucu uretir); cevrimdisi yerel satir + kuyrukta kullanilir
        waiterId: widget.waiterId,
        clientTempId: tempId,
        weighAmount: miktar,
        weighFactor: factor,
        weighManual: elle,
      );
    } catch (e) {
      if (mounted) {
        _yenile(() => _ticketItems.removeWhere((i) => _safeInt(i['id']) == tempId));
        _showError('Ürün eklenemedi: $e');
        _loadTicketItems();
      }
      return;
    }
    widget.onItemAdded();
    if (!mounted) return;
    if (yanit['success'] != true) {
      // sunucu is kurali reddi (elle giris kapali, sinir, urun artik tartili degil...) — kuyruga DUSMEZ
      _yenile(() {
        _ticketItems.removeWhere((i) => _safeInt(i['id']) == tempId);
        if (_selectedItemId == tempId) _selectedItemId = null;
      });
      _showError(yanit['error']?.toString() ?? 'Ürün eklenemedi');
      _urunleriTazele();
      return;
    }
    int? realId = _safeInt(yanit['item_id']) ?? _safeInt(yanit['id']);
    final item = yanit['item'];
    if (realId == null && item is Map) realId = _safeInt(item['id']);
    double? sunucuFiyat;
    String? sunucuNot;
    if (item is Map) {
      if (item['unit_price'] != null) sunucuFiyat = _safeDouble(item['unit_price']);
      if (item['notes'] != null) sunucuNot = item['notes'].toString();
    }
    _yenile(() {
      final idx = _ticketItems.indexWhere((i) => _safeInt(i['id']) == tempId);
      if (idx >= 0) {
        final m = Map<String, dynamic>.from(_ticketItems[idx]);
        if (realId != null && realId != 0) m['id'] = realId;
        if (sunucuFiyat != null) m['unit_price'] = sunucuFiyat;
        if (sunucuNot != null) m['notes'] = sunucuNot;
        _ticketItems[idx] = m;
      }
      if (realId != null && realId != 0) {
        _selectedItemId = PosOtoSecim.syncSonrasi(mevcut: _selectedItemId, tempId: tempId, realId: realId);
        if (_vurguId == tempId) _vurguId = realId;
      }
    });
    final mik = '${TartiKurallari.miktarMetni(miktar, factor)} ${(product['weigh_unit_name'] ?? '').toString()}';
    if (sunucuFiyat != null && (sunucuFiyat - fiyat).abs() > 0.005) {
      _showError('Ürün fiyatı güncellenmiş: satır ₺${TartiKurallari.tl(sunucuFiyat)} olarak eklendi '
          '(ekranda ₺${TartiKurallari.tl(fiyat)} görünüyordu). Ürün listesi yenilendi.');
      _urunleriTazele();
    } else {
      _showSuccess('$ad $mik eklendi');
    }
  }

  void _urunleriTazele() {
    widget.apiService.getProducts().then((prods) {
      if (mounted && prods.isNotEmpty) {
        _products = prods;
        _filterProducts();
      }
    }).catchError((_) {});
  }

  // ---------- hizli satis: adisyon baska kasaya alindi mi ----------
  /// Hizli satis adisyonu yalniz sahibi kasada devam eder. Baska bir kasa "Bu kasaya al" dediyse bu ekran
  /// bir sonraki yenilemede fark eder, kasiyere soyler ve kapanir (iki kasa ayni adisyona yazmasin).
  /// Donus true = adisyon baska kasaya alinmis: bayrak kalkar, uyari ARKADA acilir (cagiran pencereyi beklemez).
  Future<bool> _hizliSatisSahiplikKontrol(Map<String, dynamic> ticket) async {
    if (!widget.quickSale) return false;
    if (_sahiplikKapaniyor) return true;
    try {
      final acan = ticket['opened_by_device']?.toString();
      final prefs = await SharedPreferences.getInstance();
      final buKasa = prefs.getString('pos_device_display_name');
      if (!QuickSaleRules.baskaKasadaAcik(openedByDevice: acan, buKasa: buKasa)) return false;
      if (!mounted) return false;
      if (_sahiplikKapaniyor) return true;
      _sahiplikKapaniyor = true;
      LogService().logAction('Hizli satis adisyonu baska kasaya alinmis, ekran kapaniyor', details: {'acan': acan, 'bu_kasa': buKasa});
      _posDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Adisyon başka kasaya alındı'),
          content: Text('Bu hızlı satış adisyonu $acan kasasına alındı. Satışa o kasadan devam edilir; bu ekran kapanacak.',
              style: const TextStyle(fontSize: 15)),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Tamam'))],
        ),
      ).then((_) {
        if (mounted) widget.onClose();
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------- gorunum yardimcilari ----------
  /// Tek tip rozet (IKRAM turuncu, ZAYI kirmizi, TARTILI mavi, mutfaga gitmeyen gri...).
  Widget _rozet(String metin, Color renk, {IconData? ikon, bool kucuk = false}) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: kucuk ? 6 : 8, vertical: 2),
      decoration: BoxDecoration(color: renk, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (ikon != null) ...[
          Icon(ikon, size: kucuk ? 10 : 12, color: Colors.white),
          SizedBox(width: kucuk ? 3 : 4),
        ],
        Text(metin,
            style: TextStyle(color: Colors.white, fontSize: kucuk ? 9 : 11, fontWeight: FontWeight.bold, letterSpacing: kucuk ? 0.3 : 0)),
      ]),
    );
  }

  static const List<Color> _kategoriPaleti = [
    Color(0xFF2563EB), Color(0xFF16A34A), Color(0xFFEA580C), Color(0xFF7C3AED), Color(0xFFDB2777),
    Color(0xFF0891B2), Color(0xFFCA8A04), Color(0xFFDC2626), Color(0xFF4F46E5), Color(0xFF059669),
  ];

  /// Kategoriye sabit bir renk (kimlikten turetilir; ayni kategori her zaman ayni renk).
  Color _kategoriRengi(dynamic categoryId) {
    final id = _safeInt(categoryId) ?? 0;
    return _kategoriPaleti[id.abs() % _kategoriPaleti.length];
  }

  /// Tartili kalemin ana birim adi: once urun listesinden, yoksa nottaki tarti metninden ("0,780 Kg x ...").
  String _tartiBirimi(Map<String, dynamic> item) {
    final pid = _safeInt(item['product_id']);
    for (final p in _products) {
      if (_safeInt(p['id']) == pid) {
        final b = (p['weigh_unit_name'] ?? '').toString();
        if (b.isNotEmpty) return b;
        break;
      }
    }
    final m = RegExp(r'^[\d.,]+\s+(\S+)\s+x\s').firstMatch(TartiKurallari.notAyir(item['notes']?.toString()).tarti);
    return m?.group(1) ?? '';
  }

  // ---------- tartili kalem kilidi / not ----------
  bool _tartiliKalem(Map<String, dynamic>? item) => item != null && item['weigh_amount'] != null;
}
