/* Écrit sur la sortie standard le filtre d'appels système de ffmpeg-borne.sh (chargé par setpriv --seccomp-filter).
 * ffmpeg n'ouvre qu'un fichier et en écrit un autre. Lui sont refusés (EPERM) :
 *   - le réseau, les signaux vers d'autres processus, la lecture de leur mémoire, la mémoire partagée ;
 *   - les droits, propriétaires, dates et attributs des fichiers, que Landlock ne juge pas ;
 *   - tout nouveau processus, qui survivrait au délai de l'enveloppe. Les fils d'exécution restent permis.
 * Numéros tirés des en-têtes, donc propres à l'architecture de l'image. Un appel d'une autre architecture (32 bits) arrête
 * le processus. */
#include <errno.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/syscall.h>

#if defined(__x86_64__)
#define ARCHITECTURE AUDIT_ARCH_X86_64
#elif defined(__aarch64__)
#define ARCHITECTURE AUDIT_ARCH_AARCH64
#else
#error "architecture non prévue"
#endif

enum { FCHMODAT2 = 452, FIL = 0x00010000 }; /* fchmodat2 : même numéro partout ; FIL : CLONE_THREAD */

/* Refusés toujours. */
static const unsigned REFUSES[] = {
    SYS_socket, SYS_socketpair, SYS_connect, SYS_bind, SYS_listen, SYS_accept, SYS_accept4, SYS_sendto, SYS_sendmsg,
    SYS_sendmmsg, SYS_kill, SYS_tkill, SYS_tgkill, SYS_rt_sigqueueinfo, SYS_rt_tgsigqueueinfo, SYS_pidfd_open,
    SYS_pidfd_send_signal, SYS_pidfd_getfd, SYS_ptrace, SYS_process_vm_readv, SYS_process_vm_writev, SYS_kcmp,
    SYS_shmget, SYS_shmat, SYS_shmctl, SYS_semget, SYS_semctl, SYS_semtimedop, SYS_semop, SYS_msgget, SYS_msgctl,
    SYS_msgsnd, SYS_msgrcv, SYS_mq_open, SYS_mq_unlink, SYS_io_uring_setup, SYS_io_uring_enter, SYS_io_uring_register,
    SYS_unshare, SYS_setns, SYS_mount, SYS_keyctl, SYS_add_key, SYS_request_key, SYS_bpf, SYS_perf_event_open,
    SYS_userfaultfd, SYS_setpriority, SYS_ioprio_set,
    SYS_fchmod, SYS_fchmodat, FCHMODAT2, SYS_fchown, SYS_fchownat, SYS_utimensat, SYS_setxattr, SYS_lsetxattr,
    SYS_fsetxattr, SYS_removexattr, SYS_lremovexattr, SYS_fremovexattr, SYS_setsid, SYS_setpgid,
#if defined(__x86_64__) /* anciens appels, absents d'aarch64 */
    SYS_chmod, SYS_chown, SYS_lchown, SYS_utime, SYS_utimes, SYS_futimesat, SYS_fork, SYS_vfork,
#endif
};
/* Permis sur soi-même seulement (premier argument, le processus visé, nul). */
static const unsigned SUR_SOI[] = {SYS_prlimit64, SYS_sched_setaffinity, SYS_sched_setscheduler, SYS_sched_setparam, SYS_sched_setattr};

static struct sock_filter filtre[256];
static size_t n;

static void instruction(unsigned short code, unsigned k, unsigned char oui, unsigned char non) {
    filtre[n++] = (struct sock_filter)BPF_JUMP(code, k, oui, non);
}
static void charger(size_t decalage) { instruction(BPF_LD | BPF_W | BPF_ABS, (unsigned)decalage, 0, 0); }
static void rendre(unsigned verdict) { instruction(BPF_RET | BPF_K, verdict, 0, 0); }

int main(void) {
    const unsigned non = SECCOMP_RET_ERRNO | EPERM;
    charger(offsetof(struct seccomp_data, arch));
    instruction(BPF_JMP | BPF_JEQ | BPF_K, ARCHITECTURE, 1, 0);
    rendre(SECCOMP_RET_KILL_PROCESS);
    charger(offsetof(struct seccomp_data, nr));
#if defined(__x86_64__)
    instruction(BPF_JMP | BPF_JGE | BPF_K, 0x40000000, 0, 1); /* appels « x32 » */
    rendre(non);
#endif
    for (size_t i = 0; i < sizeof REFUSES / sizeof *REFUSES; i++) {
        instruction(BPF_JMP | BPF_JEQ | BPF_K, REFUSES[i], 0, 1);
        rendre(non);
    }
    for (size_t i = 0; i < sizeof SUR_SOI / sizeof *SUR_SOI; i++) {
        instruction(BPF_JMP | BPF_JEQ | BPF_K, SUR_SOI[i], 0, 4);
        charger(offsetof(struct seccomp_data, args[0]));
        instruction(BPF_JMP | BPF_JEQ | BPF_K, 0, 1, 0);
        rendre(non);
        rendre(SECCOMP_RET_ALLOW);
    }
    /* clone3 : arguments illisibles d'ici ; ENOSYS fait revenir la bibliothèque C à clone, jugé sur CLONE_THREAD. */
    instruction(BPF_JMP | BPF_JEQ | BPF_K, SYS_clone3, 0, 1);
    rendre(SECCOMP_RET_ERRNO | ENOSYS);
    instruction(BPF_JMP | BPF_JEQ | BPF_K, SYS_clone, 0, 3);
    charger(offsetof(struct seccomp_data, args[0]));
    instruction(BPF_JMP | BPF_JSET | BPF_K, FIL, 1, 0);
    rendre(non);
    rendre(SECCOMP_RET_ALLOW);
    return fwrite(filtre, sizeof *filtre, n, stdout) == n && fflush(stdout) == 0 ? 0 : 1;
}
