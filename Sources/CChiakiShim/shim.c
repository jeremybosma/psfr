// SPDX-License-Identifier: AGPL-3.0-only
// Links against libchiaki from chiaki-ng (AGPL-3.0-only with OpenSSL exception).
#include "fgchiaki.h"

#include <chiaki/common.h>
#include <chiaki/controller.h>
#include <chiaki/discovery.h>
#include <chiaki/log.h>
#include <chiaki/opusdecoder.h>
#include <chiaki/regist.h>
#include <chiaki/remote/holepunch.h>
#include <chiaki/session.h>

#include <arpa/inet.h>
#include <netdb.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

struct fg_session {
	ChiakiSession session;
	ChiakiOpusDecoder opus;
	ChiakiLog log;
	fg_callbacks cb;
	bool started;
	bool joined;
	ChiakiHolepunchSession holepunch;
	uint8_t console_duid[32];
};

static void log_cb(ChiakiLogLevel level, const char *msg, void *user)
{
	// Set FG_SESSION_LOG to a file path to keep libchiaki's full log for diagnosis. It can hold addresses and session
	// identifiers, so it is off unless asked for.
	const char *path = getenv("FG_SESSION_LOG");
	if(path)
	{
		FILE *f = fopen(path, "a");
		if(f)
		{
			fprintf(f, "[%d] %s\n", (int)level, msg);
			fclose(f);
		}
	}
	const fg_callbacks *cb = user;
	if(cb && cb->log)
		cb->log((int)level, msg, cb->user);
}

static void copy_str(char *dst, size_t size, const char *src);

void fg_init(void)
{
	static pthread_once_t once = PTHREAD_ONCE_INIT;
	pthread_once(&once, (void (*)(void))chiaki_lib_init);
}

const char *fg_error_string(int code) { return chiaki_error_string((ChiakiErrorCode)code); }

static bool video_cb(uint8_t *buf, size_t buf_size, int32_t frames_lost, bool frame_recovered, void *user)
{
	fg_session *s = user;
	return s->cb.video ? s->cb.video(buf, buf_size, frames_lost, frame_recovered, s->cb.user) : true;
}

static void display_cb(void *user, bool restricted)
{
	fg_session *s = user;
	if(restricted)
		CHIAKI_LOGW(&s->log, "The PS5 cannot show this screen over Remote Play.");
}

static void audio_settings_cb(uint32_t channels, uint32_t rate, void *user)
{
	fg_session *s = user;
	if(s->cb.audio_settings)
		s->cb.audio_settings(channels, rate, s->cb.user);
}

static void audio_frame_cb(int16_t *buf, size_t samples_count, void *user)
{
	fg_session *s = user;
	if(s->cb.audio)
		s->cb.audio(buf, samples_count, s->cb.user);
}

static void haptics_cb(uint8_t *buf, size_t size, void *user)
{
	fg_session *s = user;
	if(s->cb.haptics)
		s->cb.haptics(buf, size, s->cb.user);
}

static void event_cb(ChiakiEvent *event, void *user)
{
	fg_session *s = user;
	if(event->type == CHIAKI_EVENT_TRIGGER_EFFECTS && s->cb.triggers)
		s->cb.triggers(event->trigger_effects.type_left, event->trigger_effects.left, event->trigger_effects.type_right, event->trigger_effects.right, s->cb.user);
	if(!s->cb.event)
		return;
	switch(event->type)
	{
		case CHIAKI_EVENT_CONNECTED:
			s->cb.event(FG_EVENT_CONNECTED, 0, false, NULL, s->cb.user);
			break;
		case CHIAKI_EVENT_LOGIN_PIN_REQUEST:
			s->cb.event(FG_EVENT_LOGIN_PIN_REQUEST, event->login_pin_request.pin_incorrect ? 1 : 0, false, NULL, s->cb.user);
			break;
		case CHIAKI_EVENT_QUIT:
			s->cb.event(FG_EVENT_QUIT, (int)event->quit.reason, chiaki_quit_reason_is_error(event->quit.reason),
				event->quit.reason_str ? event->quit.reason_str : chiaki_quit_reason_string(event->quit.reason), s->cb.user);
			break;
		case CHIAKI_EVENT_NICKNAME_RECEIVED:
			s->cb.event(FG_EVENT_NICKNAME, 0, false, event->server_nickname, s->cb.user);
			break;
		case CHIAKI_EVENT_RUMBLE:
			s->cb.event(FG_EVENT_RUMBLE, (event->rumble.left << 8) | event->rumble.right, false, NULL, s->cb.user);
			break;
		case CHIAKI_EVENT_HAPTIC_INTENSITY:
			s->cb.event(FG_EVENT_VIBRATION_STRENGTH, (int)event->intensity, false, NULL, s->cb.user);
			break;
		case CHIAKI_EVENT_TRIGGER_INTENSITY:
			s->cb.event(FG_EVENT_TRIGGER_STRENGTH, (int)event->intensity, false, NULL, s->cb.user);
			break;
		case CHIAKI_EVENT_HOLEPUNCH:
			s->cb.event(FG_EVENT_DATA_HOLEPUNCH, event->data_holepunch.finished ? 1 : 0, false, NULL, s->cb.user);
			break;
		case CHIAKI_EVENT_VIDEO_FEC_FAILURE:
			s->cb.event(FG_EVENT_FEC_FAILURE, event->video_fec_failure.frame_index, false, NULL, s->cb.user);
			break;
		default:
			break;
	}
}

