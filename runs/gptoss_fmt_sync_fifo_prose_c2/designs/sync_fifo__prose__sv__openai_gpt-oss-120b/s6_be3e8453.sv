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
    // FIFO storage (4 deep, 8‑bit wide)
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] rp;          // read pointer
    logic [1:0] wp;          // write pointer
    logic [2:0] cnt;        // number of stored items (0‑4)

    // Request acceptance
    logic write_req;
    logic read_req;

    assign write_req = wr_en && !full;
    assign read_req  = rd_en && !empty;

    // Next‑state combinational logic
    logic [1:0] rp_next;
    logic [1:0] wp_next;
    logic [2:0] cnt_next;

    always_comb begin
        rp_next  = rp;
        wp_next  = wp;
        cnt_next = cnt;

        if (write_req && !read_req) begin
            wp_next  = wp + 2'd1;
            cnt_next = cnt + 3'd1;
        end
        else if (!write_req && read_req) begin
            rp_next  = rp + 2'd1;
            cnt_next = cnt - 3'd1;
        end
        else if (write_req && read_req) begin
            wp_next = wp + 2'd1;
            rp_next = rp + 2'd1;
            // cnt unchanged
        end
        // else: no operation, keep current values
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rp       <= 2'd0;
            wp       <= 2'd0;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end
        else begin
            // Write data into memory (if accepted)
            if (write_req)
                mem[wp] <= wr_data;

            // Capture read data (if accepted)
            if (read_req)
                rd_data <= mem[rp];

            // Update pointers and count
            rp    <= rp_next;
            wp    <= wp_next;
            cnt   <= cnt_next;

            // Update status flags
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
