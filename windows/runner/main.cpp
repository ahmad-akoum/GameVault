#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"
#include <algorithm>
#include <filesystem>

namespace {
// Coordinate before Flutter opens. LocalStore still locks the actual vault.
struct Instance {
  std::wstring key;
  HANDLE mutex = nullptr;
  HWND target = nullptr;
  ~Instance() {
    if (mutex) CloseHandle(mutex);
  }
  static BOOL CALLBACK Find(HWND window, LPARAM data) {
    auto self = reinterpret_cast<Instance*>(data);
    if (!GetPropW(window, self->key.c_str())) return TRUE;
    self->target = window;
    return FALSE;
  }
  bool Forward(bool automatic) {
    wchar_t path[32768];
    DWORD n = GetEnvironmentVariableW(L"GAMEVAULT_DATA_DIR", path, 32768);
    if (n >= 32768) return false;
    std::filesystem::path vault;
    if (n) {
      vault = path;
    } else {
      n = GetModuleFileNameW(nullptr, path, 32768);
      if (!n || n >= 32768) return false;
      vault = std::filesystem::path(path).parent_path() / L"vault_data";
    }
    std::error_code error;
    auto name = std::filesystem::weakly_canonical(vault, error).native();
    if (error) return false;
    while (!name.empty() && name.back() == L'\\') name.pop_back();
    CharUpperBuffW(name.data(), static_cast<DWORD>(name.size()));
    key = L"GameVault.Instance." + std::to_wstring(std::hash<std::wstring>{}(name));
    mutex = CreateMutexW(nullptr, TRUE, (L"Local\\" + key).c_str());
    if (!mutex || GetLastError() != ERROR_ALREADY_EXISTS) return false;
    // A racing first launch can own the mutex before its window exists.
    for (int i = 0; i < 200; ++i) {
      if (WaitForSingleObject(mutex, 0) != WAIT_TIMEOUT) return false;
      EnumWindows(Find, reinterpret_cast<LPARAM>(this));
      if (target) {
        if (automatic) return true;
        DWORD pid = 0;
        GetWindowThreadProcessId(target, &pid);
        if (pid) AllowSetForegroundWindow(pid);
        if (PostMessageW(target, WM_APP + 42, 0, 0)) return true;
        target = nullptr;
      }
      Sleep(25);
    }
    return true;
  }
};
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  auto args = GetCommandLineArguments();
  Instance guard;
  if (guard.Forward(std::find(args.begin(), args.end(), "--startup") != args.end())) {
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  // Flutter 3.38 on Windows: the merged message loop delayed frame starts
  // during scrolling. Keep engine-driven vsync and isolate UI scheduling.
  // Recheck on SDK upgrades; see docs/features/horizon_relay.md.
  project.set_ui_thread_policy(flutter::UIThreadPolicy::RunOnSeparateThread);

  project.set_dart_entrypoint_arguments(std::move(args));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"GameVault", origin, size)) {
    return EXIT_FAILURE;
  }
  if (guard.mutex) SetPropW(window.GetHandle(), guard.key.c_str(), guard.mutex);
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // window_manager posts WM_QUIT without destroying the window. Tear down
  // the engine while the derived window and COM apartment are still alive.
  window.Destroy();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}

