/*
 * Test helpers for the gate, built by fake-directadmin.sh inside a throwaway
 * container. Never installed anywhere else.
 *
 *   helpers nodump GATE ARGS...   not dumpable (prctl), then runs GATE as its
 *                                 child: a protected caller that is not Perl
 *   helpers argc0 GATE            runs GATE with no arguments at all (argc 0)
 */

#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

int main(int argc, char **argv)
{
    if (argc >= 3 && strcmp(argv[1], "nodump") == 0) {
        if (prctl(PR_SET_DUMPABLE, 0, 0, 0, 0) != 0)
            return 2;
        pid_t pid = fork();
        if (pid == 0) {
            execve(argv[2], argv + 2, environ);
            _exit(127);
        }
        int status;
        waitpid(pid, &status, 0);
        return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
    }
    if (argc == 3 && strcmp(argv[1], "argc0") == 0) {
        char *none[] = { NULL };
        execve(argv[2], none, environ);
        return 127;
    }
    fprintf(stderr, "usage: helpers nodump GATE ARGS... | helpers argc0 GATE\n");
    return 2;
}
