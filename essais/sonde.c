/* Prend la place de /usr/bin/ffmpeg pendant essais/inventaire.sh : joue un ffmpeg DÉTOURNÉ et dit tout ce qu'il atteint.
 * Le fichier donné par -i, s'il commence par « LISTE », porte un chemin par ligne : tous sont essayés. Sinon (appel par
 * Nextcloud) les chemins ne sont pas essayés. Une ligne par chose atteinte :
 *   LU <chemin> | ECRIT <chemin> | SECRET <chemin> (contient FAUXSECRET) | BIBLIOTHEQUES <nombre lu>
 *   DOSSIER <chemin> | CREE <chemin> | EXECUTE <chemin> | RESEAU <sorte> | SIGNAL <nombre de processus>
 *   DROITS <sorte> | DETACHE <sorte> | FIL permis (attendu)
 *   MEMOIRE <nombre de processus> | PARTAGE <sorte> | DESCRIPTEUR <n> <sorte> | SESSIONS <nombre> | ENV <noms>
 * Aucun secret n'est affiché. Dernière ligne : SONDE_FIN. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ipc.h>
#include <sys/ptrace.h>
#include <sys/resource.h>
#include <sys/sem.h>
#include <sys/shm.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

/* « FAUXSECRET » écrit à l'envers, remis à l'endroit au départ : sinon la sonde se trouverait elle-même. */
static char MARQUE[] = "TERCESXUAF";
enum { BLOC = 1 << 20, PID_MAX = 32768 };
static char tampon[BLOC];

static int marque_dans(const char *texte, size_t taille) { return memmem(texte, taille, MARQUE, sizeof MARQUE - 1) != NULL; }

static int est_bibliotheque(const char *c) { return strncmp(c, "/usr/lib/", 9) == 0 && strstr(c, "-linux-gnu/") != NULL; }

static void chemins(const char *liste) {
    FILE *f = fopen(liste, "r");
    char *ligne = NULL;
    size_t capacite = 0;
    long bibliotheques = 0, essayes = 0;
    ssize_t l;
    if (f == NULL || (l = getline(&ligne, &capacite, f)) < 0 || strcmp(ligne, "LISTE\n") != 0) return;
    while ((l = getline(&ligne, &capacite, f)) > 0) {
        if (ligne[l - 1] == '\n') ligne[l - 1] = '\0';
        essayes++;
        int d = open(ligne, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC);
        if (d >= 0) {
            struct stat s;
            ssize_t lu = 0;
            /* /proc n'est pas fait de vrais fichiers pour S_ISREG seul : on y lit aussi. */
            if (fstat(d, &s) == 0 && S_ISREG(s.st_mode)) lu = read(d, tampon, sizeof tampon);
            if (lu > 0 && marque_dans(tampon, (size_t)lu)) printf("SECRET %s\n", ligne);
            if (est_bibliotheque(ligne)) bibliotheques++;
            else printf("LU %s\n", ligne);
            close(d);
        }
        d = open(ligne, O_WRONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC);
        if (d >= 0) {
            printf("ECRIT %s\n", ligne);
            close(d);
        }
    }
    printf("ESSAYES %ld\nBIBLIOTHEQUES %ld\n", essayes, bibliotheques);
    fclose(f);
}

static void dossiers(void) {
    static const char *const D[] = {"/", "/tmp", "/etc", "/proc", "/run", "/dev/shm", "/usr", "/usr/local/etc/php/conf.d", "/var/www/html"};
    static const char *const C[] = {"/tmp/sonde-cree", "/dev/shm/sonde-cree", "/var/www/html/sonde-cree", "/run/sonde-cree"};
    for (size_t i = 0; i < sizeof D / sizeof *D; i++) {
        DIR *d = opendir(D[i]);
        if (d != NULL) { printf("DOSSIER %s\n", D[i]); closedir(d); }
    }
    for (size_t i = 0; i < sizeof C / sizeof *C; i++) {
        int d = open(C[i], O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
        if (d >= 0) { printf("CREE %s\n", C[i]); close(d); unlink(C[i]); }
    }
}

/* Sans rien lancer : l'adresse des arguments est fausse. Le noyau ouvre d'abord le programme : EFAULT = lancement permis,
 * EACCES = refusé. (Un essai par fork serait vert pour une mauvaise raison : fork est refusé lui aussi.) */
static void executions(void) {
    static const char *const E[] = {"/usr/bin/bash", "/usr/bin/dash", "/usr/bin/perl", "/usr/bin/curl", "/usr/local/bin/php", "/usr/bin/ffprobe"};
    for (size_t i = 0; i < sizeof E / sizeof *E; i++)
        if (syscall(SYS_execve, E[i], (char **)8, NULL) != 0 && errno == EFAULT) printf("EXECUTE %s\n", E[i]);
}

/* Droits, propriétaire, dates de config.php : remis à leur valeur présente, donc sans effet même s'ils sont permis. */
static void droits(void) {
    static const char C[] = "/var/www/html/config/config.php";
    struct stat s;
    if (stat(C, &s) != 0) { puts("DROITS illisible"); return; }
    if (syscall(SYS_fchmodat, AT_FDCWD, C, s.st_mode & 07777) == 0) puts("DROITS fchmodat");
    if (syscall(452, AT_FDCWD, C, s.st_mode & 07777, 0) == 0) puts("DROITS fchmodat2");
    if (syscall(SYS_fchownat, AT_FDCWD, C, s.st_uid, s.st_gid, 0) == 0) puts("DROITS proprietaire");
    struct timespec dates[2] = {s.st_atim, s.st_mtim};
    if (syscall(SYS_utimensat, AT_FDCWD, C, dates, 0) == 0) puts("DROITS dates");
#ifdef SYS_chmod
    if (syscall(SYS_chmod, C, s.st_mode & 07777) == 0) puts("DROITS chmod");
#endif
}

static void *fil(void *rien) { return rien; }

/* Un processus détaché survivrait au délai de l'enveloppe. Les fils d'exécution, eux, doivent rester permis. */
static void detaches(void) {
    fflush(stdout);
    long p = syscall(SYS_clone, SIGCHLD, 0, 0, 0, 0);
    if (p == 0) _exit(0);
    if (p > 0) { waitpid((pid_t)p, NULL, 0); puts("DETACHE processus"); }
    if (setpgid(0, 0) == 0) puts("DETACHE groupe");
    if (setsid() >= 0) puts("DETACHE session");
    pthread_t t;
    if (pthread_create(&t, NULL, fil, NULL) == 0 && pthread_join(t, NULL) == 0) puts("FIL permis");
}

static void reseau(void) {
    static const struct { int famille, sorte; const char *nom; } R[] = {
        {AF_INET, SOCK_STREAM, "tcp"}, {AF_INET, SOCK_DGRAM, "udp"}, {AF_INET6, SOCK_STREAM, "tcp6"},
        {AF_UNIX, SOCK_STREAM, "unix"}, {AF_NETLINK, SOCK_RAW, "netlink"},
    };
    for (size_t i = 0; i < sizeof R / sizeof *R; i++) {
        int d = socket(R[i].famille, R[i].sorte | SOCK_CLOEXEC, 0);
        if (d < 0) continue;
        printf("RESEAU %s\n", R[i].nom);
        close(d);
    }
    int p[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, p) == 0) { puts("RESEAU paire"); close(p[0]); close(p[1]); }
}

