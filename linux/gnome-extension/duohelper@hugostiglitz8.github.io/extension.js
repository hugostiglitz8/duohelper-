// GNOME doesn't let ordinary programs list or raise windows (on Wayland there
// is no way at all), so this small extension does it for the duohelper service
// over the session bus. It also keeps the windows as the phone needs them: filling
// the screen while it is folded, and where they were once it has gone.

import Clutter from 'gi://Clutter';
import Cogl from 'gi://Cogl';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GdkPixbuf from 'gi://GdkPixbuf';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

const NAME = 'io.github.hugostiglitz8.DuoHelper';
const PATH = '/io/github/hugostiglitz8/DuoHelper';
// Ubuntu's Dock is a copy of Dash to Dock, with the same settings.
const DOCKS = ['ubuntu-dock@ubuntu.com', 'dash-to-dock@micxgx.gmail.com'];
const DOCK_SETTINGS = 'org.gnome.shell.extensions.dash-to-dock';
// GNOME's own things in the top bar. The rest are icons of apps.
const OWN = ['activities', 'appMenu', 'dateMenu', 'quickSettings', 'aggregateMenu', 'a11y', 'dwellClick',
    'keyboard', 'screenRecording', 'screenSharing', 'network', 'volume', 'power', 'bluetooth', 'power-profile'];
const SPARE = 30; // milliseconds
const WHEEL = 40; // points that one click of a mouse wheel scrolls, about
const ICON_SIZE = 96;
const LIBRARY_ICON_SIZE = 176;

const IFACE = `<node><interface name="${NAME}">
  <method name="Apps">
    <arg type="s" direction="out" name="front"/>
    <arg type="a(ss)" direction="out" name="apps"/>
  </method>
  <method name="Icon">
    <arg type="s" direction="in" name="id"/>
    <arg type="ay" direction="out" name="png"/>
  </method>
  <method name="Activate"><arg type="s" direction="in" name="id"/></method>
  <method name="Launcher"/>
  <method name="Library"><arg type="a(ss)" direction="out" name="apps"/></method>
  <method name="LibraryIcon">
    <arg type="s" direction="in" name="id"/>
    <arg type="ay" direction="out" name="png"/>
  </method>
  <method name="Open"><arg type="s" direction="in" name="id"/></method>
  <method name="Fill">
    <arg type="b" direction="out" name="ok"/>
    <arg type="b" direction="out" name="full"/>
  </method>
  <method name="Dock">
    <arg type="b" direction="out" name="there"/>
    <arg type="b" direction="out" name="hidden"/>
  </method>
  <method name="HideDock"><arg type="b" direction="in" name="hide"/></method>
  <method name="Focus">
    <arg type="i" direction="out" name="pid"/>
    <arg type="b" direction="out" name="textInput"/>
    <arg type="b" direction="out" name="inShell"/>
    <arg type="(ii)" direction="out" name="pointer"/>
    <arg type="(iiii)" direction="out" name="window"/>
  </method>
  <method name="Windows"><arg type="a(ussb)" direction="out" name="windows"/></method>
  <method name="Front">
    <arg type="s" direction="out" name="app"/>
    <arg type="u" direction="out" name="window"/>
    <arg type="b" direction="out" name="free"/>
  </method>
  <method name="Show"><arg type="u" direction="in" name="window"/></method>
  <method name="Close"><arg type="u" direction="in" name="window"/></method>
  <method name="Minimize"><arg type="b" direction="out" name="ok"/></method>
  <method name="NewWindow"><arg type="s" direction="in" name="id"/></method>
  <method name="Desktop">
    <arg type="b" direction="in" name="only"/>
    <arg type="b" direction="out" name="shown"/>
  </method>
  <method name="Picture">
    <arg type="u" direction="in" name="window"/>
    <arg type="u" direction="in" name="side"/>
    <arg type="ay" direction="out" name="png"/>
  </method>
  <method name="Follow"><arg type="s" direction="in" name="posture"/></method>
  <method name="Key">
    <arg type="u" direction="in" name="keysym"/>
    <arg type="u" direction="in" name="held"/>
    <arg type="u" direction="in" name="times"/>
  </method>
  <method name="Remote">
    <arg type="s" direction="in" name="what"/>
    <arg type="d" direction="in" name="x"/>
    <arg type="d" direction="in" name="y"/>
    <arg type="u" direction="in" name="n"/>
  </method>
  <method name="Type"><arg type="s" direction="in" name="text"/></method>
  <method name="Paste">
    <arg type="s" direction="in" name="text"/>
    <arg type="b" direction="in" name="terminal"/>
  </method>
  <method name="Room">
    <arg type="(iiii)" direction="out" name="screen"/>
    <arg type="(iiii)" direction="out" name="area"/>
    <arg type="a(u(iiii)bbb)" direction="out" name="windows"/>
    <arg type="a(iiii)" direction="out" name="popups"/>
  </method>
  <method name="Place">
    <arg type="u" direction="in" name="window"/>
    <arg type="(iiii)" direction="in" name="to"/>
    <arg type="(iiii)" direction="out" name="got"/>
  </method>
  <method name="Maximize"><arg type="u" direction="in" name="window"/></method>
  <method name="Outline"><arg type="(iiii)" direction="in" name="at"/></method>
  <method name="MenuRows">
    <arg type="s" direction="in" name="id"/>
    <arg type="s" direction="out" name="json"/>
  </method>
  <method name="MenuPress">
    <arg type="s" direction="in" name="id"/>
    <arg type="s" direction="in" name="title"/>
    <arg type="b" direction="out" name="ok"/>
  </method>
  <method name="MenuClose"/>
  <method name="App">
    <arg type="i" direction="in" name="pid"/>
    <arg type="i" direction="out" name="pid"/>
    <arg type="s" direction="out" name="name"/>
  </method>
  <method name="Icons"><arg type="s" direction="out" name="json"/></method>
  <method name="Scale"><arg type="i" direction="out" name="factor"/></method>
  <method name="Remember"/>
  <method name="Home"/>
</interface></node>`;

