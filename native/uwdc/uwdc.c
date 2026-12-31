/*
 * UWMedia's layer over libdivecomputer: see uwdc.h. UWMedia's own (Apache 2.0).
 */
#include "uwdc.h"

#include <limits.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <libdivecomputer/ble.h>
#include <libdivecomputer/common.h>
#include <libdivecomputer/context.h>
#include <libdivecomputer/custom.h>
#include <libdivecomputer/descriptor.h>
#include <libdivecomputer/device.h>
#include <libdivecomputer/iterator.h>
#include <libdivecomputer/parser.h>
#include <libdivecomputer/version.h>

/* ---- A lock and a condition, on every system. ---- */

#if defined(_WIN32)
#include <windows.h>
typedef SRWLOCK uw_lock;
typedef CONDITION_VARIABLE uw_cond;
#define UW_LOCK_INIT SRWLOCK_INIT
static void uw_lock_init(uw_lock *l) { InitializeSRWLock(l); }
static void uw_cond_init(uw_cond *c) { InitializeConditionVariable(c); }
static void uw_lock_free(uw_lock *l) { (void)l; }
static void uw_cond_free(uw_cond *c) { (void)c; }
static void uw_acquire(uw_lock *l) { AcquireSRWLockExclusive(l); }
static void uw_release(uw_lock *l) { ReleaseSRWLockExclusive(l); }
static void uw_signal(uw_cond *c) { WakeAllConditionVariable(c); }
/* Waits [ms] at most (below 0: for ever); 0 when the time ran out. */
static int uw_wait(uw_cond *c, uw_lock *l, int ms) {
  return SleepConditionVariableSRW(c, l, ms < 0 ? INFINITE : (DWORD)ms, 0) != 0;
}
static void uw_sleep(unsigned int ms) { Sleep(ms); }
#else
#include <errno.h>
#include <pthread.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
typedef pthread_mutex_t uw_lock;
typedef pthread_cond_t uw_cond;
#define UW_LOCK_INIT PTHREAD_MUTEX_INITIALIZER
static void uw_lock_init(uw_lock *l) { pthread_mutex_init(l, NULL); }
static void uw_cond_init(uw_cond *c) { pthread_cond_init(c, NULL); }
static void uw_lock_free(uw_lock *l) { pthread_mutex_destroy(l); }
static void uw_cond_free(uw_cond *c) { pthread_cond_destroy(c); }
static void uw_acquire(uw_lock *l) { pthread_mutex_lock(l); }
static void uw_release(uw_lock *l) { pthread_mutex_unlock(l); }
static void uw_signal(uw_cond *c) { pthread_cond_broadcast(c); }
static int uw_wait(uw_cond *c, uw_lock *l, int ms) {
  if (ms < 0) {
    pthread_cond_wait(c, l);
    return 1;
  }
  struct timeval now;
  gettimeofday(&now, NULL);
  struct timespec until;
  long long usec = (long long)now.tv_usec + (long long)ms * 1000;
  until.tv_sec = now.tv_sec + (time_t)(usec / 1000000);
  until.tv_nsec = (long)(usec % 1000000) * 1000;
  return pthread_cond_timedwait(c, l, &until) != ETIMEDOUT;
}
static void uw_sleep(unsigned int ms) { usleep((useconds_t)ms * 1000); }
#endif

/* ---- Text that grows. ---- */

typedef struct {
  char *text;
  size_t size;
  size_t room;
  int failed;
} uw_text;

static void text_add(uw_text *t, const char *s, size_t n) {
  if (t->failed) {
    return;
  }
  if (t->size + n + 1 > t->room) {
    size_t room = t->room ? t->room * 2 : 4096;
    while (room < t->size + n + 1) {
      room *= 2;
    }
    char *grown = (char *)realloc(t->text, room);
    if (grown == NULL) {
      t->failed = 1;
      return;
    }
    t->text = grown;
    t->room = room;
  }
  memcpy(t->text + t->size, s, n);
  t->size += n;
  t->text[t->size] = 0;
}

static void text_str(uw_text *t, const char *s) { text_add(t, s, strlen(s)); }

static void text_int(uw_text *t, long long v) {
  char buf[32];
  int n = snprintf(buf, sizeof buf, "%lld", v);
  text_add(t, buf, (size_t)n);
}

