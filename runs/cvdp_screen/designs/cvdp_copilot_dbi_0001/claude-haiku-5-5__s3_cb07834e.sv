module dbi_enc (
    input  logic [39:0] data_in,   // Data input before DBI logic
    input  logic        clk,       // Clock
    input  logic        rst_n,     // Active-low asynchronous reset
    output logic [39:0] data_out,  // Data after DBI logic
    output logic [1:0]  dbi_cntrl  // DBI control bits: [1] = Group-1 (MSBs), [0] = Group-0 (LSBs)
);

    // Count the number of set bits in a 20-bit vector
    function automatic logic [4:0] popcount20(input logic [19:0] v);
        logic [4:0] cnt;
        integer     i;
        begin
            cnt = '0;
            for (i = 0; i < 20; i = i + 1) begin
                cnt = cnt + {4'd0, v[i]};
            end
            popcount20 = cnt;
        end
    endfunction

    // Previous data is the previously transmitted (encoded) 40-bit word,
    // held in data_out. Comparison is performed against the current data_in.
    logic [39:0] prev_data;
    logic [39:0] diff;
    logic [4:0]  cnt_grp1;
    logic [4:0]  cnt_grp0;
    logic [1:0]  ctrl_next;
    logic [39:0] enc_next;

    assign prev_data = data_out;
    assign diff      = data_in ^ prev_data;

    assign cnt_grp1  = popcount20(diff[39:20]);
    assign cnt_grp0  = popcount20(diff[19:0]);

    // Invert a group when more than 10 bits differ
    assign ctrl_next[1] = (cnt_grp1 > 5'd10);
    assign ctrl_next[0] = (cnt_grp0 > 5'd10);

    // Apply inversion per group based on control bits
    assign enc_next = data_in ^ {{20{ctrl_next[1]}}, {20{ctrl_next[0]}}};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out  <= 40'h00_0000_0000;
            dbi_cntrl <= 2'b00;
        end else begin
            data_out  <= enc_next;
            dbi_cntrl <= ctrl_next;
        end
    end

endmodule
