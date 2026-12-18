#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// The window title FindWindow looks for, and the per-session lock that keeps
// one copy of the app running (two would share one store and fight over the
// install folder during an update).
constexpr wchar_t kWindowTitle[] = L"Madar Dashboard";
constexpr wchar_t kInstanceMutex[] = L"Local\\MadarDashboard.SingleInstance";

// Started by the update helper (`--madar-verify-boot`) or the release gate
// (`--madar-update-selftest`): the core only, no window, no instance lock.
bool IsHeadlessUpdateStart(const std::vector<std::string>& args) {
  for (const auto& arg : args) {
    if (arg == "--madar-verify-boot" || arg == "--madar-update-selftest") {
      return true;
    }
  }
  return false;
}

// Takes the instance lock; when another copy holds it, brings that copy's
// window forward and returns nullptr so this one exits.
HANDLE TakeInstanceLock() {
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kInstanceMutex);
  if (mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", kWindowTitle);
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      }
      ::SetForegroundWindow(existing);
    }
    ::CloseHandle(mutex);
    return nullptr;
  }
  // A lock that could not be made never stops the app from starting.
  return mutex != nullptr ? mutex : INVALID_HANDLE_VALUE;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  const bool headless = IsHeadlessUpdateStart(command_line_arguments);
  HANDLE instance_lock = INVALID_HANDLE_VALUE;
  if (!headless) {
    instance_lock = TakeInstanceLock();
    if (instance_lock == nullptr) {
      ::CoUninitialize();
      return EXIT_SUCCESS;
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, headless);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Madar Dashboard", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (instance_lock != INVALID_HANDLE_VALUE) {
    ::CloseHandle(instance_lock);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
