// The first part of the Linux installer: starts Python with this very file, which goes on with a zip archive (scripts/package.sh).
// Linked statically and not position independent: file managers take the latter for a library and will not start it.
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

#define SAYS "Python 3 is required. Install the python3 package and run the installer again."

int main(int argc, char** argv) {
    static char self[4096];
    ssize_t n = readlink("/proc/self/exe", self, sizeof self - 1);
    char** a = calloc((size_t)argc + 3, sizeof *a);
    if (n <= 0 || !a) return 1;
    a[0] = "python3"; a[1] = "-I"; a[2] = self;
    for (int i = 1; i < argc; i++) a[i + 2] = argv[i];
    execvp("python3", a);
    fprintf(stderr, "%s\n", SAYS);
    if (!isatty(0) || !isatty(2)) {                      // started by a double click: say it in a window
        char* ways[][6] = { { "zenity", "--error", "--text", SAYS, 0 }, { "kdialog", "--error", SAYS, 0 }, { "xmessage", SAYS, 0 }, { "notify-send", "VotVMP-Setup", SAYS, 0 } };
        for (int i = 0; i < 4; i++) execvp(ways[i][0], ways[i]);
    }
    return 1;
}
