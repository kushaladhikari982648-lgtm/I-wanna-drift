#include <android/log.h>
#include <android/native_activity.h>
#include <android/window.h>
#include <android_native_app_glue.h>
#include <EGL/egl.h>
#include <GLES2/gl2.h>
#include <SLES/OpenSLES.h>
#include <SLES/OpenSLES_Android.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "IWannaDrift", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "IWannaDrift", __VA_ARGS__)

// Zig core engine exports (src/android_entry.zig)
typedef struct {
    float rpm_norm;
    float throttle;
    float boost;
    float tire_screech;
    float backfire;
    float active;
} AudioParams;

extern void iwannadrift_init_gl(float width, float height);
extern void iwannadrift_resize(float width, float height);
extern void iwannadrift_frame(float dt);
extern void iwannadrift_touch_down(int32_t id, float x, float y);
extern void iwannadrift_touch_move(int32_t id, float x, float y);
extern void iwannadrift_touch_up(int32_t id);
extern void iwannadrift_get_audio(AudioParams *out);

// =========================================================================
// Lightweight OpenSL ES Procedural Engine + Turbo + Tire Screech Synth
// =========================================================================
#define AUDIO_SR 22050
#define AUDIO_FRAMES 512

typedef struct {
    SLObjectItf engine_obj;
    SLEngineItf engine_itf;
    SLObjectItf mix_obj;
    SLObjectItf player_obj;
    SLPlayItf play_itf;
    SLAndroidSimpleBufferQueueItf bq_itf;
    int16_t buf[2][AUDIO_FRAMES];
    int buf_idx;
    float phase1;
    float phase2;
    float phase_turbo;
    float lp_state;
    float bp_y1;
    float bp_y2;
    uint32_t rng;
    volatile int paused;
    AudioParams params;
} SynthAudio;

static SynthAudio g_audio;

static inline float fast_noise(uint32_t *s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return ((float)(x & 0xFFFF) / 32767.5f) - 1.0f;
}

static void fill_audio_buffer(int16_t *out) {
    if (g_audio.paused || g_audio.params.active < 0.5f) {
        memset(out, 0, AUDIO_FRAMES * sizeof(int16_t));
        return;
    }

    const float rpm_norm = g_audio.params.rpm_norm;
    const float thr = g_audio.params.throttle;
    const float boost = g_audio.params.boost;
    const float screech = g_audio.params.tire_screech;
    const float backfire = g_audio.params.backfire;

    const float f1 = 58.0f + rpm_norm * 195.0f;
    const float inc1 = f1 / (float)AUDIO_SR;
    const float inc2 = (f1 * 2.01f) / (float)AUDIO_SR;
    const float inc_t = (1250.0f + boost * 1650.0f + rpm_norm * 400.0f) / (float)AUDIO_SR;
    const float eng_amp = 0.24f + thr * 0.18f;
    const float scr_amp = screech > 0.20f ? (screech - 0.20f) * 0.34f : 0.0f;
    const float bf_amp = backfire > 0.2f ? 0.30f : 0.0f;

    for (int i = 0; i < AUDIO_FRAMES; i++) {
        g_audio.phase1 += inc1;
        if (g_audio.phase1 >= 1.0f) g_audio.phase1 -= 1.0f;
        g_audio.phase2 += inc2;
        if (g_audio.phase2 >= 1.0f) g_audio.phase2 -= 1.0f;
        g_audio.phase_turbo += inc_t;
        if (g_audio.phase_turbo >= 1.0f) g_audio.phase_turbo -= 1.0f;

        // Warm dual-oscillator JDM inline-4 growl
        float saw = g_audio.phase1 * 2.0f - 1.0f;
        float tri = fabsf(g_audio.phase2 * 4.0f - 2.0f) - 1.0f;
        float eng = (saw * 0.6f + tri * 0.4f);
        g_audio.lp_state += 0.22f * (eng - g_audio.lp_state);

        // Turbo whine
        float turbo = sinf(g_audio.phase_turbo * 6.2831853f) * boost * 0.07f;

        // Tire screech resonant noise
        float n = fast_noise(&g_audio.rng);
        float scr_bp = n * 0.45f + g_audio.bp_y1 * 0.85f - g_audio.bp_y2 * 0.42f;
        g_audio.bp_y2 = g_audio.bp_y1;
        g_audio.bp_y1 = scr_bp;

        float sample = g_audio.lp_state * eng_amp + turbo + scr_bp * scr_amp + n * bf_amp;
        if (sample > 0.95f) sample = 0.95f;
        if (sample < -0.95f) sample = -0.95f;
        out[i] = (int16_t)(sample * 28000.0f);
    }
}

