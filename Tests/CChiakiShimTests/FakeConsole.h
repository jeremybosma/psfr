// A stand-in for a PS5 whose user has a login passcode: it speaks enough of the Remote Play control protocol to ask for
// the code, judge it and let the session in. No video, audio or real console is involved.
#ifndef FAKE_CONSOLE_H
#define FAKE_CONSOLE_H

#include <chiaki/base64.h>
#include <chiaki/rpcrypt.h>

#include <arpa/inet.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

typedef struct {
	char passcode[8];
	uint8_t morning[16];
	int listener;
	pthread_t thread;
	atomic_int wrong, right;
	ChiakiRPCrypt crypt;
	uint64_t sent, received; // cipher counters, one per message with a payload
} fake_console;

static const uint8_t fake_nonce[CHIAKI_RPCRYPT_KEY_SIZE] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 };

static bool fake_read(int fd, void *buf, size_t size)
{
	for(size_t done = 0; done < size;)
	{
		ssize_t n = recv(fd, (uint8_t *)buf + done, size - done, 0);
		if(n <= 0)
			return false;
		done += (size_t)n;
	}
	return true;
}

static void fake_send(fake_console *c, int fd, uint16_t type, const void *payload, size_t size)
{
	uint8_t msg[128] = { 0 };
	*(uint32_t *)msg = htonl((uint32_t)size);
	*(uint16_t *)(msg + 4) = htons(type);
	if(size)
		chiaki_rpcrypt_encrypt(&c->crypt, c->sent++, payload, msg + 8, size);
	send(fd, msg, 8 + size, 0);
}

static void fake_control(fake_console *c, int fd)
{
	c->sent = 0;
	c->received = 5; // the request's own encrypted headers used 0 to 4
	chiaki_rpcrypt_init_auth(&c->crypt, CHIAKI_TARGET_PS5_1, fake_nonce, c->morning);
	uint8_t server_type[16] = { 2 };
	char text[64], reply[160];
	chiaki_rpcrypt_encrypt(&c->crypt, c->sent++, server_type, server_type, sizeof(server_type));
	chiaki_base64_encode(server_type, sizeof(server_type), text, sizeof(text));
	int n = snprintf(reply, sizeof(reply), "HTTP/1.1 200 OK\r\nRP-Server-Type: %s\r\n\r\n", text);
	send(fd, reply, (size_t)n, 0);
	fake_send(c, fd, 0x4, NULL, 0);
	while(true)
	{
		uint8_t header[8], payload[256];
		if(!fake_read(fd, header, sizeof(header)))
			return;
		size_t size = ntohl(*(uint32_t *)header);
		uint16_t type = ntohs(*(uint16_t *)(header + 4));
		if(size > sizeof(payload) || !fake_read(fd, payload, size))
			return;
		if(size)
			chiaki_rpcrypt_decrypt(&c->crypt, c->received++, payload, payload, size);
		if(type != 0x8004)
			continue;
		bool right = size == strlen(c->passcode) && memcmp(payload, c->passcode, size) == 0;
		uint8_t result = right ? 0 : 1;
		fake_send(c, fd, 0x5, &result, 1);
		if(right)
			fake_send(c, fd, 0x33, "\x4a" "0123456789abcdef0123456789abcdef", 33);
		atomic_fetch_add(right ? &c->right : &c->wrong, 1);
	}
}

static void *fake_run(void *user)
{
	fake_console *c = user;
	int fd;
	while((fd = accept(c->listener, NULL, NULL)) >= 0)
	{
		char request[1024] = { 0 };
		size_t n = 0;
		while(n < sizeof(request) - 1 && !strstr(request, "\r\n\r\n") && fake_read(fd, request + n, 1))
			n++;
		if(strstr(request, "/sess/init"))
		{
			char nonce[64], reply[160];
			chiaki_base64_encode(fake_nonce, sizeof(fake_nonce), nonce, sizeof(nonce));
			int size = snprintf(reply, sizeof(reply), "HTTP/1.1 200 OK\r\nRP-Nonce: %s\r\n\r\n", nonce);
			send(fd, reply, (size_t)size, 0);
		}
		else if(strstr(request, "/sess/ctrl"))
			fake_control(c, fd);
		close(fd);
	}
	return NULL;
}

static bool fake_start(fake_console *c, const char *passcode, const uint8_t morning[16])
{
	memset(c, 0, sizeof(*c));
	strlcpy(c->passcode, passcode, sizeof(c->passcode));
	memcpy(c->morning, morning, sizeof(c->morning));
	c->listener = socket(AF_INET, SOCK_STREAM, 0);
	int on = 1;
	setsockopt(c->listener, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
	struct sockaddr_in addr = { .sin_len = sizeof(addr), .sin_family = AF_INET, .sin_port = htons(9295), .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
	if(bind(c->listener, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(c->listener, 4) != 0)
	{
		perror("fake console on 127.0.0.1:9295");
		return false;
	}
	return pthread_create(&c->thread, NULL, fake_run, c) == 0;
}

#endif
