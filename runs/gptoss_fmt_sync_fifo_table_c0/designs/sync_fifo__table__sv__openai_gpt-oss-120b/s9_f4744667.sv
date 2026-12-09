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
    //--- type definitions -------------------------------------------------
    typedef logic [7:0] data_t;
    typedef logic [1:0] ptr_t;   // 2‑bit pointer for depth 4

    //--- storage -----------------------------------------------------------
    data_t mem [0:3];             // FIFO memory (4 entries)

    //--- pointers and counter ---------------------------------------------
    ptr_t  wr_ptr, rd_ptr;        // write and read pointers
    logic [2:0] cnt;              // item count (0..4)

    //--- control flags ------------------------------------------------------
    logic write_allowed, read_allowed;

    //--- combinational logic ------------------------------------------------
    always_comb begin
        write_allowed = wr_en && !full;
        read_allowed  = rd_en && !empty;
    end

    // next‑state calculations
    ptr_t  wr_ptr_n, rd_ptr_n;
    logic [2:0] cnt_n;

    always_comb begin
        // default: hold current state
        wr_ptr_n = wr_ptr;
        rd_ptr_n = rd_ptr;
        cnt_n    = cnt;

        // write side
        if (write_allowed) begin
            cnt_n    = cnt_n + 3'd1;
            wr_ptr_n = wr_ptr_n + 2'd1;   // wraps automatically
        end

        // read side
        if (read_allowed) begin
            cnt_n    = cnt_n - 3'd1;
            rd_ptr_n = rd_ptr_n + 2'd1;   // wraps automatically
        end
    end

    //--- sequential logic ---------------------------------------------------
    // pointer, counter, status registers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            cnt    <= cnt_n;
            wr_ptr <= wr_ptr_n;
            rd_ptr <= rd_ptr_n;

            full  <= (cnt_n == 3'd4);
            empty <= (cnt_n == 3'd0);

            // registered read data
            if (read_allowed)
                rd_data <= mem[rd_ptr];
            else
                rd_data <= rd_data; // hold previous value
        end
    end

    // write to memory
    always_ff @(posedge clk) begin
        if (write_allowed)
            mem[wr_ptr] <= wr_data;
    end

endmodule
