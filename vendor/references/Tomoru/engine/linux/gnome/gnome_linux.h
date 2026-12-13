#ifndef TOMORU_GNOME_LINUX_H
#define TOMORU_GNOME_LINUX_H

enum tc_extension_state { TC_EXTENSION_MISSING = -1, TC_EXTENSION_ACTIVE = 1, TC_EXTENSION_ERROR = 3, TC_EXTENSION_OUT_OF_DATE = 4 };

int tc_gnome_present(void);
int tc_gnome_extensions_allowed(char *why, int n);
int tc_gnome_extension(const char *uuid, int *state, double *version, char *why, int n);
int tc_gnome_extension_enabled(const char *uuid);
int tc_gnome_enable(const char *uuid, char *why, int n);
int tc_gnome_start(char *why, int n);
void tc_gnome_stop(void);
int tc_gnome_follow(char *why, int n);
void tc_gnome_unfollow(void);

#endif
