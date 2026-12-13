#include <errno.h>
#include <glib/gstdio.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "_cgo_export.h"
#include "plasma_linux.h"

#define KWIN "org.kde.KWin"
#define SCRIPTING "org.kde.kwin.Scripting"
#define OBJECT "/dev/acane/Tomoru/KWin"
#define IFACE "dev.acane.Tomoru.KWin"
#define WATCH "tomoru-selection-watch"
#define POINTER "tomoru-selection-pointer"
#define FOLLOW "tomoru-pointer-follow"

static const char introspection[] =
	"<node><interface name='" IFACE "'>"
	"<method name='Pointer'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
	"<method name='Activated'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
	"<method name='Moved'><arg type='i' direction='in'/><arg type='i' direction='in'/></method>"
	"</interface></node>";

static const char watch_script[] =
	"workspace.windowActivated.connect(function (w) {\n"
	"\tif (w && w.pid == %d) return;\n"
	"\tvar p = workspace.cursorPos;\n"
	"\tcallDBus(\"%s\", \"" OBJECT "\", \"" IFACE "\", \"Activated\", p.x, p.y);\n"
	"});\n";

static const char pointer_script[] =
	"var p = workspace.cursorPos;\n"
	"callDBus(\"%s\", \"" OBJECT "\", \"" IFACE "\", \"Pointer\", p.x, p.y);\n";

static const char follow_script[] =
	"var pace = new QTimer();\n"
	"var late = false;\n"
	"pace.singleShot = true;\n"
	"pace.interval = 50;\n"
	"function report() {\n"
	"\tvar p = workspace.cursorPos;\n"
	"\tcallDBus(\"%s\", \"" OBJECT "\", \"" IFACE "\", \"Moved\", p.x, p.y);\n"
	"}\n"
	"function moved() {\n"
	"\tif (pace.active) {\n"
	"\t\tlate = true;\n"
	"\t\treturn;\n"
	"\t}\n"
	"\treport();\n"
	"\tpace.start();\n"
	"}\n"
	"pace.timeout.connect(function () {\n"
	"\tif (late) {\n"
	"\t\tlate = false;\n"
	"\t\tmoved();\n"
	"\t}\n"
	"});\n"
	"workspace.cursorPosChanged.connect(moved);\n"
	"report();\n";

struct waiter {
	tc_pointed done;
	void *data;
};

static struct {
	GDBusConnection *bus;
	char *owner;
	char *dir;
	guint object;
	int watching;
	int following;
	GQueue waiters;
	int asking;
	guint timeout;
} kwin = {.waiters = G_QUEUE_INIT};

static int connect_bus(char *why, int n) {
	if (kwin.bus) return 1;
	GError *err = NULL;
	kwin.bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &err);
	if (!kwin.bus) {
		snprintf(why, n, "session bus: %s", err->message);
		g_error_free(err);
		return 0;
	}
	return 1;
}

static char *owner(char *why, int n) {
	GError *err = NULL;
	GVariant *r = g_dbus_connection_call_sync(kwin.bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
		"org.freedesktop.DBus", "GetNameOwner", g_variant_new("(s)", KWIN), G_VARIANT_TYPE("(s)"),
		G_DBUS_CALL_FLAGS_NONE, ANSWER_MS, NULL, &err);
	if (!r) {
		snprintf(why, n, "no KWin on the session bus: %s", err->message);
		g_error_free(err);
		return NULL;
	}
	char *name = NULL;
	g_variant_get(r, "(s)", &name);
	g_variant_unref(r);
	return name;
}

int tc_kwin_usable(char *why, int n) {
	if (!connect_bus(why, n)) return 0;
	char *name = owner(why, n);
	g_free(name);
	return name != NULL;
}

static GVariant *call(const char *path, const char *iface, const char *method, GVariant *args, const char *type,
		      char *why, int n) {
	GError *err = NULL;
	GVariant *r = g_dbus_connection_call_sync(kwin.bus, KWIN, path, iface, method, args,
		type ? G_VARIANT_TYPE(type) : NULL, G_DBUS_CALL_FLAGS_NONE, ANSWER_MS, NULL, &err);
	if (!r) {
		snprintf(why, n, "KWin %s: %s", method, err->message);
		g_error_free(err);
	}
	return r;
}

static void unload(const char *plugin) {
	char why[256];
	GVariant *r = call("/Scripting", SCRIPTING, "unloadScript", g_variant_new("(s)", plugin), NULL, why, sizeof why);
	if (r) g_variant_unref(r);
}

static void drop(const char *plugin) {
	unload(plugin);
	char *file = g_strdup_printf("%s/%s.js", kwin.dir, plugin);
	g_remove(file);
	g_free(file);
}

