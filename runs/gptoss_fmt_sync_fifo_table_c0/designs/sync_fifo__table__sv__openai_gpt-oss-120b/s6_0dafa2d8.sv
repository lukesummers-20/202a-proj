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
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt;               // can hold values 0‑4

    // Next‑state combinational logic
    logic write_ok, read_ok;
    logic [2:0] cnt_next;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic       full_next, empty_next;
    logic [7:0] rd_data_next;

    // Write/read acceptance
    assign write_ok = wr_en && !full;
    assign read_ok  = rd_en && !empty;

    // Next count
    always_comb begin
        case ({write_ok, read_ok})
            2'b00: cnt_next = cnt;
            2'b10: cnt_next = cnt + 1;
            2'b01: cnt_next = cnt - 1;
            2'b11: cnt_next = cnt;        // one in, one out
            default: cnt_next = cnt;
        endcase
    end

    // Next pointers (modulo 4)
    assign wr_ptr_next = write_ok ? (wr_ptr + 2'd1) : wr_ptr;
    assign rd_ptr_next = read_ok  ? (rd_ptr + 2'd1) : rd_ptr;

    // Next status flags
    assign full_next  = (cnt_next == 3'd4);
    assign empty_next = (cnt_next == 3'd0);

    // Next read data
    assign rd_data_next = read_ok ? mem[rd_ptr] : rd_data;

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
            // Memory write
            if (write_ok) mem[wr_ptr] <= wr_data;

            // Register updates
            cnt     <= cnt_next;
            wr_ptr  <= wr_ptr_next;
            rd_ptr  <= rd_ptr_next;
            rd_data <= rd_data_next;
            full    <= full_next;
            empty   <= empty_next;
        end
    end
endmodule
