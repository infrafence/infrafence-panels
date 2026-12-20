/*
 * Fake /usr/local/directadmin/directadmin, for the install test only (built
 * by fake-directadmin.sh inside a throwaway container). It is a compiled
 * program because the plugin's gate looks for this very binary among its
 * ancestors (/proc/<pid>/exe), as it would find DirectAdmin's.
 *
 *   directadmin v
 *       prints a version line, like DirectAdmin's
 *   directadmin page <user> <script>
 *       runs a plugin page the way DirectAdmin does: as <user> (its uid,
 *       gid and groups, HOME), in a child process, with this process's
 *       environment (QUERY_STRING, POST, USERNAME, SESSION_ID...), stdin and
 *       stdout passed through; exits with the page's status. Run by another
 *       account than root, it runs the page as that account.
 */

#define _GNU_SOURCE
#include <grp.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv)
{
    if (argc == 2 && strcmp(argv[1], "v") == 0) {
        printf("DirectAdmin v.1.690 (fake, for tests)\n");
        return 0;
    }
    if (argc != 4 || strcmp(argv[1], "page") != 0) {
        fprintf(stderr, "usage: directadmin v | directadmin page <user> <script>\n");
        return 2;
    }
    struct passwd *pw = getpwnam(argv[2]);
    if (!pw) {
        fprintf(stderr, "fake directadmin: no user %s\n", argv[2]);
        return 2;
    }
    pid_t pid = fork();
    if (pid < 0)
        return 2;
    if (pid == 0) {
        /* Run by root, as DirectAdmin is. Run by another account (an
           attacker starting DirectAdmin's binary itself), it stays that
           account, as the real binary would. */
        if (getuid() == 0 &&
            (initgroups(pw->pw_name, pw->pw_gid) != 0 || setgid(pw->pw_gid) != 0 || setuid(pw->pw_uid) != 0))
            _exit(126);
        setenv("HOME", pw->pw_dir, 1);
        if (chdir(pw->pw_dir) != 0 && chdir("/") != 0)
            _exit(126);
        execl(argv[3], argv[3], (char *)NULL);
        _exit(127);
    }
    int status;
    while (waitpid(pid, &status, 0) < 0) {
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
