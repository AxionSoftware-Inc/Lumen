#include "EngineApiTemplates.hpp"

namespace tbe::api {
tbe::core::Project make_residential_template(int building_count, int story_count);
tbe::core::Project make_showcase_template(int template_kind);
} // namespace tbe::api

namespace tbe::api::detail {

tbe::core::Project make_residential_template(int building_count, int story_count) {
    return ::tbe::api::make_residential_template(building_count, story_count);
}

tbe::core::Project make_showcase_template(int template_kind) {
    return ::tbe::api::make_showcase_template(template_kind);
}

} // namespace tbe::api::detail
