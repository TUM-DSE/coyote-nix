# Parent CLOCKREGION ranges supply complete PU/NoC geometry; existing site
# ranges remain in the description, and no divider child is created.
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
source $env(clockRegionFloorplan)
set name pblock_inst_user_wrapper_0
if {[dict get $bindings $name] ne "inst_shell/inst_dynamic/inst_user_wrapper_0"} {
    error "clock-region parent binding mismatch"
}
if {[llength [dict get $ranges $name]] != 2} {
    error "parent pblock must retain the site envelope and add its CLOCKREGION envelope"
}
if {[dict exists $bindings ${name}_primary]} {
    error "divider-free clock-region layout must not create a primary child pblock"
}
