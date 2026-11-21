#pragma once

#include "tbe/core/IfcExchange.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <limits>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace tbe::core {

struct StepEntity {
    int id{};
    std::string type{};
    std::vector<std::string> arguments{};
};

struct Transform3 {
    std::array<std::array<double, 3>, 3> basis{{
        {{1.0, 0.0, 0.0}},
        {{0.0, 1.0, 0.0}},
        {{0.0, 0.0, 1.0}},
    }};
    Point3 origin{};
};

struct Bounds3 {
    Point3 minimum{
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::max(),
        std::numeric_limits<double>::max(),
    };
    Point3 maximum{
        std::numeric_limits<double>::lowest(),
        std::numeric_limits<double>::lowest(),
        std::numeric_limits<double>::lowest(),
    };
    bool valid{};
};

struct RecoveredMesh {
    MeshBuffer mesh{};
    bool exact{true};
    std::string stage{"tessellation"};
};

using GuidIndex = std::unordered_map<std::string, ElementId>;
using LevelIndex = std::vector<std::pair<ElementId, double>>;

inline std::string trim(std::string value) {
    const auto first = std::find_if_not(value.begin(), value.end(), [](unsigned char ch) {
        return std::isspace(ch) != 0;
    });
    const auto last = std::find_if_not(value.rbegin(), value.rend(), [](unsigned char ch) {
        return std::isspace(ch) != 0;
    }).base();
    if (first >= last) return {};
    return std::string(first, last);
}

inline std::vector<std::string> split_step_arguments(std::string_view value) {
    std::vector<std::string> arguments;
    std::size_t start = 0;
    int depth = 0;
    bool quoted = false;
    for (std::size_t index = 0; index < value.size(); ++index) {
        const auto ch = value[index];
        if (ch == '\'') {
            if (index + 1 < value.size() && value[index + 1] == '\'') {
                ++index;
            } else {
                quoted = !quoted;
            }
        } else if (!quoted && ch == '(') {
            ++depth;
        } else if (!quoted && ch == ')') {
            --depth;
        } else if (!quoted && depth == 0 && ch == ',') {
            arguments.push_back(trim(std::string(value.substr(start, index - start))));
            start = index + 1;
        }
    }
    arguments.push_back(trim(std::string(value.substr(start))));
    return arguments;
}

inline std::vector<StepEntity> parse_step_entities(std::string_view contents) {
    std::vector<StepEntity> entities;
    std::size_t cursor = 0;
    while (cursor < contents.size()) {
        const auto hash = contents.find('#', cursor);
        if (hash == std::string_view::npos) break;
        const auto equals = contents.find('=', hash + 1);
        if (equals == std::string_view::npos) break;
        const auto open = contents.find('(', equals + 1);
        if (open == std::string_view::npos) break;
        const auto id_text = trim(std::string(contents.substr(hash + 1, equals - hash - 1)));
        char* end = nullptr;
        const auto id = std::strtol(id_text.c_str(), &end, 10);
        if (end == id_text.c_str()) {
            cursor = open + 1;
            continue;
        }
        auto type = trim(std::string(contents.substr(equals + 1, open - equals - 1)));
        std::size_t close = open + 1;
        int depth = 1;
        bool quoted = false;
        for (; close < contents.size() && depth > 0; ++close) {
            const auto ch = contents[close];
            if (ch == '\'') {
                if (close + 1 < contents.size() && contents[close + 1] == '\'') {
                    ++close;
                } else {
                    quoted = !quoted;
                }
            } else if (!quoted && ch == '(') {
                ++depth;
            } else if (!quoted && ch == ')') {
                --depth;
            }
        }
        if (depth != 0) break;
        entities.push_back(StepEntity{
            .id = static_cast<int>(id),
            .type = std::move(type),
            .arguments = split_step_arguments(contents.substr(open + 1, close - open - 2)),
        });
        cursor = contents.find(';', close);
        if (cursor == std::string_view::npos) break;
        ++cursor;
    }
    return entities;
}

