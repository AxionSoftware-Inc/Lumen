#pragma once

#ifndef _USE_MATH_DEFINES
#define _USE_MATH_DEFINES
#endif
#include <cmath>
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#include "EngineApiTemplates.hpp"
#include "tbe/api/EngineApi.hpp"
#include "BuiltinFamilyMeshes.hpp"

#include "tbe/core/Document.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/core/Units.hpp"

#include <algorithm>
#include <cmath>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::api {

using tbe::core::Document;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::MeshBuffer;
using tbe::core::Point2;
using tbe::core::Project;


inline std::string family_plan_symbol(
    double width_meters,
    double depth_meters,
    std::string_view category,
    std::string_view asset_id = {},
    std::string_view name = {}
) {
    const auto hw = width_meters * 0.5;
    const auto hd = depth_meters * 0.5;
    std::ostringstream svg;
    svg << std::fixed << std::setprecision(4);
    svg << "<svg viewBox=\"" << -hw << ' ' << -hd << ' ' << width_meters << ' ' << depth_meters
        << "\" data-family-category=\"" << category << "\">";

    auto rect = [&](double x0, double y0, double x1, double y1) {
        svg << "<path d=\"M " << x0 << ' ' << y0
            << " L " << x1 << ' ' << y0
            << " L " << x1 << ' ' << y1
            << " L " << x0 << ' ' << y1
            << " Z\"/>";
    };

    auto line = [&](double x0, double y0, double x1, double y1) {
        svg << "<path d=\"M " << x0 << ' ' << y0
            << " L " << x1 << ' ' << y1 << "\"/>";
    };

    auto circle = [&](double cx, double cy, double r, int segments = 16) {
        svg << "<path d=\"";
        for (int i = 0; i < segments; ++i) {
            const auto angle = i * 2.0 * M_PI / segments;
            const auto x = cx + r * std::cos(angle);
            const auto y = cy + r * std::sin(angle);
            if (i == 0) svg << "M " << x << ' ' << y;
            else svg << " L " << x << ' ' << y;
        }
        svg << " Z\"/>";
    };

    auto oval = [&](double cx, double cy, double rx, double ry, int segments = 18) {
        svg << "<path d=\"";
        for (int i = 0; i < segments; ++i) {
            const auto angle = i * 2.0 * M_PI / segments;
            const auto x = cx + rx * std::cos(angle);
            const auto y = cy + ry * std::sin(angle);
            if (i == 0) svg << "M " << x << ' ' << y;
            else svg << " L " << x << ' ' << y;
        }
        svg << " Z\"/>";
    };

    auto rounded_rect = [&](double x0, double y0, double x1, double y1, double r) {
        r = std::min(r, std::min((x1 - x0) * 0.5, (y1 - y0) * 0.5));
        if (r <= 0.005) {
            rect(x0, y0, x1, y1);
            return;
        }
        svg << "<path d=\"M " << x0 + r << ' ' << y0
            << " L " << x1 - r << ' ' << y0
            << " L " << x1 << ' ' << y0 + r
            << " L " << x1 << ' ' << y1 - r
            << " L " << x1 - r << ' ' << y1
            << " L " << x0 + r << ' ' << y1
            << " L " << x0 << ' ' << y1 - r
            << " L " << x0 << ' ' << y0 + r
            << " Z\"/>";
    };

    auto arc = [&](double cx, double cy, double r, double start_angle, double sweep_angle, int segments = 14) {
        svg << "<path d=\"";
        for (int i = 0; i <= segments; ++i) {
            const auto angle = start_angle + sweep_angle * (static_cast<double>(i) / segments);
            const auto x = cx + r * std::cos(angle);
            const auto y = cy + r * std::sin(angle);
            if (i == 0) svg << "M " << x << ' ' << y;
            else svg << " L " << x << ' ' << y;
        }
        svg << "\"/>";
    };

    std::string key;
    for (char c : asset_id) key += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    key += ' ';
    for (char c : name) key += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    key += ' ';
    for (char c : category) key += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));

    if (key.find("sectional") != std::string::npos || (key.find("sofa") != std::string::npos && key.find("-l-") != std::string::npos)) {
        // Architectural Sectional L-Sofa
        const auto cw = width_meters * 0.38;
        const auto main_d = depth_meters * 0.50;
        const auto back_d = std::min(0.22, depth_meters * 0.14);
        const auto arm_w = std::min(0.18, width_meters * 0.08);

        // L-shaped outer perimeter
        svg << "<path d=\"M " << -hw << ' ' << -hd
            << " L " << hw << ' ' << -hd
            << " L " << hw << ' ' << -hd + main_d
            << " L " << -hw + cw << ' ' << -hd + main_d
            << " L " << -hw + cw << ' ' << hd
            << " L " << -hw << ' ' << hd << " Z\"/>";

        rect(-hw, -hd, hw, -hd + back_d);
        rect(-hw, -hd, -hw + arm_w, hd);
        rect(hw - arm_w, -hd, hw, -hd + main_d);
        line(-hw + cw, -hd + back_d, -hw + cw, -hd + main_d);
        const auto mid_x = (-hw + cw + hw - arm_w) * 0.5;
        line(mid_x, -hd + back_d, mid_x, -hd + main_d);
        line(-hw + arm_w, -hd + back_d, -hw + cw, -hd + main_d);
    } else if (key.find("sofa") != std::string::npos || key.find("couch") != std::string::npos || key.find("divan") != std::string::npos) {
        // Straight 3-Seat or 2-Seat Sofa
        const auto back_d = std::min(0.24, depth_meters * 0.26);
        const auto arm_w = std::min(0.18, width_meters * 0.12);
        rounded_rect(-hw, -hd, hw, hd, 0.06);
        rounded_rect(-hw, -hd, hw, -hd + back_d, 0.04);
        rounded_rect(-hw, -hd, -hw + arm_w, hd, 0.04);
        rounded_rect(hw - arm_w, -hd, hw, hd, 0.04);
        const auto seat_x0 = -hw + arm_w;
        const auto seat_x1 = hw - arm_w;
        const auto seat_w = seat_x1 - seat_x0;
        if (width_meters >= 1.7) {
            rounded_rect(seat_x0 + 0.01, -hd + back_d + 0.02, seat_x0 + seat_w / 3.0 - 0.01, hd - 0.02, 0.03);
            rounded_rect(seat_x0 + seat_w / 3.0 + 0.01, -hd + back_d + 0.02, seat_x0 + seat_w * 2.0 / 3.0 - 0.01, hd - 0.02, 0.03);
            rounded_rect(seat_x0 + seat_w * 2.0 / 3.0 + 0.01, -hd + back_d + 0.02, seat_x1 - 0.01, hd - 0.02, 0.03);
        } else {
            rounded_rect(seat_x0 + 0.01, -hd + back_d + 0.02, seat_x0 + seat_w * 0.5 - 0.01, hd - 0.02, 0.03);
            rounded_rect(seat_x0 + seat_w * 0.5 + 0.01, -hd + back_d + 0.02, seat_x1 - 0.01, hd - 0.02, 0.03);
        }
    } else if (key.find("office") != std::string::npos && key.find("chair") != std::string::npos) {
        // Ergonomic Office Task Chair with 5-star castor base
        const auto br = std::min(hw, hd) * 0.95;
        for (int i = 0; i < 5; ++i) {
            const auto a = -M_PI * 0.5 + i * (2.0 * M_PI / 5.0);
            line(0.0, 0.0, br * std::cos(a), br * std::sin(a));
            circle(br * std::cos(a), br * std::sin(a), 0.03, 8);
        }
        circle(0.0, 0.0, 0.06, 12);
        rounded_rect(-hw * 0.65, -hd * 0.35, hw * 0.65, hd * 0.65, 0.08);
        rounded_rect(-hw * 0.58, -hd * 0.85, hw * 0.58, -hd * 0.32, 0.06);
    } else if (key.find("armchair") != std::string::npos || (key.find("chair") != std::string::npos && width_meters >= 0.70 && depth_meters >= 0.70)) {
        // Lounge Armchair
        rounded_rect(-hw, -hd, hw, hd, 0.08);
        const auto arm_w = width_meters * 0.16;
        rounded_rect(-hw, -hd, -hw + arm_w, hd * 0.85, 0.04);
        rounded_rect(hw - arm_w, -hd, hw, hd * 0.85, 0.04);
        rounded_rect(-hw, -hd, hw, -hd + depth_meters * 0.25, 0.04);
        rounded_rect(-hw + arm_w + 0.02, -hd + depth_meters * 0.25 + 0.02, hw - arm_w - 0.02, hd - 0.02, 0.05);
    } else if (key.find("chair") != std::string::npos || key.find("stul") != std::string::npos) {
        // Dining Chair
        const auto front_hw = hw * 0.88;
        const auto back_hw = hw * 0.72;
        svg << "<path d=\"M " << -back_hw << ' ' << -hd + 0.06
            << " L " << back_hw << ' ' << -hd + 0.06
            << " L " << front_hw << ' ' << hd - 0.02
            << " L " << -front_hw << ' ' << hd - 0.02 << " Z\"/>";
        rounded_rect(-hw * 0.82, -hd, hw * 0.82, -hd + depth_meters * 0.15, 0.03);
    } else if (key.find("coffee") != std::string::npos || key.find("jurnal") != std::string::npos) {
        // Capsule Coffee Table
        rounded_rect(-hw, -hd, hw, hd, std::min(hw, hd) * 0.35);
        line(-hw * 0.6, 0.0, hw * 0.6, 0.0);
    } else if (key.find("island") != std::string::npos || (key.find("kitchen") != std::string::npos && key.find("table") != std::string::npos)) {
        // Kitchen Island with Bar Stools
        rounded_rect(-hw, -hd, hw, hd, 0.05);
        const auto bar_y = hd - depth_meters * 0.35;
        line(-hw, bar_y, hw, bar_y);
        const auto stool_r = std::min(0.18, width_meters * 0.10);
        const auto stool_y = hd - stool_r - 0.04;
        const auto stool_spacing = width_meters / 4.0;
        for (int i = 1; i <= 3; ++i) {
            const auto sx = -hw + i * stool_spacing;
            circle(sx, stool_y, stool_r, 16);
            circle(sx, stool_y, stool_r * 0.35, 10);
        }
    } else if (key.find("dining") != std::string::npos && key.find("table") != std::string::npos) {
        // Dining Table with Surrounding Chairs
        const auto in_x = width_meters * 0.08;
        const auto in_y = depth_meters * 0.08;
        rounded_rect(-hw + in_x, -hd + in_y, hw - in_x, hd - in_y, 0.06);
        const auto cw = 0.42;
        const auto cd = 0.36;
        const auto count = width_meters >= 1.8 ? 3 : 2;
        const auto spacing = (width_meters - in_x * 2.0) / (count + 1);
        for (int i = 1; i <= count; ++i) {
            const auto cx = -hw + in_x + i * spacing;
            rounded_rect(cx - cw * 0.5, -hd, cx + cw * 0.5, -hd + cd, 0.04);
            rounded_rect(cx - cw * 0.5, hd - cd, cx + cw * 0.5, hd, 0.04);
        }
        if (depth_meters >= 0.85) {
            rounded_rect(-hw, -cw * 0.5, -hw + cd, cw * 0.5, 0.04);
            rounded_rect(hw - cd, -cw * 0.5, hw, cw * 0.5, 0.04);
        }
    } else if (key.find("nightstand") != std::string::npos || key.find("bedside") != std::string::npos || key.find("tumba") != std::string::npos) {
        // Bedside Nightstand with Lamp
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        line(-hw + 0.03, hd - 0.06, hw - 0.03, hd - 0.06);
        circle(0.0, 0.0, std::min(hw, hd) * 0.42, 16);
        circle(0.0, 0.0, std::min(hw, hd) * 0.15, 10);
    } else if (key.find("bookshelf") != std::string::npos || key.find("kitob") != std::string::npos) {
        // Bookshelf with Shelves & Book Spines
        rect(-hw, -hd, hw, hd);
        line(-hw * 0.33, -hd, -hw * 0.33, hd);
        line(hw * 0.33, -hd, hw * 0.33, hd);
        for (double x = -hw + 0.08; x < hw - 0.08; x += 0.12) {
            line(x, -hd + 0.04, x, hd - 0.04);
        }
        line(-hw * 0.33 + 0.04, -hd + 0.04, -hw * 0.33 + 0.16, hd - 0.04);
    } else if (key.find("wardrobe") != std::string::npos || key.find("closet") != std::string::npos || key.find("garderob") != std::string::npos) {
        // Wardrobe with Hanger Rod & Hangers
        rect(-hw, -hd, hw, hd);
        line(0.0, -hd, 0.0, hd);
        line(-hw + 0.05, 0.0, hw - 0.05, 0.0);
        const auto step = width_meters / 5.0;
        for (int i = 1; i <= 4; ++i) {
            const auto x = -hw + i * step;
            svg << "<path d=\"M " << x - 0.08 << ' ' << 0.08
                << " L " << x << ' ' << -0.04
                << " L " << x + 0.08 << ' ' << 0.08 << " Z\"/>";
        }
    } else if (key.find("storage") != std::string::npos || key.find("cabinet") != std::string::npos || key.find("shkaf") != std::string::npos) {
        // Storage Cabinet with Multi-door Splits
        rect(-hw, -hd, hw, hd);
        const auto door_w = width_meters >= 2.0 ? width_meters / 4.0 : (width_meters >= 1.0 ? width_meters / 2.0 : width_meters);
        for (double x = -hw + door_w; x < hw - 0.05; x += door_w) {
            line(x, -hd, x, hd);
            rect(x - 0.02, hd - 0.06, x + 0.02, hd - 0.02);
        }
    } else if (key.find("bed") != std::string::npos || key.find("karavot") != std::string::npos) {
        // Architectural Bed with Headboard, Pillows & Duvet
        const auto hb_d = std::min(0.14, depth_meters * 0.09);
        rounded_rect(-hw, -hd, hw, hd, 0.06);
        rounded_rect(-hw, -hd, hw, -hd + hb_d, 0.03);
        const auto p_d = std::min(0.42, depth_meters * 0.22);
        const auto p_y0 = -hd + hb_d + 0.05;
        const auto p_y1 = p_y0 + p_d;
        if (width_meters >= 1.35) {
            const auto gap = std::max(0.06, width_meters * 0.05);
            const auto p_w = (width_meters - gap * 3.0) * 0.5;
            rounded_rect(-hw + gap, p_y0, -hw + gap + p_w, p_y1, 0.06);
            line(-hw + gap + p_w * 0.3, p_y0 + p_d * 0.5, -hw + gap + p_w * 0.7, p_y0 + p_d * 0.5);
            rounded_rect(hw - gap - p_w, p_y0, hw - gap, p_y1, 0.06);
            line(hw - gap - p_w * 0.7, p_y0 + p_d * 0.5, hw - gap - p_w * 0.3, p_y0 + p_d * 0.5);
        } else {
            const auto p_w = width_meters * 0.65;
            rounded_rect(-p_w * 0.5, p_y0, p_w * 0.5, p_y1, 0.06);
            line(-p_w * 0.2, p_y0 + p_d * 0.5, p_w * 0.2, p_y0 + p_d * 0.5);
        }
        const auto duvet_y = -hd + depth_meters * 0.58;
        line(-hw, duvet_y, hw, duvet_y);
        line(-hw, duvet_y + 0.05, hw, duvet_y + 0.05);
    } else if (key.find("desk") != std::string::npos) {
        // Office Work Desk with Tucked Chair
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        rounded_rect(hw - 0.40, -hd + 0.05, hw - 0.05, hd - 0.05, 0.03);
        rect(-0.25, -0.15, 0.15, 0.15);
        circle(hw - 0.12, -hd + 0.12, 0.035, 10);
        rounded_rect(-0.24, 0.05, 0.24, hd + 0.18, 0.06);
    } else if (key.find("table") != std::string::npos || key.find("stol") != std::string::npos) {
        // Table
        rounded_rect(-hw, -hd, hw, hd, 0.05);
        rounded_rect(-hw + 0.05, -hd + 0.05, hw - 0.05, hd - 0.05, 0.03);
        line(-hw * 0.6, 0.0, hw * 0.6, 0.0);
    } else if (key.find("toilet") != std::string::npos || key.find("unitaz") != std::string::npos) {
        // Toilet Fixture: Cistern + Oval Bowl + Inner Rim
        const auto tank_d = depth_meters * 0.30;
        const auto tank_y1 = -hd + tank_d;
        rounded_rect(-hw, -hd, hw, tank_y1, 0.04);
        oval(0.0, -hd + tank_d * 0.5, 0.045, 0.025, 12);
        const auto bowl_cy = tank_y1 + (depth_meters - tank_d) * 0.5;
        const auto bowl_rx = hw * 0.88;
        const auto bowl_ry = (depth_meters - tank_d) * 0.5;
        oval(0.0, bowl_cy, bowl_rx, bowl_ry, 20);
        oval(0.0, bowl_cy + 0.02, bowl_rx * 0.60, bowl_ry * 0.70, 16);
        circle(0.0, bowl_cy + bowl_ry * 0.35, 0.035, 10);
    } else if (key.find("bathtub") != std::string::npos || key.find("vanna") != std::string::npos) {
        // Bathtub: Rim + Basin + Drain + Mixer
        rounded_rect(-hw, -hd, hw, hd, 0.05);
        rounded_rect(-hw + 0.08, -hd + 0.08, hw - 0.08, hd - 0.08, 0.16);
        circle(-hw + 0.22, 0.0, 0.04, 12);
        rect(-hw + 0.06, -0.06, -hw + 0.15, 0.06);
    } else if (key.find("vanity") != std::string::npos || key.find("sink") != std::string::npos || key.find("umyvalnik") != std::string::npos) {
        // Vanity Basin & Faucet
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        const auto basin_w = width_meters * 0.60;
        const auto basin_d = depth_meters * 0.58;
        oval(0.0, 0.02, basin_w * 0.5, basin_d * 0.5, 20);
        circle(0.0, 0.02, 0.025, 10);
        rect(-0.02, -hd + 0.03, 0.02, -hd + 0.10);
        line(-0.06, -hd + 0.06, 0.06, -hd + 0.06);
    } else if (key.find("kitchen") != std::string::npos && (key.find("base") != std::string::npos || key.find("cabinet") != std::string::npos)) {
        // Kitchen Base Cabinet with Sink & Cooktop
        rect(-hw, -hd, hw, hd);
        line(-hw, hd - 0.05, hw, hd - 0.05);
        if (width_meters >= 1.6) {
            rounded_rect(-0.55, -0.18, -0.15, 0.18, 0.03);
            rounded_rect(-0.10, -0.18, 0.30, 0.18, 0.03);
            circle(-0.35, 0.0, 0.03, 10);
            circle(0.10, 0.0, 0.03, 10);
            line(-0.125, -0.22, -0.125, -0.10);
        }
        if (width_meters >= 2.0) {
            rounded_rect(0.40, -0.22, 0.95, 0.22, 0.02);
            circle(0.52, -0.11, 0.07, 12);
            circle(0.83, -0.11, 0.08, 12);
            circle(0.52, 0.11, 0.06, 12);
            circle(0.83, 0.11, 0.07, 12);
        }
    } else if (key.find("vehicle") != std::string::npos || key.find("car") != std::string::npos || key.find("sedan") != std::string::npos) {
        // Sedan Car Contour & Cabin
        rounded_rect(-hw * 0.88, -hd, hw * 0.88, hd, 0.25);
        line(-hw * 0.82, -hd + depth_meters * 0.22, hw * 0.82, -hd + depth_meters * 0.22);
        rounded_rect(-hw * 0.75, -hd + depth_meters * 0.24, hw * 0.75, -hd + depth_meters * 0.38, 0.08);
        rect(-hw * 0.70, -hd + depth_meters * 0.38, hw * 0.70, hd - depth_meters * 0.26);
        rounded_rect(-hw * 0.75, hd - depth_meters * 0.26, hw * 0.75, hd - depth_meters * 0.16, 0.08);
        line(-hw * 0.82, hd - depth_meters * 0.12, hw * 0.82, hd - depth_meters * 0.12);
        rounded_rect(-hw, -hd + depth_meters * 0.32, -hw * 0.88, -hd + depth_meters * 0.40, 0.02);
        rounded_rect(hw * 0.88, -hd + depth_meters * 0.32, hw, -hd + depth_meters * 0.40, 0.02);
    } else if (key.find("shower") != std::string::npos || key.find("dush") != std::string::npos) {
        // Shower Tray with Falls & Drain
        const auto tray_in = std::min(width_meters, depth_meters) * 0.08;
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        rounded_rect(-hw + tray_in, -hd + tray_in, hw - tray_in, hd - tray_in, 0.03);
        const auto dr = std::min(width_meters, depth_meters) * 0.08;
        circle(0.0, 0.0, dr, 12);
        line(-hw + tray_in, -hd + tray_in, -dr * 0.7, -dr * 0.7);
        line(hw - tray_in, -hd + tray_in, dr * 0.7, -dr * 0.7);
        line(hw - tray_in, hd - tray_in, dr * 0.7, dr * 0.7);
        line(-hw + tray_in, hd - tray_in, -dr * 0.7, dr * 0.7);
    } else if (key.find("urinal") != std::string::npos || key.find("pissuar") != std::string::npos) {
        rect(-hw * 0.75, -hd, hw * 0.75, -hd + depth_meters * 0.20);
        svg << "<path d=\"M " << -hw * 0.65 << ' ' << -hd + depth_meters * 0.20
            << " L " << hw * 0.65 << ' ' << -hd + depth_meters * 0.20
            << " L " << hw * 0.45 << ' ' << hd
            << " L " << -hw * 0.45 << ' ' << hd << " Z\"/>";
    } else if (key.find("gate") != std::string::npos || key.find("wicket") != std::string::npos || key.find("darvoza") != std::string::npos) {
        // Courtyard Gate / Pedestrian Wicket
        const auto post_w = std::min(0.25, width_meters * 0.15);
        rect(-hw, -hd, -hw + post_w, hd);
        rect(hw - post_w, -hd, hw, hd);
        if (width_meters >= 1.8) {
            const auto leaf_w = (width_meters - post_w * 2.0) * 0.5;
            rect(-hw + post_w, -hd, -hw + post_w + 0.06, -hd + leaf_w);
            arc(-hw + post_w, -hd, leaf_w, 0.0, M_PI * 0.5, 14);
            rect(hw - post_w - 0.06, -hd, hw - post_w, -hd + leaf_w);
            arc(hw - post_w, -hd, leaf_w, M_PI, -M_PI * 0.5, 14);
        } else {
            const auto leaf_w = width_meters - post_w * 2.0;
            rect(-hw + post_w, -hd, -hw + post_w + 0.06, -hd + leaf_w);
            arc(-hw + post_w, -hd, leaf_w, 0.0, M_PI * 0.5, 14);
        }
    } else if (key.find("cooktop") != std::string::npos || key.find("stove") != std::string::npos || key.find("plita") != std::string::npos || key.find("range") != std::string::npos) {
        rounded_rect(-hw * 0.90, -hd * 0.90, hw * 0.90, hd * 0.90, 0.03);
        const auto bx = hw * 0.45;
        const auto by = hd * 0.45;
        circle(-bx, -by, std::min(width_meters, depth_meters) * 0.14, 14);
        circle(bx, -by, std::min(width_meters, depth_meters) * 0.16, 14);
        circle(-bx, by, std::min(width_meters, depth_meters) * 0.12, 14);
        circle(bx, by, std::min(width_meters, depth_meters) * 0.14, 14);
    } else if (key.find("refrigerator") != std::string::npos || key.find("fridge") != std::string::npos || key.find("muzlatgich") != std::string::npos) {
        rect(-hw, -hd, hw, hd);
        line(-hw, hd - 0.09, hw, hd - 0.09);
        line(0.0, hd - 0.09, 0.0, hd);
        rect(-0.06, hd - 0.06, -0.02, hd - 0.01);
        rect(0.02, hd - 0.06, 0.06, hd - 0.01);
        line(-hw * 0.7, -hd + 0.06, hw * 0.7, -hd + 0.06);
        line(-hw * 0.7, -hd + 0.10, hw * 0.7, -hd + 0.10);
    } else if (key.find("washing") != std::string::npos || key.find("washer") != std::string::npos || key.find("laundry") != std::string::npos || key.find("kir yuvish") != std::string::npos) {
        rect(-hw, -hd, hw, hd);
        line(-hw, -hd + depth_meters * 0.18, hw, -hd + depth_meters * 0.18);
        const auto dr = std::min(hw, hd) * 0.65;
        circle(0.0, depth_meters * 0.06, dr, 18);
        circle(0.0, depth_meters * 0.06, dr * 0.65, 14);
    } else if (key.find("hvac") != std::string::npos || key.find("diffuser") != std::string::npos || key.find("vent") != std::string::npos) {
        rect(-hw * 0.5, -hd * 0.5, hw * 0.5, hd * 0.5);
        line(-hw, -hd, hw, hd);
        line(hw, -hd, -hw, hd);
    } else if (key.find("lighting") != std::string::npos || key.find("bollard") != std::string::npos || key.find("chiroq") != std::string::npos || key.find("lamp") != std::string::npos) {
        circle(0.0, 0.0, std::min(hw, hd) * 0.6, 16);
        line(-hw * 0.8, 0.0, hw * 0.8, 0.0);
        line(0.0, -hd * 0.8, 0.0, hd * 0.8);
        line(-hw * 0.5, -hd * 0.5, hw * 0.5, hd * 0.5);
        line(hw * 0.5, -hd * 0.5, -hw * 0.5, hd * 0.5);
    } else if (key.find("column") != std::string::npos) {
        if (key.find("round") != std::string::npos || key.find("circular") != std::string::npos) {
            circle(0.0, 0.0, std::min(hw, hd), 24);
        } else {
            rect(-hw, -hd, hw, hd);
            line(-hw, -hd, hw, hd);
            line(hw, -hd, -hw, hd);
        }
    } else {
        rounded_rect(-hw, -hd, hw, hd, 0.04);
        rounded_rect(-hw * 0.75, -hd * 0.75, hw * 0.75, hd * 0.75, 0.02);
    }

    svg << "</svg>";
    return svg.str();
}

