#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <fstream>
#include <ctime>

#include "flutter_window.h"
#include "utils.h"

// 15 May 2026 v1.4.1 — Diagnostic logging
// Cikti: %TEMP%\syncresto_startup.log
static std::ofstream g_log;
static void OpenLog() {
  char temp[MAX_PATH] = {0};
  if (::GetTempPathA(MAX_PATH, temp) > 0) {
    std::string path = std::string(temp) + "syncresto_startup.log";
    g_log.open(path, std::ios::out | std::ios::app);
    if (g_log.is_open()) {
      time_t t = time(nullptr);
      struct tm tm_info;
      char buf[64] = {0};
      if (localtime_s(&tm_info, &t) == 0) {
        strftime(buf, sizeof(buf), "%Y-%m-%d %H:%M:%S", &tm_info);
      }
      g_log << "\n=== SyncResto POS startup " << buf << " ===\n";
      g_log.flush();
    }
  }
}
static void Log(const char* msg) {
  if (g_log.is_open()) { g_log << msg << "\n"; g_log.flush(); }
}

// 13 Ara 2026 TEK KOPYA (Mustafa: "program pc'de 1 kez acilsin, tekrar acilirsa ekrana mevcut acik gelsin").
// Iki kopya ayni SQLite/kuyruk/yazici uzerinde calisirsa cift fis ve kuyruk yarisi olur.
// Kural: oturum basina adli mutex. Mutex baskasindaysa acik pencere one getirilir ve bu kopya kapanir.
// - Ilk kopya penceresini henuz acmadiysa (cift tik) ya da kapanirken (guncelleyici taskkill, cokme raporu
//   gonderimi) pencere yoksa: en fazla 10 sn beklenir; pencere cikarsa one getirilir, mutex birakilirsa
//   bu kopya NORMAL acilir. 10 sn sonunda hala pencere yok + mutex bosalmadiysa (asili kalmis surec) program
//   YINE acilir: kasanin hic acilamamasi, nadir cift kopyadan daha kotu (gunluge yazilir).
// - Surec olurse/cokerse Windows mutex'i kendisi birakir; guncelleyici akisi (taskkill + 5 sn + start) etkilenmez.
static const wchar_t kTekKopyaMutex[] = L"Local\\SyncRestoPOS.TekKopya";
// Sinif adi win32_window.cpp kWindowClassName ile AYNI olmali (ozgun; baslik marka adina gore degisebilir diye
// baslikla aranmaz).
static const wchar_t kPencereSinifi[] = L"SYNCRESTO_POS_WINDOW";
static const wchar_t kPencereBasligi[] = L"SyncResto POS";

// Acik pencere DONMUSSA (Fable Y1): ikinci acilis onu "one getirip" kapanirsa kasa bir daha acilamazdi.
// Kasiyere sorulur; EVET -> ayni exe'den calisan donmus surec sonlandirilir, mutex beklenir, bu kopya acilir.
// HAYIR -> hicbir sey yapilmaz (donmus kopya cozulebilir; cift fis riskine girilmez).
static bool AyniExeMi(DWORD pid) {
  wchar_t benim[MAX_PATH] = {0};
  if (::GetModuleFileNameW(nullptr, benim, MAX_PATH) == 0) return false;
  HANDLE h = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!h) return false;
  wchar_t onun[MAX_PATH] = {0};
  DWORD n = MAX_PATH;
  BOOL ok = ::QueryFullProcessImageNameW(h, 0, onun, &n);
  ::CloseHandle(h);
  return ok && ::CompareStringOrdinal(benim, -1, onun, -1, TRUE) == CSTR_EQUAL;
}

