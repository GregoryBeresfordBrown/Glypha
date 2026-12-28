cmake_minimum_required(VERSION 3.14)

set(EXE_NAME "Glypha III")
string(REPLACE " " "" EXE_NAME_NOSPACES "${EXE_NAME}")
set(EXE_IDENTIFIER "com.kainjow.${EXE_NAME_NOSPACES}")

# must be set before project()
if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
  set(CMAKE_OSX_DEPLOYMENT_TARGET "15.0" CACHE STRING "Minimum iOS deployment version")
elseif(APPLE)
  set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0" CACHE STRING "Minimum macOS deployment version")
endif()

project(Glypha)

set(CPACK_PACKAGE_VERSION_MAJOR "2")
set(CPACK_PACKAGE_VERSION_MINOR "0")
set(CPACK_PACKAGE_VERSION_PATCH "1")

set(SOURCES
  game/GLGame.cpp
  game/GLGame.h
  game/GLImage.cpp
  game/GLImage.h
  game/GLRect.cpp
  game/GLRect.h
  game/GLRenderer.cpp
  game/GLRenderer.h
  game/GLResources.h
  game/GLUtils.cpp
  game/GLUtils.h
  game/GLBufferReader.cpp
  game/GLBufferReader.h
  game/GLCursor.h
  game/GLSounds.h
  game/GLFont.cpp
  game/GLFont.h
  game/GLPoint.h
  game/GLPrefs.cpp
  game/GLPrefs.h
)

if(HAVE_QT)
  set(CMAKE_AUTOMOC ON)
  list(APPEND SOURCES
    qt/main.cpp
    qt/main.hpp
    game/GLCursorQt.cpp
    game/GLImage_Qt.cpp
    game/GLSoundsQt.cpp
    game/GLSoundsQtImp.cpp
    game/GLSoundsQtImp.h
  )
elseif(BEOS OR HAIKU)
  list(APPEND SOURCES
    haiku/main.cpp
    game/GLCursor.cpp
    game/GLImage_libpng.cpp
    game/GLSounds.cpp
  )
elseif(WIN32)
  list(APPEND SOURCES
    win/main.cpp
    win/resources.rc
	win/resources.h
    game/GLCursorWin32.cpp
    game/GLImage_Win32.cpp
    game/GLSoundsWin32.cpp
  )
