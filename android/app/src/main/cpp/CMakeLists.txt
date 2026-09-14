cmake_minimum_required(VERSION 3.22.1)
project(camtro_ffi C)

add_library(VCTP2P SHARED IMPORTED)
set_target_properties(VCTP2P PROPERTIES
    IMPORTED_LOCATION "${CMAKE_CURRENT_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libVCTP2P.so")

add_library(camtro_ffi SHARED camtro_ffi.c)
target_link_libraries(camtro_ffi VCTP2P android log)
