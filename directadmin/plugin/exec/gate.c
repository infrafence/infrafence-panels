/*
 * InfraFence for DirectAdmin: the setuid gate.
 *
 * DirectAdmin runs a plugin's admin pages as the UNIX account of the admin
 * who is logged in (e.g. "admin"), and the agent's panel command must run as
 * root. This program is the only bridge: installed as
 * /usr/local/libexec/infrafence-da/infrafence-gate, owned by root, mode 4755.
 * First it makes sure descriptors 0-2 are open, unblocks every signal and
 * resets their actions, and refuses no arguments (argc 0), more than
 * MAX_ARGS or one longer than MAX_ARG bytes. Then it does nothing but:
 *
 *   1. refuse unless the plugin is installed (its directory, and the marker
 *      of LIBEXEC_DIR owned by root): a gate left behind is inert;
 *   2. refuse unless the real user is a DirectAdmin admin (a name in
 *      admin.list) and is the user DirectAdmin says is logged in (USERNAME);
 *   3. refuse unless the request carries a live DirectAdmin session: the
 *      session file of SESSION_ID exists, its key is SESSION_KEY, and, when
 *      the file says so, it is this user's and has not expired;
 *   4. refuse unless DA_BINARY is root's, not writable by group or others,
 *      not setuid or setgid (and, with da_binary_strict=yes in GATE_CONF,
 *      not readable or executable by others either);
 *   5. refuse unless its direct parent is the plugin page: the system Perl,
 *      run by the same user, and not dumpable (admin/index.raw makes itself
 *      so first of all), so that no other process of the admin account can
 *      read its environment or take it over with ptrace;
 *   6. refuse unless DirectAdmin started that page: an ancestor of the
 *      parent, within MAX_DEPTH, runs DA_BINARY as root or diradmin (a copy
 *      of DirectAdmin that the admin account starts itself runs as that
 *      account, and does not count);
 *   7. refuse a WRAPPER that is not root's (it and every directory above it
 *      owned by root and not writable by group or others);
 *   8. exec WRAPPER with the arguments unchanged, without a shell: fully
 *      root (real, effective and saved ids, no supplementary groups), with a
 *      two-variable environment, only descriptors 0-2 (opened on /dev/null
 *      if they were closed), in /, with umask 077, every signal unblocked and
 *      at its default action.
 *
 * It becomes fully root after 2 and 3 and before the rest: the kernel shows
 * /proc/<pid>/exe of DirectAdmin's root process only to a process with the
 * same user and group ids, and that of a process that is not dumpable (the
 * page) only to one with CAP_SYS_PTRACE, which root has on a server (a
 * container may drop it: then 5 refuses). Every refusal after the switch
 * still exits before anything runs.
 *
 * What is left: from the moment DirectAdmin starts the page until its first
 * statement (Perl starting, then the BEGIN block of admin/index.raw that
 * loads Config.pm and calls prctl), the page is still dumpable, and a
 * process of the admin account could read SESSION_ID and SESSION_KEY or
 * attach to it. Another process DirectAdmin starts as the admin (another
 * plugin's page) is dumpable throughout: with ptrace allowed between
 * processes of one user (kernel.yama.ptrace_scope=0, the RHEL family's
 * default), a process of the admin account can take it over, make it not
 * dumpable and have it run the gate. Both need code running as the admin's
 * own UNIX account at that moment.
 *
 * WRAPPER (infrafence-panel, a bash script) validates every argument against
 * the panel contract and execs the agent. Refusals here use the agent's error
 * shape (docs/panel-json.md) with exit status 1; the messages are fixed
 * strings. The checks of 2, 3 and 6 are those ConfigServer's CSF plugin makes
 * for DirectAdmin (admin.list in its setuid wrapper, the session file and
 * the parent process in da_csf.cgi).
 *
 * GATE_CONF (optional; it and its directory must be root's) holds:
 *   session_check=no      no session check, for a DirectAdmin release that
 *                         keeps its sessions elsewhere;
 *   da_binary_strict=yes  refuse a DA_BINARY that others can read or run.
 *
 * Build: cc -O2 -Wall -Wextra -o infrafence-gate gate.c (static with musl
 * for the release: packaging/build.sh). No library beyond libc.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <limits.h>
#include <pwd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#ifndef LIBEXEC_DIR
#define LIBEXEC_DIR "/usr/local/libexec/infrafence-da"
#endif
#define WRAPPER LIBEXEC_DIR "/infrafence-panel"
#define GATE_CONF LIBEXEC_DIR "/gate.conf"
#define MARKER LIBEXEC_DIR "/.infrafence-da"
#ifndef DA_DIR
#define DA_DIR "/usr/local/directadmin"
#endif
#define DA_BINARY DA_DIR "/directadmin"
#define DA_BINARY_DELETED DA_BINARY " (deleted)"
#define ADMIN_LIST DA_DIR "/data/admin/admin.list"
#define SESSIONS DA_DIR "/data/sessions/da_sess_"
#define PLUGIN_DIR DA_DIR "/plugins/infrafence"
#ifndef PERL
#define PERL "/usr/bin/perl"
#endif
/* How far above the page DirectAdmin may be: perhaps a shell DirectAdmin
   starts the page through, then DirectAdmin's own workers. */
