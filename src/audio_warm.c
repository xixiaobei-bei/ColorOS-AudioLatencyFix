/*
 * audio-warm: keep BOTH Android audio output paths warm.
 *
 * Why two streams:
 *   On ColorOS/OPlus (AIDL audio HAL + MMAP_NOIRQ), AAudio LOW_LATENCY streams
 *   land on a dedicated AudioMmapOut_* (DIRECT|MMAP_NOIRQ) thread, while
 *   AudioTrack / OpenSL ES / AAudio NONE streams land on AudioOut_* (MIXER)
 *   threads. Keeping only one warm leaves games using the other API with a
 *   cold-start silence penalty. So we hold:
 *
 *     [0] SHARED + LOW_LATENCY + USAGE_GAME -> AudioMmapOut_* (Oboe/AAudio)
 *     [1] SHARED + PERFORMANCE_NONE + USAGE_GAME -> AudioOut_* (AudioTrack/SL ES)
 *
 *   Both write an inaudible -90 dBFS +/-1 LSB dither (never pure silence, so
 *   the DSP/smart-PA silence detector cannot power down), and both use SHARED
 *   mode so a game can still acquire an EXCLUSIVE MMAP stream.
 *
 * Build (Android NDK r21e+, arm64):
 *   aarch64-linux-android28-clang -O2 -Wall -Wextra -fPIE -pie \
 *       -o audio-warm audio_warm.c -laaudio -llog
 */

#define LOG_TAG "audio-warm"

#include <aaudio/AAudio.h>
#include <android/log.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO,  LOG_TAG, __VA_ARGS__)
#define ALOGW(...) __android_log_print(ANDROID_LOG_WARN,  LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

#define MAX_STREAMS 2

struct warm_stream {
    AAudioStream *s;
    int16_t *buf;
    size_t frames;
    int burst;
    int rate;
    int low_latency;
    int backoff_ms;
    int64_t last_xruns;
};

static volatile sig_atomic_t g_stop = 0;

static void handle_signal(int sig) {
    (void)sig;
    g_stop = 1;
}

