#include "desktop.h"
#include <wx/dcbuffer.h>
#include <wx/graphics.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <memory>

namespace {
enum Tool { Select, Mosaic, Arrow, Box, Text, Color, Display, Window, Undo, Record, Save, Copy, Dismiss };
const wxColour mint("#66F1CC");
const wxColour palette[] = { wxColour("#FF21DF"), wxColour("#FFE540"), wxColour("#FF3B45"),
    wxColour("#FF901F"), wxColour("#57FF69"), wxColour("#24EBFF"), wxColour("#3466FF"),
    wxColour("#A97AFF"), wxColour("#FF43AD"), wxColour(255,255,255), wxColour(8,9,16) };
struct Brush { int width, color; };
struct Mark {
    Tool tool;
    wxPoint a, b;
    Brush brush;
    wxString text;
    wxRect bounds() const { return {a, b}; }
    bool hit(wxPoint p) const {
        if (tool != Arrow) return bounds().Inflate(4).Contains(p);
        auto d = b - a, v = p - a;
        double t = std::clamp(double(v.x*d.x + v.y*d.y) / std::max(1, d.x*d.x+d.y*d.y), 0., 1.);
        return std::hypot(v.x-t*d.x, v.y-t*d.y) < brush.width + 7;
    }
};

wxFont labelFont(int pixels) {
    return wxFont(wxFontInfo(wxSize(0, pixels)).Family(wxFONTFAMILY_SWISS).Bold());
}
std::array<wxPoint,8> handles(wxRect r) {
    int l = r.x, t = r.y, b = r.GetBottom(), h = r.GetRight();
    return {wxPoint(l,t), {(l+h)/2,t}, {h,t}, {h,(t+b)/2}, {h,b}, {(l+h)/2,b}, {l,b}, {l,(t+b)/2}};
}
wxRect clamp(wxRect r, wxRect bounds) {
    r.x = std::clamp(r.x, bounds.x, std::max(bounds.x, bounds.GetRight()-r.width+1));
    r.y = std::clamp(r.y, bounds.y, std::max(bounds.y, bounds.GetBottom()-r.height+1));
    return r;
}

// The same drawing path serves the overlay and the exported bitmap. Sampling
// only the visible intersection keeps pixels outside the crop out of a mosaic.
void paintMarks(wxGraphicsContext& g, const wxBitmap& source, wxRect crop, const std::vector<Mark>& marks) {
    g.PushState();
    g.Clip(crop.x, crop.y, crop.width, crop.height);
    for (auto& m : marks) {
        auto r = m.bounds().Intersect(crop);
        if (m.tool != Mosaic || r.IsEmpty()) continue;
        auto tiny = source.GetSubBitmap(r).ConvertToImage().Scale(std::max(1, r.width/m.brush.width),
            std::max(1, r.height/m.brush.width), wxIMAGE_QUALITY_BOX_AVERAGE);
        g.DrawBitmap(wxBitmap(tiny.Scale(r.width, r.height, wxIMAGE_QUALITY_NEAREST)),
                     r.x, r.y, r.width, r.height);
        if (m.brush.color >= 0) {
            auto c = palette[m.brush.color];
            g.SetBrush(wxBrush(wxColour(c.Red(), c.Green(), c.Blue(), 105)));
            g.SetPen(*wxTRANSPARENT_PEN);
            g.DrawRectangle(r.x,r.y,r.width,r.height);
        }
    }
    for (auto& m : marks) {
        if (m.tool == Mosaic) continue;
        auto c = palette[m.brush.color];
        int w = m.brush.width;
        g.SetPen(wxPen(c,w));
        if (m.tool == Box) {
            auto r = m.bounds();
            g.SetBrush(*wxTRANSPARENT_BRUSH);
            g.DrawRectangle(r.x,r.y,r.width,r.height);
        } else if (m.tool == Arrow) {
            auto d = m.b - m.a;
            double size = std::hypot(d.x,d.y);
            if (size < 1) continue;
            double head = std::min(size*0.66, std::max(10., 4.5*w));
            double x = head*d.x/size, y = head*d.y/size;
            g.StrokeLine(m.a.x,m.a.y,m.b.x-0.8*x,m.b.y-0.8*y);
            auto path = g.CreatePath();
            path.MoveToPoint(m.b.x,m.b.y);
            path.AddLineToPoint(m.b.x-x+y*0.5, m.b.y-y-x*0.5);
            path.AddLineToPoint(m.b.x-x-y*0.5, m.b.y-y+x*0.5);
            path.CloseSubpath();
            g.SetBrush(wxBrush(c));
            g.FillPath(path);
        } else if (m.tool == Text) {
            g.SetFont(labelFont(w), c);
            g.DrawText(m.text,m.a.x,m.a.y);
        }
    }
    g.PopState();
}

wxBitmap render(const wxBitmap& source, wxRect crop, const std::vector<Mark>& marks) {
    auto output = source.GetSubBitmap(crop);
    if (!marks.empty()) {
        wxMemoryDC dc(output);
        std::unique_ptr<wxGraphicsContext> g(wxGraphicsContext::Create(dc));
        g->Translate(-crop.x,-crop.y);
        paintMarks(*g,source,crop,marks);
    }
    return output;
}

class Editor final : public wxFrame {
    Desktop desktop;
    Preferences prefs;
    Completion finish;
    Recording record;
    wxPanel *canvas;
    wxRect crop, original, hover, area;
    wxPoint anchor;
    Tool tool = Select, target = Select;
    Brush brushes[5] = {{0,0},{16,-1},{4,0},{3,1},{24,9}};
    std::vector<Mark> marks, before;
    std::vector<std::vector<Mark>> undo, redo;
    int selected = -1, handle = -1;
    enum Gesture { Idle, Choose, Move, Resize, Draw, Object } drag = Idle;
    double zoom = 1;
    bool closed = false;
    struct Button { Tool action; wxRect rect; };
    std::vector<Button> buttons;
    const wxString names[13] = {"Select", "Pixelate", "Arrow", "Box", "Text", "Color",
        "Display", "Window", "Undo", "Record", "Save", "Copy", "Close"};

