// Liftoff's optional Hyprland plugin: tells the overview how far the fingers
// have moved while a swipe is still going on. Everything visual is in the shell.

#include <chrono>
#include <cmath>
#include <cstdlib>
#include <stdexcept>
#include <algorithm>
#include <optional>
#include <string_view>

extern "C" {
#include <lauxlib.h>
#include <lua.h>
}

#include <wayland-server-core.h>

#include <hyprland/src/Compositor.hpp>
#include <hyprland/src/config/ConfigValue.hpp>
#include <hyprland/src/desktop/state/FocusState.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#include <hyprland/src/keybinds/Manager.hpp>
#include <hyprland/src/layout/space/Space.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/managers/SeatManager.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopManager.hpp>
#include <hyprland/src/managers/eventLoop/EventLoopTimer.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/managers/input/trackpad/TrackpadGestures.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/protocols/ForeignToplevelWlr.hpp>

#include "Closed.hpp"
#include "Hotkey.hpp"
#include "Swipe.hpp"

static HANDLE              g_handle = nullptr;
static CSwipe              g_swipe;
static uint32_t            g_boundFingers = 0; // 0 while no gesture of ours is registered
static CHyprSignalListener g_onBegin, g_onUpdate, g_onEnd, g_onKey, g_onButton, g_onClose;
static CBox                g_area;          // where the overview is, set while it is open
static uint32_t            g_heldButtons = 0; // Super + button presses we kept, as bits
static std::optional<uint32_t> g_heldKey; // a key press we kept, so its release is ours too

static uint64_t now() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

static void post(std::string&& event, std::string&& data = "") {
    if (const auto& sock = IPC::Socket2::sock())
        sock->postEvent({.event = std::move(event), .data = std::move(data)});
}

static void send(std::string&& data) {
    post("liftoffswipe", std::move(data));
}

class CLiftoffGesture : public ITrackpadGesture {
  public:
    CLiftoffGesture() = default;

    // A config reload throws every gesture away, ours included.
    ~CLiftoffGesture() override {
        g_boundFingers = 0;
    }

    void begin(const STrackpadGestureBegin& e) override {
        ITrackpadGesture::begin(e);
        send(CSwipe::started());
        m_first = true;
    }

    void update(const STrackpadGestureUpdate& e) override {
        if (!e.swipe)
            return;
        send(CSwipe::moved((m_first ? g_swipe.travelled() : e.swipe->delta.y) * e.scale, e.swipe->timeMs));
        m_first = false;
    }

    void end(const STrackpadGestureEnd& e) override {
        send(CSwipe::finished(!e.swipe || e.swipe->cancelled, e.swipe ? e.swipe->timeMs : 0));
    }

  private:
    bool m_first = false;
};

// What this key does here, with the modifiers that are down; null for nothing.
static const Keybinds::SBindMetadata* boundTo(uint32_t keycode, auto&& wanted) {
    const auto keyboard = g_pSeatManager ? g_pSeatManager->m_keyboard.lock() : nullptr;
    const auto state    = keyboard ? (keyboard->m_xkbSymState ? keyboard->m_xkbSymState : keyboard->m_xkbState) : nullptr;
    if (!state || !Keybinds::mgr())
        return nullptr;

    const auto code = keycode + 8; // evdev to xkb
    const auto sym  = xkb_keysym_to_lower(xkb_state_key_get_one_sym(state, code));
    const auto mods = keyboard->getModifiers() & ~(Input::HL_MODIFIER_CAPS | Input::HL_MODIFIER_MOD2);
    for (const auto& bind : Keybinds::mgr()->registry().binds()) {
        if (!bind || !bind->enabled() || bind->modifierMask() != mods || !wanted(bind->metadata()))
            continue;
        if (std::ranges::any_of(bind->keys(), [&](const auto& key) {
                return !key.isMod() && ((key.keysym() && xkb_keysym_to_lower(*key.keysym()) == sym) || (key.keycode() && *key.keycode() == code));
            }))
            return &bind->metadata();
    }
    return nullptr;
}