inline std::optional<int> step_reference(const std::string& value) {
    if (value.size() < 2 || value.front() != '#') return std::nullopt;
    char* end = nullptr;
    const auto result = std::strtol(value.c_str() + 1, &end, 10);
    if (end == value.c_str() + 1) return std::nullopt;
    return static_cast<int>(result);
}

inline std::vector<int> references_in(std::string_view value) {
    std::vector<int> result;
    for (std::size_t index = 0; index < value.size(); ++index) {
        if (value[index] != '#') continue;
        const auto start = index + 1;
        auto end = start;
        while (end < value.size() &&
               std::isdigit(static_cast<unsigned char>(value[end])) != 0) {
            ++end;
        }
        if (end == start) continue;
        result.push_back(static_cast<int>(std::strtol(
            std::string(value.substr(start, end - start)).c_str(), nullptr, 10)));
        index = end - 1;
    }
    return result;
}

inline std::optional<double> step_number(std::string_view value) {
    if (value.empty() || value == "$" || value.front() == '.') return std::nullopt;
    const std::string copy(value);
    char* end = nullptr;
    const auto result = std::strtod(copy.c_str(), &end);
    if (end == copy.c_str() || !std::isfinite(result)) return std::nullopt;
    return result;
}

inline std::string step_string(const std::string& value) {
    if (value.size() < 2 || value.front() != '\'' || value.back() != '\'') return {};
    std::string result;
    result.reserve(value.size() - 2);
    for (std::size_t index = 1; index + 1 < value.size(); ++index) {
        if (value[index] == '\'' && index + 2 < value.size() && value[index + 1] == '\'') {
            ++index;
        }
        result.push_back(value[index]);
    }
    return result;
}

inline std::string untyped_value(std::string value) {
    value = trim(std::move(value));
    if (value.empty() || value == "$" || value == "*") return {};
    const auto open = value.find('(');
    if (open != std::string::npos && value.back() == ')') {
        value = trim(value.substr(open + 1, value.size() - open - 2));
    }
    const auto text = step_string(value);
    return text.empty() ? value : text;
}

inline std::string metadata_key_part(std::string value) {
    for (auto& ch : value) {
        if (!std::isalnum(static_cast<unsigned char>(ch)) && ch != '_' && ch != '-') ch = '_';
    }
    while (value.find("__") != std::string::npos) {
        value.replace(value.find("__"), 2, "_");
    }
    if (value.size() > 80) value.resize(80);
    return value.empty() ? std::string{"unnamed"} : value;
}

inline std::vector<std::vector<double>> nested_number_tuples(std::string_view value) {
    std::vector<std::vector<double>> tuples;
    int depth = 0;
    std::size_t tuple_start = std::string_view::npos;
    for (std::size_t index = 0; index < value.size(); ++index) {
        if (value[index] == '(') {
            ++depth;
            if (depth == 2) tuple_start = index + 1;
        } else if (value[index] == ')') {
            if (depth == 2 && tuple_start != std::string_view::npos) {
                const auto parts = split_step_arguments(value.substr(tuple_start, index - tuple_start));
                std::vector<double> tuple;
                tuple.reserve(parts.size());
                bool valid = true;
                for (const auto& part : parts) {
                    const auto number = step_number(part);
                    if (!number.has_value()) {
                        valid = false;
                        break;
                    }
                    tuple.push_back(*number);
                }
                if (valid && !tuple.empty()) tuples.push_back(std::move(tuple));
                tuple_start = std::string_view::npos;
            }
            --depth;
        }
    }
    return tuples;
}

