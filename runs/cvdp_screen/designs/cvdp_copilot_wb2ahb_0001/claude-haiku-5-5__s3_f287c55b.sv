// ============================================================================
// Module: wishbone_to_ahb_bridge
// Description: Translates Wishbone B3/B4 classic single-access cycles into
//              AHB-Lite single transfers (HBURST = SINGLE). Byte, halfword and
//              word accesses are derived from sel_i. Transfers are issued
//              one at a time: the bridge asserts ack_o only after the AHB
//              data phase has completed (hready high).
//
// Assumptions:
//   - clk_i and hclk are the same clock domain (state machine runs on hclk).
//   - rst_i and hreset_n are both active-low; either one resets the bridge.
//   - Little-endian lane mapping is used on both sides (WB data_i[7:0] maps to
//     the AHB lane at byte offset 0), so endian conversion is a lane-preserving
//     identity with byte-enable masking on read data.
// ============================================================================
module wishbone_to_ahb_bridge (
    // Wishbone slave-side interface (from WB master)
    input  logic        clk_i,
    input  logic        rst_i,      // active low
    input  logic        cyc_i,
    input  logic        stb_i,
    input  logic [3:0]  sel_i,
    input  logic        we_i,
    input  logic [31:0] addr_i,
    input  logic [31:0] data_i,
    output logic [31:0] data_o,
    output logic        ack_o,

    // AHB master-side interface (to AHB slave)
    input  logic        hclk,
    input  logic        hreset_n,   // active low
    input  logic [31:0] hrdata,
    input  logic [1:0]  hresp,
    input  logic        hready,
    output logic [1:0]  htrans,
    output logic [2:0]  hsize,
    output logic [2:0]  hburst,
    output logic        hwrite,
    output logic [31:0] haddr,
    output logic [31:0] hwdata
);

    // -----------------------------------------------------------------------
    // Local parameters
    // -----------------------------------------------------------------------
    localparam logic [1:0] HTRANS_IDLE   = 2'b00;
    localparam logic [1:0] HTRANS_BUSY   = 2'b01; // not generated (single only)
    localparam logic [1:0] HTRANS_NONSEQ = 2'b10;
    localparam logic [1:0] HTRANS_SEQ    = 2'b11; // not generated (single only)

    localparam logic [2:0] HSIZE_BYTE = 3'b000;
    localparam logic [2:0] HSIZE_HALF = 3'b001;
    localparam logic [2:0] HSIZE_WORD = 3'b010;

    localparam logic [1:0] ST_IDLE = 2'd0; // waiting for Wishbone request
    localparam logic [1:0] ST_ADDR = 2'd1; // AHB address phase outstanding
    localparam logic [1:0] ST_DATA = 2'd2; // AHB data phase outstanding

    // -----------------------------------------------------------------------
    // Combinational decode: sel_i / addr_i -> AHB size and aligned address
    // -----------------------------------------------------------------------
    logic        req_valid;
    logic [2:0]  req_size;
    logic [31:0] req_haddr;

    always_comb begin
        req_valid = 1'b0;
        req_size  = HSIZE_WORD;
        req_haddr = {addr_i[31:2], 2'b00};

        case (sel_i)
            4'b1111: begin
                req_valid = 1'b1;
                req_size  = HSIZE_WORD;
                req_haddr = {addr_i[31:2], 2'b00};
            end
            4'b0011: begin // lower halfword, addr[1] must be 0
                if (!addr_i[1]) begin
                    req_valid = 1'b1;
                    req_size  = HSIZE_HALF;
                    req_haddr = {addr_i[31:1], 1'b0};
                end
            end
            4'b1100: begin // upper halfword, addr[1] must be 1
                if (addr_i[1]) begin
                    req_valid = 1'b1;
                    req_size  = HSIZE_HALF;
                    req_haddr = {addr_i[31:1], 1'b0};
                end
            end
            4'b0001: begin
                if (addr_i[1:0] == 2'b00) begin
                    req_valid = 1'b1;
                    req_size  = HSIZE_BYTE;
                    req_haddr = addr_i;
                end
            end
            4'b0010: begin
                if (addr_i[1:0] == 2'b01) begin
                    req_valid = 1'b1;
                    req_size  = HSIZE_BYTE;
                    req_haddr = addr_i;
                end
            end
            4'b0100: begin
                if (addr_i[1:0] == 2'b10) begin
                    req_valid = 1'b1;
                    req_size  = HSIZE_BYTE;
                    req_haddr = addr_i;
                end
            end
            4'b1000: begin
                if (addr_i[1:0] == 2'b11) begin
                    req_valid = 1'b1;
                    req_size  = HSIZE_BYTE;
                    req_haddr = addr_i;
                end
            end
            default: begin
                // Invalid / conflicting / empty byte selection: no AHB access
                req_valid = 1'b0;
            end
        endcase
    end

    // -----------------------------------------------------------------------
    // Internal registers (held attributes for the AHB transfer)
    // -----------------------------------------------------------------------
    logic [1:0]  state;
    logic [1:0]  htrans_q;
    logic [2:0]  hsize_q;
    logic        hwrite_q;
    logic [31:0] haddr_q;
    logic [31:0] wdata_q;
    logic [3:0]  sel_q;
    logic [31:0] data_q;
    logic        ack_q;

    // Byte-enable mask for read data (LE lane mapping, identity conversion)
    logic [31:0] rd_mask;
    assign rd_mask = {{8{sel_q[3]}}, {8{sel_q[2]}}, {8{sel_q[1]}}, {8{sel_q[0]}}};

    wire bridge_reset = !rst_i || !hreset_n;

    // -----------------------------------------------------------------------
    // Sequential FSM
    // -----------------------------------------------------------------------
    always_ff @(posedge hclk) begin
        if (bridge_reset) begin
            state    <= ST_IDLE;
            htrans_q <= HTRANS_IDLE;
            hsize_q  <= HSIZE_WORD;
            hwrite_q <= 1'b0;
            haddr_q  <= 32'h0;
            wdata_q  <= 32'h0;
            sel_q    <= 4'h0;
            data_q   <= 32'h0;
            ack_q    <= 1'b0;
        end else begin
            ack_q <= 1'b0; // default: single-cycle acknowledge pulse

            case (state)
                ST_IDLE: begin
                    // Accept new request only when not in the ack cycle of the
                    // previous transaction (back-to-back safe).
                    if (cyc_i && stb_i && !ack_q) begin
                        if (req_valid) begin
                            haddr_q  <= req_haddr;
                            hsize_q  <= req_size;
                            hwrite_q <= we_i;
                            wdata_q  <= data_i;   // endian identity (LE lanes)
                            sel_q    <= sel_i;
                            htrans_q <= HTRANS_NONSEQ;
                            state    <= ST_ADDR;
                        end else begin
                            // Invalid byte selection: acknowledge without
                            // touching the AHB bus to avoid corruption.
                            data_q <= 32'h0;
                            ack_q  <= 1'b1;
                        end
                    end
                end

                ST_ADDR: begin
                    // Address phase is presented on the bus; advance when the
                    // slave accepts it (hready high).
                    if (hready) begin
                        htrans_q <= HTRANS_IDLE;
                        state    <= ST_DATA;
                    end
                end

                ST_DATA: begin
                    // Data phase; complete when hready is high.
                    // hresp == ERROR (2'b01) is also terminated here; the
                    // AHB two-cycle error response is handled by hready.
                    if (hready) begin
                        if (!hwrite_q) begin
                            data_q <= hrdata & rd_mask;
                        end else begin
                            data_q <= 32'h0;
                        end
                        ack_q <= 1'b1;
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    state    <= ST_IDLE;
                    htrans_q <= HTRANS_IDLE;
                end
            endcase
        end
    end

    // -----------------------------------------------------------------------
    // Output assignments
    // -----------------------------------------------------------------------
    assign htrans  = htrans_q;
    assign hsize   = hsize_q;
    assign hburst  = 3'b000;      // SINGLE only
    assign hwrite  = hwrite_q;
    assign haddr   = haddr_q;
    assign hwdata  = wdata_q;

    assign data_o  = data_q;
    assign ack_o   = ack_q;

    // Unused Wishbone clock (operation is synchronous to hclk)
    wire unused_clk_i = clk_i;
    wire [1:0] unused_hresp = hresp;

endmodule