static void sleep_ms(int ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

static int open_pm_qos(int usec) {
    int fd = open("/dev/cpu_dma_latency", O_RDWR | O_CLOEXEC);
    if (fd < 0) {
        ALOGW("pm_qos: cannot open /dev/cpu_dma_latency: %s", strerror(errno));
        return -1;
    }
    int32_t v = (int32_t)usec;
    if (write(fd, &v, sizeof(v)) != (ssize_t)sizeof(v)) {
        ALOGW("pm_qos: write failed: %s", strerror(errno));
        close(fd);
        return -1;
    }
    ALOGI("pm_qos: holding cpu_dma_latency <= %d us", usec);
    return fd;
}

static aaudio_result_t open_warm_stream(struct warm_stream *w, int requested_rate, int dither) {
    AAudioStreamBuilder *builder = NULL;
    aaudio_result_t r = AAudio_createStreamBuilder(&builder);
    if (r != AAUDIO_OK || builder == NULL) {
        ALOGE("AAudio_createStreamBuilder failed: %d (%s)", r, AAudio_convertResultToText(r));
        return r != AAUDIO_OK ? r : AAUDIO_ERROR_INTERNAL;
    }

    AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setPerformanceMode(
        builder, w->low_latency ? AAUDIO_PERFORMANCE_MODE_LOW_LATENCY
                                : AAUDIO_PERFORMANCE_MODE_NONE);
    AAudioStreamBuilder_setFormat(builder, AAUDIO_FORMAT_PCM_I16);
    AAudioStreamBuilder_setChannelCount(builder, 2);
    AAudioStreamBuilder_setUsage(builder, AAUDIO_USAGE_GAME);
    AAudioStreamBuilder_setContentType(builder, AAUDIO_CONTENT_TYPE_MUSIC);
    if (requested_rate > 0) {
        AAudioStreamBuilder_setSampleRate(builder, requested_rate);
    }

    r = AAudioStreamBuilder_openStream(builder, &w->s);
    AAudioStreamBuilder_delete(builder);
    if (r != AAUDIO_OK || w->s == NULL) {
        ALOGE("stream[%d] openStream failed: %d (%s)",
              w->low_latency, r, AAudio_convertResultToText(r));
        return r != AAUDIO_OK ? r : AAUDIO_ERROR_INTERNAL;
    }

    w->burst = AAudioStream_getFramesPerBurst(w->s);
    w->rate  = AAudioStream_getSampleRate(w->s);
    int32_t cap = AAudioStream_getBufferCapacityInFrames(w->s);
    int32_t target = w->burst * 4 < cap ? w->burst * 4 : cap;
    AAudioStream_setBufferSizeInFrames(w->s, target);

    size_t need = (size_t)w->burst * 4;
    if (need < 256) need = 256;
    if (need != w->frames) {
        int16_t *tmp = (int16_t *)realloc(w->buf, need * 2 * sizeof(int16_t));
        if (!tmp) {
            ALOGE("realloc failed");
            AAudioStream_close(w->s);
            w->s = NULL;
            return AAUDIO_ERROR_NO_MEMORY;
        }
        w->buf = tmp;
        w->frames = need;
        for (size_t i = 0; i < need * 2; ++i) {
            w->buf[i] = dither ? ((i & 1) ? 1 : -1) : 0;
        }
    }

    r = AAudioStream_requestStart(w->s);
    if (r != AAUDIO_OK) {
        ALOGE("stream[%d] requestStart failed: %d (%s)",
              w->low_latency, r, AAudio_convertResultToText(r));
        AAudioStream_close(w->s);
        w->s = NULL;
        return r;
    }

    w->last_xruns = AAudioStream_getXRunCount(w->s);
    ALOGI("stream[%d] warming: rate=%d ch=%d burst=%d buf=%d/%d sharing=%d perf=%d usage=%d",
          w->low_latency, w->rate, AAudioStream_getChannelCount(w->s),
          w->burst, AAudioStream_getBufferSizeInFrames(w->s), cap,
          AAudioStream_getSharingMode(w->s),
          AAudioStream_getPerformanceMode(w->s),
          AAudioStream_getUsage(w->s));
    return AAUDIO_OK;
}

static void close_warm_stream(struct warm_stream *w) {
    if (w->s) {
        AAudioStream_requestStop(w->s);
        AAudioStream_close(w->s);
        w->s = NULL;
    }
}

int main(int argc, char **argv) {
    int pm_qos_usec = -1;
    int dither = 1;
    int requested_rate = 0;
    int log_period_sec = 15;
    int nstreams = MAX_STREAMS;

    for (int i = 1; i < argc; ++i) {
        if (strncmp(argv[i], "--pm-qos=", 9) == 0) {
            pm_qos_usec = atoi(argv[i] + 9);
        } else if (strcmp(argv[i], "--pure-zero") == 0) {
            dither = 0;
        } else if (strcmp(argv[i], "--no-legacy") == 0) {
            nstreams = 1;
        } else if (strncmp(argv[i], "--rate=", 7) == 0) {
            requested_rate = atoi(argv[i] + 7);
        } else if (strncmp(argv[i], "--log-period=", 13) == 0) {
            log_period_sec = atoi(argv[i] + 13);
            if (log_period_sec < 1) log_period_sec = 1;
        } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            fprintf(stderr,
                "usage: audio-warm [--pm-qos=USEC] [--pure-zero] [--no-legacy] "
                "[--rate=HZ] [--log-period=SEC]\n");
            return 0;
        }
    }

    signal(SIGTERM, handle_signal);
    signal(SIGINT,  handle_signal);
    signal(SIGHUP,  handle_signal);

    int pm_fd = -1;
    if (pm_qos_usec >= 0) {
        pm_fd = open_pm_qos(pm_qos_usec);
    }

    struct warm_stream streams[MAX_STREAMS];
    memset(streams, 0, sizeof(streams));
    streams[0].low_latency = 1;
    streams[1].low_latency = 0;

    ALOGI("started pid=%d pm_qos=%d dither=%d streams=%d",
          getpid(), pm_qos_usec, dither, nstreams);

    time_t last_log = time(NULL);
    while (!g_stop) {
        for (int i = 0; i < nstreams; ++i) {
            struct warm_stream *w = &streams[i];
            if (!w->s) {
                if (open_warm_stream(w, requested_rate, dither) != AAUDIO_OK) {
                    sleep_ms(w->backoff_ms ? w->backoff_ms : 200);
                    w->backoff_ms = w->backoff_ms < 2000 ? (w->backoff_ms ? w->backoff_ms * 2 : 400)
                                                        : 2000;
                    continue;
                }
                w->backoff_ms = 200;
            }

            aaudio_result_t wr = AAudioStream_write(w->s, w->buf,
                                                    (int32_t)w->frames,
                                                    500000000LL);
            if (wr < 0) {
                ALOGW("stream[%d] write returned %d (%s), reopening",
                      w->low_latency, wr, AAudio_convertResultToText(wr));
                close_warm_stream(w);
                sleep_ms(200);
                continue;
            }

            time_t now = time(NULL);
            if (now - last_log >= log_period_sec) {
                int64_t xruns = AAudioStream_getXRunCount(w->s);
                ALOGI("stream[%d] alive: state=%d xruns=%lld (+%lld) rate=%d burst=%d",
                      w->low_latency, AAudioStream_getState(w->s),
                      (long long)xruns, (long long)(xruns - w->last_xruns),
                      w->rate, w->burst);
                w->last_xruns = xruns;
            }
        }
        time_t now = time(NULL);
        if (now - last_log >= log_period_sec) {
            last_log = now;
        }
    }

    for (int i = 0; i < nstreams; ++i) {
        close_warm_stream(&streams[i]);
        free(streams[i].buf);
    }
    if (pm_fd >= 0) close(pm_fd);
    ALOGI("stopped");
    return 0;
}
