#ifndef AEC_MP3_DECODER_H
#define AEC_MP3_DECODER_H
#include <stddef.h>
#include <stdint.h>
typedef struct aec_mp3_decoder aec_mp3_decoder;
aec_mp3_decoder *aec_mp3_open(const char *path, uint32_t *rate,
                             uint32_t *channels, uint64_t *frames);
int aec_mp3_read(aec_mp3_decoder *decoder, float *output,
                 size_t capacity_frames, size_t *read_frames);
void aec_mp3_close(aec_mp3_decoder *decoder);
#endif
