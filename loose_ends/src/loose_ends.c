/* Loose Ends : confie scripts/ à VISE, et allume une case de la rangée d'icônes rouges du jeu quand le script le demande.
 *
 * La rangée (jeu 1.0.2.1) est un panneau de cinq cases : duo, tenue, visage, arme, véhicule. La case « duo » reste éteinte
 * hors du mode duo : on l'emprunte (le script y met l'image de l'empreinte par vise.gameui.picture_bind). On l'affiche avec
 * la fonction du jeu « afficher un élément » (0xB844A0) : place, rond rouge et contour sont ceux du jeu.
 * Si le jeu allume lui-même cette case, on ne la touche pas.
 *
 * Le script écrit par vise.storage : "icone":"<n>;1" (allumée) ou "<n>;0", et change n toutes les 2 s.
 * Le panneau est cherché en lecture seule, par un fil à part et de faible priorité.
 *
 * Identité sans les vêtements : la commande du jeu « la police connaît cette personne » (0x2AF52B0) note aussi sa tenue.
 * Entre deux appels du script avec les fausses factions SIGNAL_OUI et SIGNAL_NON, on ne note que l'identité (fiche + 0xA8),
 * un état que le jeu a lui-même. Les demandes du jeu ne sont pas changées.
 *
 * Compiler : cc -shared -fPIC -O2 -Wall -Wextra -fvisibility=hidden loose_ends.c -o ../libloose_ends.so -lpthread
 */
#define _GNU_SOURCE
#include "pengvin_mod.h"
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define LOG(h, niveau, texte) (h)->log((h)->ctx, (niveau), PENGVIN_UTF8_LIT(texte))
#define PERIME 6.0 /* s sans nouvelles du script : on éteint */
#define RVA_AFFICHER 0xB844A0u
#define RVA_PANNEAU 0x631AD00u
#define NOM_GROUPE 0x65E0FDC2u
#define NOM_CASE 0x4F79C9E6u
#define NOM_TENUE 0xF6AE130Eu
static const uint8_t S_AFFICHER[] = {0x56, 0x48, 0x83, 0xEC, 0x20, 0x38, 0x91, 0x54, 0x01, 0x00, 0x00, 0x75, 0x06};

#define RVA_CONNAITRE 0x2AF52B0u /* (faction, personne, tiers, identité, apparence) */
#define RVA_NOTER 0x2AEC7A0u     /* (fiche, personne, identité, apparence), appelée seulement par la précédente */
#define SIGNAL_OUI 0x1D5E0001u
#define SIGNAL_NON 0x1D5E0000u
static const uint32_t APPELS_NOTER[2] = {0x2AF5555u, 0x2AF563Cu};
static const uint8_t S_CONNAITRE[] = {0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x56, 0x57, 0x55, 0x53, 0x48, 0x83, 0xEC, 0x58};
static const uint8_t S_NOTER[] = {0x45, 0x84, 0xC0, 0x74, 0x0C, 0xC6, 0x81, 0xA8, 0x00, 0x00, 0x00, 0x01, 0x45, 0x31, 0xC0, 0xEB, 0x0B};

static const pengvin_host_api_t *hote;
static uint64_t seule;        /* 1 : ne noter que l'identité */
static uint32_t fil_seule, fiches; /* fil qui l'a demandé ; fiches notées */
static char donnees[4200];
static struct timespec vu;
static bool premiere = true, connue, voulue, allumee, occupee;
static double age, attente, repos;
static char dernier[40];
static uint64_t groupe;       /* écrit par le fil de recherche */
static int cherche, arreter;  /* 1 : recherche en cours */
static pthread_t fil;
static bool fil_lance;

