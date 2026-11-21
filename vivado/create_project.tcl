# create_project.tcl - (re)creates the Vivado project vivado/fft_core.
#
# Sources are ADDED IN PLACE from rtl/ and sim/, never copied, so the files you
# edit are the files Vivado uses. Re-run this after adding new .vhd files
# (-force rebuilds the project; nothing of yours lives inside vivado/fft_core).
#
# Usage, from the project root:
#   D:\FPGA\2025.2\Vivado\bin\vivado.bat -mode batch -source vivado/create_project.tcl
# Then open vivado/fft_core/fft_core.xpr in the Vivado GUI.

set root [file normalize [file join [file dirname [info script]] ..]]

# Part: argument > FFT_PART env variable > default (Nexys 4 DDR Artix-7).
#   ... -source vivado/create_project.tcl -tclargs xc7z020clg400-1
set part xc7a100tcsg324-1
if {[info exists ::env(FFT_PART)]} { set part $::env(FFT_PART) }
if {[llength $argv] > 0}           { set part [lindex $argv 0] }
if {[llength [get_parts -quiet $part]] == 0} {
  puts "ERROR: part $part is not installed in this Vivado."
  puts "       Add it with Help > Add Design Tools or Devices (Artix-7), or pass an installed part:"
  puts "       -tclargs xc7z020clg400-1"
  exit 1
}

create_project fft_core [file join $root vivado fft_core] -part $part -force
set_property target_language    VHDL [current_project]
set_property simulator_language VHDL [current_project]

# Design sources: everything in rtl/
set rtl [glob -nocomplain [file join $root rtl *.vhd]]
if {[llength $rtl]} { add_files -norecurse -fileset sources_1 $rtl }

# Simulation sources: testbenches + sim packages in sim/ (not the generated vectors)
set sim [glob -nocomplain [file join $root sim *.vhd]]
if {[llength $sim]} { add_files -norecurse -fileset sim_1 $sim }

# VHDL-2008 everywhere (Vivado defaults to VHDL-93, which rejects process(all))
foreach f [get_files -quiet -all *.vhd] { set_property file_type {VHDL 2008} $f }

# Design top: set once fft_r2sdf.vhd exists
if {[llength [get_files -quiet fft_r2sdf.vhd]]} {
  set_property top fft_r2sdf [get_filesets sources_1]
}

# Simulation: run until the testbench calls std.env.finish
set_property top tb_rnd_shift [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {-all} -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "Created [file join $root vivado fft_core fft_core.xpr] for $part"
