#include "desktop.h"
#include "resources.h"
#include <wx/fileconf.h>
#include <wx/filename.h>
#include <wx/mstream.h>
#include <wx/spinctrl.h>
#include <wx/stdpaths.h>
#include <wx/taskbar.h>
#include <algorithm>
#include <memory>

namespace {
enum { CaptureId = wxID_HIGHEST+1, HistoryId, SettingsId, ExitId };

class Tray : public wxTaskBarIcon {
public:
    bool recording = false;
    wxMenu *CreatePopupMenu() override {
        auto menu = new wxMenu;
        menu->Append(CaptureId,recording ? "Stop recording" : "Capture");
        menu->Append(HistoryId,"Capture history...");
        menu->Append(SettingsId,"Settings...");
        menu->AppendSeparator();
        menu->Append(ExitId,"Quit Catpture");
        return menu;
    }
};

class Settings final : public wxFrame {
    wxFileConfig config{"Catpture","",dataDir()+"settings.ini","",wxCONFIG_USE_LOCAL_FILE};
    Preferences prefs;
    Tray *tray = nullptr;
    wxTimer delay{this}, cleanup{this};
    bool busy = false, trayAvailable = false, shortcutActive = false, restore = false, quitting = false;
    wxStaticText *status = nullptr;
    wxButton *capture = nullptr;

