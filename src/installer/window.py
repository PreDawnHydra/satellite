"""The installer's window on Linux, looking like the game's own menus. setup.cpp draws the same one on Windows: change both.

GTK 3 is on nearly every Linux desktop, its Python bindings are not. So this calls the library itself.
"""
import ctypes as C, os, queue, sys, tempfile, threading
import installer as I

P, S, N, D = C.c_void_p, C.c_char_p, C.c_int, C.c_double
g = {}
ORANGE, WHITE, GREY, RED = "#ff8c00", "#ffffff", "#9a9a9a", "#ff4a3a"

CSS = """
* { font-family: "Share Tech Mono", monospace; font-size: 16px; color: #ffffff; text-shadow: none; -gtk-icon-shadow: none; }
window { background: #1a1a1a; }
.board { border: 2px solid #919191; border-bottom-color: #a5a5a5; padding: 2px; background-color: #1a1a1a;
  background-image: linear-gradient(#a5a5a5,#a5a5a5), linear-gradient(#a5a5a5,#a5a5a5), linear-gradient(#1a1a1a,#1a1a1a), linear-gradient(#1a1a1a,#1a1a1a),
    linear-gradient(#585858,#585858), linear-gradient(#585858,#585858), linear-gradient(#585858,#585858), linear-gradient(#585858,#585858);
  background-size: 2px 150px, 2px 90px, 2px 40px, 120px 2px, 100% 2px, 100% 2px, 2px 100%, 2px 100%; background-repeat: no-repeat;
  background-position: 100% 96px, 0 260px, 0 24px, 470px 0, 0 0, 0 100%, 0 0, 100% 0; }
.header { border-bottom: 2px solid #a5a5a5; box-shadow: 0 2px #585858; margin-bottom: 2px;
  background-image: linear-gradient(#a5a5a5,#a5a5a5); background-size: 148px 2px; background-position: 14px 100%; background-repeat: no-repeat; }
.title { font-size: 24px; }
.dim, .path { color: #9a9a9a; } .path { font-size: 14px; }
.message { font-size: 18px; } .plain { font-size: 14px; } .bad { color: #ff4a3a; }
button { background: #404040; border: 2px solid; border-color: #6a6a6a #333333 #333333 #555555; border-radius: 0; box-shadow: none; outline: none; padding: 0 14px; min-height: 30px; min-width: 76px;
  transition: none; }
button label { color: #ff8c00; font-size: 17px; }
button:hover { background: #535353; } button:active { background: #2c2c2c; border-color: #333333 #555555 #6a6a6a #333333; }
button:focus { box-shadow: inset 0 0 0 1px #8a5410; }
button:disabled { background: #2a2a2a; border-color: #3a3a3a #262626 #262626 #333333; } button:disabled label { color: #6a6a6a; }
scrolledwindow { background: #0e0e0e; border: 2px solid; border-color: #333333 #585858 #585858 #333333; }
list { background: transparent; } row { background: transparent; padding: 7px 10px; outline: none; border: none; transition: none; }
row:hover { background: #262626; } row:selected { background: #3b2a14; } row:selected .name { color: #ff8c00; }
scrollbar { background: #1a1a1a; border: none; } scrollbar slider { background: #585858; border-radius: 0; border: none; min-width: 8px; min-height: 24px; margin: 0; }
"""

