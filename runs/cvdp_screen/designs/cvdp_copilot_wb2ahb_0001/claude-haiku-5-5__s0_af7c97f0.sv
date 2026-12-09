// ============================================================================
// Module: wishbone_to_ahb_bridge
// Description: Translates Wishbone classic single-access cycles into AHB-Lite
//              single transfers (HBURST = SINGLE).
//
//  - Byte/halfword/word size and address offset are derived from sel_i.
//  - Invalid or non-contiguous sel_i patterns (including 0000) are acknowledged
//    without issuing an AHB transfer, so no unintended bytes are written.
//  - Write data and read data use the same byte-lane mapping on both buses
//    (byte lane N <-> data[8N+7:8N]), with unselected read lanes zeroed.
//  - Wishbone ACK is asserted only after the AHB data phase completes
//    (HREADY high in the data phase).
//  - The bridge is a single-cycle-per-phase FSM:
//      IDLE -> ADDR (address phase, HTRANS=NONSEQ, wait HREADY)
//           -> DATA (data phase, wait HREADY)
//           -> ACK  (Wishbone acknowledge for one cycle) -> IDLE
//  - Synchronous design: clk_i and hclk are assumed to be the same synchronous
//    clock domain. The FSM runs on clk_i.
//  - Reset (rst_i active-low or hreset_n active-low) clears all registers.
// ============================================================================

module wishbone_to_ahb_bridge (
    // Wishbone slave side
    input  wire        clk_i,
    input  wire        rst_i,      // active-low
    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire [3:0]  sel_i,
    input  wire        we_i,
    input  wire [31:0] addr_i,
    input  wire [31:0] data_i,
    output wire [31:0] data_o,
    output wire        ack_o,

    // AHB master side
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire        hclk,       // AHB clock (same domain as clk_i)
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire        hreset_n,   // active-low
    input  wire [31:0] hrdata,
    input  wire [1:0]  hresp,
    input  wire        hready,
    output reg  [1:0]  htrans,
    output reg  [2:0]  hsize,
    output wire [2:0]  hburst,
    output reg         hwrite,
    output reg  [31:0] haddr,
    output reg  [31:0] hwdata
);

    // ------------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------------
    localparam [1:0] HTRANS_IDLE   = 2'b00;
    localparam [1:0] HTRANS_BUSY   = 2'b01; // not used: no bursts
    localparam [1:0] HTRANS_NONSEQ = 2'b10;

    localparam [2:0] HSIZE_BYTE    = 3'b000;
    localparam [2:0] HSIZE_HALF    = 3'b001;
    localparam [2:0] HSIZE_WORD    = 3'b010;

    localparam [1:0] S_IDLE = 2'd0;
    localparam [1:0] S_ADDR = 2'd1;
    localparam [1:0] S_DATA = 2'd2;
    localparam [1:0] S_ACK  = 2'd3;

    localparam [1:0] HRESP_OKAY  = 2'b00;
    localparam [1:0] HRESP_ERROR = 2'b01;

    // ------------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------------
    reg [1:0]  state;
    reg [3:0]  sel_q;
    reg [31:0] rdata_q;

    assign hburst = 3'b000; // SINGLE only
    assign data_o = rdata_q;
    assign ack_o  = (state == S_ACK);

    // ------------------------------------------------------------------------
    // Address fixing / size decode from sel_i (combinational)
    //   Derives the AHB size and the byte offset within the word.
    // ------------------------------------------------------------------------
    reg [1:0] off_c;
    reg [2:0] size_c;
    reg       valid_c;

    always @* begin
        off_c   = 2'b00;
        size_c  = HSIZE_WORD;
        valid_c = 1'b1;
        case (sel_i)
            4'b0001: begin off_c = 2'd0; size_c = HSIZE_BYTE; end
            4'b0010: begin off_c = 2'd1; size_c = HSIZE_BYTE; end
            4'b0100: begin off_c = 2'd2; size_c = HSIZE_BYTE; end
            4'b1000: begin off_c = 2'd3; size_c = HSIZE_BYTE; end
            4'b0011: begin off_c = 2'd0; size_c = HSIZE_HALF; end
            4'b1100: begin off_c = 2'd2; size_c = HSIZE_HALF; end
            4'b1111: begin off_c = 2'd0; size_c = HSIZE_WORD; end
            default: begin
                off_c   = 2'd0;
                size_c  = HSIZE_WORD;
                valid_c = 1'b0; // invalid/conflicting selection: no AHB transfer
            end
        endcase
    end

    // Byte-lane mask for read data (lane N <-> data[8N+7:8N]), from latched sel
    function automatic [31:0] lane_mask(input [3:0] s);
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1)
                lane_mask[8*i +: 8] = {8{s[i]}};
        end
    endfunction

    // ------------------------------------------------------------------------
    // FSM and AHB/Wishbone registers
    // ------------------------------------------------------------------------
    always @(posedge clk_i) begin
        if (!rst_i || !hreset_n) begin
            state   <= S_IDLE;
            htrans  <= HTRANS_IDLE;
            hsize   <= 3'b000;
            hwrite  <= 1'b0;
            haddr   <= 32'd0;
            hwdata  <= 32'd0;
            sel_q   <= 4'd0;
            rdata_q <= 32'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    htrans <= HTRANS_IDLE;
                    if (cyc_i && stb_i) begin
                        sel_q <= sel_i;
                        if (valid_c) begin
                            // Address phase is presented on the bus
                            haddr  <= {addr_i[31:2], off_c};
                            hsize  <= size_c;
                            hwrite <= we_i;
                            htrans <= HTRANS_NONSEQ;
                            // Write data is held for the data phase
                            hwdata <= data_i;
                            state  <= S_ADDR;
                        end else begin
                            // Invalid selection: complete without an AHB transfer
                            hwrite  <= 1'b0;
                            rdata_q <= 32'd0;
                            state   <= S_ACK;
                        end
                    end
                end

                S_ADDR: begin
                    // Hold address-phase attributes until accepted
                    if (hready) begin
                        htrans <= HTRANS_IDLE; // no further address phase
                        state  <= S_DATA;
                    end
                end

                S_DATA: begin
                    // Wait for data phase completion
                    if (hready) begin
                        if (!hwrite) begin
                            if (hresp == HRESP_ERROR)
                                rdata_q <= 32'd0;
                            else
                                rdata_q <= hrdata & lane_mask(sel_q);
                        end else begin
                            rdata_q <= 32'd0;
                        end
                        state <= S_ACK;
                    end
                end

                S_ACK: begin
                    // Single-cycle Wishbone acknowledge; data_o is valid here
                    htrans <= HTRANS_IDLE;
                    state  <= S_IDLE;
                end

                default: begin
                    state  <= S_IDLE;
                    htrans <= HTRANS_IDLE;
                end
            endcase
        end
    end

endmodule