// Donus: 0 = pencere yok, 1 = one getirildi (cik), 2 = donmus kopya sonlandirildi (mutex'i bekle ve ac),
//        3 = donmus, kullanici HAYIR dedi (cik)
static int AcikPencereyiOneGetir() {
  HWND acik = ::FindWindowW(kPencereSinifi, nullptr);
  if (!acik) return 0;
  // 3 deneme x 3 sn: ilk kopya henuz ACILIYORSA (motor yuklenirken pencere var ama mesaj islemiyor) yavas
  // PC'de yanlislikla "donmus" denmesin. Pencere bu arada kapanirsa (kopya cikiyor) donmus sayilmaz.
  bool canli = false;
  for (int deneme = 0; deneme < 3 && !canli; deneme++) {
    DWORD_PTR sonuc = 0;
    canli = ::SendMessageTimeoutW(acik, WM_NULL, 0, 0, SMTO_BLOCK, 3000, &sonuc) != 0;
    if (!canli && ::GetLastError() == ERROR_ACCESS_DENIED) canli = true;  // yetki farki (UIPI) = donmus DEGIL
    if (!canli && !::IsWindow(acik)) return 0;
  }
  if (!canli) {
    Log("[TK] acik pencere YANIT VERMIYOR");
    DWORD pid = 0;
    ::GetWindowThreadProcessId(acik, &pid);
    int secim = ::MessageBoxW(nullptr,
        L"SyncResto POS zaten acik ama yanit vermiyor.\n\nKapatilip yeniden acilsin mi?",
        kPencereBasligi, MB_YESNO | MB_ICONWARNING | MB_SETFOREGROUND | MB_TOPMOST);
    // Kutu acikken baska bir kopya donmus sureci zaten kapatmis olabilir (art arda tiklama) -> yeniden ara.
    if (!::IsWindow(acik)) return 0;
    if (secim != IDYES) return 3;
    if (pid && AyniExeMi(pid)) {
      HANDLE h = ::OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, pid);
      if (h) {
        BOOL bitti = ::TerminateProcess(h, 1);
        ::WaitForSingleObject(h, 5000);
        ::CloseHandle(h);
        if (bitti) {
          Log("[TK] donmus kopya sonlandirildi");
          return 2;
        }
      }
    }
    Log("[TK] donmus kopya sonlandirilamadi");
    ::MessageBoxW(nullptr, L"Donmus program kapatilamadi. Gorev Yoneticisi'nden 'SyncResto POS' kapatip tekrar acin.",
        kPencereBasligi, MB_OK | MB_ICONERROR | MB_SETFOREGROUND | MB_TOPMOST);
    return 3;
  }
  // Async: hedef pencere bu arada donarsa bu surec takilmasin.
  if (::IsIconic(acik)) {
    ::ShowWindowAsync(acik, SW_RESTORE);
  } else if (!::IsWindowVisible(acik)) {
    ::ShowWindowAsync(acik, SW_SHOW);
  }
  ::BringWindowToTop(acik);
  ::SetForegroundWindow(acik);
  return 1;
}

// Denetimsiz devam eden kopya kilidi YENIDEN almayi dener (sonraki acilislar bu kopyayi tanisin).
static HANDLE KilidiYenidenAl() {
  HANDLE m = ::CreateMutexW(nullptr, TRUE, kTekKopyaMutex);
  if (m && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    DWORD w = ::WaitForSingleObject(m, 0);
    if (w != WAIT_OBJECT_0 && w != WAIT_ABANDONED) Log("[TK] kilit yeniden alinamadi (baska surec tutuyor)");
  }
  return m;
}

