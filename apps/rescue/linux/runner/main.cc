#include <cstdio>
#include <cstring>

#include "my_application.h"

int main(int argc, char** argv) {
  // `--version` answers without a display (CI's AppImage smoke test runs it
  // in bare containers): proof that every library the app links resolves.
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--version") == 0) {
      printf("%s %s\n", APPLICATION_TITLE, APPLICATION_VERSION);
      return 0;
    }
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
