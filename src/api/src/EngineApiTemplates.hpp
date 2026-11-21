#pragma once

#include "tbe/core/Project.hpp"

namespace tbe::api::detail {

tbe::core::Project make_residential_template(int building_count, int story_count);
tbe::core::Project make_showcase_template(int template_kind);

} // namespace tbe::api::detail