    wxPoint local(wxPoint p) const {
        return {std::clamp(int(p.x/zoom),0,area.width-1),std::clamp(int(p.y/zoom),0,area.height-1)};
    }
    wxRect scaled(wxRect r) const {
        return {int(r.x*zoom),int(r.y*zoom),int(r.width*zoom),int(r.height*zoom)};
    }
    wxRect monitor(wxPoint p) const {
        for (auto r : desktop.displays) if (r.Contains(p)) return r;
        return area;
    }
    wxRect at(wxPoint p) const {
        if (target == Display) return monitor(p);
        for (auto r : desktop.windows) if (r.Contains(p)) return r.Intersect(area);
        return {};
    }
    void checkpoint(const std::vector<Mark>& state) {
        if (undo.size() >= 80) undo.erase(undo.begin());
        undo.push_back(state);
        redo.clear();
    }
    void history(bool forward) {
        auto& from = forward ? redo : undo;
        if (from.empty() || drag != Idle) return;
        (forward ? undo : redo).push_back(std::move(marks));
        marks = std::move(from.back());
        from.pop_back();
        selected = -1;
        canvas->Refresh();
    }
    int hit(wxPoint p) const {
        if (crop.Contains(p))
            for (int i = int(marks.size())-1; i >= 0; --i) if (marks[i].hit(p)) return i;
        return -1;
    }
    void editText(wxPoint point, int index = -1) {
        Mark mark{Text,point,point,brushes[Text],{}};
        if (index >= 0) mark = marks[index];
        wxTextEntryDialog dialog(this,"Text","Catpture",mark.text);
        if (dialog.ShowModal() == wxID_OK && !dialog.GetValue().empty()) {
            mark.text = dialog.GetValue();
            wxClientDC dc(canvas);
            dc.SetFont(labelFont(mark.brush.width));
            auto size = dc.GetTextExtent(mark.text);
            mark.b = mark.a + wxPoint(size.x,size.y);
            checkpoint(marks);
            if (index < 0) { selected = int(marks.size()); marks.push_back(mark); }
            else marks[index] = mark;
            tool = Select;
        }
        canvas->SetFocus();
        canvas->Refresh();
    }
    void colors() {
        if (crop.IsEmpty() || drag != Idle) return;
        auto kind = selected >= 0 ? marks[selected].tool : tool == Select ? Arrow : tool;
        wxMenu menu;
        const wxString labels[] = {"Magenta","Yellow","Red","Orange","Green","Cyan","Blue","Purple","Pink","White","Black"};
        if (kind == Mosaic) menu.Append(399,"Original colors");
        for (int i = 0; i < int(std::size(palette)); ++i) {
            wxBitmap swatch(16,16);
            wxMemoryDC dc(swatch);
            dc.SetBackground(wxBrush(palette[i]));
            dc.Clear();
            dc.SelectObject(wxNullBitmap);
            menu.Append(400+i,labels[i])->SetBitmap(swatch);
        }
        int id = canvas->GetPopupMenuSelectionFromUser(menu);
        if (id < 399 || id >= 400+int(std::size(palette))) return;
        brushes[kind].color = id-400;
        if (selected >= 0) { checkpoint(marks); marks[selected].brush.color = id-400; }
        if (selected < 0) tool = kind;
        canvas->Refresh();
    }
    void done(bool saved) {
        if (closed) return;
        closed = true;
        if (canvas->HasCapture()) canvas->ReleaseMouse();
        Hide();
        Destroy();
        finish(saved);
    }
    void action(Tool next) {
        if (closed || drag != Idle) return;
        if (next == Dismiss) { done(false); return; }
        if (next == Display || next == Window) {
            if (next == Window && desktop.windows.empty()) return;
            target = next;
            hover = at(local(canvas->ScreenToClient(wxGetMousePosition())));
        } else if (!crop.IsEmpty()) {
            target = Select;
            if (next <= Text) { tool = next; selected = -1; }
            if (next == Undo) history(false);
            if (next == Color) colors();
            if (next == Record && !desktop.portal) {
                if (!marks.empty()) {
                    wxMessageBox("Recording captures the live desktop. Undo the annotations first to avoid recording unmasked content.",
                                 "Catpture",wxOK|wxICON_INFORMATION,this);
                    return;
                }
                auto rect = crop;
                rect.Offset(desktop.origin);
                Hide();
                closed = true;
                Destroy();
                record(rect);
                return;
            }
            if (next == Copy || next == Save) {
                auto image = render(desktop.image,crop,marks);
                if (next == Save) {
                    if (saveImage(this,image,prefs)) done(true);
                } else if (copyImage(image)) {
                    done(true);
                    if (prefs.retention != 2) image.SaveFile(historyDir()+captureName("png"),wxBITMAP_TYPE_PNG);
                } else wxMessageBox("The clipboard is busy. Please try again.","Catpture",wxOK|wxICON_ERROR,this);
                return;
            }
        }
        canvas->Refresh();
    }
    void down(wxMouseEvent& e) {
        const auto p = local(e.GetPosition());
        if (target != Select) {
            auto rect = at(p);
            if (!rect.IsEmpty()) { crop = rect; target = tool = Select; selected = -1; }
            canvas->Refresh();
            return;
        }
        for (auto b : buttons) if (b.rect.Contains(e.GetPosition())) { action(b.action); return; }
        if (e.LeftDClick()) {
            auto i = hit(p);
            if (i >= 0 && marks[i].tool == Text) editText(p,i);
            else colors();
            return;
        }
        anchor = p;
        original = crop;
        before = marks;
        handle = selected = -1;
        if (!crop.IsEmpty()) {
            int i = 0;
            for (auto pt : handles(crop)) {
                if (std::hypot(pt.x-p.x, pt.y-p.y)*zoom <= 6) handle = i;
                ++i;
            }
        }
        if (handle >= 0) drag = Resize;
        else if (!crop.IsEmpty() && wxGetKeyState(WXK_SPACE)) drag = Move;
        else if (!crop.IsEmpty() && tool == Text) { editText(p); return; }
        else if (!crop.IsEmpty() && tool != Select) {
            drag = Draw;
            marks.push_back({tool,p,p,brushes[tool],{}});
        } else if ((selected = hit(p)) >= 0) drag = Object;
        else drag = crop.Contains(p) ? Move : Choose;
        canvas->CaptureMouse();
        canvas->Refresh();
    }
    void move(wxMouseEvent& e) {
        auto p = local(e.GetPosition());
        if (target != Select) {
            auto rect = at(p);
            if (rect != hover) { hover = rect; canvas->Refresh(); }
            return;
        }
        if (drag == Idle) return;
        auto delta = p-anchor;
        if (drag == Choose) {
            if (std::abs(delta.x) >= 2 && std::abs(delta.y) >= 2) {
                crop = wxRect(anchor,p);
                marks.clear();
                undo.clear(); redo.clear();
            }
        } else if (drag == Move) {
            crop = original;
            crop.Offset(delta);
            crop = clamp(crop,area);
        } else if (drag == Resize) {
            auto a = original.GetTopLeft(), b = original.GetBottomRight();
            if (handle==0 || handle>=6) a.x = std::min(p.x,b.x-1);
            if (handle<=2) a.y = std::min(p.y,b.y-1);
            if (handle>=2 && handle<=4) b.x = std::max(p.x,a.x+1);
            if (handle>=4 && handle<=6) b.y = std::max(p.y,a.y+1);
            crop = wxRect(a,b);
        } else if (drag == Object) {
            marks[selected].a = before[selected].a + delta;
            marks[selected].b = before[selected].b + delta;
        } else if (drag == Draw) {
            if (tool == Arrow && e.ShiftDown()) {
                constexpr double step = 0.7853981634;
                auto theta = std::round(std::atan2(delta.y,delta.x)/step)*step;
                auto len = std::hypot(delta.x,delta.y);
                p = anchor + wxPoint(std::lround(len*std::cos(theta)), std::lround(len*std::sin(theta)));
            }
            marks.back().b = p;
        }
        canvas->Refresh(false);
    }
    void up(wxMouseEvent& e) {
        if (drag == Idle) return;
        move(e);
        if (drag == Draw && marks.back().a == marks.back().b) marks.pop_back();
        else if (drag == Draw || (drag == Object && marks[selected].a != before[selected].a))
            checkpoint(before);
        drag = Idle;
        if (canvas->HasCapture()) canvas->ReleaseMouse();
        canvas->Refresh();
    }
    void key(wxKeyEvent& e) {
        int k = e.GetKeyCode();
        if (k == WXK_ESCAPE) {
            if (target != Select) { target = Select; canvas->Refresh(); }
            else done(false);
        } else if (drag != Idle) return;
        else if (k == WXK_RETURN && target != Select) {
            if (!hover.IsEmpty()) crop = hover;
            target = tool = Select;
            selected = -1;
            canvas->Refresh();
        } else if (k == WXK_RETURN || (e.ControlDown() && k == 'C')) action(Copy);
        else if (e.ControlDown() && k == 'S') action(Save);
        else if (e.ControlDown() && k == 'Z') history(e.ShiftDown());
        else if (e.ControlDown() && k == 'Y') history(true);
        else if (k == 'D') action(Display);
        else if (k == 'W') action(Window);
        else if (k == 'V') action(Record);
        else if (k == 'T') action(Text);
        else if (k >= '1' && k <= '4') action(Tool(k-'1'));
        else if (k == WXK_DELETE && selected >= 0) {
            checkpoint(marks);
            marks.erase(marks.begin()+selected);
            selected = -1;
            canvas->Refresh();
        } else e.Skip();
    }
    void paint(wxPaintEvent&);
public:
    Editor(Desktop shot, const Preferences& options, Completion end, Recording video)
        : wxFrame(nullptr,wxID_ANY,"Catpture Capture",wxDefaultPosition,wxDefaultSize,
                  wxFRAME_NO_TASKBAR|wxSTAY_ON_TOP|wxBORDER_NONE),
          desktop(std::move(shot)),prefs(options),finish(std::move(end)),record(std::move(video)),
          area(desktop.image.GetSize()) {
        auto bounds = wxRect(desktop.origin,area.GetSize());
        if (desktop.portal) {
            wxRect screen = wxGetClientDisplayRect();
            zoom = std::min({1.,double(screen.width)/area.width,double(screen.height)/area.height});
            bounds = scaled(area).CentreIn(screen);
        }
        canvas = new wxPanel(this);
        auto *fill = new wxBoxSizer(wxVERTICAL);
        fill->Add(canvas,1,wxEXPAND);
        SetSizer(fill);
        SetSize(bounds);
        Layout();
        canvas->SetBackgroundStyle(wxBG_STYLE_PAINT);
        canvas->SetCursor(wxCursor(wxCURSOR_CROSS));
        canvas->Bind(wxEVT_PAINT,&Editor::paint,this);
        canvas->Bind(wxEVT_LEFT_DOWN,&Editor::down,this);
        canvas->Bind(wxEVT_LEFT_DCLICK,&Editor::down,this);
        canvas->Bind(wxEVT_LEFT_UP,&Editor::up,this);
        canvas->Bind(wxEVT_MOTION,&Editor::move,this);
        canvas->Bind(wxEVT_RIGHT_UP,[this](wxMouseEvent&) { colors(); });
        canvas->Bind(wxEVT_MOUSE_CAPTURE_LOST,[this](wxMouseCaptureLostEvent&) {
            if (drag == Draw || drag == Object) marks = before;
            drag = Idle;
            canvas->Refresh();
        });
        canvas->Bind(wxEVT_MOUSEWHEEL,[this](wxMouseEvent& e) {
            if (tool == Select) return;
            auto& width = brushes[tool].width;
            int step = (e.GetWheelRotation() > 0 ? 1 : -1) * (tool == Mosaic ? 2 : 1);
            width = std::clamp(width+step,tool == Text ? 8 : tool == Mosaic ? 4 : 1,
                               tool == Text ? 144 : tool == Mosaic ? 96 : 32);
            if (drag == Draw) marks.back().brush = brushes[tool];
            canvas->Refresh();
        });
        Bind(wxEVT_CHAR_HOOK,&Editor::key,this);
        Bind(wxEVT_CLOSE_WINDOW,[this](wxCloseEvent&) { done(false); });
        Show();
        Raise();
        canvas->SetFocus();
    }

