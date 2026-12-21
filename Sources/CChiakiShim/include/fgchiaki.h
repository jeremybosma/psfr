// Thin C surface over libchiaki (chiaki-ng), so Swift never touches its large internal structs.
// SPDX-License-Identifier: AGPL-3.0-only
#ifndef FGCHIAKI_H
#define FGCHIAKI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct fg_session fg_session;

typedef enum { FG_EVENT_CONNECTED = 0, FG_EVENT_LOGIN_PIN_REQUEST = 1, FG_EVENT_QUIT = 2, FG_EVENT_NICKNAME = 3, FG_EVENT_RUMBLE = 4, FG_EVENT_FEC_FAILURE = 5, FG_EVENT_DATA_HOLEPUNCH = 6,
	// Vibration and trigger strength set on the console; code is 0 off, 1 strong, 2 medium, 3 weak.
	FG_EVENT_VIBRATION_STRENGTH = 7, FG_EVENT_TRIGGER_STRENGTH = 8 } fg_event_type;

typedef struct {
	void *user;
	// One complete encoded frame in Annex-B form. Return false to report the frame as corrupt.
	bool (*video)(const uint8_t *buf, size_t size, int32_t frames_lost, bool recovered, void *user);
	void (*audio_settings)(uint32_t channels, uint32_t rate, void *user);
	// Interleaved signed 16-bit PCM; samples is the count per channel.
	void (*audio)(const int16_t *buf, size_t samples, void *user);
	void (*event)(fg_event_type type, int code, bool is_error, const char *text, void *user);
	void (*log)(int level, const char *msg, void *user);
	// Only with dualsense set. Vibration as interleaved signed 16-bit stereo PCM at 3 kHz.
	void (*haptics)(const uint8_t *buf, size_t size, void *user);
	// Only with dualsense set. A mode and ten bytes of parameters for each trigger, as in the DualSense's own report.
	void (*triggers)(uint8_t left_mode, const uint8_t left[10], uint8_t right_mode, const uint8_t right[10], void *user);
} fg_callbacks;

typedef struct {
	const char *host;
	uint8_t regist_key[16];
	uint8_t morning[16];
	uint8_t psn_account_id[8];
	bool ps5;
	int width, height, fps, bitrate_kbps;
	int codec; // 0 H.264, 1 H.265
	bool dualsense; // tell the console a DualSense is connected instead of a DualShock 4
	// Set both to connect over the internet through PlayStation Network instead of to host.
	const char *psn_token;
	const char *console_duid; // 64 hex characters, from fg_psn_list_devices
	// Opens many sockets and advertises guessed ports, for routers that rewrite ports unpredictably.
	bool psn_port_guessing;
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

// Internet connection through PlayStation Network. Call fg_session_psn_connect after fg_session_create and before
// fg_session_start; it blocks while the control connection is opened through both routers.
// stage reports how far it got: 1 router port mapping, 2 PSN session, 3 offer, 4 console answered, 5 control connection open.
int fg_session_psn_connect(fg_session *s, int *stage);
void fg_session_psn_cancel(fg_session *s);
// How this network's router hands out ports, measured during fg_session_psn_connect. increment is -1 when unmeasured.
bool fg_session_psn_nat(fg_session *s, int32_t *increment, bool *random);

typedef struct {
	char name[32];
	char duid[65];
	bool remoteplay_enabled;
} fg_psn_device;

// Lists the PS5 consoles PlayStation Network knows for this account. Returns a libchiaki error code.
int fg_psn_list_devices(const char *token, fg_psn_device *out, int max, int *count, const fg_callbacks *log);
// Writes a new client device identifier for the sign-in address. size must be at least 49.
int fg_psn_client_duid(char *out, size_t size);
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