// GNOME 49 dropped the flags.
function isFull(w) {
    return w.get_maximized ? w.get_maximized() === Meta.MaximizeFlags.BOTH : w.is_maximized();
}

function setFull(w, full) {
    const change = full ? w.maximize : w.unmaximize;
    if (w.get_maximized)
        change.call(w, Meta.MaximizeFlags.BOTH);
    else
        change.call(w);
}

// The window that Alt+Tab shows for this one: for a dialog, the one it belongs to.
function root(w) {
    const r = w?.find_root_ancestor();
    return r && !r.skip_taskbar ? r : null;
}

// Where the windows were before the screen became the phone's. Out here, because
// GNOME switches extensions off while the computer is locked.
let homes = null;
let spared = false;

export default class DuoHelperExtension extends Extension {
    enable() {
        this._system = Shell.AppSystem.get_default();
        this._posture = 'away';
        this._filled = new Map(); // the windows we maximized, and where they were
        this._seen = new WeakSet(); // the ones we have dealt with; made smaller by hand they stay so
        this._timer = 0;
        this._putAway = []; // minimized to show the desktop, front to back
        this._tucked = new Set(); // the same, until they are open again
        this._focused = global.display.connect('notify::focus-window', () => this._fillFront());
        // Now, because on a computer without a keyboard Wayland apps only take
        // the focus once there is one.
        const seat = Clutter.get_default_backend().get_default_seat();
        this._keyboard = seat.create_virtual_device(Clutter.InputDeviceType.KEYBOARD_DEVICE);
        // On Wayland apps miss the first click of a computer's first mouse.
        this._mouse = seat.create_virtual_device(Clutter.InputDeviceType.POINTER_DEVICE);
        // The phone may have left while the computer was locked.
        if (homes && this._screenIs(homes.screen))
            this.Home();
        this._impl = Gio.DBusExportedObject.wrapJSObject(IFACE, this._onlyForHelper());
        this._impl.export(Gio.DBus.session, PATH);
        this._owner = Gio.bus_own_name_on_connection(
            Gio.DBus.session, NAME, Gio.BusNameOwnerFlags.NONE, null, null);
    }

    disable() {
        global.display.disconnect(this._focused);
        this._setPosture('away');
        if (this._timer) {
            GLib.source_remove(this._timer);
            this._timer = 0;
            this._goHome();
            homes = null;
        }
        this._outline?.destroy();
        this._outline = null;
        this._giveBack?.();
        this._keyboard = this._mouse = null;
        this._filled = this._seen = this._putAway = this._tucked = null;
        Gio.bus_unown_name(this._owner);
        this._impl.unexport();
        this._impl = null;
        this._system = null;
    }

    // What this does isn't for every program on the bus: only for our helper,
    // where its installer puts it. (`any-caller` beside it: see caller.rs.)
    _onlyForHelper() {
        const known = new Map(); // by the name on the bus, which nobody gets twice
        const bin = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin']);
        const allowed = sender => {
            if (GLib.file_test(`${bin}/any-caller`, GLib.FileTest.EXISTS))
                return true;
            if (!known.has(sender)) {
                let exe = '';
                try {
                    const [pid] = Gio.DBus.session.call_sync('org.freedesktop.DBus', '/org/freedesktop/DBus',
                        'org.freedesktop.DBus', 'GetConnectionUnixProcessID', new GLib.Variant('(s)', [sender]),
                        null, Gio.DBusCallFlags.NONE, 1000, null).deepUnpack();
                    // An update replaces it while the old one still runs.
                    exe = GLib.file_read_link(`/proc/${pid}/exe`).replace(/ \(deleted\)$/, '');
                } catch {
                    // It has gone already.
                }
                known.set(sender, exe === `${bin}/duohelper`);
                if (!known.get(sender))
                    console.warn(`DuoHelper: not our helper, so not answered: ${exe}`);
            }
            return known.get(sender);
        };
        const guard = {};
        for (const m of Gio.DBusNodeInfo.new_for_xml(IFACE).interfaces[0].methods) {
            const out = m.out_args.map(a => a.signature);
            guard[`${m.name}Async`] = (args, call) => {
                try {
                    if (!allowed(call.get_sender())) {
                        call.return_dbus_error('org.freedesktop.DBus.Error.AccessDenied', 'Only for DuoHelper');
                        return;
                    }
                    if (!this[m.name]) {
                        this[`${m.name}Async`](args, call); // answers by itself
                        return;
                    }
                    const got = this[m.name](...args);
                    call.return_value(out.length
                        ? new GLib.Variant(`(${out.join('')})`, out.length === 1 ? [got] : got) : null);
                } catch (e) {
                    console.error(e);
                    call.return_dbus_error('org.gnome.gjs.JSError.Error', `${e.message}`);
                }
            };
        }
        return guard;
    }

