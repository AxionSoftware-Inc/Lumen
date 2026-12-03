#pragma once

#include "tbe/core/Element.hpp"

#include <cstdint>
#include <string>

namespace tbe::core {

/// High-level engineering discipline boundary separating BIM domains.
enum class Discipline {
    Architecture,
    Structure,
    Mep,
    Analysis,
    Annotation,
};

/// Sub-domain classification for future Mechanical, Electrical and Plumbing modules.
enum class MepDomain {
    Plumbing,
    Hvac,
    Electrical,
};

/// Descriptor contract reserved for MEP routing systems (pipes, ducts, trays).
struct MepSystemDescriptor {
    ElementId id{0};
    std::string name{};
    MepDomain domain{MepDomain::Plumbing};
    double nominal_diameter_meters{0.10};
    double slope_percent{0.0};
};

[[nodiscard]] inline Discipline discipline_for_element(const Element& element) noexcept {
    switch (element.kind()) {
        case ElementKind::Column:
        case ElementKind::Beam:
        case ElementKind::Slab:
            return Discipline::Structure;
        case ElementKind::Wall: {
            const auto disc = element.metadata().find("discipline");
            if (disc != element.metadata().end() &&
                (disc->second.value == "structure" || disc->second.value == "structural")) {
                return Discipline::Structure;
            }
            const auto str_meta = element.metadata().find("structural");
            if (str_meta != element.metadata().end() && str_meta->second.value == "true") {
                return Discipline::Structure;
            }
            return Discipline::Architecture;
        }
        case ElementKind::Level:
            return Discipline::Annotation;
        case ElementKind::Door:
        case ElementKind::Window:
        case ElementKind::Room:
        case ElementKind::Roof:
        case ElementKind::Stair:
            return Discipline::Architecture;
        case ElementKind::Proxy: {
            const auto it = element.metadata().find("discipline");
            if (it != element.metadata().end()) {
                if (it->second.value == "structure" || it->second.value == "structural") {
                    return Discipline::Structure;
                }
                if (it->second.value == "mep") {
                    return Discipline::Mep;
                }
                if (it->second.value == "analysis") {
                    return Discipline::Analysis;
                }
            }
            const auto cat = element.metadata().find("family_category");
            if (cat != element.metadata().end() &&
                (cat->second.value == "column" || cat->second.value == "beam" ||
                 cat->second.value == "structural")) {
                return Discipline::Structure;
            }
            return Discipline::Architecture;
        }
    }
    return Discipline::Architecture;
}

} // namespace tbe::core