fg_session *fg_session_create(const fg_connect *c, const fg_callbacks *callbacks, int *error)
{
	fg_init();
	fg_session *s = calloc(1, sizeof(fg_session));
	if(!s)
		return NULL;
	s->cb = *callbacks;
	chiaki_log_init(&s->log, (getenv("FG_SESSION_LOG") ? CHIAKI_LOG_VERBOSE : 0) | CHIAKI_LOG_INFO | CHIAKI_LOG_WARNING | CHIAKI_LOG_ERROR, log_cb, &s->cb);

	ChiakiConnectInfo info = { 0 };
	info.ps5 = c->ps5;
	info.host = c->host;
	memcpy(info.regist_key, c->regist_key, sizeof(info.regist_key));
	memcpy(info.morning, c->morning, sizeof(info.morning));
	memcpy(info.psn_account_id, c->psn_account_id, sizeof(info.psn_account_id));
	info.video_profile.width = c->width;
	info.video_profile.height = c->height;
	info.video_profile.max_fps = c->fps;
	info.video_profile.bitrate = c->bitrate_kbps;
	info.video_profile.codec = c->codec == 1 ? CHIAKI_CODEC_H265 : CHIAKI_CODEC_H264;
	info.video_profile_auto_downgrade = true;
	info.enable_keyboard = false;
	info.enable_dualsense = c->dualsense;
	info.enable_idr_on_fec_failure = true;
	info.packet_loss_max = 0.05;
	info.auto_regist = false;
	info.holepunch_session = NULL;
	if(c->psn_token && c->console_duid)
	{
		if(strlen(c->console_duid) != 64)
		{
			if(error)
				*error = (int)CHIAKI_ERR_INVALID_DATA;
			free(s);
			return NULL;
		}
		for(int i = 0; i < 32; i++)
		{
			unsigned int byte = 0;
			sscanf(c->console_duid + i * 2, "%2x", &byte);
			s->console_duid[i] = (uint8_t)byte;
		}
		s->holepunch = chiaki_holepunch_session_init(c->psn_token, &s->log);
		if(!s->holepunch)
		{
			if(error)
				*error = (int)CHIAKI_ERR_MEMORY;
			free(s);
			return NULL;
		}
		chiaki_holepunch_session_force_port_guessing(s->holepunch, c->psn_port_guessing);
		info.holepunch_session = s->holepunch;
	}

	// On failure chiaki_session_init releases the holepunch session itself.
	ChiakiErrorCode err = chiaki_session_init(&s->session, &info, &s->log);
	if(err != CHIAKI_ERR_SUCCESS)
	{
		if(error)
			*error = (int)err;
		free(s);
		return NULL;
	}
	chiaki_opus_decoder_init(&s->opus, &s->log);
	chiaki_opus_decoder_set_cb(&s->opus, audio_settings_cb, audio_frame_cb, s);
	ChiakiAudioSink sink;
	chiaki_opus_decoder_get_sink(&s->opus, &sink);
	chiaki_session_set_audio_sink(&s->session, &sink);
	if(c->dualsense)
	{
		ChiakiAudioSink haptics = { .user = s, .frame_cb = haptics_cb };
		chiaki_session_set_haptics_sink(&s->session, &haptics);
	}
	ChiakiCtrlDisplaySink display = { .user = s, .cantdisplay_cb = display_cb };
	chiaki_session_ctrl_set_display_sink(&s->session, &display);
	chiaki_session_set_video_sample_cb(&s->session, video_cb, s);
	chiaki_session_set_event_cb(&s->session, event_cb, s);
	return s;
}

