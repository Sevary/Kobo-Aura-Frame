// shanshui: paints LingDong's Shan Shui Infinite on the Kobo. One binary, one subcommand per job.
#include <stdio.h>
#include <string.h>

#define SHANSHUI_VERSION "0.1"

int selftest(int argc, char **argv, const char *banner);

static const char banner[] = "shanshui " SHANSHUI_VERSION ", built " __DATE__ " " __TIME__;

static int usage(void)
{
    fprintf(stderr,
            "usage: shanshui selftest [-q] [file.pgm]   check libm, the PRNG, memory and file output\n"
            "       shanshui version\n");
    return 2;
}

int main(int argc, char **argv)
{
    if (argc < 2)
        return usage();
    if (strcmp(argv[1], "selftest") == 0)
        return selftest(argc - 1, argv + 1, banner);
    if (strcmp(argv[1], "version") == 0) {
        puts(banner);
        return 0;
    }
    return usage();
}
