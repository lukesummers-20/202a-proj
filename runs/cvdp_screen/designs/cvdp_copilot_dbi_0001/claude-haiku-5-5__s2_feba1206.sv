module dbi_enc (
    input  wire [39:0] data_in,   // Data input before DBI logic
    input  wire        clk,       // Clock
    input  wire        rst_n,     // Active-low asynchronous reset
    output reg  [39:0] data_out,  // Data after DBI logic
    output reg  [1:0]  dbi_cntrl  // DBI control bits: [1] = Group-1, [0] = Group-0
);

    // Count the number of set bits in a 20-bit vector
    function automatic [4:0] popcount20(input [19:0] v);
        integer i;
        reg [4:0] sum;
        begin
            sum = 5'd0;
            for (i = 0; i < 20; i = i + 1) begin
                sum = sum + {4'd0, v[i]};
            end
            popcount20 = sum;
        end
    endfunction

    // Previous encoded data is held in data_out (registered).
    // Bits that differ between current input and previous output, per group.
    wire [39:0] diff = data_in ^ data_out;

    wire [4:0] cnt_grp1 = popcount20(diff[39:20]);
    wire [4:0] cnt_grp0 = popcount20(diff[19:0]);

    // Invert group when more than 10 bits differ
    wire inv1 = (cnt_grp1 > 5'd10);
    wire inv0 = (cnt_grp0 > 5'd10);

    wire [19:0] grp1_enc = inv1 ? ~data_in[39:20] : data_in[39:20];
    wire [19:0] grp0_enc = inv0 ? ~data_in[19:0]  : data_in[19:0];

    wire [39:0] enc_data = {grp1_enc, grp0_enc};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out   <= 40'h00_0000_0000;
            dbi_cntrl  <= 2'b00;
        end else begin
            data_out   <= enc_data;
            dbi_cntrl  <= {inv1, inv0};
        end
    end

endmodule
