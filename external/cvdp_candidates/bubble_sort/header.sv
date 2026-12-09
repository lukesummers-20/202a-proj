module sorting_engine #(
    parameter N     = 8,                  // number of elements (>= 2)
    parameter WIDTH = 8                   // bits per element (>= 1)
) (
    input  logic               clk,       // clock
    input  logic               rst,       // asynchronous reset, active high
    input  logic               start,     // start request
    input  logic [N*WIDTH-1:0] in_data,   // unsorted array, element i at [i*WIDTH +: WIDTH]
    output logic               done,      // one-cycle pulse when out_data is updated
    output logic [N*WIDTH-1:0] out_data   // sorted array, element i at [i*WIDTH +: WIDTH]
);
