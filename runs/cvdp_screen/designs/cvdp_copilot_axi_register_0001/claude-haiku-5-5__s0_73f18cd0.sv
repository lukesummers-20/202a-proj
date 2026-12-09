// ============================================================================
// Module:      axi_register
// Description: AXI4-Lite slave exposing a 20-bit beat counter, start / done /
//              writeback control bits, and a fixed read-only ID register.
//
// Register map (address bits [11:0] are decoded, upper bits ignored):
//   0x100  Beat       RW  [19:0]  beat counter
//   0x200  Start      RW  [0]     start trigger  -> start_o
//   0x300  Done       RW  [0]     done status    (write 1 to clear)
//   0x400  Writeback  RW  [0]     writeback ctrl -> writeback_o
//   0x500  ID         RO  0x0001_0001
//
// Write semantics: a register is only updated when the write strobe is
// fully asserted (all wstrb bits set). Partial writes to a valid register
// complete with OKAY but leave the register unchanged. Writes to the ID
// register or to undefined addresses complete with SLVERR.
//
// Read semantics: undefined addresses return SLVERR with zero data.
// ============================================================================

module axi_register #(
    parameter int ADDR_WIDTH = 32,   // must be >= 12
    parameter int DATA_WIDTH = 32    // must be >= 8
) (
    input  logic                       clk_i,
    input  logic                       rst_n_i,

    // Write address channel
    input  logic [ADDR_WIDTH-1:0]      awaddr_i,
    input  logic                       awvalid_i,
    output logic                       awready_o,

    // Write data channel
    input  logic [DATA_WIDTH-1:0]      wdata_i,
    input  logic                       wvalid_i,
    output logic                       wready_o,
    input  logic [(DATA_WIDTH/8)-1:0]  wstrb_i,

    // Write response channel
    output logic [1:0]                 bresp_o,
    output logic                       bvalid_o,
    input  logic                       bready_i,

    // Read address channel
    input  logic [ADDR_WIDTH-1:0]      araddr_i,
    input  logic                       arvalid_i,
    output logic                       arready_o,

    // Read data channel
    output logic [DATA_WIDTH-1:0]      rdata_o,
    output logic                       rvalid_o,
    input  logic                       rready_i,
    output logic [1:0]                 rresp_o,

    // Hardware interface
    input  logic                       done_i,
    output logic [19:0]                beat_o,
    output logic                       start_o,
    output logic                       writeback_o
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam int                    WSTRB_W   = DATA_WIDTH / 8;
    localparam logic [1:0]            RESP_OKAY  = 2'b00;
    localparam logic [1:0]            RESP_SLVERR = 2'b10;
    localparam logic [11:0]           BEAT_OFF  = 12'h100;
    localparam logic [11:0]           START_OFF = 12'h200;
    localparam logic [11:0]           DONE_OFF  = 12'h300;
    localparam logic [11:0]           WB_OFF    = 12'h400;
    localparam logic [11:0]           ID_OFF    = 12'h500;
    localparam logic [31:0]           ID_VAL    = 32'h0001_0001;

    // Parameter sanity check (elaboration-time)
    initial begin
        if (ADDR_WIDTH < 12)
            $error("axi_register: ADDR_WIDTH must be >= 12 (got %0d)", ADDR_WIDTH);
        if (DATA_WIDTH < 8)
            $error("axi_register: DATA_WIDTH must be >= 8 (got %0d)", DATA_WIDTH);
    end

    // ------------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {W_IDLE, W_DATA, W_RESP} wstate_t;
    typedef enum logic [0:0] {R_IDLE, R_RESP}         rstate_t;

    wstate_t             wstate;
    rstate_t             rstate;

    logic [11:0]         waddr_q;
    logic [1:0]          bresp_q;

    logic [19:0]         beat_q;
    logic                start_q;
    logic                wb_q;
    logic                done_q;

    logic [DATA_WIDTH-1:0] rdata_q;
    logic [1:0]            rresp_q;

    // Combinational helpers
    logic                wr_fire;      // write data accepted this cycle
    logic                wr_full;      // all byte lanes enabled
    logic                wr_done_clr;  // write-1-to-clear on Done register
    logic [DATA_WIDTH-1:0] rdata_n;
    logic [1:0]            rresp_n;

    assign wr_fire     = (wstate == W_DATA) && wvalid_i;
    assign wr_full     = &wstrb_i;
    assign wr_done_clr = wr_fire && wr_full && (waddr_q == DONE_OFF) && wdata_i[0];

    // ------------------------------------------------------------------------
    // Write FSM and write-side register updates
    // ------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            wstate   <= W_IDLE;
            waddr_q  <= '0;
            bresp_q  <= RESP_OKAY;
            beat_q   <= '0;
            start_q  <= 1'b0;
            wb_q     <= 1'b0;
        end else begin
            unique case (wstate)
                W_IDLE: begin
                    if (awvalid_i) begin
                        waddr_q <= awaddr_i[11:0];
                        wstate  <= W_DATA;
                    end
                end

                W_DATA: begin
                    if (wvalid_i) begin
                        bresp_q <= RESP_SLVERR;
                        if (wr_full) begin
                            unique case (waddr_q)
                                BEAT_OFF: begin
                                    beat_q  <= 20'(wdata_i);
                                    bresp_q <= RESP_OKAY;
                                end
                                START_OFF: begin
                                    start_q <= wdata_i[0];
                                    bresp_q <= RESP_OKAY;
                                end
                                DONE_OFF: begin
                                    // Clear handled in done_q logic below
                                    bresp_q <= RESP_OKAY;
                                end
                                WB_OFF: begin
                                    wb_q    <= wdata_i[0];
                                    bresp_q <= RESP_OKAY;
                                end
                                default: begin
                                    // ID (read-only) and undefined addresses
                                    bresp_q <= RESP_SLVERR;
                                end
                            endcase
                        end else begin
                            // Partial write: no register modification.
                            // Valid addresses are acknowledged with OKAY.
                            unique case (waddr_q)
                                BEAT_OFF, START_OFF, DONE_OFF, WB_OFF:
                                    bresp_q <= RESP_OKAY;
                                default:
                                    bresp_q <= RESP_SLVERR;
                            endcase
                        end
                        wstate <= W_RESP;
                    end
                end

                W_RESP: begin
                    if (bready_i)
                        wstate <= W_IDLE;
                end

                default: wstate <= W_IDLE;
            endcase
        end
    end

    assign awready_o = (wstate == W_IDLE);
    assign wready_o  = (wstate == W_DATA);
    assign bvalid_o  = (wstate == W_RESP);
    assign bresp_o   = bresp_q;

    // ------------------------------------------------------------------------
    // Done status: set by done_i, cleared by write-1 to Done register.
    // Setting takes priority over clearing.
    // ------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i)
            done_q <= 1'b0;
        else
            done_q <= done_i | (done_q & ~wr_done_clr);
    end

    // ------------------------------------------------------------------------
    // Read decode (performed on address acceptance)
    // ------------------------------------------------------------------------
    always_comb begin
        rdata_n = '0;
        rresp_n = RESP_OKAY;
        unique case (araddr_i[11:0])
            BEAT_OFF:  rdata_n = DATA_WIDTH'(beat_q);
            START_OFF: rdata_n = DATA_WIDTH'(start_q);
            DONE_OFF:  rdata_n = DATA_WIDTH'(done_q | done_i);
            WB_OFF:    rdata_n = DATA_WIDTH'(wb_q);
            ID_OFF:    rdata_n = DATA_WIDTH'(ID_VAL);
            default: begin
                rdata_n = '0;
                rresp_n = RESP_SLVERR;
            end
        endcase
    end

    // ------------------------------------------------------------------------
    // Read FSM
    // ------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            rstate  <= R_IDLE;
            rdata_q <= '0;
            rresp_q <= RESP_OKAY;
        end else begin
            unique case (rstate)
                R_IDLE: begin
                    if (arvalid_i) begin
                        rdata_q <= rdata_n;
                        rresp_q <= rresp_n;
                        rstate  <= R_RESP;
                    end
                end

                R_RESP: begin
                    if (rready_i)
                        rstate <= R_IDLE;
                end

                default: rstate <= R_IDLE;
            endcase
        end
    end

    assign arready_o = (rstate == R_IDLE);
    assign rvalid_o  = (rstate == R_RESP);
    assign rdata_o   = rdata_q;
    assign rresp_o   = rresp_q;

    // ------------------------------------------------------------------------
    // Hardware outputs
    // ------------------------------------------------------------------------
    assign beat_o      = beat_q;
    assign start_o     = start_q;
    assign writeback_o = wb_q;

endmodule