/* A number with three decimals, written without the C library's locale
 * (a desktop toolkit may have set a decimal comma). */
static void text_num(uw_text *t, double v) {
  if (!(v == v) || v > 1e15 || v < -1e15) {
    text_str(t, "null");
    return;
  }
  long long milli = (long long)(v * 1000.0 + (v < 0 ? -0.5 : 0.5));
  if (milli < 0) {
    text_str(t, "-");
    milli = -milli;
  }
  char buf[48];
  int n = snprintf(buf, sizeof buf, "%lld.%03d", milli / 1000,
                   (int)(milli % 1000));
  text_add(t, buf, (size_t)n);
}

/* ---- The computers. ---- */

static uw_lock g_lock = UW_LOCK_INIT;
static dc_descriptor_t **g_descriptors = NULL;
static int g_count = -1;

static void descriptors_load(void) {
  uw_acquire(&g_lock);
  if (g_count < 0) {
    int count = 0;
    int room = 0;
    dc_descriptor_t **list = NULL;
    dc_iterator_t *iterator = NULL;
    if (dc_descriptor_iterator_new(&iterator, NULL) == DC_STATUS_SUCCESS) {
      dc_descriptor_t *descriptor = NULL;
      while (dc_iterator_next(iterator, &descriptor) == DC_STATUS_SUCCESS) {
        if (count == room) {
          room = room ? room * 2 : 256;
          dc_descriptor_t **grown = (dc_descriptor_t **)realloc(
              list, (size_t)room * sizeof *list);
          if (grown == NULL) {
            dc_descriptor_free(descriptor);
            break;
          }
          list = grown;
        }
        list[count++] = descriptor;
      }
      dc_iterator_free(iterator);
    }
    g_descriptors = list;
    g_count = count;
  }
  uw_release(&g_lock);
}

static dc_descriptor_t *descriptor_at(int index) {
  descriptors_load();
  return index >= 0 && index < g_count ? g_descriptors[index] : NULL;
}

const char *uwdc_version(void) {
  static char text[64];
  uw_acquire(&g_lock);
  if (text[0] == 0) {
    snprintf(text, sizeof text, "%s", dc_version(NULL));
  }
  uw_release(&g_lock);
  return text;
}

int uwdc_descriptor_count(void) {
  descriptors_load();
  return g_count;
}

const char *uwdc_descriptor_vendor(int index) {
  dc_descriptor_t *d = descriptor_at(index);
  return d ? dc_descriptor_get_vendor(d) : "";
}

const char *uwdc_descriptor_product(int index) {
  dc_descriptor_t *d = descriptor_at(index);
  return d ? dc_descriptor_get_product(d) : "";
}

unsigned int uwdc_descriptor_transports(int index) {
  dc_descriptor_t *d = descriptor_at(index);
  return d ? dc_descriptor_get_transports(d) : 0;
}

/* Whether [text] holds [part], whatever the case. */
static int holds(const char *text, const char *part) {
  size_t n = strlen(part);
  if (n == 0) {
    return 0;
  }
  for (; *text; text++) {
    size_t i = 0;
    while (i < n && text[i] &&
           ((text[i] | 32) == (part[i] | 32) ||
            text[i] == part[i])) {
      i++;
    }
    if (i == n) {
      return 1;
    }
  }
  return 0;
}

/* The library tells a maker's family by the name, not the model: of the
 * computers that go by this name, the one whose model's name is in it
 * (the longest such), else the first. */
int uwdc_descriptor_for_ble(const char *name) {
  if (name == NULL || name[0] == 0) {
    return -1;
  }
  descriptors_load();
  int first = -1;
  int best = -1;
  size_t best_length = 0;
  for (int i = 0; i < g_count; i++) {
    dc_descriptor_t *d = g_descriptors[i];
    if (!(dc_descriptor_get_transports(d) & DC_TRANSPORT_BLE) ||
        !dc_descriptor_filter(d, DC_TRANSPORT_BLE, name)) {
      continue;
    }
    if (first < 0) {
      first = i;
    }
    const char *product = dc_descriptor_get_product(d);
    size_t length = strlen(product);
    if (length > best_length && holds(name, product)) {
      best = i;
      best_length = length;
    }
  }
  return best >= 0 ? best : first;
}

