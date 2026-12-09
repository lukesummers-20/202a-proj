module dbi_enc (
    input  logic [39:0] data_in,   // Data input before DBI logic
    input  logic        clk,       // Clock
    input  logic        rst_n,     // Active-low asynchronous reset
    output logic [39:0] data_out,  // Data after DBI logic
    output logic [1:0]  dbi_cntrl  // DBI control bits: [1] = MSB group, [0] = LSB group
);

    // Count of set bits in a 20-bit vector
    function automatic logic [4:0] popcount20(input logic [19:0] v);
        logic [4:0] cnt;
        begin
            cnt = '0;
            for (int i = 0; i < 20; i++) begin
                cnt = cnt + {4'd0, v[i]};
            end
            popcount20 = cnt;
        end
    endfunction

    logic [19:0] grp1_in,   grp0_in;
    logic [19:0] grp1_prev, grp0_prev;
    logic [19:0] grp1_diff, grp0_diff;
    logic [4:0]  cnt1, cnt0;
    logic        inv1, inv0;
    logic [19:0] grp1_enc, grp0_enc;
    logic [1:0]  ctrl_next;
    logic [39:0] data_next;

    // Split current input into groups
    assign grp1_in = data_in[39:20];
    assign grp0_in = data_in[19:0];

    // Previous data is the previously transmitted (encoded) 40-bit word
    assign grp1_prev = data_out[39:20];
    assign grp0_prev = data_out[19:0];

    // Bitwise difference between current data and previous encoded data
    assign grp1_diff = grp1_in ^ grp1_prev;
    assign grp0_diff = grp0_in ^ grp0_prev;

    assign cnt1 = popcount20(grp1_diff);
    assign cnt0 = popcount20(grp0_diff);

    // Control: invert group when more than 10 bits differ
    assign inv1 = (cnt1 > 5'd10);
    assign inv0 = (cnt0 > 5'd10);

    assign ctrl_next = {inv1, inv0};

    // Encoded groups
    assign grp1_enc = inv1 ? ~grp1_in : grp1_in;
    assign grp0_enc = inv0 ? ~grp0_in : grp0_in;

    assign data_next = {grp1_enc, grp0_enc};

    // Output registers with asynchronous active-low reset
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out  <= 40'h00_0000_0000;
            dbi_cntrl <= 2'b00;
        end else begin
            data_out  <= data_next;
            dbi_cntrl <= ctrl_next;
        end
    end

endmodule