    void persist() {
        config.Write("folder",prefs.folder);
        config.Write("retention",prefs.retention);
        config.Write("shortcut",int(prefs.key));
        config.Write("limit",prefs.limit);
        config.Write("pointer",prefs.cursor);
        config.Flush();
    }
    void hint(bool active) {
        if (usesPortal()) status->SetLabel("Wayland uses the system picker.\nBind catpture --capture in desktop settings.");
        else if (!active) status->SetLabel("Shortcut unavailable. Try a different letter.");
        else status->SetLabel(wxString::Format("Press Ctrl+Shift+%c anywhere to capture.",prefs.key));
        Layout();
    }
    void quit() {
        if (busy) { stopRecording(); return; }
        quitting = true;
        unbindShortcut(this);
        if (tray) { tray->RemoveIcon(); tray->Destroy(); tray = nullptr; }
        Destroy();
    }
    void history() {
        if (busy) return;
        busy = true;
        showHistory(IsShown() ? this : nullptr,prefs);
        busy = false;
    }
    void finish(bool saved) {
        busy = false;
        if (tray) tray->recording = false;
        capture->SetLabel("Capture");
        if ((!trayAvailable && !shortcutActive) || (restore && !saved)) show();
    }
    void take() {
        freeze([this](Desktop desktop,wxString error) {
            if (!desktop.image.IsOk()) {
                finish(false);
                if (!error.empty()) wxMessageBox(error,"Catpture",wxOK|wxICON_ERROR);
                return;
            }
            openEditor(std::move(desktop),prefs,[this](bool saved) { finish(saved); },
                [this](wxRect r) {
                    if (tray) tray->recording = true;
                    capture->SetLabel("Stop recording");
                    startRecording(r,prefs,[this]() { finish(true); });
                });
        });
    }

#ifdef __WXMSW__
    WXLRESULT MSWWindowProc(WXUINT msg, WXWPARAM w, WXLPARAM l) override {
        if (msg == WM_APP + 73) {
            CallAfter([this,w] { if (w) trigger(); else show(); });
            return 0;
        }
        return wxFrame::MSWWindowProc(msg,w,l);
    }
#endif
public:
    void show() {
        if (busy || quitting) return;
        Show(); Iconize(false); Raise(); SetFocus();
    }
    void trigger() {
        if (quitting) return;
        if (busy) { stopRecording(); return; }
        restore = IsShown();
        busy = true;
        Hide();
        // Let the compositor dismiss our window or the tray menu. Hotkeys
        // from the background bypass this delay entirely.
        if (restore) delay.StartOnce(120);
        else take();
    }
    Settings(bool background,bool takeNow) : wxFrame(nullptr,wxID_ANY,"Catpture Settings",
        wxDefaultPosition,wxDefaultSize,wxDEFAULT_FRAME_STYLE & ~(wxRESIZE_BORDER|wxMAXIMIZE_BOX)) {
        auto pictures = wxStandardPaths::Get().GetUserDir(wxStandardPaths::Dir_Pictures);
        if (pictures.empty()) pictures = wxGetHomeDir();
        prefs.folder = config.Read("folder",pictures + wxFileName::GetPathSeparator() + "Catpture");
        prefs.retention = std::clamp(int(config.ReadLong("retention",0)),0,2);
        prefs.key = char(std::clamp(config.ReadLong("shortcut",'A'),long('A'),long('Z')));
        prefs.limit = std::clamp(int(config.ReadLong("limit",5)),1,120);
        prefs.cursor = config.ReadBool("pointer",true);
        wxMemoryInputStream stream(iconPNG,sizeof iconPNG);
        wxImage logo(stream,wxBITMAP_TYPE_PNG);
        wxIcon icon;
        icon.CopyFromBitmap(wxBitmap(logo));
        SetIcon(icon);

        auto *panel = new wxPanel(this);
        auto *layout = new wxBoxSizer(wxVERTICAL);
        auto *head = new wxBoxSizer(wxHORIZONTAL);
        head->Add(new wxStaticBitmap(panel,wxID_ANY,wxBitmap(logo.Scale(52,52,wxIMAGE_QUALITY_HIGH))),
                  0,wxALIGN_CENTER_VERTICAL|wxRIGHT,14);
        auto *name = new wxStaticText(panel,wxID_ANY,"Catpture");
        name->SetFont(wxFontInfo(20).Bold());
        head->Add(name,0,wxALIGN_CENTER_VERTICAL);
        head->AddStretchSpacer();
        capture = new wxButton(panel,wxID_ANY,"Capture",wxDefaultPosition,wxSize(108,40));
        capture->SetDefault();
        head->Add(capture,0,wxALIGN_CENTER_VERTICAL);
        layout->Add(head,0,wxEXPAND|wxBOTTOM,16);

        auto *grid = new wxFlexGridSizer(2,14,24);
        grid->AddGrowableCol(1);
        auto label = [&](wxString s) { grid->Add(new wxStaticText(panel,wxID_ANY,s),0,wxALIGN_CENTER_VERTICAL); };
        label("Global shortcut");
        auto *keys = new wxChoice(panel,wxID_ANY);
        for (char c = 'A'; c <= 'Z'; ++c) keys->Append(wxString::Format("Ctrl+Shift+%c",c));
        keys->SetSelection(prefs.key-'A');
        keys->Enable(!usesPortal());
        grid->Add(keys,0,wxEXPAND);
        label("Save to");
        auto *path = new wxButton(panel,wxID_ANY,wxFileName(prefs.folder).GetFullName()+"...");
        path->SetToolTip(prefs.folder);
        grid->Add(path,0,wxEXPAND);
        label("Keep history");
        auto *retention = new wxChoice(panel,wxID_ANY);
        for (auto v : {"24 hours","Forever","Off"}) retention->Append(v);
        retention->SetSelection(prefs.retention);
        grid->Add(retention,0,wxEXPAND);
        label("Recording limit (min)");
        auto *duration = new wxSpinCtrl(panel,wxID_ANY,"",wxDefaultPosition,wxDefaultSize,wxSP_ARROW_KEYS,1,120,prefs.limit);
        grid->Add(duration,0,wxEXPAND);
        layout->Add(grid,0,wxEXPAND|wxBOTTOM,14);
        auto *pointer = new wxCheckBox(panel,wxID_ANY,"Show pointer in recordings");
        pointer->SetValue(prefs.cursor);
        layout->Add(pointer,0,wxBOTTOM,12);
        duration->Enable(!usesPortal()); pointer->Enable(!usesPortal());
        auto *login = new wxCheckBox(panel,wxID_ANY,"Launch on startup");
        login->SetValue(startupEnabled());
        layout->Add(login,0,wxBOTTOM,16);
        status = new wxStaticText(panel,wxID_ANY," ",wxDefaultPosition,wxSize(414,42),wxST_NO_AUTORESIZE);
        layout->Add(status,0,wxEXPAND|wxBOTTOM,6);
        auto *footer = new wxBoxSizer(wxHORIZONTAL);
        auto *recent = new wxButton(panel,wxID_ANY,"Capture history...");
        footer->Add(recent);
        footer->AddStretchSpacer();
        footer->Add(new wxStaticText(panel,wxID_ANY,"v" CATPTURE_VERSION),0,wxALIGN_CENTER_VERTICAL|wxRIGHT,14);
        auto *exit = new wxButton(panel,wxID_ANY,"Quit");
        footer->Add(exit);
        layout->Add(footer,0,wxEXPAND);
        auto *frame = new wxBoxSizer(wxVERTICAL);
        frame->Add(layout,1,wxALL|wxEXPAND,22);
        panel->SetSizer(frame);
        auto *root = new wxBoxSizer(wxVERTICAL);
        root->Add(panel,1,wxEXPAND);
        SetSizerAndFit(root);
        Centre();

        keys->Bind(wxEVT_CHOICE,[=](wxCommandEvent&) {
            char next = char('A'+keys->GetSelection());
            if (!bindShortcut(this,next,[this] { trigger(); })) {
                keys->SetSelection(prefs.key-'A');
                shortcutActive = bindShortcut(this,prefs.key,[this] { trigger(); });
                hint(false); return;
            }
            shortcutActive = true;
            prefs.key = next; persist(); hint(true);
        });
        login->Bind(wxEVT_CHECKBOX,[=](wxCommandEvent&) {
            if (!setStartup(login->GetValue())) wxMessageBox("Could not change launch on startup.","Catpture",wxOK|wxICON_ERROR,this);
            login->SetValue(startupEnabled());
        });
        path->Bind(wxEVT_BUTTON,[=](wxCommandEvent&) {
            wxDirDialog choose(this,"Save captures to",prefs.folder);
            if (choose.ShowModal() == wxID_OK) {
                prefs.folder = choose.GetPath();
                path->SetToolTip(prefs.folder);
                path->SetLabel(wxFileName(prefs.folder).GetFullName()+"...");
                persist();
            }
        });
        retention->Bind(wxEVT_CHOICE,[=](wxCommandEvent&) {
            if (retention->GetSelection() == 2 && wxMessageBox(
                "Turn off history and remove its local copies? Your saved files will stay in place.",
                "Catpture",wxYES_NO|wxNO_DEFAULT|wxICON_QUESTION,this) != wxYES) {
                retention->SetSelection(prefs.retention); return;
            }
            prefs.retention = retention->GetSelection();
            persist(); expireHistory(prefs.retention,prefs.retention == 2);
        });
        duration->Bind(wxEVT_SPINCTRL,[=](wxSpinEvent&) { prefs.limit = duration->GetValue(); persist(); });
        duration->Bind(wxEVT_TEXT,[=](wxCommandEvent&) { prefs.limit = std::clamp(duration->GetValue(),1,120); persist(); });
        pointer->Bind(wxEVT_CHECKBOX,[=](wxCommandEvent&) { prefs.cursor = pointer->GetValue(); persist(); });
        capture->Bind(wxEVT_BUTTON,[this](wxCommandEvent&) { trigger(); });
        recent->Bind(wxEVT_BUTTON,[this](wxCommandEvent&) { history(); });
        exit->Bind(wxEVT_BUTTON,[this](wxCommandEvent&) { quit(); });
        Bind(wxEVT_CLOSE_WINDOW,[this](wxCloseEvent&) {
            if (trayAvailable || shortcutActive) Hide();
            else quit();
        });
        Bind(wxEVT_TIMER,[this](wxTimerEvent&) { take(); },delay.GetId());
        Bind(wxEVT_TIMER,[this](wxTimerEvent&) { expireHistory(prefs.retention); },cleanup.GetId());
        cleanup.Start(60000);
        expireHistory(prefs.retention);
        if (wxTaskBarIcon::IsAvailable()) {
            tray = new Tray;
            trayAvailable = tray->SetIcon(wxBitmap(logo.Scale(32,32,wxIMAGE_QUALITY_HIGH)),"Catpture");
            tray->Bind(wxEVT_TASKBAR_LEFT_UP,[this](wxTaskBarIconEvent&) { show(); });
            tray->Bind(wxEVT_MENU,[this](wxCommandEvent&) { trigger(); },CaptureId);
            tray->Bind(wxEVT_MENU,[this](wxCommandEvent&) { history(); },HistoryId);
            tray->Bind(wxEVT_MENU,[this](wxCommandEvent&) { show(); },SettingsId);
            tray->Bind(wxEVT_MENU,[this](wxCommandEvent&) { quit(); },ExitId);
        }
        shortcutActive = bindShortcut(this,prefs.key,[this] { trigger(); });
        hint(shortcutActive);
        if (takeNow) CallAfter([this] { trigger(); });
        else if (!background || (!trayAvailable && !shortcutActive)) show();
    }
};
}

class Catpture final : public wxApp {
    Settings *settings = nullptr;
    bool test = false;
public:
    bool OnInit() override {
        SetAppName("Catpture");
        wxInitAllImageHandlers();
        const wxString arg = argc > 1 ? wxString(argv[1]) : wxString();
        test = arg == "--self-test";
        if (test) return true;
        bool take = arg == "--capture";
        if (!activateInstance(take,[this](bool capture) {
            if (settings) { if (capture) settings->trigger(); else settings->show(); }
        })) return false;
        settings = new Settings(arg == "--background",take);
        SetTopWindow(settings);
        return true;
    }
    int OnRun() override {
        if (test) return editorTest() ? 0 : 1;
        return wxApp::OnRun();
    }
    int OnExit() override {
        if (settings) releaseInstance();
        return wxApp::OnExit();
    }
};
wxIMPLEMENT_APP(Catpture);
