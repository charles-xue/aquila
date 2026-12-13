#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/extensions/XInput2.h>
#include <glib-unix.h>
#include <gtk/gtk.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "_cgo_export.h"
#include "x11_linux.h"

enum { MIN_DRAG = 4, DOUBLE_CLICK_MS = 400, DOUBLE_CLICK_PX = 5, MOST_LONGS = 1 << 18 };

enum { READ_DELAY_MS = 50, RETRY_DELAY_MS = 150, ANSWER_MS = 1000 };

enum reading { READ_NONE, READ_BEFORE, READ_AFTER };

static struct {
	Display *d;
	Window root, win;
	Atom utf8, into;
	int xi, scale;
	int downx, downy, upx, upy, clicks;
	Time up;
	char *before;
	enum reading reading;
	int again, retried;
	guint read, wait;
} x;

static int open_display(char *why, int n) {
	if (x.d) return 1;
	x.d = XOpenDisplay(NULL);
	if (!x.d) {
		snprintf(why, n, "no Wayland or X11 display");
		return 0;
	}
	int event, error, major = 2, minor = 2;
	if (!XQueryExtension(x.d, "XInputExtension", &x.xi, &event, &error) || XIQueryVersion(x.d, &major, &minor) != Success ||
		major * 100 + minor < 201) {
		snprintf(why, n, "the X server has no XInput 2.1");
		XCloseDisplay(x.d);
		x.d = NULL;
		return 0;
	}
	return 1;
}

int tc_x11_usable(char *why, int n) { return open_display(why, n); }

static int scale(void) {
	gdk_set_allowed_backends("x11");
	if (!gdk_init_check(NULL, NULL)) return 1;
	GdkMonitor *m = gdk_display_get_monitor(gdk_display_get_default(), 0);
	return m ? MAX(gdk_monitor_get_scale_factor(m), 1) : 1;
}

static void pointer(int *px, int *py) {
	Window root, child;
	int wx, wy;
	unsigned int mask;
	XQueryPointer(x.d, x.root, &root, &child, px, py, &wx, &wy, &mask);
}

static void request(enum reading kind);

static gboolean read_after(gpointer data) {
	(void)data;
	x.wait = 0;
	request(READ_AFTER);
	return G_SOURCE_REMOVE;
}

static void finish(char *text) {
	enum reading kind = x.reading;
	x.reading = READ_NONE;
	if (x.read) g_source_remove(x.read);
	x.read = 0;
	if (kind == READ_BEFORE) {
		g_free(x.before);
		x.before = text;
	} else if (text && g_strcmp0(text, x.before) != 0) {
		tomoruX11Found(text, x.upx / x.scale, x.upy / x.scale);
		g_free(text);
	} else {
		if (!text && !x.retried) {
			x.retried = 1;
			x.wait = g_timeout_add(RETRY_DELAY_MS, read_after, NULL);
		}
		g_free(text);
	}
	if (x.again) {
		x.again = 0;
		request(READ_AFTER);
	}
}

static gboolean read_timed_out(gpointer data) {
	(void)data;
	x.read = 0;
	finish(NULL);
	return G_SOURCE_REMOVE;
}

static void request(enum reading kind) {
	if (x.reading != READ_NONE) {
		if (kind == READ_AFTER) x.again = 1;
		return;
	}
	x.reading = kind;
	XConvertSelection(x.d, XA_PRIMARY, x.utf8, x.into, x.win, CurrentTime);
	XFlush(x.d);
	x.read = g_timeout_add(ANSWER_MS, read_timed_out, NULL);
}

static char *converted(XSelectionEvent *e) {
	if (e->property == None) return NULL;
	Atom type;
	int format;
	unsigned long count, after;
	unsigned char *data = NULL;
	if (XGetWindowProperty(x.d, x.win, x.into, 0, MOST_LONGS, True, AnyPropertyType, &type, &format, &count, &after, &data) != Success)
		return NULL;
	char *text = NULL;
	if (type == x.utf8 && format == 8 && count > 0 && after == 0 && g_utf8_validate((char *)data, (gssize)count, NULL))
		text = g_strndup((char *)data, count);
	if (data) XFree(data);
	return text;
}

