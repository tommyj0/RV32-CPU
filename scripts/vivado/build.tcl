# Non-project Vivado flow: synthesis, implementation, timing/utilisation reports
# and (optionally) a bitstream.  Run through scripts/vivado.sh.
#
# argv: <repo root> <output dir> <stage: synth|impl|bit>

lassign $argv root out stage
set part xc7a35tcpg236-1
file mkdir $out

set_param general.maxThreads 8

# ------------------------------------------------------------------ sources
foreach f [lsort [glob $root/rtl/*.sv]] { read_verilog -sv $f }
read_xdc $root/constr/constraints.xdc

# $readmemh paths in rom.sv / ram.sv are relative to the run directory
cd $root

# ------------------------------------------------------------------ synthesis
synth_design -top top -part $part -include_dirs [list $root/rtl/headers] \
    -flatten_hierarchy rebuilt
# memories are initialised; later steps write stray files (clockInfo.txt) to cwd
cd $out
write_checkpoint -force $out/post_synth.dcp
report_utilization -file $out/post_synth_utilization.rpt
report_utilization -hierarchical -file $out/post_synth_utilization_hier.rpt
report_timing_summary -max_paths 10 -file $out/post_synth_timing_summary.rpt
if {$stage eq "synth"} { return }

# ------------------------------------------------------------------ implementation
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/post_route.dcp

report_utilization -file $out/post_route_utilization.rpt
report_utilization -hierarchical -file $out/post_route_utilization_hier.rpt
report_timing_summary -max_paths 20 -report_unconstrained -file $out/post_route_timing_summary.rpt
report_timing -sort_by group -max_paths 20 -nworst 1 -path_type full \
    -file $out/post_route_timing_paths.rpt
report_clock_utilization -file $out/post_route_clock_utilization.rpt
report_drc -file $out/post_route_drc.rpt
report_methodology -file $out/post_route_methodology.rpt
report_power -file $out/post_route_power.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "TIMING: WNS=$wns ns WHS=$whs ns"

if {$stage eq "bit"} {
    write_bitstream -force $out/top.bit
}
