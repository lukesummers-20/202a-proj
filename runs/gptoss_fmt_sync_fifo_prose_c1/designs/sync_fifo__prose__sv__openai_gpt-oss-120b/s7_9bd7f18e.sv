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
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] cnt;       // 0 .. 4

    // Accept signals
    logic write_accept;
    logic read_accept;

    // Next‑state combinational logic
    logic [2:0] cnt_next;
    logic       full_next;
    logic       empty_next;

    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        cnt_next = cnt;
        case ({write_accept, read_accept})
            2'b01: cnt_next = cnt - 1'b1;   // read only
            2'b10: cnt_next = cnt + 1'b1;   // write only
            default: cnt_next = cnt;        // none or both
        endcase

        full_next  = (cnt_next == 3'd4);
        empty_next = (cnt_next == 3'd0);
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write operation
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr <= wr_ptr + 1'b1;
            end

            // Read operation
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update count and status flags
            cnt   <= cnt_next;
            full  <= full_next;
            empty <= empty_next;
        end
    end

endmodule