static int follows_click(int px, int py, Time t) {
	return abs(px - x.upx) <= DOUBLE_CLICK_PX && abs(py - x.upy) <= DOUBLE_CLICK_PX && t - x.up <= DOUBLE_CLICK_MS;
}

static void pressed(int button, Time t) {
	int px, py;
	pointer(&px, &py);
	tomoruX11Dismissed(px / x.scale, py / x.scale);
	if (button != Button1) return;
	if (x.wait) g_source_remove(x.wait);
	x.wait = 0;
	x.downx = px;
	x.downy = py;
	if (!follows_click(px, py, t)) request(READ_BEFORE);
}

static void released(int button, Time t) {
	if (button != Button1) return;
	int px, py;
	pointer(&px, &py);
	int dragged = abs(px - x.downx) >= MIN_DRAG || abs(py - x.downy) >= MIN_DRAG;
	x.clicks = !dragged && follows_click(px, py, t) ? x.clicks + 1 : 1;
	x.upx = px;
	x.upy = py;
	x.up = t;
	if (!dragged && x.clicks < 2) return;
	x.retried = 0;
	if (x.wait) g_source_remove(x.wait);
	x.wait = g_timeout_add(READ_DELAY_MS, read_after, NULL);
}

static void drain(void) {
	while (XPending(x.d)) {
		XEvent e;
		XNextEvent(x.d, &e);
		if (e.type == SelectionNotify && e.xselection.requestor == x.win && x.reading != READ_NONE) {
			finish(converted(&e.xselection));
		} else if (e.type == GenericEvent && e.xcookie.extension == x.xi && XGetEventData(x.d, &e.xcookie)) {
			XIRawEvent *raw = e.xcookie.data;
			if (e.xcookie.evtype == XI_RawButtonPress) pressed(raw->detail, raw->time);
			else if (e.xcookie.evtype == XI_RawButtonRelease) released(raw->detail, raw->time);
			XFreeEventData(x.d, &e.xcookie);
		}
	}
}

static gboolean readable(gint fd, GIOCondition cond, gpointer data) {
	(void)fd, (void)data;
	if (cond & (G_IO_HUP | G_IO_ERR)) {
		tomoruX11Ended("the X11 connection ended");
		return G_SOURCE_REMOVE;
	}
	drain();
	return G_SOURCE_CONTINUE;
}

static gboolean prepare(GSource *s, gint *timeout) {
	(void)s;
	*timeout = -1;
	return XPending(x.d) > 0;
}

static gboolean dispatch(GSource *s, GSourceFunc f, gpointer data) {
	(void)s, (void)f, (void)data;
	drain();
	return G_SOURCE_CONTINUE;
}

static GSourceFuncs queued = {prepare, NULL, dispatch, NULL, NULL, NULL};

int tc_x11_start(char *why, int n) {
	if (!open_display(why, n)) return 0;
	x.scale = scale();
	x.root = DefaultRootWindow(x.d);
	x.win = XCreateSimpleWindow(x.d, x.root, 0, 0, 1, 1, 0, 0, 0);
	x.utf8 = XInternAtom(x.d, "UTF8_STRING", False);
	x.into = XInternAtom(x.d, "TOMORU_SELECTION", False);
	unsigned char mask[XIMaskLen(XI_LASTEVENT)] = {0};
	XISetMask(mask, XI_RawButtonPress);
	XISetMask(mask, XI_RawButtonRelease);
	XIEventMask events = {XIAllMasterDevices, sizeof mask, mask};
	XISelectEvents(x.d, x.root, &events, 1);
	XFlush(x.d);
	g_unix_fd_add(ConnectionNumber(x.d), G_IO_IN | G_IO_HUP | G_IO_ERR, readable, NULL);
	g_source_attach(g_source_new(&queued, sizeof(GSource)), NULL);
	return 1;
}
