cmake_minimum_required(VERSION 3.22)
project(vvhisper_pinyin LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
add_compile_options(-O2)
set(DEPS ${CMAKE_CURRENT_SOURCE_DIR}/../../../../build/rime-sources)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(YAML_CPP_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(YAML_CPP_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LEVELDB_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LEVELDB_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
add_subdirectory(${DEPS}/yaml-cpp ${CMAKE_CURRENT_BINARY_DIR}/yaml)
add_subdirectory(${DEPS}/leveldb ${CMAKE_CURRENT_BINARY_DIR}/leveldb)
set(ENABLE_GTEST OFF CACHE BOOL "" FORCE)
set(ENABLE_DARTS OFF CACHE BOOL "" FORCE)
find_program(PYTHON_EXECUTABLE NAMES python3 REQUIRED NO_CMAKE_FIND_ROOT_PATH)
add_subdirectory(${DEPS}/opencc ${CMAKE_CURRENT_BINARY_DIR}/opencc EXCLUDE_FROM_ALL)
file(GLOB OPENCC_HEADERS ${DEPS}/opencc/src/*.hpp ${DEPS}/opencc/src/*.h)
file(COPY ${OPENCC_HEADERS} DESTINATION ${CMAKE_CURRENT_BINARY_DIR}/include/opencc)
file(COPY ${CMAKE_CURRENT_BINARY_DIR}/opencc/src/opencc_config.h DESTINATION ${CMAKE_CURRENT_BINARY_DIR}/include/opencc)
# Same upstream source release as the iOS XCFramework, without unused plugins.
set(RIME ${DEPS}/librime)
configure_file(${RIME}/src/rime/build_config.h.in ${CMAKE_CURRENT_BINARY_DIR}/rime/build_config.h)
file(GLOB RIME_SOURCES ${RIME}/src/*.cc ${RIME}/src/rime/*.cc
 ${RIME}/src/rime/algo/*.cc ${RIME}/src/rime/config/*.cc
 ${RIME}/src/rime/dict/*.cc ${RIME}/src/rime/gear/*.cc ${RIME}/src/rime/lever/*.cc)
# Grammar plugin, as in the iOS XCFramework. gram_asset.cc replaces its file loader.
set(OCTAGRAM ${DEPS}/librime-octagram/src)
add_library(vvhisper_rime SHARED ${RIME_SOURCES} rime_jni.cpp gram_asset.cc
 ${OCTAGRAM}/grammar_module.cc ${OCTAGRAM}/octagram.cc ${OCTAGRAM}/gram_encoding.cc)
target_include_directories(vvhisper_rime PRIVATE ${RIME}/src ${RIME}/include ${OCTAGRAM}
 ${CMAKE_CURRENT_BINARY_DIR} ${CMAKE_CURRENT_BINARY_DIR}/include ${DEPS}/boost ${DEPS}/yaml-cpp/include
 ${DEPS}/leveldb/include ${DEPS}/opencc/src ${CMAKE_CURRENT_BINARY_DIR}/opencc/src
 ${DEPS}/opencc/deps/marisa-0.2.6/include)
target_compile_definitions(vvhisper_rime PRIVATE RIME_VERSION="1.17.0" RIME_EXPORTS
 "RIME_EXTRA_MODULES=,\"octagram\"" BOOST_DLL_USE_STD_FS YAML_CPP_STATIC_DEFINE Opencc_BUILT_AS_STATIC)
target_link_libraries(vvhisper_rime PRIVATE yaml-cpp leveldb libopencc marisa log)
target_link_options(vvhisper_rime PRIVATE "-Wl,-z,max-page-size=16384")
target_compile_options(vvhisper_rime PRIVATE -Wno-error=deprecated-declarations)
