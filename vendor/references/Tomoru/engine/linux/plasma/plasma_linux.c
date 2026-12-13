#include <stdio.h>
#include <stdlib.h>

#include "plasma_linux.h"

static struct wl_display *connect_display(char *why, int n) {
	struct wl_display *d = wl_display_connect(NULL);
	if (!d) snprintf(why, n, "no Wayland display %s", getenv("WAYLAND_DISPLAY"));
	return d;
}

int tc_plasma_usable(char *why, int n) {
	struct wl_display *d = connect_display(why, n);
	if (!d) return 0;
	int usable = tc_data_control_usable(d, why, n) && tc_kwin_usable(why, n);
	wl_display_disconnect(d);
	return usable;
}

int tc_plasma_start(char *why, int n) {
	struct wl_display *d = connect_display(why, n);
	if (!d) return 0;
	if (!tc_data_control_start(d, why, n) || !tc_kwin_start(why, n)) {
		wl_display_disconnect(d);
		return 0;
	}
	return 1;
}

void tc_plasma_stop(void) { tc_kwin_stop(); }
