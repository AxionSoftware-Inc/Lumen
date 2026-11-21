#include "tbe/api/EngineApi.hpp"

#include "RuntimeSceneCache.hpp"
#include "EngineApiInternal.hpp"
#include "EngineApiQueries.hpp"
#include "EngineApiRenderScene.hpp"
#include "EngineApiSchedules.hpp"
#include "EngineApiTemplates.hpp"

#include "tbe/core/Project.hpp"
#include "tbe/core/ProjectCatalog.hpp"
#include "tbe/core/IfcExchange.hpp"
#include "tbe/core/JobSystem.hpp"
#include "tbe/core/GeometryService.hpp"
#include "tbe/core/PolygonTriangulation.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iomanip>
#include <map>
#include <numeric>
#include <set>
#include <sstream>
#include <stdexcept>
#include <thread>
#include <limits>
#include <utility>
#ifdef __ANDROID__
#include <android/log.h>
#define LOG_BENCH(...) __android_log_print(ANDROID_LOG_INFO, "TBE_BENCH", __VA_ARGS__)
#else
#define LOG_BENCH(...)
#endif

namespace tbe::api {

namespace {

inline constexpr std::string_view kEngineVersion = "TabletBimEngine 0.1.0";
inline constexpr std::string_view kCoreVersion = "tbe_core 0.1.0";
inline constexpr std::string_view kApiVersion = "tbe_api 0.1.0";

using tbe::core::Document;
using tbe::core::Element;
using tbe::core::ElementId;
using tbe::core::Line2;
using tbe::core::MeshBuffer;
using tbe::core::Point2;
using tbe::core::Point3;
using tbe::core::Project;
using tbe::core::UnitSettings;

using namespace tbe::api::detail;

[[maybe_unused]] MeshBuffer make_family_box_mesh(Point2 center, double width_meters, double depth_meters, double height_meters) {
    const auto x0 = center.x - (width_meters * 0.5);
    const auto x1 = center.x + (width_meters * 0.5);
    const auto y0 = center.y - (depth_meters * 0.5);
    const auto y1 = center.y + (depth_meters * 0.5);
    MeshBuffer mesh;
    mesh.vertices = {
        {.x = x0, .y = y0, .z = 0.0},
        {.x = x1, .y = y0, .z = 0.0},
        {.x = x1, .y = y1, .z = 0.0},
        {.x = x0, .y = y1, .z = 0.0},
        {.x = x0, .y = y0, .z = height_meters},
        {.x = x1, .y = y0, .z = height_meters},
        {.x = x1, .y = y1, .z = height_meters},
        {.x = x0, .y = y1, .z = height_meters},
    };
    mesh.indices = {
        0, 3, 2, 0, 2, 1,
        4, 5, 6, 4, 6, 7,
        0, 1, 5, 0, 5, 4,
        1, 2, 6, 1, 6, 5,
        2, 3, 7, 2, 7, 6,
        3, 0, 4, 3, 4, 7,
    };
    return mesh;
}




int detect_schema_version_value(std::string_view json) {
    const auto key = std::string_view{"\"schema_version\":"};
    const auto pos = json.find(key);
    if (pos == std::string_view::npos) {
        return 0;
    }
    auto begin = pos + key.size();
    while (begin < json.size() && std::isspace(static_cast<unsigned char>(json[begin]))) {
        ++begin;
    }
    auto end = begin;
    while (end < json.size() && std::isdigit(static_cast<unsigned char>(json[end]))) {
        ++end;
    }
    if (end == begin) {
        return 0;
    }
    return std::stoi(std::string(json.substr(begin, end - begin)));
}

JsonPatchResult ensure_project_schema_version(std::string_view json) {
    JsonPatchResult result{.json = std::string(json)};
    if (detect_schema_version_value(result.json) != 0) {
        return result;
    }
    const auto schema_key = std::string_view{"\"schema\":\"tbe.project.v1\","};
    const auto schema_pos = result.json.find(schema_key);
    if (schema_pos != std::string::npos) {
        result.json.insert(
            schema_pos + schema_key.size(),
            "\"schema_version\":" + std::to_string(tbe::core::TBE_SCHEMA_VERSION) +
                ",\"engine_version\":\"" + std::string(tbe::core::TBE_ENGINE_VERSION) + "\","
        );
        ++result.changes;
        result.messages.push_back("added missing schema_version for legacy project");
    }
    return result;
}

JsonPatchResult patch_missing_opening_level_ids(std::string_view json) {
    JsonPatchResult result{.json = std::string(json)};
    std::size_t search_from = 0;
    while ((search_from = result.json.find("\"door\":{", search_from)) != std::string::npos) {
        const auto object_end = result.json.find('}', search_from);
        if (object_end == std::string::npos) {
            break;
        }
        if (result.json.find("\"level_id\":", search_from) > object_end) {
            result.json.insert(search_from + std::string("\"door\":{").size(), "\"level_id\":0,");
            ++result.changes;
            result.messages.push_back("added missing door level_id placeholder");
            search_from = object_end + std::string("\"level_id\":0,").size();
        } else {
            search_from = object_end;
        }
    }
    search_from = 0;
    while ((search_from = result.json.find("\"window\":{", search_from)) != std::string::npos) {
        const auto object_end = result.json.find('}', search_from);
        if (object_end == std::string::npos) {
            break;
        }
        if (result.json.find("\"level_id\":", search_from) > object_end) {
            result.json.insert(search_from + std::string("\"window\":{").size(), "\"level_id\":0,");
            ++result.changes;
            result.messages.push_back("added missing window level_id placeholder");
            search_from = object_end + std::string("\"level_id\":0,").size();
        } else {
            search_from = object_end;
        }
    }
    return result;
}

MigrationReportDTO migrate_json_to_current(std::string_view input_json, std::string& migrated_json, int from_version, int to_version) {
    migrated_json = std::string(input_json);
    MigrationReportDTO report{
        .from_version = from_version,
        .to_version = to_version,
    };
    if (from_version == to_version) {
        return report;
    }
    if (from_version == 0 && to_version == tbe::core::TBE_SCHEMA_VERSION) {
        auto schema_patch = ensure_project_schema_version(migrated_json);
        migrated_json = std::move(schema_patch.json);
        report.migrated_count += schema_patch.changes;
        report.messages.insert(report.messages.end(), schema_patch.messages.begin(), schema_patch.messages.end());

        auto opening_patch = patch_missing_opening_level_ids(migrated_json);
        migrated_json = std::move(opening_patch.json);
        report.migrated_count += opening_patch.changes;
        report.messages.insert(report.messages.end(), opening_patch.messages.begin(), opening_patch.messages.end());
        return report;
    }
    report.error_count = 1;
    report.messages.push_back("unsupported schema migration path");
    return report;
}

} // namespace



EngineSession::EngineSession()
    : EngineSession("API Project") {}

EngineSession::EngineSession(std::string project_name)
    : impl_(std::make_unique<Impl>(std::move(project_name))) {}

EngineSession::~EngineSession() = default;
EngineSession::EngineSession(EngineSession&&) noexcept = default;
EngineSession& EngineSession::operator=(EngineSession&&) noexcept = default;

namespace {



template <typename SessionImpl>
RepairReportDTO repair_project_impl(SessionImpl& impl, RepairOptionsDTO options) {
    RepairReportDTO report;
    auto& document = impl.document();

    std::vector<ElementId> elements_to_delete;
    const auto queue_delete = [&](ElementId element_id, std::string message) {
        if (std::find(elements_to_delete.begin(), elements_to_delete.end(), element_id) == elements_to_delete.end()) {
            elements_to_delete.push_back(element_id);
        }
        ++report.repaired_count;
        report.messages.push_back(std::move(message));
    };
    for (const auto& element : document.elements()) {
        if (const auto* door = element.door()) {
            const auto* host = document.find_ptr(door->host_wall_id);
            if (host == nullptr || host->wall() == nullptr) {
                if (options.remove_orphan_openings) {
                    queue_delete(element.id(), "removed orphan door");
                } else {
                    ++report.warning_count;
                    report.messages.push_back("orphan door left in place");
                }
                continue;
            }
            if (options.fix_opening_levels_from_host) {
                auto* mutable_element = document.find_ptr(element.id());
                auto* mutable_door = mutable_element == nullptr ? nullptr : mutable_element->door();
                if (mutable_door != nullptr && mutable_door->level_id != host->wall()->level_id) {
                    mutable_door->level_id = host->wall()->level_id;
                    mutable_element->touch();
                    ++report.repaired_count;
                    report.messages.push_back("fixed door level_id from host wall");
                }
            }
        } else if (const auto* window = element.window()) {
            const auto* host = document.find_ptr(window->host_wall_id);
            if (host == nullptr || host->wall() == nullptr) {
                if (options.remove_orphan_openings) {
                    queue_delete(element.id(), "removed orphan window");
                } else {
                    ++report.warning_count;
                    report.messages.push_back("orphan window left in place");
                }
                continue;
            }
            if (options.fix_opening_levels_from_host) {
                auto* mutable_element = document.find_ptr(element.id());
                auto* mutable_window = mutable_element == nullptr ? nullptr : mutable_element->window();
                if (mutable_window != nullptr && mutable_window->level_id != host->wall()->level_id) {
                    mutable_window->level_id = host->wall()->level_id;
                    mutable_element->touch();
                    ++report.repaired_count;
                    report.messages.push_back("fixed window level_id from host wall");
                }
            }
        } else if (const auto* wall = element.wall()) {
            auto* mutable_element = document.find_ptr(element.id());
            auto* mutable_wall = mutable_element == nullptr ? nullptr : mutable_element->wall();
            if (mutable_wall != nullptr && !mutable_wall->openings.empty()) {
                std::vector<tbe::core::HostedOpening> filtered;
                filtered.reserve(mutable_wall->openings.size());
                bool removed_orphans = false;
                for (const auto& opening : mutable_wall->openings) {
                    const auto* opening_element = document.find_ptr(opening.element_id);
                    const bool opening_matches_type =
                        (opening.kind == tbe::core::OpeningKind::Door && opening_element != nullptr && opening_element->door() != nullptr) ||
                        (opening.kind == tbe::core::OpeningKind::Window && opening_element != nullptr && opening_element->window() != nullptr);
                    if (!opening_matches_type) {
                        removed_orphans = true;
                        if (options.remove_orphan_openings) {
                            ++report.repaired_count;
                            report.messages.push_back("removed orphan wall opening");
                            continue;
                        }
                        ++report.warning_count;
                        report.messages.push_back("orphan wall opening left in place");
                    }
                    filtered.push_back(opening);
                }
                if (removed_orphans && options.remove_orphan_openings) {
                    mutable_wall->openings = std::move(filtered);
                    mutable_element->touch();
                }
            }
        } else if (const auto* room = element.room()) {
            auto invalid_boundary = false;
            for (const auto boundary_id : room->boundary_wall_ids) {
                const auto* boundary = document.find_ptr(boundary_id);
                if (boundary == nullptr || boundary->wall() == nullptr) {
                    invalid_boundary = true;
                    break;
                }
            }
            if (invalid_boundary && options.remove_invalid_rooms) {
                queue_delete(element.id(), "removed room with invalid boundary walls");
            }
        } else if (const auto* slab = element.slab()) {
            const auto missing_material = slab->material_id != 0 && document.get_material(slab->material_id) == nullptr;
            const auto missing_assembly = slab->assembly_id != 0 && document.get_layered_assembly(slab->assembly_id) == nullptr;
            if (slab->thickness_meters <= 0.0 || slab->boundary_polygon.size() < 3 || slab->area_square_meters <= 0.0 || missing_material || missing_assembly) {
                queue_delete(element.id(), "removed invalid slab");
            }
        } else if (const auto* roof = element.roof()) {
            const auto missing_material = roof->material_id != 0 && document.get_material(roof->material_id) == nullptr;
            const auto missing_assembly = roof->assembly_id != 0 && document.get_layered_assembly(roof->assembly_id) == nullptr;
            if (roof->thickness_meters <= 0.0 || roof->boundary_polygon.size() < 3 || roof->area_square_meters <= 0.0 || missing_material || missing_assembly) {
                queue_delete(element.id(), "removed invalid roof");
            }
        } else if (const auto* column = element.column()) {
            const auto missing_material = column->material_id != 0 && document.get_material(column->material_id) == nullptr;
            if (column->width_meters <= 0.0 || column->depth_meters <= 0.0 || column->height_meters <= 0.0 || missing_material) {
                queue_delete(element.id(), "removed invalid column");
            }
        } else if (const auto* beam = element.beam()) {
            const auto missing_material = beam->material_id != 0 && document.get_material(beam->material_id) == nullptr;
            const auto dx = beam->end.x - beam->start.x;
            const auto dy = beam->end.y - beam->start.y;
            if (beam->width_meters <= 0.0 || beam->height_meters <= 0.0 || std::sqrt((dx * dx) + (dy * dy)) <= 1.0e-9 || missing_material) {
                queue_delete(element.id(), "removed invalid beam");
            }
        } else if (const auto* stair = element.stair()) {
            const auto missing_material = stair->material_id != 0 && document.get_material(stair->material_id) == nullptr;
            const auto invalid_levels = document.find_ptr(stair->base_level_id) == nullptr || document.find_ptr(stair->base_level_id)->level() == nullptr ||
                (stair->top_level_id != 0 && (document.find_ptr(stair->top_level_id) == nullptr || document.find_ptr(stair->top_level_id)->level() == nullptr));
            if (stair->width_meters <= 0.0 || stair->total_rise_meters <= 0.0 || stair->total_run_meters <= 0.0 ||
                stair->riser_count <= 0 || stair->tread_count <= 0 || missing_material || invalid_levels) {
                queue_delete(element.id(), "removed invalid stair");
            }
        }
    }

    for (const auto element_id : elements_to_delete) {
        if (document.find_ptr(element_id) != nullptr) {
            document.delete_element(element_id);
        }
    }

    if (options.remove_duplicate_joins) {
        for (const auto& element : document.elements()) {
            const auto* wall = element.wall();
            if (wall == nullptr) {
                continue;
            }
            auto* mutable_element = document.find_ptr(element.id());
            auto* mutable_wall = mutable_element == nullptr ? nullptr : mutable_element->wall();
            if (mutable_wall == nullptr) {
                continue;
            }
            std::set<std::tuple<ElementId, long long, long long>> seen;
            std::vector<tbe::core::WallJoin> filtered;
            filtered.reserve(mutable_wall->joins.size());
            for (const auto& join : mutable_wall->joins) {
                const auto key = std::make_tuple(
                    join.other_wall_id,
                    static_cast<long long>(std::llround(join.point.x * 1000000.0)),
                    static_cast<long long>(std::llround(join.point.y * 1000000.0))
                );
                if (seen.insert(key).second) {
                    filtered.push_back(join);
                }
            }
            if (filtered.size() != mutable_wall->joins.size()) {
                mutable_wall->joins = std::move(filtered);
                mutable_element->touch();
                ++report.repaired_count;
                report.messages.push_back("removed duplicate wall joins");
            }
        }
    }

    if (options.regenerate_room_metrics) {
        document.recompute_all_rooms();
        ++report.repaired_count;
        report.messages.push_back("recomputed room metrics");
    }
    if (options.regenerate_geometry) {
        document.regenerate_dirty_geometry();
        ++report.repaired_count;
        report.messages.push_back("regenerated dirty geometry");
    }

    (void)document.dependency_graph();
    return report;
}

constexpr std::size_t kMaxUndoTransactions = 30;

template <typename UndoStack>
inline void push_capped_undo_transaction(UndoStack& undo_stack, SessionTransaction transaction) {
    if (undo_stack.size() >= kMaxUndoTransactions) {
        undo_stack.erase(undo_stack.begin());
    }
    undo_stack.push_back(std::move(transaction));
}

template <typename SessionImpl, typename Fn>
ApiVoidResult apply_mutation(SessionImpl& impl, const std::string& name, Fn&& fn) {
    const auto before = impl.project.to_json();
    try {
        fn(impl.document());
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

template <typename SessionImpl, typename T, typename Fn>
ApiResult<T> apply_mutation_with_value(SessionImpl& impl, const std::string& name, T& value, Fn&& fn) {
    const auto before = impl.project.to_json();
    try {
        fn(impl.document(), value);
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

} // namespace

ApiVoidResult EngineSession::new_project(std::string project_name) {
    try {
        impl_->project = Project(std::move(project_name));
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->last_migration_report = MigrationReportDTO{};
        impl_->last_repair_report = RepairReportDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::current_project() const {
    return success_result(std::string(impl_->project.name()));
}

ApiVoidResult EngineSession::clear_project() {
    try {
        const auto current_name = std::string(impl_->project.name());
        impl_->project = Project(current_name.empty() ? "API Project" : current_name);
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->last_migration_report = MigrationReportDTO{};
        impl_->last_repair_report = RepairReportDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::load_project_json(std::string_view json) {
    return load_project_json_with_mode(json, LoadMode::Strict);
}

ApiVoidResult EngineSession::load_project_json_with_mode(std::string_view json, LoadMode mode) {
    try {
        std::string migrated_json;
        const auto detected_version = detect_schema_version_value(json);
        impl_->last_migration_report = migrate_json_to_current(json, migrated_json, detected_version, tbe::core::TBE_SCHEMA_VERSION);
        if (impl_->last_migration_report.error_count > 0) {
            return error_void(ApiStatus::InvalidArgument, impl_->last_migration_report.messages.front());
        }
        impl_->project = Project::from_json(migrated_json);
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->last_repair_report = RepairReportDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        const auto validation = impl_->document().validate_document();
        if (mode == LoadMode::Repair) {
            impl_->last_repair_report = repair_project_impl(*impl_, RepairOptionsDTO{});
            impl_->clear_caches();
            impl_->mark_all_derived_dirty();
            rebuild_spatial_index_impl(*impl_);
            return success_void();
        }
        if (mode == LoadMode::Strict && validation.error_count() > 0) {
            const auto detail = validation.issues.empty()
                ? std::string{"invalid project data"}
                : validation.issues.front().message;
            return error_void(ApiStatus::ValidationError, "strict load rejected invalid project data: " + detail);
        }
        if (mode == LoadMode::Tolerant && (validation.warning_count() > 0 || validation.error_count() > 0)) {
            ApiVoidResult result = success_void();
            result.message = "project loaded in tolerant mode with validation warnings";
            for (const auto& issue : validation.issues) {
                result.validation_issues.push_back(to_validation_issue(issue));
            }
            return result;
        }
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<int> EngineSession::get_schema_version() const {
    return success_result(tbe::core::TBE_SCHEMA_VERSION);
}

ApiResult<int> EngineSession::detect_schema_version_from_json(std::string_view json) const {
    return success_result(detect_schema_version_value(json));
}

ApiResult<std::string> EngineSession::migrate_project_json(std::string_view json, int from_version, int to_version) const {
    std::string migrated_json;
    auto report = migrate_json_to_current(json, migrated_json, from_version, to_version);
    if (report.error_count > 0) {
        return error_result<std::string>(ApiStatus::InvalidArgument, report.messages.empty() ? "migration failed" : report.messages.front());
    }
    return success_result(std::move(migrated_json));
}

ApiResult<MigrationReportDTO> EngineSession::get_last_migration_report() const {
    return success_result(impl_->last_migration_report);
}

ApiResult<RepairReportDTO> EngineSession::get_last_repair_report() const {
    return success_result(impl_->last_repair_report);
}

ApiResult<RepairReportDTO> EngineSession::repair_current_project(RepairOptionsDTO options) {
    impl_->last_repair_report = repair_project_impl(*impl_, options);
    impl_->clear_caches();
    impl_->mark_all_derived_dirty();
    rebuild_spatial_index_impl(*impl_);
    return success_result(impl_->last_repair_report);
}

ApiVoidResult EngineSession::export_project_package(const std::string& path, PackageExportOptionsDTO options) const {
    namespace fs = std::filesystem;
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return error_void(recompute.status, recompute.message);
        }
        const fs::path root(path);
        fs::create_directories(root / "exports");
        fs::create_directories(root / "debug");
        {
            std::ofstream project_file(root / "project.json");
            project_file << impl_->project.to_json();
        }
        {
            std::ofstream metadata_file(root / "metadata.json");
            metadata_file << "{\"schema_version\":" << tbe::core::TBE_SCHEMA_VERSION
                          << ",\"engine_version\":\"" << tbe::core::TBE_ENGINE_VERSION
                          << "\",\"project_name\":\"" << impl_->project.name() << "\"}";
        }
        if (options.include_floorplan_svg) {
            impl_->document().export_floorplan_svg(root / "exports" / "floorplan.svg");
        }
        if (options.include_walls_obj) {
            impl_->document().export_mesh_obj(root / "exports" / "walls.obj");
        }
        if (options.include_debug_report_json) {
            impl_->document().export_debug_report_json(root / "debug" / "debug_report.json");
        }
        {
            std::ofstream render_scene_file(root / "exports" / "render_scene.json");
            render_scene_file << render_scene_to_json(build_render_scene(impl_->document()));
        }
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::import_project_package(const std::string& path, LoadMode mode) {
    namespace fs = std::filesystem;
    try {
        const fs::path root(path);
        std::ifstream project_file(root / "project.json");
        if (!project_file) {
            return error_void(ApiStatus::NotFound, "project package is missing project.json");
        }
        std::ostringstream buffer;
        buffer << project_file.rdbuf();
        return load_project_json_with_mode(buffer.str(), mode);
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<ElementIdDTO> EngineSession::primary_level_id() const {
    try {
        ElementIdDTO primary_level{};
        for (const auto& element : impl_->document().elements()) {
            if (element.level() != nullptr) {
                primary_level.value = element.id();
                break;
            }
        }
        return success_result(primary_level);
    } catch (const std::exception& error) {
        return error_result<ElementIdDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<RenderSceneDTO> EngineSession::get_render_scene() const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) {
            return error_result<RenderSceneDTO>(recompute.status, recompute.message);
        }
        return success_result(build_render_scene(impl_->document()));
    } catch (const std::exception& error) {
        return error_result<RenderSceneDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json() const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        return success_result(render_scene_to_json(build_render_scene(
            impl_->document(), nullptr, RenderSceneDetail::Interactive)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_full_primary() const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        return success_result(render_scene_to_json(build_render_scene(
            impl_->document(), nullptr, RenderSceneDetail::Interactive, RenderSceneStage::Primary)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_primary(
    std::uint64_t active_level_id
) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        const auto& document = impl_->document();
        std::vector<std::pair<double, ElementId>> levels;
        for (const auto& element : document.elements()) {
            if (const auto* level = element.level(); level != nullptr) {
                levels.emplace_back(level->elevation_meters, element.id());
            }
        }
        std::sort(levels.begin(), levels.end());
        const auto active = std::find_if(levels.begin(), levels.end(), [active_level_id](const auto& entry) {
            return entry.second == active_level_id;
        });
        if (active == levels.end()) {
            return error_result<std::string>(ApiStatus::NotFound, "active render level does not exist");
        }
        const auto active_index = static_cast<int>(std::distance(levels.begin(), active));
        std::set<ElementId> visible_levels;
        for (auto index = std::max(0, active_index - 1);
             index <= std::min(static_cast<int>(levels.size()) - 1, active_index + 1);
             ++index) {
            visible_levels.insert(levels[static_cast<std::size_t>(index)].second);
        }
        return success_result(render_scene_to_json(build_render_scene(
            document,
            &visible_levels,
            RenderSceneDetail::Interactive,
            RenderSceneStage::Primary)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_openings(
    std::uint64_t active_level_id
) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        const auto& document = impl_->document();
        std::vector<std::pair<double, ElementId>> levels;
        for (const auto& element : document.elements()) {
            if (const auto* level = element.level(); level != nullptr) {
                levels.emplace_back(level->elevation_meters, element.id());
            }
        }
        std::sort(levels.begin(), levels.end());
        const auto active = std::find_if(levels.begin(), levels.end(), [active_level_id](const auto& entry) {
            return entry.second == active_level_id;
        });
        if (active == levels.end()) {
            return error_result<std::string>(ApiStatus::NotFound, "active render level does not exist");
        }
        const auto active_index = static_cast<int>(std::distance(levels.begin(), active));
        std::set<ElementId> visible_levels;
        for (auto index = std::max(0, active_index - 1);
             index <= std::min(static_cast<int>(levels.size()) - 1, active_index + 1);
             ++index) {
            visible_levels.insert(levels[static_cast<std::size_t>(index)].second);
        }
        return success_result(render_scene_to_json(build_render_scene(
            document,
            &visible_levels,
            RenderSceneDetail::Interactive,
            RenderSceneStage::Openings)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_render_scene_json_near_level(
    std::uint64_t active_level_id,
    int adjacent_level_count
) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        const auto& document = impl_->document();
        std::vector<std::pair<double, ElementId>> levels;
        for (const auto& element : document.elements()) {
            if (const auto* level = element.level(); level != nullptr) {
                levels.emplace_back(level->elevation_meters, element.id());
            }
        }
        std::sort(levels.begin(), levels.end());
        const auto active = std::find_if(levels.begin(), levels.end(), [active_level_id](const auto& entry) {
            return entry.second == active_level_id;
        });
        if (active == levels.end()) {
            return error_result<std::string>(ApiStatus::NotFound, "active render level does not exist");
        }
        const auto radius = std::max(0, adjacent_level_count);
        const auto active_index = static_cast<int>(std::distance(levels.begin(), active));
        std::set<ElementId> visible_levels;
        for (auto index = std::max(0, active_index - radius);
             index <= std::min(static_cast<int>(levels.size()) - 1, active_index + radius);
             ++index) {
            visible_levels.insert(levels[static_cast<std::size_t>(index)].second);
        }
        return success_result(render_scene_to_json(build_render_scene(
            document, &visible_levels, RenderSceneDetail::Interactive)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::get_section_scene_json(Vec2 start, Vec2 end) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<std::string>(recompute.status, recompute.message);
        }
        return success_result(render_scene_to_json(build_section_scene(impl_->document(), start, end)));
    } catch (const std::exception& error) {
        return error_result<std::string>(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::export_render_scene_json(const std::string& path) const {
    namespace fs = std::filesystem;
    try {
        // A render export is a viewport operation.  Do not block it on
        // schedules, material takeoff, or the full validation report; those
        // expensive derived products are generated by their explicit report
        // APIs.  Normal mode still refreshes room-dependent scene data.
        auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
        if (!recompute.ok()) {
            return error_void(recompute.status, recompute.message);
        }
        const fs::path output(path);
        if (!output.parent_path().empty()) {
            fs::create_directories(output.parent_path());
        }
        std::ofstream file(output);
        if (!file) {
            return error_void(ApiStatus::InternalError, "failed to open render scene export path");
        }
        file << render_scene_to_json(build_render_scene(impl_->document()));
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<std::string> EngineSession::save_project_json() const {
    // Project JSON is the semantic source of truth. Saving it must not force
    // room discovery, schedules or material-cost takeoff; those are explicit
    // report operations. Geometry is regenerated lazily when a viewport or
    // export asks for it.
    ApiResult<std::string> result = query_result<std::string>([&]() {
        return impl_->project.to_json();
    });
    result.freshness = impl_->freshness.exports;
    if (result.freshness != FreshnessState::Clean) {
        result.message = "project JSON saved; derived report data remains stale";
    }
    return result;
}

ApiResult<std::string> EngineSession::save_project_json_cached(bool allow_stale) const {
    if (!allow_stale) {
        return save_project_json();
    }
    ApiResult<std::string> result = query_result<std::string>([&]() {
        return impl_->project.to_json();
    });
    result.freshness = impl_->freshness.exports;
    if (impl_->freshness.exports != FreshnessState::Clean) {
        result.message = "project JSON may include stale derived metrics";
    }
    return result;
}

ApiResult<std::string> EngineSession::get_engine_version() const {
    return success_result(std::string(kEngineVersion));
}

ApiResult<std::string> EngineSession::get_core_version() const {
    return success_result(std::string(kCoreVersion));
}

ApiResult<std::string> EngineSession::get_api_version() const {
    return success_result(std::string(kApiVersion));
}

ApiVoidResult EngineSession::set_performance_profile(PerformanceProfile profile) {
    impl_->performance_profile = profile;
    return success_void();
}

ApiResult<PerformanceProfile> EngineSession::get_performance_profile() const {
    return success_result(impl_->performance_profile);
}

ApiVoidResult EngineSession::set_compute_mode(ComputeMode mode) {
    impl_->compute_mode = mode;
    return success_void();
}

ApiResult<ComputeMode> EngineSession::get_compute_mode() const {
    return success_result(impl_->compute_mode);
}

ApiResult<ElementIdDTO> EngineSession::create_residential_template(int building_count, int story_count) {
    ElementIdDTO primary_level{};
    try {
        // Build outside the live session first.  A malformed template can
        // therefore never leave the user with a half-created project.
        auto template_project = detail::make_residential_template(building_count, story_count);
        impl_->project = std::move(template_project);
        for (const auto& element : impl_->document().elements()) {
            if (element.level() != nullptr) {
                primary_level.value = element.id();
                break;
            }
        }
        if (primary_level.value == 0) {
            return error_result<ElementIdDTO>(ApiStatus::InternalError, "residential template did not create a level");
        }
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        (void)recompute_impl(*impl_, ComputeMode::InteractivePreview);
        rebuild_spatial_index_impl(*impl_);
        return success_result(primary_level);
    } catch (const std::exception& error) {
        return error_result<ElementIdDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<ElementIdDTO> EngineSession::create_showcase_template(int template_kind) {
    ElementIdDTO primary_level{};
    try {
        auto template_project = detail::make_showcase_template(template_kind);
        impl_->project = std::move(template_project);
        for (const auto& element : impl_->document().elements()) {
            if (element.level() != nullptr) {
                primary_level.value = element.id();
                break;
            }
        }
        if (primary_level.value == 0) {
            return error_result<ElementIdDTO>(ApiStatus::InternalError, "showcase template did not create a level");
        }
        impl_->undo_stack.clear();
        impl_->redo_stack.clear();
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        (void)recompute_impl(*impl_, ComputeMode::InteractivePreview);
        rebuild_spatial_index_impl(*impl_);
        return success_result(primary_level);
    } catch (const std::exception& error) {
        return error_result<ElementIdDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<DirtySummaryDTO> EngineSession::get_dirty_summary() const {
    return success_result(build_dirty_summary(impl_->freshness));
}

ApiResult<FreshnessSummaryDTO> EngineSession::get_freshness_summary() const {
    return success_result(impl_->freshness);
}

ApiVoidResult EngineSession::recompute_dirty() {
    return recompute_impl(*impl_, impl_->compute_mode);
}

ApiVoidResult EngineSession::recompute_all_final() {
    return recompute_impl(*impl_, ComputeMode::FinalExact);
}

ApiVoidResult EngineSession::rebuild_spatial_index() {
    return query_void([&]() {
        ensure_spatial_index(*impl_);
    });
}

ApiResult<std::uint64_t> EngineSession::spatial_index_version() const {
    ensure_spatial_index(*impl_);
    return success_result(impl_->spatial_index_version);
}

ApiResult<SpatialIndexStatsDTO> EngineSession::spatial_index_stats() const {
    ensure_spatial_index(*impl_);
    std::size_t total_entries = 0;
    std::size_t total_buckets = 0;
    std::size_t total_bucket_occupancy = 0;
    std::size_t max_bucket_occupancy = 0;
    for (const auto& [_, level_index] : impl_->spatial_index_by_level) {
        total_entries += level_index.entries.size();
        total_buckets += level_index.buckets.size();
        for (const auto& [__, indices] : level_index.buckets) {
            total_bucket_occupancy += indices.size();
            max_bucket_occupancy = std::max(max_bucket_occupancy, indices.size());
        }
    }
    return success_result(SpatialIndexStatsDTO{
        .version = impl_->spatial_index_version,
        .element_bounds_count = total_entries,
        .bucket_count = total_buckets,
        .average_bucket_occupancy = total_buckets == 0 ? 0.0 : static_cast<double>(total_bucket_occupancy) / static_cast<double>(total_buckets),
        .max_bucket_occupancy = max_bucket_occupancy,
        .dirty = impl_->spatial_index_dirty,
    });
}

ApiResult<std::vector<ElementSummaryDTO>> EngineSession::query_rect(ElementIdDTO level_id, AABB2D bounds) const {
    ensure_spatial_index(*impl_);
    const auto* level_index = find_level_spatial_index(*impl_, level_id.value);
    if (level_index == nullptr) {
        return error_result<std::vector<ElementSummaryDTO>>(ApiStatus::NotFound, "level spatial index not found");
    }

    std::vector<ElementSummaryDTO> result;
    for (const auto entry_index : query_level_indices(*level_index, bounds)) {
        const auto& entry = level_index->entries.at(entry_index);
        const auto* element = impl_->document().find_ptr(entry.element_id);
        result.push_back(ElementSummaryDTO{
            .id = to_id(entry.element_id),
            .kind = entry.kind,
            .name = element == nullptr ? std::string{} : std::string(element->name()),
        });
    }
    return success_result(std::move(result));
}

ApiResult<ElementIdDTO> EngineSession::create_level(std::string name, double elevation_meters, double default_wall_height_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_level", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_level(std::move(name), elevation_meters, default_wall_height_meters));
    });
}

ApiVoidResult EngineSession::update_level(
    std::uint64_t level_id,
    std::optional<std::string> name,
    std::optional<double> elevation_meters,
    std::optional<double> default_wall_height_meters
) {
    return apply_mutation(*impl_, "update_level", [&](Document& document) {
        document.update_level(level_id, std::move(name), elevation_meters, default_wall_height_meters);
    });
}

ApiVoidResult EngineSession::move_level_elevation(std::uint64_t level_id, double elevation_meters) {
    return apply_mutation(*impl_, "move_level_elevation", [&](Document& document) {
        document.move_level_elevation(level_id, elevation_meters);
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::copy_elements_to_levels(
    const std::vector<ElementIdDTO>& element_ids,
    const std::vector<ElementIdDTO>& target_level_ids
) {
    std::vector<ElementIdDTO> out_ids;
    return apply_mutation_with_value(*impl_, "copy_elements_to_levels", out_ids, [&](Document& document, std::vector<ElementIdDTO>& out) {
        std::vector<ElementId> raw_elem_ids;
        raw_elem_ids.reserve(element_ids.size());
        for (const auto id : element_ids) raw_elem_ids.push_back(id.value);

        std::vector<ElementId> raw_target_ids;
        raw_target_ids.reserve(target_level_ids.size());
        for (const auto id : target_level_ids) raw_target_ids.push_back(id.value);

        const auto created = document.copy_elements_to_levels(raw_elem_ids, raw_target_ids);
        out.reserve(created.size());
        for (const auto id : created) out.push_back(to_id(id));
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::copy_level_elements(
    ElementIdDTO source_level_id,
    const std::vector<ElementIdDTO>& target_level_ids
) {
    std::vector<ElementIdDTO> out_ids;
    return apply_mutation_with_value(*impl_, "copy_level_elements", out_ids, [&](Document& document, std::vector<ElementIdDTO>& out) {
        std::vector<ElementId> raw_target_ids;
        raw_target_ids.reserve(target_level_ids.size());
        for (const auto id : target_level_ids) raw_target_ids.push_back(id.value);

        const auto created = document.copy_level_elements(source_level_id.value, raw_target_ids);
        out.reserve(created.size());
        for (const auto id : created) out.push_back(to_id(id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_wall(
    std::string name,
    Vec2 start,
    Vec2 end,
    double thickness_meters,
    double height_meters,
    std::uint64_t level_id,
    std::uint64_t wall_type_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_wall", created, [&](Document& document, ElementIdDTO& out) {
        if (wall_type_id == 0) {
            wall_type_id = tbe::core::find_default_project_catalog(document).basic_wall_type;
        }
        out = to_id(document.create_wall(
            std::move(name),
            Line2{.start = to_point(start), .end = to_point(end)},
            thickness_meters,
            height_meters,
            level_id,
            0,
            wall_type_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_curved_wall(
    std::string name,
    Vec2 start,
    Vec2 end,
    Vec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians,
    double thickness_meters,
    double height_meters,
    std::uint64_t level_id,
    std::uint64_t wall_type_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_curved_wall", created, [&](Document& document, ElementIdDTO& out) {
        if (wall_type_id == 0) {
            wall_type_id = tbe::core::find_default_project_catalog(document).basic_wall_type;
        }
        out = to_id(document.create_curved_wall(
            std::move(name),
            Line2{.start = to_point(start), .end = to_point(end)},
            tbe::core::WallArcData{
                .center = to_point(center),
                .radius_meters = radius_meters,
                .start_angle_radians = start_angle_radians,
                .sweep_radians = sweep_radians,
            },
            thickness_meters,
            height_meters,
            level_id,
            0,
            wall_type_id));
    });
}

ApiVoidResult EngineSession::set_wall_type(std::uint64_t wall_id, std::uint64_t wall_type_id) {
    return apply_mutation(*impl_, "set_wall_type", [&](Document& document) {
        document.set_wall_type(wall_id, wall_type_id);
    });
}

ApiResult<ElementIdDTO> EngineSession::create_wall_type(
    ApiWallTypeCategory category,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_wall_type", created, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        auto wall_type_id = document.create_wall_type(std::move(name), std::move(core_layers), to_core_wall_type_category(category));
        if (core_start_layer >= 0 || core_end_layer >= 0) {
            auto wall_type = *document.get_wall_type(wall_type_id);
            wall_type.core_start_layer = core_start_layer;
            wall_type.core_end_layer = core_end_layer;
            document.update_wall_type(std::move(wall_type));
        }
        out = to_id(wall_type_id);
    });
}

ApiResult<ElementIdDTO> EngineSession::upsert_wall_type_for_wall(
    std::uint64_t wall_id,
    ApiWallTypeCategory category,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO selected{};
    return apply_mutation_with_value(*impl_, "upsert_wall_type_for_wall", selected, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        const auto wall_type_id = document.upsert_wall_type_for_wall(
            wall_id,
            std::move(name),
            std::move(core_layers),
            to_core_wall_type_category(category),
            core_start_layer,
            core_end_layer);
        out = to_id(wall_type_id);
    });
}

ApiVoidResult EngineSession::update_wall_type(WallTypeDTO wall_type) {
    return apply_mutation(*impl_, "update_wall_type", [&](Document& document) {
        tbe::core::WallTypeData core_type{
            .wall_type_id = wall_type.id.value,
            .name = std::move(wall_type.name),
            .category = to_core_wall_type_category(wall_type.category),
            .core_start_layer = wall_type.core_start_layer,
            .core_end_layer = wall_type.core_end_layer,
        };
        core_type.layers = to_core_layers(wall_type.layers);
        document.update_wall_type(std::move(core_type));
    });
}

ApiResult<std::vector<WallTypeDTO>> EngineSession::list_wall_types() const {
    return query_result<std::vector<WallTypeDTO>>([&]() {
        std::vector<WallTypeDTO> rows;
        for (const auto& [wall_type_id, wall_type] : impl_->document().wall_types()) {
        WallTypeDTO row{
                .id = to_id(wall_type_id),
                .name = wall_type.name,
                .category = to_api_wall_type_category(wall_type.category),
                .total_thickness_meters = std::accumulate(wall_type.layers.begin(), wall_type.layers.end(), 0.0, [](double total, const auto& layer) { return total + layer.thickness_meters; }),
                .core_start_layer = wall_type.core_start_layer,
                .core_end_layer = wall_type.core_end_layer,
            };
            for (const auto& layer : wall_type.layers) {
                row.layers.push_back(AssemblyLayerDTO{
                    .material_id = to_id(layer.material_id),
                    .thickness_meters = layer.thickness_meters,
                    .function = to_api_layer_function(layer.function),
                    .priority = layer.priority,
                    .structural = layer.structural,
                    .side = to_api_layer_side(layer.side),
                    .wraps_openings = layer.wraps_openings,
                    .wraps_ends = layer.wraps_ends,
                });
            }
            rows.push_back(std::move(row));
        }
        return rows;
    });
}

ApiVoidResult EngineSession::set_wall_level_constraints(
    std::uint64_t wall_id,
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    double base_offset_meters,
    double top_offset_meters,
    ApiWallHeightMode height_mode
) {
    return apply_mutation(*impl_, "set_wall_level_constraints", [&](Document& document) {
        document.set_wall_level_constraints(
            wall_id,
            base_level_id,
            top_level_id,
            base_offset_meters,
            top_offset_meters,
            to_core_wall_height_mode(height_mode)
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_door(std::string name, std::uint64_t host_wall_id, double offset_meters, double width_meters, double height_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_door", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_door(std::move(name), host_wall_id, offset_meters, width_meters, height_meters));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_window(
    std::string name,
    std::uint64_t host_wall_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_window", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_window(std::move(name), host_wall_id, offset_meters, width_meters, height_meters, sill_height_meters));
    });
}

ApiVoidResult EngineSession::set_opening_level_lock(std::uint64_t opening_id, bool locked) {
    return apply_mutation(*impl_, "set_opening_level_lock", [&](Document& document) {
        document.set_opening_level_lock(opening_id, locked);
    });
}

ApiVoidResult EngineSession::set_opening_level(std::uint64_t opening_id, std::uint64_t level_id) {
    return apply_mutation(*impl_, "set_opening_level", [&](Document& document) {
        document.set_opening_level(opening_id, level_id);
    });
}

ApiVoidResult EngineSession::set_opening_level_constraint(
    std::uint64_t opening_id,
    std::uint64_t level_id,
    double level_offset_meters
) {
    return apply_mutation(*impl_, "set_opening_level_constraint", [&](Document& document) {
        document.set_opening_level_constraint(opening_id, level_id, level_offset_meters);
    });
}

ApiResult<std::vector<ElementIdDTO>> EngineSession::create_elements_from_profile(ProfileDraftDTO draft) {
    std::vector<ElementIdDTO> created;
    return apply_mutation_with_value(*impl_, "create_elements_from_profile", created, [&](Document& document, std::vector<ElementIdDTO>& out) {
        tbe::core::ProfileDraft core_draft{
            .mode = to_core_profile_mode(draft.mode),
            .target_kind = to_core_profile_target(draft.target_kind),
            .level_id = draft.level_id.value,
            .closed = draft.closed,
            .thickness_meters = draft.thickness_meters,
            .height_meters = draft.height_meters,
            .vertical_offset_meters = draft.vertical_offset_meters,
            .material_id = draft.material_id.value,
            .assembly_id = draft.assembly_id.value,
            .roof_type = to_core_roof_type(draft.roof_type),
        };
        core_draft.points.reserve(draft.points.size());
        for (const auto& point : draft.points) {
            core_draft.points.push_back(to_point(point));
        }
        core_draft.picked_wall_ids.reserve(draft.picked_wall_ids.size());
        for (const auto& wall_id : draft.picked_wall_ids) {
            core_draft.picked_wall_ids.push_back(wall_id.value);
        }
        for (const auto id : document.create_elements_from_profile(core_draft)) {
            out.push_back(to_id(id));
        }
    });
}

ApiResult<std::vector<RoomDTO>> EngineSession::detect_rooms() {
    std::vector<RoomDTO> rooms;
    auto result = apply_mutation_with_value(*impl_, "detect_rooms", rooms, [&](Document& document, std::vector<RoomDTO>& out) {
        const auto room_ids = document.detect_rooms();
        out.reserve(room_ids.size());
        for (const auto room_id : room_ids) {
            const auto* element = document.find_ptr(room_id);
            if (element != nullptr && element->room() != nullptr) {
                out.push_back(to_room_dto(*element));
            }
        }
    });
    if (result.ok() && result.value.has_value()) {
        impl_->cached_rooms = *result.value;
        impl_->freshness.room_metrics = FreshnessState::Clean;
        impl_->freshness.geometry = dirty_or_stale(impl_->freshness.geometry);
        impl_->freshness.schedules = dirty_or_stale(impl_->freshness.schedules);
        result.freshness = FreshnessState::Clean;
    }
    return result;
}

ApiVoidResult EngineSession::auto_join_walls() {
    return apply_mutation(*impl_, "auto_join_walls", [&](Document& document) {
        document.auto_join_walls();
    });
}

ApiVoidResult EngineSession::set_wall_axis(std::uint64_t wall_id, Vec2 start, Vec2 end) {
    return apply_mutation(*impl_, "set_wall_axis", [&](Document& document) {
        document.set_wall_axis_with_joins(wall_id, Line2{.start = to_point(start), .end = to_point(end)});
    });
}

ApiVoidResult EngineSession::set_wall_join_allowed(std::uint64_t wall_id, bool start_allowed, bool end_allowed) {
    return apply_mutation(*impl_, "set_wall_join_allowed", [&](Document& document) {
        document.set_wall_join_allowed(wall_id, start_allowed, end_allowed);
    });
}

ApiVoidResult EngineSession::flip_wall(std::uint64_t wall_id) {
    return apply_mutation(*impl_, "flip_wall", [&](Document& document) {
        document.flip_wall(wall_id);
    });
}

ApiVoidResult EngineSession::set_curved_wall_geometry(
    std::uint64_t wall_id,
    Vec2 start,
    Vec2 end,
    Vec2 center,
    double radius_meters,
    double start_angle_radians,
    double sweep_radians
) {
    return apply_mutation(*impl_, "set_curved_wall_geometry", [&](Document& document) {
        document.set_curved_wall_geometry(
            wall_id,
            Line2{.start = to_point(start), .end = to_point(end)},
            tbe::core::WallArcData{
                .center = to_point(center),
                .radius_meters = radius_meters,
                .start_angle_radians = start_angle_radians,
                .sweep_radians = sweep_radians,
            }
        );
    });
}

ApiVoidResult EngineSession::trim_extend_walls(
    std::uint64_t first_wall_id,
    bool first_uses_start,
    std::uint64_t second_wall_id,
    bool second_uses_start
) {
    return apply_mutation(*impl_, "trim_extend_walls", [&](Document& document) {
        document.trim_extend_walls(
            first_wall_id,
            first_uses_start,
            second_wall_id,
            second_uses_start
        );
    });
}

ApiVoidResult EngineSession::update_wall_properties(std::uint64_t wall_id, double thickness_meters, double height_meters, std::uint64_t wall_type_id) {
    return apply_mutation(*impl_, "update_wall_properties", [&](Document& document) {
        document.set_wall_properties(wall_id, thickness_meters, height_meters, wall_type_id);
    });
}

ApiVoidResult EngineSession::set_element_assembly(std::uint64_t element_id, std::uint64_t assembly_id) {
    return apply_mutation(*impl_, "set_element_assembly", [&](Document& document) {
        document.set_element_assembly(element_id, assembly_id);
    });
}

ApiVoidResult EngineSession::apply_material_to_element(std::uint64_t element_id, std::uint64_t material_id) {
    return apply_mutation(*impl_, "apply_material_to_element", [&](Document& document) {
        document.set_element_material(element_id, material_id);
    });
}

ApiVoidResult EngineSession::set_element_family_reference(
    std::uint64_t element_id,
    std::string family_asset_id,
    std::string family_name,
    std::string family_type_id,
    std::string family_type_name,
    std::string family_category,
    std::string family_asset_path,
    std::string family_parameter_definitions_json,
    std::string family_parameter_values_json,
    std::string family_plan_svg
) {
    return apply_mutation(*impl_, "set_element_family_reference", [&](Document& document) {
        document.set_element_family_reference(
            element_id,
            std::move(family_asset_id),
            std::move(family_name),
            std::move(family_type_id),
            std::move(family_type_name),
            std::move(family_category),
            std::move(family_asset_path),
            std::move(family_parameter_definitions_json),
            std::move(family_parameter_values_json),
            std::move(family_plan_svg)
        );
    });
}

ApiVoidResult EngineSession::move_element(std::uint64_t element_id, double delta_x, double delta_y) {
    return apply_mutation(*impl_, "move_element", [&](Document& document) {
        document.move_element(element_id, {.x = delta_x, .y = delta_y});
    });
}

ApiVoidResult EngineSession::rotate_element(std::uint64_t element_id, double angle_radians, double center_x, double center_y) {
    return apply_mutation(*impl_, "rotate_element", [&](Document& document) {
        document.rotate_element(element_id, angle_radians, {.x = center_x, .y = center_y});
    });
}

ApiVoidResult EngineSession::update_family_instance(
    std::uint64_t element_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::vector<Vec3> vertices,
    std::vector<std::uint32_t> indices
) {
    return apply_mutation(*impl_, "update_family_instance", [&](Document& document) {
        MeshBuffer mesh{};
        mesh.vertices.reserve(vertices.size());
        for (const auto& vertex : vertices) {
            mesh.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z});
        }
        mesh.indices = std::move(indices);
        document.update_family_instance(
            element_id,
            to_point(position),
            width_meters,
            depth_meters,
            height_meters,
            std::move(mesh)
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_material(
    std::string name,
    ApiMaterialCategory category,
    std::optional<double> density_kg_per_m3,
    std::optional<double> unit_cost,
    std::string display_color
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_material", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_material(
            std::move(name),
            to_core_material_category(category),
            density_kg_per_m3,
            unit_cost,
            {},
            std::move(display_color)
        ));
    });
}

ApiVoidResult EngineSession::update_material(MaterialDTO material) {
    return apply_mutation(*impl_, "update_material", [&](Document& document) {
        document.update_material(tbe::core::MaterialDefinition{
            .material_id = material.id.value,
            .name = std::move(material.name),
            .category = to_core_material_category(material.category),
            .density_kg_per_m3 = material.density_kg_per_m3,
            .unit_cost = material.unit_cost,
            .display_color = std::move(material.display_color),
        });
    });
}

ApiResult<std::vector<MaterialDTO>> EngineSession::list_materials() const {
    return query_result<std::vector<MaterialDTO>>([&]() {
        std::vector<MaterialDTO> rows;
        for (const auto& [material_id, material] : impl_->document().materials()) {
            rows.push_back(MaterialDTO{
                .id = to_id(material_id),
                .name = material.name,
                .category = to_api_material_category(material.category),
                .density_kg_per_m3 = material.density_kg_per_m3,
                .unit_cost = material.unit_cost,
                .display_color = material.display_color,
            });
        }
        return rows;
    });
}

ApiResult<ElementIdDTO> EngineSession::create_layered_assembly(
    ApiLayeredAssemblyKind kind,
    std::string name,
    std::vector<AssemblyLayerDTO> layers,
    int core_start_layer,
    int core_end_layer
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_layered_assembly", created, [&](Document& document, ElementIdDTO& out) {
        auto core_layers = to_core_layers(layers);
        auto assembly_id = document.create_layered_assembly(to_core_assembly_kind(kind), std::move(name), std::move(core_layers));
        if (core_start_layer >= 0 || core_end_layer >= 0) {
            auto assembly = *document.get_layered_assembly(assembly_id);
            assembly.core_start_layer = core_start_layer;
            assembly.core_end_layer = core_end_layer;
            document.update_layered_assembly(std::move(assembly));
        }
        out = to_id(assembly_id);
    });
}

ApiVoidResult EngineSession::update_layered_assembly(LayeredAssemblyDTO assembly) {
    return apply_mutation(*impl_, "update_layered_assembly", [&](Document& document) {
        tbe::core::LayeredAssemblyData core_assembly{
            .assembly_id = assembly.id.value,
            .kind = to_core_assembly_kind(assembly.kind),
            .name = std::move(assembly.name),
        };
        core_assembly.layers = to_core_layers(assembly.layers);
        core_assembly.core_start_layer = assembly.core_start_layer;
        core_assembly.core_end_layer = assembly.core_end_layer;
        document.update_layered_assembly(std::move(core_assembly));
    });
}

ApiResult<std::vector<LayeredAssemblyDTO>> EngineSession::list_layered_assemblies() const {
    return query_result<std::vector<LayeredAssemblyDTO>>([&]() {
        std::vector<LayeredAssemblyDTO> rows;
        for (const auto& [assembly_id, assembly] : impl_->document().layered_assemblies()) {
            LayeredAssemblyDTO row{
                .id = to_id(assembly_id),
                .kind = to_api_assembly_kind(assembly.kind),
                .name = assembly.name,
                .core_start_layer = assembly.core_start_layer,
                .core_end_layer = assembly.core_end_layer,
            };
            for (const auto& layer : assembly.layers) {
                row.layers.push_back(AssemblyLayerDTO{
                    .material_id = to_id(layer.material_id),
                    .thickness_meters = layer.thickness_meters,
                    .function = to_api_layer_function(layer.function),
                    .priority = layer.priority,
                    .structural = layer.structural,
                    .side = to_api_layer_side(layer.side),
                    .wraps_openings = layer.wraps_openings,
                    .wraps_ends = layer.wraps_ends,
                });
            }
            rows.push_back(std::move(row));
        }
        return rows;
    });
}

ApiVoidResult EngineSession::update_roof_properties(
    std::uint64_t roof_id, ApiRoofType roof_type,
    std::optional<double> slope_degrees, std::optional<double> overhang_meters
) {
    return apply_mutation(*impl_, "update_roof_properties", [&](Document& document) {
        document.update_roof_properties(roof_id, to_core_roof_type(roof_type), slope_degrees, overhang_meters);
    });
}

ApiVoidResult EngineSession::set_roof_level(std::uint64_t roof_id, std::uint64_t level_id) {
    return apply_mutation(*impl_, "set_roof_level", [&](Document& document) {
        document.set_roof_level(roof_id, level_id);
    });
}

ApiVoidResult EngineSession::set_structural_wall_cut(std::uint64_t wall_id, std::uint64_t cutter_id, bool enabled, double clearance_meters) {
    return apply_mutation(*impl_, "set_structural_wall_cut", [&](Document& document) {
        document.set_structural_wall_cut(wall_id, cutter_id, enabled, clearance_meters);
    });
}

ApiVoidResult EngineSession::set_beam_column_join(std::uint64_t beam_id, std::uint64_t column_id, bool enabled) {
    return apply_mutation(*impl_, "set_beam_column_join", [&](Document& document) {
        document.set_beam_column_join(beam_id, column_id, enabled);
    });
}

ApiResult<ElementIdDTO> EngineSession::split_wall(std::uint64_t wall_id, double offset_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "split_wall", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.split_wall(wall_id, offset_meters));
    });
}

ApiVoidResult EngineSession::delete_element(std::uint64_t element_id) {
    return apply_mutation(*impl_, "delete_element", [&](Document& document) {
        document.delete_element(element_id);
    });
}

ApiVoidResult EngineSession::move_hosted_opening(std::uint64_t opening_id, double offset_meters) {
    return apply_mutation(*impl_, "move_hosted_opening", [&](Document& document) {
        document.move_hosted_opening(opening_id, offset_meters);
    });
}

ApiVoidResult EngineSession::resize_door(std::uint64_t door_id, double width_meters, double height_meters) {
    return apply_mutation(*impl_, "resize_door", [&](Document& document) {
        document.resize_door(door_id, width_meters, height_meters);
    });
}

ApiVoidResult EngineSession::resize_window(std::uint64_t window_id, double width_meters, double height_meters, double sill_height_meters) {
    return apply_mutation(*impl_, "resize_window", [&](Document& document) {
        document.resize_window(window_id, width_meters, height_meters, sill_height_meters);
    });
}

ApiVoidResult EngineSession::update_hosted_opening(
    std::uint64_t opening_id,
    double offset_meters,
    double width_meters,
    double height_meters,
    double sill_height_meters
) {
    return apply_mutation(*impl_, "update_hosted_opening", [&](Document& document) {
        document.update_hosted_opening(
            opening_id,
            offset_meters,
            width_meters,
            height_meters,
            sill_height_meters
        );
    });
}

ApiResult<ElementIdDTO> EngineSession::create_floor_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_floor_system_for_room", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_floor_system_for_room(room_id, assembly_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_ceiling_system_for_room(std::uint64_t room_id, std::uint64_t assembly_id, double height_offset_meters) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_ceiling_system_for_room", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_ceiling_system_for_room(room_id, assembly_id, height_offset_meters));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_roof(
    std::uint64_t level_id,
    std::vector<Vec2> boundary_polygon,
    ApiRoofType roof_type,
    double thickness_meters,
    std::uint64_t material_id,
    std::uint64_t assembly_id,
    std::optional<double> slope_degrees,
    std::optional<double> overhang_meters
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_roof", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_roof(
            level_id,
            to_point_list(boundary_polygon),
            to_core_roof_type(roof_type),
            thickness_meters,
            material_id,
            assembly_id,
            slope_degrees,
            overhang_meters
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_column(
    std::uint64_t level_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_column", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_column(level_id, to_point(position), width_meters, depth_meters, height_meters, material_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_proxy(
    std::string name,
    std::uint64_t level_id,
    Vec2 position,
    double width_meters,
    double depth_meters,
    double height_meters,
    std::vector<Vec3> vertices,
    std::vector<std::uint32_t> indices
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_proxy", created, [&](Document& document, ElementIdDTO& out) {
        if (vertices.empty() || indices.empty() || indices.size() % 3 != 0) {
            throw std::invalid_argument("family proxy mesh must contain triangles");
        }
        for (const auto index : indices) {
            if (index >= vertices.size()) {
                throw std::invalid_argument("family proxy mesh index is out of range");
            }
        }
        MeshBuffer mesh{};
        mesh.vertices.reserve(vertices.size());
        for (const auto& vertex : vertices) {
            mesh.vertices.push_back(Point3{.x = vertex.x, .y = vertex.y, .z = vertex.z});
        }
        mesh.indices = std::move(indices);
        out = to_id(document.create_proxy(
            std::move(name),
            level_id,
            to_point(position),
            width_meters,
            depth_meters,
            height_meters,
            std::move(mesh)
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_beam(
    std::uint64_t level_id,
    Vec2 start,
    Vec2 end,
    double width_meters,
    double height_meters,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_beam", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_beam(level_id, to_point(start), to_point(end), width_meters, height_meters, material_id));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_stair(
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    Vec2 start,
    Vec2 direction,
    double width_meters,
    double total_rise_meters,
    double total_run_meters,
    int riser_count,
    int tread_count,
    std::uint64_t material_id
) {
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_stair", created, [&](Document& document, ElementIdDTO& out) {
        out = to_id(document.create_stair(
            base_level_id,
            top_level_id,
            to_point(start),
            to_point(direction),
            width_meters,
            total_rise_meters,
            total_run_meters,
            riser_count,
            tread_count,
            material_id
        ));
    });
}

ApiResult<ElementIdDTO> EngineSession::create_stair_layout(
    std::uint64_t base_level_id,
    std::uint64_t top_level_id,
    const std::vector<Vec2>& path_points,
    double width_meters,
    double total_rise_meters,
    int riser_count,
    int tread_count,
    double landing_depth_meters,
    int layout_kind,
    bool railing_enabled,
    std::uint64_t material_id
) {
    if (layout_kind < 0 || layout_kind > 2) {
        return error_result<ElementIdDTO>(ApiStatus::InvalidArgument, "stair layout kind is invalid");
    }
    ElementIdDTO created{};
    return apply_mutation_with_value(*impl_, "create_stair_layout", created, [&](Document& document, ElementIdDTO& out) {
        std::vector<tbe::core::Point2> points;
        points.reserve(path_points.size());
        for (const auto& point : path_points) {
            points.push_back(to_point(point));
        }
        out = to_id(document.create_stair_layout(
            base_level_id,
            top_level_id,
            std::move(points),
            width_meters,
            total_rise_meters,
            riser_count,
            tread_count,
            landing_depth_meters,
            static_cast<tbe::core::StairLayoutKind>(layout_kind),
            railing_enabled,
            material_id
        ));
    });
}

ApiVoidResult EngineSession::update_stair_layout(
    std::uint64_t stair_id,
    const std::vector<Vec2>& path_points,
    double width_meters,
    double landing_depth_meters,
    int layout_kind,
    bool railing_enabled
) {
    if (layout_kind < 0 || layout_kind > 2) {
        return error_void(ApiStatus::InvalidArgument, "stair layout kind is invalid");
    }
    return apply_mutation(*impl_, "update_stair_layout", [&](Document& document) {
        std::vector<tbe::core::Point2> points;
        points.reserve(path_points.size());
        for (const auto& point : path_points) {
            points.push_back(to_point(point));
        }
        document.update_stair_layout(
            stair_id,
            std::move(points),
            width_meters,
            landing_depth_meters,
            static_cast<tbe::core::StairLayoutKind>(layout_kind),
            railing_enabled
        );
    });
}

ApiVoidResult EngineSession::undo() {
    if (impl_->undo_stack.empty()) {
        return error_void(ApiStatus::NotFound, "no API undo transaction available");
    }
    try {
        auto transaction = impl_->undo_stack.back();
        impl_->undo_stack.pop_back();
        impl_->project = Project::from_json(transaction.before_json);
        impl_->redo_stack.push_back(std::move(transaction));
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::export_ifc(const std::string& path) const {
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
        if (!recompute.ok()) return error_void(recompute.status, recompute.message);
        tbe::core::IfcExchangeReport report;
        tbe::core::export_ifc(impl_->document(), path, &report);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiVoidResult EngineSession::import_ifc(const std::string& path, LoadMode mode) {
    try {
        tbe::core::IfcExchangeReport report;
        auto imported = tbe::core::import_ifc(path, std::filesystem::path(path).stem().string(), &report);
        if (report.imported_elements == 0 && !report.warnings.empty()) {
            return error_void(ApiStatus::InvalidArgument, report.warnings.front());
        }
        const auto before = impl_->project.to_json();
        impl_->project = Project(std::string(imported.name()));
        impl_->project.active_document() = std::move(imported);
        // IFC import returns a raw Document, so it bypasses Project's normal
        // constructor bootstrap. Re-enter the same catalog/migration
        // boundary used by new projects and JSON loads before exposing the
        // imported document to the session or Flutter.
        impl_->project.active_document().normalize_wall_type_sources();
        (void)tbe::core::ensure_default_project_catalog(impl_->project.active_document());
        impl_->clear_caches();
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        if (mode == LoadMode::Repair) {
            (void)repair_project_impl(*impl_, RepairOptionsDTO{});
        }
        impl_->undo_stack.clear();
        impl_->undo_stack.push_back(SessionTransaction{"Import IFC", before, impl_->project.to_json()});
        impl_->redo_stack.clear();
        auto result = success_void();
        for (const auto& warning : report.warnings) result.message += warning + " ";
        return result;
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<BimCacheStatsDTO> EngineSession::compile_bim_cache(
    const std::string& source_ifc_path,
    const std::string& cache_path
) const {
    namespace fs = std::filesystem;
    try {
        auto recompute = recompute_impl(*impl_, ComputeMode::InteractivePreview);
        if (!recompute.ok()) {
            return error_result<BimCacheStatsDTO>(recompute.status, recompute.message);
        }
        // The cache deliberately compiles the interactive runtime scene. Exact
        // authoring geometry remains in the Document/source IFC; this artifact
        // is only the chunked representation used to draw and pick quickly.
        auto compiled = runtime_cache::compile(
            build_render_scene(impl_->document(), nullptr, RenderSceneDetail::Interactive),
            runtime_cache::source_signature(source_ifc_path)
        );
        runtime_cache::write_file(cache_path, compiled);
        return success_result(runtime_cache::stats_for(
            compiled,
            static_cast<std::size_t>(fs::file_size(cache_path)),
            true
        ));
    } catch (const std::exception& error) {
        return error_result<BimCacheStatsDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<BimCacheStatsDTO> EngineSession::inspect_bim_cache(
    const std::string& source_ifc_path,
    const std::string& cache_path
) const {
    namespace fs = std::filesystem;
    try {
        const auto cached = runtime_cache::read_file(cache_path, source_ifc_path);
        return success_result(runtime_cache::stats_for(
            cached,
            static_cast<std::size_t>(fs::file_size(cache_path)),
            true
        ));
    } catch (const std::exception& error) {
        return error_result<BimCacheStatsDTO>(status_from_exception(error), error.what());
    }
}

ApiResult<UnitSettingsDTO> EngineSession::get_unit_settings() const {
    const auto& settings = impl_->document().unit_settings();
    return success_result(UnitSettingsDTO{
        .system = std::string(tbe::core::unit_system_to_string(settings.system)),
        .length = std::string(tbe::core::length_unit_to_string(settings.length)),
        .angle = settings.angle,
    });
}

ApiVoidResult EngineSession::set_unit_settings(UnitSettingsDTO settings) {
    return apply_mutation(*impl_, "Set project units", [&](Document& document) {
        document.set_unit_settings(UnitSettings{
            .system = tbe::core::string_to_unit_system(settings.system),
            .length = tbe::core::string_to_length_unit(settings.length),
            .angle = std::move(settings.angle),
        });
    });
}

ApiResult<HistorySummaryDTO> EngineSession::get_history_summary() const {
    return query_result<HistorySummaryDTO>([&]() {
        return HistorySummaryDTO{
            .undo_count = impl_->undo_stack.size(),
            .redo_count = impl_->redo_stack.size(),
        };
    });
}

ApiVoidResult EngineSession::redo() {
    if (impl_->redo_stack.empty()) {
        return error_void(ApiStatus::NotFound, "no API redo transaction available");
    }
    try {
        auto transaction = impl_->redo_stack.back();
        impl_->redo_stack.pop_back();
        impl_->project = Project::from_json(transaction.after_json);
        push_capped_undo_transaction(impl_->undo_stack, std::move(transaction));
        impl_->clear_caches();
        impl_->freshness = FreshnessSummaryDTO{};
        impl_->mark_all_derived_dirty();
        rebuild_spatial_index_impl(*impl_);
        return success_void();
    } catch (const std::exception& error) {
        return error_void(status_from_exception(error), error.what());
    }
}

ApiResult<std::vector<ElementSummaryDTO>> EngineSession::list_elements() const {
    return query_result<std::vector<ElementSummaryDTO>>([&]() {
        std::vector<ElementSummaryDTO> rows;
        rows.reserve(impl_->document().elements().size());
        for (const auto& element : impl_->document().elements()) {
            rows.push_back(to_element_summary(element));
        }
        return rows;
    });
}

ApiResult<ElementSummaryDTO> EngineSession::get_element_summary(std::uint64_t element_id) const {
    return query_result<ElementSummaryDTO>([&]() {
        const auto* element = impl_->document().find_ptr(element_id);
        if (element == nullptr) {
            throw std::invalid_argument("element does not exist");
        }
        return to_element_summary(*element);
    });
}

ApiResult<WallDTO> EngineSession::get_wall(std::uint64_t wall_id) const {
    return query_result<WallDTO>([&]() {
        const auto* element = impl_->document().find_ptr(wall_id);
        if (element == nullptr || element->wall() == nullptr) {
            throw std::invalid_argument("wall does not exist");
        }
        const auto* wall = element->wall();
        return WallDTO{
            .id = to_id(element->id()),
            .name = std::string(element->name()),
            .level_id = to_id(wall->level_id),
            .start = to_vec2(wall->axis.start),
            .end = to_vec2(wall->axis.end),
            .thickness_meters = wall->thickness_meters,
            .height_meters = wall->height_meters,
        };
    });
}

ApiResult<std::vector<RoomDTO>> EngineSession::get_rooms() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<RoomDTO>>(recompute.status, recompute.message);
    }
    ApiResult<std::vector<RoomDTO>> result = success_result(impl_->cached_rooms.value_or(build_room_cache(impl_->document())));
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomDTO>> EngineSession::get_cached_rooms() const {
    ApiResult<std::vector<RoomDTO>> result;
    result.freshness = impl_->freshness.room_metrics;
    if (impl_->cached_rooms.has_value()) {
        result.value = *impl_->cached_rooms;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached room data available";
    return result;
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::get_wall_schedule() const {
    return const_cast<EngineSession*>(this)->generate_wall_schedule();
}

ApiResult<std::vector<SlabScheduleDTO>> EngineSession::get_slab_schedule() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<SlabScheduleDTO>>(recompute.status, recompute.message);
    }
    std::vector<SlabScheduleDTO> rows;
    for (const auto& row : impl_->document().generate_slab_schedule()) {
        SlabScheduleDTO dto{
            .slab_id = to_id(row.slab_id),
            .level_id = to_id(row.level_id),
            .area_square_meters = row.area_square_meters,
            .thickness_meters = row.thickness_meters,
            .volume_cubic_meters = row.volume_cubic_meters,
            .material_or_assembly_name = row.material_or_assembly_name,
        };
        for (const auto& [material_id, volume] : row.material_volume_by_id) {
            dto.material_volume_by_id[material_id] = volume;
        }
        for (const auto& [material_id, cost] : row.material_cost_by_id) {
            dto.material_cost_by_id[material_id] = cost;
        }
        rows.push_back(std::move(dto));
    }
    return success_result(std::move(rows));
}

ApiResult<std::vector<WallScheduleDTO>> EngineSession::get_cached_wall_schedule() const {
    ApiResult<std::vector<WallScheduleDTO>> result;
    result.freshness = impl_->freshness.schedules;
    if (impl_->cached_wall_schedule.has_value()) {
        result.value = *impl_->cached_wall_schedule;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached wall schedule available";
    return result;
}

ApiResult<std::vector<OpeningScheduleDTO>> EngineSession::get_opening_schedule() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::Normal);
    if (!recompute.ok()) {
        return error_result<std::vector<OpeningScheduleDTO>>(recompute.status, recompute.message);
    }
    impl_->cached_opening_schedule = build_opening_schedule_cache(impl_->document());
    ApiResult<std::vector<OpeningScheduleDTO>> result = success_result(*impl_->cached_opening_schedule);
    result.freshness = FreshnessState::Clean;
    return result;
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::get_room_schedule() const {
    return const_cast<EngineSession*>(this)->generate_room_schedule();
}

ApiResult<std::vector<RoomScheduleDTO>> EngineSession::get_cached_room_schedule() const {
    ApiResult<std::vector<RoomScheduleDTO>> result;
    result.freshness = impl_->freshness.schedules;
    if (impl_->cached_room_schedule.has_value()) {
        result.value = *impl_->cached_room_schedule;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached room schedule available";
    return result;
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::get_material_takeoff_summary() const {
    return const_cast<EngineSession*>(this)->generate_material_takeoff_summary();
}

ApiResult<std::vector<MaterialTakeoffSummaryDTO>> EngineSession::get_cached_material_takeoff_summary() const {
    ApiResult<std::vector<MaterialTakeoffSummaryDTO>> result;
    result.freshness = impl_->freshness.material_takeoff;
    if (impl_->cached_material_takeoff.has_value()) {
        result.value = *impl_->cached_material_takeoff;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached material takeoff available";
    return result;
}

ApiResult<ValidationReportDTO> EngineSession::get_validation_report() const {
    return const_cast<EngineSession*>(this)->generate_validation_report();
}

ApiResult<ValidationReportDTO> EngineSession::get_cached_validation_report() const {
    ApiResult<ValidationReportDTO> result;
    result.freshness = impl_->freshness.validation_report;
    if (impl_->cached_validation.has_value()) {
        result.value = *impl_->cached_validation;
        return result;
    }
    result.status = ApiStatus::NotFound;
    result.message = "no cached validation report available";
    return result;
}

ApiResult<DependencyGraphSummaryDTO> EngineSession::get_dependency_graph_summary() const {
    return query_result<DependencyGraphSummaryDTO>([&]() {
        const auto& graph = impl_->document().dependency_graph();
        return DependencyGraphSummaryDTO{
            .version = impl_->document().dependency_graph_version(),
            .rooms_by_wall_entries = graph.rooms_by_wall.size(),
            .openings_by_wall_entries = graph.openings_by_wall.size(),
            .connected_walls_entries = graph.connected_walls_by_wall.size(),
            .geometry_dependency_entries = graph.geometry_by_element.size(),
        };
    });
}

ApiResult<ScheduleSummaryDTO> EngineSession::generate_schedules() const {
    auto recompute = recompute_impl(*impl_, ComputeMode::FinalExact);
    if (!recompute.ok()) {
        return error_result<ScheduleSummaryDTO>(recompute.status, recompute.message);
    }
    ApiResult<ScheduleSummaryDTO> result = success_result(ScheduleSummaryDTO{
        .wall_rows = impl_->document().generate_wall_schedule().size(),
        .opening_rows = impl_->document().generate_opening_schedule().size(),
        .room_rows = impl_->document().generate_room_schedule().size(),
        .slab_rows = impl_->document().generate_slab_schedule().size(),
        .roof_rows = impl_->document().generate_roof_schedule().size(),
        .column_rows = impl_->document().generate_column_schedule().size(),
        .beam_rows = impl_->document().generate_beam_schedule().size(),
        .stair_rows = impl_->document().generate_stair_schedule().size(),
        .floor_rows = impl_->document().generate_floor_finish_schedule().size(),
        .ceiling_rows = impl_->document().generate_ceiling_schedule().size(),
        .material_takeoff_rows = impl_->document().generate_material_takeoff().size(),
    });
    result.freshness = FreshnessState::Clean;
    return result;
}


ApiResult<std::unique_ptr<EngineSession>> create_session(std::string project_name) {
    try {
        return success_result(std::make_unique<EngineSession>(std::move(project_name)));
    } catch (const std::exception& error) {
        return error_result<std::unique_ptr<EngineSession>>(status_from_exception(error), error.what());
    }
}

} // namespace tbe::api
