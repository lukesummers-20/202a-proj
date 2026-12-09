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
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];          // FIFO memory
    logic [1:0] wp;                 // write pointer
    logic [1:0] rp;                 // read pointer
    logic [2:0] cnt;                // number of stored items (0..4)

    // --------------------------------------------------------------------
    // Combinational helpers
    // --------------------------------------------------------------------
    logic       we;                 // write accepted this cycle
    logic       re;                 // read  accepted this cycle
    logic [2:0] cnt_next;
    logic [1:0] wp_next;
    logic [1:0] rp_next;
    logic [7:0] rd_data_next;

    always_comb begin
        // acceptance conditions based on current status
        we = wr_en && !full;
        re = rd_en && !empty;

        // next count
        cnt_next = cnt;
        if (we) cnt_next = cnt_next + 3'd1;
        if (re) cnt_next = cnt_next - 3'd1;

        // next pointers
        wp_next = wp;
        rp_next = rp;
        if (we) wp_next = wp + 2'd1;   // wrap‑around automatically with 2 bits
        if (re) rp_next = rp + 2'd1;

        // next read data
        rd_data_next = rd_data;
        if (re) rd_data_next = mem[rp];
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wp       <= 2'd0;
            rp       <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory when accepted
            if (we) mem[wp] <= wr_data;

            // update state
            cnt     <= cnt_next;
            wp      <= wp_next;
            rp      <= rp_next;
            rd_data <= rd_data_next;

            // update status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