XML = """<interface>
<object class="GtkWindow" id="window"><property name="title">Voices of the Void Multiplayer Setup</property><property name="decorated">0</property><property name="resizable">0</property>
 <property name="window-position">center</property><property name="default-width">640</property><property name="default-height">400</property>
 <child><object class="GtkBox"><property name="visible">1</property><property name="orientation">vertical</property><property name="width-request">640</property><property name="height-request">400</property><style><class name="board"/></style>
  <child><object class="GtkEventBox" id="header"><property name="visible">1</property><property name="height-request">42</property><style><class name="header"/></style>
   <child><object class="GtkLabel"><property name="visible">1</property><property name="label">Voices of the Void Multiplayer</property><style><class name="title"/></style></object></child></object></child>
  <child><object class="GtkStack" id="pages"><property name="visible">1</property><property name="vexpand">1</property><property name="margin">18</property><property name="margin-bottom">8</property>
   <child><object class="GtkBox" id="choose"><property name="visible">1</property><property name="orientation">vertical</property><property name="spacing">8</property>
    <child><object class="GtkBox"><property name="visible">1</property>
     <child><object class="GtkLabel"><property name="visible">1</property><property name="label">Install location</property></object></child>
     <child><object class="GtkLabel" id="version"><property name="visible">1</property><style><class name="dim"/></style></object><packing><property name="pack-type">end</property></packing></child></object></child>
    <child><object class="GtkScrolledWindow"><property name="visible">1</property><property name="vexpand">1</property><property name="hscrollbar-policy">never</property><property name="overlay-scrolling">0</property>
     <child><object class="GtkListBox" id="list"><property name="visible">1</property><property name="activate-on-single-click">0</property></object></child></object></child>
    <child><object class="GtkLabel" id="status"><property name="visible">1</property><property name="wrap">1</property><property name="xalign">0</property><property name="yalign">0</property><property name="height-request">42</property><property name="max-width-chars">60</property><style><class name="dim"/></style></object></child>
   </object><packing><property name="name">choose</property></packing></child>
   <child><object class="GtkLabel" id="message"><property name="visible">1</property><property name="wrap">1</property><property name="wrap-mode">word-char</property><property name="justify">center</property><property name="max-width-chars">60</property><style><class name="message"/></style></object><packing><property name="name">message</property></packing></child>
  </object></child>
  <child><object class="GtkBox"><property name="visible">1</property><property name="spacing">8</property><property name="margin">18</property><property name="margin-top">0</property>
   <child><object class="GtkButton" id="browse"><property name="visible">1</property><property name="label">Browse...</property></object></child>
   <child><object class="GtkButton" id="remove"><property name="visible">1</property><property name="label">Remove</property></object></child>
   <child><object class="GtkButton" id="first"><property name="visible">1</property><property name="label">Install</property><property name="width-request">150</property></object><packing><property name="pack-type">end</property></packing></child>
   <child><object class="GtkButton" id="second"><property name="visible">1</property><property name="label">Close</property><property name="width-request">106</property></object><packing><property name="pack-type">end</property></packing></child>
  </object></child>
 </object></child>
</object></interface>"""


