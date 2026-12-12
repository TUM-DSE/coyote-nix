# Device/DFX geometry is checked by the native linked-design gate, not these
# mocks. Interpret the generated public constraint file and check its bindings.
set bindings [dict create]
set ranges [dict create]
proc create_pblock {name} { global bindings; dict set bindings $name {} }
proc get_pblocks {name} { return $name }
proc get_cells {args} {
    if {[lindex $args 0] eq "-hierarchical"} { return {} }
    return [lindex $args 0]
}
proc add_cells_to_pblock {name cells} { global bindings; dict set bindings $name $cells }
proc resize_pblock {name operation value} {
    global ranges
    if {$operation ne "-add"} { error "unexpected resize operation" }
    dict set ranges $name $value
}
proc set_property {args} {}
source $env(floorplan)
for {set i 0} {$i < 3} {incr i} {
    set name pblock_inst_user_wrapper_$i
    if {[dict get $bindings $name] ne "inst_shell/inst_dynamic/inst_user_wrapper_$i"} {
        error "region binding mismatch"
    }
    if {[llength [dict get $ranges $name]] != 2} { error "missing region reservation" }
    if {[llength [dict get $ranges ${name}_primary]] != 1} { error "missing primary fabric" }
}