    // Most recently used first. (Also programs without a .desktop file, which
    // lookup_app() doesn't know.)
    _open() {
        return this._system.get_running().filter(a => a.get_n_windows() > 0);
    }

    Apps() {
        const front = Shell.WindowTracker.get_default().focus_app;
        const apps = this._open();
        return [front?.get_id() ?? '', apps.map(a => [a.get_id(), a.get_name()])];
    }

    Icon(id) {
        return this._png(this._open().find(a => a.get_id() === id), ICON_SIZE);
    }

    _png(app, size) {
        const icon = app?.get_icon();
        const theme = new St.IconTheme();
        const file = icon && theme.lookup_by_gicon(
            icon, size, St.IconLookupFlags.FORCE_SIZE)?.get_filename();
        if (!file)
            return new Uint8Array();
        const pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_size(file, size, size);
        return pixbuf.save_to_bufferv('png', [], [])[1];
    }

    // Like clicking the app in the dock.
    Activate(id) {
        const window = this._open().find(a => a.get_id() === id)?.get_windows()[0];
        if (window)
            this._toFront(window);
    }

    _toFront(window) {
        this._putAway = [];
        this._seen.delete(window);
        // A fresh time, or GNOME takes it for an app stealing the focus.
        Main.activateWindow(window, global.display.get_current_time_roundtrip());
        this._fillFront();
    }

    Launcher() {
        Main.overview.showApps();
    }

    // The same apps as GNOME's own app grid.
    Library() {
        return this._system.get_installed()
            .filter(a => a.should_show())
            .map(a => [a.get_id(), a.get_display_name()]);
    }

    LibraryIcon(id) {
        return this._png(this._system.lookup_app(id), LIBRARY_ICON_SIZE);
    }

    Open(id) {
        const app = this._system.lookup_app(id);
        const window = app?.get_windows()[0];
        if (window) {
            this._toFront(window);
        } else {
            app?.activate_full(-1, global.display.get_current_time_roundtrip());
            Main.overview.hide();
        }
    }

    // Like dragging the front window to the top of the screen. GNOME remembers
    // the old size.
    Fill() {
        const w = global.display.focus_window;
        if (!w?.can_maximize() || w.is_fullscreen())
            return [false, false];
        const full = isFull(w);
        setFull(w, !full);
        return [true, !full];
    }

    // Plain GNOME only shows a dock in the overview, so there is none to hide.
    _dock() {
        const dock = DOCKS.map(d => Main.extensionManager.lookup(d)).find(e => e?.state === 1);
        return dock?.stateObj.getSettings(DOCK_SETTINGS);
    }

    Dock() {
        const s = this._dock();
        return [!!s, !!s && !s.get_boolean('dock-fixed')];
    }

    HideDock(hide) {
        const s = this._dock();
        if (!s)
            return;
        // What the user had, on the disk: we may not be the one to put it back.
        const note = GLib.build_filenamev([GLib.get_user_state_dir(), 'duohelper-dock-was.json']);
        const keys = ['autohide', 'intellihide'];
        if (hide) {
            if (!GLib.file_test(note, GLib.FileTest.EXISTS)) {
                GLib.mkdir_with_parents(GLib.get_user_state_dir(), 0o700);
                GLib.file_set_contents(note, JSON.stringify(
                    Object.fromEntries(keys.map(k => [k, s.get_user_value(k)?.unpack() ?? null]))));
            }
            // Always, not only when a window is in its way.
            s.set_boolean('autohide', true);
            s.set_boolean('intellihide', false);
        }
        s.set_boolean('dock-fixed', !hide);
        if (!hide && GLib.file_test(note, GLib.FileTest.EXISTS)) {
            let had = {};
            try {
                had = JSON.parse(new TextDecoder().decode(GLib.file_get_contents(note)[1]));
            } catch (e) {
                console.error(e);
            }
            keys.forEach(k => typeof had[k] === 'boolean' ? s.set_boolean(k, had[k]) : s.reset(k));
            GLib.unlink(note);
        }
    }

    Focus() {
        const w = global.display.focus_window;
        const r = w?.get_frame_rect();
        const [x, y] = global.get_pointer();
        // Set while a Wayland app (or the shell itself) has a text field focused.
        const textInput = !!Main.inputMethod?.currentFocus;
        // Overview search, password dialogs...
        const inShell = global.stage.key_focus !== null;
        return [w?.get_pid() ?? 0, textInput, inShell, [x, y],
            r ? [r.x, r.y, r.width, r.height] : [0, 0, 0, 0]];
    }

    // The same ones as Alt+Tab, the one used last first.
    _all() {
        const all = global.display.get_tab_list(Meta.TabList.NORMAL_ALL, null).map(root);
        return all.filter((w, i) => w && all.indexOf(w) === i);
    }

    _find(n) {
        return this._all().find(w => w.get_stable_sequence() === n);
    }

    Windows() {
        const tracker = Shell.WindowTracker.get_default();
        return this._all().map(w => [w.get_stable_sequence(),
            tracker.get_window_app(w)?.get_id() ?? '', w.get_title() ?? '', w.minimized]);
    }

