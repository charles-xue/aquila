#define _GNU_SOURCE
#include <fcntl.h>
#include <glib-unix.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "_cgo_export.h"
#include "plasma_linux.h"

enum { MOST_TEXT = 1 << 20 };

extern const struct wl_interface tc_data_control_manager_interface;
extern const struct wl_interface tc_data_control_device_interface;
extern const struct wl_interface tc_data_control_source_interface;
extern const struct wl_interface tc_data_control_offer_interface;

static const struct wl_interface *types[] = {
	NULL,
	NULL,
	&tc_data_control_source_interface,
	&tc_data_control_device_interface,
	&wl_seat_interface,
	&tc_data_control_source_interface,
	&tc_data_control_source_interface,
	&tc_data_control_offer_interface,
	&tc_data_control_offer_interface,
	&tc_data_control_offer_interface,
};

static const struct wl_message manager_requests[] = {
	{"create_data_source", "n", types + 2},
	{"get_data_device", "no", types + 3},
	{"destroy", "", types + 0},
};

static const struct wl_message device_requests[] = {
	{"set_selection", "?o", types + 5},
	{"destroy", "", types + 0},
	{"set_primary_selection", "?o", types + 6},
};

static const struct wl_message device_events[] = {
	{"data_offer", "n", types + 7},
	{"selection", "?o", types + 8},
	{"finished", "", types + 0},
	{"primary_selection", "?o", types + 9},
};

static const struct wl_message source_requests[] = {
	{"offer", "s", types + 0},
	{"destroy", "", types + 0},
};

static const struct wl_message source_events[] = {
	{"send", "sh", types + 0},
	{"cancelled", "", types + 0},
};

static const struct wl_message offer_requests[] = {
	{"receive", "sh", types + 0},
	{"destroy", "", types + 0},
};

static const struct wl_message offer_events[] = {
	{"offer", "s", types + 0},
};

const struct wl_interface tc_data_control_manager_interface = {"ext_data_control_manager_v1", 1, 3, manager_requests, 0, NULL};
const struct wl_interface tc_data_control_device_interface = {"ext_data_control_device_v1", 1, 3, device_requests, 4, device_events};
const struct wl_interface tc_data_control_source_interface = {"ext_data_control_source_v1", 1, 2, source_requests, 2, source_events};
const struct wl_interface tc_data_control_offer_interface = {"ext_data_control_offer_v1", 1, 2, offer_requests, 1, offer_events};

enum { MANAGER_GET_DATA_DEVICE = 1, OFFER_RECEIVE = 0, OFFER_DESTROY = 1 };

struct device_listener {
	void (*data_offer)(void *data, struct wl_proxy *device, struct wl_proxy *offer);
	void (*selection)(void *data, struct wl_proxy *device, struct wl_proxy *offer);
	void (*finished)(void *data, struct wl_proxy *device);
	void (*primary_selection)(void *data, struct wl_proxy *device, struct wl_proxy *offer);
};

struct offer_listener {
	void (*offer)(void *data, struct wl_proxy *offer, const char *mime);
};

static const char *const text_types[] = {"text/plain;charset=utf-8", "UTF8_STRING"};

struct offer {
	int text;
};

struct found {
	char *text;
	unsigned gen;
};

static struct {
	struct wl_display *d;
	struct wl_seat *seat;
	struct wl_proxy *manager, *device, *primary;
	int ready, shown;
	unsigned gen;
	guint settle;
} wl;

static void global(void *data, struct wl_registry *r, uint32_t name, const char *iface, uint32_t version) {
	(void)data, (void)version;
	if (strcmp(iface, wl_seat_interface.name) == 0 && !wl.seat)
		wl.seat = wl_registry_bind(r, name, &wl_seat_interface, 1);
	else if (strcmp(iface, tc_data_control_manager_interface.name) == 0 && !wl.manager)
		wl.manager = wl_registry_bind(r, name, &tc_data_control_manager_interface, 1);
}

static void global_remove(void *data, struct wl_registry *r, uint32_t name) { (void)data, (void)r, (void)name; }

static const struct wl_registry_listener registry_listener = {global, global_remove};

static int bind_globals(struct wl_display *d, char *why, int n) {
	struct wl_registry *r = wl_display_get_registry(d);
	wl_registry_add_listener(r, &registry_listener, NULL);
	wl_display_roundtrip(d);
	wl_registry_destroy(r);
	if (!wl.manager || !wl.seat) {
		snprintf(why, n, "the desktop does not let apps read the selection (no ext_data_control_manager_v1)");
		return 0;
	}
	return 1;
}

int tc_data_control_usable(struct wl_display *d, char *why, int n) {
	int usable = bind_globals(d, why, n);
	if (wl.manager) wl_proxy_destroy(wl.manager);
	if (wl.seat) wl_seat_destroy(wl.seat);
	wl.manager = NULL;
	wl.seat = NULL;
	return usable;
}

static void offered(void *data, struct wl_proxy *offer, const char *mime) {
	struct offer *o = data;
	(void)offer;
	for (int i = 0; i < (int)G_N_ELEMENTS(text_types); i++)
		if (strcmp(mime, text_types[i]) == 0 && (!o->text || i + 1 < o->text)) o->text = i + 1;
}

