#include "desktop.h"
#include <wx/display.h>
#include <wx/file.h>
#include <wx/filename.h>
#include <wx/stdpaths.h>
#include <memory>
#ifdef __WXMSW__
#include <wx/msw/registry.h>
#include <windows.h>
#else
#include <gtk/gtk.h>
#include <gdk/gdkx.h>
#include <libportal/portal.h>
#include <X11/Xatom.h>
#include <X11/keysym.h>
#endif

namespace {
std::function<void()> shortcut;
constexpr int hotkey = 201;
#ifdef __WXMSW__
constexpr auto loginKey = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
HANDLE instance;
BOOL CALLBACK collect(HWND handle, LPARAM param) {
    auto& desktop = *reinterpret_cast<Desktop*>(param);
    RECT r;
    if (IsWindowVisible(handle) && !IsIconic(handle) && handle != GetShellWindow() &&
        !(GetWindowLongPtr(handle, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) && GetWindowRect(handle, &r)) {
        wxRect rect(r.left, r.top, r.right - r.left, r.bottom - r.top);
        rect.Offset(-desktop.origin);
        if (!rect.IsEmpty()) desktop.windows.push_back(rect);
    }
    return TRUE;
}
#else
GApplication *instance;
Display *display;
unsigned keycode;
constexpr unsigned mask = ControlMask | ShiftMask;
constexpr unsigned locks[] = {0, LockMask, Mod2Mask, LockMask | Mod2Mask};
GdkFilterReturn filter(GdkXEvent *raw, GdkEvent *, gpointer) {
    auto event = static_cast<XEvent*>(raw);
    if (event->type == KeyPress && event->xkey.keycode == keycode &&
        (event->xkey.state & ~(LockMask | Mod2Mask)) == mask) {
        if (shortcut) wxTheApp->CallAfter(shortcut);
        return GDK_FILTER_REMOVE;
    }
    return GDK_FILTER_CONTINUE;
}

void collect(Desktop& desktop) {
    auto *gdk = gdk_display_get_default();
    if (!GDK_IS_X11_DISPLAY(gdk)) return;
    auto d = GDK_DISPLAY_XDISPLAY(gdk);
    const Window root = DefaultRootWindow(d);
    Atom atom = XInternAtom(d, "_NET_CLIENT_LIST_STACKING", True);
    if (!atom) return;
    Atom type;
    int bits = 0;
    unsigned long count = 0, later = 0;
    unsigned char *data = nullptr;
    gdk_x11_display_error_trap_push(gdk);
    if (XGetWindowProperty(d, root, atom, 0, 4096, False, XA_WINDOW, &type, &bits,
                           &count, &later, &data) == Success && type == XA_WINDOW && bits == 32) {
        for (auto i = count; i > 0; --i) {
            XWindowAttributes attr;
            Window child, window = reinterpret_cast<Window*>(data)[i-1];
            int x, y;
            if (XGetWindowAttributes(d, window, &attr) && attr.map_state == IsViewable &&
                XTranslateCoordinates(d, window, root, 0, 0, &x, &y, &child)) {
                wxRect r(x, y, attr.width, attr.height);
                r.Offset(-desktop.origin);
                desktop.windows.push_back(r);
            }
        }
    }
    if (data) XFree(data);
    gdk_x11_display_error_trap_pop_ignored(gdk);
}

wxString loginFile() {
    return wxString::FromUTF8(g_get_user_config_dir()) + "/autostart/catpture.desktop";
}

// The portal owns its returned URI. Never remove the user's file or fall
// back to reading the incomplete XWayland root window.
void portalDone(GObject *portal, GAsyncResult *response, gpointer context) {
    std::unique_ptr<Snapshot> done(static_cast<Snapshot*>(context));
    GError *error = nullptr;
    char *uri = xdp_portal_take_screenshot_finish(XDP_PORTAL(portal), response, &error);
    Desktop shot;
    wxString message;
    if (uri) {
        char *path = g_filename_from_uri(uri, nullptr, &error);
        if (path) {
            shot.portal = true;
            shot.image.LoadFile(wxString::FromUTF8(path), wxBITMAP_TYPE_PNG);
            if (shot.image.IsOk()) shot.displays.emplace_back(shot.image.GetSize());
            else message = "Could not read the portal screenshot.";
            g_free(path);
        }
        g_free(uri);
    }
    if (error) {
        if (!g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED))
            message = wxString::FromUTF8(error->message);
        g_error_free(error);
    }
    (*done)(std::move(shot), message);
}
#endif
}