    bool fillsWindow() const { return canvas->GetClientSize() == GetClientSize(); }
};

void Editor::paint(wxPaintEvent&) {
    wxAutoBufferedPaintDC dc(canvas);
    std::unique_ptr<wxGraphicsContext> graphics(wxGraphicsContext::Create(dc));
    auto& g = *graphics;
    auto visible = target == Select ? crop : hover;
    auto rect = scaled(visible);
    g.PushState();
    g.Scale(zoom,zoom);
    g.DrawBitmap(desktop.image,0,0,area.width,area.height);
    if (!crop.IsEmpty() && target == Select) paintMarks(g,desktop.image,crop,marks);
    g.PopState();
    int width = canvas->GetClientSize().x, height = canvas->GetClientSize().y;
    g.SetPen(*wxTRANSPARENT_PEN);
    g.SetBrush(wxBrush(wxColour(8,10,19,116)));
    if (rect.IsEmpty()) g.DrawRectangle(0,0,width,height);
    else {
        g.DrawRectangle(0,0,width,rect.y);
        g.DrawRectangle(0,rect.y,rect.x,rect.height);
        g.DrawRectangle(rect.GetRight()+1, rect.y,width-rect.GetRight()-1,rect.height);
        g.DrawRectangle(0,rect.GetBottom()+1,width,height-rect.GetBottom()-1);
        g.SetPen(wxPen(mint,2));
        g.SetBrush(*wxTRANSPARENT_BRUSH);
        g.DrawRectangle(rect.x,rect.y,rect.width,rect.height);
        if (target == Select && drag == Idle) {
            g.SetBrush(wxBrush(mint));
            g.SetPen(wxPen(wxColour(14,17,24)));
            for (auto pt : handles(rect)) g.DrawRoundedRectangle(pt.x-4,pt.y-4,8,8,2);
            if (selected >= 0) {
                auto bounds = scaled(marks[selected].bounds()).Inflate(4);
                g.SetPen(wxPen(mint,1,wxPENSTYLE_SHORT_DASH));
                g.SetBrush(*wxTRANSPARENT_BRUSH);
                g.DrawRectangle(bounds.x,bounds.y,bounds.width,bounds.height);
            }
        }
    }
    buttons.clear();
    auto host = desktop.portal ? wxRect(canvas->GetClientSize()) : monitor(anchor);
    if (!crop.IsEmpty() && !desktop.portal) {
        int best = 0;
        for (auto screen : desktop.displays) {
            auto part = wxRect(screen).Intersect(crop);
            if (part.width*part.height > best) { host = screen; best = part.width*part.height; }
        }
    }
    wxFont font = labelFont(14);
    auto chip = [&](wxString msg,int x,int y) {
        g.SetFont(font,*wxWHITE);
        double w,h;
        g.GetTextExtent(msg,&w,&h);
        x = std::clamp(x,host.x+4,std::max(host.x+4,host.GetRight()-int(w)-24));
        g.SetPen(*wxTRANSPARENT_PEN);
        g.SetBrush(wxBrush(wxColour(17,19,27)));
        g.DrawRoundedRectangle(x,y,w+20,h+12,7);
        g.DrawText(msg,x+10,y+6);
    };
    if (crop.IsEmpty() || target != Select) {
        const auto msg = target == Window ? "Click a window   /   Esc to cancel" :
            target == Display ? "Click a display   /   Esc to cancel" :
            "Drag to capture    D  Display    W  Window    Esc  Cancel";
        chip(msg,host.x+host.width/2-180,host.y+24);
        return;
    }
    wxString dimensions = wxString::Format("%d x %d",crop.width,crop.height);
    if (tool != Select) dimensions += wxString::Format("    %d px",brushes[tool].width);
    chip(dimensions,rect.x,rect.y-host.y > 44 ? rect.y-38 : rect.y+10);
    if (drag != Idle) return;

    std::vector<Tool> actions{Select,Mosaic,Arrow,Box,Text,Color,Undo};
    if (!desktop.portal) actions.push_back(Record);
    actions.insert(actions.end(),{Save,Copy,Dismiss});
    int x = 5, y = 5, maxX = 0;
    for (auto t : actions) {
        g.SetFont(font,*wxWHITE);
        double w,h;
        g.GetTextExtent(names[t],&w,&h);
        int size = t == Color ? 35 : int(w)+20;
        if (x + size + 8 > host.width-8) { x = 5; y += 36; }
        buttons.push_back({t,{x,y,size,32}});
        x += size + 3;
        maxX = std::max(maxX,x);
    }
    int barHeight = y+37;
    int pos = rect.GetBottom()+12;
    if (pos+barHeight > host.GetBottom()-6)
        pos = rect.y-barHeight-12 >= host.y ? rect.y-barHeight-12 : rect.GetBottom()-barHeight-12;
    wxRect bar = clamp({rect.x+(rect.width-maxX)/2,pos,maxX+2,barHeight},host.Deflate(5));
    g.SetBrush(wxBrush(wxColour(17,19,27)));
    g.SetPen(wxPen(wxColour(68,73,84)));
    g.DrawRoundedRectangle(bar.x,bar.y,bar.width,bar.height,10);
    for (auto& b : buttons) {
        auto& r = b.rect;
        r.Offset(bar.GetPosition());
        bool active = b.action == tool || b.action == Copy;
        auto fill = active ? mint : wxColour(36,39,49);
        if (b.action == Color) {
            int i = selected >= 0 ? marks[selected].brush.color : brushes[tool == Select ? Arrow : tool].color;
            fill = i < 0 ? wxColour(144,146,154) : palette[i];
            r.Deflate(4);
        }
        g.SetBrush(wxBrush(fill));
        g.SetPen(*wxTRANSPARENT_PEN);
        g.DrawRoundedRectangle(r.x,r.y,r.width,r.height,6);
        if (b.action != Color) {
            g.SetFont(font,active ? wxColour(8,13,16) : *wxWHITE);
            double w,h;
            g.GetTextExtent(names[b.action],&w,&h);
            g.DrawText(names[b.action],r.x+(r.width-w)/2,r.y+(r.height-h)/2);
        }
    }
}
} // namespace

