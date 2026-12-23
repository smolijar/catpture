#include "desktop.h"
#include <wx/busyinfo.h>
#include <wx/display.h>
#include <wx/filename.h>
#include <wx/process.h>
#include <wx/stream.h>
#include <wx/tokenzr.h>
#include <memory>

namespace {
wxString ffmpeg() {
    wxString path;
    wxGetEnv("PATH",&path);
#ifdef __WXMSW__
    wxStringTokenizer paths(path,";");
    const auto name = "ffmpeg.exe";
#else
    wxStringTokenizer paths(path,":");
    const auto name = "ffmpeg";
#endif
    while (paths.HasMoreTokens()) {
        auto folder = paths.GetNextToken();
        if (folder.empty() || !wxFileName::DirName(folder).IsAbsolute()) continue;
        wxFileName file(folder,name);
        if (file.FileExists() && file.IsFileExecutable()) return file.GetFullPath();
    }
    return {};
}

// Pass arguments directly to the encoder. Paths may contain spaces or shell
// characters. With a process object only the stop command goes to its stdin.
long execute(std::vector<wxString> args, wxProcess *process = nullptr) {
    std::vector<const wchar_t*> argv;
    for (const auto& a : args) argv.push_back(a.wc_str());
    argv.push_back(nullptr);
    return wxExecute(argv.data(), (process ? wxEXEC_ASYNC : wxEXEC_SYNC) | wxEXEC_HIDE_CONSOLE,process);
}

wxString sizeLabel(const wxString& file) {
    return wxFileName::GetHumanReadableSize(wxFileName(file).GetSize());
}

void review(const wxString& encoder, const wxString& dir, const Preferences& prefs) {
    auto source = dir+"source.mp4";
    auto preview = dir+"frame.png";
    auto output = source;
    wxDialog dialog(nullptr,wxID_ANY,"Review recording");
    auto *main = new wxBoxSizer(wxVERTICAL);
    if (!execute({encoder,"-loglevel","error","-nostdin","-y","-i",source,"-frames:v","1","-vf",
                  "scale=480:250:force_original_aspect_ratio=decrease",preview})) {
        main->Add(new wxStaticBitmap(&dialog,wxID_ANY,wxBitmap(preview,wxBITMAP_TYPE_PNG)),0,wxALL|wxALIGN_CENTER,12);
    }
    auto *row = new wxBoxSizer(wxHORIZONTAL);
    auto choice = [&](std::initializer_list<const char*> names) {
        auto *control = new wxChoice(&dialog,wxID_ANY);
        for (auto v : names) control->Append(v);
        control->SetSelection(0);
        row->Add(control,0,wxRIGHT,12);
        return control;
    };
    auto *format = choice({"MP4","GIF"});
    auto *scale = choice({"100%","75%","50%","25%"});
    auto *quality = choice({"Original","High","Balanced","Small"});
    main->Add(row,0,wxALL,12);
    auto *info = new wxStaticText(&dialog,wxID_ANY,sizeLabel(source));
    main->Add(info,0,wxLEFT|wxBOTTOM,12);
    auto *actions = new wxBoxSizer(wxHORIZONTAL);
    auto button = [&](wxString s) {
        auto *b = new wxButton(&dialog,wxID_ANY,s);
        actions->Add(b,0,wxRIGHT,8);
        return b;
    };
    auto *discard = button("Discard");
    dialog.SetEscapeId(discard->GetId());
    auto *play = button("Play");
    auto *copy = button("Copy");
    auto *save = button("Save...");
    main->Add(actions,0,wxALL,12);
    dialog.SetSizerAndFit(main);
    auto update = [&]() {
        bool ready = !output.empty();
        info->SetLabel(ready ? sizeLabel(output) : "Prepare to see the file size.");
        play->Enable(ready); copy->Enable(ready);
        save->SetLabel(ready ? "Save..." : "Prepare");
        dialog.Layout();
    };
    for (auto *c : {format,scale,quality}) c->Bind(wxEVT_CHOICE,[&](wxCommandEvent&) {
        bool original = !format->GetSelection() && !scale->GetSelection() && !quality->GetSelection();
        if (!original && !quality->GetSelection()) quality->SetSelection(2);
        output = original ? source : wxString();
        update();
    });
    discard->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) { dialog.EndModal(wxID_CANCEL); });
    play->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) { wxLaunchDefaultApplication(output); });
    save->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) {
        bool gif = format->GetSelection() != 0;
        if (output.empty()) {
            int level = quality->GetSelection();
            int crf[] = {18,18,24,30}, fps[] = {15,15,10,5};
            int num = 4 - scale->GetSelection();
            auto filter = wxString::Format("scale=max(2\\,trunc(iw*%d/8)*2):-2",num);
            wxString dest = dir + (gif ? "export.gif" : "export.mp4");
            std::vector<wxString> args{encoder,"-loglevel","error","-nostdin","-y","-i",source};
            if (gif) args.insert(args.end(),{"-vf",wxString::Format("fps=%d,",fps[level])+filter,"-loop","0"});
            else args.insert(args.end(),{"-vf",filter,"-c:v","libx264","-preset","veryfast",
                                         "-crf",wxString::Format("%d",crf[level]),"-pix_fmt","yuv420p"});
            args.push_back(dest);
            wxBusyInfo working("Preparing recording...",&dialog);
            if (execute(args) != 0) { info->SetLabel("Export failed. Try another size."); return; }
            output = dest;
            update(); return;
        }
        if (!wxDirExists(prefs.folder)) wxFileName::Mkdir(prefs.folder,0700,wxPATH_MKDIR_FULL);
        wxFileDialog pick(&dialog,"Save recording",prefs.folder,captureName(gif?"gif":"mp4"),
                          gif?"GIF|*.gif":"MP4|*.mp4",wxFD_SAVE|wxFD_OVERWRITE_PROMPT);
        if (pick.ShowModal() == wxID_OK && wxCopyFile(output,pick.GetPath(),true)) {
            remember(output,prefs.retention);
            dialog.EndModal(wxID_OK);
        }
    });
    copy->Bind(wxEVT_BUTTON,[&](wxCommandEvent&) {
        // Keep a separate clipboard file when the review directory is removed.
        auto dest = dataDir() + "Clipboard." + wxFileName(output).GetExt();
        if (wxCopyFile(output,dest,true) && copyFile(dest)) {
            remember(output,prefs.retention);
            dialog.EndModal(wxID_OK);
        }
    });
    dialog.ShowModal();
}

