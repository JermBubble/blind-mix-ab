#define MINIMP3_FLOAT_OUTPUT
#define MINIMP3_IMPLEMENTATION
#include "../vendor/minimp3/minimp3_ex.h"
#include "MP3Decoder.h"
#include <stdlib.h>

struct aec_mp3_decoder { mp3dec_ex_t decoder; };

aec_mp3_decoder *aec_mp3_open(const char *path, uint32_t *rate,
                             uint32_t *channels, uint64_t *frames) {
    aec_mp3_decoder *state = calloc(1, sizeof(*state));
    if (!state) return NULL;
    int status = mp3dec_ex_open(&state->decoder, path, MP3D_SEEK_TO_SAMPLE);
    if (status || state->decoder.info.hz < 8000 ||
        state->decoder.info.layer != 3 ||
        state->decoder.info.channels < 1 || state->decoder.info.channels > 2 ||
        state->decoder.samples == 0) {
        mp3dec_ex_close(&state->decoder);
        free(state);
        return NULL;
    }
    *rate = state->decoder.info.hz;
    *channels = state->decoder.info.channels;
    *frames = state->decoder.samples / *channels;
    return state;
}

int aec_mp3_read(aec_mp3_decoder *state, float *output,
                 size_t capacity_frames, size_t *read_frames) {
    size_t channels = state->decoder.info.channels;
    size_t samples = mp3dec_ex_read(&state->decoder, output, capacity_frames * channels);
    if (state->decoder.last_error || samples % channels) return -1;
    if (!samples && state->decoder.detected_samples &&
        state->decoder.cur_sample < state->decoder.detected_samples) return -2;
    *read_frames = samples / channels;
    return 0;
}

void aec_mp3_close(aec_mp3_decoder *state) {
    if (!state) return;
    mp3dec_ex_close(&state->decoder);
    free(state);
}
