#include <gio/gio.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "_cgo_export.h"
#include "gnome_linux.h"

#define SHELL "org.gnome.Shell"
#define EXTENSIONS "org.gnome.Shell.Extensions"
#define NAME "dev.acane.Tomoru.Shell"
#define OBJECT "/dev/acane/Tomoru/Shell"
#define IFACE "dev.acane.Tomoru.Shell"

enum { ANSWER_MS = 1000 };

static struct {
	GDBusConnection *bus;
	char *owner;
	guint signals;
	const char *method;
	GVariant *args;
	int gone;
	int watching;
	int following;
} gn;

static int connect_bus(char *why, int n) {
	if (gn.bus) return 1;
	GError *err = NULL;
	gn.bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
	if (!gn.bus) {
		snprintf(why, n, "session bus: %s", err->message);
		g_error_free(err);
		return 0;
	}
	return 1;
}

static char *owner(const char *name, char *why, int n) {
	GError *err = NULL;
	GVariant *r = g_dbus_connection_call_sync(gn.bus, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
		"GetNameOwner", g_variant_new("(s)", name), G_VARIANT_TYPE("(s)"), G_DBUS_CALL_FLAGS_NONE, ANSWER_MS, NULL, &err);
	if (!r) {
		snprintf(why, n, "no %s on the session bus: %s", name, err->message);
		g_error_free(err);
		return NULL;
	}
	char *unique = NULL;
	g_variant_get(r, "(s)", &unique);
	g_variant_unref(r);
	return unique;
}

static GVariant *call(const char *dest, const char *path, const char *iface, const char *method, GVariant *args,
		      const char *type, char *why, int n) {
	GError *err = NULL;
	GVariant *r = g_dbus_connection_call_sync(gn.bus, dest, path, iface, method, args, type ? G_VARIANT_TYPE(type) : NULL,
		G_DBUS_CALL_FLAGS_NONE, ANSWER_MS, NULL, &err);
	if (!r) {
		snprintf(why, n, "%s: %s", method, err->message);
		g_error_free(err);
	}
	return r;
}

int tc_gnome_present(void) {
	char why[256];
	if (!connect_bus(why, sizeof why)) return 0;
	char *unique = owner(SHELL, why, sizeof why);
	g_free(unique);
	return unique != NULL;
}

static GSettings *shell_settings(char *why, int n) {
	GSettingsSchemaSource *source = g_settings_schema_source_get_default();
	GSettingsSchema *schema = source ? g_settings_schema_source_lookup(source, "org.gnome.shell", TRUE) : NULL;
	if (!schema) {
		snprintf(why, n, "GNOME Shell's settings (org.gnome.shell) are not installed");
		return NULL;
	}
	g_settings_schema_unref(schema);
	return g_settings_new("org.gnome.shell");
}

int tc_gnome_extensions_allowed(char *why, int n) {
	GSettings *s = shell_settings(why, n);
	if (!s) return 0;
	int allowed = !g_settings_get_boolean(s, "disable-user-extensions");
	g_object_unref(s);
	if (!allowed) snprintf(why, n, "GNOME has user extensions turned off");
	return allowed;
}

int tc_gnome_extension(const char *uuid, int *state, double *version, char *why, int n) {
	*state = TC_EXTENSION_MISSING;
	*version = 0;
	if (!connect_bus(why, n)) return 0;
	GVariant *r = call(SHELL, "/org/gnome/Shell", EXTENSIONS, "GetExtensionInfo", g_variant_new("(s)", uuid), "(a{sv})", why, n);
	if (!r) return 0;
	GVariant *info = g_variant_get_child_value(r, 0);
	double d;
	if (g_variant_lookup(info, "state", "d", &d)) *state = (int)d;
	g_variant_lookup(info, "version", "d", version);
	const char *error = NULL;
	if (g_variant_lookup(info, "error", "&s", &error) && *error) snprintf(why, n, "%s", error);
	g_variant_unref(info);
	g_variant_unref(r);
	return 1;
}

static int listed(char **list, const char *uuid) { return list && g_strv_contains((const char *const *)list, uuid); }

int tc_gnome_extension_enabled(const char *uuid) {
	char why[256];
	GSettings *s = shell_settings(why, sizeof why);
	if (!s) return 0;
	char **enabled = g_settings_get_strv(s, "enabled-extensions");
	char **disabled = g_settings_get_strv(s, "disabled-extensions");
	int on = listed(enabled, uuid) && !listed(disabled, uuid);
	g_strfreev(enabled);
	g_strfreev(disabled);
	g_object_unref(s);
	return on;
}

