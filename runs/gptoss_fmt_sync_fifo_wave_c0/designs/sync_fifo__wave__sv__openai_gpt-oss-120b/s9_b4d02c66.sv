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
    // Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2;            // width to address 4 entries

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // --------------------------------------------------------------------
    // Pointers and count
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] count;   // can represent 0..DEPTH

    // --------------------------------------------------------------------
    // Combinational control signals
    // --------------------------------------------------------------------
    logic write_allowed, read_allowed;
    logic [$clog2(DEPTH+1)-1:0] count_next;
    logic [PTR_W-1:0] wr_ptr_next, rd_ptr_next;
    logic [7:0] rd_data_next;

    // Compute whether operations are permitted
    assign write_allowed = wr_en && !full;
    assign read_allowed  = rd_en && !empty;

    // Next pointers
    assign wr_ptr_next = write_allowed ? (wr_ptr + 1'b1) : wr_ptr;
    assign rd_ptr_next = read_allowed  ? (rd_ptr + 1'b1) : rd_ptr;

    // Next count (add 1 for write, subtract 1 for read)
    assign count_next = count + (write_allowed ? 1'b1 : 1'b0)
                                 - (read_allowed  ? 1'b1 : 1'b0);

    // Next read data
    assign rd_data_next = read_allowed ? mem[rd_ptr] : rd_data;

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    // Memory write (registered write)
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // nothing – memory contents are undefined after reset
        end else if (write_allowed) begin
            mem[wr_ptr] <= wr_data;
        end
    end

    // Pointers, count, and output registers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            rd_data <= 8'h00;
        end else begin
            wr_ptr  <= wr_ptr_next;
            rd_ptr  <= rd_ptr_next;
            count   <= count_next;
            rd_data <= rd_data_next;
        end
    end

    // Status flags (registered to be synchronous with count)
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            full  <= 1'b0;
            empty <= 1'b1;
        end else begin
            full  <= (count_next == DEPTH);
            empty <= (count_next == 0);
        end
    end

endmodule