bool usesPortal() {
#ifdef __WXMSW__
    return false;
#else
    wxString session, wayland;
    wxGetEnv("XDG_SESSION_TYPE", &session);
    wxGetEnv("WAYLAND_DISPLAY", &wayland);
    return session == "wayland" || !wayland.empty() ||
           !GDK_IS_X11_DISPLAY(gdk_display_get_default());
#endif
}

void freeze(Snapshot callback) {
#ifndef __WXMSW__
    if (usesPortal()) {
        auto *portal = xdp_portal_new();
        xdp_portal_take_screenshot(portal, nullptr, XDP_SCREENSHOT_FLAG_INTERACTIVE,
                                   nullptr, portalDone, new Snapshot(std::move(callback)));
        g_object_unref(portal);
        return;
    }
#endif
    Desktop shot;
    wxRect bounds;
    for (unsigned i = 0; i < wxDisplay::GetCount(); ++i) {
        auto r = wxDisplay(i).GetGeometry();
        shot.displays.push_back(r);
        bounds.Union(r);
    }
    if (bounds.IsEmpty()) { callback({}, "No display is available."); return; }
    shot.origin = bounds.GetPosition();
    for (auto& r : shot.displays) r.Offset(-shot.origin);
    shot.image.Create(bounds.GetWidth(), bounds.GetHeight(), 24);
    if (!shot.image.IsOk()) { callback({}, "Could not allocate the desktop image."); return; }
    {
        wxScreenDC screen;
        wxMemoryDC memory(shot.image);
        if (!memory.Blit({0, 0}, bounds.GetSize(), &screen, shot.origin)) {
            callback({}, "Could not read the desktop.");
            return;
        }
    }
#ifdef __WXMSW__
    EnumWindows(collect, reinterpret_cast<LPARAM>(&shot));
#else
    collect(shot);
#endif
    callback(std::move(shot), {});
}

void unbindShortcut(wxFrame *owner) {
    if (!shortcut) return;
    shortcut = {};
#ifdef __WXMSW__
    owner->UnregisterHotKey(hotkey);
#else
    (void)owner;
    gdk_window_remove_filter(nullptr, filter, nullptr);
    for (auto extra : locks) XUngrabKey(display, keycode, mask | extra, DefaultRootWindow(display));
    XFlush(display);
#endif
}

bool bindShortcut(wxFrame *owner, char key, std::function<void()> trigger) {
    unbindShortcut(owner);
#ifdef __WXMSW__
    if (!owner->RegisterHotKey(hotkey, wxMOD_CONTROL | wxMOD_SHIFT, key)) return false;
    static bool bound = false;
    if (!bound) owner->Bind(wxEVT_HOTKEY, [](wxKeyEvent&) { if (shortcut) shortcut(); }, hotkey);
    bound = true;
#else
    if (usesPortal()) return false;
    auto *gdk = gdk_display_get_default();
    display = GDK_DISPLAY_XDISPLAY(gdk);
    keycode = XKeysymToKeycode(display, XK_A + key - 'A');
    if (!keycode) return false;
    gdk_x11_display_error_trap_push(gdk);
    for (auto extra : locks) XGrabKey(display, keycode, mask | extra, DefaultRootWindow(display),
                                      False, GrabModeAsync, GrabModeAsync);
    if (gdk_x11_display_error_trap_pop(gdk)) {
        for (auto extra : locks) XUngrabKey(display, keycode, mask | extra, DefaultRootWindow(display));
        return false;
    }
    gdk_window_add_filter(nullptr, filter, nullptr);
#endif
    shortcut = std::move(trigger);
    return true;
}