void openEditor(Desktop desktop, const Preferences& prefs, Completion finish, Recording record) {
    new Editor(std::move(desktop),prefs,std::move(finish),std::move(record));
}

bool editorTest() {
    wxBitmap source(160,90,24);
    {
        wxMemoryDC dc(source);
        dc.SetBackground(*wxBLUE_BRUSH);
        dc.Clear();
        dc.SetPen(*wxTRANSPARENT_PEN);
        dc.SetBrush(*wxRED_BRUSH);
        dc.DrawRectangle(0,0,40,90);
    }
    std::vector<Mark> marks{
        {Mosaic,{20,0},{80,89},{20,-1},{}},
        {Arrow,{10,45},{130,45},{6,0},{}}
    };
    auto image = render(source,{40,10,80,70},marks).ConvertToImage();
    Desktop fixture{source,{0,0},{wxRect(source.GetSize())},{},false};
    auto *editor = new Editor(std::move(fixture),{},[](bool){},[](wxRect){});
    bool fits = editor->fillsWindow();
    editor->Hide();
    editor->Destroy();
    return fits && image.IsOk() && image.GetSize() == wxSize(80,70) && image.GetBlue(0,5) > 245 &&
           image.GetRed(0,5) < 10 && image.GetRed(25,35) > 230 &&
           clamp({-100,-100,85,40},{0,0,120,90}).GetPosition() == wxPoint(0,0);
}
