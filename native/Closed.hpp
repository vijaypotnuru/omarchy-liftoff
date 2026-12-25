#pragma once

#include <algorithm>
#include <cstdint>
#include <iterator>
#include <utility>
#include <vector>

// Windows that have closed, kept for as long as somebody may still ask for them.
// For a second at most: a program can forget to say that it no longer will.
template <typename T>
class CClosed {
  public:
    void keep(T window, uint64_t now) {
        m_kept.emplace_back(std::move(window), now);
    }

    // Lets go of those that are not wanted any more. Is one left?
    bool tidy(uint64_t now, auto&& wanted) {
        const auto old = std::ranges::stable_partition(m_kept, [&](const auto& k) { return now - k.second < 1000 && wanted(k.first); });
        // Out of the list first, as the end of one may close another.
        const decltype(m_kept) gone(std::make_move_iterator(old.begin()), std::make_move_iterator(old.end()));
        m_kept.erase(old.begin(), old.end());
        return !m_kept.empty();
    }

    void clear() {
        const auto gone = std::exchange(m_kept, {});
    }

  private:
    std::vector<std::pair<T, uint64_t>> m_kept; // and since when
};
