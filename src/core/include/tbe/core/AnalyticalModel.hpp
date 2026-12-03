#pragma once

#include "tbe/core/Element.hpp"

#include <vector>

namespace tbe::core {

/// Finite-element / frame analysis node derived from physical BIM members.
struct AnalyticalNode {
    ElementId node_id{0};
    Point3 position{};
    bool is_support{false};
};

enum class AnalyticalMemberKind {
    Column,
    Beam,
    StructuralWall,
    StructuralSlab,
};

/// 1D/2D structural analytical member connecting resolved [AnalyticalNode] endpoints.
struct AnalyticalMember {
    ElementId element_id{0};
    AnalyticalMemberKind kind{AnalyticalMemberKind::Beam};
    ElementId start_node_id{0};
    ElementId end_node_id{0};
    double length_meters{0.0};
    double width_meters{0.0};
    double depth_or_height_meters{0.0};
    ElementId material_id{0};
};

/// Lightweight analytical graph ready for future sparse FEA / solver engines.
struct AnalyticalModelSnapshot {
    std::vector<AnalyticalNode> nodes{};
    std::vector<AnalyticalMember> members{};
};

} // namespace tbe::core
