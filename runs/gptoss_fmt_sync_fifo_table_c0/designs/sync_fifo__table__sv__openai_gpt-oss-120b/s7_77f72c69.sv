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
    // ------------------------------------------------------------
    // Parameters and types
    // ------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = $clog2(DEPTH);               // pointer width = 2
    localparam int CNT_W = $clog2(DEPTH+1);             // count width = 3

    typedef logic [PTR_W-1:0] ptr_t;
    typedef logic [CNT_W-1:0] cnt_t;

    // ------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    ptr_t wp;      // write pointer
    ptr_t rp;      // read pointer
    cnt_t n;       // number of stored items (0..4)

    // ------------------------------------------------------------
    // Combinational control signals
    // ------------------------------------------------------------
    logic write_accept;
    logic read_accept;

    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;
    end

    // next value of the counter
    cnt_t n_next;
    assign n_next = n + (write_accept ? cnt_t'(1) : cnt_t'(0))
                       - (read_accept  ? cnt_t'(1) : cnt_t'(0));

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            n          <= cnt_t'(0);
            wp         <= ptr_t'(0);
            rp         <= ptr_t'(0);
            rd_data    <= 8'd0;
            full       <= 1'b0;
            empty      <= 1'b1;
        end else begin
            // Update counter
            n <= n_next;

            // Write side
            if (write_accept) begin
                mem[wp] <= wr_data;
                wp      <= wp + 1'b1;
            end

            // Read side
            if (read_accept) begin
                rd_data <= mem[rp];
                rp      <= rp + 1'b1;
            end

            // Status flags (registered)
            full  <= (n_next == cnt_t'(DEPTH));
            empty <= (n_next == cnt_t'(0));
        end
    end
endmodule