#define MAX_DEPTH 6
#define MAX_ARGS 16
#define MAX_ARG 4096
#define MAX_FILE (64 * 1024)

static void refuse(const char *code, const char *message)
{
    printf("{\"error\":\"%s\",\"message\":\"%s\",\"ok\":false}\n", code, message);
    fflush(stdout);
    _exit(1);
}

/* Descriptors 0-2 open before any other open(): a file opened later must
   never become the stdout the wrapper writes to. */
static void standard_fds(void)
{
    for (int fd = 0; fd <= 2; fd++) {
        if (fcntl(fd, F_GETFD) == -1 && errno == EBADF) {
            if (open("/dev/null", O_RDWR) != fd)
                _exit(1);
        }
    }
}

/* Every signal at its default action and unblocked: an ignored or blocked
   signal would otherwise pass on to the wrapper, timeout and the agent. */
static void default_signals(void)
{
    sigset_t none;
    sigemptyset(&none);
    sigprocmask(SIG_SETMASK, &none, NULL);
    for (int sig = 1; sig < NSIG; sig++) {
        if (sig != SIGKILL && sig != SIGSTOP)
            signal(sig, SIG_DFL);
    }
}

/* The same, through the kernel directly, for every signal: the C library
   keeps a few for itself (musl, which the release's gate is built with,
   refuses to touch 32-34), and an ignored one would stay ignored across
   exec. Right before exec only. The kernel's struct sigaction is handler,
   flags, restorer, mask on both x86_64 and aarch64. */
static void default_signals_kernel(void)
{
    unsigned long none = 0;
    struct { unsigned long handler, flags, restorer, mask; } dfl = { 0, 0, 0, 0 };
    syscall(SYS_rt_sigprocmask, SIG_SETMASK, &none, NULL, sizeof none);
    for (int sig = 1; sig <= 64; sig++) {
        if (sig != SIGKILL && sig != SIGSTOP)
            syscall(SYS_rt_sigaction, sig, &dfl, NULL, sizeof none);
    }
}

/* Owned by root and not writable by group or others (not following a
   symlink at the last component). */
static int root_only(const char *path)
{
    struct stat st;
    if (lstat(path, &st) != 0 || S_ISLNK(st.st_mode))
        return 0;
    return st.st_uid == 0 && (st.st_mode & 022) == 0;
}

