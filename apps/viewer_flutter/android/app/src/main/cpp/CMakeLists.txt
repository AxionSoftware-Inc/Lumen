cmake_minimum_required(VERSION 3.22.1)
project(lumen_texcomp LANGUAGES CXX)

add_library(lumen_texcomp SHARED
    lumen_texcomp.cpp
)

target_compile_options(lumen_texcomp PRIVATE -O3 -ffast-math)
target_link_libraries(lumen_texcomp log)

add_library(lumen_meshopt SHARED
    lumen_meshopt.cpp
    lumen_zfight.cpp
    lumen_ooc.cpp
)

target_compile_options(lumen_meshopt PRIVATE -O3 -std=c++17)
target_link_libraries(lumen_meshopt log)
