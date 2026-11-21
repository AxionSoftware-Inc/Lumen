#pragma once

#include "tbe/api/EngineApi.hpp"
#include "tbe/core/Command.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/core/StressModel.hpp"

#include <chrono>
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <future>
#include <iostream>
#include <numeric>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <psapi.h>
#pragma comment(lib, "psapi.lib")
#elif defined(__unix__) || defined(__APPLE__)
#include <sys/resource.h>
#endif

namespace tbe::cli {

inline std::vector<double> sorted_room_areas(const tbe::core::Document& document, const std::vector<tbe::core::ElementId>& room_ids) {
    std::vector<double> areas;
    areas.reserve(room_ids.size());
    for (const auto room_id : room_ids) {
        const auto* room = document.find_ptr(room_id)->room();
        if (room != nullptr) {
            areas.push_back(room->centerline_area_square_meters);
        }
    }
    std::sort(areas.begin(), areas.end());
    return areas;
}

inline std::vector<double> sorted_room_interior_areas(const tbe::core::Document& document, const std::vector<tbe::core::ElementId>& room_ids) {
    std::vector<double> areas;
    areas.reserve(room_ids.size());
    for (const auto room_id : room_ids) {
        const auto* room = document.find_ptr(room_id)->room();
        if (room != nullptr) {
            areas.push_back(room->interior_area_square_meters);
        }
    }
    std::sort(areas.begin(), areas.end());
    return areas;
}

inline void print_areas(const std::string& label, const std::vector<double>& areas) {
    std::cout << label;
    for (std::size_t index = 0; index < areas.size(); ++index) {
        if (index != 0) {
            std::cout << ", ";
        }
        std::cout << areas[index];
    }
    std::cout << '\n';
}

inline void print_ids(const std::string& label, const std::vector<tbe::core::ElementId>& ids) {
    std::cout << label;
    for (std::size_t index = 0; index < ids.size(); ++index) {
        if (index != 0) {
            std::cout << ", ";
        }
        std::cout << ids[index];
    }
    std::cout << '\n';
}

template <typename Fn>
inline double measure_ms(Fn&& fn) {
    const auto start = std::chrono::steady_clock::now();
    std::forward<Fn>(fn)();
    const auto end = std::chrono::steady_clock::now();
    return std::chrono::duration<double, std::milli>(end - start).count();
}

inline std::uint64_t resident_memory_bytes() {
#if defined(_WIN32)
    PROCESS_MEMORY_COUNTERS counters{};
    counters.cb = sizeof(counters);
    if (GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters)) != 0) {
        return static_cast<std::uint64_t>(counters.WorkingSetSize);
    }
    return 0;
#elif defined(__APPLE__)
    struct rusage usage{};
    if (getrusage(RUSAGE_SELF, &usage) == 0) return static_cast<std::uint64_t>(usage.ru_maxrss);
    return 0;
#elif defined(__unix__)
    struct rusage usage{};
    if (getrusage(RUSAGE_SELF, &usage) == 0) return static_cast<std::uint64_t>(usage.ru_maxrss) * 1024ULL;
    return 0;
#else
    return 0;
#endif
}

} // namespace tbe::cli
