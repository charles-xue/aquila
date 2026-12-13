#ifndef TOMORU_PLASMA_LINUX_H
#define TOMORU_PLASMA_LINUX_H

#include <gio/gio.h>
#include <wayland-client.h>

enum { SETTLE_MS = 300, ANSWER_MS = 1000 };

int tc_plasma_usable(char *why, int n);
int tc_plasma_start(char *why, int n);
void tc_plasma_stop(void);

typedef void (*tc_pointed)(int ok, int x, int y, void *data);

int tc_kwin_usable(char *why, int n);
int tc_kwin_start(char *why, int n);
int tc_kwin_follow(char *why, int n);
void tc_kwin_pointer(tc_pointed done, void *data);
void tc_kwin_stop(void);

int tc_data_control_usable(struct wl_display *d, char *why, int n);
int tc_data_control_start(struct wl_display *d, char *why, int n);
void tc_data_control_activated(int x, int y);

#endif
