module apb_controller (
    input  logic        clk,           // clock
    input  logic        reset_n,       // active-low asynchronous reset
    input  logic        select_a_i,    // event A request (highest priority)
    input  logic        select_b_i,    // event B request
    input  logic        select_c_i,    // event C request (lowest priority)
    input  logic [31:0] addr_a_i,      // event A address
    input  logic [31:0] data_a_i,      // event A write data
    input  logic [31:0] addr_b_i,      // event B address
    input  logic [31:0] data_b_i,      // event B write data
    input  logic [31:0] addr_c_i,      // event C address
    input  logic [31:0] data_c_i,      // event C write data
    input  logic        apb_pready_i,  // peripheral ready
    output logic        apb_psel_o,    // APB select (registered)
    output logic        apb_penable_o, // APB enable (registered)
    output logic        apb_pwrite_o,  // APB write (registered)
    output logic [31:0] apb_paddr_o,   // APB address (registered)
    output logic [31:0] apb_pwdata_o   // APB write data (registered)
);