// true = bu kopya devam etsin (mutex alindi ya da zorunlu acilis), false = cik.
static bool TekKopyaDenetimi(HANDLE* mutex_out) {
  HANDLE m = ::CreateMutexW(nullptr, TRUE, kTekKopyaMutex);
  if (m == nullptr) {
    // ERISIM REDDI = mutex VAR ama baska yetki seviyesinde (ilk kopya "yonetici olarak" acilmis).
    if (::GetLastError() == ERROR_ACCESS_DENIED) {
      for (int i = 0; i < 50; i++) {
        int d = AcikPencereyiOneGetir();
        if (d == 1 || d == 3) {
          Log("[TK] (yonetici kopyasi) one getirildi, bu kopya kapaniyor");
          return false;
        }
        if (d == 2) {
          Log("[TK] (yonetici kopyasi) donmus kopya kapatildi -> devam");
          *mutex_out = KilidiYenidenAl();
          return true;
        }
        ::Sleep(200);
      }
    }
    Log("[TK] CreateMutex basarisiz -> denetimsiz devam");
    return true;
  }
  if (::GetLastError() != ERROR_ALREADY_EXISTS) {
    *mutex_out = m;
    Log("[TK] ilk kopya");
    return true;
  }
  // Mutex baskasinda. CreateMutexW(TRUE) zaten varsa SAHIPLIK VERMEZ -> asagida beklenir.
  for (int i = 0; i < 50; i++) {            // 50 x 200 ms = 10 sn
    int d = AcikPencereyiOneGetir();
    if (d == 1 || d == 3) {
      Log("[TK] acik kopya one getirildi, bu kopya kapaniyor");
      ::CloseHandle(m);
      return false;
    }
    // d == 2: donmus kopya az once sonlandirildi -> mutex birakilmis olmali (WAIT_ABANDONED), 5 sn bekle.
    DWORD w = ::WaitForSingleObject(m, d == 2 ? 5000 : 200);
    if (w == WAIT_OBJECT_0 || w == WAIT_ABANDONED) {
      *mutex_out = m;
      Log("[TK] onceki kopya kapandi, bu kopya aciliyor");
      return true;
    }
  }
  Log("[TK] 10 sn: pencere yok + mutex bosalmadi (asili surec?) -> yine de aciliyor");
  ::CloseHandle(m);
  *mutex_out = KilidiYenidenAl();
  return true;
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  OpenLog();
  Log("[1] wWinMain entry");

  HANDLE tek_kopya = nullptr;  // surec boyunca ACIK tutulur (kapatilmaz)
  if (!TekKopyaDenetimi(&tek_kopya)) {
    return EXIT_SUCCESS;
  }

  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }
  Log("[2] AttachConsole done");

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  Log("[3] CoInitializeEx done");

  flutter::DartProject project(L"data");
  Log("[4] DartProject created");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // 15 May 2026 v1.4.0 fix: Eski GPU driver'lari (Intel HD 2014-2016 modeller)
  // D3D11 ile crash ediyor — flutter_windows.dll 0xc0000005 ACCESS_VIOLATION.
  // POS UI 3D olmadigindan software rendering varsayilan ACIK.
  char env_buf[64];
  size_t env_len = 0;
  bool disable_sw = (getenv_s(&env_len, env_buf, sizeof(env_buf), "FLUTTER_DISABLE_SW_RENDER") == 0
                     && env_len > 0 && env_buf[0] == '1');
  if (!disable_sw) {
    command_line_arguments.push_back("--enable-software-rendering");
    Log("[5] software rendering enabled");
  } else {
    Log("[5] hardware rendering (env override)");
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));
  Log("[6] entrypoint args set");

  FlutterWindow window(project);
  Log("[7] FlutterWindow object created");

  // 15 May 2026 v1.4.3: Pencere ekrana otomatik sigsin
  // Onceki sorun: 1024x768 ekranda 1280x720 sigmiyordu, beyaz ekran kaliyordu
  // SystemParametersInfo ile working area al (taskbar haric kullanilabilir alan)
  RECT work_area = {0};
  ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0);
  int work_w = work_area.right - work_area.left;
  int work_h = work_area.bottom - work_area.top;

  // POS UI ekranin %95'i (kucuk ve buyuk her ekranda dolu gozuksun)
  int win_w = (int)(work_w * 0.95);
  int win_h = (int)(work_h * 0.95);
  // Cok kucuk ekranlarda (800x600 alti — POS tabletleri) tam kapla
  if (work_w < 1024) win_w = work_w;
  if (work_h < 768)  win_h = work_h;
  // Minimum guvenli boyut
  if (win_w < 800) win_w = 800;
  if (win_h < 600) win_h = 600;

  // Working area'da ortala
  int x = work_area.left + (work_w - win_w) / 2;
  int y = work_area.top  + (work_h - win_h) / 2;
  if (x < work_area.left) x = work_area.left;
  if (y < work_area.top)  y = work_area.top;

  Win32Window::Size size(win_w, win_h);
  Win32Window::Point origin(x, y);

  {
    char buf[200];
    snprintf(buf, sizeof(buf), "[8] workarea=%dx%d window=%dx%d origin=%d,%d", work_w, work_h, win_w, win_h, x, y);
    Log(buf);
  }

  if (!window.Create(kPencereBasligi, origin, size)) {
    Log("[X] window.Create() FAILED");
    ::MessageBoxW(nullptr, L"SyncResto POS: Pencere olusturulamadi.\nBu PC'de Flutter Windows desteklenmiyor olabilir.", L"SyncResto POS", MB_ICONERROR);
    return EXIT_FAILURE;
  }
  Log("[9] window.Create() OK");

  // 15 May 2026 v1.4.1: Pencereyi acik bir sekilde goster (Show implicit calismayabilir)
  HWND hwnd = window.GetHandle();
  if (hwnd) {
    ::ShowWindow(hwnd, SW_SHOWNORMAL);
    ::ShowWindow(hwnd, SW_RESTORE);
    ::SetForegroundWindow(hwnd);
    ::BringWindowToTop(hwnd);
    ::SetActiveWindow(hwnd);
    Log("[10] Show + Foreground done");
  } else {
    Log("[X] window.GetHandle() returned null");
    ::MessageBoxW(nullptr, L"SyncResto POS: Pencere handle alinamadi.", L"SyncResto POS", MB_ICONERROR);
  }

  window.SetQuitOnClose(true);
  Log("[11] message loop starting");

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  Log("[12] message loop exited");
  if (tek_kopya) {
    ::ReleaseMutex(tek_kopya);
    ::CloseHandle(tek_kopya);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
