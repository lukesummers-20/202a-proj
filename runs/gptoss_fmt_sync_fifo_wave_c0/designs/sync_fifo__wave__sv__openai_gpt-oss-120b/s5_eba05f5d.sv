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

    // FIFO parameters
    localparam DEPTH = 4;
    localparam PTR_W = $clog2(DEPTH); // 2 bits
    localparam CNT_W = $clog2(DEPTH+1); // 3 bits

    // Memory
    logic [7:0] mem [0:DEPTH-1];

    // Pointers and count
    logic [PTR_W-1:0] wr_ptr;
    logic [PTR_W-1:0] rd_ptr;
    logic [CNT_W-1:0] count;

    // Accept conditions
    logic write_accept;
    logic read_accept;

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr      <= '0;
            rd_ptr      <= '0;
            count       <= '0;
            rd_data     <= 8'd0;
        end else begin
            write_accept = wr_en && !full;
            read_accept  = rd_en && !empty;

            // Write data
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            wr_ptr <= write_accept ? (wr_ptr + 1'b1) : wr_ptr;
            rd_ptr <= read_accept  ? (rd_ptr + 1'b1) : rd_ptr;

            // Update count
            case ({write_accept, read_accept})
                2'b10: count <= count + 1'b1; // write only
                2'b01: count <= count - 1'b1; // read only
                default: count <= count;      // both or none
            endcase
        end
    end

    // Combinational status flags
    always_comb begin
        empty = (count == '0);
        full  = (count == DEPTH);
    end

endmodule
