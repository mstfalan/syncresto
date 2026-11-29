// POS 1.7.13 — TEK AYARLAR EKRANI: Satis Ekrani · Fisler · Yazicilar · Cihaz ve Baglanti.
// Bugune kadar uc yerde daginikti (masalar menusu, yazici ayarlari ekrani, giris ekrani carki).
// Fis ayarlarinin yalniz YERI degisti: anahtarlari, varsayilanlari ve fis kodunun okudugu yer AYNI.
// Yazicilar bolumu mevcut PrinterSettingsScreen'in GOMULU halidir (liste/test/kaydet/ses kodu yerinde).
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../services/api_service.dart';
import '../services/ayar_kaynagi.dart';
import '../services/printer_service.dart';
import 'printer_settings_screen.dart';

enum AyarBolumu { satis, fisler, yazicilar, cihaz }

class AyarlarScreen extends StatefulWidget {
  final PrinterService printerService;
  final ApiService? apiService;
  final AyarBolumu baslangic;
  final VoidCallback? onLanSenkron;
  final VoidCallback? onOfflineVeriler;
  final VoidCallback? onApiKeyDegistir;
  const AyarlarScreen({
    super.key,
    required this.printerService,
    this.apiService,
    this.baslangic = AyarBolumu.satis,
    this.onLanSenkron,
    this.onOfflineVeriler,
    this.onApiKeyDegistir,
  });
  @override
  State<AyarlarScreen> createState() => _AyarlarScreenState();
}

class _AyarlarScreenState extends State<AyarlarScreen> {
  late AyarBolumu _bolum = widget.baslangic;
  final AyarKaynagi _k = AyarKaynagi.instance;
  String _surum = '';

