include("${CMAKE_CURRENT_LIST_DIR}/ApplicationIcons.cmake")

file(GLOB OPENNOW_LOCALE_FILES CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/../locales/*.json")
foreach(OPENNOW_LOCALE_FILE IN LISTS OPENNOW_LOCALE_FILES)
    get_filename_component(OPENNOW_LOCALE_NAME "${OPENNOW_LOCALE_FILE}" NAME)
    set_source_files_properties("${OPENNOW_LOCALE_FILE}" PROPERTIES
        QT_RESOURCE_ALIAS "${OPENNOW_LOCALE_NAME}")
endforeach()
qt_add_resources(opennow-qt "opennow-locales"
    PREFIX "/locales"
    FILES ${OPENNOW_LOCALE_FILES}
)

# Every target writes a shader it lists to the same .qsb file. Makefiles run that rule once per
# target, so one target could embed the file while another was rewriting it. All of them therefore
# wait for opennow-shaders, which compiles the shared files first.
function(opennow_add_shaders target)
    qt_add_shaders(${target} ${ARGN})
    add_dependencies(${target} opennow-shaders)
endfunction()
set(OPENNOW_STREAM_SHADERS
    shaders/streamvideo.vert shaders/streamvideo.frag
    shaders/hdroutput.frag
    shaders/framegen.vert shaders/framegen_copy.frag shaders/framegen_cut.frag
    shaders/framegen_motion.frag shaders/framegen_reduce.frag shaders/framegen_synthesize.frag)
opennow_add_shaders(opennow-qt "opennow-stream-shaders"
    PREFIX "/opennow/shaders"
    BASE "shaders"
    FILES ${OPENNOW_STREAM_SHADERS}
)
set(OPENNOW_FSR_SHADERS shaders/fsr_easu.frag shaders/fsr_rcas.frag)
function(opennow_add_fsr_shaders target)
    opennow_add_shaders(${target} "${target}-fsr-shaders"
        PREFIX "/opennow/shaders" BASE "shaders"
        GLSL "440,410,310es" HLSL 50 MSL 12
        FILES ${OPENNOW_FSR_SHADERS})
endfunction()
opennow_add_fsr_shaders(opennow-qt)
set(OPENNOW_CHROME_SHADERS shaders/hdrchrome.vert shaders/hdrchrome.frag)
opennow_add_shaders(opennow-qt "opennow-chrome-shaders"
    BATCHABLE PREFIX "/opennow/shaders" BASE "shaders" FILES ${OPENNOW_CHROME_SHADERS})
set(OPENNOW_SHARED_SHADERS ${OPENNOW_STREAM_SHADERS} ${OPENNOW_FSR_SHADERS} ${OPENNOW_CHROME_SHADERS})
list(TRANSFORM OPENNOW_SHARED_SHADERS REPLACE "^shaders/(.+)$" "${CMAKE_CURRENT_BINARY_DIR}/.qsb/\\1.qsb")
add_custom_target(opennow-shaders DEPENDS ${OPENNOW_SHARED_SHADERS})