/* The file and every directory above it, up to /. */
static int root_only_path(const char *path)
{
    char buf[PATH_MAX];
    size_t n = strlen(path);
    if (n == 0 || n >= sizeof buf || path[0] != '/')
        return 0;
    memcpy(buf, path, n + 1);
    for (;;) {
        if (!root_only(buf))
            return 0;
        char *slash = strrchr(buf, '/');
        if (slash == buf) {
            if (buf[1] == '\0')
                return 1;
            buf[1] = '\0';
        } else {
            *slash = '\0';
        }
    }
}

/* Reads at most size-1 bytes of fd into buf, closes fd. */
static ssize_t read_all(int fd, char *buf, size_t size)
{
    size_t got = 0;
    while (got < size - 1) {
        ssize_t n = read(fd, buf + got, size - 1 - got);
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0) {
            close(fd);
            return -1;
        }
        if (n == 0)
            break;
        got += (size_t)n;
    }
    close(fd);
    buf[got] = '\0';
    return (ssize_t)got;
}

static uid_t diradmin_uid = (uid_t)-1;

/* Reads a small regular file that DirectAdmin keeps (owned by root or by
   diradmin, not writable by others, not a symlink) into buf. */
static int read_da_file(const char *path, char *buf, size_t size)
{
    int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0)
        return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || (st.st_mode & 002) ||
        !(st.st_uid == 0 || st.st_uid == diradmin_uid) || st.st_size >= (off_t)size) {
        close(fd);
        return 0;
    }
    return read_all(fd, buf, size) >= 0;
}

/* Whether name is a line of text (exactly). */
static int has_line(const char *text, const char *name)
{
    size_t len = strlen(name);
    for (const char *p = text; *p;) {
        const char *end = strchr(p, '\n');
        size_t n = end ? (size_t)(end - p) : strlen(p);
        if (n > 0 && p[n - 1] == '\r')
            n--;
        if (n == len && strncmp(p, name, len) == 0)
            return 1;
        if (!end)
            break;
        p = end + 1;
    }
    return 0;
}

/* The value of "name=" in a file of name=value lines, copied into out. */
static int value_of(const char *text, const char *name, char *out, size_t size)
{
    size_t len = strlen(name);
    for (const char *p = text; *p;) {
        const char *end = strchr(p, '\n');
        size_t n = end ? (size_t)(end - p) : strlen(p);
        if (n > 0 && p[n - 1] == '\r')
            n--;
        if (n > len && strncmp(p, name, len) == 0 && p[len] == '=') {
            size_t v = n - len - 1;
            if (v >= size)
                return 0;
            memcpy(out, p + len + 1, v);
            out[v] = '\0';
            return 1;
        }
        if (!end)
            break;
        p = end + 1;
    }
    return 0;
}

/* Compares in time that depends only on the lengths. */
static int same(const char *a, const char *b)
{
    size_t la = strlen(a), lb = strlen(b);
    if (la != lb)
        return 0;
    unsigned char d = 0;
    for (size_t i = 0; i < la; i++)
        d |= (unsigned char)a[i] ^ (unsigned char)b[i];
    return d == 0;
}

/* Letters, digits and the few characters given. */
static int word(const char *s, size_t max, const char *extra)
{
    size_t n = 0;
    for (; *s; s++, n++) {
        if (n >= max)
            return 0;
        if (!((*s >= 'a' && *s <= 'z') || (*s >= 'A' && *s <= 'Z') || (*s >= '0' && *s <= '9') || strchr(extra, *s)))
            return 0;
    }
    return n > 0;
}

/* A setting of GATE_CONF, when root wrote it. */
static int conf_is(const char *name, const char *want)
{
    char buf[4096], v[16];
    if (!root_only_path(GATE_CONF))
        return 0;
    int fd = open(GATE_CONF, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0 || read_all(fd, buf, sizeof buf) <= 0)
        return 0;
    return value_of(buf, name, v, sizeof v) && strcmp(v, want) == 0;
}

