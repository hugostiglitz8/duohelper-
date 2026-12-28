// Flat functions around moonlight-common-c, so that Rust needs none of its structs.
#include <Limelight.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern void duo_on_log(const char *line);
extern void duo_on_stage(int stage, int error);
extern void duo_on_started(void);
extern void duo_on_ended(int error);
extern void duo_on_poor(int poor);
extern int duo_on_video_setup(int format, int width, int height, int fps);
// data is only valid during the call. Returns 0, or -1 to ask for a key frame.
extern int duo_on_video(const unsigned char *data, int length, int key,
                        unsigned long long receive_us, unsigned long long complete_us,
                        int host_tenth_ms, int number, unsigned int made);
extern int duo_on_audio_setup(int rate, int channels, int samples_per_frame);
extern void duo_on_audio(const unsigned char *data, int length);
extern void duo_on_rumble(int pad, int low, int high);

static void on_log(const char *format, ...) {
    char line[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof(line), format, args);
    va_end(args);
    duo_on_log(line);
}

static void on_stage_failed(int stage, int error) { duo_on_stage(stage, error); }
static void on_status(int status) { duo_on_poor(status == CONN_STATUS_POOR); }

static void on_rumble(unsigned short pad, unsigned short low, unsigned short high) {
    duo_on_rumble(pad, low, high);
}

static int on_video_setup(int format, int w, int h, int fps, void *context, int flags) {
    (void)context; (void)flags;
    return duo_on_video_setup(format, w, h, fps);
}

// Only touched on moonlight-common-c's one decoder thread, and freed after it ended.
static unsigned char *frame;
static int frame_size;

static int on_video(PDECODE_UNIT unit) {
    if (unit->fullLength > frame_size) {
        unsigned char *bigger = realloc(frame, unit->fullLength);
        if (bigger == NULL) return DR_NEED_IDR;
        frame = bigger;
        frame_size = unit->fullLength;
    }
    int at = 0;
    for (PLENTRY e = unit->bufferList; e != NULL; e = e->next) {
        if (e->length > unit->fullLength - at) return DR_NEED_IDR;
        memcpy(frame + at, e->data, e->length);
        at += e->length;
    }
    return duo_on_video(frame, at, unit->frameType == FRAME_TYPE_IDR, unit->receiveTimeUs,
                        unit->enqueueTimeUs, unit->frameHostProcessingLatency,
                        unit->frameNumber, unit->rtpTimestamp) == 0
               ? DR_OK
               : DR_NEED_IDR;
}

static void on_video_cleanup(void) {
    free(frame);
    frame = NULL;
    frame_size = 0;
}

static int on_audio_setup(int configuration, const POPUS_MULTISTREAM_CONFIGURATION opus, void *context, int flags) {
    (void)configuration; (void)context; (void)flags;
    // One coupled stream in the normal order is plain stereo Opus.
    if (opus->channelCount != 2 || opus->streams != 1 || opus->coupledStreams != 1) return -1;
    return duo_on_audio_setup(opus->sampleRate, opus->channelCount, opus->samplesPerFrame);
}

static void on_audio(char *data, int length) {
    // A lost packet comes as NULL.
    if (data != NULL && length > 0) duo_on_audio((const unsigned char *)data, length);
}

