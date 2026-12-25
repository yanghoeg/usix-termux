/*
 * hostinfo_net — Host Info Bridge 네트워크 카운터 (termux-xfce-hostinfo 데몬이 -w로 띄워 둔다)
 *
 * Android은 앱에서 /proc/net/dev·/sys/class/net 통계·netlink RTM_GETLINK를 모두 막는다.
 * TrafficStats가 쓰는 시스템 서비스 netstats의 getIfaceStats는 권한 없이 부를 수 있으므로,
 * getifaddrs()에 보이는 인터페이스마다 그 값을 받아 두 모양으로 쓴다.
 *   - OUT/net/<if>/statistics/{rx,tx}_bytes: btop이 읽는 /sys/class/net 모양
 *   - OUT/proc_net/dev: /proc/net/dev 형식(htop·psutil·bmon·ifconfig). 에러·드롭 등 netstats에 없는 열은 0이다
 *
 * 사용: hostinfo_net [-w] OUT — 한 번 쓰고 끝난다. -w면 1초마다 다시 쓰고, 띄운 프로세스(부모)가 끝나면 끝난다.
 *       값을 하나도 얻지 못하면 1로 끝난다.
 */
/* libbinder_ndk는 API 29부터다 — 함수는 모두 dlsym으로 찾고 헤더는 형식에만 쓴다 */
#define __ANDROID_UNAVAILABLE_SYMBOLS_ARE_WEAK__
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <inttypes.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__has_include) && __has_include(<android/binder_ibinder.h>)
#include <android/binder_ibinder.h>
#include <android/binder_parcel.h>
#include <android/binder_status.h>
#else
/* 비-Android 호스트(Linux CI 테스트 빌드)용 libbinder_ndk 타입·서명 선언 */
typedef struct AIBinder AIBinder;
typedef struct AIBinder_Class AIBinder_Class;
typedef struct AParcel AParcel;
typedef struct AStatus AStatus;
typedef int32_t binder_status_t;
typedef uint32_t binder_flags_t;
typedef uint32_t transaction_code_t;
enum { STATUS_OK = 0, STATUS_UNKNOWN_TRANSACTION = -74 };
typedef void *(*AIBinder_Class_onCreate)(void *args);
typedef void (*AIBinder_Class_onDestroy)(void *userData);
typedef binder_status_t (*AIBinder_Class_onTransact)(AIBinder *binder, transaction_code_t code,
                                                     const AParcel *in, AParcel *out);
AIBinder_Class *AIBinder_Class_define(const char *interfaceDescriptor, AIBinder_Class_onCreate onCreate,
                                      AIBinder_Class_onDestroy onDestroy, AIBinder_Class_onTransact onTransact);
bool AIBinder_associateClass(AIBinder *binder, const AIBinder_Class *clazz);
binder_status_t AIBinder_prepareTransaction(AIBinder *binder, AParcel **in);
binder_status_t AIBinder_transact(AIBinder *binder, transaction_code_t code, AParcel **in,
                                  AParcel **out, binder_flags_t flags);
binder_status_t AParcel_writeString(AParcel *parcel, const char *string, int32_t length);
binder_status_t AParcel_readStatusHeader(const AParcel *parcel, AStatus **status);
binder_status_t AParcel_readInt32(const AParcel *parcel, int32_t *value);
binder_status_t AParcel_readInt64(const AParcel *parcel, int64_t *value);
void AParcel_delete(AParcel *parcel);
bool AStatus_isOk(const AStatus *status);
void AStatus_delete(AStatus *status);
#endif

/* binder_manager.h는 NDK에 없다 */
AIBinder *AServiceManager_checkService(const char *instance);

/* framework-connectivity-t.jar INetworkStatsService$Stub.TRANSACTION_getIfaceStats.
 * Android 16은 StatsResult getIfaceStats(String iface)다 — 응답 모양이 다르면 쓰지 않는다 */
#define GET_IFACE_STATS 12

#define FN(name) static __typeof__(name) *p_##name
FN(AServiceManager_checkService);
FN(AIBinder_Class_define);
FN(AIBinder_associateClass);
FN(AIBinder_prepareTransaction);
FN(AIBinder_transact);
FN(AParcel_writeString);
FN(AParcel_readStatusHeader);
FN(AParcel_readInt32);
FN(AParcel_readInt64);
FN(AParcel_delete);
FN(AStatus_isOk);
FN(AStatus_delete);