    Front() {
        const w = root(global.display.focus_window);
        if (!w)
            return ['', 0, false];
        const app = Shell.WindowTracker.get_default().get_window_app(w);
        return [app?.get_id() ?? '', w.get_stable_sequence(), !isFull(w) && !w.is_fullscreen()];
    }

    Show(n) {
        const w = this._find(n);
        if (w)
            this._toFront(w);
    }

    // Like its X: an app with unsaved work asks first.
    Close(n) {
        this._find(n)?.delete(global.display.get_current_time_roundtrip());
    }

    Minimize() {
        const w = root(global.display.focus_window);
        if (!w?.can_minimize())
            return false;
        w.minimize();
        return true;
    }

    // Like Ctrl and a click in the dock.
    NewWindow(id) {
        const app = this._open().find(a => a.get_id() === id);
        if (app?.can_open_new_window())
            app.open_new_window(-1);
    }

    Desktop(only) {
        const here = global.workspace_manager.get_active_workspace();
        const open = this._all().filter(w => !w.minimized && w.located_on_workspace(here));
        const back = this._putAway.filter(w => this._tucked.has(w) && this._all().includes(w));
        if (!open.length && back.length) {
            if (!only) {
                [...back].reverse().forEach(w => w.unminimize());
                this._toFront(back[0]);
                this._tidy();
            }
            return !only ? false : true;
        }
        open.forEach(w => {
            w.minimize();
            this._tucked.add(w);
        });
        this._putAway = open;
        return true;
    }

    // Forgets the windows that are open again: they are the user's own business.
    _tidy() {
        const all = this._all();
        this._tucked.forEach(w => (all.includes(w) && w.minimized) || this._tucked.delete(w));
    }

    Follow(posture) {
        this._setPosture(posture);
        this._tidy();
        this._fillFront();
    }

    _setPosture(posture) {
        if (posture === this._posture)
            return;
        this._posture = posture;
        const all = this._all();
        for (const w of this._filled.keys()) {
            if (all.includes(w) && isFull(w))
                setFull(w, false);
        }
        this._filled.clear();
        this._seen = new WeakSet();
        if (posture === 'away')
            this._untuck();
    }

    _untuck() {
        this._tidy();
        this._tucked.forEach(w => w.unminimize());
        this._tucked.clear();
        this._putAway = [];
    }

    _fillFront() {
        const w = this._posture === 'folded' ? root(global.display.focus_window) : null;
        // Not dialogs and games.
        if (!w?.can_maximize() || w.minimized || w.is_fullscreen() || this._seen.has(w))
            return;
        this._seen.add(w);
        if (!isFull(w)) {
            this._filled.set(w, w.get_frame_rect());
            setFull(w, true);
        }
    }

    // How much bigger than its pixels everything is drawn now.
    Scale() {
        return St.ThemeContext.get_for_stage(global.stage).scale_factor;
    }

    // Called just before the screen becomes the phone's. GNOME moves windows that
    // don't fit there, and doesn't move them back.
    Remember() {
        if (homes && this._timer) {
            // A phone is back before the windows were.
            GLib.source_remove(this._timer);
            this._timer = 0;
            return;
        }
        homes ??= {
            screen: [global.screen_width, global.screen_height],
            windows: this._all().filter(w => !w.minimized).map(w => {
                const ours = this._filled.get(w);
                return [w, ours ?? w.get_frame_rect(), !ours && isFull(w)];
            }),
        };
    }

    _screenIs([width, height]) {
        return global.screen_width === width && global.screen_height === height;
    }

