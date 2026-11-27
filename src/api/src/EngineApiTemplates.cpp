#include "EngineApiTemplates.hpp"
#include "TemplateRegistry.hpp"

// tbe::api::make_residential_template lives in EngineApiTemplatesResidential.cpp
namespace tbe::api {
tbe::core::Project make_residential_template(int building_count, int story_count);
} // namespace tbe::api

namespace tbe::api::detail {

// Parametric residential: delegates to the existing building/storey factory.
tbe::core::Project make_residential_template(int building_count, int story_count) {
    return ::tbe::api::make_residential_template(building_count, story_count);
}

// Showcase / structural / house: now resolved through the registry.
// EngineApi.cpp still calls this two-arg shim; migrating callers to call
// TemplateRegistry::global().instantiate() directly is optional.
tbe::core::Project make_showcase_template(int template_kind) {
    return TemplateRegistry::global().instantiate(template_kind);
}

} // namespace tbe::api::detail
