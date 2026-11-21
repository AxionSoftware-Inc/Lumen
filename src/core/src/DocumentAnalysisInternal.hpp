#pragma once

#include "tbe/core/Element.hpp"

#include <cmath>
#include <vector>

namespace tbe::core::analysis_internal {

constexpr auto epsilon = 1.0e-9;

inline double line_length(const Line2& line) {
    const auto dx = line.end.x - line.start.x;
    const auto dy = line.end.y - line.start.y;
    return std::sqrt((dx * dx) + (dy * dy));
}

inline bool is_vertical(const Line2& line) {
    return std::abs(line.start.x - line.end.x) < epsilon &&
        std::abs(line.start.y - line.end.y) >= epsilon;
}

inline double polygon_area(const std::vector<Point2>& polygon) {
    auto signed_area = 0.0;
    for (std::size_t index = 0; index < polygon.size(); ++index) {
        const auto& current = polygon[index];
        const auto& next = polygon[(index + 1) % polygon.size()];
        signed_area += (current.x * next.y) - (next.x * current.y);
    }
    return std::abs(signed_area) / 2.0;
}

inline double layered_assembly_total_thickness(const LayeredAssemblyData& assembly) {
    auto total = 0.0;
    for (const auto& layer : assembly.layers) {
        total += layer.thickness_meters;
    }
    return total;
}

inline bool same_point(Point2 first, Point2 second) {
    return std::abs(first.x - second.x) < epsilon &&
        std::abs(first.y - second.y) < epsilon;
}

inline bool cyclic_polygon_equal(const std::vector<Point2>& first, const std::vector<Point2>& second) {
    if (first.size() != second.size()) {
        return false;
    }
    if (first.empty()) {
        return true;
    }
    for (std::size_t offset = 0; offset < second.size(); ++offset) {
        auto matches_forward = true;
        for (std::size_t index = 0; index < first.size(); ++index) {
            if (!same_point(first[index], second[(index + offset) % second.size()])) {
                matches_forward = false;
                break;
            }
        }
        if (matches_forward) {
            return true;
        }
        auto matches_reverse = true;
        for (std::size_t index = 0; index < first.size(); ++index) {
            const auto reverse_index = (offset + second.size() - index) % second.size();
            if (!same_point(first[index], second[reverse_index])) {
                matches_reverse = false;
                break;
            }
        }
        if (matches_reverse) {
            return true;
        }
    }
    return false;
}

} // namespace tbe::core::analysis_internal
