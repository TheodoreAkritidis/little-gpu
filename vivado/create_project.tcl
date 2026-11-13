# Creates a Vivado project that links (not copies) the RTL in ../src, so edits in Vivado
# change the real files in this repo. The project itself lives on the Windows drive,
# because Vivado is unreliable when its project directory is on a \\wsl.localhost share.
#
# Run from Vivado's Tcl console:  source W:/home/takrit/tiny-gpu/vivado/create_project.tcl   (W: = \\wsl.localhost\Ubuntu2404)
# Re-running it recreates the project from scratch (the sources are never touched).

set src_dir  "W:/home/takrit/tiny-gpu/src"
set proj_dir "C:/Users/thodo/vivado_projects/tiny-gpu"

create_project tiny-gpu $proj_dir -force
add_files -norecurse [glob $src_dir/*.sv]
set_property file_type SystemVerilog [get_files *.sv]
set_property top gpu [current_fileset]
update_compile_order -fileset sources_1

# Elaborate so the hierarchy and RTL schematic are available immediately.
# Set ELAB_ONLY_CHECK=1 to skip (used for batch testing).
if {![info exists ::env(ELAB_ONLY_CHECK)]} {
    start_gui
    synth_design -rtl -rtl_skip_mlo -name rtl_1
}
