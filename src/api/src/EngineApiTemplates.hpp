#pragma once

// EngineApiTemplates.hpp — thin wrappers that bridge the detail:: namespace
// (used by EngineApi.cpp) to the tbe::api:: template functions.
//
// The registry-aware path is in TemplateRegistry.hpp / TemplateRegistry.cpp.
// New templates should be added there, not here.

#include "tbe/core/Project.hpp"

namespace tbe::api::detail {

// Parametric residential template: 1-12 buildings × 1-30 storeys.
// Kept as a dedicated API method (not a registry entry) because it is
// genuinely two-dimensional; callers pass both dimensions explicitly.
tbe::core::Project make_residential_template(int building_count, int story_count);

// Showcase dispatch — now delegates to TemplateRegistry::global().instantiate().
// Retained for backward compatibility with EngineApi.cpp call sites that have
// not yet been migrated to call the registry directly.
tbe::core::Project make_showcase_template(int template_kind);

} // namespace tbe::api::detail
