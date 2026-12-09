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
    // storage
    logic [7:0] mem [0:3];

    // pointers and counter
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt;          // 0..4

    // accept conditions
    logic accept_write, accept_read;
    assign accept_write = wr_en && !full;
    assign accept_read  = rd_en && !empty;

    // combinational next‑state logic
    logic [1:0] wr_ptr_n, rd_ptr_n;
    logic [2:0] cnt_n;
    logic [7:0] rd_data_n;
    logic full_n, empty_n;

    always_comb begin
        // defaults
        wr_ptr_n   = wr_ptr;
        rd_ptr_n   = rd_ptr;
        cnt_n      = cnt;
        rd_data_n  = rd_data;

        // read data if a read is accepted
        if (accept_read)
            rd_data_n = mem[rd_ptr];

        // update pointers and count
        case ({accept_write, accept_read})
            2'b00: begin
                // no operation
            end
            2'b01: begin // read only
                rd_ptr_n = rd_ptr + 2'd1;
                cnt_n    = cnt - 3'd1;
            end
            2'b10: begin // write only
                wr_ptr_n = wr_ptr + 2'd1;
                cnt_n    = cnt + 3'd1;
            end
            2'b11: begin // simultaneous read and write
                wr_ptr_n = wr_ptr + 2'd1;
                rd_ptr_n = rd_ptr + 2'd1;
                // cnt unchanged
            end
        endcase

        // status flags
        full_n  = (cnt_n == 3'd4);
        empty_n = (cnt_n == 3'd0);
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write into memory if accepted
            if (accept_write)
                mem[wr_ptr] <= wr_data;

            // update registers
            wr_ptr  <= wr_ptr_n;
            rd_ptr  <= rd_ptr_n;
            cnt     <= cnt_n;
            rd_data <= rd_data_n;
            full    <= full_n;
            empty   <= empty_n;
        end
    end
endmodule
