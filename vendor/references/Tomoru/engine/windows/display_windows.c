#include <windows.h>
#include <shellscalingapi.h>

#include "engine_windows.h"

static UINT dpiOf(HMONITOR m) {
	UINT dx = 0, dy = 0;
	return SUCCEEDED(GetDpiForMonitor(m, MDT_EFFECTIVE_DPI, &dx, &dy)) && dx ? dx : 96;
}

static BOOL CALLBACK smallest(HMONITOR m, HDC dc, LPRECT r, LPARAM lp) {
	UINT *least = (UINT *)lp, dpi = dpiOf(m);
	if (!*least || dpi < *least) *least = dpi;
	return TRUE;
}

void tc_display_at(int x, int y, int w, int h, int *ox, int *oy, int *dpi, int *least) {
	RECT r = {x, y, x + max(w, 1), y + max(h, 1)};
	HMONITOR m = MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST);
	MONITORINFO info = {.cbSize = sizeof info};
	UINT smallestDPI = 0;
	*ox = *oy = 0;
	*dpi = (int)dpiOf(m);
	if (GetMonitorInfoW(m, &info)) {
		*ox = info.rcMonitor.left;
		*oy = info.rcMonitor.top;
	}
	EnumDisplayMonitors(NULL, NULL, smallest, (LPARAM)&smallestDPI);
	*least = smallestDPI ? (int)smallestDPI : *dpi;
}