static const struct offer_listener offer_listener = {offered};

static void drop(struct wl_proxy *offer) {
	if (!offer) return;
	g_free(wl_proxy_get_user_data(offer));
	wl_proxy_marshal_flags(offer, OFFER_DESTROY, NULL, wl_proxy_get_version(offer), WL_MARSHAL_FLAG_DESTROY);
}

static void data_offer(void *data, struct wl_proxy *device, struct wl_proxy *offer) {
	(void)data, (void)device;
	wl_proxy_add_listener(offer, (void (**)(void))&offer_listener, g_new0(struct offer, 1));
}

static void selection(void *data, struct wl_proxy *device, struct wl_proxy *offer) {
	(void)data, (void)device;
	drop(offer);
}

static void finished(void *data, struct wl_proxy *device) {
	(void)data, (void)device;
	tomoruPlasmaEnded("the desktop stopped sharing the selection");
}

static char *receive(struct wl_proxy *offer) {
	struct offer *o = wl_proxy_get_user_data(offer);
	int fds[2];
	if (!o->text || pipe2(fds, O_CLOEXEC) != 0) return NULL;
	wl_proxy_marshal_flags(offer, OFFER_RECEIVE, NULL, wl_proxy_get_version(offer), 0, text_types[o->text - 1], fds[1]);
	wl_display_flush(wl.d);
	close(fds[1]);
	GString *text = g_string_new(NULL);
	gint64 until = g_get_monotonic_time() + ANSWER_MS * G_TIME_SPAN_MILLISECOND;
	char buf[4096];
	ssize_t got = -1;
	for (;;) {
		int left = (int)((until - g_get_monotonic_time()) / G_TIME_SPAN_MILLISECOND);
		struct pollfd p = {fds[0], POLLIN, 0};
		if (left <= 0 || poll(&p, 1, left) <= 0) {
			got = -1;
			break;
		}
		got = read(fds[0], buf, sizeof buf);
		if (got <= 0) break;
		if (text->len + got > MOST_TEXT) {
			got = -1;
			break;
		}
		g_string_append_len(text, buf, got);
	}
	close(fds[0]);
	if (got != 0 || text->len == 0 || !g_utf8_validate(text->str, text->len, NULL)) {
		g_string_free(text, TRUE);
		return NULL;
	}
	return g_string_free(text, FALSE);
}

static void dismiss_at(int ok, int x, int y, void *data) {
	(void)data;
	if (ok) tomoruPlasmaDismissed(x, y);
}

static void found_at(int ok, int x, int y, void *data) {
	struct found *f = data;
	if (ok && f->gen == wl.gen) {
		tomoruPlasmaFound(f->text, x, y);
		wl.shown = 1;
	}
	g_free(f->text);
	g_free(f);
}

static gboolean settled(gpointer data) {
	wl.settle = 0;
	char *text = wl.primary ? receive(wl.primary) : NULL;
	if (text) {
		struct found *f = g_new(struct found, 1);
		*f = (struct found){text, GPOINTER_TO_UINT(data)};
		tc_kwin_pointer(found_at, f);
	}
	return G_SOURCE_REMOVE;
}

void tc_data_control_activated(int x, int y) {
	wl.gen++;
	if (wl.settle) g_source_remove(wl.settle);
	wl.settle = 0;
	wl.shown = 0;
	tomoruPlasmaDismissed(x, y);
}

static void primary_selection(void *data, struct wl_proxy *device, struct wl_proxy *offer) {
	(void)data, (void)device;
	drop(wl.primary);
	wl.primary = offer;
	wl.gen++;
	if (wl.settle) g_source_remove(wl.settle);
	wl.settle = 0;
	if (!wl.ready) return;
	if (wl.shown) {
		wl.shown = 0;
		tc_kwin_pointer(dismiss_at, NULL);
	}
	struct offer *o = offer ? wl_proxy_get_user_data(offer) : NULL;
	if (o && o->text) wl.settle = g_timeout_add(SETTLE_MS, settled, GUINT_TO_POINTER(wl.gen));
}

static const struct device_listener device_listener = {data_offer, selection, finished, primary_selection};

static gboolean readable(gint fd, GIOCondition cond, gpointer data) {
	(void)fd, (void)data;
	if ((cond & (G_IO_HUP | G_IO_ERR)) || wl_display_dispatch(wl.d) < 0) {
		tomoruPlasmaEnded("the Wayland connection ended");
		return G_SOURCE_REMOVE;
	}
	wl_display_flush(wl.d);
	return G_SOURCE_CONTINUE;
}

int tc_data_control_start(struct wl_display *d, char *why, int n) {
	wl.d = d;
	if (!bind_globals(d, why, n)) return 0;
	wl.device = wl_proxy_marshal_flags(wl.manager, MANAGER_GET_DATA_DEVICE, &tc_data_control_device_interface,
		wl_proxy_get_version(wl.manager), 0, NULL, wl.seat);
	wl_proxy_add_listener(wl.device, (void (**)(void))&device_listener, NULL);
	wl_display_roundtrip(d);
	wl.ready = 1;
	g_unix_fd_add(wl_display_get_fd(d), G_IO_IN | G_IO_HUP | G_IO_ERR, readable, NULL);
	return 1;
}