  @override
  void initState() {
    super.initState();
    _k.addListener(_yenile);
    _k.baslat().then((_) => _yenile());
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _surum = 'v${i.version}');
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _k.removeListener(_yenile);
    super.dispose();
  }

  void _yenile() {
    if (mounted) setState(() {});
  }

  static const _bolumler = <AyarBolumu, (IconData, String)>{
    AyarBolumu.satis: (Icons.point_of_sale, 'Satış Ekranı'),
    AyarBolumu.fisler: (Icons.receipt_long, 'Fişler'),
    AyarBolumu.yazicilar: (Icons.print, 'Yazıcılar'),
    AyarBolumu.cihaz: (Icons.devices, 'Cihaz ve Bağlantı'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context, listen: false);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ayarlar'),
        backgroundColor: theme.primaryColor,
        foregroundColor: Colors.white,
      ),
      body: LayoutBuilder(builder: (context, c) {
        final dar = c.maxWidth < 760;
        final menu = _menu(theme, yatay: dar);
        final icerik = _icerik(theme);
        return dar
            ? Column(children: [menu, const Divider(height: 1), Expanded(child: icerik)])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 230,
                  decoration: BoxDecoration(color: Colors.grey[100], border: Border(right: BorderSide(color: Colors.grey[300]!))),
                  child: menu,
                ),
                Expanded(child: icerik),
              ]);
      }),
    );
  }

  Widget _menu(ThemeProvider theme, {required bool yatay}) {
    final dugmeler = _bolumler.entries.map((e) {
      final secili = e.key == _bolum;
      return Padding(
        padding: yatay ? const EdgeInsets.fromLTRB(6, 6, 0, 6) : const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Material(
          color: secili ? theme.primaryColor : Colors.white,
          borderRadius: BorderRadius.circular(8),
          elevation: secili ? 2 : 0.5,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _bolum = e.key),
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: secili ? theme.primaryColor : Colors.grey[300]!, width: secili ? 2 : 1),
              ),
              child: Row(mainAxisSize: yatay ? MainAxisSize.min : MainAxisSize.max, children: [
                Icon(e.value.$1, size: 20, color: secili ? Colors.white : Colors.grey[700]),
                const SizedBox(width: 10),
                Text(e.value.$2,
                    style: TextStyle(
                        color: secili ? Colors.white : Colors.grey[800],
                        fontSize: 14,
                        fontWeight: secili ? FontWeight.bold : FontWeight.w600)),
              ]),
            ),
          ),
        ),
      );
    }).toList();
    return yatay
        ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: dugmeler))
        : ListView(children: dugmeler);
  }

  Widget _icerik(ThemeProvider theme) {
    switch (_bolum) {
      case AyarBolumu.satis:
        return _kaydir([
          _kart(Icons.point_of_sale, 'Satış Ekranı', [
            _satir('show_images', 'Ürün görselleri', 'Açık: ürün kartlarında görsel gösterilir.'),
            _satir('variant_on_tap', 'Ürüne tıklayınca varyant seçimi açılsın',
                'Açık: varyantlı ürüne tıklayınca varyant penceresi açılır. '
                'Kapalı: ürün direkt sepete eklenir, varyant sağdaki "Varyant" butonundan seçilir.'),
            _satir('quick_sale_button', 'Hızlı Satış butonu (perakende)',
                'Açık: salon sekmelerinin başında HIZLI SATIŞ butonu görünür. Masa açmadan satış '
                'yapılır; ödeme alınınca ekran kapanmaz, yeni müşteri için aynı ekran açık kalır. '
                'Panelde Restoran (POS) → Salonlar bölümünde bir salonu "Hızlı Satış" olarak '
                'işaretlemeniz gerekir (her kasa için ayrı salon önerilir). Kapalı: buton yok.',
                ikon: const Icon(Icons.bolt, color: Color(0xFFF59E0B))),
            _satir('barcode_field', 'Barkod okutma alanı',
                'Açık: adisyon ekranında "Barkod okutun" alanı görünür ve okuyucu dinlenir. '
                'Kapalı: alan gizlenir; tartılı ürünün "Terazi etiketini okutun" penceresinde okutma yine çalışır.'),
            _satir('search_name_only', 'Aramada yalnız ürün adına bak',
                'Açık: ürün arama yalnız ürün adında arar. '
                'Kapalı: açıklama/içerik metninde geçen kelimeler de ürünü getirir.',
                son: true),
          ]),
          const SizedBox(height: 16),
          _kart(Icons.star, 'En Çok Tercih Edilenler', [
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 14),
              child: Text(
                'Bu liste panelden yönetilir (İşletme › POS Ayarları): ürünler orada seçilir ve sıralanır, '
                'kasada kategorilerin en başında ayrı bir kategori olarak görünür.\n'
                'Şu an: ${_k.favGoster ? 'açık' : 'kapalı'} · ${_k.favAdet} ürün',
                style: TextStyle(fontSize: 13, color: Colors.grey[700], height: 1.4),
              ),
            ),
          ]),
        ]);
      case AyarBolumu.fisler:
        return _kaydir([
          _kart(Icons.receipt_long, 'Fişler', [
            _satir('cash_waiter_time', 'Kasa fişinde garson + saat göster',
                'Açık: adisyon ve hesap kapanış fişinde her kalemin yanında (fiyattan önce, '
                'küçük yazı) o kalemi giren garson ve giriş saati yazar. Kapalı: eskisi gibi.'),
            _satir('kitchen_waiter_time', 'Mutfak fişinde garson + saat göster',
                'Açık: mutfak fişinde her kalemin en sağında (küçük yazı) o kalemi giren garson '
                've giriş saati yazar. Hangi siparişi kim ne zaman girdi görürsünüz. Kapalı: eskisi gibi.'),
            _satir('kitchen_group_titles', 'Mutfak fişinde grup başlıklarını göster',
                'Açık: çoklu seçimli üründe seçimler grup adının (ör. "1. Yan Ürün", "2. Yan Ürün") '
                'altında yazılır. Sadece 2. grubu seçtiğinizde mutfak 1. grubu sanmaz. Kapalı: eskisi gibi düz liste.'),
            _satir('print_time', 'Fişte basım zamanını göster',
                'Açık: mutfak fişinde "Ürün Girişi" (ürünün girildiği saat) altına "Fiş Basım" '
                '(fişin çıktığı an) ayrı satır yazar. Ürün 10\'da girilip fiş 12\'de basıldıysa '
                'ikisi net ayrılır. Kapalı: sadece Ürün Girişi yazar.'),
            _satir('failed_print_popup', 'Çıkmayan fiş uyarısı otomatik açılsın',
                'Açık: yazıcı denemeleri tükenip mutfak fişi çıkmazsa bu kasada uyarı '
                'penceresi otomatik açılır (tekrar yazdırabilirsiniz). '
                'Kapalı: sadece sağ üstteki uyarı simgesinden görülür.',
                son: true),
          ]),
        ]);
      case AyarBolumu.yazicilar:
        return PrinterSettingsScreen(printerService: widget.printerService, apiService: widget.apiService, gomulu: true);
      case AyarBolumu.cihaz:
        return _kaydir([
          _kart(Icons.devices, 'Cihaz ve Bağlantı', [
            if (widget.onLanSenkron != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.wifi_tethering, color: theme.primaryColor),
                title: const Text('LAN Senkron Ayarları'),
                subtitle: const Text('Aynı ağdaki kasalarla masa paylaşımı'),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onLanSenkron,
              ),
            if (widget.onOfflineVeriler != null) ...[
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.cloud_sync, color: theme.primaryColor),
                title: const Text('Offline Veriler'),
                subtitle: const Text('İnternet yokken girilen ve gönderilmeyi bekleyen kayıtlar'),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onOfflineVeriler,
              ),
            ],
            if (widget.onApiKeyDegistir != null) ...[
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.vpn_key, color: Color(0xFF6B7280)),
                title: const Text('API Key Değiştir'),
                subtitle: const Text('Bu kasayı başka bir işletmeye bağlar'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.pop(context); // once Ayarlar kapanir; onay penceresi alttaki ekranda acilir
                  widget.onApiKeyDegistir!();
                },
              ),
            ],
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.info_outline, color: Colors.grey[600]),
              title: const Text('Sürüm'),
              subtitle: Text(_surum.isEmpty ? '—' : _surum),
            ),
          ]),
        ]);
    }
  }

  Widget _kaydir(List<Widget> c) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: c),
      );

  // Mevcut "POS Davranisi" kartiyla ayni gorunum (Card + ikonlu baslik + SwitchListTile + ayirici)
  Widget _kart(IconData ikon, String baslik, List<Widget> satirlar) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Row(children: [
                Icon(ikon, size: 18, color: Colors.grey[700]),
                const SizedBox(width: 8),
                Text(baslik, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.grey[700])),
              ]),
            ),
            ...satirlar,
          ]),
        ),
      );

  Widget _satir(String ad, String baslik, String aciklama, {Widget? ikon, bool son = false}) {
    final ozel = _k.kasayaOzel(ad);
    final panel = _k.panelVarsayilani(ad);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: ikon,
        title: Text(baslik),
        subtitle: Text(aciklama),
        value: _k.deger(ad),
        onChanged: _k.hazir ? (v) => _k.kasaDegistir(ad, v) : null,
      ),
      Padding(
        padding: EdgeInsets.only(left: ikon != null ? 56 : 0, bottom: 8),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: ozel ? const Color(0xFFFFF3E0) : Colors.grey[200],
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(ozel ? 'Bu kasaya özel' : 'Panel varsayılanı',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ozel ? const Color(0xFFB45309) : Colors.grey[700])),
          ),
          if (ozel)
            TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              onPressed: () => _k.panelVarsayilaninaDon(ad),
              child: Text('Panel varsayılanına dön${panel == null ? '' : ' (panelde: ${panel ? 'Açık' : 'Kapalı'})'}', style: const TextStyle(fontSize: 12)),
            ),
        ]),
      ),
      if (!son) const Divider(height: 1),
    ]);
  }
}
