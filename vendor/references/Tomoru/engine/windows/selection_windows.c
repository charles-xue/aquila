#define COBJMACROS
#include <windows.h>
#include <uiautomation.h>
#include <stdlib.h>
#include <wchar.h>

#include "engine_windows.h"

enum { WM_SELECTION_RELEASED = WM_APP + 1, WM_SELECTION_PRESSED, MIN_DRAG = 4, READ_DELAY_MS = 50, RETRY_DELAY_MS = 150 };

static struct {
	DWORD thread;
	POINT down, lastUp;
	DWORD lastUpTime;
	int clicks;
	IUIAutomation *uia;
	HHOOK hook;
	HRESULT hooked;
	BSTR before;
	int readBefore;
	UINT_PTR timer;
	int retried;
	LPARAM at;
} watch;

static int followsClick(POINT p, DWORD time) {
	return abs(p.x - watch.lastUp.x) <= GetSystemMetrics(SM_CXDOUBLECLK) && abs(p.y - watch.lastUp.y) <= GetSystemMetrics(SM_CYDOUBLECLK) && time - watch.lastUpTime <= GetDoubleClickTime();
}

static LRESULT CALLBACK onMouse(int code, WPARAM wp, LPARAM lp) {
	if (code == HC_ACTION) {
		MSLLHOOKSTRUCT *m = (MSLLHOOKSTRUCT *)lp;
		LPARAM at = MAKELPARAM((short)m->pt.x, (short)m->pt.y);
		switch (wp) {
		case WM_LBUTTONDOWN:
			watch.down = m->pt;
			PostThreadMessageW(watch.thread, WM_SELECTION_PRESSED, followsClick(m->pt, m->time) ? 0 : 1, at);
			break;
		case WM_RBUTTONDOWN:
		case WM_MBUTTONDOWN:
		case WM_MOUSEWHEEL:
		case WM_MOUSEHWHEEL:
			PostThreadMessageW(watch.thread, WM_SELECTION_PRESSED, 0, at);
			break;
		case WM_LBUTTONUP: {
			int dragged = abs(m->pt.x - watch.down.x) >= MIN_DRAG || abs(m->pt.y - watch.down.y) >= MIN_DRAG;
			watch.clicks = !dragged && followsClick(m->pt, m->time) ? watch.clicks + 1 : 1;
			watch.lastUp = m->pt;
			watch.lastUpTime = m->time;
			if (dragged || watch.clicks >= 2) PostThreadMessageW(watch.thread, WM_SELECTION_RELEASED, 0, at);
			break;
		}
		}
	}
	return CallNextHookEx(NULL, code, wp, lp);
}

static int selectedIn(IUIAutomationElement *e, BSTR *text) {
	IUIAutomationTextPattern *tp = NULL;
	if (FAILED(IUIAutomationElement_GetCurrentPatternAs(e, UIA_TextPatternId, &IID_IUIAutomationTextPattern, (void **)&tp)) || !tp) return 0;
	IUIAutomationTextRangeArray *ranges = NULL;
	int found = 0;
	if (SUCCEEDED(IUIAutomationTextPattern_GetSelection(tp, &ranges)) && ranges) {
		int n = 0;
		IUIAutomationTextRangeArray_get_Length(ranges, &n);
		IUIAutomationTextRange *r = NULL;
		if (n > 0 && SUCCEEDED(IUIAutomationTextRangeArray_GetElement(ranges, 0, &r)) && r) {
			if (SUCCEEDED(IUIAutomationTextRange_GetText(r, -1, text)) && *text && SysStringLen(*text) > 0) found = 1;
			else if (*text) {
				SysFreeString(*text);
				*text = NULL;
			}
			IUIAutomationTextRange_Release(r);
		}
		IUIAutomationTextRangeArray_Release(ranges);
	}
	IUIAutomationTextPattern_Release(tp);
	return found;
}

static BSTR readSelection(IUIAutomation *uia) {
	IUIAutomationElement *focused = NULL;
	if (FAILED(IUIAutomation_GetFocusedElement(uia, &focused)) || !focused) return NULL;
	BOOL password = FALSE;
	IUIAutomationElement_get_CurrentIsPassword(focused, &password);
	BSTR text = NULL;
	if (!password) {
		IUIAutomationTreeWalker *walk = NULL;
		IUIAutomation_get_ControlViewWalker(uia, &walk);
		IUIAutomationElement *e = focused;
		IUIAutomationElement_AddRef(e);
		for (int depth = 0; depth < 6 && e && walk; depth++) {
			if (selectedIn(e, &text)) break;
			IUIAutomationElement *parent = NULL;
			IUIAutomationTreeWalker_GetParentElement(walk, e, &parent);
			IUIAutomationElement_Release(e);
			e = parent;
		}
		if (e) IUIAutomationElement_Release(e);
		if (walk) IUIAutomationTreeWalker_Release(walk);
	}
	IUIAutomationElement_Release(focused);
	return text;
}