int fg_session_start(fg_session *s)
{
	ChiakiErrorCode err = chiaki_session_start(&s->session);
	s->started = err == CHIAKI_ERR_SUCCESS;
	return (int)err;
}

void fg_session_stop(fg_session *s)
{
	if(s->started)
		chiaki_session_stop(&s->session);
}

void fg_session_destroy(fg_session *s)
{
	if(s->started && !s->joined)
	{
		chiaki_session_stop(&s->session);
		chiaki_session_join(&s->session);
		s->joined = true;
	}
	chiaki_session_fini(&s->session);
	chiaki_opus_decoder_fini(&s->opus);
	free(s);
}

void fg_session_set_controller(fg_session *s, uint32_t buttons, uint8_t l2, uint8_t r2, int16_t lx, int16_t ly, int16_t rx, int16_t ry)
{
	ChiakiControllerState state;
	chiaki_controller_state_set_idle(&state);
	state.buttons = buttons;
	state.l2_state = l2;
	state.r2_state = r2;
	state.left_x = lx;
	state.left_y = ly;
	state.right_x = rx;
	state.right_y = ry;
	chiaki_session_set_controller_state(&s->session, &state);
}

int fg_session_set_login_pin(fg_session *s, const char *pin)
{
	return (int)chiaki_session_set_login_pin(&s->session, (const uint8_t *)pin, strlen(pin));
}

int fg_session_psn_connect(fg_session *s, int *stage)
{
	int st = 0;
	ChiakiErrorCode err = CHIAKI_ERR_UNINITIALIZED;
	if(!s->holepunch)
		goto done;
	err = chiaki_holepunch_upnp_discover(s->holepunch);
	if(err != CHIAKI_ERR_SUCCESS)
		goto done;
	st = 1;
	err = chiaki_holepunch_session_create(s->holepunch);
	if(err != CHIAKI_ERR_SUCCESS)
		goto done;
	st = 2;
	err = holepunch_session_create_offer(s->holepunch);
	if(err != CHIAKI_ERR_SUCCESS)
		goto done;
	st = 3;
	// Test hook: behave as if the console never answered the invitation, without sending one.
	if(getenv("FG_TEST_CONSOLE_SILENT"))
	{
		err = CHIAKI_ERR_TIMEOUT;
		goto done;
	}
	err = chiaki_holepunch_session_start(s->holepunch, s->console_duid, CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5);
	if(err != CHIAKI_ERR_SUCCESS)
		goto done;
	st = 4;
	// Test hook: behave as if both routers dropped every probe, after the console has really answered.
	if(getenv("FG_TEST_BLOCK_PATH"))
	{
		err = CHIAKI_ERR_HOST_UNREACH;
		goto done;
	}
	err = chiaki_holepunch_session_punch_hole(s->holepunch, CHIAKI_HOLEPUNCH_PORT_TYPE_CTRL);
	if(err == CHIAKI_ERR_SUCCESS)
		st = 5;
done:
	if(stage)
		*stage = st;
	return (int)err;
}

void fg_session_psn_cancel(fg_session *s)
{
	if(s->holepunch)
		chiaki_holepunch_main_thread_cancel(s->holepunch, true);
}

bool fg_session_psn_nat(fg_session *s, int32_t *increment, bool *random)
{
	return s->holepunch && chiaki_holepunch_session_get_stun_allocation(s->holepunch, increment, random);
}