/* The plugin is installed: its directory is there (not a symlink) with its
   plugin.conf, and so is LIBEXEC_DIR's marker, owned by root. uninstall.sh
   removes the marker with the gate; a gate left behind refuses. */
static int plugin_installed(void)
{
    struct stat st;
    if (lstat(PLUGIN_DIR, &st) != 0 || !S_ISDIR(st.st_mode))
        return 0;
    if (lstat(PLUGIN_DIR "/plugin.conf", &st) != 0 || !S_ISREG(st.st_mode))
        return 0;
    return root_only_path(MARKER);
}

static uid_t caller_uid;
static char caller_name[64];

/* The caller is a DirectAdmin admin, and the user DirectAdmin says is logged in. */
static int caller_is_admin(void)
{
    static char list[MAX_FILE];
    struct passwd *pw = getpwuid(getuid());
    const char *user = getenv("USERNAME");
    if (!pw || pw->pw_uid == 0 || !user || strlen(pw->pw_name) >= sizeof caller_name ||
        strcmp(user, pw->pw_name) != 0)
        return 0;
    /* A copy: getpwnam may reuse the same static struct (musl, which the
       release's static gate is built with, does). */
    strcpy(caller_name, pw->pw_name);
    caller_uid = pw->pw_uid;
    struct passwd *da = getpwnam("diradmin");
    if (da)
        diradmin_uid = da->pw_uid;
    if (!read_da_file(ADMIN_LIST, list, sizeof list))
        return 0;
    return has_line(list, caller_name);
}

/* The request carries a live DirectAdmin session (as CSF checks it: key=
   and ip=). DirectAdmin does not document the file; when it names a user
   (username= or user=), that must be the caller, and when it carries an
   expiry in seconds since the epoch (expiry=, expires= or expire=), that
   must not have passed. */
static int live_session(void)
{
    static char text[MAX_FILE];
    char path[256], key[256], ip[64], v[128];
    const char *id = getenv("SESSION_ID");
    const char *want = getenv("SESSION_KEY");
    if (!id || !want || !word(id, 128, "") || !*want)
        return 0;
    snprintf(path, sizeof path, "%s%s", SESSIONS, id);
    if (!read_da_file(path, text, sizeof text))
        return 0;
    if (!value_of(text, "key", key, sizeof key) || !*key || !value_of(text, "ip", ip, sizeof ip) || !*ip)
        return 0;
    if (!same(key, want))
        return 0;
    const char *user_keys[] = { "username", "user" };
    for (size_t i = 0; i < sizeof user_keys / sizeof *user_keys; i++) {
        if (value_of(text, user_keys[i], v, sizeof v) && strcmp(v, caller_name) != 0)
            return 0;
    }
    const char *expiry_keys[] = { "expiry", "expires", "expire" };
    for (size_t i = 0; i < sizeof expiry_keys / sizeof *expiry_keys; i++) {
        if (!value_of(text, expiry_keys[i], v, sizeof v))
            continue;
        char *end;
        errno = 0;
        long long t = strtoll(v, &end, 10);
        if (errno || end == v || *end || t <= (long long)time(NULL))
            return 0;
    }
    return 1;
}

/* DirectAdmin's binary can only be what root installed: owned by root, not
   writable by group or others, not setuid or setgid; with strict, not
   readable or executable by others either. Its directories are root's, and
   DA_DIR may be diradmin's (DirectAdmin's set_permissions.sh makes it so). */
static int da_binary_trusted(int strict)
{
    struct stat st;
    if (lstat(DA_BINARY, &st) != 0 || !S_ISREG(st.st_mode))
        return 0;
    if (st.st_uid != 0 || (st.st_mode & 022) || (st.st_mode & (S_ISUID | S_ISGID)))
        return 0;
    if (strict && (st.st_mode & 007))
        return 0;
    const char *dirs[] = { DA_DIR, "/usr/local", "/usr", "/" };
    for (size_t i = 0; i < sizeof dirs / sizeof *dirs; i++) {
        if (lstat(dirs[i], &st) != 0 || !S_ISDIR(st.st_mode) || (st.st_mode & 022) ||
            !(st.st_uid == 0 || (i == 0 && st.st_uid == diradmin_uid)))
            return 0;
    }
    return 1;
}