static DWORD WINAPI hookThread(LPVOID ready) {
	SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
	watch.hook = SetWindowsHookExW(WH_MOUSE_LL, onMouse, GetModuleHandleW(NULL), 0);
	watch.hooked = watch.hook ? S_OK : HRESULT_FROM_WIN32(GetLastError());
	SetEvent((HANDLE)ready);
	if (!watch.hook) return 0;
	MSG msg;
	while (GetMessageW(&msg, NULL, 0, 0) > 0) DispatchMessageW(&msg);
	UnhookWindowsHookEx(watch.hook);
	return 0;
}

static int same(BSTR a, BSTR b) {
	return a && b && SysStringLen(a) == SysStringLen(b) && wmemcmp(a, b, SysStringLen(a)) == 0;
}

long tc_selection_start(void) {
	SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
	HRESULT hr = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
	if (FAILED(hr)) return hr;
	hr = CoCreateInstance(&CLSID_CUIAutomation, NULL, CLSCTX_INPROC_SERVER, &IID_IUIAutomation, (void **)&watch.uia);
	if (FAILED(hr)) return hr;
	MSG msg;
	PeekMessageW(&msg, NULL, WM_USER, WM_USER, PM_NOREMOVE);
	watch.thread = GetCurrentThreadId();
	HANDLE ready = CreateEventW(NULL, TRUE, FALSE, NULL);
	HANDLE thread = ready ? CreateThread(NULL, 0, hookThread, ready, 0, NULL) : NULL;
	if (!thread) {
		hr = HRESULT_FROM_WIN32(GetLastError());
		if (ready) CloseHandle(ready);
		IUIAutomation_Release(watch.uia);
		watch.uia = NULL;
		return hr;
	}
	WaitForSingleObject(ready, INFINITE);
	CloseHandle(ready);
	CloseHandle(thread);
	if (FAILED(watch.hooked)) {
		IUIAutomation_Release(watch.uia);
		watch.uia = NULL;
		return watch.hooked;
	}
	return S_OK;
}

int tc_selection_next(wchar_t **text, int *n, int *x, int *y) {
	MSG msg;
	if (watch.readBefore) {
		watch.readBefore = 0;
		SysFreeString(watch.before);
		watch.before = readSelection(watch.uia);
	}
	while (GetMessageW(&msg, NULL, 0, 0) > 0) {
		switch (msg.message) {
		case WM_SELECTION_PRESSED:
			if (watch.timer) KillTimer(NULL, watch.timer);
			watch.timer = 0;
			watch.readBefore = msg.wParam == 1;
			*x = (short)LOWORD(msg.lParam);
			*y = (short)HIWORD(msg.lParam);
			return TC_SELECTION_DISMISSED;
		case WM_SELECTION_RELEASED:
			if (watch.timer) KillTimer(NULL, watch.timer);
			watch.at = msg.lParam;
			watch.retried = 0;
			watch.timer = SetTimer(NULL, 0, READ_DELAY_MS, NULL);
			continue;
		case WM_TIMER:
			if (msg.wParam != watch.timer) break;
			KillTimer(NULL, watch.timer);
			watch.timer = 0;
			BSTR read = readSelection(watch.uia);
			if (same(read, watch.before)) {
				SysFreeString(read);
				continue;
			}
			if (read) {
				*text = read;
				*n = (int)SysStringLen(read);
				*x = (short)LOWORD(watch.at);
				*y = (short)HIWORD(watch.at);
				return TC_SELECTION_FOUND;
			}
			if (!watch.retried) {
				watch.retried = 1;
				watch.timer = SetTimer(NULL, 0, RETRY_DELAY_MS, NULL);
			}
			continue;
		}
		DispatchMessageW(&msg);
	}
	SysFreeString(watch.before);
	IUIAutomation_Release(watch.uia);
	return TC_SELECTION_ENDED;
}

void tc_selection_free(wchar_t *text) { SysFreeString(text); }
