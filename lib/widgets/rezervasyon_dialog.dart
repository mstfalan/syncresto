import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';

/// 21 Ara 2026 REZERVASYON (kasa): masa kartindaki "R - AD SOYAD - SAAT" rozeti,
/// kasadan rezervasyon olusturma (ad soyad + saat araligi) ve masadan kaldirma.
/// Veri: /api/pos/tables -> reservation_id / reservation_name / reservation_time.
/// Yetki: garson permissions['reservation'] == true (sunucu da ayrica dogrular).

const Color kRezervasyonRenk = Color(0xFF7C3AED);

int? rezervasyonId(Map<String, dynamic>? table) {
  final v = table?['reservation_id'];
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '');
}

/// "R - AD SOYAD - SAAT"; rezervasyon yoksa null. Uzun ad kisaltilir (rozet okunur kalsin).
String? rezervasyonEtiketi(Map<String, dynamic>? table) {
  if (rezervasyonId(table) == null) return null;
  var ad = (table?['reservation_name'] ?? '').toString().trim();
  if (ad.length > 24) ad = '${ad.substring(0, 23)}…';
  final saat = (table?['reservation_time'] ?? '').toString().trim();
  return ['R', if (ad.isNotEmpty) ad, if (saat.isNotEmpty) saat].join(' - ');
}

/// Kati: yalniz Map icinde reservation == true (veri yoksa KAPALI) ve cevrimici.
bool rezervasyonYetkisi(ApiService api, Map<String, dynamic>? waiter) {
  if (!api.isOnline) return false;
  final p = waiter?['permissions'];
  return p is Map && p['reservation'] == true;
}

void _bildir(BuildContext context, String mesaj, {bool hata = false}) {
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
    content: Text(mesaj),
    backgroundColor: hata ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
    behavior: SnackBarBehavior.floating,
  ));
}

String _iki(int n) => n.toString().padLeft(2, '0');
String _saatMetni(TimeOfDay t) => '${_iki(t.hour)}:${_iki(t.minute)}';

/// Kasadan olusturulan rezervasyon: sunucu kimligi + rozet metni.
class OlusanRezervasyon {
  final int id;
  final String etiket;
  const OlusanRezervasyon(this.id, this.etiket);
}