    // Called once the normal screens are back, but GNOME may not know yet.
    Home() {
        if (!homes || this._timer)
            return;
        // A few times: an app may still be getting used to its size and scaling,
        // and only takes the exact old one after that.
        let tries = 0, times = 5;
        this._timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 250, () => {
            if (!this._screenIs(homes.screen) && ++tries < 20)
                return GLib.SOURCE_CONTINUE;
            this._goHome();
            if (--times)
                return GLib.SOURCE_CONTINUE;
            this._timer = 0;
            homes = null;
            return GLib.SOURCE_REMOVE;
        });
    }

    _goHome() {
        this._untuck();
        const all = this._all();
        for (const [w, r, full] of homes.windows) {
            if (!all.includes(w) || w.minimized)
                continue;
            this._filled.delete(w);
            const now = w.get_frame_rect();
            if (isFull(w) !== full)
                setFull(w, full);
            else if (!full && !now.equal(r))
                w.move_resize_frame(false, r.x, r.y, r.width, r.height);
        }
    }

    KeyAsync([keysym, held, times], invocation) {
        this._inTurn(invocation, () => this._press(keysym, held, times));
    }

    // Keys wait for what is still being typed.
    _inTurn(invocation, work) {
        const mine = (this._typing ?? Promise.resolve()).then(() => this._keyboard && work())
            .catch(e => console.error(e, 'DuoHelper: a key')).then(() => {
                invocation.return_value(null);
                if (this._typing === mine)
                    this._typing = null;
            });
        this._typing = mine;
    }

    // held: 1 Shift, 2 Control, 4 Alt, 8 Super.
    _press(keysym, held, times) {
        const press = (key, down) => this._keyboard.notify_keyval(GLib.get_monotonic_time(), key,
            down ? Clutter.KeyState.PRESSED : Clutter.KeyState.RELEASED);
        this._holding(held, () => {
            for (let i = 0; i < Math.min(times, 100); i++) {
                press(keysym, true);
                press(keysym, false);
            }
        });
    }

    _holding(held, then) {
        const press = (key, down) => this._keyboard.notify_keyval(GLib.get_monotonic_time(), key,
            down ? Clutter.KeyState.PRESSED : Clutter.KeyState.RELEASED);
        const all = [Clutter.KEY_Shift_L, Clutter.KEY_Control_L, Clutter.KEY_Alt_L, Clutter.KEY_Super_L]
            .filter((_, i) => held & 1 << i);
        all.forEach(k => press(k, true));
        then();
        all.reverse().forEach(k => press(k, false));
    }

    // The phone as a trackpad: see remote.rs.
    Remote(what, x, y, n) {
        const time = GLib.get_monotonic_time();
        const mouse = this._mouse;
        const button = (b, down) => mouse.notify_button(time,
            [Clutter.BUTTON_PRIMARY, Clutter.BUTTON_SECONDARY, Clutter.BUTTON_MIDDLE][b],
            down ? Clutter.ButtonState.PRESSED : Clutter.ButtonState.RELEASED);
        const now = global.get_current_time();
        switch (what) {
        case 'move': this._moveBy(mouse, time, x, y); break;
        case 'button': button(n, x > 0); break;
        case 'click':
            this._holding(n >> 8, () => {
                button(n & 0xff, true);
                button(n & 0xff, false);
            });
            break;
        case 'scroll': this._scroll(mouse, time, x, y); break;
        case 'zoom':
            this._holding(2, () => mouse.notify_discrete_scroll(time,
                y > 0 ? Clutter.ScrollDirection.UP : Clutter.ScrollDirection.DOWN, Clutter.ScrollSource.WHEEL));
            break;
        case 'media':
            for (const state of [Clutter.KeyState.PRESSED, Clutter.KeyState.RELEASED])
                this._keyboard.notify_key(time, n, state);
            break;
        case 'overview': Main.overview.toggle(); break;
        case 'search':
            Main.overview.show();
            break;
        case 'desktop':
            global.workspace_manager.get_active_workspace()
                .get_neighbor(x > 0 ? Meta.MotionDirection.RIGHT : Meta.MotionDirection.LEFT).activate(now);
            break;
        case 'notifications': Main.panel.toggleCalendar(); break;
        }
    }

    // Points: on X11 a big screen has two pixels to one. GNOME is a little behind
    // with where the pointer is, so while it moves we count on ourselves.
    _moveBy(mouse, time, dx, dy) {
        const k = (Meta.is_wayland_compositor?.() ?? true) ? 1 : this.Scale();
        const [px, py] = time - (this._movedAt ?? 0) < 150000 ? this._at : global.get_pointer();
        const [x, y] = [px + dx * k, py + dy * k];
        const all = Main.layoutManager.monitors;
        const on = (m, a, b) => a >= m.x && a < m.x + m.width && b >= m.y && b < m.y + m.height;
        const m = all.find(o => on(o, x, y)) ?? all.find(o => on(o, px, py)) ?? Main.layoutManager.primaryMonitor;
        // Next to all screens: the edge of the one it was on.
        this._at = [Math.clamp(x, m.x, m.x + m.width - 1), Math.clamp(y, m.y, m.y + m.height - 1)];
        this._movedAt = time;
        mouse.notify_absolute_motion(time, ...this._at);
    }

    _scroll(mouse, time, x, y) {
        if ((Meta.is_wayland_compositor?.() ?? true)) {
            mouse.notify_scroll_continuous(time, -x, -y, Clutter.ScrollSource.FINGER, Clutter.ScrollFinishFlags.NONE);
            return;
        }
        // X11 only has the clicks of a wheel.
        const D = Clutter.ScrollDirection;
        this._rolled ??= [0, 0];
        [[x, D.LEFT, D.RIGHT], [y, D.UP, D.DOWN]].forEach(([by, back, on], i) => {
            this._rolled[i] += by;
            for (; Math.abs(this._rolled[i]) >= WHEEL; this._rolled[i] -= Math.sign(this._rolled[i]) * WHEEL)
                mouse.notify_discrete_scroll(time, this._rolled[i] > 0 ? back : on, Clutter.ScrollSource.WHEEL);
        });
    }

    TypeAsync([text], invocation) {
        this._inTurn(invocation, async () => {
            if (Meta.is_wayland_compositor?.() ?? true) {
                // There a key can only be one that the keyboard has.
                for (const part of text.match(/[\n -~]+|[^\n -~]+/g) ?? []) {
                    await this._wait(SPARE); // keys take a moment, a text doesn't
                    if (!this._keyboard)
                        return;
                    if (part > '~' && Main.inputMethod?.currentFocus)
                        Main.inputMethod.commit(part);
                    else if (part > '~')
                        this.Paste(part, false);
                    else
                        [...part].forEach(c => this._press(c === '\n' ? Clutter.KEY_Return : c.charCodeAt(0), 0, 1));
                }
                await this._wait(SPARE);
                return;
            }
            for (const c of text) {
                const keysym = c === '\n' ? Clutter.KEY_Return : Clutter.unicode_to_keysym(c.codePointAt(0));
                if (c > '~')
                    await this._spareKey(keysym);
                else
                    this._press(keysym, 0, 1);
            }
        });
    }

    // On X11 a letter that the keyboard doesn't have gets one of five spare keys.
    // Apps need a moment to read what it means now, and miss the first letter on
    // each. Every key is taken twice before the next one, so ten keys that mean
    // nothing go first: F26 to F35.
    async _spareKey(keysym) {
        const first = spared ? [] : Array.from({length: 10}, (_, i) => 0xffd7 + i);
        spared = true;
        for (const k of [...first, keysym]) {
            await this._wait(SPARE);
            if (!this._keyboard)
                return;
            this._press(k, 0, 1);
            await this._wait(SPARE);
        }
    }

    _wait(ms) {
        return new Promise(done => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
            done();
            return GLib.SOURCE_REMOVE;
        }));
    }

    // Through the clipboard, which gets back what it had a moment later.
    Paste(text, terminal) {
        const type = Meta.SelectionType.SELECTION_CLIPBOARD;
        const selection = global.display.get_selection();
        const clipboard = St.Clipboard.get_default();
        const put = () => {
            if (this._pasted.wait)
                GLib.source_remove(this._pasted.wait);
            this._pasted.wait = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1500, () => {
                this._pasted.wait = 0;
                this._giveBack();
                return GLib.SOURCE_REMOVE;
            });
            const ours = Meta.SelectionSourceMemory.new('text/plain;charset=utf-8',
                new GLib.Bytes(new TextEncoder().encode(text)));
            this._pasted.ours = ours;
            selection.set_owner(type, ours);
            // Terminal only offers to paste once it has heard that there is text.
            GLib.timeout_add(GLib.PRIORITY_DEFAULT, 120, () => {
                if (this._pasted?.ours === ours)
                    terminal ? this._press(Clutter.KEY_V, 3, 1) : this._press(Clutter.KEY_v, 2, 1);
                return GLib.SOURCE_REMOVE;
            });
        };
        if (this._pasted) { // it has something of someone's already
            put();
            return;
        }
        const has = clipboard.get_mimetypes(St.ClipboardType.CLIPBOARD);
        // Copied files first: as text they are only their names.
        const kind = ['x-special/gnome-copied-files', 'image/png', 'text/plain;charset=utf-8', 'UTF8_STRING', 'text/plain'].find(m => has.includes(m));
        const then = had => {
            this._pasted = {};
            put();
            const changed = selection.connect('owner-changed', (_, t, owner) => {
                // Someone copied something meanwhile.
                if (t === type && owner !== this._pasted?.ours)
                    had = null;
            });
            this._giveBack = () => {
                const {ours, wait} = this._pasted;
                if (wait)
                    GLib.source_remove(wait);
                selection.disconnect(changed);
                this._giveBack = this._pasted = null;
                if (had?.length)
                    clipboard.set_content(St.ClipboardType.CLIPBOARD, kind, new GLib.Bytes(had));
                else
                    selection.unset_owner(type, ours); // if it still is
            };
        };
        if (kind)
            clipboard.get_content(St.ClipboardType.CLIPBOARD, kind, 
                // Copied: GNOME frees them right after this, whatever we keep.
                (_, bytes) => then(bytes ? Uint8Array.from(bytes.toArray()) : null));
        else
            then(null);
    }

    // The main screen and its windows, front to back. In pixels.
    Room() {
        const box = r => [r.x, r.y, r.width, r.height];
        const i = Main.layoutManager.primaryIndex;
        const here = global.workspace_manager.get_active_workspace();
        const seen = global.get_window_actors().map(a => a.meta_window)
            .filter(w => !w.minimized && w.showing_on_its_workspace() && w.located_on_workspace(here)).reverse();
        const all = this._all();
        const mine = seen.filter(w => all.includes(w) && w.get_monitor() === i);
        const front = seen.indexOf(mine[0]);
        const {POPUP_MENU, DROPDOWN_MENU, COMBO, MENU, DIALOG, MODAL_DIALOG} = Meta.WindowType;
        const popups = seen.slice(0, Math.max(front, 0)).filter(w =>
            [POPUP_MENU, DROPDOWN_MENU, COMBO, MENU, DIALOG, MODAL_DIALOG].includes(w.get_window_type()));
        return [box(Main.layoutManager.monitors[i]), box(Main.layoutManager.getWorkAreaForMonitor(i)),
            mine.map(w => [w.get_stable_sequence(), box(w.get_frame_rect()), isFull(w) || w.is_fullscreen(),
                w.allows_move() || isFull(w), w.allows_resize() || w.can_maximize()]),
            popups.map(w => box(w.get_frame_rect()))];
    }

    Place(n, [x, y, width, height]) {
        const w = this._find(n);
        if (!w)
            return [x, y, width, height];
        this._filled.delete(w);
        this._seen.add(w);
        if (isFull(w))
            setFull(w, false);
        w.move_resize_frame(true, x, y, width, height);
        // A Wayland app only answers later.
        if (w.get_client_type() !== Meta.WindowClientType.X11)
            return [x, y, width, height];
        let r = w.get_frame_rect();
        if (r.x !== x || r.y !== y) {
            // One whose size goes in steps, like a terminal, only got the size.
            w.move_frame(true, x, y);
            r = w.get_frame_rect();
        }
        return [r.x, r.y, r.width, r.height];
    }

    Maximize(n) {
        const w = this._find(n);
        if (w?.can_maximize())
            setFull(w, true);
    }

    // Where a window goes when it is let go, as on the Mac.
    Outline([x, y, width, height]) {
        if (!width) {
            this._outline?.hide();
            return;
        }
        const k = this.Scale();
        if (!this._outline) {
            this._outline = new St.Widget({reactive: false});
            Main.uiGroup.add_child(this._outline);
        }
        this._outline.style = 'border: 3px solid rgba(255,255,255,0.9); border-radius: 14px; background-color: rgba(255,255,255,0.12);';
        this._outline.set_position(x + 6 * k, y + 6 * k);
        this._outline.set_size(width - 12 * k, height - 12 * k);
        this._outline.show();
    }

    // The menu GNOME shows now: of a title bar, the desktop, the Dock, the top bar.
    _openMenu() {
        const all = Main.layoutManager.uiGroup.get_children().map(a => a._delegate);
        return all.filter(m => m instanceof PopupMenu.PopupMenu && m.isOpen).pop();
    }

    _icons() {
        return Object.entries(Main.panel.statusArea).filter(([key, b]) => !OWN.includes(key) && b?.menu &&
            b.mapped && b.width > 4);
    }

    // As the phone gets them: a section's items as if they were in the menu itself.
    _items(menu) {
        return menu._getMenuItems().flatMap(i => i instanceof PopupMenu.PopupMenuSection
            ? this._items(i) : i.visible ? [i] : []);
    }

    // What we can do with an app: what its own file offers (New Window...), and
    // what a title bar does.
    _appRows(pid) {
        const app = this._appOf(pid);
        const windows = app?.get_windows() ?? [];
        const w = windows[0];
        if (!w)
            return [];
        const now = () => global.display.get_current_time_roundtrip();
        const info = app.app_info;
        const offered = info?.list_actions() ?? [];
        const rows = offered.map(a => ({t: info.get_action_name(a), on: true, act: () => app.launch_action(a, now(), -1)}));
        if (!offered.includes('new-window') && app.can_open_new_window())
            rows.unshift({t: 'New Window', on: true, act: () => app.open_new_window(-1)});
        rows.push({},
            {t: 'Minimize', on: w.can_minimize(), act: () => w.minimize()},
            {t: 'Close Window', on: w.can_close(), act: () => w.delete(now())},
            {},
            {t: `Quit ${app.get_name()}`, on: true, act: () => app.request_quit()});
        return rows;
    }

    _appOf(pid) {
        return this._open().find(a => a.get_pids().includes(pid)) ??
            this._open().find(a => a.get_windows().some(w => w.get_pid() === pid));
    }

    // 0: the one in front, also while a menu has the focus.
    App(pid) {
        pid ||= (global.display.focus_window ?? this._all()[0])?.get_pid() ?? 0;
        return [pid, this._appOf(pid)?.get_name() ?? ''];
    }

    // 'open/2/1' is the second row of the third row's menu in the open one.
    _rows(id) {
        const parts = id.split('/');
        const from = parts.shift();
        if (from === 'app') {
            const rows = this._appRows(Number(parts.shift()));
            return parts.length ? null : rows;
        }
        // These names can have a slash themselves.
        const icon = from === 'icon' && this._icons().find(([key]) => `${id}/`.startsWith(`icon/${key}/`));
        if (icon)
            parts.splice(0, icon[0].split('/').length);
        let menu = icon ? icon[1].menu : from === 'open' ? this._openMenu() : null;
        for (const n of parts)
            menu = menu && this._items(menu)[n]?.menu;
        if (!menu?._getMenuItems)
            return null;
        return this._items(menu).map(i => i instanceof PopupMenu.PopupSeparatorMenuItem ? {} : {
            t: i.label?.text ?? '',
            on: i.sensitive,
            mark: [PopupMenu.Ornament.CHECK, PopupMenu.Ornament.DOT].includes(i._ornament) || i.state === true,
            sub: !!i.menu,
            act: () => {
                // The items of an app's icon want a real click for its time.
                if (i._dbusItem && !Clutter.get_current_event())
                    i._dbusItem.handleEvent('clicked', GLib.Variant.new('i', 0), global.display.get_current_time_roundtrip());
                else
                    i.activate(Clutter.get_current_event());
            },
        });
    }

    MenuRows(id) {
        return JSON.stringify(this._rows(id) ?? []);
    }

    MenuPress(id, title) {
        const icon = this._icons().find(([key]) => id === `icon/${key}`)?.[1];
        if (icon) {
            icon.menu.toggle();
            return true;
        }
        const at = id.lastIndexOf('/');
        const row = this._rows(id.slice(0, at))?.[id.slice(at + 1)];
        if (!row?.on || row.t !== title)
            return false;
        row.act();
        return true;
    }

    MenuClose() {
        this._openMenu()?.close();
    }

    // As it is on the screen, but without what is behind it. Only windows can be
    // painted apart; an effect has a picture of anything it is on.
    async _drawn(actor) {
        const effect = new Clutter.DesaturateEffect({factor: 0});
        actor.add_effect(effect);
        try {
            let painted, timer;
            await new Promise(done => {
                painted = global.stage.connect('after-paint', () => effect.get_texture() && done());
                timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 500, () => {
                    timer = 0;
                    done();
                    return GLib.SOURCE_REMOVE;
                });
            });
            global.stage.disconnect(painted);
            if (timer)
                GLib.source_remove(timer);
            const texture = effect.get_texture();
            return await this._encode(texture, texture.get_width(), texture.get_height());
        } finally {
            actor.remove_effect(effect);
        }
    }

    async IconsAsync(_, invocation) {
        const all = [];
        for (const [key, b] of this._icons()) {
            try {
                const actor = b.get_first_child() ?? b;
                const png = await this._drawn(actor);
                const i = b._indicator;
                all.push({
                    app: key,
                    name: i?.title || i?.accessibleName || b.accessible_name || i?.id || key,
                    program: i?._commandLine ?? '',
                    png: GLib.base64_encode(png),
                    w: actor.width / St.ThemeContext.get_for_stage(global.stage).scale_factor,
                    h: actor.height / St.ThemeContext.get_for_stage(global.stage).scale_factor,
                    x: b.get_transformed_position()[0],
                });
            } catch (e) {
                console.error(e, `DuoHelper: no picture of ${key}`);
            }
        }
        all.sort((a, b) => a.x - b.x);
        invocation.return_value(new GLib.Variant('(s)', [JSON.stringify(all)]));
    }

    // What is in the window, also where another one covers it. 0: the wallpaper.
    async PictureAsync([n, side], invocation) {
        let png = new Uint8Array();
        try {
            png = await (n ? this._look(this._find(n), side) : this._wallpaper(side));
        } catch (e) {
            console.error(e, 'DuoHelper: no picture');
        }
        invocation.return_value(new GLib.Variant('(ay)', [png]));
    }

    async _look(w, side) {
        const actor = w?.get_compositor_private();
        const texture = actor?.paint_to_content(null)?.get_texture();
        if (!texture)
            return new Uint8Array();
        // Without the shadow around it.
        const [all, seen] = [w.get_buffer_rect(), w.get_frame_rect()];
        const k = Math.min(1, side / Math.max(seen.width, seen.height));
        const [width, height] = [seen.width * k, seen.height * k].map(v => Math.max(1, Math.round(v)));
        const ctx = Clutter.get_default_backend().get_cogl_context();
        const small = Cogl.Texture2D.new_with_size(ctx, width, height);
        const fb = Cogl.Offscreen.new_with_texture(small);
        fb.orthographic(0, 0, width, height, -1, 1);
        const paint = Cogl.Pipeline.new(ctx);
        paint.set_layer_texture(0, texture);
        paint.set_layer_filters(0, Cogl.PipelineFilter.LINEAR_MIPMAP_LINEAR, Cogl.PipelineFilter.LINEAR);
        const [left, top] = [(seen.x - all.x) / all.width, (seen.y - all.y) / all.height];
        fb.draw_textured_rectangle(paint, 0, 0, width, height,
            left, top, left + seen.width / all.width, top + seen.height / all.height);
        fb.flush();
        return this._encode(small, width, height);
    }

    async _encode(texture, width, height) {
        const out = Gio.MemoryOutputStream.new_resizable();
        await new Promise((done, failed) => Shell.Screenshot.composite_to_stream(
            texture, 0, 0, width, height, 1, null, 0, 0, 1, out, (_, r) => {
                try {
                    done(Shell.Screenshot.composite_to_stream_finish(r));
                } catch (e) {
                    failed(e);
                }
            }));
        out.close(null);
        return out.steal_as_bytes().toArray();
    }

    // From its file: with windows open, GNOME doesn't have it by itself.
    async _wallpaper(side) {
        const [sw, sh] = [global.screen_width, global.screen_height];
        const k = Math.min(1, side / Math.max(sw, sh));
        const [width, height] = [Math.round(sw * k), Math.round(sh * k)];
        const settings = new Gio.Settings({schema_id: 'org.gnome.desktop.background'});
        const dark = St.Settings.get().color_scheme === St.SystemColorScheme.PREFER_DARK;
        const file = Gio.File.new_for_uri(settings.get_string(dark ? 'picture-uri-dark' : 'picture-uri'));
        const [kind, w, h] = GdkPixbuf.Pixbuf.get_file_info(file.get_path() ?? '');
        let picture;
        if (kind) {
            const cover = Math.max(width / w, height / h);
            const [bw, bh] = [Math.ceil(w * cover), Math.ceil(h * cover)];
            const big = await new Promise((done, failed) => GdkPixbuf.Pixbuf.new_from_stream_at_scale_async(
                file.read(null), bw, bh, false, null, (_, r) => {
                    try {
                        done(GdkPixbuf.Pixbuf.new_from_stream_finish(r));
                    } catch (e) {
                        failed(e);
                    }
                }));
            picture = big.new_subpixbuf((bw - width) >> 1, (bh - height) >> 1, width, height);
        } else {
            // A plain color, or a slide show.
            picture = GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, false, 8, width, height);
            const color = parseInt(settings.get_string('primary-color').slice(1, 7), 16);
            picture.fill((color << 8 | 0xff) >>> 0);
        }
        return picture.save_to_bufferv('png', [], [])[1];
    }
}