/* ---- A session. ---- */

typedef struct uw_item {
  struct uw_item *next;
  int kind;
  size_t size;
  size_t taken; /* of a received packet: the bytes read already */
  uint8_t data[1];
} uw_item;

struct uwdc_session {
  uw_lock lock;
  uw_cond cond;
  uwdc_wake_t wake;
  uw_item *events, *events_end;     /* to the app */
  uw_item *received, *received_end; /* from the computer */
  int written; /* 0 waiting, 1 sent, -1 failed */
  int cancelled;
  int timeout; /* of a read, ms; below 0 for ever */
  char name[128];
  dc_device_t *device;
  const uint8_t *fingerprint;
  size_t fingerprint_size;
  int dives;
};

static uw_item *item_new(int kind, const void *data, size_t size) {
  uw_item *item = (uw_item *)malloc(sizeof(uw_item) + size);
  if (item == NULL) {
    return NULL;
  }
  item->next = NULL;
  item->kind = kind;
  item->size = size;
  item->taken = 0;
  if (size) {
    memcpy(item->data, data, size);
  }
  item->data[size] = 0;
  return item;
}

static void say(uwdc_session *s, int kind, const void *data, size_t size) {
  uw_item *item = item_new(kind, data, size);
  if (item == NULL) {
    return;
  }
  uw_acquire(&s->lock);
  if (s->events_end) {
    s->events_end->next = item;
  } else {
    s->events = item;
  }
  s->events_end = item;
  uw_release(&s->lock);
  if (s->wake) {
    s->wake();
  }
}

static void sayf(uwdc_session *s, int kind, const char *format, ...) {
  char buf[512];
  va_list args;
  va_start(args, format);
  int n = vsnprintf(buf, sizeof buf, format, args);
  va_end(args);
  if (n < 0) {
    return;
  }
  say(s, kind, buf, (size_t)n < sizeof buf ? (size_t)n : sizeof buf - 1);
}

uwdc_session *uwdc_session_new(uwdc_wake_t wake) {
  uwdc_session *s = (uwdc_session *)calloc(1, sizeof *s);
  if (s == NULL) {
    return NULL;
  }
  uw_lock_init(&s->lock);
  uw_cond_init(&s->cond);
  s->wake = wake;
  s->timeout = -1;
  return s;
}

static void items_free(uw_item *item) {
  while (item) {
    uw_item *next = item->next;
    free(item);
    item = next;
  }
}

void uwdc_session_free(uwdc_session *s) {
  if (s == NULL) {
    return;
  }
  items_free(s->events);
  items_free(s->received);
  uw_cond_free(&s->cond);
  uw_lock_free(&s->lock);
  free(s);
}

void uwdc_session_set_name(uwdc_session *s, const char *name) {
  uw_acquire(&s->lock);
  snprintf(s->name, sizeof s->name, "%s", name ? name : "");
  uw_release(&s->lock);
}

void uwdc_session_push(uwdc_session *s, const uint8_t *data, size_t size) {
  uw_item *item = item_new(0, data, size);
  if (item == NULL) {
    return;
  }
  uw_acquire(&s->lock);
  if (s->received_end) {
    s->received_end->next = item;
  } else {
    s->received = item;
  }
  s->received_end = item;
  uw_signal(&s->cond);
  uw_release(&s->lock);
}

int uwdc_session_event(uwdc_session *s, const uint8_t **data, size_t *size) {
  int kind = UWDC_EVENT_NONE;
  uw_acquire(&s->lock);
  if (s->events) {
    kind = s->events->kind;
    *data = s->events->data;
    *size = s->events->size;
  }
  uw_release(&s->lock);
  return kind;
}

void uwdc_session_pop(uwdc_session *s) {
  uw_acquire(&s->lock);
  uw_item *item = s->events;
  if (item) {
    s->events = item->next;
    if (s->events == NULL) {
      s->events_end = NULL;
    }
  }
  uw_release(&s->lock);
  free(item);
}

void uwdc_session_written(uwdc_session *s, int ok) {
  uw_acquire(&s->lock);
  s->written = ok ? 1 : -1;
  uw_signal(&s->cond);
  uw_release(&s->lock);
}

void uwdc_session_cancel(uwdc_session *s) {
  uw_acquire(&s->lock);
  s->cancelled = 1;
  uw_signal(&s->cond);
  uw_release(&s->lock);
}