/// Ad soyad + saat araligi. Basarili olursa kimlik + rozet metni, aksi halde null.
Future<OlusanRezervasyon?> rezervasyonOlusturDialog(
  BuildContext context, {
  required ApiService api,
  required int tableId,
  required int waiterId,
  required String masaAdi,
}) async {
  final adCtrl = TextEditingController();
  // Varsayilan: simdi -> 2 saat sonra (bitis gecmiste kalmasin; sunucu gecmis bitisi reddeder).
  final simdi = TimeOfDay.now();
  TimeOfDay bas = TimeOfDay(hour: simdi.hour, minute: simdi.minute);
  TimeOfDay bit = TimeOfDay(hour: (simdi.hour + 2) % 24, minute: simdi.minute);
  String? hata;
  bool gonderiliyor = false;
  bool cakismaOnayi = false; // 21 Ara 2026: sunucu cakisma bildirdi -> ikinci basista "yine de olustur"
  int? yeniId;

  final sonuc = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
      Future<void> saatSec(bool baslangic) async {
        final s = await showTimePicker(
          context: ctx,
          initialTime: baslangic ? bas : bit,
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
        );
        if (s == null) return;
        setSt(() {
          if (baslangic) {
            bas = s;
          } else {
            bit = s;
          }
          hata = null;
          cakismaOnayi = false; // saat degisti -> cakisma yeniden denetlensin
        });
      }

      Widget saatKutusu(String etiket, TimeOfDay t, bool baslangic) => Expanded(
            child: InkWell(
              onTap: gonderiliyor ? null : () => saatSec(baslangic),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFDDD6FE), width: 1.5),
                  borderRadius: BorderRadius.circular(12),
                  color: const Color(0xFFF5F3FF),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(etiket, style: const TextStyle(fontSize: 12, color: Color(0xFF6D28D9), fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(_saatMetni(t), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF1E1B4B))),
                ]),
              ),
            ),
          );

      Future<void> kaydet() async {
        final ad = adCtrl.text.trim().replaceAll(RegExp(r'\s+'), ' ');
        if (ad.length < 2) {
          setSt(() => hata = 'Ad soyad girin');
          return;
        }
        if (bas == bit) {
          setSt(() => hata = 'Başlangıç ve bitiş saati aynı olamaz');
          return;
        }
        setSt(() {
          gonderiliyor = true;
          hata = null;
        });
        final r = await api.createReservation(
            tableId: tableId, waiterId: waiterId, ad: ad, baslangic: _saatMetni(bas), bitis: _saatMetni(bit), zorla: cakismaOnayi);
        if (!ctx.mounted) return;
        if (r['success'] == true) {
          final v = r['id'];
          yeniId = v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
          Navigator.of(ctx).pop(true);
        } else if (r['cakisma'] is Map && !cakismaOnayi) {
          final c = r['cakisma'] as Map;
          setSt(() {
            gonderiliyor = false;
            cakismaOnayi = true;
            hata = 'Bu masada saatleri çakışan rezervasyon var: ${c['ad'] ?? ''} (${c['saat'] ?? ''}). '
                'Yine de oluşturmak için "Yine de oluştur"a basın.';
          });
        } else {
          setSt(() {
            gonderiliyor = false;
            hata = (r['error'] ?? 'Kaydedilemedi').toString();
          });
        }
      }

      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: kRezervasyonRenk, borderRadius: BorderRadius.circular(6)),
            child: const Text('R', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text('Rezervasyon oluştur · $masaAdi', overflow: TextOverflow.ellipsis)),
        ]),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: adCtrl,
              autofocus: true,
              enabled: !gonderiliyor,
              maxLength: 120,
              textCapitalization: TextCapitalization.words,
              inputFormatters: [LengthLimitingTextInputFormatter(120)],
              decoration: InputDecoration(
                labelText: 'Ad soyad',
                counterText: '',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onSubmitted: (_) => kaydet(),
            ),
            const SizedBox(height: 14),
            Row(children: [
              saatKutusu('Başlangıç', bas, true),
              const SizedBox(width: 12),
              saatKutusu('Bitiş', bit, false),
            ]),
            const SizedBox(height: 8),
            const Text('Bugün için kaydedilir; masanın üstünde "R - Ad Soyad - Saat" olarak görünür.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            if (hata != null) ...[
              const SizedBox(height: 8),
              Text(hata!, style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w600)),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: gonderiliyor ? null : () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kRezervasyonRenk),
            onPressed: gonderiliyor ? null : kaydet,
            child: gonderiliyor
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(cakismaOnayi ? 'Yine de oluştur' : 'Kaydet'),
          ),
        ],
      );
    }),
  );
  var ad = adCtrl.text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (ad.length > 24) ad = '${ad.substring(0, 23)}…';
  final etiket = 'R - $ad - ${_saatMetni(bas)}–${_saatMetni(bit)}';
  // Kapanis animasyonu bitene kadar alan denetleyiciye dokunabilir -> bir kare sonra serbest birak.
  WidgetsBinding.instance.addPostFrameCallback((_) => adCtrl.dispose());
  if (sonuc != true) return null;
  if (context.mounted) _bildir(context, 'Rezervasyon oluşturuldu');
  return OlusanRezervasyon(yeniId ?? -1, etiket);
}

/// Onay sorar, sonra masadan kaldirir. Basarili olursa true.
Future<bool> rezervasyonKaldirDialog(
  BuildContext context, {
  required ApiService api,
  required int reservationId,
  required int waiterId,
  required String etiket,
}) async {
  final onay = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text('Rezervasyonu kaldır'),
      content: Text('$etiket\n\nRezervasyon bu masadan kaldırılacak. Panelde kaydı durur.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Vazgeç')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFDC2626)),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Kaldır'),
        ),
      ],
    ),
  );
  if (onay != true) return false;
  final r = await api.removeReservation(reservationId: reservationId, waiterId: waiterId);
  if (!context.mounted) return r['success'] == true;
  if (r['success'] == true) {
    _bildir(context, 'Rezervasyon masadan kaldırıldı');
    return true;
  }
  _bildir(context, (r['error'] ?? 'Kaldırılamadı').toString(), hata: true);
  return false;
}