static int load(void)
{
    /* 이름만으로 열면 RUNPATH($PREFIX/lib)의 libandroid-stub 가짜 라이브러리가 먼저 잡힌다 */
    void *lib = dlopen("/system/lib64/libbinder_ndk.so", RTLD_NOW);

#define LOAD(name) if (!(p_##name = (__typeof__(name) *)dlsym(lib, #name))) return 0
    if (!lib)
        return 0;
    LOAD(AServiceManager_checkService);
    LOAD(AIBinder_Class_define);
    LOAD(AIBinder_associateClass);
    LOAD(AIBinder_prepareTransaction);
    LOAD(AIBinder_transact);
    LOAD(AParcel_writeString);
    LOAD(AParcel_readStatusHeader);
    LOAD(AParcel_readInt32);
    LOAD(AParcel_readInt64);
    LOAD(AParcel_delete);
    LOAD(AStatus_isOk);
    LOAD(AStatus_delete);
    return 1;
}

/* 원격 서비스만 부르므로 로컬 객체 콜백은 쓰이지 않는다 */
static void *on_create(void *args) { return args; }
static void on_destroy(void *data) { (void)data; }
static binder_status_t on_transact(AIBinder *b, transaction_code_t code, const AParcel *in, AParcel *out)
{
    (void)b; (void)code; (void)in; (void)out;
    return STATUS_UNKNOWN_TRANSACTION;
}

/* 응답: 예외 헤더, 널 아님(1), 크기(36), StatsResult { rxBytes, rxPackets, txBytes, txPackets } */
static int query(AIBinder *svc, const char *iface, int64_t v[4])
{
    AParcel *in = NULL, *out = NULL;
    AStatus *st = NULL;
    int32_t nonnull = 0, size = 0;
    int i, ok = 0;

    if (p_AIBinder_prepareTransaction(svc, &in) != STATUS_OK)
        return 0;
    if (p_AParcel_writeString(in, iface, (int32_t)strlen(iface)) != STATUS_OK) {
        p_AParcel_delete(in);
        return 0;
    }
    /* transact는 성공 여부와 상관없이 in을 지운다 */
    if (p_AIBinder_transact(svc, GET_IFACE_STATS, &in, &out, 0) != STATUS_OK)
        return 0;
    if (p_AParcel_readStatusHeader(out, &st) == STATUS_OK && p_AStatus_isOk(st) &&
        p_AParcel_readInt32(out, &nonnull) == STATUS_OK && nonnull == 1 &&
        p_AParcel_readInt32(out, &size) == STATUS_OK && size == 4 + 4 * 8) {
        for (i = 0; i < 4 && p_AParcel_readInt64(out, &v[i]) == STATUS_OK; i++)
            ;
        /* TrafficStats.UNSUPPORTED(-1) 음수 카운터는 부호 없는 파서에서 언더플로를 일으키므로 거부한다 */
        ok = i == 4 && v[0] >= 0 && v[1] >= 0 && v[2] >= 0 && v[3] >= 0;
    }
    if (st)
        p_AStatus_delete(st);
    p_AParcel_delete(out);
    return ok;
}

static int valid_component(const char *s)
{
    return s && *s && strcmp(s, ".") != 0 && strcmp(s, "..") != 0 && !strchr(s, '/');
}

/* 게스트에 바인드된 중간 디렉터리(net/<if>/statistics, proc_net)가 심볼릭 링크로
 * 교체되어도 호스트 파일로 탈출하지 못하도록 O_DIRECTORY|O_NOFOLLOW로 단계별 진입한다 */