inline std::vector<std::vector<int>> nested_integer_tuples(std::string_view value) {
    std::vector<std::vector<int>> result;
    for (const auto& tuple : nested_number_tuples(value)) {
        std::vector<int> converted;
        converted.reserve(tuple.size());
        bool valid = true;
        for (const auto number : tuple) {
            const auto rounded = std::llround(number);
            if (std::abs(number - static_cast<double>(rounded)) > 1.0e-8 ||
                rounded < 1 || rounded > std::numeric_limits<int>::max()) {
                valid = false;
                break;
            }
            converted.push_back(static_cast<int>(rounded));
        }
        if (valid) result.push_back(std::move(converted));
    }
    return result;
}

inline std::vector<int> integer_list(std::string_view value) {
    if (value.size() >= 2 && value.front() == '(' && value.back() == ')') {
        value = value.substr(1, value.size() - 2);
    }
    std::vector<int> result;
    for (const auto& part : split_step_arguments(value)) {
        const auto number = step_number(part);
        if (!number.has_value()) continue;
        const auto rounded = std::llround(*number);
        if (rounded >= 1 && rounded <= std::numeric_limits<int>::max()) {
            result.push_back(static_cast<int>(rounded));
        }
    }
    return result;
}

inline Point3 add(Point3 left, Point3 right) {
    return {left.x + right.x, left.y + right.y, left.z + right.z};
}

inline Point3 subtract(Point3 left, Point3 right) {
    return {left.x - right.x, left.y - right.y, left.z - right.z};
}

inline Point3 scale(Point3 point, double factor) {
    return {point.x * factor, point.y * factor, point.z * factor};
}

inline double dot(Point3 left, Point3 right) {
    return left.x * right.x + left.y * right.y + left.z * right.z;
}

inline Point3 cross(Point3 left, Point3 right) {
    return {
        left.y * right.z - left.z * right.y,
        left.z * right.x - left.x * right.z,
        left.x * right.y - left.y * right.x,
    };
}

inline Point3 normalize(Point3 point, Point3 fallback) {
    const auto length = std::sqrt(dot(point, point));
    if (length <= 1.0e-12) return fallback;
    return scale(point, 1.0 / length);
}

inline Point3 transform_vector(const Transform3& transform, Point3 point) {
    return {
        transform.basis[0][0] * point.x + transform.basis[0][1] * point.y + transform.basis[0][2] * point.z,
        transform.basis[1][0] * point.x + transform.basis[1][1] * point.y + transform.basis[1][2] * point.z,
        transform.basis[2][0] * point.x + transform.basis[2][1] * point.y + transform.basis[2][2] * point.z,
    };
}

inline Point3 transform_point(const Transform3& transform, Point3 point) {
    return add(transform_vector(transform, point), transform.origin);
}

inline Transform3 compose(const Transform3& left, const Transform3& right) {
    Transform3 result;
    for (std::size_t row = 0; row < 3; ++row) {
        for (std::size_t column = 0; column < 3; ++column) {
            result.basis[row][column] =
                left.basis[row][0] * right.basis[0][column] +
                left.basis[row][1] * right.basis[1][column] +
                left.basis[row][2] * right.basis[2][column];
        }
    }
    result.origin = transform_point(left, right.origin);
    return result;
}

inline std::optional<Point3> cartesian_point(
    int id,
    const std::unordered_map<int, StepEntity>& entities
) {
    const auto found = entities.find(id);
    if (found == entities.end() || found->second.type != "IFCCARTESIANPOINT" ||
        found->second.arguments.empty()) return std::nullopt;
    auto raw = found->second.arguments.front();
    if (raw.size() >= 2 && raw.front() == '(' && raw.back() == ')') {
        raw = raw.substr(1, raw.size() - 2);
    }
    const auto parts = split_step_arguments(raw);
    if (parts.size() < 2) return std::nullopt;
    return Point3{
        step_number(parts[0]).value_or(0.0),
        step_number(parts[1]).value_or(0.0),
        parts.size() > 2 ? step_number(parts[2]).value_or(0.0) : 0.0,
    };
}