static void bq_callback(SLAndroidSimpleBufferQueueItf bq, void *ctx) {
    (void)ctx;
    int16_t *buf = g_audio.buf[g_audio.buf_idx];
    g_audio.buf_idx ^= 1;
    fill_audio_buffer(buf);
    (*bq)->Enqueue(bq, buf, AUDIO_FRAMES * sizeof(int16_t));
}

static void audio_init(void) {
    memset(&g_audio, 0, sizeof(g_audio));
    g_audio.rng = 0xCAFEBABEu;
    g_audio.paused = 0;

    if (slCreateEngine(&g_audio.engine_obj, 0, NULL, 0, NULL, NULL) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.engine_obj)->Realize(g_audio.engine_obj, SL_BOOLEAN_FALSE) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.engine_obj)->GetInterface(g_audio.engine_obj, SL_IID_ENGINE, &g_audio.engine_itf) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.engine_itf)->CreateOutputMix(g_audio.engine_itf, &g_audio.mix_obj, 0, NULL, NULL) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.mix_obj)->Realize(g_audio.mix_obj, SL_BOOLEAN_FALSE) != SL_RESULT_SUCCESS) return;

    SLDataLocator_AndroidSimpleBufferQueue loc_bufq = { SL_DATALOCATOR_ANDROIDSIMPLEBUFFERQUEUE, 2 };
    SLDataFormat_PCM format_pcm = {
        SL_DATAFORMAT_PCM, 1, SL_SAMPLINGRATE_22_05,
        SL_PCMSAMPLEFORMAT_FIXED_16, SL_PCMSAMPLEFORMAT_FIXED_16,
        SL_SPEAKER_FRONT_CENTER, SL_BYTEORDER_LITTLEENDIAN
    };
    SLDataSource audio_src = { &loc_bufq, &format_pcm };
    SLDataLocator_OutputMix loc_outmix = { SL_DATALOCATOR_OUTPUTMIX, g_audio.mix_obj };
    SLDataSink audio_snk = { &loc_outmix, NULL };

    const SLInterfaceID ids[1] = { SL_IID_BUFFERQUEUE };
    const SLboolean req[1] = { SL_BOOLEAN_TRUE };
    if ((*g_audio.engine_itf)->CreateAudioPlayer(g_audio.engine_itf, &g_audio.player_obj, &audio_src, &audio_snk, 1, ids, req) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.player_obj)->Realize(g_audio.player_obj, SL_BOOLEAN_FALSE) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.player_obj)->GetInterface(g_audio.player_obj, SL_IID_PLAY, &g_audio.play_itf) != SL_RESULT_SUCCESS) return;
    if ((*g_audio.player_obj)->GetInterface(g_audio.player_obj, SL_IID_BUFFERQUEUE, &g_audio.bq_itf) != SL_RESULT_SUCCESS) return;

    (*g_audio.bq_itf)->RegisterCallback(g_audio.bq_itf, bq_callback, NULL);
    (*g_audio.play_itf)->SetPlayState(g_audio.play_itf, SL_PLAYSTATE_PLAYING);

    // Prime both buffers
    bq_callback(g_audio.bq_itf, NULL);
    bq_callback(g_audio.bq_itf, NULL);
}

static void audio_shutdown(void) {
    g_audio.paused = 1;
    if (g_audio.player_obj) { (*g_audio.player_obj)->Destroy(g_audio.player_obj); g_audio.player_obj = NULL; }
    if (g_audio.mix_obj) { (*g_audio.mix_obj)->Destroy(g_audio.mix_obj); g_audio.mix_obj = NULL; }
    if (g_audio.engine_obj) { (*g_audio.engine_obj)->Destroy(g_audio.engine_obj); g_audio.engine_obj = NULL; }
}

// =========================================================================
// EGL 1.4 / OpenGL ES 2.0 Display & Lifecycle Management
// =========================================================================
typedef struct {
    struct android_app *app;
    EGLDisplay display;
    EGLSurface surface;
    EGLContext context;
    int32_t width;
    int32_t height;
    int animating;
} Engine;