elseif(IOS)
  # iPhone and iPad: drawn with Metal, there is no OpenGL to fall back on.
  set(GLYPHA_METAL TRUE)
  set(APP_ASSETS ${CMAKE_CURRENT_SOURCE_DIR}/ios/Assets.xcassets)
  set_source_files_properties(${APP_ASSETS} PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
  list(APPEND SOURCES
    ios/main.mm
    game/GLCursor.cpp
    game/GLImage_CoreImage.cpp
    game/GLSoundsEngine.mm
    ${APP_ASSETS}
  )
elseif(APPLE)
  set(GLYPHA_METAL TRUE)
  set(APPICON ${CMAKE_CURRENT_SOURCE_DIR}/mac/icon.icns)
  set_source_files_properties(${APPICON} PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
  list(APPEND SOURCES
    mac/main.mm
    game/GLCursorCocoa.mm
    game/GLImage_CoreImage.cpp
    game/GLSoundsEngine.mm
    ${APPICON}
  )
endif()

if(APPLE)
  set_source_files_properties(game/GLSoundsEngine.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
  if(IOS)
    set_source_files_properties(ios/main.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
  endif()
endif()

if(GLYPHA_METAL)
  # The Metal backend stands in for the OpenGL renderer.
  list(REMOVE_ITEM SOURCES game/GLRenderer.cpp)
  list(APPEND SOURCES game/GLMetal.h game/GLRendererMetal.mm)
  set_source_files_properties(game/GLRendererMetal.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
endif()

add_executable(${PROJECT_NAME} WIN32 MACOSX_BUNDLE ${SOURCES})

if(GLYPHA_METAL)
  target_compile_definitions(${PROJECT_NAME} PRIVATE GLYPHA_METAL)
endif()

set_target_properties(${PROJECT_NAME} PROPERTIES OUTPUT_NAME ${EXE_NAME})

target_include_directories(${PROJECT_NAME} PRIVATE game)

if(HAVE_QT)
  find_package(Qt5 COMPONENTS Core Widgets OpenGL Multimedia REQUIRED)
  target_link_libraries(${PROJECT_NAME} Qt5::Core Qt5::Widgets Qt5::OpenGL Qt5::Multimedia)
  target_compile_definitions(${PROJECT_NAME} PRIVATE GLYPHA_QT=)
  if(UNIX)
    target_compile_options(${PROJECT_NAME} PRIVATE
      -std=c++11
    )
  endif()
elseif(BEOS OR HAIKU)
elseif(UNIX AND NOT APPLE)
  target_compile_options(${PROJECT_NAME} PRIVATE
    -Wall
    -Wextra
    -Werror
    -Wconversion
    -std=c++11
  )
elseif(APPLE)
  target_compile_options(${PROJECT_NAME} PRIVATE
    -Wall
    -Wextra
    -Werror
    -Wconversion
  )
  target_compile_definitions(${PROJECT_NAME} PRIVATE
    GL_SILENCE_DEPRECATION
  )
elseif(WIN32)
  target_include_directories(${PROJECT_NAME} PRIVATE win)
  target_compile_definitions(${PROJECT_NAME} PRIVATE UNICODE)
endif()

# Separate so macOS version can build Qt version for testing
if(APPLE)
  target_compile_options(${PROJECT_NAME} PRIVATE
    -std=c++11
    -stdlib=libc++
  )
endif()

if(MSVC)
  target_compile_options(${PROJECT_NAME} PRIVATE
    /WX
    /W4
  )
endif()

list(FIND SOURCES game/GLImage_libpng.cpp HAVE_IMAGE_LIBPNG)
if(NOT HAVE_IMAGE_LIBPNG EQUAL -1)
  include(FindPNG)
  target_link_libraries(${PROJECT_NAME} ${PNG_LIBRARIES})
  target_include_directories(${PROJECT_NAME} PRIVATE ${PNG_INCLUDE_DIRS})
endif()

if(NOT GLYPHA_METAL)
  include(FindOpenGL)
  if(NOT OPENGL_FOUND)
    message(FATAL_ERROR "OpenGL not found!")
  endif()
  target_link_libraries(${PROJECT_NAME} ${OPENGL_LIBRARIES})
endif()

if(HAVE_QT)
elseif(BEOS OR HAIKU)
  find_library(BE be)
  target_link_libraries(${PROJECT_NAME} ${BE})
elseif(WIN32)
  target_link_libraries(${PROJECT_NAME} shlwapi windowscodecs winmm)
elseif(IOS)
  # Whoever builds it signs it: pass your own identifier and team, e.g.
  #   cmake -GXcode -DCMAKE_SYSTEM_NAME=iOS -DGLYPHA_BUNDLE_ID=com.example.glypha -DGLYPHA_TEAM_ID=ABCDE12345 ..
  set(GLYPHA_BUNDLE_ID "${EXE_IDENTIFIER}" CACHE STRING "Bundle identifier of the iOS app")
  set(GLYPHA_TEAM_ID "" CACHE STRING "Apple developer team that signs the iOS app")
  set_target_properties(${PROJECT_NAME} PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_LIST_DIR}/ios/Info.plist
    MACOSX_BUNDLE_BUNDLE_NAME ${EXE_NAME}
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${GLYPHA_BUNDLE_ID}"
    XCODE_ATTRIBUTE_DEVELOPMENT_TEAM "${GLYPHA_TEAM_ID}"
    XCODE_ATTRIBUTE_CODE_SIGN_STYLE "Automatic"
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME "AppIcon"
  )
  target_link_libraries(${PROJECT_NAME}
    "-framework UIKit"
    "-framework Metal"
    "-framework MetalKit"
    "-framework QuartzCore"
    "-framework AVFoundation"
    "-framework AudioToolbox"
    "-framework CoreGraphics"
    "-framework ImageIO"
  )
elseif(APPLE)
  set_target_properties(${PROJECT_NAME} PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_LIST_DIR}/mac/Info.plist
    MACOSX_BUNDLE_BUNDLE_NAME ${EXE_NAME}
    MACOSX_BUNDLE_GUI_IDENTIFIER ${EXE_IDENTIFIER}
    # Fix Xcode's Archive functionality
    XCODE_ATTRIBUTE_INSTALL_PATH "$(LOCAL_APPS_DIR)"
    XCODE_ATTRIBUTE_SKIP_INSTALL "No"
  )
  if("${CMAKE_BUILD_TYPE}" STREQUAL "RelWithDebInfo")
    set_target_properties(${PROJECT_NAME} PROPERTIES
      XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "Mac Developer"
      XCODE_ATTRIBUTE_CODE_SIGN_ENTITLEMENTS "${CMAKE_CURRENT_LIST_DIR}/mac/Glypha.entitlements"
    )
  endif()
  target_link_libraries(${PROJECT_NAME}
    "-framework Cocoa"
    "-framework Metal"
    "-framework MetalKit"
    "-framework QuartzCore"
    "-framework AVFoundation"
    "-framework AudioToolbox"
  )
endif()

# Separate so macOS version can build Qt version for testing
if(APPLE)
  target_link_libraries(${PROJECT_NAME}
    -stdlib=libc++
  )
endif()

install(TARGETS ${PROJECT_NAME} DESTINATION .)
if(APPLE)
  set(CPACK_GENERATOR "DragNDrop")
endif()
include(CPack)

target_compile_definitions(${PROJECT_NAME} PRIVATE "GL_GAME_NAME=\"${EXE_NAME}\""
  "GL_GAME_VERSION=\"${CPACK_PACKAGE_VERSION_MAJOR}.${CPACK_PACKAGE_VERSION_MINOR}.${CPACK_PACKAGE_VERSION_PATCH}\"")
if(WIN32)
  target_compile_definitions(${PROJECT_NAME} PRIVATE "GL_GAME_NAME_W=L\"${EXE_NAME}\"")
endif()

# bin-convert turns each resource into a .cpp file while the game is built.
if(CMAKE_CROSSCOMPILING)
  # It has to run on this machine, so it can't be built for the target.
  set(BIN_CONVERT ${CMAKE_CURRENT_BINARY_DIR}/bin-convert-host)
  if(CMAKE_HOST_APPLE)
    # The target is named outright: inside an Xcode build for iOS, clang
    # would build it for iOS as well.
    set(HOST_CC xcrun --sdk macosx clang --target=${CMAKE_HOST_SYSTEM_PROCESSOR}-apple-macos)
  else()
    set(HOST_CC cc)
  endif()
  execute_process(
    COMMAND ${HOST_CC} -O2 -o ${BIN_CONVERT} ${CMAKE_CURRENT_LIST_DIR}/bin-convert.c
    RESULT_VARIABLE BIN_CONVERT_RESULT
  )
  if(NOT BIN_CONVERT_RESULT EQUAL 0)
    message(FATAL_ERROR "Can't build bin-convert for this machine")
  endif()
else()
  add_executable(bin-convert bin-convert.c)
  add_dependencies(${PROJECT_NAME} bin-convert)
  set(BIN_CONVERT $<TARGET_FILE:bin-convert>)
endif()

set(RESOURCES
  resources/images/help.png
  resources/images/eye.png
  resources/images/egg.png
  resources/images/enemyFly.png
  resources/images/enemyWalk.png
  resources/images/background.png
  resources/images/hand.png
  resources/images/numbers.png
  resources/images/obelisks.png
  resources/images/platforms.png
  resources/images/player.png
  resources/images/playerIdle.png
  resources/images/torches.png
  resources/images/about.png

  resources/sounds/boom1.wav
  resources/sounds/music.wav
  resources/sounds/bonus.wav
  resources/sounds/boom2.wav
  resources/sounds/spawn.wav
  resources/sounds/splash.wav
  resources/sounds/bird.wav
  resources/sounds/flap.wav
  resources/sounds/flap2.wav
  resources/sounds/grate.wav
  resources/sounds/lightning.wav
  resources/sounds/scrape2.wav
  resources/sounds/screech.wav
  resources/sounds/skid.wav
  resources/sounds/walk.wav
  resources/sounds/wall.wav

  resources/fonts/font11.png
  resources/fonts/font11.fnt
)

foreach(rsrc ${RESOURCES})
  get_filename_component(rsrc_filename ${rsrc} NAME)
  string(REPLACE "." "_" rsrc_filename ${rsrc_filename})
  set(input_path ${CMAKE_CURRENT_LIST_DIR}/${rsrc})
  set(output_dir ${CMAKE_CURRENT_BINARY_DIR}/resources)
  set(output_path ${output_dir}/${rsrc_filename}.cpp)
  target_sources(${PROJECT_NAME} PRIVATE ${output_path})
  set_source_files_properties(${PROJECT_NAME} ${output_path}
    PROPERTIES GENERATED TRUE
  )
  add_custom_command(OUTPUT ${output_path}
    COMMAND ${CMAKE_COMMAND} -E make_directory ${output_dir}
    COMMAND ${BIN_CONVERT} ${input_path} ${output_path}
    DEPENDS ${input_path}
  )
endforeach()

source_group(rsrcs REGULAR_EXPRESSION "/resources/.*.cpp$")
source_group(game REGULAR_EXPRESSION "/game/")