static int load(const char *plugin, char *text, char *why, int n) {
	unload(plugin);
	char *file = g_strdup_printf("%s/%s.js", kwin.dir, plugin);
	GError *err = NULL;
	int ok = g_file_set_contents(file, text, -1, &err);
	g_free(text);
	if (!ok) {
		snprintf(why, n, "KWin script: %s", err->message);
		g_error_free(err);
		g_free(file);
		return 0;
	}
	GVariant *r = call("/Scripting", SCRIPTING, "loadScript", g_variant_new("(ss)", file, plugin), "(i)", why, n);
	g_free(file);
	if (!r) return 0;
	int id = -1;
	g_variant_get(r, "(i)", &id);
	g_variant_unref(r);
	if (id < 0) {
		snprintf(why, n, "KWin did not load %s", plugin);
		return 0;
	}
	char path[64];
	snprintf(path, sizeof path, "/Scripting/Script%d", id);
	r = call(path, "org.kde.kwin.Script", "run", NULL, NULL, why, n);
	if (!r) return 0;
	g_variant_unref(r);
	return 1;
}

static void answered(int ok, int x, int y) {
	if (!kwin.asking) return;
	kwin.asking = 0;
	if (kwin.timeout) g_source_remove(kwin.timeout);
	kwin.timeout = 0;
	drop(POINTER);
	struct waiter *w;
	while ((w = g_queue_pop_head(&kwin.waiters))) {
		w->done(ok, x, y, w->data);
		g_free(w);
	}
}

static void method(GDBusConnection *bus, const char *sender, const char *path, const char *iface, const char *name,
		   GVariant *params, GDBusMethodInvocation *inv, gpointer data) {
	(void)bus, (void)path, (void)iface, (void)data;
	g_dbus_method_invocation_return_value(inv, NULL);
	if (g_strcmp0(sender, kwin.owner) != 0) return;
	int x, y;
	g_variant_get(params, "(ii)", &x, &y);
	if (strcmp(name, "Activated") == 0)
		tc_data_control_activated(x, y);
	else if (strcmp(name, "Moved") == 0)
		tomoruPlasmaMoved(x, y);
	else
		answered(1, x, y);
}

static const GDBusInterfaceVTable vtable = {method, NULL, NULL, {0}};

static void kwin_vanished(GDBusConnection *bus, const char *name, gpointer data) {
	(void)bus, (void)name, (void)data;
	tomoruPlasmaEnded("KWin stopped");
}

static int prepare(char *why, int n) {
	if (kwin.object) return 1;
	if (!connect_bus(why, n) || !(kwin.owner = owner(why, n))) return 0;
	kwin.dir = g_build_filename(g_get_user_runtime_dir(), "tomoru-kwin", NULL);
	if (g_mkdir_with_parents(kwin.dir, 0700) != 0) {
		snprintf(why, n, "KWin script folder %s: %s", kwin.dir, g_strerror(errno));
		return 0;
	}
	GError *err = NULL;
	GDBusNodeInfo *info = g_dbus_node_info_new_for_xml(introspection, NULL);
	kwin.object = g_dbus_connection_register_object(kwin.bus, OBJECT, info->interfaces[0], &vtable, NULL, NULL, &err);
	g_dbus_node_info_unref(info);
	if (!kwin.object) {
		snprintf(why, n, "KWin's object: %s", err->message);
		g_error_free(err);
		return 0;
	}
	return 1;
}

int tc_kwin_follow(char *why, int n) {
	if (!prepare(why, n)) return 0;
	g_bus_watch_name_on_connection(kwin.bus, KWIN, G_BUS_NAME_WATCHER_FLAGS_NONE, NULL, kwin_vanished, NULL, NULL);
	kwin.following = load(FOLLOW, g_strdup_printf(follow_script, g_dbus_connection_get_unique_name(kwin.bus)), why, n);
	return kwin.following;
}

int tc_kwin_start(char *why, int n) {
	if (!prepare(why, n)) return 0;
	kwin.watching = load(WATCH, g_strdup_printf(watch_script, (int)getppid(), g_dbus_connection_get_unique_name(kwin.bus)), why, n);
	return kwin.watching;
}

static gboolean timed_out(gpointer data) {
	(void)data;
	kwin.timeout = 0;
	fprintf(stderr, "[engine] selection: KWin did not say where the pointer is\n");
	answered(0, 0, 0);
	return G_SOURCE_REMOVE;
}

void tc_kwin_pointer(tc_pointed done, void *data) {
	struct waiter *w = g_new(struct waiter, 1);
	*w = (struct waiter){done, data};
	g_queue_push_tail(&kwin.waiters, w);
	if (kwin.asking) return;
	kwin.asking = 1;
	char why[256];
	if (!load(POINTER, g_strdup_printf(pointer_script, g_dbus_connection_get_unique_name(kwin.bus)), why, sizeof why)) {
		fprintf(stderr, "[engine] selection: %s\n", why);
		answered(0, 0, 0);
		return;
	}
	kwin.timeout = g_timeout_add(ANSWER_MS, timed_out, NULL);
}

void tc_kwin_stop(void) {
	if (kwin.watching) drop(WATCH);
	if (kwin.asking) drop(POINTER);
	if (kwin.following) drop(FOLLOW);
	kwin.watching = kwin.asking = kwin.following = 0;
	if (kwin.dir) g_rmdir(kwin.dir);
}
