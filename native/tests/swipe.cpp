#include "../Closed.hpp"
#include "../Hotkey.hpp"
#include "../Swipe.hpp"
#include <cstdio>
#include <memory>
static int bad = 0, n = 0;
#define OK(x) do { ++n; if (!(x)) { ++bad; std::printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #x); } } while (0)
int main() {
    { CSwipe s; s.setFingers(3); // closed: hands off everything
      OK(!s.begin(3, 100).claim); auto u = s.update(0, -40, 1); OK(!u.claim && !u.message); s.update(3, -2.5, 2); OK(s.travelled() == -42.5); auto e = s.end(false, 2); OK(!e.claim && !e.message); }
    { CSwipe s; s.setFingers(3); s.setOpen(true, 100); // open: down is claimed and streamed
      OK(s.begin(3, 200).claim); auto a = s.update(0, 3, 1); OK(a.claim && !a.message);
      auto b = s.update(1, 5, 2); OK(b.claim && b.message == "begin");
      OK(s.update(0, 12.5, 3).message == "update,-20.500,3"); OK(s.update(0, -4, 4).message == "update,4.000,4");
      OK(s.update(0, 0, 5).message == "update,0.000,5");
      auto e = s.end(false, 9); OK(e.claim && e.message == "end,0,9"); OK(!s.end(false, 10).claim); }
    { CSwipe s; s.setFingers(3); s.setOpen(true, 0); // sideways: swallowed, silent, and stays so
      s.begin(3, 1); auto a = s.update(20, 2, 1); OK(a.claim && !a.message); OK(!s.update(0, 90, 2).message); auto e = s.end(false, 3); OK(e.claim && !e.message); }
    { CSwipe s; s.setFingers(3); s.setOpen(true, 0); // other finger counts pass
      OK(!s.begin(4, 1).claim); OK(!s.update(0, 50, 1).claim); }
    { CSwipe s; s.setOpen(true, 0); OK(!s.begin(0, 1).claim); OK(!s.begin(3, 1).claim); } // nothing bound
    { CSwipe s; s.setFingers(3); s.setOpen(true, 1000); // lease: a dead shell gives swipes back
      OK(s.begin(3, 5999).claim); s.end(false, 1); OK(!s.begin(3, 6000).claim); s.setOpen(true, 6000); OK(s.begin(3, 7000).claim); }
    { CSwipe s; s.setFingers(3); s.setOpen(true, 0); // closing mid-swipe still finishes that swipe
      s.begin(3, 1); s.update(0, 10, 1); s.setOpen(false, 2); OK(s.update(0, 10, 2).message == "update,-20.000,2"); OK(s.end(true, 3).message == "end,1,3"); OK(!s.begin(3, 4).claim); }
    OK(moveSlot("Move window to workspace 4") == 4); OK(moveSlot("Move window silently to workspace 1") == 1); OK(moveSlot("Move window to workspace 10") == 10);
    for (auto s : {"", "Move window to workspace ", "Move window to workspace 0", "Move window to workspace 11", "Move window to workspace 4 ", "Switch to workspace 4", "Move window to scratchpad", "Move window silently", "Move workspace to left monitor"}) OK(!moveSlot(s));
    const auto yes = [](const auto&) { return true; }; const auto no = [](const auto&) { return false; };
    { CClosed<std::shared_ptr<int>> c; auto a = std::make_shared<int>(1), b = std::make_shared<int>(2); std::weak_ptr<int> wa = a, wb = b; // a closed window stays while it is wanted
      OK(!c.tidy(0, yes)); c.keep(std::move(a), 100); c.keep(std::move(b), 100); OK(c.tidy(110, yes)); OK(!wa.expired() && !wb.expired());
      OK(c.tidy(120, [](const auto& w) { return *w == 2; })); OK(wa.expired() && !wb.expired()); OK(!c.tidy(130, no)); OK(wb.expired()); }
    { CClosed<std::shared_ptr<int>> c; auto a = std::make_shared<int>(1); std::weak_ptr<int> wa = a; c.keep(std::move(a), 100); // but for a second at most
      OK(c.tidy(1099, yes)); OK(!wa.expired()); OK(!c.tidy(1100, yes)); OK(wa.expired()); }
    { CClosed<std::shared_ptr<int>> c; auto b = std::make_shared<int>(2); std::weak_ptr<int> wb = b; // the end of one may close another
      c.keep(std::shared_ptr<int>(new int(1), [&](int* i) { delete i; c.keep(std::move(b), 110); }), 100); c.tidy(110, no); OK(!wb.expired()); OK(c.tidy(120, yes)); c.clear(); OK(wb.expired()); OK(!c.tidy(130, yes)); }
    std::printf("%d checks, %d failed\n", n, bad);
    return bad != 0;
}