/* ---- The transport libdivecomputer talks through. ---- */

/* How long a write may take before the app has sent it. */
#define UW_WRITE_MS 15000
/* A wait is taken in steps of this, so that a cancel is heard. */
#define UW_STEP_MS 200

/* With the lock held: waits for a packet, [ms] at most (below 0: for
 * ever). */
static dc_status_t received_wait(uwdc_session *s, int ms) {
  int left = ms;
  while (s->received == NULL) {
    if (s->cancelled) {
      return DC_STATUS_CANCELLED;
    }
    if (ms >= 0 && left <= 0) {
      return DC_STATUS_TIMEOUT;
    }
    int step = ms < 0 || left > UW_STEP_MS ? UW_STEP_MS : left;
    uw_wait(&s->cond, &s->lock, step);
    left -= step;
  }
  return DC_STATUS_SUCCESS;
}

static dc_status_t io_set_timeout(void *userdata, int timeout) {
  uwdc_session *s = (uwdc_session *)userdata;
  uw_acquire(&s->lock);
  s->timeout = timeout;
  uw_release(&s->lock);
  return DC_STATUS_SUCCESS;
}

static dc_status_t io_get_available(void *userdata, size_t *value) {
  uwdc_session *s = (uwdc_session *)userdata;
  size_t total = 0;
  uw_acquire(&s->lock);
  for (uw_item *item = s->received; item; item = item->next) {
    total += item->size - item->taken;
  }
  uw_release(&s->lock);
  *value = total;
  return DC_STATUS_SUCCESS;
}

static dc_status_t io_poll(void *userdata, int timeout) {
  uwdc_session *s = (uwdc_session *)userdata;
  uw_acquire(&s->lock);
  dc_status_t status = received_wait(s, timeout);
  uw_release(&s->lock);
  return status;
}

/* One packet a read, as Bluetooth LE gives them; a packet longer than
 * what is asked for is handed over in parts. */
static dc_status_t io_read(void *userdata, void *data, size_t size,
                           size_t *actual) {
  uwdc_session *s = (uwdc_session *)userdata;
  size_t copied = 0;
  uw_acquire(&s->lock);
  dc_status_t status = received_wait(s, s->timeout);
  if (status == DC_STATUS_SUCCESS) {
    uw_item *item = s->received;
    copied = item->size - item->taken;
    if (copied > size) {
      copied = size;
    }
    memcpy(data, item->data + item->taken, copied);
    item->taken += copied;
    if (item->taken == item->size) {
      s->received = item->next;
      if (s->received == NULL) {
        s->received_end = NULL;
      }
      free(item);
    }
  }
  uw_release(&s->lock);
  if (actual) {
    *actual = copied;
  }
  return status;
}

static dc_status_t io_write(void *userdata, const void *data, size_t size,
                            size_t *actual) {
  uwdc_session *s = (uwdc_session *)userdata;
  uw_acquire(&s->lock);
  s->written = 0;
  uw_release(&s->lock);
  say(s, UWDC_EVENT_WRITE, data, size);
  dc_status_t status = DC_STATUS_SUCCESS;
  uw_acquire(&s->lock);
  int left = UW_WRITE_MS;
  while (s->written == 0) {
    if (s->cancelled) {
      status = DC_STATUS_CANCELLED;
      break;
    }
    if (left <= 0) {
      status = DC_STATUS_TIMEOUT;
      break;
    }
    uw_wait(&s->cond, &s->lock, UW_STEP_MS);
    left -= UW_STEP_MS;
  }
  if (status == DC_STATUS_SUCCESS && s->written < 0) {
    status = DC_STATUS_IO;
  }
  uw_release(&s->lock);
  if (actual) {
    *actual = status == DC_STATUS_SUCCESS ? size : 0;
  }
  return status;
}

static dc_status_t io_ioctl(void *userdata, unsigned int request, void *data,
                            size_t size) {
  uwdc_session *s = (uwdc_session *)userdata;
  if (request == DC_IOCTL_BLE_GET_NAME) {
    uw_acquire(&s->lock);
    size_t n = strlen(s->name);
    dc_status_t status = DC_STATUS_SUCCESS;
    if (n == 0 || n + 1 > size) {
      status = DC_STATUS_UNSUPPORTED;
    } else {
      memcpy(data, s->name, n + 1);
    }
    uw_release(&s->lock);
    return status;
  }
  return DC_STATUS_UNSUPPORTED;
}