static bool lire(uintptr_t a, void *o, size_t n) { return a > 0x10000 && hote->memory.read(a, (uint8_t *)o, n); }
static uint32_t nom(uintptr_t e) {
    uint32_t v = 0;
    return lire(e + 0x134, &v, 4) ? v : 0;
}
/* Rend la case empruntée si e est bien la rangée, 0 sinon. */
static uint64_t case_de(uint64_t e) {
    uint64_t v = 0, t = 0, c[2] = {0, 0};
    uint32_t n = 0;
    if (!e || !lire(e, &v, 8) || v != hote->title_base + RVA_PANNEAU || nom(e) != NOM_GROUPE || !lire(e + 0x16C, &n, 4) || n != 5 ||
        !lire(e + 0x170, &t, 8) || !lire(t, c, 16) || nom(c[0]) != NOM_CASE || nom(c[1]) != NOM_TENUE) return 0;
    uint64_t pere = 0;
    return lire(c[0] + 0x70, &pere, 8) && pere == e ? c[0] : 0;
}

/* Lecture par /proc/self/mem : une zone rendue entre-temps donne une erreur, jamais un plantage. */
static void *chercher(void *rien) {
    (void)rien;
    setpriority(PRIO_PROCESS, (id_t)syscall(SYS_gettid), 15);
    const size_t T = 1u << 20;
    uint8_t *b = malloc(T);
    FILE *m = fopen("/proc/self/maps", "re");
    const int d = open("/proc/self/mem", O_RDONLY | O_CLOEXEC);
    const uint64_t cible = hote->title_base + RVA_PANNEAU;
    const uint32_t nom_g = NOM_GROUPE;
    uint64_t trouve = 0;
    char l[512];
    while (b && m && d >= 0 && !trouve && fgets(l, sizeof l, m)) {
        unsigned long long a, e;
        char p[8];
        if (sscanf(l, "%llx-%llx %7s", &a, &e, p) != 3 || p[0] != 'r' || p[1] != 'w' || a < 0x10000 || a > 0x400000000ull ||
            strstr(l, "/dev/") || strstr(l, "[")) continue;
        for (; a < e && !trouve; a += T) {
            if (__atomic_load_n(&arreter, __ATOMIC_ACQUIRE)) goto fin;
            const ssize_t n = pread(d, b, e - a < T ? (size_t)(e - a) : T, (off_t)a);
            for (ssize_t i = 0; i + 8 <= n; i += 8) {
                uint32_t v;
                uint64_t q;
                memcpy(&q, b + i, 8);
                if (q != cible || pread(d, &v, 4, (off_t)(a + (uint64_t)i + 0x134)) != 4 || v != nom_g) continue;
                if (case_de(a + (uint64_t)i)) { trouve = a + (uint64_t)i; break; }
            }
            usleep(500);
        }
    }
fin:
    if (d >= 0) close(d);
    if (m) fclose(m);
    free(b);
    __atomic_store_n(&groupe, trouve, __ATOMIC_RELEASE);
    __atomic_store_n(&cherche, 0, __ATOMIC_RELEASE);
    return NULL;
}
static void lancer(void) {
    if (__atomic_load_n(&cherche, __ATOMIC_ACQUIRE)) return;
    if (fil_lance) pthread_join(fil, NULL);
    __atomic_store_n(&cherche, 1, __ATOMIC_RELEASE);
    fil_lance = pthread_create(&fil, NULL, chercher, NULL) == 0;
    if (!fil_lance) __atomic_store_n(&cherche, 0, __ATOMIC_RELEASE);
}

static void demande(void) {
    struct stat st;
    if (stat(donnees, &st) || (st.st_mtim.tv_sec == vu.tv_sec && st.st_mtim.tv_nsec == vu.tv_nsec)) return;
    vu = st.st_mtim;
    static char f[65536];
    const int d = open(donnees, O_RDONLY | O_CLOEXEC);
    if (d < 0) return;
    const ssize_t n = read(d, f, sizeof f - 1);
    close(d);
    if (n <= 0) return;
    f[n] = 0;
    const char *p = strstr(f, "\"icone\":\"");
    if (!p) return;
    p += 9;
    const size_t k = strcspn(p, "\"");
    if (k >= sizeof dernier) return;
    const bool neuf = strlen(dernier) != k || memcmp(dernier, p, k);
    memcpy(dernier, p, k);
    dernier[k] = 0;
    if (premiere) { premiere = false; return; } /* écrit avant ce lancement */
    if (!neuf) return;
    const char *q = strchr(dernier, ';');
    voulue = q && q[1] == '1';
    age = 0;
}