class Session;
Session *session = nullptr;
class Session final : public wxProcess {
    wxString encoder, dir;
    Preferences prefs;
    std::function<void()> complete;
    wxFrame *panel = nullptr;
    wxTimer deadline;
    bool stopping = false;
public:
    Session(wxString program,Preferences p,std::function<void()> callback)
        : encoder(program),prefs(p),complete(std::move(callback)) {
        Redirect();
        deadline.Bind(wxEVT_TIMER,[this](wxTimerEvent&) { stop(); });
    }
    void begin(wxRect rect) {
        auto tmp = wxFileName::CreateTempFileName(dataDir()+"session-");
        if (tmp.empty() || !wxRemoveFile(tmp) || !wxMkdir(tmp,0700)) { OnTerminate(0,1); return; }
        dir = tmp + wxFileName::GetPathSeparator();
        std::vector<wxString> args{encoder,"-loglevel","error","-nostats","-y"};
        wxString dimensions = wxString::Format("%dx%d",rect.width&~1,rect.height&~1);
#ifdef __WXMSW__
        args.insert(args.end(),{"-f","gdigrab","-framerate","24","-draw_mouse",prefs.cursor?"1":"0",
            "-offset_x",wxString::Format("%d",rect.x),"-offset_y",wxString::Format("%d",rect.y),
            "-video_size",dimensions,"-i","desktop"});
#else
        wxString screen;
        wxGetEnv("DISPLAY",&screen);
        args.insert(args.end(),{"-f","x11grab","-framerate","24","-draw_mouse",prefs.cursor?"1":"0",
            "-video_size",dimensions,"-i",screen+wxString::Format("+%d,%d",rect.x,rect.y)});
#endif
        args.insert(args.end(),{"-t",wxString::Format("%d",prefs.limit*60),"-an","-c:v","libx264",
            "-pix_fmt","yuv420p","-preset","ultrafast","-crf","18",dir+"source.mp4"});
        if (!execute(args,this)) { OnTerminate(0,1); return; }
        deadline.StartOnce(prefs.limit*60000);
        for (unsigned i = 0; i < wxDisplay::GetCount(); ++i) {
            auto screen = wxDisplay(i).GetClientArea();
            for (int y : {screen.y+10,screen.GetBottom()-56}) {
                wxRect r(screen.x+12,y,164,42);
                if (rect.Intersects(r)) continue;
                panel = new wxFrame(nullptr,wxID_ANY,"Catpture Recording",r.GetPosition(),r.GetSize(),
                                    wxSTAY_ON_TOP|wxBORDER_NONE|wxFRAME_NO_TASKBAR);
                auto *button = new wxButton(panel,wxID_ANY,"Stop recording");
                auto *fill = new wxBoxSizer(wxVERTICAL);
                fill->Add(button,1,wxEXPAND);
                panel->SetSizer(fill);
                panel->Layout();
                button->Bind(wxEVT_BUTTON,[this](wxCommandEvent&) { stop(); });
                panel->Bind(wxEVT_CLOSE_WINDOW,[this](wxCloseEvent&) { stop(); });
                panel->Show();
                return;
            }
        }
    }
    void stop() {
        if (stopping) return;
        stopping = true;
        if (auto *out = GetOutputStream()) { out->Write("q\n",2); CloseOutput(); }
    }
    void OnTerminate(int, int code) override {
        deadline.Stop();
        if (panel) panel->Destroy();
        session = nullptr;
        wxTheApp->CallAfter([this,code] {
            if (code == 0 && !dir.empty() && wxFileExists(dir+"source.mp4")) review(encoder,dir,prefs);
            else wxMessageBox("Recording failed. Check FFmpeg and its libx264 encoder.","Catpture",wxOK|wxICON_ERROR);
            if (!dir.empty()) {
                for (auto file : {"source.mp4","export.mp4","export.gif","frame.png"})
                    if (wxFileExists(dir+file)) wxRemoveFile(dir+file);
                wxRmdir(dir);
            }
            complete();
            delete this;
        });
    }
};
}

void startRecording(const wxRect& bounds, const Preferences& prefs, std::function<void()> finished) {
    auto encoder = ffmpeg();
    if (encoder.empty() || bounds.width < 16 || bounds.height < 16) {
        wxMessageBox(encoder.empty() ? "Install FFmpeg with libx264 on your PATH, then restart Catpture to record."
                                      : "Select an area at least 16 pixels wide and tall.",
                     "Catpture",wxOK|wxICON_INFORMATION);
        finished();
        return;
    }
    session = new Session(encoder,prefs,std::move(finished));
    session->begin(bounds);
}

bool stopRecording() {
    if (!session) return false;
    session->stop();
    return true;
}