int duo_start(const char *address, const char *app_version, const char *gfe_version,
              const char *session_url, int codec_support, int width, int height, int fps,
              int kbps, int formats, int slices, const unsigned char *key, const unsigned char *iv) {
    SERVER_INFORMATION server;
    STREAM_CONFIGURATION stream;
    CONNECTION_LISTENER_CALLBACKS connection;
    DECODER_RENDERER_CALLBACKS video;
    AUDIO_RENDERER_CALLBACKS audio;

    LiSetLoggingCallback(on_log);
    LiInitializeServerInformation(&server);
    server.address = address;
    server.serverInfoAppVersion = app_version;
    server.serverInfoGfeVersion = gfe_version;
    server.rtspSessionUrl = session_url;
    server.serverCodecModeSupport = codec_support;

    LiInitializeStreamConfiguration(&stream);
    stream.width = width;
    stream.height = height;
    stream.fps = fps;
    stream.bitrate = kbps;
    stream.packetSize = 1392;
    stream.streamingRemotely = STREAM_CFG_AUTO;
    stream.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    stream.supportedVideoFormats = formats;
    stream.colorSpace = COLORSPACE_REC_601; // what RustDesk's decoders turn into RGB
    stream.colorRange = COLOR_RANGE_LIMITED;
    stream.encryptionFlags = ENCFLG_ALL;
    memcpy(stream.remoteInputAesKey, key, 16);
    memcpy(stream.remoteInputAesIv, iv, 16);

    LiInitializeConnectionCallbacks(&connection);
    connection.stageFailed = on_stage_failed;
    connection.connectionStarted = duo_on_started;
    connection.connectionTerminated = duo_on_ended;
    connection.connectionStatusUpdate = on_status;
    connection.rumble = on_rumble;

    LiInitializeVideoCallbacks(&video);
    video.setup = on_video_setup;
    video.submitDecodeUnit = on_video;
    video.cleanup = on_video_cleanup;
    video.capabilities = CAPABILITY_SLICES_PER_FRAME(slices);

    LiInitializeAudioCallbacks(&audio);
    audio.init = on_audio_setup;
    audio.decodeAndPlaySample = on_audio;
    audio.capabilities = CAPABILITY_SUPPORTS_ARBITRARY_AUDIO_DURATION;

    return LiStartConnection(&server, &stream, &connection, &video, &audio, NULL, 0, NULL, 0);
}

void duo_stop(void) { LiStopConnection(); }

void duo_toggle_cursor(void) {
    const short keys[] = {0xA2, 0xA4, 0xA0}; // left Ctrl, Alt, Shift
    const char with[] = {MODIFIER_CTRL, MODIFIER_CTRL | MODIFIER_ALT,
                         MODIFIER_CTRL | MODIFIER_ALT | MODIFIER_SHIFT};
    for (int i = 0; i < 3; i++) LiSendKeyboardEvent((short)(0x8000 | keys[i]), KEY_ACTION_DOWN, with[i]);
    LiSendKeyboardEvent((short)(0x8000 | 'N'), KEY_ACTION_DOWN, with[2]);
    LiSendKeyboardEvent((short)(0x8000 | 'N'), KEY_ACTION_UP, with[2]);
    for (int i = 2; i >= 0; i--) LiSendKeyboardEvent((short)(0x8000 | keys[i]), KEY_ACTION_UP, i ? with[i - 1] : 0);
}

void duo_mouse_move(short dx, short dy) { LiSendMouseMoveEvent(dx, dy); }
void duo_mouse_to(short x, short y, short width, short height) { LiSendMousePositionEvent(x, y, width, height); }
void duo_mouse_button(int down, int button) {
    LiSendMouseButtonEvent(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, button);
}
void duo_wheel(short across, short up) {
    if (up) LiSendHighResScrollEvent(up);
    if (across) LiSendHighResHScrollEvent(across);
}
void duo_key(short code, int down, int modifiers) {
    LiSendKeyboardEvent((short)(0x8000 | code), down ? KEY_ACTION_DOWN : KEY_ACTION_UP, (char)modifiers);
}
void duo_pad_arrived(unsigned char pad, unsigned short all, unsigned char kind, unsigned int buttons,
                     unsigned short can) {
    LiSendControllerArrivalEvent(pad, all, kind, buttons, can);
}
void duo_pad(unsigned char pad, unsigned short all, int buttons, unsigned char left_trigger,
             unsigned char right_trigger, short left_x, short left_y, short right_x, short right_y) {
    LiSendMultiControllerEvent(pad, all, buttons, left_trigger, right_trigger, left_x, left_y, right_x, right_y);
}

void duo_interrupt(void) { LiInterruptConnection(); }
void duo_need_key_frame(void) { LiRequestIdrFrame(); }
const char *duo_stage_name(int stage) { return LiGetStageName(stage); }
const char *duo_launch_query(void) { return LiGetLaunchUrlQueryParameters(); }

int duo_rtt_ms(void) {
    uint32_t rtt = 0, variance = 0;
    return LiGetEstimatedRttInfo(&rtt, &variance) ? (int)rtt : -1;
}
