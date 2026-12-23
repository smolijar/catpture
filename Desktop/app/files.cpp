#include "desktop.h"
#include <wx/clipbrd.h>
#include <wx/dir.h>
#include <wx/filename.h>
#include <wx/regex.h>
#include <wx/stdpaths.h>

wxString dataDir() {
    auto root = wxStandardPaths::Get().GetUserLocalDataDir();
    if (!wxDirExists(root)) wxFileName::Mkdir(root,0700,wxPATH_MKDIR_FULL);
    return root + wxFileName::GetPathSeparator();
}

wxString historyDir() {
    auto dir = dataDir() + "History";
    if (!wxDirExists(dir)) wxFileName::Mkdir(dir,0700,wxPATH_MKDIR_FULL);
    return dir + wxFileName::GetPathSeparator();
}

wxString captureName(const wxString& ext) {
    return wxDateTime::UNow().Format("Catpture-%Y-%m-%d-%H%M%S-%l.") + ext;
}

static wxArrayString list() {
    wxArrayString items;
    wxDir dir(historyDir());
    if (!dir.IsOpened()) return items;
    wxRegEx managed("^Catpture-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}-[0-9]{3}[.](png|gif|mp4)$");
    wxString name;
    for (bool ok = dir.GetFirst(&name,"Catpture-*",wxDIR_FILES); ok; ok = dir.GetNext(&name))
        if (managed.Matches(name)) items.Add(name);
    items.Sort(true);
    return items;
}

void expireHistory(int retention, bool clear) {
    if (!clear && retention != 0) return;
    auto cutoff = wxDateTime::Now() - wxTimeSpan::Hours(24);
    for (const auto& name : list()) {
        auto path = historyDir()+name;
        auto created = wxFileName(path).GetModificationTime();
        if (clear || (created.IsValid() && created <= cutoff)) wxRemoveFile(path);
    }
}

void remember(const wxString& source, int retention) {
    if (retention == 2) return;
    auto path = historyDir()+captureName(wxFileName(source).GetExt().Lower());
    if (wxCopyFile(source,path,false)) wxFileName(path).Touch();
}

static bool clipboard(wxDataObject *data) {
    if (!wxTheClipboard->Open()) { delete data; return false; }
    bool ok = wxTheClipboard->SetData(data);
    wxTheClipboard->Close();
    return ok;
}

bool copyImage(const wxBitmap& bitmap) {
    return bitmap.IsOk() && clipboard(new wxBitmapDataObject(bitmap));
}

bool copyFile(const wxString& path) {
    auto files = new wxFileDataObject;
    files->AddFile(path);
    return clipboard(files);
}

bool saveImage(wxWindow *parent, const wxBitmap& bitmap, const Preferences& prefs) {
    if (!wxDirExists(prefs.folder)) wxFileName::Mkdir(prefs.folder,0700,wxPATH_MKDIR_FULL);
    wxFileDialog save(parent,"Save screenshot",prefs.folder,captureName("png"),"PNG image|*.png",
                      wxFD_SAVE|wxFD_OVERWRITE_PROMPT);
    if (save.ShowModal() != wxID_OK) return false;
    auto path = save.GetPath();
    if (!bitmap.SaveFile(path,wxBITMAP_TYPE_PNG)) return false;
    if (prefs.retention != 2) bitmap.SaveFile(historyDir()+captureName("png"),wxBITMAP_TYPE_PNG);
    return true;
}

void showHistory(wxWindow *parent, const Preferences& prefs) {
    expireHistory(prefs.retention);
    wxDialog dialog(parent,wxID_ANY,"Capture history");
    auto *column = new wxBoxSizer(wxVERTICAL);
    auto *row = new wxBoxSizer(wxHORIZONTAL);
    auto *items = new wxListBox(&dialog,wxID_ANY,wxDefaultPosition,wxSize(290,270),list());
    auto *preview = new wxStaticBitmap(&dialog,wxID_ANY,wxNullBitmap,wxDefaultPosition,wxSize(350,270));
    row->Add(items,1,wxEXPAND|wxRIGHT,14);
    row->Add(preview,0,wxALIGN_CENTER_VERTICAL);
    column->Add(row,1,wxEXPAND|wxALL,16);
    auto *actions = new wxBoxSizer(wxHORIZONTAL);
    auto button = [&](wxString label) {
        auto *b = new wxButton(&dialog,wxID_ANY,label);
        actions->Add(b,0,wxLEFT,8);
        return b;
    };
    auto *erase = button("Delete");
    actions->AddStretchSpacer();
    auto *open = button("Open");
    auto *save = button("Save as...");
    auto *copy = button("Copy");
    auto *close = button("Close");
    dialog.SetEscapeId(close->GetId());
    column->Add(actions,0,wxEXPAND|wxBOTTOM|wxLEFT|wxRIGHT,16);
    dialog.SetSizerAndFit(column);
    auto path = [&]() { return historyDir() + items->GetStringSelection(); };
    auto update = [&]() {
        bool any = items->GetSelection() != wxNOT_FOUND;
        for (auto *b : {erase,open,save,copy}) b->Enable(any);
        wxBitmap image;
        if (any && !path().EndsWith(".mp4")) {
            wxImage source(path());
            if (source.IsOk()) {
                double scale = std::min({1.,340./source.GetWidth(),260./source.GetHeight()});
                image = wxBitmap(source.Scale(std::max(1,int(source.GetWidth()*scale)),
                                              std::max(1,int(source.GetHeight()*scale))));
            }
        }
        preview->SetBitmap(image);
        dialog.Layout();
    };
    items->Bind(wxEVT_LISTBOX,[&](wxCommandEvent&) { update(); });
    erase->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) {
        if (wxRemoveFile(path())) items->Delete(items->GetSelection());
        if (items->GetCount()) items->SetSelection(0);
        update();
    });
    open->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) { wxLaunchDefaultApplication(path()); });
    save->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) {
        wxFileDialog picker(&dialog,"Save capture",prefs.folder,items->GetStringSelection(),
                            wxFileSelectorDefaultWildcardStr,wxFD_SAVE|wxFD_OVERWRITE_PROMPT);
        if (picker.ShowModal() == wxID_OK && picker.GetPath() != path()) wxCopyFile(path(),picker.GetPath(),true);
    });
    copy->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) {
        bool copied = path().EndsWith(".png") ? copyImage(wxBitmap(path(),wxBITMAP_TYPE_PNG)) : copyFile(path());
        if (copied) dialog.EndModal(wxID_OK);
    });
    close->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) { dialog.EndModal(wxID_CANCEL); });
    if (items->GetCount()) items->SetSelection(0);
    else column->Prepend(new wxStaticText(&dialog,wxID_ANY,"No saved captures yet."),0,wxTOP|wxLEFT,16);
    update();
    dialog.ShowModal();
}