bool startupEnabled() {
#ifdef __WXMSW__
    wxRegKey key(wxRegKey::HKCU, loginKey);
    wxString value;
    return key.Exists() && key.HasValue("Catpture") && key.QueryValue("Catpture", value) &&
           value.Contains(wxStandardPaths::Get().GetExecutablePath());
#else
    return wxFileExists(loginFile());
#endif
}

bool setStartup(bool enabled) {
#ifdef __WXMSW__
    wxRegKey key(wxRegKey::HKCU, loginKey);
    if (!enabled) return !startupEnabled() || key.DeleteValue("Catpture");
    return key.Create() && key.SetValue("Catpture", "\"" + wxStandardPaths::Get().GetExecutablePath() + "\" --background");
#else
    const auto path = loginFile();
    if (!enabled) return !wxFileExists(path) || wxRemoveFile(path);
    wxString binary;
    wxGetEnv("APPIMAGE", &binary);
    if (binary.empty()) binary = wxStandardPaths::Get().GetExecutablePath();
    if (binary.Contains("\n") || binary.Contains("\r")) return false;
    binary.Replace("\\", "\\\\\\\\");
    binary.Replace("\"", "\\\\\""); binary.Replace("%", "%%");
    binary.Replace("$", "\\\\$"); binary.Replace("`", "\\\\`");
    wxFileName::Mkdir(wxFileName(path).GetPath(), 0700, wxPATH_MKDIR_FULL);
    wxTempFile file(path);
    return file.IsOpened() && file.Write("[Desktop Entry]\nType=Application\nName=Catpture\nExec=\"" +
                                          binary + "\" --background\n") && file.Commit();
#endif
}

// Forward launches to the process holding the shortcut and clipboard.
bool activateInstance(bool capture, std::function<void(bool)> request) {
#ifdef __WXMSW__
    (void)request;
    instance = CreateMutexW(nullptr, FALSE, L"Local\\Catpture.Desktop");
    if (instance && GetLastError() == ERROR_ALREADY_EXISTS) {
        auto hwnd = FindWindowW(nullptr, L"Catpture Settings");
        if (hwnd) {
            DWORD process = 0;
            GetWindowThreadProcessId(hwnd, &process);
            if (process) AllowSetForegroundWindow(process);
            PostMessageW(hwnd, WM_APP + 73, capture, 0);
        }
        CloseHandle(instance);
        return false;
    }
#else
    instance = g_application_new("app.catpture.Desktop", G_APPLICATION_DEFAULT_FLAGS);
    static std::function<void(bool)> action;
    action = std::move(request);
    g_signal_connect(instance, "activate", G_CALLBACK(+[](GApplication*, gpointer) { action(false); }), nullptr);
    auto *take = g_simple_action_new("capture", nullptr);
    g_signal_connect(take, "activate", G_CALLBACK(+[](GSimpleAction*, GVariant*, gpointer) { action(true); }), nullptr);
    g_action_map_add_action(G_ACTION_MAP(instance), G_ACTION(take));
    g_object_unref(take);
    if (g_application_register(instance, nullptr, nullptr) && g_application_get_is_remote(instance)) {
        if (capture) g_action_group_activate_action(G_ACTION_GROUP(instance), "capture", nullptr);
        else g_application_activate(instance);
        auto *bus = g_application_get_dbus_connection(instance);
        if (bus) g_dbus_connection_flush_sync(bus, nullptr, nullptr);
        g_object_unref(instance);
        return false;
    }
#endif
    return true;
}

void releaseInstance() {
#ifdef __WXMSW__
    if (instance) CloseHandle(instance);
#else
    if (instance) g_object_unref(instance);
#endif
}