static dc_status_t io_purge(void *userdata, dc_direction_t direction) {
  uwdc_session *s = (uwdc_session *)userdata;
  if (direction & DC_DIRECTION_INPUT) {
    uw_acquire(&s->lock);
    items_free(s->received);
    s->received = s->received_end = NULL;
    uw_release(&s->lock);
  }
  return DC_STATUS_SUCCESS;
}

static dc_status_t io_sleep(void *userdata, unsigned int milliseconds) {
  (void)userdata;
  uw_sleep(milliseconds);
  return DC_STATUS_SUCCESS;
}

static dc_status_t io_close(void *userdata) {
  (void)userdata;
  return DC_STATUS_SUCCESS;
}

static const dc_custom_cbs_t g_io = {
    io_set_timeout, /* set_timeout */
    NULL,           /* set_break */
    NULL,           /* set_dtr */
    NULL,           /* set_rts */
    NULL,           /* get_lines */
    io_get_available,
    NULL, /* configure */
    io_poll,
    io_read,
    io_write,
    io_ioctl,
    NULL, /* flush */
    io_purge,
    io_sleep,
    io_close,
};

/* ---- A dive, as JSON. ---- */

typedef struct {
  uw_text *text;
  int open; /* a sample's object is open */
  int any;  /* a sample was written before */
} uw_samples;

static void sample_cb(dc_sample_type_t type, const dc_sample_value_t *value,
                      void *userdata) {
  uw_samples *w = (uw_samples *)userdata;
  uw_text *t = w->text;
  if (type == DC_SAMPLE_TIME) {
    if (w->open) {
      text_str(t, "}");
    }
    text_str(t, w->any ? ",{\"t\":" : "{\"t\":");
    text_int(t, value->time);
    w->open = 1;
    w->any = 1;
    return;
  }
  if (!w->open) {
    return;
  }
  switch (type) {
  case DC_SAMPLE_DEPTH:
    text_str(t, ",\"d\":");
    text_num(t, value->depth);
    break;
  case DC_SAMPLE_PRESSURE:
    text_str(t, ",\"p");
    text_int(t, value->pressure.tank);
    text_str(t, "\":");
    text_num(t, value->pressure.value);
    break;
  case DC_SAMPLE_TEMPERATURE:
    text_str(t, ",\"c\":");
    text_num(t, value->temperature);
    break;
  case DC_SAMPLE_RBT:
    text_str(t, ",\"rbt\":");
    text_int(t, value->rbt);
    break;
  case DC_SAMPLE_HEARTBEAT:
    text_str(t, ",\"hb\":");
    text_int(t, value->heartbeat);
    break;
  case DC_SAMPLE_BEARING:
    text_str(t, ",\"b\":");
    text_int(t, value->bearing);
    break;
  case DC_SAMPLE_SETPOINT:
    text_str(t, ",\"sp\":");
    text_num(t, value->setpoint);
    break;
  case DC_SAMPLE_PPO2:
    text_str(t, ",\"o");
    if (value->ppo2.sensor != DC_SENSOR_NONE) {
      text_int(t, value->ppo2.sensor);
    }
    text_str(t, "\":");
    text_num(t, value->ppo2.value);
    break;
  case DC_SAMPLE_CNS:
    text_str(t, ",\"cns\":");
    text_num(t, value->cns);
    break;
  case DC_SAMPLE_DECO:
    /* The kind (0 no stop, 1 safety, 2 deco, 3 deep stop), the stop's
     * depth and its time or the no-stop time (seconds), the time to the
     * surface. */
    text_str(t, ",\"dk\":");
    text_int(t, value->deco.type);
    text_str(t, ",\"dd\":");
    text_num(t, value->deco.depth);
    text_str(t, ",\"ds\":");
    text_int(t, value->deco.time);
    text_str(t, ",\"tts\":");
    text_int(t, value->deco.tts);
    break;
  case DC_SAMPLE_GASMIX:
    text_str(t, ",\"g\":");
    text_int(t, value->gasmix);
    break;
  case DC_SAMPLE_EVENT:
    text_str(t, ",\"e");
    text_int(t, value->event.type);
    text_str(t, "\":");
    text_int(t, value->event.value);
    break;
  default:
    break;
  }
}

