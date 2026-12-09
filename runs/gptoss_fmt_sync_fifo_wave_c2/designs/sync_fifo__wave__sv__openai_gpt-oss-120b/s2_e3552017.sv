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
    // FIFO depth = 4
    localparam DEPTH = 4;
    localparam PTR_W = 2; // log2(DEPTH)

    // Memory
    logic [7:0] mem [0:DEPTH-1];

    // Pointers and count
    logic [PTR_W-1:0] wp, rp;
    logic [$clog2(DEPTH+1)-1:0] cnt; // can represent 0..4

    // Write and read enable after checking status
    logic wr_ok, rd_ok;

    // Combinational status signals
    assign wr_ok = wr_en && !full;
    assign rd_ok = rd_en && !empty;

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wp      <= '0;
            rp      <= '0;
            cnt     <= '0;
            rd_data <= '0;
        end else begin
            // Write operation
            if (wr_ok) begin
                mem[wp] <= wr_data;
                wp      <= wp + 1'b1;
            end

            // Read operation
            if (rd_ok) begin
                rd_data <= mem[rp];
                rp      <= rp + 1'b1;
            end

            // Count update
            case ({wr_ok, rd_ok})
                2'b00: cnt <= cnt;               // no change
                2'b01: cnt <= cnt - 1'b1;         // read only
                2'b10: cnt <= cnt + 1'b1;         // write only
                2'b11: cnt <= cnt;               // read & write cancel each other
                default: cnt <= cnt;
            endcase
        end
    end

    // Status outputs (reflect state after the clock edge)
    assign empty = (cnt == 0);
    assign full  = (cnt == DEPTH);

endmodule
