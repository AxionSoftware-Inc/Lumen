add_executable(cpp_basic_building
    cpp_basic_building.cpp
)

target_link_libraries(cpp_basic_building PRIVATE tbe_api)

add_executable(c_basic_building
    c_basic_building.c
)

target_link_libraries(c_basic_building PRIVATE tbe_capi)

add_executable(structural_building_project
    structural_building_project.cpp
)

target_link_libraries(structural_building_project PRIVATE tbe_core tbe_api)

add_executable(structural_clone_and_walls_test
    structural_clone_and_walls_test.cpp
)

target_link_libraries(structural_clone_and_walls_test PRIVATE tbe_core tbe_api)
