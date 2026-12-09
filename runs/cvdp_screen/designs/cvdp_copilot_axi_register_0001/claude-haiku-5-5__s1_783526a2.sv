// ============================================================================
// axi_register.sv
// AXI4-Lite slave exposing a beat counter, start/done/writeback control, and
// a fixed read-only ID register.
//
// Register map (decoded from address bits [11:0]):
//   0x100  Beat       20-bit R/W counter           -> beat_o
//   0x200  Start      1-bit R/W trigger            -> start_o
//   0x300  Done       1-bit R/W status (W1C)       <- done_i (sticky)
//   0x400  Writeback  1-bit R/W control            -> writeback_o
//   0x500  ID         32-bit read-only             = 32'h0001_0001
//
// Write data is applied only when all WSTRB bits are set (full write).
// Partial writes are acknowledged with OKAY but leave the register unchanged.
// Writes to ID or to undefined addresses return SLVERR.
// Reads of undefined addresses return SLVERR.
// ============================================================================
module axi_register #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32
) (
    input  logic                     clk_i,
    input  logic                     rst_n_i,

    // Write address channel
    input  logic [ADDR_WIDTH-1:0]    awaddr_i,
    input  logic                     awvalid_i,
    output logic                     awready_o,

    // Write data channel
    input  logic [DATA_WIDTH-1:0]    wdata_i,
    input  logic                     wvalid_i,
    input  logic [(DATA_WIDTH/8)-1:0] wstrb_i,
    output logic                     wready_o,

    // Write response channel
    output logic [1:0]               bresp_o,
    output logic                     bvalid_o,
    input  logic                     bready_i,

    // Read address channel
    input  logic [ADDR_WIDTH-1:0]    araddr_i,
    input  logic                     arvalid_i,
    output logic                     arready_o,

    // Read data channel
    output logic [DATA_WIDTH-1:0]    rdata_o,
    output logic                     rvalid_o,
    input  logic                     rready_i,
    output logic [1:0]               rresp_o,

    // Hardware-side interface
    input  logic                     done_i,
    output logic [19:0]              beat_o,
    output logic                     start_o,
    output logic                     writeback_o
);

    // ------------------------------------------------------------------------
    // Constants
    // ------------------------------------------------------------------------
    localparam logic [1:0]  RESP_OKAY   = 2'b00;
    localparam logic [1:0]  RESP_SLVERR = 2'b10;

    localparam logic [11:0] ADDR_BEAT   = 12'h100;
    localparam logic [11:0] ADDR_START  = 12'h200;
    localparam logic [11:0] ADDR_DONE   = 12'h300;
    localparam logic [11:0] ADDR_WB     = 12'h400;
    localparam logic [11:0] ADDR_ID     = 12'h500;

    localparam logic [31:0] ID_VALUE    = 32'h0001_0001;

    // ------------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        W_IDLE = 2'd0,   // waiting for write address
        W_DATA = 2'd1,   // address captured, waiting for write data
        W_RESP = 2'd2    // write response pending
    } wstate_t;

    typedef enum logic [1:0] {
        R_IDLE = 2'd0,   // waiting for read address
        R_RESP = 2'd1    // read data valid, waiting for rready
    } rstate_t;

    wstate_t                 wstate;
    rstate_t                 rstate;

    logic [ADDR_WIDTH-1:0]   awaddr_q;
    logic [19:0]             beat_q;
    logic                    start_q;
    logic                    done_q;
    logic                    writeback_q;
    logic [1:0]              bresp_q;
    logic [DATA_WIDTH-1:0]   rdata_q;
    logic [1:0]              rresp_q;

    // Handshake-derived controls
    assign awready_o = (wstate == W_IDLE);
    assign wready_o  = (wstate == W_DATA);
    assign bvalid_o  = (wstate == W_RESP);
    assign bresp_o   = bresp_q;

    assign arready_o = (rstate == R_IDLE);
    assign rvalid_o  = (rstate == R_RESP);
    assign rdata_o   = rdata_q;
    assign rresp_o   = rresp_q;

    assign beat_o      = beat_q;
    assign start_o     = start_q;
    assign writeback_o = writeback_q;

    // Full-write qualifier
    logic full_write;
    assign full_write = &wstrb_i;

    // Decoded write fire
    logic w_fire;
    assign w_fire = (wstate == W_DATA) && wvalid_i;

    // ------------------------------------------------------------------------
    // Write path
    // ------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            wstate      <= W_IDLE;
            awaddr_q    <= '0;
            bresp_q     <= RESP_OKAY;
            beat_q      <= '0;
            start_q     <= 1'b0;
            writeback_q <= 1'b0;
            done_q      <= 1'b0;
        end else begin
            // Latch hardware done event (set has priority over clear below
            // only if it occurs on a cycle with no write-clear; see ordering).
            case (wstate)
                W_IDLE: begin
                    if (awvalid_i) begin
                        awaddr_q <= awaddr_i;
                        wstate   <= W_DATA;
                    end
                end

                W_DATA: begin
                    if (wvalid_i) begin
                        wstate <= W_RESP;
                        case (awaddr_q[11:0])
                            ADDR_BEAT: begin
                                if (full_write) beat_q <= 20'(wdata_i);
                                bresp_q <= RESP_OKAY;
                            end

                            ADDR_START: begin
                                if (full_write) start_q <= wdata_i[0];
                                bresp_q <= RESP_OKAY;
                            end

                            ADDR_DONE: begin
                                // Write-1-to-clear for the done status
                                if (full_write && wdata_i[0]) done_q <= 1'b0;
                                bresp_q <= RESP_OKAY;
                            end

                            ADDR_WB: begin
                                if (full_write) writeback_q <= wdata_i[0];
                                bresp_q <= RESP_OKAY;
                            end

                            ADDR_ID: begin
                                // Read-only register
                                bresp_q <= RESP_SLVERR;
                            end

                            default: begin
                                bresp_q <= RESP_SLVERR;
                            end
                        endcase
                    end
                end

                W_RESP: begin
                    if (bready_i) wstate <= W_IDLE;
                end

                default: wstate <= W_IDLE;
            endcase

            // Hardware done event sets the sticky status flag.
            // Placed after the write-clear so a new event is never lost.
            if (done_i) done_q <= 1'b1;
        end
    end

    // ------------------------------------------------------------------------
    // Read path
    // ------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            rstate   <= R_IDLE;
            rdata_q  <= '0;
            rresp_q  <= RESP_OKAY;
        end else begin
            case (rstate)
                R_IDLE: begin
                    if (arvalid_i) begin
                        rstate <= R_RESP;
                        case (araddr_i[11:0])
                            ADDR_BEAT: begin
                                rdata_q <= DATA_WIDTH'(beat_q);
                                rresp_q <= RESP_OKAY;
                            end

                            ADDR_START: begin
                                rdata_q <= DATA_WIDTH'(start_q);
                                rresp_q <= RESP_OKAY;
                            end

                            ADDR_DONE: begin
                                rdata_q <= DATA_WIDTH'(done_q | done_i);
                                rresp_q <= RESP_OKAY;
                            end

                            ADDR_WB: begin
                                rdata_q <= DATA_WIDTH'(writeback_q);
                                rresp_q <= RESP_OKAY;
                            end

                            ADDR_ID: begin
                                rdata_q <= DATA_WIDTH'(ID_VALUE);
                                rresp_q <= RESP_OKAY;
                            end

                            default: begin
                                rdata_q <= '0;
                                rresp_q <= RESP_SLVERR;
                            end
                        endcase
                    end
                end

                R_RESP: begin
                    if (rready_i) rstate <= R_IDLE;
                end

                default: rstate <= R_IDLE;
            endcase
        end
    end

endmodule