def load():
    """True when a window can be shown. Raises when GTK 3 is not there."""
    os.environ["GTK_THEME"] = "Adwaita:dark"                      # the look must not depend on the desktop's theme
    gtk, gdk, gobject = C.CDLL("libgtk-3.so.0"), C.CDLL("libgdk-3.so.0"), C.CDLL("libgobject-2.0.so.0")
    glib, pixbuf, fontconfig = C.CDLL("libglib-2.0.so.0"), C.CDLL("libgdk_pixbuf-2.0.so.0"), C.CDLL("libfontconfig.so.1")
    for lib, name, result, *args in (
            (fontconfig, "FcConfigAppFontAddFile", N, P, S), (gtk, "gtk_init_check", N, P, P), (gtk, "gtk_main", None), (gtk, "gtk_main_quit", None),
            (gtk, "gtk_builder_new_from_string", P, S, C.c_ssize_t), (gtk, "gtk_builder_get_object", P, P, S), (gtk, "gtk_css_provider_new", P),
            (gtk, "gtk_css_provider_load_from_data", N, P, S, C.c_ssize_t, P), (gtk, "gtk_style_context_add_provider_for_screen", None, P, P, C.c_uint),
            (gtk, "gtk_widget_get_style_context", P, P), (gtk, "gtk_style_context_add_class", None, P, S), (gtk, "gtk_style_context_remove_class", None, P, S),
            (gtk, "gtk_widget_show_all", None, P), (gtk, "gtk_widget_set_visible", None, P, N), (gtk, "gtk_widget_set_sensitive", None, P, N), (gtk, "gtk_widget_grab_focus", None, P),
            (gtk, "gtk_widget_set_hexpand", None, P, N), (gtk, "gtk_window_present", None, P), (gtk, "gtk_window_set_icon", None, P, P), (gtk, "gtk_window_begin_move_drag", None, P, N, N, N, C.c_uint32),
            (gtk, "gtk_label_new", P, S), (gtk, "gtk_label_set_text", None, P, S), (gtk, "gtk_label_set_ellipsize", None, P, N), (gtk, "gtk_label_set_xalign", None, P, C.c_float),
            (gtk, "gtk_label_set_selectable", None, P, N), (gtk, "gtk_label_set_justify", None, P, N), (gtk, "gtk_button_set_label", None, P, S), (gtk, "gtk_box_new", P, N, N), (gtk, "gtk_container_add", None, P, P), (gtk, "gtk_container_remove", None, P, P),
            (gtk, "gtk_stack_set_visible_child_name", None, P, S), (gtk, "gtk_list_box_insert", None, P, P, N), (gtk, "gtk_list_box_get_row_at_index", P, P, N),
            (gtk, "gtk_list_box_get_selected_row", P, P), (gtk, "gtk_list_box_row_get_index", N, P), (gtk, "gtk_list_box_select_row", None, P, P),
            (gtk, "gtk_file_chooser_native_new", P, S, P, N, S, S), (gtk, "gtk_native_dialog_run", N, P), (gtk, "gtk_file_chooser_get_filename", P, P),
            (gdk, "gdk_screen_get_default", P), (gdk, "gdk_event_get_keyval", N, P, C.POINTER(C.c_uint)), (gdk, "gdk_event_get_button", N, P, C.POINTER(C.c_uint)),
            (gdk, "gdk_event_get_root_coords", N, P, C.POINTER(D), C.POINTER(D)), (gdk, "gdk_event_get_time", C.c_uint32, P),
            (gobject, "g_signal_connect_data", C.c_ulong, P, S, P, P, P, N), (gobject, "g_object_unref", None, P), (glib, "g_timeout_add", C.c_uint, C.c_uint, P, P), (glib, "g_free", None, P), (glib, "g_set_prgname", None, S),
            (pixbuf, "gdk_pixbuf_loader_new", P), (pixbuf, "gdk_pixbuf_loader_write", N, P, S, C.c_size_t, P), (pixbuf, "gdk_pixbuf_loader_close", N, P, P), (pixbuf, "gdk_pixbuf_loader_get_pixbuf", P, P)):
        f = getattr(lib, name)
        f.restype, f.argtypes = result, args
        g[name.replace("gtk_", "", 1) if name.startswith("gtk_") else name] = f
    with tempfile.NamedTemporaryFile(suffix=".ttf") as f:         # the menu font; read into memory by the first text drawn with it
        f.write(I.asset("font.ttf"))
        f.flush()
        g["FcConfigAppFontAddFile"](None, os.fsencode(f.name))
        g["g_set_prgname"](b"votvmp-setup")
        if not g["init_check"](None, None):
            return False
        g["font"] = open(f.name, "rb")                            # see below: the file must stay until the window closes
        g["font_path"] = f.name
        f.delete = False
        getattr(f, "_closer", f).delete = False
    return True


