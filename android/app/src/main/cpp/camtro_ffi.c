#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef void *VctSession;

typedef struct {
    void *reserved;
    void (*receive)(void *, void *);
    void (*error)(void *, void *);
} VctCallbacks;

// VCTP2P retains this pointer and invokes it from its background threads.
// It must therefore outlive camtro_start(), rather than live on that
// function's stack.
static VctCallbacks callbacks;

extern VctSession VCTP2PSession_createWithUdid(const char *udid);
extern void VCTP2PSession_setCallbacks(VctSession session, VctCallbacks *callbacks);
extern void VCTP2PSession_run(VctSession session, const char *p2p_server,
                             int p2p_port, const char *stun_server, int stun_port);
extern void VCTP2PSession_startConnect(VctSession session, const char *peer);
extern void VCTP2PSession_stopConnect(VctSession session, const char *peer);
extern void VCTP2PSession_stop(VctSession session);
extern int VCTP2PSession_natType(VctSession session);
extern void VCTP2PSession_isencrypt(int enabled);

typedef struct Packet {
    uint8_t *bytes;
    int length;
    struct Packet *next;
} Packet;

static VctSession session = NULL;
static pthread_mutex_t queue_mutex = PTHREAD_MUTEX_INITIALIZER;
static Packet *queue_head = NULL;
static Packet *queue_tail = NULL;
static int queue_size = 0;
static const int queue_limit = 512;

static void discard_head(void) {
    Packet *packet = queue_head;
    if (packet == NULL) return;
    queue_head = packet->next;
    if (queue_head == NULL) queue_tail = NULL;
    queue_size--;
    free(packet->bytes);
    free(packet);
}

static void clear_queue(void) {
    pthread_mutex_lock(&queue_mutex);
    while (queue_head != NULL) discard_head();
    pthread_mutex_unlock(&queue_mutex);
}

static void receive_packet(void *unused, void *message) {
    (void)unused;
    if (message == NULL) return;

    uint8_t *raw = (uint8_t *)message;
    uint8_t *source = *(uint8_t **)(raw + 16);
    int length = *(int *)(raw + 28);
    if (source == NULL || length <= 0 || length > 1024 * 1024) return;

    Packet *packet = (Packet *)malloc(sizeof(Packet));
    if (packet == NULL) return;
    packet->bytes = (uint8_t *)malloc((size_t)length);
    if (packet->bytes == NULL) {
        free(packet);
        return;
    }
    memcpy(packet->bytes, source, (size_t)length);
    packet->length = length;
    packet->next = NULL;

    pthread_mutex_lock(&queue_mutex);
    while (queue_size >= queue_limit) discard_head();
    if (queue_tail == NULL) queue_head = packet;
    else queue_tail->next = packet;
    queue_tail = packet;
    queue_size++;
    pthread_mutex_unlock(&queue_mutex);
}

static void receive_error(void *unused, void *error) {
    (void)unused;
    (void)error;
}

__attribute__((visibility("default")))
int camtro_start(const char *client_id, const char *p2p_server, int p2p_port,
                 const char *stun_server, int stun_port) {
    if (session != NULL) return -1;
    if (client_id == NULL || p2p_server == NULL || stun_server == NULL) return -2;
    clear_queue();
    session = VCTP2PSession_createWithUdid(client_id);
    if (session == NULL) return -3;
    callbacks.reserved = NULL;
    callbacks.receive = receive_packet;
    callbacks.error = receive_error;
    VCTP2PSession_setCallbacks(session, &callbacks);
    // Aiwit's working client registers with the rendezvous service with
    // encryptEnable=0.  Media packets remain protected with the per-preview
    // key; this flag applies only to VCTP2P signalling.
    VCTP2PSession_isencrypt(0);
    VCTP2PSession_run(session, p2p_server, p2p_port, stun_server, stun_port);
    return 0;
}

__attribute__((visibility("default")))
int camtro_connect(const char *peer) {
    if (session == NULL || peer == NULL) return -1;
    VCTP2PSession_startConnect(session, peer);
    return 0;
}

__attribute__((visibility("default")))
int camtro_disconnect(const char *peer) {
    if (session == NULL || peer == NULL) return -1;
    VCTP2PSession_stopConnect(session, peer);
    return 0;
}

__attribute__((visibility("default")))
int camtro_poll(uint8_t *destination, int capacity) {
    if (destination == NULL || capacity <= 0) return -1;
    pthread_mutex_lock(&queue_mutex);
    Packet *packet = queue_head;
    if (packet == NULL) {
        pthread_mutex_unlock(&queue_mutex);
        return 0;
    }
    if (packet->length > capacity) {
        int required = -packet->length;
        pthread_mutex_unlock(&queue_mutex);
        return required;
    }
    int length = packet->length;
    memcpy(destination, packet->bytes, (size_t)length);
    discard_head();
    pthread_mutex_unlock(&queue_mutex);
    return length;
}

__attribute__((visibility("default")))
int camtro_nat_type(void) {
    return session == NULL ? -1 : VCTP2PSession_natType(session);
}

__attribute__((visibility("default")))
void camtro_stop(void) {
    if (session != NULL) {
        VCTP2PSession_stop(session);
        session = NULL;
    }
    clear_queue();
}