// Is this whatever key closes a window here? Super + W, unless it was changed.
static bool closesWindow(uint32_t keycode) {
    return boundTo(keycode, [](const auto& m) { return m.handler == "HL.Dispatcher(close)"; });
}

// Or one that moves a window to a workspace, Super + Shift + a number: which one?
static int movesWindow(uint32_t keycode) {
    const auto* m = boundTo(keycode, [](const auto& m) { return m.description && moveSlot(*m.description); });
    return m ? moveSlot(*m->description) : 0;
}

static void unbind() {
    if (g_boundFingers && g_pTrackpadGestures)
        (void)g_pTrackpadGestures->removeGesture(g_boundFingers, TRACKPAD_GESTURE_DIR_UP, Input::HL_MODIFIER_NONE, 1.F, false);
    g_boundFingers = 0;
    g_swipe.setFingers(0);
}

// hl.plugin.liftoff.bind(fingers) -> true, or nil and the reason
static int luaBind(lua_State* L) {
    const double n = luaL_checknumber(L, 1);
    if (n != std::floor(n) || n < 3 || n > 5)
        return luaL_error(L, "liftoff.bind: fingers must be 3, 4 or 5");

    unbind();
    const auto fingers = static_cast<uint32_t>(n);
    // Whatever had the swipe makes way; often nothing did. Unsetting it in the
    // config would put an error on the screen in that case, even inside pcall.
    (void)g_pTrackpadGestures->removeGesture(fingers, TRACKPAD_GESTURE_DIR_UP, Input::HL_MODIFIER_NONE, 1.F, false);
    const auto added   = g_pTrackpadGestures->addGesture(makeUnique<CLiftoffGesture>(), fingers, TRACKPAD_GESTURE_DIR_UP, Input::HL_MODIFIER_NONE, 1.F, false);
    if (!added) {
        lua_pushnil(L);
        lua_pushstring(L, added.error().c_str());
        return 2;
    }

    g_boundFingers = fingers;
    g_swipe.setFingers(fingers);
    lua_pushboolean(L, true);
    return 1;
}

// hl.plugin.liftoff.set_open(open, x, y, w, h), renewed by the shell while the
// overview is up, with the part of the screen it takes
static int luaSetOpen(lua_State* L) {
    g_area = CBox{luaL_optnumber(L, 2, 0), luaL_optnumber(L, 3, 0), luaL_optnumber(L, 4, 0), luaL_optnumber(L, 5, 0)};
    g_swipe.setOpen(lua_toboolean(L, 1), now());
    // Says that place() is there, and whether a split may go either way whatever
    // the shape of the tile. Without preserve_split Hyprland picks that itself.
    if (lua_toboolean(L, 1)) {
        static auto PRESERVE = CConfigValue<Config::INTEGER>("dwindle:preserve_split");
        static auto SMART    = CConfigValue<Config::INTEGER>("dwindle:smart_split");
        post("liftoffplaces", *PRESERVE || *SMART ? "any" : "long");
    }
    return 0;
}

static PHLWINDOW windowAt(const char* address) {
    const auto wanted = std::strtoull(address, nullptr, 16);
    for (const auto& w : Desktop::windowState()->windows()) {
        if (reinterpret_cast<uintptr_t>(w.get()) == wanted)
            return Desktop::View::validMapped(w) ? w : nullptr;
    }
    return nullptr;
}

