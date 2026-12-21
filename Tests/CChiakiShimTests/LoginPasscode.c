#include "shim.c"
#include "FakeConsole.h"

#include <signal.h>
#include <time.h>

#define WRONG "5826"
#define RIGHT "7391"

typedef struct {
	atomic_int asked, asked_again, quit, quit_error;
} seen;

static void on_event(fg_event_type type, int code, bool is_error, const char *text, void *user)
{
	(void)text;
	seen *s = user;
	if(type == FG_EVENT_LOGIN_PIN_REQUEST)
		atomic_fetch_add(code ? &s->asked_again : &s->asked, 1);
	if(type == FG_EVENT_QUIT)
	{
		atomic_store(&s->quit_error, is_error);
		atomic_fetch_add(&s->quit, 1);
	}
}

static bool wait_for(atomic_int *value, int want)
{
	for(int i = 0; i < 500; i++)
	{
		if(atomic_load(value) >= want)
			return true;
		usleep(10 * 1000);
	}
	return false;
}

static int failures;
static void check(bool ok, const char *what)
{
	printf("%s: %s\n", ok ? "ok" : "FAILED", what);
	failures += !ok;
}

static fg_session *start(seen *s, const uint8_t morning[16])
{
	fg_connect connect = { .host = "127.0.0.1", .ps5 = true, .width = 1920, .height = 1080, .fps = 60, .bitrate_kbps = 15000 };
	memcpy(connect.regist_key, "0123abcd", 8);
	memcpy(connect.morning, morning, 16);
	fg_callbacks callbacks = { .user = s, .event = on_event };
	fg_session *session = fg_session_create(&connect, &callbacks, NULL);
	if(session)
		fg_session_start(session);
	return session;
}

/** Whether the file holds the code as text or as a hex dump. */
static bool mentions(const char *path, const char *code)
{
	char hex[16], line[4096];
	snprintf(hex, sizeof(hex), "%02x %02x %02x %02x", code[0], code[1], code[2], code[3]);
	FILE *f = fopen(path, "r");
	bool found = false;
	while(f && fgets(line, sizeof(line), f))
		found |= strstr(line, code) || strcasestr(line, hex);
	if(f)
		fclose(f);
	return found;
}

int main(void)
{
	signal(SIGPIPE, SIG_IGN);
	const uint8_t morning[16] = { 9, 8, 7, 6, 5, 4, 3, 2, 1, 2, 3, 4, 5, 6, 7, 8 };
	char log[] = "/tmp/psfr-passcode-log.XXXXXX";
	close(mkstemp(log));
	setenv("FG_SESSION_LOG", log, 1);
	fake_console console;
	if(!fake_start(&console, RIGHT, morning))
		return 1;

	seen s = { 0 };
	fg_session *session = start(&s, morning);
	check(session && wait_for(&s.asked, 1), "the console's request for a passcode arrives");
	fg_session_set_login_pin(session, WRONG);
	check(wait_for(&s.asked_again, 1), "a wrong passcode is reported and asked for again");
	check(atomic_load(&s.quit) == 0, "the session survives a wrong passcode");
	fg_session_set_login_pin(session, RIGHT);
	check(wait_for(&console.right, 1) && atomic_load(&console.wrong) == 1, "the right passcode reaches the console");
	bool in = false;
	for(int i = 0; i < 200 && !in; i++, usleep(10 * 1000))
	{
		chiaki_mutex_lock(&session->session.state_mutex);
		in = session->session.ctrl_session_id_received;
		chiaki_mutex_unlock(&session->session.state_mutex);
	}
	check(in && atomic_load(&s.asked) + atomic_load(&s.asked_again) == 2, "the session goes on without asking again");
	fg_session_destroy(session);

	seen canceled = { 0 };
	session = start(&canceled, morning);
	check(session && wait_for(&canceled.asked, 1), "a new session is asked again");
	time_t before = time(NULL);
	fg_session_destroy(session);
	check(time(NULL) - before <= 2, "canceling ends the session at once");
	check(atomic_load(&canceled.quit) == 1 && !atomic_load(&canceled.quit_error), "canceling is not an error");

	FILE *f = fopen(log, "r");
	fseek(f, 0, SEEK_END);
	check(ftell(f) > 1000, "the full log was written");
	fclose(f);
	check(!mentions(log, WRONG) && !mentions(log, RIGHT), "the full log holds neither passcode");
	unlink(log);
	return failures ? 1 : 0;
}
