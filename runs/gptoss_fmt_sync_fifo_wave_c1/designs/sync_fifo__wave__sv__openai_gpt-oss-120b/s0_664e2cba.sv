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

    // Memory for 4 entries
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] cnt;          // range 0‑4

    // Internal combinational controls
    logic write_allowed;
    logic read_allowed;

    // -------------------------------------------------
    // Combinational logic for status and permissions
    // -------------------------------------------------
    always_comb begin
        full  = (cnt == 3'd4);
        empty = (cnt == 3'd0);

        write_allowed = wr_en && !full;
        read_allowed  = rd_en && !empty;
    end

    // -------------------------------------------------
    // Sequential logic
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr     <= 2'd0;
            rd_ptr     <= 2'd0;
            cnt        <= 3'd0;
            rd_data    <= 8'd0;
        end else begin
            // ---------- Read ----------
            if (read_allowed) begin
                rd_data <= mem[rd_ptr];
            end

            // ---------- Write ----------
            if (write_allowed) begin
                mem[wr_ptr] <= wr_data;
            end

            // ---------- Pointer updates ----------
            if (write_allowed) wr_ptr <= wr_ptr + 1'b1;
            if (read_allowed)  rd_ptr <= rd_ptr + 1'b1;

            // ---------- Counter update ----------
            if (write_allowed && !read_allowed)      cnt <= cnt + 3'd1;
            else if (!write_allowed && read_allowed) cnt <= cnt - 3'd1;
            // if both are true or both false, cnt stays unchanged
        end
    end

endmodule