static void field_num(uw_text *t, dc_parser_t *parser, dc_field_type_t type,
                      const char *name) {
  double value = 0;
  if (dc_parser_get_field(parser, type, 0, &value) == DC_STATUS_SUCCESS) {
    text_str(t, ",\"");
    text_str(t, name);
    text_str(t, "\":");
    text_num(t, value);
  }
}

static void dive_json(uw_text *t, dc_parser_t *parser,
                      const unsigned char *fingerprint, unsigned int fsize) {
  static const char hex[] = "0123456789abcdef";
  text_str(t, "{\"fingerprint\":\"");
  for (unsigned int i = 0; i < fsize; i++) {
    char pair[2] = {hex[fingerprint[i] >> 4], hex[fingerprint[i] & 15]};
    text_add(t, pair, 2);
  }
  text_str(t, "\"");

  dc_datetime_t when;
  memset(&when, 0, sizeof when);
  if (dc_parser_get_datetime(parser, &when) == DC_STATUS_SUCCESS) {
    char buf[40];
    int n = snprintf(buf, sizeof buf, "%04d-%02d-%02dT%02d:%02d:%02d",
                     when.year, when.month, when.day, when.hour, when.minute,
                     when.second);
    text_str(t, ",\"datetime\":\"");
    text_add(t, buf, (size_t)n);
    text_str(t, "\"");
    if (when.timezone != DC_TIMEZONE_NONE) {
      text_str(t, ",\"timezone\":");
      text_int(t, when.timezone);
    }
  }

  unsigned int seconds = 0;
  if (dc_parser_get_field(parser, DC_FIELD_DIVETIME, 0, &seconds) ==
      DC_STATUS_SUCCESS) {
    text_str(t, ",\"divetime\":");
    text_int(t, seconds);
  }
  field_num(t, parser, DC_FIELD_MAXDEPTH, "maxdepth");
  field_num(t, parser, DC_FIELD_AVGDEPTH, "avgdepth");
  field_num(t, parser, DC_FIELD_TEMPERATURE_SURFACE, "temp_surface");
  field_num(t, parser, DC_FIELD_TEMPERATURE_MINIMUM, "temp_min");
  field_num(t, parser, DC_FIELD_TEMPERATURE_MAXIMUM, "temp_max");
  field_num(t, parser, DC_FIELD_ATMOSPHERIC, "atmospheric");

  dc_salinity_t salinity;
  if (dc_parser_get_field(parser, DC_FIELD_SALINITY, 0, &salinity) ==
      DC_STATUS_SUCCESS) {
    text_str(t, ",\"water\":");
    text_int(t, salinity.type);
    text_str(t, ",\"density\":");
    text_num(t, salinity.density);
  }
  dc_divemode_t mode;
  if (dc_parser_get_field(parser, DC_FIELD_DIVEMODE, 0, &mode) ==
      DC_STATUS_SUCCESS) {
    text_str(t, ",\"divemode\":");
    text_int(t, mode);
  }
  dc_decomodel_t model;
  if (dc_parser_get_field(parser, DC_FIELD_DECOMODEL, 0, &model) ==
      DC_STATUS_SUCCESS) {
    text_str(t, ",\"decomodel\":");
    text_int(t, model.type);
    text_str(t, ",\"conservatism\":");
    text_int(t, model.conservatism);
    if (model.type == DC_DECOMODEL_BUHLMANN) {
      text_str(t, ",\"gf_low\":");
      text_int(t, model.params.gf.low);
      text_str(t, ",\"gf_high\":");
      text_int(t, model.params.gf.high);
    }
  }

  unsigned int mixes = 0;
  if (dc_parser_get_field(parser, DC_FIELD_GASMIX_COUNT, 0, &mixes) ==
      DC_STATUS_SUCCESS) {
    text_str(t, ",\"gasmixes\":[");
    int any = 0;
    for (unsigned int i = 0; i < mixes; i++) {
      dc_gasmix_t mix;
      memset(&mix, 0, sizeof mix);
      if (dc_parser_get_field(parser, DC_FIELD_GASMIX, i, &mix) !=
          DC_STATUS_SUCCESS) {
        /* The places stay as the samples name them. */
        text_str(t, any ? ",null" : "null");
        any = 1;
        continue;
      }
      text_str(t, any ? ",{\"o2\":" : "{\"o2\":");
      text_num(t, mix.oxygen);
      text_str(t, ",\"he\":");
      text_num(t, mix.helium);
      text_str(t, ",\"usage\":");
      text_int(t, mix.usage);
      text_str(t, "}");
      any = 1;
    }
    text_str(t, "]");
  }

  unsigned int tanks = 0;
  if (dc_parser_get_field(parser, DC_FIELD_TANK_COUNT, 0, &tanks) ==
      DC_STATUS_SUCCESS) {
    text_str(t, ",\"tanks\":[");
    int any = 0;
    for (unsigned int i = 0; i < tanks; i++) {
      dc_tank_t tank;
      memset(&tank, 0, sizeof tank);
      if (dc_parser_get_field(parser, DC_FIELD_TANK, i, &tank) !=
          DC_STATUS_SUCCESS) {
        text_str(t, any ? ",null" : "null");
        any = 1;
        continue;
      }
      text_str(t, any ? ",{\"gasmix\":" : "{\"gasmix\":");
      if (tank.gasmix == DC_GASMIX_UNKNOWN) {
        text_str(t, "null");
      } else {
        text_int(t, tank.gasmix);
      }
      text_str(t, ",\"type\":");
      text_int(t, tank.type);
      text_str(t, ",\"volume\":");
      text_num(t, tank.volume);
      text_str(t, ",\"workpressure\":");
      text_num(t, tank.workpressure);
      text_str(t, ",\"begin\":");
      text_num(t, tank.beginpressure);
      text_str(t, ",\"end\":");
      text_num(t, tank.endpressure);
      text_str(t, ",\"usage\":");
      text_int(t, tank.usage);
      text_str(t, "}");
      any = 1;
    }
    text_str(t, "]");
  }

  text_str(t, ",\"samples\":[");
  uw_samples samples = {t, 0, 0};
  dc_status_t status = dc_parser_samples_foreach(parser, sample_cb, &samples);
  if (samples.open) {
    text_str(t, "}");
  }
  text_str(t, "]");
  if (status != DC_STATUS_SUCCESS) {
    text_str(t, ",\"samples_status\":");
    text_int(t, status);
  }
  text_str(t, "}");
}

