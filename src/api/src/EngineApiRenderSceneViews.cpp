#include "EngineApiRenderSceneViews.hpp"
#include "EngineApiInternal.hpp"
#include "EngineApiRenderScene.hpp"
#include "RuntimeSceneCache.hpp"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <set>
#include <utility>
#include <vector>

namespace tbe::api {

using namespace tbe::api::detail;
using tbe::core::ElementId;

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

} // namespace tbe::api