inline std::optional<Point3> direction(
    int id,
    const std::unordered_map<int, StepEntity>& entities
) {
    const auto found = entities.find(id);
    if (found == entities.end() || found->second.type != "IFCDIRECTION" ||
        found->second.arguments.empty()) return std::nullopt;
    auto raw = found->second.arguments.front();
    if (raw.size() >= 2 && raw.front() == '(' && raw.back() == ')') {
        raw = raw.substr(1, raw.size() - 2);
    }
    const auto parts = split_step_arguments(raw);
    if (parts.size() < 2) return std::nullopt;
    return Point3{
        step_number(parts[0]).value_or(0.0),
        step_number(parts[1]).value_or(0.0),
        parts.size() > 2 ? step_number(parts[2]).value_or(0.0) : 0.0,
    };
}

inline Transform3 placement_transform(
    int id,
    const std::unordered_map<int, StepEntity>& entities,
    std::unordered_map<int, Transform3>& cache,
    std::unordered_set<int>& guard
) {
    if (const auto cached = cache.find(id); cached != cache.end()) return cached->second;
    if (!guard.insert(id).second) return {};
    const auto found = entities.find(id);
    if (found == entities.end()) {
        guard.erase(id);
        return {};
    }
    Transform3 result;
    const auto& entity = found->second;
    if (entity.type == "IFCLOCALPLACEMENT" && entity.arguments.size() > 1) {
        if (const auto parent = step_reference(entity.arguments[0]); parent.has_value()) {
            result = placement_transform(*parent, entities, cache, guard);
        }
        if (const auto relative = step_reference(entity.arguments[1]); relative.has_value()) {
            result = compose(result, placement_transform(*relative, entities, cache, guard));
        }
    } else if (entity.type == "IFCAXIS2PLACEMENT3D" ||
               entity.type == "IFCAXIS2PLACEMENT2D") {
        if (!entity.arguments.empty()) {
            if (const auto location = step_reference(entity.arguments[0]); location.has_value()) {
                result.origin = cartesian_point(*location, entities).value_or(Point3{});
            }
        }
        auto x = Point3{1.0, 0.0, 0.0};
        auto z = Point3{0.0, 0.0, 1.0};
        if (entity.type == "IFCAXIS2PLACEMENT3D") {
            if (entity.arguments.size() > 1) {
                if (const auto axis = step_reference(entity.arguments[1]); axis.has_value()) {
                    z = direction(*axis, entities).value_or(z);
                }
            }
            if (entity.arguments.size() > 2) {
                if (const auto ref = step_reference(entity.arguments[2]); ref.has_value()) {
                    x = direction(*ref, entities).value_or(x);
                }
            }
        } else if (entity.arguments.size() > 1) {
            if (const auto ref = step_reference(entity.arguments[1]); ref.has_value()) {
                x = direction(*ref, entities).value_or(x);
                x.z = 0.0;
            }
        }
        z = normalize(z, {0.0, 0.0, 1.0});
        x = normalize(subtract(x, scale(z, dot(x, z))), {1.0, 0.0, 0.0});
        const auto y = normalize(cross(z, x), {0.0, 1.0, 0.0});
        result.basis = {{{x.x, y.x, z.x}, {x.y, y.y, z.y}, {x.z, y.z, z.z}}};
    }
    guard.erase(id);
    cache[id] = result;
    return result;
}

inline double length_scale(const std::vector<StepEntity>& entities) {
    for (const auto& entity : entities) {
        if (entity.type != "IFCSIUNIT" || entity.arguments.size() < 4) continue;
        if (entity.arguments[1].find("LENGTHUNIT") == std::string::npos) continue;
        const auto& prefix = entity.arguments[2];
        if (prefix.find("MILLI") != std::string::npos) return 0.001;
        if (prefix.find("CENTI") != std::string::npos) return 0.01;
        if (prefix.find("DECI") != std::string::npos) return 0.1;
        if (prefix.find("KILO") != std::string::npos) return 1000.0;
        if (prefix.find("MICRO") != std::string::npos) return 0.000001;
        return 1.0;
    }
    return 1.0;
}

} // namespace tbe::core