char *uwdc_parse(int descriptor, const uint8_t *data, size_t size) {
  dc_descriptor_t *d = descriptor_at(descriptor);
  if (d == NULL) {
    return NULL;
  }
  dc_context_t *context = NULL;
  if (dc_context_new(&context) != DC_STATUS_SUCCESS) {
    return NULL;
  }
  char *result = NULL;
  dc_parser_t *parser = NULL;
  if (dc_parser_new2(&parser, context, d, data, size) == DC_STATUS_SUCCESS) {
    uw_text text = {NULL, 0, 0, 0};
    dive_json(&text, parser, NULL, 0);
    if (text.failed) {
      free(text.text);
    } else {
      result = text.text;
    }
    dc_parser_destroy(parser);
  }
  dc_context_free(context);
  return result;
}

void uwdc_free(void *pointer) { free(pointer); }

/* ---- The download. ---- */

static const char *status_text(dc_status_t status) {
  switch (status) {
  case DC_STATUS_SUCCESS:
    return "success";
  case DC_STATUS_DONE:
    return "done";
  case DC_STATUS_UNSUPPORTED:
    return "unsupported";
  case DC_STATUS_INVALIDARGS:
    return "invalid arguments";
  case DC_STATUS_NOMEMORY:
    return "out of memory";
  case DC_STATUS_NODEVICE:
    return "no device";
  case DC_STATUS_NOACCESS:
    return "no access";
  case DC_STATUS_IO:
    return "input/output error";
  case DC_STATUS_TIMEOUT:
    return "timeout";
  case DC_STATUS_PROTOCOL:
    return "protocol error";
  case DC_STATUS_DATAFORMAT:
    return "data format error";
  case DC_STATUS_CANCELLED:
    return "cancelled";
  default:
    return "unknown error";
  }
}

