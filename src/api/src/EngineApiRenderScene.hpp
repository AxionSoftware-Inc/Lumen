#pragma once

#include "tbe/api/EngineApi.hpp"
#include "tbe/core/Document.hpp"

#include <set>
#include <string>

namespace tbe::api::detail {

enum class RenderSceneDetail {
    Interactive,
    Exact,
};

enum class RenderSceneStage {
    Primary,
    Openings,
    Full,
};

RenderSceneDTO build_render_scene(
    const tbe::core::Document& document,
    const std::set<tbe::core::ElementId>* visible_level_ids = nullptr,
    RenderSceneDetail detail = RenderSceneDetail::Exact,
    RenderSceneStage stage = RenderSceneStage::Full
);

RenderSceneDTO build_section_scene(
    const tbe::core::Document& document,
    Vec2 start,
    Vec2 end
);

std::string render_scene_to_json(const RenderSceneDTO& scene);

} // namespace tbe::api::detail