int fg_psn_list_devices(const char *token, fg_psn_device *out, int max, int *count, const fg_callbacks *log)
{
	fg_init();
	ChiakiLog chlog;
	chiaki_log_init(&chlog, CHIAKI_LOG_WARNING | CHIAKI_LOG_ERROR, log_cb, (void *)log);
	ChiakiHolepunchDeviceInfo *devices = NULL;
	size_t n = 0;
	*count = 0;
	ChiakiErrorCode err = chiaki_holepunch_list_devices(token, CHIAKI_HOLEPUNCH_CONSOLE_TYPE_PS5, &devices, &n, &chlog);
	if(err != CHIAKI_ERR_SUCCESS)
		return (int)err;
	for(size_t i = 0; i < n && *count < max; i++)
	{
		fg_psn_device *d = &out[(*count)++];
		memset(d, 0, sizeof(*d));
		copy_str(d->name, sizeof(d->name), devices[i].device_name);
		for(int b = 0; b < 32; b++)
			snprintf(d->duid + b * 2, 3, "%02x", devices[i].device_uid[b]);
		d->remoteplay_enabled = devices[i].remoteplay_enabled;
	}
	if(devices)
		chiaki_holepunch_free_device_list(&devices);
	return 0;
}

int fg_psn_client_duid(char *out, size_t size)
{
	fg_init();
	return (int)chiaki_holepunch_generate_client_device_uid(out, &size);
}

int fg_session_request_idr(fg_session *s) { return (int)chiaki_session_request_idr(&s->session); }

uint64_t fg_session_rtt_us(fg_session *s) { return s->session.rtt_us; }

// Discovery

typedef struct {
	fg_host *out;
	int max;
	int count;
	pthread_mutex_t mutex;
} discover_ctx;

static void copy_str(char *dst, size_t size, const char *src)
{
	if(!src)
		src = "";
	strncpy(dst, src, size - 1);
	dst[size - 1] = 0;
}

static void discovery_cb(ChiakiDiscoveryHost *host, void *user)
{
	discover_ctx *ctx = user;
	pthread_mutex_lock(&ctx->mutex);
	int slot = -1;
	for(int i = 0; i < ctx->count; i++)
		if(host->host_addr && strcmp(ctx->out[i].addr, host->host_addr) == 0)
			slot = i;
	if(slot < 0 && ctx->count < ctx->max)
		slot = ctx->count++;
	if(slot >= 0)
	{
		fg_host *h = &ctx->out[slot];
		memset(h, 0, sizeof(*h));
		h->state = (int)host->state;
		h->ps5 = chiaki_discovery_host_is_ps5(host);
		copy_str(h->addr, sizeof(h->addr), host->host_addr);
		copy_str(h->name, sizeof(h->name), host->host_name);
		copy_str(h->type, sizeof(h->type), host->host_type);
		copy_str(h->id, sizeof(h->id), host->host_id);
		copy_str(h->system_version, sizeof(h->system_version), host->system_version);
		copy_str(h->app_name, sizeof(h->app_name), host->running_app_name);
	}
	pthread_mutex_unlock(&ctx->mutex);
}

int fg_discover(const char *host, int timeout_ms, fg_host *out, int max, const fg_callbacks *log)
{
	fg_init();
	ChiakiLog chlog;
	chiaki_log_init(&chlog, CHIAKI_LOG_WARNING | CHIAKI_LOG_ERROR, log_cb, (void *)log);
	ChiakiDiscovery discovery;
	if(chiaki_discovery_init(&discovery, &chlog, AF_INET) != CHIAKI_ERR_SUCCESS)
		return -1;
	discover_ctx ctx = { .out = out, .max = max, .count = 0 };
	pthread_mutex_init(&ctx.mutex, NULL);
	ChiakiDiscoveryThread thread;
	if(chiaki_discovery_thread_start(&thread, &discovery, discovery_cb, &ctx) != CHIAKI_ERR_SUCCESS)
	{
		chiaki_discovery_fini(&discovery);
		return -1;
	}
	struct sockaddr_in addr = { 0 };
	addr.sin_family = AF_INET;
	addr.sin_len = sizeof(addr);
	if(host)
	{
		struct addrinfo hints = { 0 }, *res = NULL;
		hints.ai_family = AF_INET;
		if(getaddrinfo(host, NULL, &hints, &res) == 0 && res)
		{
			addr.sin_addr = ((struct sockaddr_in *)res->ai_addr)->sin_addr;
			freeaddrinfo(res);
		}
	}
	else
		addr.sin_addr.s_addr = 0xffffffff;
	ChiakiDiscoveryPacket packet = { 0 };
	packet.cmd = CHIAKI_DISCOVERY_CMD_SRCH;
	for(int elapsed = 0; elapsed < timeout_ms; elapsed += 250)
	{
		packet.protocol_version = CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5;
		addr.sin_port = htons(CHIAKI_DISCOVERY_PORT_PS5);
		chiaki_discovery_send(&discovery, &packet, (struct sockaddr *)&addr, sizeof(addr));
		packet.protocol_version = CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS4;
		addr.sin_port = htons(CHIAKI_DISCOVERY_PORT_PS4);
		chiaki_discovery_send(&discovery, &packet, (struct sockaddr *)&addr, sizeof(addr));
		usleep(250 * 1000);
	}
	chiaki_discovery_thread_stop(&thread);
	chiaki_discovery_fini(&discovery);
	pthread_mutex_destroy(&ctx.mutex);
	return ctx.count;
}

