// What libchiaki reports for a DualSense reaches the app unchanged, and only when a DualSense was announced.
#include "shim.c"

typedef struct { int sounds, triggers, vibration, strength; uint8_t bytes[22]; } seen;

static void on_haptics(const uint8_t *buf, size_t size, void *user) { ((seen *)user)->sounds += size == 120 && buf[0] == 7; }
static void on_triggers(uint8_t lm, const uint8_t l[10], uint8_t rm, const uint8_t r[10], void *user)
{
	seen *s = user;
	s->triggers++;
	s->bytes[0] = lm; memcpy(s->bytes + 1, l, 10);
	s->bytes[11] = rm; memcpy(s->bytes + 12, r, 10);
}
static void on_event(fg_event_type type, int code, bool is_error, const char *text, void *user)
{
	(void)is_error; (void)text;
	if(type == FG_EVENT_VIBRATION_STRENGTH) ((seen *)user)->vibration = code;
	if(type == FG_EVENT_TRIGGER_STRENGTH) ((seen *)user)->strength = code;
}

int main(void)
{
	for(int dualsense = 0; dualsense <= 1; dualsense++)
	{
		seen s = { 0 };
		fg_connect connect = { .host = "127.0.0.1", .ps5 = true, .width = 1920, .height = 1080, .fps = 60, .dualsense = dualsense };
		fg_callbacks callbacks = { .user = &s, .haptics = on_haptics, .triggers = on_triggers, .event = on_event };
		fg_session *session = fg_session_create(&connect, &callbacks, NULL);
		if(!session)
			return 1;
		ChiakiSession *c = &session->session;
		bool ok = c->connect_info.enable_dualsense == dualsense && (c->haptics_sink.frame_cb != NULL) == dualsense;
		if(dualsense)
		{
			uint8_t pcm[120] = { 7 };
			c->haptics_sink.frame_cb(pcm, sizeof(pcm), c->haptics_sink.user);
			ChiakiEvent e = { .type = CHIAKI_EVENT_TRIGGER_EFFECTS, .trigger_effects = { .type_left = 0x21, .type_right = 0x26, .left = { 1, 2 }, .right = { [9] = 3 } } };
			chiaki_session_send_event(c, &e);
			ok &= s.sounds == 1 && s.triggers == 1 && s.bytes[0] == 0x21 && s.bytes[1] == 1 && s.bytes[2] == 2 && s.bytes[11] == 0x26 && s.bytes[21] == 3;
			ChiakiEvent v = { .type = CHIAKI_EVENT_HAPTIC_INTENSITY, .intensity = Weak }, t = { .type = CHIAKI_EVENT_TRIGGER_INTENSITY, .intensity = Medium };
			chiaki_session_send_event(c, &v);
			chiaki_session_send_event(c, &t);
			ok &= s.vibration == 3 && s.strength == 2;
		}
		fg_session_destroy(session);
		if(!ok)
		{
			fprintf(stderr, "DualSense data did not arrive as sent (dualsense %d)\n", dualsense);
			return 1;
		}
	}
	return 0;
}
