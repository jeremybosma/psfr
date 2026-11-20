// Thin C surface over libchiaki (chiaki-ng), so Swift never touches its large internal structs.
// SPDX-License-Identifier: AGPL-3.0-only
#ifndef FGCHIAKI_H
#define FGCHIAKI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct fg_session fg_session;

typedef enum { FG_EVENT_CONNECTED = 0, FG_EVENT_LOGIN_PIN_REQUEST = 1, FG_EVENT_QUIT = 2, FG_EVENT_NICKNAME = 3, FG_EVENT_RUMBLE = 4, FG_EVENT_FEC_FAILURE = 5 } fg_event_type;

typedef struct {
	void *user;
	// One complete encoded frame in Annex-B form. Return false to report the frame as corrupt.
	bool (*video)(const uint8_t *buf, size_t size, int32_t frames_lost, bool recovered, void *user);
	void (*audio_settings)(uint32_t channels, uint32_t rate, void *user);
	// Interleaved signed 16-bit PCM; samples is the count per channel.
	void (*audio)(const int16_t *buf, size_t samples, void *user);
	void (*event)(fg_event_type type, int code, bool is_error, const char *text, void *user);
	void (*log)(int level, const char *msg, void *user);
} fg_callbacks;

typedef struct {
	const char *host;
	uint8_t regist_key[16];
	uint8_t morning[16];
	uint8_t psn_account_id[8];
	bool ps5;
	int width, height, fps, bitrate_kbps;
	int codec; // 0 H.264, 1 H.265
	bool dualsense;
} fg_connect;

void fg_init(void);
fg_session *fg_session_create(const fg_connect *connect, const fg_callbacks *callbacks, int *error);
int fg_session_start(fg_session *s);
void fg_session_stop(fg_session *s);
// Stops if needed, waits for the session thread, and frees everything.
void fg_session_destroy(fg_session *s);
void fg_session_set_controller(fg_session *s, uint32_t buttons, uint8_t l2, uint8_t r2, int16_t lx, int16_t ly, int16_t rx, int16_t ry);
int fg_session_set_login_pin(fg_session *s, const char *pin);
int fg_session_request_idr(fg_session *s);
uint64_t fg_session_rtt_us(fg_session *s);
const char *fg_error_string(int code);

typedef struct {
	int state; // 0 unknown, 1 ready, 2 standby
	bool ps5;
	char addr[64];
	char name[64];
	char type[16];
	char id[64];
	char system_version[16];
	char app_name[96];
} fg_host;

// Sends search packets to host (or the broadcast address when host is NULL) and collects answers for timeout_ms.
int fg_discover(const char *host, int timeout_ms, fg_host *out, int max, const fg_callbacks *log);
int fg_wakeup(const char *host, const uint8_t regist_key[16], bool ps5);

typedef struct {
	int result; // 0 success, 1 failed, 2 canceled, 3 timeout
	bool ps5;
	char nickname[0x20];
	uint8_t mac[6];
	uint8_t regist_key[16];
	uint8_t morning[16];
} fg_regist_result;

// Registers this Mac with the console using the 8-digit code from Settings > System > Remote Play > Pair Device. Blocks.
int fg_regist(const char *host, bool ps5, const uint8_t psn_account_id[8], uint32_t pin, int timeout_ms, const fg_callbacks *log, fg_regist_result *out);

#endif
