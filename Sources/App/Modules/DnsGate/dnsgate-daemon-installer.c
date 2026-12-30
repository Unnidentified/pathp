//
// dnsgate-daemon-installer.c
// Privileged install/uninstall helper for the pathp dnsgate LaunchDaemon.
//
// Executed as root via AuthorizationExecuteWithPrivileges so SecurityAgent
// attributes the prompt to pathp (offering Touch ID before password) instead
// of routing through /bin/sh via osascript.
//
// Usage:
//   dnsgate-daemon-installer install <staged_bin> <staged_plist> <staged_sha256> <stop_cf_warp_0_or_1>
//   dnsgate-daemon-installer uninstall
//

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static char *const kEnv[] = {
    "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
    "HOME=/var/root",
    NULL
};

static const char *kDaemonLabel = "com.gefaass.pathp.dnsgate";
static const char *kOldDaemonLabel = "com.gefaass.pathp.cfwarpd";
static const char *kOfficialWarpLabel = "com.cloudflare.1dot1dot1dot1.macos.warp.daemon";

static const char *kBinPath = "/usr/local/libexec/pathp-dnsgate";
static const char *kShaPath = "/usr/local/libexec/pathp-dnsgate.sha256";
static const char *kPlistPath = "/Library/LaunchDaemons/com.gefaass.pathp.dnsgate.plist";
static const char *kSockPath = "/var/run/pathp-dnsgate.sock";

static int run(char *const argv[]) {
    pid_t pid = fork();
    if (pid < 0) return 1;
    if (pid == 0) {
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, STDIN_FILENO);
            dup2(dn, STDOUT_FILENO);
            dup2(dn, STDERR_FILENO);
            if (dn > STDERR_FILENO) close(dn);
        }
        execve(argv[0], argv, kEnv);
        _exit(127);
    }
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}

static int is_regular_abs_file(const char *path) {
    if (!path || path[0] != '/') return 0;
    struct stat st;
    if (lstat(path, &st) != 0) return 0;
    return S_ISREG(st.st_mode);
}

static void sleep_ms(long ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    while (nanosleep(&ts, &ts) < 0 && errno == EINTR) {}
}

static void report_result(const char *status) {
    printf("%s\n", status);
    fflush(stdout);
}

static void bootout_best_effort(const char *label) {
    char target[128];
    snprintf(target, sizeof(target), "system/%s", label);
    char *const bootout_argv[] = { "/bin/launchctl", "bootout", target, NULL };
    (void)run(bootout_argv);

    /* launchctl bootout sends SIGTERM and returns before launchd finishes
     * removing the service; wait for launchctl print to stop finding it. */
    char *const print_argv[] = { "/bin/launchctl", "print", target, NULL };
    for (int i = 0; i < 120; i++) {
        if (run(print_argv) != 0) {
            return;
        }
        sleep_ms(100);
    }
}

static int cmd_install(const char *staged_bin, const char *staged_plist, const char *staged_sha, int stop_cf_warp) {
    if (!is_regular_abs_file(staged_bin) ||
        !is_regular_abs_file(staged_plist) ||
        !is_regular_abs_file(staged_sha)) {
        return 2;
    }

    if (stop_cf_warp) {
        bootout_best_effort(kOfficialWarpLabel);
    }
    bootout_best_effort(kOldDaemonLabel);
    bootout_best_effort(kDaemonLabel);

    char *const mk_dir[] = { "/bin/mkdir", "-p", "/usr/local/libexec", NULL };
    if (run(mk_dir) != 0) {
        report_result("DNSGATE_ERR:mkdir");
        return 1;
    }

    char *const inst_bin[] = {
        "/usr/bin/install", "-o", "root", "-g", "wheel", "-m", "0755", "--",
        (char *)staged_bin, (char *)kBinPath, NULL
    };
    if (run(inst_bin) != 0) {
        report_result("DNSGATE_ERR:install_bin");
        return 1;
    }

    char *const inst_sha[] = {
        "/usr/bin/install", "-o", "root", "-g", "wheel", "-m", "0644", "--",
        (char *)staged_sha, (char *)kShaPath, NULL
    };
    if (run(inst_sha) != 0) {
        report_result("DNSGATE_ERR:install_sha");
        return 1;
    }

    char *const inst_plist[] = {
        "/usr/bin/install", "-o", "root", "-g", "wheel", "-m", "0644", "--",
        (char *)staged_plist, (char *)kPlistPath, NULL
    };
    if (run(inst_plist) != 0) {
        report_result("DNSGATE_ERR:install_plist");
        return 1;
    }

    char *const bootstrap[] = {
        "/bin/launchctl", "bootstrap", "system", (char *)kPlistPath, NULL
    };
    int bootstrapped = 0;
    for (int i = 0; i < 10; i++) {
        if (run(bootstrap) == 0) {
            bootstrapped = 1;
            break;
        }
        sleep_ms(200);
    }
    if (!bootstrapped) {
        report_result("DNSGATE_ERR:bootstrap");
        return 1;
    }

    report_result("DNSGATE_OK");
    return 0;
}

static int cmd_uninstall(void) {
    bootout_best_effort(kDaemonLabel);
    bootout_best_effort(kOldDaemonLabel);

    char *const rm_files[] = {
        "/bin/rm", "-f",
        (char *)kPlistPath,
        (char *)kBinPath,
        (char *)kShaPath,
        (char *)kSockPath,
        NULL
    };
    if (run(rm_files) != 0) {
        report_result("DNSGATE_ERR:rm");
        return 1;
    }
    report_result("DNSGATE_OK");
    return 0;
}

int main(int argc, char **argv) {
    if (geteuid() != 0 || argc < 2) return 2;

    if (strcmp(argv[1], "install") == 0) {
        if (argc != 6) return 2;
        int stop_cf = strcmp(argv[5], "1") == 0 ? 1 : 0;
        return cmd_install(argv[2], argv[3], argv[4], stop_cf);
    }

    if (strcmp(argv[1], "uninstall") == 0) {
        if (argc != 2) return 2;
        return cmd_uninstall();
    }

    return 2;
}