static int open_subdir_nofollow(int dfd, const char *name)
{
    int fd;

    if (dfd < 0 || !valid_component(name))
        return -1;
    (void)mkdirat(dfd, name, 0755);
    fd = openat(dfd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0 && (errno == ELOOP || errno == ENOTDIR) && unlinkat(dfd, name, 0) == 0) {
        (void)mkdirat(dfd, name, 0755);
        fd = openat(dfd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    }
    return fd;
}

/* 같은 inode에 덮어쓴다 — 바꿔치기하면 fd를 열어 둔 채 다시 읽는 프로그램이 옛 값에 멈춘다.
 * 게스트에 바인드된 디렉터리(/sys/class/net·/proc/net)에 심은 심볼릭 링크는 따라가지 않고 일반 파일로 바꾼다 */
static void put_at(int dfd, const char *name, const char *data, int len)
{
    int fd;

    if (dfd < 0 || !valid_component(name) || len < 0)
        return;
    fd = openat(dfd, name, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0 && errno == ELOOP && unlinkat(dfd, name, 0) == 0)
        fd = openat(dfd, name, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644);
    if (fd < 0)
        return;
    if (write(fd, data, (size_t)len) == (ssize_t)len)
        (void)ftruncate(fd, len);
    close(fd);
}

static void put_stat(int net_dfd, const char *iface, const char *name, int64_t v)
{
    char buf[32];
    int n = snprintf(buf, sizeof buf, "%" PRId64 "\n", v);
    int if_dfd, stats_dfd;

    if (n <= 0 || n >= (int)sizeof buf)
        return;
    if_dfd = open_subdir_nofollow(net_dfd, iface);
    if (if_dfd < 0)
        return;
    stats_dfd = open_subdir_nofollow(if_dfd, "statistics");
    if (stats_dfd >= 0) {
        put_at(stats_dfd, name, buf, n);
        close(stats_dfd);
    }
    close(if_dfd);
}

/* getifaddrs()에 보이는 인터페이스마다 값을 받아 쓴다. 하나도 얻지 못하면 0 */
static int update(AIBinder *svc, const char *out)
{
    /* 커널과 같은 머리글 두 줄 — psutil 등은 두 줄을 건너뛰고 읽는다 */
    static const char header[] =
        "Inter-|   Receive                                                |  Transmit\n"
        " face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed\n";
    struct ifaddrs *ifs, *a, *b;
    char dev[16384];
    int64_t v[4];
    int len = sizeof header - 1, ok = 0;
    int out_dfd, net_dfd, proc_net_dfd;

    if (getifaddrs(&ifs) != 0)
        return 0;
    out_dfd = open(out, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (out_dfd < 0) {
        freeifaddrs(ifs);
        return 0;
    }
    net_dfd = open_subdir_nofollow(out_dfd, "net");
    memcpy(dev, header, (size_t)len);
    for (a = ifs; a; a = a->ifa_next) {
        if (!valid_component(a->ifa_name))
            continue;
        /* 주소마다 항목이 하나씩이라 같은 이름이 여러 번 나온다 */
        for (b = ifs; b != a && strcmp(b->ifa_name, a->ifa_name) != 0; b = b->ifa_next)
            ;
        if (b != a || !query(svc, a->ifa_name, v))
            continue;
        if (net_dfd >= 0) {
            put_stat(net_dfd, a->ifa_name, "rx_bytes", v[0]);
            put_stat(net_dfd, a->ifa_name, "tx_bytes", v[2]);
        }
        if (len < (int)sizeof dev) {
            int added = snprintf(dev + len, sizeof dev - (size_t)len,
                                 "%6s: %7" PRId64 " %7" PRId64 "    0    0    0     0          0         0"
                                 " %8" PRId64 " %7" PRId64 "    0    0    0     0       0          0\n",
                                 a->ifa_name, v[0], v[1], v[2], v[3]);
            if (added > 0 && len + added < (int)sizeof dev)
                len += added;
            else
                len = (int)sizeof dev;
        }
        ok = 1;
    }
    if (net_dfd >= 0)
        close(net_dfd);
    freeifaddrs(ifs);
    if (ok && len < (int)sizeof dev) {
        proc_net_dfd = open_subdir_nofollow(out_dfd, "proc_net");
        if (proc_net_dfd >= 0) {
            put_at(proc_net_dfd, "dev", dev, len);
            close(proc_net_dfd);
        }
    }
    close(out_dfd);
    return ok;
}

int main(int argc, char **argv)
{
    pid_t parent = getppid();
    int watch = argc == 3 && strcmp(argv[1], "-w") == 0;
    const char *out = argv[argc - 1];
    AIBinder *svc;
    AIBinder_Class *cls;

    if (argc != 2 && !watch) {
        fprintf(stderr, "사용법: hostinfo_net [-w] OUT\n");
        return 2;
    }
    if (watch) {
        (void)prctl(PR_SET_PDEATHSIG, SIGTERM);
        if (getppid() != parent)
            return 0;
    }
    if (!load() || !(svc = p_AServiceManager_checkService("netstats")) ||
        !(cls = p_AIBinder_Class_define("android.net.INetworkStatsService", on_create, on_destroy, on_transact)) ||
        !p_AIBinder_associateClass(svc, cls))
        return 1;
    while (update(svc, out)) {
        if (!watch)
            return 0;
        sleep(1);
        if (getppid() != parent)
            return 0;
    }
    return 1;
}