class Window:
    def __init__(self, given, now, updates):
        self.kept, self.targets, self.picked, self.busy, self.next = [], [], False, False, None
        self.events, self.searching, self.waiting, self.first, self.second = queue.Queue(), True, None, None, None
        self.checking, self.update, self.updates = bool(updates), None, updates
        b = g["builder_new_from_string"](XML.encode(), -1)
        for n in ("window", "header", "pages", "version", "list", "status", "message", "browse", "remove", "first", "second"):
            setattr(self, "w_" + n, g["builder_get_object"](b, n.encode()))
        css = g["css_provider_new"]()
        g["css_provider_load_from_data"](css, CSS.encode(), -1, None)
        g["style_context_add_provider_for_screen"](g["gdk_screen_get_default"](), css, 800)
        try:
            l, icon = g["gdk_pixbuf_loader_new"](), I.asset("icon.png")
            g["gdk_pixbuf_loader_write"](l, icon, len(icon), None)
            g["gdk_pixbuf_loader_close"](l, None)
            g["window_set_icon"](self.w_window, g["gdk_pixbuf_loader_get_pixbuf"](l))
        except I.Problem:
            pass
        self.connect(self.w_window, "destroy", lambda w, x: g["main_quit"]())
        self.connect(self.w_window, "delete-event", lambda w, e, x: 1 if self.busy else 0, N, P, P, P)
        self.connect(self.w_window, "key-press-event", self.key, N, P, P, P)
        self.connect(self.w_header, "button-press-event", self.drag, N, P, P, P)
        self.connect(self.w_list, "row-selected", self.selected, None, P, P, P)
        self.connect(self.w_browse, "clicked", lambda w, x: self.browse())
        self.connect(self.w_remove, "clicked", lambda w, x: self.ask_remove())
        self.connect(self.w_first, "clicked", lambda w, x: self.first and self.first())
        self.connect(self.w_second, "clicked", lambda w, x: self.second and self.second())
        self.timer = C.CFUNCTYPE(N, P)(self.poll)
        g["g_timeout_add"](40, C.cast(self.timer, P), None)
        self.choose()
        t = given and I.target_at(given)
        if t:
            self.select(self.add(t))
            self.picked = True
            if now:
                self.start(False)
        elif given:
            self.tell(I.NOT_FOUND, bad=True)
        threading.Thread(target=self.search, daemon=True).start()
        if updates:
            threading.Thread(target=self.check, daemon=True).start()
        g["window_present"](self.w_window)

    # ---- small helpers
    def connect(self, widget, signal, f, result=None, *args):
        def safe(*a):
            try:
                return f(*a)
            except Exception as e:                                # an error in here would otherwise only go to a terminal nobody sees
                self.busy = False
                self.tell(str(e) if isinstance(e, I.Problem) else "Error: %s" % e, bad=True)
                return 0
        c = C.CFUNCTYPE(result, *(args or (P, P)))(safe)
        self.kept.append(c)
        g["g_signal_connect_data"](widget, signal.encode(), C.cast(c, P), None, None, 0)

    @staticmethod
    def text(label, s):
        g["label_set_text"](label, s.encode("utf-8", "replace"))

    @staticmethod
    def style(w, name, on=True):
        g["style_context_add_class" if on else "style_context_remove_class"](g["widget_get_style_context"](w), name.encode())

    def buttons(self, second, second_does, first, first_does, choosing=False):
        self.second, self.first = second_does, first_does
        for w, label in ((self.w_second, second), (self.w_first, first)):
            g["widget_set_visible"](w, bool(label))
            g["widget_set_sensitive"](w, 1)
            if label:
                g["button_set_label"](w, label.encode())
        g["widget_set_visible"](self.w_browse, choosing)
        g["widget_set_visible"](self.w_remove, choosing)
        g["widget_grab_focus"](self.w_first if first else self.w_second)

    # ---- pages
    def tell(self, text, bad=False, second=("Back", None), first=(None, None), plain=False):
        self.text(self.w_message, text)
        self.style(self.w_message, "bad", bad)
        self.style(self.w_message, "plain", plain)
        g["label_set_selectable"](self.w_message, plain)
        g["label_set_justify"](self.w_message, 0 if plain else 2)
        g["stack_set_visible_child_name"](self.w_pages, b"message")
        self.buttons(second[0], second[1] or self.choose, *first)

    def choose(self):
        g["stack_set_visible_child_name"](self.w_pages, b"choose")
        self.buttons("Close", g["main_quit"], "Install", self.install, True)
        self.refresh()

    def chosen(self):
        r = g["list_box_get_selected_row"](self.w_list)
        return self.targets[g["list_box_row_get_index"](r)] if r else None

    def refresh(self):
        t = self.chosen()
        there = I.installed(t.mods) if t else None
        g["widget_set_sensitive"](self.w_first, bool(t))
        g["widget_set_sensitive"](self.w_remove, there is not None)
        mine = self.update.version if self.update else I.version()
        self.text(self.w_version, "Version %s for game version %s" % (mine, self.update.game if self.update else I.GAME_VERSION))
        label = "Install" if there is None or I.newer(there, mine) else "Update" if I.newer(mine, there) else "Reinstall"
        g["button_set_label"](self.w_first, label.encode())
        if there and I.newer(there, mine):
            s = "A newer version (%s) is installed here." % there
        elif not self.targets:
            s = "Searching for the game..." if self.searching else "Game not found. Select Browse and choose the folder that contains VotV.exe."
        elif any(x.kind == "profile" for x in self.targets) and len(self.targets) > 1:
            s = "Mod manager users: select your profile. Otherwise, select the game folder."
        elif self.update:                                         # the newer installer looks at the game itself
            s = "Version %s is available and will be downloaded." % mine
        else:
            s = ""
        other = bool(t) and not self.update and I.other_game(t, self.targets)
        self.text(self.w_status, I.OTHER_GAME if other else s)
        self.style(self.w_status, "bad", other)

    def add(self, t):
        for i, o in enumerate(self.targets):
            if os.path.realpath(o.folder) == os.path.realpath(t.folder):
                return i
        self.targets.append(t)
        self.row(t, -1)
        return len(self.targets) - 1

    def row(self, t, at):
        there = I.installed(t.mods)
        box, top = g["box_new"](1, 2), g["box_new"](0, 12)
        name, state, path = (g["label_new"](s.encode("utf-8", "replace")) for s in
                             (t.label, "Not installed" if there is None else "%s installed" % there if there else "Installed", t.shown))
        for w, c in ((name, "name"), (state, "dim"), (path, "path")):
            self.style(w, c)
        g["label_set_xalign"](name, 0)
        g["widget_set_hexpand"](name, 1)
        g["label_set_ellipsize"](name, 3)
        g["label_set_xalign"](path, 0)
        g["label_set_ellipsize"](path, 2)
        for a, b in ((top, name), (top, state), (box, top), (box, path)):
            g["container_add"](a, b)
        g["widget_show_all"](box)
        g["list_box_insert"](self.w_list, box, at)

    def select(self, i):
        g["list_box_select_row"](self.w_list, g["list_box_get_row_at_index"](self.w_list, i))
        if self.first == self.install:                            # Enter installs; before there was a choice the button could not take the focus
            g["widget_grab_focus"](self.w_first)

    # ---- what the person does
    def selected(self, *_):
        if not self.busy:
            self.refresh()

    def key(self, w, event, _):
        k = C.c_uint()
        g["gdk_event_get_keyval"](event, C.byref(k))
        if k.value == 0xff1b and not self.busy and self.second:   # Escape
            self.second()
            return 1
        return 0

    def drag(self, w, event, _):
        b, x, y = C.c_uint(), D(), D()
        g["gdk_event_get_button"](event, C.byref(b))
        g["gdk_event_get_root_coords"](event, C.byref(x), C.byref(y))
        if b.value == 1:
            g["window_begin_move_drag"](self.w_window, 1, int(x.value), int(y.value), g["gdk_event_get_time"](event))
        return 1

    def browse(self):
        d = g["file_chooser_native_new"](b"Select the folder that contains VotV.exe", self.w_window, 2, b"Select", b"Cancel")
        chosen = None
        if g["native_dialog_run"](d) == -3:
            p = g["file_chooser_get_filename"](d)
            if p:
                chosen = os.fsdecode(C.string_at(p))
                g["g_free"](p)
        g["g_object_unref"](d)
        if chosen:
            t = I.target_at(chosen)
            if t:
                self.picked = True
                self.select(self.add(t))
            else:
                self.tell(I.NOT_FOUND, bad=True)

    def ask_remove(self):
        self.tell("Remove the mod?\nSaves, settings and downloaded characters are kept.", second=("Cancel", None), first=("Remove", lambda: self.start(True)))

    def install(self):
        self.start(False)

    # ---- work beside the window
    def start(self, uninstall, any_game=False):
        t = self.chosen()
        if not t or self.busy:
            return
        self.busy = True
        self.tell("Removing..." if uninstall else "Installing...", second=(None, None))
        job = (t, uninstall, any_game)
        self.waiting = job
        self.go_on()

    def ask_other_game(self, job):
        self.busy = False
        self.tell(I.OTHER_GAME, bad=True, first=("Install anyway", lambda: self.start(False, True)))

    def go_on(self):
        """Begins the job that waits, once everything it needs is known."""
        job = self.waiting
        if not job:
            return
        # the player's name and permanent id come along from another place the mod is in, so that has to be found first
        if not job[1] and (self.checking or self.searching and not any(o.has_settings for o in self.targets)):
            self.text(self.w_message, "Checking for updates..." if self.checking else "Checking for earlier installations...")
            return
        self.text(self.w_message, "Removing..." if job[1] else "Installing...")
        self.waiting = None
        if self.update and not job[1]:
            self.fetch(job)
        elif not job[1] and not job[2] and I.other_game(job[0], self.targets):
            self.ask_other_game(job)
        else:
            self.work(job)

    def fetch(self, job):
        u = self.update
        self.tell("Downloading version %s..." % u.version, second=(None, None))

        def run():
            try:
                p = I.download(u, lambda percent: self.events.put(("progress", u, percent)))
                self.events.put(("fetched", job, p))
            except Exception as e:
                self.events.put(("not fetched", job, str(e)))
        threading.Thread(target=run, daemon=True).start()

    def check(self):
        try:
            u = I.look_for_update(self.updates)
        except Exception as e:                                    # no connection: this installer has a version of its own
            print("No update information: %s" % e, file=sys.stderr)
            u = None
        self.events.put(("checked", u, None))

    def work(self, job):
        def run():
            try:
                self.events.put(("done", job, I.carry_out(job[0], list(self.targets), job[1])))
            except I.Problem as e:
                self.events.put(("failed", job, str(e)))
            except Exception as e:
                self.events.put(("failed", job, "%s failed: %s" % ("Removal" if job[1] else "Installation", e)))
        threading.Thread(target=run, daemon=True).start()

    def search(self):
        try:
            I.find_targets(lambda t: self.events.put(("found", t, None)))
        except Exception as e:                                    # Browse still works
            print("Search stopped: %s" % e)
        self.events.put(("searched", None, None))

    def poll(self, _):
        try:
            while True:
                try:
                    what, a, b = self.events.get_nowait()
                except queue.Empty:
                    return 1
                if what == "found":
                    self.add(a)
                    if not self.picked and not self.busy:         # the first one, or the first that has the mod already
                        self.select(next((i for i, t in enumerate(self.targets) if I.has_mod(t.mods)), 0))
                        self.picked = I.has_mod(self.chosen().mods)
                elif what == "searched":
                    self.searching = False
                    self.refresh_if_choosing()
                    self.go_on()
                elif what == "checked":
                    self.checking, self.update = False, a
                    self.refresh_if_choosing()
                    self.go_on()
                elif what == "progress":
                    self.text(self.w_message, "Downloading version %s... %d%%" % (a.version, b))
                elif what == "fetched":                           # the newer installer goes on in place of this one
                    self.next = [sys.executable, "-I", b, "--game" if a[0].kind == "game" else "--profile", a[0].folder, "--start"]
                    g["main_quit"]()
                elif what == "not fetched":
                    self.busy, self.update = False, None
                    self.tell(b, bad=True, first=("Install %s" % I.version(), lambda: self.start(False)))
                else:
                    self.busy = False
                    self.renew(a[0])
                    if what == "done":
                        text, by_hand = b
                        if by_hand:
                            text += "\n\n" + I.BY_HAND
                        self.tell(text, second=("Back", None), first=("Close", g["main_quit"]), plain=by_hand)
                    else:
                        self.tell(b, bad=True, first=("Try again", lambda: self.start(*a[1:])))
        except Exception as e:
            self.busy = False
            self.tell("Error: %s" % e, bad=True)
        return 1

    def refresh_if_choosing(self):
        if self.first == self.install:
            self.refresh()

    def renew(self, t):
        """Writes the row of a location again after something was done there."""
        i = self.targets.index(t)
        self.row(t, i)
        busy, self.busy = self.busy, True
        self.select(i)
        self.busy = busy
        g["container_remove"](self.w_list, g["list_box_get_row_at_index"](self.w_list, i + 1))


def run(given, now, updates):
    w = None
    try:
        w = Window(given, now, updates)
        g["main"]()
    finally:
        try:
            g["font"].close()
            os.unlink(g["font_path"])
        except OSError:
            pass
    if w.next:
        os.execv(w.next[0], w.next)
    return 0
