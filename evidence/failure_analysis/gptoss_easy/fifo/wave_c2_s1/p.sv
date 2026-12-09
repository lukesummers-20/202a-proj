module sync_fifo (
    input  logic       clk,      // clock
    input  logic       rst_n,    // active-low synchronous reset
    input  logic       wr_en,    // write request
    input  logic [7:0] wr_data,  // data to write
    input  logic       rd_en,    // read request
    output logic [7:0] rd_data,  // data of the most recent accepted read (registered)
    output logic       full,     // 1 when 4 items are stored
    output logic       empty     // 1 when 0 items are stored
);

    // --------------------------------------------------------------------
    // Parameters
    // --------------------------------------------------------------------
    localparam DEPTH       = 4;
    localparam PTR_WIDTH   = 2;                // log2(DEPTH)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];                // FIFO memory

    // --------------------------------------------------------------------
    // Pointers and counters
    // --------------------------------------------------------------------
    logic [PTR_WIDTH-1:0] wr_ptr;
    logic [PTR_WIDTH-1:0] rd_ptr;
    logic [2:0]           cnt;                 // can hold 0..4

    // --------------------------------------------------------------------
    // Internal control signals
    // --------------------------------------------------------------------
    logic wr_accepted;
    logic rd_accepted;

    // --------------------------------------------------------------------
    // Combinational logic for accept signals
    // --------------------------------------------------------------------
    always_comb begin
        wr_accepted = wr_en && !full;          // write only when not full
        rd_accepted = rd_en && !empty;         // read only when not empty
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr       <= '0;
            rd_ptr       <= '0;
            cnt          <= '0;
            full         <= 1'b0;
            empty        <= 1'b1;
            rd_data      <= 8'd0;
        end else begin
            // Write operation
            if (wr_accepted) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read operation
            if (rd_accepted) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Counter update (both write and read may occur together)
            case ({wr_accepted, rd_accepted})
                2'b01: cnt <= cnt - 1'b1;      // read only
                2'b10: cnt <= cnt + 1'b1;      // write only
                2'b11: cnt <= cnt;             // both, net zero
                default: cnt <= cnt;           // none
            endcase

            // Status flags
            empty <= ((cnt + 3'(wr_accepted) - 3'(rd_accepted)) == 3'd0);
            full  <= ((cnt + 3'(wr_accepted) - 3'(rd_accepted)) == 3'd4);
        end
    end

endmodule