static bool afficher(uint64_t c, bool oui) {
    const uint64_t args[2] = {c, oui};
    uint64_t rax = 0;
    uint32_t sig = 0;
    if (hote->memory.call_win64(hote->title_base + RVA_AFFICHER, args, 2, &rax, &sig) && !sig) return true;
    connue = false; /* plus jamais pendant cette partie */
    LOG(hote, PENGVIN_LOG_ERROR, "icône : le jeu a refusé, abandon jusqu'au prochain lancement");
    return false;
}

static uint32_t ce_fil(void) { return (uint32_t)syscall(SYS_gettid); }
static void avant_connaitre(uintptr_t user, pengvin_regs_t *r) {
    (void)user;
    const uint32_t f = (uint32_t)r->rcx;
    if (f == SIGNAL_OUI) {
        __atomic_store_n(&fil_seule, ce_fil(), __ATOMIC_RELEASE);
        __atomic_store_n(&seule, 1, __ATOMIC_RELEASE);
    } else if (f == SIGNAL_NON) {
        __atomic_store_n(&seule, 0, __ATOMIC_RELEASE);
    }
}
static void avant_noter(uintptr_t user, pengvin_regs_t *r) { /* rax : 0 = laisser faire, 1 = sauter l'appel */
    (void)user;
    r->rax = 0;
    if (!__atomic_load_n(&seule, __ATOMIC_ACQUIRE) || __atomic_load_n(&fil_seule, __ATOMIC_ACQUIRE) != ce_fil() || !(r->r8 & 0xFF)) return;
    *(volatile uint8_t *)(uintptr_t)(r->rcx + 0xA8) = 1; /* ce que fait la fonction, sans la suite */
    __atomic_add_fetch(&fiches, 1, __ATOMIC_RELAXED);
    r->rax = 1;
}
static bool est(uint32_t rva, const uint8_t *code, size_t n) {
    uint8_t l[32];
    return n <= sizeof l && hote->memory.read(hote->title_base + rva, l, n) && !memcmp(l, code, n);
}
static void brancher(void) {
    bool ok = hote->hooks.stage_call && hote->hooks.stage_entry && est(RVA_CONNAITRE, S_CONNAITRE, sizeof S_CONNAITRE) &&
              est(RVA_NOTER, S_NOTER, sizeof S_NOTER);
    for (int i = 0; ok && i < 2; i++) { /* les deux appels visent bien la fonction */
        uint8_t c[5];
        int32_t d;
        ok = hote->memory.read(hote->title_base + APPELS_NOTER[i], c, 5) && c[0] == 0xE8;
        memcpy(&d, c + 1, 4);
        ok = ok && (int64_t)APPELS_NOTER[i] + 5 + d == (int64_t)RVA_NOTER;
    }
    if (!ok) {
        LOG(hote, PENGVIN_LOG_WARN, "identité : version du jeu inconnue, la tenue sera notée aussi");
        return;
    }
    /* Sans le signal, rien ne change : l'entrée se pose en dernier. */
    for (int i = 0; ok && i < 2; i++)
        ok = hote->hooks.stage_call(hote->hooks.ctx, hote->title_base + APPELS_NOTER[i], hote->title_base + RVA_NOTER, avant_noter, NULL,
                                    0, &seule, true);
    ok = ok && hote->hooks.stage_entry(hote->hooks.ctx, hote->title_base + RVA_CONNAITRE, S_CONNAITRE, sizeof S_CONNAITRE,
                                       avant_connaitre, NULL, 0, NULL);
    if (ok) LOG(hote, PENGVIN_LOG_INFO, "identité : branchée");
    else LOG(hote, PENGVIN_LOG_WARN, "identité : branchement refusé, la tenue sera notée aussi");
}

