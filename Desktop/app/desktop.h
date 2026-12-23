#pragma once
#include <wx/wx.h>
#include <functional>
#include <vector>

// The bitmap, hit-testing and annotation coordinates are local to the frozen
// desktop. Its origin in virtual-screen coordinates can be negative.
struct Desktop {
    wxBitmap image;
    wxPoint origin;
    std::vector<wxRect> displays, windows;
    bool portal = false;
};

struct Preferences {
    wxString folder;
    int retention = 0; // 24 hours, forever, off
    int limit = 5;
    char key = 'A';
    bool cursor = true;
};

using Snapshot = std::function<void(Desktop, wxString)>;
using Completion = std::function<void(bool)>;
using Recording = std::function<void(wxRect)>;
bool usesPortal();
void freeze(Snapshot callback);
bool bindShortcut(wxFrame *owner, char key, std::function<void()> trigger);
void unbindShortcut(wxFrame *owner);
bool startupEnabled();
bool setStartup(bool enabled);
bool activateInstance(bool capture, std::function<void(bool)> request);
void releaseInstance();

wxString dataDir();
wxString captureName(const wxString& ext);
wxString historyDir();
void expireHistory(int retention, bool clear = false);
void remember(const wxString& source, int retention);
void showHistory(wxWindow *parent, const Preferences& prefs);
bool copyFile(const wxString& path);
bool copyImage(const wxBitmap& bitmap);
bool saveImage(wxWindow *parent, const wxBitmap& bitmap, const Preferences& prefs);
void openEditor(Desktop desktop, const Preferences& prefs, Completion finish, Recording record);
bool editorTest();
void startRecording(const wxRect& bounds, const Preferences& prefs, std::function<void()> finished);
bool stopRecording();
