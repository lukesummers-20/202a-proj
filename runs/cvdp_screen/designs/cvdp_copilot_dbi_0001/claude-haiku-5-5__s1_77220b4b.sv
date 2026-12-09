module dbi_enc (
    input  logic [39:0] data_in,    // Data input before DBI logic
    input  logic        clk,        // Clock associated with input data
    input  logic        rst_n,      // Active-low asynchronous reset
    output logic [39:0] data_out,   // Data output after DBI logic
    output logic [1:0]  dbi_cntrl   // DBI control bits: [1] = MSB group, [0] = LSB group
);

    // Population count of a 20-bit vector
    function automatic logic [4:0] popcount20(input logic [19:0] v);
        logic [4:0] cnt;
        integer i;
        begin
            cnt = 5'd0;
            for (i = 0; i < 20; i = i + 1) begin
                cnt = cnt + {4'd0, v[i]};
            end
            popcount20 = cnt;
        end
    endfunction

    logic [19:0] diff_hi;
    logic [19:0] diff_lo;
    logic [4:0]  cnt_hi;
    logic [4:0]  cnt_lo;
    logic        inv_hi;
    logic        inv_lo;
    logic [19:0] enc_hi;
    logic [19:0] enc_lo;
    logic [39:0] next_data;

    // Bitwise differences between current input and previous output (previous data)
    assign diff_hi = data_in[39:20] ^ data_out[39:20];
    assign diff_lo = data_in[19:0]  ^ data_out[19:0];

    assign cnt_hi  = popcount20(diff_hi);
    assign cnt_lo  = popcount20(diff_lo);

    // Invert group when more than 10 bits differ
    assign inv_hi  = (cnt_hi > 5'd10);
    assign inv_lo  = (cnt_lo > 5'd10);

    assign enc_hi  = inv_hi ? ~data_in[39:20] : data_in[39:20];
    assign enc_lo  = inv_lo ? ~data_in[19:0]  : data_in[19:0];

    assign next_data = {enc_hi, enc_lo};

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            data_out  <= 40'h00_0000_0000;
            dbi_cntrl <= 2'b00;
        end
        else begin
            data_out  <= next_data;
            dbi_cntrl <= {inv_hi, inv_lo};
        end
    end

endmodule
