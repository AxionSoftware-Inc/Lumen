#pragma once

#include "tbe/api/EngineApi.hpp"
#include "tbe/core/Document.hpp"
#include "tbe/core/Element.hpp"
#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/core/Units.hpp"
#include "tbe/core/JobSystem.hpp"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <map>
#include <memory>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

namespace tbe::api::detail {

inline ElementIdDTO to_id(tbe::core::ElementId id) {
    return ElementIdDTO{.value = id};
}

inline Vec2 to_vec2(tbe::core::Point2 point) {
    return Vec2{.x = point.x, .y = point.y};
}

inline std::vector<Vec2> to_vec2_list(const std::vector<tbe::core::Point2>& points) {
    std::vector<Vec2> values;
    values.reserve(points.size());
    for (const auto& point : points) {
        values.push_back(to_vec2(point));
    }
    return values;
}

inline Vec3 to_vec3(tbe::core::Point3 point) {
    return Vec3{.x = point.x, .y = point.y, .z = point.z};
}

inline AABB3D make_bounds3d(const std::vector<Vec3>& positions) {
    AABB3D bounds{};
    if (positions.empty()) {
        return bounds;
    }
    bounds.min = bounds.max = positions.front();
    for (const auto& point : positions) {
        bounds.min.x = std::min(bounds.min.x, point.x);
        bounds.min.y = std::min(bounds.min.y, point.y);
        bounds.min.z = std::min(bounds.min.z, point.z);
        bounds.max.x = std::max(bounds.max.x, point.x);
        bounds.max.y = std::max(bounds.max.y, point.y);
        bounds.max.z = std::max(bounds.max.z, point.z);
    }
    return bounds;
}

inline bool is_finite_vec3(Vec3 point) {
    return std::isfinite(point.x) && std::isfinite(point.y) && std::isfinite(point.z);
}

inline double safe_value(double value) {
    return std::isfinite(value) ? value : 0.0;
}

inline std::string escape_json(std::string_view value) {
    std::string escaped;
    escaped.reserve(value.size());
    for (const auto character : value) {
        switch (character) {
        case '\\': escaped += "\\\\"; break;
        case '"': escaped += "\\\""; break;
        case '\b': escaped += "\\b"; break;
        case '\f': escaped += "\\f"; break;
        case '\n': escaped += "\\n"; break;
        case '\r': escaped += "\\r"; break;
        case '\t': escaped += "\\t"; break;
        default:
            if (static_cast<unsigned char>(character) < 0x20) {
                escaped += "\\u00";
                const auto value_byte = static_cast<unsigned char>(character);
                const char* digits = "0123456789abcdef";
                escaped.push_back(digits[(value_byte >> 4) & 0x0f]);
                escaped.push_back(digits[value_byte & 0x0f]);
            } else {
                escaped.push_back(character);
            }
            break;
        }
    }
    return escaped;
}

inline std::string api_kind_name(ApiElementKind kind) {
    switch (kind) {
    case ApiElementKind::Level: return "Level";
    case ApiElementKind::Wall: return "Wall";
    case ApiElementKind::Door: return "Door";
    case ApiElementKind::Window: return "Window";
    case ApiElementKind::Room: return "Room";
    case ApiElementKind::Slab: return "Slab";
    case ApiElementKind::FloorSystem: return "FloorSystem";
    case ApiElementKind::CeilingSystem: return "CeilingSystem";
    case ApiElementKind::Roof: return "Roof";
    case ApiElementKind::Column: return "Column";
    case ApiElementKind::Beam: return "Beam";
    case ApiElementKind::Stair: return "Stair";
    case ApiElementKind::Proxy: return "Proxy";
    case ApiElementKind::Unknown: return "Unknown";
    }
    return "Unknown";
}

inline std::string material_category_name(ApiElementKind kind) {
    switch (kind) {
    case ApiElementKind::Window: return "glass";
    case ApiElementKind::Door: return "wood";
    case ApiElementKind::Wall: return "brick";
    case ApiElementKind::Roof: return "roof";
    case ApiElementKind::Slab:
    case ApiElementKind::FloorSystem:
    case ApiElementKind::CeilingSystem:
    case ApiElementKind::Column:
    case ApiElementKind::Beam:
    case ApiElementKind::Stair:
    case ApiElementKind::Proxy:
        return "structural";
    case ApiElementKind::Level:
    case ApiElementKind::Room:
    case ApiElementKind::Unknown:
        return "generic";
    }
    return "generic";
}

inline ApiMaterialCategory to_api_material_category(tbe::core::MaterialCategory category) {
    switch (category) {
    case tbe::core::MaterialCategory::Structural: return ApiMaterialCategory::Structural;
    case tbe::core::MaterialCategory::Finish: return ApiMaterialCategory::Finish;
    case tbe::core::MaterialCategory::Insulation: return ApiMaterialCategory::Insulation;
    case tbe::core::MaterialCategory::Glass: return ApiMaterialCategory::Glass;
    case tbe::core::MaterialCategory::Generic: return ApiMaterialCategory::Generic;
    }
    return ApiMaterialCategory::Generic;
}

inline tbe::core::MaterialCategory to_core_material_category(ApiMaterialCategory category) {
    switch (category) {
    case ApiMaterialCategory::Structural: return tbe::core::MaterialCategory::Structural;
    case ApiMaterialCategory::Finish: return tbe::core::MaterialCategory::Finish;
    case ApiMaterialCategory::Insulation: return tbe::core::MaterialCategory::Insulation;
    case ApiMaterialCategory::Glass: return tbe::core::MaterialCategory::Glass;
    case ApiMaterialCategory::Generic: return tbe::core::MaterialCategory::Generic;
    }
    return tbe::core::MaterialCategory::Generic;
}

inline ApiWallLayerFunction to_api_layer_function(tbe::core::WallLayerFunction function) {
    switch (function) {
    case tbe::core::WallLayerFunction::Core: return ApiWallLayerFunction::Core;
    case tbe::core::WallLayerFunction::InteriorFinish: return ApiWallLayerFunction::InteriorFinish;
    case tbe::core::WallLayerFunction::ExteriorFinish: return ApiWallLayerFunction::ExteriorFinish;
    case tbe::core::WallLayerFunction::Insulation: return ApiWallLayerFunction::Insulation;
    case tbe::core::WallLayerFunction::AirGap: return ApiWallLayerFunction::AirGap;
    case tbe::core::WallLayerFunction::Generic: return ApiWallLayerFunction::Generic;
    }
    return ApiWallLayerFunction::Generic;
}

inline tbe::core::WallLayerFunction to_core_layer_function(ApiWallLayerFunction function) {
    switch (function) {
    case ApiWallLayerFunction::Core: return tbe::core::WallLayerFunction::Core;
    case ApiWallLayerFunction::InteriorFinish: return tbe::core::WallLayerFunction::InteriorFinish;
    case ApiWallLayerFunction::ExteriorFinish: return tbe::core::WallLayerFunction::ExteriorFinish;
    case ApiWallLayerFunction::Insulation: return tbe::core::WallLayerFunction::Insulation;
    case ApiWallLayerFunction::AirGap: return tbe::core::WallLayerFunction::AirGap;
    case ApiWallLayerFunction::Generic: return tbe::core::WallLayerFunction::Generic;
    }
    return tbe::core::WallLayerFunction::Generic;
}

inline ApiWallLayerSide to_api_layer_side(tbe::core::WallLayerSide side) {
    switch (side) {
    case tbe::core::WallLayerSide::Unspecified: return ApiWallLayerSide::Unspecified;
    case tbe::core::WallLayerSide::Exterior: return ApiWallLayerSide::Exterior;
    case tbe::core::WallLayerSide::Interior: return ApiWallLayerSide::Interior;
    }
    return ApiWallLayerSide::Unspecified;
}

inline tbe::core::WallLayerSide to_core_layer_side(ApiWallLayerSide side) {
    switch (side) {
    case ApiWallLayerSide::Unspecified: return tbe::core::WallLayerSide::Unspecified;
    case ApiWallLayerSide::Exterior: return tbe::core::WallLayerSide::Exterior;
    case ApiWallLayerSide::Interior: return tbe::core::WallLayerSide::Interior;
    }
    return tbe::core::WallLayerSide::Unspecified;
}

inline std::vector<tbe::core::WallAssemblyLayer> to_core_layers(
    const std::vector<AssemblyLayerDTO>& layers
) {
    std::vector<tbe::core::WallAssemblyLayer> result;
    result.reserve(layers.size());
    for (const auto& layer : layers) {
        result.push_back(tbe::core::WallAssemblyLayer{
            .material_id = layer.material_id.value,
            .thickness_meters = layer.thickness_meters,
            .function = to_core_layer_function(layer.function),
            .priority = layer.priority,
            .structural = layer.structural,
            .side = to_core_layer_side(layer.side),
            .wraps_openings = layer.wraps_openings,
            .wraps_ends = layer.wraps_ends,
        });
    }
    return result;
}

inline ApiWallTypeCategory to_api_wall_type_category(tbe::core::WallTypeCategory category) {
    switch (category) {
    case tbe::core::WallTypeCategory::Interior: return ApiWallTypeCategory::Interior;
    case tbe::core::WallTypeCategory::Exterior: return ApiWallTypeCategory::Exterior;
    case tbe::core::WallTypeCategory::Generic: return ApiWallTypeCategory::Generic;
    }
    return ApiWallTypeCategory::Generic;
}

inline tbe::core::WallTypeCategory to_core_wall_type_category(ApiWallTypeCategory category) {
    switch (category) {
    case ApiWallTypeCategory::Interior: return tbe::core::WallTypeCategory::Interior;
    case ApiWallTypeCategory::Exterior: return tbe::core::WallTypeCategory::Exterior;
    case ApiWallTypeCategory::Generic: return tbe::core::WallTypeCategory::Generic;
    }
    return tbe::core::WallTypeCategory::Generic;
}

inline ApiLayeredAssemblyKind to_api_assembly_kind(tbe::core::LayeredAssemblyKind kind) {
    switch (kind) {
    case tbe::core::LayeredAssemblyKind::Wall: return ApiLayeredAssemblyKind::Wall;
    case tbe::core::LayeredAssemblyKind::Floor: return ApiLayeredAssemblyKind::Floor;
    case tbe::core::LayeredAssemblyKind::Ceiling: return ApiLayeredAssemblyKind::Ceiling;
    case tbe::core::LayeredAssemblyKind::Roof: return ApiLayeredAssemblyKind::Roof;
    case tbe::core::LayeredAssemblyKind::Stair: return ApiLayeredAssemblyKind::Stair;
    }
    return ApiLayeredAssemblyKind::Floor;
}

inline tbe::core::LayeredAssemblyKind to_core_assembly_kind(ApiLayeredAssemblyKind kind) {
    switch (kind) {
    case ApiLayeredAssemblyKind::Wall: return tbe::core::LayeredAssemblyKind::Wall;
    case ApiLayeredAssemblyKind::Floor: return tbe::core::LayeredAssemblyKind::Floor;
    case ApiLayeredAssemblyKind::Ceiling: return tbe::core::LayeredAssemblyKind::Ceiling;
    case ApiLayeredAssemblyKind::Roof: return tbe::core::LayeredAssemblyKind::Roof;
    case ApiLayeredAssemblyKind::Stair: return tbe::core::LayeredAssemblyKind::Stair;
    }
    return tbe::core::LayeredAssemblyKind::Floor;
}

inline tbe::core::RoofType to_core_roof_type(ApiRoofType type) {
    switch (type) {
    case ApiRoofType::SimpleGable: return tbe::core::RoofType::SimpleGable;
    case ApiRoofType::AutoFootprint: return tbe::core::RoofType::AutoFootprint;
    case ApiRoofType::Flat: return tbe::core::RoofType::Flat;
    }
    return tbe::core::RoofType::Flat;
}

inline tbe::core::WallHeightMode to_core_wall_height_mode(ApiWallHeightMode mode) {
    return mode == ApiWallHeightMode::TopLevel ? tbe::core::WallHeightMode::TopLevel : tbe::core::WallHeightMode::Unconnected;
}

inline tbe::core::ProfileDraftMode to_core_profile_mode(ApiProfileDraftMode mode) {
    switch (mode) {
    case ApiProfileDraftMode::Rectangle: return tbe::core::ProfileDraftMode::Rectangle;
    case ApiProfileDraftMode::PickWalls: return tbe::core::ProfileDraftMode::PickWalls;
    case ApiProfileDraftMode::AutoRoom: return tbe::core::ProfileDraftMode::AutoRoom;
    case ApiProfileDraftMode::Polyline:
    default:
        return tbe::core::ProfileDraftMode::Polyline;
    }
}

inline tbe::core::ProfileTargetKind to_core_profile_target(ApiProfileTargetKind kind) {
    switch (kind) {
    case ApiProfileTargetKind::FloorBoundary: return tbe::core::ProfileTargetKind::FloorBoundary;
    case ApiProfileTargetKind::CeilingBoundary: return tbe::core::ProfileTargetKind::CeilingBoundary;
    case ApiProfileTargetKind::RoofBoundary: return tbe::core::ProfileTargetKind::RoofBoundary;
    case ApiProfileTargetKind::SlabBoundary: return tbe::core::ProfileTargetKind::SlabBoundary;
    case ApiProfileTargetKind::WallPath:
    default:
        return tbe::core::ProfileTargetKind::WallPath;
    }
}

inline ApiElementKind to_api_kind(tbe::core::ElementKind kind) {
    switch (kind) {
    case tbe::core::ElementKind::Level: return ApiElementKind::Level;
    case tbe::core::ElementKind::Wall: return ApiElementKind::Wall;
    case tbe::core::ElementKind::Door: return ApiElementKind::Door;
    case tbe::core::ElementKind::Window: return ApiElementKind::Window;
    case tbe::core::ElementKind::Room: return ApiElementKind::Room;
    case tbe::core::ElementKind::Slab: return ApiElementKind::Slab;
    case tbe::core::ElementKind::Roof: return ApiElementKind::Roof;
    case tbe::core::ElementKind::Column: return ApiElementKind::Column;
    case tbe::core::ElementKind::Beam: return ApiElementKind::Beam;
    case tbe::core::ElementKind::Stair: return ApiElementKind::Stair;
    case tbe::core::ElementKind::Proxy: return ApiElementKind::Proxy;
    }
    return ApiElementKind::Unknown;
}

inline ApiValidationSeverity to_api_severity(tbe::core::ValidationSeverity severity) {
    return severity == tbe::core::ValidationSeverity::Warning ? ApiValidationSeverity::Warning : ApiValidationSeverity::Error;
}

inline ApiQuantityType to_api_quantity_type(tbe::core::QuantityType type) {
    switch (type) {
    case tbe::core::QuantityType::Area: return ApiQuantityType::Area;
    case tbe::core::QuantityType::Volume: return ApiQuantityType::Volume;
    case tbe::core::QuantityType::Length: return ApiQuantityType::Length;
    case tbe::core::QuantityType::Count: return ApiQuantityType::Count;
    }
    return ApiQuantityType::Volume;
}

inline ValidationIssueDTO to_validation_issue(const tbe::core::ValidationIssue& issue) {
    return ValidationIssueDTO{
        .severity = to_api_severity(issue.severity),
        .element_id = to_id(issue.element_id),
        .message = issue.message,
    };
}

inline ValidationReportDTO to_validation_report(const tbe::core::ValidationReport& report) {
    ValidationReportDTO dto{
        .issue_count = report.issue_count(),
        .warning_count = report.warning_count(),
        .error_count = report.error_count(),
    };
    dto.issues.reserve(report.issues.size());
    for (const auto& issue : report.issues) {
        dto.issues.push_back(to_validation_issue(issue));
    }
    return dto;
}

inline ElementSummaryDTO to_element_summary(const tbe::core::Element& element) {
    return ElementSummaryDTO{
        .id = to_id(element.id()),
        .kind = to_api_kind(element.kind()),
        .name = std::string(element.name()),
    };
}

inline RoomDTO to_room_dto(const tbe::core::Element& element) {
    const auto* room = element.room();
    return RoomDTO{
        .id = to_id(element.id()),
        .level_id = to_id(room == nullptr ? 0 : room->level_id),
        .centerline_boundary_polygon = room == nullptr ? std::vector<Vec2>{} : to_vec2_list(room->centerline_boundary_polygon),
        .interior_boundary_polygon = room == nullptr ? std::vector<Vec2>{} : to_vec2_list(room->interior_boundary_polygon),
        .centerline_area_square_meters = room == nullptr ? 0.0 : room->centerline_area_square_meters,
        .interior_area_square_meters = room == nullptr ? 0.0 : room->interior_area_square_meters,
        .centerline_perimeter_meters = room == nullptr ? 0.0 : room->centerline_perimeter_meters,
        .interior_perimeter_meters = room == nullptr ? 0.0 : room->interior_perimeter_meters,
        .baseboard_length_meters = room == nullptr ? 0.0 : room->baseboard_length_meters,
    };
}

inline std::vector<tbe::core::Point2> wall_centerline_points(const tbe::core::WallData& wall) {
    if (!wall.arc.has_value()) {
        return {wall.axis.start, wall.axis.end};
    }
    const auto& arc = *wall.arc;
    const auto path_length = std::abs(arc.radius_meters * arc.sweep_radians);
    const auto segment_count = std::clamp(static_cast<int>(std::ceil(path_length / 0.18)), 16, 96);
    std::vector<tbe::core::Point2> points;
    points.reserve(static_cast<std::size_t>(segment_count) + 1);
    for (int index = 0; index <= segment_count; ++index) {
        const auto fraction = static_cast<double>(index) / static_cast<double>(segment_count);
        const auto angle = arc.start_angle_radians + (arc.sweep_radians * fraction);
        points.push_back(tbe::core::Point2{
            .x = arc.center.x + (std::cos(angle) * arc.radius_meters),
            .y = arc.center.y + (std::sin(angle) * arc.radius_meters),
        });
    }
    if (!points.empty()) {
        points.front() = wall.axis.start;
        points.back() = wall.axis.end;
    }
    return points;
}

struct SessionTransaction {
    std::string name{};
    std::string before_json{};
    std::string after_json{};
};

struct JsonPatchResult {
    std::string json{};
    int changes{};
    std::vector<std::string> messages{};
};

struct SpatialEntry {
    tbe::core::ElementId element_id{};
    tbe::core::ElementId level_id{};
    ApiElementKind kind{ApiElementKind::Unknown};
    HitKind preferred_hit_kind{HitKind::None};
    AABB2D bounds{};
    std::vector<tbe::core::Point2> polygon{};
    tbe::core::Line2 axis{};
    double thickness_meters{};
    bool curved_wall{false};
};

struct LevelSpatialIndex {
    std::vector<SpatialEntry> entries{};
    std::map<std::pair<int, int>, std::vector<std::size_t>> buckets{};
    double cell_size_meters{2.0};
};

inline std::size_t recommended_final_compute_workers() {
    const auto logical_cores = std::max(1u, std::thread::hardware_concurrency());
    if (logical_cores <= 2u) {
        return 1;
    }
    return std::min<std::size_t>(4u, static_cast<std::size_t>(logical_cores - 1u));
}

inline bool is_non_clean(FreshnessState state) {
    return state == FreshnessState::Dirty || state == FreshnessState::Stale || state == FreshnessState::Failed;
}

inline bool has_cached_state(FreshnessState state) {
    return state == FreshnessState::Clean || state == FreshnessState::Stale;
}

inline FreshnessState dirty_or_stale(FreshnessState state) {
    return has_cached_state(state) ? FreshnessState::Stale : FreshnessState::Dirty;
}

inline tbe::core::Point2 to_point(Vec2 point) {
    return tbe::core::Point2{.x = point.x, .y = point.y};
}

inline std::vector<tbe::core::Point2> to_point_list(const std::vector<Vec2>& points) {
    std::vector<tbe::core::Point2> values;
    values.reserve(points.size());
    for (const auto& point : points) {
        values.push_back(to_point(point));
    }
    return values;
}

template <typename T>
inline ApiResult<T> success_result(T value) {
    ApiResult<T> result;
    result.value = std::move(value);
    return result;
}

inline ApiVoidResult success_void() {
    return ApiVoidResult{};
}

template <typename T>
inline ApiResult<T> error_result(ApiStatus status, std::string message) {
    ApiResult<T> result;
    result.status = status;
    result.message = std::move(message);
    return result;
}

inline ApiVoidResult error_void(ApiStatus status, std::string message) {
    ApiVoidResult result;
    result.status = status;
    result.message = std::move(message);
    return result;
}

inline ApiStatus status_from_exception(const std::exception& error) {
    if (dynamic_cast<const std::out_of_range*>(&error) != nullptr) {
        return ApiStatus::NotFound;
    }
    if (dynamic_cast<const std::invalid_argument*>(&error) != nullptr) {
        return ApiStatus::InvalidArgument;
    }
    return ApiStatus::InternalError;
}

template <typename T, typename Fn>
inline ApiResult<T> query_result(Fn&& fn) {
    try {
        return success_result(fn());
    } catch (const std::exception& error) {
        return error_result<T>(status_from_exception(error), error.what());
    }
}

template <typename Fn>
inline ApiVoidResult query_void(Fn&& fn) {
    try {
        fn();
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

} // namespace tbe::api::detail

namespace tbe::api {

struct EngineSession::Impl {
    explicit Impl(std::string project_name)
        : project(std::move(project_name)) {}

    tbe::core::Project project;
    std::vector<detail::SessionTransaction> undo_stack{};
    std::vector<detail::SessionTransaction> redo_stack{};
    PerformanceProfile performance_profile{PerformanceProfile::Balanced};
    ComputeMode compute_mode{ComputeMode::Normal};
    FreshnessSummaryDTO freshness{};
    std::optional<std::vector<RoomDTO>> cached_rooms{};
    std::optional<std::vector<WallScheduleDTO>> cached_wall_schedule{};
    std::optional<std::vector<OpeningScheduleDTO>> cached_opening_schedule{};
    std::optional<std::vector<RoomScheduleDTO>> cached_room_schedule{};
    std::optional<std::vector<MaterialTakeoffSummaryDTO>> cached_material_takeoff{};
    std::optional<ValidationReportDTO> cached_validation{};
    MigrationReportDTO last_migration_report{};
    RepairReportDTO last_repair_report{};
    std::map<tbe::core::ElementId, detail::LevelSpatialIndex> spatial_index_by_level{};
    std::uint64_t spatial_index_version{0};
    bool spatial_index_dirty{true};
    tbe::core::JobSystem final_compute_jobs{detail::recommended_final_compute_workers()};

    [[nodiscard]] tbe::core::Document& document() noexcept {
        return project.active_document();
    }

    [[nodiscard]] const tbe::core::Document& document() const noexcept {
        return project.active_document();
    }

    void clear_caches() {
        cached_rooms.reset();
        cached_wall_schedule.reset();
        cached_opening_schedule.reset();
        cached_room_schedule.reset();
        cached_material_takeoff.reset();
        cached_validation.reset();
    }

    void mark_all_derived_dirty() {
        freshness.room_metrics = detail::dirty_or_stale(freshness.room_metrics);
        freshness.geometry = detail::dirty_or_stale(freshness.geometry);
        freshness.schedules = detail::dirty_or_stale(freshness.schedules);
        freshness.material_takeoff = detail::dirty_or_stale(freshness.material_takeoff);
        freshness.validation_report = detail::dirty_or_stale(freshness.validation_report);
        freshness.exports = detail::dirty_or_stale(freshness.exports);
        spatial_index_dirty = true;
    }
};

namespace detail {

constexpr std::size_t kMaxUndoTransactions = 30;

template <typename UndoStack>
inline void push_capped_undo_transaction(UndoStack& undo_stack, SessionTransaction transaction) {
    if (undo_stack.size() >= kMaxUndoTransactions) {
        undo_stack.erase(undo_stack.begin());
    }
    undo_stack.push_back(std::move(transaction));
}

ApiVoidResult recompute_impl(EngineSession::Impl& impl, ComputeMode mode);

template <typename Fn>
inline ApiVoidResult apply_mutation(EngineSession::Impl& impl, const std::string& name, Fn&& fn) {
    const auto is_large_scene = impl.document().elements().size() > 500;
    const auto before = is_large_scene ? std::string{} : impl.project.to_json();
    try {
        fn(impl.document());
        if (is_large_scene) {
            impl.redo_stack.clear();
            impl.mark_all_derived_dirty();
            if (impl.performance_profile == PerformanceProfile::Performance && impl.compute_mode != ComputeMode::InteractivePreview) {
                (void)recompute_impl(impl, ComputeMode::Normal);
            }
            return success_void();
        }
        const auto after = impl.project.to_json();
        if (after != before) {
            push_capped_undo_transaction(impl.undo_stack, SessionTransaction{
                .name = name,
                .before_json = before,
                .after_json = after,
            });
            impl.redo_stack.clear();
            impl.mark_all_derived_dirty();
            if (impl.performance_profile == PerformanceProfile::Performance && impl.compute_mode != ComputeMode::InteractivePreview) {
                (void)recompute_impl(impl, ComputeMode::Normal);
            }
        }
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

template <typename T, typename Fn>
inline ApiResult<T> apply_mutation_with_value(EngineSession::Impl& impl, const std::string& name, T& value, Fn&& fn) {
    const auto is_large_scene = impl.document().elements().size() > 500;
    const auto before = is_large_scene ? std::string{} : impl.project.to_json();
    try {
        fn(impl.document(), value);
        if (is_large_scene) {
            impl.redo_stack.clear();
            impl.mark_all_derived_dirty();
            if (impl.performance_profile == PerformanceProfile::Performance && impl.compute_mode != ComputeMode::InteractivePreview) {
                (void)recompute_impl(impl, ComputeMode::Normal);
            }
            return success_result(std::move(value));
        }
        const auto after = impl.project.to_json();
        if (after != before) {
            push_capped_undo_transaction(impl.undo_stack, SessionTransaction{
                .name = name,
                .before_json = before,
                .after_json = after,
            });
            impl.redo_stack.clear();
            impl.mark_all_derived_dirty();
            if (impl.performance_profile == PerformanceProfile::Performance && impl.compute_mode != ComputeMode::InteractivePreview) {
                (void)recompute_impl(impl, ComputeMode::Normal);
            }
        }
        return success_result(std::move(value));
    } catch (const std::exception& error) {
        return error_result<T>(status_from_exception(error), error.what());
    }
}

} // namespace detail

} // namespace tbe::api