// hl.plugin.liftoff.place(window, onto, side) -> whether it did. Both are tiled on
// one workspace already; the first gives up its tile and takes the l, r, u or d
// half of the other's. Dwindle only: other layouts have no such halves.
static int luaPlace(lua_State* L) {
    const auto        window = windowAt(luaL_checkstring(L, 1)), onto = windowAt(luaL_checkstring(L, 2));
    const std::string side   = luaL_checkstring(L, 3);
    lua_pushboolean(L, false);
    if (!window || !onto || (side != "l" && side != "r" && side != "u" && side != "d"))
        return 1;

    const auto target = window->layoutTarget(), other = onto->layoutTarget();
    if (!target || !other || target == other || target->floating() || other->floating())
        return 1;
    const auto space = target->space();
    if (!space || space != other->space() || !space->workspace() || Fullscreen::controller()->hasFullscreen(space->workspace(), std::nullopt))
        return 1;
    if (!space->layoutMsg("preselect " + side))
        return 1;

    space->remove(target);
    // Where the other is once it has the room back, so that it is the one split.
    space->move(target, other->position().middle());
    (void)space->layoutMsg("preselect none"); // not left for the next window, if this one could not be tiled
    post("liftoffplaced"); // Hyprland has no event for this

    lua_pop(L, 1);
    lua_pushboolean(L, true);
    return 1;
}

// hl.plugin.liftoff.no_focus(), for a workspace with nothing on it. Hyprland gives
// the keyboard back to the last window, even one that is out of sight.
static int luaNoFocus(lua_State* L) {
    if (const auto& focus = Desktop::focusState())
        focus->resetWindowFocus();
    return 0;
}

// The shell can ask for a picture of a window that closed a moment ago, not having
// heard yet. Hyprland, up to 0.57, no longer knows the window then and does not
// answer, and the whole shell goes down as it gives that picture back. So a closed
// window stays until every program has given back its handle for it, which takes
// milliseconds, and a picture of it is simply refused.
static CClosed<PHLWINDOW>  g_closed;
static SP<CEventLoopTimer> g_tidy;
static constexpr auto      TIDY = std::chrono::milliseconds(10);