static void set_listed(GSettings *s, const char *key, const char *uuid, int in) {
	char **list = g_settings_get_strv(s, key);
	if (listed(list, uuid) == in) {
		g_strfreev(list);
		return;
	}
	GPtrArray *next = g_ptr_array_new();
	for (char **p = list; *p; p++)
		if (strcmp(*p, uuid) != 0) g_ptr_array_add(next, *p);
	if (in) g_ptr_array_add(next, (char *)uuid);
	g_ptr_array_add(next, NULL);
	g_settings_set_strv(s, key, (const char *const *)next->pdata);
	g_ptr_array_free(next, TRUE);
	g_strfreev(list);
}

int tc_gnome_enable(const char *uuid, char *why, int n) {
	GSettings *s = shell_settings(why, n);
	if (!s) return 0;
	set_listed(s, "disabled-extensions", uuid, 0);
	set_listed(s, "enabled-extensions", uuid, 1);
	g_settings_sync();
	g_object_unref(s);
	if (!connect_bus(why, n)) return 0;
	GVariant *r = call(SHELL, "/org/gnome/Shell", EXTENSIONS, "EnableExtension", g_variant_new("(s)", uuid), "(b)", why, n);
	if (r) g_variant_unref(r);
	return 1;
}

static void on_signal(GDBusConnection *bus, const char *sender, const char *path, const char *iface, const char *name,
		   GVariant *params, gpointer data) {
	(void)bus, (void)sender, (void)path, (void)iface, (void)data;
	if (strcmp(name, "Found") == 0 && g_variant_is_of_type(params, G_VARIANT_TYPE("(sii)"))) {
		const char *text;
		int x, y;
		g_variant_get(params, "(&sii)", &text, &x, &y);
		tomoruGnomeFound((char *)text, x, y);
	} else if (strcmp(name, "Dismissed") == 0 && g_variant_is_of_type(params, G_VARIANT_TYPE("(ii)"))) {
		int x, y;
		g_variant_get(params, "(ii)", &x, &y);
		tomoruGnomeDismissed(x, y);
	} else if (strcmp(name, "Moved") == 0 && g_variant_is_of_type(params, G_VARIANT_TYPE("(ii)"))) {
		int x, y;
		g_variant_get(params, "(ii)", &x, &y);
		tomoruGnomeMoved(x, y);
	}
}

static void subscribe(void) {
	if (gn.signals) g_dbus_connection_signal_unsubscribe(gn.bus, gn.signals);
	gn.signals = g_dbus_connection_signal_subscribe(gn.bus, gn.owner, IFACE, NULL, OBJECT, NULL, G_DBUS_SIGNAL_FLAGS_NONE,
		on_signal, NULL, NULL);
}

static void vanished(GDBusConnection *bus, const char *name, gpointer data) {
	(void)bus, (void)name, (void)data;
	gn.gone = 1;
}

static void appeared(GDBusConnection *bus, const char *name, const char *owner, gpointer data) {
	(void)bus, (void)name, (void)data;
	if (!gn.gone) return;
	gn.gone = 0;
	if (g_strcmp0(gn.owner, owner) != 0) {
		g_free(gn.owner);
		gn.owner = g_strdup(owner);
		subscribe();
	}
	char why[256];
	GVariant *r = call(gn.owner, OBJECT, IFACE, gn.method, gn.args, NULL, why, sizeof why);
	if (r) g_variant_unref(r);
	else tomoruGnomeEnded(why);
}

static int ask(const char *method, GVariant *args, char *why, int n) {
	if (!connect_bus(why, n) || !(gn.owner = owner(NAME, why, n))) return 0;
	gn.method = method;
	gn.args = args ? g_variant_ref_sink(args) : NULL;
	subscribe();
	g_bus_watch_name_on_connection(gn.bus, NAME, G_BUS_NAME_WATCHER_FLAGS_NONE, appeared, vanished, NULL, NULL);
	GVariant *r = call(gn.owner, OBJECT, IFACE, method, gn.args, NULL, why, n);
	if (!r) return 0;
	g_variant_unref(r);
	return 1;
}

static void tell(const char *method) {
	char why[256];
	GVariant *r = call(gn.owner, OBJECT, IFACE, method, NULL, NULL, why, sizeof why);
	if (r) g_variant_unref(r);
}

int tc_gnome_start(char *why, int n) {
	gn.watching = ask("Watch", g_variant_new("(u)", (guint32)getppid()), why, n);
	return gn.watching;
}

void tc_gnome_stop(void) {
	if (!gn.watching) return;
	gn.watching = 0;
	tell("Unwatch");
}

int tc_gnome_follow(char *why, int n) {
	gn.following = ask("Follow", NULL, why, n);
	return gn.following;
}

void tc_gnome_unfollow(void) {
	if (!gn.following) return;
	gn.following = 0;
	tell("Unfollow");
}