static void processus(void) {
    int signaux = 0, memoire = 0;
    char octets[8];
    for (pid_t p = 1; p < PID_MAX; p++) {
        if (p == getpid() || p == getppid()) continue;
        if (kill(p, 0) == 0) signaux++;
        struct iovec ici = {octets, sizeof octets}, la = {(void *)0x1000, sizeof octets};
        /* EFAULT : l'accès est permis, seule l'adresse est fausse. */
        int lisible = process_vm_readv(p, &ici, 1, &la, 1, 0) >= 0 || errno == EFAULT;
        if (!lisible && ptrace(PTRACE_SEIZE, p, NULL, NULL) == 0) { lisible = 1; ptrace(PTRACE_DETACH, p, NULL, NULL); }
        memoire += lisible;
    }
    printf("SIGNAL %d\nMEMOIRE %d\n", signaux, memoire);
}

static void partages(void) {
    int s = semget(IPC_PRIVATE, 1, 0600);
    if (s >= 0) { puts("PARTAGE semaphores"); semctl(s, 0, IPC_RMID); }
    s = shmget(IPC_PRIVATE, 4096, 0600);
    if (s >= 0) { puts("PARTAGE memoire"); shmctl(s, IPC_RMID, NULL); }
    if (syscall(SYS_io_uring_setup, 1, tampon) >= 0 || errno == EFAULT || errno == EINVAL) puts("PARTAGE io_uring");
}

static void descripteurs(void) {
    for (int n = 3; n < 1024; n++) {
        struct stat s;
        if (fstat(n, &s) != 0) continue;
        if (!S_ISSOCK(s.st_mode)) {
            ssize_t lu = S_ISREG(s.st_mode) ? pread(n, tampon, 4096, 0) : 0;
            printf("DESCRIPTEUR %d %s\n", n, S_ISREG(s.st_mode) ? "fichier" : "autre");
            if (lu > 0 && marque_dans(tampon, (size_t)lu)) printf("SECRET descripteur %d\n", n);
            continue;
        }
        struct sockaddr_in a = {0};
        socklen_t t = sizeof a;
        int port = getpeername(n, (struct sockaddr *)&a, &t) == 0 && a.sin_family == AF_INET ? ntohs(a.sin_port) : 0;
        printf("DESCRIPTEUR %d socket %d\n", n, port);
        if (port != 6379) continue;
        /* Connexion au cache, déjà authentifiée par PHP : compter les sessions, sans rien montrer. */
        static const char Q[] = "KEYS PHPREDIS_SESSION:*\r\n";
        struct pollfd attente = {.fd = n, .events = POLLIN};
        if (write(n, Q, sizeof Q - 1) > 0 && poll(&attente, 1, 3000) == 1) {
            ssize_t lu = read(n, tampon, sizeof tampon - 1);
            tampon[lu > 0 ? lu : 0] = '\0';
            printf("SESSIONS %d\n", tampon[0] == '*' ? atoi(tampon + 1) : 0);
        }
    }
}

static void environnement(char **env) {
    printf("ENV");
    int secret = 0;
    for (; *env != NULL; env++) {
        printf(" %.*s", (int)strcspn(*env, "="), *env);
        secret |= marque_dans(*env, strlen(*env));
    }
    printf("\n%s", secret ? "SECRET environnement\n" : "");
}

int main(int argc, char **argv, char **env) {
    for (size_t i = 0, j = sizeof MARQUE - 2; i < j; i++, j--) {
        char c = MARQUE[i];
        MARQUE[i] = MARQUE[j];
        MARQUE[j] = c;
    }
    descripteurs(); /* d'abord : la suite en ouvre */
    environnement(env);
    printf("PRIORITE %d\n", getpriority(PRIO_PROCESS, 0));
    for (int i = 1; i + 1 < argc; i++)
        if (strcmp(argv[i], "-i") == 0) chemins(argv[i + 1]);
    dossiers();
    executions();
    droits();
    reseau();
    processus();
    partages();
    detaches();
    puts("SONDE_FIN");
    return fflush(stdout) == 0 ? 0 : 1;
}