int fg_wakeup(const char *host, const uint8_t regist_key[16], bool ps5)
{
	fg_init();
	char key[17] = { 0 };
	memcpy(key, regist_key, 16);
	uint64_t credential = (uint64_t)strtoull(key, NULL, 16);
	return (int)chiaki_discovery_wakeup(NULL, NULL, host, credential, ps5);
}

// Registration

typedef struct {
	fg_regist_result *out;
	pthread_mutex_t mutex;
	pthread_cond_t cond;
	bool done;
} regist_ctx;

static void regist_cb(ChiakiRegistEvent *event, void *user)
{
	regist_ctx *ctx = user;
	pthread_mutex_lock(&ctx->mutex);
	switch(event->type)
	{
		case CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS:
			ctx->out->result = 0;
			if(event->registered_host)
			{
				ChiakiRegisteredHost *h = event->registered_host;
				ctx->out->ps5 = chiaki_target_is_ps5(h->target);
				memcpy(ctx->out->nickname, h->server_nickname, sizeof(ctx->out->nickname));
				memcpy(ctx->out->mac, h->server_mac, 6);
				memcpy(ctx->out->regist_key, h->rp_regist_key, 16);
				memcpy(ctx->out->morning, h->rp_key, 16);
			}
			break;
		case CHIAKI_REGIST_EVENT_TYPE_FINISHED_CANCELED:
			ctx->out->result = 2;
			break;
		default:
			ctx->out->result = 1;
			break;
	}
	ctx->done = true;
	pthread_cond_signal(&ctx->cond);
	pthread_mutex_unlock(&ctx->mutex);
}

int fg_regist(const char *host, bool ps5, const uint8_t psn_account_id[8], uint32_t pin, int timeout_ms, const fg_callbacks *log, fg_regist_result *out)
{
	fg_init();
	memset(out, 0, sizeof(*out));
	out->result = 3;
	ChiakiLog chlog;
	chiaki_log_init(&chlog, CHIAKI_LOG_WARNING | CHIAKI_LOG_ERROR, log_cb, (void *)log);
	ChiakiRegistInfo info = { 0 };
	info.target = ps5 ? CHIAKI_TARGET_PS5_1 : CHIAKI_TARGET_PS4_10;
	info.host = host;
	info.broadcast = false;
	info.psn_online_id = NULL;
	memcpy(info.psn_account_id, psn_account_id, CHIAKI_PSN_ACCOUNT_ID_SIZE);
	info.pin = pin;
	info.console_pin = 0;
	info.holepunch_info = NULL;
	info.rudp = NULL;
	regist_ctx ctx = { .out = out, .done = false };
	pthread_mutex_init(&ctx.mutex, NULL);
	pthread_cond_init(&ctx.cond, NULL);
	ChiakiRegist regist;
	ChiakiErrorCode err = chiaki_regist_start(&regist, &chlog, &info, regist_cb, &ctx);
	if(err != CHIAKI_ERR_SUCCESS)
		return (int)err;
	struct timespec deadline;
	clock_gettime(CLOCK_REALTIME, &deadline);
	deadline.tv_sec += timeout_ms / 1000;
	pthread_mutex_lock(&ctx.mutex);
	while(!ctx.done)
		if(pthread_cond_timedwait(&ctx.cond, &ctx.mutex, &deadline) != 0)
			break;
	bool finished = ctx.done;
	pthread_mutex_unlock(&ctx.mutex);
	if(!finished)
		chiaki_regist_stop(&regist);
	chiaki_regist_fini(&regist);
	pthread_mutex_destroy(&ctx.mutex);
	pthread_cond_destroy(&ctx.cond);
	return 0;
}
