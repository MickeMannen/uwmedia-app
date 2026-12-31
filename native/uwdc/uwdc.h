/*
 * UWMedia's layer over libdivecomputer (roadmap v0.2.0 B1, spec §10.130):
 * the computers the library knows, a transport whose bytes the app's own
 * Bluetooth code carries, and a download that hands each dive over as
 * JSON. This file and uwdc.c are UWMedia's (Apache 2.0); the library they use is
 * libdivecomputer (LGPL 2.1 or later, third_party/libdivecomputer).
 *
 * Threads: uwdc_download blocks and is run on a thread of its own; every
 * other function may be called from any thread while it runs.
 */
#ifndef UWDC_H
#define UWDC_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#define UWDC_EXPORT __declspec(dllexport)
#else
#define UWDC_EXPORT __attribute__((visibility("default"))) __attribute__((used))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* The library's version, "0.10.0-devel (54d077e)". */
UWDC_EXPORT const char *uwdc_version(void);

/* The computers the library knows, in its order. */
UWDC_EXPORT int uwdc_descriptor_count(void);
UWDC_EXPORT const char *uwdc_descriptor_vendor(int index);
UWDC_EXPORT const char *uwdc_descriptor_product(int index);
/* The ways it can be reached (libdivecomputer's dc_transport_t bits;
 * Bluetooth LE is 32). */
UWDC_EXPORT unsigned int uwdc_descriptor_transports(int index);
/* The first computer that goes by this Bluetooth LE name, -1 for none. */
UWDC_EXPORT int uwdc_descriptor_for_ble(const char *name);

/* What a session has to say (uwdc_session_event). */
enum {
  UWDC_EVENT_NONE = 0,
  UWDC_EVENT_WRITE = 1,    /* bytes to send to the computer */
  UWDC_EVENT_PROGRESS = 2, /* "current/maximum" */
  UWDC_EVENT_DEVICE = 3,   /* "model,firmware,serial" */
  UWDC_EVENT_DIVE = 4,     /* a dive, as JSON */
  UWDC_EVENT_LOG = 5,      /* a line of the library's own log */
  UWDC_EVENT_DONE = 6,     /* the download ended: the status, as text */
};

typedef struct uwdc_session uwdc_session;

/* Called (from the download's thread) when the session has something to
 * say; it only wakes the app, which then asks with uwdc_session_event. */
typedef void (*uwdc_wake_t)(void);

UWDC_EXPORT uwdc_session *uwdc_session_new(uwdc_wake_t wake);
UWDC_EXPORT void uwdc_session_free(uwdc_session *session);

/* The Bluetooth name of the computer, which some computers' protocols
 * ask for. */
UWDC_EXPORT void uwdc_session_set_name(uwdc_session *session,
                                       const char *name);

/* Bytes that came from the computer: one call per packet received. */
UWDC_EXPORT void uwdc_session_push(uwdc_session *session, const uint8_t *data,
                                   size_t size);

/* The oldest thing the session has to say: its kind (UWDC_EVENT_NONE for
 * nothing), with its bytes at *data and their count at *size. They stay
 * until uwdc_session_pop. */
UWDC_EXPORT int uwdc_session_event(uwdc_session *session,
                                   const uint8_t **data, size_t *size);
UWDC_EXPORT void uwdc_session_pop(uwdc_session *session);

/* The bytes of the last UWDC_EVENT_WRITE were sent (ok != 0) or could not
 * be. The download waits for this before it goes on. */
UWDC_EXPORT void uwdc_session_written(uwdc_session *session, int ok);

/* Ends the download that runs, as soon as the library asks. */
UWDC_EXPORT void uwdc_session_cancel(uwdc_session *session);

/* Downloads the dives of the computer of this descriptor that are newer
 * than the one with this fingerprint (none: all), over Bluetooth LE
 * through the session. Blocks until it is over; the dives and the end
 * come as events. Returns libdivecomputer's status (0 for success). */
UWDC_EXPORT int uwdc_download(uwdc_session *session, int descriptor,
                              const uint8_t *fingerprint,
                              size_t fingerprint_size);

/* A dive's bytes as a computer of this descriptor stores them, read to
 * the same JSON a download gives (for tests, and for a dive kept as it
 * came). The text is the caller's to free with uwdc_free; NULL when the
 * bytes cannot be read. */
UWDC_EXPORT char *uwdc_parse(int descriptor, const uint8_t *data, size_t size);
UWDC_EXPORT void uwdc_free(void *pointer);

#ifdef __cplusplus
}
#endif
#endif /* UWDC_H */
