// ============================================================================
// Module: wishbone_to_ahb_bridge
// Description: Translates classic Wishbone single-access cycles into AHB-Lite
//              single transfers (HBURST = SINGLE). Non-pipelined: one request
//              is in flight at a time. The bridge is clocked by hclk; clk_i is
//              assumed to be synchronous to hclk (same clock domain).
//
// Transaction flow:
//   S_IDLE : wait for cyc_i & stb_i, decode sel_i into HSIZE / address offset
//   S_ADDR : drive NONSEQ address phase until hready is sampled high
//   S_DATA : data phase; hwdata driven (writes) / hrdata captured (reads);
//            ack_o asserted combinationally with hready on the final cycle
//
// Invalid byte selections (0000 or non-contiguous / unsupported patterns) are
// acknowledged immediately without issuing an AHB transfer, so no spurious
// writes reach the slave.
// ============================================================================
module wishbone_to_ahb_bridge (
    // Wishbone slave side
    input  logic        clk_i,      // Wishbone clock (assumed synchronous to hclk)
    input  logic        rst_i,      // Active-low reset
    input  logic        cyc_i,
    input  logic        stb_i,
    input  logic [3:0]  sel_i,
    input  logic        we_i,
    input  logic [31:0] addr_i,
    input  logic [31:0] data_i,
    output logic [31:0] data_o,
    output logic        ack_o,

    // AHB master side
    input  logic        hclk,
    input  logic        hreset_n,   // Active-low reset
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

    // ------------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------------
    localparam logic [1:0] HTRANS_IDLE   = 2'b00;
    localparam logic [1:0] HTRANS_BUSY   = 2'b01; // not used: single transfers only
    localparam logic [1:0] HTRANS_NONSEQ = 2'b10;

    localparam logic [2:0] HSIZE_BYTE = 3'b000;
    localparam logic [2:0] HSIZE_HALF = 3'b001;
    localparam logic [2:0] HSIZE_WORD = 3'b010;

    localparam logic [2:0] HBURST_SINGLE = 3'b000;

    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_ADDR = 2'd1,
        S_DATA = 2'd2
    } state_t;

    // ------------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------------
    state_t       state;
    logic [31:0]  r_addr;
    logic [31:0]  r_wdata;
    logic         r_we;
    logic [2:0]   r_size;

    // ------------------------------------------------------------------------
    // Byte-select decode (combinational)
    //   sel_ok   : sel_i is a legal single / halfword / word pattern
    //   dec_size : HSIZE for the transfer
    //   dec_off  : byte offset within the word (address fixing)
    //   dec_mask : per-bit lane mask derived from sel_i
    // ------------------------------------------------------------------------
    logic        sel_ok;
    logic [2:0]  dec_size;
    logic [1:0]  dec_off;
    logic [31:0] dec_mask;

    always_comb begin
        sel_ok   = 1'b1;
        dec_size = HSIZE_WORD;
        dec_off  = 2'd0;

        case (sel_i)
            4'b1111: begin
                dec_size = HSIZE_WORD;
                dec_off  = 2'd0;
            end
            4'b0011: begin
                dec_size = HSIZE_HALF;
                dec_off  = 2'd0;
            end
            4'b1100: begin
                dec_size = HSIZE_HALF;
                dec_off  = 2'd2;
            end
            4'b0001: begin
                dec_size = HSIZE_BYTE;
                dec_off  = 2'd0;
            end
            4'b0010: begin
                dec_size = HSIZE_BYTE;
                dec_off  = 2'd1;
            end
            4'b0100: begin
                dec_size = HSIZE_BYTE;
                dec_off  = 2'd2;
            end
            4'b1000: begin
                dec_size = HSIZE_BYTE;
                dec_off  = 2'd3;
            end
            default: begin
                sel_ok   = 1'b0;
                dec_size = HSIZE_WORD;
                dec_off  = 2'd0;
            end
        endcase

        // Lane mask: each enabled byte lane becomes 0xFF
        dec_mask = {{8{sel_i[3]}}, {8{sel_i[2]}}, {8{sel_i[1]}}, {8{sel_i[0]}}};
    end

    // ------------------------------------------------------------------------
    // Sequential FSM / holding registers
    // ------------------------------------------------------------------------
    always_ff @(posedge hclk) begin
        if (!rst_i || !hreset_n) begin
            state  <= S_IDLE;
            r_addr <= 32'd0;
            r_wdata <= 32'd0;
            r_we   <= 1'b0;
            r_size <= HSIZE_WORD;
        end else begin
            case (state)
                S_IDLE: begin
                    if (cyc_i && stb_i && sel_ok) begin
                        // Address fixing: keep word address, replace low bits
                        // with the sel-derived offset.
                        r_addr  <= {addr_i[31:2], dec_off};
                        // Write data restricted to enabled lanes (little-endian
                        // lane mapping is identical on WB and AHB: lane n is
                        // bits [8n+7:8n] on both sides).
                        r_wdata <= data_i & dec_mask;
                        r_we    <= we_i;
                        r_size  <= dec_size;
                        state   <= S_ADDR;
                    end
                end

                S_ADDR: begin
                    // Address phase held until the slave accepts it
                    if (hready) begin
                        state <= S_DATA;
                    end
                end

                S_DATA: begin
                    // Data phase completes when hready is high
                    if (hready) begin
                        state <= S_IDLE;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // AHB outputs
    // ------------------------------------------------------------------------
    always_comb begin
        htrans = HTRANS_IDLE;
        if (state == S_ADDR) begin
            htrans = HTRANS_NONSEQ;
        end
    end

    assign hburst = HBURST_SINGLE;
    assign hsize  = r_size;
    assign hwrite = r_we;
    assign haddr  = r_addr;
    assign hwdata = r_wdata;

    // ------------------------------------------------------------------------
    // Wishbone outputs
    // ------------------------------------------------------------------------
    logic ahb_done;
    logic bypass;

    // AHB transfer completes in the data phase when hready is asserted
    assign ahb_done = (state == S_DATA) && hready;

    // Invalid byte selection: acknowledge immediately without an AHB transfer
    assign bypass  = (state == S_IDLE) && cyc_i && stb_i && !sel_ok;

    // Acknowledge combinationally in the completing cycle so the master
    // drops stb in the same cycle and no spurious request is generated.
    assign ack_o  = rst_i && hreset_n && (ahb_done || bypass);

    // Read data returned on completion of a read; zero otherwise
    assign data_o = (ahb_done && !r_we) ? hrdata : 32'd0;

endmodule