static void tick(uintptr_t user, uint32_t frame, double dt, bool joueur_pret) {
    (void)user; (void)frame;
    if (__atomic_load_n(&fil_seule, __ATOMIC_ACQUIRE) == ce_fil()) __atomic_store_n(&seule, 0, __ATOMIC_RELEASE); /* jamais laissé ouvert */
    if (__atomic_exchange_n(&fiches, 0, __ATOMIC_ACQ_REL)) LOG(hote, PENGVIN_LOG_INFO, "identité : notée sans la tenue");
    if (!connue) return;
    age += dt;
    attente += dt;
    repos += dt;
    if (attente < 0.1) return;
    attente = 0;
    demande();
    const bool oui = voulue && age < PERIME && joueur_pret;
    if (!joueur_pret) { allumee = occupee = false; return; }
    if (__atomic_load_n(&cherche, __ATOMIC_ACQUIRE)) return;
    const uint64_t c = case_de(__atomic_load_n(&groupe, __ATOMIC_ACQUIRE));
    if (!c) {
        allumee = occupee = false;
        if (repos > (oui ? 3 : 20)) { repos = 0; lancer(); }
        return;
    }
    uint8_t v = 0;
    if (!lire(c + 0x154, &v, 1)) return;
    if (oui && !allumee) {
        if (v) { /* le jeu s'en sert */
            if (!occupee) LOG(hote, PENGVIN_LOG_WARN, "icône : case déjà prise par le jeu");
            occupee = true;
        } else if (afficher(c, true)) {
            allumee = true;
            LOG(hote, PENGVIN_LOG_INFO, "icône : empreinte allumée");
        }
    } else if (oui && !v) {
        afficher(c, true); /* le jeu l'a éteinte en rafraîchissant sa rangée */
    } else if (!oui) {
        occupee = false;
        if (allumee) {
            allumee = false;
            if (v && afficher(c, false)) LOG(hote, PENGVIN_LOG_INFO, "icône : empreinte éteinte");
        }
    }
}

static void arret(uintptr_t user) {
    (void)user;
    __atomic_store_n(&arreter, 1, __ATOMIC_RELEASE);
    if (fil_lance) pthread_join(fil, NULL);
    fil_lance = false;
}

__attribute__((visibility("default")))
bool pengvin_mod_entry(const pengvin_host_api_t *h, pengvin_mod_callbacks_t *cb) {
    if (!h || !cb || h->abi_version != PENGVIN_MOD_ABI_VERSION || h->size < offsetof(pengvin_host_api_t, actions_ext)) return false;
    for (size_t i = 0; i < h->mod_dir.len; i++) { /* placé tel quel dans du JSON */
        const uint8_t c = h->mod_dir.data[i];
        if (c < 0x20 || c == '"' || c == '\\') {
            LOG(h, PENGVIN_LOG_ERROR, "chemin du mod non pris en charge");
            return false;
        }
    }
    char json[4096];
    const int n = h->mod_dir.len == 0 || h->mod_dir.len > 4000 ? -1
        : snprintf(json, sizeof json, "{\"dir\":\"%.*s/scripts\"}", (int)h->mod_dir.len, (const char *)h->mod_dir.data);
    if (n <= 0 || (size_t)n >= sizeof json) {
        LOG(h, PENGVIN_LOG_ERROR, "chemin du mod vide ou trop long");
        return false;
    }
    hote = h;
    snprintf(donnees, sizeof donnees, "%.*s/../.pengvin/data/vise/scripts/.data/affaires.json", (int)h->mod_dir.len,
             (const char *)h->mod_dir.data);
    uint8_t s[sizeof S_AFFICHER];
    connue = h->memory.read && h->memory.call_win64 && h->memory.read(h->title_base + RVA_AFFICHER, s, sizeof s) &&
             !memcmp(s, S_AFFICHER, sizeof s);
    if (connue) LOG(h, PENGVIN_LOG_INFO, "icône : jeu reconnu");
    else LOG(h, PENGVIN_LOG_WARN, "icône : version du jeu inconnue, pas d'icône d'empreinte");
    brancher();
    if (!h->events.emit(h->events.ctx, PENGVIN_UTF8_LIT("vise:register_scripts"),
                        (pengvin_utf8_t){(const uint8_t *)json, (size_t)n}, 0)) {
        LOG(h, PENGVIN_LOG_ERROR, "VISE n'a pas pu être prévenu : scripts non chargés");
        return false;
    }
    cb->tick = tick;
    cb->shutdown = arret;
    LOG(h, PENGVIN_LOG_INFO, "scripts confiés à VISE");
    return true;
}
