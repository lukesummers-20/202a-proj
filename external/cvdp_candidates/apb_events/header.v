module apb_controller (
    input  wire         clk,           // clock
    input  wire         reset_n,       // active-low asynchronous reset
    input  wire         select_a_i,    // event A request (highest priority)
    input  wire         select_b_i,    // event B request
    input  wire         select_c_i,    // event C request (lowest priority)
    input  wire  [31:0] addr_a_i,      // event A address
    input  wire  [31:0] data_a_i,      // event A write data
    input  wire  [31:0] addr_b_i,      // event B address
    input  wire  [31:0] data_b_i,      // event B write data
    input  wire  [31:0] addr_c_i,      // event C address
    input  wire  [31:0] data_c_i,      // event C write data
    input  wire         apb_pready_i,  // peripheral ready
    output reg          apb_psel_o,    // APB select (registered)
    output reg          apb_penable_o, // APB enable (registered)
    output reg          apb_pwrite_o,  // APB write (registered)
    output reg   [31:0] apb_paddr_o,   // APB address (registered)
    output reg   [31:0] apb_pwdata_o   // APB write data (registered)
);
