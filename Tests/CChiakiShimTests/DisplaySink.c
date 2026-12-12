#include "shim.c"

static void count_warnings(int level, const char *msg, void *user)
{
	if(level == CHIAKI_LOG_WARNING)
		++*(int *)user;
}

int main(void)
{
	fg_connect connect = { .host = "127.0.0.1", .ps5 = true, .width = 1920, .height = 1080, .fps = 60 };
	for(int logging = 0; logging <= 1; logging++)
	{
		int warnings = 0;
		fg_callbacks callbacks = { .user = &warnings, .log = logging ? count_warnings : NULL };
		fg_session *s = fg_session_create(&connect, &callbacks, NULL);
		if(!s)
		{
			fprintf(stderr, "Could not create an offline session\n");
			return 1;
		}
		ChiakiCtrlDisplaySink sink = s->session.display_sink;
		if(!sink.cantdisplay_cb)
		{
			fprintf(stderr, "Missing display callback before session start\n");
			fg_session_destroy(s);
			return 1;
		}
		warnings = 0;
		sink.cantdisplay_cb(sink.user, true);
		bool restriction_logged = warnings == logging;
		sink.cantdisplay_cb(sink.user, false);
		fg_session_destroy(s);
		if(!restriction_logged || warnings != logging)
		{
			fprintf(stderr, "Unexpected display restriction warning count\n");
			return 1;
		}
	}
	return 0;
}
