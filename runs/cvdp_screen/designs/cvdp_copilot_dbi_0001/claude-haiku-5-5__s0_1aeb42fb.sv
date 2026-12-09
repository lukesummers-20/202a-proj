module dbi_enc (
    input  logic [39:0] data_in,   // Data input before DBI logic
    input  logic        clk,       // Clock associated with input data
    input  logic        rst_n,     // Active-low asynchronous reset
    output logic [39:0] data_out,  // Data after DBI logic
    output logic [1:0]  dbi_cntrl  // DBI control bits: [1] = Group-1 (MSBs), [0] = Group-0 (LSBs)
);

    // Population count of a 20-bit vector
    function automatic logic [4:0] popcount20(input logic [19:0] vec);
        logic [4:0] cnt;
        integer     i;
        begin
            cnt = '0;
            for (i = 0; i < 20; i = i + 1) begin
                cnt = cnt + {4'b0, vec[i]};
            end
            popcount20 = cnt;
        end
    endfunction

    logic [39:0] prev_data;   // Previous encoded data (data_out of previous cycle)
    logic [39:0] diff;
    logic [1:0]  cntrl_next;
    logic [39:0] data_next;

    assign prev_data = data_out;

    // Bitwise differences between current input and previous encoded data
    assign diff = data_in ^ prev_data;

    // Control decision: invert group when more than 10 bits differ
    assign cntrl_next[1] = (popcount20(diff[39:20]) > 5'd10);
    assign cntrl_next[0] = (popcount20(diff[19:0])  > 5'd10);

    // Encoded data generation
    assign data_next[39:20] = cntrl_next[1] ? ~data_in[39:20] : data_in[39:20];
    assign data_next[19:0]  = cntrl_next[0] ? ~data_in[19:0]  : data_in[19:0];

    // Registered outputs with asynchronous active-low reset
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out  <= 40'h00_0000_0000;
            dbi_cntrl <= 2'b00;
        end else begin
            data_out  <= data_next;
            dbi_cntrl <= cntrl_next;
        end
    end

endmodule