static bool hasHandle(const PHLWINDOW& window) {
    struct SLook {
        const PHLWINDOW& window;
        bool             found = false;
    } look{window};
    wl_client* client = nullptr;
    wl_client_for_each(client, wl_display_get_client_list(g_pCompositor->m_wlDisplay)) {
        wl_client_for_each_resource(
            client,
            [](wl_resource* resource, void* data) {
                auto& look = *static_cast<SLook*>(data);
                look.found = std::string_view{wl_resource_get_class(resource)} == "zwlr_foreign_toplevel_handle_v1" && wl_resource_get_user_data(resource) &&
                    PROTO::foreignToplevelWlr->windowFromHandleResource(resource) == look.window;
                return look.found ? WL_ITERATOR_STOP : WL_ITERATOR_CONTINUE;
            },
            &look);
        if (look.found)
            return true;
    }
    return false;
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    g_handle      = handle;
    g_heldButtons = 0; // these can outlive an unload
    g_heldKey.reset();

    // Built for another Hyprland, the structs may not line up. Refuse to load
    // rather than bring the desktop down; the overview works without us.
    if (std::string{__hyprland_api_get_hash()} != __hyprland_api_get_client_hash())
        throw std::runtime_error("[liftoff] built for a different Hyprland, rebuild it");

    if (!HyprlandAPI::addLuaFunction(handle, "liftoff", "bind", luaBind) || !HyprlandAPI::addLuaFunction(handle, "liftoff", "set_open", luaSetOpen) ||
        !HyprlandAPI::addLuaFunction(handle, "liftoff", "no_focus", luaNoFocus) || !HyprlandAPI::addLuaFunction(handle, "liftoff", "place", luaPlace))
        throw std::runtime_error("[liftoff] could not register its Lua functions");

    auto& swipe = Event::bus()->m_events.gesture.swipe;

    g_onBegin = swipe.begin.listen([](const IPointer::SSwipeBeginEvent& e, Event::SCallbackInfo& info) {
        if (g_swipe.begin(e.fingers, now()).claim)
            info.cancelled = true;
    });
    g_onUpdate = swipe.update.listen([](const IPointer::SSwipeUpdateEvent& e, Event::SCallbackInfo& info) {
        auto r = g_swipe.update(e.delta.x, e.delta.y, e.timeMs);
        if (r.claim)
            info.cancelled = true;
        if (r.message)
            send(std::move(*r.message));
    });
    g_onEnd = swipe.end.listen([](const IPointer::SSwipeEndEvent& e, Event::SCallbackInfo& info) {
        auto r = g_swipe.end(e.cancelled, e.timeMs);
        if (r.claim)
            info.cancelled = true;
        if (r.message)
            send(std::move(*r.message));
    });

    // These would close or move the window the overview was opened from, unseen.
    // While the overview is up they are about the one under the pointer instead.
    g_onKey = Event::bus()->m_events.input.keyboard.key.listen([](const IKeyboard::SKeyEvent& e, Event::SCallbackInfo& info) {
        if (e.state == WL_KEYBOARD_KEY_STATE_RELEASED) {
            if (g_heldKey != e.keycode)
                return;
            g_heldKey.reset();
            info.cancelled = true;
        } else if (e.state == WL_KEYBOARD_KEY_STATE_PRESSED && g_swipe.isOpen(now())) {
            const int slot = movesWindow(e.keycode);
            if (!slot && !closesWindow(e.keycode))
                return;
            g_heldKey      = e.keycode;
            info.cancelled = true;
            if (slot)
                post("liftoffmove", std::to_string(slot));
            else
                post("liftoffclear");
        }
    });

    // Super + drag moves a window on the desktop, and would move one hidden behind
    // the overview. Over the overview it drags what you see; the pointer itself
    // the shell can follow, only the button never gets that far.
    g_onButton = Event::bus()->m_events.input.mouse.button.listen([](const IPointer::SButtonEvent& e, Event::SCallbackInfo& info) {
        constexpr uint32_t LEFT = 0x110, RIGHT = 0x111; // BTN_LEFT, BTN_RIGHT
        if (e.button != LEFT && e.button != RIGHT)
            return;
        const uint32_t bit = e.button == LEFT ? 1 : 2;
        if (e.state == WL_POINTER_BUTTON_STATE_RELEASED) {
            if (!(g_heldButtons & bit))
                return;
            g_heldButtons &= ~bit;
        } else {
            const auto mods = g_pInputManager->getModsFromAllKBs() & ~(Input::HL_MODIFIER_CAPS | Input::HL_MODIFIER_MOD2);
            if (!g_swipe.isOpen(now()) || mods != Input::HL_MODIFIER_META || !g_area.containsPoint(g_pInputManager->getMouseCoordsInternal()))
                return;
            g_heldButtons |= bit;
        }
        info.cancelled = true;
        if (e.button == LEFT)
            post("liftoffgrab", e.state == WL_POINTER_BUTTON_STATE_RELEASED ? "0" : "1");
    });

    g_tidy = makeShared<CEventLoopTimer>(
        std::nullopt,
        [](SP<CEventLoopTimer> self, void*) {
            if (g_closed.tidy(now(), hasHandle))
                self->updateTimeout(TIDY);
        },
        nullptr);
    g_pEventLoopManager->addTimer(g_tidy);
    g_onClose = Event::bus()->m_events.window.close.listen([](PHLWINDOW window) {
        g_closed.keep(window, now());
        if (!g_tidy->armed())
            g_tidy->updateTimeout(TIDY);
    });

    return {.name = "liftoff", .description = "Lets the Liftoff overview follow your fingers", .author = "itskaitou", .version = "0.1.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    g_onBegin.reset();
    g_onUpdate.reset();
    g_onEnd.reset();
    g_onKey.reset();
    g_onButton.reset();
    g_onClose.reset();
    // Their code goes away with this library, so they cannot stay registered.
    unbind();
    if (g_pEventLoopManager)
        g_pEventLoopManager->removeTimer(g_tidy);
    g_tidy.reset();
    g_closed.clear();
}
