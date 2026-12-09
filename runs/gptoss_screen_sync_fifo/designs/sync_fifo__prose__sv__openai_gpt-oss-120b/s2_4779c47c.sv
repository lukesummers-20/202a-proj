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

    // memory storage
    logic [7:0] mem [0:3];

    // pointers and counter
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] cnt; // can count 0..4

    // combinational decision signals
    logic write_ok;
    logic read_ok;

    // combinational logic for acceptance
    always_comb begin
        write_ok = wr_en && !full;
        read_ok = rd_en && !empty;
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            cnt     <= 3'd0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // write operation
            if (write_ok) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr       <= wr_ptr + 2'd1;
            end

            // read operation
            if (read_ok) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // update count
            case ({write_ok, read_ok})
                2'b10:   cnt <= cnt + 3'd1; // only write
                2'b01:   cnt <= cnt - 3'd1; // only read
                default: cnt <= cnt;        // both or none (no change)
            endcase

            // update status flags (registered)
            empty <= (cnt == 3'd0);
            full  <= (cnt == 3'd4);
        end
    end

endmodule