inline std::vector<Point2> make_rectangle_polygon(double min_x, double min_y, double max_x, double max_y) {
    return {
        {.x = min_x, .y = min_y},
        {.x = max_x, .y = min_y},
        {.x = max_x, .y = max_y},
        {.x = min_x, .y = max_y},
    };
}

inline ElementId add_template_builtin_family(
    tbe::core::Document& document,
    std::string_view name,
    std::string_view asset_id,
    std::string_view type_id,
    std::string_view type_name,
    std::string_view category,
    ElementId level_id,
    Point2 position,
    double width_meters,
    double depth_meters,
    double height_meters
) {
    const auto instance_id = document.create_proxy(
        std::string(name), level_id, position, width_meters, depth_meters, height_meters,
        make_family_detailed_mesh(asset_id, position, width_meters, depth_meters, height_meters)
    );
    document.set_element_family_reference(
        instance_id, std::string(asset_id), std::string(name), std::string(type_id),
        std::string(type_name), std::string(category), {}, {}, {},
        family_plan_symbol(width_meters, depth_meters, category, asset_id, name)
    );
    return instance_id;
}



Project make_residential_template(int building_count, int story_count);
Project make_professional_house_template();
Project make_structural_building_template(bool with_infill_walls);
// make_showcase_template_impl: parametric factory for kinds 0,1,2,4,7,8.
// Called from TemplateRegistry.cpp; not part of the public EngineApi surface.
Project make_showcase_template_impl(int template_kind);

} // namespace tbe::api
