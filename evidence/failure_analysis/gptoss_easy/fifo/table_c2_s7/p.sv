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

    // FIFO storage
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] wp;               // write pointer
    logic [1:0] rp;               // read pointer
    logic [2:0] cnt;              // number of items stored (0..4)

    // Acceptance signals
    logic       wr_accept;
    logic       rd_accept;
    logic [2:0] next_cnt;

    // Combinational logic to decide acceptance and next count
    always_comb begin
        logic full_flag, empty_flag; full_flag  = (cnt == 3'd4);
        empty_flag = (cnt == 3'd0);

        wr_accept = wr_en && !full_flag;
        rd_accept = rd_en && !empty_flag;

        next_cnt = cnt + (wr_accept ? 3'd1 : 3'd0) - (rd_accept ? 3'd1 : 3'd0);
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset
            cnt      <= 3'd0;
            wp       <= 2'd0;
            rp       <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write operation
            if (wr_accept) begin
                mem[wp] <= wr_data;
                wp      <= wp + 2'd1; // wrap‑around automatically
            end

            // Read operation
            if (rd_accept) begin
                rd_data <= mem[rp];
                rp      <= rp + 2'd1; // wrap‑around automatically
            end

            // Update count and status flags
            cnt   <= next_cnt;
            full  <= (next_cnt == 3'd4);
            empty <= (next_cnt == 3'd0);
        end
    end

endmodule