static int engine_init_display(Engine *eng) {
    eng->display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (eng->display == EGL_NO_DISPLAY) return -1;
    if (!eglInitialize(eng->display, NULL, NULL)) return -1;

    const EGLint attribs_888_d24[] = {
        EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8,
        EGL_GREEN_SIZE, 8,
        EGL_BLUE_SIZE, 8,
        EGL_DEPTH_SIZE, 24,
        EGL_NONE
    };
    const EGLint attribs_888_d16[] = {
        EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8,
        EGL_GREEN_SIZE, 8,
        EGL_BLUE_SIZE, 8,
        EGL_DEPTH_SIZE, 16,
        EGL_NONE
    };
    const EGLint attribs_565[] = {
        EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
        EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 5,
        EGL_GREEN_SIZE, 6,
        EGL_BLUE_SIZE, 5,
        EGL_DEPTH_SIZE, 16,
        EGL_NONE
    };

    EGLConfig config = NULL;
    EGLint num_configs = 0;
    if (!eglChooseConfig(eng->display, attribs_888_d24, &config, 1, &num_configs) || num_configs == 0) {
        if (!eglChooseConfig(eng->display, attribs_888_d16, &config, 1, &num_configs) || num_configs == 0) {
            if (!eglChooseConfig(eng->display, attribs_565, &config, 1, &num_configs) || num_configs == 0) {
                LOGE("eglChooseConfig failed");
                return -1;
            }
        }
    }

    EGLint format = 0;
    eglGetConfigAttrib(eng->display, config, EGL_NATIVE_VISUAL_ID, &format);
    ANativeWindow_setBuffersGeometry(eng->app->window, 0, 0, format);

    eng->surface = eglCreateWindowSurface(eng->display, config, eng->app->window, NULL);
    if (eng->surface == EGL_NO_SURFACE) return -1;

    const EGLint ctx_attribs[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
    eng->context = eglCreateContext(eng->display, config, EGL_NO_CONTEXT, ctx_attribs);
    if (eng->context == EGL_NO_CONTEXT) return -1;

    if (eglMakeCurrent(eng->display, eng->surface, eng->surface, eng->context) == EGL_FALSE) {
        LOGE("eglMakeCurrent failed");
        return -1;
    }

    eglSwapInterval(eng->display, 1);
    eglQuerySurface(eng->display, eng->surface, EGL_WIDTH, &eng->width);
    eglQuerySurface(eng->display, eng->surface, EGL_HEIGHT, &eng->height);

    LOGI("GLES2 initialized: %dx%d", eng->width, eng->height);
    iwannadrift_init_gl((float)eng->width, (float)eng->height);
    return 0;
}

static void engine_term_display(Engine *eng) {
    if (eng->display != EGL_NO_DISPLAY) {
        eglMakeCurrent(eng->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (eng->context != EGL_NO_CONTEXT) eglDestroyContext(eng->display, eng->context);
        if (eng->surface != EGL_NO_SURFACE) eglDestroySurface(eng->display, eng->surface);
        eglTerminate(eng->display);
    }
    eng->animating = 0;
    eng->display = EGL_NO_DISPLAY;
    eng->context = EGL_NO_CONTEXT;
    eng->surface = EGL_NO_SURFACE;
}

static int32_t handle_input(struct android_app *app, AInputEvent *event) {
    (void)app;
    if (AInputEvent_getType(event) != AINPUT_EVENT_TYPE_MOTION) return 0;

    const int32_t action_full = AMotionEvent_getAction(event);
    const int32_t action = action_full & AMOTION_EVENT_ACTION_MASK;
    const int32_t ptr_idx = (action_full & AMOTION_EVENT_ACTION_POINTER_INDEX_MASK) >> AMOTION_EVENT_ACTION_POINTER_INDEX_SHIFT;
    const size_t count = AMotionEvent_getPointerCount(event);

    switch (action) {
        case AMOTION_EVENT_ACTION_DOWN:
        case AMOTION_EVENT_ACTION_POINTER_DOWN: {
            int32_t id = AMotionEvent_getPointerId(event, ptr_idx);
            float x = AMotionEvent_getX(event, ptr_idx);
            float y = AMotionEvent_getY(event, ptr_idx);
            iwannadrift_touch_down(id, x, y);
            return 1;
        }
        case AMOTION_EVENT_ACTION_MOVE: {
            for (size_t i = 0; i < count; i++) {
                int32_t id = AMotionEvent_getPointerId(event, i);
                float x = AMotionEvent_getX(event, i);
                float y = AMotionEvent_getY(event, i);
                iwannadrift_touch_move(id, x, y);
            }
            return 1;
        }
        case AMOTION_EVENT_ACTION_UP:
        case AMOTION_EVENT_ACTION_POINTER_UP: {
            int32_t id = AMotionEvent_getPointerId(event, ptr_idx);
            iwannadrift_touch_up(id);
            return 1;
        }
        case AMOTION_EVENT_ACTION_CANCEL: {
            for (size_t i = 0; i < count; i++) {
                int32_t id = AMotionEvent_getPointerId(event, i);
                iwannadrift_touch_up(id);
            }
            return 1;
        }
        default:
            return 0;
    }
}

static void handle_cmd(struct android_app *app, int32_t cmd) {
    Engine *eng = (Engine *)app->userData;
    switch (cmd) {
        case APP_CMD_INIT_WINDOW:
            if (eng->app->window != NULL) {
                if (engine_init_display(eng) == 0) {
                    eng->animating = 1;
                    g_audio.paused = 0;
                }
            }
            break;
        case APP_CMD_TERM_WINDOW:
            engine_term_display(eng);
            g_audio.paused = 1;
            break;
        case APP_CMD_GAINED_FOCUS:
            eng->animating = (eng->display != EGL_NO_DISPLAY);
            g_audio.paused = 0;
            break;
        case APP_CMD_LOST_FOCUS:
            eng->animating = 0;
            g_audio.paused = 1;
            break;
        case APP_CMD_WINDOW_RESIZED:
        case APP_CMD_CONFIG_CHANGED:
            if (eng->display != EGL_NO_DISPLAY && eng->surface != EGL_NO_SURFACE) {
                EGLint w = 0, h = 0;
                eglQuerySurface(eng->display, eng->surface, EGL_WIDTH, &w);
                eglQuerySurface(eng->display, eng->surface, EGL_HEIGHT, &h);
                if (w > 0 && h > 0 && (w != eng->width || h != eng->height)) {
                    eng->width = w;
                    eng->height = h;
                    iwannadrift_resize((float)w, (float)h);
                }
            }
            break;
        default:
            break;
    }
}

static double now_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

void android_main(struct android_app *state) {
    Engine eng;
    memset(&eng, 0, sizeof(eng));
    eng.app = state;
    eng.display = EGL_NO_DISPLAY;
    eng.surface = EGL_NO_SURFACE;
    eng.context = EGL_NO_CONTEXT;

    state->userData = &eng;
    state->onAppCmd = handle_cmd;
    state->onInputEvent = handle_input;

    ANativeActivity_setWindowFlags(state->activity, AWINDOW_FLAG_FULLSCREEN | AWINDOW_FLAG_KEEP_SCREEN_ON, 0);
    audio_init();

    double last_t = now_sec();

    while (1) {
        int events = 0;
        struct android_poll_source *source = NULL;
        int timeout_ms = eng.animating ? 0 : -1;

        while (ALooper_pollOnce(timeout_ms, NULL, &events, (void **)&source) >= 0) {
            if (source != NULL) source->process(state, source);
            if (state->destroyRequested != 0) {
                audio_shutdown();
                engine_term_display(&eng);
                return;
            }
            timeout_ms = 0;
        }

        if (eng.animating && eng.display != EGL_NO_DISPLAY && eng.surface != EGL_NO_SURFACE) {
            double curr_t = now_sec();
            float dt = (float)(curr_t - last_t);
            last_t = curr_t;
            if (dt < 0.001f || dt > 0.05f) dt = 1.0f / 60.0f;

            // Check live surface resize (rotations / cutout adjustments)
            EGLint w = 0, h = 0;
            eglQuerySurface(eng.display, eng.surface, EGL_WIDTH, &w);
            eglQuerySurface(eng.display, eng.surface, EGL_HEIGHT, &h);
            if (w > 0 && h > 0 && (w != eng.width || h != eng.height)) {
                eng.width = w;
                eng.height = h;
                iwannadrift_resize((float)w, (float)h);
            }

            iwannadrift_frame(dt);
            iwannadrift_get_audio(&g_audio.params);
            eglSwapBuffers(eng.display, eng.surface);
        } else {
            last_t = now_sec();
        }
    }
}