/* The parent's pid, from /proc/<pid>/stat (the field after the command
   name, which may itself hold spaces and parentheses). dirfd: /proc/<pid>. */
static pid_t parent_in(int dirfd)
{
    char buf[1024];
    int fd = openat(dirfd, "stat", O_RDONLY | O_CLOEXEC);
    if (fd < 0 || read_all(fd, buf, sizeof buf) <= 0)
        return -1;
    char *end = strrchr(buf, ')');
    char state;
    int ppid;
    if (!end || sscanf(end + 1, " %c %d", &state, &ppid) != 2)
        return -1;
    return (pid_t)ppid;
}

/* The real and effective user ids, from /proc/<pid>/status. */
static int uids_in(int dirfd, uid_t *real, uid_t *effective)
{
    char buf[4096];
    int fd = openat(dirfd, "status", O_RDONLY | O_CLOEXEC);
    if (fd < 0 || read_all(fd, buf, sizeof buf) <= 0)
        return 0;
    char *line = strstr(buf, "\nUid:");
    unsigned long r, e;
    if (!line || sscanf(line + 5, " %lu %lu", &r, &e) != 2)
        return 0;
    *real = (uid_t)r;
    *effective = (uid_t)e;
    return 1;
}

static int open_proc(pid_t pid)
{
    char path[64];
    snprintf(path, sizeof path, "/proc/%d", (int)pid);
    return open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
}

/* Whether the process of dirfd runs DirectAdmin's binary, as root or
   diradmin. After an update of DirectAdmin, a daemon still running the
   replaced binary shows it as "... (deleted)": accepted, because the
   process must run as root or diradmin all the same, and the file it runs
   (opened through exe) must be root's and not writable by others. */