static int cancel_cb(void *userdata) {
  uwdc_session *s = (uwdc_session *)userdata;
  uw_acquire(&s->lock);
  int cancelled = s->cancelled;
  uw_release(&s->lock);
  return cancelled;
}

static void event_cb(dc_device_t *device, dc_event_type_t event,
                     const void *data, void *userdata) {
  uwdc_session *s = (uwdc_session *)userdata;
  if (event == DC_EVENT_PROGRESS) {
    const dc_event_progress_t *p = (const dc_event_progress_t *)data;
    sayf(s, UWDC_EVENT_PROGRESS, "%u/%u", p->current, p->maximum);
  } else if (event == DC_EVENT_DEVINFO) {
    const dc_event_devinfo_t *info = (const dc_event_devinfo_t *)data;
    sayf(s, UWDC_EVENT_DEVICE, "%u,%u,%u", info->model, info->firmware,
         info->serial);
    /* Only the dives after the one the app has: set once the computer
     * has said which one it is. */
    if (s->fingerprint_size > 0) {
      dc_device_set_fingerprint(device, s->fingerprint,
                                (unsigned int)s->fingerprint_size);
    }
  }
}

static int dive_cb(const unsigned char *data, unsigned int size,
                   const unsigned char *fingerprint, unsigned int fsize,
                   void *userdata) {
  uwdc_session *s = (uwdc_session *)userdata;
  dc_parser_t *parser = NULL;
  dc_status_t status = dc_parser_new(&parser, s->device, data, size);
  if (status != DC_STATUS_SUCCESS) {
    sayf(s, UWDC_EVENT_LOG, "a dive could not be read (%s)",
         status_text(status));
    return 1;
  }
  uw_text text = {NULL, 0, 0, 0};
  dive_json(&text, parser, fingerprint, fsize);
  dc_parser_destroy(parser);
  if (!text.failed && text.text) {
    say(s, UWDC_EVENT_DIVE, text.text, text.size);
    s->dives++;
  }
  free(text.text);
  return cancel_cb(s) ? 0 : 1;
}

static void log_cb(dc_context_t *context, dc_loglevel_t level,
                   const char *file, unsigned int line, const char *function,
                   const char *message, void *userdata) {
  (void)context;
  (void)file;
  (void)line;
  uwdc_session *s = (uwdc_session *)userdata;
  sayf(s, UWDC_EVENT_LOG, "%s: %s [%s]",
       level == DC_LOGLEVEL_ERROR ? "error" : "warning", message, function);
}

int uwdc_download(uwdc_session *s, int descriptor, const uint8_t *fingerprint,
                  size_t fingerprint_size) {
  dc_status_t status = DC_STATUS_INVALIDARGS;
  dc_context_t *context = NULL;
  dc_iostream_t *stream = NULL;
  dc_device_t *device = NULL;
  dc_descriptor_t *d = descriptor_at(descriptor);
  if (d == NULL) {
    goto done;
  }
  s->fingerprint = fingerprint;
  s->fingerprint_size = fingerprint_size;
  s->dives = 0;

  status = dc_context_new(&context);
  if (status != DC_STATUS_SUCCESS) {
    goto done;
  }
  dc_context_set_loglevel(context, DC_LOGLEVEL_WARNING);
  dc_context_set_logfunc(context, log_cb, s);

  status = dc_custom_open(&stream, context, DC_TRANSPORT_BLE, &g_io, s);
  if (status != DC_STATUS_SUCCESS) {
    goto done;
  }
  status = dc_device_open(&device, context, d, stream);
  if (status != DC_STATUS_SUCCESS) {
    goto done;
  }
  s->device = device;
  dc_device_set_cancel(device, cancel_cb, s);
  dc_device_set_events(device, DC_EVENT_PROGRESS | DC_EVENT_DEVINFO, event_cb,
                       s);
  status = dc_device_foreach(device, dive_cb, s);

done:
  if (device) {
    dc_device_close(device);
    s->device = NULL;
  }
  if (stream) {
    dc_iostream_close(stream);
  }
  if (context) {
    dc_context_free(context);
  }
  s->fingerprint = NULL;
  s->fingerprint_size = 0;
  sayf(s, UWDC_EVENT_DONE, "%d,%d,%s", (int)status, s->dives,
       status_text(status));
  return (int)status;
}