static int is_directadmin(int dirfd)
{
    char exe[PATH_MAX];
    ssize_t n = readlinkat(dirfd, "exe", exe, sizeof exe - 1);
    if (n <= 0)
        return 0;
    exe[n] = '\0';
    if (strcmp(exe, DA_BINARY) != 0 && strcmp(exe, DA_BINARY_DELETED) != 0)
        return 0;
    uid_t r, e;
    if (!uids_in(dirfd, &r, &e) || !((r == 0 && e == 0) || (r == diradmin_uid && e == diradmin_uid)))
        return 0;
    int fd = openat(dirfd, "exe", O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return 0;
    struct stat st;
    int ok = fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_uid == 0 && (st.st_mode & 022) == 0;
    close(fd);
    return ok;
}

/* The direct parent is the plugin page: not dumpable (the files of its
   /proc directory are then root's), the caller's own process, running the
   system Perl.
   Returns the page's own parent, or refuses. The parent's /proc directory
   is held open for every read, and main checks getppid() again after all
   checks: our parent cannot exit and have its pid reused while we are its
   child without getppid() changing. */
static pid_t page_parent(pid_t ppid)
{
    char perl[PATH_MAX], exe[PATH_MAX];
    int dirfd = open_proc(ppid);
    if (dirfd < 0 || getppid() != ppid)
        refuse("not_allowed", "InfraFence panel commands run only from DirectAdmin.");
    /* The kernel makes the files of /proc/<pid> root's while a process is
       not dumpable (proc(5)); the directory itself may keep its owner. */
    struct stat st;
    if (fstatat(dirfd, "status", &st, AT_SYMLINK_NOFOLLOW) != 0 || st.st_uid != 0)
        refuse("page_unprotected", "The calling process is dumpable: only the protected InfraFence page may run the gate.");
    uid_t r, e;
    if (!uids_in(dirfd, &r, &e) || r != caller_uid || e != caller_uid)
        refuse("not_allowed", "InfraFence panel commands run only from DirectAdmin.");
    if (!realpath(PERL, perl))
        refuse("page_unprotected", "The system Perl was not found.");
    ssize_t n = readlinkat(dirfd, "exe", exe, sizeof exe - 1);
    if (n <= 0)
        refuse("page_unprotected", "The calling process could not be checked (CAP_SYS_PTRACE is needed).");
    exe[n] = '\0';
    if (strcmp(exe, perl) != 0)
        refuse("page_unprotected", "The calling process is not the system Perl.");
    pid_t grand = parent_in(dirfd);
    close(dirfd);
    if (grand <= 1)
        refuse("not_allowed", "InfraFence panel commands run only from DirectAdmin.");
    return grand;
}

/* Whether DirectAdmin (as root or diradmin) is pid or one of its ancestors. */
static int started_by_directadmin(pid_t pid)
{
    for (int depth = 0; depth < MAX_DEPTH - 1 && pid > 1; depth++) {
        int dirfd = open_proc(pid);
        if (dirfd < 0)
            return 0;
        int found = is_directadmin(dirfd);
        pid_t up = parent_in(dirfd);
        close(dirfd);
        if (found)
            return 1;
        pid = up;
    }
    return 0;
}

int main(int argc, char **argv)
{
    standard_fds();
    default_signals();
    /* argc 0 (old kernels) or the empty argv[0] newer kernels put in its place */
    if (argc < 1 || !argv[0] || !argv[0][0])
        refuse("bad_request", "No arguments.");
    if (argc - 1 > MAX_ARGS)
        refuse("bad_request", "Too many arguments.");
    for (int i = 1; i < argc; i++) {
        if (strlen(argv[i]) > MAX_ARG)
            refuse("bad_request", "Argument too long.");
    }
    pid_t ppid = getppid();

    if (geteuid() != 0)
        refuse("not_root", "The gate is not installed setuid root.");
    if (!plugin_installed())
        refuse("gate_missing", "The InfraFence plugin is not installed: this gate does nothing.");
    if (!caller_is_admin())
        refuse("not_allowed", "Only a DirectAdmin admin can run InfraFence panel commands.");
    if (!conf_is("session_check", "no") && !live_session())
        refuse("not_allowed", "No valid DirectAdmin session.");

    if (setgroups(0, NULL) != 0 || setresgid(0, 0, 0) != 0 || setresuid(0, 0, 0) != 0)
        refuse("internal_error", "Could not switch to root.");

    if (!da_binary_trusted(conf_is("da_binary_strict", "yes")))
        refuse("da_untrusted", "The DirectAdmin binary is not owned by root, or other users can change it.");
    pid_t grand = page_parent(ppid);
    if (!started_by_directadmin(grand))
        refuse("not_allowed", "InfraFence panel commands run only from DirectAdmin.");
    if (getppid() != ppid)
        refuse("not_allowed", "InfraFence panel commands run only from DirectAdmin.");
    if (!root_only_path(WRAPPER))
        refuse("agent_untrusted", "The InfraFence wrapper is not owned by root, or is writable by other users.");

    char *args[MAX_ARGS + 2];
    args[0] = (char *)WRAPPER;
    for (int i = 1; i < argc; i++)
        args[i] = argv[i];
    args[argc] = NULL;
    char *env[] = { "PATH=/usr/sbin:/usr/bin:/sbin:/bin", "LC_ALL=C", NULL };

    /* Descriptors other than stdin, stdout and stderr are not passed on. */
    for (int fd = 3; fd < 1024; fd++)
        close(fd);
    if (chdir("/") != 0)
        refuse("internal_error", "Could not change to /.");
    umask(077);
    default_signals_kernel();
    execve(WRAPPER, args, env);
    refuse("exec_failed", "Could not run the InfraFence wrapper.");
    return 1;
}
